---
id: optional-and-polymorphic-links
title: "Optional and polymorphic links"
summary: "A comment belongs to a post, or to a photo, or to something that has not been invented yet. A foreign key points at one table, so a child that may point at several of them has a problem, and there are four answers with four different prices. This lesson builds all four - a kind column beside a number with no integrity at all, a nullable column per parent with a check that exactly one is filled in, a shared key table that gives every parent a single identity, and one child table per parent joined by a view - and measures what each one guarantees, costs in constraints and indexes, and does to the query that reads them all at once. It spends a section first on the simpler question underneath: a link that may be absent, and everything null does to the queries that follow."
minutes: 50
objectives:
  - Say why a foreign key cannot point at several tables, and what that costs
  - Build the kind-and-number design and find its orphans by hand
  - Write queries over a link that may be null, without losing rows to three-valued logic
  - Build a nullable column per parent with a check that exactly one is set
  - Build a shared key table and make each concrete table prove its own kind
  - Build one child table per parent and join them with a view
  - Compare the four designs by integrity, constraint count and query shape
  - Choose between them for a given set of parents and a given query
sources:
  - title: "PostgreSQL constraints"
    url: https://www.postgresql.org/docs/18/ddl-constraints.html
  - title: "PostgreSQL comparison functions"
    url: https://www.postgresql.org/docs/18/functions-comparison.html
resources:
  - kind: reference
    title: "PostgreSQL generated columns"
    url: https://www.postgresql.org/docs/18/ddl-generated-columns.html
  - kind: reference
    title: "SQLite CHECK constraints"
    url: https://www.sqlite.org/lang_createtable.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

A comment belongs to a post. Then somebody adds photos, and a comment belongs to a photo too. Then videos. The child is one table, the parent is several, and a foreign key references exactly one table - so the shape that worked in [[constraints]] does not reach.

There are four answers. Keep a kind column and a number, and give up referential integrity. Keep a nullable column per parent, and pay a column and a check per kind. Give every parent a row in a shared table so there is one thing to point at, and pay an extra table and an extra insert. Or keep a child table per parent, and pay a table per kind and a union in every query that spans them.

All four are in use in real schemas, and the right one depends on how many parents there are, whether that number is settled, and whether the child's own columns differ per parent. This lesson builds all four against the same two parents and the same three comments, so the prices can be read side by side.

Underneath the whole question is a smaller one: what a link that may be absent does to everything downstream. That gets its own section, because getting it wrong is more common than any of this.

Start with the parents.

```console runnable
$ psql -q -c "DROP VIEW IF EXISTS pl_all_comments" -c "DROP TABLE IF EXISTS pl_c1, pl_c2, pl_c3, pl_pc, pl_hc, pl_posts2, pl_photos2, pl_things, pl_opt, pl_posts, pl_photos"
$ psql -c "CREATE TABLE pl_posts (post_id bigint generated always as identity primary key, title text not null)"
CREATE TABLE
$ psql -c "CREATE TABLE pl_photos (photo_id bigint generated always as identity primary key, caption text not null)"
CREATE TABLE
$ psql -c "INSERT INTO pl_posts (title) VALUES ('Release notes'), ('Hiring'), ('Archive')" -c "INSERT INTO pl_photos (caption) VALUES ('Office cat')"
INSERT 0 3
INSERT 0 1
$ psql -tA -F '|' -c "select (select count(*) from pl_posts) as posts, (select count(*) from pl_photos) as photos"
3|1
```


Two posts, an archive post, and one photo.

## A kind and a number

The first design puts the parent's type in one column and its key in another.

```console runnable
$ psql -c "CREATE TABLE pl_c1 (c_id bigint generated always as identity primary key, parent_kind text not null CHECK (parent_kind IN ('post', 'photo')), parent_id bigint not null, body text not null)"
CREATE TABLE
```


The check constraint restricts the kind to the two words, which is as much as this design can enforce. Fill it in.

```console runnable
$ psql -c "INSERT INTO pl_c1 (parent_kind, parent_id, body) VALUES ('post', 1, 'first'), ('post', 1, 'second'), ('photo', 1, 'nice cat'), ('post', 3, 'on the archive')"
INSERT 0 4
```


Three comments on real parents, one on the archive.

```console runnable
$ psql -c "INSERT INTO pl_c1 (parent_kind, parent_id, body) VALUES ('post', 999, 'nobody home')"
INSERT 0 1
```


And a comment on post nine hundred and ninety-nine, accepted without a murmur. There is no foreign key here and there cannot be one: the column's values are keys of two different tables, and a foreign key compares against one.

```console runnable
$ psql -c "INSERT INTO pl_c1 (parent_kind, parent_id, body) VALUES ('video', 1, 'wrong kind')" 2>&1 | head -3
ERROR:  new row for relation "pl_c1" violates check constraint "pl_c1_parent_kind_check"
DETAIL:  Failing row contains (6, video, 1, wrong kind).
```


The kind is checked, because that is a check constraint over one column's value. The number is not checked against anything.

```console runnable
$ psql -c "ALTER TABLE pl_c1 ADD FOREIGN KEY (parent_id) REFERENCES pl_posts" 2>&1 | head -3
ERROR:  insert or update on table "pl_c1" violates foreign key constraint "pl_c1_parent_id_fkey"
DETAIL:  Key (parent_id)=(999) is not present in table "pl_posts".
```


And the foreign key cannot even be added later, because the column holds values that are not post keys - which is the clearest statement of the problem the design has. The integrity you lost has to be re-implemented as a query you remember to run.

```console runnable
$ psql -c "select c_id, parent_kind, parent_id from pl_c1 where (parent_kind = 'post' and not exists (select 1 from pl_posts p where p.post_id = parent_id)) or (parent_kind = 'photo' and not exists (select 1 from pl_photos h where h.photo_id = parent_id))"
 c_id | parent_kind | parent_id
------+-------------+-----------
    5 | post        |       999
(1 row)
```


One orphan found, in a query that has to name every parent table and will need editing every time one is added. Reading the comments with their parents has the same shape.

```console runnable
$ psql -c "select c.c_id, c.parent_kind, p.title as parent from pl_c1 c join pl_posts p on c.parent_kind = 'post' and p.post_id = c.parent_id union all select c.c_id, c.parent_kind, h.caption from pl_c1 c join pl_photos h on c.parent_kind = 'photo' and h.photo_id = c.parent_id order by c_id"
 c_id | parent_kind |    parent
------+-------------+---------------
    1 | post        | Release notes
    2 | post        | Release notes
    3 | photo       | Office cat
    4 | post        | Archive
(4 rows)
```


A union of one join per parent kind, which loses the orphan silently - it matches nothing on either side. The left join form keeps it.

```console runnable
$ psql -c "select c.c_id, coalesce(p.title, h.caption) as parent from pl_c1 c left join pl_posts p on c.parent_kind = 'post' and p.post_id = c.parent_id left join pl_photos h on c.parent_kind = 'photo' and h.photo_id = c.parent_id order by c.c_id"
 c_id |    parent
------+---------------
    1 | Release notes
    2 | Release notes
    3 | Office cat
    4 | Archive
    5 |
(5 rows)
```


Four rows, the fourth with an empty parent, which is at least honest. Both forms have to mention every parent table, and the plan shows the work.

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) select c.c_id, coalesce(p.title, h.caption) from pl_c1 c left join pl_posts p on c.parent_kind = 'post' and p.post_id = c.parent_id left join pl_photos h on c.parent_kind = 'photo' and h.photo_id = c.parent_id"
                     QUERY PLAN
-----------------------------------------------------
 Hash Left Join
   Hash Cond: (c.parent_id = h.photo_id)
   Join Filter: (c.parent_kind = 'photo'::text)
   ->  Hash Left Join
         Hash Cond: (c.parent_id = p.post_id)
         Join Filter: (c.parent_kind = 'post'::text)
         ->  Seq Scan on pl_c1 c
         ->  Hash
               ->  Seq Scan on pl_posts p
   ->  Hash
         ->  Seq Scan on pl_photos h
(11 rows)
```


Two hash left joins and a join filter per kind: every comment is pushed through every parent table, and the kind column decides which one was allowed to match. The cost grows with the number of parents rather than with the number of rows that belong to each.

Then there is what happens when a parent goes away.

```console runnable
$ psql -c "DELETE FROM pl_posts WHERE post_id = 3" -c "select count(*) as comments from pl_c1"
DELETE 1
 comments
----------
        5
(1 row)
```


The archive post was deleted without complaint, because nothing references it, and its comment is still there. Nothing in the database knows, and nothing will tell you.

```console runnable
$ psql -tA -F '|' -c "select parent_kind, count(*) from pl_c1 group by parent_kind order by parent_kind"
photo|1
post|4
```


Four comments on posts, one of which is an orphan from an insert and one from a delete. This design is the one to reach for when the parents genuinely are not known in advance - an audit log that records which table a row was in, say, or a tagging scheme over a dozen tables where a dangling tag is a cosmetic problem. It is the wrong one for anything you would be upset to lose.

## A link that may be absent

Before the other three designs, the simpler question. A note may or may not be about a post, and the column is nullable.

```console runnable
$ psql -c "CREATE TABLE pl_opt (o_id bigint generated always as identity primary key, post_id bigint references pl_posts, note text not null)"
CREATE TABLE
$ psql -c "INSERT INTO pl_opt (post_id, note) VALUES (1, 'about the release'), (NULL, 'about nothing'), (NULL, 'also about nothing')"
INSERT 0 3
```


One linked, two not. Null here means there is no parent, which is a legitimate state - and it is also the state that makes every later query a little harder.

```console runnable
$ psql -tA -F '|' -c "select count(*) as rows, count(post_id) as linked, count(*) - count(post_id) as unlinked from pl_opt"
3|1|2
```


`count(*)` counts rows and `count(post_id)` counts the rows where the column is not null, which is the cheapest way to count the links.

```console runnable
$ psql -c "select o_id, note from pl_opt where post_id <> 1"
 o_id | note
------+------
(0 rows)
```


And there is the trap. Nothing came back. `post_id <> 1` is false for the row that is about post one and *unknown* for the two rows with nulls, and unknown is not true, so the `where` clause rejects them. Three-valued logic is the subject of [[filtering-in-depth]]; the effect here is that the obvious spelling of all the notes that are not about post one loses both of the notes that are about nothing at all.

```console runnable
$ psql -c "select o_id, note from pl_opt where post_id is distinct from 1"
 o_id |        note
------+--------------------
    2 | about nothing
    3 | also about nothing
(2 rows)
```


`is distinct from` is the comparison that treats null as a value: two nulls are not distinct from each other, and a null is distinct from one. It is the operator to reach for whenever a nullable column is compared to anything.

```console runnable
$ psql -c "select o_id, coalesce(p.title, '(none)') as parent from pl_opt o left join pl_posts p using (post_id) order by o_id"
 o_id |    parent
------+---------------
    1 | Release notes
    2 | (none)
    3 | (none)
(3 rows)
```


A left join keeps the unlinked rows and a coalesce gives them something to print.

```console runnable
$ psql -c "select o_id from pl_opt o join pl_posts p using (post_id)"
 o_id
------
    1
(1 row)
```


An inner join throws them away. That is the whole of it: a nullable foreign key means every reader has to decide, each time, whether a row with no parent belongs in the answer.

There is one more thing a null does, and it surprises people regularly.

```console runnable
$ psql -c "CREATE UNIQUE INDEX pl_opt_one ON pl_opt (post_id)"
CREATE INDEX
$ psql -c "INSERT INTO pl_opt (post_id, note) VALUES (NULL, 'a third nothing')"
INSERT 0 1
```


A unique index on the nullable column, and then three rows with a null in it - all accepted. Two nulls are not equal, so uniqueness does not apply to them, and a unique constraint on a nullable column constrains only the rows that have a value. Usually that is exactly what you want. When it is not, say so.

```console runnable
$ psql -c "DROP INDEX pl_opt_one" -c "CREATE UNIQUE INDEX pl_opt_one ON pl_opt (post_id) NULLS NOT DISTINCT" 2>&1 | head -3
DROP INDEX
ERROR:  could not create unique index "pl_opt_one"
DETAIL:  Key (post_id)=(null) is duplicated.
```


The index cannot be built while three nulls are there, because this spelling treats them as equal.

```console runnable
$ psql -c "DELETE FROM pl_opt WHERE post_id IS NULL" -c "CREATE UNIQUE INDEX pl_opt_one ON pl_opt (post_id) NULLS NOT DISTINCT"
DELETE 3
CREATE INDEX
$ psql -c "INSERT INTO pl_opt (post_id, note) VALUES (NULL, 'the only nothing')" -c "INSERT INTO pl_opt (post_id, note) VALUES (NULL, 'a second nothing')" 2>&1 | head -4
INSERT 0 1
ERROR:  duplicate key value violates unique constraint "pl_opt_one"
DETAIL:  Key (post_id)=(null) already exists.
```


Now one null is allowed and the second is refused, with the word null printed as the duplicate key. `NULLS NOT DISTINCT` arrived in PostgreSQL 15; before it the same effect needed a partial unique index over an expression.

```console runnable
$ psql -tA -F '|' -c "select indexname, indexdef from pg_indexes where tablename = 'pl_opt' order by indexname"
pl_opt_one|CREATE UNIQUE INDEX pl_opt_one ON public.pl_opt USING btree (post_id) NULLS NOT DISTINCT
pl_opt_pkey|CREATE UNIQUE INDEX pl_opt_pkey ON public.pl_opt USING btree (o_id)
```


The definition reads back with the modifier, which is how to check what somebody else meant.

## A nullable column per parent

Now the second design. One column per parent, each with a real foreign key, and a check constraint saying exactly one of them is filled in.

```console runnable
$ psql -c "CREATE TABLE pl_c2 (c_id bigint generated always as identity primary key, post_id bigint references pl_posts, photo_id bigint references pl_photos, body text not null, CONSTRAINT pl_c2_one_parent CHECK (num_nonnulls(post_id, photo_id) = 1))"
CREATE TABLE
```


`num_nonnulls` counts how many of its arguments are not null, which is the shortest way to write exactly one of these. Both parents are real foreign keys, so both are checked.

```console runnable
$ psql -c "INSERT INTO pl_c2 (post_id, body) VALUES (1, 'first')" -c "INSERT INTO pl_c2 (photo_id, body) VALUES (1, 'nice cat')"
INSERT 0 1
INSERT 0 1
```


A comment on a post and a comment on a photo. Now the three ways to get it wrong.

```console runnable
$ psql -c "INSERT INTO pl_c2 (body) VALUES ('about nothing')" 2>&1 | head -3
ERROR:  new row for relation "pl_c2" violates check constraint "pl_c2_one_parent"
DETAIL:  Failing row contains (3, null, null, about nothing).
```


No parent at all is refused by the check.

```console runnable
$ psql -c "INSERT INTO pl_c2 (post_id, photo_id, body) VALUES (1, 1, 'about both')" 2>&1 | head -3
ERROR:  new row for relation "pl_c2" violates check constraint "pl_c2_one_parent"
DETAIL:  Failing row contains (4, 1, 1, about both).
```


Two parents at once is refused by the same check - which is the condition the kind-and-number design cannot even express, because one column cannot hold two keys.

```console runnable
$ psql -c "INSERT INTO pl_c2 (post_id, body) VALUES (999, 'nobody home')" 2>&1 | head -2
ERROR:  insert or update on table "pl_c2" violates foreign key constraint "pl_c2_post_id_fkey"
DETAIL:  Key (post_id)=(999) is not present in table "pl_posts".
```


And a parent that does not exist is refused by the foreign key. That is the difference between this design and the first one, in three statements: every wrong row is refused by the database rather than found later by a query.

```console runnable
$ psql -c "\d pl_c2"
                          Table "public.pl_c2"
  Column  |  Type  | Collation | Nullable |           Default
----------+--------+-----------+----------+------------------------------
 c_id     | bigint |           | not null | generated always as identity
 post_id  | bigint |           |          |
 photo_id | bigint |           |          |
 body     | text   |           | not null |
Indexes:
    "pl_c2_pkey" PRIMARY KEY, btree (c_id)
Check constraints:
    "pl_c2_one_parent" CHECK (num_nonnulls(post_id, photo_id) = 1)
Foreign-key constraints:
    "pl_c2_photo_id_fkey" FOREIGN KEY (photo_id) REFERENCES pl_photos(photo_id)
    "pl_c2_post_id_fkey" FOREIGN KEY (post_id) REFERENCES pl_posts(post_id)
```


The whole arrangement is visible in one description: the check, and one foreign key per parent.

```console runnable
$ psql -c "select c.c_id, coalesce(p.title, h.caption) as parent, case when c.post_id is not null then 'post' else 'photo' end as kind from pl_c2 c left join pl_posts p using (post_id) left join pl_photos h using (photo_id) order by c.c_id"
 c_id |    parent     | kind
------+---------------+-------
    1 | Release notes | post
    2 | Office cat    | photo
(2 rows)
```


Reading it is a left join per parent and a coalesce, the same shape as before, except that the kind is derived from which column is filled in rather than stored. Deriving it means it cannot disagree with the data; storing it means it can.

```console runnable
$ psql -tA -F '|' -c "select count(post_id) as on_posts, count(photo_id) as on_photos from pl_c2"
1|1
```


And the counts per parent fall out of the columns with no grouping at all.

The one cost worth planning for is indexes.

```console runnable
$ psql -c "CREATE INDEX pl_c2_post ON pl_c2 (post_id) WHERE post_id IS NOT NULL" -c "CREATE INDEX pl_c2_photo ON pl_c2 (photo_id) WHERE photo_id IS NOT NULL"
CREATE INDEX
CREATE INDEX
$ psql -tA -F '|' -c "select indexname, indexdef from pg_indexes where tablename = 'pl_c2' order by indexname"
pl_c2_photo|CREATE INDEX pl_c2_photo ON public.pl_c2 USING btree (photo_id) WHERE (photo_id IS NOT NULL)
pl_c2_pkey|CREATE UNIQUE INDEX pl_c2_pkey ON public.pl_c2 USING btree (c_id)
pl_c2_post|CREATE INDEX pl_c2_post ON public.pl_c2 USING btree (post_id) WHERE (post_id IS NOT NULL)
```


One partial index per parent, each covering only the rows that use that parent. A partial index is smaller than a full one here - most rows are null in most of these columns - and [[indexes]] covers the form. The number of indexes grows with the number of parents, which is the first sign of this design's limit.

```console runnable
$ psql -c "DELETE FROM pl_posts WHERE post_id = 1" 2>&1 | head -2
ERROR:  update or delete on table "pl_posts" violates foreign key constraint "pl_opt_post_id_fkey" on table "pl_opt"
DETAIL:  Key (post_id)=(1) is still referenced from table "pl_opt".
```


A parent cannot be deleted while a child points at it, exactly as in any one-to-many relationship: the refusal here comes from the optional link built two sections ago, which is still in force.

The other cost is what happens when a third parent arrives.

```console runnable
$ psql -c "ALTER TABLE pl_c2 ADD COLUMN video_id bigint, DROP CONSTRAINT pl_c2_one_parent, ADD CONSTRAINT pl_c2_one_parent CHECK (num_nonnulls(post_id, photo_id, video_id) = 1)"
ALTER TABLE
$ psql -tA -F '|' -c "select conname, pg_get_constraintdef(oid) from pg_constraint where conrelid = 'pl_c2'::regclass and contype = 'c' order by conname"
pl_c2_one_parent|CHECK ((num_nonnulls(post_id, photo_id, video_id) = 1))
```


A column, a dropped check and a new check, in one statement - and every query that derives the kind has to learn about videos too. That is a schema change per parent, which is fine for three parents that rarely change and miserable for twelve that change monthly. [[changing-a-live-schema]] covers doing it safely on a large table.

## A shared key

The third design attacks the cause rather than the symptom. A foreign key can only point at one table, so give every parent a row in one table, and point at that.

```console runnable
$ psql -c "CREATE TABLE pl_things (thing_id bigint generated always as identity primary key, kind text not null CHECK (kind IN ('post', 'photo')), created_on date not null default '2026-10-01', UNIQUE (thing_id, kind))"
CREATE TABLE
```


One row per thing that can be commented on, carrying a key and a kind - and a unique constraint on the pair, which looks redundant beside the primary key and is the piece that makes the next part work.

```console runnable
$ psql -c "CREATE TABLE pl_posts2 (thing_id bigint primary key, kind text not null GENERATED ALWAYS AS ('post') STORED, title text not null, FOREIGN KEY (thing_id, kind) REFERENCES pl_things (thing_id, kind) ON DELETE CASCADE)"
CREATE TABLE
$ psql -c "CREATE TABLE pl_photos2 (thing_id bigint primary key, kind text not null GENERATED ALWAYS AS ('photo') STORED, caption text not null, FOREIGN KEY (thing_id, kind) REFERENCES pl_things (thing_id, kind) ON DELETE CASCADE)"
CREATE TABLE
```


Each concrete table's key *is* a thing key, and each carries a generated column whose value is a constant - the kind that table is. The foreign key then references the pair, so a row in the posts table can only attach to a thing whose kind is post. That is the whole trick: the kind cannot be wrong, because one side of it is generated and the other is checked.

Inserting a parent now takes two statements, and this is the shape to use.

```console runnable
$ psql -c "WITH t AS (INSERT INTO pl_things (kind) VALUES ('post') RETURNING thing_id) INSERT INTO pl_posts2 (thing_id, title) SELECT thing_id, 'Release notes' FROM t"
INSERT 0 1
$ psql -c "WITH t AS (INSERT INTO pl_things (kind) VALUES ('photo') RETURNING thing_id) INSERT INTO pl_photos2 (thing_id, caption) SELECT thing_id, 'Office cat' FROM t"
INSERT 0 1
```


The thing is inserted, its generated key comes back through `RETURNING`, and the concrete row is inserted with it, all in one statement so there is no window where a thing exists with nothing attached. [[subqueries-ctes-and-sets]] covers writing data in a `WITH` clause.

```console runnable
$ psql -tA -F '|' -c "select thing_id, kind, created_on from pl_things order by thing_id"
1|post|2026-10-01
2|photo|2026-10-01
```


Two things, with their kinds and a column every parent now shares - which is the other reason to reach for this design. Anything true of everything commentable has one place to live.

```console runnable
$ psql -c "INSERT INTO pl_posts2 (thing_id, title) VALUES (2, 'Wrong kind')" 2>&1 | head -3
ERROR:  insert or update on table "pl_posts2" violates foreign key constraint "pl_posts2_thing_id_kind_fkey"
DETAIL:  Key (thing_id, kind)=(2, post) is not present in table "pl_things".
```


A post row cannot attach to the photo's thing: the pair does not exist, because that thing's kind is photo and this table's kind column generates post.

```console runnable
$ psql -c "INSERT INTO pl_posts2 (thing_id, title) VALUES (99, 'No such thing')" 2>&1 | head -3
ERROR:  insert or update on table "pl_posts2" violates foreign key constraint "pl_posts2_thing_id_kind_fkey"
DETAIL:  Key (thing_id, kind)=(99, post) is not present in table "pl_things".
```


And it cannot attach to a thing that is not there at all.

Now the child, which is the point of the whole exercise.

```console runnable
$ psql -c "CREATE TABLE pl_c3 (c_id bigint generated always as identity primary key, thing_id bigint not null references pl_things ON DELETE CASCADE, body text not null)"
CREATE TABLE
```


One foreign key. One column. No check constraint, no kind column, nothing that has to be edited when a fourth parent type is added - a new concrete table references the things table and the comments work on it immediately.

```console runnable
$ psql -c "INSERT INTO pl_c3 (thing_id, body) VALUES (1, 'first'), (1, 'second'), (2, 'nice cat')"
INSERT 0 3
$ psql -c "INSERT INTO pl_c3 (thing_id, body) VALUES (99, 'nobody home')" 2>&1 | head -2
ERROR:  insert or update on table "pl_c3" violates foreign key constraint "pl_c3_thing_id_fkey"
DETAIL:  Key (thing_id)=(99) is not present in table "pl_things".
```


Three comments, and a comment on a thing that does not exist refused by the only constraint there is.

```console runnable
$ psql -c "select c.c_id, t.kind, coalesce(p.title, h.caption) as parent from pl_c3 c join pl_things t using (thing_id) left join pl_posts2 p using (thing_id) left join pl_photos2 h using (thing_id) order by c.c_id"
 c_id | kind  |    parent
------+-------+---------------
    1 | post  | Release notes
    2 | post  | Release notes
    3 | photo | Office cat
(3 rows)
```


Reading a comment with its parent still needs a left join per concrete table, because the title and the caption are different columns in different tables - that part no design avoids. What this one gives you is everything that does not need the concrete row.

```console runnable
$ psql -tA -F '|' -c "select t.kind, count(*) from pl_c3 c join pl_things t using (thing_id) group by t.kind order by t.kind"
photo|1
post|2
```


Comments per kind, from a join to the shared table alone.

```console runnable
$ psql -c "select t.thing_id, t.kind, count(c.c_id) as comments from pl_things t left join pl_c3 c using (thing_id) group by t.thing_id, t.kind order by t.thing_id"
 thing_id | kind  | comments
----------+-------+----------
        1 | post  |        2
        2 | photo |        1
(2 rows)
```


And every thing with its comment count, including the ones with none, which in the kind-and-number design would have been a union of two left joins.

```console runnable
$ psql -c "DELETE FROM pl_things WHERE thing_id = 1" -c "select count(*) as comments from pl_c3" -c "select count(*) as posts from pl_posts2"
DELETE 1
 comments
----------
        1
(1 row)

 posts
-------
     0
(1 row)
```


Deleting the thing deletes the post and the comments with it, through two cascades - the concrete table's and the child's. The shared row is the identity of the parent, so removing it removes the parent.

```console runnable
$ psql -tA -F '|' -c "select conname, pg_get_constraintdef(oid) from pg_constraint where conrelid = 'pl_posts2'::regclass order by conname"
pl_posts2_kind_not_null|NOT NULL kind
pl_posts2_pkey|PRIMARY KEY (thing_id)
pl_posts2_thing_id_kind_fkey|FOREIGN KEY (thing_id, kind) REFERENCES pl_things(thing_id, kind) ON DELETE CASCADE
pl_posts2_thing_id_not_null|NOT NULL thing_id
pl_posts2_title_not_null|NOT NULL title
```


The constraints on a concrete table read back in full: its own key, the pair reference, and the not-null constraints PostgreSQL 18 keeps as named rows like any other.

The costs are real. Every parent insert is two inserts. Every parent table carries a redundant kind column. The shared table is a single sequence and a single hot row source for every kind of parent at once. And a query that wants a post by its title now goes through two tables. In exchange, the child side is as simple as a one-to-many link, and stays that way as parents are added.

## A table per parent

The fourth design refuses the question. If comments on posts and comments on photos are different things, give them different tables.

```console runnable
$ psql -c "CREATE TABLE pl_pc (c_id bigint generated always as identity primary key, post_id bigint not null references pl_posts ON DELETE CASCADE, body text not null)"
CREATE TABLE
$ psql -c "CREATE TABLE pl_hc (c_id bigint generated always as identity primary key, photo_id bigint not null references pl_photos ON DELETE CASCADE, body text not null, exposure text)"
CREATE TABLE
```


Note the extra column on the photo comments: an exposure note means nothing on a post. That is the argument for this design - per-parent columns have somewhere to live, and each table is an ordinary one-to-many child with an ordinary foreign key.

```console runnable
$ psql -c "WITH p AS (INSERT INTO pl_posts (title) VALUES ('Second release') RETURNING post_id) INSERT INTO pl_pc (post_id, body) SELECT post_id, b FROM p, (VALUES ('first'), ('second')) AS v(b)" -c "INSERT INTO pl_hc (photo_id, body, exposure) VALUES (1, 'nice cat', 'f/2.8')"
INSERT 0 2
INSERT 0 1
```


Two comments on a new post and one on the photo.

```console runnable
$ psql -c "CREATE VIEW pl_all_comments AS select c_id, 'post' as kind, post_id as parent_id, body from pl_pc union all select c_id, 'photo', photo_id, body from pl_hc"
CREATE VIEW
$ psql -c "select * from pl_all_comments order by kind, c_id"
 c_id | kind  | parent_id |   body
------+-------+-----------+----------
    1 | photo |         1 | nice cat
    1 | post  |         4 | first
    2 | post  |         4 | second
(3 rows)
```


The view is what makes them one thing again for the queries that want everything. [[views]] covers the form; the columns the two tables do not share are simply left out of it.

```console runnable
$ psql -tA -F '|' -c "select kind, count(*) from pl_all_comments group by kind order by kind"
photo|1
post|2
```


Counting across both is counting over the view, and the planner reads both tables.

```console runnable
$ psql -c "INSERT INTO pl_all_comments VALUES (9, 'post', 1, 'through the view')" 2>&1 | head -3
ERROR:  cannot insert into view "pl_all_comments"
DETAIL:  Views containing UNION, INTERSECT, or EXCEPT are not automatically updatable.
HINT:  To enable inserting into the view, provide an INSTEAD OF INSERT trigger or an unconditional ON INSERT DO INSTEAD rule.
```


Writing through it is not automatic - a view over a union has no way to know which table a row belongs in, and the hint names the two mechanisms that can be given one.

```console runnable
$ psql -c "DELETE FROM pl_posts WHERE title = 'Second release'" -c "select count(*) as post_comments from pl_pc" -c "select count(*) as photo_comments from pl_hc"
DELETE 1
 post_comments
---------------
             0
(1 row)

 photo_comments
----------------
              1
(1 row)
```


And deleting a parent cascades within its own table, as it would in any one-to-many relationship, leaving the other table untouched. Every guarantee is an ordinary foreign key guarantee, which is the appeal.

## Reading the prices

Four designs, one child, and the same question asked of each: what can go wrong, and what does it cost.

```console runnable
$ psql -tA -F '|' -c "select 'kind and id' as design, count(*) filter (where parent_kind = 'post' and not exists (select 1 from pl_posts p where p.post_id = parent_id)) + count(*) filter (where parent_kind = 'photo' and not exists (select 1 from pl_photos h where h.photo_id = parent_id)) as orphans from pl_c1"
kind and id|2
```


The kind-and-number table has two orphans: one from an insert nothing checked and one from a delete nothing stopped. The other three have none and cannot have any, which is not a statement about how carefully they were used.

```console runnable
$ psql -tA -F '|' -c "select relname, count(*) filter (where contype = 'f') as foreign_keys, count(*) filter (where contype = 'c') as checks from pg_class c join pg_constraint n on n.conrelid = c.oid where relname in ('pl_c1', 'pl_c2', 'pl_c3', 'pl_pc', 'pl_hc') group by relname order by relname"
pl_c1|0|1
pl_c2|2|1
pl_c3|1|0
pl_hc|1|0
pl_pc|1|0
```


The constraint count says it plainly. The kind-and-number child has no foreign keys and one check. The nullable-columns child has one foreign key per parent and a check that has to be rewritten per parent. The shared-key child and the two per-parent children have one foreign key each and nothing else.

```console runnable
$ psql -tA -F '|' -c "select relname, (select count(*) from pg_index i where i.indrelid = c.oid) as indexes from pg_class c where relname in ('pl_c1', 'pl_c2', 'pl_c3', 'pl_pc', 'pl_hc') order by relname"
pl_c1|1
pl_c2|3
pl_c3|1
pl_hc|1
pl_pc|1
```


And the index count follows the same shape: one per table for the key, plus one per parent for the design that has a column per parent.

So, to choose. Use the per-parent tables when the children differ per parent, or when there are two parents and there will always be two. Use the shared key when the parent list will grow, when something is true of every parent, or when other tables will want to reference any parent too - it is the only design that stays still while the schema grows around it. Use the nullable columns for a small fixed set of parents where you want full integrity and no extra table. Use the kind and the number when the parents are genuinely open-ended and a dangling reference is survivable - and when you do, write the orphan query at the same time as the table, and run it.

## Other engines

MySQL has all the pieces, with its own messages.

```console runnable
$ mysql learner -e "DROP TABLE IF EXISTS pl_c2, pl_c1, pl_p, pl_h"
$ mysql learner -e "CREATE TABLE pl_p (id int primary key, title varchar(40)); CREATE TABLE pl_h (id int primary key, caption varchar(40)); INSERT INTO pl_p VALUES (1, 'Release notes'); INSERT INTO pl_h VALUES (1, 'Office cat')"
```


The kind-and-number design behaves the same way, which is to say it does not behave at all.

```console runnable
$ mysql learner -e "CREATE TABLE pl_c1 (c_id int auto_increment primary key, parent_kind varchar(8) not null, parent_id int not null, body varchar(40) not null, CHECK (parent_kind IN ('post', 'photo')))"
$ mysql learner -e "INSERT INTO pl_c1 (parent_kind, parent_id, body) VALUES ('post', 999, 'nobody home'); SELECT count(*) AS rows_in FROM pl_c1"
rows_in
1
```


A comment on post nine hundred and ninety-nine, in the table, counted.

```console runnable
$ mysql learner -e "INSERT INTO pl_c1 (parent_kind, parent_id, body) VALUES ('video', 1, 'wrong kind')" 2>&1 | head -2
ERROR 3819 (HY000) at line 1: Check constraint 'pl_c1_chk_1' is violated.
```


The check on the kind column does fire - MySQL has enforced check constraints since 8.0.16, and before that it parsed them and ignored them, which is worth knowing about any older schema. The constraint is named after the table and a number because it was written without a name.

```console runnable
$ mysql learner -e "CREATE TABLE pl_c2 (c_id int auto_increment primary key, post_id int null, photo_id int null, body varchar(40) not null, CONSTRAINT one_parent CHECK ((post_id is not null) + (photo_id is not null) = 1), FOREIGN KEY (post_id) REFERENCES pl_p (id), FOREIGN KEY (photo_id) REFERENCES pl_h (id))"
```


`num_nonnulls` is PostgreSQL's; the portable spelling adds the boolean expressions, because a boolean is a number here.

```console runnable
$ mysql learner -e "INSERT INTO pl_c2 (post_id, body) VALUES (1, 'first')"
$ mysql learner -e "INSERT INTO pl_c2 (post_id, photo_id, body) VALUES (1, 1, 'about both')" 2>&1 | head -2
ERROR 3819 (HY000) at line 1: Check constraint 'one_parent' is violated.
```


Two parents at once is refused by the named check.

```console runnable
$ mysql learner -e "INSERT INTO pl_c2 (post_id, body) VALUES (999, 'nobody home')" 2>&1 | head -2
ERROR 1452 (23000) at line 1: Cannot add or update a child row: a foreign key constraint fails (`learner`.`pl_c2`, CONSTRAINT `pl_c2_ibfk_1` FOREIGN KEY (`post_id`) REFERENCES `pl_p` (`id`))
```


And a parent that does not exist is refused by the foreign key, with the whole constraint quoted back.

```console runnable
$ mysql learner -t -e "SELECT c_id, post_id, photo_id FROM pl_c2"
+------+---------+----------+
| c_id | post_id | photo_id |
+------+---------+----------+
|    1 |       1 |     NULL |
+------+---------+----------+
```


One row, with the unused parent column null. The generated-column trick behind the shared-key design works in MySQL too, with `GENERATED ALWAYS AS ('post') STORED` and a foreign key over the pair.

SQLite does the same with the usual caveat.

```console runnable
$ mkdir -p /home/learner/lab/pl && rm -f /home/learner/lab/pl/pl.db
$ sqlite3 /home/learner/lab/pl/pl.db "create table p (id integer primary key, title text); create table h (id integer primary key, caption text); insert into p values (1, 'Release notes'); insert into h values (1, 'Office cat');" "select count(*) from p;"
1
```


The check constraint is in the schema as written.

```console runnable
$ sqlite3 /home/learner/lab/pl/pl.db "create table c2 (c_id integer primary key, post_id integer references p, photo_id integer references h, body text not null, check ((post_id is not null) + (photo_id is not null) = 1));" ".schema c2"
CREATE TABLE c2 (c_id integer primary key, post_id integer references p, photo_id integer references h, body text not null, check ((post_id is not null) + (photo_id is not null) = 1));
```


Both spellings of the check work - a boolean is one or zero here as well.

```console runnable
$ sqlite3 /home/learner/lab/pl/pl.db "insert into c2 (post_id, body) values (1, 'first');" "insert into c2 (post_id, photo_id, body) values (1, 1, 'about both');" 2>&1 | head -2
Error: stepping, CHECK constraint failed: (post_id is not null) + (photo_id is not null) = 1 (19)
```


Two parents at once is refused, with the condition printed back rather than a constraint name, because this one was not given one.

```console runnable
$ sqlite3 /home/learner/lab/pl/pl.db "pragma foreign_keys = on; insert into c2 (post_id, body) values (999, 'nobody home');" 2>&1 | head -2
Error: stepping, FOREIGN KEY constraint failed (19)
```


The foreign key only refuses once the pragma has been turned on in the connection, which is the first thing to check in any SQLite schema that claims to have referential integrity.

```console runnable
$ sqlite3 /home/learner/lab/pl/pl.db "create table c1 (c_id integer primary key, parent_kind text not null check (parent_kind in ('post', 'photo')), parent_id integer not null, body text not null);" "insert into c1 (parent_kind, parent_id, body) values ('post', 999, 'nobody home');" "select count(*) from c1;"
1
```


And the kind-and-number design accepts its orphan here too, pragma or no pragma, because there is no foreign key to turn on.

```console runnable
$ sqlite3 /home/learner/lab/pl/pl.db "insert into c1 (parent_kind, parent_id, body) values ('video', 1, 'wrong kind');" 2>&1 | head -2
Error: stepping, CHECK constraint failed: parent_kind in ('post', 'photo') (19)
```


The kind is still checked.

```console runnable
$ sqlite3 -table /home/learner/lab/pl/pl.db "select c_id, post_id, photo_id, body from c2;"
+------+---------+----------+-------+
| c_id | post_id | photo_id | body  |
+------+---------+----------+-------+
| 1    | 1       |          | first |
+------+---------+----------+-------+
```


The nullable-columns table, printed as a table, with the column that is not in use empty. [[other-engines]] has the rest of the differences.

## Check yourself

```quiz
id: pl-why-no-fk
question: "A comment table has parent_kind and parent_id. Why can parent_id not have a foreign key?"
options:
  - text: Its values are keys of several different tables, and a foreign key references one
    correct: true
  - text: Because parent_kind is text rather than an enum
    correct: false
  - text: Because the column would have to be nullable
    correct: false
  - text: It can, as long as the referenced tables share a sequence
    correct: false
explain: "A foreign key is a promise that the value appears in one named table's key. Half the values here are not in that table, so the constraint cannot even be added later, and the integrity has to be re-implemented as a query somebody remembers to run."
```

```quiz
id: pl-not-equal-null
question: "A nullable post_id holds 1, null and null. Which rows does where post_id <> 1 return?"
options:
  - text: None, because the comparison is unknown for a null and unknown is not true
    correct: true
  - text: The two null rows, because they are not 1
    correct: false
  - text: All three, because the comparison is ignored
    correct: false
  - text: The row with 1, because <> is inverted for nulls
    correct: false
explain: "Three-valued logic: null <> 1 is unknown, and where keeps only true. Write post_id is distinct from 1 when the nulls should come back, which is almost always."
```

```quiz
id: pl-unique-nulls
question: "A plain unique index is created on a nullable column. How many rows may hold a null in it?"
options:
  - text: Any number, because two nulls are not equal
    correct: true
  - text: One, like any other value
    correct: false
  - text: None, because a unique index requires a value
    correct: false
  - text: One per transaction
    correct: false
explain: "Uniqueness constrains only the rows that have a value, which is usually what you want for an optional link. NULLS NOT DISTINCT, from PostgreSQL 15, makes the nulls collide so that only one row may be unlinked."
```

```quiz
id: pl-num-nonnulls
question: "What does CHECK (num_nonnulls(post_id, photo_id) = 1) enforce that a kind column cannot?"
options:
  - text: That exactly one parent is named, so neither both nor none is possible
    correct: true
  - text: That the parent exists
    correct: false
  - text: That the kind is one of the known values
    correct: false
  - text: That the columns are indexed
    correct: false
explain: "One column cannot hold two keys, so the kind-and-number design has no way to express both at once as an error. With a column per parent both is possible, which is why the check is the piece that makes the design sound. The parents themselves are guaranteed by the foreign keys."
```

```quiz
id: pl-generated-kind
question: "In the shared key design, what stops a row in the posts table attaching to a thing whose kind is photo?"
options:
  - text: A foreign key over the pair of columns, against a constant kind generated by the posts table
    correct: true
  - text: A check constraint on the things table
    correct: false
  - text: The primary key of the posts table
    correct: false
  - text: Nothing, it has to be enforced in the application
    correct: false
explain: "The concrete table generates its own kind as a constant and references (thing_id, kind) in the shared table, which needs the redundant-looking unique constraint on that pair. The kind cannot be wrong because one side is generated and the other is checked."
```

```quiz
id: pl-shared-key-cost
question: "What does the shared key design cost?"
options:
  - text: An extra table, an extra insert per parent, and a kind column on every concrete table
    correct: true
  - text: Referential integrity on the child side
    correct: false
  - text: The ability to put columns on the parent
    correct: false
  - text: A schema change whenever a parent type is added
    correct: false
explain: "The schema change is what it buys: a new parent table references the shared table and the children work on it immediately. What it costs is the extra row per parent, the two-statement insert, and a single key space shared by every kind of parent."
```

```quiz
id: pl-view-insert
question: "A view unions two per-parent comment tables. Why is an insert into it refused?"
options:
  - text: A view over a union cannot know which table a row belongs in, so it is not automatically updatable
    correct: true
  - text: Views are read only in PostgreSQL
    correct: false
  - text: The underlying tables have different columns
    correct: false
  - text: Because the kind column in the view is a constant
    correct: false
explain: "Only a simple view over one table gets automatic write support. The hint names the two ways to give a union view one: an INSTEAD OF trigger, or an unconditional DO INSTEAD rule."
```

```quiz
id: pl-add-a-parent
question: "A fourth kind of parent is added. Which design needs no change to the child table?"
options:
  - text: The shared key, since the new parent gets a row in the table the child already references
    correct: true
  - text: A nullable column per parent
    correct: false
  - text: A table per parent
    correct: false
  - text: All of them, since the child only stores a number
    correct: false
explain: "The nullable-columns design needs a column and a rewritten check; the per-parent design needs a table and a wider view. The kind-and-number design needs no schema change but no design enforces less. Only the shared key gains a parent without the child noticing."
```

```quiz
id: pl-choose
question: "When is the kind-and-number design the right choice?"
options:
  - text: When the set of parents is genuinely open ended and a dangling reference is survivable
    correct: true
  - text: When there are exactly two parents
    correct: false
  - text: When the child has columns that differ per parent
    correct: false
  - text: When every parent shares a column
    correct: false
explain: "An audit log naming the table a row was in, or a tagging scheme over a dozen tables, is the honest use: nothing could reference all of those, and a stale row is cosmetic. For anything you would be upset to lose, one of the other three."
```

```mistakes
- mistake: Shipping a kind-and-number link and assuming the database is keeping it honest.
  fix: It is keeping nothing honest. Write the orphan query when you write the table, name every parent in it, and run it on a schedule.
- mistake: Writing col <> value against a nullable column and losing every unlinked row.
  fix: Use is distinct from, or add or col is null. The comparison against a null is unknown, and where keeps only true.
- mistake: Expecting a unique constraint on an optional link to allow only one unlinked row.
  fix: Two nulls are not equal, so any number of them pass. Spell it NULLS NOT DISTINCT if one is the limit you meant.
- mistake: Adding a column per parent and leaving out the check that exactly one is set.
  fix: Without it a child can name two parents, or none, and both rows look valid. num_nonnulls over the columns, equal to one.
- mistake: Keeping a kind column beside the per-parent columns, to save a case expression.
  fix: Derive the kind from which column is filled in. A stored kind is a second copy of the same fact and can disagree with the first.
- mistake: Adding a fourth parent column and forgetting the check constraint and the queries that derive the kind.
  fix: The check has to be dropped and recreated with the new column in it, and every reader that lists the parents has to learn the new one. That is the cost of this design, and it is per parent.
- mistake: Inserting the shared row and the concrete row in two separate statements.
  fix: Do both in one statement with a WITH clause and RETURNING, or in one transaction. Between the two there is a parent with no body.
- mistake: Building a shared key table without the unique constraint on the key and the kind together.
  fix: The pair is what the concrete tables reference, and without it the generated kind proves nothing. It looks redundant beside the primary key and it is the whole mechanism.
- mistake: Writing through a view that unions the per-parent child tables.
  fix: It is not automatically updatable. Write to the right table, or give the view an INSTEAD OF trigger that decides which one.
- mistake: Trusting the integrity of these designs across engines without checking.
  fix: SQLite enforces foreign keys only when the pragma is set in that connection, and MySQL before 8.0.16 parsed check constraints and ignored them. Verify on the engine and version you are actually running.
```

## Practice

```task
id: xp-the-kind-and-the-number
title: "Live with a link the database does not check"
goal: |
  Work in `/home/learner/lab/pl-lab/kind`. The setup has built `xp_posts (post_id bigint generated
  always as identity primary key, title text)` with `Release notes` and `Archive`, `xp_photos
  (photo_id bigint generated always as identity primary key, caption text)` with one row, and
  `xp_notes (n_id bigint generated always as identity primary key, parent_kind text not null CHECK
  (parent_kind IN ('post', 'photo')), parent_id bigint not null, body text not null)` holding a
  note on post 1, a note on photo 1 and a note on post 2.

  Add a note about a post that does not exist, find out that the foreign key cannot be added
  afterwards either, delete the archive post and then account for the damage.

  Write four files:

  1. `inserted.txt`: one line - the number of rows in `xp_notes` after a note on post 999 has been
     added.
  2. `cannot.txt`: two lines, the error and its detail when a foreign key on `parent_id`
     referencing `xp_posts` is added to the table.
  3. `orphans.txt`: two lines, pipe separated - the note id and the parent id of every note whose
     parent does not exist, ordered by note id, after post 2 has been deleted.
  4. `joined.txt`: four lines, pipe separated - every note's id and its parent's title or caption,
     ordered by note id, with an empty field where there is no parent. Use the left join form so
     the orphans are not lost.
folder: /home/learner/lab/pl-lab/kind
setup: |
  mkdir -p /home/learner/lab/pl-lab/kind
  rm -f /home/learner/lab/pl-lab/kind/*.txt
  psql -q -c "DROP TABLE IF EXISTS xp_notes, xp_posts, xp_photos" 2>/dev/null
  psql -q -c "CREATE TABLE xp_posts (post_id bigint generated always as identity primary key, title text)" 2>/dev/null
  psql -q -c "CREATE TABLE xp_photos (photo_id bigint generated always as identity primary key, caption text)" 2>/dev/null
  psql -q -c "INSERT INTO xp_posts (title) VALUES ('Release notes'), ('Archive')" 2>/dev/null
  psql -q -c "INSERT INTO xp_photos (caption) VALUES ('Office cat')" 2>/dev/null
  psql -q -c "CREATE TABLE xp_notes (n_id bigint generated always as identity primary key, parent_kind text not null CHECK (parent_kind IN ('post', 'photo')), parent_id bigint not null, body text not null)" 2>/dev/null
  psql -q -c "INSERT INTO xp_notes (parent_kind, parent_id, body) VALUES ('post', 1, 'first'), ('photo', 1, 'nice cat'), ('post', 2, 'on the archive')" 2>/dev/null
hints:
  - "The orphan query has to name every parent table, with a not exists for each kind."
  - "The left join form joins each parent table on the kind and the key together, and coalesces the two titles."
  - "Two notes end up orphaned - one from the insert and one from the delete."
checks:
  - name: The orphan was accepted
    run: cd /home/learner/lab/pl-lab/kind && test -s inserted.txt && cat inserted.txt
    expect: "4"
  - name: The foreign key cannot be added afterwards
    run: cd /home/learner/lab/pl-lab/kind && test -s cannot.txt && cat cannot.txt
    expect: |
      ERROR:  insert or update on table "xp_notes" violates foreign key constraint "xp_notes_parent_id_fkey"
      DETAIL:  Key (parent_id)=(999) is not present in table "xp_posts".
  - name: Both orphans are found by hand
    run: cd /home/learner/lab/pl-lab/kind && test -s orphans.txt && cat orphans.txt
    expect: |
      3|2
      4|999
  - name: The left join keeps the notes with no parent
    run: cd /home/learner/lab/pl-lab/kind && test -s joined.txt && cat joined.txt
    expect: |
      1|Release notes
      2|Office cat
      3|
      4|
solution: |
  cd ~/lab/pl-lab/kind
  psql -q -c "INSERT INTO xp_notes (parent_kind, parent_id, body) VALUES ('post', 999, 'nobody home')"
  psql -q -tA -c "select count(*) from xp_notes" > inserted.txt
  psql -c "ALTER TABLE xp_notes ADD FOREIGN KEY (parent_id) REFERENCES xp_posts" 2>&1 | head -2 > cannot.txt
  psql -q -c "DELETE FROM xp_posts WHERE title = 'Archive'"
  psql -q -tA -F '|' -c "select n_id, parent_id from xp_notes where (parent_kind = 'post' and not exists (select 1 from xp_posts p where p.post_id = parent_id)) or (parent_kind = 'photo' and not exists (select 1 from xp_photos h where h.photo_id = parent_id)) order by n_id" > orphans.txt
  psql -q -tA -F '|' -c "select n.n_id, coalesce(p.title, h.caption) from xp_notes n left join xp_posts p on n.parent_kind = 'post' and p.post_id = n.parent_id left join xp_photos h on n.parent_kind = 'photo' and h.photo_id = n.parent_id order by n.n_id" > joined.txt
  cat inserted.txt cannot.txt orphans.txt joined.txt
```

```task
id: xp-one-column-per-parent
title: "Give each parent a column, and exactly one of them a value"
goal: |
  Work in `/home/learner/lab/pl-lab/columns`. The setup has built the same `xp_posts` and
  `xp_photos` as before, each with one row, and nothing else.

  Build `xp_c (c_id bigint generated always as identity primary key, post_id bigint references
  xp_posts, photo_id bigint references xp_photos, body text not null)` with a constraint named
  `xp_c_one_parent` saying exactly one of the two parent columns is filled in, insert one comment
  per parent, then collect the three refusals the design gives and index it properly.

  Write four files:

  1. `none.txt`: two lines, the error and its detail when a comment is inserted with no parent at
     all.
  2. `both.txt`: two lines, the error and its detail when a comment names both parents at once.
  3. `missing.txt`: two lines, the error and its detail when a comment names post 999.
  4. `idx.txt`: two lines, pipe separated - the name and the definition of each partial index you
     create, one per parent column, each covering only the rows where that column is not null,
     named `xp_c_photo` and `xp_c_post`, ordered by name.
folder: /home/learner/lab/pl-lab/columns
setup: |
  mkdir -p /home/learner/lab/pl-lab/columns
  rm -f /home/learner/lab/pl-lab/columns/*.txt
  psql -q -c "DROP TABLE IF EXISTS xp_c, xp_notes, xp_posts, xp_photos" 2>/dev/null
  psql -q -c "CREATE TABLE xp_posts (post_id bigint generated always as identity primary key, title text)" 2>/dev/null
  psql -q -c "CREATE TABLE xp_photos (photo_id bigint generated always as identity primary key, caption text)" 2>/dev/null
  psql -q -c "INSERT INTO xp_posts (title) VALUES ('Release notes')" 2>/dev/null
  psql -q -c "INSERT INTO xp_photos (caption) VALUES ('Office cat')" 2>/dev/null
hints:
  - "num_nonnulls counts how many of its arguments are not null."
  - "The first two refusals come from the check constraint and the third from a foreign key."
  - "A partial index takes a WHERE clause after the column list."
checks:
  - name: A comment about nothing is refused
    run: cd /home/learner/lab/pl-lab/columns && test -s none.txt && cat none.txt
    expect: |
      ERROR:  new row for relation "xp_c" violates check constraint "xp_c_one_parent"
      DETAIL:  Failing row contains (3, null, null, about nothing).
  - name: A comment about both is refused
    run: cd /home/learner/lab/pl-lab/columns && test -s both.txt && cat both.txt
    expect: |
      ERROR:  new row for relation "xp_c" violates check constraint "xp_c_one_parent"
      DETAIL:  Failing row contains (4, 1, 1, about both).
  - name: A parent that does not exist is refused
    run: cd /home/learner/lab/pl-lab/columns && test -s missing.txt && cat missing.txt
    expect: |
      ERROR:  insert or update on table "xp_c" violates foreign key constraint "xp_c_post_id_fkey"
      DETAIL:  Key (post_id)=(999) is not present in table "xp_posts".
  - name: One partial index per parent
    run: cd /home/learner/lab/pl-lab/columns && test -s idx.txt && cat idx.txt
    expect: |
      xp_c_photo|CREATE INDEX xp_c_photo ON public.xp_c USING btree (photo_id) WHERE (photo_id IS NOT NULL)
      xp_c_post|CREATE INDEX xp_c_post ON public.xp_c USING btree (post_id) WHERE (post_id IS NOT NULL)
solution: |
  cd ~/lab/pl-lab/columns
  psql -q -c "CREATE TABLE xp_c (c_id bigint generated always as identity primary key, post_id bigint references xp_posts, photo_id bigint references xp_photos, body text not null, CONSTRAINT xp_c_one_parent CHECK (num_nonnulls(post_id, photo_id) = 1))"
  psql -q -c "INSERT INTO xp_c (post_id, body) VALUES (1, 'first')"
  psql -q -c "INSERT INTO xp_c (photo_id, body) VALUES (1, 'nice cat')"
  psql -c "INSERT INTO xp_c (body) VALUES ('about nothing')" 2>&1 | head -2 > none.txt
  psql -c "INSERT INTO xp_c (post_id, photo_id, body) VALUES (1, 1, 'about both')" 2>&1 | head -2 > both.txt
  psql -c "INSERT INTO xp_c (post_id, body) VALUES (999, 'nobody home')" 2>&1 | head -2 > missing.txt
  psql -q -c "CREATE INDEX xp_c_post ON xp_c (post_id) WHERE post_id IS NOT NULL"
  psql -q -c "CREATE INDEX xp_c_photo ON xp_c (photo_id) WHERE photo_id IS NOT NULL"
  psql -q -tA -F '|' -c "select indexname, indexdef from pg_indexes where tablename = 'xp_c' and indexname <> 'xp_c_pkey' order by indexname" > idx.txt
  cat none.txt both.txt missing.txt idx.txt
```

```task
id: xp-the-shared-key
title: "Give every parent one identity to be referenced by"
goal: |
  Work in `/home/learner/lab/pl-lab/shared`. The setup has built the shared table `xp_things
  (thing_id bigint generated always as identity primary key, kind text not null CHECK (kind IN
  ('post', 'photo')), UNIQUE (thing_id, kind))` and the two concrete tables `xp_p (thing_id bigint
  primary key, kind text not null GENERATED ALWAYS AS ('post') STORED, title text not null,
  CONSTRAINT xp_p_thing FOREIGN KEY (thing_id, kind) REFERENCES xp_things (thing_id, kind) ON
  DELETE CASCADE)` and `xp_h`, the same with `('photo')` and a caption. A post thing and a photo
  thing already exist, numbered 1 and 2, with their concrete rows.

  Build the child table `xp_cm (c_id bigint generated always as identity primary key, thing_id
  bigint not null references xp_things ON DELETE CASCADE, body text not null)`, put two comments on
  the post and one on the photo, then show what the design guarantees and what a delete takes.

  Write four files:

  1. `wrongkind.txt`: two lines, the error and its detail when a row is inserted into `xp_p` for
     thing 2, which is a photo.
  2. `counts.txt`: two lines, pipe separated - each kind and the number of comments on things of
     that kind, ordered by kind, read without touching either concrete table.
  3. `cascade.txt`: one line, pipe separated - the number of comments and the number of rows in
     `xp_p`, after thing 1 has been deleted from `xp_things`.
  4. `defs.txt`: one line, pipe separated - the name and definition of the foreign key on `xp_p`.
folder: /home/learner/lab/pl-lab/shared
setup: |
  mkdir -p /home/learner/lab/pl-lab/shared
  rm -f /home/learner/lab/pl-lab/shared/*.txt
  psql -q -c "DROP TABLE IF EXISTS xp_cm, xp_p, xp_h, xp_things" 2>/dev/null
  psql -q -c "CREATE TABLE xp_things (thing_id bigint generated always as identity primary key, kind text not null CHECK (kind IN ('post', 'photo')), UNIQUE (thing_id, kind))" 2>/dev/null
  psql -q -c "CREATE TABLE xp_p (thing_id bigint primary key, kind text not null GENERATED ALWAYS AS ('post') STORED, title text not null, CONSTRAINT xp_p_thing FOREIGN KEY (thing_id, kind) REFERENCES xp_things (thing_id, kind) ON DELETE CASCADE)" 2>/dev/null
  psql -q -c "CREATE TABLE xp_h (thing_id bigint primary key, kind text not null GENERATED ALWAYS AS ('photo') STORED, caption text not null, CONSTRAINT xp_h_thing FOREIGN KEY (thing_id, kind) REFERENCES xp_things (thing_id, kind) ON DELETE CASCADE)" 2>/dev/null
  psql -q -c "WITH t AS (INSERT INTO xp_things (kind) VALUES ('post') RETURNING thing_id) INSERT INTO xp_p (thing_id, title) SELECT thing_id, 'Release notes' FROM t" 2>/dev/null
  psql -q -c "WITH t AS (INSERT INTO xp_things (kind) VALUES ('photo') RETURNING thing_id) INSERT INTO xp_h (thing_id, caption) SELECT thing_id, 'Office cat' FROM t" 2>/dev/null
hints:
  - "The kind column of a concrete table is generated, so it cannot be given a value - insert the key and the title only."
  - "Counting per kind needs only the child and the shared table."
  - "Deleting the shared row cascades twice, once into the concrete table and once into the comments."
checks:
  - name: A post row cannot attach to a photo
    run: cd /home/learner/lab/pl-lab/shared && test -s wrongkind.txt && cat wrongkind.txt
    expect: |
      ERROR:  insert or update on table "xp_p" violates foreign key constraint "xp_p_thing"
      DETAIL:  Key (thing_id, kind)=(2, post) is not present in table "xp_things".
  - name: The comments count per kind without the concrete tables
    run: cd /home/learner/lab/pl-lab/shared && test -s counts.txt && cat counts.txt
    expect: |
      photo|1
      post|2
  - name: Deleting the shared row took both
    run: cd /home/learner/lab/pl-lab/shared && test -s cascade.txt && cat cascade.txt
    expect: "1|0"
  - name: The foreign key is over the pair
    run: cd /home/learner/lab/pl-lab/shared && test -s defs.txt && cat defs.txt
    expect: "xp_p_thing|FOREIGN KEY (thing_id, kind) REFERENCES xp_things(thing_id, kind) ON DELETE CASCADE"
solution: |
  cd ~/lab/pl-lab/shared
  psql -q -c "CREATE TABLE xp_cm (c_id bigint generated always as identity primary key, thing_id bigint not null references xp_things ON DELETE CASCADE, body text not null)"
  psql -q -c "INSERT INTO xp_cm (thing_id, body) VALUES (1, 'first'), (1, 'second'), (2, 'nice cat')"
  psql -c "INSERT INTO xp_p (thing_id, title) VALUES (2, 'Wrong kind')" 2>&1 | head -2 > wrongkind.txt
  psql -q -tA -F '|' -c "select t.kind, count(*) from xp_cm c join xp_things t using (thing_id) group by t.kind order by t.kind" > counts.txt
  psql -q -c "DELETE FROM xp_things WHERE thing_id = 1"
  psql -q -tA -F '|' -c "select (select count(*) from xp_cm), (select count(*) from xp_p)" > cascade.txt
  psql -q -tA -F '|' -c "select conname, pg_get_constraintdef(oid) from pg_constraint where conrelid = 'xp_p'::regclass and contype = 'f'" > defs.txt
  cat wrongkind.txt counts.txt cascade.txt defs.txt
```
