---
id: geometric-types
title: Geometric types
summary: "Points, segments, boxes, paths, polygons and circles on a flat plane with no units, a box whose equals sign compares areas, a point with no equals sign at all, a fuzzy comparison that forgives a millionth, the nearest neighbours straight out of an index, and the place where a map needs more than a plane."
minutes: 35
objectives:
  - Write each of the seven geometric types and say what it stores
  - Measure lengths, areas and distances, and know which shapes area refuses
  - Test containment, overlap, position and intersection with the geometric operators
  - Explain what equality means for boxes and points, and why a point cannot be grouped
  - Move, scale and rotate shapes with the arithmetic operators
  - Find the nearest points and the points inside a shape with a GiST index
  - Say why longitude and latitude in a point give the wrong distance, and what to use instead
sources:
  - title: "PostgreSQL geometric types"
    url: https://www.postgresql.org/docs/18/datatype-geometric.html
  - title: "PostgreSQL geometric functions and operators"
    url: https://www.postgresql.org/docs/18/functions-geometry.html
  - title: "PostgreSQL earthdistance module"
    url: https://www.postgresql.org/docs/18/earthdistance.html
resources:
  - title: "PostGIS documentation"
    url: https://postgis.net/documentation/
    kind: reference
    note: "The extension for real geographic data: coordinate systems, projections, distances on the earth and the standard spatial functions."
  - title: "SQLite R*Tree module"
    url: https://sqlite.org/rtree.html
    kind: reference
    note: "The virtual table SQLite offers for bounding-box searches, in place of geometric types."
---

## Seven types on a flat plane

```console runnable
$ psql -tAc "SELECT typname, typlen FROM pg_type WHERE typname IN ('point','line','lseg','box','path','polygon','circle') ORDER BY typname"
box|32
circle|24
line|24
lseg|32
path|-1
point|16
polygon|-1
```

Every coordinate is a double precision number, eight bytes, and the sizes follow from that. A `point` is two of them, x and y. An `lseg`, a line segment, is two points, and so is a `box`, given by two opposite corners, which makes thirty-two bytes each. A `circle` is a centre point and a radius, twenty-four. A `line` is infinite and is stored as the three numbers A, B and C of the equation Ax + By + C = 0, also twenty-four. A `path` and a `polygon` hold any number of points, so their length varies.

The plane has no units and no coordinate system. A point at `(3,4)` is three of something across and four up, and the distance from the origin is five of the same thing, whatever it is. That is enough for a floor plan, a game board or a diagram, and it is not enough for a map, which the last section of this lesson comes back to.

## Writing them down

```console runnable
$ psql -tAc "SELECT point '(1,2)', '1,2'::point, point(1,2), lseg '[(0,0),(3,4)]', box '(1,1),(3,3)', box '(3,1),(1,3)', circle '<(0,0),2>', '((0,0),2)'::circle"
(1,2)|(1,2)|(1,2)|[(0,0),(3,4)]|(3,3),(1,1)|(3,3),(1,1)|<(0,0),2>|<(0,0),2>
```

A point can be written with or without parentheses, or built with the `point` function from two numbers, which is the form to use when the coordinates come from columns. A segment is its two end points in square brackets. A circle is written as a centre and a radius in angle brackets, and accepts parentheses on the way in.

The two boxes show that a box is stored by its corners in a fixed order, upper right first and lower left second. `(1,1),(3,3)` and `(3,1),(1,3)` describe the same square from different pairs of corners, and both come out as `(3,3),(1,1)`.

```console runnable
$ psql -tAc "SELECT path '[(0,0),(3,4),(3,0)]', path '((0,0),(3,4),(3,0))', polygon '((0,0),(4,0),(4,4),(0,4))', isopen(path '[(0,0),(3,4),(3,0)]'), isclosed(path '((0,0),(3,4),(3,0))')"
[(0,0),(3,4),(3,0)]|((0,0),(3,4),(3,0))|((0,0),(4,0),(4,4),(0,4))|t|t
```

A path is a list of points, and its brackets say whether it ends where it is or joins back to its first point: square brackets for an open path, parentheses for a closed one. A polygon is always closed, and unlike a closed path it is a region, which is what lets it contain a point.

```console runnable
$ psql -tAc "SELECT line '[(0,0),(1,1)]', line '{1,-1,0}', line '[(0,2),(4,2)]'"
{1,-1,0}|{1,-1,0}|{0,-1,2}
```

A line can be written as two points it passes through, and it is always shown as its equation coefficients in braces. The diagonal through the origin is x - y = 0, which is `{1,-1,0}`, and the horizontal line at height two is -y + 2 = 0, which is `{0,-1,2}`.

## Measuring

```console runnable
$ psql -tAc "SELECT point '(0,0)' <-> point '(3,4)', length(lseg '[(0,0),(3,4)]'), @-@ lseg '[(0,0),(3,4)]', length(path '[(0,0),(3,4),(3,0)]'), length(path '((0,0),(3,4),(3,0))')"
5|5|5|9|12
```

`<->` is distance, `length` is the length of a segment or path, and `@-@` is an operator spelling of the same length. The open path runs from the origin to `(3,4)` and on to `(3,0)`, five and then four, nine in all. The closed path with the same points adds the way back to the origin, three more, twelve.

```console runnable
$ psql -tAc "SELECT area(box '(0,0),(4,3)'), width(box '(0,0),(4,3)'), height(box '(0,0),(4,3)'), center(box '(0,0),(4,3)'), @@ box '(0,0),(4,3)', diagonal(box '(0,0),(4,3)')"
12|4|3|(2,1.5)|(2,1.5)|[(4,3),(0,0)]

$ psql -tAc "SELECT area(circle '<(0,0),2>'), radius(circle '<(0,0),2>'), diameter(circle '<(0,0),2>'), center(circle '<(0,0),2>'), npoints(polygon '((0,0),(4,0),(4,4),(0,4))')"
12.566370614359172|2|4|(0,0)|4
```

A box knows its area, width, height and centre, and `@@` is the operator spelling of `center`. `diagonal` returns the segment between the stored corners. A circle of radius two has an area of four pi, printed as a float. `npoints` counts the points of a path or polygon.

```console runnable
$ psql -tAc "SELECT area(polygon '((0,0),(4,0),(4,4),(0,4))')"
ERROR:  function area(polygon) does not exist
LINE 1: SELECT area(polygon '((0,0),(4,0),(4,4),(0,4))')
               ^
HINT:  No function matches the given name and argument types. You might need to add explicit type casts.

$ psql -tAc "SELECT area(path(polygon '((0,0),(4,0),(4,4),(0,4))')), area(path '[(0,0),(3,4),(3,0)]') IS NULL, area(path '((0,0),(3,4),(3,0))')"
16|t|6
```

`area` is defined for boxes, circles and paths, and not for polygons. Converting the polygon to a closed path with `path()` gets the answer, sixteen for the four-by-four square. An open path has no area, so `area` returns null for one rather than an error, and the closed triangle with sides three, four and five has an area of six.

```console runnable
$ psql -tAc "SELECT (point '(1,2)')[0], (point '(1,2)')[1], (box '(1,1),(3,3)')[0]"
1|2|(3,3)
```

A point's coordinates are read by subscript, `[0]` for x and `[1]` for y, and a box's corners the same way, `[0]` being the upper right. The parentheses around the literal are needed; on a column the subscript goes straight after the name, as in `p[0]`.

## Inside, overlapping and beside

```console runnable
$ psql -tAc "SELECT box '(0,0),(10,10)' @> point '(5,5)', point '(5,5)' <@ circle '<(0,0),10>', polygon '((0,0),(4,0),(4,4),(0,4))' @> point '(2,2)', polygon '((0,0),(4,0),(4,4),(0,4))' @> point '(5,5)', box '(0,0),(2,2)' && box '(1,1),(3,3)', box '(0,0),(1,1)' && box '(2,2),(3,3)'"
t|t|t|f|t|f
```

`@>` asks whether the left side contains the right, and `<@` asks the same question the other way round. A point is inside the box, inside the circle and inside the polygon, and `(5,5)` is outside the four-by-four polygon. `&&` asks whether two shapes overlap: two boxes sharing the square from `(1,1)` to `(2,2)` do, and two that do not touch do not.

```console runnable
$ psql -tAc "SELECT point '(0,0)' << point '(1,0)', point '(0,0)' <^ point '(0,1)', box '(0,0),(1,1)' << box '(2,0),(3,1)', lseg '[(0,0),(1,0)]' ?|| lseg '[(0,1),(1,1)]', lseg '[(0,0),(1,0)]' ?-| lseg '[(0,0),(0,1)]', ?- lseg '[(0,0),(1,0)]', ?| lseg '[(0,0),(0,1)]'"
t|t|t|t|t|t|t
```

The position operators are terse, and every one of these is true:

| Operator | True when |
| --- | --- |
| `a << b` | `a` is strictly to the left of `b` |
| `a >> b` | `a` is strictly to the right of `b` |
| `a <^ b` | `a` is below `b` |
| `a >^ b` | `a` is above `b` |
| `a ?\|\| b` | the two are parallel |
| `a ?-\| b` | the two are perpendicular |
| `?- a` | `a` is horizontal |
| `?\| a` | `a` is vertical |

For boxes, strictly left means the whole of one box is left of the whole of the other, so these are the operators a floor plan or a layout engine asks.

```console runnable
$ psql -tAc "SELECT lseg '[(0,0),(2,2)]' ?# lseg '[(0,2),(2,0)]', lseg '[(0,0),(2,2)]' # lseg '[(0,2),(2,0)]', point '(5,5)' ## lseg '[(0,0),(10,0)]', box '(0,0),(2,2)' # box '(1,1),(3,3)'"
t|(1,1)|(5,0)|(2,2),(1,1)

$ psql -tAc "SELECT circle '<(0,0),1>' <-> point '(3,4)', box '(0,0),(1,1)' <-> point '(4,5)'"
4|5
```

`?#` asks whether two shapes intersect, and `#` returns where: the two diagonals of the square cross at `(1,1)`, and two boxes intersect in the box they share. `##` is the closest point on the right-hand shape to the left-hand one, so the point on the segment along the x axis nearest to `(5,5)` is `(5,0)`.

Distance works between different shapes too and measures to the nearest edge. The point `(3,4)` is five from the centre of the unit circle and so four from its edge. It is five from the nearest corner of the unit box, `(1,1)`, being three across and four up from it.

## Equal, the same, and close enough

```console runnable
$ psql -tAc "SELECT box '(0,0),(2,2)' = box '(1,1),(3,3)', box '(0,0),(2,2)' ~= box '(1,1),(3,3)', box '(0,0),(2,2)' ~= box '(2,2),(0,0)', point '(1,1)' ~= point '(1,1)'"
t|f|t|t
```

The first column is a trap. For boxes, `=` compares areas, and these two boxes in different places have the same area of four, so they are equal. The operator that asks whether two shapes are the same is `~=`, read as same as, and it says they are not. A box given by its corners in the other order is the same box.

```console runnable
$ psql -tAc "SELECT point '(1,1)' = point '(1,1)'"
ERROR:  operator does not exist: point = point
LINE 1: SELECT point '(1,1)' = point '(1,1)'
                             ^
HINT:  No operator matches the given name and argument types. You might need to add explicit type casts.

$ psql -tAc "SELECT p, count(*) FROM (VALUES (point '(1,1)'), (point '(1,1)')) v(p) GROUP BY p"
ERROR:  could not identify an equality operator for type point
LINE 1: ...OM (VALUES (point '(1,1)'), (point '(1,1)')) v(p) GROUP BY p
                                                                      ^

$ psql -tAc "SELECT p[0], p[1], count(*) FROM (VALUES (point '(1,1)'), (point '(1,1)'), (point '(2,1)')) v(p) GROUP BY p[0], p[1] ORDER BY 1"
1|1|2
2|1|1
```

A point has no `=` at all, only `~=`. Grouping, `DISTINCT`, `UNION` and a unique constraint all need an equality operator, so none of them works on a point column. Grouping by the two coordinates does, and so does grouping by the point cast to text.

```console runnable
$ psql -tAc "SELECT point '(0,0)' ~= point '(0.0000001,0)', point '(0,0)' ~= point '(0.001,0)', point '(0,0)' <-> point '(0.0000001,0)'"
t|f|1e-07

$ psql -tAc "SELECT point '(0.1,0.2)' + point '(0.2,0.1)', (point '(0.1,0.2)' + point '(0.2,0.1)') ~= point '(0.3,0.3)'"
(0.30000000000000004,0.30000000000000004)|t
```

The geometric comparisons are fuzzy on purpose. Two points one ten-millionth apart are the same as each other, while a thousandth apart they are not: the operators treat differences below a millionth as zero, which the distance in the third column shows they really are not. The reason is the second query. The coordinates are floats, `0.1 + 0.2` is not exactly `0.3`, and an exact comparison would call the sum different from the point it obviously is.

## Moving, scaling and turning

```console runnable
$ psql -tAc "SELECT box '(0,0),(1,1)' + point '(2,3)', circle '<(0,0),1>' + point '(5,5)', point '(1,0)' * point '(0,1)', point '(2,2)' * point '(0,1)', box '(0,0),(2,2)' * point '(2,0)'"
(3,4),(2,3)|<(5,5),1>|(0,1)|(-2,2)|(4,4),(0,0)
```

Adding a point to a shape moves it by that many units across and up, so the unit box moves to sit between `(2,3)` and `(3,4)`, and the circle's centre moves to `(5,5)`. Multiplying by a point treats both as complex numbers, which scales and rotates: multiplying by `(0,1)` turns a shape a quarter of the way round the origin, so `(1,0)` becomes `(0,1)` and `(2,2)` becomes `(-2,2)`. Multiplying by `(2,0)` doubles the size without turning it.

```console runnable
$ psql -tAc "SELECT box(circle '<(0,0),1>'), circle(box '(0,0),(2,2)'), polygon(box '(0,0),(2,2)'), bound_box(box '(0,0),(1,1)', box '(2,2),(3,3)')"
(0.7071067811865475,0.7071067811865475),(-0.7071067811865475,-0.7071067811865475)|<(1,1),1.4142135623730951>|((0,0),(0,2),(2,2),(2,0))|(3,3),(0,0)
```

The conversion functions turn one shape into another. `box` of a circle is the largest square inside it, and `circle` of a box is the smallest circle around it, with the box's centre and half its diagonal as the radius. `polygon` of a box lists its four corners. `bound_box` is the smallest box holding two boxes.

## The nearest points, from an index

```console runnable
$ psql -q -c "CREATE TABLE places (id int, p point)" -c "INSERT INTO places SELECT x * 316 + y, point(x, y) FROM generate_series(0,315) x, generate_series(0,315) y" -c "CREATE INDEX places_p ON places USING gist (p)" -c "VACUUM ANALYZE places"

$ psql -tAc "SELECT count(*) FROM places"
99856

$ psql -c "EXPLAIN (COSTS OFF) SELECT id, p FROM places ORDER BY p <-> point '(100.3,200.6)' LIMIT 3"
                    QUERY PLAN                    
--------------------------------------------------
 Limit
   ->  Index Scan using places_p on places
         Order By: (p <-> '(100.3,200.6)'::point)
(3 rows)

$ psql -tAc "SELECT id, p, round((p <-> point '(100.3,200.6)')::numeric, 3) FROM places ORDER BY p <-> point '(100.3,200.6)' LIMIT 3"
31801|(100,201)|0.500
31800|(100,200)|0.671
32117|(101,201)|0.806
```

A grid of almost a hundred thousand points, one on every whole-numbered position, with a GiST index. The query asks for the three points nearest to `(100.3,200.6)`, written as an `ORDER BY` on the distance with a `LIMIT`. The plan has no sort: the Order By line inside the index scan means the GiST index hands the points back nearest first, and the scan stops after three. This is a nearest-neighbour search, and it costs the same whether the table has a hundred rows or a hundred million.

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT count(*) FROM places WHERE p <@ box '(0,0),(9,9)'"
                   QUERY PLAN                   
------------------------------------------------
 Aggregate
   ->  Index Only Scan using places_p on places
         Index Cond: (p <@ '(9,9),(0,0)'::box)
(3 rows)

$ psql -tAc "SELECT count(*) FROM places WHERE p <@ box '(0,0),(9,9)'"
100

$ psql -c "EXPLAIN (COSTS OFF) SELECT count(*) FROM places WHERE p <@ circle '<(100,100),2>'"
                     QUERY PLAN                     
----------------------------------------------------
 Aggregate
   ->  Index Only Scan using places_p on places
         Index Cond: (p <@ '<(100,100),2>'::circle)
(3 rows)

$ psql -tAc "SELECT count(*) FROM places WHERE p <@ circle '<(100,100),2>'"
13
```

The same index answers which points are inside a box, a hundred of them from `(0,0)` to `(9,9)` since the edges count, and which are inside a circle, the thirteen grid points within two units of `(100,100)`. The box in the plan is written with its corners reordered, as every box is.

```console runnable
$ psql -q -c "CREATE TABLE shapes (b box)"

$ psql -c "CREATE INDEX shapes_b ON shapes (b)"
ERROR:  data type box has no default operator class for access method "btree"
HINT:  You must specify an operator class for the index or define a default operator class for the data type.
```

There is no B-tree for geometric types, because shapes on a plane have no single order that a sorted index could follow. A geometric column is indexed with GiST, or with SP-GiST, which also has a class for points.

## Where the flat plane ends

```console runnable
$ psql -tAc "SELECT point(2.3522, 48.8566) <-> point(-0.1276, 51.5072)"
3.629750459742375
```

Store a longitude and latitude in a point and the distance from Paris to London comes out as three and a half. That is a distance in degrees on a flat plane, and it means nothing: a degree of longitude is a different length at every latitude, and the earth is not flat. The built-in types are the wrong tool for anything on a map.

```console runnable
$ psql -q -c "SET client_min_messages = warning" -c "CREATE EXTENSION IF NOT EXISTS earthdistance CASCADE"

$ psql -tAc "SELECT round((point(2.3522, 48.8566) <@> point(-0.1276, 51.5072))::numeric, 1), round(((point(2.3522, 48.8566) <@> point(-0.1276, 51.5072)) * 1.609344)::numeric, 1)"
213.5|343.5

$ psql -tAc "SELECT round(earth_distance(ll_to_earth(48.8566, 2.3522), ll_to_earth(51.5072, -0.1276))::numeric), round(earth()::numeric)"
343916|6378168

$ psql -tAc "SELECT round((point(48.8566, 2.3522) <@> point(51.5072, -0.1276))::numeric, 1)"
250.8
```

The `earthdistance` module that ships with PostgreSQL measures on a sphere. `CASCADE` installs the `cube` module it needs, and the `SET` keeps the notices quiet whether or not the modules were there already. Its `<@>` operator takes two points as longitude and latitude and returns statute miles, 213.5, which is 343.5 kilometres. `earth_distance` over `ll_to_earth` gives metres, using a sphere whose radius `earth()` reports.

Two things make this a stopgap rather than the answer. The argument order differs between the two forms, `<@>` wanting longitude first and `ll_to_earth` latitude first, and the last query shows what swapping them costs: a plausible 250.8 miles, with no error. And a sphere is only an approximation of the earth.

For real geographic data, the extension to use is PostGIS. It adds `geometry` and `geography` types that carry a spatial reference system, so every value knows whether its numbers are degrees on an ellipsoid or metres in a projection, along with distance on the earth's true shape, transformations between projections, and the standard `ST_` functions that MySQL and every other GIS also speak. It is not installed on this machine, and nothing in this lesson needs it; the built-in types are for the flat problems they fit.

## The other two engines

```console runnable
$ sqlite3 ":memory:" "CREATE VIRTUAL TABLE r USING rtree(id, minx, maxx, miny, maxy); INSERT INTO r VALUES (1, 0, 2, 0, 2), (2, 5, 6, 5, 6); SELECT id FROM r WHERE minx <= 1 AND maxx >= 1 AND miny <= 1 AND maxy >= 1;"
1
```

SQLite has no geometric types. Its R*Tree module is a virtual table of bounding boxes, each given as a minimum and maximum on every axis, and it answers which boxes contain or overlap a region, here which box contains the point `(1,1)`. Anything more is arithmetic in the query or in the application.

```console runnable
$ mysql learner -N -B -e "SELECT ST_AsText(POINT(1,2)), ST_Distance(POINT(0,0), POINT(3,4)), ST_Contains(ST_GeomFromText('POLYGON((0 0,4 0,4 4,0 4,0 0))'), POINT(2,2)), ROUND(ST_Distance_Sphere(POINT(2.3522,48.8566), POINT(-0.1276,51.5072)))"
POINT(1 2)	5	1	343529

$ mysql learner -N -B -e "SELECT ST_SRID(POINT(1,2)), ST_AsText(ST_GeomFromText('POINT(48.8566 2.3522)', 4326)), ROUND(ST_Distance(ST_GeomFromText('POINT(48.8566 2.3522)', 4326), ST_GeomFromText('POINT(51.5072 -0.1276)', 4326)))"
0	POINT(48.8566 2.3522)	343899
```

MySQL has spatial types of the PostGIS kind built in, with the `ST_` functions and well-known text such as `POLYGON((0 0,4 0,4 4,0 4,0 0))`. A plain `POINT` has reference system 0, a flat plane, so the distance from the origin to `(3,4)` is five. `ST_Distance_Sphere` gives metres on a sphere, about 343.5 kilometres. A geometry in reference system 4326, the latitude and longitude of GPS, gets the distance on the ellipsoid instead, 343.9 kilometres. Note the order in that query: for system 4326 MySQL reads the first number as latitude, the opposite of its plain `POINT(x, y)`, which is the same trap as `earthdistance` in a different place.

```quiz
id: geo-box-equals-area
question: Two boxes of the same size sit in different places. What do = and ~= say about them?
options:
  - text: = is true, because for boxes it compares areas, and ~= is false, because they are not the same box
    correct: true
  - Both are false, because the boxes are in different places
  - Both are true, because the boxes have the same size
  - = is false and ~= is true, because ~= is the fuzzy comparison
explain: ~= is the same-as operator for geometric types. The = on boxes compares areas, so it says nothing about where a box is.
```

```quiz
id: geo-point-group
question: Why does GROUP BY on a point column fail?
options:
  - text: The point type has no equality operator, and grouping needs one
    correct: true
  - Because points are floats, which cannot be grouped
  - Because a point needs a GiST index before it can be grouped
  - Because GROUP BY needs a B-tree operator class, which points lack
explain: Only ~= exists for points. Grouping by p[0] and p[1], or by the point cast to text, works, and so does keeping the coordinates in two numeric columns.
```

```quiz
id: geo-knn
question: Which query shape lets a GiST index return the nearest points without sorting the whole table?
options:
  - text: ORDER BY p <-> some_point LIMIT k
    correct: true
  - WHERE p <-> some_point < radius, with no ORDER BY
  - ORDER BY p[0], p[1] LIMIT k
  - A B-tree index on the point column with ORDER BY p
explain: The distance in ORDER BY is the form the index can produce in order, which the plan shows as an Order By line inside the index scan. A point column cannot have a B-tree index at all.
```

```quiz
id: geo-lonlat
question: A point holds a longitude and a latitude. What does the <-> operator between two such points return?
options:
  - text: A distance in degrees on a flat plane, which is not a distance on the earth
    correct: true
  - The distance in kilometres along the earth's surface
  - The distance in miles, as earthdistance computes it
  - An error, because the point has no coordinate system
explain: The built-in types have no units and no curvature. earthdistance gives a distance on a sphere, and PostGIS a distance on the earth's true shape with a coordinate system recorded in every value.
```

```mistakes
- **Comparing boxes with =.** It compares areas; ~= asks whether two boxes are the same.
- **Grouping or deduplicating a point column.** A point has no equality; group by p[0] and p[1], or by the text form.
- **Calling area on a polygon.** It does not exist; take the area of path(polygon).
- **Expecting exact comparisons.** The geometric operators treat differences below a millionth as zero.
- **Sorting by distance without an index.** ORDER BY p <-> x LIMIT k needs a GiST index to avoid reading every row.
- **Indexing a geometric column with a B-tree.** There is no B-tree class for them; use GiST or SP-GiST.
- **Storing longitude and latitude in a point and measuring with <->.** The answer is in degrees on a plane; use earthdistance or PostGIS.
- **Swapping latitude and longitude.** earthdistance and MySQL system 4326 each expect one order, and the wrong one returns a plausible number.
```

## Practice

```task
id: geometry-the-shapes-and-their-measures
title: The shapes, and their measures
goal: |
  The button below empties the working folder.

  Write four files, as bare lines with no headers:

  - `kinds.txt`: seven lines, the name and length in bytes of each of the seven geometric types from `pg_type`, pipe separated, in name order.
  - `lengths.txt`: one line, pipe separated, the distance from `(0,0)` to `(3,4)`, the length of the segment between them by function and by operator, and the lengths of the open path and the closed path through `(0,0)`, `(3,4)` and `(3,0)`.
  - `box.txt`: one line, pipe separated, the area, width, height, centre by function and by operator, and diagonal of the box with corners `(0,0)` and `(4,3)`.
  - `areas.txt`: one line, pipe separated, the area of the square polygon with corners `(0,0)`, `(4,0)`, `(4,4)` and `(0,4)`, whether the area of the open path above is null, and the area of the closed one.
folder: /home/learner/lab/more-data-types/geo-measures
setup: |
  mkdir -p /home/learner/lab/more-data-types/geo-measures
  rm -f /home/learner/lab/more-data-types/geo-measures/*.txt
hints:
  - 'The seven names are point, line, lseg, box, path, polygon and circle.'
  - 'Square brackets make an open path and parentheses a closed one.'
  - 'area has no polygon form, but a polygon converts to a closed path with path().'
checks:
  - name: Seven types and their sizes
    run: cd /home/learner/lab/more-data-types/geo-measures && test -s kinds.txt && cat kinds.txt
    expect: |
      box|32
      circle|24
      line|24
      lseg|32
      path|-1
      point|16
      polygon|-1
  - name: Five lengths, and the way back
    run: cd /home/learner/lab/more-data-types/geo-measures && test -s lengths.txt && cat lengths.txt
    expect: "5|5|5|9|12"
  - name: One box, six answers
    run: cd /home/learner/lab/more-data-types/geo-measures && test -s box.txt && cat box.txt
    expect: "12|4|3|(2,1.5)|(2,1.5)|[(4,3),(0,0)]"
  - name: The polygon measured as a path
    run: cd /home/learner/lab/more-data-types/geo-measures && test -s areas.txt && cat areas.txt
    expect: "16|t|6"
solution: |
  cd ~/lab/more-data-types/geo-measures
  psql -tAc "SELECT typname, typlen FROM pg_type WHERE typname IN ('point','line','lseg','box','path','polygon','circle') ORDER BY typname" > kinds.txt
  psql -tAc "SELECT point '(0,0)' <-> point '(3,4)', length(lseg '[(0,0),(3,4)]'), @-@ lseg '[(0,0),(3,4)]', length(path '[(0,0),(3,4),(3,0)]'), length(path '((0,0),(3,4),(3,0))')" > lengths.txt
  psql -tAc "SELECT area(box '(0,0),(4,3)'), width(box '(0,0),(4,3)'), height(box '(0,0),(4,3)'), center(box '(0,0),(4,3)'), @@ box '(0,0),(4,3)', diagonal(box '(0,0),(4,3)')" > box.txt
  psql -tAc "SELECT area(path(polygon '((0,0),(4,0),(4,4),(0,4))')), area(path '[(0,0),(3,4),(3,0)]') IS NULL, area(path '((0,0),(3,4),(3,0))')" > areas.txt
  cat kinds.txt lengths.txt box.txt areas.txt
```

```task
id: geometry-equal-the-same-and-close
title: Equal, the same, and close enough
goal: |
  The button below empties the working folder.

  Write four files, as bare lines with no headers:

  - `boxes.txt`: one line, pipe separated, whether the boxes `(0,0),(2,2)` and `(1,1),(3,3)` are equal, whether they are the same, whether `(0,0),(2,2)` is the same as `(2,2),(0,0)`, and whether the point `(1,1)` is the same as itself.
  - `nogroup.txt`: one line, the count of lines saying no equality operator could be identified, from grouping two copies of the point `(1,1)` by the point.
  - `grouped.txt`: the points `(1,1)`, `(1,1)` and `(2,1)` grouped by their coordinates, one line per group, pipe separated, x, y and the count, ordered by x.
  - `fuzzy.txt`: one line, pipe separated, whether `(0,0)` is the same as `(0.0000001,0)`, whether it is the same as `(0.001,0)`, and the distance from `(0,0)` to `(0.0000001,0)`.
folder: /home/learner/lab/more-data-types/geo-equality
setup: |
  mkdir -p /home/learner/lab/more-data-types/geo-equality
  rm -f /home/learner/lab/more-data-types/geo-equality/*.txt
hints:
  - 'The same-as operator for geometric types is ~=.'
  - 'A VALUES list with an alias such as v(p) gives a column to group by.'
  - 'p[0] is the x coordinate of a point and p[1] the y.'
checks:
  - name: Equal areas are not the same box
    run: cd /home/learner/lab/more-data-types/geo-equality && test -s boxes.txt && cat boxes.txt
    expect: "t|f|t|t"
  - name: A point cannot be grouped by itself
    run: cd /home/learner/lab/more-data-types/geo-equality && test -s nogroup.txt && cat nogroup.txt
    expect: "1"
  - name: Its coordinates can
    run: cd /home/learner/lab/more-data-types/geo-equality && test -s grouped.txt && cat grouped.txt
    expect: |
      1|1|2
      2|1|1
  - name: A ten-millionth is nothing, a thousandth is something
    run: cd /home/learner/lab/more-data-types/geo-equality && test -s fuzzy.txt && cat fuzzy.txt
    expect: "t|f|1e-07"
solution: |
  cd ~/lab/more-data-types/geo-equality
  psql -tAc "SELECT box '(0,0),(2,2)' = box '(1,1),(3,3)', box '(0,0),(2,2)' ~= box '(1,1),(3,3)', box '(0,0),(2,2)' ~= box '(2,2),(0,0)', point '(1,1)' ~= point '(1,1)'" > boxes.txt
  psql -tAc "SELECT p, count(*) FROM (VALUES (point '(1,1)'), (point '(1,1)')) v(p) GROUP BY p" 2>&1 | grep -c 'could not identify an equality operator' > nogroup.txt
  psql -tAc "SELECT p[0], p[1], count(*) FROM (VALUES (point '(1,1)'), (point '(1,1)'), (point '(2,1)')) v(p) GROUP BY p[0], p[1] ORDER BY 1" > grouped.txt
  psql -tAc "SELECT point '(0,0)' ~= point '(0.0000001,0)', point '(0,0)' ~= point '(0.001,0)', point '(0,0)' <-> point '(0.0000001,0)'" > fuzzy.txt
  cat boxes.txt nogroup.txt grouped.txt fuzzy.txt
```

```task
id: geometry-the-nearest-three
title: The nearest three
goal: |
  The button below empties the working folder, drops the table if it is there, and creates `places (id int, p point)` holding a point at every whole-numbered position from `(0,0)` to `(315,315)`, with `id` equal to `x * 316 + y`. It has no index.

  Create a GiST index named `places_p` on the point column, then write four files, as bare lines with no headers:

  - `plan.txt`: one line, the count of lines mentioning `Index Scan using places_p` in the plan for the three points nearest to `(100.3,200.6)`.
  - `nearest.txt`: three lines, nearest first, pipe separated, the id, the point, and the distance to `(100.3,200.6)` rounded to three places.
  - `inbox.txt`: one line, the number of points inside the box with corners `(0,0)` and `(9,9)`.
  - `incircle.txt`: one line, the number of points inside the circle of radius 2 around `(100,100)`.
folder: /home/learner/lab/more-data-types/geo-nearest
setup: |
  mkdir -p /home/learner/lab/more-data-types/geo-nearest
  rm -f /home/learner/lab/more-data-types/geo-nearest/*.txt
  psql -q -c "DROP TABLE IF EXISTS places CASCADE" \
    -c "CREATE TABLE places (id int, p point)" \
    -c "INSERT INTO places SELECT x * 316 + y, point(x, y) FROM generate_series(0,315) x, generate_series(0,315) y" \
    -c "VACUUM ANALYZE places"
hints:
  - 'The nearest points are an ORDER BY on the distance operator with a LIMIT.'
  - 'Run VACUUM ANALYZE after creating the index so the planner knows the table well.'
  - 'Cast the distance to numeric before rounding it to three places.'
checks:
  - name: The index returned the points in order
    run: cd /home/learner/lab/more-data-types/geo-nearest && test -s plan.txt && cat plan.txt
    expect: "1"
  - name: The nearest three, nearest first
    run: cd /home/learner/lab/more-data-types/geo-nearest && test -s nearest.txt && cat nearest.txt
    expect: |
      31801|(100,201)|0.500
      31800|(100,200)|0.671
      32117|(101,201)|0.806
  - name: A hundred points in the box, edges included
    run: cd /home/learner/lab/more-data-types/geo-nearest && test -s inbox.txt && cat inbox.txt
    expect: "100"
  - name: Thirteen points within two units
    run: cd /home/learner/lab/more-data-types/geo-nearest && test -s incircle.txt && cat incircle.txt
    expect: "13"
solution: |
  cd ~/lab/more-data-types/geo-nearest
  psql -q -c "CREATE INDEX places_p ON places USING gist (p)" -c "VACUUM ANALYZE places"
  psql -c "EXPLAIN (COSTS OFF) SELECT id, p FROM places ORDER BY p <-> point '(100.3,200.6)' LIMIT 3" | grep -c 'Index Scan using places_p' > plan.txt
  psql -tAc "SELECT id, p, round((p <-> point '(100.3,200.6)')::numeric, 3) FROM places ORDER BY p <-> point '(100.3,200.6)' LIMIT 3" > nearest.txt
  psql -tAc "SELECT count(*) FROM places WHERE p <@ box '(0,0),(9,9)'" > inbox.txt
  psql -tAc "SELECT count(*) FROM places WHERE p <@ circle '<(100,100),2>'" > incircle.txt
  cat plan.txt nearest.txt inbox.txt incircle.txt
```
