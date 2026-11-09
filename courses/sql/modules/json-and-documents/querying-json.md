---
id: querying-json
title: "Querying JSON"
summary: "Reading values out of a document with the two arrow operators, a path or a subscript, and testing documents with containment and the three existence operators."
minutes: 50
objectives:
  - "Read a value with the two arrow operators and say which type each one returns"
  - "Tell a missing key from a key whose value is the JSON null"
  - "Reach a nested value with a chain, a path, a function or a subscript"
  - "Test documents with containment and with the three existence operators"
  - "Say what the json type cannot do at all, and what the other two engines do instead"
---

A document in a column is worth nothing until something can read it. The
previous lesson built documents out of rows; this one takes them apart again.
Postgres offers four spellings for reaching a value inside a document and three
operators for asking a question about one, and the whole of this lesson is
about what each of them returns, where they disagree, and which of them a
mistake quietly survives.

Three readings here account for most of the wrong answers people get out of a
document column. One is that there are two arrow operators and they return
different types, so the one that reads correctly in a select may be the wrong
one in a where clause. The second is that a missing key and a key whose value
is the JSON null are different things that look the same in almost every
output. The third is that a value read out of a document is text until somebody
casts it, and text sorts the way text sorts.

The lab is four documents in one table, with a copy of the same four in a
column of the other type for the comparison at the end. The third document has
a JSON null where the others have a number, the fourth is missing three of the
four keys, and the second has an empty array where the others have elements.
Every reading below is taken against those four rows, and the whole table fits
on the screen.

```console runnable
$ psql -w -d learner -c "select id, doc from qj_t1 order by id"
 id |                                         doc                                         
----+-------------------------------------------------------------------------------------
  1 | {"n": 10, "meta": {"ok": true, "level": 2}, "name": "one", "tags": ["red", "blue"]}
  2 | {"n": 9, "meta": {"ok": false}, "name": "two", "tags": []}
  3 | {"n": null, "meta": {"ok": true, "level": 1}, "name": "three", "tags": ["red"]}
  4 | {"name": "four"}
(4 rows)
```

The output is the first reading of the lesson and it belongs to the previous
one: the keys come back sorted by length and then by bytes rather than in the
order they were written, because the column is the document type and a document
sorts its keys. The documents are small enough to read whole, which is the
point of using four of them.

## The two arrow operators

Every document column has two operators for reading a key, and the difference
between them is the single most useful thing to know about reading documents.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select id, doc -> 'name' as arrow, doc ->> 'name' as double_arrow, pg_typeof(doc -> 'name') as arrow_type, pg_typeof(doc ->> 'name') as double_arrow_type from qj_t1 order by id"
1|"one"|one|jsonb|text
2|"two"|two|jsonb|text
3|"three"|three|jsonb|text
4|"four"|four|jsonb|text
```

The single arrow returns the value as a document and the double arrow returns
it as text. The last two columns say so in the server's own words: one is
jsonb, the other is text. For a string value the difference is visible in the
output, since the document form keeps the quotes that make it a JSON string and
the text form is the characters inside them. Everything else about the two
operators is the same, including the name of the key and what happens when it
is not there.

For a value that is not a string, the two look much more alike.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select doc -> 'n' as n_arrow, doc ->> 'n' as n_text, doc -> 'meta' as meta_arrow, doc ->> 'meta' as meta_text from qj_t1 where id = 1"
10|10|{"ok": true, "level": 2}|{"ok": true, "level": 2}
```

A number read either way prints as the digits, because the text of the number
and the document that holds it print the same. An object read either way prints
as the object, with the double arrow giving the text the server would have
printed for that document. The difference is still there in the type, and it
matters as soon as the value is used for anything: the first can be given to
another arrow operator and the second cannot.

## A missing key and a JSON null

The two look identical in most output and they are not the same thing.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select id, (doc -> 'n') is null as arrow_is_sql_null, (doc ->> 'n') is null as text_is_sql_null, jsonb_typeof(doc -> 'n') as shape, doc ? 'n' as has_key from qj_t1 order by id"
1|f|f|number|t
2|f|f|number|t
3|f|t|null|t
4|t|t||f
```

The first row has a number, the third has the JSON null, and the fourth has no
key at all. Read with the single arrow, the third row gives a document whose
shape is null and the fourth gives a SQL null, which is why the first boolean
column is false for the third row and true for the fourth. Read with the double
arrow, both give a SQL null, because the text of the JSON null is not a string
the server is willing to invent. So the double arrow cannot tell the two apart
and the single arrow can.

The two readings that answer the question directly are in the last two columns:
the shape function names the JSON null as null and gives a SQL null when there
is nothing there, and the existence operator answers whether the key is present
regardless of its value. Either is a correct way to ask; the existence operator
is the cheaper one and the one an index can serve.

The shape function has a name for all six things a document can be.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select jsonb_typeof('{}') as object, jsonb_typeof('[]') as array, jsonb_typeof('\"x\"') as string, jsonb_typeof('1') as number, jsonb_typeof('true') as boolean, jsonb_typeof('null') as json_null, jsonb_typeof(null::jsonb) is null as sql_null"
object|array|string|number|boolean|null|t
```

Five of those are JSON values, the sixth is the JSON null, and the seventh
column is the one case the function says nothing about, since a SQL null given
to a strict function comes back as a SQL null. Keeping the last two apart in
your head is most of the work of handling nulls in documents.

## Elements of an array

The same two operators take an integer instead of a key, and then they read an
array.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select doc -> 'tags' -> 0 as first, doc -> 'tags' ->> 0 as first_text, doc -> 'tags' -> 1 as second, doc -> 'tags' -> -1 as last, (doc -> 'tags' -> 9) is null as out_of_range from qj_t1 where id = 1"
"red"|red|"blue"|"blue"|t
```

The first element is at zero. A negative index counts from the end, so minus
one is the last element and is the usual way to read the most recent entry in a
list. An index past the end is not an error: it is a SQL null, exactly like a
key that is not there.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select (doc -> 'tags' -> 0) is null as empty_array_first, jsonb_array_length(doc -> 'tags') as length from qj_t1 where id = 2"
t|0
```

An empty array answers the same way for its first element, and the length
function reports zero, which is how to tell an empty array from a missing one.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select (doc -> 'tags') is null as no_tags_at_all, jsonb_array_length(doc -> 'tags') is null as length_is_null from qj_t1 where id = 4"
t|t
```

The fourth document has no array at all, so the step that would have produced
it gives a SQL null, and the length function given a SQL null returns a SQL
null rather than zero. That is the difference worth writing down: zero means
there is an array and it is empty, and a null means there is no array.

The length function is the one reading in this lesson that raises rather than
returning a null.

```console runnable
$ psql -w -d learner -c "select jsonb_array_length('{\"a\": 1}')"
ERROR:  cannot get array length of a non-array
```

A document that is not an array has no length, and the function says so instead
of guessing. Everything else in this lesson answers a wrong question with a
null.

## Chaining, and the mistake it invites

A nested value is read by applying an operator to the result of another one.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select doc -> 'meta' ->> 'level' as the_value, doc -> 'meta' -> 'level' as still_jsonb from qj_t1 where id = 1"
2|2
```

Both forms work and both read the same two steps. The rule is that every step
but the last uses the single arrow, because every step but the last has to hand
a document to the next operator, and the last step uses whichever type is
wanted. Getting that backwards is the commonest mistake in the whole subject.

```console runnable
$ psql -w -d learner -c "select doc ->> 'meta' -> 'level' from qj_t1 where id = 1"
ERROR:  operator does not exist: text -> unknown
LINE 1: select doc ->> 'meta' -> 'level' from qj_t1 where id = 1
                              ^
HINT:  No operator matches the given name and argument types. You might need to add explicit type casts.
```

The error names it exactly: there is no arrow operator that takes text on the
left. The double arrow in the middle of the chain produced text, and text is
not a document. The fix is always the same, which is to use the single arrow
for every step except the one at the end.

## A path instead of a chain

Two more operators take the whole route as an array of steps.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select doc #> '{meta,level}' as path_arrow, doc #>> '{meta,level}' as path_text, doc #> '{tags,0}' as array_step, doc #>> '{tags,0}' as array_step_text from qj_t1 where id = 1"
2|2|"red"|red
```

The path operators do in one step what the chain does in several, and the
choice between them is a matter of taste until the depth is written somewhere
other than in the query. An element of an array is named by its index written
as text, since the path is an array of text and the server converts each step
to an integer when the value it is looking at is an array.

A path that does not lead anywhere is a null rather than an error, in all four
of the ways it can fail.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select (doc #> '{}') = doc as empty_path_is_the_whole, (doc #> '{nope,level}') is null as missing_first, (doc #> '{meta,level,deeper}') is null as too_deep, (doc #> '{tags,x}') is null as not_an_index from qj_t1 where id = 1"
t|t|t|t
```

An empty path returns the whole document, which is occasionally useful and
mostly just consistent. A first step that is not there, a path that goes deeper
than the document, and a step that cannot be an array index all give a SQL
null. That last one is worth noticing: the step that is not a number is not an
error either, so a typo in a path produces no value and no complaint.

The same two operations exist as functions, which take the steps as ordinary
arguments.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select jsonb_extract_path(doc, 'meta', 'level') as as_jsonb, jsonb_extract_path_text(doc, 'meta', 'level') as as_text from qj_t1 where id = 1"
2|2
```

They are the same thing written the other way round, and the only reason to
know they exist is that they are variadic, so a path built at run time can be
passed to them.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select proname, pronargs, provariadic <> 0 as variadic from pg_proc where proname in ('jsonb_extract_path', 'jsonb_extract_path_text', 'json_extract_path', 'json_extract_path_text') and pronamespace = 'pg_catalog'::regnamespace order by proname"
json_extract_path|2|t
json_extract_path_text|2|t
jsonb_extract_path|2|t
jsonb_extract_path_text|2|t
```

Each of the four names has a single row in the catalogue, each taking two
arguments, and the last column says why: the second argument is variadic, which
is how one row accepts a document and any number of steps. The two spellings
with the b are for the document type and the other two are for the type that
stores text.

## Subscripting

Since version fourteen, the document type can also be read with brackets.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select doc['name'] as by_key, doc['meta']['level'] as nested, doc['tags'][0] as element, pg_typeof(doc['name']) as what_comes_back from qj_t1 where id = 1"
"one"|2|"red"|jsonb
```

A key in brackets, an index in brackets, and both chained to go deeper. The
last column answers the question the spelling raises: the result is a document,
exactly like the single arrow, so the same rule about the last step applies and
there is no bracket form that returns text. The subscript form exists because
assignment through it works too, which is a lesson about writing documents
rather than reading them.

```console runnable
$ psql -w -d learner -c "select doc['name'] from qj_t2 where id = 1"
ERROR:  cannot subscript type json because it does not support subscripting
LINE 1: select doc['name'] from qj_t2 where id = 1
               ^
```

The other type does not support subscripting at all, and the refusal says so in
one line.

## What the json type can do

Every reading so far was taken against the document type. The type that stores
text has the same four reading operators and nothing else.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select doc -> 'name' as arrow, doc ->> 'name' as double_arrow, doc #> '{meta,level}' as path, doc #>> '{meta,level}' as path_text from qj_t2 where id = 1"
"one"|one|2|2
```

The four arrow and path operators work identically on the type that stores
text, because reading a key out of stored text means parsing the text on every
call, which the server is willing to do. What it will not do is answer a
question about the document.

```console runnable
$ psql -w -d learner -c "select doc ? 'name' from qj_t2 where id = 1"
ERROR:  operator does not exist: json ? unknown
LINE 1: select doc ? 'name' from qj_t2 where id = 1
                   ^
HINT:  No operator matches the given name and argument types. You might need to add explicit type casts.
```

```console runnable
$ psql -w -d learner -c "select doc @> '{\"name\": \"one\"}' from qj_t2 where id = 1"
ERROR:  operator does not exist: json @> unknown
LINE 1: select doc @> '{"name": "one"}' from qj_t2 where id = 1
                   ^
HINT:  No operator matches the given name and argument types. You might need to add explicit type casts.
```

Neither the existence operator nor the containment operator exists for that
type, and the refusal in both cases is that there is no such operator rather
than a complaint about the document. Nobody wrote a containment operator for a
type that would have to be parsed on every row.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select (select count(*) from pg_operator where oprleft = 'json'::regtype) as json_operators, (select count(*) from pg_operator where oprleft = 'jsonb'::regtype) as jsonb_operators"
6|24
```

Six operators against twenty four is the whole of the difference, and the four
in the first column are the reading operators this lesson started with, plus
the two equality operators the parser needs.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select oprname, oprright::regtype as right_argument, oprresult::regtype as result from pg_operator where oprleft = 'jsonb'::regtype and oprname in ('->', '->>', '#>', '#>>', '?', '?|', '?&', '@>', '<@') order by oprname, right_argument"
#>|text[]|jsonb
#>>|text[]|text
->|integer|jsonb
->|text|jsonb
->>|integer|text
->>|text|text
<@|jsonb|boolean
?|text|boolean
?&|text[]|boolean
?||text[]|boolean
@>|jsonb|boolean
```

Eleven rows for the nine names this lesson uses, since the two arrow operators
each have a row for a key and a row for an index. The three existence operators
take text and an array of text, the two containment operators take a document
on both sides, and the two path operators take an array of text. Everything in
the right hand column is either a document, text, or a boolean, which is a fair
summary of what reading a document can produce.

## The wrong shape, and the one surprise

Asking for a key of an array, or an index of an object, is not an error.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select ('3'::jsonb -> 'a') is null as scalar_key, ('{\"a\": 1}'::jsonb -> 0) is null as object_index, ('[1,2]'::jsonb -> 'a') is null as array_key, ('3'::json -> 'a') is null as json_scalar_key, ('{\"a\": 1}'::json -> 0) is null as json_object_index"
t|t|t|t|t
```

A key of a scalar, an index of an object, and a key of an array are all SQL
nulls, for both types. This is deliberate: a document column can hold documents
of different shapes, and a reading operator that raised on the wrong shape
would make a query over mixed documents impossible to write. The cost is that a
query which silently returns nothing is indistinguishable from a query whose
assumption about the shape was wrong.

There is one exception, and it is strange enough to be worth knowing.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select '3'::jsonb -> 0 as scalar_at_zero, ('3'::jsonb -> 1) is null as scalar_at_one, '\"x\"'::jsonb -> 0 as string_at_zero, ('3'::jsonb #> '{0}') is null as same_thing_by_path"
3|t|"x"|t
```

A scalar at index zero is the scalar itself. The server treats a bare value as
an array of one for the purpose of an integer subscript, which is the same rule
that makes a scalar contained in an array further down this lesson. Index one
is a null as expected, and the path operator does not do it at all, so the two
spellings that looked interchangeable are not.

## Casting what comes out

A value read out of a document is a document or it is text. Arithmetic needs
neither.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select (doc ->> 'n')::int + 1 as from_text, (doc -> 'n')::int + 1 as from_jsonb, (doc -> 'meta' ->> 'ok')::boolean as bool_from_text, (doc -> 'meta' -> 'ok')::boolean as bool_from_jsonb from qj_t1 where id = 1"
11|11|t|t
```

Both arrows can be cast, and the two routes give the same answer: the text form
is parsed as an integer, and the document form has a cast to integer of its own
that goes through the number it holds. Booleans work the same way. For a number
the document route is slightly cheaper, since the value is already a numeric.

The two routes differ in what they say when the value is the wrong shape.

```console runnable
$ psql -w -d learner -c "select (doc ->> 'name')::int from qj_t1 where id = 1"
ERROR:  invalid input syntax for type integer: "one"
```

```console runnable
$ psql -w -d learner -c "select (doc -> 'name')::int from qj_t1 where id = 1"
ERROR:  cannot cast jsonb string to type integer
```

The text route complains about the text, naming the characters it could not
parse, and the document route complains about the shape, saying a string cannot
become an integer. The second message is the more useful one, because it is
about the document rather than about what the document happened to print as.

## Ordering by something inside the document

The type a reading operator returns decides how the rows sort, and the default
is almost never the one that was wanted.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select id, doc ->> 'n' as as_text from qj_t1 where doc ? 'n' order by doc ->> 'n'"
1|10
2|9
3|
```

Ten sorts before nine because the double arrow returns text and text compares
character by character. This is the reading to take away from the whole
section: a sort or a comparison on the double arrow is a text sort, whatever
the document holds.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select id, (doc ->> 'n')::int as as_int from qj_t1 where doc ? 'n' and doc -> 'n' <> 'null' order by (doc ->> 'n')::int"
2|9
1|10
```

Cast and the numbers sort as numbers. The filter is doing two jobs here, since
the key has to exist and its value has to not be the JSON null, because casting
a null to an integer gives a null and a null in an order by goes last rather
than raising.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select id, doc -> 'n' as as_jsonb from qj_t1 where doc ? 'n' order by doc -> 'n'"
3|null
2|9
1|10
```

Sorting by the single arrow sorts documents against each other, which has its
own defined order: the JSON null sorts before every number, and the order
across shapes is fixed by the type rather than by the values. That is a
consistent answer to a question nobody usually means to ask.

## Comparing without casting

The same three types produce three different answers to one question.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select count(*) filter (where doc ->> 'n' > '5') as text_compare, count(*) filter (where (doc ->> 'n')::int > 5) as int_compare, count(*) filter (where doc -> 'n' > '5') as jsonb_compare from qj_t1 where jsonb_typeof(doc -> 'n') = 'number'"
1|2|2
```

The filter keeps the two documents whose value is a number. Compared as text,
one of them is greater than five, because the text ten begins with a one.
Compared as integers, both are. Compared as documents, both are, because
document comparison compares numbers as numbers. So the document comparison
happens to be right here and the text comparison is wrong, which is the
opposite of what most people expect from the two operators.

Comparing a document against a literal has one more trap in it.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select count(*) filter (where doc -> 'name' = '\"one\"') as quoted_literal, count(*) filter (where doc ->> 'name' = 'one') as text_compare from qj_t1"
1|1
```

The single arrow returns a document, so the literal it is compared against has
to be a document too, and the document for the string one is the three
characters with the quotes. The double arrow returns text and compares against
text. Both find the one row.

```console runnable
$ psql -w -d learner -c "select count(*) from qj_t1 where doc -> 'name' = 'one'"
ERROR:  invalid input syntax for type json
LINE 1: select count(*) from qj_t1 where doc -> 'name' = 'one'
                                                         ^
DETAIL:  Token "one" is invalid.
CONTEXT:  JSON data, line 1: one
```

Writing the literal without the quotes gives the parse error for the document
type, with the detail line naming the token it could not make sense of. The
message is about JSON rather than about the comparison, because the literal was
being converted to a document before the operator was reached.

Then there is the third way to write the same filter.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select count(*) filter (where doc ->> 'n' = '10') as by_text, count(*) filter (where doc @> '{\"n\": 10}') as by_containment, count(*) filter (where doc @> '{\"n\": 10.0}') as numeric_equality, count(*) filter (where doc ->> 'n' = '10.0') as text_of_a_decimal from qj_t1"
1|1|1|0
```

The first three columns find the same row three ways. The fourth is the
interesting one: the containment test matches a literal written as a decimal,
because inside a document the number ten and the number ten point zero are the
same numeric, while the text of the value is the characters the server prints
and those are not the same at all. So containment compares values and the
double arrow compares printed text, which is a difference that turns up with
every number that could have been written more than one way.

Key names get no such generosity.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select ('{\"A\": 1}'::jsonb ->> 'a') is null as case_matters, '{\"a b\": 1}'::jsonb ->> 'a b' as space_in_key, '{\"\": 1}'::jsonb ->> '' as empty_key"
t|1|1
```

A key is matched as bytes, so case matters, a space in a key name is just part
of the name, and the empty string is a usable key. There is no normalisation of
any kind.

## Containment

The containment operator asks whether one document is inside another, which for
an object means asking about pairs rather than about keys.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select id, doc @> '{\"name\": \"one\"}' as has_that_name, doc @> '{\"meta\": {\"ok\": true}}' as nested_pair, doc @> '{\"tags\": [\"red\"]}' as tagged_red from qj_t1 order by id"
1|t|t|t
2|f|f|f
3|f|t|t
4|f|f|f
```

The first column finds the one document with that name. The second asks about a
pair nested inside another object and finds the two documents that have it. The
third asks about an element of an array and finds the two documents whose array
holds it. All three are single operator questions, which is the whole appeal:
the shape of the question is the shape of the answer.

The rules the operator follows are worth seeing on literals, where nothing is
hidden.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select '{\"a\": 1}'::jsonb <@ '{\"a\": 1, \"b\": 2}' as the_other_way, '[1,2,3]'::jsonb @> '[1,2,2]' as duplicates_ignored, '[1,2,3]'::jsonb @> '[3,1]' as order_ignored, '[1,2,3]'::jsonb @> '1' as scalar_in_an_array"
t|t|t|t
```

The second operator is the same test with the arguments the other way round,
which is occasionally easier to read. For arrays the test is about elements and
not about positions or counts, so duplicates and order make no difference. The
last column is the special case: a scalar is contained in an array that holds
it, which is the rule that makes a tag search work without wrapping the tag in
brackets.

An empty right hand side is contained in anything of the same shape.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select '{\"a\": {\"b\": 1}}'::jsonb @> '{\"a\": {}}' as empty_object, '{\"a\": [1,2]}'::jsonb @> '{\"a\": []}' as empty_array, '{\"a\": 1}'::jsonb @> '{}' as empty_document"
t|t|t
```

An empty object inside an object, an empty array inside an array, and an empty
document inside a document are all true, which is consistent and occasionally
surprising in a query built by hand from user input.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select '{\"a\": [{\"b\": 1, \"c\": 2}]}'::jsonb @> '{\"a\": [{\"b\": 1}]}' as partial_object_in_an_array, '{\"a\": [1,2]}'::jsonb @> '{\"a\": 1}' as scalar_one_level_down, '{\"a\": [1,2]}'::jsonb @> '{\"a\": [1]}' as the_same_thing_as_an_array"
t|f|t
```

The first column is the useful one: a partial object inside an array matches, so
asking for one key of one element of a list of objects is a containment test and
nothing more. The second column is the documented exception to the scalar rule
from above: a bare scalar matches an array only at the top level, so one level
down it has to be written as an array, which the third column does.

## Does the key exist

Three operators ask about keys rather than about pairs.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select id, doc ? 'meta' as has_meta, doc ?| array['meta','nope'] as any_of_two, doc ?& array['meta','name'] as both_of_two from qj_t1 order by id"
1|t|t|t
2|t|t|t
3|t|t|t
4|f|f|f
```

The first asks for one key, the second for any of several, the third for all of
several. The fourth document has none of them, which is the only reason the
three columns are not identical. All three take the key as text, or an array of
text, and none of them looks at the value.

What they look at is the top level, and only the top level.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select '{\"a\": {\"b\": 1}}'::jsonb ? 'b' as nested_key, ('{\"a\": {\"b\": 1}}'::jsonb -> 'a') ? 'b' as after_one_step, '[\"a\",\"b\"]'::jsonb ? 'a' as array_element, '[1,2]'::jsonb ? '1' as number_element"
f|t|t|f
```

A key nested inside another object is not found, and the same question asked
after one step down is. That is the rule: the existence operators do not
descend. The third column is the other half of the design, since the same
operator asked of an array tests whether the array holds that string, which is
what makes a tag search a single operator. The fourth column says the element
has to be a string, so a number in an array is not found by the existence test
even when it is written the same way.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select id, doc -> 'tags' ? 'red' as tagged_red from qj_t1 order by id"
1|t
2|f
3|t
4|
```

Which is how the tag search reads in practice: a step to the array and then the
existence test. The fourth row is empty rather than false, because the step
produced a SQL null and the operator is strict.

The null value is where containment and existence part company.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select id, doc ? 'n' as key_exists, doc @> '{\"n\": null}' as contains_the_null, doc -> 'n' = 'null' as equals_the_null from qj_t1 order by id"
1|t|f|f
2|t|f|f
3|t|t|t
4|f|f|
```

The key exists in the first three documents, so the first column is true for
all three. Only the third contains the pair whose value is the JSON null, and
only the third compares equal to the JSON null. So existence answers whether
the key is there, containment answers whether the pair is there, and the two
questions have different answers for exactly the rows that hold a null.

## Nulls on either side

```console runnable
$ psql -w -d learner -tA -F '|' -c "select (null::jsonb -> 'a') is null as null_document, ('{\"a\": 1}'::jsonb -> null) is null as null_key, ('{\"a\": 1}'::jsonb @> null) is null as null_right_side, coalesce('{\"a\": 1}'::jsonb ->> 'nope', 'a default') as with_a_default"
t|t|t|a default
```

Every operator in this lesson is strict in both arguments, so a null document,
a null key or a null right hand side gives a null answer rather than an error.
The last column is the habit worth keeping: a missing key read with the double
arrow is a SQL null, and a default belongs in the query rather than in the
document.

## What the planner does with either filter

Two thousand more documents go in, so the plans are about something.

```console runnable
$ psql -w -q -d learner -c "insert into qj_t1 select g, jsonb_build_object('name', 'r' || g, 'n', g % 100, 'tags', jsonb_build_array('red'), 'meta', jsonb_build_object('ok', true, 'level', g % 5)) from generate_series(100, 2099) g" -c "analyze qj_t1" > /dev/null
```

```console runnable
$ psql -w -d learner -c "explain (analyze, timing off, costs off, buffers off) select count(*) from qj_t1 where doc ->> 'name' = 'r500'" | grep -v "Time:"
                       QUERY PLAN                        
---------------------------------------------------------
 Aggregate (actual rows=1.00 loops=1)
   ->  Seq Scan on qj_t1 (actual rows=1.00 loops=1)
         Filter: ((doc ->> 'name'::text) = 'r500'::text)
         Rows Removed by Filter: 2003
(6 rows)
```

```console runnable
$ psql -w -d learner -c "explain (analyze, timing off, costs off, buffers off) select count(*) from qj_t1 where doc @> '{\"name\": \"r500\"}'" | grep -v "Time:"
                     QUERY PLAN                     
----------------------------------------------------
 Aggregate (actual rows=1.00 loops=1)
   ->  Seq Scan on qj_t1 (actual rows=1.00 loops=1)
         Filter: (doc @> '{"name": "r500"}'::jsonb)
         Rows Removed by Filter: 2003
(6 rows)
```

Both filters are sequential scans, both read the whole table, and both remove
the same two thousand and three rows. Without an index there is nothing to
choose between the two spellings, which is worth stating plainly because the
next two lessons are about the index that changes it: the containment and
existence operators are the ones a document index can serve, and the double
arrow needs an index on the expression. See the module on [[indexes]] for what
an index on an expression is, and the module on
[[the-other-index-types]] for the access method that handles containment.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select count(*) filter (where doc ->> 'name' = 'r500') as by_text, count(*) filter (where doc @> '{\"name\": \"r500\"}') as by_containment, count(*) filter (where doc ? 'meta') as has_meta, count(*) filter (where doc -> 'tags' ? 'red') as tagged_red from qj_t1"
1|1|2003|2002
```

The same four questions over two thousand and four documents. The generated
documents all have a meta key and all have the red tag, which is why the last
two columns are near the row count, and the first two find exactly one document
each.

```console runnable
$ psql -w -q -d learner -c "delete from qj_t1 where id >= 100" -c "analyze qj_t1" > /dev/null
```

The extra documents go away again, leaving the four the lesson started with.

## The same reading in MySQL

MySQL has one document type and reads it with the same two arrow operators,
which take a path rather than a key.

```console runnable
$ mysql learner -e "select id, doc from qj_t1 order by id"
id	doc
1	{"n": 10, "meta": {"ok": true, "level": 2}, "name": "one", "tags": ["red", "blue"]}
2	{"n": 9, "meta": {"ok": false}, "name": "two", "tags": []}
3	{"n": null, "meta": {"ok": true, "level": 1}, "name": "three", "tags": ["red"]}
4	{"name": "four"}
```

```console runnable
$ mysql learner -e "select id, doc -> '$.name' as arrow, doc ->> '$.name' as double_arrow from qj_t1 order by id"
id	arrow	double_arrow
1	"one"	one
2	"two"	two
3	"three"	three
4	"four"	four
```

The same documents, the same sorted keys, and the same two operators, except
that both of them want a path expression. The dollar is the whole document, a
dot names a key, and brackets name an element. The single arrow gives the
document form with the quotes and the double arrow gives the value, exactly as
in Postgres.

```console runnable
$ mysql learner -e "select json_extract(doc, '$.name') as extracted, json_unquote(json_extract(doc, '$.name')) as unquoted, json_value(doc, '$.name') as value_of, doc -> '$.meta.level' as nested, doc -> '$.tags[0]' as element from qj_t1 where id = 1"
extracted	unquoted	value_of	nested	element
"one"	one	one	2	"red"
```

The arrow is shorthand for the extraction function, and the double arrow is
shorthand for that function wrapped in the unquoting one. There is also a third
function, added in a later version, which does both and can be told what type
to return. Nested keys and array elements are written into the path rather than
chained.

```console runnable
$ mysql learner -e "select doc -> 'name' from qj_t1 where id = 1"
ERROR 3143 (42000) at line 1: Invalid JSON path expression. The error is around character position 1.
```

A bare key is not a path, and the refusal is about the path expression with the
position in it, which is the one place MySQL is stricter than it looks: there is
no shorthand for the dollar and the dot.

```console runnable
$ mysql learner -e "select id, doc -> '$.n' as arrow, (doc -> '$.n') is null as is_sql_null, json_value(doc, '$.n' returning signed) as typed from qj_t1 where id in (1, 3, 4) order by id"
id	arrow	is_sql_null	typed
1	10	0	10
3	null	0	NULL
4	NULL	1	NULL
```

The three rows are the three cases from the start of this lesson. The document
with a number gives the number. The document whose value is the JSON null gives
the JSON null and is not a SQL null, which the second column proves. The
document with no such key gives a SQL null. The typed function returns a SQL
null for both of the last two, which collapses the distinction that the arrow
preserves.

```console runnable
$ mysql learner -e "select id, json_contains(doc, '{\"name\": \"one\"}') as has_that_name, json_contains_path(doc, 'one', '$.n') as has_n, json_contains_path(doc, 'all', '$.n', '$.meta') as has_both from qj_t1 order by id"
id	has_that_name	has_n	has_both
1	1	1	1
2	0	1	1
3	0	1	1
4	0	0	0
```

Containment is a function rather than an operator, and it takes the candidate
on the right the way the Postgres operator does. The path existence function
takes a word for whether one or all of the paths have to be present, and then
any number of paths, which covers both of the Postgres operators that take an
array.

```console runnable
$ mysql learner -e "select 'red' member of (doc -> '$.tags') as tagged, json_overlaps(doc -> '$.tags', '[\"red\"]') as overlaps, json_search(doc, 'one', 'red') as found_at from qj_t1 where id = 1"
tagged	overlaps	found_at
1	1	"$.tags[0]"
```

Three more ways to ask. The membership operator reads almost like English and
tests one value against an array. The overlap function asks whether two
documents have anything in common, which Postgres has no equivalent of. The
search function returns the path where a value was found rather than a boolean,
which is a different kind of question altogether.

```console runnable
$ mysql learner -e "select id, json_type(json_extract(doc, '$.n')) as n_shape, json_length(doc -> '$.tags') as tags_length from qj_t1 order by id"
id	n_shape	tags_length
1	INTEGER	2
2	INTEGER	0
3	NULL	1
4	NULL	NULL
```

The shape function names the type of a value, with the JSON null coming back as
the word and a missing path as a SQL null, and it names a number more precisely
than Postgres does by saying integer rather than number. The length function is
the array length and gives a SQL null for the document with no array, exactly
as in Postgres.

```console runnable
$ mysql learner -e "select json_keys(doc) as the_keys, json_depth(doc) as depth, (select count(*) from qj_t1 where doc ->> '$.n' = '10') as matched_by_text from qj_t1 where id = 1"
the_keys	depth	matched_by_text
["n", "meta", "name", "tags"]	3	1
```

The key listing is a document of its own, sorted the same way the keys are
stored. The depth function has no Postgres equivalent. The last column is the
filter written with the double arrow, which finds the one document, and is the
same text comparison with the same risks.

## The same reading in SQLite

SQLite has no document type, so a document is text in a column, and the two
arrow operators arrived in version three point three eight.

```console runnable
$ sqlite3 qj.db "create table qj_t1 (id integer primary key, doc text); insert into qj_t1 values (1, '{\"name\": \"one\", \"n\": 10, \"tags\": [\"red\", \"blue\"], \"meta\": {\"ok\": true, \"level\": 2}}'), (2, '{\"name\": \"two\", \"n\": 9, \"tags\": [], \"meta\": {\"ok\": false}}'), (4, '{\"name\": \"four\"}')"
```

```console runnable
$ sqlite3 -table qj.db "select id, doc -> '$.name' as arrow, doc ->> '$.name' as double_arrow, doc -> 'name' as bare_key, doc ->> 'name' as bare_key_text from qj_t1 order by id"
+----+--------+--------------+----------+---------------+
| id | arrow  | double_arrow | bare_key | bare_key_text |
+----+--------+--------------+----------+---------------+
| 1  | "one"  | one          | "one"    | one           |
| 2  | "two"  | two          | "two"    | two           |
| 4  | "four" | four         | "four"   | four          |
+----+--------+--------------+----------+---------------+
```

The two operators behave like the MySQL ones, with the single arrow giving the
document form and the double arrow giving the value. The difference is in the
third and fourth columns: a path that does not begin with a dollar is taken as
a key of the top level object, so the bare key spelling that MySQL refuses is
the shorthand SQLite offers. An integer on the right is taken as an array index
the same way.

```console runnable
$ sqlite3 -table qj.db "select json_extract(doc, '$.meta.level') as extracted, doc -> '$.meta' ->> 'level' as chained, doc ->> '$.tags[0]' as element, doc -> 'tags' -> 0 as by_number from qj_t1 where id = 1"
+-----------+---------+---------+-----------+
| extracted | chained | element | by_number |
+-----------+---------+---------+-----------+
| 2         | 2       | red     | "red"     |
+-----------+---------+---------+-----------+
```

The extraction function is the older spelling and does the same work. The
second column chains the two operators, which works because the single arrow
returns text containing a document and the engine tracks that it is a document
rather than a string. An element is named in the path or reached with a bare
integer.

```console runnable
$ sqlite3 -table qj.db "select json_type(doc, '$.n') as n_shape, json_array_length(doc, '$.tags') as tags_length, typeof(doc -> '$.n') as arrow_type, typeof(doc ->> '$.n') as text_type from qj_t1 where id = 1"
+---------+-------------+------------+-----------+
| n_shape | tags_length | arrow_type | text_type |
+---------+-------------+------------+-----------+
| integer | 2           | text       | integer   |
+---------+-------------+------------+-----------+
```

The shape function names the type at a path, and the array length function
takes the path as a second argument rather than needing a step first. The last
two columns are the reading that explains the whole design: the single arrow
returns text, always, because the result is a document and a document is text
to this engine, while the double arrow returns the SQL value with the SQL type,
which here is an integer.

```console runnable
$ sqlite3 -table qj.db "select doc -> '$.meta' as object_arrow, doc ->> '$.meta' as object_text, json_extract(doc, '$.nope') is null as missing_key from qj_t1 where id = 1"
+-----------------------+-----------------------+-------------+
|     object_arrow      |      object_text      | missing_key |
+-----------------------+-----------------------+-------------+
| {"ok":true,"level":2} | {"ok":true,"level":2} | 1           |
+-----------------------+-----------------------+-------------+
```

An object read with either operator prints the same, since the engine has no
quotes to strip from an object, and the output is minified because the engine
stores and prints documents without spaces. A path that does not exist is a SQL
null, as everywhere else.

```console runnable
$ sqlite3 qj.db "select doc @> '{\"name\": \"one\"}' from qj_t1 where id = 1"
Error: in prepare, unrecognized token: "@"
  select doc @> '{"name": "one"}' from qj_t1 where id = 1
             ^--- error here
```

There is no containment operator and nothing like one, so the question this
lesson asked with one character is a query over the elements, which is the
subject of a later lesson in this module.

```console runnable
$ sqlite3 -table qj.db "select count(*) as json_functions from pragma_function_list where name like 'json%'"
+----------------+
| json_functions |
+----------------+
| 32             |
+----------------+
```

Thirty two functions is the whole document toolkit, and the two operators are
shorthand for one of them.

## Clearing up

```console runnable
$ psql -w -q -d learner -c "drop table qj_t1, qj_t2" > /dev/null
```

```console runnable
$ mysql learner -e "drop table qj_t1" > /dev/null
```

```console runnable
$ rm -f qj.db
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select count(*) as lab_relations from pg_class where relname like 'qj#_%' escape '#'"
0
```

Both tables go, the MySQL table goes, the database file goes, and the count of
lab relations is zero.

## What to remember

There are two arrow operators and the difference is the type they return: the
single arrow returns a document and the double arrow returns text. Every step
of a chain but the last uses the single arrow, because every step but the last
has to hand a document to the next operator.

A missing key and a key whose value is the JSON null are different things. The
single arrow tells them apart and the double arrow does not; the shape function
and the existence operator both answer the question directly.

A reading operator asked a question about the wrong shape returns a SQL null
rather than raising, which keeps queries over mixed documents writable and
makes a wrong assumption about the shape invisible.

The path operators do in one step what a chain does in several, and a path that
leads nowhere is a null in all four of the ways it can fail, including a step
that could never have been an array index.

A sort or a comparison on the double arrow is a text sort. The cast belongs in
the query, and the number ten sorts before the number nine until somebody
writes it.

Containment asks about pairs and compares values, so it matches a number
written as a decimal that the double arrow would not. The existence operators
ask about keys at the top level only, and asked of an array they test whether it
holds that string.

Without an index the double arrow and the containment operator produce the same
sequential scan. With one they do not, which is what the lesson on indexing
documents is about.

The type that stores text has the four reading operators and neither of the
testing ones, so a column that will be asked questions wants the document type.
MySQL spells the same readings with a path and a set of functions, and SQLite
has the two operators and no containment at all.
```quiz
id: qj-q1
question: What is the difference between the single arrow and the double arrow?
options:
  - text: The single arrow returns the value as a document and the double arrow returns it as text
    correct: true
    explain: Both take the same key or index and both return a SQL null when there is nothing there. The only difference is the type, which the type function reports as jsonb for one and text for the other. For a string value the document form keeps the quotes that make it a JSON string and the text form is the characters inside them. The type is what decides whether the result can be handed to another arrow operator.
  - text: The single arrow reads keys and the double arrow reads array indexes
    why: Both read either. Each of the two operators has a catalogue row for a text argument and one for an integer argument.
  - text: The double arrow descends two levels at once
    why: Neither descends more than one step. Two steps means two operators or a path.
  - text: The single arrow raises on a missing key and the double arrow returns a null
    why: Both return a SQL null for a missing key. Neither raises.
```
```quiz
id: qj-q2
question: A key whose value is the JSON null and a key that is not there at all. Which readings tell them apart?
options:
  - text: The single arrow, the shape function and the existence operator tell them apart, and the double arrow does not
    correct: true
    explain: The single arrow gives a document whose shape is null for the first and a SQL null for the second, so testing the result for null answers the question. The shape function names the first null and returns a SQL null for the second. The existence operator answers whether the key is present whatever its value. The double arrow returns a SQL null for both, because the text of the JSON null is not a string the server will invent.
  - text: Only the shape function can tell them apart
    why: The single arrow and the existence operator both answer it too, and the existence operator is the cheapest of the three.
  - text: The double arrow returns the four characters of the word null for the first
    why: It returns a SQL null. Nothing prints the word null for a text reading of a JSON null.
  - text: Nothing can tell them apart, which is why documents should not hold nulls
    why: Three separate readings tell them apart. The distinction is awkward, not invisible.
```
```quiz
id: qj-q3
question: Why does a chain like doc with a double arrow then a single arrow fail?
options:
  - text: The double arrow returned text, and there is no arrow operator that takes text on the left
    correct: true
    explain: The error names it exactly, since the operator does not exist for text on the left. Every step of a chain but the last has to produce a document for the next operator to read, so every step but the last uses the single arrow and only the final step chooses the type it wants. The same mistake written with a path cannot happen, because a path takes all its steps at once.
  - text: The key in the second step does not exist at that depth
    why: The failure is at parse time and is about types. A key that does not exist gives a null rather than an error.
  - text: The two operators have different precedence, so they bind in the wrong order
    why: They have the same precedence and bind left to right, which is what produces the text the second operator cannot take.
  - text: A chain is limited to one step unless brackets are used
    why: A chain of single arrows can be as long as the document is deep.
```
```quiz
id: qj-q4
question: A path with a step that is not a number, pointed at an array. What happens?
options:
  - text: It returns a SQL null, like every other path that leads nowhere
    correct: true
    explain: The four ways a path can fail are a first step that is not there, a path deeper than the document, a step that cannot be an array index, and a path that simply does not match, and all four give a SQL null. That makes a typo in a path produce no value and no complaint, which is the price of letting one query read documents of different shapes.
  - text: It raises an error naming the position of the step that is not an integer
    why: Nothing raises. The reading operators in this lesson answer a wrong question with a null.
  - text: It returns the whole document, as an empty path does
    why: Only a genuinely empty path returns the whole document.
  - text: It returns the first element of the array
    why: It returns nothing. The step is not converted to zero.
```
```quiz
id: qj-q5
question: Why does ten sort before nine when the rows are ordered by the double arrow?
options:
  - text: The double arrow returns text, so the sort is a text sort and the character one comes before the character nine
    correct: true
    explain: This is the most common wrong answer a document column gives. The operator returns text, text compares character by character, and nothing about the document says the value was a number. Casting the result makes the numbers sort as numbers. Sorting by the single arrow instead sorts documents against each other, which has its own fixed order in which the JSON null comes before every number.
  - text: The rows are being sorted by the key name rather than by the value
    why: The order by names the value. The key name is the same for every row.
  - text: The document type stores numbers as strings
    why: It stores them as numerics. The text came from the operator, not from the storage.
  - text: The sort is correct and ten really is less than nine in the document order
    why: Document order compares numbers as numbers. The text sort is the one that puts ten first.
```
```quiz
id: qj-q6
question: Containment finds a document whose value is ten when the literal is written as ten point zero, and the double arrow does not. Why?
options:
  - text: Containment compares values, and inside a document those two literals are the same numeric, while the double arrow compares the characters the server prints
    correct: true
    explain: A number in a document is a numeric, and the two spellings are equal as numerics, so the containment test matches. The double arrow produces the text of the stored value, and those characters are not the characters of the decimal spelling. The same difference turns up with every number that could have been written more than one way, which is most of them.
  - text: Containment casts both sides to text first
    why: It does the opposite. The text comparison is the one that fails.
  - text: The double arrow rounds the value before comparing
    why: It does not change the value at all. It prints what is stored.
  - text: Containment ignores the type of the value entirely
    why: It compares values of the same type. A string ten would not match a number ten.
```
```quiz
id: qj-q7
question: What do the three existence operators look at?
options:
  - text: Keys at the top level only, or the string elements of an array, and never the values
    correct: true
    explain: A key nested inside another object is not found until a step has been taken down to it. Asked of an array, the operator tests whether the array holds that string, which is what makes a tag search a single operator, and a number in the array is not found even when the text looks the same. None of the three looks at the value of a pair, which is where containment differs, since existence says the key is there and containment says the pair is there.
  - text: Every key at every depth
    why: They do not descend. That is the reading the nested case in the lesson proves.
  - text: Keys and their values, which is why containment is redundant
    why: They never look at values. The row whose value is the JSON null has the key and does not contain the pair.
  - text: Only the elements of arrays
    why: They work on objects too, which is their main use.
```
```quiz
id: qj-q8
question: A column of documents will be asked containment and existence questions. Which type should it be?
options:
  - text: The document type, since the type that stores text has the four reading operators and neither of the testing ones
    correct: true
    explain: Six operators against twenty four is the whole difference, and the refusal for both the existence and the containment operator on the text type is that no such operator exists rather than a complaint about the document. Nobody wrote a containment operator for a type that would have to be parsed on every row. The text type can still be read with the two arrows and the two path operators, because the server is willing to parse on every call for a reading.
  - text: Either, since a cast in the query makes the operators available
    why: A cast works and costs a parse of every document on every query, which is the clearest sign the column wanted the other type.
  - text: The text type, because it keeps the document exactly as written
    why: It does, and then answers no questions about it. Keeping the bytes matters only when the exact text is the point.
  - text: Neither, because containment should be done in the application
    why: Containment is one operator and an index can serve it. Reading every document into the application to filter it is the thing to avoid.
```
```quiz
id: qj-q9
question: Without an index, what is the difference between filtering with the double arrow and filtering with containment?
options:
  - text: There is none worth having, since both produce the same sequential scan over the same rows
    correct: true
    explain: Both plans in the lesson are a sequential scan with a filter, and both remove the same two thousand and three rows. The difference appears only once there is an index, because containment and existence are the operators a document index can serve while the double arrow needs an index on the expression. Choosing between the two spellings is therefore a decision about the index that will exist, not about the scan.
  - text: Containment is always faster because it does not convert to text
    why: Both scan the whole table and the plans say the same thing. The saving is real only with an index.
  - text: The double arrow can use an ordinary index on the column
    why: An ordinary index on a document column does not help a reading of one key. The expression needs an index of its own.
  - text: Containment cannot be used in a where clause at all
    why: It is a boolean operator and belongs in a where clause. The lesson filters with it several times.
```
```task
id: p-qj-reading
title: "Reading a value out of a document"
folder: /home/learner/lab/json-reading
timeout: 300
setup: |
  mkdir -p /home/learner/lab/json-reading
  cd /home/learner/lab/json-reading
  rm -f arrows.txt arrays.txt paths.txt subscripts.txt
  psql -w -q -d learner -c "drop table if exists qa_t1, qa_t2 cascade" > /dev/null 2>&1
  psql -w -q -d learner -c "create table qa_t1 (id int primary key, doc jsonb)" -c "insert into qa_t1 values (1, '{\"name\": \"one\", \"n\": 10, \"tags\": [\"red\", \"blue\"], \"meta\": {\"ok\": true, \"level\": 2}}'), (2, '{\"name\": \"two\", \"n\": 9, \"tags\": [], \"meta\": {\"ok\": false}}'), (3, '{\"name\": \"three\", \"n\": null, \"tags\": [\"red\"], \"meta\": {\"ok\": true, \"level\": 1}}'), (4, '{\"name\": \"four\"}')" -c "create table qa_t2 (id int primary key, doc json)" -c "insert into qa_t2 select id, doc::text::json from qa_t1" > /dev/null
goal: |
  Four documents are in the database twice over, once in each of the two
  types. Read values out of them with every spelling the server has, and collect
  what each one does when there is nothing there.

  1. `arrows.txt` -- the two operators with what each one returns, a value that
     is not a string read both ways, a missing key against a JSON null, and every
     shape named
  2. `arrays.txt` -- the elements by index with the last and one past the end, the
     empty array and the document with no array at all, and the length of
     something that is not an array
  3. `paths.txt` -- the chain both ways round with the mistake it invites, the
     same two steps as a path, the four ways a path leads nowhere, and the
     function form with what the catalogue has for it
  4. `subscripts.txt` -- the bracket form with what it returns, the type that
     refuses it, the four reading operators that type does have, the two it does
     not, and nothing left behind
hints:
  - 'The single arrow returns a document and the double arrow returns text, which pg_typeof will confirm.'
  - 'A negative index counts from the end, and an index past the end is a null rather than an error.'
  - 'Every step of a chain but the last has to produce a document for the next operator.'
  - 'The four path functions each have one catalogue row, and the last column of pg_proc says why one row is enough.'
solution: |
  cd /home/learner/lab/json-reading
  rm -f arrows.txt arrays.txt paths.txt subscripts.txt
  echo "the two operators and what each returns:" >> arrows.txt
  psql -w -d learner -tA -F '|' -c "select id, doc -> 'name' as arrow, doc ->> 'name' as double_arrow, pg_typeof(doc -> 'name') as arrow_type, pg_typeof(doc ->> 'name') as double_arrow_type from qa_t1 order by id" >> arrows.txt
  echo "a value that is not a string, read both ways:" >> arrows.txt
  psql -w -d learner -tA -F '|' -c "select doc -> 'n' as n_arrow, doc ->> 'n' as n_text, doc -> 'meta' as meta_arrow, doc ->> 'meta' as meta_text from qa_t1 where id = 1" >> arrows.txt
  echo "a missing key against a json null:" >> arrows.txt
  psql -w -d learner -tA -F '|' -c "select id, (doc -> 'n') is null as arrow_is_sql_null, (doc ->> 'n') is null as text_is_sql_null, jsonb_typeof(doc -> 'n') as shape, doc ? 'n' as has_key from qa_t1 order by id" >> arrows.txt
  echo "every shape named:" >> arrows.txt
  psql -w -d learner -tA -F '|' -c "select jsonb_typeof('{}') as object, jsonb_typeof('[]') as array, jsonb_typeof('\"x\"') as string, jsonb_typeof('1') as number, jsonb_typeof('true') as boolean, jsonb_typeof('null') as json_null, jsonb_typeof(null::jsonb) is null as sql_null" >> arrows.txt
  echo "elements by index:" >> arrays.txt
  psql -w -d learner -tA -F '|' -c "select doc -> 'tags' -> 0 as first, doc -> 'tags' ->> 0 as first_text, doc -> 'tags' -> -1 as last, (doc -> 'tags' -> 9) is null as out_of_range from qa_t1 where id = 1" >> arrays.txt
  echo "the empty array:" >> arrays.txt
  psql -w -d learner -tA -F '|' -c "select (doc -> 'tags' -> 0) is null as first_element, jsonb_array_length(doc -> 'tags') as length from qa_t1 where id = 2" >> arrays.txt
  echo "the document with no array at all:" >> arrays.txt
  psql -w -d learner -tA -F '|' -c "select (doc -> 'tags') is null as no_tags, jsonb_array_length(doc -> 'tags') is null as length_is_null from qa_t1 where id = 4" >> arrays.txt
  echo "the length of something that is not an array:" >> arrays.txt
  psql -w -d learner -c "select jsonb_array_length('{\"a\": 1}')" >> arrays.txt 2>&1
  echo "the chain, both ways round:" >> paths.txt
  psql -w -d learner -tA -F '|' -c "select doc -> 'meta' ->> 'level' as the_value, doc -> 'meta' -> 'level' as still_jsonb from qa_t1 where id = 1" >> paths.txt
  echo "and the mistake it invites:" >> paths.txt
  psql -w -d learner -c "select doc ->> 'meta' -> 'level' from qa_t1 where id = 1" >> paths.txt 2>&1
  echo "the same two steps as a path:" >> paths.txt
  psql -w -d learner -tA -F '|' -c "select doc #> '{meta,level}' as path_arrow, doc #>> '{meta,level}' as path_text, doc #> '{tags,0}' as array_step, doc #>> '{tags,0}' as array_step_text from qa_t1 where id = 1" >> paths.txt
  echo "the four ways a path leads nowhere:" >> paths.txt
  psql -w -d learner -tA -F '|' -c "select (doc #> '{}') = doc as empty_path_is_the_whole, (doc #> '{nope,level}') is null as missing_first, (doc #> '{meta,level,deeper}') is null as too_deep, (doc #> '{tags,x}') is null as not_an_index from qa_t1 where id = 1" >> paths.txt
  echo "the same thing as a function:" >> paths.txt
  psql -w -d learner -tA -F '|' -c "select jsonb_extract_path(doc, 'meta', 'level') as as_jsonb, jsonb_extract_path_text(doc, 'meta', 'level') as as_text from qa_t1 where id = 1" >> paths.txt
  echo "what the catalogue has for the four of them:" >> paths.txt
  psql -w -d learner -tA -F '|' -c "select proname, pronargs, provariadic <> 0 as variadic from pg_proc where proname in ('jsonb_extract_path', 'jsonb_extract_path_text', 'json_extract_path', 'json_extract_path_text') and pronamespace = 'pg_catalog'::regnamespace order by proname" >> paths.txt
  echo "the bracket form and what it returns:" >> subscripts.txt
  psql -w -d learner -tA -F '|' -c "select doc['name'] as by_key, doc['meta']['level'] as nested, doc['tags'][0] as element, pg_typeof(doc['name']) as what_comes_back from qa_t1 where id = 1" >> subscripts.txt
  echo "the type that refuses it:" >> subscripts.txt
  psql -w -d learner -c "select doc['name'] from qa_t2 where id = 1" >> subscripts.txt 2>&1
  echo "the four reading operators on that type:" >> subscripts.txt
  psql -w -d learner -tA -F '|' -c "select doc -> 'name' as arrow, doc ->> 'name' as double_arrow, doc #> '{meta,level}' as path, doc #>> '{meta,level}' as path_text from qa_t2 where id = 1" >> subscripts.txt
  echo "and the two it does not have:" >> subscripts.txt
  psql -w -d learner -c "select doc ? 'name' from qa_t2 where id = 1" >> subscripts.txt 2>&1
  psql -w -q -d learner -c "drop table qa_t1, qa_t2" > /dev/null
  echo "what is left:" >> subscripts.txt
  psql -w -d learner -tA -F '|' -c "select count(*) as lab_relations from pg_class where relname like 'qa#_%' escape '#'" >> subscripts.txt
checks:
  - name: "the two arrow operators"
    run: cd /home/learner/lab/json-reading && test -s arrows.txt && cat arrows.txt
    expect: |
      the two operators and what each returns:
      1|"one"|one|jsonb|text
      2|"two"|two|jsonb|text
      3|"three"|three|jsonb|text
      4|"four"|four|jsonb|text
      a value that is not a string, read both ways:
      10|10|{"ok": true, "level": 2}|{"ok": true, "level": 2}
      a missing key against a json null:
      1|f|f|number|t
      2|f|f|number|t
      3|f|t|null|t
      4|t|t||f
      every shape named:
      object|array|string|number|boolean|null|t
  - name: "elements of an array"
    run: cd /home/learner/lab/json-reading && test -s arrays.txt && cat arrays.txt
    expect: |
      elements by index:
      "red"|red|"blue"|t
      the empty array:
      t|0
      the document with no array at all:
      t|t
      the length of something that is not an array:
      ERROR:  cannot get array length of a non-array
  - name: "a chain and a path"
    run: cd /home/learner/lab/json-reading && test -s paths.txt && cat paths.txt
    expect: |
      the chain, both ways round:
      2|2
      and the mistake it invites:
      ERROR:  operator does not exist: text -> unknown
      LINE 1: select doc ->> 'meta' -> 'level' from qa_t1 where id = 1
                                    ^
      HINT:  No operator matches the given name and argument types. You might need to add explicit type casts.
      the same two steps as a path:
      2|2|"red"|red
      the four ways a path leads nowhere:
      t|t|t|t
      the same thing as a function:
      2|2
      what the catalogue has for the four of them:
      json_extract_path|2|t
      json_extract_path_text|2|t
      jsonb_extract_path|2|t
      jsonb_extract_path_text|2|t
  - name: "subscripts and the other type"
    run: cd /home/learner/lab/json-reading && test -s subscripts.txt && cat subscripts.txt
    expect: |
      the bracket form and what it returns:
      "one"|2|"red"|jsonb
      the type that refuses it:
      ERROR:  cannot subscript type json because it does not support subscripting
      LINE 1: select doc['name'] from qa_t2 where id = 1
                     ^
      the four reading operators on that type:
      "one"|one|2|2
      and the two it does not have:
      ERROR:  operator does not exist: json ? unknown
      LINE 1: select doc ? 'name' from qa_t2 where id = 1
                         ^
      HINT:  No operator matches the given name and argument types. You might need to add explicit type casts.
      what is left:
      0
```

```task
id: p-qj-testing
title: "Casting, comparing and testing"
folder: /home/learner/lab/json-testing
timeout: 300
setup: |
  mkdir -p /home/learner/lab/json-testing
  cd /home/learner/lab/json-testing
  rm -f casts.txt compare.txt contain.txt exists.txt
  psql -w -q -d learner -c "drop table if exists qb_t1 cascade" > /dev/null 2>&1
  psql -w -q -d learner -c "create table qb_t1 (id int primary key, doc jsonb)" -c "insert into qb_t1 values (1, '{\"name\": \"one\", \"n\": 10, \"tags\": [\"red\", \"blue\"], \"meta\": {\"ok\": true, \"level\": 2}}'), (2, '{\"name\": \"two\", \"n\": 9, \"tags\": [], \"meta\": {\"ok\": false}}'), (3, '{\"name\": \"three\", \"n\": null, \"tags\": [\"red\"], \"meta\": {\"ok\": true, \"level\": 1}}'), (4, '{\"name\": \"four\"}')" > /dev/null
goal: |
  The same four documents are in the database. Cast what comes out of a
  document, sort by it three ways, then test the documents with containment and
  with the three existence operators.

  1. `casts.txt` -- both arrows cast with the two refusals, and the rows ordered
     by the text, by the number and by the document
  2. `compare.txt` -- one question compared three ways, the literal with its
     quotes and without, the same filter three ways with a decimal, and keys as
     bytes
  3. `contain.txt` -- containment over the table, the rules on literals, an empty
     right hand side, and the exception one level down
  4. `exists.txt` -- the three existence tests, the top level and only the top
     level, the tag search, where existence and containment part company, nulls
     on either side, and nothing left behind
hints:
  - 'Ten sorts before nine for one of the three orderings, and the cast is what fixes it.'
  - 'The single arrow returns a document, so the literal it is compared against has to be one too.'
  - 'Containment compares values, so a number written as a decimal is the same value.'
  - 'The existence operators do not descend, and asked of an array they test for a string element.'
solution: |
  cd /home/learner/lab/json-testing
  rm -f casts.txt compare.txt contain.txt exists.txt
  echo "both arrows cast:" >> casts.txt
  psql -w -d learner -tA -F '|' -c "select (doc ->> 'n')::int + 1 as from_text, (doc -> 'n')::int + 1 as from_jsonb, (doc -> 'meta' ->> 'ok')::boolean as bool_from_text, (doc -> 'meta' -> 'ok')::boolean as bool_from_jsonb from qb_t1 where id = 1" >> casts.txt
  echo "the two refusals:" >> casts.txt
  psql -w -d learner -c "select (doc ->> 'name')::int from qb_t1 where id = 1" >> casts.txt 2>&1
  psql -w -d learner -c "select (doc -> 'name')::int from qb_t1 where id = 1" >> casts.txt 2>&1
  echo "ordered by the text:" >> casts.txt
  psql -w -d learner -tA -F '|' -c "select id, doc ->> 'n' as as_text from qb_t1 where doc ? 'n' order by doc ->> 'n'" >> casts.txt
  echo "ordered by the number:" >> casts.txt
  psql -w -d learner -tA -F '|' -c "select id, (doc ->> 'n')::int as as_int from qb_t1 where doc ? 'n' and doc -> 'n' <> 'null' order by (doc ->> 'n')::int" >> casts.txt
  echo "ordered by the document:" >> casts.txt
  psql -w -d learner -tA -F '|' -c "select id, doc -> 'n' as as_jsonb from qb_t1 where doc ? 'n' order by doc -> 'n'" >> casts.txt
  echo "one question compared three ways:" >> compare.txt
  psql -w -d learner -tA -F '|' -c "select count(*) filter (where doc ->> 'n' > '5') as text_compare, count(*) filter (where (doc ->> 'n')::int > 5) as int_compare, count(*) filter (where doc -> 'n' > '5') as jsonb_compare from qb_t1 where jsonb_typeof(doc -> 'n') = 'number'" >> compare.txt
  echo "the literal with its quotes and without:" >> compare.txt
  psql -w -d learner -tA -F '|' -c "select count(*) filter (where doc -> 'name' = '\"one\"') as quoted_literal, count(*) filter (where doc ->> 'name' = 'one') as text_compare from qb_t1" >> compare.txt
  psql -w -d learner -c "select count(*) from qb_t1 where doc -> 'name' = 'one'" >> compare.txt 2>&1
  echo "the same filter three ways and a decimal:" >> compare.txt
  psql -w -d learner -tA -F '|' -c "select count(*) filter (where doc ->> 'n' = '10') as by_text, count(*) filter (where doc @> '{\"n\": 10}') as by_containment, count(*) filter (where doc @> '{\"n\": 10.0}') as numeric_equality, count(*) filter (where doc ->> 'n' = '10.0') as text_of_a_decimal from qb_t1" >> compare.txt
  echo "keys are bytes:" >> compare.txt
  psql -w -d learner -tA -F '|' -c "select ('{\"A\": 1}'::jsonb ->> 'a') is null as case_matters, '{\"a b\": 1}'::jsonb ->> 'a b' as space_in_key, '{\"\": 1}'::jsonb ->> '' as empty_key" >> compare.txt
  echo "containment over the table:" >> contain.txt
  psql -w -d learner -tA -F '|' -c "select id, doc @> '{\"name\": \"one\"}' as has_that_name, doc @> '{\"meta\": {\"ok\": true}}' as nested_pair, doc @> '{\"tags\": [\"red\"]}' as tagged_red from qb_t1 order by id" >> contain.txt
  echo "the rules, on literals:" >> contain.txt
  psql -w -d learner -tA -F '|' -c "select '{\"a\": 1}'::jsonb <@ '{\"a\": 1, \"b\": 2}' as the_other_way, '[1,2,3]'::jsonb @> '[1,2,2]' as duplicates_ignored, '[1,2,3]'::jsonb @> '[3,1]' as order_ignored, '[1,2,3]'::jsonb @> '1' as scalar_in_an_array" >> contain.txt
  echo "an empty right hand side:" >> contain.txt
  psql -w -d learner -tA -F '|' -c "select '{\"a\": {\"b\": 1}}'::jsonb @> '{\"a\": {}}' as empty_object, '{\"a\": [1,2]}'::jsonb @> '{\"a\": []}' as empty_array, '{\"a\": 1}'::jsonb @> '{}' as empty_document" >> contain.txt
  echo "the exception one level down:" >> contain.txt
  psql -w -d learner -tA -F '|' -c "select '{\"a\": [{\"b\": 1, \"c\": 2}]}'::jsonb @> '{\"a\": [{\"b\": 1}]}' as partial_object_in_an_array, '{\"a\": [1,2]}'::jsonb @> '{\"a\": 1}' as scalar_one_level_down, '{\"a\": [1,2]}'::jsonb @> '{\"a\": [1]}' as written_as_an_array" >> contain.txt
  echo "the three existence tests:" >> exists.txt
  psql -w -d learner -tA -F '|' -c "select id, doc ? 'meta' as has_meta, doc ?| array['meta','nope'] as any_of_two, doc ?& array['meta','name'] as both_of_two from qb_t1 order by id" >> exists.txt
  echo "the top level and only the top level:" >> exists.txt
  psql -w -d learner -tA -F '|' -c "select '{\"a\": {\"b\": 1}}'::jsonb ? 'b' as nested_key, ('{\"a\": {\"b\": 1}}'::jsonb -> 'a') ? 'b' as after_one_step, '[\"a\",\"b\"]'::jsonb ? 'a' as array_element, '[1,2]'::jsonb ? '1' as number_element" >> exists.txt
  echo "the tag search:" >> exists.txt
  psql -w -d learner -tA -F '|' -c "select id, doc -> 'tags' ? 'red' as tagged_red from qb_t1 order by id" >> exists.txt
  echo "where existence and containment part company:" >> exists.txt
  psql -w -d learner -tA -F '|' -c "select id, doc ? 'n' as key_exists, doc @> '{\"n\": null}' as contains_the_null, doc -> 'n' = 'null' as equals_the_null from qb_t1 order by id" >> exists.txt
  echo "nulls on either side:" >> exists.txt
  psql -w -d learner -tA -F '|' -c "select (null::jsonb -> 'a') is null as null_document, ('{\"a\": 1}'::jsonb -> null) is null as null_key, ('{\"a\": 1}'::jsonb @> null) is null as null_right_side, coalesce('{\"a\": 1}'::jsonb ->> 'nope', 'a default') as with_a_default" >> exists.txt
  psql -w -q -d learner -c "drop table qb_t1" > /dev/null
  echo "what is left:" >> exists.txt
  psql -w -d learner -tA -F '|' -c "select count(*) as lab_relations from pg_class where relname like 'qb#_%' escape '#'" >> exists.txt
checks:
  - name: "casting and ordering"
    run: cd /home/learner/lab/json-testing && test -s casts.txt && cat casts.txt
    expect: |
      both arrows cast:
      11|11|t|t
      the two refusals:
      ERROR:  invalid input syntax for type integer: "one"
      ERROR:  cannot cast jsonb string to type integer
      ordered by the text:
      1|10
      2|9
      3|
      ordered by the number:
      2|9
      1|10
      ordered by the document:
      3|null
      2|9
      1|10
  - name: "comparing a value"
    run: cd /home/learner/lab/json-testing && test -s compare.txt && cat compare.txt
    expect: |
      one question compared three ways:
      1|2|2
      the literal with its quotes and without:
      1|1
      ERROR:  invalid input syntax for type json
      LINE 1: select count(*) from qb_t1 where doc -> 'name' = 'one'
                                                               ^
      DETAIL:  Token "one" is invalid.
      CONTEXT:  JSON data, line 1: one
      the same filter three ways and a decimal:
      1|1|1|0
      keys are bytes:
      t|1|1
  - name: "containment"
    run: cd /home/learner/lab/json-testing && test -s contain.txt && cat contain.txt
    expect: |
      containment over the table:
      1|t|t|t
      2|f|f|f
      3|f|t|t
      4|f|f|f
      the rules, on literals:
      t|t|t|t
      an empty right hand side:
      t|t|t
      the exception one level down:
      t|f|t
  - name: "does the key exist"
    run: cd /home/learner/lab/json-testing && test -s exists.txt && cat exists.txt
    expect: |
      the three existence tests:
      1|t|t|t
      2|t|t|t
      3|t|t|t
      4|f|f|f
      the top level and only the top level:
      f|t|t|f
      the tag search:
      1|t
      2|f
      3|t
      4|
      where existence and containment part company:
      1|t|f|f
      2|t|f|f
      3|t|t|t
      4|f|f|
      nulls on either side:
      t|t|t|a default
      what is left:
      0
```

```task
id: p-qj-engines
title: "Either filter, and the other two engines"
folder: /home/learner/lab/json-engines
timeout: 300
setup: |
  mkdir -p /home/learner/lab/json-engines
  cd /home/learner/lab/json-engines
  rm -f plans.txt mysql.txt sqlite.txt left.txt qc.db
  psql -w -q -d learner -c "drop table if exists qc_t1 cascade" > /dev/null 2>&1
  psql -w -q -d learner -c "create table qc_t1 (id int primary key, doc jsonb)" -c "insert into qc_t1 values (1, '{\"name\": \"one\", \"n\": 10, \"tags\": [\"red\", \"blue\"], \"meta\": {\"ok\": true, \"level\": 2}}'), (2, '{\"name\": \"two\", \"n\": 9, \"tags\": [], \"meta\": {\"ok\": false}}'), (3, '{\"name\": \"three\", \"n\": null, \"tags\": [\"red\"], \"meta\": {\"ok\": true, \"level\": 1}}'), (4, '{\"name\": \"four\"}')" > /dev/null
  mysql learner -e "drop table if exists qc_t1; create table qc_t1 (id int primary key, doc json); insert into qc_t1 values (1, '{\"name\": \"one\", \"n\": 10, \"tags\": [\"red\", \"blue\"], \"meta\": {\"ok\": true, \"level\": 2}}'), (2, '{\"name\": \"two\", \"n\": 9, \"tags\": [], \"meta\": {\"ok\": false}}'), (3, '{\"name\": \"three\", \"n\": null, \"tags\": [\"red\"], \"meta\": {\"ok\": true, \"level\": 1}}'), (4, '{\"name\": \"four\"}')" > /dev/null 2>&1
goal: |
  The four documents are in Postgres and in MySQL. Put two thousand more
  into the Postgres table and measure what the planner does with either filter,
  then ask the same readings of the other two engines.

  1. `plans.txt` -- the plan for the double arrow, the plan for containment, and
     what each filter found
  2. `mysql.txt` -- the two operators with a path, the bare key that is not one,
     the functions behind them, a number and a JSON null and a missing key,
     containment and path existence, three more ways to ask, and the shape and
     the length
  3. `sqlite.txt` -- the two operators with a path and with a bare key, the
     function and the chain and an element, the shape and the length and what each
     operator returns, an object read both ways with a missing key, no containment
     at all, and how many document functions it has
  4. `left.txt` -- what is left in all three engines
hints:
  - 'Generate the extra documents with generate_series and a builder, and analyze before explaining.'
  - 'Pass timing off, costs off and buffers off to explain, and filter out the two timing lines.'
  - 'MySQL needs the dollar and the dot, and SQLite takes a bare key as shorthand for both.'
  - 'Take the extra documents out again before the counts at the end.'
solution: |
  cd /home/learner/lab/json-engines
  rm -f plans.txt mysql.txt sqlite.txt left.txt qc.db
  psql -w -q -d learner -c "insert into qc_t1 select g, jsonb_build_object('name', 'r' || g, 'n', g % 100, 'tags', jsonb_build_array('red'), 'meta', jsonb_build_object('ok', true, 'level', g % 5)) from generate_series(100, 2099) g" -c "analyze qc_t1" > /dev/null
  echo "the plan for the double arrow:" >> plans.txt
  psql -w -d learner -c "explain (analyze, timing off, costs off, buffers off) select count(*) from qc_t1 where doc ->> 'name' = 'r500'" | grep -v "Time:" >> plans.txt
  echo "the plan for containment:" >> plans.txt
  psql -w -d learner -c "explain (analyze, timing off, costs off, buffers off) select count(*) from qc_t1 where doc @> '{\"name\": \"r500\"}'" | grep -v "Time:" >> plans.txt
  echo "what each filter found:" >> plans.txt
  psql -w -d learner -tA -F '|' -c "select count(*) filter (where doc ->> 'name' = 'r500') as by_text, count(*) filter (where doc @> '{\"name\": \"r500\"}') as by_containment, count(*) filter (where doc ? 'meta') as has_meta, count(*) filter (where doc -> 'tags' ? 'red') as tagged_red from qc_t1" >> plans.txt
  psql -w -q -d learner -c "delete from qc_t1 where id >= 100" -c "analyze qc_t1" > /dev/null
  echo "the two operators with a path:" >> mysql.txt
  mysql learner -e "select id, doc -> '$.name' as arrow, doc ->> '$.name' as double_arrow from qc_t1 order by id" >> mysql.txt
  echo "a bare key is not a path:" >> mysql.txt
  mysql learner -e "select doc -> 'name' from qc_t1 where id = 1" >> mysql.txt 2>&1
  echo "the functions behind the two operators:" >> mysql.txt
  mysql learner -e "select json_extract(doc, '$.name') as extracted, json_unquote(json_extract(doc, '$.name')) as unquoted, json_value(doc, '$.name') as value_of, doc -> '$.meta.level' as nested, doc -> '$.tags[0]' as element from qc_t1 where id = 1" >> mysql.txt
  echo "a number, a json null and a missing key:" >> mysql.txt
  mysql learner -e "select id, doc -> '$.n' as arrow, (doc -> '$.n') is null as is_sql_null, json_value(doc, '$.n' returning signed) as typed from qc_t1 where id in (1, 3, 4) order by id" >> mysql.txt
  echo "containment and path existence:" >> mysql.txt
  mysql learner -e "select id, json_contains(doc, '{\"name\": \"one\"}') as has_that_name, json_contains_path(doc, 'one', '$.n') as has_n, json_contains_path(doc, 'all', '$.n', '$.meta') as has_both from qc_t1 order by id" >> mysql.txt
  echo "three more ways to ask:" >> mysql.txt
  mysql learner -e "select 'red' member of (doc -> '$.tags') as tagged, json_overlaps(doc -> '$.tags', '[\"red\"]') as overlaps, json_search(doc, 'one', 'red') as found_at from qc_t1 where id = 1" >> mysql.txt
  echo "the shape and the length:" >> mysql.txt
  mysql learner -e "select id, json_type(json_extract(doc, '$.n')) as n_shape, json_length(doc -> '$.tags') as tags_length from qc_t1 order by id" >> mysql.txt
  sqlite3 qc.db "create table qc_t1 (id integer primary key, doc text); insert into qc_t1 values (1, '{\"name\": \"one\", \"n\": 10, \"tags\": [\"red\", \"blue\"], \"meta\": {\"ok\": true, \"level\": 2}}'), (2, '{\"name\": \"two\", \"n\": 9, \"tags\": [], \"meta\": {\"ok\": false}}'), (4, '{\"name\": \"four\"}')"
  echo "the two operators, with a path and with a bare key:" >> sqlite.txt
  sqlite3 -table qc.db "select id, doc -> '$.name' as arrow, doc ->> '$.name' as double_arrow, doc -> 'name' as bare_key, doc ->> 'name' as bare_key_text from qc_t1 order by id" >> sqlite.txt
  echo "the function, the chain and an element:" >> sqlite.txt
  sqlite3 -table qc.db "select json_extract(doc, '$.meta.level') as extracted, doc -> '$.meta' ->> 'level' as chained, doc ->> '$.tags[0]' as element, doc -> 'tags' -> 0 as by_number from qc_t1 where id = 1" >> sqlite.txt
  echo "the shape, the length and what each operator returns:" >> sqlite.txt
  sqlite3 -table qc.db "select json_type(doc, '$.n') as n_shape, json_array_length(doc, '$.tags') as tags_length, typeof(doc -> '$.n') as arrow_type, typeof(doc ->> '$.n') as text_type from qc_t1 where id = 1" >> sqlite.txt
  echo "an object read both ways, and a missing key:" >> sqlite.txt
  sqlite3 -table qc.db "select doc -> '$.meta' as object_arrow, doc ->> '$.meta' as object_text, json_extract(doc, '$.nope') is null as missing_key from qc_t1 where id = 1" >> sqlite.txt
  echo "and no containment at all:" >> sqlite.txt
  sqlite3 qc.db "select doc @> '{\"name\": \"one\"}' from qc_t1 where id = 1" >> sqlite.txt 2>&1
  echo "how many document functions it has:" >> sqlite.txt
  sqlite3 -table qc.db "select count(*) as json_functions from pragma_function_list where name like 'json%'" >> sqlite.txt
  psql -w -q -d learner -c "drop table qc_t1" > /dev/null
  mysql learner -e "drop table qc_t1" > /dev/null
  rm -f qc.db
  echo "what is left in all three:" >> left.txt
  psql -w -d learner -tA -F '|' -c "select count(*) as lab_relations from pg_class where relname like 'qc#_%' escape '#'" >> left.txt
  mysql learner -e "select count(*) as lab_tables from information_schema.tables where table_schema = 'learner' and table_name like 'qc%'" >> left.txt
  ls qc.db >> left.txt 2>&1
checks:
  - name: "the plan for either filter"
    run: cd /home/learner/lab/json-engines && test -s plans.txt && cat plans.txt
    expect: |
      the plan for the double arrow:
                             QUERY PLAN                        
      ---------------------------------------------------------
       Aggregate (actual rows=1.00 loops=1)
         ->  Seq Scan on qc_t1 (actual rows=1.00 loops=1)
               Filter: ((doc ->> 'name'::text) = 'r500'::text)
               Rows Removed by Filter: 2003
      (6 rows)

      the plan for containment:
                           QUERY PLAN                     
      ----------------------------------------------------
       Aggregate (actual rows=1.00 loops=1)
         ->  Seq Scan on qc_t1 (actual rows=1.00 loops=1)
               Filter: (doc @> '{"name": "r500"}'::jsonb)
               Rows Removed by Filter: 2003
      (6 rows)

      what each filter found:
      1|1|2003|2002
  - name: "the same readings in MySQL"
    run: cd /home/learner/lab/json-engines && test -s mysql.txt && cat mysql.txt
    expect: |
      the two operators with a path:
      id	arrow	double_arrow
      1	"one"	one
      2	"two"	two
      3	"three"	three
      4	"four"	four
      a bare key is not a path:
      ERROR 3143 (42000) at line 1: Invalid JSON path expression. The error is around character position 1.
      the functions behind the two operators:
      extracted	unquoted	value_of	nested	element
      "one"	one	one	2	"red"
      a number, a json null and a missing key:
      id	arrow	is_sql_null	typed
      1	10	0	10
      3	null	0	NULL
      4	NULL	1	NULL
      containment and path existence:
      id	has_that_name	has_n	has_both
      1	1	1	1
      2	0	1	1
      3	0	1	1
      4	0	0	0
      three more ways to ask:
      tagged	overlaps	found_at
      1	1	"$.tags[0]"
      the shape and the length:
      id	n_shape	tags_length
      1	INTEGER	2
      2	INTEGER	0
      3	NULL	1
      4	NULL	NULL
  - name: "the same readings in SQLite"
    run: cd /home/learner/lab/json-engines && test -s sqlite.txt && cat sqlite.txt
    expect: |
      the two operators, with a path and with a bare key:
      +----+--------+--------------+----------+---------------+
      | id | arrow  | double_arrow | bare_key | bare_key_text |
      +----+--------+--------------+----------+---------------+
      | 1  | "one"  | one          | "one"    | one           |
      | 2  | "two"  | two          | "two"    | two           |
      | 4  | "four" | four         | "four"   | four          |
      +----+--------+--------------+----------+---------------+
      the function, the chain and an element:
      +-----------+---------+---------+-----------+
      | extracted | chained | element | by_number |
      +-----------+---------+---------+-----------+
      | 2         | 2       | red     | "red"     |
      +-----------+---------+---------+-----------+
      the shape, the length and what each operator returns:
      +---------+-------------+------------+-----------+
      | n_shape | tags_length | arrow_type | text_type |
      +---------+-------------+------------+-----------+
      | integer | 2           | text       | integer   |
      +---------+-------------+------------+-----------+
      an object read both ways, and a missing key:
      +-----------------------+-----------------------+-------------+
      |     object_arrow      |      object_text      | missing_key |
      +-----------------------+-----------------------+-------------+
      | {"ok":true,"level":2} | {"ok":true,"level":2} | 1           |
      +-----------------------+-----------------------+-------------+
      and no containment at all:
      Error: in prepare, unrecognized token: "@"
        select doc @> '{"name": "one"}' from qc_t1 where id = 1
                   ^--- error here
      how many document functions it has:
      +----------------+
      | json_functions |
      +----------------+
      | 32             |
      +----------------+
  - name: "nothing left behind"
    run: cd /home/learner/lab/json-engines && test -s left.txt && cat left.txt
    expect: |
      what is left in all three:
      0
      lab_tables
      0
      ls: cannot access 'qc.db': No such file or directory
```
