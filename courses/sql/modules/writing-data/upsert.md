---
id: upsert
title: "Upsert with ON CONFLICT"
summary: "Writing a row whether or not it is already there, in one statement that cannot lose a race, and the four things the clause needs you to decide: which constraint arbitrates, what to do, from which row, and under what condition."
minutes: 38
objectives:
  - Turn a failing insert into a no-op with ON CONFLICT DO NOTHING, and read the count
  - Turn it into an update with DO UPDATE, and read the proposed row through EXCLUDED
  - Name the conflict target by column list or constraint name, and say why DO UPDATE insists
  - Combine the stored row and the proposed row in the SET clause, and bound it with a WHERE
  - Find out whether a given row was inserted or updated
  - Explain the error a statement gets when it proposes the same key twice
  - Arbitrate on a partial index and on an expression index
  - Say what a conflicting attempt costs in sequence values and in trigger work
  - Compare ON CONFLICT with MySQL ON DUPLICATE KEY UPDATE and SQLite upsert
sources:
  - title: "PostgreSQL INSERT"
    url: https://www.postgresql.org/docs/18/sql-insert.html
  - title: "PostgreSQL unique indexes"
    url: https://www.postgresql.org/docs/18/indexes-unique.html
resources:
  - title: "SQLite UPSERT"
    url: https://www.sqlite.org/lang_upsert.html
    kind: reference
  - title: "MySQL INSERT ... ON DUPLICATE KEY UPDATE"
    url: https://dev.mysql.com/doc/refman/8.4/en/insert-on-duplicate.html
    kind: reference
---

Every application has this statement in it somewhere. A row arrives, and it is either new or it is an
update to one that is already there, and the code does not know which. The obvious shape is to look
first and then write, and that shape is wrong, for the reasons [[isolation-levels]] gives:
between the look and the write another session can insert the row you decided was missing, and your
insert fails. Catching the error and retrying works, and costs a round trip and an
aborted transaction, in the sense [[transactions]] gives the word, every time two writers meet.

An upsert is the single statement that does the whole thing: insert, and if that particular insert
would violate a particular unique constraint, do something else instead. PostgreSQL spells it as a
clause on INSERT, `ON CONFLICT`, and it is atomic. There is no window for anyone to race into,
because the conflict is detected by the index itself, the same index that would have raised the
error.

The clause asks you for four decisions, and this lesson is those four in order. Which constraint is
allowed to arbitrate. What to do when it fires, nothing or an update. Which values the update writes,
given that two rows are now in play: the one in the table and the one you proposed. And under what
condition the update happens at all.

## The row that is already there

A price list with a primary key on the sku, holding two products.

```console runnable
$ psql -q -c "CREATE TABLE up_price (sku text PRIMARY KEY, price numeric(8,2), hits int DEFAULT 0)"
$ psql -q -c "INSERT INTO up_price VALUES ('a', 10.00, 0), ('b', 20.00, 0)"
$ psql -c "INSERT INTO up_price (sku, price) VALUES ('a', 11.00)" 2>&1 | head -2
ERROR:  duplicate key value violates unique constraint "up_price_pkey"
DETAIL:  Key (sku)=(a) already exists.
```

The familiar refusal from [[constraints]]: the key is taken, the statement is over, and if it had
been one row of a thousand the other nine hundred and ninety nine would have gone with it. Add two
words and the same statement becomes a statement that does nothing instead.

```console runnable
$ psql -c "INSERT INTO up_price (sku, price) VALUES ('a', 11.00) ON CONFLICT DO NOTHING"
INSERT 0 0
$ psql -c "INSERT INTO up_price (sku, price) VALUES ('c', 30.00) ON CONFLICT DO NOTHING"
INSERT 0 1
$ psql -tA -F '|' -c "select sku, price from up_price order by sku"
a|10.00
b|20.00
c|30.00
```

Two statements, both successful, and the counts are different. The first inserted nothing because the
key was taken, and the price of `a` is still the old 10.00: DO NOTHING means nothing, not an update.
The second inserted a row because there was no conflict. That is the whole of DO NOTHING, and it is
the right clause for a table where a row you already have is a row you do not need to write again,
such as a log of events you might be sent twice.

Note that the first form has no conflict target at all. DO NOTHING is allowed to mean any unique or
exclusion constraint on the table, which is convenient and, further down, dangerous.

## The count that cannot tell you anything

The count is the number of rows inserted, so `INSERT 0 0` from a DO NOTHING means the row was already
there and `INSERT 0 1` means it was not. That sounds like information, and in a concurrent system it
is not quite: a zero also happens when another session inserted the row a microsecond before you.
Either way the row is now there, with values that may not be yours, and the statement did not tell
you whose they are. If the code needs to know, it has to ask, and RETURNING is the way to ask, as
below.

## DO UPDATE and the row that was proposed

The other thing to do on a conflict is to update the row that is in the way.

```console runnable
$ psql -c "INSERT INTO up_price (sku, price) VALUES ('a', 11.00) ON CONFLICT (sku) DO UPDATE SET price = EXCLUDED.price"
INSERT 0 1
$ psql -tA -F '|' -c "select sku, price from up_price order by sku"
a|11.00
b|20.00
c|30.00
```

The price moved to 11.00 and the tag says `INSERT 0 1`. That one is worth staring at: the statement
updated a row, and the tag still says INSERT, because the statement is an INSERT. The count counts
rows inserted or updated, with no way to tell which, which is the subject of a section further down.

`EXCLUDED` is the name of the row that could not be inserted. The word is not a verb here: it is the
row excluded by the conflict, with all the values you proposed, including the ones the server would
have filled in. It is a table alias, so `EXCLUDED.price` reads a column of it, and that is how the
new value reaches the update. The row already in the table is reached by the table's own name, or its
alias if you gave it one.

## Naming the conflict

DO UPDATE will not accept an unqualified ON CONFLICT.

```console runnable
$ psql -c "INSERT INTO up_price (sku, price) VALUES ('a', 12.00) ON CONFLICT DO UPDATE SET price = EXCLUDED.price" 2>&1 | head -3
ERROR:  ON CONFLICT DO UPDATE requires inference specification or constraint name
LINE 1: ...RT INTO up_price (sku, price) VALUES ('a', 12.00) ON CONFLIC...
                                                             ^
```

An inference specification or a constraint name, and the caret is under the clause. The reason is the
whole point of the clause: an update has to know which row it is updating, and only the arbitrating
constraint says which row that is. A table with a unique sku and a unique barcode has two ways to
conflict, and the row in the way is a different row in each case.

The inference specification is the column list, `(sku)`, which the server matches against the unique
indexes on the table. The other spelling names the constraint outright.

```console runnable
$ psql -c "INSERT INTO up_price (sku, price) VALUES ('a', 12.00) ON CONFLICT ON CONSTRAINT up_price_pkey DO UPDATE SET price = EXCLUDED.price"
INSERT 0 1
```

That works and ties the statement to a name in the catalog, which is either documentation or a
liability depending on how your migrations rename things. The column list is the usual choice,
because it describes the shape of the uniqueness rather than its current name, and because it is the
only form that works on a unique index with no constraint behind it.

Whichever form you use, it has to name something that actually enforces uniqueness.

```console runnable
$ psql -c "INSERT INTO up_price (sku, price) VALUES ('a', 13.00) ON CONFLICT (price) DO UPDATE SET price = EXCLUDED.price" 2>&1 | head -2
ERROR:  there is no unique or exclusion constraint matching the ON CONFLICT specification
```

No unique or exclusion constraint matching the specification. The price column has no unique index,
so it cannot arbitrate anything, and the server will not guess that you meant some other column. This
is also the error you get after dropping the index the statement was relying on, which is a good
reason to keep the two in the same migration.

## Both rows are in scope

The SET clause of a DO UPDATE can read the stored row, the proposed row, or both. A counter that goes
up every time the same key arrives again is the simplest example that needs both.

```console runnable
$ psql -c "INSERT INTO up_price (sku, price) VALUES ('a', 50.00) ON CONFLICT (sku) DO UPDATE SET price = EXCLUDED.price, hits = up_price.hits + 1"
INSERT 0 1
$ psql -tA -F '|' -c "select sku, price, hits from up_price order by sku"
a|50.00|1
b|20.00|0
c|30.00|0
```

The price came from the proposed row and the hit count came from the stored one. Both are available
anywhere in the DO UPDATE, including in its WHERE clause, and that WHERE clause is the fourth
decision: the update happens only for the rows that satisfy it.

```console runnable
$ psql -c "INSERT INTO up_price (sku, price) VALUES ('a', 1.00) ON CONFLICT (sku) DO UPDATE SET price = EXCLUDED.price WHERE up_price.price < EXCLUDED.price"
INSERT 0 0
$ psql -tA -F '|' -c "select sku, price, hits from up_price where sku = 'a'"
a|50.00|1
```

Count zero and the price unchanged. The condition said only take a price that is higher than the one
we have, the proposed 1.00 was lower, so the update did not happen, and neither did an insert. This
is how a feed of events that can arrive out of order gets applied safely: the row ends up holding the
newest value, whatever order the statements ran in, and the only cost is that a late arrival is a
no-op rather than an error.

The hits counter did not move either, which is a detail worth knowing: the whole DO UPDATE is skipped,
not just the assignment that the condition mentioned.

## Which one happened

The count will not tell you whether a row was inserted or updated, and sometimes the application
needs to know, to decide whether to send a welcome message or a change notification. The system
column `xmax` holds the transaction that deleted or superseded a row version, and it is zero on a row
version that was freshly inserted and never touched. For a row the upsert updated, the version
RETURNING hands back carries the mark of the update.

```console runnable
$ psql -q -tA -F '|' -c "WITH u AS (INSERT INTO up_price (sku, price) VALUES ('a', 60.00), ('d', 40.00) ON CONFLICT (sku) DO UPDATE SET price = EXCLUDED.price RETURNING sku, price, xmax = 0 AS inserted) SELECT sku, price, inserted FROM u ORDER BY sku"
a|60.00|f
d|40.00|t
```

`f` for the row that was already there and `t` for the row that is new. This is a well known trick
rather than a documented interface, and it leans on how [[mvcc-and-vacuum]] marks row versions, so
keep it in one place and give it a name. The portable alternative is to look afterwards, or to use
the MERGE of the next lesson, which reports what it did for each row as a first class feature.

## Many rows at once

The clause applies to every row the statement proposes, independently.

```console runnable
$ psql -c "INSERT INTO up_price (sku, price) VALUES ('a', 70.00), ('e', 50.00), ('f', 60.00) ON CONFLICT (sku) DO UPDATE SET price = EXCLUDED.price"
INSERT 0 3
$ psql -tA -c "select count(*) from up_price"
6
```

Three rows in the statement, three in the count, one of them an update and two of them inserts, and
six rows in the table. This is the shape that matters in practice: a batch of a thousand rows from
the kind of feed [[loading-and-unloading-data]] loads, one statement, one pass, and no need to know which of them existed. The planner handles each
proposed row as it reaches the index, so a conflict on row seven does not disturb row eight.

## The same key twice in one statement

There is one thing a batch cannot contain, and it is the thing a careless batch always contains.

```console runnable
$ psql -c "INSERT INTO up_price (sku, price) VALUES ('g', 1.00), ('g', 2.00) ON CONFLICT (sku) DO UPDATE SET price = EXCLUDED.price" 2>&1 | head -3
ERROR:  ON CONFLICT DO UPDATE command cannot affect row a second time
HINT:  Ensure that no rows proposed for insertion within the same command have duplicate constrained values.
$ psql -tA -c "select count(*) from up_price where sku = 'g'"
0
```

Cannot affect row a second time, with a hint that says exactly what to do about it, and nothing
written. The reason is the rule from the UPDATE lesson that a row can be updated at most
once per statement: the first `g` was inserted, inside this statement, and the second `g` would have to update
a row that no other session can even see yet. Rather than guess, the server refuses the statement.

So the source of a batch upsert has to be unique on the arbitrating key, exactly as the source of an
UPDATE with a FROM clause has to be, and for the same reason. A unique index on the staging table, of
the kind [[indexes]] builds, is the cheapest place to enforce it. Deduplicate it before it reaches the
statement.

DO NOTHING has no such problem, because doing nothing twice is still nothing.

```console runnable
$ psql -c "INSERT INTO up_price (sku, price) VALUES ('g', 1.00), ('g', 2.00) ON CONFLICT DO NOTHING"
INSERT 0 1
$ psql -tA -F '|' -c "select sku, price from up_price where sku = 'g'"
g|1.00
```

One row inserted out of two proposed, and the one that landed is the first. Which is a choice the
statement made for you, silently, so a duplicated source is still worth fixing.

## A partial index as the arbiter

A unique index can carry a WHERE clause, which makes it unique only over the rows that satisfy it.
One live session per user, any number of expired ones.

```console runnable
$ psql -q -c "CREATE TABLE up_sess (sku text, active boolean, token text)"
$ psql -q -c "CREATE UNIQUE INDEX up_sess_live ON up_sess (sku) WHERE active"
$ psql -q -c "INSERT INTO up_sess VALUES ('a', true, 'one'), ('a', false, 'old')"
$ psql -c "INSERT INTO up_sess VALUES ('a', true, 'two') ON CONFLICT (sku) WHERE active DO UPDATE SET token = EXCLUDED.token"
INSERT 0 1
$ psql -tA -F '|' -c "select sku, active, token from up_sess order by active, token"
a|f|old
a|t|two
```

The live row was updated and the expired one was left alone, which is what the index says should
happen. The WHERE clause after the column list is part of the inference, not a condition on the
update: it tells the server which index you mean, and it has to match the index predicate well enough
for the server to recognise it. The condition on the update is the other WHERE clause, the one that
comes after DO UPDATE SET.

Leave the predicate out and the inference fails.

```console runnable
$ psql -c "INSERT INTO up_sess VALUES ('a', true, 'three') ON CONFLICT (sku) DO UPDATE SET token = EXCLUDED.token" 2>&1 | head -2
ERROR:  there is no unique or exclusion constraint matching the ON CONFLICT specification
```

The same error as the column with no index, because as far as inference is concerned there is no
unconditional unique index on `sku` here. That is correct and it is the behaviour you want: a
statement that could silently arbitrate on a different index from the one you were thinking of is a
statement that will do the wrong thing one day.

## An expression index as the arbiter

The same goes for an index over an expression, which is how case insensitive uniqueness is usually
built.

```console runnable
$ psql -q -c "CREATE TABLE up_user (email text, name text)"
$ psql -q -c "CREATE UNIQUE INDEX up_user_email ON up_user (lower(email))"
$ psql -q -c "INSERT INTO up_user VALUES ('A@x.example', 'first')"
$ psql -c "INSERT INTO up_user VALUES ('a@x.example', 'second') ON CONFLICT (lower(email)) DO UPDATE SET name = EXCLUDED.name"
INSERT 0 1
$ psql -tA -F '|' -c "select email, name from up_user"
A@x.example|second
```

The conflict target is the expression, written the same way the index writes it, and one row came
back out of two attempts. Look at what is stored: the name is the new one and the email is still
spelled the way the first insert spelled it. That is not a quirk, it is the definition. DO UPDATE
updates the row that was already there, and it changes only the columns the SET clause names. If the
new spelling should win, the SET clause has to say `email = EXCLUDED.email` as well.

## What the attempt costs

An upsert that ends up updating still began as an insert, and parts of that insert are not free.

```console runnable
$ psql -q -c "CREATE TABLE up_id (id int GENERATED ALWAYS AS IDENTITY, sku text UNIQUE, n int)"
$ psql -q -c "INSERT INTO up_id (sku, n) VALUES ('a', 1)"
$ psql -c "INSERT INTO up_id (sku, n) VALUES ('a', 2) ON CONFLICT (sku) DO UPDATE SET n = EXCLUDED.n"
INSERT 0 1
$ psql -tA -F '|' -c "select id, sku, n from up_id"
1|a|2
$ psql -tA -F '|' -c "select last_value, is_called from up_id_id_seq"
2|t
```

One row in the table, still holding id 1, and the sequence has reached 2. The default was evaluated
before the conflict was detected, so a value was drawn and thrown away. A busy upsert on a table with
an identity column leaves gaps in the numbering at the rate of one per conflict, which is harmless
unless somebody is counting, and a reason not to size the column as if every value will be used.

Triggers pay the same way. A BEFORE INSERT trigger runs before anything knows there is a conflict.

```console runnable
$ psql -q -c "CREATE TABLE up_log (id int GENERATED ALWAYS AS IDENTITY, what text DEFAULT 'before insert')"
$ psql -q -c "CREATE FUNCTION up_bi() RETURNS trigger LANGUAGE plpgsql AS 'BEGIN INSERT INTO up_log DEFAULT VALUES; RETURN NEW; END'"
$ psql -q -c "CREATE TRIGGER up_bi BEFORE INSERT ON up_price FOR EACH ROW EXECUTE FUNCTION up_bi()"
$ psql -c "INSERT INTO up_price (sku, price) VALUES ('a', 80.00) ON CONFLICT (sku) DO UPDATE SET price = EXCLUDED.price"
INSERT 0 1
$ psql -tA -c "select count(*) from up_log"
1
$ psql -q -c "DROP TRIGGER up_bi ON up_price"
```

One log row from a statement that updated. The BEFORE INSERT trigger fired, its side effect happened,
and then the row it had prepared was discarded in favour of an update. If that trigger had been
allocating a code, sending a notification or writing an audit row, it would have done so for a row
that was never inserted. [[triggers]] has the full firing order, including that the BEFORE UPDATE
triggers then fire too, so an upsert can run both.

## DO NOTHING hides the conflict you did not mean

The convenience of a bare ON CONFLICT is also its trap. A table with two unique constraints has two
ways to conflict, and DO NOTHING without a target swallows both.

```console runnable
$ psql -q -c "CREATE TABLE up_two (id int PRIMARY KEY, email text UNIQUE)"
$ psql -q -c "INSERT INTO up_two VALUES (1, 'a@x.example')"
$ psql -c "INSERT INTO up_two VALUES (2, 'a@x.example') ON CONFLICT DO NOTHING"
INSERT 0 0
$ psql -tA -c "select count(*) from up_two"
1
```

A different id and a duplicate email, and the statement reports zero rows and no complaint. Whoever
wrote it meant to say that a row with this id is already handled; what it actually said was that any
uniqueness problem at all is fine. The address that should have been investigated is now a silently
dropped row.

Name the target and the other conflict comes back.

```console runnable
$ psql -c "INSERT INTO up_two VALUES (2, 'a@x.example') ON CONFLICT (id) DO NOTHING" 2>&1 | head -2
ERROR:  duplicate key value violates unique constraint "up_two_email_key"
DETAIL:  Key (email)=(a@x.example) already exists.
```

The email constraint, by name, with the key in the DETAIL line. That is the error you wanted. Name
the conflict target on DO NOTHING as well as on DO UPDATE, every time, and let the conflicts you did
not plan for keep being errors.

## The plan

The clause shows up in the plan as three lines under the Insert node.

```console runnable
$ psql -c "explain (analyze, costs off, timing off, summary off, buffers off) INSERT INTO up_price (sku, price) VALUES ('a', 90.00) ON CONFLICT (sku) DO UPDATE SET price = EXCLUDED.price" 2>&1 | head -7
                  QUERY PLAN
-----------------------------------------------
 Insert on up_price (actual rows=0.00 loops=1)
   Conflict Resolution: UPDATE
   Conflict Arbiter Indexes: up_price_pkey
   Tuples Inserted: 0
   Conflicting Tuples: 1
```

The resolution, the index that arbitrated, and then the two counts: nothing inserted and one row
conflicting. Those last two are how you find out what a batch really did without the `xmax` trick,
and the arbiter line is how you check that the index you meant is the index the statement inferred.
[[explain-and-the-planner]] reads the rest of the plan; this part of it is only ever four lines long.

## Other engines

SQLite has the same clause, down to the `excluded` name, which it borrowed from PostgreSQL deliberately.

```console runnable
$ rm -f ~/lab/up.db
$ sqlite3 ~/lab/up.db "create table p (sku text primary key, price real, hits int default 0); insert into p values ('a',10,0); insert into p values ('a',11,0) on conflict (sku) do update set price = excluded.price, hits = p.hits + 1; select changes(); select sku, price, hits from p;"
1
a|11.0|1
```

One change, the price updated, the counter incremented from the stored row. Two differences are worth
knowing. SQLite accepts a DO UPDATE with no conflict target, inferring it from whichever constraint
was violated, which PostgreSQL refuses.

```console runnable
$ sqlite3 ~/lab/up.db "insert into p values ('a',12,0) on conflict do update set price = excluded.price;"
$ sqlite3 ~/lab/up.db "insert or ignore into p values ('a',13,0); select changes(); select price from p;"
0
12.0
```

No output and no error from the first, and the price is 12.0 by the time the second runs, so the
targetless update did happen. The second statement is SQLite's older spelling of DO NOTHING, the
`insert or ignore` above, which reports zero changes and leaves the row as it was.

MySQL has the feature under a different name, with the conflict target always implicit.

```console runnable
$ mysql learner -e "drop table if exists up_p;"
$ mysql learner -e "create table up_p (sku varchar(8) primary key, price decimal(8,2), hits int default 0);"
$ mysql learner -e "insert into up_p values ('a',10,0); select row_count();"
row_count()
1
$ mysql learner -e "insert into up_p values ('a',11,0) on duplicate key update price = values(price), hits = hits + 1; select row_count();" 2>&1 | head -4
row_count()
2
$ mysql learner -N -B -e "select sku, price, hits from up_p;"
a	11.00	1
```

`ON DUPLICATE KEY UPDATE` means any key, like a bare ON CONFLICT, and there is no way to name one.
The proposed values are read with the `values()` function, which is deprecated in favour of a row
alias, and the stored values are read by writing the column name bare. And look at the count: one for
the insert, two for the update. MySQL reports two affected rows for a row that was updated by this
clause, which is documented, which means the code [[from-application-code]] writes, if it tests the
count against one, gets a different answer here for the same work.

The newer alias spelling, and the count when the update changes nothing.

```console runnable
$ mysql learner -e "insert into up_p values ('a',11,0) as new on duplicate key update price = new.price; select row_count();" 2>&1 | head -4
row_count()
0
$ mysql learner -e "insert ignore into up_p values ('a',99,0); select row_count();"
row_count()
0
$ mysql learner -N -B -e "select sku, price, hits from up_p;"
a	11.00	1
$ mysql learner -e "drop table if exists up_p;"
```

Zero, because the price was already 11.00 and MySQL counts rows changed rather than rows matched, as
[[other-engines]] records for plain updates too. `INSERT IGNORE` is its DO NOTHING, and it ignores
rather more than a duplicate key, which is why the row with price 99 vanished without a word.

Three spellings again, and the answer [[the-standard-and-the-versions]] records is the MERGE statement
of the next lesson, which every one of these engines now has in some form.

## Putting it away

```console runnable
$ psql -q -c "DROP TABLE IF EXISTS up_price, up_sess, up_user, up_id, up_log, up_two CASCADE" -c "DROP FUNCTION IF EXISTS up_bi()"
$ rm -f ~/lab/up.db
```

Four things to carry out of this lesson. The clause is atomic, so it replaces look-then-write and the
race that shape loses. It needs a named arbiter whenever it updates, and naming one on DO NOTHING too
is what keeps the conflicts you did not plan for from being swallowed. Two rows are in play and
EXCLUDED is the one you proposed, which means the stored row keeps every column the SET clause does
not mention. And the attempt is a real insert until the index says otherwise, so defaults are
evaluated, sequence values are drawn and BEFORE INSERT triggers run even on the rows that end as
updates.

```quiz
id: up-nothing
question: "INSERT ... ON CONFLICT DO NOTHING reports INSERT 0 0. What do you know?"
options:
  - text: "The row is there now, and its values may not be the ones you proposed"
    correct: true
  - text: "The row was already there with exactly the values you proposed"
    correct: false
  - text: "The insert was rolled back and the table is unchanged"
    correct: false
  - text: "A different unique constraint fired, since DO NOTHING only covers the primary key"
    correct: false
explain: "Zero means nothing was inserted, because something was in the way. DO NOTHING does not update, so the stored row keeps whatever it held, which may be older or newer than yours. In a concurrent system the row may also have arrived a microsecond ago from another session. If the code needs the values, it has to read them, which is what RETURNING is for."
```

```quiz
id: up-excluded
question: "In ON CONFLICT (sku) DO UPDATE SET price = EXCLUDED.price, what is EXCLUDED?"
options:
  - text: "The row the insert proposed and the conflict excluded, with defaults already filled in"
    correct: true
  - text: "The row already in the table, which the update is about to exclude"
    correct: false
  - text: "The set of rows the WHERE clause excluded from the update"
    correct: false
  - text: "A keyword that means do not write this column"
    correct: false
explain: "EXCLUDED is a table alias for the proposed row, including the values the server would have generated for it. The row already in the table is reached through the table's own name or alias, so an expression can combine the two, which is how a counter on the stored row goes up while the value from the proposed row lands."
```

```quiz
id: up-target
question: "Why does ON CONFLICT DO UPDATE insist on a conflict target when DO NOTHING does not?"
options:
  - text: "An update has to know which row to update, and only the arbitrating constraint says which"
    correct: true
  - text: "It is a historical restriction with no reason behind it"
    correct: false
  - text: "Because DO UPDATE needs the constraint name for its error messages"
    correct: false
  - text: "Because DO NOTHING is only allowed on primary keys"
    correct: false
explain: "A table with two unique constraints has two ways to conflict and a different row in the way in each case, so an untargeted update would be an update of an unknown row. Doing nothing needs no row. The target is a column list the server matches against the unique indexes, or a constraint name; the column list is the usual choice because it survives a rename."
```

```quiz
id: up-twice
question: "One statement proposes two rows with the same key, with ON CONFLICT (k) DO UPDATE. What happens?"
options:
  - text: "The statement fails with an error about affecting a row a second time, and nothing is written"
    correct: true
  - text: "The first row is inserted and the second updates it"
    correct: false
  - text: "The second row is silently dropped"
    correct: false
  - text: "Both rows are inserted, since the conflict check runs at the end of the statement"
    correct: false
explain: "A row can be written at most once per statement, and the row the second proposal would update was inserted inside this same statement. Rather than guess, the server refuses the whole statement, with a hint that says to deduplicate. The same batch written with DO NOTHING succeeds and keeps the first of the two, which is a choice made silently and still worth fixing at the source."
```

```quiz
id: up-partial
question: "A table has a unique index on (sku) WHERE active. Which upsert arbitrates on it?"
options:
  - text: "ON CONFLICT (sku) WHERE active DO UPDATE SET ..."
    correct: true
  - text: "ON CONFLICT (sku) DO UPDATE SET ... WHERE active"
    correct: false
  - text: "ON CONFLICT (sku, active) DO UPDATE SET ..."
    correct: false
  - text: "ON CONFLICT DO UPDATE SET ... , since a partial index cannot be named"
    correct: false
explain: "The predicate after the column list is part of the inference: it tells the server which index you mean. Leave it out and the statement fails, because there is no unconditional unique index on that column. The WHERE clause after DO UPDATE SET is the other one, a condition on whether the update happens at all, and the two are easy to confuse because they are spelled the same."
```

```quiz
id: up-cost
question: "An upsert on a table with an identity column conflicts and updates. What happened to the sequence?"
options:
  - text: "A value was drawn and thrown away, leaving a gap"
    correct: true
  - text: "Nothing, because no row was inserted"
    correct: false
  - text: "It was rolled back to its previous value"
    correct: false
  - text: "It advanced and the updated row took the new id"
    correct: false
explain: "Defaults are evaluated before the index can object, so the attempt costs one sequence value per conflict. The stored row keeps its old id. BEFORE INSERT triggers pay the same way: they run, their side effects happen, and then the row they prepared is discarded in favour of an update. A trigger that allocates codes or sends notifications will do so for rows that were never inserted."
```

```quiz
id: up-swallow
question: "A table has a primary key on id and a unique email. The statement says ON CONFLICT DO NOTHING and reports zero. What is the risk?"
options:
  - text: "A duplicate email was swallowed as quietly as a duplicate id"
    correct: true
  - text: "None, DO NOTHING only ever applies to the primary key"
    correct: false
  - text: "The row was inserted with a null email"
    correct: false
  - text: "The statement will fail the next time the same email arrives"
    correct: false
explain: "A bare ON CONFLICT means any unique or exclusion constraint on the table. The author meant this id is already handled; the statement said any uniqueness problem at all is fine, so a row with a new id and someone else's email disappeared without a word. Naming the target restores the error for every conflict you did not plan for."
```

```quiz
id: up-which
question: "How do you find out whether a given row of an upsert was inserted or updated?"
options:
  - text: "RETURNING with xmax = 0, which is true only for a freshly inserted row version"
    correct: true
  - text: "The command tag, which says INSERT for inserts and UPDATE for updates"
    correct: false
  - text: "The row count, which is 1 for an insert and 2 for an update"
    correct: false
  - text: "There is no way to tell within the statement"
    correct: false
explain: "The tag always says INSERT, because the statement is an INSERT, and the count is inserts plus updates with no way to separate them. The xmax trick works and leans on how row versions are marked, so it belongs in one named place in the code. MERGE reports the action it took per row as a documented feature, and EXPLAIN ANALYZE reports the totals for the statement."
```

```quiz
id: up-mysql
question: "The same upsert on MySQL, written with ON DUPLICATE KEY UPDATE, reports two affected rows for one row. Why?"
options:
  - text: "MySQL counts an updated row as two, which is documented behaviour for this clause"
    correct: true
  - text: "The statement wrote the row twice, once as an insert and once as an update"
    correct: false
  - text: "Two unique keys conflicted, so both were reported"
    correct: false
  - text: "The second row is the row the trigger inserted"
    correct: false
explain: "One for the insert that did not happen and one for the update that did, which is how MySQL has always reported it. Application code that tests the affected count against one is reading a different number on each engine. The clause also cannot name a conflict target, so it behaves like a bare ON CONFLICT, and a no-op update reports zero because MySQL counts rows changed rather than matched."
```

```mistakes
- mistake: "Checking whether the row exists and then inserting or updating"
  fix: "Two statements with a gap between them, and the gap is where the other session inserts the row. One ON CONFLICT statement is atomic because the index itself detects the conflict. Keep look-then-write only where the decision needs data no single statement can see, and then take a row lock first."
- mistake: "Writing a bare ON CONFLICT DO NOTHING"
  fix: "It covers every unique and exclusion constraint on the table, so a conflict you never considered is swallowed with the one you meant. Name the target, the same as DO UPDATE forces you to, and let the rest keep raising errors."
- mistake: "Expecting DO NOTHING to update the row"
  fix: "It does nothing. The stored row keeps its values, the count says zero, and the statement succeeds. If the arriving values should win, the clause is DO UPDATE; if the newest should win, DO UPDATE with a WHERE clause comparing the stored row to EXCLUDED."
- mistake: "Setting only some columns in the DO UPDATE and expecting the rest to follow"
  fix: "DO UPDATE updates the row that is there, and changes exactly the columns the SET clause names. An expression index on lower(email) will match a differently spelled address and leave the stored spelling alone unless the SET clause assigns it."
- mistake: "Sending a batch that contains the same key twice"
  fix: "DO UPDATE refuses the whole statement, because the row the second proposal would update was inserted by the first. Deduplicate at the source, with DISTINCT ON or a unique index on the staging table, rather than discovering it in production at the one moment the feed repeats itself."
- mistake: "Confusing the two WHERE clauses"
  fix: "The one before DO belongs to the conflict target and picks the partial index that arbitrates. The one after SET decides whether the update happens. Both are optional, they mean entirely different things, and a condition written in the wrong place either fails inference or silently never fires."
- mistake: "Assuming a conflicting row costs nothing"
  fix: "The attempt is an insert until the index objects, so defaults are evaluated, sequence values are consumed and BEFORE INSERT triggers run. Expect gaps in identity columns proportional to the conflict rate, and keep side effects out of BEFORE INSERT triggers on upserted tables."
- mistake: "Reading the command tag or the count to find out what happened"
  fix: "The tag says INSERT whatever the statement did, and the count is inserts plus updates. Use RETURNING, with xmax = 0 if you need the distinction in one statement, or MERGE, which reports its action per row."
- mistake: "Porting an upsert to MySQL and keeping the affected-row test"
  fix: "ON DUPLICATE KEY UPDATE reports two for an updated row, one for an inserted one and zero when the update changed nothing, so a test against one is three different tests on three engines. Decide what the code actually needs to know and get it from RETURNING or from a separate read."
- mistake: "Relying on ON CONFLICT to make a non-unique column unique"
  fix: "Inference needs a unique or exclusion constraint, and the statement fails with no matching constraint rather than inventing one. The upsert is the consumer of a uniqueness rule, never its source, so the index comes first and in the same migration."
```

## Practice

```task
id: xo-nothing
title: "The insert that refuses to fail"
goal: |
  Work in `/home/learner/lab/writing/upsert/nothing`. The table `xo_price (sku text PRIMARY KEY,
  price numeric(8,2), hits int DEFAULT 0)` already exists, holding `a` at 10 and `b` at 20.

  Try the plain insert, then the one that cannot fail, and record four files:

  1. `dup.txt`: the first two lines of the error from inserting sku `a` at 11 with no ON CONFLICT
     clause.
  2. `skip.txt`: the command tag from the same insert with ON CONFLICT DO NOTHING.
  3. `new.txt`: the command tag from inserting sku `c` at 30 with the same clause.
  4. `rows.txt`: `sku|price` for every row, ordered by sku.
folder: /home/learner/lab/writing/upsert/nothing
setup: |
  mkdir -p /home/learner/lab/writing/upsert/nothing
  rm -f /home/learner/lab/writing/upsert/nothing/*.txt
  psql -q -c "DROP TABLE IF EXISTS xo_price CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xo_price (sku text PRIMARY KEY, price numeric(8,2), hits int DEFAULT 0)" 2>/dev/null
  psql -q -c "INSERT INTO xo_price VALUES ('a', 10.00, 0), ('b', 20.00, 0)" 2>/dev/null
hints:
  - "The DETAIL line names the key that was already there."
  - "DO NOTHING needs no conflict target."
  - "One of the two counts is zero, and the price of a is the proof."
checks:
  - name: "The key is taken"
    run: cd /home/learner/lab/writing/upsert/nothing && test -s dup.txt && cat dup.txt
    expect: |
      ERROR:  duplicate key value violates unique constraint "xo_price_pkey"
      DETAIL:  Key (sku)=(a) already exists.
  - name: "Nothing inserted and no error"
    run: cd /home/learner/lab/writing/upsert/nothing && test -s skip.txt && cat skip.txt
    expect: "INSERT 0 0"
  - name: "The row with no conflict landed"
    run: cd /home/learner/lab/writing/upsert/nothing && test -s new.txt && cat new.txt
    expect: "INSERT 0 1"
  - name: "The old price survived"
    run: cd /home/learner/lab/writing/upsert/nothing && test -s rows.txt && cat rows.txt
    expect: |
      a|10.00
      b|20.00
      c|30.00
solution: |
  cd /home/learner/lab/writing/upsert/nothing
  psql -c "INSERT INTO xo_price (sku, price) VALUES ('a', 11.00)" 2>&1 | head -2 > dup.txt
  psql -c "INSERT INTO xo_price (sku, price) VALUES ('a', 11.00) ON CONFLICT DO NOTHING" > skip.txt
  psql -c "INSERT INTO xo_price (sku, price) VALUES ('c', 30.00) ON CONFLICT DO NOTHING" > new.txt
  psql -q -tA -F '|' -c "select sku, price from xo_price order by sku" > rows.txt
```

```task
id: xo-update
title: "Both rows, one statement"
goal: |
  Work in `/home/learner/lab/writing/upsert/update`. The table `xo_p2` has the same shape as above
  and holds `a` at 10 and `b` at 20, both with zero hits.

  Upsert sku `a` four times over, and record four files:

  1. `bump.txt`: `sku|price|hits` for sku `a` after an upsert at 11 that takes the price from the
     proposed row and adds one to the stored hit count.
  2. `guard.txt`: the command tag from an upsert at 1, whose update only happens when the proposed
     price is higher than the stored one.
  3. `which.txt`: `sku|<t or f>` for an upsert proposing sku `a` at 12 and sku `c` at 30 in one
     statement, saying for each returned row whether it was inserted, ordered by sku.
  4. `need.txt`: the single line of the error from an upsert at 13 whose ON CONFLICT names no target.
folder: /home/learner/lab/writing/upsert/update
setup: |
  mkdir -p /home/learner/lab/writing/upsert/update
  rm -f /home/learner/lab/writing/upsert/update/*.txt
  psql -q -c "DROP TABLE IF EXISTS xo_p2 CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xo_p2 (sku text PRIMARY KEY, price numeric(8,2), hits int DEFAULT 0)" 2>/dev/null
  psql -q -c "INSERT INTO xo_p2 VALUES ('a', 10.00, 0), ('b', 20.00, 0)" 2>/dev/null
hints:
  - "The stored row is reached by the table name, the proposed row by EXCLUDED."
  - "The condition on the update goes after SET, and the whole update is skipped when it is false."
  - "A row version that was never superseded has an xmax of zero, and RETURNING can compare it."
checks:
  - name: "One from each row"
    run: cd /home/learner/lab/writing/upsert/update && test -s bump.txt && cat bump.txt
    expect: "a|11.00|1"
  - name: "The lower price was refused"
    run: cd /home/learner/lab/writing/upsert/update && test -s guard.txt && cat guard.txt
    expect: "INSERT 0 0"
  - name: "One updated, one inserted"
    run: cd /home/learner/lab/writing/upsert/update && test -s which.txt && cat which.txt
    expect: |
      a|f
      c|t
  - name: "DO UPDATE wants an arbiter"
    run: cd /home/learner/lab/writing/upsert/update && test -s need.txt && cat need.txt
    expect: "ERROR:  ON CONFLICT DO UPDATE requires inference specification or constraint name"
solution: |
  cd /home/learner/lab/writing/upsert/update
  psql -q -c "INSERT INTO xo_p2 (sku, price) VALUES ('a', 11.00) ON CONFLICT (sku) DO UPDATE SET price = EXCLUDED.price, hits = xo_p2.hits + 1"
  psql -q -tA -F '|' -c "select sku, price, hits from xo_p2 where sku = 'a'" > bump.txt
  psql -c "INSERT INTO xo_p2 (sku, price) VALUES ('a', 1.00) ON CONFLICT (sku) DO UPDATE SET price = EXCLUDED.price WHERE xo_p2.price < EXCLUDED.price" > guard.txt
  psql -q -tA -F '|' -c "WITH u AS (INSERT INTO xo_p2 (sku, price) VALUES ('a', 12.00), ('c', 30.00) ON CONFLICT (sku) DO UPDATE SET price = EXCLUDED.price RETURNING sku, xmax = 0 AS inserted) SELECT sku, inserted FROM u ORDER BY sku" > which.txt
  psql -c "INSERT INTO xo_p2 (sku, price) VALUES ('a', 13.00) ON CONFLICT DO UPDATE SET price = EXCLUDED.price" 2>&1 | head -1 > need.txt
```

```task
id: xo-partial
title: "One live row per key"
goal: |
  Work in `/home/learner/lab/writing/upsert/partial`. Two tables already exist. `xo_sess (sku text,
  active boolean, token text)` has a unique index on sku over the active rows only, and holds one
  active row for `a` with token `one` and one inactive row for `a` with token `old`. `xo_p3 (sku
  text PRIMARY KEY, price numeric(8,2))` is empty.

  Record four files:

  1. `live.txt`: `sku|active|token` for every row of `xo_sess`, ordered by active and then token,
     after upserting an active row for `a` with token `two` through the partial index.
  2. `nomatch.txt`: the single line of the error from the same upsert written without the index
     predicate on its conflict target.
  3. `twice.txt`: the single line of the error from one statement proposing sku `g` twice, at 1 and
     at 2, to `xo_p3` with DO UPDATE.
  4. `once.txt`: the command tag from the same two rows proposed with DO NOTHING instead.
folder: /home/learner/lab/writing/upsert/partial
setup: |
  mkdir -p /home/learner/lab/writing/upsert/partial
  rm -f /home/learner/lab/writing/upsert/partial/*.txt
  psql -q -c "DROP TABLE IF EXISTS xo_sess, xo_p3 CASCADE" 2>/dev/null
  psql -q -c "CREATE TABLE xo_sess (sku text, active boolean, token text)" 2>/dev/null
  psql -q -c "CREATE UNIQUE INDEX xo_sess_live ON xo_sess (sku) WHERE active" 2>/dev/null
  psql -q -c "INSERT INTO xo_sess VALUES ('a', true, 'one'), ('a', false, 'old')" 2>/dev/null
  psql -q -c "CREATE TABLE xo_p3 (sku text PRIMARY KEY, price numeric(8,2))" 2>/dev/null
hints:
  - "The predicate goes between the column list and DO, and it has to match the index."
  - "Without it there is no unconditional unique index on that column to infer."
  - "A row inserted by this statement cannot be updated by it."
checks:
  - name: "The live row moved and the old one did not"
    run: cd /home/learner/lab/writing/upsert/partial && test -s live.txt && cat live.txt
    expect: |
      a|f|old
      a|t|two
  - name: "Inference needs the predicate"
    run: cd /home/learner/lab/writing/upsert/partial && test -s nomatch.txt && cat nomatch.txt
    expect: "ERROR:  there is no unique or exclusion constraint matching the ON CONFLICT specification"
  - name: "The same key twice is refused"
    run: cd /home/learner/lab/writing/upsert/partial && test -s twice.txt && cat twice.txt
    expect: "ERROR:  ON CONFLICT DO UPDATE command cannot affect row a second time"
  - name: "Doing nothing twice is still nothing"
    run: cd /home/learner/lab/writing/upsert/partial && test -s once.txt && cat once.txt
    expect: "INSERT 0 1"
solution: |
  cd /home/learner/lab/writing/upsert/partial
  psql -q -c "INSERT INTO xo_sess VALUES ('a', true, 'two') ON CONFLICT (sku) WHERE active DO UPDATE SET token = EXCLUDED.token"
  psql -q -tA -F '|' -c "select sku, active, token from xo_sess order by active, token" > live.txt
  psql -c "INSERT INTO xo_sess VALUES ('a', true, 'three') ON CONFLICT (sku) DO UPDATE SET token = EXCLUDED.token" 2>&1 | head -1 > nomatch.txt
  psql -c "INSERT INTO xo_p3 VALUES ('g', 1.00), ('g', 2.00) ON CONFLICT (sku) DO UPDATE SET price = EXCLUDED.price" 2>&1 | head -1 > twice.txt
  psql -c "INSERT INTO xo_p3 VALUES ('g', 1.00), ('g', 2.00) ON CONFLICT DO NOTHING" > once.txt
```
