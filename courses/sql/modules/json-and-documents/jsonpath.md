---
id: jsonpath
title: "jsonpath"
summary: "The path language the SQL standard added, its two operators and five functions, the lax and strict modes, and the one mistake that makes a filter match every row."
minutes: 55
objectives:
  - "Write a path expression and say which of the two operators it belongs to"
  - "Filter inside a document with a filter expression rather than in the where clause"
  - "Say what lax mode does to a path and when strict mode raises"
  - "Pass a variable into a path, and read the value a path produces as rows"
  - "Choose between the operator style and the path style for a given question"
---

The operators in the previous lesson answer one question each. A path
expression answers a question that has a shape: which elements of this array
have a quantity over two, is there any item with this code, what is the name of
the document if its number is over five. Postgres has had that language since
version twelve, it came from the SQL standard, and it is a small language of
its own that happens to live inside a string.

There are two operators and five functions, and the single most expensive
mistake in the subject is giving one of the two operators the other one's kind
of argument, because one of those mistakes matches every row in the table and
says nothing at all. That is measured below before anything else is built on
top of it.

The lab is four documents with an array of objects in them, so that a filter
has something to filter. The first has two items, the second has one, the third
has an empty array, and the fourth has nothing but a name. Every reading is
taken against those four.

```console runnable
$ psql -w -d learner -tA -c "select id, doc from jp_t1 order by id"
1|{"n": 10, "meta": {"ok": true}, "name": "one", "items": [{"qty": 2, "sku": "a"}, {"qty": 5, "sku": "b"}]}
2|{"n": 9, "meta": {"ok": false}, "name": "two", "items": [{"qty": 1, "sku": "a"}]}
3|{"n": null, "meta": {"ok": true}, "name": "three", "items": []}
4|{"name": "four"}
```

## A path is a type

The string in a path expression is not a string. It is a value of a type of its
own, and the server parses it when it is written.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select '$.a.b[0]'::jsonpath as printed_back, 'strict $.a'::jsonpath as with_a_mode, '$.a ? (@ > 1)'::jsonpath as with_a_filter, pg_typeof('$.a'::jsonpath) as the_type"
$."a"."b"[0]|strict $."a"|$."a"?(@ > 1)|jsonpath
```

The first column is the path printed back by the type's own output function,
which quotes every key name, so what comes back is not what was typed and is
the same path. The second shows that the mode is part of the value rather than
an argument beside it. The third shows a filter inside the value. The last
column names the type.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select oid, typname, typlen, typcategory, typinput::text as input_function from pg_type where typname = 'jsonpath'"
4072|jsonpath|-1|U|jsonpath_in
```

One row in the type catalogue, a variable length type with its own input
function, in the category for types that belong to no standard family. The same
three columns the two document types had in the first lesson of this module.

```console runnable
$ psql -w -d learner -c "select '$.'::jsonpath"
ERROR:  syntax error at end of jsonpath input
LINE 1: select '$.'::jsonpath
               ^
```

A path that is not a path is a parse error at the point the value is made, not
at the point it is used, which means a mistake in a path written as a literal
is found when the statement is parsed. That is the one advantage the type has
over passing the path as text.

## The two operators

```console runnable
$ psql -w -d learner -tA -F '|' -c "select id, doc @? '$.n' as path_matched, doc @@ '$.n > 5' as predicate_true from jp_t1 order by id"
1|t|t
2|t|t
3|t|f
4|f|f
```

The first operator takes a path and asks whether it matched anything. The
second takes a predicate and asks whether it is true. The first is false only
for the fourth document, which has no such key. The second is false for the
third document, whose value is the JSON null, and for the fourth, which has no
value to compare.

## Each operator given the other one's argument

This is the part to read twice.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select id, doc @? '$.n > 100' as a_predicate_given_to_the_first, doc @? '$.n ? (@ > 100)' as the_right_spelling from jp_t1 order by id"
1|t|f
2|t|f
3|t|f
4|t|f
```

The first column is a predicate handed to the operator that wants a path, and
it is true for every document in the table, including the one that has no such
key at all. Nothing is broken: a predicate is a perfectly good path expression
that produces one item, and that item is the answer true or false. The operator
asked whether anything was produced, something was, and the answer is yes. The
second column is the same question spelled as a path with a filter, and it is
false for all four, which is the correct answer.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select id, (doc @@ '$.n') is null as a_path_given_to_the_second, doc @@ '$.n > 5' as a_predicate_given_to_it from jp_t1 order by id"
1|t|t
2|t|t
3|t|f
4|t|f
```

The mistake the other way round is harmless by comparison. A path handed to the
operator that wants a predicate gives a SQL null, because the item it produced
was a number rather than a boolean and there is nothing to report. The first
column is testing that for null, so true means the operator returned nothing
useful.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select jsonb_path_query_array(doc, '$.n > 5') as the_true_one, jsonb_path_query_array(doc, '$.n > 100') as the_false_one, jsonb_path_query_array(doc, '$.nope > 5') as the_unknown_one from jp_t1 where id = 1"
[true]|[false]|[false]
```

Here is why. A predicate used as a path expression produces exactly one item in
all three cases: the true one, the false one, and the one whose key does not
exist, which comes back as false. One item in every case is one item the first
operator will call a match. So a filter written as a predicate and handed to
that operator is a filter that matches every row, and the query that uses it
returns the whole table and looks like it worked.

## The five functions

The operators are shorthand. The functions take the same two arguments and two
more.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select jsonb_path_exists(doc, '$.n') as path_exists, jsonb_path_match(doc, '$.n > 5') as path_match, jsonb_path_query_array(doc, '$.items[*].sku') as query_array, jsonb_path_query_first(doc, '$.items[*].sku') as query_first from jp_t1 where id = 1"
t|t|["a", "b"]|"a"
```

The first two are the function forms of the two operators. The third collects
everything the path produced into an array, and the fourth returns the first
item and nothing else. Those two are the pair worth knowing, because a path
expression generally produces a sequence rather than a value, and those are the
two ways of making a sequence into one value.

```console runnable
$ psql -w -d learner -tA -c "select jsonb_path_query(doc, '$.items[*].sku') from jp_t1 where id = 1"
"a"
"b"
```

The fifth returns the sequence as rows, which is what it really is. Two items
means two rows.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select id, jsonb_path_query_first(doc, '$.items[*].sku') is null as first_is_null, jsonb_path_query_array(doc, '$.items[*].sku') as the_array from jp_t1 order by id"
1|f|["a", "b"]
2|f|["a"]
3|t|[]
4|t|[]
```

The empty case separates the two collectors. For the two documents with nothing
to find, the first item is a SQL null and the array is an empty array, which is
the same difference the aggregates had in the previous lesson. Neither of them
raises, and neither of them is the other.

## The path language

A path is a sequence of steps from the root.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select jsonb_path_query_array(doc, '$.*') as every_value, jsonb_path_query_array(doc, '$.items[*]') as every_item, jsonb_path_query_array(doc, '$.items[0]') as the_first_item from jp_t1 where id = 1"
[10, {"ok": true}, "one", [{"qty": 2, "sku": "a"}, {"qty": 5, "sku": "b"}]]|[{"qty": 2, "sku": "a"}, {"qty": 5, "sku": "b"}]|[{"qty": 2, "sku": "a"}]
```

A dot and a star takes every value of an object. A star in brackets takes every
element of an array. A number in brackets takes one element. The root is the
whole document, and the keys come out in the order the document stores them,
which is sorted by length and then by bytes.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select jsonb_path_query_array(doc, '$.items[0 to 1].qty') as a_range, jsonb_path_query_array(doc, '$.items[last].sku') as the_last, jsonb_path_query_array(doc, '$.**.qty') as every_depth from jp_t1 where id = 1"
[2, 5]|["b"]|[2, 5, 2, 5]
```

A range in brackets takes a slice. The word last in brackets is the last
element, which is how to read the most recent entry without knowing how many
there are. Two stars is a recursive descent, and the last column shows what
that costs: the quantity is found twice for each item, once through the array
and once through the element, so a recursive path produces duplicates and it is
the caller's job to know that.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select jsonb_path_query_array(doc, '$.**{1}') as one_level_down, jsonb_path_query_array(doc, '$.keyvalue()') as as_pairs from jp_t1 where id = 4"
["four"]|[{"id": 0, "key": "name", "value": "four"}]
```

The recursive step takes a depth in braces, so one level down from the fourth
document is its one value. The pair method turns an object into one item per
key with three fields, where the identifier is derived from where the object
sits inside the stored document and is not something to depend on.

## Filters

A filter is a question in brackets after a step, and inside it the at sign is
the item being tested.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select jsonb_path_query_array(doc, '$.items[*] ? (@.qty > 2)') as over_two, jsonb_path_query_array(doc, '$.items[*] ? (@.sku == \"a\").qty') as the_quantity_for_a, jsonb_path_query_array(doc, '$.items[*] ? (@.qty >= 2 && @.sku == \"a\")') as both_conditions from jp_t1 where id = 1"
[{"qty": 5, "sku": "b"}]|[2]|[{"qty": 2, "sku": "a"}]
```

The first finds the items whose quantity is over two, as whole items. The
second filters on one field and then takes another field of the items that
passed, which is the shape most real paths have. The third puts two conditions
together with the and operator, which is written as two ampersands rather than
as a word.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select id, doc @? '$.items[*] ? (@.qty > 2)' as has_a_big_item, doc @? '$.items[*] ? (@.sku == \"b\")' as has_that_sku from jp_t1 order by id"
1|t|t
2|f|f
3|f|f
4|f|f
```

The same filters as a question about the document, which is what the first
operator is for. One document has an item over two and one has that code, and
the empty array and the missing array both answer false rather than raising.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select jsonb_path_query_array(doc, '$.items[*] ? (@.qty != 2).qty') as not_two, jsonb_path_query_array(doc, '$.items[*] ? (!(@.qty > 2)).qty') as negated, jsonb_path_query_array(doc, '$.items[*] ? (@.qty > 10 || @.sku == \"b\").sku') as either_condition from jp_t1 where id = 1"
[5]|[2]|["b"]
```

Not equal is written with a bang and an equals, negation is a bang in front of
a bracketed condition, and or is two bars. The negation is the one to be careful
with, since in a language where a comparison can be unknown, the negation of
unknown is unknown rather than true.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select jsonb_path_query_array(doc, '$.items[*] ? (exists (@.sku)).sku') as the_key_is_there, jsonb_path_query_array(doc, '$ ? (@.name starts with \"o\").name') as starts_with, jsonb_path_query_array(doc, '$ ? (@.name like_regex \"^O\" flag \"i\").name') as a_regex_with_a_flag from jp_t1 where id = 1"
["a", "b"]|["one"]|["one"]
```

Three more things a filter can ask. The first tests whether a key is present at
all, which is the path language's version of the existence operator. The second
is a prefix test on a string. The third is a regular expression with flags, and
the flag for ignoring case is why the capital letter matched a lower case name.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select jsonb_path_query_array(doc, '$.items[*] ? (@.sku like_regex \"^[ab]\$\").sku') as a_regex_with_no_flag, jsonb_path_query_array(doc, '$.items[*].qty.type()') as the_types from jp_t1 where id = 1"
["a", "b"]|["number", "number"]
```

A regular expression needs no flag argument, and the second column is a method
call in a path, which is the subject of a section further down.

## A comparison over a sequence

A comparison whose left side produces several items is not a comparison of
every item. It is a question about whether any of them satisfies it.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select jsonb_path_match(doc, '$.items[*].qty > 1') as any_over_one, jsonb_path_match(doc, '$.items[*].qty > 4') as any_over_four, jsonb_path_match(doc, '$.items[*].qty > 10') as any_over_ten, jsonb_path_match(doc, '$.items[*].qty < 3') as any_under_three from jp_t1 where id = 1"
t|t|f|t
```

The array holds two and five. Any over one is true, any over four is true, any
over ten is false, and any under three is true. The last two together are the
proof: the same sequence satisfies both a greater than and a less than, which no
single value does. The comparison is existential.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select id, doc @@ '$.items[*].qty > 4' as reads_as_every_item, doc @? '$.items[*] ? (@.qty > 4)' as the_honest_spelling from jp_t1 order by id"
1|t|t
2|f|f
3|f|f
4|f|f
```

Which makes the second column the honest spelling of the question. The first
column reads as though it asks about every item and asks about any item, and
for these four documents it happens to give the same answer, which is exactly
what makes it dangerous.

## A filter on the whole document

The root can be filtered too, and then the path is a query over documents rather
than inside one.

```console runnable
$ psql -w -d learner -tA -c "select jsonb_path_query(doc, '$ ? (@.n > 5)') from jp_t1 where id = 1"
{"n": 10, "meta": {"ok": true}, "name": "one", "items": [{"qty": 2, "sku": "a"}, {"qty": 5, "sku": "b"}]}
```

The filter on the root produced the root, so the whole document comes back when
the condition holds.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select id, jsonb_path_query_array(doc, '$ ? (@.n > 5).name') as named_if_big from jp_t1 order by id"
1|["one"]
2|["two"]
3|[]
4|[]
```

With a step after the filter it is a value from the documents that passed and an
empty array from the ones that did not. That is a complete query over a document
column written entirely in the path language, which is the point at which the
two styles stop looking alike.

## Rows out of a path

The set returning function belongs in a from clause.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select t.id, q.sku from jp_t1 t, jsonb_path_query(t.doc, '$.items[*].sku') as q(sku) order by t.id, q.sku"
1|"a"
1|"b"
2|"a"
```

One row per item, with the document's own key beside it. The alias names the
column, and the join is a comma, which is the old spelling of a lateral join
since the function mentions a column of the table to its left. See the module on
[[subqueries-ctes-and-sets]] for what that means in general.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select t.id, q.item from jp_t1 t cross join lateral jsonb_path_query(t.doc, '$.items[*] ? (@.qty > 1)') as q(item) order by t.id"
1|{"qty": 2, "sku": "a"}
1|{"qty": 5, "sku": "b"}
```

Written as a lateral join it is the same thing with the filter inside the path,
so only the items that passed become rows. Either spelling drops the documents
that produced nothing, which is the difference between this and a left join.

## Lax and strict

Every path has a mode, and the default is the forgiving one.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select jsonb_path_query_array(doc, '$.items.sku') as lax_unwraps_the_array, jsonb_path_query_array(doc, 'strict $.items[*].sku') as strict_wants_the_star from jp_t1 where id = 1"
["a", "b"]|["a", "b"]
```

In the default mode, a step into an array that is not written as an array step
is done anyway: the array is unwrapped and the step is applied to each element.
So the first column reaches the field without the star. In strict mode the star
is required, and with it the two modes agree.

```console runnable
$ psql -w -d learner -c "select jsonb_path_query_array(doc, 'strict $.items.sku') from jp_t1 where id = 1"
ERROR:  jsonpath member accessor can only be applied to an object
```

Without the star, strict mode raises, and the message is about the structure
rather than about the data. That is the whole of what strict mode is for: it
turns an assumption about the shape into an error instead of a silent answer.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select jsonb_path_query_array(doc, 'strict $.items.sku', '{}', true) as the_silent_version, jsonb_path_query_array(doc, '$.nope') as a_missing_key_in_lax from jp_t1 where id = 1"
[]|[]
```

The fourth argument silences it, which gives the empty result the forgiving mode
would have given. The second column is the forgiving mode meeting a key that is
not there, which is also an empty result.

```console runnable
$ psql -w -d learner -c "select jsonb_path_query_array(doc, 'strict $.nope') from jp_t1 where id = 1"
ERROR:  JSON object does not contain key "nope"
```

In strict mode the missing key is an error too, naming the key. So the choice
between the modes is the choice between a query that answers nothing when the
document is not the shape you thought and a query that tells you.

## Variables

A path can be parameterised, which is the only safe way to put a value from
outside into one.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select jsonb_path_query_array(doc, '$.items[*] ? (@.qty > \$min).qty', '{\"min\": 2}') as with_a_variable, jsonb_path_exists(doc, '$.items[*] ? (@.sku == \$s)', '{\"s\": \"b\"}') as another_one from jp_t1 where id = 1"
[5]|t
```

The third argument is a document whose keys are the variable names, and inside
the path a name after a dollar is a reference to one. Both spellings work, for a
number and for a string.

```console runnable
$ psql -w -d learner -c "select doc @? '$.items[*] ? (@.sku == \$s)' from jp_t1 where id = 1"
ERROR:  could not find jsonpath variable "s"
```

The operators cannot do this, because an operator takes two arguments and both
of them are used. The refusal names the variable it could not find, which is the
error to recognise when a path with a variable has been handed to an operator by
mistake.

## The item methods

A step can be a method call, and there are about a dozen of them.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select jsonb_path_query_array(doc, '$.n.type()') as the_type, jsonb_path_query_array(doc, '$.items.size()') as the_size, jsonb_path_query_array(doc, '$.n.double()') as as_a_double, jsonb_path_query_array(doc, '$.meta.keyvalue()') as as_pairs from jp_t1 where id = 1"
["number"]|[2]|[10]|[{"id": 60, "key": "ok", "value": true}]
```

The first names the shape of a value, in the same words the shape function uses.
The second is the length of an array. The third converts to a double. The fourth
turns an object into pairs. Each of them produces items, so each of them can be
followed by another step.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select jsonb_path_query_array(doc, '$.n.abs()') as absolute, jsonb_path_query_array(doc, '$.n.ceiling()') as rounded_up, jsonb_path_query_array(doc, '$.name.string()') as as_a_string, jsonb_path_query_array(doc, '$.meta.ok.boolean()') as as_a_boolean from jp_t1 where id = 1"
[10]|[10]|["one"]|[true]
```

Absolute value, rounding up, a string conversion and a boolean conversion. The
last two were added in version seventeen, which is worth knowing because a path
that uses them is a path that will not parse on an older server.

```console runnable
$ psql -w -d learner -c "select jsonb_path_query_array(doc, '$.name.double()') from jp_t1 where id = 1"
ERROR:  argument "one" of jsonpath item method .double() is invalid for type double precision
```

A method applied to a value it cannot convert raises, naming the value, the
method and the type it was trying to reach. The silent argument suppresses this
one too.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select jsonb_path_query_array('{\"d\": \"2026-01-02\"}', '$.d.datetime()') as a_date, jsonb_path_query_array('{\"n\": \"42\"}', '$.n.bigint()') as a_bigint, jsonb_path_query_array('{\"d\": \"02.01.2026\"}', '$.d.datetime(\"DD.MM.YYYY\")') as with_a_template"
["2026-01-02"]|[42]|["2026-01-02"]
```

A string that looks like a date becomes a date, a string that looks like a
number becomes one, and the date method takes a template when the string is not
in a format it recognises. Those are the methods that make a path able to
compare dates at all, since everything in a document is a string until a method
says otherwise.

## Arithmetic inside a path

```console runnable
$ psql -w -d learner -tA -F '|' -c "select jsonb_path_query_array(doc, '$.name.size()') as size_of_a_scalar, jsonb_path_query_array(doc, '$.n * 2') as doubled, jsonb_path_query_array(doc, '$.n + $.items[0].qty') as added, jsonb_path_query_array(doc, '($.n - 1) / 3') as divided from jp_t1 where id = 1"
[1]|[20]|[12]|[3.0000000000000000]
```

The length method applied to something that is not an array gives one in the
forgiving mode, which is the same unwrapping rule seen from the other side.
Then the arithmetic: a value times a number, two values from different parts of
the document added together, and a bracketed expression divided. The division
produced a numeric with its full scale, because division in a path is numeric
division rather than integer division.

```console runnable
$ psql -w -d learner -c "select jsonb_path_query_array(doc, '$.n / 0') from jp_t1 where id = 1"
ERROR:  division by zero
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select jsonb_path_query_array(doc, '$.n / 0', '{}', true) as divided_silently from jp_t1 where id = 1"
[]
```

Division by zero raises, and the silent argument turns it into no result. That
is the general shape of error handling in a path: either it raises or it
produces nothing, and the fourth argument chooses.

```console runnable
$ psql -w -d learner -c "select jsonb_path_query_array(doc, 'strict $.name[last]') from jp_t1 where id = 1"
ERROR:  jsonpath array accessor can only be applied to an array
```

An array step applied to something that is not an array is the other structural
error, which in the forgiving mode would have wrapped the scalar in an array of
one and answered.

## The pair of functions for time zones

Every function in this lesson has a twin whose name ends in tz, and the reason
is one error.

```console runnable
$ psql -w -d learner -c "select jsonb_path_query_array('{\"d\": \"2026-01-02T03:04:05+02:00\"}', '$.d.datetime() < \"2026-06-01\".datetime()')"
ERROR:  cannot convert value from date to timestamptz without time zone usage
HINT:  Use *_tz() function for time zone support.
```

Comparing a value that carries a zone offset against one that does not cannot
be done without knowing the session's time zone, and a function that depended
on the session time zone could not be immutable. So the plain function refuses,
and the hint names the family of functions that does it.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select jsonb_path_query_array_tz('{\"d\": \"2026-01-02T03:04:05+02:00\"}', '$.d.datetime() < \"2026-06-01\".datetime()') as with_the_other_function"
[true]
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select proname, provolatile from pg_proc where proname in ('jsonb_path_query_array', 'jsonb_path_query_array_tz') order by proname"
jsonb_path_query_array|i
jsonb_path_query_array_tz|s
```

The twin answers, and the volatility column says what it cost: the plain one is
immutable and can be used in an index on an expression, and the twin is stable
and cannot. That is the whole of the difference, and it is the reason there are
twelve functions rather than six.

## The same question in both styles

```console runnable
$ psql -w -d learner -tA -F '|' -c "select count(*) filter (where doc @> '{\"meta\": {\"ok\": true}}') as containment, count(*) filter (where doc @? '$.meta ? (@.ok == true)') as a_path, count(*) filter (where (doc -> 'meta' ->> 'ok')::boolean) as the_arrows from jp_t1 where doc ? 'meta'"
2|2|2
```

One question asked three ways over the documents that have the key: containment,
a path, and the two arrow operators with a cast. All three find the same two
documents. For a question of the form does this document have this exact pair,
all three are correct and containment is the shortest.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select count(*) filter (where doc -> 'items' @> '[{\"qty\": 5}]') as containment, count(*) filter (where doc @? '$.items[*] ? (@.qty == 5)') as a_path from jp_t1"
1|1
```

Asking about an element of an array is the same: containment can do it, since
the previous lesson showed that a partial object inside an array matches, and a
path can do it.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select count(*) filter (where doc @? '$.items[*] ? (@.qty > 2)') as greater_than_is_a_path_only, count(*) as documents from jp_t1"
1|4
```

And here is what containment cannot do. Greater than is not a question
containment can be given, because containment compares values for equality. A
path can, which is the reason the path language exists. Everything the previous
lesson did with one character, this lesson can do; the questions in this lesson
that use a comparison have no spelling in the previous one.

## What the catalogue has

```console runnable
$ psql -w -d learner -tA -F '|' -c "select proname, pronargs, provolatile, prorettype::regtype as returns, proretset as returns_a_set from pg_proc where proname like 'jsonb#_path%' escape '#' and pronamespace = 'pg_catalog'::regnamespace order by proname, pronargs"
jsonb_path_exists|4|i|boolean|f
jsonb_path_exists_opr|2|i|boolean|f
jsonb_path_exists_tz|4|s|boolean|f
jsonb_path_match|4|i|boolean|f
jsonb_path_match_opr|2|i|boolean|f
jsonb_path_match_tz|4|s|boolean|f
jsonb_path_query|4|i|jsonb|t
jsonb_path_query_array|4|i|jsonb|f
jsonb_path_query_array_tz|4|s|jsonb|f
jsonb_path_query_first|4|i|jsonb|f
jsonb_path_query_first_tz|4|s|jsonb|f
jsonb_path_query_tz|4|s|jsonb|t
```

Twelve rows, which is five functions plus the two that implement the operators,
in two families. The six with four arguments are the ones a query calls, taking
a document, a path, a variables document and the silent flag. The two whose
names end in opr take two arguments and exist only to be the operators. The six
whose names end in tz are stable and the other six are immutable. One of the
twelve returns a set, which is the one that produces rows.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select oprname, oprright::regtype as right_argument, oprcode::text as implemented_by from pg_operator where oprleft = 'jsonb'::regtype and oprname in ('@?', '@@') order by oprname"
@?|jsonpath|jsonb_path_exists_opr
@@|jsonpath|jsonb_path_match_opr
```

The two operators, each naming the function that implements it, each taking the
path type on the right. There is no operator form of the three functions that
return values, which is why those are always written as function calls.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select '$.items[*] ? (@.qty > 1)'::jsonpath::text as printed_back, length('$.items[*] ? (@.qty > 1)'::jsonpath::text) as printed_length, pg_column_size('$.items[*] ? (@.qty > 1)'::jsonpath) as bytes"
$."items"[*]?(@."qty" > 1)|26|108
```

A path value is twenty six characters printed back and a hundred and eight bytes
stored, which is the parse tree rather than the text. A path stored in a column
is therefore a parsed path, which is occasionally useful and is the only reason
to store one.

## The same reading in MySQL

MySQL has had paths since it had documents, and every function in the previous
lesson took one. What it does not have is the half of the language this lesson
is about.

```console runnable
$ mysql learner -e "select id, doc from jp_t1 order by id"
id	doc
1	{"n": 10, "meta": {"ok": true}, "name": "one", "items": [{"qty": 2, "sku": "a"}, {"qty": 5, "sku": "b"}]}
2	{"n": 9, "meta": {"ok": false}, "name": "two", "items": [{"qty": 1, "sku": "a"}]}
4	{"name": "four"}
```

```console runnable
$ mysql learner -e "select json_extract(doc, '$.items[*].sku') as every_sku, json_extract(doc, '$.items[0]') as first_item, json_extract(doc, '$.items[last]') as last_item, json_extract(doc, '$.items[0 to 1].qty') as a_range from jp_t1 where id = 1"
every_sku	first_item	last_item	a_range
["a", "b"]	{"qty": 2, "sku": "a"}	{"qty": 5, "sku": "b"}	[2, 5]
```

Every element of an array, one element, the last element, and a range are all
the same spellings Postgres uses, and the results are the same shapes. So the
navigation half of the language is common to both engines.

```console runnable
$ mysql learner -e "select json_extract(doc, '\$**.qty') as every_depth, json_extract(doc, '$.*') as every_value, json_extract(doc, '$.name', '$.n') as two_paths from jp_t1 where id = 1"
every_depth	every_value	two_paths
[2, 5]	[10, {"ok": true}, "one", [{"qty": 2, "sku": "a"}, {"qty": 5, "sku": "b"}]]	["one", 10]
```

Two stars is a recursive descent here too, written without the dot. A dot and a
star takes every value. And the extraction function takes several paths at once
and returns their results as an array, which Postgres has no equivalent of
since a Postgres path is one value.

```console runnable
$ mysql learner -e "select json_extract(doc, '$.items[*].*') as every_value_of_every_item, json_value(doc, '$.items[0].qty' returning signed) as typed, json_overlaps(json_extract(doc, '$.items[*].sku'), '[\"b\"]') as overlaps from jp_t1 where id = 1"
every_value_of_every_item	typed	overlaps
[2, "a", 5, "b"]	2	1
```

A star after a star takes every value of every element. The typed extraction
function returns a SQL value rather than a document. The overlap function takes
the array a path produced, which is how a membership question is asked here.

```console runnable
$ mysql learner -e "select json_extract(doc, '$.items[5]') is null as past_the_end, json_extract(doc, '\$[0]') as an_object_at_index_zero from jp_t1 where id = 1"
past_the_end	an_object_at_index_zero
1	{"n": 10, "meta": {"ok": true}, "name": "one", "items": [{"qty": 2, "sku": "a"}, {"qty": 5, "sku": "b"}]}
```

A path past the end of an array is a SQL null. An index applied to the whole
document returns the whole document, which is the same rule Postgres has for a
scalar at index zero: a value that is not an array is treated as an array of
one.

```console runnable
$ mysql learner -e "select json_extract(doc, '$.items[*] ? (@.qty > 1)') from jp_t1 where id = 1"
ERROR 3143 (42000) at line 1: Invalid JSON path expression. The error is around character position 11.
```

And there it stops. There are no filter expressions, so the refusal is a path
parse error with the position of the bracket. Everything this lesson did with a
filter has to be done in the where clause here, or with the function that turns
a document into rows.

```console runnable
$ mysql learner -e "select json_search(doc, 'all', 'a') as where_is_that_value, json_search(doc, 'all', '%', null, '$.items[*].sku') as every_sku_path, json_contains_path(doc, 'one', '$.items[1]') as has_a_second from jp_t1 where id = 1"
where_is_that_value	every_sku_path	has_a_second
"$.items[0].sku"	["$.items[0].sku", "$.items[1].sku"]	1
```

What MySQL has instead is a search function, which finds a value and returns the
path where it was found rather than the value. With a wildcard and a path to
search under it returns every path that matched, which is a different way of
thinking about the same problem: the path is the answer rather than the
question.

## The same reading in SQLite

SQLite has paths too, and they are the smallest of the three.

```console runnable
$ sqlite3 jp.db "create table jp_t1 (id integer primary key, doc text); insert into jp_t1 values (1, '{\"name\": \"one\", \"n\": 10, \"items\": [{\"sku\": \"a\", \"qty\": 2}, {\"sku\": \"b\", \"qty\": 5}], \"meta\": {\"ok\": true}}'), (4, '{\"name\": \"four\"}')"
```

```console runnable
$ sqlite3 -table jp.db "select json_extract(doc, '$.items[0].sku') as first_sku, json_extract(doc, '$.items[#-1].sku') as last_sku, json_extract(doc, '$.name', '$.n') as two_paths from jp_t1 where id = 1"
+-----------+----------+------------+
| first_sku | last_sku | two_paths  |
+-----------+----------+------------+
| a         | b        | ["one",10] |
+-----------+----------+------------+
```

An element by index, an element counted from the end with the hash for the
length, and several paths at once returning an array. The second of those is a
spelling neither of the other two engines has.

```console runnable
$ sqlite3 jp.db "select json_extract(doc, '$.items[*].sku') from jp_t1 where id = 1"
Error: stepping, bad JSON path: '$.items[*].sku'
```

There is no wildcard. The error is from the path parser and names the path it
could not read, which also means a query written for one of the other engines
fails here rather than answering something different.

```console runnable
$ sqlite3 jp.db "select json_extract(doc, '$.items[*] ? (@.qty > 1)') from jp_t1 where id = 1"
Error: stepping, bad JSON path: '$.items[*] ? (@.qty > 1)'
```

And no filters either, with the same refusal. So in this engine a question about
the elements of an array is a query over the rows the table-valued functions
produce, which is the next lesson in this module.

```console runnable
$ sqlite3 -table jp.db "select json_array_length(doc, '$.items') as how_many, json_type(doc, '$.items[1]') as the_second_shape, json_extract(doc, '$.nope') is null as missing from jp_t1 where id = 1"
+----------+------------------+---------+
| how_many | the_second_shape | missing |
+----------+------------------+---------+
| 2        | object           | 1       |
+----------+------------------+---------+
```

The functions that take a path all take it as a second argument, which is how
the length of a nested array and the shape at a path are asked, and a path that
leads nowhere is a SQL null.

## Clearing up

```console runnable
$ psql -w -q -d learner -c "drop table jp_t1" > /dev/null
```

```console runnable
$ mysql learner -e "drop table jp_t1" > /dev/null
```

```console runnable
$ rm -f jp.db
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select count(*) as lab_relations from pg_class where relname like 'jp#_%' escape '#'"
0
```

The table goes, the MySQL table goes, the database file goes, and nothing is
left.

## What to remember

A path expression is a value of a type of its own, parsed when it is written, so
a mistake in a literal path is a parse error rather than a run time surprise.

There are two operators and they are not interchangeable. One takes a path and
asks whether it produced anything; the other takes a predicate and asks whether
it is true. A predicate handed to the first one matches every row, because a
predicate produces one item whatever its answer, and that is the most expensive
mistake in the subject.

A filter is written inside the path with the at sign for the item under test,
and a step after the filter takes a field of the items that passed. That is the
shape most real paths have.

A comparison whose left side produces several items asks whether any of them
satisfies it. The same sequence can satisfy a greater than and a less than, so a
comparison over a star is not a statement about every element.

The default mode unwraps an array when a step expects an object, which makes
most paths work without a star and hides a wrong assumption about the shape.
Strict mode raises instead, and the fourth argument of every function turns any
of those errors into an empty result.

A value from outside a path goes in as a variable through the third argument.
The operators cannot take variables, and the error when one is tried names the
variable.

Every function has a twin ending in tz, and the only difference is that the
plain one is immutable and refuses a comparison that would need the session time
zone while the twin is stable and does it.

Containment answers the question does this document contain this, and is
shorter when that is the question. A path answers questions with a comparison in
them, which containment cannot express at all. MySQL has the navigation half of
the language and no filters, and SQLite has less than that.
```quiz
id: jp-q1
question: A filter written as a predicate and handed to the operator that takes a path matched every row in the table, including rows with no such key. Why?
options:
  - text: A predicate used as a path expression always produces exactly one item, the answer, so the operator that asks whether anything was produced always says yes
    correct: true
    explain: Nothing is broken and nothing warns. A predicate is a valid path expression whose result is one boolean item, and it is one item whether the answer is true, false, or unknown because the key is missing. The operator asked whether the path produced anything, something was produced, and the answer is yes for every row. The right spelling is a path with a filter in brackets, which produces the matching items and nothing for the rows that do not match.
  - text: The operator ignores the condition and tests only the first step of the path
    why: It evaluates the whole expression. The problem is what the expression produces, not how much of it was read.
  - text: The rows with no such key were matched by the forgiving mode unwrapping something
    why: The mode has nothing to do with it. Even in strict mode a predicate produces one item.
  - text: The comparison was against a number, so the type mismatch was treated as a match
    why: There is no type mismatch. The item produced is a boolean and the operator never looks at it.
```
```quiz
id: jp-q2
question: And the mistake the other way round, a plain path handed to the operator that wants a predicate, gives what?
options:
  - text: A SQL null, because the item the path produced was not a boolean and there is nothing to report
    correct: true
    explain: That is the harmless half of the pair. The operator wants a yes or no and the path handed it a number, so it returns null, and a null in a where clause removes the row. It is a query that finds nothing rather than a query that finds everything, which is why this half of the mistake is usually noticed within minutes and the other half is not.
  - text: An error naming the type it expected
    why: It returns null quietly. There is no error.
  - text: True for every row, the same as the other mistake
    why: The other mistake matches everything. This one matches nothing.
  - text: The same answer as the correct spelling, since a path and a predicate mean the same thing
    why: They do not mean the same thing. One produces values and the other produces a boolean.
```
```quiz
id: jp-q3
question: For a document where the path matches nothing, what is the difference between the function that returns the first item and the one that returns an array?
options:
  - text: The first returns a SQL null and the second returns an empty array
    correct: true
    explain: Neither raises and neither is the other. That is the same split the aggregates had in the lesson before this one, and it is the usual reason a document assembled for a client has a null where a list was expected. If the caller wants a list, the array function already gives the right empty value; if the caller wants one value, the null is what a missing value looks like.
  - text: Both return a SQL null
    why: The array function returns an empty array, which is a value rather than a null.
  - text: Both return an empty array
    why: The first function returns a null, since there is no first item to return.
  - text: Both raise an error for the empty case
    why: Nothing in the path language raises for an empty result unless strict mode or an item method does.
```
```quiz
id: jp-q4
question: An array holds the quantities two and five. A predicate asking whether the quantity of every element is over four is true, and one asking whether it is under three is also true. How?
options:
  - text: A comparison whose left side produces several items asks whether any of them satisfies it, so both answers are about a different element
    correct: true
    explain: The comparison is existential, which the spelling with a star hides completely because it reads as a statement about every element. Five satisfies the first and two satisfies the second. The honest spelling puts the comparison inside a filter and then asks whether the filter produced anything, which says any element in the shape of the query rather than in a footnote.
  - text: The two comparisons were evaluated against different documents
    why: The same document gives both answers.
  - text: The forgiving mode unwrapped the array twice and compared the results
    why: Unwrapping is about steps into arrays, not about how a comparison treats a sequence.
  - text: The array was sorted between the two calls
    why: Order has nothing to do with it. Either element can satisfy either comparison.
```
```quiz
id: jp-q5
question: A step into an object worked without an array step in front of it, and the same path in strict mode raised. What is the difference?
options:
  - text: The default mode unwraps an array when a step expects an object and applies the step to each element, and strict mode requires the array step to be written
    correct: true
    explain: That is why most paths work without a star and why a wrong assumption about the shape of a document stays hidden. Strict mode turns the assumption into an error about the structure rather than a silent answer, which is what it is for. With the array step written out the two modes give the same result, so the star costs nothing except the characters.
  - text: Strict mode requires every key to exist and the forgiving mode invents missing keys
    why: Neither mode invents anything. Strict mode does also raise for a missing key, but the unwrapping is a separate rule.
  - text: The default mode ignores the error and returns the last value it found
    why: It does not ignore anything. It applies the step to each element, which is a defined behaviour rather than a recovery.
  - text: Strict mode is a property of the function rather than of the path
    why: The mode is a word at the front of the path expression and is part of the value.
```
```quiz
id: jp-q6
question: What does the fourth argument of the path functions do?
options:
  - text: It turns the errors a path would raise into no result at all
    correct: true
    explain: It silences the structural errors from strict mode, the conversion errors from the item methods and the arithmetic errors like a division by zero, all of which otherwise raise. That makes it the switch between a query that tells you the document was not the shape you thought and a query that quietly returns nothing, which is the same choice the two modes offer from the other direction.
  - text: It supplies the variables the path refers to
    why: That is the third argument. The fourth is a boolean.
  - text: It turns on the forgiving mode
    why: The mode is written in the path itself. Silencing errors and unwrapping arrays are different things.
  - text: It makes the function return the first item instead of all of them
    why: That is a different function, not an argument.
```
```quiz
id: jp-q7
question: A path containing a variable worked as a function call and failed with the operator. Why?
options:
  - text: The variables are the third argument of the functions, and an operator has only two arguments, both of which are already used
    correct: true
    explain: The refusal names the variable it could not find, which is the error to recognise when a path with a variable has been handed to an operator by mistake. Variables are the only safe way to get a value from outside into a path, so a query that needs one has to be written as a function call, and that is one of the two reasons the function forms exist at all.
  - text: The operator does not support the forgiving mode
    why: Both modes work with both operators. The mode is in the path.
  - text: The variable name collided with a key in the document
    why: A dollar in a path is never read as a key, so there is no collision to have.
  - text: The variable has to be declared in the path before it is used
    why: There is no declaration. The names come from the keys of the document passed as the third argument.
```
```quiz
id: jp-q8
question: Every path function has a twin whose name ends in tz. What is the difference, and what does it cost?
options:
  - text: The plain one is immutable and refuses a comparison that would need the session time zone, and the twin is stable and does it, which means the twin cannot be used in an index on an expression
    correct: true
    explain: A function that reads the session time zone cannot promise the same answer for the same arguments, so it cannot be immutable, and only an immutable function can be used in an index on an expression. Rather than make every path query stable, the implementation refuses the comparison in the immutable one and offers the whole family again as stable. The hint on the error names the family.
  - text: The twin accepts time zone names in the path and the plain one does not
    why: Both parse the same path language. The difference is what the comparison is allowed to do.
  - text: The twin is faster because it caches the session time zone
    why: There is no caching involved, and the twin is the more restricted one for indexing.
  - text: The plain one converts values to UTC first
    why: It refuses rather than converting, because converting is what would need the session time zone.
```
```quiz
id: jp-q9
question: Which statement about the path language in the other two engines is right?
options:
  - text: Both have the navigation half of the language and neither has filter expressions, and the refusal in both cases is a path parse error
    correct: true
    explain: MySQL has elements by index, every element, the last element, ranges and a recursive descent, and SQLite has elements by index and an element counted from the end but no wildcard at all. Neither has a filter, so a question about which elements of an array satisfy a condition has to be a query over rows in both engines. MySQL offers a search function instead, which returns the path where a value was found rather than the value.
  - text: MySQL has filters and SQLite does not
    why: Neither has them. The bracket with a condition in it is a parse error in both.
  - text: SQLite has a wildcard for every element of an array
    why: It does not, and the error names the path it could not read.
  - text: Both engines return an error rather than a null for a path past the end of an array
    why: Both return a SQL null, the same as Postgres.
```
```task
id: p-jp-paths
title: "The two operators, and the path language"
folder: /home/learner/lab/jsonpath-paths
timeout: 300
setup: |
  mkdir -p /home/learner/lab/jsonpath-paths
  cd /home/learner/lab/jsonpath-paths
  rm -f operators.txt mistakes.txt functions.txt language.txt
  psql -w -q -d learner -c "drop table if exists ja_t1 cascade" > /dev/null 2>&1
  psql -w -q -d learner -c "create table ja_t1 (id int primary key, doc jsonb)" -c "insert into ja_t1 values (1, '{\"name\": \"one\", \"n\": 10, \"items\": [{\"sku\": \"a\", \"qty\": 2}, {\"sku\": \"b\", \"qty\": 5}], \"meta\": {\"ok\": true}}'), (2, '{\"name\": \"two\", \"n\": 9, \"items\": [{\"sku\": \"a\", \"qty\": 1}], \"meta\": {\"ok\": false}}'), (3, '{\"name\": \"three\", \"n\": null, \"items\": [], \"meta\": {\"ok\": true}}'), (4, '{\"name\": \"four\"}')" > /dev/null
goal: |
  A table of four documents is already in the database, the fourth having
  nothing but a name. Read the path type, prove what each operator does with the
  other one's argument, then walk the steps of the language.

  1. `operators.txt` -- a path printed back with a mode and a filter and its type,
     the type catalogue row, a path that is not a path, and the two operators over
     the table
  2. `mistakes.txt` -- a predicate given to the operator that wants a path beside
     the right spelling, a path given to the operator that wants a predicate, and
     the three results that explain why the first one matched everything
  3. `functions.txt` -- the four functions that return one value, the one that
     returns rows, and the empty case for every document
  4. `language.txt` -- every value and every element and one element, a range and
     the last element and every depth, a depth limit and an object as pairs, and
     nothing left behind
hints:
  - 'The path type prints back with every key name quoted, so what comes back is not what you typed.'
  - 'A predicate produces exactly one item whatever its answer, which is what the operator counts.'
  - 'The two collectors differ only when the path produced nothing at all.'
  - 'A star in brackets is every element of an array and a dot with a star is every value of an object.'
solution: |
  cd /home/learner/lab/jsonpath-paths
  rm -f operators.txt mistakes.txt functions.txt language.txt
  echo "a path printed back:" >> operators.txt
  psql -w -d learner -tA -F '|' -c "select '$.a.b[0]'::jsonpath as printed_back, 'strict $.a'::jsonpath as with_a_mode, '$.a ? (@ > 1)'::jsonpath as with_a_filter, pg_typeof('$.a'::jsonpath) as the_type" >> operators.txt
  echo "the type catalogue row:" >> operators.txt
  psql -w -d learner -tA -F '|' -c "select typname, typlen, typcategory, typinput::text as input_function from pg_type where typname = 'jsonpath'" >> operators.txt
  echo "a path that is not a path:" >> operators.txt
  psql -w -d learner -c "select '$.'::jsonpath" >> operators.txt 2>&1
  echo "the two operators:" >> operators.txt
  psql -w -d learner -tA -F '|' -c "select id, doc @? '$.n' as path_matched, doc @@ '$.n > 5' as predicate_true from ja_t1 order by id" >> operators.txt
  echo "a predicate given to the first operator:" >> mistakes.txt
  psql -w -d learner -tA -F '|' -c "select id, doc @? '$.n > 100' as a_predicate_given_to_the_first, doc @? '$.n ? (@ > 100)' as the_right_spelling from ja_t1 order by id" >> mistakes.txt
  echo "a path given to the second operator:" >> mistakes.txt
  psql -w -d learner -tA -F '|' -c "select id, (doc @@ '$.n') is null as a_path_given_to_the_second, doc @@ '$.n > 5' as a_predicate_given_to_it from ja_t1 order by id" >> mistakes.txt
  echo "why the first one matched everything:" >> mistakes.txt
  psql -w -d learner -tA -F '|' -c "select jsonb_path_query_array(doc, '$.n > 5') as the_true_one, jsonb_path_query_array(doc, '$.n > 100') as the_false_one, jsonb_path_query_array(doc, '$.nope > 5') as the_unknown_one from ja_t1 where id = 1" >> mistakes.txt
  echo "the four functions that return one value:" >> functions.txt
  psql -w -d learner -tA -F '|' -c "select jsonb_path_exists(doc, '$.n') as path_exists, jsonb_path_match(doc, '$.n > 5') as path_match, jsonb_path_query_array(doc, '$.items[*].sku') as query_array, jsonb_path_query_first(doc, '$.items[*].sku') as query_first from ja_t1 where id = 1" >> functions.txt
  echo "the one that returns rows:" >> functions.txt
  psql -w -d learner -tA -c "select jsonb_path_query(doc, '$.items[*].sku') from ja_t1 where id = 1" >> functions.txt
  echo "the empty case:" >> functions.txt
  psql -w -d learner -tA -F '|' -c "select id, jsonb_path_query_first(doc, '$.items[*].sku') is null as first_is_null, jsonb_path_query_array(doc, '$.items[*].sku') as the_array from ja_t1 order by id" >> functions.txt
  echo "steps:" >> language.txt
  psql -w -d learner -tA -F '|' -c "select jsonb_path_query_array(doc, '$.*') as every_value, jsonb_path_query_array(doc, '$.items[*]') as every_item, jsonb_path_query_array(doc, '$.items[0]') as the_first_item from ja_t1 where id = 1" >> language.txt
  echo "a range, the last element, and every depth:" >> language.txt
  psql -w -d learner -tA -F '|' -c "select jsonb_path_query_array(doc, '$.items[0 to 1].qty') as a_range, jsonb_path_query_array(doc, '$.items[last].sku') as the_last, jsonb_path_query_array(doc, '$.**.qty') as every_depth from ja_t1 where id = 1" >> language.txt
  echo "a depth limit, and an object as pairs:" >> language.txt
  psql -w -d learner -tA -F '|' -c "select jsonb_path_query_array(doc, '$.**{1}') as one_level_down, jsonb_path_query_array(doc, '$.keyvalue()') as as_pairs from ja_t1 where id = 4" >> language.txt
  psql -w -q -d learner -c "drop table ja_t1" > /dev/null
  echo "what is left:" >> language.txt
  psql -w -d learner -tAc "select count(*) from pg_class where relname like 'ja#_%' escape '#'" >> language.txt
checks:
  - name: "the path type and the two operators"
    run: cd /home/learner/lab/jsonpath-paths && test -s operators.txt && cat operators.txt
    expect: |
      a path printed back:
      $."a"."b"[0]|strict $."a"|$."a"?(@ > 1)|jsonpath
      the type catalogue row:
      jsonpath|-1|U|jsonpath_in
      a path that is not a path:
      ERROR:  syntax error at end of jsonpath input
      LINE 1: select '$.'::jsonpath
                     ^
      the two operators:
      1|t|t
      2|t|t
      3|t|f
      4|f|f
  - name: "each operator given the wrong argument"
    run: cd /home/learner/lab/jsonpath-paths && test -s mistakes.txt && cat mistakes.txt
    expect: |
      a predicate given to the first operator:
      1|t|f
      2|t|f
      3|t|f
      4|t|f
      a path given to the second operator:
      1|t|t
      2|t|t
      3|t|f
      4|t|f
      why the first one matched everything:
      [true]|[false]|[false]
  - name: "the five functions"
    run: cd /home/learner/lab/jsonpath-paths && test -s functions.txt && cat functions.txt
    expect: |
      the four functions that return one value:
      t|t|["a", "b"]|"a"
      the one that returns rows:
      "a"
      "b"
      the empty case:
      1|f|["a", "b"]
      2|f|["a"]
      3|t|[]
      4|t|[]
  - name: "the steps of the language"
    run: cd /home/learner/lab/jsonpath-paths && test -s language.txt && cat language.txt
    expect: |
      steps:
      [10, {"ok": true}, "one", [{"qty": 2, "sku": "a"}, {"qty": 5, "sku": "b"}]]|[{"qty": 2, "sku": "a"}, {"qty": 5, "sku": "b"}]|[{"qty": 2, "sku": "a"}]
      a range, the last element, and every depth:
      [2, 5]|["b"]|[2, 5, 2, 5]
      a depth limit, and an object as pairs:
      ["four"]|[{"id": 0, "key": "name", "value": "four"}]
      what is left:
      0
```

```task
id: p-jp-filters
title: "Filters, sequences and the two modes"
folder: /home/learner/lab/jsonpath-filters
timeout: 300
setup: |
  mkdir -p /home/learner/lab/jsonpath-filters
  cd /home/learner/lab/jsonpath-filters
  rm -f filters.txt sequence.txt modes.txt rows.txt
  psql -w -q -d learner -c "drop table if exists jb_t1 cascade" > /dev/null 2>&1
  psql -w -q -d learner -c "create table jb_t1 (id int primary key, doc jsonb)" -c "insert into jb_t1 values (1, '{\"name\": \"one\", \"n\": 10, \"items\": [{\"sku\": \"a\", \"qty\": 2}, {\"sku\": \"b\", \"qty\": 5}], \"meta\": {\"ok\": true}}'), (2, '{\"name\": \"two\", \"n\": 9, \"items\": [{\"sku\": \"a\", \"qty\": 1}], \"meta\": {\"ok\": false}}'), (3, '{\"name\": \"three\", \"n\": null, \"items\": [], \"meta\": {\"ok\": true}}'), (4, '{\"name\": \"four\"}')" > /dev/null
goal: |
  The same four documents are in the database. Filter inside them, prove
  what a comparison over a sequence really asks, then make the two modes disagree
  and turn the result into rows.

  1. `filters.txt` -- three filters with a step after one of them, the same filters
     as a question about each document, not equal and negation and or, and
     existence and a prefix and a regular expression
  2. `sequence.txt` -- one array asked four comparisons, the two spellings of any
     item over the table, a filter on the root, and a step after it for every
     document
  3. `modes.txt` -- what the forgiving mode does without an array step, what strict
     mode says instead, the same thing silenced beside a missing key in the
     forgiving mode, and a missing key in strict mode
  4. `rows.txt` -- one row per item with the document id, the same thing as a
     lateral join with the filter inside the path, and nothing left behind
hints:
  - 'Inside a filter the at sign is the item being tested, and a step after the bracket takes a field of what passed.'
  - 'If one comparison over a sequence is true and its opposite is also true, the comparison is not about every element.'
  - 'The mode is a word at the front of the path expression, not an argument beside it.'
  - 'The fourth argument of every one of these functions is the one that silences an error.'
solution: |
  cd /home/learner/lab/jsonpath-filters
  rm -f filters.txt sequence.txt modes.txt rows.txt
  echo "three filters:" >> filters.txt
  psql -w -d learner -tA -F '|' -c "select jsonb_path_query_array(doc, '$.items[*] ? (@.qty > 2)') as over_two, jsonb_path_query_array(doc, '$.items[*] ? (@.sku == \"a\").qty') as the_quantity_for_a, jsonb_path_query_array(doc, '$.items[*] ? (@.qty >= 2 && @.sku == \"a\")') as both_conditions from jb_t1 where id = 1" >> filters.txt
  echo "the same filters as a question about the document:" >> filters.txt
  psql -w -d learner -tA -F '|' -c "select id, doc @? '$.items[*] ? (@.qty > 2)' as has_a_big_item, doc @? '$.items[*] ? (@.sku == \"b\")' as has_that_sku from jb_t1 order by id" >> filters.txt
  echo "not equal, negation and or:" >> filters.txt
  psql -w -d learner -tA -F '|' -c "select jsonb_path_query_array(doc, '$.items[*] ? (@.qty != 2).qty') as not_two, jsonb_path_query_array(doc, '$.items[*] ? (!(@.qty > 2)).qty') as negated, jsonb_path_query_array(doc, '$.items[*] ? (@.qty > 10 || @.sku == \"b\").sku') as either_condition from jb_t1 where id = 1" >> filters.txt
  echo "existence, a prefix and a regular expression:" >> filters.txt
  psql -w -d learner -tA -F '|' -c "select jsonb_path_query_array(doc, '$.items[*] ? (exists (@.sku)).sku') as the_key_is_there, jsonb_path_query_array(doc, '$ ? (@.name starts with \"o\").name') as starts_with, jsonb_path_query_array(doc, '$ ? (@.name like_regex \"^O\" flag \"i\").name') as a_regex_with_a_flag from jb_t1 where id = 1" >> filters.txt
  echo "a comparison over a sequence:" >> sequence.txt
  psql -w -d learner -tA -F '|' -c "select jsonb_path_match(doc, '$.items[*].qty > 1') as any_over_one, jsonb_path_match(doc, '$.items[*].qty > 4') as any_over_four, jsonb_path_match(doc, '$.items[*].qty > 10') as any_over_ten, jsonb_path_match(doc, '$.items[*].qty < 3') as any_under_three from jb_t1 where id = 1" >> sequence.txt
  echo "the two spellings over the table:" >> sequence.txt
  psql -w -d learner -tA -F '|' -c "select id, doc @@ '$.items[*].qty > 4' as reads_as_every_item, doc @? '$.items[*] ? (@.qty > 4)' as the_honest_spelling from jb_t1 order by id" >> sequence.txt
  echo "a filter on the root:" >> sequence.txt
  psql -w -d learner -tA -c "select jsonb_path_query(doc, '$ ? (@.n > 5)') from jb_t1 where id = 1" >> sequence.txt
  echo "and a step after it:" >> sequence.txt
  psql -w -d learner -tA -F '|' -c "select id, jsonb_path_query_array(doc, '$ ? (@.n > 5).name') as named_if_big from jb_t1 order by id" >> sequence.txt
  echo "what the forgiving mode does:" >> modes.txt
  psql -w -d learner -tA -F '|' -c "select jsonb_path_query_array(doc, '$.items.sku') as lax_unwraps_the_array, jsonb_path_query_array(doc, 'strict $.items[*].sku') as strict_wants_the_star from jb_t1 where id = 1" >> modes.txt
  echo "and what strict mode says without the star:" >> modes.txt
  psql -w -d learner -c "select jsonb_path_query_array(doc, 'strict $.items.sku') from jb_t1 where id = 1" >> modes.txt 2>&1
  echo "silenced, and a missing key in the forgiving mode:" >> modes.txt
  psql -w -d learner -tA -F '|' -c "select jsonb_path_query_array(doc, 'strict $.items.sku', '{}', true) as the_silent_version, jsonb_path_query_array(doc, '$.nope') as a_missing_key_in_lax from jb_t1 where id = 1" >> modes.txt
  echo "a missing key in strict mode:" >> modes.txt
  psql -w -d learner -c "select jsonb_path_query_array(doc, 'strict $.nope') from jb_t1 where id = 1" >> modes.txt 2>&1
  echo "one row per item:" >> rows.txt
  psql -w -d learner -tA -F '|' -c "select t.id, q.sku from jb_t1 t, jsonb_path_query(t.doc, '$.items[*].sku') as q(sku) order by t.id, q.sku" >> rows.txt
  echo "and the same thing as a lateral join with the filter inside the path:" >> rows.txt
  psql -w -d learner -tA -F '|' -c "select t.id, q.item from jb_t1 t cross join lateral jsonb_path_query(t.doc, '$.items[*] ? (@.qty > 1)') as q(item) order by t.id" >> rows.txt
  psql -w -q -d learner -c "drop table jb_t1" > /dev/null
  echo "what is left:" >> rows.txt
  psql -w -d learner -tAc "select count(*) from pg_class where relname like 'jb#_%' escape '#'" >> rows.txt
checks:
  - name: "filtering inside a document"
    run: cd /home/learner/lab/jsonpath-filters && test -s filters.txt && cat filters.txt
    expect: |
      three filters:
      [{"qty": 5, "sku": "b"}]|[2]|[{"qty": 2, "sku": "a"}]
      the same filters as a question about the document:
      1|t|t
      2|f|f
      3|f|f
      4|f|f
      not equal, negation and or:
      [5]|[2]|["b"]
      existence, a prefix and a regular expression:
      ["a", "b"]|["one"]|["one"]
  - name: "a comparison over a sequence"
    run: cd /home/learner/lab/jsonpath-filters && test -s sequence.txt && cat sequence.txt
    expect: |
      a comparison over a sequence:
      t|t|f|t
      the two spellings over the table:
      1|t|t
      2|f|f
      3|f|f
      4|f|f
      a filter on the root:
      {"n": 10, "meta": {"ok": true}, "name": "one", "items": [{"qty": 2, "sku": "a"}, {"qty": 5, "sku": "b"}]}
      and a step after it:
      1|["one"]
      2|["two"]
      3|[]
      4|[]
  - name: "the forgiving mode and the strict one"
    run: cd /home/learner/lab/jsonpath-filters && test -s modes.txt && cat modes.txt
    expect: |
      what the forgiving mode does:
      ["a", "b"]|["a", "b"]
      and what strict mode says without the star:
      ERROR:  jsonpath member accessor can only be applied to an object
      silenced, and a missing key in the forgiving mode:
      []|[]
      a missing key in strict mode:
      ERROR:  JSON object does not contain key "nope"
  - name: "a path as rows"
    run: cd /home/learner/lab/jsonpath-filters && test -s rows.txt && cat rows.txt
    expect: |
      one row per item:
      1|"a"
      1|"b"
      2|"a"
      and the same thing as a lateral join with the filter inside the path:
      1|{"qty": 2, "sku": "a"}
      1|{"qty": 5, "sku": "b"}
      what is left:
      0
```

```task
id: p-jp-methods
title: "Variables, methods, the catalogue and the other two engines"
folder: /home/learner/lab/jsonpath-methods
timeout: 300
setup: |
  mkdir -p /home/learner/lab/jsonpath-methods
  cd /home/learner/lab/jsonpath-methods
  rm -f methods.txt arithmetic.txt catalogue.txt engines.txt jc.db
  psql -w -q -d learner -c "drop table if exists jc_t1 cascade" > /dev/null 2>&1
  psql -w -q -d learner -c "create table jc_t1 (id int primary key, doc jsonb)" -c "insert into jc_t1 values (1, '{\"name\": \"one\", \"n\": 10, \"items\": [{\"sku\": \"a\", \"qty\": 2}, {\"sku\": \"b\", \"qty\": 5}], \"meta\": {\"ok\": true}}'), (2, '{\"name\": \"two\", \"n\": 9, \"items\": [{\"sku\": \"a\", \"qty\": 1}], \"meta\": {\"ok\": false}}'), (3, '{\"name\": \"three\", \"n\": null, \"items\": [], \"meta\": {\"ok\": true}}'), (4, '{\"name\": \"four\"}')" > /dev/null
  mysql learner -e "drop table if exists jc_t1; create table jc_t1 (id int primary key, doc json); insert into jc_t1 values (1, '{\"name\": \"one\", \"n\": 10, \"items\": [{\"sku\": \"a\", \"qty\": 2}, {\"sku\": \"b\", \"qty\": 5}], \"meta\": {\"ok\": true}}'), (4, '{\"name\": \"four\"}')" > /dev/null 2>&1
goal: |
  The same four documents are in the database, with three of them in MySQL.
  Pass values into a path, call the item methods, do arithmetic in a path, read
  what the catalogue has, then ask the other two engines the same questions.

  1. `methods.txt` -- two variables and the same path given to an operator, eight
     item methods, a method given a value it cannot convert, and a date and a
     number and a template
  2. `arithmetic.txt` -- the length of a scalar and three arithmetic expressions, a
     division by zero and the same thing silenced, an array step on something that
     is not an array, and the comparison that needs a time zone with the function
     that does it and what the pair costs
  3. `catalogue.txt` -- every path function with its arguments and volatility, the
     two operators, what a path value costs, one question asked three ways, and the
     question containment cannot ask
  4. `engines.txt` -- MySQL navigating the same way with an index on the whole
     document and a filter and what it offers instead, SQLite by index and from the
     end with no wildcard and no filters and what does take a path, and nothing
     left behind in any of the three
hints:
  - 'The variables are the third argument of the functions, which is why an operator cannot take one.'
  - 'Every method is a step, so it can be followed by another step.'
  - 'Six of the twelve catalogue rows are the ones a query calls and two of them exist only to be the operators.'
  - 'In MySQL a dollar and two stars is the recursive descent, and in SQLite a hash is the length of the array.'
solution: |
  cd /home/learner/lab/jsonpath-methods
  rm -f methods.txt arithmetic.txt catalogue.txt engines.txt jc.db
  echo "two variables:" >> methods.txt
  psql -w -d learner -tA -F '|' -c "select jsonb_path_query_array(doc, '$.items[*] ? (@.qty > \$min).qty', '{\"min\": 2}') as with_a_variable, jsonb_path_exists(doc, '$.items[*] ? (@.sku == \$s)', '{\"s\": \"b\"}') as another_one from jc_t1 where id = 1" >> methods.txt
  echo "and the same path given to an operator:" >> methods.txt
  psql -w -d learner -c "select doc @? '$.items[*] ? (@.sku == \$s)' from jc_t1 where id = 1" >> methods.txt 2>&1
  echo "four item methods:" >> methods.txt
  psql -w -d learner -tA -F '|' -c "select jsonb_path_query_array(doc, '$.n.type()') as the_type, jsonb_path_query_array(doc, '$.items.size()') as the_size, jsonb_path_query_array(doc, '$.n.double()') as as_a_double, jsonb_path_query_array(doc, '$.meta.keyvalue()') as as_pairs from jc_t1 where id = 1" >> methods.txt
  echo "four more:" >> methods.txt
  psql -w -d learner -tA -F '|' -c "select jsonb_path_query_array(doc, '$.n.abs()') as absolute, jsonb_path_query_array(doc, '$.n.ceiling()') as rounded_up, jsonb_path_query_array(doc, '$.name.string()') as as_a_string, jsonb_path_query_array(doc, '$.meta.ok.boolean()') as as_a_boolean from jc_t1 where id = 1" >> methods.txt
  echo "a method given a value it cannot convert:" >> methods.txt
  psql -w -d learner -c "select jsonb_path_query_array(doc, '$.name.double()') from jc_t1 where id = 1" >> methods.txt 2>&1
  echo "a date, a number and a template:" >> methods.txt
  psql -w -d learner -tA -F '|' -c "select jsonb_path_query_array('{\"d\": \"2026-01-02\"}', '$.d.datetime()') as a_date, jsonb_path_query_array('{\"n\": \"42\"}', '$.n.bigint()') as a_bigint, jsonb_path_query_array('{\"d\": \"02.01.2026\"}', '$.d.datetime(\"DD.MM.YYYY\")') as with_a_template" >> methods.txt
  echo "the length of a scalar, and arithmetic:" >> arithmetic.txt
  psql -w -d learner -tA -F '|' -c "select jsonb_path_query_array(doc, '$.name.size()') as size_of_a_scalar, jsonb_path_query_array(doc, '$.n * 2') as doubled, jsonb_path_query_array(doc, '$.n + $.items[0].qty') as added, jsonb_path_query_array(doc, '($.n - 1) / 3') as divided from jc_t1 where id = 1" >> arithmetic.txt
  echo "a division by zero:" >> arithmetic.txt
  psql -w -d learner -c "select jsonb_path_query_array(doc, '$.n / 0') from jc_t1 where id = 1" >> arithmetic.txt 2>&1
  echo "the same thing silenced:" >> arithmetic.txt
  psql -w -d learner -tA -F '|' -c "select jsonb_path_query_array(doc, '$.n / 0', '{}', true) as divided_silently from jc_t1 where id = 1" >> arithmetic.txt
  echo "an array step on something that is not an array:" >> arithmetic.txt
  psql -w -d learner -c "select jsonb_path_query_array(doc, 'strict $.name[last]') from jc_t1 where id = 1" >> arithmetic.txt 2>&1
  echo "a comparison that needs a time zone:" >> arithmetic.txt
  psql -w -d learner -c "select jsonb_path_query_array('{\"d\": \"2026-01-02T03:04:05+02:00\"}', '$.d.datetime() < \"2026-06-01\".datetime()')" >> arithmetic.txt 2>&1
  echo "the other function, and what the pair costs:" >> arithmetic.txt
  psql -w -d learner -tA -F '|' -c "select jsonb_path_query_array_tz('{\"d\": \"2026-01-02T03:04:05+02:00\"}', '$.d.datetime() < \"2026-06-01\".datetime()') as with_the_other_function" >> arithmetic.txt
  psql -w -d learner -tA -F '|' -c "select proname, provolatile from pg_proc where proname in ('jsonb_path_query_array', 'jsonb_path_query_array_tz') order by proname" >> arithmetic.txt
  echo "the catalogue rows:" >> catalogue.txt
  psql -w -d learner -tA -F '|' -c "select proname, pronargs, provolatile, prorettype::regtype as returns, proretset as returns_a_set from pg_proc where proname like 'jsonb#_path%' escape '#' and pronamespace = 'pg_catalog'::regnamespace order by proname, pronargs" >> catalogue.txt
  echo "the two operators:" >> catalogue.txt
  psql -w -d learner -tA -F '|' -c "select oprname, oprright::regtype as right_argument, oprcode::text as implemented_by from pg_operator where oprleft = 'jsonb'::regtype and oprname in ('@?', '@@') order by oprname" >> catalogue.txt
  echo "what a path value costs:" >> catalogue.txt
  psql -w -d learner -tA -F '|' -c "select '$.items[*] ? (@.qty > 1)'::jsonpath::text as printed_back, length('$.items[*] ? (@.qty > 1)'::jsonpath::text) as printed_length, pg_column_size('$.items[*] ? (@.qty > 1)'::jsonpath) as bytes" >> catalogue.txt
  echo "one question three ways:" >> catalogue.txt
  psql -w -d learner -tA -F '|' -c "select count(*) filter (where doc @> '{\"meta\": {\"ok\": true}}') as containment, count(*) filter (where doc @? '$.meta ? (@.ok == true)') as a_path, count(*) filter (where (doc -> 'meta' ->> 'ok')::boolean) as the_arrows from jc_t1 where doc ? 'meta'" >> catalogue.txt
  echo "and the question containment cannot ask:" >> catalogue.txt
  psql -w -d learner -tA -F '|' -c "select count(*) filter (where doc @? '$.items[*] ? (@.qty > 2)') as greater_than_is_a_path_only, count(*) as documents from jc_t1" >> catalogue.txt
  echo "MySQL navigates the same way:" >> engines.txt
  mysql learner -e "select json_extract(doc, '$.items[*].sku') as every_sku, json_extract(doc, '$.items[last]') as last_item, json_extract(doc, '\$**.qty') as every_depth, json_extract(doc, '$.name', '$.n') as two_paths from jc_t1 where id = 1" >> engines.txt
  echo "an index on the whole document, and past the end:" >> engines.txt
  mysql learner -e "select json_extract(doc, '$.items[5]') is null as past_the_end, json_extract(doc, '\$[0]') as an_object_at_index_zero from jc_t1 where id = 1" >> engines.txt
  echo "and a filter:" >> engines.txt
  mysql learner -e "select json_extract(doc, '$.items[*] ? (@.qty > 1)') from jc_t1 where id = 1" >> engines.txt 2>&1
  echo "what it offers instead:" >> engines.txt
  mysql learner -e "select json_search(doc, 'all', 'a') as where_is_that_value, json_search(doc, 'all', '%', null, '$.items[*].sku') as every_sku_path from jc_t1 where id = 1" >> engines.txt
  sqlite3 jc.db "create table jc_t1 (id integer primary key, doc text); insert into jc_t1 values (1, '{\"name\": \"one\", \"n\": 10, \"items\": [{\"sku\": \"a\", \"qty\": 2}, {\"sku\": \"b\", \"qty\": 5}], \"meta\": {\"ok\": true}}'), (4, '{\"name\": \"four\"}')"
  echo "SQLite by index and from the end:" >> engines.txt
  sqlite3 -table jc.db "select json_extract(doc, '$.items[0].sku') as first_sku, json_extract(doc, '$.items[#-1].sku') as last_sku, json_extract(doc, '$.name', '$.n') as two_paths from jc_t1 where id = 1" >> engines.txt
  echo "no wildcard:" >> engines.txt
  sqlite3 jc.db "select json_extract(doc, '$.items[*].sku') from jc_t1 where id = 1" >> engines.txt 2>&1
  echo "and no filters:" >> engines.txt
  sqlite3 jc.db "select json_extract(doc, '$.items[*] ? (@.qty > 1)') from jc_t1 where id = 1" >> engines.txt 2>&1
  echo "what takes a path there:" >> engines.txt
  sqlite3 -table jc.db "select json_array_length(doc, '$.items') as how_many, json_type(doc, '$.items[1]') as the_second_shape, json_extract(doc, '$.nope') is null as missing from jc_t1 where id = 1" >> engines.txt
  psql -w -q -d learner -c "drop table jc_t1" > /dev/null
  mysql learner -e "drop table jc_t1" > /dev/null
  rm -f jc.db
  echo "what is left:" >> engines.txt
  psql -w -d learner -tAc "select count(*) from pg_class where relname like 'jc#_%' escape '#'" >> engines.txt
checks:
  - name: "variables and the item methods"
    run: cd /home/learner/lab/jsonpath-methods && test -s methods.txt && cat methods.txt
    expect: |
      two variables:
      [5]|t
      and the same path given to an operator:
      ERROR:  could not find jsonpath variable "s"
      four item methods:
      ["number"]|[2]|[10]|[{"id": 60, "key": "ok", "value": true}]
      four more:
      [10]|[10]|["one"]|[true]
      a method given a value it cannot convert:
      ERROR:  argument "one" of jsonpath item method .double() is invalid for type double precision
      a date, a number and a template:
      ["2026-01-02"]|[42]|["2026-01-02"]
  - name: "arithmetic and the time zone pair"
    run: cd /home/learner/lab/jsonpath-methods && test -s arithmetic.txt && cat arithmetic.txt
    expect: |
      the length of a scalar, and arithmetic:
      [1]|[20]|[12]|[3.0000000000000000]
      a division by zero:
      ERROR:  division by zero
      the same thing silenced:
      []
      an array step on something that is not an array:
      ERROR:  jsonpath array accessor can only be applied to an array
      a comparison that needs a time zone:
      ERROR:  cannot convert value from date to timestamptz without time zone usage
      HINT:  Use *_tz() function for time zone support.
      the other function, and what the pair costs:
      [true]
      jsonb_path_query_array|i
      jsonb_path_query_array_tz|s
  - name: "what the catalogue has"
    run: cd /home/learner/lab/jsonpath-methods && test -s catalogue.txt && cat catalogue.txt
    expect: |
      the catalogue rows:
      jsonb_path_exists|4|i|boolean|f
      jsonb_path_exists_opr|2|i|boolean|f
      jsonb_path_exists_tz|4|s|boolean|f
      jsonb_path_match|4|i|boolean|f
      jsonb_path_match_opr|2|i|boolean|f
      jsonb_path_match_tz|4|s|boolean|f
      jsonb_path_query|4|i|jsonb|t
      jsonb_path_query_array|4|i|jsonb|f
      jsonb_path_query_array_tz|4|s|jsonb|f
      jsonb_path_query_first|4|i|jsonb|f
      jsonb_path_query_first_tz|4|s|jsonb|f
      jsonb_path_query_tz|4|s|jsonb|t
      the two operators:
      @?|jsonpath|jsonb_path_exists_opr
      @@|jsonpath|jsonb_path_match_opr
      what a path value costs:
      $."items"[*]?(@."qty" > 1)|26|108
      one question three ways:
      2|2|2
      and the question containment cannot ask:
      1|4
  - name: "the other two engines"
    run: cd /home/learner/lab/jsonpath-methods && test -s engines.txt && cat engines.txt
    expect: |
      MySQL navigates the same way:
      every_sku	last_item	every_depth	two_paths
      ["a", "b"]	{"qty": 5, "sku": "b"}	[2, 5]	["one", 10]
      an index on the whole document, and past the end:
      past_the_end	an_object_at_index_zero
      1	{"n": 10, "meta": {"ok": true}, "name": "one", "items": [{"qty": 2, "sku": "a"}, {"qty": 5, "sku": "b"}]}
      and a filter:
      ERROR 3143 (42000) at line 1: Invalid JSON path expression. The error is around character position 11.
      what it offers instead:
      where_is_that_value	every_sku_path
      "$.items[0].sku"	["$.items[0].sku", "$.items[1].sku"]
      SQLite by index and from the end:
      +-----------+----------+------------+
      | first_sku | last_sku | two_paths  |
      +-----------+----------+------------+
      | a         | b        | ["one",10] |
      +-----------+----------+------------+
      no wildcard:
      Error: stepping, bad JSON path: '$.items[*].sku'
      and no filters:
      Error: stepping, bad JSON path: '$.items[*] ? (@.qty > 1)'
      what takes a path there:
      +----------+------------------+---------+
      | how_many | the_second_shape | missing |
      +----------+------------------+---------+
      | 2        | object           | 1       |
      +----------+------------------+---------+
      what is left:
      0
```
