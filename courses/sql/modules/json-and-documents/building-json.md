---
id: building-json
title: "Building JSON"
summary: "Turning rows into documents with the conversion functions, the builders, the aggregates and the standard constructors, and the three mistakes each of them invites."
minutes: 50
objectives:
  - "Convert a value, a row and an array into a document"
  - "Build an object and an array from arguments, and say what each refusal means"
  - "Aggregate rows into one document, with ordering, filtering and nulls under control"
  - "Build a nested document from two tables without the left join trap"
  - "Write the same thing in the spelling the SQL standard added"
---

Reading documents out of a column is the second half of the job. The first half
is making them, and almost every document in a database was built by a query
rather than typed by a person. Postgres has four separate ways to do it, which
arrived in four different versions and overlap heavily: functions that convert
a value, functions that build an object or an array out of arguments,
aggregates that fold many rows into one document, and a set of constructors
with their own grammar that came from the SQL standard.

This lesson works through all four over one small pair of tables, and spends
most of its attention on the places where they disagree with each other or
where the obvious spelling is wrong. Three of those places account for most of
the broken documents in the world: a value that arrives as a string because it
was handed over as text, an array with a single null in it because the join
had nothing to match, and a key that is not the key that was asked for.

```console runnable
$ psql -w -d learner -c "select id, name, score, tags from bj_t1 order by id"
 id | name  | score | tags  
----+-------+-------+-------
  1 | one   |    10 | {a,b}
  2 | two   |    20 | {c}
  3 | three |       | 
(3 rows)
```

```console runnable
$ psql -w -d learner -c "select id, parent, note from bj_t2 order by id"
 id | parent |  note  
----+--------+--------
  1 |      1 | first
  2 |      1 | second
  3 |      2 | third
(3 rows)
```

Three parent rows, one of them with no score and no tags, and three child rows
belonging to the first two parents. The third parent having no children is the
whole point of it, and the nulls are there because nulls are where the
functions differ.

## Converting one value

The simplest way in is a function that takes a value of any type and gives
back a document for it.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select to_json(42) as a_number, to_json('x'::text) as a_string, to_json(true) as a_boolean, to_json(null::int) is null as a_sql_null"
42|"x"|true|t
```

A number becomes a number, text becomes a quoted string, a boolean becomes a
boolean, and a SQL null becomes a SQL null rather than the JSON null. That last
one is worth stopping on: the function is strict, so passing it a null returns
a null of the document type, not a document containing null. The difference
matters as soon as the result is nested inside something else.

Types that have no JSON equivalent become strings, and the way they are written
is the type's own output in most cases and the standard's in one.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select to_jsonb('2026-01-02'::date) as a_date, to_jsonb('2026-01-02 03:04:05'::timestamp) as a_timestamp, to_jsonb(3.10::numeric) as a_numeric"
"2026-01-02"|"2026-01-02T03:04:05"|3.10
```

A date becomes the string you would expect. A timestamp becomes a string with a
T in the middle rather than the space Postgres normally prints, because the
conversion functions use the ISO 8601 form for timestamps whatever the output
setting says. A numeric becomes a number and keeps its trailing zero, because
the document type stores numerics and a numeric remembers its scale.

## Converting a row

The same function takes a whole row, and the keys come from the columns.

```console runnable
$ psql -w -d learner -tAc "select to_jsonb(row(1, 'a'))"
{"f1": 1, "f2": "a"}
```

An anonymous row has no column names, so the keys are the positional names the
server makes up. A named composite type has names.

```console runnable
$ psql -w -d learner -tAc "select to_jsonb(row(1, 2)::bj_point)"
{"x": 1, "y": 2}
```

A table row is a composite value, so the table alias is all it takes.

```console runnable
$ psql -w -d learner -tAc "select to_jsonb(t) from bj_t1 t where id = 1"
{"id": 1, "name": "one", "tags": ["a", "b"], "score": 10}
```

That is one document per row with no key names written down anywhere, which is
the shortest useful thing in the lesson. The keys are sorted, because the value
is jsonb and jsonb sorts keys.

There is an older function for the same job, and the difference is worth
knowing because its output looks wrong at first.

```console runnable
$ psql -w -d learner -tAc "select row_to_json(t) from bj_t1 t where id = 1"
{"id":1,"name":"one","score":10,"tags":["a","b"]}
```

Same document, different spelling: the keys are in column order rather than
sorted, and there are no spaces after the colons. It is older than the document
type and returns the text type, so neither the ordering nor the spacing is a
choice it made. It also takes a second argument nothing else does.

```console runnable
$ psql -w -d learner -c "select row_to_json(t, true) from bj_t1 t where id = 1"
    row_to_json     
--------------------
 {"id":1,          +
  "name":"one",    +
  "score":10,      +
  "tags":["a","b"]}
(1 row)
```

That is the only function in this family that pretty prints, and the reason it
exists is that it predates the one that does it properly.

When the column names are not the key names you want, name them in a subquery.

```console runnable
$ psql -w -d learner -tAc "select to_jsonb(x) from (select id as the_id, upper(name) as shouted from bj_t1 where id = 1) x"
{"the_id": 1, "shouted": "ONE"}
```

A subquery with aliases is a row type with those column names, so renaming a
column renames a key. This is the idiom to reach for before writing a builder
by hand, because it keeps the key names next to the expressions that produce
them.

## Converting an array

An array becomes an array, at any depth.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select to_jsonb(array[1, 2, 3]) as ints, to_jsonb(array['a', 'b']) as texts, to_jsonb(array[array[1, 2], array[3, 4]]) as nested"
[1, 2, 3]|["a", "b"]|[[1, 2], [3, 4]]
```

A one dimensional array becomes a JSON array of the same length, a text array
becomes an array of strings, and a two dimensional array becomes an array of
arrays, which is the one case where the shape changes slightly: SQL arrays are
rectangular and JSON arrays are not, so the conversion goes one way cleanly and
the other way does not. The module on [[more-data-types]] has the array rules
this rests on.

## Building an object

When the keys are not column names, the builder takes them as arguments in
pairs.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select json_build_object('a', 1, 'b', 2) as as_json, jsonb_build_object('a', 1, 'b', 2) as as_jsonb"
{"a" : 1, "b" : 2}|{"a": 1, "b": 2}
```

Both spellings exist, and the only difference in the output is that the text
one puts a space on each side of the colon while the document one puts one
after it. That spacing is a reliable way to tell at a glance which one you
called.

The two spellings differ in the two ways the first lesson of this module
measured, and both are visible here.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select json_build_object('b', 1, 'a', 2) as json_order, jsonb_build_object('b', 1, 'a', 2) as jsonb_order"
{"b" : 1, "a" : 2}|{"a": 2, "b": 1}
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select json_build_object('a', 1, 'a', 2) as json_duplicate, jsonb_build_object('a', 1, 'a', 2) as jsonb_duplicate"
{"a" : 1, "a" : 2}|{"a": 2}
```

The text spelling keeps the order and the duplicate, because it is building
text. The document spelling sorts and keeps the last value, because it is
building a document. A builder is not a way round the normalisation.

The refusals are worth collecting, because each one names a different mistake.

```console runnable
$ psql -w -d learner -c "select jsonb_build_object('a')" 2>&1
ERROR:  argument list must have even number of elements
HINT:  The arguments of jsonb_build_object() must consist of alternating keys and values.
```

An odd number of arguments is the commonest, and the hint says what the shape
has to be. The error is raised at run time rather than at parse time, because
the function is variadic and the server cannot count the pairs until it has
them.

```console runnable
$ psql -w -d learner -tAc "select jsonb_build_object(1, 'x', true, 'y')"
{"1": "x", "true": "y"}
```

A key that is not text is converted to text rather than refused, which is
friendlier than it looks until the key you did not mean turns up in the
document. Here the number 1 and the boolean became the keys 1 and true.

```console runnable
$ psql -w -d learner -c "select jsonb_build_object(null, 1)" 2>&1 | head -2
ERROR:  argument 1: key must not be null
```

```console runnable
$ psql -w -d learner -c "select jsonb_build_object(row(1, 2), 'x')" 2>&1 | head -2
ERROR:  key value must be scalar, not array, composite, or json
```

A null key is refused with the position of the argument, and a key that cannot
be a string at all is refused with a list of the three things it must not be.
So keys are coerced where coercion makes sense and refused where it does not.

## Building an array

The same idea without the pairs.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select json_build_array(1, 'a', true, null) as mixed, jsonb_build_array() as empty"
[1, "a", true, null]|[]
```

Every argument becomes an element, mixed types are fine, a null argument
becomes a JSON null rather than disappearing, and no arguments at all give an
empty array. Note that difference from the conversion function: converting a
null gives a null, and building with a null gives a document containing null.

## Building an object from arrays

There is a third builder that takes arrays rather than arguments, and it has
one behaviour nobody expects.

```console runnable
$ psql -w -d learner -tAc "select json_object('{a, 1, b, 2}')"
{"a" : "1", "b" : "2"}
```

Every value is a string. The function takes a text array, so by the time it is
called the 1 is already the text 1, and there is nowhere for it to learn
otherwise. This is a real source of documents full of quoted numbers, and the
fix is to use the argument builder instead.

It accepts three shapes.

```console runnable
$ psql -w -d learner -tAc "select json_object('{{a, 1}, {b, 2}}')"
{"a" : "1", "b" : "2"}
```

```console runnable
$ psql -w -d learner -tAc "select json_object('{a, b}', '{1, 2}')"
{"a" : "1", "b" : "2"}
```

A flat array of alternating keys and values, a two dimensional array of pairs,
and two separate arrays of the same length. All three produce the same
document, and all three produce strings.

```console runnable
$ psql -w -d learner -c "select json_object('{a, 1, b}')" 2>&1 | head -2
ERROR:  array must have even number of elements
```

The odd count refusal is the same mistake as before with a different message,
because the thing being counted is an array rather than an argument list.

## Nesting, and the mistake that makes

A document can be a value inside another document, and this is where the first
of the three famous mistakes lives.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select jsonb_build_object('inner', jsonb_build_object('x', 1)) as nested, jsonb_build_object('inner', jsonb_build_object('x', 1)::text) as double_encoded"
{"inner": {"x": 1}}|{"inner": "{\"x\": 1}"}
```

The left hand value nested the inner document. The right hand one has the
inner document as a string, with its quotes escaped, because it was handed over
as text and text becomes a string. Nothing warned about it, both are valid
documents, and the one on the right is almost never what anybody wanted. If a
value is already a document, pass it as a document. If it is text that happens
to contain a document, cast it first.

Composite values and arrays nest the way the conversion functions do.

```console runnable
$ psql -w -d learner -tAc "select jsonb_build_object('tags', array['a', 'b'], 'point', row(1, 2)::bj_point)"
{"tags": ["a", "b"], "point": {"x": 1, "y": 2}}
```

So a builder and the conversion functions mix freely, which is how most real
documents are written.

A null value is kept rather than dropped, and there is a function for dropping
them afterwards.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select jsonb_build_object('a', null) as a_null_value, jsonb_strip_nulls(jsonb_build_object('a', null, 'b', 1)) as stripped"
{"a": null}|{"b": 1}
```

The stripping function walks the whole document, so it removes nulls at every
depth, and it removes object keys rather than array elements. It is the usual
way of answering the question of whether an absent key and a null key should
mean the same thing, and the answer it gives is yes.

## Aggregating many rows into one document

The builders make one document per row. The aggregates make one document out of
many rows.

```console runnable
$ psql -w -d learner -tAc "select jsonb_agg(name) from bj_t1"
["one", "two", "three"]
```

Three rows, one array. Everything that works on an ordinary aggregate works on
this one, starting with the ordering, which matters here in a way it does not
for a sum.

```console runnable
$ psql -w -d learner -tAc "select jsonb_agg(name order by name desc) from bj_t1"
["two", "three", "one"]
```

An order inside an aggregate call is the only way to control the order of the
elements, because without it the order is whatever the plan produced. The
module on [[grouping-and-aggregates]] has the general rule, and a document is
the case where ignoring it shows.

Nulls go in as JSON nulls, and there is a second spelling that drops them.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select jsonb_agg(score) as with_the_null, jsonb_agg_strict(score) as without_it from bj_t1"
[10, 20, null]|[10, 20]
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select jsonb_agg(name) filter (where score is not null) as only_scored, jsonb_agg(distinct name) as a_sorted_set from bj_t1"
["one", "two"]|["one", "three", "two"]
```

A filter clause and a distinct are both available, and the distinct sorts as a
side effect of how it is implemented, which is worth knowing because it looks
like a sorted set and is not documented as one.

The one that catches people is the empty case.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select jsonb_agg(name) is null as empty_is_null, coalesce(jsonb_agg(name), '[]') as with_a_default from bj_t1 where false"
t|[]
```

An aggregate over no rows returns null, not an empty array, exactly like a sum
over no rows. A column declared not null will reject that, and a document being
assembled for a client will contain a null where the client expected a list. A
coalesce with an empty array literal is the whole fix.

The object form takes two arguments, a key and a value.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select jsonb_object_agg(name, score) as with_the_null, jsonb_object_agg_strict(name, score) as without_it from bj_t1"
{"one": 10, "two": 20, "three": null}|{"one": 10, "two": 20}
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select jsonb_object_agg(parent, note) as last_one_wins from bj_t2"
{"1": "second", "2": "third"}
```

```console runnable
$ psql -w -d learner -tAc "select json_object_agg(parent, note) from bj_t2"
{ "1" : "first", "1" : "second", "2" : "third" }
```

```console runnable
$ psql -w -d learner -c "select jsonb_object_agg_unique(parent, note) from bj_t2" 2>&1 | head -2
ERROR:  duplicate JSON object key value
```

Nulls in the values are kept and there is a strict spelling that drops the
whole pair. Duplicate keys follow the type: the document spelling keeps the
last, the text spelling keeps both and produces a document no parser will
agree with itself about. A third spelling refuses the duplicate outright, with
a message that does not say which key it was, which is less helpful than the
one the standard constructor gives.

An aggregate over a row type gives the array of objects everybody actually
wants.

```console runnable
$ psql -w -d learner -tAc "select jsonb_agg(t) from bj_t1 t where id = 1"
[{"id": 1, "name": "one", "tags": ["a", "b"], "score": 10}]
```

```console runnable
$ psql -w -d learner -c "select json_agg(x) from (select id, name from bj_t1 order by id) x"
         json_agg          
---------------------------
 [{"id":1,"name":"one"},  +
  {"id":2,"name":"two"},  +
  {"id":3,"name":"three"}]
(1 row)
```

The text spelling of that one inserts a newline between elements, which is the
other reliable way to tell the two apart.

## A nested document from two tables

Putting the two halves together gives the shape most document building actually
takes: a parent with an array of children inside it.

```console runnable
$ psql -w -d learner -tAc "select jsonb_pretty(jsonb_build_object('id', p.id, 'name', p.name, 'notes', (select coalesce(jsonb_agg(c.note order by c.id), '[]') from bj_t2 c where c.parent = p.id))) from bj_t1 p where p.id = 1"
{
    "id": 1,
    "name": "one",
    "notes": [
        "first",
        "second"
    ]
}
```

The children are a correlated subquery, aggregated inside the builder. The
coalesce is there because that subquery is an aggregate over no rows for any
parent without children, and the pretty printer shows the result as a shape
rather than a line.

The same thing can be written as a join, which the planner often prefers.

```console runnable
$ psql -w -d learner -tAc "select jsonb_build_object('id', p.id, 'notes', coalesce(n.notes, '[]')) from bj_t1 p left join lateral (select jsonb_agg(c.note order by c.id) as notes from bj_t2 c where c.parent = p.id) n on true where p.id = 3"
{"id": 3, "notes": []}
```

A lateral join is a subquery that may mention the row to its left, so it is the
same correlated aggregate with the coalesce moved outside. It gives the empty
array for the childless parent, as the other spelling did. The module on
[[joins]] covers what lateral means and when the planner can flatten it.

Then there is the spelling that looks simplest and is wrong.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select p.id, jsonb_agg(c.note) as the_trap from bj_t1 p left join bj_t2 c on c.parent = p.id group by p.id order by p.id"
1|["first", "second"]
2|["third"]
3|[null]
```

Two correct rows and one that says the parent with no children has one child,
which is null. The left join produced a row for that parent with every child
column null, the aggregate was handed that row, and a null aggregated into an
array is a JSON null. Nothing is broken, the array is simply wrong, and this is
the second of the three famous mistakes.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select p.id, coalesce(jsonb_agg(c.note order by c.id) filter (where c.id is not null), '[]') as fixed from bj_t1 p left join bj_t2 c on c.parent = p.id group by p.id order by p.id"
1|["first", "second"]
2|["third"]
3|[]
```

A filter clause that excludes the rows the join invented, and a coalesce for
the group that is then empty. That is the fix if the join has to stay. The
other fix is the subquery or the lateral, which never produce the invented row
in the first place.

Finally, the whole result as one document.

```console runnable
$ psql -w -d learner -tAc "select jsonb_agg(d order by d ->> 'id') from (select jsonb_build_object('id', p.id, 'notes', (select coalesce(jsonb_agg(c.note order by c.id), '[]') from bj_t2 c where c.parent = p.id)) as d from bj_t1 p) s"
[{"id": 1, "notes": ["first", "second"]}, {"id": 2, "notes": ["third"]}, {"id": 3, "notes": []}]
```

An aggregate over the documents the inner query built, ordered by a key read
out of the document, which is the shape a request for the whole list in one
value takes.

## The spelling the standard added

Version 16 added a set of constructors with their own grammar, from the SQL
standard, which do the same work as the builders with more words and more
control.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select json_object('a': 1, 'b': 2) as the_standard_spelling, json_object('a' value 1 returning jsonb) as returning_jsonb"
{"a" : 1, "b" : 2}|{"a": 1}
```

The key and the value are separated by a colon, or by the word value for
anybody who prefers it, and the result is the text type unless a returning
clause says otherwise. Every one of these constructors takes that clause, which
is how the standard spells the choice the two function spellings make by their
names.

The clause that justifies the whole grammar is the one about nulls, and the
defaults are not the same for the two constructors.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select json_object('a': null) as the_default, json_object('a': null absent on null) as absent_on_null"
{"a" : null}|{}
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select json_array(1, 'a', null) as the_default, json_array(1, 'a', null null on null) as null_on_null"
[1, "a"]|[1, "a", null]
```

An object keeps a null value by default and an array drops a null element by
default. That is not a Postgres decision, it is what the standard says, and it
is the single best reason to write the clause out rather than rely on it. With
the clause written, both constructors do what the name says.

There is also a validation clause the functions have no equivalent of.

```console runnable
$ psql -w -d learner -c "select json_object('a': 1, 'a': 2 with unique keys)" 2>&1 | head -2
ERROR:  duplicate JSON object key value: "a"
```

The same refusal the third aggregate spelling gives, with the key named, which
makes it the better choice when the keys come from data.

An array constructor can take a query instead of a list.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select json_array(select name from bj_t1 order by id) as from_a_query"
["one", "two", "three"]
```

That is a scalar subquery producing many rows, which no ordinary expression can
do, and it is the one thing in this grammar with no function equivalent.

The aggregates have standard spellings too.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select json_arrayagg(name order by id) as an_array, json_objectagg(name: score) as an_object from bj_t1"
["one", "two", "three"]|{ "one" : 10, "two" : 20, "three" : null }
```

Ordering inside the call, the colon between key and value, and the same
returning clause. Their names are not in the catalogue at all.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select proname, pronargs, prokind from pg_proc where proname in ('to_json', 'to_jsonb', 'row_to_json', 'json_build_object', 'jsonb_build_object', 'json_object', 'jsonb_object', 'json_agg', 'jsonb_agg', 'jsonb_agg_strict', 'json_object_agg', 'jsonb_object_agg', 'jsonb_object_agg_unique', 'json_arrayagg', 'json_objectagg') and pronamespace = 'pg_catalog'::regnamespace order by proname, pronargs"
json_agg|1|a
json_build_object|0|f
json_build_object|1|f
json_object|1|f
json_object|2|f
json_object_agg|2|a
jsonb_agg|1|a
jsonb_agg_strict|1|a
jsonb_build_object|0|f
jsonb_build_object|1|f
jsonb_object|1|f
jsonb_object|2|f
jsonb_object_agg|2|a
jsonb_object_agg_unique|2|a
row_to_json|1|f
row_to_json|2|f
to_json|1|f
to_jsonb|1|f
```

Every function spelling in this lesson has a row, including the two argument
form of the older row converter and the zero argument forms the variadic
builders register. Neither of the two standard aggregates appears, because
they are grammar the parser recognises rather than functions you can call, so
looking for them by name finds nothing and tells you nothing about whether
your server has them. The module on [[the-standard-and-the-versions]] has the
general shape of that distinction.

## What a document costs against the row

One measurement before leaving, because building documents is usually a
decision about where the work happens rather than about syntax.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select sum(pg_column_size(to_jsonb(t))) as as_documents, sum(pg_column_size(t.id) + pg_column_size(t.name) + pg_column_size(t.score)) as as_columns from bj_t1 t"
249|24
```

Three rows whose columns occupy twenty four bytes become documents occupying
two hundred and forty nine. Every key name is stored in every document, which
is the storage cost of a shape that does not have to be declared. If the keys
are the same in every row, they are columns pretending to be a document.

## The same question in MySQL

MySQL has the same two builders and the same two aggregates, with no second
spelling because it has one document type.

```console runnable
$ mysql learner -e "select json_object('a', 1, 'b', 2) as built, json_array(1, 'a', true, null) as an_array, json_quote('x') as quoted"
built	an_array	quoted
{"a": 1, "b": 2}	[1, "a", true, null]	"x"
```

```console runnable
$ mysql learner -e "select json_object('a', 1, 'a', 2) as duplicate_key, json_object(1, 'x') as a_number_key"
duplicate_key	a_number_key
{"a": 2}	{"1": "x"}
```

The object builder sorts the keys and keeps the last duplicate, like the
Postgres document type, and coerces a number key to a string like the Postgres
builder does.

```console runnable
$ mysql learner --raw -e "select json_object('a', json_object('b', 1)) as nested, json_object('a', '{\"b\": 1}') as double_encoded"
nested	double_encoded
{"a": {"b": 1}}	{"a": "{\"b\": 1}"}
```

The nesting mistake is available in exactly the same form and looks exactly the
same, and the fix is the same cast.

```console runnable
$ mysql learner -e "select json_arrayagg(name) as names, json_objectagg(name, score) as scores from bj_t1"
names	scores
["one", "two", "three"]	{"one": 10, "two": 20, "three": null}
```

```console runnable
$ mysql learner -e "select json_arrayagg(name) as over_nothing from bj_t1 where false"
over_nothing
NULL
```

Both aggregates exist under their standard names, and the empty case returns
null as it does in Postgres.

```console runnable
$ mysql learner -e "select json_object('a')" 2>&1 | head -2
ERROR 1582 (42000) at line 1: Incorrect parameter count in the call to native function 'json_object'
```

```console runnable
$ mysql learner -e "select json_object(null, 1)" 2>&1 | head -2
ERROR 3158 (22032) at line 1: JSON documents may not contain NULL member names.
```

The odd argument count is caught by the generic parameter count check rather
than by a message about pairs, and a null key is refused with a sentence about
what a document may not contain. There is no absent on null clause and no
unique keys clause, so dropping nulls means not passing them.

## And in SQLite

SQLite has the builders as ordinary functions over text, and they are the only
way to make a document in it at all.

```console runnable
$ sqlite3 -table bj.db "create table bj_t1 (id integer primary key, name text, score int); insert into bj_t1 values (1, 'one', 10), (2, 'two', 20), (3, 'three', null); select json_object('a', 1, 'b', 2) as built, json_array(1, 'a', null) as an_array, json_quote('x') as quoted"
+---------------+--------------+--------+
|     built     |   an_array   | quoted |
+---------------+--------------+--------+
| {"a":1,"b":2} | [1,"a",null] | "x"    |
+---------------+--------------+--------+
```

```console runnable
$ sqlite3 -table bj.db "select json_object('a', 1, 'a', 2) as duplicate_key"
+---------------+
| duplicate_key |
+---------------+
| {"a":1,"a":2} |
+---------------+
```

The object builder keeps the keys in the order given and keeps both duplicates,
which is the json behaviour of the first lesson, and the output is minified
with no spaces at all.

```console runnable
$ sqlite3 -table bj.db "select json_object('a', json_object('b', 1)) as nested, json_object('a', '{\"b\": 1}') as double_encoded, json_object('a', json('{\"b\": 1}')) as wrapped"
+---------------+--------------------+---------------+
|    nested     |   double_encoded   |    wrapped    |
+---------------+--------------------+---------------+
| {"a":{"b":1}} | {"a":"{\"b\": 1}"} | {"a":{"b":1}} |
+---------------+--------------------+---------------+
```

The middle column is the nesting mistake and the third is the fix, which here is
a call to the function that marks a text value as a document rather than a
cast, because there is no document type to cast to. SQLite tracks that through
an internal subtype on the value, which is why the nested call in the first
column works without any marking.

```console runnable
$ sqlite3 -table bj.db "select json_group_array(name) as names, json_group_object(name, score) as scores from bj_t1"
+-----------------------+----------------------------------+
|         names         |              scores              |
+-----------------------+----------------------------------+
| ["one","two","three"] | {"one":10,"two":20,"three":null} |
+-----------------------+----------------------------------+
```

```console runnable
$ sqlite3 -table bj.db "select json_group_array(name) as over_nothing from bj_t1 where 0"
+--------------+
| over_nothing |
+--------------+
| []           |
+--------------+
```

The two aggregates are spelled differently from everybody else, and the empty
case returns an empty array rather than null, which is the one place SQLite is
friendlier than the other two engines.

```console runnable
$ sqlite3 bj.db "select json_object('a')" 2>&1
Error: stepping, json_object() requires an even number of arguments
```

```console runnable
$ sqlite3 bj.db "select json_object(1, 'x')" 2>&1
Error: stepping, json_object() labels must be TEXT
```

An odd argument count is refused at the point the row is produced, and a key
that is not text is refused outright rather than coerced, which is stricter
than either of the others.

```console runnable
$ sqlite3 -table bj.db "select name from pragma_function_list where name like '%group%' or name in ('json_object', 'json_array', 'json_quote', 'jsonb_object', 'jsonb_array') order by name"
+--------------------+
|        name        |
+--------------------+
| group_concat       |
| group_concat       |
| json_array         |
| json_group_array   |
| json_group_object  |
| json_object        |
| json_quote         |
| jsonb_array        |
| jsonb_group_array  |
| jsonb_group_object |
| jsonb_object       |
+--------------------+
```

The function list is the whole toolkit: two builders, a quoter, two aggregates,
and the binary form of each, which is the newer blob encoding the first lesson
measured.

## Clearing up

```console runnable
$ psql -w -q -d learner -c "drop table bj_t1, bj_t2" -c "drop type bj_point" > /dev/null && mysql learner -e "drop table bj_t1" && rm -f bj.db && echo "cleaned up"
cleaned up
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select (select count(*) from pg_class where relname like 'bj#_%' escape '#') as lab_relations, (select count(*) from pg_type where typname like 'bj#_%' escape '#') as lab_types"
0|0
```

## What to remember

There are four families and they overlap: the conversion functions for a value
or a row, the builders for an object or an array from arguments, the aggregates
for many rows into one document, and the standard constructors with their own
grammar.

Converting a row with the alias of a table is the shortest way to one document
per row, and renaming the columns in a subquery is how the key names are
chosen.

The older row converter keeps column order and prints without spaces, and it is
the only one with a pretty printing argument.

A builder takes alternating keys and values, coerces a non-text key to text,
refuses a null key by argument position, and refuses a composite key with a
list of what a key may not be.

The builder that takes text arrays makes every value a string, which is the
usual cause of a document full of quoted numbers.

Passing a document as text nests it as a string with escaped quotes, and
nothing warns about it.

A null converted is a SQL null, and a null built into an array or an object is
a JSON null, and the stripping function removes the second kind everywhere in
the document.

An aggregate wants an order inside the call, and over no rows it returns null
rather than an empty array, so a coalesce with an empty array literal belongs
on almost every one.

A left join plus an aggregate gives an array containing one null for the group
the join invented, and the fixes are a filter clause, a correlated subquery or
a lateral join.

The standard object constructor keeps nulls by default and the standard array
constructor drops them, so write the clause out rather than relying on either.

The standard aggregates are grammar rather than functions, so they have no
catalogue rows to look for.

MySQL has the same builders and aggregates with one type and no null clauses,
and SQLite has them as functions over text, keeping key order and duplicates,
refusing a non-text key, and returning an empty array rather than null for an
empty aggregate.
```quiz
id: bj-q1
question: What is the difference between converting a null and building with one?
options:
  - text: Converting a null returns a SQL null, and building an array or object with a null puts a JSON null in the document
    correct: true
    explain: The conversion function is strict, so a null argument gives a null result of the document type rather than a document containing null. The builders are not strict about values, so a null value becomes the JSON null and the key or the element is present. The difference shows the moment either result is nested inside something larger, and the function that strips nulls removes the second kind at every depth.
  - text: Both return a document containing null
    why: Only the builders do. Converting a null gives a null, which is a different thing from a document whose content is null.
  - text: Both return a SQL null
    why: A builder given a null value returns a perfectly good document with a null in it.
  - text: Converting a null raises an error
    why: It returns null quietly, which is why the case is easy to miss.
```
```quiz
id: bj-q2
question: Converting a table row gives one spelling with sorted keys and spaces, and an older one with column order and no spaces. Why do they differ?
options:
  - text: The older function returns the text type, so neither the key order nor the spacing was its choice, while the newer one returns the document type and the document type sorts keys
    correct: true
    explain: The older function predates the document type and is printing text it assembled from the row in column order. The newer one builds a document, and a document has its keys sorted by length and then by bytes whatever order the columns were in. The older one also takes a second argument for pretty printing, which exists only because it predates the function that does that properly.
  - text: The older function is deprecated and no longer maintained
    why: It is neither deprecated nor broken. It does a slightly different job and is the only one that pretty prints.
  - text: The newer one sorts because it was asked to
    why: Nothing asked it to. Sorting is a property of the document type, not of the function.
  - text: The two read different catalogue columns for the column order
    why: Both read the same row. One keeps that order and one does not.
```
```quiz
id: bj-q3
question: The builder that takes text arrays produced a document whose values are all quoted strings. What went wrong?
options:
  - text: Nothing went wrong, it takes a text array, so the values were already text before the function saw them
    correct: true
    explain: There is nowhere in the call for a type other than text, so the 1 in the array is the text 1 and comes out as a string. All three shapes it accepts behave the same way. This is the usual cause of a document full of quoted numbers, and the fix is to use the builder that takes arguments, where each value keeps its own type.
  - text: The array was the wrong shape, so the values were read as keys
    why: The shape was right and the keys are right. It is the values that are strings, and they would be strings in every accepted shape.
  - text: A cast was needed on the result
    why: Casting the result does not change what is inside it. The strings are already strings.
  - text: It only works for the text document type
    why: Both spellings of the function behave identically here. The type of the result is not the problem.
```
```quiz
id: bj-q4
question: A nested value came out as a string with escaped quotes instead of a nested document. What happened?
options:
  - text: The value was handed to the builder as text, and text becomes a string
    correct: true
    explain: A builder has no way to know that a piece of text is meant to be a document, so it does the only correct thing and stores a string. Nothing warns about it, and both results are valid documents, which is why this one survives into production. If the value is already a document, pass it as a document, and if it is text containing a document, cast it first.
  - text: The inner document was invalid, so it was stored as text
    why: It was perfectly valid. Validity has nothing to do with it.
  - text: The builder escapes nested documents by design
    why: Pass the same value as a document and it nests properly. The escaping is what storing a string looks like.
  - text: The outer document needed pretty printing to show the nesting
    why: Printing does not change what is stored. The value is a string either way.
```
```quiz
id: bj-q5
question: An aggregate that builds an array returns null rather than an empty array. When, and what is the fix?
options:
  - text: When it runs over no rows, and the fix is a coalesce with an empty array literal
    correct: true
    explain: An aggregate over no rows returns null exactly as a sum over no rows does. For a document being assembled for a client that means a null where a list was expected, and for a not null column it means a rejected insert. The coalesce belongs on almost every one of these aggregates, and the cases where it is needed are the ones nobody tested.
  - text: When every value it aggregated was null
    why: Nulls in the values give an array of JSON nulls, which is a different problem with a different fix.
  - text: When the ordering clause is missing
    why: A missing order gives an unpredictable order, not a null.
  - text: Never, because the aggregate always returns a document
    why: Run it over an empty set and it returns null.
```
```quiz
id: bj-q6
question: A left join plus an aggregate gives a parent with no children an array containing one null. Why?
options:
  - text: The join produced one row for that parent with every child column null, and a null aggregated into an array is a JSON null
    correct: true
    explain: That is what a left join is for, so nothing is broken and nothing warns. The aggregate was handed a real row whose values happen to be null. The fixes are a filter clause that excludes the rows the join invented, or a correlated subquery, or a lateral join, the last two of which never produce the invented row at all.
  - text: The aggregate counted the missing child as a null element
    why: There is no missing child to count. The row exists, with null columns.
  - text: The group by was on the wrong column
    why: The grouping is right. The input row is the issue.
  - text: An inner join would have given the same answer
    why: An inner join drops the childless parent entirely, which is a different wrong answer.
```
```quiz
id: bj-q7
question: The same builder called with the same duplicate key twice gives two different documents. Why?
options:
  - text: The text spelling keeps both keys because it is building text, and the document spelling keeps the last because it is building a document
    correct: true
    explain: A builder is not a way round the normalisation the type performs. The text spelling also keeps the argument order and the document spelling sorts. The text result is a document no two parsers will necessarily agree about, which is a reason to prefer the document spelling whenever the keys come from data.
  - text: The document spelling raises an error for the duplicate
    why: It keeps the last value quietly. Only the unique aggregate and the standard constructor with the unique keys clause refuse.
  - text: The text spelling raises an error
    why: It keeps both and says nothing.
  - text: Both keep the last value, and the difference is only the spacing
    why: The spacing differs too, but the text spelling genuinely keeps both keys.
```
```quiz
id: bj-q8
question: What do the two standard constructors do with a null by default?
options:
  - text: The object constructor keeps it and the array constructor drops it
    correct: true
    explain: That asymmetry is in the SQL standard rather than a Postgres decision, and it is the single best reason to write the null clause out in full rather than relying on the default. With the clause written, both constructors do whatever the clause says and the reader does not have to remember which default applied to which.
  - text: Both keep it
    why: The array constructor drops it unless told otherwise.
  - text: Both drop it
    why: The object constructor keeps it unless told otherwise.
  - text: Both raise an error unless a clause says what to do
    why: Both have a default. The trouble is that the two defaults differ.
```
```quiz
id: bj-q9
question: Which statement about the other two engines is right?
options:
  - text: SQLite returns an empty array for an aggregate over no rows and refuses a key that is not text, where MySQL returns null and coerces the key
    correct: true
    explain: SQLite is the stricter of the two about keys and the friendlier about the empty case, which is the one place in this lesson it is friendlier than either of the others. MySQL coerces a number key to a string exactly as the Postgres builder does, and returns null for the empty aggregate exactly as Postgres does.
  - text: Both engines return an empty array for an aggregate over no rows
    why: MySQL returns null, like Postgres.
  - text: Neither engine has an object aggregate
    why: Both have one, under different names.
  - text: SQLite sorts the keys of a built object
    why: It keeps them in the order given, and keeps duplicates too, which is the text behaviour rather than the document one.
```
```task
id: p-bj-converting
title: "One document per row"
folder: /home/learner/lab/json-converting
timeout: 300
setup: |
  mkdir -p /home/learner/lab/json-converting
  cd /home/learner/lab/json-converting
  rm -f values.txt rows.txt arrays.txt names.txt
  psql -w -q -d learner -c "drop table if exists ba_t1 cascade" -c "drop type if exists ba_point cascade" > /dev/null 2>&1
  psql -w -q -d learner -c "create type ba_point as (x int, y int)" -c "create table ba_t1 (id int primary key, name text, score int, tags text[])" -c "insert into ba_t1 values (1, 'one', 10, '{a,b}'), (2, 'two', 20, '{c}'), (3, 'three', null, null)" > /dev/null
goal: |
  A table of three rows with an array column and a null, and a composite
  type, are already in the database. Turn values, rows and arrays into documents
  with the conversion functions, and choose the key names.

  1. `values.txt` -- the scalars, the types with no JSON equivalent, and a null
     converted beside a null built in
  2. `rows.txt` -- an anonymous row, a named composite, a table row, the older
     function for the same row with the argument only it has, and one document
     per row
  3. `arrays.txt` -- arrays at two depths, and an array column read back out of a
     row for the row that has one and the row that does not
  4. `names.txt` -- the column names as they are, the key names chosen in a
     subquery, a stripped document, and nothing left behind
hints:
  - 'The conversion functions are to_json and to_jsonb, and a table alias is a composite value.'
  - 'The older row function takes a second argument no other one takes.'
  - 'A subquery with column aliases is a row type whose column names are those aliases.'
  - 'jsonb_typeof tells you what a value inside a document is, including when it is the JSON null.'
solution: |
  cd /home/learner/lab/json-converting
  rm -f values.txt rows.txt arrays.txt names.txt
  echo "scalars:" >> values.txt
  psql -w -d learner -tA -F '|' -c "select to_json(42) as a_number, to_json('x'::text) as a_string, to_json(true) as a_boolean, to_json(null::int) is null as a_sql_null" >> values.txt
  echo "types with no equivalent:" >> values.txt
  psql -w -d learner -tA -F '|' -c "select to_jsonb('2026-01-02'::date) as a_date, to_jsonb('2026-01-02 03:04:05'::timestamp) as a_timestamp, to_jsonb(3.10::numeric) as a_numeric" >> values.txt
  echo "a null converted against a null built in:" >> values.txt
  psql -w -d learner -tA -F '|' -c "select to_jsonb(null::int) is null as converted_is_a_sql_null, jsonb_build_array(null) as built_has_a_json_null" >> values.txt
  echo "an anonymous row:" >> rows.txt
  psql -w -d learner -tAc "select to_jsonb(row(1, 'a'))" >> rows.txt
  echo "a named composite:" >> rows.txt
  psql -w -d learner -tAc "select to_jsonb(row(1, 2)::ba_point)" >> rows.txt
  echo "a table row:" >> rows.txt
  psql -w -d learner -tAc "select to_jsonb(t) from ba_t1 t where id = 1" >> rows.txt
  echo "the older function for the same row:" >> rows.txt
  psql -w -d learner -tAc "select row_to_json(t) from ba_t1 t where id = 1" >> rows.txt
  echo "and the argument only it has:" >> rows.txt
  psql -w -d learner -c "select row_to_json(t, true) from ba_t1 t where id = 1" >> rows.txt
  echo "one document per row:" >> rows.txt
  psql -w -d learner -tAc "select to_jsonb(t) from ba_t1 t order by t.id" >> rows.txt
  echo "arrays at two depths:" >> arrays.txt
  psql -w -d learner -tA -F '|' -c "select to_jsonb(array[1, 2, 3]) as ints, to_jsonb(array['a', 'b']) as texts, to_jsonb(array[array[1, 2], array[3, 4]]) as nested" >> arrays.txt
  echo "an array column in a row:" >> arrays.txt
  psql -w -d learner -tA -F '|' -c "select to_jsonb(t) -> 'tags' as the_array, jsonb_typeof(to_jsonb(t) -> 'tags') as its_type from ba_t1 t where id = 1" >> arrays.txt
  echo "the row that has no array:" >> arrays.txt
  psql -w -d learner -tA -F '|' -c "select to_jsonb(t) -> 'tags' as the_array, jsonb_typeof(to_jsonb(t) -> 'tags') as its_type from ba_t1 t where id = 3" >> arrays.txt
  echo "the column names as they are:" >> names.txt
  psql -w -d learner -tAc "select to_jsonb(t) from ba_t1 t where id = 2" >> names.txt
  echo "the key names chosen in a subquery:" >> names.txt
  psql -w -d learner -tAc "select to_jsonb(x) from (select id as the_id, upper(name) as shouted, score * 2 as doubled from ba_t1 where id = 2) x" >> names.txt
  echo "a document with the null key dropped:" >> names.txt
  psql -w -d learner -tAc "select jsonb_strip_nulls(to_jsonb(t)) from ba_t1 t where id = 3" >> names.txt
  psql -w -q -d learner -c "drop table ba_t1" -c "drop type ba_point" > /dev/null
  echo "what is left:" >> names.txt
  psql -w -d learner -tA -F '|' -c "select (select count(*) from pg_class where relname like 'ba#_%' escape '#') as lab_relations, (select count(*) from pg_type where typname like 'ba#_%' escape '#') as lab_types" >> names.txt
checks:
  - name: "converting one value"
    run: cd /home/learner/lab/json-converting && test -s values.txt && cat values.txt
    expect: |
      scalars:
      42|"x"|true|t
      types with no equivalent:
      "2026-01-02"|"2026-01-02T03:04:05"|3.10
      a null converted against a null built in:
      t|[null]
  - name: "converting a row"
    run: cd /home/learner/lab/json-converting && test -s rows.txt && cat rows.txt
    expect: |
      an anonymous row:
      {"f1": 1, "f2": "a"}
      a named composite:
      {"x": 1, "y": 2}
      a table row:
      {"id": 1, "name": "one", "tags": ["a", "b"], "score": 10}
      the older function for the same row:
      {"id":1,"name":"one","score":10,"tags":["a","b"]}
      and the argument only it has:
          row_to_json     
      --------------------
       {"id":1,          +
        "name":"one",    +
        "score":10,      +
        "tags":["a","b"]}
      (1 row)

      one document per row:
      {"id": 1, "name": "one", "tags": ["a", "b"], "score": 10}
      {"id": 2, "name": "two", "tags": ["c"], "score": 20}
      {"id": 3, "name": "three", "tags": null, "score": null}
  - name: "converting an array"
    run: cd /home/learner/lab/json-converting && test -s arrays.txt && cat arrays.txt
    expect: |
      arrays at two depths:
      [1, 2, 3]|["a", "b"]|[[1, 2], [3, 4]]
      an array column in a row:
      ["a", "b"]|array
      the row that has no array:
      null|null
  - name: "choosing the key names"
    run: cd /home/learner/lab/json-converting && test -s names.txt && cat names.txt
    expect: |
      the column names as they are:
      {"id": 2, "name": "two", "tags": ["c"], "score": 20}
      the key names chosen in a subquery:
      {"the_id": 2, "doubled": 40, "shouted": "TWO"}
      a document with the null key dropped:
      {"id": 3, "name": "three"}
      what is left:
      0|0
```

```task
id: p-bj-building
title: "Building and aggregating"
folder: /home/learner/lab/json-building
timeout: 300
setup: |
  mkdir -p /home/learner/lab/json-building
  cd /home/learner/lab/json-building
  rm -f built.txt refused.txt nested.txt folded.txt
  psql -w -q -d learner -c "drop table if exists bb_t1 cascade" -c "drop type if exists bb_point cascade" > /dev/null 2>&1
  psql -w -q -d learner -c "create type bb_point as (x int, y int)" -c "create table bb_t1 (id int primary key, name text, score int)" -c "insert into bb_t1 values (1, 'one', 10), (2, 'two', 20), (3, 'three', null)" > /dev/null
goal: |
  A table of three rows and a composite type are already in the database.
  Build objects and arrays from arguments, collect every refusal, make the
  nesting mistake on purpose, then fold the rows into one document.

  1. `built.txt` -- the same pairs in both spellings, the order given, a key given
     twice, an array and no arguments at all, and the builder that takes arrays
  2. `refused.txt` -- the five refusals, and the one key that is coerced rather
     than refused
  3. `nested.txt` -- a document inside a document and the same one as text, the
     cast that fixes it, an array and a composite as values, a null value and the
     stripped document, and the two standard defaults
  4. `folded.txt` -- the aggregates with an order, a null, a filter, a distinct,
     no rows at all, the object form, the one that refuses a duplicate, whole
     rows, and nothing left behind
hints:
  - 'The two spellings print the colon differently, which is how to tell which one you called.'
  - 'The builder that takes text arrays accepts three shapes and all three behave the same way.'
  - 'A value handed over as text becomes a string, so cast it to the document type first.'
  - 'An aggregate over no rows returns null, so compare it with a coalesce.'
solution: |
  cd /home/learner/lab/json-building
  rm -f built.txt refused.txt nested.txt folded.txt
  echo "the same pairs in both spellings:" >> built.txt
  psql -w -d learner -tA -F '|' -c "select json_build_object('a', 1, 'b', 2) as as_json, jsonb_build_object('a', 1, 'b', 2) as as_jsonb" >> built.txt
  echo "the order given:" >> built.txt
  psql -w -d learner -tA -F '|' -c "select json_build_object('b', 1, 'a', 2) as json_order, jsonb_build_object('b', 1, 'a', 2) as jsonb_order" >> built.txt
  echo "a key given twice:" >> built.txt
  psql -w -d learner -tA -F '|' -c "select json_build_object('a', 1, 'a', 2) as json_duplicate, jsonb_build_object('a', 1, 'a', 2) as jsonb_duplicate" >> built.txt
  echo "an array, and no arguments at all:" >> built.txt
  psql -w -d learner -tA -F '|' -c "select json_build_array(1, 'a', true, null) as mixed, jsonb_build_array() as empty" >> built.txt
  echo "the builder that takes arrays:" >> built.txt
  psql -w -d learner -tA -F '|' -c "select json_object('{a, 1, b, 2}') as flat, json_object('{{a, 1}, {b, 2}}') as pairs, json_object('{a, b}', '{1, 2}') as two_arrays" >> built.txt
  echo "an odd number of arguments:" >> refused.txt
  psql -w -d learner -c "select jsonb_build_object('a')" >> refused.txt 2>&1
  echo "a key that is not text:" >> refused.txt
  psql -w -d learner -tAc "select jsonb_build_object(1, 'x', true, 'y')" >> refused.txt
  echo "a key that is null:" >> refused.txt
  psql -w -d learner -c "select jsonb_build_object(null, 1)" 2>&1 | head -2 >> refused.txt
  echo "a key that is a row:" >> refused.txt
  psql -w -d learner -c "select jsonb_build_object(row(1, 2), 'x')" 2>&1 | head -2 >> refused.txt
  echo "an odd number of array elements:" >> refused.txt
  psql -w -d learner -c "select json_object('{a, 1, b}')" 2>&1 | head -2 >> refused.txt
  echo "a duplicate the standard constructor refuses:" >> refused.txt
  psql -w -d learner -c "select json_object('a': 1, 'a': 2 with unique keys)" 2>&1 | head -2 >> refused.txt
  echo "a document inside a document, and the same one as text:" >> nested.txt
  psql -w -d learner -tA -F '|' -c "select jsonb_build_object('inner', jsonb_build_object('x', 1)) as nested, jsonb_build_object('inner', jsonb_build_object('x', 1)::text) as double_encoded" >> nested.txt
  echo "the text cast back to a document:" >> nested.txt
  psql -w -d learner -tAc "select jsonb_build_object('inner', (jsonb_build_object('x', 1)::text)::jsonb)" >> nested.txt
  echo "an array and a composite as values:" >> nested.txt
  psql -w -d learner -tAc "select jsonb_build_object('tags', array['a', 'b'], 'point', row(1, 2)::bb_point)" >> nested.txt
  echo "a null value, and the same document stripped:" >> nested.txt
  psql -w -d learner -tA -F '|' -c "select jsonb_build_object('a', null) as a_null_value, jsonb_strip_nulls(jsonb_build_object('a', null, 'b', 1)) as stripped" >> nested.txt
  echo "the standard constructors and their defaults:" >> nested.txt
  psql -w -d learner -tA -F '|' -c "select json_object('a': null) as object_keeps_it, json_array(1, null) as array_drops_it" >> nested.txt
  echo "three rows into one array:" >> folded.txt
  psql -w -d learner -tAc "select jsonb_agg(name) from bb_t1" >> folded.txt
  echo "in an order of its own:" >> folded.txt
  psql -w -d learner -tAc "select jsonb_agg(name order by name desc) from bb_t1" >> folded.txt
  echo "a null among the values, and the strict spelling:" >> folded.txt
  psql -w -d learner -tA -F '|' -c "select jsonb_agg(score) as with_the_null, jsonb_agg_strict(score) as without_it from bb_t1" >> folded.txt
  echo "a filter and a distinct:" >> folded.txt
  psql -w -d learner -tA -F '|' -c "select jsonb_agg(name) filter (where score is not null) as only_scored, jsonb_agg(distinct name) as a_sorted_set from bb_t1" >> folded.txt
  echo "over no rows at all:" >> folded.txt
  psql -w -d learner -tA -F '|' -c "select jsonb_agg(name) is null as empty_is_null, coalesce(jsonb_agg(name), '[]') as with_a_default from bb_t1 where false" >> folded.txt
  echo "the object form, and the one that refuses a duplicate:" >> folded.txt
  psql -w -d learner -tA -F '|' -c "select jsonb_object_agg(name, score) as with_the_null, jsonb_object_agg_strict(name, score) as without_it from bb_t1" >> folded.txt
  psql -w -d learner -c "select jsonb_object_agg_unique('k', name) from bb_t1" 2>&1 | head -2 >> folded.txt
  echo "whole rows:" >> folded.txt
  psql -w -d learner -tAc "select jsonb_agg(t order by t.id) from bb_t1 t" >> folded.txt
  psql -w -q -d learner -c "drop table bb_t1" -c "drop type bb_point" > /dev/null
  echo "what is left:" >> folded.txt
  psql -w -d learner -tA -F '|' -c "select (select count(*) from pg_class where relname like 'bb#_%' escape '#') as lab_relations, (select count(*) from pg_type where typname like 'bb#_%' escape '#') as lab_types" >> folded.txt
checks:
  - name: "building an object and an array"
    run: cd /home/learner/lab/json-building && test -s built.txt && cat built.txt
    expect: |
      the same pairs in both spellings:
      {"a" : 1, "b" : 2}|{"a": 1, "b": 2}
      the order given:
      {"b" : 1, "a" : 2}|{"a": 2, "b": 1}
      a key given twice:
      {"a" : 1, "a" : 2}|{"a": 2}
      an array, and no arguments at all:
      [1, "a", true, null]|[]
      the builder that takes arrays:
      {"a" : "1", "b" : "2"}|{"a" : "1", "b" : "2"}|{"a" : "1", "b" : "2"}
  - name: "every refusal"
    run: cd /home/learner/lab/json-building && test -s refused.txt && cat refused.txt
    expect: |
      an odd number of arguments:
      ERROR:  argument list must have even number of elements
      HINT:  The arguments of jsonb_build_object() must consist of alternating keys and values.
      a key that is not text:
      {"1": "x", "true": "y"}
      a key that is null:
      ERROR:  argument 1: key must not be null
      a key that is a row:
      ERROR:  key value must be scalar, not array, composite, or json
      an odd number of array elements:
      ERROR:  array must have even number of elements
      a duplicate the standard constructor refuses:
      ERROR:  duplicate JSON object key value: "a"
  - name: "nesting, and the mistake"
    run: cd /home/learner/lab/json-building && test -s nested.txt && cat nested.txt
    expect: |
      a document inside a document, and the same one as text:
      {"inner": {"x": 1}}|{"inner": "{\"x\": 1}"}
      the text cast back to a document:
      {"inner": {"x": 1}}
      an array and a composite as values:
      {"tags": ["a", "b"], "point": {"x": 1, "y": 2}}
      a null value, and the same document stripped:
      {"a": null}|{"b": 1}
      the standard constructors and their defaults:
      {"a" : null}|[1]
  - name: "folding rows into one document"
    run: cd /home/learner/lab/json-building && test -s folded.txt && cat folded.txt
    expect: |
      three rows into one array:
      ["one", "two", "three"]
      in an order of its own:
      ["two", "three", "one"]
      a null among the values, and the strict spelling:
      [10, 20, null]|[10, 20]
      a filter and a distinct:
      ["one", "two"]|["one", "three", "two"]
      over no rows at all:
      t|[]
      the object form, and the one that refuses a duplicate:
      {"one": 10, "two": 20, "three": null}|{"one": 10, "two": 20}
      ERROR:  duplicate JSON object key value
      whole rows:
      [{"id": 1, "name": "one", "score": 10}, {"id": 2, "name": "two", "score": 20}, {"id": 3, "name": "three", "score": null}]
      what is left:
      0|0
```

```task
id: p-bj-nesting
title: "A nested document, and the other two engines"
folder: /home/learner/lab/json-nesting
timeout: 300
setup: |
  mkdir -p /home/learner/lab/json-nesting
  cd /home/learner/lab/json-nesting
  rm -f shapes.txt trap.txt standard.txt engines.txt bc.db
  psql -w -q -d learner -c "drop table if exists bc_t1, bc_t2 cascade" > /dev/null 2>&1
  psql -w -q -d learner -c "create table bc_t1 (id int primary key, name text)" -c "insert into bc_t1 values (1, 'one'), (2, 'two'), (3, 'three')" -c "create table bc_t2 (id int primary key, parent int, note text)" -c "insert into bc_t2 values (1, 1, 'first'), (2, 1, 'second'), (3, 2, 'third')" > /dev/null
  mysql learner -e "drop table if exists bc_t1; create table bc_t1 (id int primary key, name varchar(8), score int); insert into bc_t1 values (1, 'one', 10), (2, 'two', 20), (3, 'three', null)" > /dev/null 2>&1
goal: |
  A parent table of three rows and a child table of three rows are in the
  database, with the third parent having no children. Build the parent with its
  children three ways, then prove what the obvious fourth way does, then ask the
  other two engines.

  1. `shapes.txt` -- the correlated subquery, the parent with no children, the
     lateral join, and all of them in one document
  2. `trap.txt` -- the spelling that looks simplest, what the join handed the
     aggregate, the same query with a filter, and the inner join instead
  3. `standard.txt` -- the standard constructors with the type they return, the
     two defaults for a null, both spelled out, an array from a query, the
     standard aggregates and what the catalogue has for them
  4. `engines.txt` -- the same two shapes in MySQL and in SQLite with their
     duplicate keys, the nesting mistake, their aggregates and empty cases, and
     nothing left behind in any of the three
hints:
  - 'The coalesce goes round the aggregate, because the aggregate is the thing that runs over no rows.'
  - 'Select the raw join for the childless parent to see the row the aggregate was handed.'
  - 'One of the two standard constructors keeps a null and the other drops it.'
  - 'SQLite has no type to cast to, so it marks a text value as a document with a function instead.'
solution: |
  cd /home/learner/lab/json-nesting
  rm -f shapes.txt trap.txt standard.txt engines.txt bc.db
  echo "a parent with its children, as a correlated subquery:" >> shapes.txt
  psql -w -d learner -tAc "select jsonb_pretty(jsonb_build_object('id', p.id, 'name', p.name, 'notes', (select coalesce(jsonb_agg(c.note order by c.id), '[]') from bc_t2 c where c.parent = p.id))) from bc_t1 p where p.id = 1" >> shapes.txt
  echo "the parent with no children:" >> shapes.txt
  psql -w -d learner -tAc "select jsonb_build_object('id', p.id, 'notes', (select coalesce(jsonb_agg(c.note order by c.id), '[]') from bc_t2 c where c.parent = p.id)) from bc_t1 p where p.id = 3" >> shapes.txt
  echo "the same thing as a lateral join:" >> shapes.txt
  psql -w -d learner -tAc "select jsonb_build_object('id', p.id, 'notes', coalesce(n.notes, '[]')) from bc_t1 p left join lateral (select jsonb_agg(c.note order by c.id) as notes from bc_t2 c where c.parent = p.id) n on true order by p.id" >> shapes.txt
  echo "all of them in one document:" >> shapes.txt
  psql -w -d learner -tAc "select jsonb_agg(d order by d ->> 'id') from (select jsonb_build_object('id', p.id, 'notes', (select coalesce(jsonb_agg(c.note order by c.id), '[]') from bc_t2 c where c.parent = p.id)) as d from bc_t1 p) s" >> shapes.txt
  echo "the spelling that looks simplest:" >> trap.txt
  psql -w -d learner -tA -F '|' -c "select p.id, jsonb_agg(c.note) as the_trap from bc_t1 p left join bc_t2 c on c.parent = p.id group by p.id order by p.id" >> trap.txt
  echo "what the join handed the aggregate:" >> trap.txt
  psql -w -d learner -tA -F '|' -c "select p.id, c.id as child_id, c.note from bc_t1 p left join bc_t2 c on c.parent = p.id where p.id = 3" >> trap.txt
  echo "the same query with a filter:" >> trap.txt
  psql -w -d learner -tA -F '|' -c "select p.id, coalesce(jsonb_agg(c.note order by c.id) filter (where c.id is not null), '[]') as fixed from bc_t1 p left join bc_t2 c on c.parent = p.id group by p.id order by p.id" >> trap.txt
  echo "and with an inner join instead:" >> trap.txt
  psql -w -d learner -tA -F '|' -c "select p.id, jsonb_agg(c.note order by c.id) as a_different_wrong_answer from bc_t1 p join bc_t2 c on c.parent = p.id group by p.id order by p.id" >> trap.txt
  echo "the object constructor, and the type it returns:" >> standard.txt
  psql -w -d learner -tA -F '|' -c "select json_object('a': 1, 'b': 2) as the_standard_spelling, json_object('a' value 1 returning jsonb) as returning_jsonb" >> standard.txt
  echo "the two defaults for a null:" >> standard.txt
  psql -w -d learner -tA -F '|' -c "select json_object('a': null) as object_keeps_it, json_array(1, 'a', null) as array_drops_it" >> standard.txt
  echo "both of them spelled out:" >> standard.txt
  psql -w -d learner -tA -F '|' -c "select json_object('a': null absent on null) as absent, json_array(1, 'a', null null on null) as kept" >> standard.txt
  echo "an array from a query:" >> standard.txt
  psql -w -d learner -tAc "select json_array(select name from bc_t1 order by id)" >> standard.txt
  echo "the standard aggregates:" >> standard.txt
  psql -w -d learner -tA -F '|' -c "select json_arrayagg(name order by id) as an_array, json_objectagg(name: id) as an_object from bc_t1" >> standard.txt
  echo "and what the catalogue has for them:" >> standard.txt
  psql -w -d learner -tAc "select count(*) from pg_proc where proname in ('json_arrayagg', 'json_objectagg')" >> standard.txt
  echo "MySQL builds the same two shapes:" >> engines.txt
  mysql learner -e "select json_object('a', 1, 'b', 2) as built, json_array(1, 'a', true, null) as an_array, json_object('a', 1, 'a', 2) as duplicate_key, json_object(1, 'x') as a_number_key" >> engines.txt
  echo "the nesting mistake, in the same form:" >> engines.txt
  mysql learner --raw -e "select json_object('a', json_object('b', 1)) as nested, json_object('a', '{\"b\": 1}') as double_encoded" >> engines.txt
  echo "its aggregates, and the empty case:" >> engines.txt
  mysql learner -e "select json_arrayagg(name) as names, json_objectagg(name, score) as scores from bc_t1" >> engines.txt
  mysql learner -e "select json_arrayagg(name) as over_nothing from bc_t1 where false" >> engines.txt
  echo "SQLite builds them as functions over text:" >> engines.txt
  sqlite3 -table bc.db "create table bc_t1 (id integer primary key, name text, score int); insert into bc_t1 values (1, 'one', 10), (2, 'two', 20), (3, 'three', null); select json_object('a', 1, 'b', 2) as built, json_array(1, 'a', null) as an_array, json_object('a', 1, 'a', 2) as duplicate_key" >> engines.txt
  echo "the mistake and the fix:" >> engines.txt
  sqlite3 -table bc.db "select json_object('a', '{\"b\": 1}') as double_encoded, json_object('a', json('{\"b\": 1}')) as wrapped" >> engines.txt
  echo "its aggregates, and the empty case:" >> engines.txt
  sqlite3 -table bc.db "select json_group_array(name) as names, json_group_object(name, score) as scores from bc_t1" >> engines.txt
  sqlite3 -table bc.db "select json_group_array(name) as over_nothing from bc_t1 where 0" >> engines.txt
  echo "and a key that is not text:" >> engines.txt
  sqlite3 bc.db "select json_object(1, 'x')" >> engines.txt 2>&1
  psql -w -q -d learner -c "drop table bc_t1, bc_t2" > /dev/null && mysql learner -e "drop table bc_t1" && rm -f bc.db
  echo "what is left:" >> engines.txt
  psql -w -d learner -tAc "select count(*) from pg_class where relname like 'bc#_%' escape '#'" >> engines.txt
  mysql learner -NB -e "select count(*) from information_schema.tables where table_schema = 'learner' and table_name like 'bc#_%' escape '#'" >> engines.txt
  ls bc.db 2>/dev/null | wc -l >> engines.txt
checks:
  - name: "three shapes for one document"
    run: cd /home/learner/lab/json-nesting && test -s shapes.txt && cat shapes.txt
    expect: |
      a parent with its children, as a correlated subquery:
      {
          "id": 1,
          "name": "one",
          "notes": [
              "first",
              "second"
          ]
      }
      the parent with no children:
      {"id": 3, "notes": []}
      the same thing as a lateral join:
      {"id": 1, "notes": ["first", "second"]}
      {"id": 2, "notes": ["third"]}
      {"id": 3, "notes": []}
      all of them in one document:
      [{"id": 1, "notes": ["first", "second"]}, {"id": 2, "notes": ["third"]}, {"id": 3, "notes": []}]
  - name: "the left join trap"
    run: cd /home/learner/lab/json-nesting && test -s trap.txt && cat trap.txt
    expect: |
      the spelling that looks simplest:
      1|["first", "second"]
      2|["third"]
      3|[null]
      what the join handed the aggregate:
      3||
      the same query with a filter:
      1|["first", "second"]
      2|["third"]
      3|[]
      and with an inner join instead:
      1|["first", "second"]
      2|["third"]
  - name: "the standard spelling"
    run: cd /home/learner/lab/json-nesting && test -s standard.txt && cat standard.txt
    expect: |
      the object constructor, and the type it returns:
      {"a" : 1, "b" : 2}|{"a": 1}
      the two defaults for a null:
      {"a" : null}|[1, "a"]
      both of them spelled out:
      {}|[1, "a", null]
      an array from a query:
      ["one", "two", "three"]
      the standard aggregates:
      ["one", "two", "three"]|{ "one" : 1, "two" : 2, "three" : 3 }
      and what the catalogue has for them:
      0
  - name: "the other two engines"
    run: cd /home/learner/lab/json-nesting && test -s engines.txt && cat engines.txt
    expect: |
      MySQL builds the same two shapes:
      built	an_array	duplicate_key	a_number_key
      {"a": 1, "b": 2}	[1, "a", true, null]	{"a": 2}	{"1": "x"}
      the nesting mistake, in the same form:
      nested	double_encoded
      {"a": {"b": 1}}	{"a": "{\"b\": 1}"}
      its aggregates, and the empty case:
      names	scores
      ["one", "two", "three"]	{"one": 10, "two": 20, "three": null}
      over_nothing
      NULL
      SQLite builds them as functions over text:
      +---------------+--------------+---------------+
      |     built     |   an_array   | duplicate_key |
      +---------------+--------------+---------------+
      | {"a":1,"b":2} | [1,"a",null] | {"a":1,"a":2} |
      +---------------+--------------+---------------+
      the mistake and the fix:
      +--------------------+---------------+
      |   double_encoded   |    wrapped    |
      +--------------------+---------------+
      | {"a":"{\"b\": 1}"} | {"a":{"b":1}} |
      +--------------------+---------------+
      its aggregates, and the empty case:
      +-----------------------+----------------------------------+
      |         names         |              scores              |
      +-----------------------+----------------------------------+
      | ["one","two","three"] | {"one":10,"two":20,"three":null} |
      +-----------------------+----------------------------------+
      +--------------+
      | over_nothing |
      +--------------+
      | []           |
      +--------------+
      and a key that is not text:
      Error: stepping, json_object() labels must be TEXT
      what is left:
      0
      0
      0
```
