---
id: many-to-many
title: "Many-to-many"
summary: "Students take courses and courses have students, and neither side can hold a column naming the other, so the relationship gets a table of its own. This lesson builds that table, gives it the composite key that makes it a set of pairs rather than a bag, queries it in both directions and loses nobody in either, and then puts the columns that belong to the pair where they belong. It compares the composite key against a generated one and counts what each costs in indexes, measures the index for the reverse direction that nothing creates for you, runs the delete rules from both parents, writes the questions that only a join table can answer - everybody in both of these, everybody in all of them, these but not those - and ends with a table linked to itself and a link between three tables."
minutes: 50
objectives:
  - Build the table in the middle with a composite key and both foreign keys
  - Query the relationship from either side without losing the rows that have no match
  - Put a column that describes the pair on the pair, and constrain it there
  - Compare a composite key against a generated key plus a unique constraint
  - Create the index the other direction needs, and read the plan that proves it
  - Choose a delete rule for each of the two parents, and say what the link is worth
  - Write the all-of-these and none-of-those questions over a join table
  - Model a relationship from a table to itself, and keep the pair in one order
  - Decide whether a three-way link is one relationship or three
sources:
  - title: "PostgreSQL constraints"
    url: https://www.postgresql.org/docs/18/ddl-constraints.html
  - title: "PostgreSQL WITH queries"
    url: https://www.postgresql.org/docs/18/queries-with.html
resources:
  - kind: reference
    title: "MySQL foreign keys and indexes"
    url: https://dev.mysql.com/doc/refman/8.4/en/create-table-foreign-keys.html
  - kind: reference
    title: "SQLite WITHOUT ROWID tables"
    url: https://www.sqlite.org/withoutrowid.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

A student takes several courses and a course has several students. Neither side can hold the link: a column holds one value, and both sides need many. So the relationship gets a table of its own, holding one row per pair, and the two original tables do not change at all.

That table has several names - join table, link table, junction table, associative entity - and one job: to say which pairs exist. Everything interesting about it follows from two decisions. What is its key, which decides whether a pair can appear twice. And what happens when a parent on either side is deleted, which you now have to answer twice rather than once.

It is also the shape that answers the questions people actually ask. Who is in both of these. Who is in all of them. Who is in this one and not that one. Those are awkward in English and short in SQL, and the second half of this lesson writes them.

Start clean.

## The table in the middle

Two tables with keys of their own, then the table that links them.

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS mm_enrol, mm_e2, mm_pre, mm_friend, mm_three, mm_big_e, mm_big_s, mm_big_c, mm_rooms, mm_students, mm_courses"
$ psql -c "CREATE TABLE mm_students (student_id bigint generated always as identity primary key, name text not null)"
CREATE TABLE
$ psql -c "CREATE TABLE mm_courses (code text primary key, title text not null)"
CREATE TABLE
$ psql -c "INSERT INTO mm_students (name) VALUES ('ada'), ('bob'), ('cyd'), ('dee'), ('eli')"
INSERT 0 5
$ psql -c "INSERT INTO mm_courses VALUES ('sql', 'Databases'), ('net', 'Networking'), ('art', 'Drawing')"
INSERT 0 3
$ psql -c "CREATE TABLE mm_enrol (student_id bigint not null references mm_students, code text not null references mm_courses, primary key (student_id, code))"
CREATE TABLE
```


The courses are keyed on a short text code, deliberately, so the join table carries something readable; the students are keyed on a generated number. Read the link table's description.

```console runnable
$ psql -c "\d mm_enrol"
               Table "public.mm_enrol"
   Column   |  Type  | Collation | Nullable | Default
------------+--------+-----------+----------+---------
 student_id | bigint |           | not null |
 code       | text   |           | not null |
Indexes:
    "mm_enrol_pkey" PRIMARY KEY, btree (student_id, code)
Foreign-key constraints:
    "mm_enrol_code_fkey" FOREIGN KEY (code) REFERENCES mm_courses(code)
    "mm_enrol_student_id_fkey" FOREIGN KEY (student_id) REFERENCES mm_students(student_id)
```


Three things to notice. The primary key spans both columns, so a pair can appear at most once - that is what makes this a set of pairs rather than a list of them. Both columns are `not null`, which a key column has to be anyway, and here it matters twice over: a link to nothing is not a link. And there are two foreign keys, one per parent, each pointing at that parent's own key.

Fill it in. Ada takes three courses, bob takes two, cyd and dee take one each, and eli takes nothing.

```console runnable
$ psql -c "INSERT INTO mm_enrol VALUES (1, 'sql'), (1, 'net'), (1, 'art'), (2, 'sql'), (2, 'net'), (3, 'sql'), (4, 'sql')"
INSERT 0 7
```


Both foreign keys hold.

```console runnable
$ psql -c "INSERT INTO mm_enrol VALUES (1, 'bogus')" 2>&1 | head -2
ERROR:  insert or update on table "mm_enrol" violates foreign key constraint "mm_enrol_code_fkey"
DETAIL:  Key (code)=(bogus) is not present in table "mm_courses".
```


And the composite key refuses the pair that is already there, printing both columns of it.

```console runnable
$ psql -c "INSERT INTO mm_enrol VALUES (1, 'sql')" 2>&1 | head -2
ERROR:  duplicate key value violates unique constraint "mm_enrol_pkey"
DETAIL:  Key (student_id, code)=(1, sql) already exists.
```


That refusal is the whole value of the composite key. Without it, enrolling twice would be a legal thing to record, and every count of enrolments in the system would be a count of inserts rather than a count of students.

```console runnable
$ psql -tA -F '|' -c "select count(*) as links, count(distinct student_id) as students, count(distinct code) as courses from mm_enrol"
7|4|3
```


Seven links over four students and three courses. The three numbers are worth reading together, because the shape of a many-to-many relationship is entirely in how far the first is from the product of the others.

## Both directions

Add a course nobody has taken, so there is something to lose in each direction.

```console runnable
$ psql -c "INSERT INTO mm_courses VALUES ('mus', 'Music')"
INSERT 0 1
```


Now the question from the student's side.

```console runnable
$ psql -tA -F '|' -c "select s.name, count(e.code), coalesce(string_agg(e.code, ',' order by e.code), '') from mm_students s left join mm_enrol e using (student_id) group by s.student_id, s.name order by s.name"
ada|3|art,net,sql
bob|2|net,sql
cyd|1|sql
dee|1|sql
eli|0|
```


A left join from the students, through the link table, grouped per student. Eli is there with a zero and an empty list, which is the point of the left join; `count(e.code)` counts the link rows and ignores the null one the left join invents, and `string_agg` collapses the codes into one field. [[grouping-and-aggregates]] covers the aggregates, including the `order by` inside one.

The question from the course's side is the same query with the tables swapped.

```console runnable
$ psql -tA -F '|' -c "select c.code, count(e.student_id), coalesce(string_agg(s.name, ',' order by s.name), '') from mm_courses c left join mm_enrol e using (code) left join mm_students s using (student_id) group by c.code order by c.code"
art|1|ada
mus|0|
net|2|ada,bob
sql|4|ada,bob,cyd,dee
```


Music has nobody, and the second left join is needed to reach the students' names at all - a left join followed by an inner join would have thrown the empty course away again. Note that the relationship is completely symmetric here: nothing in the schema prefers one direction, and nothing in these two queries does either.

The full three-table join is what you write when you want the pairs themselves.

```console runnable
$ psql -c "select s.name, c.title from mm_students s join mm_enrol e using (student_id) join mm_courses c using (code) order by s.name, c.title"
 name |   title
------+------------
 ada  | Databases
 ada  | Drawing
 ada  | Networking
 bob  | Databases
 bob  | Networking
 cyd  | Databases
 dee  | Databases
(7 rows)
$ psql -c "EXPLAIN (COSTS OFF) select s.name, c.title from mm_students s join mm_enrol e using (student_id) join mm_courses c using (code)"
                    QUERY PLAN
--------------------------------------------------
 Hash Join
   Hash Cond: (e.code = c.code)
   ->  Hash Join
         Hash Cond: (e.student_id = s.student_id)
         ->  Seq Scan on mm_enrol e
         ->  Hash
               ->  Seq Scan on mm_students s
   ->  Hash
         ->  Seq Scan on mm_courses c
(9 rows)
```


Seven rows, one per pair, with a column from each parent. The plan is two hash joins stacked - the link table scanned once, each parent hashed - which is the plan to expect on small tables. [[joins]] has the shapes; [[explain-and-the-planner]] reads them.

Each side has an empty case, and both are found the same way.

```console runnable
$ psql -c "select name from mm_students s where not exists (select 1 from mm_enrol e where e.student_id = s.student_id)"
 name
------
 eli
(1 row)
$ psql -c "select code from mm_courses c where not exists (select 1 from mm_enrol e where e.code = c.code)"
 code
------
 mus
(1 row)
```


And the three numbers that describe the whole relationship.

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from mm_students) as students, (select count(*) from mm_courses) as courses, (select count(*) from mm_students) * (select count(*) from mm_courses) as pairs, (select count(*) from mm_enrol) as links"
5|4|20|7
```


Twenty pairs are possible, seven exist. That ratio is what the join table buys you: the alternative shapes - a column per course on the student, or a list of codes in one field - pay for all twenty, or lose the ability to say anything about a pair.

## Facts about the pair

Here is the thing a join table can do that no other arrangement can. A date of enrolment is not a fact about the student and not a fact about the course; it is a fact about the pair. So it goes on the pair.

```console runnable
$ psql -c "ALTER TABLE mm_enrol ADD COLUMN enrolled_on date not null default '2026-09-01', ADD COLUMN grade int"
ALTER TABLE
$ psql -c "\d mm_enrol"
                      Table "public.mm_enrol"
   Column    |  Type   | Collation | Nullable |      Default
-------------+---------+-----------+----------+--------------------
 student_id  | bigint  |           | not null |
 code        | text    |           | not null |
 enrolled_on | date    |           | not null | '2026-09-01'::date
 grade       | integer |           |          |
Indexes:
    "mm_enrol_pkey" PRIMARY KEY, btree (student_id, code)
Foreign-key constraints:
    "mm_enrol_code_fkey" FOREIGN KEY (code) REFERENCES mm_courses(code)
    "mm_enrol_student_id_fkey" FOREIGN KEY (student_id) REFERENCES mm_students(student_id)
```


Two more columns on the link table, and `\d` shows them beside the key. There is nowhere else for either of them to live: a date column on the student would be the date of which enrolment, and a date column on the course would be whose.

```console runnable
$ psql -c "UPDATE mm_enrol SET grade = 72 WHERE (student_id, code) = (1, 'sql')" -c "UPDATE mm_enrol SET grade = 55 WHERE (student_id, code) = (2, 'sql')"
UPDATE 1
UPDATE 1
```


Both updates found their row by comparing the whole key at once. `(student_id, code) = (1, 'sql')` is a row constructor compared against another, which is exactly equivalent to two conditions joined by `and`, and reads better when the key has two or three columns.

```console runnable
$ psql -c "select code, count(grade) as graded, round(avg(grade), 1) as mean from mm_enrol group by code order by code"
 code | graded | mean
------+--------+------
 art  |      0 |
 net  |      0 |
 sql  |      2 | 63.5
(3 rows)
```


Aggregates over the link table are aggregates over the pairs, so the average grade per course falls out without touching either parent. The courses with no grades report a count of zero and a null mean, because the average of no rows is null rather than zero.

A column on the link gets constrained on the link, like any other.

```console runnable
$ psql -c "ALTER TABLE mm_enrol ADD CONSTRAINT mm_grade_range CHECK (grade IS NULL OR grade BETWEEN 0 AND 100)"
ALTER TABLE
$ psql -c "UPDATE mm_enrol SET grade = 120 WHERE (student_id, code) = (1, 'net')" 2>&1 | head -3
ERROR:  new row for relation "mm_enrol" violates check constraint "mm_grade_range"
DETAIL:  Failing row contains (1, net, 2026-09-01, 120).
```


A check constraint on the pair, and the refusal printing the whole failing row - key, date and the grade that was out of range. [[constraints]] covers the forms; the point here is that the link table is an ordinary table and gets ordinary constraints, defaults and indexes.

## The key of the table in the middle

The composite key is one of two reasonable designs. The other gives the link table a generated key of its own, which is what most frameworks will do for you by default.

```console runnable
$ psql -c "CREATE TABLE mm_e2 (enrol_id bigint generated always as identity primary key, student_id bigint not null references mm_students, code text not null references mm_courses)"
CREATE TABLE
$ psql -c "INSERT INTO mm_e2 (student_id, code) SELECT student_id, code FROM mm_enrol"
INSERT 0 7
$ psql -c "INSERT INTO mm_e2 (student_id, code) VALUES (1, 'sql')"
INSERT 0 1
```


Seven rows copied over, and then an eighth that is a duplicate of one of them - and it was accepted, because the key of this table is the generated number and nothing says anything about the pair.

```console runnable
$ psql -tA -F '|' -c "select student_id, code, count(*) from mm_e2 group by student_id, code having count(*) > 1"
1|sql|2
```


There it is: ada enrolled in sql twice. This is the whole cost of the surrogate key on a join table. The key no longer means anything about the data, so the thing you actually wanted guaranteed has to be declared separately.

```console runnable
$ psql -c "ALTER TABLE mm_e2 ADD CONSTRAINT mm_e2_pair UNIQUE (student_id, code)" 2>&1 | head -3
ERROR:  could not create unique index "mm_e2_pair"
DETAIL:  Key (student_id, code)=(1, sql) is duplicated.
```


And the duplicate has to be cleaned up before the constraint can be created, which is the other half of the cost - the constraint usually gets added after the duplicates have already arrived.

```console runnable
$ psql -c "DELETE FROM mm_e2 WHERE enrol_id = 8" -c "ALTER TABLE mm_e2 ADD CONSTRAINT mm_e2_pair UNIQUE (student_id, code)"
DELETE 1
ALTER TABLE
```


Now count what each shape costs.

```console runnable
$ psql -tA -F '|' -c "select tablename, count(*) as indexes from pg_indexes where tablename in ('mm_enrol', 'mm_e2') group by tablename order by tablename"
mm_e2|2
mm_enrol|1
$ psql -tA -F '|' -c "select indexname, indexdef from pg_indexes where tablename = 'mm_e2' order by indexname"
mm_e2_pair|CREATE UNIQUE INDEX mm_e2_pair ON public.mm_e2 USING btree (student_id, code)
mm_e2_pkey|CREATE UNIQUE INDEX mm_e2_pkey ON public.mm_e2 USING btree (enrol_id)
```


The composite-key table has one index and it is the key. The surrogate-key table has two: one for the generated key, which nothing queries, and one for the pair, which is the index the composite key already was. So the surrogate key costs an extra index, an extra column in every row, and a uniqueness rule that has to be remembered - and buys you one thing, which is a short stable name for a link row that something else might want to reference. If nothing references your links, prefer the composite key.

## The index for the other direction

The composite key indexes the pair in one order, and that order is not symmetric. Build something large enough to show it.

```console runnable
$ psql -c "CREATE TABLE mm_big_s (student_id int primary key)" -c "CREATE TABLE mm_big_c (code int primary key)" -c "CREATE TABLE mm_big_e (student_id int not null references mm_big_s, code int not null references mm_big_c, primary key (student_id, code))"
CREATE TABLE
CREATE TABLE
CREATE TABLE
$ psql -c "INSERT INTO mm_big_s SELECT g FROM generate_series(1, 20000) g" -c "INSERT INTO mm_big_c SELECT g FROM generate_series(1, 50) g"
INSERT 0 20000
INSERT 0 50
$ psql -c "INSERT INTO mm_big_e SELECT g, 1 + (g + k) % 50 FROM generate_series(1, 20000) g, generate_series(1, 5) k"
INSERT 0 100000
```


Twenty thousand students, fifty courses, a hundred thousand links - five courses per student.

```console runnable
$ psql -q -c "ANALYZE mm_big_e" -c "EXPLAIN (COSTS OFF) select code from mm_big_e where student_id = 77"
                QUERY PLAN
------------------------------------------
 Bitmap Heap Scan on mm_big_e
   Recheck Cond: (student_id = 77)
   ->  Bitmap Index Scan on mm_big_e_pkey
         Index Cond: (student_id = 77)
(4 rows)
```


A query by student uses the primary key, as you would expect: the leading column of the index is the student.

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) select student_id from mm_big_e where code = 7"
      QUERY PLAN
----------------------
 Seq Scan on mm_big_e
   Filter: (code = 7)
(2 rows)
```


A query by course scans the whole table. The index on `(student_id, code)` is no help, because a btree can only be entered from the left, and `code` is the second column. [[indexes]] covers that rule and the cases where it bends.

So the other direction needs an index of its own.

```console runnable
$ psql -c "CREATE INDEX mm_big_e_rev ON mm_big_e (code, student_id)"
CREATE INDEX
$ psql -q -c "ANALYZE mm_big_e" -c "EXPLAIN (COSTS OFF) select student_id from mm_big_e where code = 7"
               QUERY PLAN
-----------------------------------------
 Bitmap Heap Scan on mm_big_e
   Recheck Cond: (code = 7)
   ->  Bitmap Index Scan on mm_big_e_rev
         Index Cond: (code = 7)
(4 rows)
```


The same query, now reading the index built in the other order. This is the index nobody creates and every join table wants, and the rule is simple: if you query a join table in both directions, index it in both directions.

```console runnable
$ psql -tA -F '|' -c "select pg_size_pretty(pg_relation_size('mm_big_e')), pg_size_pretty(pg_relation_size('mm_big_e_pkey')), pg_size_pretty(pg_relation_size('mm_big_e_rev'))"
3544 kB|3080 kB|2208 kB
$ psql -tA -F '|' -c "select count(*) as links, count(distinct student_id) as students from mm_big_e where code = 7"
2000|2000
```


The two indexes together are larger than the table, which is normal for a join table - the table is nothing but keys, so an index over its columns is nearly a copy of it. Two thousand links for one course, each a different student. [[physical-storage]] explains why the index on the pair in the reverse order comes out smaller than the primary key's.

## What a delete means here

A join table has two parents, so the question of what a delete does has to be answered twice. Take the surrogate copy away first, because a second table referencing the same parents would block every delete below for its own reasons.

```console runnable
$ psql -c "DROP TABLE mm_e2"
DROP TABLE
$ psql -tA -F '|' -c "select conname, pg_get_constraintdef(oid) from pg_constraint where conrelid = 'mm_enrol'::regclass and contype = 'f' order by conname"
mm_enrol_code_fkey|FOREIGN KEY (code) REFERENCES mm_courses(code)
mm_enrol_student_id_fkey|FOREIGN KEY (student_id) REFERENCES mm_students(student_id)
```


Both foreign keys were declared with nothing after them, so both refuse.

```console runnable
$ psql -c "DELETE FROM mm_students WHERE name = 'dee'" 2>&1 | head -2
ERROR:  update or delete on table "mm_students" violates foreign key constraint "mm_enrol_student_id_fkey" on table "mm_enrol"
DETAIL:  Key (student_id)=(4) is still referenced from table "mm_enrol".
```


Now here is the judgement. A row of a pure join table carries no information beyond the fact of the pair, so deleting the parent should delete the link - the link cannot mean anything without both of its parents. Declare that on both sides.

```console runnable
$ psql -c "ALTER TABLE mm_enrol DROP CONSTRAINT mm_enrol_student_id_fkey, ADD CONSTRAINT mm_enrol_student_fk FOREIGN KEY (student_id) REFERENCES mm_students ON DELETE CASCADE" -c "ALTER TABLE mm_enrol DROP CONSTRAINT mm_enrol_code_fkey, ADD CONSTRAINT mm_enrol_code_fk FOREIGN KEY (code) REFERENCES mm_courses ON DELETE CASCADE"
ALTER TABLE
ALTER TABLE
```


The constraints were named this time, because they will be altered again in a moment and a predictable name is worth more than a generated one. [[changing-a-live-schema]] covers why a foreign key cannot be altered in place and has to be dropped and added.

```console runnable
$ psql -c "DELETE FROM mm_students WHERE name = 'dee'" -c "select count(*) as links from mm_enrol"
DELETE 1
 links
-------
     6
(1 row)
```


Deleting the student took one link with it.

```console runnable
$ psql -c "DELETE FROM mm_courses WHERE code = 'net'" -c "select count(*) as links from mm_enrol"
DELETE 1
 links
-------
     4
(1 row)
```


And deleting a course took two. That is the behaviour you want from a link table - and notice that the same cascade is dangerous the moment the link stops being pure, which it already has.

```console runnable
$ psql -c "BEGIN" -c "DELETE FROM mm_courses WHERE code = 'sql'" -c "select count(*) as graded from mm_enrol where grade is not null" -c "ROLLBACK"
BEGIN
DELETE 1
 graded
--------
      0
(1 row)

ROLLBACK
```


The grades are on the link, so deleting the course deleted the grades: a transaction shows the loss and rolls it back. A link row that carries a fact of its own is a record, and records should not disappear because somebody tidied up a parent. So for that side, refuse.

```console runnable
$ psql -c "ALTER TABLE mm_enrol DROP CONSTRAINT mm_enrol_code_fk, ADD CONSTRAINT mm_enrol_code_fk FOREIGN KEY (code) REFERENCES mm_courses ON DELETE RESTRICT"
ALTER TABLE
$ psql -c "DELETE FROM mm_courses WHERE code = 'sql'" 2>&1 | head -2
ERROR:  update or delete on table "mm_courses" violates RESTRICT setting of foreign key constraint "mm_enrol_code_fk" on table "mm_enrol"
DETAIL:  Key (code)=(sql) is referenced from table "mm_enrol".
```


The refusal names the setting, which is how you tell a RESTRICT from the default in a log, and the catalog keeps a single character for each action.

```console runnable
$ psql -tA -F '|' -c "select conname, confupdtype, confdeltype from pg_constraint where conrelid = 'mm_enrol'::regclass and contype = 'f' order by conname"
mm_enrol_code_fk|a|r
mm_enrol_student_fk|a|c
```


Nothing on update and restrict on delete for the course, nothing on update and cascade on delete for the student. The two sides of a join table are allowed to disagree, and often should.

## Questions that need the middle table

Four links are left, and they are the right size for reading the answers by hand.

```console runnable
$ psql -tA -F '|' -c "select student_id, code from mm_enrol order by student_id, code"
1|art
1|sql
2|sql
3|sql
```


Ada has sql and art, bob and cyd have sql, eli has nothing. First question: everybody who takes both of two named courses.

```console runnable
$ psql -c "select s.name from mm_students s join mm_enrol e using (student_id) where e.code in ('sql', 'art') group by s.name having count(*) = 2"
 name
------
 ada
(1 row)
```


Filter the link rows down to the courses you care about, group by the student, and require the count to be the number of courses you asked for. This works because the composite key guarantees a pair cannot appear twice - without it, two rows for the same pair would pass the test. That is the uniqueness constraint earning its place in a query rather than in an error message.

Next question: everybody who takes every course. This is relational division, and the short form compares the count against the total.

```console runnable
$ psql -c "select s.name from mm_students s join mm_enrol e using (student_id) group by s.name having count(distinct e.code) = (select count(*) from mm_courses)"
 name
------
(0 rows)
```


Nobody - and that is the right answer and a trap at once. Music exists and nobody takes it, so no student can have all four. Whether that is what you meant depends on whether an unattended course should disqualify everybody.

```console runnable
$ psql -c "select s.name from mm_students s join mm_enrol e using (student_id) group by s.name having count(distinct e.code) = (select count(distinct code) from mm_enrol)"
 name
------
 ada
(1 row)
```


Counting only the courses that somebody takes gives ada, which is usually what the question meant. The honest spelling of division says so explicitly.

```console runnable
$ psql -c "select s.name from mm_students s where not exists (select 1 from mm_courses c where exists (select 1 from mm_enrol x where x.code = c.code) and not exists (select 1 from mm_enrol e where e.student_id = s.student_id and e.code = c.code))"
 name
------
 ada
(1 row)
```


There is no course that somebody takes which this student does not take - a not exists wrapped around a not exists, which is division written out in full. It is longer, and it says exactly what it means without depending on counts matching. [[subqueries-ctes-and-sets]] covers both forms.

The third question is the one people get wrong: in this and not that.

```console runnable
$ psql -c "select s.name from mm_students s join mm_enrol e using (student_id) where e.code = 'sql' and not exists (select 1 from mm_enrol x where x.student_id = s.student_id and x.code = 'art') order by s.name"
 name
------
 bob
 cyd
(2 rows)
$ psql -c "select student_id from mm_enrol where code = 'sql' except select student_id from mm_enrol where code = 'art'"
 student_id
------------
          2
          3
(2 rows)
```


Both answers are bob and cyd. The first form filters to the course you want and then excludes the students who also have the other, which is the form to use when you want columns from the student. The second subtracts one set of keys from another with `except`, which is shorter and gives you the keys alone. The wrong answer, in case you have ever written it, comes from putting both conditions on the same link row - `code = 'sql' and code <> 'art'` is every sql link, because one row is one course.

Two more that fall out of the same table.

```console runnable
$ psql -c "select s.name from mm_students s where not exists (select code from mm_enrol where student_id = s.student_id except select code from mm_enrol where student_id = 1) and not exists (select code from mm_enrol where student_id = 1 except select code from mm_enrol where student_id = s.student_id)"
 name
------
 ada
(1 row)
```


Students whose set of courses is exactly ada's: subtract each way and require both differences to be empty. Set equality has no operator in SQL, and this is how it is spelled.

```console runnable
$ psql -tA -F '|' -c "select a.student_id, b.student_id, count(*) from mm_enrol a join mm_enrol b on a.code = b.code and a.student_id < b.student_id group by a.student_id, b.student_id order by 1, 2"
1|2|1
1|3|1
2|3|1
```


The link table joined to itself on the course gives every pair of students who share one, and `a.student_id < b.student_id` keeps each pair once rather than twice. That is the beginning of every recommendation query ever written.

```console runnable
$ psql -c "select s.name, bool_or(e.code = 'sql') as takes_sql, bool_or(e.code = 'art') as takes_art from mm_students s left join mm_enrol e using (student_id) group by s.name order by s.name"
 name | takes_sql | takes_art
------+-----------+-----------
 ada  | t         | t
 bob  | t         | f
 cyd  | t         | f
 eli  |           |
(4 rows)
```


And a column per course, built with `bool_or`, for the cases where somebody wants a grid. Eli's row is two nulls rather than two falses, because the left join gave eli no link rows at all and an aggregate over no rows is null. If a grid is what you want, coalesce them.

## A table linked to itself

A course has prerequisites, which are courses. The relationship is many-to-many from a table to itself, and the link table has two foreign keys pointing at the same parent.

```console runnable
$ psql -c "CREATE TABLE mm_pre (code text not null references mm_courses, needs text not null references mm_courses, primary key (code, needs), CHECK (code <> needs))"
CREATE TABLE
$ psql -c "INSERT INTO mm_pre VALUES ('art', 'sql'), ('mus', 'art')"
INSERT 0 2
```


The check constraint is the piece that is easy to forget: nothing in the keys stops a course requiring itself.

```console runnable
$ psql -c "INSERT INTO mm_pre VALUES ('art', 'art')" 2>&1 | head -3
ERROR:  new row for relation "mm_pre" violates check constraint "mm_pre_check"
DETAIL:  Failing row contains (art, art).
```


Everything the table declares reads back out of the catalog, including the two foreign keys to the same place.

```console runnable
$ psql -tA -F '|' -c "select conname, pg_get_constraintdef(oid) from pg_constraint where conrelid = 'mm_pre'::regclass order by conname"
mm_pre_check|CHECK ((code <> needs))
mm_pre_code_fkey|FOREIGN KEY (code) REFERENCES mm_courses(code)
mm_pre_code_not_null|NOT NULL code
mm_pre_needs_fkey|FOREIGN KEY (needs) REFERENCES mm_courses(code)
mm_pre_needs_not_null|NOT NULL needs
mm_pre_pkey|PRIMARY KEY (code, needs)
```


The not-null constraints are named rows of their own in PostgreSQL 18 - they are constraints like any other now. [[the-catalogs]] covers the columns.

A self-link is the shape recursion is for.

```console runnable
$ psql -c "WITH RECURSIVE r AS (select code, needs, 1 as depth from mm_pre where code = 'mus' union all select p.code, p.needs, r.depth + 1 from mm_pre p join r on p.code = r.needs) select * from r order by depth"
 code | needs | depth
------+-------+-------
 mus  | art   |     1
 art  | sql   |     2
(2 rows)
```


Music needs drawing, and drawing needs databases. The recursive term joins the link table back to the rows found so far, following `needs` to `code`, and the depth column counts the hops. A real prerequisite checker needs a cycle guard as well; the general form is in [[subqueries-ctes-and-sets]].

A symmetric relationship - friendship, rather than prerequisite - has a problem the one-directional kind does not: the same pair can be written two ways.

```console runnable
$ psql -c "CREATE TABLE mm_friend (a bigint not null references mm_students, b bigint not null references mm_students, primary key (a, b), CHECK (a < b))"
CREATE TABLE
$ psql -c "INSERT INTO mm_friend VALUES (1, 2)"
INSERT 0 1
```


The check constraint forces one order, so the pair is stored once and once only.

```console runnable
$ psql -c "INSERT INTO mm_friend VALUES (2, 1)" 2>&1 | head -3
ERROR:  new row for relation "mm_friend" violates check constraint "mm_friend_check"
DETAIL:  Failing row contains (2, 1).
```


The reverse of a pair that is already there is refused by the check, not by the key - and if the check were missing, the key would happily hold both, and every count of friendships would be double.

```console runnable
$ psql -c "INSERT INTO mm_friend VALUES (least(3, 1), greatest(3, 1))" -c "select * from mm_friend order by a, b"
INSERT 0 1
 a | b
---+---
 1 | 2
 1 | 3
(2 rows)
```


Which means the insert has to normalise the pair before storing it, and `least` and `greatest` do that in one expression. The rows come out in one order whatever order they arrived in.

```console runnable
$ psql -tA -F '|' -c "select s.name, f.name from mm_friend x join mm_students s on s.student_id = x.a join mm_students f on f.student_id = x.b union all select f.name, s.name from mm_friend x join mm_students s on s.student_id = x.a join mm_students f on f.student_id = x.b order by 1, 2"
ada|bob
ada|cyd
bob|ada
cyd|ada
```


And reading it in both directions means saying so: one query for the stored direction and one for the reverse, joined with `union all`. That is the cost of the single-row design, and it is usually paid in a view so nobody has to remember.

## Three tables at once

Sometimes the relationship really has three sides: a course is taught in a room at a time.

```console runnable
$ psql -c "CREATE TABLE mm_rooms (room text primary key)" -c "INSERT INTO mm_rooms VALUES ('r1'), ('r2')"
CREATE TABLE
INSERT 0 2
$ psql -c "CREATE TABLE mm_three (code text not null references mm_courses, room text not null references mm_rooms, slot int not null, primary key (code, room, slot))"
CREATE TABLE
$ psql -c "INSERT INTO mm_three VALUES ('sql', 'r1', 1), ('art', 'r2', 1), ('sql', 'r2', 2)"
INSERT 0 3
```


A three-column key over two parents and a plain column. The question to ask is whether this is one relationship or three, and the test is whether a pair means anything on its own. A course and a room with no time is not a fact here, so it is one relationship with three parts, and the key spans all three.

The key is not the whole story, though.

```console runnable
$ psql -c "INSERT INTO mm_three VALUES ('art', 'r1', 1)"
INSERT 0 1
```


That was accepted, and it should not have been: two different courses are now in room one at slot one. The composite key only says the triple is unique, and the triple is unique - the clash is between two rows that agree on two of the three columns.

```console runnable
$ psql -c "ALTER TABLE mm_three ADD CONSTRAINT mm_three_room_slot UNIQUE (room, slot)" 2>&1 | head -3
ERROR:  could not create unique index "mm_three_room_slot"
DETAIL:  Key (room, slot)=(r1, 1) is duplicated.
```


So the rule you actually wanted is a unique constraint on the part of the key that must not repeat, and the existing clash has to go first.

```console runnable
$ psql -c "DELETE FROM mm_three WHERE code = 'art' AND room = 'r1'" -c "ALTER TABLE mm_three ADD CONSTRAINT mm_three_room_slot UNIQUE (room, slot)"
DELETE 1
ALTER TABLE
$ psql -c "INSERT INTO mm_three VALUES ('art', 'r1', 1)" 2>&1 | head -2
ERROR:  duplicate key value violates unique constraint "mm_three_room_slot"
DETAIL:  Key (room, slot)=(r1, 1) already exists.
```


Now the clash is refused by name.

```console runnable
$ psql -tA -F '|' -c "select conname, pg_get_constraintdef(oid) from pg_constraint where conrelid = 'mm_three'::regclass and contype in ('p', 'u') order by conname"
mm_three_pkey|PRIMARY KEY (code, room, slot)
mm_three_room_slot|UNIQUE (room, slot)
```


Two constraints: the key, which identifies a row, and the rule, which is what the business actually requires. They are not the same thing, and a join table over more than two parents nearly always needs both.

## Other engines

MySQL does all of this, with one difference worth knowing.

```console runnable
$ mysql learner -e "DROP TABLE IF EXISTS mm_e, mm_s, mm_c"
$ mysql learner -e "CREATE TABLE mm_s (id int primary key, name varchar(20)); CREATE TABLE mm_c (code varchar(8) primary key); CREATE TABLE mm_e (id int not null, code varchar(8) not null, primary key (id, code), foreign key (id) references mm_s (id) on delete cascade, foreign key (code) references mm_c (code) on delete cascade)"
```


Read the create statement back.

```console runnable
$ mysql learner -e "SHOW CREATE TABLE mm_e\G"
*************************** 1. row ***************************
       Table: mm_e
Create Table: CREATE TABLE `mm_e` (
  `id` int NOT NULL,
  `code` varchar(8) NOT NULL,
  PRIMARY KEY (`id`,`code`),
  KEY `code` (`code`),
  CONSTRAINT `mm_e_ibfk_1` FOREIGN KEY (`id`) REFERENCES `mm_s` (`id`) ON DELETE CASCADE,
  CONSTRAINT `mm_e_ibfk_2` FOREIGN KEY (`code`) REFERENCES `mm_c` (`code`) ON DELETE CASCADE
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
```


Beside the primary key there is a `KEY code (code)` that nobody wrote. InnoDB requires an index on each referencing column and creates the missing one itself - and notice it created only one, because the primary key already indexes `id` as its leading column. That is the index from the measuring section, created for you, in exactly the place it was needed.

```console runnable
$ mysql learner -e "INSERT INTO mm_s VALUES (1, 'ada'), (2, 'bob'); INSERT INTO mm_c VALUES ('sql'), ('net'); INSERT INTO mm_e VALUES (1, 'sql'), (1, 'net'), (2, 'sql')"
$ mysql learner -e "INSERT INTO mm_e VALUES (1, 'sql')" 2>&1 | head -2
ERROR 1062 (23000) at line 1: Duplicate entry '1-sql' for key 'mm_e.PRIMARY'
```


The duplicate pair is refused with the numbered error, and the key is quoted as the two values joined by a hyphen.

```console runnable
$ mysql learner -e "SELECT index_name, seq_in_index, column_name FROM information_schema.statistics WHERE table_schema = 'learner' AND table_name = 'mm_e' ORDER BY index_name, seq_in_index"
INDEX_NAME	SEQ_IN_INDEX	COLUMN_NAME
code	1	code
PRIMARY	1	id
PRIMARY	2	code
```


The catalog view prints the indexes a column at a time, with their position in the index - two rows for the primary key and one for the automatic one.

```console runnable
$ mysql learner -e "DELETE FROM mm_c WHERE code = 'sql'; SELECT count(*) AS links FROM mm_e"
links
1
```


And the cascade works from either parent, same as anywhere.

SQLite also does all of it, and has one shape of its own that suits a join table particularly well.

```console runnable
$ mkdir -p /home/learner/lab/mm && rm -f /home/learner/lab/mm/mm.db
$ sqlite3 /home/learner/lab/mm/mm.db "create table s (id integer primary key, name text); create table c (code text primary key); create table e (id integer not null references s, code text not null references c, primary key (id, code)) without rowid;" ".schema e"
CREATE TABLE e (id integer not null references s, code text not null references c, primary key (id, code)) without rowid;
```


`WITHOUT ROWID` stores the table in the primary key's own btree rather than keeping a hidden row number beside a separate index. For a table that is nothing but its key, that removes a whole copy of the data - which is the case a join table is.

```console runnable
$ sqlite3 /home/learner/lab/mm/mm.db "insert into s values (1, 'ada'), (2, 'bob');" "insert into c values ('sql'), ('net');" "insert into e values (1, 'sql'), (1, 'net'), (2, 'sql');" "select count(*) from e;"
3
$ sqlite3 /home/learner/lab/mm/mm.db "insert into e values (1, 'sql');" 2>&1 | head -2
Error: stepping, UNIQUE constraint failed: e.id, e.code (19)
```


The key refuses the duplicate pair, naming both columns, with the word unique rather than primary.

```console runnable
$ sqlite3 /home/learner/lab/mm/mm.db "pragma index_list(e);"
0|sqlite_autoindex_e_1|1|pk|0
```


One index, flagged as the primary key. There is nothing for the other direction here either, and the documentation says so: create it yourself.

```console runnable
$ sqlite3 /home/learner/lab/mm/mm.db "insert into e values (9, 'sql');" "select count(*) from e;"
4
$ sqlite3 /home/learner/lab/mm/mm.db "pragma foreign_key_check;"
e||s|1
```


The foreign keys are off by default, as always, so a link to a student who does not exist went in - and the built-in check finds it afterwards, naming the child table, the parent it should have matched, and nothing for the row id, because this table has none.

```console runnable
$ sqlite3 /home/learner/lab/mm/mm.db "pragma foreign_key_list(e);"
0|0|c|code||NO ACTION|NO ACTION|NONE
1|0|s|id||NO ACTION|NO ACTION|NONE
```


Both foreign keys list their actions, which are the defaults.

```console runnable
$ sqlite3 /home/learner/lab/mm/mm.db "pragma foreign_keys = on; delete from e where id = 9;" "select count(*) from e;"
3
$ sqlite3 /home/learner/lab/mm/mm.db "pragma foreign_keys = on; delete from c where code = 'sql';" 2>&1 | head -2
Error: stepping, FOREIGN KEY constraint failed (19)
```


With the pragma on, the orphan can be removed and the parent cannot be deleted while its links exist - which is the no action default refusing, exactly as PostgreSQL did at the start of this lesson.

```console runnable
$ sqlite3 /home/learner/lab/mm/mm.db "pragma foreign_keys = on; delete from s where id = 1;" 2>&1 | head -2
Error: stepping, FOREIGN KEY constraint failed (19)
```


The same refusal from the other parent.

```console runnable
$ sqlite3 /home/learner/lab/mm/mm.db "delete from c where code = 'sql';" "select count(*) from e;"
3
```


And with the pragma off again, the delete goes through and leaves the links behind, pointing at a course that is gone. A join table in a SQLite file is only as good as the connection that wrote it, so the check pragma belongs in whatever runs after a load. [[other-engines]] has the rest of the differences.

## Check yourself

```quiz
id: mm-why-a-third-table
question: "Students take many courses and courses have many students. Why can neither table hold the link?"
options:
  - text: A column holds one value, and both sides need many
    correct: true
  - text: Because both tables already have primary keys
    correct: false
  - text: Because a foreign key may not be nullable
    correct: false
  - text: It can, as long as one side is declared an array
    correct: false
explain: "One-to-many works because the many side belongs to exactly one parent and can name it in a column. Here both sides are the many side, so the pairs need a place of their own."
```

```quiz
id: mm-composite-key
question: "What does a primary key over both columns of a join table guarantee?"
options:
  - text: That a pair appears at most once, so the table is a set of pairs rather than a list of them
    correct: true
  - text: That both parents exist
    correct: false
  - text: That the table is stored in key order on disk
    correct: false
  - text: That queries from either side use an index
    correct: false
explain: "The foreign keys guarantee the parents exist. The composite key guarantees the pair is not recorded twice, which is what makes a count of links a count of relationships."
```

```quiz
id: mm-link-columns
question: "Where does the grade a student earned in a course belong?"
options:
  - text: On the link row, because it is a fact about the pair
    correct: true
  - text: On the student, because the student earned it
    correct: false
  - text: On the course, because the course awarded it
    correct: false
  - text: In a fourth table, because it belongs to neither parent
    correct: false
explain: "A grade column on the student would be the grade in which course, and on the course it would be whose. The pair is the only row the fact is about, which is the thing a join table can express and the alternative shapes cannot."
```

```quiz
id: mm-surrogate-cost
question: "A join table is given a generated key of its own instead of a composite one. What does that cost?"
options:
  - text: An extra index and column, and a unique constraint on the pair that has to be remembered separately
    correct: true
  - text: Nothing, since the generated key is unique
    correct: false
  - text: The ability to put columns on the link
    correct: false
  - text: The foreign keys, which can no longer be declared
    correct: false
explain: "The generated key makes every row unique without saying anything about the pair, so duplicate pairs are accepted until a unique constraint is added. It is worth the cost only when something else needs to reference a link row by a short stable key."
```

```quiz
id: mm-reverse-index
question: "A join table is keyed on (student_id, code). Why does a query filtering on code alone scan the whole table?"
options:
  - text: A btree can only be entered from its leading column, and code is the second one
    correct: true
  - text: Composite indexes are only used when every column is given
    correct: false
  - text: The planner ignores indexes on join tables
    correct: false
  - text: Because code is text rather than an integer
    correct: false
explain: "The index is ordered by the first column, so rows for one course are scattered through it. An index on the columns in the other order fixes it, which is why a join table queried both ways wants two indexes."
```

```quiz
id: mm-cascade-both-sides
question: "When is ON DELETE CASCADE the right rule on both sides of a join table?"
options:
  - text: When a link row records nothing but the fact of the pair
    correct: true
  - text: Whenever both parents have generated keys
    correct: false
  - text: Never, because a join table has two parents
    correct: false
  - text: Always, because a link cannot exist without its parents
    correct: false
explain: "A pure link means nothing once either parent is gone, so deleting it with the parent is right. Once the link carries a grade, a date or an amount it is a record of its own, and that side should refuse the delete instead."
```

```quiz
id: mm-both-of-two
question: "Students in both sql and art are found by filtering the links to those two codes, grouping by student and requiring count(*) = 2. What makes that correct?"
options:
  - text: The composite key, which stops a student and a course appearing twice
    correct: true
  - text: The group by, which removes duplicates
    correct: false
  - text: The not null on both columns
    correct: false
  - text: The order of the columns in the key
    correct: false
explain: "Without uniqueness on the pair, two rows for the same enrolment would reach the count of two and the student would pass the test with one course. The constraint is doing work inside the query, not just in error messages."
```

```quiz
id: mm-this-not-that
question: "Why does where code = 'sql' and code <> 'art' not find the students who take sql but not art?"
options:
  - text: One row is one course, so the second condition is true of every sql link
    correct: true
  - text: Because <> does not work on text
    correct: false
  - text: Because the conditions need to be joined with or
    correct: false
  - text: Because art has no enrolments
    correct: false
explain: "Both conditions are tested against a single link row, and a row whose code is sql is never art. The exclusion has to be a statement about the student's other rows, which means a not exists or an except."
```

```quiz
id: mm-symmetric
question: "A friendship table is keyed on (a, b). What does a check constraint saying a < b buy?"
options:
  - text: One row per friendship, since the pair can only be stored in one order
    correct: true
  - text: Faster lookups, because the index is ordered
    correct: false
  - text: Protection against a person being their own friend only
    correct: false
  - text: Nothing the primary key does not already provide
    correct: false
explain: "The key would accept both (1, 2) and (2, 1) as different pairs, and every count would be doubled. The check forces one order, the insert normalises the pair with least and greatest, and reading both directions becomes a union."
```

```mistakes
- mistake: Keeping the other side's keys in a comma separated field, or an array, instead of a third table.
  fix: Build the join table. A field cannot be given a foreign key per element, cannot be joined with an equality, and has nowhere to put a fact about the pair.
- mistake: Adding a column per category to the parent table, and another one next quarter.
  fix: That is a schema change per value and a table that grows sideways forever. The values belong in rows of a join table, where adding one is an insert.
- mistake: Letting a framework give the join table a generated key and leaving it at that.
  fix: Add the unique constraint on the pair. Without it the duplicate pairs arrive quietly, and the constraint cannot be created until they have been cleaned up.
- mistake: Indexing a join table only through its composite primary key.
  fix: Index the columns in the other order too. A btree is entered from the left, so the key serves one direction and leaves the other scanning the table.
- mistake: Cascading deletes from both parents of a link table that carries a grade, an amount or a date.
  fix: Cascade the pure links and refuse on the side whose parent would take real data with it. The two sides of a join table are allowed to have different rules.
- mistake: Counting enrolments with count(*) over a join from the parent through the link.
  fix: Count a column from the link table. A left join invents a row for the parent with no links, and count of a column skips it while count(*) does not.
- mistake: Writing code = 'sql' and code <> 'art' for the students who take one and not the other.
  fix: One link row is one course, so that condition is true of every sql row. Exclude with a not exists over the student's other rows, or subtract one set of keys from the other with except.
- mistake: Testing for all of them by comparing a count against the total number of parents.
  fix: Decide what the total means first. A course nobody takes makes the test impossible for everybody, so either count only the parents that appear in the link table, or write the division out as a not exists around a not exists.
- mistake: Storing a symmetric relationship in both directions so that queries are easier.
  fix: Store it once with a check constraint forcing the order, normalise the pair on insert with least and greatest, and expose both directions through a view built from a union.
- mistake: Trusting a three column key to prevent a clash between two of the three columns.
  fix: The key only says the triple is unique. The rule you want - one course per room per slot - is a separate unique constraint on that pair of columns.
```

## Practice

```task
id: xj-the-table-in-the-middle
title: "Build the table in the middle and ask it both ways"
goal: |
  Work in `/home/learner/lab/mm-lab/shape`. The setup has built `xj_films (code text primary key,
  title text)` holding `alpha`, `beta` and `gamma`, `xj_actors (actor_id bigint generated always
  as identity primary key, name text)` holding `ada`, `bob`, `cyd` and `dee`, and the link table
  `xj_cast (actor_id bigint not null references xj_actors, code text not null references xj_films,
  primary key (actor_id, code))` with ada in alpha and beta, bob in alpha and beta, cyd in alpha
  and nobody in gamma.

  Report the cast sizes without losing the film nobody is in, collect the refusal the key gives a
  repeated pair, and answer the two questions that need the link table.

  Write four files:

  1. `perfilm.txt`: three lines, pipe separated - each film's code and the number of actors in it,
     ordered by code, with the empty film present and reported as zero.
  2. `dup.txt`: two lines, the error and its detail when ada is added to alpha a second time.
  3. `both.txt`: the names of the actors who are in both alpha and beta, one per line, in
     alphabetical order.
  4. `only.txt`: the names of the actors who are in alpha and not in beta, one per line, in
     alphabetical order.
folder: /home/learner/lab/mm-lab/shape
setup: |
  mkdir -p /home/learner/lab/mm-lab/shape
  rm -f /home/learner/lab/mm-lab/shape/*.txt
  psql -q -c "DROP TABLE IF EXISTS xj_cast, xj_films, xj_actors" 2>/dev/null
  psql -q -c "CREATE TABLE xj_films (code text primary key, title text)" 2>/dev/null
  psql -q -c "INSERT INTO xj_films VALUES ('alpha', 'Alpha'), ('beta', 'Beta'), ('gamma', 'Gamma')" 2>/dev/null
  psql -q -c "CREATE TABLE xj_actors (actor_id bigint generated always as identity primary key, name text)" 2>/dev/null
  psql -q -c "INSERT INTO xj_actors (name) VALUES ('ada'), ('bob'), ('cyd'), ('dee')" 2>/dev/null
  psql -q -c "CREATE TABLE xj_cast (actor_id bigint not null references xj_actors, code text not null references xj_films, primary key (actor_id, code))" 2>/dev/null
  psql -q -c "INSERT INTO xj_cast VALUES (1, 'alpha'), (1, 'beta'), (2, 'alpha'), (2, 'beta'), (3, 'alpha')" 2>/dev/null
hints:
  - "Start the join from the films if you want to keep the one with no cast."
  - "Both of two courses is a group by with a count equal to two, over the links filtered to those two codes."
  - "In one and not the other needs a statement about the actor's other rows, not a second condition on the same row."
checks:
  - name: Every film is counted, including the empty one
    run: cd /home/learner/lab/mm-lab/shape && test -s perfilm.txt && cat perfilm.txt
    expect: |
      alpha|3
      beta|2
      gamma|0
  - name: The composite key refuses the repeated pair
    run: cd /home/learner/lab/mm-lab/shape && test -s dup.txt && cat dup.txt
    expect: |
      ERROR:  duplicate key value violates unique constraint "xj_cast_pkey"
      DETAIL:  Key (actor_id, code)=(1, alpha) already exists.
  - name: Both of the two films
    run: cd /home/learner/lab/mm-lab/shape && test -s both.txt && cat both.txt
    expect: |
      ada
      bob
  - name: One film and not the other
    run: cd /home/learner/lab/mm-lab/shape && test -s only.txt && cat only.txt
    expect: "cyd"
solution: |
  cd ~/lab/mm-lab/shape
  psql -q -tA -F '|' -c "select f.code, count(c.actor_id) from xj_films f left join xj_cast c using (code) group by f.code order by f.code" > perfilm.txt
  psql -c "INSERT INTO xj_cast VALUES (1, 'alpha')" 2>&1 | head -2 > dup.txt
  psql -q -tA -c "select a.name from xj_actors a join xj_cast c using (actor_id) where c.code in ('alpha', 'beta') group by a.name having count(*) = 2 order by a.name" > both.txt
  psql -q -tA -c "select a.name from xj_actors a join xj_cast c using (actor_id) where c.code = 'alpha' and not exists (select 1 from xj_cast x where x.actor_id = a.actor_id and x.code = 'beta') order by a.name" > only.txt
  cat perfilm.txt dup.txt both.txt only.txt
```

```task
id: xj-the-keys-and-the-indexes
title: "Weigh the two keys, and index the other direction"
goal: |
  Work in `/home/learner/lab/mm-lab/keys`. The setup has built the same `xj_films` and `xj_actors`
  as before with the same rows, and `xj_cast2 (cast_id bigint generated always as identity primary
  key, actor_id bigint not null references xj_actors, code text not null references xj_films)` -
  the same link table with a generated key instead of a composite one - holding the same five
  pairs.

  Find out what that key does not guarantee, add the rule it is missing, count the indexes each
  design needs, and then prove that a query in the other direction needs an index of its own. For
  that last part the setup has also built `xj_big_a (a_id int primary key)` with twenty thousand
  rows, `xj_big_f (f_id int primary key)` with fifty, and `xj_big_c (a_id int not null references
  xj_big_a, f_id int not null references xj_big_f, primary key (a_id, f_id))` with twenty thousand
  links, already analysed.

  Write four files:

  1. `dupgoes.txt`: one line, pipe separated - the number of rows in `xj_cast2` and the number of
     pairs appearing in it more than once, after ada has been added to alpha a second time.
  2. `blocked.txt`: two lines, the error and its detail when a unique constraint named
     `xj_cast2_pair` is added over the pair while the duplicate is still there.
  3. `idx.txt`: two lines, pipe separated - each of `xj_cast` and `xj_cast2` with its number of
     indexes, ordered by table name, once the duplicate has been removed and the constraint has
     been created.
  4. `plan.txt`: two lines - the number of times the primary key is named in the plan of a query
     filtering `xj_big_c` on `f_id` alone, and the number of times an index you create called
     `xj_big_c_rev` is named in the plan of the same query afterwards.
folder: /home/learner/lab/mm-lab/keys
setup: |
  mkdir -p /home/learner/lab/mm-lab/keys
  rm -f /home/learner/lab/mm-lab/keys/*.txt
  psql -q -c "DROP TABLE IF EXISTS xj_cast, xj_cast2, xj_films, xj_actors, xj_big_c, xj_big_a, xj_big_f" 2>/dev/null
  psql -q -c "CREATE TABLE xj_films (code text primary key, title text)" 2>/dev/null
  psql -q -c "INSERT INTO xj_films VALUES ('alpha', 'Alpha'), ('beta', 'Beta'), ('gamma', 'Gamma')" 2>/dev/null
  psql -q -c "CREATE TABLE xj_actors (actor_id bigint generated always as identity primary key, name text)" 2>/dev/null
  psql -q -c "INSERT INTO xj_actors (name) VALUES ('ada'), ('bob'), ('cyd'), ('dee')" 2>/dev/null
  psql -q -c "CREATE TABLE xj_cast (actor_id bigint not null references xj_actors, code text not null references xj_films, primary key (actor_id, code))" 2>/dev/null
  psql -q -c "INSERT INTO xj_cast VALUES (1, 'alpha'), (1, 'beta'), (2, 'alpha'), (2, 'beta'), (3, 'alpha')" 2>/dev/null
  psql -q -c "CREATE TABLE xj_cast2 (cast_id bigint generated always as identity primary key, actor_id bigint not null references xj_actors, code text not null references xj_films)" 2>/dev/null
  psql -q -c "INSERT INTO xj_cast2 (actor_id, code) SELECT actor_id, code FROM xj_cast" 2>/dev/null
  psql -q -c "CREATE TABLE xj_big_a (a_id int primary key)" 2>/dev/null
  psql -q -c "CREATE TABLE xj_big_f (f_id int primary key)" 2>/dev/null
  psql -q -c "CREATE TABLE xj_big_c (a_id int not null references xj_big_a, f_id int not null references xj_big_f, primary key (a_id, f_id))" 2>/dev/null
  psql -q -c "INSERT INTO xj_big_a SELECT g FROM generate_series(1, 20000) g" 2>/dev/null
  psql -q -c "INSERT INTO xj_big_f SELECT g FROM generate_series(1, 50) g" 2>/dev/null
  psql -q -c "INSERT INTO xj_big_c SELECT g, 1 + g % 50 FROM generate_series(1, 20000) g" 2>/dev/null
  psql -q -c "ANALYZE xj_big_c" 2>/dev/null
hints:
  - "A generated key makes the row unique and says nothing about the pair, so look for pairs with a count above one."
  - "The duplicate has to go before the unique constraint can be created."
  - "Count the matches with grep -c, and remember to analyse the big table again after creating the index."
checks:
  - name: The generated key let the duplicate pair in
    run: cd /home/learner/lab/mm-lab/keys && test -s dupgoes.txt && cat dupgoes.txt
    expect: "6|1"
  - name: The unique constraint cannot be built over the duplicate
    run: cd /home/learner/lab/mm-lab/keys && test -s blocked.txt && cat blocked.txt
    expect: |
      ERROR:  could not create unique index "xj_cast2_pair"
      DETAIL:  Key (actor_id, code)=(1, alpha) is duplicated.
  - name: The surrogate design needs one index more
    run: cd /home/learner/lab/mm-lab/keys && test -s idx.txt && cat idx.txt
    expect: |
      xj_cast|1
      xj_cast2|2
  - name: The key serves one direction and the new index the other
    run: cd /home/learner/lab/mm-lab/keys && test -s plan.txt && cat plan.txt
    expect: |
      0
      1
solution: |
  cd ~/lab/mm-lab/keys
  psql -q -c "INSERT INTO xj_cast2 (actor_id, code) VALUES (1, 'alpha')"
  psql -q -tA -F '|' -c "select (select count(*) from xj_cast2), (select count(*) from (select 1 from xj_cast2 group by actor_id, code having count(*) > 1) d)" > dupgoes.txt
  psql -c "ALTER TABLE xj_cast2 ADD CONSTRAINT xj_cast2_pair UNIQUE (actor_id, code)" 2>&1 | head -2 > blocked.txt
  psql -q -c "DELETE FROM xj_cast2 WHERE cast_id = (select max(cast_id) from xj_cast2)"
  psql -q -c "ALTER TABLE xj_cast2 ADD CONSTRAINT xj_cast2_pair UNIQUE (actor_id, code)"
  psql -q -tA -F '|' -c "select tablename, count(*) from pg_indexes where tablename in ('xj_cast', 'xj_cast2') group by tablename order by tablename" > idx.txt
  psql -q -c "EXPLAIN (COSTS OFF) select a_id from xj_big_c where f_id = 7" | grep -c xj_big_c_pkey > plan.txt
  psql -q -c "CREATE INDEX xj_big_c_rev ON xj_big_c (f_id, a_id)"
  psql -q -c "ANALYZE xj_big_c"
  psql -q -c "EXPLAIN (COSTS OFF) select a_id from xj_big_c where f_id = 7" | grep -c xj_big_c_rev >> plan.txt
  cat dupgoes.txt blocked.txt idx.txt plan.txt
```

```task
id: xj-rules-the-key-does-not-make
title: "Add the rules a composite key does not make"
goal: |
  Work in `/home/learner/lab/mm-lab/rules`. The setup has built `xj_rooms (room text primary key)`
  holding `r1` and `r2`, `xj_slots (slot int primary key)` holding 1 and 2, and the three way link
  `xj_three (code text not null, room text not null references xj_rooms, slot int not null
  references xj_slots, primary key (code, room, slot))` holding `(sql, r1, 1)` and
  `(art, r1, 1)` - two different classes in the same room at the same time, which the key allowed.

  Add the rule the key does not make, then build the two self-referencing shapes: a prerequisite
  table that refuses a course needing itself, and a symmetric pair table that stores each pair
  once whichever order it arrives in.

  Write four files:

  1. `clash.txt`: two lines, the error and its detail when a unique constraint named
     `xj_three_room_slot` is added over the room and the slot while the clash is still there.
  2. `refused.txt`: two lines, the error and its detail when the clashing row is inserted again
     after the offending row has been deleted and the constraint has been created.
  3. `self.txt`: two lines, the error and its detail when `art` is given itself as a prerequisite
     in `xj_pre (code text not null, needs text not null, primary key (code, needs), CONSTRAINT
     xj_pre_no_self CHECK (code <> needs))`, which is yours to create.
  4. `pairs.txt`: two lines, pipe separated - the rows of `xj_friend (a int not null, b int not
     null, primary key (a, b), CONSTRAINT xj_friend_order CHECK (a < b))`, ordered by both
     columns, after the pairs `(1, 2)` and `(3, 1)` have been inserted in the order given without
     the second one being refused. That table is yours to create too.
folder: /home/learner/lab/mm-lab/rules
setup: |
  mkdir -p /home/learner/lab/mm-lab/rules
  rm -f /home/learner/lab/mm-lab/rules/*.txt
  psql -q -c "DROP TABLE IF EXISTS xj_three, xj_pre, xj_friend, xj_rooms, xj_slots" 2>/dev/null
  psql -q -c "CREATE TABLE xj_rooms (room text primary key)" 2>/dev/null
  psql -q -c "CREATE TABLE xj_slots (slot int primary key)" 2>/dev/null
  psql -q -c "INSERT INTO xj_rooms VALUES ('r1'), ('r2')" 2>/dev/null
  psql -q -c "INSERT INTO xj_slots VALUES (1), (2)" 2>/dev/null
  psql -q -c "CREATE TABLE xj_three (code text not null, room text not null references xj_rooms, slot int not null references xj_slots, primary key (code, room, slot))" 2>/dev/null
  psql -q -c "INSERT INTO xj_three VALUES ('sql', 'r1', 1), ('art', 'r1', 1)" 2>/dev/null
hints:
  - "The clash has to be removed before the unique constraint can be created."
  - "A check constraint is the only thing that can compare two columns of the same row."
  - "least and greatest put a pair in one order inside the insert itself."
checks:
  - name: The clash blocks the constraint that would have prevented it
    run: cd /home/learner/lab/mm-lab/rules && test -s clash.txt && cat clash.txt
    expect: |
      ERROR:  could not create unique index "xj_three_room_slot"
      DETAIL:  Key (room, slot)=(r1, 1) is duplicated.
  - name: With the constraint in place the clash is refused
    run: cd /home/learner/lab/mm-lab/rules && test -s refused.txt && cat refused.txt
    expect: |
      ERROR:  duplicate key value violates unique constraint "xj_three_room_slot"
      DETAIL:  Key (room, slot)=(r1, 1) already exists.
  - name: A course cannot be its own prerequisite
    run: cd /home/learner/lab/mm-lab/rules && test -s self.txt && cat self.txt
    expect: |
      ERROR:  new row for relation "xj_pre" violates check constraint "xj_pre_no_self"
      DETAIL:  Failing row contains (art, art).
  - name: Both pairs are stored in one order
    run: cd /home/learner/lab/mm-lab/rules && test -s pairs.txt && cat pairs.txt
    expect: |
      1|2
      1|3
solution: |
  cd ~/lab/mm-lab/rules
  psql -c "ALTER TABLE xj_three ADD CONSTRAINT xj_three_room_slot UNIQUE (room, slot)" 2>&1 | head -2 > clash.txt
  psql -q -c "DELETE FROM xj_three WHERE code = 'art'"
  psql -q -c "ALTER TABLE xj_three ADD CONSTRAINT xj_three_room_slot UNIQUE (room, slot)"
  psql -c "INSERT INTO xj_three VALUES ('art', 'r1', 1)" 2>&1 | head -2 > refused.txt
  psql -q -c "CREATE TABLE xj_pre (code text not null, needs text not null, primary key (code, needs), CONSTRAINT xj_pre_no_self CHECK (code <> needs))"
  psql -c "INSERT INTO xj_pre VALUES ('art', 'art')" 2>&1 | head -2 > self.txt
  psql -q -c "CREATE TABLE xj_friend (a int not null, b int not null, primary key (a, b), CONSTRAINT xj_friend_order CHECK (a < b))"
  psql -q -c "INSERT INTO xj_friend VALUES (least(1, 2), greatest(1, 2))"
  psql -q -c "INSERT INTO xj_friend VALUES (least(3, 1), greatest(3, 1))"
  psql -q -tA -F '|' -c "select a, b from xj_friend order by a, b" > pairs.txt
  cat clash.txt refused.txt self.txt pairs.txt
```
