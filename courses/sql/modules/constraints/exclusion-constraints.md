---
id: exclusion-constraints
title: "Exclusion constraints"
summary: "One room cannot hold two meetings at once, and no unique constraint can say so. The clause that can, the index method it needs, the error it gives, and the trigger you would otherwise write, measured against it for code, for plans and for the race it cannot see."
minutes: 34
objectives:
  - Forbid overlapping ranges with EXCLUDE USING gist and read the conflict it reports
  - Install btree_gist and say which column made it necessary
  - Find the constraint, its index and its operators in the catalog
  - Name what an exclusion constraint lets through and what an upsert can do with it
  - Write the trigger that does the same job, and measure it against the constraint
  - Show the overlap two concurrent transactions get past a trigger, and the lock that stops them
sources:
  - title: "PostgreSQL CREATE TABLE"
    url: https://www.postgresql.org/docs/18/sql-createtable.html
  - title: "PostgreSQL btree_gist"
    url: https://www.postgresql.org/docs/18/btree-gist.html
resources:
  - title: "PostgreSQL range types"
    url: https://www.postgresql.org/docs/18/rangetypes.html
    kind: reference
  - title: "PostgreSQL index locking"
    url: https://www.postgresql.org/docs/18/index-locking.html
    kind: reference
  - title: "PostgreSQL CREATE TRIGGER"
    url: https://www.postgresql.org/docs/18/sql-createtrigger.html
    kind: reference
---

A unique constraint can say that two rows do not hold the same value. It cannot say that two rows do
not hold overlapping values, because overlap is not equality: the meeting from nine to ten and the
meeting from half past nine to half past ten are different rows with different values, and they
cannot both have the room.

An exclusion constraint generalises the comparison. Instead of one fixed operator, you name an
operator per column, and the constraint refuses a row whose columns all compare true against some
existing row. With `=` on every column it is a unique constraint. With `&&` on a range column it is
the rule a booking table needs.

## What overlap means

```console runnable
$ psql -tA -F '|' -c "select '[1,5)'::int4range && '[5,9)'::int4range, '[1,5)'::int4range && '[4,9)'::int4range"
f|t
```

The `&&` operator asks whether two ranges have any point in common. The first pair does not: `[1,5)`
has a square bracket at the start and a round one at the end, so it holds 1, 2, 3 and 4 and stops
before 5, which is exactly where the second range begins. The second pair shares the value 4. Back
to back is not overlapping, and that distinction is the whole reason to store a range rather than two
separate columns. [[more-data-types]] has the bounds and the rest of the range operators.

## The clause, and what it needs first

The constraint wants an index method that can answer its operators. GiST can answer `&&` for ranges
out of the box, and knows nothing about integers until you tell it:

```console runnable
$ psql -c "DROP EXTENSION IF EXISTS btree_gist"
NOTICE:  extension "btree_gist" does not exist, skipping
DROP EXTENSION
$ psql -c "CREATE TABLE el_room (id int PRIMARY KEY, room int, during tsrange, EXCLUDE USING gist (room WITH =, during WITH &&))" 2>&1 | head -3
ERROR:  data type integer has no default operator class for access method "gist"
HINT:  You must specify an operator class for the index or define a default operator class for the data type.
```

The complaint is about `room`, the integer, not about the range. A GiST index over one range column
needs nothing installed:

```console runnable
$ psql -c "CREATE TABLE el_r (id int PRIMARY KEY, during tsrange, EXCLUDE USING gist (during WITH &&))"
CREATE TABLE
$ psql -q -c "INSERT INTO el_r VALUES (1, '[2026-03-01 09:00, 2026-03-01 10:00)')"
$ psql -c "INSERT INTO el_r VALUES (2, '[2026-03-01 09:30, 2026-03-01 10:30)')" 2>&1 | head -2
ERROR:  conflicting key value violates exclusion constraint "el_r_during_excl"
DETAIL:  Key (during)=(["2026-03-01 09:30:00","2026-03-01 10:30:00")) conflicts with existing key (during)=(["2026-03-01 09:00:00","2026-03-01 10:00:00")).
```

That table allows one booking in the building at a time, which is not what anyone wants. The second
column, the one that says which room, is what makes the constraint useful and what makes the
extension necessary. `btree_gist` adds GiST operator classes for the ordinary scalar types, so an
integer can sit in a GiST index alongside a range:

```console runnable
$ psql -c "CREATE EXTENSION IF NOT EXISTS btree_gist"
CREATE EXTENSION
$ psql -tA -F '|' -c "select extname, extversion from pg_extension where extname = 'btree_gist'"
btree_gist|1.8
```

It is a contrib extension, shipped with the server and installed per database, and
[[the-supplied-modules]] has the others. Installing it is a schema change like any other, and it is
the first line of every migration that adds a constraint like this one.

## One room at a time

```console runnable
$ psql -c "CREATE TABLE el_room (id int PRIMARY KEY, room int, during tsrange, EXCLUDE USING gist (room WITH =, during WITH &&))"
CREATE TABLE
$ psql -q -c "INSERT INTO el_room VALUES (1, 1, '[2026-03-01 09:00, 2026-03-01 10:00)')"
$ psql -c "INSERT INTO el_room VALUES (2, 1, '[2026-03-01 09:30, 2026-03-01 10:30)')" 2>&1 | head -4
ERROR:  conflicting key value violates exclusion constraint "el_room_room_during_excl"
DETAIL:  Key (room, during)=(1, ["2026-03-01 09:30:00","2026-03-01 10:30:00")) conflicts with existing key (room, during)=(1, ["2026-03-01 09:00:00","2026-03-01 10:00:00")).
$ psql -q -c "INSERT INTO el_room VALUES (3, 2, '[2026-03-01 09:30, 2026-03-01 10:30)')"
$ psql -q -c "INSERT INTO el_room VALUES (4, 1, '[2026-03-01 10:00, 2026-03-01 11:00)')"
$ psql -tA -F '|' -c "select id, room, during from el_room order by id"
1|1|["2026-03-01 09:00:00","2026-03-01 10:00:00")
3|2|["2026-03-01 09:30:00","2026-03-01 10:30:00")
4|1|["2026-03-01 10:00:00","2026-03-01 11:00:00")
```

Four inserts and three rows. The second one asked for room 1 from half past nine, half an hour into
a booking that runs to ten, and the DETAIL line prints both keys: the one being written and the one
it conflicts with. The third asked for the same half hour in room 2, where `room WITH =` is false, so
the pair of operators is not both true and the row goes in. The fourth asked for room 1 from ten,
which touches the first booking without overlapping it, and `&&` is false there.

The error gets its own SQLSTATE, and the verbose form names the constraint and the function that
raised it:

```console runnable
$ psql -q -v VERBOSITY=verbose -c "INSERT INTO el_room VALUES (5, 1, '[2026-03-01 09:15, 2026-03-01 09:45)')" 2>&1 | head -8
ERROR:  23P01: conflicting key value violates exclusion constraint "el_room_room_during_excl"
DETAIL:  Key (room, during)=(1, ["2026-03-01 09:15:00","2026-03-01 09:45:00")) conflicts with existing key (room, during)=(1, ["2026-03-01 09:00:00","2026-03-01 10:00:00")).
SCHEMA NAME:  public
TABLE NAME:  el_room
CONSTRAINT NAME:  el_room_room_during_excl
LOCATION:  check_exclusion_or_unique_constraint, execIndexing.c:928
```

`23P01` is `exclusion_violation`, a code of its own rather than the `23505` a unique constraint
raises. The function in the LOCATION line, `check_exclusion_or_unique_constraint`, is shared: it is
the same code path that enforces unique indexes, which is the clearest hint about how this constraint
works. A row is inserted into the index, the index is searched for anything the operators match, and
the row is taken back out again if something is found.

## What the server wrote down

```console runnable
$ psql -c "\d el_room"
              Table "public.el_room"
 Column |  Type   | Collation | Nullable | Default
--------+---------+-----------+----------+---------
 id     | integer |           | not null |
 room   | integer |           |          |
 during | tsrange |           |          |
Indexes:
    "el_room_pkey" PRIMARY KEY, btree (id)
    "el_room_room_during_excl" EXCLUDE USING gist (room WITH =, during WITH &&)
```

The constraint is printed with the indexes, because it is one:

```console runnable
$ psql -tA -F '|' -c "select conname, contype, conindid::regclass, pg_get_constraintdef(oid) from pg_constraint where conrelid='el_room'::regclass and contype='x'"
el_room_room_during_excl|x|el_room_room_during_excl|EXCLUDE USING gist (room WITH =, during WITH &&)
$ psql -tA -F '|' -c "select i.relname, am.amname from pg_class i join pg_am am on am.oid=i.relam where i.relname='el_room_room_during_excl'"
el_room_room_during_excl|gist
$ psql -tA -F '|' -c "select conname, (select string_agg(o.oprname, ' ' order by u.ord) from unnest(conexclop) with ordinality u(oid, ord) join pg_operator o on o.oid=u.oid) as ops from pg_constraint where conrelid='el_room'::regclass and contype='x'"
el_room_room_during_excl|= &&
```

`contype` is `x`, a letter of its own beside `p`, `u`, `f` and `c`. `conindid` points at an index with
the constraint's own name, built with the `gist` method rather than `btree`. And `conexclop` is the
one column no other constraint type uses: an array of operator oids, one per index column, in index
order. Joining it to `pg_operator` prints the two operators back out, `=` for the room and `&&` for
the range, which is the whole rule in two symbols. [[the-catalogs]] is where to go when a schema
hands you a letter and an oid array, and [[the-other-index-types]] is where GiST itself is taken
apart.

The index is not yours to drop:

```console runnable
$ psql -c "DROP INDEX el_room_room_during_excl" 2>&1 | head -3
ERROR:  cannot drop index el_room_room_during_excl because constraint el_room_room_during_excl on table el_room requires it
HINT:  You can drop constraint el_room_room_during_excl on table el_room instead.
```

## What it lets through

The constraint compares a candidate row against existing rows with the operators you named, and an
operator that is not true lets the row in. Two cases follow from that and surprise people:

```console runnable
$ psql -q -c "INSERT INTO el_room VALUES (6, null, '[2026-03-01 09:00, 2026-03-01 10:00)'), (7, null, '[2026-03-01 09:00, 2026-03-01 10:00)')"
$ psql -q -c "INSERT INTO el_room VALUES (8, 1, 'empty'), (9, 1, 'empty')"
$ psql -tA -F '|' -c "select count(*) filter (where room is null), count(*) filter (where isempty(during)), count(*) from el_room"
2|2|7
```

Two identical bookings with a null room, and two more with an empty range in room 1, all accepted.
A null compares to nothing, so `null = null` is not true and the pair of operators cannot both hold.
An empty range overlaps nothing, not even itself, so `&&` is false. If a null room or an empty range
is nonsense in your data, say so with a NOT NULL and a check, because this constraint will not: it
refuses conflicts, and a row that cannot conflict with anything is not its business.

## Exclusion with equals

Name `=` on every column and you have described a unique constraint the long way round:

```console runnable
$ psql -c "CREATE TABLE el_u (a int, EXCLUDE (a WITH =))"
CREATE TABLE
$ psql -q -c "INSERT INTO el_u VALUES (1)"
$ psql -c "INSERT INTO el_u VALUES (1)" 2>&1 | head -3
ERROR:  conflicting key value violates exclusion constraint "el_u_a_excl"
DETAIL:  Key (a)=(1) conflicts with existing key (a)=(1).
$ psql -tA -F '|' -c "select c.conname, c.contype, am.amname, pg_get_constraintdef(c.oid) from pg_constraint c join pg_class i on i.oid=c.conindid join pg_am am on am.oid=i.relam where c.conrelid='el_u'::regclass"
el_u_a_excl|x|btree|EXCLUDE USING btree (a WITH =)
$ psql -q -c "INSERT INTO el_u VALUES (null), (null)"
$ psql -tA -c "select count(*) from el_u"
3
```

No `USING` clause, so the index method is the default, `btree`, and no extension is needed: btree
already knows `=` for an integer. The refusal is the exclusion wording rather than the duplicate key
wording, the catalog still says `contype` is `x`, and nulls are as free as they are under a unique
constraint.

It is not a unique constraint, though, and two things notice. An upsert cannot infer it from a column
list, and a foreign key cannot point at it:

```console runnable
$ psql -c "INSERT INTO el_u VALUES (1) ON CONFLICT (a) DO NOTHING" 2>&1 | head -2
ERROR:  there is no unique or exclusion constraint matching the ON CONFLICT specification
$ psql -c "INSERT INTO el_u VALUES (1) ON CONFLICT ON CONSTRAINT el_u_a_excl DO NOTHING" 2>&1 | head -2
INSERT 0 0
$ psql -c "CREATE TABLE el_fk (a int REFERENCES el_u (a))" 2>&1 | head -3
ERROR:  there is no unique constraint matching given keys for referenced table "el_u"
```

Naming the constraint works where inferring it does not, and only for DO NOTHING. The foreign key is
refused outright: a reference needs a unique constraint or a primary key, and an exclusion constraint
is neither, whatever its operators are. So write `EXCLUDE (a WITH =)` to make a point about symmetry,
and write `UNIQUE (a)` in a schema.

## Only some of the rows

```console runnable
$ psql -q -c "CREATE TABLE el_part (id int PRIMARY KEY, room int, during tsrange, status text, EXCLUDE USING gist (room WITH =, during WITH &&) WHERE (status = 'booked'))"
$ psql -q -c "INSERT INTO el_part VALUES (1, 1, '[2026-03-01 09:00, 2026-03-01 10:00)', 'booked')"
$ psql -q -c "INSERT INTO el_part VALUES (2, 1, '[2026-03-01 09:30, 2026-03-01 10:30)', 'cancelled')"
$ psql -c "INSERT INTO el_part VALUES (3, 1, '[2026-03-01 09:30, 2026-03-01 10:30)', 'booked')" 2>&1 | head -2
ERROR:  conflicting key value violates exclusion constraint "el_part_room_during_excl"
DETAIL:  Key (room, during)=(1, ["2026-03-01 09:30:00","2026-03-01 10:30:00")) conflicts with existing key (room, during)=(1, ["2026-03-01 09:00:00","2026-03-01 10:00:00")).
$ psql -tA -F '|' -c "select conname, pg_get_constraintdef(oid) from pg_constraint where conrelid='el_part'::regclass and contype='x'"
el_part_room_during_excl|EXCLUDE USING gist (room WITH =, during WITH &&) WHERE ((status = 'booked'::text))
```

The WHERE clause makes the index partial, exactly as it does for a unique index, and the constraint
only considers the rows in it. A cancelled booking can sit on top of a live one, two cancelled
bookings can sit on top of each other, and a second live booking cannot. This is how a table keeps
its history: the rows that no longer hold the room stay, and stop competing for it. [[modelling]]
has the shapes this pattern grows into.

## Adding one to a table that already overlaps

```console runnable
$ psql -q -c "CREATE TABLE el_dirty (id int PRIMARY KEY, room int, during tsrange)"
$ psql -q -c "INSERT INTO el_dirty VALUES (1, 1, '[2026-03-01 09:00, 2026-03-01 10:00)'), (2, 1, '[2026-03-01 09:30, 2026-03-01 10:30)')"
$ psql -c "ALTER TABLE el_dirty ADD CONSTRAINT el_dirty_excl EXCLUDE USING gist (room WITH =, during WITH &&)" 2>&1 | head -3
ERROR:  could not create exclusion constraint "el_dirty_excl"
DETAIL:  Key (room, during)=(1, ["2026-03-01 09:00:00","2026-03-01 10:00:00")) conflicts with key (room, during)=(1, ["2026-03-01 09:30:00","2026-03-01 10:30:00")).
```

The wording is different from the one an insert gets. This is the index build failing, not a row
being refused, so it says it could not create the constraint and then names the pair of rows that
stopped it. It names one pair, the first it met, which means fixing a table this way is a loop: run
the ALTER, read the pair, fix it, run the ALTER again.

A foreign key or a check can be added without that loop, with NOT VALID, and this cannot:

```console runnable
$ psql -c "ALTER TABLE el_dirty ADD CONSTRAINT el_dirty_excl EXCLUDE USING gist (room WITH =, during WITH &&) NOT VALID" 2>&1 | head -3
ERROR:  EXCLUDE constraints cannot be marked NOT VALID
LINE 1: ...l EXCLUDE USING gist (room WITH =, during WITH &&) NOT VALID
                                                              ^
```

The clause is rejected in the parser. There is nowhere to put a constraint that is not checked yet,
because the constraint is an index, and an index either contains every row or it is not an index. So
the overlaps have to be found and resolved first, with a query, before the constraint can exist. A
self join on the same table with `&&` finds them, which is a [[joins]] shape with a condition that
happens to be an operator.

The build takes the locks an index build takes:

```console runnable
$ psql -q -c "CREATE TABLE el_lk (id int PRIMARY KEY, room int, during tsrange)"
$ printf "BEGIN;\nALTER TABLE el_lk ADD CONSTRAINT el_lk_excl EXCLUDE USING gist (room WITH =, during WITH &&);\nselect mode, granted from pg_locks where relation = 'el_lk'::regclass and locktype = 'relation' order by mode;\nROLLBACK;\n" | psql -q
        mode         | granted
---------------------+---------
 AccessExclusiveLock | t
 ShareLock           | t
(2 rows)
```

An AccessExclusiveLock, the strongest one, held for the whole build: nothing reads or writes that
table until the index is finished. There is no CONCURRENTLY for an exclusion constraint the way there
is for a unique one, so on a large busy table this is a maintenance window, and the only way to
shorten it is to make the table smaller first. [[locking]] has the modes and
[[changing-a-live-schema]] has the planning.

## Deferring it

An exclusion constraint can be deferred, exactly like a unique one, and for the same reason: two
bookings that trade places are both legal at the end:

```console runnable
$ psql -q -c "CREATE TABLE el_def (id int PRIMARY KEY, room int, during tsrange, EXCLUDE USING gist (room WITH =, during WITH &&) DEFERRABLE INITIALLY DEFERRED)"
$ psql -q -c "INSERT INTO el_def VALUES (1, 1, '[2026-03-01 09:00, 2026-03-01 10:00)'), (2, 1, '[2026-03-01 10:00, 2026-03-01 11:00)')"
$ printf "BEGIN;\nUPDATE el_def SET during = '[2026-03-01 10:00, 2026-03-01 11:00)' WHERE id = 1;\nUPDATE el_def SET during = '[2026-03-01 09:00, 2026-03-01 10:00)' WHERE id = 2;\nCOMMIT;\n" | psql -q
$ psql -tA -F '|' -c "select id, during from el_def order by id"
1|["2026-03-01 10:00:00","2026-03-01 11:00:00")
2|["2026-03-01 09:00:00","2026-03-01 10:00:00")
```

The two bookings have swapped slots. The same two statements against `el_room`, whose constraint is
immediate, do not get past the first one:

```console runnable
$ printf "BEGIN;\nUPDATE el_room SET during = '[2026-03-01 10:00, 2026-03-01 11:00)' WHERE id = 1;\nCOMMIT;\n" | psql -q 2>&1 | head -3
ERROR:  conflicting key value violates exclusion constraint "el_room_room_during_excl"
DETAIL:  Key (room, during)=(1, ["2026-03-01 10:00:00","2026-03-01 11:00:00")) conflicts with existing key (room, during)=(1, ["2026-03-01 10:00:00","2026-03-01 11:00:00")).
```

## What an upsert can do with it

```console runnable
$ psql -c "INSERT INTO el_room VALUES (30, 1, '[2026-03-01 09:00, 2026-03-01 10:00)') ON CONFLICT (room, during) DO NOTHING" 2>&1 | head -3
ERROR:  there is no unique or exclusion constraint matching the ON CONFLICT specification
$ psql -c "INSERT INTO el_room VALUES (30, 1, '[2026-03-01 09:00, 2026-03-01 10:00)') ON CONFLICT ON CONSTRAINT el_room_room_during_excl DO NOTHING" 2>&1 | head -3
INSERT 0 0
$ psql -c "INSERT INTO el_room VALUES (30, 1, '[2026-03-01 09:00, 2026-03-01 10:00)') ON CONFLICT ON CONSTRAINT el_room_room_during_excl DO UPDATE SET room = 2" 2>&1 | head -3
ERROR:  ON CONFLICT DO UPDATE not supported with exclusion constraints
```

Three answers. A column list is inferred against unique indexes only, so the constraint is invisible
to it. Naming the constraint works, and `INSERT 0 0` means the row was dropped on the floor rather
than written, which is what a booking form wants when the slot has gone. DO UPDATE is refused
outright: it would have to pick one of the possibly several rows the new row overlaps, and there is
no sensible answer, so the server declines to choose. [[writing-data]] has the rest of what
ON CONFLICT can do when the constraint is a unique one.

## The trigger you would write instead

Without the constraint, the rule has to be code. A row level BEFORE trigger is the usual shape:

```console runnable
$ psql -q -c "CREATE TABLE el_t (id int PRIMARY KEY, room int, during tsrange)"
$ psql -c "CREATE FUNCTION el_no_overlap() RETURNS trigger LANGUAGE plpgsql AS \$\$ BEGIN IF EXISTS (SELECT 1 FROM el_t WHERE room = NEW.room AND during && NEW.during AND id IS DISTINCT FROM NEW.id) THEN RAISE EXCEPTION 'that room is already booked for part of that time'; END IF; RETURN NEW; END \$\$"
CREATE FUNCTION
$ psql -c "CREATE TRIGGER el_t_no_overlap BEFORE INSERT OR UPDATE ON el_t FOR EACH ROW EXECUTE FUNCTION el_no_overlap()"
CREATE TRIGGER
$ psql -q -c "INSERT INTO el_t VALUES (1, 1, '[2026-03-01 09:00, 2026-03-01 10:00)')"
$ psql -c "INSERT INTO el_t VALUES (2, 1, '[2026-03-01 09:30, 2026-03-01 10:30)')" 2>&1 | head -4
ERROR:  that room is already booked for part of that time
CONTEXT:  PL/pgSQL function el_no_overlap() line 1 at RAISE
$ psql -tA -F '|' -c "select count(*) from el_t"
1
```

It works, for one session at a time, and it cost two database objects and a dollar quoted body with
an `IS DISTINCT FROM` in it so that an update of a row does not find the row itself. The message is
yours, which is the one thing it has over the constraint: the error says what a person did wrong
rather than naming an index. The CONTEXT line is the price of that, and so is everything below.
[[triggers]] is where this shape is built properly.

## The two things the trigger does not get

```console runnable
$ psql -c "explain (costs off) select 1 from el_t where room = 1 and during && '[2026-03-01 09:30, 2026-03-01 10:30)'" 2>&1 | head -5
                                           QUERY PLAN
-------------------------------------------------------------------------------------------------
 Seq Scan on el_t
   Filter: ((during && '["2026-03-01 09:30:00","2026-03-01 10:30:00")'::tsrange) AND (room = 1))
(2 rows)
$ psql -c "explain (costs off) select 1 from el_room where room = 1 and during && '[2026-03-01 09:30, 2026-03-01 10:30)'" 2>&1 | head -5
                                             QUERY PLAN
-----------------------------------------------------------------------------------------------------
 Index Only Scan using el_room_room_during_excl on el_room
   Index Cond: ((room = 1) AND (during && '["2026-03-01 09:30:00","2026-03-01 10:30:00")'::tsrange))
(2 rows)
```

The trigger's own question is a sequential scan, on every insert and every update, because the table
has no index that understands overlap. The constrained table answers the same question from the index
the constraint already built, without touching the table at all. To get that for the trigger you have
to build the index yourself, which needs the same extension and ends up as the same structure:

```console runnable
$ psql -c "CREATE INDEX el_t_room_during_idx ON el_t USING gist (room, during)"
CREATE INDEX
$ psql -c "set enable_seqscan = off; explain (costs off) select 1 from el_t where room = 1 and during && '[2026-03-01 09:30, 2026-03-01 10:30)'" 2>&1 | head -5
SET
                                             QUERY PLAN
-----------------------------------------------------------------------------------------------------
 Index Only Scan using el_t_room_during_idx on el_t
   Index Cond: ((room = 1) AND (during && '["2026-03-01 09:30:00","2026-03-01 10:30:00")'::tsrange))
$ psql -c "\d el_t"
                Table "public.el_t"
 Column |  Type   | Collation | Nullable | Default
--------+---------+-----------+----------+---------
 id     | integer |           | not null |
 room   | integer |           |          |
 during | tsrange |           |          |
Indexes:
    "el_t_pkey" PRIMARY KEY, btree (id)
    "el_t_room_during_idx" gist (room, during)
Triggers:
    el_t_no_overlap BEFORE INSERT OR UPDATE ON el_t FOR EACH ROW EXECUTE FUNCTION el_no_overlap()
```

Three objects now, a function, a trigger and an index, against one clause. The planner still prefers
a scan of a table this small, which the setting overrides to prove the index can answer the question,
and on a real table it would use it. The deeper point is in the other direction: the constraint's
index is the enforcement, so it cannot drift out of step with the rule, while here the index is a
performance decision that somebody has to remember to make.

## The race

That is the cost. This is the correctness problem:

```console runnable
$ (printf "BEGIN;\nINSERT INTO el_t VALUES (20, 9, '[2026-03-01 09:00, 2026-03-01 10:00)');\nSELECT pg_sleep(4);\nCOMMIT;\n" | psql -q > /dev/null 2>&1 &)
$ sleep 1
$ psql -c "INSERT INTO el_t VALUES (21, 9, '[2026-03-01 09:30, 2026-03-01 10:30)')"
INSERT 0 1
$ sleep 4
$ psql -tA -F '|' -c "select id, room, during from el_t where room = 9 order by id"
20|9|["2026-03-01 09:00:00","2026-03-01 10:00:00")
21|9|["2026-03-01 09:30:00","2026-03-01 10:30:00")
```

The first command opened a second session in the background, inserted a booking for room 9 from nine
to ten, and held the transaction open for four seconds without committing. One second later the
foreground session inserted the overlapping booking and the trigger allowed it, because the trigger
ran a SELECT, and a SELECT does not see another transaction's uncommitted rows, for the reasons
[[mvcc-and-vacuum]] lays out. Both commit, and the room is double booked.

The constraint does not have that hole:

```console runnable
$ (printf "BEGIN;\nINSERT INTO el_room VALUES (20, 9, '[2026-03-01 09:00, 2026-03-01 10:00)');\nSELECT pg_sleep(4);\nCOMMIT;\n" | psql -q > /dev/null 2>&1 &)
$ sleep 1
$ psql -c "INSERT INTO el_room VALUES (21, 9, '[2026-03-01 09:30, 2026-03-01 10:30)')" 2>&1 | head -3
ERROR:  conflicting key value violates exclusion constraint "el_room_room_during_excl"
DETAIL:  Key (room, during)=(9, ["2026-03-01 09:30:00","2026-03-01 10:30:00")) conflicts with existing key (room, during)=(9, ["2026-03-01 09:00:00","2026-03-01 10:00:00")).
$ psql -tA -F '|' -c "select id, room, during from el_room where room = 9 order by id"
20|9|["2026-03-01 09:00:00","2026-03-01 10:00:00")
```

The second insert did not return in a second. It found the conflicting entry in the index, saw that
it belonged to a transaction still running, and waited on that transaction: if it had rolled back,
the row would have gone in. It committed, so the insert was refused. Index entries are visible to
other sessions the moment they are written, which is precisely what a SELECT in a trigger cannot
reproduce.

## The lock that closes the race

The trigger can be made correct, by taking a lock that stops two of them running at once:

```console runnable
$ psql -q -c "CREATE OR REPLACE FUNCTION el_no_overlap() RETURNS trigger LANGUAGE plpgsql AS \$\$ BEGIN LOCK TABLE el_t IN SHARE ROW EXCLUSIVE MODE; IF EXISTS (SELECT 1 FROM el_t WHERE room = NEW.room AND during && NEW.during AND id IS DISTINCT FROM NEW.id) THEN RAISE EXCEPTION 'that room is already booked for part of that time'; END IF; RETURN NEW; END \$\$"
$ (printf "BEGIN;\nINSERT INTO el_t VALUES (40, 8, '[2026-03-01 09:00, 2026-03-01 10:00)');\nSELECT pg_sleep(4);\nCOMMIT;\n" | psql -q > /dev/null 2>&1 &)
$ sleep 1
$ psql -c "INSERT INTO el_t VALUES (41, 8, '[2026-03-01 09:30, 2026-03-01 10:30)')" 2>&1 | head -3
ERROR:  that room is already booked for part of that time
CONTEXT:  PL/pgSQL function el_no_overlap() line 1 at RAISE
$ psql -tA -F '|' -c "select id, room from el_t where room = 8 order by id"
40|8
```

Now the second insert blocks on the lock until the first transaction commits, then runs its SELECT
against committed data, finds the booking and refuses. Correct, and every insert into the table now
waits for every other insert into the table, including inserts for different rooms that could not
possibly conflict. SHARE ROW EXCLUSIVE is the weakest mode that excludes itself, which is what the
check needs; a weaker one would let two checks run together and we would be back where we started.

That is the comparison. The constraint is one clause, enforces itself, keeps its index honest and
only ever makes two writers wait when they really do conflict. The trigger is three objects, a
message you chose, and a table lock on every write.

## Dropping it

```console runnable
$ psql -c "ALTER TABLE el_room DROP CONSTRAINT el_room_room_during_excl"
ALTER TABLE
$ psql -tA -F '|' -c "select count(*) from pg_class where relname = 'el_room_room_during_excl'"
0
$ psql -q -c "INSERT INTO el_room VALUES (31, 1, '[2026-03-01 09:30, 2026-03-01 10:30)')"
$ psql -tA -F '|' -c "select id, room from el_room where room = 1 order by id"
1|1
4|1
8|1
9|1
31|1
```

Dropping the constraint drops the index with it, the overlap nobody wanted goes straight in beside
the two empty ranges that were always allowed, and nothing in the table remembers that the rule was
ever there. That is the same bargain every
constraint in this module offers, and the reason to put the rule in the schema rather than in the
code that writes to it.

## SQLite and MySQL

Neither engine has exclusion constraints, and neither has a range type to put in one:

```console runnable
$ rm -f ~/lab/el.db
$ sqlite3 ~/lab/el.db "create table t (id integer primary key, room int, during tsrange, exclude using gist (room with =, during with &&));"
Error: in prepare, near "using": syntax error
  er primary key, room int, during tsrange, exclude using gist (room with =, dur
                                      error here ---^
$ mysql learner -e "create table el_mx (id int primary key, room int, s int, e int, exclude using gist (room with =, s with &&));"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'using gist (room with =, s with &&))' at line 1
```

SQLite accepts `tsrange` as a column type, because it accepts any word as a column type, and then
stops at the clause. MySQL stops at the same place with a 1064. The answer in both is the trigger,
with the overlap written out by hand as two comparisons: two slots overlap when each one starts
before the other ends.

```console runnable
$ sqlite3 ~/lab/el.db "create table t (id integer primary key, room int, s int, e int); create trigger t_no_overlap before insert on t begin select raise(abort, 'that room is already booked') where exists (select 1 from t where room = new.room and new.s < e and s < new.e); end; insert into t values (1, 1, 900, 1000); select id, room, s, e from t;"
1|1|900|1000
$ sqlite3 ~/lab/el.db "insert into t values (2, 1, 930, 1030);"
Error: stepping, that room is already booked (19)
$ sqlite3 ~/lab/el.db "insert into t values (3, 1, 1000, 1100); select count(*) from t;"
2
$ sqlite3 ~/lab/el.db "select name from sqlite_master where type = 'trigger';"
t_no_overlap
```

SQLite's trigger body is a SELECT that calls `raise(abort, ...)` with a WHERE clause, which is its
way of writing an IF: the function is only reached if the condition holds. The message comes back
with its own code 19, the constraint code, and the touching booking at ten is accepted, so the
arithmetic is right. One writer at a time is the default in SQLite anyway, which is the one place
where a trigger does not have the race.

MySQL needs a compound statement, which means changing the delimiter so the client does not split
the body at its semicolons:

```console runnable
$ mysql learner -e "create table el_mx (id int primary key, room int, s int, e int); insert into el_mx values (1, 1, 900, 1000); select * from el_mx;"
id	room	s	e
1	1	900	1000
$ printf '%s\n' "delimiter //" "create trigger el_mx_bi before insert on el_mx for each row begin if exists (select 1 from el_mx where room = new.room and new.s < e and s < new.e) then signal sqlstate '45000' set message_text = 'that room is already booked'; end if; end//" | mysql learner 2>&1 | head -3
$ mysql learner -e "insert into el_mx values (2, 1, 930, 1030);" 2>&1 | head -3
ERROR 1644 (45000) at line 1: that room is already booked
$ mysql learner -e "insert into el_mx values (3, 1, 1000, 1100); select count(*) from el_mx;"
count(*)
2
$ mysql learner -N -B -e "select trigger_name, event_manipulation, action_timing from information_schema.triggers where trigger_schema = 'learner';"
el_mx_bi	INSERT	BEFORE
```

`SIGNAL SQLSTATE '45000'` is how a MySQL trigger raises an error, and 45000 is the unhandled user
defined exception; the client reports it as 1644 with the message. It works, it is a BEFORE INSERT
trigger per the catalog, and it has every weakness the PostgreSQL trigger had: a scan per row, no
index unless you build one, and two concurrent inserts that both pass the check unless the trigger
locks the table.

## Putting it away

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS el_room, el_r, el_u, el_part, el_dirty, el_lk, el_def, el_t CASCADE"
$ psql -q -c "DROP FUNCTION IF EXISTS el_no_overlap()"
$ psql -tA -c "select count(*) from pg_tables where schemaname = 'public' and tablename like 'el%'"
0
$ mysql learner -e "drop table if exists el_mx;"
$ rm -f ~/lab/el.db
```

The extension can stay. It is a set of operator classes, it costs nothing to leave installed, and the
next table that needs a GiST index over a scalar column will want it.

```quiz
id: el-touching
question: "Two bookings run nine to ten and ten to eleven. When do they overlap under &&?"
options:
  - text: "Only if the upper bound is inclusive, written with a square bracket"
    correct: true
  - text: "Always, because they share the ten o'clock boundary"
    correct: false
  - text: "Never, because a range never contains its upper bound"
    correct: false
  - text: "Only if they are in the same room"
    correct: false
explain: "A range written with a round upper bracket stops before its upper bound, so back to back is not overlapping and the second booking goes in. Written with square brackets on both ends it contains ten o'clock, both ranges contain it, and && is true. The default for a range literal cast from text is the half open form, which is what a schedule wants."
```

```quiz
id: el-btree-gist
question: "EXCLUDE USING gist (room WITH =, during WITH &&) is refused with a complaint about operator classes. Which column caused it and why?"
options:
  - text: "The integer room, because GiST has no default operator class for integers until btree_gist is installed"
    correct: true
  - text: "The range during, because ranges need a GiST operator class that is not built in"
    correct: false
  - text: "Both, because an exclusion constraint cannot mix types"
    correct: false
  - text: "Neither, the clause needs an explicit index name"
    correct: false
explain: "GiST ships with operator classes for the range types, so an exclusion constraint on the range alone works in an empty database. The scalar types are the gap: btree_gist, a contrib extension installed per database, adds GiST support for integers, text, dates and the rest, which is what lets the room sit in the same index as the range."
```

```quiz
id: el-how
question: "How does the server detect the conflict?"
options:
  - text: "It writes the row's index entry, searches the index with the operators, and takes the entry back out if anything matches"
    correct: true
  - text: "It runs a query against the table before the row is written"
    correct: false
  - text: "It compares the new row against the other rows of the same statement"
    correct: false
  - text: "It locks the table and scans it"
    correct: false
explain: "The LOCATION line names check_exclusion_or_unique_constraint, the same function that enforces unique indexes. The index entry goes in first, which is exactly why another session's uncommitted row is visible to the check: index entries are physical, and the checker waits on the transaction that wrote one rather than ignoring it."
```

```quiz
id: el-lets-through
question: "Which rows does EXCLUDE USING gist (room WITH =, during WITH &&) accept without limit?"
options:
  - text: "Rows with a null room, and rows whose range is empty"
    correct: true
  - text: "Rows with a null room only"
    correct: false
  - text: "Rows inserted in the same statement as each other"
    correct: false
  - text: "Rows whose ranges are identical, since equality is not overlap"
    correct: false
explain: "The constraint refuses a row when every named operator is true against some existing row. A null room makes = not true, and an empty range overlaps nothing, not even another empty range, so && is not true. Identical ranges certainly overlap and are refused. If a null room or an empty range is wrong in your data, that is a job for NOT NULL and a check."
```

```quiz
id: el-partial
question: "What does WHERE (status = 'booked') on an exclusion constraint do?"
options:
  - text: "It makes the index partial, so only the booked rows compete for the slot"
    correct: true
  - text: "It checks the status column on every write"
    correct: false
  - text: "It makes the constraint apply only to inserts, not updates"
    correct: false
  - text: "Nothing, since an exclusion constraint cannot be partial"
    correct: false
explain: "The clause is the index's WHERE clause, exactly as it is for a partial unique index. Rows outside it are not in the index, so they neither conflict nor are conflicted with. That is how a table keeps cancelled bookings beside live ones: the history stays and stops competing for the room."
```

```quiz
id: el-add-locks
question: "A busy table needs an exclusion constraint added. What are the options?"
options:
  - text: "One: add it, holding an AccessExclusiveLock for the whole index build, since there is no NOT VALID and no CONCURRENTLY"
    correct: true
  - text: "Add it NOT VALID, then VALIDATE CONSTRAINT under a weaker lock"
    correct: false
  - text: "Build the index CONCURRENTLY and then adopt it with ALTER TABLE"
    correct: false
  - text: "Add it DEFERRABLE, which skips the scan of existing rows"
    correct: false
explain: "NOT VALID is rejected in the parser with EXCLUDE constraints cannot be marked NOT VALID, because the constraint is an index and an index either contains every row or is not an index. The add takes the lock an index build takes, and the overlaps have to be found and resolved first: the ALTER reports one conflicting pair at a time, so fixing a dirty table through it is a loop."
```

```quiz
id: el-upsert
question: "Which upsert works against an exclusion constraint?"
options:
  - text: "ON CONFLICT ON CONSTRAINT name DO NOTHING, and only that"
    correct: true
  - text: "ON CONFLICT with the column list, which infers the constraint"
    correct: false
  - text: "ON CONFLICT ON CONSTRAINT name DO UPDATE, which updates the row that overlaps"
    correct: false
  - text: "None, an exclusion constraint cannot appear in ON CONFLICT at all"
    correct: false
explain: "Inference from a column list looks at unique indexes only, so it reports that no constraint matches the specification. Naming the constraint works for DO NOTHING, and the insert reports zero rows written. DO UPDATE is refused, because the new row can overlap several existing rows and there is no sensible choice of which one to update."
```

```quiz
id: el-race
question: "A BEFORE trigger refuses overlapping bookings. Two sessions insert overlapping rows at the same time. What happens?"
options:
  - text: "Both pass, because neither trigger's SELECT can see the other session's uncommitted row"
    correct: true
  - text: "The second one blocks until the first commits and is then refused"
    correct: false
  - text: "One of them deadlocks and is cancelled"
    correct: false
  - text: "Both pass, and the server rechecks the trigger at commit"
    correct: false
explain: "A trigger's SELECT is an ordinary query against committed data, so it cannot see a row that is still in another transaction, and both inserts commit. The constraint's index entry is physical and visible immediately, so the second insert waits on the first transaction and is refused when it commits. A trigger can be made correct by locking the table in SHARE ROW EXCLUSIVE mode, which serialises every writer, conflicting or not."
```

```mistakes
- mistake: "Storing a start and an end column and policing them with a check"
  fix: "A check can only see one row, so it can enforce that the end is after the start and nothing else. Overlap is a rule about pairs of rows. Store a range, and let an exclusion constraint compare the pairs."
- mistake: "Trusting UNIQUE (room, starts_at) to stop double bookings"
  fix: "It stops two bookings that start at the same instant in the same room, which is a tiny corner of the problem. A booking that starts half way through another has a different start time and is perfectly unique."
- mistake: "Writing the range with square brackets on both ends"
  fix: "An inclusive upper bound means the booking contains its own end instant, so the next booking that starts there overlaps it and is refused. The half open form, square bracket then round, is what a schedule wants: it holds everything from nine up to but not including ten."
- mistake: "Shipping the migration without CREATE EXTENSION btree_gist"
  fix: "The constraint fails to create with a complaint about operator classes for gist, which reads like a problem with the range and is a problem with the scalar column beside it. The extension is installed per database, so it belongs at the top of the migration, not in a note somewhere."
- mistake: "Assuming a null or an empty range is refused like anything else"
  fix: "Neither can make its operator true, so both are accepted without limit, as many times as they are sent. Add a NOT NULL for the key column and a check for isempty if those rows are nonsense in your table."
- mistake: "Planning the rollout around NOT VALID or CONCURRENTLY"
  fix: "Neither exists for an exclusion constraint. The clause is rejected at parse time, the add takes an AccessExclusiveLock for the whole index build, and the existing overlaps have to be found with a self join and fixed before the statement can succeed at all."
- mistake: "Writing a trigger because the clause looks exotic"
  fix: "The trigger is a function, a trigger and an index you have to remember to build, its check is a sequential scan until you do, and two concurrent inserts walk straight past it because a SELECT cannot see an uncommitted row. The clause is one line and has none of those problems."
- mistake: "Keeping the trigger and adding a row lock to make it safe"
  fix: "Row locks do not help: the row that would conflict does not exist yet, so there is nothing to lock. The check has to exclude other copies of itself, which means a table lock in SHARE ROW EXCLUSIVE mode, and that makes every writer wait for every other writer even when their rooms cannot conflict."
- mistake: "Deleting cancelled bookings so that they stop blocking the slot"
  fix: "Put the constraint's index behind a WHERE clause instead. The cancelled rows stay in the table, out of the index, and the history survives without competing for the room."
- mistake: "Dropping the index to remove the rule"
  fix: "The index belongs to the constraint and the drop is refused with a hint naming the constraint. Drop the constraint, which takes the index with it, and remember that nothing in the table remembers the rule afterwards: the first overlap goes straight in."
```

## Practice

```task
id: xe-book
title: "One room at a time"
goal: |
  Work in `/home/learner/lab/constraints/exclusion-constraints/book`. Nothing exists yet.

  Install `btree_gist` if it is not there, then create `xe_book` with `id int` as its primary key, a
  `room int` and a `during tsrange`, and an exclusion constraint that forbids two rows with the same
  room and overlapping ranges. Book room 1 from nine to ten on 1 March 2026, try to book it again
  from half past nine to half past ten, then book room 2 for that same half past nine slot and room 1
  again from ten to eleven. Write four files:

  1. `err.txt`: the first two lines of the error from the booking that was refused.
  2. `rows.txt`: the accepted rows, as `id|room`, ordered by id.
  3. `def.txt`: the constraint's definition from `pg_get_constraintdef`.
  4. `am.txt`: the index behind the constraint and its access method, as `name|method`.
folder: /home/learner/lab/constraints/exclusion-constraints/book
setup: |
  mkdir -p /home/learner/lab/constraints/exclusion-constraints/book
  rm -f /home/learner/lab/constraints/exclusion-constraints/book/*.txt
  psql -q -c "DROP TABLE IF EXISTS xe_book CASCADE" 2>/dev/null
hints:
  - "CREATE EXTENSION IF NOT EXISTS btree_gist is safe to run whether or not it is installed."
  - "The constraint is EXCLUDE USING gist (room WITH =, during WITH &&)."
  - "conindid in pg_constraint is the index oid; join it to pg_class and pg_am for the method."
checks:
  - name: "The overlap was refused"
    run: cd /home/learner/lab/constraints/exclusion-constraints/book && test -s err.txt && cat err.txt
    expect: |
      ERROR:  conflicting key value violates exclusion constraint "xe_book_room_during_excl"
      DETAIL:  Key (room, during)=(1, ["2026-03-01 09:30:00","2026-03-01 10:30:00")) conflicts with existing key (room, during)=(1, ["2026-03-01 09:00:00","2026-03-01 10:00:00")).
  - name: "The other room and the touching slot went in"
    run: cd /home/learner/lab/constraints/exclusion-constraints/book && test -s rows.txt && cat rows.txt
    expect: |
      1|1
      3|2
      4|1
  - name: "The constraint says what it compares"
    run: cd /home/learner/lab/constraints/exclusion-constraints/book && test -s def.txt && cat def.txt
    expect: "EXCLUDE USING gist (room WITH =, during WITH &&)"
  - name: "It is a GiST index"
    run: cd /home/learner/lab/constraints/exclusion-constraints/book && test -s am.txt && cat am.txt
    expect: "xe_book_room_during_excl|gist"
solution: |
  cd /home/learner/lab/constraints/exclusion-constraints/book
  psql -q -c "CREATE EXTENSION IF NOT EXISTS btree_gist"
  psql -q -c "CREATE TABLE xe_book (id int PRIMARY KEY, room int, during tsrange, EXCLUDE USING gist (room WITH =, during WITH &&))"
  psql -q -c "INSERT INTO xe_book VALUES (1, 1, '[2026-03-01 09:00, 2026-03-01 10:00)')"
  psql -c "INSERT INTO xe_book VALUES (2, 1, '[2026-03-01 09:30, 2026-03-01 10:30)')" 2>&1 | head -2 > err.txt
  psql -q -c "INSERT INTO xe_book VALUES (3, 2, '[2026-03-01 09:30, 2026-03-01 10:30)'), (4, 1, '[2026-03-01 10:00, 2026-03-01 11:00)')"
  psql -tA -F '|' -c "select id, room from xe_book order by id" > rows.txt
  psql -tA -c "select pg_get_constraintdef(oid) from pg_constraint where conrelid='xe_book'::regclass and contype='x'" > def.txt
  psql -tA -F '|' -c "select i.relname, am.amname from pg_class i join pg_am am on am.oid=i.relam where i.oid = (select conindid from pg_constraint where conrelid='xe_book'::regclass and contype='x')" > am.txt
```

```task
id: xe-part
title: "Only the live bookings"
goal: |
  Work in `/home/learner/lab/constraints/exclusion-constraints/part`. Nothing exists yet.

  Create `xe_part` with `id int` as its primary key, a `room int`, a `during tsrange` and a
  `status text`, and an exclusion constraint on the room and the range that applies only to the rows
  whose status is `booked`. Insert a booked row for room 1 from nine to ten on 1 March 2026 and a
  cancelled row for room 1 from half past nine to half past ten, then try a booked row for that same
  half past nine slot. Write four files:

  1. `kept.txt`: the number of rows in the table after the two inserts that worked.
  2. `err.txt`: the first two lines of the error from the third insert.
  3. `def.txt`: the constraint's definition from `pg_get_constraintdef`.
  4. `nv.txt`: the first line of the error from trying to add a second exclusion constraint, named
     `xe_part_nv`, on the same two columns with NOT VALID.
folder: /home/learner/lab/constraints/exclusion-constraints/part
setup: |
  mkdir -p /home/learner/lab/constraints/exclusion-constraints/part
  rm -f /home/learner/lab/constraints/exclusion-constraints/part/*.txt
  psql -q -c "DROP TABLE IF EXISTS xe_part CASCADE" 2>/dev/null
  psql -q -c "CREATE EXTENSION IF NOT EXISTS btree_gist" 2>/dev/null
hints:
  - "The clause ends with WHERE (status = 'booked'), in brackets, after the operator list."
  - "Both accepted rows can go in one INSERT with two value lists."
  - "pg_get_constraintdef prints the WHERE clause back with its own brackets and a cast."
checks:
  - name: "The cancelled row was kept"
    run: cd /home/learner/lab/constraints/exclusion-constraints/part && test -s kept.txt && cat kept.txt
    expect: "2"
  - name: "The second live booking was refused"
    run: cd /home/learner/lab/constraints/exclusion-constraints/part && test -s err.txt && cat err.txt
    expect: |
      ERROR:  conflicting key value violates exclusion constraint "xe_part_room_during_excl"
      DETAIL:  Key (room, during)=(1, ["2026-03-01 09:30:00","2026-03-01 10:30:00")) conflicts with existing key (room, during)=(1, ["2026-03-01 09:00:00","2026-03-01 10:00:00")).
  - name: "The definition carries the WHERE clause"
    run: cd /home/learner/lab/constraints/exclusion-constraints/part && test -s def.txt && cat def.txt
    expect: "EXCLUDE USING gist (room WITH =, during WITH &&) WHERE ((status = 'booked'::text))"
  - name: "There is no NOT VALID for this one"
    run: cd /home/learner/lab/constraints/exclusion-constraints/part && test -s nv.txt && cat nv.txt
    expect: "ERROR:  EXCLUDE constraints cannot be marked NOT VALID"
solution: |
  cd /home/learner/lab/constraints/exclusion-constraints/part
  psql -q -c "CREATE TABLE xe_part (id int PRIMARY KEY, room int, during tsrange, status text, EXCLUDE USING gist (room WITH =, during WITH &&) WHERE (status = 'booked'))"
  psql -q -c "INSERT INTO xe_part VALUES (1, 1, '[2026-03-01 09:00, 2026-03-01 10:00)', 'booked'), (2, 1, '[2026-03-01 09:30, 2026-03-01 10:30)', 'cancelled')"
  psql -tA -c "select count(*) from xe_part" > kept.txt
  psql -c "INSERT INTO xe_part VALUES (3, 1, '[2026-03-01 09:30, 2026-03-01 10:30)', 'booked')" 2>&1 | head -2 > err.txt
  psql -tA -c "select pg_get_constraintdef(oid) from pg_constraint where conrelid='xe_part'::regclass and contype='x'" > def.txt
  psql -c "ALTER TABLE xe_part ADD CONSTRAINT xe_part_nv EXCLUDE USING gist (room WITH =, during WITH &&) NOT VALID" 2>&1 | head -1 > nv.txt
```

```task
id: xe-trigger
title: "The race a trigger leaves open"
goal: |
  Work in `/home/learner/lab/constraints/exclusion-constraints/trigger`. Nothing exists yet.

  Create `xe_t` with `id int` as its primary key, a `room int` and a `during tsrange`, with no
  constraint, and a BEFORE INSERT OR UPDATE row trigger `xe_t_no_overlap` calling a function
  `xe_no_overlap` that raises the message `that room is already booked` when the new row overlaps an
  existing booking for the same room. Book room 1 from nine to ten on 1 March 2026, then show the
  trigger working, failing and fixed, in four files:

  1. `trig.txt`: the first two lines of the error when room 1 is booked again from half past nine to
     half past ten.
  2. `race.txt`: two lines, `id|room`, proving that two concurrent transactions both booked room 9,
     one from nine to ten in a background session that holds its transaction open, and one from half
     past nine to half past ten in the foreground.
  3. `lock.txt`: the first two lines of the error when the same thing is tried for room 8, after the
     function has been replaced with one that locks the table in SHARE ROW EXCLUSIVE mode first.
  4. `after.txt`: one line, the count of rows for room 9 and the count for room 8, separated by a
     bar.
folder: /home/learner/lab/constraints/exclusion-constraints/trigger
setup: |
  mkdir -p /home/learner/lab/constraints/exclusion-constraints/trigger
  rm -f /home/learner/lab/constraints/exclusion-constraints/trigger/*.txt
  psql -q -c "DROP TABLE IF EXISTS xe_t CASCADE" 2>/dev/null
  psql -q -c "DROP FUNCTION IF EXISTS xe_no_overlap() CASCADE" 2>/dev/null
hints:
  - "IS DISTINCT FROM on the id keeps an update from finding the row it is updating."
  - "A background session is a printf of BEGIN, the insert, SELECT pg_sleep(4) and COMMIT, piped into psql, inside brackets ending with an ampersand."
  - "Sleep for a second after starting it, so its insert has happened, and for four after, so it has finished."
checks:
  - name: "The trigger catches what it can see"
    run: cd /home/learner/lab/constraints/exclusion-constraints/trigger && test -s trig.txt && cat trig.txt
    expect: |
      ERROR:  that room is already booked
      CONTEXT:  PL/pgSQL function xe_no_overlap() line 1 at RAISE
  - name: "Two concurrent bookings both went in"
    run: cd /home/learner/lab/constraints/exclusion-constraints/trigger && test -s race.txt && cat race.txt
    expect: |
      20|9
      21|9
  - name: "The lock closes it"
    run: cd /home/learner/lab/constraints/exclusion-constraints/trigger && test -s lock.txt && cat lock.txt
    expect: |
      ERROR:  that room is already booked
      CONTEXT:  PL/pgSQL function xe_no_overlap() line 1 at RAISE
  - name: "One room was double booked and the other was not"
    run: cd /home/learner/lab/constraints/exclusion-constraints/trigger && test -s after.txt && cat after.txt
    expect: "2|1"
solution: |
  cd /home/learner/lab/constraints/exclusion-constraints/trigger
  psql -q -c "CREATE TABLE xe_t (id int PRIMARY KEY, room int, during tsrange)"
  psql -q -c "CREATE FUNCTION xe_no_overlap() RETURNS trigger LANGUAGE plpgsql AS \$\$ BEGIN IF EXISTS (SELECT 1 FROM xe_t WHERE room = NEW.room AND during && NEW.during AND id IS DISTINCT FROM NEW.id) THEN RAISE EXCEPTION 'that room is already booked'; END IF; RETURN NEW; END \$\$"
  psql -q -c "CREATE TRIGGER xe_t_no_overlap BEFORE INSERT OR UPDATE ON xe_t FOR EACH ROW EXECUTE FUNCTION xe_no_overlap()"
  psql -q -c "INSERT INTO xe_t VALUES (1, 1, '[2026-03-01 09:00, 2026-03-01 10:00)')"
  psql -c "INSERT INTO xe_t VALUES (2, 1, '[2026-03-01 09:30, 2026-03-01 10:30)')" 2>&1 | head -2 > trig.txt
  (printf "BEGIN;\nINSERT INTO xe_t VALUES (20, 9, '[2026-03-01 09:00, 2026-03-01 10:00)');\nSELECT pg_sleep(4);\nCOMMIT;\n" | psql -q > /dev/null 2>&1 &)
  sleep 1
  psql -q -c "INSERT INTO xe_t VALUES (21, 9, '[2026-03-01 09:30, 2026-03-01 10:30)')"
  sleep 4
  psql -tA -F '|' -c "select id, room from xe_t where room = 9 order by id" > race.txt
  psql -q -c "CREATE OR REPLACE FUNCTION xe_no_overlap() RETURNS trigger LANGUAGE plpgsql AS \$\$ BEGIN LOCK TABLE xe_t IN SHARE ROW EXCLUSIVE MODE; IF EXISTS (SELECT 1 FROM xe_t WHERE room = NEW.room AND during && NEW.during AND id IS DISTINCT FROM NEW.id) THEN RAISE EXCEPTION 'that room is already booked'; END IF; RETURN NEW; END \$\$"
  (printf "BEGIN;\nINSERT INTO xe_t VALUES (30, 8, '[2026-03-01 09:00, 2026-03-01 10:00)');\nSELECT pg_sleep(4);\nCOMMIT;\n" | psql -q > /dev/null 2>&1 &)
  sleep 1
  psql -c "INSERT INTO xe_t VALUES (31, 8, '[2026-03-01 09:30, 2026-03-01 10:30)')" 2>&1 | head -2 > lock.txt
  psql -tA -F '|' -c "select count(*) filter (where room = 9), count(*) filter (where room = 8) from xe_t" > after.txt
```
