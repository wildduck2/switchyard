---
id: array-and-range-functions
title: "Array and range functions"
summary: "The array functions of chapter 9.19 and the range functions of 9.20: two spellings of an array literal, subscripts that start at one but need not, a slice that silently clips rather than failing, append and concatenate and remove, the position functions, the containment and overlap operators that a GIN index can answer, unnest in the FROM clause with ordinality and the ANY that IN is shorthand for, then the six range types and the half-open form a discrete range is normalised into, the accessors, contains overlaps and adjacent, a union that refuses a gap, and the multirange that keeps one."
minutes: 25
objectives:
  - Write an array two ways, and read its bounds with array_length, cardinality and array_dims
  - Subscript and slice an array, and say what an out-of-range subscript gives
  - Add to, remove from and search an array with the array functions
  - Test arrays for containment and overlap, and name the index that answers those operators
  - Turn an array into rows with unnest, with ordinality, and back with array_agg
  - Say why IN is shorthand for = ANY, and what both give over an empty array
  - Write a range literal, and say what normalisation does to a discrete range
  - Read a range's ends and inclusivity, and test contains, overlaps and adjacent
  - Say what a range union does with a gap, and what a multirange does instead
sources:
  - title: "PostgreSQL array functions and operators"
    url: https://www.postgresql.org/docs/18/functions-array.html
  - title: "PostgreSQL range functions and operators"
    url: https://www.postgresql.org/docs/18/functions-range.html
resources:
  - title: "PostgreSQL arrays"
    url: https://www.postgresql.org/docs/18/arrays.html
    kind: reference
    note: "The type itself: declaration, input syntax, multidimensional arrays and subscript rules."
  - title: "PostgreSQL range and multirange types"
    url: https://www.postgresql.org/docs/18/rangetypes.html
    kind: reference
    note: "The built-in range types, discrete ranges and canonical form, and exclusion constraints."
---

Two of PostgreSQL's types hold more than one value in a column: an array, which is an ordered list of one type, and a range, which is a pair of bounds standing for every value between them. Both have a chapter of functions, and both are places where people write loops in their application that one operator would have answered. The types are [[more-data-types]]'s subject; this lesson is what you can do with them once a column has one.

## Writing an array

Two spellings, the constructor and the literal:

```console runnable
$ psql -tAc "select array[1,2,3]::text, '{1,2,3}'::int[]::text, array[[1,2],[3,4]]::text"
{1,2,3}|{1,2,3}|{{1,2},{3,4}}
```

The constructor takes expressions; the literal is a string and needs a type to cast to. Output is always the literal form.

Subscripts start at 1, which is unusual in a world of zero-based languages, and the functions that report the bounds take the dimension as an argument:

```console runnable
$ psql -tAc "select array_lower(array[1,2,3],1), array_upper(array[1,2,3],1), array_length(array[1,2,3],1), array_ndims(array[[1,2],[3,4]]), cardinality(array[[1,2],[3,4]])"
1|3|3|2|4
```

`array_length` is per dimension; `cardinality` is the total number of elements across all of them, which is 4 for a two-by-two. The one-based start is a convention and not a rule — an array can be built with any lower bound, and then your loops are wrong:

```console runnable
$ psql -tAc "select array_dims(array[1,2,3]), array_dims('[5:7]={1,2,3}'::int[]), array_lower('[5:7]={1,2,3}'::int[],1)"
[1:3]|[5:7]|5
```

That is why code that walks an array should use `generate_subscripts` or `array_lower`, not `1`.

## Reaching in

```console runnable
$ psql -tAc "select (array[10,20,30])[2], (array[10,20,30])[2:3]::text, (array[10,20,30])[5] is null, (array[10,20,30])[2:9]::text"
20|{20,30}|t|{20,30}
```

Four behaviours worth keeping. A subscript gives the element. A slice gives an array. A subscript past the end gives **null**, not an error. And a slice past the end **clips** silently, also not an error. Both of those are friendly and both hide a bug: an off-by-one in a subscript shows up as a null somewhere far away rather than as a failure at the point of the mistake.

## Changing one

```console runnable
$ psql -tAc "select array_append(array[1,2],3)::text, array_prepend(0,array[1,2])::text, array_cat(array[1,2],array[3])::text, (array[1,2] || 3)::text, (0 || array[1,2])::text, (array[1] || array[2])::text"
{1,2,3}|{0,1,2}|{1,2,3}|{1,2,3}|{0,1,2}|{1,2}
```

The `||` operator does all three jobs — element on the right, element on the left, or two arrays — and works out which from the types. Nothing is modified in place; each call returns a new array, which matters when the array is a column and you are writing an `UPDATE`.

```console runnable
$ psql -tAc "select array_remove(array[1,2,2,3],2)::text, array_replace(array[1,2,2,3],2,9)::text, array_remove(array[1,null,3],null)::text"
{1,3}|{1,9,9,3}|{1,3}
```

`array_remove` takes out every match, not the first, and it is the one function here that will remove nulls for you.

## Searching one

```console runnable
$ psql -tAc "select array_position(array['a','b','c','b'],'b'), array_position(array['a','b','c','b'],'b',3), array_positions(array['a','b','c','b'],'b')::text, array_position(array['a'],'z') is null"
2|4|{2,4}|t
```

`array_position` gives the first subscript at or after an optional starting point, `array_positions` gives all of them as an array, and a miss is null rather than zero or an error.

For "is it in there at all", the operators are better, because an index can answer them:

```console runnable
$ psql -tAc "select array[1,2] <@ array[1,2,3] as contained, array[1,2,3] @> array[2] as contains, array[1,2] && array[2,5] as overlap, array[1,2] && array[5] as no_overlap"
t|t|t|f
```

`@>` contains, `<@` is contained by, `&&` overlaps. A GIN index on an array column indexes the elements and answers all three:

```console runnable
$ psql -c "select amname, opcname from pg_opclass o join pg_am a on a.oid = o.opcmethod where opcname in ('array_ops','range_ops') order by amname, opcname"
 amname |  opcname
--------+-----------
 btree  | array_ops
 btree  | range_ops
 gin    | array_ops
 gist   | range_ops
 hash   | array_ops
 hash   | range_ops
 spgist | range_ops
(7 rows)
```

The B-tree entry is for ordering whole arrays, which is element-by-element and lexicographic:

```console runnable
$ psql -tAc "select array[1,2] = array[1,2] as eq, array[1,2] < array[1,3] as lt, array[1,2] < array[1,2,0] as prefix"
t|t|t
```

A shorter array sorts before a longer one that starts with it, exactly as text does.

## Arrays and rows

`unnest` turns an array into rows, and is a set-returning function, so its natural home is the `FROM` clause:

```console runnable
$ psql -c "select * from unnest(array['a','b','c']) as t(letter)"
 letter
--------
 a
 b
 c
(3 rows)
```

`WITH ORDINALITY` adds the position, which is how you keep an array's order after turning it into rows:

```console runnable
$ psql -c "select * from unnest(array['a','b','c']) with ordinality as t(letter, n)"
 letter | n
--------+---
 a      | 1
 b      | 2
 c      | 3
(3 rows)
```

That is not the same as the subscript when the array has a non-standard lower bound — ordinality always counts from 1. For the real subscripts, `generate_subscripts`:

```console runnable
$ psql -tAc "select generate_subscripts(array['a','b','c'], 1) as i"
1
2
3
```

`unnest` is also the one function that takes several arrays and lines them up column-wise, padding the short ones with nulls:

```console runnable
$ psql -c "select * from unnest(array['a','b','c'], array[1,2]) as t(letter, n)"
 letter | n
--------+---
 a      | 1
 b      | 2
 c      |
(3 rows)
```

It flattens every dimension rather than giving you rows of sub-arrays:

```console runnable
$ psql -tAc "select count(*) from unnest(array[[1,2],[3,4]])"
4
```

And `array_agg` is the way back, with an `ORDER BY` inside the call when the order matters:

```console runnable
$ psql -tAc "select array_agg(x order by x)::text from unnest(array[3,1,2]) as x"
{1,2,3}
```

It keeps nulls, where `string_agg` drops them, which is the difference that decides between the two:

```console runnable
$ psql -tAc "select array_agg(v)::text, string_agg(v, ',') from unnest(array['a',null,'c']) as v"
{a,NULL,c}|a,c
```

Text and arrays convert both ways, and the null handling is an argument rather than a rule:

```console runnable
$ psql -tAc "select string_to_array('a,b,,c', ',')::text, string_to_array('a,b,,c', ',', '')::text, array_to_string(array['a',null,'c'], '-'), array_to_string(array['a',null,'c'], '-', 'X')"
{a,b,"",c}|{a,b,NULL,c}|a-c|a-X-c
```

The third argument is the string that means null: give `string_to_array` an empty string as the null marker and the empty field becomes a null; give `array_to_string` a marker and nulls are printed instead of skipped.

## ANY, ALL and the empty array

`IN` over a list is shorthand for `= ANY` over an array, and the array form is the one to use when the values come from a parameter, because a driver can bind one array where it cannot bind a list:

```console runnable
$ psql -tAc "select 3 in (1,2,3), 3 = any (array[1,2,3])"
t|t
```

```console runnable
$ psql -tAc "select 3 = any (array[1,2,3]) as present, 3 > all (array[1,2]) as bigger, 3 = any ('{}'::int[]) as empty_any, 3 <> all ('{}'::int[]) as empty_all"
t|t|f|t
```

The last two are the vacuous cases and they are worth remembering: over an empty array, `ANY` is false (nothing matched) and `ALL` is true (nothing failed). A filter built from a user's selection that silently becomes `<> ALL (empty)` matches every row.

## Ranges

A range is a pair of bounds plus two bits saying whether each end is included. PostgreSQL ships six, and a matching multirange for each:

```console runnable
$ psql -c "select typname from pg_type where typtype = 'r' order by typname"
  typname
-----------
 daterange
 int4range
 int8range
 numrange
 tsrange
 tstzrange
(6 rows)
```

The literal is the mathematical notation, square for inclusive and round for exclusive:

```console runnable
$ psql -tAc "select '[1,5)'::int4range::text, '[1,5]'::int4range::text, '(1,5)'::int4range::text, int4range(1,5)::text, int4range(1,5,'[]')::text"
[1,5)|[1,6)|[2,5)|[1,5)|[1,6)
```

Look at what happened to the second and third. `int4range` is a **discrete** range: its element type has a well-defined next value, so PostgreSQL normalises every literal into the same half-open form, `[lower, upper)`. `[1,5]` became `[1,6)` and `(1,5)` became `[2,5)`. Two ranges written differently that mean the same set are therefore equal, and stored identically. A continuous range has no next value, so nothing is normalised and the brackets you wrote are the brackets you keep:

```console runnable
$ psql -tAc "select '[1.0,5.0]'::numrange::text, numrange(1,5,'()')::text"
[1.0,5.0]|(1,5)
```

The accessors read the parts back:

```console runnable
$ psql -tAc "select lower('[1,5)'::int4range), upper('[1,5)'::int4range), lower_inc('[1,5)'::int4range), upper_inc('[1,5)'::int4range), isempty('[1,1)'::int4range), isempty('[1,2)'::int4range)"
1|5|t|f|t|f
```

`[1,1)` is empty — no integer is at least 1 and below 1 — and an empty range is a value in its own right, contained in everything and overlapping nothing. An end can be left out entirely, meaning unbounded:

```console runnable
$ psql -tAc "select lower('(,5)'::int4range) is null, upper_inf('[1,)'::int4range), lower_inf('(,5)'::int4range)"
t|t|t
```

Note that `lower()` of an unbounded range is null, which is also what `lower()` of an empty range gives — `lower_inf` and `isempty` are how you tell those two apart.

## What ranges are for

```console runnable
$ psql -tAc "select '[1,5)'::int4range @> 3 as contains_element, '[1,5)'::int4range @> '[2,3)'::int4range as contains_range, '[1,5)'::int4range && '[4,9)'::int4range as overlap, '[1,5)'::int4range -|- '[5,9)'::int4range as adjacent, '[1,5)'::int4range -|- '[6,9)'::int4range as not_adjacent"
t|t|t|t|f
```

`@>` does double duty — an element on the right or another range. `&&` overlaps. `-|-` is adjacency, and it is exactly true when the two ranges touch without overlapping, which is the test you would otherwise write as four comparisons and get wrong. The ordering operators compare position rather than value:

```console runnable
$ psql -tAc "select '[1,5)'::int4range << '[6,9)'::int4range as left_, '[6,9)'::int4range >> '[1,5)'::int4range as right_, '[1,5)'::int4range &< '[4,9)'::int4range as no_right"
t|t|t
```

Set arithmetic works where the answer is still one range:

```console runnable
$ psql -tAc "select ('[1,5)'::int4range + '[4,9)'::int4range)::text, ('[1,5)'::int4range * '[4,9)'::int4range)::text, ('[1,9)'::int4range - '[4,9)'::int4range)::text"
[1,9)|[4,5)|[1,4)
```

And refuses where it is not:

```console runnable
$ psql -tAc "select ('[1,5)'::int4range + '[7,9)'::int4range)::text"
ERROR:  result of range union would not be contiguous
```

That error is the reason multiranges exist. A multirange is an ordered set of non-overlapping ranges, and its union keeps the gap:

```console runnable
$ psql -c "select typname from pg_type where typtype = 'm' order by typname"
    typname
----------------
 datemultirange
 int4multirange
 int8multirange
 nummultirange
 tsmultirange
 tstzmultirange
(6 rows)
```

```console runnable
$ psql -tAc "select ('{[1,5)}'::int4multirange + '{[7,9)}'::int4multirange)::text, range_merge('{[1,5),[7,9)}'::int4multirange)::text"
{[1,5),[7,9)}|[1,9)
```

`range_merge` goes the other way, giving the smallest single range that covers the lot. A multirange unnests into its ranges:

```console runnable
$ psql -tAc "select int4multirange(int4range(1,5), int4range(7,9))::text, (select count(*) from unnest('{[1,5),[7,9)}'::int4multirange))"
{[1,5),[7,9)}|2
```

A `daterange` is the one most people meet first, and the half-open normalisation is what makes it behave:

```console runnable
$ psql -tAc "select daterange('2026-03-01','2026-03-08')::text, daterange('2026-03-01','2026-03-08') @> date '2026-03-07' as inside, daterange('2026-03-01','2026-03-08') @> date '2026-03-08' as upper_excluded"
[2026-03-01,2026-03-08)|t|f
```

```console runnable
$ psql -tAc "select upper(daterange('2026-03-01','2026-03-08')) - lower(daterange('2026-03-01','2026-03-08')) as nights"
7
```

Seven nights, checking out on the 8th, and the next booking can start on the 8th without overlapping. That is the same half-open convention `BETWEEN` could not give you, built into the type. Two bookings that must not overlap are an exclusion constraint on `&&`, which [[constraints]] covers.

## The other two engines

Neither SQLite nor MySQL has an array type or a range type. Where PostgreSQL would use an array, both reach for JSON:

```console runnable
$ sqlite3 ":memory:" "select json_array(1,2,3), json_array_length('[1,2,3]'), json_extract('[10,20,30]','\$[1]');"
[1,2,3]|3|20
```

```console runnable
$ sqlite3 ":memory:" "select value from json_each('[10,20,30]');"
10
20
30
```

`json_each` is SQLite's `unnest`, and note the subscript: `$[1]` gave 20, because JSON paths are zero-based where PostgreSQL arrays are one-based. MySQL is the same shape:

```console runnable
$ mysql learner -N -B -e "select json_array(1,2,3) as a, json_length('[1,2,3]') as b, json_extract('[10,20,30]','\$[1]') as c"
[1, 2, 3]	3	20
```

MySQL also has the `SET` type and the string functions that go with it, which is how a small fixed list of flags is stored there:

```console runnable
$ mysql learner -N -B -e "select find_in_set('b','a,b,c') as a, substring_index('a,b,c',',',2) as b"
2	a,b
```

For ranges, both engines store two columns and write the overlap test by hand — `a.start < b.end and b.start < a.end` — which works and cannot be indexed as one thing, cannot be constrained against overlap, and is written out four times in a schema before someone gets one of the comparisons the wrong way round.

```quiz
id: arr-subscript-miss
question: "An array has three elements and a query reads element 5, then slices 2:9. What happens?"
options:
  - text: "The subscript gives null and the slice clips to what exists; neither raises an error"
    correct: true
  - text: "Both raise an array subscript out of range error"
  - text: "The subscript gives null and the slice raises"
  - text: "The subscript raises and the slice returns an empty array"
explain: "PostgreSQL is forgiving at both ends: an out-of-range subscript is null, and a slice is clipped to the part that exists. That means an off-by-one does not announce itself; it shows up as an unexpected null in a column somewhere downstream."
```

```quiz
id: arr-bounds
question: "Why should code that walks an array use generate_subscripts or array_lower rather than counting from 1?"
options:
  - text: "An array's lower bound need not be 1 — a literal can set any bound, and then a loop from 1 reads nothing"
    correct: true
  - text: "Subscripts are zero-based in PostgreSQL, so counting from 1 skips the first element"
  - text: "array_length counts from 0 while subscripts count from 1"
  - text: "generate_subscripts is faster because it avoids a function call per element"
explain: "Subscripts start at 1 by convention, not by rule: '[5:7]={1,2,3}'::int[] has its elements at 5, 6 and 7. array_lower and array_upper report the real bounds, and generate_subscripts generates exactly them."
```

```quiz
id: arr-empty-any-all
question: "A filter is built as col <> ALL (:selected) where :selected is an array the user chose. The user chooses nothing. What does the filter match?"
options:
  - text: "Every row — ALL over an empty array is true, because nothing failed"
    correct: true
  - text: "No rows — ALL over an empty array is false"
  - text: "No rows — the comparison is null, and WHERE drops nulls"
  - text: "An error, because an empty array has no type to compare against"
explain: "The vacuous cases: over an empty array, = ANY is false and <> ALL is true. An empty selection therefore switches the filter off rather than filtering everything out, which may be what you wanted — but it should be a decision, not a surprise."
```

```quiz
id: arr-normalise
question: "'[1,5]'::int4range prints as [1,6). Why, and what would '[1.0,5.0]'::numrange print as?"
options:
  - text: "int4 is discrete so ranges are normalised to half-open form; numeric is continuous so [1.0,5.0] stays as written"
    correct: true
  - text: "Both are normalised; numrange would print as [1.0,6.0)"
  - text: "The display is normalised but the stored value keeps the original brackets"
  - text: "int4range always adds one to the upper bound to leave room for an exclusion constraint"
explain: "A discrete range's element type has a next value, so every way of writing the same set can be reduced to one canonical form — [lower, upper). That is what makes two equal sets compare equal. numeric has no next value, so numrange keeps whatever brackets it was given."
```

```quiz
id: arr-union-gap
question: "'[1,5)'::int4range + '[7,9)'::int4range raises 'result of range union would not be contiguous'. What is the right type for that value?"
options:
  - text: "A multirange, which holds an ordered set of non-overlapping ranges and keeps the gap"
    correct: true
  - text: "An array of ranges, which is the only way to hold two disjoint ranges"
  - text: "range_merge, which returns both ranges as a pair"
  - text: "There is none; disjoint ranges have to be stored as two rows"
explain: "A range is one pair of bounds and cannot represent a gap, so the union raises rather than quietly returning something wrong. int4multirange holds {[1,5),[7,9)}. range_merge does the opposite: it collapses a multirange into the smallest single range covering it, [1,9)."
```

```quiz
id: arr-daterange-nights
question: "A booking is stored as daterange('2026-03-01','2026-03-08'). Does a booking starting on 2026-03-08 overlap it, and how many nights is it?"
options:
  - text: "No overlap, and seven nights — the upper bound is excluded by the normalised half-open form"
    correct: true
  - text: "They overlap on the 8th, and it is eight nights"
  - text: "No overlap, and eight nights, because both bounds are counted"
  - text: "It depends on whether the range was written with square or round brackets"
explain: "daterange(a, b) defaults to '[)' and int4-like discrete normalisation keeps it there, so the 8th is not in the range: && is false against a range starting on the 8th, and upper - lower is 7. This is exactly the convention BETWEEN cannot express, which is why ranges beat a pair of date columns for anything that must not double-book."
```

```mistakes
- **Counting array subscripts from 1 without checking.** The bound is a convention, and `array_lower` tells you the truth. `generate_subscripts` and `WITH ORDINALITY` are not the same thing when the bound is shifted.
- **Treating an out-of-range subscript as an error that will surface.** It is a null, and a slice past the end is silently clipped. Neither will fail the query that contained the mistake.
- **Using `array_position` in a `WHERE` clause.** It cannot use an index. `@>`, `<@` and `&&` can, with GIN.
- **Expecting `array_append` to modify the column.** Every array function returns a new array; an `UPDATE … SET a = array_append(a, x)` is the shape to write.
- **Building a filter as `<> ALL (:array)` without handling the empty case.** An empty array makes it true for every row.
- **Writing `[1,5]` for an integer range and expecting it back.** It is normalised to `[1,6)`, and so is everything else that means the same set. Only continuous ranges keep their brackets.
- **Checking a range's emptiness with `lower(r) is null`.** That is also true of an unbounded lower end. `isempty(r)` is the question you meant.
- **Adding two disjoint ranges.** `+` raises rather than inventing a value. Use a multirange, or `range_merge` if covering the gap is acceptable.
- **Storing a period as two date columns and hand-writing the overlap test.** Four comparisons, one of which will eventually be wrong, and no exclusion constraint. A `daterange` is one column, one operator and one constraint.
- **Confusing `string_agg` and `array_agg` over a column with nulls.** `array_agg` keeps them and `string_agg` drops them, and the counts you derive afterwards differ accordingly.
```

## Practice

```task
id: arr-build-and-search
title: "Building, slicing and searching an array"
goal: |
  In `/home/learner/lab/functions-and-operators/arrays`, exercise the array functions.

  1. Write `shape.txt`: one line, `lower|upper|length|ndims|cardinality`, for the array
     `array[[1,2],[3,4]]` — the lower and upper bound and the length of dimension 1, the number of
     dimensions, and the total element count.
  2. Write `reach.txt`: one line, `a|b|c|d`, holding element 2 of `array[10,20,30]`, the slice
     `[2:3]` of it, whether element 5 is null, and the slice `[2:9]`. Print the arrays in their
     literal form.
  3. Write `change.txt`: one line, `a|b|c`, holding `array[1,2] || 3`, `array_remove(array[1,2,2,3], 2)`
     and `array_replace(array[1,2,2,3], 2, 9)`, all in literal form.
  4. Write `find.txt`: one line, `first|all|contains|overlap`, holding
     `array_position(array['a','b','c','b'], 'b')`, `array_positions` of the same, whether
     `array[1,2,3]` contains `array[2]`, and whether `array[1,2]` overlaps `array[5]`.
folder: /home/learner/lab/functions-and-operators/arrays
setup: |
  mkdir -p /home/learner/lab/functions-and-operators/arrays
hints:
  - "An array needs `::text` to print in the unaligned format alongside scalars."
  - "A whole-array expression has to be parenthesised before a subscript: `(array[10,20,30])[2]`."
  - "`@>` is contains and `&&` is overlaps; both take two arrays."
checks:
  - name: "The shape of a two-by-two"
    run: cat /home/learner/lab/functions-and-operators/arrays/shape.txt
    expect: "1|2|2|2|4"
  - name: "A subscript, two slices and a miss"
    run: cat /home/learner/lab/functions-and-operators/arrays/reach.txt
    expect: "20|{20,30}|t|{20,30}"
  - name: "Three changed arrays"
    run: cat /home/learner/lab/functions-and-operators/arrays/change.txt
    expect: "{1,2,3}|{1,3}|{1,9,9,3}"
  - name: "Two searches and two operators"
    run: cat /home/learner/lab/functions-and-operators/arrays/find.txt
    expect: "2|{2,4}|t|f"
solution: |
  cd /home/learner/lab/functions-and-operators/arrays
  psql -tA -F '|' -c "select array_lower(array[[1,2],[3,4]],1), array_upper(array[[1,2],[3,4]],1), array_length(array[[1,2],[3,4]],1), array_ndims(array[[1,2],[3,4]]), cardinality(array[[1,2],[3,4]])" > shape.txt
  psql -tA -F '|' -c "select (array[10,20,30])[2], (array[10,20,30])[2:3]::text, (array[10,20,30])[5] is null, (array[10,20,30])[2:9]::text" > reach.txt
  psql -tA -F '|' -c "select (array[1,2] || 3)::text, array_remove(array[1,2,2,3],2)::text, array_replace(array[1,2,2,3],2,9)::text" > change.txt
  psql -tA -F '|' -c "select array_position(array['a','b','c','b'],'b'), array_positions(array['a','b','c','b'],'b')::text, array[1,2,3] @> array[2], array[1,2] && array[5]" > find.txt
```

```task
id: arr-rows-and-back
title: "An array into rows and back"
goal: |
  In `/home/learner/lab/functions-and-operators/unnesting`, convert between arrays and rows.

  1. Write `ordinal.txt`: one line per element of `array['a','b','c']`, as `letter|n`, using
     `WITH ORDINALITY` for the position.
  2. Write `paired.txt`: the rows of `unnest(array['a','b','c'], array[1,2])` as `letter|n`, with
     the missing value printed as the word `null`.
  3. Write `back.txt`: one line, `sorted|withnulls|joined`, holding `array_agg` of
     `unnest(array[3,1,2])` ordered ascending, `array_agg` of `unnest(array['a',null,'c'])`, and
     `string_agg` of the same with a comma.
  4. Write `split.txt`: one line, `a|b|c|d`, holding `string_to_array('a,b,,c', ',')`, the same with
     an empty string as the null marker, `array_to_string(array['a',null,'c'], '-')`, and the same
     with `X` as the null marker.
folder: /home/learner/lab/functions-and-operators/unnesting
setup: |
  mkdir -p /home/learner/lab/functions-and-operators/unnesting
hints:
  - "`unnest(...) with ordinality as t(letter, n)` names both output columns."
  - "`coalesce(n::text, 'null')` prints the padding null as a word."
  - "`array_agg` needs an input row set; `unnest(...) as x` in the FROM clause provides one."
checks:
  - name: "Three letters and their positions"
    run: cat /home/learner/lab/functions-and-operators/unnesting/ordinal.txt
    expect: |
      a|1
      b|2
      c|3
  - name: "Two arrays lined up, the short one padded"
    run: cat /home/learner/lab/functions-and-operators/unnesting/paired.txt
    expect: |
      a|1
      b|2
      c|null
  - name: "Back into arrays, nulls kept and dropped"
    run: cat /home/learner/lab/functions-and-operators/unnesting/back.txt
    expect: "{1,2,3}|{a,NULL,c}|a,c"
  - name: "Text to array and back"
    run: cat /home/learner/lab/functions-and-operators/unnesting/split.txt
    expect: '{a,b,"",c}|{a,b,NULL,c}|a-c|a-X-c'
solution: |
  cd /home/learner/lab/functions-and-operators/unnesting
  psql -tA -F '|' -c "select letter, n from unnest(array['a','b','c']) with ordinality as t(letter, n) order by n" > ordinal.txt
  psql -tA -F '|' -c "select letter, coalesce(n::text,'null') from unnest(array['a','b','c'], array[1,2]) as t(letter, n)" > paired.txt
  psql -tA -F '|' -c "select (select array_agg(x order by x) from unnest(array[3,1,2]) as x)::text, (select array_agg(v) from unnest(array['a',null,'c']) as v)::text, (select string_agg(v, ',') from unnest(array['a',null,'c']) as v)" > back.txt
  psql -tA -F '|' -c "select string_to_array('a,b,,c', ',')::text, string_to_array('a,b,,c', ',', '')::text, array_to_string(array['a',null,'c'], '-'), array_to_string(array['a',null,'c'], '-', 'X')" > split.txt
```

```task
id: arr-ranges
title: "Ranges, gaps and a booking that does not clash"
goal: |
  In `/home/learner/lab/functions-and-operators/ranges2`, use the range types.

  1. Write `normal.txt`: one line, `a|b|c|d`, holding `'[1,5]'::int4range`, `'(1,5)'::int4range`,
     `int4range(1,5,'[]')` and `'[1.0,5.0]'::numrange`, all as text, so the normalisation of the
     discrete ones is visible against the continuous one.
  2. Write `parts.txt`: one line, `lower|upper|lower_inc|upper_inc|empty`, for `'[1,5)'::int4range`,
     with `empty` being `isempty('[1,1)'::int4range)`.
  3. Write `ops.txt`: one line, `a|b|c|d`, holding whether `'[1,5)'::int4range` contains 3, whether
     it overlaps `'[4,9)'`, whether it is adjacent to `'[5,9)'`, and whether it is adjacent to
     `'[6,9)'`.
  4. Write `gap.txt`: one line, `union|merge|refused`, holding the union of two adjacent
     multiranges `{[1,5)}` and `{[7,9)}` as text, `range_merge` of that result, and the count of
     lines reporting that a range union would not be contiguous, from attempting
     `'[1,5)'::int4range + '[7,9)'::int4range`.
folder: /home/learner/lab/functions-and-operators/ranges2
setup: |
  mkdir -p /home/learner/lab/functions-and-operators/ranges2
hints:
  - "A range needs `::text` to print beside scalars in the unaligned format."
  - "`-|-` is the adjacency operator; the shell passes it through unchanged inside the SQL string."
  - "`psql -c … 2>&1 | grep -c 'not be contiguous'` counts the error."
checks:
  - name: "Discrete normalised, continuous left alone"
    run: cat /home/learner/lab/functions-and-operators/ranges2/normal.txt
    expect: "[1,6)|[2,5)|[1,6)|[1.0,5.0]"
  - name: "The parts of a half-open range"
    run: cat /home/learner/lab/functions-and-operators/ranges2/parts.txt
    expect: "1|5|t|f|t"
  - name: "Contains, overlaps and adjacent"
    run: cat /home/learner/lab/functions-and-operators/ranges2/ops.txt
    expect: "t|t|t|f"
  - name: "A gap kept, closed, and refused"
    run: cat /home/learner/lab/functions-and-operators/ranges2/gap.txt
    expect: "{[1,5),[7,9)}|[1,9)|1"
solution: |
  cd /home/learner/lab/functions-and-operators/ranges2
  psql -tA -F '|' -c "select '[1,5]'::int4range::text, '(1,5)'::int4range::text, int4range(1,5,'[]')::text, '[1.0,5.0]'::numrange::text" > normal.txt
  psql -tA -F '|' -c "select lower('[1,5)'::int4range), upper('[1,5)'::int4range), lower_inc('[1,5)'::int4range), upper_inc('[1,5)'::int4range), isempty('[1,1)'::int4range)" > parts.txt
  psql -tA -F '|' -c "select '[1,5)'::int4range @> 3, '[1,5)'::int4range && '[4,9)'::int4range, '[1,5)'::int4range -|- '[5,9)'::int4range, '[1,5)'::int4range -|- '[6,9)'::int4range" > ops.txt
  u=$(psql -tAc "select ('{[1,5)}'::int4multirange + '{[7,9)}'::int4multirange)::text")
  m=$(psql -tAc "select range_merge('{[1,5),[7,9)}'::int4multirange)::text")
  r=$(psql -c "select ('[1,5)'::int4range + '[7,9)'::int4range)::text" 2>&1 | grep -c 'not be contiguous')
  printf '%s|%s|%s\n' "$u" "$m" "$r" > gap.txt
```
