---
id: when-to-normalize
title: "When to normalize"
summary: "What the two shapes cost in bytes, which constraints a document can carry and which one it cannot, the generated column that promotes a field without rewriting the query, and the three shapes measured side by side."
minutes: 55
objectives:
  - "Measure what the same five fields cost as columns and as one document"
  - "Say which constraints a document column can carry and which one needs a column"
  - "Promote a document field to a stored or virtual generated column"
  - "Read the estimate each shape gets and the plan each one can have"
  - "Choose the hybrid shape from the questions and the constraints a table needs"
---

The six lessons before this one were about what a document column can do. This
one is about when to use one, which is a different question and the only one
that reaches a schema. The answer is never all of it and never none of it: it
is a list of fields, and the list comes from the queries you ask and the
constraints you need rather than from a preference about shapes.

The lab is the same five fields twice. One table holds them as six columns,
with the types and the defaults and the not null markers written down. The
other holds them as one document in one jsonb column, with nothing written
down at all. Both have two thousand rows of identical data, so every
measurement in the lesson is a measurement of the shape rather than of the
contents.

Six things separate them, and all six are measured here: what the storage
costs, which wrong values each one refuses, which constraints each one can
carry, what the planner knows about each one, which plans an index can give
each one, and what it costs to add a field later. The module on [[modelling]]
made the general case for normalising; this lesson is the same argument with
the numbers in it, and it ends with the shape most real tables want, which is
neither of the two.

Both tables are already in the database, with two thousand rows each, and a
small table of valid tags beside them for the foreign key later on.

## What the two shapes cost

The first reading is the whole table, because a shape that costs twice as much
is worth knowing about before anything else.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select pg_relation_size('wn_c1') as columns_bytes, pg_relation_size('wn_d1') as document_bytes, round(pg_relation_size('wn_d1')::numeric / pg_relation_size('wn_c1'), 2) as ratio"
122880|253952|2.07
```

The columns occupy a hundred and twenty two thousand eight hundred and eighty
bytes and the documents two hundred and fifty three thousand nine hundred and
fifty two, which is a ratio of just over two. That is for the same two thousand
rows of the same five fields, so the document shape is paying for something.

The same comparison for one row says what it is paying for.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select (select pg_column_size(c) from wn_c1 c where c.id = 1) as one_row_as_columns, (select pg_column_size(d) from wn_d1 d where d.id = 1) as one_row_as_document"
49|113
```

Forty nine bytes as columns and a hundred and thirteen as a document. The
column row is a twenty four byte tuple header and the fields packed after it
with no names anywhere, because the names are in the catalogue once for the
whole table. The document row carries the keys.

That is measurable directly.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select (select sum(pg_column_size(doc)) from wn_d1) as document_bytes, (select sum(length(k)) from wn_d1, jsonb_object_keys(doc) k) as key_name_bytes"
172240|30000
```

A hundred and seventy two thousand two hundred and forty bytes of documents, of
which thirty thousand are key names. Every one of the two thousand documents
stores the characters of every key it has, so fifteen bytes of key names per
row became thirty thousand bytes of table. The overhead is not the quotes and
it is not the braces: it is the names, repeated once per row, which is the
price of a shape nobody declared.

The two tables, as the server sees them.

```console runnable
$ psql -w -d learner -c "\d wn_c1"
               Table "public.wn_c1"
 Column |  Type   | Collation | Nullable | Default 
--------+---------+-----------+----------+---------
 id     | integer |           | not null | 
 name   | text    |           | not null | 
 n      | integer |           | not null | 0
 ok     | boolean |           | not null | true
 level  | integer |           |          | 
 tag    | text    |           |          | 
Indexes:
    "wn_c1_pkey" PRIMARY KEY, btree (id)
```

```console runnable
$ psql -w -d learner -c "\d wn_d1"
               Table "public.wn_d1"
 Column |  Type   | Collation | Nullable | Default 
--------+---------+-----------+----------+---------
 id     | integer |           | not null | 
 doc    | jsonb   |           | not null | 
Indexes:
    "wn_d1_pkey" PRIMARY KEY, btree (id)
```

Six columns against two. The column table says that id is an integer and not
null, that name is text and not null, that n is an integer and not null with a
default of zero, that ok is a boolean and not null with a default of true, and
that level and tag are nullable. The document table says that doc is jsonb and
not null, and that is every statement it makes about the five fields inside.

## What the column refuses and the document accepts

Everything in the column table's description is a rule the server enforces.
Start with the defaults and the not null markers, because they are the rules
most often relied on without being noticed.

A row that leaves out n gets the default.

```console runnable
$ psql -w -d learner -c "insert into wn_c1 (id, name) values (2001, 'no-n')"
INSERT 0 1
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select n, ok from wn_c1 where id = 2001"
0|t
```

Zero and true, which is what the defaults said. A row that leaves out name is a
different matter.

```console runnable
$ psql -w -d learner -c "insert into wn_c1 (id) values (2002)"
ERROR:  null value in column "name" of relation "wn_c1" violates not-null constraint
DETAIL:  Failing row contains (2002, null, 0, t, null, null).
```

Refused, and the detail line prints the row it refused so the application can
see which value was missing. The same two inserts into the document table.

```console runnable
$ psql -w -d learner -c "insert into wn_d1 values (2001, '{\"name\": \"no-n\"}')"
INSERT 0 1
```

```console runnable
$ psql -w -d learner -c "insert into wn_d1 values (2002, '{\"name\": \"null-n\", \"n\": null}')"
INSERT 0 1
```

Both accepted. The first has no n key at all and the second has an n key whose
value is the JSON null, and the table had nothing to say about either, because
a jsonb column's only rule is that the value is a document.

Those two documents are now different from each other and different from the
two thousand that came before, and the difference is visible only if you ask
for it.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select count(*) filter (where doc ? 'n') as key_present, count(*) filter (where doc -> 'n' = 'null'::jsonb) as the_json_null, count(*) filter (where not (doc ? 'n')) as key_missing from wn_d1"
2001|1|1
```

Two thousand and one documents have the key, one of them has the JSON null, and
one does not have the key at all. Reading the value shows the same thing from
the other side.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select id, coalesce((doc -> 'n')::text, 'sql null') as as_a_document, coalesce(doc ->> 'n', 'sql null') as as_text from wn_d1 where id in (2001, 2002) order by id"
2001|sql null|sql null
2002|null|sql null
```

The document with no key gives a SQL null both ways. The document with the JSON
null gives the three characters of the JSON null when read as a document and a
SQL null when read as text, which is the difference the lesson on querying
documents measured with the two arrow operators. Here it matters for a
different reason: the column shape has one way to be absent and
the document shape has two, and a query that handles one of them handles half
the rows.

Now the wrong type. A text value into an integer column.

```console runnable
$ psql -w -d learner -c "insert into wn_c1 (id, name, n) values (2003, 'string-n', 'x')"
ERROR:  invalid input syntax for type integer: "x"
LINE 1: ...sert into wn_c1 (id, name, n) values (2003, 'string-n', 'x')
                                                                   ^
```

Refused at the point of insert, with the position of the value in the
statement. The same value into the document.

```console runnable
$ psql -w -d learner -c "insert into wn_d1 values (2003, '{\"name\": \"string-n\", \"n\": \"x\"}')"
INSERT 0 1
```

Accepted, because the string x is a perfectly good JSON string. Nothing is
wrong until something reads it as a number.

```console runnable
$ psql -w -d learner -c "select max((doc ->> 'n')::int) as biggest_n from wn_d1"
ERROR:  invalid input syntax for type integer: "x"
```

The same message the column gave, from a query rather than from an insert. That
is the whole of the difference: the column shape fails at write time, with one
row named, at the moment somebody could still fix it. The document shape fails
at read time, in a query that worked yesterday, and the row that broke it was
written at some point in the past by something nobody is looking at any more.

What the document column now holds, counted by shape.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select coalesce(jsonb_typeof(doc -> 'n'), 'key missing') as shape, count(*) as documents from wn_d1 group by 1 order by 1"
key missing|1
null|1
number|2000
string|1
```

Two thousand numbers, one string, one JSON null and one document with no n key
at all. Four shapes in a field the application believes is an integer, and
every one of them arrived through an insert the server accepted.

## Constraints the document can still have

A document column is not beyond the reach of constraints. Most of what the
column shape gets for free can be written out by hand, and it is worth knowing
exactly how much.

The column shape's rules, from the catalogue.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select column_name, coalesce(column_default, 'none') as default_value, is_nullable from information_schema.columns where table_name = 'wn_c1' order by ordinal_position"
id|none|NO
name|none|NO
n|0|NO
ok|true|NO
level|none|YES
tag|none|YES
```

Two defaults and four not null markers, which the module on [[constraints]]
wrote one way and the module on [[creating-tables]] another. None of them is
longer than a word. The document shape can have the same rules, written as
checks over the document.

The first is that a name is present.

```console runnable
$ psql -w -d learner -c "alter table wn_d1 add constraint wn_d1_has_name check (doc ? 'name')"
ALTER TABLE
```

Accepted, because every one of the two thousand documents has a name. The
second is that n is a number.

```console runnable
$ psql -w -d learner -c "alter table wn_d1 add constraint wn_d1_n_is_a_number check (jsonb_typeof(doc -> 'n') = 'number')"
ERROR:  check constraint "wn_d1_n_is_a_number" of relation "wn_d1" is violated by some row
```

Refused, and the message is the important part: the constraint is violated by
some row, with no row named. Adding a constraint scans the whole table, and if
one row in a million fails the scan the statement fails and says nothing about
which row. Finding it is a query you write yourself.

Clear out the four documents the earlier inserts added and try again.

```console runnable
$ psql -w -q -d learner -tA -c "delete from wn_d1 where id > 2000" -c "delete from wn_c1 where id > 2000" -c "select count(*) as documents_left from wn_d1"
2000
```

```console runnable
$ psql -w -d learner -c "alter table wn_d1 add constraint wn_d1_n_is_a_number check (jsonb_typeof(doc -> 'n') = 'number')"
ALTER TABLE
```

Accepted now. From this point the document column has two of the rules the
column shape had, and they work.

```console runnable
$ psql -w -d learner -c "insert into wn_d1 values (2003, '{\"name\": \"string-n\", \"n\": \"x\"}')"
ERROR:  new row for relation "wn_d1" violates check constraint "wn_d1_n_is_a_number"
DETAIL:  Failing row contains (2003, {"n": "x", "name": "string-n"}).
```

Refused, with the failing row in the detail line, which is the same quality of
error the column gave. Note that the document printed in the message has its
keys sorted and its spacing normalised, because jsonb stores a parsed document
rather than the text that was typed.

Uniqueness is the next one, and it needs an index on the expression rather than
a constraint, because a unique constraint can only name a column.

```console runnable
$ psql -w -d learner -c "create unique index wn_d1_name on wn_d1 ((doc ->> 'name'))"
CREATE INDEX
```

```console runnable
$ psql -w -d learner -c "insert into wn_d1 values (2004, '{\"name\": \"n1\", \"n\": 1}')"
ERROR:  duplicate key value violates unique constraint "wn_d1_name"
DETAIL:  Key ((doc ->> 'name'::text))=(n1) already exists.
```

The duplicate is refused and the key printed in the detail line is the
expression itself, which is how to recognise this error when it arrives from
the application. So a document column can have not null through a check, a type
through a check, presence through a check and uniqueness through an index on an
expression. Four of the five rules, all of them longer to write than the column
version, and all of them real.

## The one constraint a document cannot have

The fifth rule is the foreign key, and it is the reason this lesson exists.

The column shape gets one in a line.

```console runnable
$ psql -w -d learner -c "alter table wn_c1 add constraint wn_c1_tag foreign key (tag) references wn_p1 (tag)"
ALTER TABLE
```

Accepted. The document shape cannot have one.

```console runnable
$ psql -w -d learner -c "alter table wn_d1 add constraint wn_d1_tag foreign key ((doc ->> 'tag')) references wn_p1 (tag)"
ERROR:  syntax error at or near "("
LINE 1: ...table wn_d1 add constraint wn_d1_tag foreign key ((doc ->> '...
                                                             ^
```

A syntax error at the opening parenthesis. A foreign key names columns, and
there is no spelling of it that takes an expression. That is not an oversight
in the grammar: a foreign key is enforced by an index lookup on the referenced
side and by triggers on both sides, and the referencing side has to be a column
for the triggers to know what changed.

What that costs is measurable. A bad tag into the column shape.

```console runnable
$ psql -w -d learner -c "insert into wn_c1 (id, name, tag) values (2005, 'bad-tag', 'green')"
ERROR:  insert or update on table "wn_c1" violates foreign key constraint "wn_c1_tag"
DETAIL:  Key (tag)=(green) is not present in table "wn_p1".
```

Refused, naming the key and the table it is not present in. The same bad tag
into the document.

```console runnable
$ psql -w -d learner -c "insert into wn_d1 values (2005, '{\"name\": \"bad-tag\", \"n\": 1, \"tag\": \"green\"}')"
INSERT 0 1
```

Accepted. The document now holds a tag that no row of the tag table has, and
the only way to know is to go looking.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select count(*) as orphan_tags from wn_d1 where not exists (select 1 from wn_p1 p where p.tag = wn_d1.doc ->> 'tag')"
1
```

One orphan, found by a query somebody had to think to write. In a real system
that query is a nightly job, or it is nothing, and the tag stays.

## Promoting a field to a column

The answer is not to give up the document. It is to take the one field that
needs a column out of the document and leave the rest alone, and the server has
a feature for exactly that: a generated column, whose value is an expression
over the other columns of the same row. The module on
[[changing-a-live-schema]] used them for a different purpose; here the
expression reads the document.

```console runnable
$ psql -w -d learner -c "alter table wn_d1 add column tag text generated always as (doc ->> 'tag') stored"
ALTER TABLE
```

The column tag is now text, computed from the document, and the table has a
column where before it had a key. Nothing in any existing query changes, because
the document still has the key too.

With a real column there, the foreign key is available.

```console runnable
$ psql -w -d learner -c "alter table wn_d1 add constraint wn_d1_tag_fk foreign key (tag) references wn_p1 (tag)"
ERROR:  insert or update on table "wn_d1" violates foreign key constraint "wn_d1_tag_fk"
DETAIL:  Key (tag)=(green) is not present in table "wn_p1".
```

Refused, because the orphan from a moment ago is still there. That is the right
behaviour and it is what promotion is for: the constraint cannot be added until
the data satisfies it, which is the question the document shape was never asked.

Remove the four extra documents and add it.

```console runnable
$ psql -w -q -d learner -tA -c "delete from wn_d1 where id > 2000" -c "alter table wn_d1 add constraint wn_d1_tag_fk foreign key (tag) references wn_p1 (tag)" -c "select count(*) as documents_left from wn_d1"
2000
```

```console runnable
$ psql -w -d learner -c "insert into wn_d1 (id, doc) values (2005, '{\"name\": \"bad-tag\", \"n\": 1, \"tag\": \"green\"}')"
ERROR:  insert or update on table "wn_d1" violates foreign key constraint "wn_d1_tag_fk"
DETAIL:  Key (tag)=(green) is not present in table "wn_p1".
```

The tag is now enforced. A document with a tag that is not in the tag table is
refused at insert, by a foreign key, on a column that is computed from the
document. That is the whole technique.

Not null works the same way.

```console runnable
$ psql -w -d learner -c "alter table wn_d1 add column nm text not null generated always as (doc ->> 'name') stored"
ALTER TABLE
```

```console runnable
$ psql -w -d learner -c "insert into wn_d1 (id, doc) values (2006, '{\"tag\": \"red\", \"n\": 1}')"
ERROR:  null value in column "nm" of relation "wn_d1" violates not-null constraint
DETAIL:  Failing row contains (2006, {"n": 1, "tag": "red"}, red, null).
```

A document with no name is refused, and the detail line shows the row with a
null in the generated column. Note what the message is about: not the document
and not the missing key, but the column. That is the error the application will
see, and it reads as though a column were missing when what is missing is a key.

A generated column cannot be written to.

```console runnable
$ psql -w -d learner -c "update wn_d1 set nm = 'x' where id = 5"
ERROR:  column "nm" can only be updated to DEFAULT
DETAIL:  Column "nm" is a generated column.
```

The server says so plainly and names the reason. So there is no risk of the
column and the document disagreeing: the column is the document, evaluated.

Version eighteen added a second kind.

```console runnable
$ psql -w -d learner -c "alter table wn_d1 add column nv int generated always as ((doc ->> 'n')::int) virtual"
ALTER TABLE
```

A virtual generated column is computed when it is read rather than when it is
written. The difference is the storage.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select pg_relation_size('wn_c1') as columns_bytes, pg_relation_size('wn_d1') as document_bytes_now"
122880|524288
```

The document table went from two hundred and fifty three thousand nine hundred
and fifty two bytes to five hundred and twenty four thousand two hundred and
eighty eight, and the two stored columns are the whole of that increase, since
the virtual one added nothing. A stored generated column is a copy of a value
the document already holds, so promoting a field this way costs its bytes
twice.

The catalogue has a column for which kind each one is.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select attname, case attgenerated when 's' then 'stored' when 'v' then 'virtual' else 'plain' end as kind, atttypid::regtype as type from pg_attribute where attrelid = 'wn_d1'::regclass and attnum > 0 and not attisdropped order by attnum"
id|plain|integer
doc|plain|jsonb
tag|stored|text
nm|stored|text
nv|virtual|integer
```

Plain, plain, stored, stored, virtual. The letter in that column is s for
stored, v for virtual and the empty string for an ordinary column, which is
what the case expression is translating.

All three read the same way.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select id, nm, tag, nv from wn_d1 where id = 5"
5|n5|blue|5
```

Nothing in the query says which of them is stored and which is computed on the
spot, which is the point of the feature.

There is one thing a virtual column cannot do.

```console runnable
$ psql -w -d learner -c "create index wn_d1_nv on wn_d1 (nv)"
ERROR:  indexes on virtual generated columns are not supported
```

Not supported, in one line. A virtual generated column has no value on disk for
an index to point at, so the choice between the two kinds is the choice between
paying the bytes and being able to index the field. Promote a field to answer a
query faster, and it has to be stored. Promote it for a constraint or for
readability, and virtual is free.

What the document table now carries, in full.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select conname, contype, pg_get_constraintdef(oid) as definition from pg_constraint where conrelid = 'wn_d1'::regclass order by conname"
wn_d1_doc_not_null|n|NOT NULL doc
wn_d1_has_name|c|CHECK ((doc ? 'name'::text))
wn_d1_id_not_null|n|NOT NULL id
wn_d1_n_is_a_number|c|CHECK ((jsonb_typeof((doc -> 'n'::text)) = 'number'::text))
wn_d1_nm_not_null|n|NOT NULL nm
wn_d1_pkey|p|PRIMARY KEY (id)
wn_d1_tag_fk|f|FOREIGN KEY (tag) REFERENCES wn_p1(tag)
```

Seven rows. Two of them are the not null markers, which version seventeen
started recording in this catalogue as rows of their own. Two are the checks
written earlier, printed with the casts the parser added. One is the primary
key, one is the not null on the generated column, and one is the foreign key
that only exists because a field was promoted. That is a document column with
five constraints on its contents, which is as close to a declared shape as a
document gets.

## What the planner knows about each shape

Constraints are one half of what a declared column buys. The other half is
statistics, and the module on [[explain-and-the-planner]] showed how much a
plan depends on them. Both tables have just been vacuumed and analyzed, and the
same filter over both is a fair comparison.

The column.

```console runnable
$ psql -w -d learner -c "explain select count(*) from wn_c1 where n = 5" | grep -o "rows=[0-9]*" | head -2
rows=1
rows=20
```

Two estimates come out of the plan: the one row the aggregate produces and the
twenty rows the scan expects to find. Twenty is the estimate for n equals five.

The document, read with an arrow and a cast.

```console runnable
$ psql -w -d learner -c "explain select count(*) from wn_d1 where (doc ->> 'n')::int = 5" | grep -o "rows=[0-9]*" | head -2
rows=1
rows=10
```

Ten. The document, asked the same question with containment.

```console runnable
$ psql -w -d learner -c "explain select count(*) from wn_d1 where doc @> '{\"n\": 5}'" | grep -o "rows=[0-9]*" | head -2
rows=1
rows=20
```

Twenty. And the truth.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select (select count(*) from wn_c1 where n = 5) as in_the_columns, (select count(*) from wn_d1 where (doc ->> 'n')::int = 5) as in_the_documents"
20|20
```

Twenty in both tables, because the data is the same. So the column estimated
twenty, containment estimated twenty, and the cast estimated ten, which is the
default the planner uses for an equality on an expression it has never
measured. The first two numbers are statistics and the third is a guess.

Why, from the statistics themselves.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select tablename, attname, n_distinct, null_frac, array_length(most_common_vals, 1) as mcv_entries from pg_stats where tablename in ('wn_c1', 'wn_d1') order by tablename, attname"
wn_c1|id|-1|0|
wn_c1|level|10|0|10
wn_c1|n|100|0|100
wn_c1|name|-1|0|
wn_c1|ok|2|0|2
wn_c1|tag|2|0|2
wn_d1|doc|-1|0|
wn_d1|id|-1|0|
```

Six rows for the column table, one per column, each with a distinct count and a
null fraction and a most common values list. Two rows for the document table,
one for id and one for doc, and the one for doc describes whole documents: a
distinct count of minus one, which means every value is distinct, which is true
and useless. There is no row anywhere in that catalogue about the n inside the
document, because n is not a thing the server knows exists.

An expression index changes that, which the previous lesson measured for a
different expression.

```console runnable
$ psql -w -q -d learner -tA -F '|' -c "create index wn_d1_n on wn_d1 (((doc ->> 'n')::int))" -c "analyze wn_d1" -c "select tablename, attname, n_distinct, null_frac from pg_stats where tablename in ('wn_d1', 'wn_d1_n') order by tablename, attname"
wn_d1|doc|-1|0
wn_d1|id|-1|0
wn_d1|nm|-1|0
wn_d1|tag|2|0
wn_d1_n|int4|100|0
```

Four rows for the table and one row whose table name is the index. The server
keeps statistics for the expression as though it were a column, with a distinct
count of a hundred and a null fraction of zero, which are the real numbers for
n. The analyze is not optional and the index does not do it for you.

The estimate now.

```console runnable
$ psql -w -d learner -c "explain select count(*) from wn_d1 where (doc ->> 'n')::int = 5" | grep -o "rows=[0-9]*" | head -2
rows=1
rows=20
```

Twenty, the same as the column. So an expression index is two things: a way to
find rows, and the only way the planner ever learns anything about a value
inside a document.

Give the column table an index too, so the two shapes are on equal terms for
the next section.

```console runnable
$ psql -w -q -d learner -tA -c "create index wn_c1_n on wn_c1 (n)" -c "vacuum (analyze) wn_c1" -c "vacuum (analyze) wn_d1" -c "select count(*) as indexes from pg_index where indrelid in ('wn_c1'::regclass, 'wn_d1'::regclass)"
5
```

Five indexes over the two tables: a primary key each, the unique index on the
name expression, the index on the n expression and the new one on the column.

## What the index can do for each shape

With an index on each side, the plans are still not the same.

The smallest value in the column.

```console runnable
$ psql -w -d learner -c "explain (costs off) select min(n) from wn_c1"
                      QUERY PLAN                      
------------------------------------------------------
 Result
   InitPlan 1
     ->  Limit
           ->  Index Only Scan using wn_c1_n on wn_c1
(4 rows)
```

An index only scan. The server reads the first entry of the index and never
touches the table at all, which is the cheapest plan there is for this
question.

The smallest value in the document.

```console runnable
$ psql -w -d learner -c "explain (costs off) select min((doc ->> 'n')::int) from wn_d1"
                                QUERY PLAN                                
--------------------------------------------------------------------------
 Result
   InitPlan 1
     ->  Limit
           ->  Index Scan using wn_d1_n on wn_d1
                 Index Cond: (((doc ->> 'n'::text))::integer IS NOT NULL)
(5 rows)
```

An index scan rather than an index only scan, with a condition saying the
expression is not null. The difference is the word only: this plan reads the
index entry and then visits the heap row it points at. There is nothing wrong
with it, and it is one row, but the pattern holds for larger answers.

A range over the column.

```console runnable
$ psql -w -d learner -c "explain (costs off) select count(*) from wn_c1 where n between 10 and 12"
                  QUERY PLAN                   
-----------------------------------------------
 Aggregate
   ->  Index Only Scan using wn_c1_n on wn_c1
         Index Cond: ((n >= 10) AND (n <= 12))
(3 rows)
```

Index only again, with the condition in the index.

The same range over the document.

```console runnable
$ psql -w -d learner -c "explain (costs off) select count(*) from wn_d1 where (doc ->> 'n')::int between 10 and 12"
                                                  QUERY PLAN                                                   
---------------------------------------------------------------------------------------------------------------
 Aggregate
   ->  Bitmap Heap Scan on wn_d1
         Recheck Cond: ((((doc ->> 'n'::text))::integer >= 10) AND (((doc ->> 'n'::text))::integer <= 12))
         ->  Bitmap Index Scan on wn_d1_n
               Index Cond: ((((doc ->> 'n'::text))::integer >= 10) AND (((doc ->> 'n'::text))::integer <= 12))
(5 rows)
```

A bitmap heap scan with a recheck condition. Two steps rather than one: build a
bitmap of the matching rows from the index, then read those rows from the table
and check the condition again.

The reason is not visibility, which is the usual reason for a heap visit.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select relname, relallvisible = relpages as all_pages_visible, (select pg_index_column_has_property(i.indexrelid, 1, 'returnable') from pg_index i join pg_class ic on ic.oid = i.indexrelid where i.indrelid = c.oid and ic.relname in ('wn_c1_n', 'wn_d1_n')) as first_column_returnable from pg_class c where relname in ('wn_c1', 'wn_d1') order by relname"
wn_c1|t|t
wn_d1|t|t
```

Both tables have every page marked all visible, and the first column of both
indexes is returnable, which is the property an index only scan needs. The
difference is that an index only scan can only return the column the index
holds, and the index on the document holds the value of an expression over the
document, not the document. The query asked for a count, which needs no column
at all for the column table, since the index covers the filter. For the
document table the recheck has to happen against the row, because the bitmap is
lossy and the only thing that can re-evaluate the expression is the document.

## The wide document

The heap visit matters more than it sounds, and the reason is the subject of the
module on [[physical-storage]].

A second pair of tables, with one large field in each row beside the small ones.

```console runnable
$ psql -w -q -d learner -tA -F '|' -c "create table wn_w1 (id int primary key, doc jsonb not null)" -c "insert into wn_w1 select g, jsonb_build_object('name', 'n' || g, 'n', g % 10, 'blob', (select string_agg(md5((g * 1000 + h)::text), '') from generate_series(1, 300) h)) from generate_series(1, 200) g" -c "select pg_column_size(doc) as whole_document, pg_column_size(doc ->> 'n') as one_small_field, length(doc ->> 'blob') as blob_characters from wn_w1 where id = 1"
9650|5|9600
```

Nine thousand six hundred and fifty bytes per document, of which nine thousand
six hundred characters are the blob and five bytes are the small field the
query will filter on.

What the two shapes cost on disk.

```console runnable
$ psql -w -q -d learner -tA -F '|' -c "create table wn_w2 (id int primary key, name text not null, n int not null, blob text not null)" -c "insert into wn_w2 select g, 'n' || g, g % 10, (select string_agg(md5((g * 1000 + h)::text), '') from generate_series(1, 300) h) from generate_series(1, 200) g" -c "vacuum (analyze) wn_w1" -c "vacuum (analyze) wn_w2" -c "select pg_relation_size('wn_w1') as document_heap, pg_relation_size((select reltoastrelid from pg_class where relname = 'wn_w1')) as document_toast, pg_relation_size('wn_w2') as column_heap, pg_relation_size((select reltoastrelid from pg_class where relname = 'wn_w2')) as column_toast, pg_total_relation_size('wn_w1') = pg_total_relation_size('wn_w2') as same_total"
16384|2048000|16384|2048000|t
```

Identical. Sixteen thousand three hundred and eighty four bytes of heap and two
million forty eight thousand bytes of out of line storage for each, and the
totals compare equal, because the server moves the large value out of the row
in both shapes. So far there is nothing to choose between them.

Now the same filter over each, counting the pages the server had to read.

```console runnable
$ psql -w -q -d learner -c "select count(*) from wn_w1 where (doc ->> 'n')::int = 1" -c "select count(*) from wn_w2 where n = 1" > /dev/null; psql -w -d learner -c "explain (analyze, timing off, costs off, buffers) select count(*) from wn_w1 where (doc ->> 'n')::int = 1" | grep "shared hit" | head -1
   Buffers: shared hit=825
```

```console runnable
$ psql -w -d learner -c "explain (analyze, timing off, costs off, buffers) select count(*) from wn_w2 where n = 1" | grep "shared hit" | head -1
   Buffers: shared hit=2
```

Eight hundred and twenty five pages for the document shape and two for the
column shape, for the same two hundred rows and the same answer. The document
filter reads a small field, but the small field is inside the document, and the
document is out of line, so every row costs a fetch of the whole nine thousand
six hundred byte value to read five bytes out of it. The column filter reads
the column, which is in the row, and the blob is never touched.

That is the single strongest argument for promoting a field. A field you filter
on, in a table whose rows are large, is four hundred times the work inside a
document.

## The types the document does not have

A document has six shapes and the server has hundreds of types. Everything the
module on [[data-types]] offers past numbers, strings and booleans has to be
written as a string inside a document, and a string is not a date.

Three dates in a column and the same three in documents, with one of them
written with a single digit month, which is a thing applications do.

```console runnable
$ psql -w -q -d learner -tA -F '|' -c "create table wn_t1 (id int primary key, d date not null)" -c "insert into wn_t1 values (1, '2026-01-09'), (2, '2026-01-10'), (3, '2026-02-01')" -c "create table wn_t2 (id int primary key, doc jsonb not null)" -c "insert into wn_t2 values (1, '{\"d\": \"2026-01-09\"}'), (2, '{\"d\": \"2026-1-10\"}'), (3, '{\"d\": \"2026-02-01\"}')" -c "select 'the column' as source, max(d)::text as newest from wn_t1 union all select 'the document', max(doc ->> 'd') from wn_t2"
the column|2026-02-01
the document|2026-1-10
```

The column says the newest date is the first of February and the document says
it is the tenth of January, because the document compared text and the
characters 2026-1-10 sort after 2026-02-01 at the fourth character. Both
answers are correct for what they compared, and only one of them answers the
question that was asked.

The same disagreement as a filter.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select (select count(*) from wn_t1 where d > '2026-01-20') as by_date, (select count(*) from wn_t2 where doc ->> 'd' > '2026-01-20') as by_text, (select count(*) from wn_t2 where (doc ->> 'd')::date > '2026-01-20') as by_cast"
1|2|1
```

One row by date, two by text, one by a cast. The cast is right and it is also
the version that has to be written in every query over that field forever,
because the field has no type.

And the cast is only as safe as the data.

```console runnable
$ psql -w -q -d learner -tA -c "insert into wn_t2 values (4, '{\"d\": \"last tuesday\"}')" -c "select count(*) as after_the_twentieth from wn_t2 where (doc ->> 'd')::date > '2026-01-20'"
ERROR:  invalid input syntax for type date: "last tuesday"
```

A document accepted a date that is not a date, and the query that reads the
field fails for every row rather than for that one. The column shape never gets
there.

```console runnable
$ psql -w -d learner -c "insert into wn_t1 values (4, 'last tuesday')"
ERROR:  invalid input syntax for type date: "last tuesday"
LINE 1: insert into wn_t1 values (4, 'last tuesday')
                                     ^
```

Refused at the insert, with the position of the value. One of these two
failures happens while somebody is looking at the insert, and the other happens
in a report at the end of the month.

## Adding a field to each shape

The usual argument for a document column is that adding a field is free. That
is measurable too, and the answer is the opposite of what the argument assumes.

A new column with a default, on the column table.

```console runnable
$ psql -w -q -d learner -tA -F '|' -c "create table wn_x1 as select (select relfilenode from pg_class where relname = 'wn_c1') as c_file, pg_relation_size('wn_c1') as c_size, pg_relation_size('wn_d1') as d_size" -c "alter table wn_c1 add column extra int not null default 0" -c "select (select c_file from wn_x1) = (select relfilenode from pg_class where relname = 'wn_c1') as same_file, (select c_size from wn_x1) = pg_relation_size('wn_c1') as same_size, count(*) filter (where extra = 0) as rows_with_the_default from wn_c1"
t|t|2000
```

The relfilenode is unchanged, the size is unchanged, and all two thousand rows
have the default. Since version eleven a column with a non volatile default is
recorded in the catalogue and materialised only when a row is next written, so
adding a field to the column shape wrote nothing at all.

The same field added to every document.

```console runnable
$ psql -w -q -d learner -tA -F '|' -c "update wn_d1 set doc = doc || '{\"extra\": 0}'" -c "select (select d_size from wn_x1) as before_bytes, pg_relation_size('wn_d1') as after_bytes, count(*) filter (where doc ? 'extra') as documents_with_extra from wn_d1"
270336|573440|2000
```

From two hundred and seventy thousand three hundred and thirty six bytes to
five hundred and seventy three thousand four hundred and forty. Every one of
the two thousand documents was rewritten, because a document is one value and
changing part of it writes a new version of all of it, which is the rule the
module on [[mvcc-and-vacuum]] established for every update.

A vacuum does not give the space back.

```console runnable
$ psql -w -q -d learner -tA -c "vacuum wn_d1" -c "select pg_relation_size('wn_d1') as after_a_vacuum"
573440
```

The same number. The dead versions are now reusable space inside the table, not
space returned to the file system. So adding a field to a document column is a
full table rewrite plus the bytes of the key name in every row, and adding a
column is a catalogue entry. The free one is the column.

## The three shapes side by side

Enough measurements. The last section is the decision, with three tables that
hold the same five fields in three shapes and the same two thousand rows.

First the columns, with an index on each field a query filters on.

```console runnable
$ psql -w -q -d learner -tA -c "create table wn_s1 (id int primary key, name text not null, n int not null, tag text not null, level int not null, ok boolean not null)" -c "insert into wn_s1 select g, 'n' || g, g % 100, case when g % 3 = 0 then 'red' else 'blue' end, g % 10, g % 7 <> 0 from generate_series(1, 2000) g" -c "create index wn_s1_n on wn_s1 (n)" -c "create index wn_s1_tag on wn_s1 (tag)" -c "create index wn_s1_level on wn_s1 (level)" -c "vacuum (analyze) wn_s1" -c "select count(*) as rows_in_the_column_shape from wn_s1"
2000
```

Then the document, with the two indexes the previous lesson recommended, which
are a GIN index with the path operator class for containment questions and an
expression index for the one field that is compared with a range.

```console runnable
$ psql -w -q -d learner -tA -c "create table wn_s2 (id int primary key, doc jsonb not null)" -c "insert into wn_s2 select g, jsonb_build_object('name', 'n' || g, 'n', g % 100, 'tag', case when g % 3 = 0 then 'red' else 'blue' end, 'level', g % 10, 'ok', g % 7 <> 0) from generate_series(1, 2000) g" -c "create index wn_s2_gin on wn_s2 using gin (doc jsonb_path_ops)" -c "create index wn_s2_n on wn_s2 (((doc ->> 'n')::int))" -c "vacuum (analyze) wn_s2" -c "select count(*) as documents_in_the_document_shape from wn_s2"
2000
```

Then the hybrid, which is the shape this lesson is about.

```console runnable
$ psql -w -d learner -c "create table wn_s3 (id int primary key, name text not null, n int not null default 0, tag text references wn_p1 (tag), rest jsonb not null default '{}' check (not (rest ?| array['name', 'n', 'tag'])))"
CREATE TABLE
```

Read that definition closely, because it is the recommendation. The three
fields that have a constraint or a filter are columns, with their types and
their defaults and their foreign key. Everything else lives in one jsonb column
called rest, which has a default of the empty document and a check that
refuses the three promoted keys, so the document cannot drift back into holding
a second copy of a column.

```console runnable
$ psql -w -q -d learner -tA -c "insert into wn_s3 select g, 'n' || g, g % 100, case when g % 3 = 0 then 'red' else 'blue' end, jsonb_build_object('level', g % 10, 'ok', g % 7 <> 0) from generate_series(1, 2000) g" -c "create index wn_s3_n on wn_s3 (n)" -c "create index wn_s3_tag on wn_s3 (tag)" -c "create index wn_s3_rest on wn_s3 using gin (rest jsonb_path_ops)" -c "vacuum (analyze) wn_s3" -c "select count(*) as rows_in_the_hybrid from wn_s3"
2000
```

What the three cost.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select 'columns' as shape, pg_relation_size('wn_s1') as table_bytes, pg_total_relation_size('wn_s1') - pg_relation_size('wn_s1') as index_bytes, pg_total_relation_size('wn_s1') as total union all select 'document', pg_relation_size('wn_s2'), pg_total_relation_size('wn_s2') - pg_relation_size('wn_s2'), pg_total_relation_size('wn_s2') union all select 'hybrid', pg_relation_size('wn_s3'), pg_total_relation_size('wn_s3') - pg_relation_size('wn_s3'), pg_total_relation_size('wn_s3')"
columns|122880|204800|327680
document|253952|286720|540672
hybrid|188416|188416|376832
```

The columns are a hundred and twenty two thousand eight hundred and eighty
bytes of table and two hundred and four thousand eight hundred of indexes. The
document shape is twice the table and more index. The hybrid is a hundred and
eighty eight thousand four hundred and sixteen each way, and its total of three
hundred and seventy six thousand eight hundred and thirty two sits between the
other two and much closer to the columns.

All three answer the same questions.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select (select count(*) from wn_s1 where n = 5) as columns_n, (select count(*) from wn_s2 where (doc ->> 'n')::int = 5) as document_n, (select count(*) from wn_s3 where n = 5) as hybrid_n, (select count(*) from wn_s1 where tag = 'red' and level = 5) as columns_two, (select count(*) from wn_s2 where doc @> '{\"tag\": \"red\", \"level\": 5}') as document_two, (select count(*) from wn_s3 where tag = 'red' and rest @> '{\"level\": 5}') as hybrid_two"
20|20|20|67|67|67
```

Twenty, twenty, twenty for the single field, and sixty seven three times for
the two field question. The shape is not about the answers.

It is about the plans.

```console runnable
$ psql -w -d learner -c "explain (costs off) select count(*) from wn_s3 where n = 5"
                  QUERY PLAN                  
----------------------------------------------
 Aggregate
   ->  Index Only Scan using wn_s3_n on wn_s3
         Index Cond: (n = 5)
(3 rows)
```

An index only scan on the promoted column, which is the best plan in this
lesson, for the field that gets filtered most.

```console runnable
$ psql -w -d learner -c "explain (costs off) select count(*) from wn_s3 where tag = 'red' and rest @> '{\"level\": 5}'"
                        QUERY PLAN                         
-----------------------------------------------------------
 Aggregate
   ->  Bitmap Heap Scan on wn_s3
         Recheck Cond: (rest @> '{"level": 5}'::jsonb)
         Filter: (tag = 'red'::text)
         ->  Bitmap Index Scan on wn_s3_rest
               Index Cond: (rest @> '{"level": 5}'::jsonb)
(6 rows)
```

A bitmap index scan on the GIN index for the part that stayed in the document,
with the tag applied as a filter. The questions about the undeclared fields are
answered the way the previous lesson answered them, and the questions about the
declared fields are answered the way the column shape answers them.

And the constraints are real.

```console runnable
$ psql -w -d learner -c "insert into wn_s3 values (2001, 'drifted', 1, 'red', '{\"name\": \"drifted\"}')"
ERROR:  new row for relation "wn_s3" violates check constraint "wn_s3_rest_check"
DETAIL:  Failing row contains (2001, drifted, 1, red, {"name": "drifted"}).
```

A document that holds a key which is also a column is refused, which is what
keeps the shape honest over years.

```console runnable
$ psql -w -d learner -c "insert into wn_s3 values (2002, 'bad-tag', 1, 'green', '{}')"
ERROR:  insert or update on table "wn_s3" violates foreign key constraint "wn_s3_tag_fkey"
DETAIL:  Key (tag)=(green) is not present in table "wn_p1".
```

And the tag is a foreign key, because it is a column.

## The same question in MySQL

MySQL has one document type and the same decision to make, and it reaches a
slightly different answer because two of the pieces behave differently. The
same two tables are already there with two thousand rows each, one as columns
and one as a document.

What the shapes cost.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "select table_name, data_length, index_length from information_schema.tables where table_schema = 'learner' and table_name in ('wn_m1', 'wn_m2') order by table_name"
TABLE_NAME	DATA_LENGTH	INDEX_LENGTH
wn_m1	131072	0
wn_m2	229376	0
```

A hundred and thirty one thousand and seventy two bytes against two hundred and
twenty nine thousand three hundred and seventy six. The same ratio of roughly
two that Postgres gave, for the same reason: the keys are in every row.

A text value into an integer column.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "insert into wn_m1 (id, name, n) values (2001, 'string-n', 'x')"
ERROR 1366 (HY000) at line 1: Incorrect integer value: 'x' for column 'n' at row 1
```

Refused, naming the column and the row. Into the document.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "insert into wn_m2 values (2001, json_object('name', 'string-n', 'n', 'x')); select max(cast(doc ->> '$.n' as unsigned)) as biggest_n from wn_m2"
biggest_n
99
```

Accepted, and look at the second reading rather than the first. The maximum is
ninety nine, which is the largest real value, and no error was raised. The cast
of the string x did not fail.

```console runnable
$ mysql --default-character-set=utf8mb4 --show-warnings learner -e "select cast('x' as unsigned) as what_the_cast_gives" 2>&1
what_the_cast_gives
0
Warning (Code 1292): Truncated incorrect INTEGER value: 'x'
```

It produced zero and a warning. This is the single most important difference
between the two servers for a document column: in Postgres the bad value fails
the query, loudly, and somebody fixes it. In MySQL the bad value becomes zero
and the query returns an answer that is wrong by one row out of two thousand
and one, with a warning nobody reads. The flag that shows warnings has to be
asked for, as it is here.

What the column holds, by shape.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "select json_type(json_extract(doc, '$.n')) as shape, count(*) as n_rows from wn_m2 group by 1 order by 1"
shape	n_rows
INTEGER	2000
STRING	1
```

The type names are MySQL's own: INTEGER rather than number, since this server
distinguishes integers from decimals inside a document, and STRING for the one
bad row.

Checks over a document work the same way as in Postgres.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "alter table wn_m2 add constraint wn_m2_name check (doc ->> '$.name' is not null); select count(*) as n_rows from wn_m2"
n_rows
2001
```

The first check says the name path is not null, which is this server's spelling
of the key being present, and it is accepted over all two thousand and one rows.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "alter table wn_m2 add constraint wn_m2_shape check (json_type(json_extract(doc, '$.n')) = 'INTEGER')"
ERROR 3819 (HY000) at line 1: Check constraint 'wn_m2_shape' is violated.
```

The shape check is refused, with no row named, exactly as in Postgres. Delete
the bad row and add it.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "delete from wn_m2 where id = 2001; alter table wn_m2 add constraint wn_m2_shape check (json_type(json_extract(doc, '$.n')) = 'INTEGER'); select count(*) as n_rows from wn_m2"
n_rows
2000
```

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "insert into wn_m2 values (2002, json_object('name', 'd', 'n', 'x'))"
ERROR 3819 (HY000) at line 1: Check constraint 'wn_m2_shape' is violated.
```

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "insert into wn_m2 values (2003, json_object('n', 7))"
ERROR 3819 (HY000) at line 1: Check constraint 'wn_m2_name' is violated.
```

Both inserts refused, each naming the constraint it violated. So a MySQL
document column can carry the same presence and shape rules.

How the server stored them.

```console runnable
$ mysql --default-character-set=utf8mb4 --raw learner -e "select tc.constraint_name, tc.constraint_type, cc.check_clause from information_schema.table_constraints tc join information_schema.check_constraints cc on cc.constraint_name = tc.constraint_name where tc.table_schema = 'learner' and tc.table_name = 'wn_m2' order by 1"
CONSTRAINT_NAME	CONSTRAINT_TYPE	CHECK_CLAUSE
wn_m2_name	CHECK	(json_unquote(json_extract(`doc`,_utf8mb4\'$.name\')) is not null)
wn_m2_shape	CHECK	(json_type(json_extract(`doc`,_utf8mb4\'$.n\')) = _utf8mb4\'INTEGER\')
```

Two things in that output are worth the space. The clause comes back with the
quotes escaped, because this is the normalised form the server keeps rather
than the text that was typed. And each string literal has a character set
introducer in front of it, the underscore followed by the character set name.
That introducer is part of the stored expression, which means an expression
created by a client using one character set and queried by a client using
another are not the same expression. Every statement in this section pins the
client character set for that reason.

Promotion works here too, and it is the same feature with a different spelling.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "alter table wn_m2 add column nm varchar(30) generated always as (doc ->> '$.name') stored, add unique index wn_m2_nm (nm); select count(*) as named_rows from wn_m2 where nm is not null"
named_rows
2000
```

One statement adds the stored generated column and the unique index over it,
and all two thousand rows have a name.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "insert into wn_m2 values (2004, json_object('name', 'n1', 'n', 1), default)"
ERROR 1062 (23000) at line 1: Duplicate entry 'n1' for key 'wn_m2.wn_m2_nm'
```

The duplicate is refused, naming the table and the index rather than the
expression, which is a clearer message than the Postgres one.

The foreign key is where the two servers agree completely.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "alter table wn_m2 add constraint wn_m2_fk foreign key (nm) references wn_m3 (name)" 2>&1 | sed -E 's/sql-[0-9a-z_]+/sql-<the copy of the table>/'
ERROR 1452 (23000) at line 1: Cannot add or update a child row: a foreign key constraint fails (`learner`.`#sql-<the copy of the table>`, CONSTRAINT `wn_m2_fk` FOREIGN KEY (`nm`) REFERENCES `wn_m3` (`name`))
```

Refused while a row violates it. The table name in that message is an internal
copy of the table, because this server implements the change by building a new
table, and the name varies from run to run, which is why it is masked here.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "delete from wn_m2 where id > 2; alter table wn_m2 add constraint wn_m2_fk foreign key (nm) references wn_m3 (name); select count(*) as n_rows from wn_m2"
n_rows
2
```

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "insert into wn_m2 values (2005, json_object('name', 'zz', 'n', 1), default)"
ERROR 1452 (23000) at line 1: Cannot add or update a child row: a foreign key constraint fails (`learner`.`wn_m2`, CONSTRAINT `wn_m2_fk` FOREIGN KEY (`nm`) REFERENCES `wn_m3` (`name`))
```

Enforced, on a column computed from the document. The same technique and the
same result.

The virtual kind exists here as well.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "alter table wn_m2 add column nv int generated always as (doc ->> '$.n') virtual; select id, nm, nv from wn_m2 order by id"
id	nm	nv
1	n1	1
2	n2	2
```

Both generated columns read as ordinary columns. There are two differences from
Postgres, and they go in opposite directions.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "alter table wn_m2 add constraint wn_m2_fk2 foreign key (nv) references wn_m3 (name)"
ERROR 3733 (HY000) at line 1: Foreign key 'wn_m2_fk2' uses virtual column 'nv' which is not supported.
```

A foreign key cannot use a virtual column, which Postgres does allow. And the
other way round.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "create index wn_m2_nv on wn_m2 (nv); explain select count(*) from wn_m2 where nv = 5" | cut -f5,7,12
type	key	Extra
ref	wn_m2_nv	Using index
```

An index on a virtual generated column is allowed, and the plan says ref on
that index with the note that the index covers the query, which Postgres
refuses outright. So the trade between the two kinds is drawn differently: here
a virtual column can be indexed but cannot be referenced, and there a stored
column can do both and a virtual one neither.

Adding a field to each shape, last.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "alter table wn_m1 add column extra int not null default 0, algorithm=instant; select data_length, index_length from information_schema.tables where table_schema = 'learner' and table_name = 'wn_m1'"
DATA_LENGTH	INDEX_LENGTH
131072	0
```

The instant algorithm is this server's version of the catalogue only change,
and the data length is unchanged. Note that the algorithm has to be asked for
by name if you want the statement to fail rather than silently rebuild the
table.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "update wn_m2 set doc = json_set(doc, '$.extra', 0); analyze table wn_m2" | tail -1
learner.wn_m2	analyze	status	OK
```

And the document shape rewrote every row, as it did in Postgres.

## And in SQLite

SQLite has no document type, so a document is text in a column, and it has one
feature the other two do not, which changes the recommendation.

The same two shapes, with the column table declared strict.

```console runnable
$ sqlite3 wn.db "create table wn_q1 (id integer primary key, name text not null, n integer not null default 0, tag text) strict" "create table wn_q2 (id integer primary key, doc text not null check (json_valid(doc)))" "insert into wn_q1 (id, name, n, tag) with recursive s (n) as (select 1 union all select n + 1 from s where n < 2000) select n, 'n' || n, n % 100, case when n % 3 = 0 then 'red' else 'blue' end from s" "insert into wn_q2 (id, doc) with recursive s (n) as (select 1 union all select n + 1 from s where n < 2000) select n, json_object('name', 'n' || n, 'n', n % 100, 'tag', case when n % 3 = 0 then 'red' else 'blue' end) from s" "analyze" "select count(*) as rows_in_the_columns from wn_q1" "select count(*) as documents from wn_q2"
2000
2000
```

```console runnable
$ sqlite3 -table wn.db "select name, sum(pgsize) as bytes from dbstat where name like 'wn#_%' escape '#' group by 1 order by 1"
+-------+-------+
| name  | bytes |
+-------+-------+
| wn_q1 | 45056 |
| wn_q2 | 94208 |
+-------+-------+
```

Forty five thousand and fifty six bytes against ninety four thousand two
hundred and eight, which is the same doubling again.

A strict table refuses the wrong type.

```console runnable
$ sqlite3 wn.db "insert into wn_q1 (id, name, n) values (2001, 'string-n', 'x')"
Error: stepping, cannot store TEXT value in INTEGER column wn_q1.n (19)
```

That refusal is worth a note: without the strict keyword this engine would have
stored the text in the integer column, because its ordinary tables let any
value into any column. So in SQLite the column shape only refuses bad values if
the table was declared strict, and the declaration is one word at the end.

The document.

```console runnable
$ sqlite3 wn.db "insert into wn_q2 values (2001, json_object('name', 'string-n', 'n', 'x'))" "select max(cast(doc ->> '$.n' as integer)) as biggest_n from wn_q2" "select json_type(doc, '$.n') as shape, count(*) as n_rows from wn_q2 group by 1 order by 1"
99
integer|2000
text|1
```

Accepted, and the maximum is ninety nine with no error, which is the MySQL
behaviour rather than the Postgres one: the cast of a value that is not a
number gives zero quietly. The shapes listing shows the one text value among
two thousand integers.

The one rule the document column does have here is the check that was written
into its definition.

```console runnable
$ sqlite3 wn.db "insert into wn_q2 values (2002, 'not a document')"
Error: stepping, CHECK constraint failed: json_valid(doc) (19)
```

A value that is not a document is refused, which is the only way to get even
that much, since the column's type is text.

Promotion is where this engine differs.

```console runnable
$ sqlite3 wn.db "alter table wn_q2 add column nm text generated always as (doc ->> '$.name') stored"
Error: stepping, cannot add a STORED column
```

A stored generated column cannot be added to an existing table at all. The
documentation is explicit about it: a stored column changes every row, and this
engine's add column is a catalogue change only.

The virtual kind can be added.

```console runnable
$ sqlite3 wn.db "alter table wn_q2 add column nv text generated always as (doc ->> '$.name') virtual" "create unique index wn_q2_nv on wn_q2 (nv)" "explain query plan select count(*) from wn_q2 where nv = 'n5'"
QUERY PLAN
`--SEARCH wn_q2 USING INDEX wn_q2_nv (nv=?)
```

Added, indexed, and the plan says the index is used, which is the thing
Postgres refuses and MySQL allows. The index on a virtual column stores the
computed value in the index even though the table does not, so a virtual
generated column plus an index is this engine's whole answer to promotion.

And the index enforces uniqueness.

```console runnable
$ sqlite3 wn.db "insert into wn_q2 values (2003, json_object('name', 'n5', 'n', 1))"
Error: stepping, UNIQUE constraint failed: wn_q2.nv (19)
```

Refused, naming the generated column.

Adding a field.

```console runnable
$ sqlite3 wn.db "alter table wn_q1 add column extra integer not null default 0" "update wn_q2 set doc = json_set(doc, '$.extra', 0)" "analyze" "select count(*) as with_extra from wn_q1 where extra = 0" "select count(*) as with_extra from wn_q2 where doc -> '$.extra' is not null"
2000
2001
```

Two thousand rows got the new column for free and two thousand and one
documents were rewritten, the same split as the other two engines.

```console runnable
$ sqlite3 -table wn.db "select name, sum(pgsize) as bytes from dbstat where name like 'wn#_q%' escape '#' group by 1 order by 1"
+----------+--------+
|   name   | bytes  |
+----------+--------+
| wn_q1    | 45056  |
| wn_q2    | 118784 |
| wn_q2_nv | 32768  |
+----------+--------+
```

The document table went from ninety four thousand two hundred and eight bytes
to a hundred and eighteen thousand seven hundred and eighty four, with the
index on the virtual column costing thirty two thousand seven hundred and
sixty eight beside it. The column table did not move.

## Clearing up

```console runnable
$ psql -w -q -d learner -tA -c "drop table wn_s3, wn_s2, wn_s1, wn_w2, wn_w1, wn_t2, wn_t1, wn_x1, wn_d1, wn_c1, wn_p1 cascade" -c "select count(*) as lab_relations from pg_class where relname like 'wn#_%' escape '#'"
0
```

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "drop table wn_m2; drop table wn_m1; drop table wn_m3; select count(*) as mysql_tables from information_schema.tables where table_schema = 'learner' and table_name like 'wn#_%' escape '#'"
mysql_tables
0
```

```console runnable
$ rm -f wn.db; ls wn.db 2>&1 | sed 's/.*: //'
No such file or directory
```

## What to remember

The same five fields as columns and as one document are a hundred and twenty
two thousand against two hundred and fifty three thousand bytes for two
thousand rows, and the difference is the key names, stored once per row.

A column shape refuses a missing value and a wrong type at the insert, with the
row named. A document shape accepts both and fails later, in a query, with no
way to tell which insert was responsible.

A document column can carry presence and shape rules as check constraints and
uniqueness as a unique index on an expression. Adding such a constraint to an
existing table scans it and, if any row fails, refuses without naming the row.

The one constraint a document cannot carry is a foreign key, because a foreign
key names columns and there is no spelling of it that takes an expression.

A generated column is the way to promote a field: its value is an expression
over the row, so it cannot drift from the document, and it can be referenced
and constrained like any other column.

A stored generated column costs the field's bytes a second time and can be
indexed. A virtual one is free and cannot be indexed in Postgres, can be
indexed but not referenced in MySQL, and in SQLite is the only kind that can be
added to an existing table.

The planner keeps statistics for every column and only one row for a whole
document column, so a filter on a value inside a document gets the default
estimate of ten rows until an expression index exists and the table is analyzed
again.

An index on a column can give an index only scan. An index on an expression
over a document gives an index scan or a bitmap heap scan, because only the
document can re-evaluate the expression.

In a table with large rows the difference is not subtle: the same filter read
eight hundred and twenty five pages through the document and two through the
column, because reading one small field out of an out of line document fetches
the whole document.

Everything past numbers, strings and booleans is a string inside a document, so
a date compares as text unless every query casts it, and a value that is not a
date is accepted at insert and breaks the query that reads it.

Adding a column with a default writes nothing, and adding a key to every
document rewrites every row and does not give the space back on vacuum. The
free one is the column.

The shape to reach for is the hybrid: the fields with a constraint or a filter
as real columns, everything else in one document column with a default of the
empty document and a check that refuses the promoted keys.
```quiz
id: wn-q1
question: Two tables hold the same two thousand rows of the same five fields, one as six columns and one as a single jsonb column. The columns occupy a hundred and twenty two thousand bytes and the documents two hundred and fifty three thousand. Where did the extra bytes go?
options:
  - text: Into the key names, which are stored in every row of the document table rather than once in the catalogue
    correct: true
    explain: The measurement is direct. The sum of the document sizes was a hundred and seventy two thousand bytes and the sum of the lengths of every key name in every document was thirty thousand of them, which is fifteen bytes of names per row multiplied by two thousand rows. A shape nobody declared pays for the declaration on every row.
  - text: Into the binary header jsonb puts in front of each document
    why: There is a header, and it is a few bytes. The thirty thousand bytes of key names were measured directly and account for the difference.
  - text: Into the index on the document column
    why: Both tables had only a primary key at that point, and the reading was pg_relation_size, which is the table without its indexes.
  - text: Into padding, because jsonb aligns every value to eight bytes
    why: Alignment costs a few bytes per value at most. The repeated key names are the measured cause.
```
```quiz
id: wn-q2
question: An insert put the string x into the n field of a document, and the server accepted it. The same value into an integer column was refused with the message about invalid input syntax for type integer. When does the document version produce that same message?
options:
  - text: When a query reads the field and casts it, which is in a report run by somebody who did not write the row
    correct: true
    explain: The lesson ran exactly that. The max over the cast field failed with the identical message, from a query rather than from an insert. That is the whole difference between the shapes and it is not about which errors exist but about when they arrive, since the column shape fails while the insert is still on somebody's screen and the document shape fails in a query that worked yesterday.
  - text: Never, because jsonb silently converts the string to a number when it is read
    why: Postgres raises. The silent conversion is the MySQL and SQLite behaviour, which the lesson measured separately as a worse outcome.
  - text: At the next vacuum, when the server validates the stored documents
    why: Vacuum reclaims space and never looks at the contents of a value.
  - text: At insert time, once a check constraint on the shape has been added
    why: True, and that is the fix the lesson showed next. Without the constraint the failure is at read time.
```
```quiz
id: wn-q3
question: A document column can carry a check that a key is present, a check on the shape of a value, and a unique index on an expression over the document. Which rule has no spelling over a document at all?
options:
  - text: A foreign key, because the grammar takes column names and refuses an expression
    correct: true
    explain: The attempt gave a syntax error at the opening parenthesis. A foreign key is enforced by an index lookup on the referenced side and by triggers on both sides, and the referencing side has to be a column for the triggers to know what changed. That is the one rule that forces a field out of the document, and the route is a generated column.
  - text: A not null rule, because every jsonb value is nullable
    why: A check that the key is present is the not null rule for a key, and it was accepted. A not null on a generated column enforces it with the usual message.
  - text: Uniqueness, because a unique constraint names a column
    why: A unique constraint does name a column, but a unique index can be built over an expression, and the lesson built one and watched it refuse a duplicate.
  - text: A default, because a document column cannot have one
    why: A jsonb column takes a default like any other, and the hybrid table in the lesson used a default of the empty document.
```
```quiz
id: wn-q4
question: Adding a check constraint on the shape of a value to a document table that already holds two thousand rows was refused with the message that the constraint is violated by some row. What is missing from that message, and why does it matter?
options:
  - text: Which row, so finding the offending document is a query you have to write yourself
    correct: true
    explain: The message names the constraint and the relation and stops there. On a lab table with four extra rows that is a nuisance and on a real table with one bad row in a million it is an afternoon. The column shape never reaches this situation, because the bad value was refused at the insert that wrote it.
  - text: The name of the constraint, which has to be looked up in the catalogue
    why: The constraint name is in the message. The row is not.
  - text: Nothing, since the statement names the row in its detail line
    why: There is no detail line on that message. The detail line with the failing row appears on the insert that violates an existing constraint.
  - text: The number of rows that violate it, which decides whether to fix or to drop them
    why: That count is also absent, and it is the row itself that the fix needs.
```
```quiz
id: wn-q5
question: A field was promoted out of a document into a generated column so that it could be indexed. Which kind has to be used, and what does the other kind cost in each of the three engines?
options:
  - text: Stored in Postgres, since a virtual column has no value on disk and the index is refused outright, while MySQL indexes a virtual column but refuses a foreign key on it, and SQLite can only add the virtual kind at all
    correct: true
    explain: Three engines and three different lines drawn. The Postgres refusal was that indexes on virtual generated columns are not supported, the MySQL plan used an index on a virtual column and reported that the index covered the query while the foreign key on it gave error three thousand seven hundred and thirty three, and SQLite refused to add a stored column to an existing table at all, so its virtual column with an index is its whole answer to promotion.
  - text: Virtual in all three, because a stored column would double the bytes of the field
    why: A stored column does double the bytes, which the lesson measured as the table growing from two hundred and fifty three thousand to five hundred and twenty four thousand. Postgres still refuses to index the virtual one.
  - text: Either kind, since both are computed from the document and the index holds the result
    why: In Postgres only the stored kind can be indexed, which was the refusal measured in the lesson.
  - text: Stored in all three, since only a value on disk can be indexed anywhere
    why: MySQL and SQLite both index a virtual generated column, by storing the computed value in the index rather than in the table.
```
```quiz
id: wn-q6
question: The same filter estimated twenty rows on the column, twenty through containment on the document and ten through an arrow with a cast. The truth was twenty. Where does the ten come from and what changes it?
options:
  - text: It is the default estimate for an equality on an expression nobody has measured, and it becomes twenty once an expression index exists and the table has been analyzed again
    correct: true
    explain: The statistics catalogue explains it. Six rows for the column table, one per column, and two for the document table, of which the one about the document column describes whole documents and is useless. After the expression index was created and the table analyzed, a row appeared whose table name is the index and whose distinct count is a hundred, which is the truth, and the estimate became twenty. The index does not create the statistics and the analyze is not optional.
  - text: It is the selectivity of the cast, which the planner charges separately
    why: A cast has no selectivity of its own. Ten is the hard coded default for an equality the planner knows nothing about.
  - text: It comes from the statistics on the document column, which has a distinct count of minus one
    why: That row says every document is distinct, which tells the planner nothing about a value inside one. It is not where ten comes from.
  - text: Running analyze on the table is enough, with no index needed
    why: The lesson measured it the other way round. The statistics appear only for an expression that an index has made into something the server records.
```
```quiz
id: wn-q7
question: With an index on the column in one table and an index on the equivalent expression in the other, a range filter gave an index only scan on the column and a bitmap heap scan on the document. Every page of both tables was marked all visible and the first column of both indexes was returnable. What is the actual reason for the heap visit?
options:
  - text: The bitmap is lossy and the only thing that can re-evaluate the expression over the document is the document, so the recheck has to read the row
    correct: true
    explain: Visibility is the usual reason an index only scan is unavailable and it was ruled out by measuring it, which is why that reading is in the lesson. The plan itself says the rest, since the node is a bitmap heap scan with a recheck condition naming the same expression that was in the index condition. An index only scan can return what the index holds, and what this index holds is the result of an expression over a value the query still has to consult.
  - text: The visibility map was not set, so the server had to check each row for visibility
    why: The reading showed relallvisible equal to relpages for both tables, which is exactly the condition that makes an index only scan possible.
  - text: An expression index can never give an index only scan
    why: It can, which the lesson showed in the previous module for an order by served from an expression index with no sort at all.
  - text: The planner prefers a bitmap scan for any range, on either shape
    why: The same range on the column gave an index only scan with the condition inside the index.
```
```quiz
id: wn-q8
question: Two tables each held two hundred rows with a nine thousand six hundred character field, one as a document and one as columns, and they occupied identical space on disk. The same filter on a five byte field read eight hundred and twenty five pages through the document and two through the columns. Why?
options:
  - text: The small field lives inside the document, the document is stored out of line because it is large, so reading five bytes fetches the whole nine thousand six hundred byte value once per row
    correct: true
    explain: The totals being equal is the part that makes the measurement fair, since both shapes moved the large value out of the row. What differs is what the filter has to touch. The column filter reads a column that is in the row and never looks at the blob. This is the strongest argument in the lesson for promoting a field, because a filter on a small field in a table with large rows is four hundred times the work inside a document.
  - text: The document table had no index, so the filter was a sequential scan
    why: Neither table had an index on that field and both plans were sequential scans. The page counts still differ by four hundred times.
  - text: The buffers reading counts index pages, and the document index is larger
    why: The reading was the shared hit count of the scan node, and neither query used an index.
  - text: Documents are decompressed on every read and plain columns are not
    why: Both large values are compressed and stored out of line the same way. The difference is that one filter has to fetch that value and the other does not.
```
```quiz
id: wn-q9
question: The same bad value, the string x in a numeric field of a document, was asked for as a maximum in all three engines. Postgres raised an error. What did MySQL and SQLite return?
options:
  - text: Ninety nine, the largest real value, because the cast of the string produced zero with at most a warning
    correct: true
    explain: The MySQL cast was run on its own with warnings turned on and it gave zero and warning one thousand two hundred and ninety two about a truncated integer value. SQLite did the same thing silently. So a document column in those engines does not merely delay the error, it removes it, and the query returns an answer that is wrong by one row out of two thousand and one with nothing in the result to say so. That makes the shape check constraint more valuable there than in Postgres, not less.
  - text: Null, because a value that cannot be cast becomes null
    why: Both engines produced zero rather than null, which is why the maximum over the other rows came back unchanged.
  - text: An error naming the row, as Postgres does
    why: Neither raised. MySQL emitted a warning that has to be asked for and SQLite emitted nothing.
  - text: The string x, because the maximum of mixed types compares as text
    why: The expression casts to an integer before the aggregate, so there is no text left to compare.
```

```task
id: p-wn-shapes
title: "What the two shapes cost, and what each one refuses"
folder: /home/learner/lab/json-shapes
timeout: 300
setup: |
  mkdir -p /home/learner/lab/json-shapes
  cd /home/learner/lab/json-shapes
  rm -f cost.txt refusing.txt rules.txt nofk.txt
  psql -w -q -d learner -c "drop table if exists wa_d1, wa_c1, wa_p1 cascade" > /dev/null 2>&1
  psql -w -q -d learner -c "create table wa_p1 (tag text primary key)" -c "insert into wa_p1 values ('red'), ('blue')" -c "create table wa_c1 (id int primary key, name text not null, n int not null default 0, ok boolean not null default true, level int, tag text)" -c "insert into wa_c1 select g, 'n' || g, g % 100, g % 7 <> 0, g % 10, case when g % 3 = 0 then 'red' else 'blue' end from generate_series(1, 2000) g" -c "create table wa_d1 (id int primary key, doc jsonb not null)" -c "insert into wa_d1 select g, jsonb_build_object('name', 'n' || g, 'n', g % 100, 'ok', g % 7 <> 0, 'level', g % 10, 'tag', case when g % 3 = 0 then 'red' else 'blue' end) from generate_series(1, 2000) g" -c "vacuum (analyze) wa_c1" -c "vacuum (analyze) wa_d1" > /dev/null
goal: |
  Two tables hold the same five fields over the same two thousand rows, one
  as six columns and one as a single document. Measure what the shapes cost,
  collect what each one refuses, write out the rules a document column can still
  carry, and find the one it cannot.

  1. `cost.txt` -- the two table sizes with the ratio, one row of each, where the
     difference went, and what each shape declares about its fields
  2. `refusing.txt` -- the row that leaves out a defaulted field and the row that
     leaves out a required one, the same two documents and the three counts, the
     wrong type into each shape and where the document fails, and every shape the
     document column now holds
  3. `rules.txt` -- a check that the key is present, a check on the shape of a
     value before and after the bad rows are cleared, the insert it then refuses,
     and uniqueness through an index on an expression
  4. `nofk.txt` -- the foreign key on the column and the same one on the document,
     what that costs when a bad value arrives, the orphan it leaves, and nothing
     left behind
hints:
  - 'The difference in size is the key names, and the sum of their lengths can be measured directly.'
  - 'A document accepts a missing key and the JSON null, so count both.'
  - 'Adding a check to a table that already violates it names no row.'
  - 'A unique constraint names a column, but a unique index can be built over an expression.'
solution: |
  cd /home/learner/lab/json-shapes
  rm -f cost.txt refusing.txt rules.txt nofk.txt
  echo "what the two shapes cost:" >> cost.txt
  psql -w -d learner -tA -F '|' -c "select pg_relation_size('wa_c1') as columns_bytes, pg_relation_size('wa_d1') as document_bytes, round(pg_relation_size('wa_d1')::numeric / pg_relation_size('wa_c1'), 2) as ratio" >> cost.txt 2>&1
  echo "one row each:" >> cost.txt
  psql -w -d learner -tA -F '|' -c "select (select pg_column_size(c) from wa_c1 c where c.id = 1) as one_row_as_columns, (select pg_column_size(d) from wa_d1 d where d.id = 1) as one_row_as_document" >> cost.txt 2>&1
  echo "and where the difference went:" >> cost.txt
  psql -w -d learner -tA -F '|' -c "select (select sum(pg_column_size(doc)) from wa_d1) as document_bytes, (select sum(length(k)) from wa_d1, jsonb_object_keys(doc) k) as key_name_bytes" >> cost.txt 2>&1
  echo "what each shape declares:" >> cost.txt
  psql -w -d learner -tA -F '|' -c "select table_name, column_name, coalesce(column_default, 'none') as default_value, is_nullable from information_schema.columns where table_name in ('wa_c1', 'wa_d1') order by table_name, ordinal_position" >> cost.txt 2>&1
  echo "a row that leaves out n:" >> refusing.txt
  psql -w -d learner -c "insert into wa_c1 (id, name) values (2001, 'no-n')" >> refusing.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select n, ok from wa_c1 where id = 2001" >> refusing.txt 2>&1
  echo "a row that leaves out name:" >> refusing.txt
  psql -w -d learner -c "insert into wa_c1 (id) values (2002)" >> refusing.txt 2>&1
  echo "the same two into the document:" >> refusing.txt
  psql -w -d learner -c "insert into wa_d1 values (2001, '{\"name\": \"no-n\"}')" >> refusing.txt 2>&1
  psql -w -d learner -c "insert into wa_d1 values (2002, '{\"name\": \"null-n\", \"n\": null}')" >> refusing.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select count(*) filter (where doc ? 'n') as key_present, count(*) filter (where doc -> 'n' = 'null'::jsonb) as the_json_null, count(*) filter (where not (doc ? 'n')) as key_missing from wa_d1" >> refusing.txt 2>&1
  echo "the wrong type into each:" >> refusing.txt
  psql -w -d learner -c "insert into wa_c1 (id, name, n) values (2003, 'string-n', 'x')" >> refusing.txt 2>&1
  psql -w -d learner -c "insert into wa_d1 values (2003, '{\"name\": \"string-n\", \"n\": \"x\"}')" >> refusing.txt 2>&1
  psql -w -d learner -c "select max((doc ->> 'n')::int) as biggest_n from wa_d1" >> refusing.txt 2>&1
  echo "what the document column holds:" >> refusing.txt
  psql -w -d learner -tA -F '|' -c "select coalesce(jsonb_typeof(doc -> 'n'), 'key missing') as shape, count(*) as documents from wa_d1 group by 1 order by 1" >> refusing.txt 2>&1
  echo "a check that the key is present:" >> rules.txt
  psql -w -d learner -c "alter table wa_d1 add constraint wa_d1_has_name check (doc ? 'name')" >> rules.txt 2>&1
  echo "a check on the shape of a value:" >> rules.txt
  psql -w -d learner -c "alter table wa_d1 add constraint wa_d1_n_is_a_number check (jsonb_typeof(doc -> 'n') = 'number')" >> rules.txt 2>&1
  echo "after clearing the bad rows out:" >> rules.txt
  psql -w -q -d learner -tA -c "delete from wa_d1 where id > 2000" -c "delete from wa_c1 where id > 2000" -c "select count(*) as documents_left from wa_d1" >> rules.txt 2>&1
  psql -w -d learner -c "alter table wa_d1 add constraint wa_d1_n_is_a_number check (jsonb_typeof(doc -> 'n') = 'number')" >> rules.txt 2>&1
  psql -w -d learner -c "insert into wa_d1 values (2003, '{\"name\": \"string-n\", \"n\": \"x\"}')" >> rules.txt 2>&1
  echo "and uniqueness through an index:" >> rules.txt
  psql -w -d learner -c "create unique index wa_d1_name on wa_d1 ((doc ->> 'name'))" >> rules.txt 2>&1
  psql -w -d learner -c "insert into wa_d1 values (2004, '{\"name\": \"n1\", \"n\": 1}')" >> rules.txt 2>&1
  echo "the foreign key on the column:" >> nofk.txt
  psql -w -d learner -c "alter table wa_c1 add constraint wa_c1_tag foreign key (tag) references wa_p1 (tag)" >> nofk.txt 2>&1
  echo "and on the document:" >> nofk.txt
  psql -w -d learner -c "alter table wa_d1 add constraint wa_d1_tag foreign key ((doc ->> 'tag')) references wa_p1 (tag)" >> nofk.txt 2>&1
  echo "what that costs:" >> nofk.txt
  psql -w -d learner -c "insert into wa_c1 (id, name, tag) values (2005, 'bad-tag', 'green')" >> nofk.txt 2>&1
  psql -w -d learner -c "insert into wa_d1 values (2005, '{\"name\": \"bad-tag\", \"n\": 1, \"tag\": \"green\"}')" >> nofk.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select count(*) as orphan_tags from wa_d1 where not exists (select 1 from wa_p1 p where p.tag = wa_d1.doc ->> 'tag')" >> nofk.txt 2>&1
  echo "what is left:" >> nofk.txt
  psql -w -q -d learner -tA -c "drop table wa_d1, wa_c1, wa_p1 cascade" -c "select count(*) as lab_relations from pg_class where relname like 'wa#_%' escape '#'" >> nofk.txt 2>&1
checks:
  - name: "what the two shapes cost"
    run: cd /home/learner/lab/json-shapes && test -s cost.txt && cat cost.txt
    expect: |
      what the two shapes cost:
      122880|253952|2.07
      one row each:
      49|113
      and where the difference went:
      172240|30000
      what each shape declares:
      wa_c1|id|none|NO
      wa_c1|name|none|NO
      wa_c1|n|0|NO
      wa_c1|ok|true|NO
      wa_c1|level|none|YES
      wa_c1|tag|none|YES
      wa_d1|id|none|NO
      wa_d1|doc|none|NO
  - name: "what each one refuses"
    run: cd /home/learner/lab/json-shapes && test -s refusing.txt && cat refusing.txt
    expect: |
      a row that leaves out n:
      INSERT 0 1
      0|t
      a row that leaves out name:
      ERROR:  null value in column "name" of relation "wa_c1" violates not-null constraint
      DETAIL:  Failing row contains (2002, null, 0, t, null, null).
      the same two into the document:
      INSERT 0 1
      INSERT 0 1
      2001|1|1
      the wrong type into each:
      ERROR:  invalid input syntax for type integer: "x"
      LINE 1: ...sert into wa_c1 (id, name, n) values (2003, 'string-n', 'x')
                                                                         ^
      INSERT 0 1
      ERROR:  invalid input syntax for type integer: "x"
      what the document column holds:
      key missing|1
      null|1
      number|2000
      string|1
  - name: "the rules a document can carry"
    run: cd /home/learner/lab/json-shapes && test -s rules.txt && cat rules.txt
    expect: |
      a check that the key is present:
      ALTER TABLE
      a check on the shape of a value:
      ERROR:  check constraint "wa_d1_n_is_a_number" of relation "wa_d1" is violated by some row
      after clearing the bad rows out:
      2000
      ALTER TABLE
      ERROR:  new row for relation "wa_d1" violates check constraint "wa_d1_n_is_a_number"
      DETAIL:  Failing row contains (2003, {"n": "x", "name": "string-n"}).
      and uniqueness through an index:
      CREATE INDEX
      ERROR:  duplicate key value violates unique constraint "wa_d1_name"
      DETAIL:  Key ((doc ->> 'name'::text))=(n1) already exists.
  - name: "the one it cannot"
    run: cd /home/learner/lab/json-shapes && test -s nofk.txt && cat nofk.txt
    expect: |
      the foreign key on the column:
      ALTER TABLE
      and on the document:
      ERROR:  syntax error at or near "("
      LINE 1: ...table wa_d1 add constraint wa_d1_tag foreign key ((doc ->> '...
                                                                   ^
      what that costs:
      ERROR:  insert or update on table "wa_c1" violates foreign key constraint "wa_c1_tag"
      DETAIL:  Key (tag)=(green) is not present in table "wa_p1".
      INSERT 0 1
      1
      what is left:
      0
```

```task
id: p-wn-promoting
title: "Promoting a field, and what the planner knows"
folder: /home/learner/lab/json-promoting
timeout: 300
setup: |
  mkdir -p /home/learner/lab/json-promoting
  cd /home/learner/lab/json-promoting
  rm -f promoting.txt kinds.txt estimates.txt plans.txt
  psql -w -q -d learner -c "drop table if exists wb_d1, wb_c1, wb_p1 cascade" > /dev/null 2>&1
  psql -w -q -d learner -c "create table wb_p1 (tag text primary key)" -c "insert into wb_p1 values ('red'), ('blue')" -c "create table wb_c1 (id int primary key, name text not null, n int not null default 0, ok boolean not null default true, level int, tag text)" -c "insert into wb_c1 select g, 'n' || g, g % 100, g % 7 <> 0, g % 10, case when g % 3 = 0 then 'red' else 'blue' end from generate_series(1, 2000) g" -c "create table wb_d1 (id int primary key, doc jsonb not null)" -c "insert into wb_d1 select g, jsonb_build_object('name', 'n' || g, 'n', g % 100, 'ok', g % 7 <> 0, 'level', g % 10, 'tag', case when g % 3 = 0 then 'red' else 'blue' end) from generate_series(1, 2000) g" -c "insert into wb_d1 values (2005, '{\"name\": \"bad-tag\", \"n\": 1, \"tag\": \"green\"}')" -c "vacuum (analyze) wb_c1" -c "vacuum (analyze) wb_d1" > /dev/null
goal: |
  The same two tables are in the database, and one document holds a tag that
  the tag table does not have. Promote the fields that need a column, prove what
  each kind of generated column can do, then measure what the planner knows about
  each shape and which plans each one can have.

  1. `promoting.txt` -- the stored generated column and the foreign key it makes
     possible, refused while the orphan is there and enforced once it is gone, the
     same route for a not null rule, and what cannot be done to such a column
  2. `kinds.txt` -- the virtual kind and what the two stored columns cost, which
     kind each column is, all three read together, the one thing a virtual column
     cannot do, and every constraint the document column now carries
  3. `estimates.txt` -- the estimate each of the three filters gets and the truth,
     what the server knows about each shape, and the statistics an expression index
     and an analyze create
  4. `plans.txt` -- the smallest value and a range in each shape, why the document
     shape visits the heap when it is not a visibility problem, and nothing left
     behind
hints:
  - 'A generated column is computed from the row, so it cannot drift from the document.'
  - 'The letter in attgenerated is s for stored, v for virtual and empty for an ordinary column.'
  - 'Ten is the default estimate for an equality on an expression nobody has measured.'
  - 'The statistics for an expression index are filed under the name of the index.'
solution: |
  cd /home/learner/lab/json-promoting
  rm -f promoting.txt kinds.txt estimates.txt plans.txt
  echo "the field as a stored generated column:" >> promoting.txt
  psql -w -d learner -c "alter table wb_d1 add column tag text generated always as (doc ->> 'tag') stored" >> promoting.txt 2>&1
  echo "the foreign key it makes possible:" >> promoting.txt
  psql -w -d learner -c "alter table wb_d1 add constraint wb_d1_tag_fk foreign key (tag) references wb_p1 (tag)" >> promoting.txt 2>&1
  echo "after removing the orphan:" >> promoting.txt
  psql -w -q -d learner -tA -c "delete from wb_d1 where id > 2000" -c "alter table wb_d1 add constraint wb_d1_tag_fk foreign key (tag) references wb_p1 (tag)" -c "select count(*) as documents_left from wb_d1" >> promoting.txt 2>&1
  psql -w -d learner -c "insert into wb_d1 (id, doc) values (2005, '{\"name\": \"bad-tag\", \"n\": 1, \"tag\": \"green\"}')" >> promoting.txt 2>&1
  echo "not null the same way:" >> promoting.txt
  psql -w -d learner -c "alter table wb_d1 add column nm text not null generated always as (doc ->> 'name') stored" >> promoting.txt 2>&1
  psql -w -d learner -c "insert into wb_d1 (id, doc) values (2006, '{\"tag\": \"red\", \"n\": 1}')" >> promoting.txt 2>&1
  echo "and what cannot be done to it:" >> promoting.txt
  psql -w -d learner -c "update wb_d1 set nm = 'x' where id = 5" >> promoting.txt 2>&1
  echo "the virtual kind:" >> kinds.txt
  psql -w -d learner -c "alter table wb_d1 add column nv int generated always as ((doc ->> 'n')::int) virtual" >> kinds.txt 2>&1
  echo "what the two stored columns cost:" >> kinds.txt
  psql -w -d learner -tA -F '|' -c "select pg_relation_size('wb_c1') as columns_bytes, pg_relation_size('wb_d1') as document_bytes_now" >> kinds.txt 2>&1
  echo "which kind each column is:" >> kinds.txt
  psql -w -d learner -tA -F '|' -c "select attname, case attgenerated when 's' then 'stored' when 'v' then 'virtual' else 'plain' end as kind, atttypid::regtype as type from pg_attribute where attrelid = 'wb_d1'::regclass and attnum > 0 and not attisdropped order by attnum" >> kinds.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select id, nm, tag, nv from wb_d1 where id = 5" >> kinds.txt 2>&1
  echo "and the one thing a virtual column cannot do:" >> kinds.txt
  psql -w -d learner -c "create index wb_d1_nv on wb_d1 (nv)" >> kinds.txt 2>&1
  echo "what the document column now carries:" >> kinds.txt
  psql -w -d learner -tA -F '|' -c "select conname, contype, pg_get_constraintdef(oid) as definition from pg_constraint where conrelid = 'wb_d1'::regclass order by conname" >> kinds.txt 2>&1
  echo "the estimate for each shape:" >> estimates.txt
  psql -w -d learner -c "explain select count(*) from wb_c1 where n = 5" 2>&1 | grep -o "rows=[0-9]*" | head -2 >> estimates.txt
  psql -w -d learner -c "explain select count(*) from wb_d1 where (doc ->> 'n')::int = 5" 2>&1 | grep -o "rows=[0-9]*" | head -2 >> estimates.txt
  psql -w -d learner -c "explain select count(*) from wb_d1 where doc @> '{\"n\": 5}'" 2>&1 | grep -o "rows=[0-9]*" | head -2 >> estimates.txt
  echo "and the truth:" >> estimates.txt
  psql -w -d learner -tA -F '|' -c "select (select count(*) from wb_c1 where n = 5) as in_the_columns, (select count(*) from wb_d1 where (doc ->> 'n')::int = 5) as in_the_documents" >> estimates.txt 2>&1
  echo "what the server knows about each:" >> estimates.txt
  psql -w -d learner -tA -F '|' -c "select tablename, attname, n_distinct, null_frac from pg_stats where tablename in ('wb_c1', 'wb_d1') order by tablename, attname" >> estimates.txt 2>&1
  echo "after an expression index and an analyze:" >> estimates.txt
  psql -w -q -d learner -tA -F '|' -c "create index wb_d1_n on wb_d1 (((doc ->> 'n')::int))" -c "analyze wb_d1" -c "select tablename, attname, n_distinct, null_frac from pg_stats where tablename = 'wb_d1_n'" >> estimates.txt 2>&1
  psql -w -d learner -c "explain select count(*) from wb_d1 where (doc ->> 'n')::int = 5" 2>&1 | grep -o "rows=[0-9]*" | head -2 >> estimates.txt
  psql -w -q -d learner -tA -c "create index wb_c1_n on wb_c1 (n)" -c "vacuum (analyze) wb_c1" -c "vacuum (analyze) wb_d1" > /dev/null 2>&1
  echo "the smallest value in each shape:" >> plans.txt
  psql -w -d learner -c "explain (costs off) select min(n) from wb_c1" >> plans.txt 2>&1
  psql -w -d learner -c "explain (costs off) select min((doc ->> 'n')::int) from wb_d1" >> plans.txt 2>&1
  echo "a range over each shape:" >> plans.txt
  psql -w -d learner -c "explain (costs off) select count(*) from wb_c1 where n between 10 and 12" >> plans.txt 2>&1
  psql -w -d learner -c "explain (costs off) select count(*) from wb_d1 where (doc ->> 'n')::int between 10 and 12" >> plans.txt 2>&1
  echo "and why, since it is not visibility:" >> plans.txt
  psql -w -d learner -tA -F '|' -c "select relname, relallvisible = relpages as all_pages_visible, (select pg_index_column_has_property(i.indexrelid, 1, 'returnable') from pg_index i join pg_class ic on ic.oid = i.indexrelid where i.indrelid = c.oid and ic.relname in ('wb_c1_n', 'wb_d1_n')) as first_column_returnable from pg_class c where relname in ('wb_c1', 'wb_d1') order by relname" >> plans.txt 2>&1
  echo "what is left:" >> plans.txt
  psql -w -q -d learner -tA -c "drop table wb_d1, wb_c1, wb_p1 cascade" -c "select count(*) as lab_relations from pg_class where relname like 'wb#_%' escape '#'" >> plans.txt 2>&1
checks:
  - name: "promoting a field"
    run: cd /home/learner/lab/json-promoting && test -s promoting.txt && cat promoting.txt
    expect: |
      the field as a stored generated column:
      ALTER TABLE
      the foreign key it makes possible:
      ERROR:  insert or update on table "wb_d1" violates foreign key constraint "wb_d1_tag_fk"
      DETAIL:  Key (tag)=(green) is not present in table "wb_p1".
      after removing the orphan:
      2000
      ERROR:  insert or update on table "wb_d1" violates foreign key constraint "wb_d1_tag_fk"
      DETAIL:  Key (tag)=(green) is not present in table "wb_p1".
      not null the same way:
      ALTER TABLE
      ERROR:  null value in column "nm" of relation "wb_d1" violates not-null constraint
      DETAIL:  Failing row contains (2006, {"n": 1, "tag": "red"}, red, null).
      and what cannot be done to it:
      ERROR:  column "nm" can only be updated to DEFAULT
      DETAIL:  Column "nm" is a generated column.
  - name: "the two kinds of generated column"
    run: cd /home/learner/lab/json-promoting && test -s kinds.txt && cat kinds.txt
    expect: |
      the virtual kind:
      ALTER TABLE
      what the two stored columns cost:
      122880|524288
      which kind each column is:
      id|plain|integer
      doc|plain|jsonb
      tag|stored|text
      nm|stored|text
      nv|virtual|integer
      5|n5|blue|5
      and the one thing a virtual column cannot do:
      ERROR:  indexes on virtual generated columns are not supported
      what the document column now carries:
      wb_d1_doc_not_null|n|NOT NULL doc
      wb_d1_id_not_null|n|NOT NULL id
      wb_d1_nm_not_null|n|NOT NULL nm
      wb_d1_pkey|p|PRIMARY KEY (id)
      wb_d1_tag_fk|f|FOREIGN KEY (tag) REFERENCES wb_p1(tag)
  - name: "what the planner knows"
    run: cd /home/learner/lab/json-promoting && test -s estimates.txt && cat estimates.txt
    expect: |
      the estimate for each shape:
      rows=1
      rows=20
      rows=1
      rows=10
      rows=1
      rows=20
      and the truth:
      20|20
      what the server knows about each:
      wb_c1|id|-1|0
      wb_c1|level|10|0
      wb_c1|n|100|0
      wb_c1|name|-1|0
      wb_c1|ok|2|0
      wb_c1|tag|2|0
      wb_d1|doc|-1|0
      wb_d1|id|-1|0
      after an expression index and an analyze:
      wb_d1_n|int4|100|0
      rows=1
      rows=20
  - name: "the plans each shape can have"
    run: cd /home/learner/lab/json-promoting && test -s plans.txt && cat plans.txt
    expect: |
      the smallest value in each shape:
                            QUERY PLAN                      
      ------------------------------------------------------
       Result
         InitPlan 1
           ->  Limit
                 ->  Index Only Scan using wb_c1_n on wb_c1
      (4 rows)

                                      QUERY PLAN                                
      --------------------------------------------------------------------------
       Result
         InitPlan 1
           ->  Limit
                 ->  Index Scan using wb_d1_n on wb_d1
                       Index Cond: (((doc ->> 'n'::text))::integer IS NOT NULL)
      (5 rows)

      a range over each shape:
                        QUERY PLAN                   
      -----------------------------------------------
       Aggregate
         ->  Index Only Scan using wb_c1_n on wb_c1
               Index Cond: ((n >= 10) AND (n <= 12))
      (3 rows)

                                                        QUERY PLAN                                                   
      ---------------------------------------------------------------------------------------------------------------
       Aggregate
         ->  Bitmap Heap Scan on wb_d1
               Recheck Cond: ((((doc ->> 'n'::text))::integer >= 10) AND (((doc ->> 'n'::text))::integer <= 12))
               ->  Bitmap Index Scan on wb_d1_n
                     Index Cond: ((((doc ->> 'n'::text))::integer >= 10) AND (((doc ->> 'n'::text))::integer <= 12))
      (5 rows)

      and why, since it is not visibility:
      wb_c1|t|t
      wb_d1|t|t
      what is left:
      0
```

```task
id: p-wn-deciding
title: "The wide document, the types, and the three shapes"
folder: /home/learner/lab/json-deciding
timeout: 300
setup: |
  mkdir -p /home/learner/lab/json-deciding
  cd /home/learner/lab/json-deciding
  rm -f wide.txt types.txt shapes.txt engines.txt wc.db
  psql -w -q -d learner -c "drop table if exists wc_s3, wc_s2, wc_s1, wc_w2, wc_w1, wc_t2, wc_t1, wc_p1 cascade" > /dev/null 2>&1
  psql -w -q -d learner -c "create table wc_p1 (tag text primary key)" -c "insert into wc_p1 values ('red'), ('blue')" -c "create table wc_w1 (id int primary key, doc jsonb not null)" -c "insert into wc_w1 select g, jsonb_build_object('name', 'n' || g, 'n', g % 10, 'blob', (select string_agg(md5((g * 1000 + h)::text), '') from generate_series(1, 300) h)) from generate_series(1, 200) g" -c "create table wc_w2 (id int primary key, name text not null, n int not null, blob text not null)" -c "insert into wc_w2 select g, 'n' || g, g % 10, (select string_agg(md5((g * 1000 + h)::text), '') from generate_series(1, 300) h) from generate_series(1, 200) g" -c "vacuum (analyze) wc_w1" -c "vacuum (analyze) wc_w2" > /dev/null
  psql -w -q -d learner -c "create table wc_t1 (id int primary key, d date not null)" -c "insert into wc_t1 values (1, '2026-01-09'), (2, '2026-01-10'), (3, '2026-02-01')" -c "create table wc_t2 (id int primary key, doc jsonb not null)" -c "insert into wc_t2 values (1, '{\"d\": \"2026-01-09\"}'), (2, '{\"d\": \"2026-1-10\"}'), (3, '{\"d\": \"2026-02-01\"}')" > /dev/null
  mysql --default-character-set=utf8mb4 learner -e "drop table if exists wc_m2; drop table if exists wc_m1; drop table if exists wc_m3" > /dev/null 2>&1
  mysql --default-character-set=utf8mb4 learner -e "create table wc_m1 (id int primary key, name varchar(30) not null, n int not null default 0); create table wc_m2 (id int primary key, doc json not null); create table wc_m3 (name varchar(30) primary key); insert into wc_m3 values ('n1'), ('n2')" > /dev/null 2>&1
  mysql --default-character-set=utf8mb4 learner -e "set session cte_max_recursion_depth = 5000; insert into wc_m1 (id, name, n) with recursive s (n) as (select 1 union all select n + 1 from s where n < 2000) select n, concat('n', n), n % 100 from s; insert into wc_m2 (id, doc) with recursive s (n) as (select 1 union all select n + 1 from s where n < 2000) select n, json_object('name', concat('n', n), 'n', n % 100) from s; analyze table wc_m1; analyze table wc_m2" > /dev/null 2>&1
goal: |
  Two pairs of tables are in the database, one pair with a large field in
  every row and one pair holding dates, with two MySQL tables beside them. Measure
  what a filter costs inside a wide document, what a type the document does not
  have costs, build the hybrid shape, then ask the other two engines.

  1. `wide.txt` -- one wide document and the small field inside it, what the two
     shapes cost on disk, and the pages one filter reads in each
  2. `types.txt` -- the newest date in each shape, the same filter three ways, and
     a value that is not a date in each shape
  3. `shapes.txt` -- the hybrid table with its check and its foreign key, what the
     three shapes cost, the same two questions in all three, the two plans the
     hybrid gets, and the two inserts it refuses
  4. `engines.txt` -- what the shapes cost in MySQL, the wrong type into each and
     what the cast gives, promotion there with the two kinds, the same readings in
     SQLite, and nothing left behind in any of the three
hints:
  - 'The totals being equal is what makes the page counts a fair comparison.'
  - 'Text sorts character by character, so a single digit month sorts after a padded one.'
  - 'The check on the document column is what stops a promoted field drifting back into it.'
  - 'MySQL indexes a virtual generated column but refuses a foreign key on one, and SQLite can only add the virtual kind.'
solution: |
  cd /home/learner/lab/json-deciding
  rm -f wide.txt types.txt shapes.txt engines.txt wc.db
  echo "one wide document:" >> wide.txt
  psql -w -d learner -tA -F '|' -c "select pg_column_size(doc) as whole_document, pg_column_size(doc ->> 'n') as one_small_field, length(doc ->> 'blob') as blob_characters from wc_w1 where id = 1" >> wide.txt 2>&1
  echo "what the two shapes cost on disk:" >> wide.txt
  psql -w -d learner -tA -F '|' -c "select pg_relation_size('wc_w1') as document_heap, pg_relation_size((select reltoastrelid from pg_class where relname = 'wc_w1')) as document_toast, pg_relation_size('wc_w2') as column_heap, pg_relation_size((select reltoastrelid from pg_class where relname = 'wc_w2')) as column_toast, pg_total_relation_size('wc_w1') = pg_total_relation_size('wc_w2') as same_total" >> wide.txt 2>&1
  echo "and what one filter reads:" >> wide.txt
  psql -w -q -d learner -c "select count(*) from wc_w1 where (doc ->> 'n')::int = 1" -c "select count(*) from wc_w2 where n = 1" > /dev/null 2>&1
  psql -w -d learner -c "explain (analyze, timing off, costs off, buffers) select count(*) from wc_w1 where (doc ->> 'n')::int = 1" 2>&1 | grep "shared hit" | head -1 >> wide.txt
  psql -w -d learner -c "explain (analyze, timing off, costs off, buffers) select count(*) from wc_w2 where n = 1" 2>&1 | grep "shared hit" | head -1 >> wide.txt
  echo "the newest date in each shape:" >> types.txt
  psql -w -d learner -tA -F '|' -c "select 'the column' as source, max(d)::text as newest from wc_t1 union all select 'the document', max(doc ->> 'd') from wc_t2" >> types.txt 2>&1
  echo "the same filter three ways:" >> types.txt
  psql -w -d learner -tA -F '|' -c "select (select count(*) from wc_t1 where d > '2026-01-20') as by_date, (select count(*) from wc_t2 where doc ->> 'd' > '2026-01-20') as by_text, (select count(*) from wc_t2 where (doc ->> 'd')::date > '2026-01-20') as by_cast" >> types.txt 2>&1
  echo "a value that is not a date:" >> types.txt
  psql -w -q -d learner -tA -c "insert into wc_t2 values (4, '{\"d\": \"last tuesday\"}')" -c "select count(*) as after_the_twentieth from wc_t2 where (doc ->> 'd')::date > '2026-01-20'" >> types.txt 2>&1
  psql -w -d learner -c "insert into wc_t1 values (4, 'last tuesday')" >> types.txt 2>&1
  psql -w -q -d learner -tA -c "create table wc_s1 (id int primary key, name text not null, n int not null, tag text not null, level int not null, ok boolean not null)" -c "insert into wc_s1 select g, 'n' || g, g % 100, case when g % 3 = 0 then 'red' else 'blue' end, g % 10, g % 7 <> 0 from generate_series(1, 2000) g" -c "create index wc_s1_n on wc_s1 (n)" -c "create index wc_s1_tag on wc_s1 (tag)" -c "create index wc_s1_level on wc_s1 (level)" -c "vacuum (analyze) wc_s1" > /dev/null 2>&1
  psql -w -q -d learner -tA -c "create table wc_s2 (id int primary key, doc jsonb not null)" -c "insert into wc_s2 select g, jsonb_build_object('name', 'n' || g, 'n', g % 100, 'tag', case when g % 3 = 0 then 'red' else 'blue' end, 'level', g % 10, 'ok', g % 7 <> 0) from generate_series(1, 2000) g" -c "create index wc_s2_gin on wc_s2 using gin (doc jsonb_path_ops)" -c "create index wc_s2_n on wc_s2 (((doc ->> 'n')::int))" -c "vacuum (analyze) wc_s2" > /dev/null 2>&1
  echo "the hybrid shape:" >> shapes.txt
  psql -w -d learner -c "create table wc_s3 (id int primary key, name text not null, n int not null default 0, tag text references wc_p1 (tag), rest jsonb not null default '{}' check (not (rest ?| array['name', 'n', 'tag'])))" >> shapes.txt 2>&1
  psql -w -q -d learner -tA -c "insert into wc_s3 select g, 'n' || g, g % 100, case when g % 3 = 0 then 'red' else 'blue' end, jsonb_build_object('level', g % 10, 'ok', g % 7 <> 0) from generate_series(1, 2000) g" -c "create index wc_s3_n on wc_s3 (n)" -c "create index wc_s3_tag on wc_s3 (tag)" -c "create index wc_s3_rest on wc_s3 using gin (rest jsonb_path_ops)" -c "vacuum (analyze) wc_s3" -c "select count(*) as rows_in_the_hybrid from wc_s3" >> shapes.txt 2>&1
  echo "what the three cost:" >> shapes.txt
  psql -w -d learner -tA -F '|' -c "select 'columns' as shape, pg_relation_size('wc_s1') as table_bytes, pg_total_relation_size('wc_s1') - pg_relation_size('wc_s1') as index_bytes, pg_total_relation_size('wc_s1') as total union all select 'document', pg_relation_size('wc_s2'), pg_total_relation_size('wc_s2') - pg_relation_size('wc_s2'), pg_total_relation_size('wc_s2') union all select 'hybrid', pg_relation_size('wc_s3'), pg_total_relation_size('wc_s3') - pg_relation_size('wc_s3'), pg_total_relation_size('wc_s3')" >> shapes.txt 2>&1
  echo "the same two questions in all three:" >> shapes.txt
  psql -w -d learner -tA -F '|' -c "select (select count(*) from wc_s1 where n = 5) as columns_n, (select count(*) from wc_s2 where (doc ->> 'n')::int = 5) as document_n, (select count(*) from wc_s3 where n = 5) as hybrid_n, (select count(*) from wc_s1 where tag = 'red' and level = 5) as columns_two, (select count(*) from wc_s2 where doc @> '{\"tag\": \"red\", \"level\": 5}') as document_two, (select count(*) from wc_s3 where tag = 'red' and rest @> '{\"level\": 5}') as hybrid_two" >> shapes.txt 2>&1
  echo "the two plans the hybrid gets:" >> shapes.txt
  psql -w -d learner -c "explain (costs off) select count(*) from wc_s3 where n = 5" >> shapes.txt 2>&1
  psql -w -d learner -c "explain (costs off) select count(*) from wc_s3 where tag = 'red' and rest @> '{\"level\": 5}'" >> shapes.txt 2>&1
  echo "and the two it refuses:" >> shapes.txt
  psql -w -d learner -c "insert into wc_s3 values (2001, 'drifted', 1, 'red', '{\"name\": \"drifted\"}')" >> shapes.txt 2>&1
  psql -w -d learner -c "insert into wc_s3 values (2002, 'bad-tag', 1, 'green', '{}')" >> shapes.txt 2>&1
  echo "what the two shapes cost in mysql:" >> engines.txt
  mysql --default-character-set=utf8mb4 learner -e "select table_name, data_length from information_schema.tables where table_schema = 'learner' and table_name in ('wc_m1', 'wc_m2') order by table_name" >> engines.txt 2>&1
  echo "the wrong type into each:" >> engines.txt
  mysql --default-character-set=utf8mb4 learner -e "insert into wc_m1 (id, name, n) values (2001, 'string-n', 'x')" >> engines.txt 2>&1
  mysql --default-character-set=utf8mb4 learner -e "insert into wc_m2 values (2001, json_object('name', 'string-n', 'n', 'x')); select max(cast(doc ->> '\$.n' as unsigned)) as biggest_n from wc_m2" >> engines.txt 2>&1
  mysql --default-character-set=utf8mb4 --show-warnings learner -e "select cast('x' as unsigned) as what_the_cast_gives" >> engines.txt 2>&1
  echo "promotion there:" >> engines.txt
  mysql --default-character-set=utf8mb4 learner -e "delete from wc_m2 where id > 2; alter table wc_m2 add column nm varchar(30) generated always as (doc ->> '\$.name') stored, add unique index wc_m2_nm (nm); select count(*) as named_rows from wc_m2" >> engines.txt 2>&1
  mysql --default-character-set=utf8mb4 learner -e "alter table wc_m2 add column nv int generated always as (doc ->> '\$.n') virtual; alter table wc_m2 add constraint wc_m2_fk2 foreign key (nv) references wc_m3 (name)" >> engines.txt 2>&1
  mysql --default-character-set=utf8mb4 learner -e "create index wc_m2_nv on wc_m2 (nv); explain select count(*) from wc_m2 where nv = 5" 2>&1 | cut -f5,7,12 >> engines.txt
  echo "and in sqlite:" >> engines.txt
  sqlite3 wc.db "create table wc_q1 (id integer primary key, name text not null, n integer not null default 0) strict" "create table wc_q2 (id integer primary key, doc text not null check (json_valid(doc)))" "insert into wc_q1 (id, name, n) with recursive s (n) as (select 1 union all select n + 1 from s where n < 2000) select n, 'n' || n, n % 100 from s" "insert into wc_q2 (id, doc) with recursive s (n) as (select 1 union all select n + 1 from s where n < 2000) select n, json_object('name', 'n' || n, 'n', n % 100) from s" "analyze" >> engines.txt 2>&1
  sqlite3 -table wc.db "select name, sum(pgsize) as bytes from dbstat where name like 'wc#_%' escape '#' group by 1 order by 1" >> engines.txt 2>&1
  sqlite3 wc.db "insert into wc_q1 (id, name, n) values (2001, 'string-n', 'x')" >> engines.txt 2>&1
  sqlite3 wc.db "insert into wc_q2 values (2001, json_object('name', 'string-n', 'n', 'x'))" "select max(cast(doc ->> '\$.n' as integer)) as biggest_n from wc_q2" >> engines.txt 2>&1
  sqlite3 wc.db "alter table wc_q2 add column nm text generated always as (doc ->> '\$.name') stored" >> engines.txt 2>&1
  sqlite3 wc.db "alter table wc_q2 add column nv text generated always as (doc ->> '\$.name') virtual" "create unique index wc_q2_nv on wc_q2 (nv)" "explain query plan select count(*) from wc_q2 where nv = 'n5'" >> engines.txt 2>&1
  sqlite3 wc.db "insert into wc_q2 values (2003, json_object('name', 'n5', 'n', 1))" >> engines.txt 2>&1
  echo "what is left:" >> engines.txt
  psql -w -q -d learner -tA -c "drop table wc_s3, wc_s2, wc_s1, wc_w2, wc_w1, wc_t2, wc_t1, wc_p1 cascade" -c "select count(*) as lab_relations from pg_class where relname like 'wc#_%' escape '#'" >> engines.txt 2>&1
  mysql --default-character-set=utf8mb4 learner -e "drop table wc_m2; drop table wc_m1; drop table wc_m3; select count(*) as mysql_tables from information_schema.tables where table_schema = 'learner' and table_name like 'wc#_%' escape '#'" >> engines.txt 2>&1
  rm -f wc.db
  ls wc.db 2>&1 | sed 's/.*: //' >> engines.txt
checks:
  - name: "the wide document"
    run: cd /home/learner/lab/json-deciding && test -s wide.txt && cat wide.txt
    expect: |
      one wide document:
      9650|5|9600
      what the two shapes cost on disk:
      16384|2048000|16384|2048000|t
      and what one filter reads:
         Buffers: shared hit=825
         Buffers: shared hit=2
  - name: "the types the document does not have"
    run: cd /home/learner/lab/json-deciding && test -s types.txt && cat types.txt
    expect: |
      the newest date in each shape:
      the column|2026-02-01
      the document|2026-1-10
      the same filter three ways:
      1|2|1
      a value that is not a date:
      ERROR:  invalid input syntax for type date: "last tuesday"
      ERROR:  invalid input syntax for type date: "last tuesday"
      LINE 1: insert into wc_t1 values (4, 'last tuesday')
                                           ^
  - name: "the three shapes"
    run: cd /home/learner/lab/json-deciding && test -s shapes.txt && cat shapes.txt
    expect: |
      the hybrid shape:
      CREATE TABLE
      2000
      what the three cost:
      columns|122880|204800|327680
      document|253952|286720|540672
      hybrid|188416|188416|376832
      the same two questions in all three:
      20|20|20|67|67|67
      the two plans the hybrid gets:
                        QUERY PLAN                  
      ----------------------------------------------
       Aggregate
         ->  Index Only Scan using wc_s3_n on wc_s3
               Index Cond: (n = 5)
      (3 rows)

                              QUERY PLAN                         
      -----------------------------------------------------------
       Aggregate
         ->  Bitmap Heap Scan on wc_s3
               Recheck Cond: (rest @> '{"level": 5}'::jsonb)
               Filter: (tag = 'red'::text)
               ->  Bitmap Index Scan on wc_s3_rest
                     Index Cond: (rest @> '{"level": 5}'::jsonb)
      (6 rows)

      and the two it refuses:
      ERROR:  new row for relation "wc_s3" violates check constraint "wc_s3_rest_check"
      DETAIL:  Failing row contains (2001, drifted, 1, red, {"name": "drifted"}).
      ERROR:  insert or update on table "wc_s3" violates foreign key constraint "wc_s3_tag_fkey"
      DETAIL:  Key (tag)=(green) is not present in table "wc_p1".
  - name: "the other two engines"
    run: cd /home/learner/lab/json-deciding && test -s engines.txt && cat engines.txt
    expect: |
      what the two shapes cost in mysql:
      TABLE_NAME	DATA_LENGTH
      wc_m1	98304
      wc_m2	147456
      the wrong type into each:
      ERROR 1366 (HY000) at line 1: Incorrect integer value: 'x' for column 'n' at row 1
      biggest_n
      99
      what_the_cast_gives
      0
      Warning (Code 1292): Truncated incorrect INTEGER value: 'x'
      promotion there:
      named_rows
      2
      ERROR 3733 (HY000) at line 1: Foreign key 'wc_m2_fk2' uses virtual column 'nv' which is not supported.
      type	key	Extra
      ref	wc_m2_nv	Using index
      and in sqlite:
      +-------+-------+
      | name  | bytes |
      +-------+-------+
      | wc_q1 | 36864 |
      | wc_q2 | 65536 |
      +-------+-------+
      Error: stepping, cannot store TEXT value in INTEGER column wc_q1.n (19)
      99
      Error: stepping, cannot add a STORED column
      QUERY PLAN
      `--SEARCH wc_q2 USING INDEX wc_q2_nv (nv=?)
      Error: stepping, UNIQUE constraint failed: wc_q2.nv (19)
      what is left:
      0
      mysql_tables
      0
      No such file or directory
```
