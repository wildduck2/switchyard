---
id: the-data-type-modules
title: "The data type modules"
summary: |
  Install ltree, cube, seg and isn, model a hierarchy in one column, read a
  box and a measurement with error bars, let a product number check its own
  check digit, and see what the same four jobs cost in MySQL and SQLite.
minutes: 46
objectives:
  - "Install the four supplied type modules and read the footprint each one leaves in the catalogue."
  - "Query a hierarchy with ltree paths, lquery patterns and a GiST index."
  - "Store a point, a box and a measurement with error bars, and read the plans their indexes give."
  - "Let a product number validate itself, and compare the same four jobs against MySQL and SQLite."
---

The module on [[extensions]] installed types that somebody somewhere decided
every schema wants: a key and value map, a string that compares without regard
to case, a generated identifier. This lesson is the other half of the shelf, the
part nobody installs by accident. Four modules, four problems, and not one of
them is a problem you will have on every project.

A tree of categories where the depth is not known in advance. A point in three
dimensions, or a box around it, where the question is which of half a million
rows is nearest. A measurement that is not a number but a number with error
bars, where two readings overlap or they do not. A product number with a check
digit, where the question is whether somebody typed it correctly.

Each of those has a type on the shelf, and each of those also has a way of
doing without one: a text column with dots in it, a pair of columns, a check
constraint. The way to decide between them is not to read the module's
documentation but to see what it gives you that the plain column does not, and
that is what this lesson measures. Everything is done twice over in MySQL and
in SQLite at the end, because the answer there is usually a different shape
rather than a missing feature.

The lab is the course database, with four tables built and dropped on the way
through, beside the course MySQL server and a SQLite file.

## The five on the shelf

Start with what the distribution has, and with the one line of description
each module carries.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select name, default_version, comment from pg_available_extensions where name in ('ltree', 'cube', 'seg', 'isn', 'earthdistance') order by 1"
cube|1.5|data type for multidimensional cubes
earthdistance|1.2|calculate great-circle distances on the surface of the Earth
isn|1.3|data types for international product numbering standards
ltree|1.3|data type for hierarchical tree-like structures
seg|1.4|data type for representing line segments or floating-point intervals
```

Five comments, five jobs. The last one is the odd one out, and the version
listing says why.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select v.name, v.version, v.trusted, v.superuser, coalesce(array_to_string(v.requires, ' '), '') as requires from pg_available_extension_versions v join pg_available_extensions a using (name) where v.name in ('ltree', 'cube', 'seg', 'isn', 'earthdistance') and v.version = a.default_version order by 1"
cube|1.5|t|t|
earthdistance|1.2|f|t|cube
isn|1.3|t|t|
ltree|1.3|t|t|
seg|1.4|t|t|
```

Four of the five are trusted, which as the module on [[extensions]] established
means an ordinary role with create privilege on the schema may install them.
The fifth is not trusted and names a requirement: earthdistance is a module
built on top of another module, which is the whole reason it is in this lesson
at the end rather than beside the other four.

The database starts with the one extension the template gave it.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_extension"
1
```

## What four statements added

Four statements, no output, and a very uneven bill.

```console runnable
$ psql -w -X -q -d learner -c "create extension ltree" -c "create extension cube" -c "create extension seg" -c "create extension isn"
```

The bill is worth reading per catalogue, because the four modules are not the
same size at all.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select e.extname, d.classid::regclass::text as kind, count(*) from pg_depend d join pg_extension e on e.oid = d.refobjid where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e' and e.extname in ('ltree','cube','seg','isn') group by 1,2 order by 1,2"
cube|pg_opclass|2
cube|pg_operator|14
cube|pg_opfamily|2
cube|pg_proc|40
cube|pg_type|2
isn|pg_cast|20
isn|pg_opclass|16
isn|pg_operator|168
isn|pg_opfamily|2
isn|pg_proc|245
isn|pg_type|16
ltree|pg_opclass|4
ltree|pg_operator|49
ltree|pg_opfamily|4
ltree|pg_proc|80
ltree|pg_type|8
seg|pg_opclass|2
seg|pg_operator|13
seg|pg_opfamily|2
seg|pg_proc|27
seg|pg_type|2
```

Read the proc counts first. seg is twenty seven functions, cube is forty, ltree
is eighty, and isn is two hundred and forty five. The operator counts are the
same story: thirteen, fourteen, forty nine, and a hundred and sixty eight. A
module that defines one type and a handful of operators is a small thing. A
module that defines eight types, each of which compares against all the others,
is a large one, and nothing about the problem isn is solving is large. The
numbers are a count of combinations rather than a count of ideas.

The types themselves are a shorter list.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select t.typname, t.typlen, t.typcategory from pg_depend d join pg_extension e on e.oid = d.refobjid join pg_type t on t.oid = d.objid where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e' and d.classid = 'pg_type'::regclass and e.extname in ('ltree','cube','seg') and t.typtype = 'b' and t.typlen <> -1 or t.typname in ('ltree','lquery','ltxtquery','cube') order by 1"
cube|-1|U
lquery|-1|U
ltree|-1|U
ltxtquery|-1|U
seg|12|U
```

ltree brings three types rather than one, and the two extra ones are query
languages: lquery is a pattern over paths and ltxtquery is a full text style
expression over labels. cube brings one type and seg brings one, and seg is the
only one of the five with a fixed length, twelve bytes, because a pair of
floats and a pair of digit counts is all it ever needs. The others are variable
length because a path and a cube can be any size. All five are in category U,
which is the category for a user defined type with no family.

Three of the types are indexable, and the access methods they offer are not the
same.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select a.amname, o.opcname, o.opcdefault from pg_opclass o join pg_am a on a.oid = o.opcmethod join pg_type t on t.oid = o.opcintype where t.typname in ('ltree','cube','seg') order by 1,2"
btree|cube_ops|t
btree|ltree_ops|t
btree|seg_ops|t
gist|gist_cube_ops|t
gist|gist_ltree_ops|t
gist|gist_seg_ops|t
hash|hash_ltree_ops|t
```

Every one of the three has a default B-tree operator class, so a column of any
of them can be sorted and compared for equality. Every one also has a default
GiST class, which is where the containment and overlap operators live. ltree
has a hash class on top of that, which is why it is the one that can also be a
hash index or a partition key. Seven operator classes for three types, and the
reason there is more than one per type is that the two access methods answer
different questions about the same values. The module on
[[the-other-index-types]] drew that distinction in general; here it is in a
catalogue listing.

## A tree in one column

A table with eleven rows is enough for everything ltree does. The column is a
path, and a path is a dotted list of labels.

```console runnable
$ psql -w -X -q -d learner -c "create table dt_node (id int primary key, path ltree not null, title text not null)"
```

```console runnable
$ psql -w -X -q -d learner -c "insert into dt_node values (1,'Top','everything'),(2,'Top.Science','science'),(3,'Top.Science.Astronomy','astronomy'),(4,'Top.Science.Astronomy.Astrophysics','astrophysics'),(5,'Top.Science.Astronomy.Cosmology','cosmology'),(6,'Top.Science.Physics','physics'),(7,'Top.Hobbies','hobbies'),(8,'Top.Hobbies.Amateurs_Astronomy','amateur astronomy'),(9,'Top.Collections','collections'),(10,'Top.Collections.Pictures','pictures'),(11,'Top.Collections.Pictures.Astronomy','astronomy pictures')"
```

The rows read like a directory listing, and the ordering is the one you want
without asking for it.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select id, path, nlevel(path) from dt_node order by path"
1|Top|1
9|Top.Collections|2
10|Top.Collections.Pictures|3
11|Top.Collections.Pictures.Astronomy|4
7|Top.Hobbies|2
8|Top.Hobbies.Amateurs_Astronomy|3
2|Top.Science|2
3|Top.Science.Astronomy|3
4|Top.Science.Astronomy.Astrophysics|4
5|Top.Science.Astronomy.Cosmology|4
6|Top.Science.Physics|3
```

Note what ordering by the path did: every child follows its parent and the
subtrees do not interleave. That is the B-tree class doing an ordinary
comparison, label by label, and it is the first thing a text column with dots
in it also gives you. nlevel is the depth, counted from one.

The first thing a text column does not give you is the descendant test.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select id, path from dt_node where path <@ 'Top.Science' order by path"
2|Top.Science
3|Top.Science.Astronomy
4|Top.Science.Astronomy.Astrophysics
5|Top.Science.Astronomy.Cosmology
6|Top.Science.Physics
```

Five rows, and the one on the left is included because a path is a descendant
of itself. The operator reads as is contained by, and its mirror image reads as
contains.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from dt_node where 'Top.Science' @> path"
5
```

Same five rows, counted from the other side. A text column would need a like
pattern with the dot escaped and an or for the exact match, and the pattern
would stop working the moment a label contained the character the pattern was
built from.

## Taking a path apart

The functions are the small change of the type, and four of them answer
everything.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select nlevel('Top.Science.Astronomy'::ltree) as levels, subltree('Top.Science.Astronomy', 0, 2) as first_two, subpath('Top.Science.Astronomy', 1) as after_the_first, index('Top.Science.Astronomy'::ltree, 'Science') as where_science_is"
3|Top.Science|Science.Astronomy|1
```

Three levels, the first two of them as a path, everything after the first as a
path, and the position of a named label counted from zero. The last one is the
function that makes the others useful, because once you know where a label is
you can cut the path there.

Four more build paths rather than reading them.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select 'Top.Science'::ltree || 'Chemistry'::ltree as joined, lca('Top.Science.Astronomy'::ltree, 'Top.Science.Physics'::ltree) as common, ltree2text('Top.Science'::ltree) as as_text, text2ltree('a.b')::text as from_text"
Top.Science.Chemistry|Top.Science|Top.Science|a.b
```

The concatenation operator takes two paths and gives a longer one, which is how
a child is written when the parent is in a variable. lca is the longest common
ancestor of its arguments. The two conversion functions exist because a path is
not text and will not silently become text: the cast has to be written.

lca also has an array form, which is the one you want over a query result.

```console runnable
$ psql -w -X -d learner -tAc "select lca(array_agg(path)) from dt_node where path <@ 'Top.Science.Astronomy'"
Top.Science
```

Three paths under astronomy and their longest common ancestor is the level
above, because the common prefix of the three is two labels long.

A label is not an arbitrary string, and the error says so.

```console runnable
$ psql -w -X -d learner -tAc "select 'Top.Bad Label'::ltree" 2>&1 | head -3
ERROR:  ltree syntax error at character 8
LINE 1: select 'Top.Bad Label'::ltree
               ^
```

A label is letters, digits and underscores, and a space ends the parse. The
character position in the message is the offset inside the literal, which is
worth knowing when the literal is long.

## The query language for paths

lquery is where the type earns its place. The patterns below are all against
the same eleven rows, and the operator is the same one every time.

A star stands for exactly one label.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select id, path from dt_node where path ~ 'Top.*.Astronomy' order by path"
11|Top.Collections.Pictures.Astronomy
3|Top.Science.Astronomy
```

Two matches at different depths, because the star matched one label in each.
A star at the end stands for any number of labels, including none.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select id, path from dt_node where path ~ '*.Astronomy.*' order by path"
11|Top.Collections.Pictures.Astronomy
3|Top.Science.Astronomy
4|Top.Science.Astronomy.Astrophysics
5|Top.Science.Astronomy.Cosmology
```

Four rows: the two paths that end in astronomy and the two below one of them.
The number of labels a star covers can be pinned down with a range.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select id, path from dt_node where path ~ 'Top.*{1,2}' order by path"
9|Top.Collections
10|Top.Collections.Pictures
7|Top.Hobbies
8|Top.Hobbies.Amateurs_Astronomy
2|Top.Science
3|Top.Science.Astronomy
6|Top.Science.Physics
```

Seven rows, which is everything one or two levels below the top. A single
number in the braces is an exact count.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select id, path from dt_node where path ~ 'Top.*{2}' order by path"
10|Top.Collections.Pictures
8|Top.Hobbies.Amateurs_Astronomy
3|Top.Science.Astronomy
6|Top.Science.Physics
```

Four rows, all of them exactly two levels below the top. The braces belong to
the star, not to the pattern.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from dt_node where path ~ 'Top.{2}'" 2>&1 | head -3
ERROR:  lquery syntax error at character 5
LINE 1: select count(*) from dt_node where path ~ 'Top.{2}'
                                                  ^
```

A pattern that opens a brace without a star in front of it is a syntax error,
and the position again points inside the literal.

Alternatives are written with a vertical bar.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select id, path from dt_node where path ~ 'Top.Science|Hobbies.*' order by path"
7|Top.Hobbies
8|Top.Hobbies.Amateurs_Astronomy
2|Top.Science
3|Top.Science.Astronomy
4|Top.Science.Astronomy.Astrophysics
5|Top.Science.Astronomy.Cosmology
6|Top.Science.Physics
```

Seven rows, which is the union of two subtrees. The bar binds to the label it
is written on, so the pattern reads as the top, then either of two labels, then
anything.

Three modifiers go on the end of a label. A star after a label is a prefix
match.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select id, path from dt_node where path ~ '*.Astro*' order by path"
11|Top.Collections.Pictures.Astronomy
3|Top.Science.Astronomy
4|Top.Science.Astronomy.Astrophysics
```

Three rows rather than two, because the prefix matched astrophysics as well as
astronomy, and cosmology does not start with those letters. A percent sign
matches on word boundaries inside a label, where the words are separated by
underscores.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select id, path from dt_node where path ~ '*.Amateurs%' order by path"
8|Top.Hobbies.Amateurs_Astronomy
```

One row, and the label it matched is the one with an underscore in it. That is
the modifier to remember when labels are built out of several words, because a
prefix match would not have found this one from its second word. An at sign
makes the comparison case insensitive.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select id, path from dt_node where path ~ '*.astronomy@' order by path"
11|Top.Collections.Pictures.Astronomy
3|Top.Science.Astronomy
```

Two rows from a pattern written entirely in lower case. The module on
[[localization]] made the general point that case folding is a property of a
collation; here it is a property of one character in a pattern.

Negation is written with an exclamation mark in front of a label, and because
that character means something to the shell the whole statement is written in
single quotes with the pattern in dollar quotes.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c 'select id, path from dt_node where path ~ $$Top.!Science.*$$ order by path'
9|Top.Collections
10|Top.Collections.Pictures
11|Top.Collections.Pictures.Astronomy
7|Top.Hobbies
8|Top.Hobbies.Amateurs_Astronomy
```

Five rows, which is everything under the top that does not go through science.
A pattern can also be one of a list, which is what the question mark operator
takes.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from dt_node where path ? array['Top.Science.*', 'Top.Hobbies.*']::lquery[]"
7
```

Seven rows matching either of two patterns. The array form is the one to use
when the patterns come from the application rather than from the query text.

The third query type is a different shape again: it asks about the labels
without caring where they are.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c 'select id, path from dt_node where path @ $$Astronomy & !Pictures$$ order by path'
3|Top.Science.Astronomy
4|Top.Science.Astronomy.Astrophysics
5|Top.Science.Astronomy.Cosmology
```

Three rows, read as the word astronomy appears somewhere in the path and the
word pictures does not. ltxtquery has and, or and not and no notion of
position, which makes it the right tool when the hierarchy is a tagging scheme
rather than a tree.

## Two indexes and what each one answers

Both classes on the same column, so the planner has a choice.

```console runnable
$ psql -w -X -q -d learner -c "create index dt_node_gist on dt_node using gist (path)" -c "create index dt_node_btree on dt_node (path)"
```

The sizes are the first surprise.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select indexname, pg_relation_size(indexname::regclass) as bytes from pg_indexes where tablename = 'dt_node' order by 1"
dt_node_btree|16384
dt_node_gist|8192
dt_node_pkey|16384
```

The GiST index is one page and the B-tree is two, on eleven rows. Nothing
general follows from eleven rows except that the two structures are not the
same shape: a GiST entry for a path is a signature rather than the path itself,
and a signature for a short path is small.

The descendant test goes to the GiST index.

```console runnable
$ psql -w -X -d learner -c "set enable_seqscan = off" -c "explain (costs off) select id from dt_node where path <@ 'Top.Science'" | head -6
SET
                  QUERY PLAN                  
----------------------------------------------
 Index Scan using dt_node_gist on dt_node
   Index Cond: (path <@ 'Top.Science'::ltree)
(2 rows)
```

An index scan with the containment operator in the index condition, which is
the point of the class. The lquery pattern goes there too.

```console runnable
$ psql -w -X -d learner -c "set enable_seqscan = off" -c "explain (costs off) select id from dt_node where path ~ 'Top.*.Astronomy'" | head -6
SET
                    QUERY PLAN                    
--------------------------------------------------
 Index Scan using dt_node_gist on dt_node
   Index Cond: (path ~ 'Top.*.Astronomy'::lquery)
(2 rows)
```

Same index, different operator, and the pattern is in the index condition
rather than in a filter above it, which means the index is doing the matching
rather than the executor. That is the reading that decides whether a GiST index
on a path column is worth its space.

Drop it and ask the same two questions again.

```console runnable
$ psql -w -X -q -d learner -c "drop index dt_node_gist"
```

```console runnable
$ psql -w -X -d learner -c "set enable_seqscan = off" -c "explain (costs off) select id from dt_node where path = 'Top.Science'" | head -6
SET
                 QUERY PLAN                  
---------------------------------------------
 Index Scan using dt_node_btree on dt_node
   Index Cond: (path = 'Top.Science'::ltree)
(2 rows)
```

Equality is answered by the B-tree, which is what a B-tree is for.

```console runnable
$ psql -w -X -d learner -c "set enable_seqscan = off" -c "explain (costs off) select id from dt_node where path <@ 'Top.Science'" | head -6
SET
                QUERY PLAN                
------------------------------------------
 Seq Scan on dt_node
   Disabled: true
   Filter: (path <@ 'Top.Science'::ltree)
```

Containment is not, and with sequential scans switched off the planner says so
in the clearest way it has: the sequential scan it chose is marked disabled,
which means it had nothing else to offer and used the plan it was told not to.
The filter is above the scan rather than in an index condition. A B-tree on a
path column answers equality and ordering and prefix ranges, and the subtree
question is not one of them.

## A point, a box, and the distance between them

cube is two things in one type. A list of coordinates is a point.

```console runnable
$ psql -w -X -d learner -tAc "select '(1,2,3)'::cube"
(1, 2, 3)
```

Note the spacing in the output: the type prints a comma and a space between
coordinates whatever the input looked like. Two lists are the opposite corners
of a box, and four functions read either shape.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select cube_dim('(1,2,3)'::cube) as dimensions, cube_is_point('(1,2,3)'::cube) as is_a_point, cube_ll_coord('(1,2),(3,4)'::cube, 1) as lower_left_1, cube_ur_coord('(1,2),(3,4)'::cube, 1) as upper_right_1"
3|t|1|3
```

Three dimensions, a true for being a point, and the first coordinate of each
corner of a two dimensional box. The corner functions are one based, which is
the opposite of subpath in ltree, and that inconsistency is a fact about two
modules written years apart rather than about either type.

Three distance operators come with it.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select '(1,2,3)'::cube <-> '(4,5,6)'::cube as euclidean, '(1,2,3)'::cube <#> '(4,5,6)'::cube as taxicab, '(1,2,3)'::cube <=> '(4,5,6)'::cube as chebyshev"
5.196152422706632|9|3
```

Straight line, city block, and the largest single difference. The first is the
one everybody wants and the other two exist because they are cheaper and
because some problems are actually asking for them. The three squares of the
differences here are nine each, so the straight line distance is the square
root of twenty seven.

Containment and overlap are the operators a GiST index can answer.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select '(0,0),(2,2)'::cube @> '(1,1)'::cube as contains_the_point, '(0,0),(2,2)'::cube && '(1,1),(3,3)'::cube as overlaps, '(1,2,3)'::cube = '(1, 2, 3)'::cube as equal"
t|t|t
```

A box contains a point, two boxes overlap, and two spellings of the same point
are equal. Three more functions build cubes out of cubes.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select cube_union('(0,0)'::cube, '(2,2)'::cube) as union_of_two_points, cube_inter('(0,0),(2,2)'::cube, '(1,1),(3,3)'::cube) as intersection, cube_enlarge('(1,1)'::cube, 1, 2) as grown_by_one"
(0, 0),(2, 2)|(1, 1),(2, 2)|(0, 0),(2, 2)
```

The union of two points is the box with those corners, the intersection of two
boxes is the overlapping part, and enlarging a point by one in two dimensions
gives a two by two box around it. There is also a constructor that takes arrays
rather than a literal.

```console runnable
$ psql -w -X -d learner -tAc "select cube(array[1,2,3]::float8[], array[4,5,6]::float8[])"
(1, 2, 3),(4, 5, 6)
```

Which is the form to use from application code, because the arrays can be
parameters and the literal cannot.

The type has one hard limit.

```console runnable
$ psql -w -X -d learner -tAc "select cube_dim(cube(array(select 1.0::float8 from generate_series(1,100))))"
100
```

```console runnable
$ psql -w -X -d learner -tAc "select cube(array(select 1.0::float8 from generate_series(1,101)))" 2>&1 | head -3
ERROR:  array is too long
DETAIL:  A cube cannot have more than 100 dimensions.
```

A hundred dimensions is fine and a hundred and one is an error, with the detail
line naming the limit. That is low enough to matter: a vector of embeddings
from anything modern is longer than this, and the module is not the tool for
it. What it is the tool for is a handful of dimensions where the question is
which rows are nearest.

Five hundred rows, three dimensions each, and a GiST index.

```console runnable
$ psql -w -X -q -d learner -c "create table dt_point (id int primary key, c cube not null)" -c "insert into dt_point select i, cube(array[(i % 17)::float8, (i % 11)::float8, (i % 7)::float8]) from generate_series(1, 500) i" -c "create index dt_point_c on dt_point using gist (c)"
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select id, c, round((c <-> '(0,0,0)'::cube)::numeric, 3) as distance from dt_point order by c <-> '(0,0,0)'::cube, id limit 5"
154|(1, 0, 0)|1.000
1|(1, 1, 1)|1.732
308|(2, 0, 0)|2.000
35|(1, 2, 0)|2.236
408|(0, 1, 2)|2.236
```

Five rows in order of distance from the origin, with the distance printed
beside them. The plan is the reason this is interesting.

```console runnable
$ psql -w -X -d learner -c "explain (costs off) select id from dt_point order by c <-> '(0,0,0)'::cube limit 5" | head -6
                  QUERY PLAN                   
-----------------------------------------------
 Limit
   ->  Index Scan using dt_point_c on dt_point
         Order By: (c <-> '(0, 0, 0)'::cube)
(3 rows)
```

An index scan with an order by in it rather than a sort above it. That is a
nearest neighbour search, which a B-tree cannot do at all: the index is walked
in order of distance from the query point, and the limit stops it after five
rows without reading the rest of the table. Everything in this plan is a
property of the GiST class, not of the type.

The containment question goes to the same index.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from dt_point where c <@ '(0,0,0),(3,3,3)'::cube"
25
```

```console runnable
$ psql -w -X -d learner -c "explain (costs off) select count(*) from dt_point where c <@ '(0,0,0),(3,3,3)'::cube" | head -6
                       QUERY PLAN                       
--------------------------------------------------------
 Aggregate
   ->  Index Only Scan using dt_point_c on dt_point
         Index Cond: (c <@ '(0, 0, 0),(3, 3, 3)'::cube)
(3 rows)
```

Twenty five of five hundred rows inside a three by three by three box, with an
index only scan, which here means the index held everything the query asked
for because the only column selected was being counted.

## A number with error bars

seg is a type for a measurement, and a measurement is a range rather than a
number. The plainest input is two numbers.

```console runnable
$ psql -w -X -d learner -tAc "select '1.5..2.0'::seg"
1.5 .. 2.0
```

Note that the output is spaced differently from the input: the type has one
canonical form and prints it. Three other input forms say the same kind of
thing.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select '~5.0'::seg as about_five, '5.0(+-)0.3'::seg as five_plus_or_minus, '>5.0'::seg as above_five, '<5.0'::seg as below_five"
~5.0|4.7 .. 5.3|>5.0|<5.0
```

A tilde means about, a plus or minus form is expanded into the range it
describes, and the two one sided forms are kept as they were written rather
than turned into a range with an infinite end. Two more forms leave an end
open.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select '5..'::seg as open_above, '..5'::seg as open_below, '1.5e-2..2.0e-2'::seg as in_exponent_form"
5 ..|.. 5|0.015 .. 0.020
```

And the exponent form is converted into plain digits, with the number of digits
chosen to match what was written.

That last point is the one worth stopping on, because it is unusual.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select '6.3'::seg as one_digit, '6.30'::seg as two_digits, '6.300'::seg as three_digits"
6.3|6.30|6.300
```

Three values that are numerically equal and print differently, because the type
records how many significant digits the input had. A measurement written as six
point three zero zero is a claim about precision, and this is the only type in
the course that keeps that claim. Nothing else in Postgres does: a numeric
would print the trailing zeros only because of its declared scale, and a float
would lose them.

Three functions read a seg.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select seg_lower('1.5..2.0'::seg) as lower, seg_upper('1.5..2.0'::seg) as upper, seg_center('1.5..2.0'::seg) as centre"
1.5|2|1.75
```

The lower end, the upper end, and the centre. Note that the upper end printed
as two rather than two point zero, because those functions return floats and a
float has no opinion about significant digits.

The operators are the interval operators.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select '1.5..2.0'::seg @> '1.7'::seg as contains, '1.5..2.0'::seg && '1.8..3.0'::seg as overlaps, '1.5..2.0'::seg << '3.0..4.0'::seg as strictly_left"
t|t|t
```

Contains a point, overlaps another range, and lies entirely to the left of
another range. Three hundred rows and a GiST index make the question
interesting.

```console runnable
$ psql -w -X -q -d learner -c "create table dt_meas (id int primary key, s seg not null)" -c "insert into dt_meas select i, (((i % 50) || '.0 .. ' || ((i % 50) + 2) || '.0'))::seg from generate_series(1, 300) i" -c "create index dt_meas_s on dt_meas using gist (s)"
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select id, s from dt_meas order by id limit 3"
1|1.0 .. 3.0
2|2.0 .. 4.0
3|3.0 .. 5.0
```

The ranges are two units wide and they repeat every fifty rows, so plenty of
them overlap any given range.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from dt_meas where s && '10.0 .. 12.0'::seg"
30
```

Thirty of three hundred, and the plan for that count is the reading the lesson
has been building towards.

```console runnable
$ psql -w -X -d learner -c "explain (costs off) select count(*) from dt_meas where s && '10.0 .. 12.0'::seg" | head -6
                 QUERY PLAN                 
--------------------------------------------
 Aggregate
   ->  Seq Scan on dt_meas
         Filter: (s && '10.0 .. 12.0'::seg)
(3 rows)
```

A sequential scan, on a table of three hundred rows, with the index sitting
right there. Nothing is wrong: three hundred rows is five pages and reading
five pages is cheaper than reading an index and then reading the pages anyway.
Force the planner's hand and the index is used.

```console runnable
$ psql -w -X -d learner -c "set enable_seqscan = off" -c "explain (costs off) select count(*) from dt_meas where s && '10.0 .. 12.0'::seg" | head -7
SET
                      QUERY PLAN                      
------------------------------------------------------
 Aggregate
   ->  Bitmap Heap Scan on dt_meas
         Recheck Cond: (s && '10.0 .. 12.0'::seg)
         ->  Bitmap Index Scan on dt_meas_s
```

A bitmap index scan feeding a bitmap heap scan with a recheck, which is the
standard shape for a GiST index on a lossy signature: the index gives candidate
rows and the recheck applies the real operator to each one. That recheck line is
the cost of the signature, and on a table big enough for the index to win it is
a cost worth paying.

## Numbers that check themselves

isn is the module whose catalogue bill was ten times the size of the others.
Here is where it went.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select t.typname, t.typlen from pg_depend d join pg_extension e on e.oid = d.refobjid join pg_type t on t.oid = d.objid where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e' and d.classid = 'pg_type'::regclass and e.extname = 'isn' and t.typtype = 'b' and t.typlen > 0 order by 1"
ean13|8
isbn|8
isbn13|8
ismn|8
ismn13|8
issn|8
issn13|8
upc|8
```

Eight types, each eight bytes, and the names are the standards: a ten digit
book number and its thirteen digit successor, a serial number for journals and
its thirteen digit form, a music number and its thirteen digit form, a European
article number, and a universal product code. Eight more types are the arrays.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_type t join pg_depend d on d.objid = t.oid join pg_extension e on e.oid = d.refobjid where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e' and d.classid = 'pg_type'::regclass and e.extname = 'isn' and t.typname like '\_%'"
8
```

Sixteen type rows for eight types, which is the arrangement every type in
Postgres has.

The first reading is the one that surprises everybody.

```console runnable
$ psql -w -X -d learner -tAc "select '978-0-393-04002-9'::isbn"
0-393-04002-X
```

A thirteen digit book number cast to the ten digit type came back as a ten
digit book number, with the right check digit, which is an X. The types are not
containers for strings: each one knows the structure of the standard it is
named after, and converting between them is arithmetic rather than
reformatting.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select '978-0-393-04002-9'::isbn13 as thirteen, '0-393-04002-X'::isbn as ten, '9780393040029'::ean13 as bare_digits"
978-0-393-04002-9|0-393-04002-X|978-0-393-04002-9
```

Three spellings of the same book. The bare digit form is accepted and printed
with the hyphens the standard puts in, which the input did not have, because
where the hyphens go is a property of the number rather than of the text.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select '1436-4522'::issn as issn, '1436-4522'::issn13 as issn_as_thirteen, '036000291452'::upc as upc"
1436-4522|977-1436-452-00-8|036000291452
```

The serial number is more striking: cast to its thirteen digit form it gains a
prefix, a new check digit and a different grouping, because a thirteen digit
serial number is a European article number with a reserved prefix. A product
code is left as it is.

A wrong check digit is an error rather than a stored value.

```console runnable
$ psql -w -X -d learner -tAc "select '978-0-393-04002-0'::isbn" 2>&1 | head -3
ERROR:  invalid check digit for ISBN number: "978-0-393-04002-0", should be 9
LINE 1: select '978-0-393-04002-0'::isbn
               ^
```

The message names the number and the digit it should have ended with. That is
the whole argument for the module in one line: the check digit is not
decoration, it is a checksum over the other digits, and a type that knows the
standard can tell you the number is wrong before it reaches a table.

Two functions deal with numbers that are wrong anyway.

```console runnable
$ psql -w -X -d learner -tAc "select make_valid('978-0-393-04002-0!'::isbn13)"
978-0-393-04002-9
```

make_valid takes a number with the invalid marker on it and returns the
corrected one. The marker is an exclamation mark at the end, and it exists
because of a setting.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select isn_weak() as weak_now, is_valid('978-0-393-04002-9'::isbn13) as nine_is_valid"
f|t
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select isn_weak(true) as turned_on" -c "select '978-0-393-04002-0!'::isbn13 as stored, is_valid('978-0-393-04002-0!'::isbn13) as valid" -c "select isn_weak(false) as turned_off"
t
978-0-393-04002-9!|f
f
```

With the weak setting turned on, a number with a wrong check digit is accepted
and stored with the marker, is_valid reports false for it, and the setting goes
back off. That is the module's answer to a loading problem: a bulk load of
somebody else's data where a few numbers are wrong should not fail, and the rows
that are wrong should be findable afterwards. The setting is per session, which
is what makes it safe to turn on for the length of a load.

The casts between the eight types are the rest of the bill.

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_cast c join pg_type st on st.oid = c.castsource join pg_type dt on dt.oid = c.casttarget where st.typname in ('isbn','isbn13','ean13','issn','issn13','upc','ismn','ismn13') and dt.typname in ('isbn','isbn13','ean13','issn','issn13','upc','ismn','ismn13')"
20
```

Twenty casts among eight types, which is why the function count was what it
was.

A column of one of these types does the checking at insert time.

```console runnable
$ psql -w -X -q -d learner -c "create table dt_book (id int primary key, ref isbn13 not null)" -c "insert into dt_book values (1, '978-0-393-04002-9')"
```

```console runnable
$ psql -w -X -d learner -tAc "insert into dt_book values (2, '978-0-393-04002-0')" 2>&1 | head -2
ERROR:  invalid check digit for ISBN number: "978-0-393-04002-0", should be 9
LINE 1: insert into dt_book values (2, '978-0-393-04002-0')
```

The same message, from an insert rather than a select, with no table level
constraint anywhere. And the row that was accepted converts on the way out.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select id, ref, ref::isbn as ten_digit from dt_book order by id"
1|978-0-393-04002-9|0-393-04002-X
```

## The one that needs another

earthdistance was the module in the first listing that was not trusted and
named a requirement. Install it now, with cube already in place.

```console runnable
$ psql -w -X -q -d learner -c "create extension earthdistance"
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select extname, extversion from pg_extension order by 1"
cube|1.5
earthdistance|1.2
isn|1.3
ltree|1.3
plpgsql|1.0
seg|1.4
```

Six extensions, four of them from this lesson plus the one the template
supplied and the one just installed. The module gives two ways to measure a
distance. The first works on the built in point type and answers in miles.

```console runnable
$ psql -w -X -d learner -tAc "select round(('(-0.12,51.5)'::point <@> '(2.35,48.85)'::point)::numeric, 1) as miles"
213.2
```

Two hundred and thirteen miles between the points given as longitude and
latitude, in that order, which is the order the point type uses and the
opposite of the order everybody says them in. The second works on the cube
type and answers in metres.

```console runnable
$ psql -w -X -d learner -tAc "select round(earth_distance(ll_to_earth(51.5, -0.12), ll_to_earth(48.85, 2.35))::numeric, 0) as metres"
343514
```

Three hundred and forty three kilometres, which is the same distance. The cube
form exists because of what it is underneath.

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select cube_dim(ll_to_earth(51.5, -0.12)) as dimensions, round(earth()::numeric, 0) as earth_radius_in_metres"
3|6378168
```

A location is a three dimensional cube, which is to say a point on a sphere in
Cartesian coordinates, and the radius the module uses is the earth's equatorial
radius in metres. That is the whole trick: once a latitude and longitude pair
is a point in three dimensions, a GiST index on a cube column can answer which
rows are within a given distance, and the module's remaining functions build
the box to search.

The dependency is visible from the other end.

```console runnable
$ psql -w -X -d learner -tAc "drop extension cube" 2>&1 | head -4
ERROR:  cannot drop extension cube because other objects depend on it
DETAIL:  column c of table dt_point depends on type cube
extension earthdistance depends on extension cube
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

Two detail lines for two different kinds of dependency: a column of a table
uses the type, and an extension uses the extension. The hint offers a cascade
that would take all of it. The module on [[extensions]] made the general point
that a dump carries the create extension line and not the definitions; this is
the reason that matters, because a database that uses earthdistance needs two
modules present on any machine it is restored onto.

## The same four questions in MySQL

There is nothing to install here and no module to look for. The question is
what the server already has, and the answer is a different shape for each of
the four problems.

A hierarchy is a text column with dots in it and an ordinary index.

```console runnable
$ mysql learner -e "drop table if exists dt_m_node; create table dt_m_node (id int primary key, path varchar(255) not null, title varchar(50) not null, index (path)); insert into dt_m_node values (1,'Top','everything'),(2,'Top.Science','science'),(3,'Top.Science.Astronomy','astronomy'),(4,'Top.Science.Astronomy.Astrophysics','astrophysics'),(5,'Top.Science.Physics','physics'),(6,'Top.Hobbies','hobbies')"
```

```console runnable
$ mysql learner -e "select id, path from dt_m_node where path = 'Top.Science' or path like 'Top.Science.%' order by path"
id	path
2	Top.Science
3	Top.Science.Astronomy
4	Top.Science.Astronomy.Astrophysics
5	Top.Science.Physics
```

Four rows for the subtree, which took an equality test for the node itself and
a like pattern for everything below it, because there is no containment
operator. The depth has to be counted by hand.

```console runnable
$ mysql learner -e "select id, path, (length(path) - length(replace(path, '.', '')) + 1) as depth from dt_m_node order by path"
id	path	depth
1	Top	1
6	Top.Hobbies	2
2	Top.Science	2
3	Top.Science.Astronomy	3
4	Top.Science.Astronomy.Astrophysics	4
5	Top.Science.Physics	3
```

Counting the dots by subtracting the length of the string without them from the
length of the string is the standard trick, and it is exactly what nlevel does
for nothing. The plan is better than you might expect.

```console runnable
$ mysql learner -e "explain select id from dt_m_node where path like 'Top.Science.%'" | cut -f2,5,6,7,10,12
select_type	type	possible_keys	key	rows	Extra
SIMPLE	range	path	path	3	Using where; Using index
```

A range scan on the index, covering, because a like pattern with a fixed prefix
is a range over a B-tree and the optimizer knows it. That is the honest
comparison: for prefix queries the text column is as good as the path type, and
what the path type adds is the subtree test without a pattern, the depth
functions, the ancestor arithmetic, and a pattern language with wildcards in
the middle.

A point is a geometry, with a spatial index rather than a GiST one.

```console runnable
$ mysql learner -e "drop table if exists dt_m_point; create table dt_m_point (id int primary key, p point not null srid 0, spatial index (p)); insert into dt_m_point values (1, st_geomfromtext('POINT(1 1)', 0)), (2, st_geomfromtext('POINT(5 5)', 0)), (3, st_geomfromtext('POINT(2 0)', 0))"
```

```console runnable
$ mysql learner -e "select id, st_astext(p) as point, round(st_distance(p, st_geomfromtext('POINT(0 0)', 0)), 3) as d from dt_m_point order by d"
id	point	d
1	POINT(1 1)	1.414
3	POINT(2 0)	2
2	POINT(5 5)	7.071
```

Three points and their distances from the origin, which is the cube distance
operator under a different name. Note the column type: a point here is a
geometry with a spatial reference identifier, and zero means a flat plane
rather than a position on the earth. The containment question is a geometry
function too.

```console runnable
$ mysql learner -e "select count(*) as n from dt_m_point where st_within(p, st_geomfromtext('POLYGON((0 0, 3 0, 3 3, 0 3, 0 0))', 0))"
n
1
```

```console runnable
$ mysql learner -e "explain select id from dt_m_point where st_within(p, st_geomfromtext('POLYGON((0 0, 3 0, 3 3, 0 3, 0 0))', 0))" | cut -f2,5,6,7,10
select_type	type	possible_keys	key	rows
SIMPLE	range	p	p	3
```

A range access using the spatial index, which is an R-tree. The index listing
says so.

```console runnable
$ mysql learner -e "select index_name, index_type, count(*) as columns_in_it from information_schema.statistics where table_schema = 'learner' and table_name = 'dt_m_point' group by 1, 2 order by 1"
INDEX_NAME	INDEX_TYPE	columns_in_it
p	SPATIAL	1
PRIMARY	BTREE	1
```

Two indexes on the table and the types are different words for the same two
ideas: a B-tree for the key and a spatial index for the geometry. What MySQL
does not have is an n dimensional type: geometry here is two dimensional, so
the three dimensional problem cube solves has no equivalent at all, and neither
does a range with error bars, which would be a pair of columns and a pair of
check constraints.

The product number is a check constraint.

```console runnable
$ mysql learner -e "drop table if exists dt_m_isbn; create table dt_m_isbn (id int primary key, ref char(17) not null, check (ref regexp '^[0-9]{3}-[0-9]-[0-9]{3}-[0-9]{5}-[0-9]$')); insert into dt_m_isbn values (1, '978-0-393-04002-9'), (2, '978-0-393-04002-0')"
```

Both rows were accepted, and that is the finding. The constraint checks the
shape of the string and nothing else, so the number whose check digit is wrong
went in beside the one that is right. A string that is not the right shape is
refused.

```console runnable
$ mysql learner -e "insert into dt_m_isbn values (3, 'not-an-isbn')" 2>&1 | head -2
ERROR 3819 (HY000) at line 1: Check constraint 'dt_m_isbn_chk_1' is violated.
```

```console runnable
$ mysql learner -e "select count(*) as accepted from dt_m_isbn"
accepted
2
```

Two rows where Postgres would have stored one. To get the rest you would write
the check digit arithmetic as a generated column and a constraint over it,
which is perfectly possible and is a dozen lines of expression that somebody
has to maintain. That is the trade the whole lesson is about: the module is not
doing something impossible, it is doing something tedious, once, in C, for
everybody.

## SQLite

SQLite has no types in the sense this lesson has been using, and no extensions
installed into a file. What it has is a module compiled into the library, and
for one of these four problems that is enough.

```console runnable
$ sqlite3 /home/learner/disc/dt1/dt.db "select count(*) from pragma_module_list() where name like 'rtree%'"
2
```

Two modules whose names begin with the same four letters, which are the R-tree
module and its integer variant. An R-tree is the structure MySQL's spatial
index uses and the structure GiST generalises, and here it is a virtual table
rather than an index.

```console runnable
$ sqlite3 /home/learner/disc/dt1/dt.db "create virtual table dt_s_seg using rtree(id, lo, hi)" "insert into dt_s_seg select value, (value % 50) * 1.0, (value % 50) + 2.0 from generate_series(1, 300)" "select count(*) from dt_s_seg where lo <= 12.0 and hi >= 10.0"
30
```

A virtual table with a key and a low and high value is the seg problem with the
type removed: the range is two ordinary columns and the module makes the range
query fast. Three hundred rows, and the same thirty overlap the same range.

```console runnable
$ sqlite3 /home/learner/disc/dt1/dt.db "explain query plan select count(*) from dt_s_seg where lo <= 12.0 and hi >= 10.0"
QUERY PLAN
`--SCAN dt_s_seg VIRTUAL TABLE INDEX 2:B0D1
```

The plan says the virtual table was scanned with an index, and the string after
it is the module's own description of which constraints it used. That is as
much as the planner knows about a virtual table: the module decides what to do
with the constraints it is handed and reports back a number.

The storage is four tables rather than one.

```console runnable
$ sqlite3 /home/learner/disc/dt1/dt.db "select type, name from sqlite_master where name like 'dt_s_seg%' order by name"
table|dt_s_seg
table|dt_s_seg_node
table|dt_s_seg_parent
table|dt_s_seg_rowid
```

The virtual table itself plus three shadow tables, which hold the nodes of the
tree, the parent links and the row identifiers. Dropping the virtual table
drops all four.

For the hierarchy there is no module and no need for one.

```console runnable
$ sqlite3 /home/learner/disc/dt1/dt.db "create table dt_s_node (id integer primary key, path text not null, title text not null)" "insert into dt_s_node values (1,'Top','everything'),(2,'Top.Science','science'),(3,'Top.Science.Astronomy','astronomy'),(4,'Top.Hobbies','hobbies')" "create index dt_s_node_path on dt_s_node (path)" "select id, path from dt_s_node where path glob 'Top.Science*' order by path"
2|Top.Science
3|Top.Science.Astronomy
```

Two rows from a glob pattern, which is the same prefix query MySQL answered
with a like. The plan is the good news.

```console runnable
$ sqlite3 /home/learner/disc/dt1/dt.db "explain query plan select id from dt_s_node where path glob 'Top.Science*'"
QUERY PLAN
`--SEARCH dt_s_node USING COVERING INDEX dt_s_node_path (path>? AND path<?)
```

A covering index with a range on it, which is the optimizer turning a glob with
a fixed prefix into two comparisons. That only works because the column has the
default binary collation: a case insensitive collation would have left it a
scan.

The reason there is no type to install is the reason there is nothing to check
at insert time either.

```console runnable
$ sqlite3 /home/learner/disc/dt1/dt.db "select typeof(path), typeof(1.5) from dt_s_node limit 1"
text|real
```

The column is text because what was put in it was text, and nothing about the
column declaration was consulted. In a system where the value carries the type,
a type that validates its input has nowhere to stand: the validation has to be
a check constraint or a trigger, and the product number problem goes the same
way MySQL's did.

## Clearing up

Four tables, five extensions, three MySQL tables and one file.

```console runnable
$ psql -w -X -q -d learner -c "drop extension earthdistance" -c "drop table dt_book" -c "drop table dt_meas" -c "drop table dt_point" -c "drop table dt_node" -c "drop extension isn" -c "drop extension seg" -c "drop extension cube" -c "drop extension ltree"
```

```console runnable
$ mysql learner -e "drop table dt_m_node; drop table dt_m_point; drop table dt_m_isbn"
```

```console runnable
$ rm -f /home/learner/disc/dt1/dt.db
```

```console runnable
$ psql -w -X -d learner -tA -F '|' -c "select (select count(*) from pg_extension) as extensions, (select count(*) from pg_class where relnamespace = 'public'::regnamespace and relname like 'dt%') as relations"
1|0
```

```console runnable
$ mysql learner -e "select count(*) as tables_left from information_schema.tables where table_schema = 'learner' and table_name like 'dt%'"
tables_left
0
```

```console runnable
$ ls /home/learner/disc/dt1/dt.db 2>&1
ls: cannot access '/home/learner/disc/dt1/dt.db': No such file or directory
```

One extension left, which is the one the database started with, and nothing of
this lesson's in any of the three engines.

## What to remember

Four modules solve four problems, and the catalogue bill for each one tells you
how much of it is combinations rather than ideas: seg is twenty seven functions
for one type, isn is two hundred and forty five for eight types that all
convert into each other.

A path type gives you an ordering that nests subtrees, a containment test in
both directions, depth and prefix arithmetic, and a pattern language. A text
column with dots in it gives you the ordering and the prefix range and nothing
else.

An ltree column can carry three kinds of index, and the GiST one is the only
one that answers the subtree test. With only a B-tree present the planner says
so by marking the sequential scan it was told not to use as disabled.

lquery modifiers go on the end of a label: a star is a prefix, a percent sign
matches on underscore separated words, and an at sign makes the comparison case
insensitive. An exclamation mark in front of a label negates it, which means
the statement has to be written so the shell does not see it.

cube is a point or a box in up to a hundred dimensions, which is small enough
to rule out anything resembling an embedding vector, and the reason to use it is
the nearest neighbour plan: an index scan with an order by in it and no sort
above it.

seg records how many significant digits its input had, which no other type in
the course does, and prints them back. Its functions return floats and lose
that information.

A GiST index on a lossy signature always shows a recheck above the index scan,
and on a small table the planner will prefer a sequential scan anyway, which is
not a fault in the index.

The isn types do arithmetic rather than reformatting: a thirteen digit book
number cast to the ten digit type recomputes the check digit, and a serial
number cast to its thirteen digit form gains a prefix and a new one. A wrong
check digit is an error at insert time with no table constraint in sight.

The weak setting is per session and exists for bulk loads: a wrong number is
stored with a marker, is_valid finds it later, and make_valid corrects it.

MySQL answers the prefix query as well as a path type does, has a spatial index
for two dimensional geometry and no n dimensional type at all, and a check
constraint that validates the shape of a product number and not its check
digit. SQLite has an R-tree module that solves the interval problem without a
type, turns a glob with a fixed prefix into an index range, and has nowhere to
put input validation because the value carries the type.
```quiz
id: dt-q1
question: One supplied type module installs twenty seven functions and another installs two hundred and forty five. What does the larger number measure?
options:
  - text: Combinations rather than ideas, because the larger module defines eight types that all compare against and convert into each other
    correct: true
    explain: The small module defines one type, so it needs one set of comparison functions, one set of operators and one operator class per access method. The large one defines eight types, each of which has to compare against the others and cast to them, so the function and operator and cast counts are products rather than sums. Nothing about the problem it solves is eight times harder.
  - text: That the larger module is eight times more useful
    why: The counts say nothing about usefulness. The larger module solves one narrow problem, validating product numbering standards, and the smaller one solves a different narrow problem. Both are on the shelf because somebody needed them, not because of how many functions they took.
  - text: That the larger module is eight times slower to install
    why: An install runs a script of declarations, and the script for the larger module is longer, but the cost of running either is a fraction of a second. The counts are catalogue rows, not work at run time.
  - text: That the larger module needs a superuser and the smaller one does not
    why: Both are marked trusted in the version listing, which means an ordinary role with create privilege on the schema may install either. The flag has nothing to do with size.
```
```quiz
id: dt-q2
question: A path column holds a dotted list of labels. What does ordering by that column give you that ordering by the same values in a text column would not?
options:
  - text: Nothing, because the nesting order is exactly what an ordinary comparison label by label gives, and that is the one thing a text column with dots in it also does
    correct: true
    explain: Ordering by a path puts every child after its parent and keeps subtrees together, and that comes from comparing label by label, which is what a B-tree operator class on text does too. The things the type adds live elsewhere, in the containment test in both directions, the depth and ancestor functions, and the pattern language. It is worth knowing which half of the type you are using, because the ordering half is free without it.
  - text: An ordering that is independent of the collation
    why: The labels are compared with the database collation like any other text, so a path ordering is as collation dependent as a text ordering. The type does not define its own comparison rules for the characters inside a label.
  - text: An ordering that puts the deepest paths first
    why: Depth plays no part in the comparison. A path one level deep sorts before its own children and after any sibling subtree whose first label compares lower.
  - text: An ordering a text column cannot produce at all
    why: A text column holding the same strings sorts them the same way, because the separator sorts lower than the letters and digits a label may contain. That is why the plain column is a real alternative for this half of the job.
```
```quiz
id: dt-q3
question: With a GiST index and a B-tree index both on a path column, the GiST index is dropped and a query asking for descendants of a path is run with sequential scans switched off. The plan shows a sequential scan with a line saying disabled. What has it told you?
options:
  - text: That the B-tree had nothing to offer for a containment test, so the planner used the plan it was told not to use
    correct: true
    explain: Switching sequential scans off raises their cost rather than forbidding them, and when no other path exists the planner takes the expensive one and marks it disabled in the plan. The containment operator is in the GiST class and not in the B-tree class, so with only a B-tree present the test can only be a filter applied to every row. The same query with the GiST index in place puts the operator in an index condition.
  - text: That the index was corrupt and needs rebuilding
    why: Nothing about the index is wrong. The operator the query used is simply not one the B-tree class contains, so the planner has no way to use the index for it.
  - text: That the setting had no effect
    why: It had exactly the documented effect, which is that the sequential scan became expensive, and the plan records that it was chosen in spite of being disabled. That line is the planner telling you it had no alternative.
  - text: That the table was too small for an index to be worth it
    why: Size is a separate question and would show as a sequential scan with no disabled line. Here the plan is marked disabled, which means no index path existed at any cost.
```
```quiz
id: dt-q4
question: Three lquery patterns end a label with a star, a percent sign and an at sign. What are those three modifiers?
options:
  - text: A prefix match, a match on underscore separated words inside the label, and a case insensitive comparison
    correct: true
    explain: A star after a label matches every label beginning with those characters, which found astrophysics as well as astronomy. A percent sign matches words inside a label where the words are separated by underscores, which found the label built from two words from its first word. An at sign makes the comparison case insensitive, so a pattern written in lower case matched a label that is capitalised. They go on the end of a label, which is different from a bare star standing in place of a whole label.
  - text: Any number of labels, any single character, and the end of the path
    why: Any number of labels is a bare star in place of a label, not a modifier on one. There is no single character wildcard in the language, and no end anchor, because a pattern that names fewer labels than the path simply does not match unless a star covers the rest.
  - text: Three spellings of the same thing, kept for compatibility
    why: The three gave three different answers on the same eleven rows, which is the point of running all three. They are different tests.
  - text: A prefix match, a suffix match, and a regular expression
    why: There is no suffix match and no regular expression in lquery. The percent sign matches on word boundaries inside the label and the at sign changes the case sensitivity of the comparison.
```
```quiz
id: dt-q5
question: A plan for a query asking the five nearest rows to a point shows an index scan with an order by in it and no sort node above it. Why can a B-tree index never produce that plan?
options:
  - text: Because the ordering asked for is by distance from a value the index does not store, and only an access method that can order its entries by a distance function can walk the index in that order
    correct: true
    explain: A B-tree is ordered by the values in it, so it can answer a query ordered by that column, and nothing else. The distance from an arbitrary query point is a different ordering for every query, and GiST supports it by keeping a priority queue of index entries ordered by the distance from the query to each entry's bounding box. The limit then stops the scan after five rows without visiting the rest of the table, which is why there is no sort above the scan.
  - text: Because a B-tree cannot index the type at all
    why: The type has a default B-tree operator class, so a B-tree index on the column is perfectly legal and answers equality and ordering by the column itself. What it cannot do is order by a distance from a query value.
  - text: Because the plan would need a sort, and sorts are not allowed under a limit
    why: A sort under a limit is an ordinary plan shape and the planner uses it constantly. The point here is that this plan has no sort at all, because the index produced the rows in the order asked for.
  - text: Because the query selected only one column
    why: The columns selected decide whether a scan can be index only, not whether the ordering can come from the index. The order by in the index scan line is the nearest neighbour feature.
```
```quiz
id: dt-q6
question: Three seg values are entered as six point three, six point three zero and six point three zero zero, and all three print back differently. What is the type recording?
options:
  - text: How many significant digits the input had, which is a claim about the precision of a measurement
    correct: true
    explain: The three values are numerically equal and the type prints each one with the digits it was given, because for a measurement the number of digits written is information, since six point three zero zero claims a precision that six point three does not. No other type in the course keeps that. The functions that read the ends of a seg return floats, so the moment you call one the information is gone.
  - text: The declared scale of the column, as numeric would
    why: Nothing was declared. The three values were literals cast to the type in one select, with no column and no scale anywhere, and the digits came from the literals themselves.
  - text: Nothing; the difference in the output is an artefact of the display settings
    why: The output came from the type's own output function, which formats each value with the digit count stored in it. No display setting was changed between the three.
  - text: The width needed to print the value without rounding
    why: That width is the same for all three, because all three are the same number. What differs is the number of digits each input asserted, which the type stores alongside the ends of the range.
```
```quiz
id: dt-q7
question: A thirteen digit book number is cast to the ten digit book type and the result ends in an X. What has happened?
options:
  - text: The ten digit standard has a different check digit computed over different digits, and the type recomputed it, where X stands for the value ten
    correct: true
    explain: The two standards are related but not the same, since the thirteen digit form has a three digit prefix and a check digit computed one way, and the ten digit form drops the prefix and computes its check digit another way, with the value ten written as the letter X because a single digit cannot hold it. The cast is arithmetic over the significant digits rather than a reformatting of the string, which is the whole reason these are types and not text columns with constraints.
  - text: The cast failed and returned a placeholder
    why: A failed cast is an error, and this one returned a value. The X is a legal check digit in the ten digit standard, which is the only standard of the eight that can produce one.
  - text: The X marks the number as invalid
    why: The invalid marker in this module is an exclamation mark at the end, and it only appears when the weak setting let an invalid number through. The X here is a check digit with the value ten.
  - text: The type stored the string as given and the display dropped the prefix
    why: Both the prefix and the check digit changed, which no display rule would do. Reading the same row back as the thirteen digit type gives the thirteen digit form again, because the value is a number and the types are two readings of it.
```
```quiz
id: dt-q8
question: The weak setting is turned on, a number with a wrong check digit is accepted and stored with a marker, and the setting is turned off again. What is that arrangement for?
options:
  - text: Loading somebody else's data, where a few numbers are wrong and the load should not fail but the bad rows must be findable afterwards
    correct: true
    explain: With the setting off, a wrong check digit is an error, which is what you want from an application inserting one row at a time. A bulk load of a supplier's catalogue is a different problem, since failing the whole load because four numbers in ten thousand are wrong leaves you with nothing, and quietly accepting them leaves you unable to tell which. The setting is per session, so it is turned on for the length of the load, and the validity function finds the marked rows afterwards.
  - text: Turning off validation permanently for a database that cannot be trusted
    why: The setting is a session variable. A new session gets the default, which is off, so nothing about it is permanent and nothing about it is per database.
  - text: Making the type faster by skipping the check digit arithmetic
    why: The arithmetic still runs, which is how the number was recognised as invalid and marked. The setting changes what happens when the check fails, not whether it happens.
  - text: Allowing numbers from standards the module does not know
    why: The input still has to be the right shape for the type it is cast to. What the setting changes is the response to a wrong check digit in a number that is otherwise well formed.
```
```quiz
id: dt-q9
question: In MySQL, a check constraint on a product number column accepts both a correct number and one whose check digit is wrong. What does that tell you about what the supplied type module is doing?
options:
  - text: That it is doing something tedious rather than something impossible, since the check digit arithmetic can be written as an expression and somebody then has to maintain it
    correct: true
    explain: The constraint tested the shape of the string with a pattern, and a pattern cannot compute a weighted sum over the digits and compare it to the last one. That arithmetic is writable as a generated column with a check over it, in any engine, in a dozen lines. The module is not adding a capability the engine lacks; it is adding one careful implementation, in C, that every database on the machine can use and nobody has to review again.
  - text: That MySQL cannot validate product numbers
    why: It can, with a generated column computing the check digit and a constraint comparing it. The example simply used a pattern, which is what most schemas do, and a pattern is the wrong tool for a checksum.
  - text: That the check constraint was not enforced
    why: It was enforced, since the third insert, with a string of the wrong shape, was refused with a constraint violation. It enforced exactly what it tested.
  - text: That the module validates at read time rather than at write time
    why: The refusal in Postgres came from the insert, before any row existed, and the message named the number and the digit it should have ended with. Validation is in the type's input function, which runs on the way in.
```

```task
id: p-dt-ltree
title: "Four modules and a tree in one column"
folder: /home/learner/lab/types-1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/types-1
  cd /home/learner/lab/types-1
  rm -f modules.txt tree.txt patterns.txt indexes.txt
  psql -w -X -q -d learner -c "drop table if exists dt1_node" -c "drop extension if exists isn" -c "drop extension if exists seg" -c "drop extension if exists cube" > /dev/null 2>&1
  psql -w -X -q -d learner -c "create extension if not exists ltree" > /dev/null 2>&1
  psql -w -X -q -d learner -c "create table dt1_node (id int primary key, path ltree not null, title text not null)" -c "insert into dt1_node values (1,'Top','everything'),(2,'Top.Science','science'),(3,'Top.Science.Astronomy','astronomy'),(4,'Top.Science.Astronomy.Astrophysics','astrophysics'),(5,'Top.Science.Astronomy.Cosmology','cosmology'),(6,'Top.Science.Physics','physics'),(7,'Top.Hobbies','hobbies'),(8,'Top.Hobbies.Amateurs_Astronomy','amateur astronomy'),(9,'Top.Collections','collections'),(10,'Top.Collections.Pictures','pictures'),(11,'Top.Collections.Pictures.Astronomy','astronomy pictures')" > /dev/null 2>&1
goal: |
  Read what the four supplied type modules are and what they install, then query a hierarchy held in one column, writing four files in /home/learner/lab/types-1. The table dt1_node of eleven rows with an ltree column is already there and ltree is already installed. Clear out anything left from an earlier run first, and leave nothing behind at the end.

  1. `modules.txt` -- the five modules with their default version and comment, then each one with its trusted flag and its requirements, then the catalogue bill of the four type modules per catalogue, then the five type names with their length and category, then every operator class for the three indexable types with its access method and whether it is the default.
  2. `tree.txt` -- the whole table with each depth, ordered by the path, then everything at or below one path, then the same count from the other side of the operator, then one path taken apart four ways, then four ways of building or converting a path, then the longest common ancestor of a subtree, then the error a label with a space in it gives.
  3. `patterns.txt` -- twelve readings of the same eleven rows: one label in the middle, a label anywhere with anything below it, one or two levels down, exactly two levels down, the error braces with no star give, either of two labels, a prefix, a word inside a label, a comparison without regard to case, everything not under one label, a count matching either of two patterns, and the rows a label expression with a negation in it finds.
  4. `indexes.txt` -- the number of indexes on the table once you have added both classes, then the plan for the subtree test and for a pattern with both present, then after dropping the GiST one the plan for equality and the plan for the subtree test, then the two counts that prove nothing is left.
hints:
  - 'The requires column is an array, so turn it into a string and give the null case an empty one'
  - 'The bill is one row per extension per catalogue: join pg_depend to pg_extension on the referenced object and group by the class identifier cast to its name'
  - 'A pattern with an exclamation mark in it must not reach the shell unquoted: write the whole statement in single quotes and the pattern in dollar quotes'
  - 'Switch sequential scans off before each plan so the planner has to show you what it would otherwise refuse'
solution: |
  cd /home/learner/lab/types-1
  rm -f modules.txt tree.txt patterns.txt indexes.txt
  echo "on the shelf:" > modules.txt
  psql -w -X -d learner -tA -F '|' -c "select name, default_version, comment from pg_available_extensions where name in ('ltree', 'cube', 'seg', 'isn', 'earthdistance') order by 1" >> modules.txt
  echo "trusted and required:" >> modules.txt
  psql -w -X -d learner -tA -F '|' -c "select v.name, v.trusted, coalesce(array_to_string(v.requires, ' '), '') as requires from pg_available_extension_versions v join pg_available_extensions a using (name) where v.name in ('ltree', 'cube', 'seg', 'isn', 'earthdistance') and v.version = a.default_version order by 1" >> modules.txt
  psql -w -X -q -d learner -c "create extension cube" -c "create extension seg" -c "create extension isn"
  echo "what the four modules installed:" >> modules.txt
  psql -w -X -d learner -tA -F '|' -c "select e.extname, d.classid::regclass::text as kind, count(*) from pg_depend d join pg_extension e on e.oid = d.refobjid where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e' and e.extname in ('ltree','cube','seg','isn') group by 1,2 order by 1,2" >> modules.txt
  echo "the five types:" >> modules.txt
  psql -w -X -d learner -tA -F '|' -c "select t.typname, t.typlen, t.typcategory from pg_type t where t.typname in ('ltree','lquery','ltxtquery','cube','seg') order by 1" >> modules.txt
  echo "the operator classes:" >> modules.txt
  psql -w -X -d learner -tA -F '|' -c "select a.amname, o.opcname, o.opcdefault from pg_opclass o join pg_am a on a.oid = o.opcmethod join pg_type t on t.oid = o.opcintype where t.typname in ('ltree','cube','seg') order by 1,2" >> modules.txt
  echo "the tree:" > tree.txt
  psql -w -X -d learner -tA -F '|' -c "select id, path, nlevel(path) from dt1_node order by path" >> tree.txt
  echo "below science:" >> tree.txt
  psql -w -X -d learner -tA -F '|' -c "select id, path from dt1_node where path <@ 'Top.Science' order by path" >> tree.txt
  echo "the same from the other side:" >> tree.txt
  psql -w -X -d learner -tAc "select count(*) from dt1_node where 'Top.Science' @> path" >> tree.txt
  echo "taking one path apart:" >> tree.txt
  psql -w -X -d learner -tA -F '|' -c "select nlevel('Top.Science.Astronomy'::ltree) as levels, subltree('Top.Science.Astronomy', 0, 2) as first_two, subpath('Top.Science.Astronomy', 1) as after_the_first, index('Top.Science.Astronomy'::ltree, 'Science') as where_science_is" >> tree.txt
  echo "building paths:" >> tree.txt
  psql -w -X -d learner -tA -F '|' -c "select 'Top.Science'::ltree || 'Chemistry'::ltree as joined, lca('Top.Science.Astronomy'::ltree, 'Top.Science.Physics'::ltree) as common, ltree2text('Top.Science'::ltree) as as_text, text2ltree('a.b')::text as from_text" >> tree.txt
  echo "the common ancestor of a subtree:" >> tree.txt
  psql -w -X -d learner -tAc "select lca(array_agg(path)) from dt1_node where path <@ 'Top.Science.Astronomy'" >> tree.txt
  echo "a label with a space in it:" >> tree.txt
  psql -w -X -d learner -tAc "select 'Top.Bad Label'::ltree" >> tree.txt 2>&1
  echo "one label in the middle:" > patterns.txt
  psql -w -X -d learner -tA -F '|' -c "select id, path from dt1_node where path ~ 'Top.*.Astronomy' order by path" >> patterns.txt
  echo "a label anywhere with anything below it:" >> patterns.txt
  psql -w -X -d learner -tA -F '|' -c "select id, path from dt1_node where path ~ '*.Astronomy.*' order by path" >> patterns.txt
  echo "one or two levels down:" >> patterns.txt
  psql -w -X -d learner -tA -F '|' -c "select id, path from dt1_node where path ~ 'Top.*{1,2}' order by path" >> patterns.txt
  echo "exactly two levels down:" >> patterns.txt
  psql -w -X -d learner -tA -F '|' -c "select id, path from dt1_node where path ~ 'Top.*{2}' order by path" >> patterns.txt
  echo "braces with no star:" >> patterns.txt
  psql -w -X -d learner -tAc "select count(*) from dt1_node where path ~ 'Top.{2}'" >> patterns.txt 2>&1
  echo "either of two labels:" >> patterns.txt
  psql -w -X -d learner -tA -F '|' -c "select id, path from dt1_node where path ~ 'Top.Science|Hobbies.*' order by path" >> patterns.txt
  echo "a prefix:" >> patterns.txt
  psql -w -X -d learner -tA -F '|' -c "select id, path from dt1_node where path ~ '*.Astro*' order by path" >> patterns.txt
  echo "a word inside a label:" >> patterns.txt
  psql -w -X -d learner -tA -F '|' -c "select id, path from dt1_node where path ~ '*.Amateurs%' order by path" >> patterns.txt
  echo "without regard to case:" >> patterns.txt
  psql -w -X -d learner -tA -F '|' -c "select id, path from dt1_node where path ~ '*.astronomy@' order by path" >> patterns.txt
  echo "everything not under one label:" >> patterns.txt
  psql -w -X -d learner -tA -F '|' -c 'select id, path from dt1_node where path ~ $$Top.!Science.*$$ order by path' >> patterns.txt
  echo "either of two patterns:" >> patterns.txt
  psql -w -X -d learner -tAc "select count(*) from dt1_node where path ? array['Top.Science.*', 'Top.Hobbies.*']::lquery[]" >> patterns.txt
  echo "labels without position:" >> patterns.txt
  psql -w -X -d learner -tA -F '|' -c 'select id, path from dt1_node where path @ $$Astronomy & !Pictures$$ order by path' >> patterns.txt
  psql -w -X -q -d learner -c "create index dt1_node_gist on dt1_node using gist (path)" -c "create index dt1_node_btree on dt1_node (path)"
  echo "the indexes:" > indexes.txt
  psql -w -X -d learner -tAc "select count(*) from pg_indexes where tablename = 'dt1_node'" >> indexes.txt
  echo "the subtree test with both:" >> indexes.txt
  psql -w -X -d learner -c "set enable_seqscan = off" -c "explain (costs off) select id from dt1_node where path <@ 'Top.Science'" | head -6 >> indexes.txt
  echo "a pattern with both:" >> indexes.txt
  psql -w -X -d learner -c "set enable_seqscan = off" -c "explain (costs off) select id from dt1_node where path ~ 'Top.*.Astronomy'" | head -6 >> indexes.txt
  psql -w -X -q -d learner -c "drop index dt1_node_gist"
  echo "equality with only the btree:" >> indexes.txt
  psql -w -X -d learner -c "set enable_seqscan = off" -c "explain (costs off) select id from dt1_node where path = 'Top.Science'" | head -6 >> indexes.txt
  echo "the subtree test with only the btree:" >> indexes.txt
  psql -w -X -d learner -c "set enable_seqscan = off" -c "explain (costs off) select id from dt1_node where path <@ 'Top.Science'" | head -6 >> indexes.txt
  psql -w -X -q -d learner -c "drop table dt1_node" -c "drop extension isn" -c "drop extension seg" -c "drop extension cube" -c "drop extension ltree"
  echo "left behind:" >> indexes.txt
  psql -w -X -d learner -tA -F '|' -c "select (select count(*) from pg_extension) as extensions, (select count(*) from pg_class where relnamespace = 'public'::regnamespace and relname like 'dt1%') as relations" >> indexes.txt
checks:
  - name: "the four modules and what they installed"
    run: cd /home/learner/lab/types-1 && test -s modules.txt && cat modules.txt
    expect: |
      on the shelf:
      cube|1.5|data type for multidimensional cubes
      earthdistance|1.2|calculate great-circle distances on the surface of the Earth
      isn|1.3|data types for international product numbering standards
      ltree|1.3|data type for hierarchical tree-like structures
      seg|1.4|data type for representing line segments or floating-point intervals
      trusted and required:
      cube|t|
      earthdistance|f|cube
      isn|t|
      ltree|t|
      seg|t|
      what the four modules installed:
      cube|pg_opclass|2
      cube|pg_operator|14
      cube|pg_opfamily|2
      cube|pg_proc|40
      cube|pg_type|2
      isn|pg_cast|20
      isn|pg_opclass|16
      isn|pg_operator|168
      isn|pg_opfamily|2
      isn|pg_proc|245
      isn|pg_type|16
      ltree|pg_opclass|4
      ltree|pg_operator|49
      ltree|pg_opfamily|4
      ltree|pg_proc|80
      ltree|pg_type|8
      seg|pg_opclass|2
      seg|pg_operator|13
      seg|pg_opfamily|2
      seg|pg_proc|27
      seg|pg_type|2
      the five types:
      cube|-1|U
      lquery|-1|U
      ltree|-1|U
      ltxtquery|-1|U
      seg|12|U
      the operator classes:
      btree|cube_ops|t
      btree|ltree_ops|t
      btree|seg_ops|t
      gist|gist_cube_ops|t
      gist|gist_ltree_ops|t
      gist|gist_seg_ops|t
      hash|hash_ltree_ops|t
  - name: "a hierarchy in one column"
    run: cd /home/learner/lab/types-1 && test -s tree.txt && cat tree.txt
    expect: |
      the tree:
      1|Top|1
      9|Top.Collections|2
      10|Top.Collections.Pictures|3
      11|Top.Collections.Pictures.Astronomy|4
      7|Top.Hobbies|2
      8|Top.Hobbies.Amateurs_Astronomy|3
      2|Top.Science|2
      3|Top.Science.Astronomy|3
      4|Top.Science.Astronomy.Astrophysics|4
      5|Top.Science.Astronomy.Cosmology|4
      6|Top.Science.Physics|3
      below science:
      2|Top.Science
      3|Top.Science.Astronomy
      4|Top.Science.Astronomy.Astrophysics
      5|Top.Science.Astronomy.Cosmology
      6|Top.Science.Physics
      the same from the other side:
      5
      taking one path apart:
      3|Top.Science|Science.Astronomy|1
      building paths:
      Top.Science.Chemistry|Top.Science|Top.Science|a.b
      the common ancestor of a subtree:
      Top.Science
      a label with a space in it:
      ERROR:  ltree syntax error at character 8
      LINE 1: select 'Top.Bad Label'::ltree
                     ^
  - name: "the pattern language"
    run: cd /home/learner/lab/types-1 && test -s patterns.txt && cat patterns.txt
    expect: |
      one label in the middle:
      11|Top.Collections.Pictures.Astronomy
      3|Top.Science.Astronomy
      a label anywhere with anything below it:
      11|Top.Collections.Pictures.Astronomy
      3|Top.Science.Astronomy
      4|Top.Science.Astronomy.Astrophysics
      5|Top.Science.Astronomy.Cosmology
      one or two levels down:
      9|Top.Collections
      10|Top.Collections.Pictures
      7|Top.Hobbies
      8|Top.Hobbies.Amateurs_Astronomy
      2|Top.Science
      3|Top.Science.Astronomy
      6|Top.Science.Physics
      exactly two levels down:
      10|Top.Collections.Pictures
      8|Top.Hobbies.Amateurs_Astronomy
      3|Top.Science.Astronomy
      6|Top.Science.Physics
      braces with no star:
      ERROR:  lquery syntax error at character 5
      LINE 1: select count(*) from dt1_node where path ~ 'Top.{2}'
                                                         ^
      either of two labels:
      7|Top.Hobbies
      8|Top.Hobbies.Amateurs_Astronomy
      2|Top.Science
      3|Top.Science.Astronomy
      4|Top.Science.Astronomy.Astrophysics
      5|Top.Science.Astronomy.Cosmology
      6|Top.Science.Physics
      a prefix:
      11|Top.Collections.Pictures.Astronomy
      3|Top.Science.Astronomy
      4|Top.Science.Astronomy.Astrophysics
      a word inside a label:
      8|Top.Hobbies.Amateurs_Astronomy
      without regard to case:
      11|Top.Collections.Pictures.Astronomy
      3|Top.Science.Astronomy
      everything not under one label:
      9|Top.Collections
      10|Top.Collections.Pictures
      11|Top.Collections.Pictures.Astronomy
      7|Top.Hobbies
      8|Top.Hobbies.Amateurs_Astronomy
      either of two patterns:
      7
      labels without position:
      3|Top.Science.Astronomy
      4|Top.Science.Astronomy.Astrophysics
      5|Top.Science.Astronomy.Cosmology
  - name: "what each index answers"
    run: cd /home/learner/lab/types-1 && test -s indexes.txt && cat indexes.txt
    expect: |
      the indexes:
      3
      the subtree test with both:
      SET
                        QUERY PLAN                  
      ----------------------------------------------
       Index Scan using dt1_node_gist on dt1_node
         Index Cond: (path <@ 'Top.Science'::ltree)
      (2 rows)
      a pattern with both:
      SET
                          QUERY PLAN                    
      --------------------------------------------------
       Index Scan using dt1_node_gist on dt1_node
         Index Cond: (path ~ 'Top.*.Astronomy'::lquery)
      (2 rows)
      equality with only the btree:
      SET
                       QUERY PLAN                  
      ---------------------------------------------
       Index Scan using dt1_node_btree on dt1_node
         Index Cond: (path = 'Top.Science'::ltree)
      (2 rows)
      the subtree test with only the btree:
      SET
                      QUERY PLAN                
      ------------------------------------------
       Seq Scan on dt1_node
         Disabled: true
         Filter: (path <@ 'Top.Science'::ltree)
      left behind:
      1|0
```

```task
id: p-dt-cube
title: "A point, a box and a measurement with error bars"
folder: /home/learner/lab/types-2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/types-2
  cd /home/learner/lab/types-2
  rm -f cube.txt nearest.txt seg.txt earth.txt
  psql -w -X -q -d learner -c "drop table if exists dt2_meas" -c "drop table if exists dt2_point" -c "drop extension if exists earthdistance" > /dev/null 2>&1
  psql -w -X -q -d learner -c "create extension if not exists cube" -c "create extension if not exists seg" > /dev/null 2>&1
  psql -w -X -q -d learner -c "create table dt2_point (id int primary key, c cube not null)" -c "insert into dt2_point select i, cube(array[(i % 17)::float8, (i % 11)::float8, (i % 7)::float8]) from generate_series(1, 500) i" -c "create table dt2_meas (id int primary key, s seg not null)" -c "insert into dt2_meas select i, (((i % 50) || '.0 .. ' || ((i % 50) + 2) || '.0'))::seg from generate_series(1, 300) i" -c "analyze dt2_point" -c "analyze dt2_meas" > /dev/null 2>&1
goal: |
  Read a point and a box and a measurement that is a range rather than a number, index both and read the plans, then install the module that is built on one of them, writing four files in /home/learner/lab/types-2. The tables dt2_point of five hundred rows and dt2_meas of three hundred are already there with cube and seg installed. Clear out anything left from an earlier run first, and leave nothing behind at the end.

  1. `cube.txt` -- a point printed back, then its dimensions and whether it is a point and the first coordinate of each corner of a box, then the three distances between two points, then containment and overlap and equality, then a union and an intersection and a point grown by one, then a box built from two arrays, then the largest number of dimensions a cube may have and the error one more gives.
  2. `nearest.txt` -- the five rows nearest the origin with their distances rounded to three places, then the plan that found them, then the number of rows inside a box and the plan for that count.
  3. `seg.txt` -- the plainest input printed back, then four more input forms and three more, then the three values that differ only in significant digits, then the lower and upper and centre, then three operators, then the first three rows of the table, then how many of them overlap one range, then the plan the planner chooses and the plan it chooses when sequential scans are switched off.
  4. `earth.txt` -- the extensions once the module that needs cube is installed, then the same distance in miles and in metres, then the dimensions of a location and the radius the module uses, then the refusal to drop cube with both of its detail lines, then the two counts that prove nothing is left.
hints:
  - 'The distance operators are three different arrow shapes between two cubes, and rounding one needs a cast to numeric'
  - 'The dimension limit is reached by building a cube from an array of that many floats with generate_series'
  - 'The miles operator works on the built in point type with longitude first, and the metres function works on cubes'
  - 'The planner has to be told not to use a sequential scan before it will show you the index plan on a table this small'
solution: |
  cd /home/learner/lab/types-2
  rm -f cube.txt nearest.txt seg.txt earth.txt
  echo "a point and a box:" > cube.txt
  psql -w -X -d learner -tAc "select '(1,2,3)'::cube" >> cube.txt
  psql -w -X -d learner -tA -F '|' -c "select cube_dim('(1,2,3)'::cube) as dimensions, cube_is_point('(1,2,3)'::cube) as is_a_point, cube_ll_coord('(1,2),(3,4)'::cube, 1) as lower_left_1, cube_ur_coord('(1,2),(3,4)'::cube, 1) as upper_right_1" >> cube.txt
  echo "three distances:" >> cube.txt
  psql -w -X -d learner -tA -F '|' -c "select '(1,2,3)'::cube <-> '(4,5,6)'::cube as euclidean, '(1,2,3)'::cube <#> '(4,5,6)'::cube as taxicab, '(1,2,3)'::cube <=> '(4,5,6)'::cube as chebyshev" >> cube.txt
  echo "containment, overlap and equality:" >> cube.txt
  psql -w -X -d learner -tA -F '|' -c "select '(0,0),(2,2)'::cube @> '(1,1)'::cube as contains_the_point, '(0,0),(2,2)'::cube && '(1,1),(3,3)'::cube as overlaps, '(1,2,3)'::cube = '(1, 2, 3)'::cube as equal" >> cube.txt
  echo "building cubes from cubes:" >> cube.txt
  psql -w -X -d learner -tA -F '|' -c "select cube_union('(0,0)'::cube, '(2,2)'::cube) as union_of_two_points, cube_inter('(0,0),(2,2)'::cube, '(1,1),(3,3)'::cube) as intersection, cube_enlarge('(1,1)'::cube, 1, 2) as grown_by_one" >> cube.txt
  echo "from arrays:" >> cube.txt
  psql -w -X -d learner -tAc "select cube(array[1,2,3]::float8[], array[4,5,6]::float8[])" >> cube.txt
  echo "the limit:" >> cube.txt
  psql -w -X -d learner -tAc "select cube_dim(cube(array(select 1.0::float8 from generate_series(1,100))))" >> cube.txt
  psql -w -X -d learner -tAc "select cube(array(select 1.0::float8 from generate_series(1,101)))" 2>&1 | head -3 >> cube.txt
  psql -w -X -q -d learner -c "create index dt2_point_c on dt2_point using gist (c)"
  echo "the five nearest the origin:" > nearest.txt
  psql -w -X -d learner -tA -F '|' -c "select id, c, round((c <-> '(0,0,0)'::cube)::numeric, 3) as distance from dt2_point order by c <-> '(0,0,0)'::cube, id limit 5" >> nearest.txt
  echo "how it found them:" >> nearest.txt
  psql -w -X -d learner -c "explain (costs off) select id from dt2_point order by c <-> '(0,0,0)'::cube limit 5" | head -6 >> nearest.txt
  echo "inside a box:" >> nearest.txt
  psql -w -X -d learner -tAc "select count(*) from dt2_point where c <@ '(0,0,0),(3,3,3)'::cube" >> nearest.txt
  psql -w -X -d learner -c "explain (costs off) select count(*) from dt2_point where c <@ '(0,0,0),(3,3,3)'::cube" | head -6 >> nearest.txt
  echo "the plainest input:" > seg.txt
  psql -w -X -d learner -tAc "select '1.5..2.0'::seg" >> seg.txt
  echo "four more forms:" >> seg.txt
  psql -w -X -d learner -tA -F '|' -c "select '~5.0'::seg as about_five, '5.0(+-)0.3'::seg as five_plus_or_minus, '>5.0'::seg as above_five, '<5.0'::seg as below_five" >> seg.txt
  psql -w -X -d learner -tA -F '|' -c "select '5..'::seg as open_above, '..5'::seg as open_below, '1.5e-2..2.0e-2'::seg as in_exponent_form" >> seg.txt
  echo "significant digits:" >> seg.txt
  psql -w -X -d learner -tA -F '|' -c "select '6.3'::seg as one_digit, '6.30'::seg as two_digits, '6.300'::seg as three_digits" >> seg.txt
  echo "reading the ends:" >> seg.txt
  psql -w -X -d learner -tA -F '|' -c "select seg_lower('1.5..2.0'::seg) as lower, seg_upper('1.5..2.0'::seg) as upper, seg_center('1.5..2.0'::seg) as centre" >> seg.txt
  echo "three operators:" >> seg.txt
  psql -w -X -d learner -tA -F '|' -c "select '1.5..2.0'::seg @> '1.7'::seg as contains, '1.5..2.0'::seg && '1.8..3.0'::seg as overlaps, '1.5..2.0'::seg << '3.0..4.0'::seg as strictly_left" >> seg.txt
  psql -w -X -q -d learner -c "create index dt2_meas_s on dt2_meas using gist (s)"
  echo "the first three rows:" >> seg.txt
  psql -w -X -d learner -tA -F '|' -c "select id, s from dt2_meas order by id limit 3" >> seg.txt
  echo "how many overlap one range:" >> seg.txt
  psql -w -X -d learner -tAc "select count(*) from dt2_meas where s && '10.0 .. 12.0'::seg" >> seg.txt
  echo "what it chose:" >> seg.txt
  psql -w -X -d learner -c "explain (costs off) select count(*) from dt2_meas where s && '10.0 .. 12.0'::seg" | head -6 >> seg.txt
  echo "what it chooses when told not to:" >> seg.txt
  psql -w -X -d learner -c "set enable_seqscan = off" -c "explain (costs off) select count(*) from dt2_meas where s && '10.0 .. 12.0'::seg" | head -7 >> seg.txt
  psql -w -X -q -d learner -c "create extension earthdistance"
  echo "the extensions now:" > earth.txt
  psql -w -X -d learner -tA -F '|' -c "select extname, extversion from pg_extension order by 1" >> earth.txt
  echo "two ways to measure the same distance:" >> earth.txt
  psql -w -X -d learner -tAc "select round(('(-0.12,51.5)'::point <@> '(2.35,48.85)'::point)::numeric, 1) as miles" >> earth.txt
  psql -w -X -d learner -tAc "select round(earth_distance(ll_to_earth(51.5, -0.12), ll_to_earth(48.85, 2.35))::numeric, 0) as metres" >> earth.txt
  echo "what a location is underneath:" >> earth.txt
  psql -w -X -d learner -tA -F '|' -c "select cube_dim(ll_to_earth(51.5, -0.12)) as dimensions, round(earth()::numeric, 0) as earth_radius_in_metres" >> earth.txt
  echo "what a drop would take:" >> earth.txt
  psql -w -X -d learner -tAc "drop extension cube" 2>&1 | head -4 >> earth.txt
  psql -w -X -q -d learner -c "drop extension earthdistance" -c "drop table dt2_meas" -c "drop table dt2_point" -c "drop extension seg" -c "drop extension cube"
  echo "left behind:" >> earth.txt
  psql -w -X -d learner -tA -F '|' -c "select (select count(*) from pg_extension) as extensions, (select count(*) from pg_class where relnamespace = 'public'::regnamespace and relname like 'dt2%') as relations" >> earth.txt
checks:
  - name: "a point and a box"
    run: cd /home/learner/lab/types-2 && test -s cube.txt && cat cube.txt
    expect: |
      a point and a box:
      (1, 2, 3)
      3|t|1|3
      three distances:
      5.196152422706632|9|3
      containment, overlap and equality:
      t|t|t
      building cubes from cubes:
      (0, 0),(2, 2)|(1, 1),(2, 2)|(0, 0),(2, 2)
      from arrays:
      (1, 2, 3),(4, 5, 6)
      the limit:
      100
      ERROR:  array is too long
      DETAIL:  A cube cannot have more than 100 dimensions.
  - name: "the nearest rows and how it found them"
    run: cd /home/learner/lab/types-2 && test -s nearest.txt && cat nearest.txt
    expect: |
      the five nearest the origin:
      154|(1, 0, 0)|1.000
      1|(1, 1, 1)|1.732
      308|(2, 0, 0)|2.000
      35|(1, 2, 0)|2.236
      408|(0, 1, 2)|2.236
      how it found them:
                         QUERY PLAN                    
      -------------------------------------------------
       Limit
         ->  Index Scan using dt2_point_c on dt2_point
               Order By: (c <-> '(0, 0, 0)'::cube)
      (3 rows)
      inside a box:
      25
                             QUERY PLAN                       
      --------------------------------------------------------
       Aggregate
         ->  Index Only Scan using dt2_point_c on dt2_point
               Index Cond: (c <@ '(0, 0, 0),(3, 3, 3)'::cube)
      (3 rows)
  - name: "a measurement with error bars"
    run: cd /home/learner/lab/types-2 && test -s seg.txt && cat seg.txt
    expect: |
      the plainest input:
      1.5 .. 2.0
      four more forms:
      ~5.0|4.7 .. 5.3|>5.0|<5.0
      5 ..|.. 5|0.015 .. 0.020
      significant digits:
      6.3|6.30|6.300
      reading the ends:
      1.5|2|1.75
      three operators:
      t|t|t
      the first three rows:
      1|1.0 .. 3.0
      2|2.0 .. 4.0
      3|3.0 .. 5.0
      how many overlap one range:
      30
      what it chose:
                       QUERY PLAN                 
      --------------------------------------------
       Aggregate
         ->  Seq Scan on dt2_meas
               Filter: (s && '10.0 .. 12.0'::seg)
      (3 rows)
      what it chooses when told not to:
      SET
                            QUERY PLAN                      
      ------------------------------------------------------
       Aggregate
         ->  Bitmap Heap Scan on dt2_meas
               Recheck Cond: (s && '10.0 .. 12.0'::seg)
               ->  Bitmap Index Scan on dt2_meas_s
  - name: "the module that needs another"
    run: cd /home/learner/lab/types-2 && test -s earth.txt && cat earth.txt
    expect: |
      the extensions now:
      cube|1.5
      earthdistance|1.2
      plpgsql|1.0
      seg|1.4
      two ways to measure the same distance:
      213.2
      343514
      what a location is underneath:
      3|6378168
      what a drop would take:
      ERROR:  cannot drop extension cube because other objects depend on it
      DETAIL:  column c of table dt2_point depends on type cube
      extension earthdistance depends on extension cube
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
      left behind:
      1|0
```

```task
id: p-dt-isn
title: "Numbers that check themselves, and the same question elsewhere"
folder: /home/learner/lab/types-3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/types-3
  cd /home/learner/lab/types-3
  rm -f isn.txt weak.txt others.txt sqlite.txt dt3.db dt3.db-wal dt3.db-shm
  psql -w -X -q -d learner -c "drop table if exists dt3_book" -c "drop extension if exists isn" > /dev/null 2>&1
  mysql learner -e "drop table if exists dt3_m_node; drop table if exists dt3_m_point; drop table if exists dt3_m_isbn" > /dev/null 2>&1
  mysql learner -e "create table dt3_m_node (id int primary key, path varchar(255) not null, title varchar(50) not null, index (path)); insert into dt3_m_node values (1,'Top','everything'),(2,'Top.Science','science'),(3,'Top.Science.Astronomy','astronomy'),(4,'Top.Science.Astronomy.Astrophysics','astrophysics'),(5,'Top.Science.Physics','physics'),(6,'Top.Hobbies','hobbies')" > /dev/null 2>&1
  mysql learner -e "create table dt3_m_point (id int primary key, p point not null srid 0, spatial index (p)); insert into dt3_m_point values (1, st_geomfromtext('POINT(1 1)', 0)), (2, st_geomfromtext('POINT(5 5)', 0)), (3, st_geomfromtext('POINT(2 0)', 0))" > /dev/null 2>&1
  mysql learner -e "create table dt3_m_isbn (id int primary key, ref char(17) not null, check (ref regexp '^[0-9]{3}-[0-9]-[0-9]{3}-[0-9]{5}-[0-9]$')); insert into dt3_m_isbn values (1, '978-0-393-04002-9'), (2, '978-0-393-04002-0')" > /dev/null 2>&1
goal: |
  Read the module whose types validate their own input, then ask the same four questions of the other two engines, writing four files in /home/learner/lab/types-3. The MySQL tables dt3_m_node and dt3_m_point and dt3_m_isbn are already there. Use a SQLite file named dt3.db in the same folder. Clear out anything left from an earlier run first, and leave nothing in any of the three engines at the end.

  1. `isn.txt` -- the eight types with their length and the number of array types beside them, then a thirteen digit book number cast to the ten digit type, then three spellings of one book, then a serial number in both its forms with a product code, then the number of casts among the eight types.
  2. `weak.txt` -- the error a wrong check digit gives, then the corrected number, then the setting and whether a good number is valid, then the setting turned on with what a bad number stores and whether it is valid and the setting turned off, then the same error from an insert into a column of the type and the row that was accepted with its ten digit form.
  3. `others.txt` -- the MySQL subtree query and the depth counted by hand and the plan for the prefix query, then the three points with their distances and the count inside a polygon with its plan, then the two indexes with their types, then how many rows the check constraint accepted and the error a badly shaped string gives.
  4. `sqlite.txt` -- the number of modules whose name starts with the same four letters, then the range query and its plan, then the four tables the virtual table is made of, then the hierarchy query with a glob and its plan, then what the column holds, then the counts and the missing file that prove nothing is left in any of the three engines.
hints:
  - 'An array type name starts with an underscore, which has to be escaped in a like pattern'
  - 'The setting is a function of one argument that returns its new value, so three statements in one psql call show it on and off'
  - 'The MySQL explain output is tab separated with plain -e, so cut the columns you want rather than printing all twelve'
  - 'The rtree virtual table takes a key and a pair of columns per dimension, and its shadow tables are visible in the schema table'
solution: |
  cd /home/learner/lab/types-3
  rm -f isn.txt weak.txt others.txt sqlite.txt dt3.db
  psql -w -X -q -d learner -c "create extension isn"
  echo "the eight types:" > isn.txt
  psql -w -X -d learner -tA -F '|' -c "select t.typname, t.typlen from pg_depend d join pg_extension e on e.oid = d.refobjid join pg_type t on t.oid = d.objid where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e' and d.classid = 'pg_type'::regclass and e.extname = 'isn' and t.typtype = 'b' and t.typlen > 0 order by 1" >> isn.txt
  echo "and their arrays:" >> isn.txt
  psql -w -X -d learner -tAc "select count(*) from pg_type t join pg_depend d on d.objid = t.oid join pg_extension e on e.oid = d.refobjid where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e' and d.classid = 'pg_type'::regclass and e.extname = 'isn' and t.typname like '\_%'" >> isn.txt
  echo "thirteen digits as ten:" >> isn.txt
  psql -w -X -d learner -tAc "select '978-0-393-04002-9'::isbn" >> isn.txt
  echo "three spellings of one book:" >> isn.txt
  psql -w -X -d learner -tA -F '|' -c "select '978-0-393-04002-9'::isbn13 as thirteen, '0-393-04002-X'::isbn as ten, '9780393040029'::ean13 as bare_digits" >> isn.txt
  echo "a serial number and a product code:" >> isn.txt
  psql -w -X -d learner -tA -F '|' -c "select '1436-4522'::issn as issn, '1436-4522'::issn13 as issn_as_thirteen, '036000291452'::upc as upc" >> isn.txt
  echo "the casts among them:" >> isn.txt
  psql -w -X -d learner -tAc "select count(*) from pg_cast c join pg_type st on st.oid = c.castsource join pg_type dt on dt.oid = c.casttarget where st.typname in ('isbn','isbn13','ean13','issn','issn13','upc','ismn','ismn13') and dt.typname in ('isbn','isbn13','ean13','issn','issn13','upc','ismn','ismn13')" >> isn.txt
  echo "a wrong check digit:" > weak.txt
  psql -w -X -d learner -tAc "select '978-0-393-04002-0'::isbn" >> weak.txt 2>&1
  echo "correcting one:" >> weak.txt
  psql -w -X -d learner -tAc "select make_valid('978-0-393-04002-0!'::isbn13)" >> weak.txt
  echo "the setting and a valid number:" >> weak.txt
  psql -w -X -d learner -tA -F '|' -c "select isn_weak() as weak_now, is_valid('978-0-393-04002-9'::isbn13) as nine_is_valid" >> weak.txt
  echo "with the setting on:" >> weak.txt
  psql -w -X -d learner -tA -F '|' -c "select isn_weak(true) as turned_on" -c "select '978-0-393-04002-0!'::isbn13 as stored, is_valid('978-0-393-04002-0!'::isbn13) as valid" -c "select isn_weak(false) as turned_off" >> weak.txt
  echo "a column of the type:" >> weak.txt
  psql -w -X -q -d learner -c "create table dt3_book (id int primary key, ref isbn13 not null)" -c "insert into dt3_book values (1, '978-0-393-04002-9')"
  psql -w -X -d learner -tAc "insert into dt3_book values (2, '978-0-393-04002-0')" 2>&1 | head -2 >> weak.txt
  psql -w -X -d learner -tA -F '|' -c "select id, ref, ref::isbn as ten_digit from dt3_book order by id" >> weak.txt
  psql -w -X -q -d learner -c "drop table dt3_book" -c "drop extension isn"
  echo "a hierarchy as text:" > others.txt
  mysql learner -e "select id, path from dt3_m_node where path = 'Top.Science' or path like 'Top.Science.%' order by path" >> others.txt
  echo "the depth by hand:" >> others.txt
  mysql learner -e "select id, path, (length(path) - length(replace(path, '.', '')) + 1) as depth from dt3_m_node order by path" >> others.txt
  echo "how the prefix query is answered:" >> others.txt
  mysql learner -e "explain select id from dt3_m_node where path like 'Top.Science.%'" | cut -f2,5,6,7,10,12 >> others.txt
  echo "a point and its distances:" >> others.txt
  mysql learner -e "select id, st_astext(p) as point, round(st_distance(p, st_geomfromtext('POINT(0 0)', 0)), 3) as d from dt3_m_point order by d" >> others.txt
  echo "inside a polygon:" >> others.txt
  mysql learner -e "select count(*) as n from dt3_m_point where st_within(p, st_geomfromtext('POLYGON((0 0, 3 0, 3 3, 0 3, 0 0))', 0))" >> others.txt
  mysql learner -e "explain select id from dt3_m_point where st_within(p, st_geomfromtext('POLYGON((0 0, 3 0, 3 3, 0 3, 0 0))', 0))" | cut -f2,5,6,7,10 >> others.txt
  echo "the two indexes:" >> others.txt
  mysql learner -e "select index_name, index_type, count(*) as columns_in_it from information_schema.statistics where table_schema = 'learner' and table_name = 'dt3_m_point' group by 1, 2 order by 1" >> others.txt
  echo "what the check constraint accepted:" >> others.txt
  mysql learner -e "select count(*) as accepted from dt3_m_isbn" >> others.txt
  mysql learner -e "insert into dt3_m_isbn values (3, 'not-an-isbn')" 2>&1 | head -2 >> others.txt
  echo "the rtree modules:" > sqlite.txt
  sqlite3 /home/learner/lab/types-3/dt3.db "select count(*) from pragma_module_list() where name like 'rtree%'" >> sqlite.txt
  echo "a range query without a type:" >> sqlite.txt
  sqlite3 /home/learner/lab/types-3/dt3.db "create virtual table dt3_s_seg using rtree(id, lo, hi)" "insert into dt3_s_seg select value, (value % 50) * 1.0, (value % 50) + 2.0 from generate_series(1, 300)" "select count(*) from dt3_s_seg where lo <= 12.0 and hi >= 10.0" >> sqlite.txt
  sqlite3 /home/learner/lab/types-3/dt3.db "explain query plan select count(*) from dt3_s_seg where lo <= 12.0 and hi >= 10.0" >> sqlite.txt
  echo "what it is made of:" >> sqlite.txt
  sqlite3 /home/learner/lab/types-3/dt3.db "select type, name from sqlite_master where name like 'dt3_s_seg%' order by name" >> sqlite.txt
  echo "a hierarchy with a glob:" >> sqlite.txt
  sqlite3 /home/learner/lab/types-3/dt3.db "create table dt3_s_node (id integer primary key, path text not null, title text not null)" "insert into dt3_s_node values (1,'Top','everything'),(2,'Top.Science','science'),(3,'Top.Science.Astronomy','astronomy'),(4,'Top.Hobbies','hobbies')" "create index dt3_s_node_path on dt3_s_node (path)" "select id, path from dt3_s_node where path glob 'Top.Science*' order by path" >> sqlite.txt
  sqlite3 /home/learner/lab/types-3/dt3.db "explain query plan select id from dt3_s_node where path glob 'Top.Science*'" >> sqlite.txt
  echo "what the column holds:" >> sqlite.txt
  sqlite3 /home/learner/lab/types-3/dt3.db "select typeof(path), typeof(1.5) from dt3_s_node limit 1" >> sqlite.txt
  mysql learner -e "drop table dt3_m_node; drop table dt3_m_point; drop table dt3_m_isbn"
  rm -f /home/learner/lab/types-3/dt3.db
  echo "left behind:" >> sqlite.txt
  psql -w -X -d learner -tA -F '|' -c "select (select count(*) from pg_extension) as extensions, (select count(*) from pg_class where relnamespace = 'public'::regnamespace and relname like 'dt3%') as relations" >> sqlite.txt
  mysql learner -e "select count(*) as tables_left from information_schema.tables where table_schema = 'learner' and table_name like 'dt3%'" >> sqlite.txt
  ls /home/learner/lab/types-3/dt3.db >> sqlite.txt 2>&1
checks:
  - name: "the eight types and what they convert into"
    run: cd /home/learner/lab/types-3 && test -s isn.txt && cat isn.txt
    expect: |
      the eight types:
      ean13|8
      isbn|8
      isbn13|8
      ismn|8
      ismn13|8
      issn|8
      issn13|8
      upc|8
      and their arrays:
      8
      thirteen digits as ten:
      0-393-04002-X
      three spellings of one book:
      978-0-393-04002-9|0-393-04002-X|978-0-393-04002-9
      a serial number and a product code:
      1436-4522|977-1436-452-00-8|036000291452
      the casts among them:
      20
  - name: "a wrong check digit and the setting for loads"
    run: cd /home/learner/lab/types-3 && test -s weak.txt && cat weak.txt
    expect: |
      a wrong check digit:
      ERROR:  invalid check digit for ISBN number: "978-0-393-04002-0", should be 9
      LINE 1: select '978-0-393-04002-0'::isbn
                     ^
      correcting one:
      978-0-393-04002-9
      the setting and a valid number:
      f|t
      with the setting on:
      t
      978-0-393-04002-9!|f
      f
      a column of the type:
      ERROR:  invalid check digit for ISBN number: "978-0-393-04002-0", should be 9
      LINE 1: insert into dt3_book values (2, '978-0-393-04002-0')
      1|978-0-393-04002-9|0-393-04002-X
  - name: "the same four questions in MySQL"
    run: cd /home/learner/lab/types-3 && test -s others.txt && cat others.txt
    expect: |
      a hierarchy as text:
      id	path
      2	Top.Science
      3	Top.Science.Astronomy
      4	Top.Science.Astronomy.Astrophysics
      5	Top.Science.Physics
      the depth by hand:
      id	path	depth
      1	Top	1
      6	Top.Hobbies	2
      2	Top.Science	2
      3	Top.Science.Astronomy	3
      4	Top.Science.Astronomy.Astrophysics	4
      5	Top.Science.Physics	3
      how the prefix query is answered:
      select_type	type	possible_keys	key	rows	Extra
      SIMPLE	range	path	path	3	Using where; Using index
      a point and its distances:
      id	point	d
      1	POINT(1 1)	1.414
      3	POINT(2 0)	2
      2	POINT(5 5)	7.071
      inside a polygon:
      n
      1
      select_type	type	possible_keys	key	rows
      SIMPLE	range	p	p	3
      the two indexes:
      INDEX_NAME	INDEX_TYPE	columns_in_it
      p	SPATIAL	1
      PRIMARY	BTREE	1
      what the check constraint accepted:
      accepted
      2
      ERROR 3819 (HY000) at line 1: Check constraint 'dt3_m_isbn_chk_1' is violated.
  - name: "what SQLite has instead"
    run: cd /home/learner/lab/types-3 && test -s sqlite.txt && cat sqlite.txt
    expect: |
      the rtree modules:
      2
      a range query without a type:
      30
      QUERY PLAN
      `--SCAN dt3_s_seg VIRTUAL TABLE INDEX 2:B0D1
      what it is made of:
      table|dt3_s_seg
      table|dt3_s_seg_node
      table|dt3_s_seg_parent
      table|dt3_s_seg_rowid
      a hierarchy with a glob:
      2|Top.Science
      3|Top.Science.Astronomy
      QUERY PLAN
      `--SEARCH dt3_s_node USING COVERING INDEX dt3_s_node_path (path>? AND path<?)
      what the column holds:
      text|real
      left behind:
      1|0
      tables_left
      0
      ls: cannot access '/home/learner/lab/types-3/dt3.db': No such file or directory
```
