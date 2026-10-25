---
id: string-and-array-aggregates
title: "String and array aggregates"
summary: "How to collapse a group into one value that still contains every row: string_agg for a readable list, array_agg for a value you can take apart again, jsonb_agg and jsonb_object_agg for a document, the ORDER BY that goes inside the parentheses, the two different things these three do with a null, the rule DISTINCT imposes on that ORDER BY, and the empty group that comes back null rather than empty."
minutes: 20
objectives:
  - Collapse a group into one text value with string_agg and a separator
  - Order the elements inside an aggregate, and say why that is not the query's ORDER BY
  - Explain why string_agg drops a null and array_agg keeps one
  - Use DISTINCT inside an aggregate and read the error it causes with ORDER BY
  - Take an array back apart with cardinality, subscripting, array_to_string and unnest
  - Build a document with jsonb_agg and jsonb_object_agg, and say what duplicate keys do
  - Handle the group that matched nothing, where every one of these returns null
sources:
  - title: "PostgreSQL aggregate functions"
    url: https://www.postgresql.org/docs/18/functions-aggregate.html
  - title: "PostgreSQL aggregate expressions"
    url: https://www.postgresql.org/docs/18/sql-expressions.html#SYNTAX-AGGREGATES
resources:
  - title: "PostgreSQL array functions and operators"
    url: https://www.postgresql.org/docs/18/functions-array.html
    kind: reference
  - title: "PostgreSQL JSON functions and operators"
    url: https://www.postgresql.org/docs/18/functions-json.html
    kind: reference
---

Every aggregate so far has thrown the rows away. `count` keeps a number, `sum` keeps a total, `max`
keeps one value out of many — in each case the group goes in and a single scalar comes out, and the
individual rows are gone.

This lesson is about the aggregates that do the opposite. They still collapse a group to one value
per group, because that is what an aggregate is, but the one value they produce *contains* the
rows. `string_agg` glues them into a sentence. `array_agg` packs them into an array you can index,
slice and unpack again. `jsonb_agg` and `jsonb_object_agg` build a document. Same `GROUP BY`, same
one-row-per-group rule, but nothing is thrown away.

They also bring in two pieces of aggregate syntax you have not needed until now: an `ORDER BY`
written *inside* the function call, because the order of the elements is part of the answer, and a
`DISTINCT` written inside it too. Both of those have sharp edges, and both are in this lesson.

## A table with repeating groups

Work in the home directory for the examples. The table is seven people across three teams, with one
missing role, and one name that appears in two different teams.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS member CASCADE" \
  -c "CREATE TABLE member (id int PRIMARY KEY, team text, name text, role text, score int)" \
  -c "INSERT INTO member VALUES (1,'web','ana','lead',7),(2,'web','bo','dev',5),(3,'web','cy','dev',9),(4,'api','di',NULL,4),(5,'api','ed','lead',6),(6,'api','ana','dev',8),(7,'ops','fi','lead',3)"
$ psql -q -c "ANALYZE member"
$ psql -c "select * from member order by id"
 id | team | name | role | score 
----+------+------+------+-------
  1 | web  | ana  | lead |     7
  2 | web  | bo   | dev  |     5
  3 | web  | cy   | dev  |     9
  4 | api  | di   |      |     4
  5 | api  | ed   | lead |     6
  6 | api  | ana  | dev  |     8
  7 | ops  | fi   | lead |     3
(7 rows)
```

Row 4 has an empty cell under `role`. That is psql printing a null as nothing at all, which is the
default and is the reason a null and an empty string look identical in an aligned table. Keep that
row in mind — half this lesson turns on it.

## string_agg: the group as one sentence

`string_agg(expression, separator)` concatenates the values of every row in the group, putting the
separator between them.

```console runnable
$ psql -c "select team, string_agg(name, ', ' order by name) as names from member group by team order by team"
 team |    names    
------+-------------
 api  | ana, di, ed
 ops  | fi
 web  | ana, bo, cy
(3 rows)
```

Three groups, three rows, and each row carries all of its members. The `ops` team has one member, so
its list is one name with no separator at all — the separator goes *between* elements, not after
each one, which is exactly what you want and is the whole reason to use this instead of
concatenating in a loop.

The same thing with the bare-row flags, which is how the rest of this lesson prints:

```console runnable
$ psql -tA -F '|' -c "select team, string_agg(name, ', ' order by name) from member group by team order by team"
api|ana, di, ed
ops|fi
web|ana, bo, cy
```

`-t` drops the header and the row count, `-A` turns off the column alignment, and `-F '|'` sets the
field separator to a pipe. The separator inside `string_agg` is a comma and a space; the separator
*between columns* is the pipe. Two different separators doing two different jobs in one line.

## The ORDER BY inside the parentheses

The `order by name` above is inside the function call, not at the end of the statement. That is a
different clause with a different meaning, and the query has both:

- `order by team` at the end of the statement orders the three **result rows**.
- `order by name` inside `string_agg(...)` orders the **elements within each group**.

Drop the inner one and the elements come out in whatever order the executor happened to feed them
to the aggregate:

```console runnable
$ psql -tA -F '|' -c "select team, string_agg(name, ', ') from member group by team order by team"
api|di, ed, ana
ops|fi
web|ana, bo, cy
```

The `api` list is `di, ed, ana` — insertion order for that team, because this little table is read
in a sequential scan and the rows arrive in the order they were written. That is not a promise. The
same query over the same data can produce a different element order after an update, after a
`VACUUM`, with a different plan, or with parallel workers. **If the order matters, say so inside the
aggregate.** There is no other way to control it.

Any expression can drive it, including one you are not printing:

```console runnable
$ psql -tA -F '|' -c "select team, string_agg(name, ', ' order by score desc) from member group by team order by team"
api|ana, ed, di
ops|fi
web|cy, ana, bo
```

Names listed by descending score, with the scores nowhere in the output. `web` comes back
`cy, ana, bo` because 9, 7, 5 is that team's scores from the top.

## What happens to a null

`string_agg` skips nulls. It does not render them, and it does not leave a stray separator where one
would have been:

```console runnable
$ psql -tA -F '|' -c "select count(*), count(role), string_agg(role, ',' order by role) from member"
7|6|dev,dev,dev,lead,lead,lead
```

Seven rows in the table, six non-null roles, and six elements in the string. Row 4's null simply is
not there. This matches `count(role)`, which also ignores nulls, and it is usually what you want
from a human-readable list.

`array_agg` does the opposite. It keeps the null, as a null element:

```console runnable
$ psql -tA -F '|' -c "select team, array_agg(role order by name) from member group by team order by team"
api|{dev,NULL,lead}
ops|{lead}
web|{lead,dev,dev}
```

The `api` array has three elements and the middle one is null. That is `ana` with the role `dev`,
then `di` with no role, then `ed` with the role `lead`, in name order. The array preserves the shape
of the group; the string preserves only the values that exist.

The consequence is that the two functions disagree about how big a group is, and each of them is
right about a different question:

```console runnable
$ psql -tA -F '|' -c "select team, count(role), cardinality(array_agg(role)), count(*) from member group by team order by team"
api|2|3|3
ops|1|1|1
web|3|3|3
```

For `api`, `count(role)` says two because it counts values, while `cardinality` of the aggregated
array says three because the array has three slots and one of them is empty. `count(*)` agrees with
the array. Pick the one that answers your question, and know that for a column with no nulls the
three numbers are always identical, which is how this difference stays hidden until the day it bites.

## DISTINCT inside an aggregate

A `DISTINCT` can go inside the parentheses too, in front of the first argument:

```console runnable
$ psql -tA -c "select string_agg(distinct role, ',' order by role) from member"
dev,lead
```

Six role values, two distinct ones. The null is still skipped, so this is the distinct list of roles
that actually exist.

There is a rule attached, and it is easy to trip over. With `DISTINCT`, the `ORDER BY` can only
mention expressions that appear in the argument list:

```console runnable
$ psql -c "select string_agg(distinct role, ',' order by score) from member"
ERROR:  in an aggregate with DISTINCT, ORDER BY expressions must appear in argument list
LINE 1: select string_agg(distinct role, ',' order by score) from me...
                                                      ^
```

The reason is not arbitrary. `DISTINCT` collapses the six role values down to two, and at that point
there is no longer one `score` per element to sort by — `dev` came from three different rows with
three different scores. The server cannot pick one, so it refuses rather than choosing for you. Sort
by something that survives the deduplication, which in practice means sorting by the aggregated
value itself.

## string_agg wants text

Both arguments are text. Hand it a number and the function lookup fails before anything runs:

```console runnable
$ psql -c "select string_agg(score, ',') from member"
ERROR:  function string_agg(integer, unknown) does not exist
LINE 1: select string_agg(score, ',') from member
               ^
HINT:  No function matches the given name and argument types. You might need to add explicit type casts.
```

The `unknown` in the message is the literal `','`, which has no type yet at lookup time — the
server reports what it was given, not what it guessed. There is a `string_agg(bytea, bytea)` as
well, and neither of the two forms matches `(integer, unknown)`, so it stops. Cast the column and
it works:

```console runnable
$ psql -tA -c "select string_agg(score::text, ',' order by score) from member where team = 'api'"
4,6,8
```

The cast is the ordinary one from [[type-conversion]]; nothing about aggregation is special here
except that you have to do it before the value reaches the function.

## Taking an array back apart

The point of `array_agg` over `string_agg` is that the result is still structured. Everything in
[[more-data-types]] that works on an array works on this one.

```console runnable
$ psql -tA -F '|' -c "select team, array_agg(name order by name) from member group by team order by team"
api|{ana,di,ed}
ops|{fi}
web|{ana,bo,cy}
```

Length, two ways, which agree whenever the array is one-dimensional and not empty:

```console runnable
$ psql -tA -F '|' -c "select team, cardinality(array_agg(name)), array_length(array_agg(name),1) from member group by team order by team"
api|3|3
ops|1|1
web|3|3
```

Subscript for one element, or a slice for a range. Postgres arrays start at 1, not 0:

```console runnable
$ psql -tA -F '|' -c "select (array_agg(name order by name))[1], (array_agg(name order by name))[2:3] from member where team = 'api'"
ana|{di,ed}
```

The extra parentheses around the aggregate are required — `array_agg(name)[1]` is a syntax error,
because the subscript has to apply to the whole call.

Flatten to text when you are done, with the function `string_agg` would have given you directly:

```console runnable
$ psql -tA -F '|' -c "select array_to_string(array_agg(role order by name), ','), array_to_string(array_agg(role order by name), ',', '-') from member where team = 'api'"
dev,lead|dev,-,lead
```

With two arguments, `array_to_string` drops nulls, which is exactly `string_agg` behaviour. With a
third argument it prints that string in place of each null instead. This is the cleanest way to get
a readable list that still shows the gaps.

Unpack the array back into rows with `unnest`, which turns one array value into one row per element:

```console runnable
$ psql -tA -c "select unnest(array_agg(name order by name)) from member where team = 'api'"
ana
di
ed
```

And with `WITH ORDINALITY` to get the position alongside each element:

```console runnable
$ psql -tA -F '|' -c "select * from unnest((select array_agg(name order by name) from member where team = 'api')) with ordinality as u(name, pos)"
ana|1
di|2
ed|3
```

`WITH ORDINALITY` is a clause on a set-returning function in the `FROM` list, which is why the
aggregate had to move into a scalar subquery here. The alias `u(name, pos)` names both the function's
own column and the counter it adds.

## The case that decides between them

Strings are lossy. If a value contains the separator, the result is ambiguous and nothing tells you
so:

```console runnable
$ psql -tA -F '|' -c "select string_agg(x, ','), array_agg(x) from (values ('a,b'),('c')) t(x)"
a,b,c|{"a,b",c}
```

Two values went in. The string says `a,b,c`, which reads as three. The array says `{"a,b",c}` — it
quoted the element that contains a comma, so it still says two, and a round trip through `unnest`
gives the original pair back.

Arrays quote defensively in general, which is also how they keep a null distinct from the text
`NULL`:

```console runnable
$ psql -tA -c "select array_agg(x) from (values ('NULL'),(null::text)) t(x)"
{"NULL",NULL}
```

The quoted one is the four-character string. The bare one is a null. An array literal has to be able
to survive being parsed back in, so it quotes whatever would otherwise be read wrong. A string built
by `string_agg` has no such obligation and makes no such distinction.

So: `string_agg` when a person is going to read it, `array_agg` when a program is.

## jsonb_agg and jsonb_object_agg

The third option is a document. `jsonb_agg` builds an array, with the same inner `ORDER BY`:

```console runnable
$ psql -tA -F '|' -c "select team, jsonb_agg(name order by name) from member group by team order by team"
api|["ana", "di", "ed"]
ops|["fi"]
web|["ana", "bo", "cy"]
```

`jsonb_object_agg` takes two arguments and builds an object out of them, one key and one value per
row:

```console runnable
$ psql -tA -c "select jsonb_object_agg(name, score) from member where team = 'web'"
{"bo": 5, "cy": 9, "ana": 7}
```

The keys came out in an order nobody asked for. That is `jsonb` doing what it always does — it
stores an object as a sorted set of keys, shortest first and then by byte order, so `bo` and `cy`
precede `ana`. An inner `ORDER BY` would not change it, because the ordering is lost at storage time
rather than at build time. If you need the author's key order preserved, use `json` rather than
`jsonb`, which stores the text as written:

```console runnable
$ psql -tA -c "select json_object_agg(name, score) from member where team = 'web'"
{ "ana" : 7, "bo" : 5, "cy" : 9 }
```

Insertion order, and the original spacing around the colons. The two types are covered properly in
[[json-and-documents]]; the part that matters here is that `jsonb` normalises and `json` does not.

Normalising also means duplicate keys collapse. Aggregate the whole table, where `ana` appears
twice, and only one of her survives:

```console runnable
$ psql -tA -c "select jsonb_object_agg(name, score) from member"
{"bo": 5, "cy": 9, "di": 4, "ed": 6, "fi": 3, "ana": 8}
```

Six keys from seven rows. The value is 8, which is the `api` row — the later one wins and the
earlier one is gone, silently. `jsonb_object_agg` over a column that is not unique within the group
is a data-loss bug waiting to be found, and the way to avoid it is to group by something that makes
the key unique, or to aggregate objects into an array instead:

```console runnable
$ psql -tA -c "select jsonb_agg(jsonb_build_object('name', name, 'score', score) order by name) from member where team = 'ops'"
[{"name": "fi", "score": 3}]
```

`jsonb_build_object` takes alternating keys and values and makes one object per row; `jsonb_agg`
collects those objects into an array. Nothing collapses, because array elements have no keys to
collide.

The four functions return four different types, which matters the moment you want to index the
result or pass it on:

```console runnable
$ psql -tA -F '|' -c "select pg_typeof(string_agg(name,',')), pg_typeof(array_agg(name)), pg_typeof(jsonb_agg(name)), pg_typeof(json_agg(name)) from member"
text|text[]|jsonb|json
```

## The group that matched nothing

Every aggregate in this lesson returns null for an empty input — not an empty string, not an empty
array, not an empty JSON array:

```console runnable
$ psql -tA -F '|' -c "select string_agg(name,',') is null, array_agg(name) is null, count(*) from member where team = 'none'"
t|t|0
```

This is the same rule as `sum` over no rows from [[functions-and-operators]], and it catches people
for the same reason: a query with no `GROUP BY` over a `WHERE` that matched nothing still returns
exactly one row, and every column in it is null. Code that expects to iterate an array gets a null
instead, and code that concatenates the string gets a null that poisons the whole expression.

`coalesce` is the fix, with a literal of the right type:

```console runnable
$ psql -tA -F '|' -c "select coalesce(string_agg(name,','), ''), coalesce(array_agg(name), '{}'), coalesce(jsonb_agg(name), '[]'::jsonb) from member where team = 'none'"
|{}|[]
```

Empty string, empty array and empty JSON array. Only the first of the three is invisible, printing
as nothing at all between the start of the line and the first pipe, while the two containers print
their literal forms. That invisible first column is one more reason to prefer `is null` over
eyeballing output when you are checking for this case.

## With FILTER

These are ordinary aggregates, so the `FILTER` clause from the previous lesson attaches to them the
same way:

```console runnable
$ psql -tA -F '|' -c "select team, string_agg(name, ',' order by name) filter (where role = 'dev') from member group by team order by team"
api|ana
ops|
web|bo,cy
```

The `ops` team has no developer, so its filtered aggregate saw zero rows and returned null, printed
here as nothing after the pipe. The row still exists — `FILTER` removes rows from one aggregate's
input, never from the group.

```quiz
id: sa-inner-order
question: "In `string_agg(name, ', ' order by score desc)`, what does the `order by` control?"
options:
  - text: "The order of the elements inside each group's string, and nothing else"
    correct: true
  - text: "The order of the result rows, which makes the statement's own ORDER BY redundant"
  - text: "Both, since there is only one ORDER BY in the statement"
  - text: "Nothing, because ORDER BY is not allowed inside an aggregate"
explain: "An ORDER BY inside the parentheses sorts the values being fed to that one aggregate. The order of the result rows is still the statement's own ORDER BY at the end, and the two are independent — you normally want both."
```

```quiz
id: sa-null-handling
question: "A column has seven rows in a group, one of them null. How many elements does `string_agg` produce, and how many does `array_agg` produce?"
options:
  - text: "Six and seven — string_agg skips the null, array_agg keeps it as a null element"
    correct: true
  - text: "Seven and seven, with the null rendered as an empty element in both"
  - text: "Six and six, since every aggregate ignores nulls"
  - text: "Seven and six, since the array cannot hold a null"
explain: "string_agg drops nulls and leaves no gap and no extra separator. array_agg keeps the slot, which is why cardinality of the array can exceed count of the column."
```

```quiz
id: sa-distinct-order
question: "Why does `string_agg(distinct role, ',' order by score)` fail?"
options:
  - text: "DISTINCT collapses the values first, so there is no single score left to sort each surviving value by"
    correct: true
  - text: "Because ORDER BY and DISTINCT can never appear in the same aggregate"
  - text: "Because score is an integer and the aggregate takes text"
  - text: "Because the ORDER BY has to name a column that appears in the GROUP BY"
explain: "The error says the ORDER BY expressions must appear in the argument list. Three rows with the role dev can carry three different scores, and after deduplication there is no way to say which one should order the single remaining dev."
```

```quiz
id: sa-separator
question: "Two values, `a,b` and `c`, go into `string_agg(x, ',')`. What comes out, and what is the problem?"
options:
  - text: "`a,b,c` — the result reads as three elements and nothing records that it was two"
    correct: true
  - text: "`a,b,c` with a warning, because a value contains the separator"
  - text: 'The same thing the array form produces, with the first element quoted, because string_agg quotes a value containing the separator'
  - text: "An error, because a value may not contain the separator"
explain: 'string_agg concatenates blindly. array_agg of the same two values gives {"a,b",c}, quoting the element so that the array can be parsed back correctly. If the values are not under your control, the array is the honest form.'
```

```quiz
id: sa-dup-keys
question: "`jsonb_object_agg(name, score)` runs over rows where one name appears twice. What is in the result?"
options:
  - text: "One key for that name, holding the value from the later row; the earlier one is gone with no warning"
    correct: true
  - text: "Two keys with the same name, since JSON allows duplicates"
  - text: "An error about a duplicate key"
  - text: "One key holding an array of both values"
explain: "jsonb normalises an object to a unique sorted set of keys, so a repeated key keeps the last value written. If the key is not unique in the group, aggregate jsonb_build_object rows into a jsonb_agg array instead, where nothing can collide."
```

```quiz
id: sa-empty-group
question: "A query with no GROUP BY runs `select array_agg(name) from member where team = 'none'`, and no row matches. What comes back?"
options:
  - text: "One row containing a null — not an empty array and not zero rows"
    correct: true
  - text: "Zero rows, since the WHERE matched nothing"
  - text: "One row containing an empty array, written {}"
  - text: "One row containing an empty string"
explain: "An ungrouped aggregate query always returns exactly one row, and every one of these aggregates returns null over an empty input. Wrap it in coalesce with a literal of the right type when the caller expects a container."
```

```quiz
id: sa-why-array
question: "Which of these is the reason to reach for `array_agg` rather than `string_agg`?"
options:
  - text: "The result stays structured, so it can be subscripted, sliced and unnested back into rows"
    correct: true
  - text: "It is faster, because no string concatenation happens"
  - text: "It is the only one of the two that accepts an inner ORDER BY"
  - text: "It drops nulls, which string_agg does not"
explain: "Both accept an inner ORDER BY, and the null behaviour is the other way around. The real difference is that an array is still a value with parts — cardinality, subscripts, slices and unnest all work on it, and array_to_string flattens it to text at the end if you want that too."
```

```mistakes
- mistake: "Leaving out the inner ORDER BY and relying on the order the rows happen to come out in"
  fix: "Write `order by` inside the parentheses whenever the element order is part of the answer. The order you see today comes from the current plan over the current physical layout, and an update, a VACUUM, an index or a parallel worker can change it with no change to your query."
- mistake: "Putting the ORDER BY at the end of the statement and expecting it to order the elements"
  fix: "The statement's ORDER BY sorts the result rows. Two different clauses, two different jobs — a query that needs both writes both."
- mistake: "Using string_agg on values that can contain the separator"
  fix: "Use array_agg, which quotes an element containing the separator so the result can be parsed back, or pick a separator the data cannot contain. A string of comma-joined free text is not recoverable."
- mistake: "Treating cardinality of an aggregated array as the number of values"
  fix: "array_agg keeps nulls, so cardinality counts slots, not values. count(col) counts values. They differ exactly when the column is nullable, which is the case you were probably trying to measure."
- mistake: "Building an object with jsonb_object_agg over a key that is not unique within the group"
  fix: "Duplicates collapse to the last value written, silently. Group by something that makes the key unique, or aggregate jsonb_build_object rows into a jsonb_agg array where elements cannot collide."
- mistake: "Expecting an empty group to produce an empty string, array or JSON array"
  fix: "All of them return null over no rows, and an ungrouped query still returns one row of nulls. Wrap the call in coalesce with an empty literal of the matching type, which for jsonb means casting that literal."
- mistake: "Passing a non-text column to string_agg and reading the error as a missing function"
  fix: "Cast it. The message names the types it was handed, with unknown standing for the untyped literal separator, and the HINT about explicit type casts is the actual instruction."
```

## Practice

```task
id: sa-collect
title: "A group as one readable value"
goal: |
  In `/home/learner/lab/grouping/collect`, the setup has created
  `entry (id, lane, runner, tag, laps)` with eight rows across three lanes. Two entries have no tag,
  and one runner name appears in two different lanes.

  1. Write `names.txt`: one line per lane, `lane|runners`, where the second field is every runner in
     that lane joined by a comma and a space, in runner-name order. Lanes in lane order.
  2. Write `bylaps.txt`: the same three lines, but with the runners listed from the most laps to the
     fewest instead.
  3. Write `tags.txt`: one line, `rows|tags|list`, over the whole table — the row count, the count of
     non-null tags, and every tag joined by a comma in tag order.
  4. Write `uniq.txt`: one line, the distinct tags joined by a comma in tag order.
folder: /home/learner/lab/grouping/collect
setup: |
  mkdir -p /home/learner/lab/grouping/collect
  rm -f /home/learner/lab/grouping/collect/*.txt
  psql -q -c "DROP TABLE IF EXISTS entry CASCADE" \
    -c "CREATE TABLE entry (id int PRIMARY KEY, lane text, runner text, tag text, laps int)" \
    -c "INSERT INTO entry VALUES (1,'red','mo','fast',4),(2,'red','nia',NULL,7),(3,'red','ola','fast',2),(4,'blue','pax','slow',9),(5,'blue','quin','fast',5),(6,'green','rio',NULL,3),(7,'green','sol','slow',8),(8,'green','mo','slow',6)"
  psql -q -c "ANALYZE entry"
hints:
  - "The call is string_agg(expression, separator order by expression) — the ORDER BY lives inside the parentheses, with no comma before it."
  - "The separator inside the aggregate and the -F separator between columns are two different things."
  - "DISTINCT goes immediately before the first argument, and its ORDER BY may only name that argument."
checks:
  - name: "Each lane, listed by name"
    run: cat /home/learner/lab/grouping/collect/names.txt
    expect: |
      blue|pax, quin
      green|mo, rio, sol
      red|mo, nia, ola
  - name: "The same lanes, listed by laps"
    run: cat /home/learner/lab/grouping/collect/bylaps.txt
    expect: |
      blue|pax, quin
      green|sol, mo, rio
      red|nia, mo, ola
  - name: "Six tags out of eight rows"
    run: cat /home/learner/lab/grouping/collect/tags.txt
    expect: "8|6|fast,fast,fast,slow,slow,slow"
  - name: "Two distinct tags"
    run: cat /home/learner/lab/grouping/collect/uniq.txt
    expect: "fast,slow"
solution: |
  cd /home/learner/lab/grouping/collect
  psql -tA -F '|' -c "select lane, string_agg(runner, ', ' order by runner) from entry group by lane order by lane" > names.txt
  psql -tA -F '|' -c "select lane, string_agg(runner, ', ' order by laps desc) from entry group by lane order by lane" > bylaps.txt
  psql -tA -F '|' -c "select count(*), count(tag), string_agg(tag, ',' order by tag) from entry" > tags.txt
  psql -tA -c "select string_agg(distinct tag, ',' order by tag) from entry" > uniq.txt
  cat names.txt bylaps.txt tags.txt uniq.txt
```

```task
id: sa-arrays
title: "An aggregate you can take apart again"
goal: |
  In `/home/learner/lab/grouping/arrays`, the setup has created the same `entry` table.

  1. Write `arr.txt`: one line per lane, `lane|tags`, where the second field is the aggregated array
     of that lane's tags in runner-name order. Lanes in lane order. The missing tags must still
     occupy their slots.
  2. Write `sizes.txt`: one line per lane, `lane|tags|slots|rows` — the count of non-null tags, the
     cardinality of the aggregated tag array, and the row count. Two lanes disagree with themselves.
  3. Write `flat.txt`: one line, `a|b`, for the red lane only — its tag array flattened to a
     comma-separated string, and then flattened again with the word `none` standing in for each
     missing tag.
  4. Write `pick.txt`: one line, `a|b`, for the green lane only — the first element of its runner
     array in name order, and then elements two to three of the same array.
folder: /home/learner/lab/grouping/arrays
setup: |
  mkdir -p /home/learner/lab/grouping/arrays
  rm -f /home/learner/lab/grouping/arrays/*.txt
  psql -q -c "DROP TABLE IF EXISTS entry CASCADE" \
    -c "CREATE TABLE entry (id int PRIMARY KEY, lane text, runner text, tag text, laps int)" \
    -c "INSERT INTO entry VALUES (1,'red','mo','fast',4),(2,'red','nia',NULL,7),(3,'red','ola','fast',2),(4,'blue','pax','slow',9),(5,'blue','quin','fast',5),(6,'green','rio',NULL,3),(7,'green','sol','slow',8),(8,'green','mo','slow',6)"
  psql -q -c "ANALYZE entry"
hints:
  - "array_to_string takes an optional third argument, the text to print in place of a null element."
  - "A subscript or a slice has to apply to the whole call, so the aggregate needs its own parentheses around it."
  - "Postgres arrays are one-based, and a slice is written with a colon between the two bounds."
checks:
  - name: "The missing tags keep their slots"
    run: cat /home/learner/lab/grouping/arrays/arr.txt
    expect: |
      blue|{slow,fast}
      green|{slow,NULL,slow}
      red|{fast,NULL,fast}
  - name: "Values, slots and rows"
    run: cat /home/learner/lab/grouping/arrays/sizes.txt
    expect: |
      blue|2|2|2
      green|2|3|3
      red|2|3|3
  - name: "Flattened, with and without the gap"
    run: cat /home/learner/lab/grouping/arrays/flat.txt
    expect: "fast,fast|fast,none,fast"
  - name: "One element and a slice"
    run: cat /home/learner/lab/grouping/arrays/pick.txt
    expect: "mo|{rio,sol}"
solution: |
  cd /home/learner/lab/grouping/arrays
  psql -tA -F '|' -c "select lane, array_agg(tag order by runner) from entry group by lane order by lane" > arr.txt
  psql -tA -F '|' -c "select lane, count(tag), cardinality(array_agg(tag)), count(*) from entry group by lane order by lane" > sizes.txt
  psql -tA -F '|' -c "select array_to_string(array_agg(tag order by runner), ','), array_to_string(array_agg(tag order by runner), ',', 'none') from entry where lane = 'red'" > flat.txt
  psql -tA -F '|' -c "select (array_agg(runner order by runner))[1], (array_agg(runner order by runner))[2:3] from entry where lane = 'green'" > pick.txt
  cat arr.txt sizes.txt flat.txt pick.txt
```

```task
id: sa-json
title: "A group as a document"
goal: |
  In `/home/learner/lab/grouping/json`, the setup has created the same `entry` table.

  1. Write `json.txt`: one line per lane, `lane|runners`, where the second field is a jsonb array of
     that lane's runners in name order. Lanes in lane order.
  2. Write `obj.txt`: one line, a jsonb object for the red lane whose keys are the runner names and
     whose values are their laps.
  3. Write `rows.txt`: one line, a jsonb array for the blue lane holding one object per entry, each
     built with the keys `runner` and `laps`, in runner-name order.
  4. Write `empty.txt`: one line, `a|b|c`, over a lane that does not exist — whether the aggregated
     array is null, the same aggregate wrapped so that it prints an empty jsonb array instead, and
     the row count.
folder: /home/learner/lab/grouping/json
setup: |
  mkdir -p /home/learner/lab/grouping/json
  rm -f /home/learner/lab/grouping/json/*.txt
  psql -q -c "DROP TABLE IF EXISTS entry CASCADE" \
    -c "CREATE TABLE entry (id int PRIMARY KEY, lane text, runner text, tag text, laps int)" \
    -c "INSERT INTO entry VALUES (1,'red','mo','fast',4),(2,'red','nia',NULL,7),(3,'red','ola','fast',2),(4,'blue','pax','slow',9),(5,'blue','quin','fast',5),(6,'green','rio',NULL,3),(7,'green','sol','slow',8),(8,'green','mo','slow',6)"
  psql -q -c "ANALYZE entry"
hints:
  - "jsonb_build_object takes alternating keys and values, and one call per row is what jsonb_agg then collects."
  - "jsonb sorts an object's keys by length and then by bytes, so the key order you write is not the key order you get."
  - "coalesce needs a literal of the matching type, which for a jsonb column means casting the literal."
checks:
  - name: "Three lanes as three arrays"
    run: cat /home/learner/lab/grouping/json/json.txt
    expect: |
      blue|["pax", "quin"]
      green|["mo", "rio", "sol"]
      red|["mo", "nia", "ola"]
  - name: "Names to laps"
    run: cat /home/learner/lab/grouping/json/obj.txt
    expect: |
      {"mo": 4, "nia": 7, "ola": 2}
  - name: "One object per entry"
    run: cat /home/learner/lab/grouping/json/rows.txt
    expect: |
      [{"laps": 9, "runner": "pax"}, {"laps": 5, "runner": "quin"}]
  - name: "Nothing is null, not empty"
    run: cat /home/learner/lab/grouping/json/empty.txt
    expect: "t|[]|0"
solution: |
  cd /home/learner/lab/grouping/json
  psql -tA -F '|' -c "select lane, jsonb_agg(runner order by runner) from entry group by lane order by lane" > json.txt
  psql -tA -c "select jsonb_object_agg(runner, laps) from entry where lane = 'red'" > obj.txt
  psql -tA -c "select jsonb_agg(jsonb_build_object('runner', runner, 'laps', laps) order by runner) from entry where lane = 'blue'" > rows.txt
  psql -tA -F '|' -c "select jsonb_agg(runner) is null, coalesce(jsonb_agg(runner), '[]'::jsonb), count(*) from entry where lane = 'none'" > empty.txt
  cat json.txt obj.txt rows.txt empty.txt
```
