---
id: arrays-and-ranges
title: Arrays and ranges
summary: "Subscripts that start at one and return null instead of an error, a length function that answers nothing for an empty array, an index that only one of two equivalent queries can use, and a pair of bounds that the server rewrites before storing."
minutes: 40
objectives:
  - Build, subscript and slice an array, and read its length three different ways
  - Explain what a null inside an array does to ANY and to equality
  - Choose between the containment operators and ANY, and say which one an index can use
  - Write a range literal, and predict the canonical form the server stores
  - Use the range operators to ask about containment, overlap and adjacency
  - Refuse an overlapping row with an exclusion constraint
  - Say when an array or a range is the right column and when a child table is
sources:
  - title: "PostgreSQL arrays"
    url: https://www.postgresql.org/docs/18/arrays.html
  - title: "PostgreSQL range and multirange types"
    url: https://www.postgresql.org/docs/18/rangetypes.html
  - title: "PostgreSQL array functions and operators"
    url: https://www.postgresql.org/docs/18/functions-array.html
resources:
  - title: "PostgreSQL range functions and operators"
    url: https://www.postgresql.org/docs/18/functions-range.html
    kind: reference
    note: "Every range and multirange operator in one table, including the adjacency and difference operators this lesson only samples."
  - title: "PostgreSQL exclusion constraints"
    url: https://www.postgresql.org/docs/18/ddl-constraints.html#DDL-CONSTRAINTS-EXCLUSION
    kind: reference
    note: "The general form behind the no-double-booking constraint at the end of this lesson."
---

## Every type has an array type

```console runnable
$ psql -tAc "SELECT ARRAY[1,2,3], '{1,2,3}'::int[], ARRAY['a','b'], pg_typeof(ARRAY[1,2,3])"
{1,2,3}|{1,2,3}|{a,b}|integer[]
```

Declaring a column `int[]` creates no new type: an array type exists for every type already, named with the element type and a pair of brackets. There are two ways to write a value, the `ARRAY[...]` constructor and the braced literal in a string, and they produce the same thing. The braced form is also the output format, which is why a query result looks like something you could paste back in.

```console runnable
$ psql -tAc "SELECT (ARRAY[10,20,30])[1], (ARRAY[10,20,30])[2:3], (ARRAY[10,20,30])[9] IS NULL, (ARRAY[10,20,30])[2:9]"
10|{20,30}|t|{20,30}
```

Subscripts start at **one**, not zero, which is the standard's choice and the opposite of every programming language the query is likely to be called from. A slice is written with a colon and gives back an array rather than an element. A subscript past the end is not an error: it is null. A slice past the end is not an error either; it is simply the part that exists. Nothing here complains, so an off-by-one in application code shows up as a null somewhere far away rather than as a failure here.

## Three ways to ask how long it is

```console runnable
$ psql -tAc "SELECT array_length(ARRAY[1,2,3],1), cardinality(ARRAY[1,2,3]), array_dims(ARRAY[1,2,3]), array_lower(ARRAY[1,2,3],1), array_upper(ARRAY[1,2,3],1)"
3|3|[1:3]|1|3
```

`array_length` needs to be told which dimension, because an array can have several. `cardinality` counts every element in the whole thing, whatever its shape. `array_dims` prints the bounds as text, and `array_lower` and `array_upper` give them as numbers; the lower bound is 1 unless somebody went out of their way to make it otherwise.

```console runnable
$ psql -tAc "SELECT '{}'::int[], cardinality('{}'::int[]), array_length('{}'::int[],1) IS NULL, array_dims('{}'::int[]) IS NULL"
{}|0|t|t
```

The empty array is the trap. `cardinality` says 0, which is what you want, while `array_length` says **null**, because an empty array has no dimensions for it to measure. `WHERE array_length(tags,1) > 0` is therefore null, not false, for an empty array, and the row is excluded by accident rather than on purpose. Use `cardinality`.

## A null inside an array

```console runnable
$ psql -tAc "SELECT ARRAY[1,NULL,3], cardinality(ARRAY[1,NULL,3]), ARRAY[1,NULL,3] = ARRAY[1,NULL,3], 1 = ANY(ARRAY[1,NULL,3]), 5 = ANY(ARRAY[1,NULL,3]) IS NULL"
{1,NULL,3}|3|t|t|t
```

Four separate things worth keeping. An array can hold nulls and they count towards its length. Array equality treats two nulls in the same position as equal, which is the one place in SQL where null compares equal to null. `1 = ANY(...)` is true because a match was found before the null mattered. And `5 = ANY(...)` is **null**, not false, because the null element might have been a 5; in a `WHERE` clause that excludes the row, and in a `NOT` it does not do what it looks like it does. This is the three-valued logic from the lesson on nulls, applied one element at a time.

## More than one dimension

```console runnable
$ psql -tAc "SELECT ARRAY[[1,2],[3,4]], cardinality(ARRAY[[1,2],[3,4]]), array_length(ARRAY[[1,2],[3,4]],1), array_length(ARRAY[[1,2],[3,4]],2), array_dims(ARRAY[[1,2],[3,4]])"
{{1,2},{3,4}}|4|2|2|[1:2][1:2]

$ psql -tAc "SELECT ARRAY[ARRAY[1,2],ARRAY[3]]"
ERROR:  multidimensional arrays must have array expressions with matching dimensions
```

A multidimensional array is rectangular, not an array of arrays: every row has to be the same length, and a ragged one is an error. The type does not record the number of dimensions, so one column can hold a one-dimensional value in this row and a two-dimensional one in the next, which is rarely what anybody wants and never what the application expects. `cardinality` counts all four elements while `array_length` answers per dimension.

## Changing one

```console runnable
$ psql -tAc "SELECT array_append(ARRAY[1,2],3), array_prepend(0,ARRAY[1,2]), ARRAY[1,2] || ARRAY[3,4], array_cat(ARRAY[1],ARRAY[2]), array_remove(ARRAY[1,2,1],1), array_replace(ARRAY[1,2,1],1,9)"
{1,2,3}|{0,1,2}|{1,2,3,4}|{1,2}|{2}|{9,2,9}
```

None of these change anything: they return a new array, like every other function on a value. `array_remove` and `array_replace` act on every matching element, not the first.

```console runnable
$ psql -tAc "SELECT array_position(ARRAY['a','b','c'],'b'), array_positions(ARRAY['a','b','a'],'a'), array_position(ARRAY['a'],'z') IS NULL"
2|{1,3}|t
```

`array_position` gives the first match as a one-based subscript and null if there is none; `array_positions` gives every match as an array of subscripts.

## Asking questions about one

```console runnable
$ psql -tAc "SELECT ARRAY[1,2] @> ARRAY[2], ARRAY[2] <@ ARRAY[1,2], ARRAY[1,2] && ARRAY[2,3], ARRAY[1,2] && ARRAY[3,4]"
t|t|t|f

$ psql -tAc "SELECT 2 = ANY(ARRAY[1,2,3]), 2 > ALL(ARRAY[1,0]), ARRAY[1,2] = ARRAY[1,2], ARRAY[1,3] > ARRAY[1,2]"
t|t|t|t
```

`@>` contains, `<@` is contained by, and `&&` overlaps, all of them comparing whole arrays and all of them ignoring order and duplicates. `ANY` and `ALL` take a single value on the left and any comparison operator, which makes them the more flexible pair: `> ALL` has no array operator at all. Arrays also compare as values, element by element, so they can be sorted and used in an index on the whole column.

The choice between `@>` and `= ANY` looks like a matter of taste and is not, as the plans below show.

## unnest, and the way back

```console runnable
$ psql -tAc "SELECT string_agg(x::text,',') FROM unnest(ARRAY[3,1,2]) x"
3,1,2

$ psql -tAc "SELECT array_agg(x ORDER BY x) FROM unnest(ARRAY[3,1,2]) x"
{1,2,3}

$ psql -tAc "SELECT x, o FROM unnest(ARRAY['a','b']) WITH ORDINALITY AS t(x,o)"
a|1
b|2
```

`unnest` turns an array into rows and `array_agg` turns rows back into an array; between them they let every ordinary tool in SQL work on array contents. `unnest` preserves order in practice but promises nothing, so `WITH ORDINALITY`, which numbers the rows it produced, is how you keep the position when you need it. `array_agg` takes its own `ORDER BY`, which is the only way to be sure what order the result is in.

```console runnable
$ psql -tAc "SELECT array_to_string(ARRAY[1,2,3],'-'), string_to_array('a,b,,c',','), cardinality(string_to_array('a,b,,c',',')), string_to_array('a,b',',',' ')"
1-2-3|{a,b,"",c}|4|{a,b}
```

`string_to_array` produced an empty string, not a null, for the missing field between the two commas, and the braced output quotes it so that you can tell. The third argument, if given, is the text that should be read as null instead.

## The index, and the query that cannot use it

```console runnable
$ psql -q -c "CREATE TABLE posts (id int, tags text[])" -c "INSERT INTO posts SELECT g, ARRAY['t' || (g % 1000), 'all'] FROM generate_series(1,100000) g" -c "CREATE INDEX posts_tags ON posts USING gin (tags)" -c "VACUUM ANALYZE posts"

$ psql -c "EXPLAIN (COSTS OFF) SELECT count(*) FROM posts WHERE tags @> ARRAY['t42']"
                     QUERY PLAN                      
-----------------------------------------------------
 Aggregate
   ->  Bitmap Heap Scan on posts
         Recheck Cond: (tags @> '{t42}'::text[])
         ->  Bitmap Index Scan on posts_tags
               Index Cond: (tags @> '{t42}'::text[])
(5 rows)

$ psql -c "EXPLAIN (COSTS OFF) SELECT count(*) FROM posts WHERE 't42' = ANY(tags)"
                 QUERY PLAN                 
--------------------------------------------
 Aggregate
   ->  Seq Scan on posts
         Filter: ('t42'::text = ANY (tags))
(3 rows)
```

Two queries, the same hundred rows out of a hundred thousand, one index. The containment operator uses it; `= ANY` does not and reads the whole table, because a GIN index is built on the operators `@>`, `<@`, `&&` and `=` over whole arrays, and `= ANY` is a scalar comparison against each element, which is not one of them. This is the practical reason to write array predicates with `@>`: it is the form an index can answer.

```console runnable
$ psql -tAc "SELECT count(*) FROM posts WHERE tags @> ARRAY['t42']"
100

$ psql -tAc "SELECT pg_size_pretty(pg_relation_size('posts')), pg_size_pretty(pg_relation_size('posts_tags'))"
7480 kB|752 kB
```

A GIN index stores each distinct element once with a compressed list of the rows holding it, which is why it is a tenth of the size of the table here. That shape is also why it is slow to update one row at a time and fast to search, and the module on indexes goes into both.

```console runnable
$ psql -q -c "UPDATE posts SET tags[1] = 'zz' WHERE id = 1"

$ psql -tAc "SELECT tags FROM posts WHERE id = 1"
{zz,all}

$ psql -tAc "SELECT pg_column_size('{}'::int[]), pg_column_size(ARRAY[1,2,3])"
16|36
```

A subscript can be assigned in an `UPDATE`, which rewrites the whole array in a new row version like any other update. The last line is the overhead: an empty array is sixteen bytes of header, and three integers in an array cost 36 bytes where three integer columns would have cost twelve. An array is not a cheap way to store a fixed set of fields.

**When not to use one.** An array holds a list that belongs to one row, has no attributes of its own, and is always read whole: tags, flags, a small set of identifiers. The moment a member needs a date, a count or a status of its own, or the moment you want to join to it, count by it, or enforce that it exists, it is a child table with a foreign key. A tag that cannot be renamed because it is spelled out in forty thousand arrays is the usual way this is learned.

## Ranges: two bounds in one value

```console runnable
$ psql -tAc "SELECT '[1,5)'::int4range, '[1,5]'::int4range, '(1,5)'::int4range, pg_typeof('[1,5)'::int4range)"
[1,5)|[1,6)|[2,5)|int4range
```

A range is a single value holding a lower bound, an upper bound, and whether each is included. A square bracket includes, a parenthesis excludes. The second and third columns are the part to notice: `int4range` has a **canonical form**, so the server rewrote `[1,5]` as `[1,6)` and `(1,5)` as `[2,5)` before storing them. Every discrete range type does this, because over the integers those pairs mean exactly the same set, and having one spelling makes equality and indexing work. You do not get back what you typed.

```console runnable
$ psql -tAc "SELECT lower('[1,5)'::int4range), upper('[1,5)'::int4range), lower_inc('[1,5)'::int4range), upper_inc('[1,5)'::int4range), isempty('[1,5)'::int4range)"
1|5|t|f|f

$ psql -tAc "SELECT '[1,5]'::numrange, '[1.0,5.0)'::numrange, upper_inc('[1,5]'::numrange)"
[1,5]|[1.0,5.0)|t
```

`numrange` has no canonical form and keeps what you wrote, including the trailing zeroes, because there is no next number after 1 to rewrite an inclusive bound into. The same is true of `tsrange` and `tstzrange`: with microsecond resolution there is technically a next value, but the type does not canonicalise. `daterange` and the integer ranges do.

```console runnable
$ psql -tAc "SELECT 'empty'::int4range, isempty('empty'::int4range), '[5,5)'::int4range, isempty('[5,5)'::int4range), lower('empty'::int4range) IS NULL"
empty|t|empty|t|t

$ psql -tAc "SELECT 'empty'::int4range @> 5, 'empty'::int4range <@ '[1,2)'::int4range, '[1,5)'::int4range @> 'empty'::int4range"
f|t|t
```

There is one empty range per type, written `empty`, and any pair of bounds describing nothing becomes it: `[5,5)` is empty because 5 is excluded from a range starting at 5. Its bounds are null. It contains nothing and every range contains it, which is the mathematically tidy answer and the one that surprises a query expecting at least one row.

```console runnable
$ psql -tAc "SELECT '[1,)'::int4range, '(,5)'::int4range, '(,)'::int4range, upper('[1,)'::int4range) IS NULL"
[1,)|(,5)|(,)|t

$ psql -tAc "SELECT int4range(1,5), int4range(1,5,'[]'), numrange(1,5,'[]'), daterange('2026-01-01','2026-02-01','[]')"
[1,5)|[1,6)|[1,5]|[2026-01-01,2026-02-02)
```

A missing bound is unbounded in that direction, and `lower` or `upper` returns null for it, which is a different thing from the null that an empty range gives. The constructor functions take the bounds as values and the inclusivity as a two-character string, which is how a range is built from parameters rather than from a literal; the default is `[)`, lower included and upper excluded, and that is the convention to follow for anything measured, because two adjacent ranges then neither overlap nor leave a gap.

## What you can ask a range

```console runnable
$ psql -tAc "SELECT '[1,10)'::int4range @> 5, '[1,10)'::int4range @> '[2,3)'::int4range, '[1,10)'::int4range && '[5,20)'::int4range, '[1,5)'::int4range << '[10,20)'::int4range, '[1,5)'::int4range -|- '[5,9)'::int4range"
t|t|t|t|t
```

`@>` takes either an element or another range. `&&` is overlap, `<<` is strictly left of, and `-|-` is adjacency: `[1,5)` and `[5,9)` are adjacent because nothing lies between them, which is only true because of the half-open convention. That operator is the reason to care about which bracket you used.

```console runnable
$ psql -tAc "SELECT '[1,10)'::int4range * '[5,20)'::int4range, '[1,5)'::int4range + '[5,9)'::int4range, range_merge('[1,2)'::int4range,'[8,9)'::int4range)"
[5,10)|[1,9)|[1,9)

$ psql -tAc "SELECT '[1,10)'::int4range - '[5,20)'::int4range"
[1,5)

$ psql -tAc "SELECT '[1,20)'::int4range - '[5,10)'::int4range"
ERROR:  result of range difference would not be contiguous
```

`*` intersects, `+` unions and `-` subtracts, but a range is one interval, so `+` refuses two ranges with a gap between them and `-` refuses to punch a hole in the middle. `range_merge` is the function that answers anyway, by returning the smallest range covering both and quietly including the gap. For the honest answer there are multiranges:

```console runnable
$ psql -tAc "SELECT '{[1,5),[10,20)}'::int4multirange, pg_typeof('{[1,5)}'::int4multirange), '{[1,5),[10,20)}'::int4multirange @> 12"
{[1,5),[10,20)}|int4multirange|t

$ psql -tAc "SELECT range_agg(r) FROM (VALUES ('[1,5)'::int4range),('[4,9)'),('[20,30)')) v(r)"
{[1,9),[20,30)}

$ psql -tAc "SELECT r FROM unnest('{[1,5),[10,20)}'::int4multirange) r"
[1,5)
[10,20)
```

Every range type comes with a multirange type, which holds any number of non-overlapping ranges and sorts and merges them for you: `range_agg` folded the two overlapping inputs into one range and kept the third separate. `unnest` takes it apart again. This is the type for "which hours are still free", where the answer is several intervals.

## The constraint that stops a double booking

```console runnable
$ psql -q -c "CREATE TABLE bookings (id int, during tsrange, EXCLUDE USING gist (during WITH &&))"

$ psql -c "INSERT INTO bookings VALUES (1,'[2026-01-01 09:00,2026-01-01 10:00)')"
INSERT 0 1

$ psql -c "INSERT INTO bookings VALUES (2,'[2026-01-01 09:30,2026-01-01 11:00)')"
ERROR:  conflicting key value violates exclusion constraint "bookings_during_excl"
DETAIL:  Key (during)=(["2026-01-01 09:30:00","2026-01-01 11:00:00")) conflicts with existing key (during)=(["2026-01-01 09:00:00","2026-01-01 10:00:00")).

$ psql -c "INSERT INTO bookings VALUES (3,'[2026-01-01 10:00,2026-01-01 11:00)')"
INSERT 0 1
```

An exclusion constraint says that no two rows may satisfy the given operator pairwise. With `&&` that means no two rows may overlap, which is the no-double-booking rule enforced by the database rather than by whichever application remembered to check. The third insert starts exactly where the first ends and is accepted, because the half-open convention makes them adjacent rather than overlapping.

Most real bookings are per room, which means two columns, and that needs an equality operator inside the same GiST index:

```console runnable
$ psql -c "CREATE TABLE rooms (room text, during tsrange, EXCLUDE USING gist (room WITH =, during WITH &&))"
ERROR:  data type text has no default operator class for access method "gist"
HINT:  You must specify an operator class for the index or define a default operator class for the data type.

$ psql -c "CREATE EXTENSION btree_gist"
CREATE EXTENSION

$ psql -q -c "CREATE TABLE rooms (room text, during tsrange, EXCLUDE USING gist (room WITH =, during WITH &&))"

$ psql -c "INSERT INTO rooms VALUES ('a','[2026-01-01 09:00,2026-01-01 10:00)')"
INSERT 0 1

$ psql -c "INSERT INTO rooms VALUES ('a','[2026-01-01 09:30,2026-01-01 11:00)')"
ERROR:  conflicting key value violates exclusion constraint "rooms_room_during_excl"
DETAIL:  Key (room, during)=(a, ["2026-01-01 09:30:00","2026-01-01 11:00:00")) conflicts with existing key (room, during)=(a, ["2026-01-01 09:00:00","2026-01-01 10:00:00")).

$ psql -c "INSERT INTO rooms VALUES ('b','[2026-01-01 09:30,2026-01-01 11:00)')"
INSERT 0 1
```

GiST has no operator class for `text` on its own, so the error comes before any data is involved. `btree_gist` is a contrib extension that adds the ordinary scalar operators to GiST, and with it the two columns live in one index: the same time in a different room is fine.

```console runnable
$ psql -q -c "CREATE TABLE slots (id int, during int4range)" -c "INSERT INTO slots SELECT g, int4range(g, g + 10) FROM generate_series(1,100000) g" -c "CREATE INDEX slots_during ON slots USING gist (during)" -c "VACUUM ANALYZE slots"

$ psql -c "EXPLAIN (COSTS OFF) SELECT count(*) FROM slots WHERE during @> 500"
                    QUERY PLAN                     
---------------------------------------------------
 Aggregate
   ->  Index Only Scan using slots_during on slots
         Index Cond: (during @> 500)
(3 rows)

$ psql -tAc "SELECT count(*) FROM slots WHERE during @> 500"
10

$ psql -tAc "SELECT pg_column_size('[1,5)'::int4range), pg_column_size('empty'::int4range)"
17|9
```

A GiST index answers the range operators, including the containment that found the ten overlapping rows out of a hundred thousand. Compare that with the two-column version of the same question on plain `from` and `to` columns, which needs `from <= 500 AND to > 500` and gets at best half of a B-tree index, because a B-tree can only order on one bound at a time. That, plus the exclusion constraint, is the argument for the range type.

## The other two engines

```console runnable
$ sqlite3 ":memory:" "SELECT json_array(1,2,3), json_extract('[10,20,30]','\$[0]'), json_array_length('[1,2,3]');"
[1,2,3]|10|3

$ mysql learner -N -B -e "SELECT JSON_ARRAY(1,2,3), JSON_EXTRACT('[10,20,30]','\$[0]'), JSON_LENGTH('[1,2,3]'), JSON_CONTAINS('[1,2,3]','2')"
[1, 2, 3]	10	3	1
```

Neither engine has an array type or a range type. A list is a JSON document in a text or JSON column, read with the JSON functions, zero-based rather than one-based, with no element type to check and no index to answer a containment question without extra work; MySQL can index a JSON array through a multi-valued index on a generated column, and SQLite cannot. A range is two columns and a convention, and the no-overlap rule is application code. These are the cases where porting away from Postgres costs a schema change rather than a syntax change.

```quiz
id: array-subscript-base
question: What does (ARRAY[10,20,30])[9] return?
options:
  - text: Null, because a subscript past the end is not an error
    correct: true
  - An error about an out-of-range subscript
  - 30, because the subscript is clamped to the last element
  - An empty array
explain: Subscripts are one-based, and both a subscript and a slice past the end are tolerated silently. An off-by-one shows up later as a null.
```

```quiz
id: array-empty-length
question: Why does array_length('{}'::int[], 1) return null rather than 0?
options:
  - text: An empty array has no dimensions, so there is no dimension 1 to measure; cardinality answers 0
    correct: true
  - Because the cast is wrong and produces null
  - Because array_length counts from zero
  - It is a bug fixed in a later version
explain: A WHERE clause on array_length is therefore null for an empty array, which excludes the row by accident. Use cardinality.
```

```quiz
id: array-index-operator
question: Why can a GIN index answer tags @> ARRAY['t42'] but not 't42' = ANY(tags)?
options:
  - text: GIN indexes the whole-array operators, and = ANY is a scalar comparison against each element rather than one of them
    correct: true
  - Because ANY is not allowed in an indexed query
  - Because the index was built on the wrong column
  - Because = ANY requires the array to be sorted
explain: The two predicates return the same rows. Only one has an operator the index implements, which is the reason to write array conditions with @>.
```

```quiz
id: range-canonical
question: Why does '[1,5]'::int4range come back as [1,6)?
options:
  - text: A discrete range type has a canonical form, so equivalent bound pairs are rewritten into one spelling
    correct: true
  - Because the upper bound is always incremented
  - Because the literal was malformed and was repaired
  - Because int4range cannot represent an inclusive upper bound
explain: Over the integers those two literals describe the same set. One spelling is what makes equality and indexing work. numrange has no canonical form and keeps what you wrote.
```

```mistakes
- **Treating a subscript as zero-based.** The first element is 1, and the subscript that misses returns null rather than failing.
- **Using array_length on a possibly empty array.** It returns null, not zero. Use cardinality.
- **Expecting x = ANY(arr) to be false when arr holds a null.** It is null, so the row is dropped from a WHERE and kept by a careless NOT.
- **Writing array predicates as = ANY and then wondering why the GIN index is unused.** Write them with @>.
- **Storing a list in an array when its members need attributes.** A child table is the answer the moment a member has a date, a count or a status.
- **Assuming a range literal is stored as written.** Discrete range types canonicalise to [).
- **Mixing inclusive and exclusive upper bounds in one column.** Adjacency, overlap and every aggregate over the column then depend on which row you are looking at.
- **Enforcing no-overlap in application code.** An exclusion constraint does it in one line, under concurrency, and an application check does not.
- **Reaching for a two-column from and to pair.** A B-tree can order on one bound; a range with a GiST index answers both, and only a range can carry the exclusion constraint.
```

## Practice

```task
id: array-the-subscript-and-the-null
title: The subscript, and the null
goal: |
  The button below empties the working folder. No table is needed.

  - `subscripts.txt`: one line, pipe separated, over the array of 10, 20 and 30: element 1, the slice from 2 to 3, whether element 9 is null, and the slice from 2 to 9.
  - `lengths.txt`: one line, pipe separated, for the array of 1, 2 and 3: its length in dimension 1, its cardinality, its dimensions as text, its lower bound and its upper bound.
  - `empty.txt`: one line, pipe separated, for an empty integer array: the value, its cardinality, whether its length in dimension 1 is null, and whether its dimensions are null.
  - `nulls.txt`: one line, pipe separated, for the array of 1, null and 3: the value, its cardinality, whether it equals itself, whether 1 is any of it, and whether asking if 5 is any of it gives null.
folder: /home/learner/lab/data-types/array-basics
setup: |
  mkdir -p /home/learner/lab/data-types/array-basics
  rm -f /home/learner/lab/data-types/array-basics/*.txt
hints:
  - 'An array expression needs parentheses around it before a subscript, and a slice is written with a colon.'
  - 'array_length takes a dimension number; cardinality does not, and the two disagree on an empty array.'
  - 'A comparison against a null element is null, which is neither true nor false.'
checks:
  - name: One-based, and quiet about the end
    run: cd /home/learner/lab/data-types/array-basics && test -s subscripts.txt && cat subscripts.txt
    expect: "10|{20,30}|t|{20,30}"
  - name: Three ways to measure three elements
    run: cd /home/learner/lab/data-types/array-basics && test -s lengths.txt && cat lengths.txt
    expect: "3|3|[1:3]|1|3"
  - name: The empty array has a cardinality and no dimensions
    run: cd /home/learner/lab/data-types/array-basics && test -s empty.txt && cat empty.txt
    expect: "{}|0|t|t"
  - name: A null element counts, compares equal, and poisons a search
    run: cd /home/learner/lab/data-types/array-basics && test -s nulls.txt && cat nulls.txt
    expect: "{1,NULL,3}|3|t|t|t"
solution: |
  cd ~/lab/data-types/array-basics
  psql -tAc "SELECT (ARRAY[10,20,30])[1], (ARRAY[10,20,30])[2:3], (ARRAY[10,20,30])[9] IS NULL, (ARRAY[10,20,30])[2:9]" > subscripts.txt
  psql -tAc "SELECT array_length(ARRAY[1,2,3],1), cardinality(ARRAY[1,2,3]), array_dims(ARRAY[1,2,3]), array_lower(ARRAY[1,2,3],1), array_upper(ARRAY[1,2,3],1)" > lengths.txt
  psql -tAc "SELECT '{}'::int[], cardinality('{}'::int[]), array_length('{}'::int[],1) IS NULL, array_dims('{}'::int[]) IS NULL" > empty.txt
  psql -tAc "SELECT ARRAY[1,NULL,3], cardinality(ARRAY[1,NULL,3]), ARRAY[1,NULL,3] = ARRAY[1,NULL,3], 1 = ANY(ARRAY[1,NULL,3]), 5 = ANY(ARRAY[1,NULL,3]) IS NULL" > nulls.txt
  cat subscripts.txt lengths.txt empty.txt nulls.txt
```

```task
id: array-the-operator-the-index-can-answer
title: The operator the index can answer
goal: |
  The button below empties a second folder and drops the table if it is there.

  Build a table `posts (id int, tags text[])` with a hundred thousand rows, where row `g` has the two tags `t` followed by `g` modulo 1000, and `all`. Index `tags` with GIN, then `VACUUM ANALYZE` it.

  - `plans.txt`: two lines, each a count of plan lines naming the index `posts_tags`: the first from the plan of a count over the rows whose tags contain `t42` written with the containment operator, and the second from the plan of the same count written with `= ANY`.
  - `rows.txt`: one line, pipe separated, the two counts, which are equal.
  - `size.txt`: one line, whether the index is less than a fifth of the size of the table.
  - `agg.txt`: one line, pipe separated, those three tags of row 42 joined by commas in sorted order, and the number of distinct tags in the whole table.
folder: /home/learner/lab/data-types/array-index
setup: |
  mkdir -p /home/learner/lab/data-types/array-index
  rm -f /home/learner/lab/data-types/array-index/*.txt
  psql -q -c "DROP TABLE IF EXISTS posts CASCADE" 2>/dev/null || true
hints:
  - 'EXPLAIN with COSTS OFF prints a plan stable enough to grep; count the lines with grep -c and ask psql for untidy output with -tA.'
  - 'A GIN index implements the whole-array operators, and = ANY is not one of them.'
  - 'unnest turns the array into rows, which count(DISTINCT ...) can then count.'
checks:
  - name: One plan uses the index and the other does not
    run: cd /home/learner/lab/data-types/array-index && test -s plans.txt && cat plans.txt
    expect: |
      1
      0
  - name: Both forms find the same hundred rows
    run: cd /home/learner/lab/data-types/array-index && test -s rows.txt && cat rows.txt
    expect: "100|100"
  - name: The index is much smaller than the table
    run: cd /home/learner/lab/data-types/array-index && test -s size.txt && cat size.txt
    expect: "t"
  - name: The tags of one row, and of the table
    run: cd /home/learner/lab/data-types/array-index && test -s agg.txt && cat agg.txt
    expect: "all,t42|1001"
solution: |
  cd ~/lab/data-types/array-index
  psql -q -c "CREATE TABLE posts (id int, tags text[])" -c "INSERT INTO posts SELECT g, ARRAY['t' || (g % 1000), 'all'] FROM generate_series(1,100000) g" -c "CREATE INDEX posts_tags ON posts USING gin (tags)" -c "VACUUM ANALYZE posts"
  psql -tAc "EXPLAIN (COSTS OFF) SELECT count(*) FROM posts WHERE tags @> ARRAY['t42']" | grep -c posts_tags > plans.txt
  psql -tAc "EXPLAIN (COSTS OFF) SELECT count(*) FROM posts WHERE 't42' = ANY(tags)" | grep -c posts_tags >> plans.txt
  psql -tAc "SELECT (SELECT count(*) FROM posts WHERE tags @> ARRAY['t42']), (SELECT count(*) FROM posts WHERE 't42' = ANY(tags))" > rows.txt
  psql -tAc "SELECT pg_relation_size('posts_tags') < pg_relation_size('posts') / 5" > size.txt
  psql -tAc "SELECT (SELECT string_agg(t, ',' ORDER BY t) FROM unnest(tags) t), (SELECT count(DISTINCT t) FROM posts, unnest(tags) t) FROM posts WHERE id = 42" > agg.txt
  cat plans.txt rows.txt size.txt agg.txt
```

```task
id: range-the-booking-that-is-refused
title: The booking that is refused
goal: |
  The button below empties a third folder and drops the table if it is there.

  - `canonical.txt`: one line, pipe separated, the three int4range literals `[1,5)`, `[1,5]` and `(1,5)` as stored, and the numrange literal `[1,5]` as stored.
  - `bounds.txt`: one line, pipe separated, for `[1,5)` as an int4range: the lower bound, the upper bound, whether the lower is included, whether the upper is included, and whether it is empty.
  - `empties.txt`: one line, pipe separated: whether `[5,5)` as an int4range is empty, whether an empty range contains 5, whether an empty range is contained by `[1,2)`, and whether `[1,5)` contains an empty range.
  - `ops.txt`: one line, pipe separated: whether `[1,10)` contains 5, whether it overlaps `[5,20)`, whether `[1,5)` is strictly left of `[10,20)`, whether `[1,5)` and `[5,9)` are adjacent, and the intersection of `[1,10)` and `[5,20)`.
  - Then build a table `bookings (id int, during tsrange)` with an exclusion constraint refusing two overlapping rows, insert `(1,'[2026-01-01 09:00,2026-01-01 10:00)')`, try `(2,'[2026-01-01 09:30,2026-01-01 11:00)')`, and insert `(3,'[2026-01-01 10:00,2026-01-01 11:00)')`.
  - `booked.txt`: two lines. The first is the number of lines mentioning a conflicting key value from the second insert. The second is the number of rows in the table at the end.
folder: /home/learner/lab/data-types/range-booking
setup: |
  mkdir -p /home/learner/lab/data-types/range-booking
  rm -f /home/learner/lab/data-types/range-booking/*.txt
  psql -q -c "DROP TABLE IF EXISTS bookings CASCADE" 2>/dev/null || true
hints:
  - 'A discrete range type rewrites equivalent bound pairs into one spelling; numrange does not.'
  - 'The adjacency operator is a bar between two dashes, and it is true only because of the half-open convention.'
  - 'EXCLUDE USING gist (during WITH &&) in the CREATE TABLE is the whole constraint.'
checks:
  - name: Three literals, two spellings
    run: cd /home/learner/lab/data-types/range-booking && test -s canonical.txt && cat canonical.txt
    expect: "[1,5)|[1,6)|[2,5)|[1,5]"
  - name: The bounds and their brackets
    run: cd /home/learner/lab/data-types/range-booking && test -s bounds.txt && cat bounds.txt
    expect: "1|5|t|f|f"
  - name: The empty range contains nothing and is contained by everything
    run: cd /home/learner/lab/data-types/range-booking && test -s empties.txt && cat empties.txt
    expect: "t|f|t|t"
  - name: Containment, overlap, order and adjacency
    run: cd /home/learner/lab/data-types/range-booking && test -s ops.txt && cat ops.txt
    expect: "t|t|t|t|[5,10)"
  - name: The overlap was refused and the adjacent row was not
    run: cd /home/learner/lab/data-types/range-booking && test -s booked.txt && cat booked.txt
    expect: |
      1
      2
solution: |
  cd ~/lab/data-types/range-booking
  psql -tAc "SELECT '[1,5)'::int4range, '[1,5]'::int4range, '(1,5)'::int4range, '[1,5]'::numrange" > canonical.txt
  psql -tAc "SELECT lower('[1,5)'::int4range), upper('[1,5)'::int4range), lower_inc('[1,5)'::int4range), upper_inc('[1,5)'::int4range), isempty('[1,5)'::int4range)" > bounds.txt
  psql -tAc "SELECT isempty('[5,5)'::int4range), 'empty'::int4range @> 5, 'empty'::int4range <@ '[1,2)'::int4range, '[1,5)'::int4range @> 'empty'::int4range" > empties.txt
  psql -tAc "SELECT '[1,10)'::int4range @> 5, '[1,10)'::int4range && '[5,20)'::int4range, '[1,5)'::int4range << '[10,20)'::int4range, '[1,5)'::int4range -|- '[5,9)'::int4range, '[1,10)'::int4range * '[5,20)'::int4range" > ops.txt
  psql -q -c "CREATE TABLE bookings (id int, during tsrange, EXCLUDE USING gist (during WITH &&))"
  psql -q -c "INSERT INTO bookings VALUES (1,'[2026-01-01 09:00,2026-01-01 10:00)')"
  psql -c "INSERT INTO bookings VALUES (2,'[2026-01-01 09:30,2026-01-01 11:00)')" 2>&1 | grep -c 'conflicting key value' > booked.txt
  psql -q -c "INSERT INTO bookings VALUES (3,'[2026-01-01 10:00,2026-01-01 11:00)')"
  psql -tAc "SELECT count(*) FROM bookings" >> booked.txt
  cat canonical.txt bounds.txt empties.txt ops.txt booked.txt
```
