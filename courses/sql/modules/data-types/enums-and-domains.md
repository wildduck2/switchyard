---
id: enums-and-domains
title: Enums and domains
summary: "A type whose order is the order you declared it in, four bytes on disk and no number you can read, a value that can be added but never removed, and a constraint that travels with the type instead of staying on one column."
minutes: 35
objectives:
  - Create an enum type and explain where its ordering comes from
  - Add and rename a value, and say why one cannot be removed
  - Swap an enum type for a new one without losing the column
  - Create a domain with a check and a not-null, and read its constraints back
  - Explain what a domain gives that a column check does not, and where it stops
  - Choose between an enum, a domain, a column check and a lookup table
sources:
  - title: "PostgreSQL enumerated types"
    url: https://www.postgresql.org/docs/18/datatype-enum.html
  - title: "PostgreSQL CREATE DOMAIN"
    url: https://www.postgresql.org/docs/18/sql-createdomain.html
  - title: "PostgreSQL ALTER TYPE"
    url: https://www.postgresql.org/docs/18/sql-altertype.html
resources:
  - title: "PostgreSQL ALTER DOMAIN"
    url: https://www.postgresql.org/docs/18/sql-alterdomain.html
    kind: reference
    note: "Adding, validating and dropping a domain's constraints, including the NOT VALID escape hatch for a table too large to scan now."
---

## A type whose values are a list

```console runnable
$ psql -c "CREATE TYPE priority AS ENUM ('low','normal','high','urgent')"
CREATE TYPE

$ psql -tAc "SELECT enumlabel, enumsortorder FROM pg_enum WHERE enumtypid = 'priority'::regtype ORDER BY enumsortorder"
low|1
normal|2
high|3
urgent|4

$ psql -tAc "SELECT pg_column_size('low'::priority), typtype, typlen FROM pg_type WHERE typname = 'priority'"
4|e|4
```

The labels are rows in `pg_enum`, each with a sort order, and the column holds four bytes: the OID of the label, not the text and not its position. That is why a six-character label costs the same as a three-character one, and why the labels can be renamed without touching a single row of data.

`typtype` is `e`, for enum. There are five of these letters and you will meet `d` for a domain further down this lesson, `b` for a base type like `integer`, `c` for a composite and `r` for a range.

## The order is the one you wrote

```console runnable
$ psql -tAc "SELECT 'high'::priority > 'normal'::priority, 'low'::priority < 'urgent'::priority, min(p), max(p) FROM (VALUES ('high'::priority),('low'),('urgent')) v(p)"
t|t|low|urgent

$ psql -tAc "SELECT string_agg(p::text, ',' ORDER BY p) AS by_enum, string_agg(p::text, ',' ORDER BY p::text) AS by_text FROM (VALUES ('urgent'::priority),('low'),('high'),('normal')) v(p)"
low,normal,high,urgent|high,low,normal,urgent
```

Comparison, `min`, `max`, `ORDER BY` and a B-tree index all follow the declaration order, which is the whole reason to prefer an enum over a text column with a check constraint: `high` is greater than `normal` because you said so. The second column of the second query is the same four values sorted as text, which is alphabetical and useless. An `ORDER BY p` on a text column gets you that, and a `CASE` expression to fix it in every query that cares.

```console runnable
$ psql -tAc "SELECT 'critical'::priority"
ERROR:  invalid input value for enum priority: "critical"
LINE 1: SELECT 'critical'::priority
               ^
```

A value outside the list is a type error, not a constraint violation, which means it is caught in the parse of the statement.

```console runnable
$ psql -tAc "SELECT enum_first(NULL::priority), enum_last(NULL::priority), enum_range(NULL::priority), enum_range('normal'::priority,'urgent'::priority)"
low|urgent|{low,normal,high,urgent}|{normal,high,urgent}
```

The three range functions take a value only to learn the type from it, which is why they are called with a typed null. `enum_range` with two arguments gives the slice between them, inclusive.

```console runnable
$ psql -tAc "SELECT 'low'::priority::int"
ERROR:  cannot cast type priority to integer
LINE 1: SELECT 'low'::priority::int
                              ^

$ psql -tAc "SELECT array_position(enum_range(NULL::priority), 'high'::priority), array_length(enum_range(NULL::priority), 1)"
3|4
```

There is no number behind the label, unlike MySQL's enum further down. If you need the position, ask the range array for it.

## Adding a value, and the one rule about it

```console runnable
$ psql -c "ALTER TYPE priority ADD VALUE 'critical' AFTER 'high'"
ALTER TYPE

$ psql -tAc "SELECT enumlabel, enumsortorder FROM pg_enum WHERE enumtypid = 'priority'::regtype ORDER BY enumsortorder"
low|1
normal|2
high|3
critical|3.5
urgent|4
```

`AFTER` and `BEFORE` put the new label where it belongs in the ordering, and the sort order is a float precisely so that this can be done without renumbering anything: the new value sits at 3.5 between 3 and 4. Adding before the first value gives it 0. The rows already stored are untouched, and no table is rewritten; this is a catalogue change and it is fast on a table of any size.

```console runnable
$ psql -c "ALTER TYPE priority ADD VALUE IF NOT EXISTS 'low'"
NOTICE:  enum label "low" already exists, skipping
ALTER TYPE

$ psql -c "ALTER TYPE priority ADD VALUE 'low'"
ERROR:  enum label "low" already exists
```

The one rule that catches people is about transactions:

```console runnable
$ psql -c "BEGIN; ALTER TYPE priority ADD VALUE 'blocker'; SELECT 'blocker'::priority; COMMIT"
BEGIN
ALTER TYPE
ERROR:  unsafe use of new value "blocker" of enum type priority
LINE 1: ...; ALTER TYPE priority ADD VALUE 'blocker'; SELECT 'blocker':...
                                                             ^
HINT:  New enum values must be committed before they can be used.
```

The value can be added inside a transaction, but it cannot be used until that transaction has committed, because an uncommitted label may not exist to other sessions. A migration that adds a label and then backfills rows with it has to be two transactions, which is worth knowing before a deployment tool wraps the whole migration in one.

## Renaming a value, and the one you cannot remove

```console runnable
$ psql -c "ALTER TYPE priority RENAME VALUE 'normal' TO 'medium'"
ALTER TYPE

$ psql -tAc "SELECT enum_range(NULL::priority)"
{low,medium,high,critical,urgent}
```

Renaming is free, for the reason given above: the rows hold the OID, so every row that said `normal` now says `medium` without being read.

```console runnable
$ psql -c "ALTER TYPE priority DROP VALUE 'low'"
ERROR:  dropping an enum value is not implemented
LINE 1: ALTER TYPE priority DROP VALUE 'low'
                            ^
```

There is no way to remove a label. The reason is that the server would have to prove no row anywhere holds it, including in indexes, in other tables and in dropped-but-not-vacuumed row versions, and it does not attempt that. What you do instead is replace the type:

```console runnable
$ psql -q -c "CREATE TABLE tickets (id int, p priority NOT NULL)" -c "INSERT INTO tickets VALUES (1,'low'),(2,'urgent')"

$ psql -q -c "CREATE TYPE priority2 AS ENUM ('low','medium','high','urgent')"

$ psql -c "ALTER TABLE tickets ALTER COLUMN p TYPE priority2 USING p::text::priority2"
ALTER TABLE

$ psql -q -c "DROP TYPE priority" -c "ALTER TYPE priority2 RENAME TO priority"

$ psql -tAc "SELECT enum_range(NULL::priority), (SELECT count(*) FROM tickets)"
{low,medium,high,urgent}|2
```

Four steps: declare the new type, move the column to it through text, drop the old type, rename the new one into its place. The `USING p::text::priority2` is the interesting part, because that is where a row holding a label the new type does not have will fail, which is exactly the check you wanted. This does rewrite the table and it does take an exclusive lock, so it is a different kind of operation from adding a label.

## In a table

```console runnable
$ psql -tAc "SELECT id, p FROM tickets ORDER BY p DESC"
2|urgent
1|low

$ psql -c "DROP TYPE priority"
ERROR:  cannot drop type priority because other objects depend on it
DETAIL:  column p of table tickets depends on type priority
HINT:  Use DROP ... CASCADE to drop the dependent objects too.

$ psql -tAc "SELECT ARRAY['low','high']::priority[], 'high'::priority = ANY(ARRAY['low','high']::priority[])"
{low,high}|t
```

A type in use cannot be dropped, and `CASCADE` here would drop the column, not just the dependency, which is almost never what anybody wants. An enum works in an array like any other type, so a column of several priorities is `priority[]`.

## A domain is a type with a constraint attached

```console runnable
$ psql -c "CREATE DOMAIN positive_int AS integer NOT NULL CHECK (VALUE > 0)"
CREATE DOMAIN

$ psql -c "CREATE DOMAIN email AS text CHECK (VALUE ~ '^[^@]+@[^@]+[.][^@]+$')"
CREATE DOMAIN

$ psql -tAc "SELECT typname, typtype, typbasetype::regtype, typnotnull FROM pg_type WHERE typname IN ('positive_int','email') ORDER BY typname"
email|d|text|f
positive_int|d|integer|t
```

A domain is a base type plus a default, a not-null and any number of check constraints, under a name. `typtype` is `d`, the base type is recorded in `typbasetype`, and the not-null is a property of the type itself. `VALUE` is the keyword standing for whatever is being checked.

```console runnable
$ psql -q -c "CREATE TABLE accounts (id positive_int, addr email)"

$ psql -c "INSERT INTO accounts VALUES (1,'a@b.co')"
INSERT 0 1

$ psql -c "INSERT INTO accounts VALUES (-1,'a@b.co')"
ERROR:  value for domain positive_int violates check constraint "positive_int_check"

$ psql -c "INSERT INTO accounts VALUES (2,'nope')"
ERROR:  value for domain email violates check constraint "email_check"

$ psql -c "INSERT INTO accounts VALUES (NULL,'a@b.co')"
ERROR:  domain positive_int does not allow null values
```

Three different refusals, each naming the domain rather than the table, which is the point: the same rule now applies to every column of that type in every table, and to any cast into it:

```console runnable
$ psql -tAc "SELECT 'x@y.zz'::email"
x@y.zz

$ psql -tAc "SELECT 'x'::email"
ERROR:  value for domain email violates check constraint "email_check"
```

A cast into a domain validates. That makes a domain useful as a parse step in a query, not only as a column type: `::email` is a check that this text is shaped like an address, expressible anywhere an expression goes.

## Reading and changing the constraints

```console runnable
$ psql -tAc "SELECT domain_name, data_type FROM information_schema.domains WHERE domain_schema = 'public' ORDER BY domain_name"
email|text
positive_int|integer

$ psql -tAc "SELECT conname, pg_get_constraintdef(oid) FROM pg_constraint WHERE contypid = 'positive_int'::regtype ORDER BY conname"
positive_int_check|CHECK ((VALUE > 0))
positive_int_not_null|NOT NULL
```

The constraints live in `pg_constraint` like a table's, but attached to the type through `contypid` rather than to a table through `conrelid`. The names were generated; give them your own in the `CREATE DOMAIN` with `CONSTRAINT name CHECK (...)` and the error messages above will name something meaningful.

```console runnable
$ psql -c "ALTER DOMAIN positive_int ADD CONSTRAINT under_1000 CHECK (VALUE < 1000)"
ALTER DOMAIN

$ psql -c "INSERT INTO accounts VALUES (5000,'a@b.co')"
ERROR:  value for domain positive_int violates check constraint "under_1000"

$ psql -q -c "INSERT INTO accounts VALUES (999,'a@b.co')"

$ psql -c "ALTER DOMAIN positive_int ADD CONSTRAINT under_100 CHECK (VALUE < 100)"
ERROR:  column "id" of table "accounts" contains values that violate the new constraint
```

Adding a constraint scans every column of that type in every table, and refuses if any row fails. The error names the column it found, which is how you learn where the bad data is. On a large table that scan is the problem, and the escape hatch is to add the constraint unvalidated and validate it later:

```console runnable
$ psql -c "ALTER DOMAIN positive_int ADD CONSTRAINT under_100 CHECK (VALUE < 100) NOT VALID"
ALTER DOMAIN

$ psql -c "INSERT INTO accounts VALUES (50,'a@b.co')"
INSERT 0 1

$ psql -c "INSERT INTO accounts VALUES (500,'a@b.co')"
ERROR:  value for domain positive_int violates check constraint "under_100"

$ psql -tAc "SELECT conname, convalidated FROM pg_constraint WHERE contypid = 'positive_int'::regtype ORDER BY conname"
positive_int_check|t
positive_int_not_null|t
under_100|f
under_1000|t
```

`NOT VALID` means the constraint applies to every new value and no existing one was checked, which is enough to stop the problem getting worse while you clean up. `ALTER DOMAIN ... VALIDATE CONSTRAINT under_100` does the scan when you are ready, and fails the same way until the data is fixed.

## Where a domain stops

```console runnable
$ psql -tAc "SELECT pg_typeof(id), pg_typeof(id + 1) FROM accounts LIMIT 1"
positive_int|integer

$ psql -c "CREATE DOMAIN d1 AS int CHECK (VALUE > other_col)"
ERROR:  column "other_col" does not exist
```

Two real limits. The first is that the domain is the type of the column but not of an expression over it: add one and you have an `integer` again, with no constraint, so a domain is not a way to make arithmetic safe. The second is that a domain check sees only `VALUE`, so a rule relating two columns cannot be a domain; that is a table check constraint, and the module on constraints covers those.

```console runnable
$ psql -c "ALTER DOMAIN positive_int SET DEFAULT 1"
ALTER DOMAIN

$ psql -c "ALTER DOMAIN positive_int DROP NOT NULL"
ALTER DOMAIN

$ psql -tAc "SELECT typnotnull, typdefault FROM pg_type WHERE typname = 'positive_int'"
f|1

$ psql -c "DROP DOMAIN email"
ERROR:  cannot drop type email because other objects depend on it
DETAIL:  column addr of table accounts depends on type email
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

The default and the not-null can be changed later, and the domain is a type, so it cannot be dropped while a column has it, exactly like the enum above. One warning about a domain's `NOT NULL`: it is checked on input to the domain, and an outer join that invents a null for a column of that type does not go through an input conversion, so the null comes back anyway. Use a column `NOT NULL` for what a column must have, and a domain for what the type means.

## Four ways to constrain a column

A list of allowed values can be any of four things, and the differences are about change rather than correctness.

An **enum** gives an order, four bytes a row and a free rename, and adding a value is a catalogue change. Removing one is a table rewrite. Use it for a short, stable list that has a natural order, like a priority or a status.

A **domain** gives a rule under a name, reusable across tables, and a cast that validates. Changing the rule scans the data, or not, as you choose. Use it for a shape, like an address or a positive amount, that several columns share.

A **column check constraint** is the simplest thing and the one that can see the whole row. It lives on one table and has to be written again on the next. Use it for a rule about this table.

A **lookup table with a foreign key** is the only one where the list is data. Adding a value is an `INSERT` with no DDL, no lock and no deployment; the list can carry a description, a sort key and a flag for whether it is still offered; and the price is a join to read a label and four bytes or more for the key. Use it when the list will grow, when somebody other than a developer decides what is in it, or when the values need attributes of their own.

The failure mode to avoid is picking the enum because it is the tidiest and then discovering that the list changes every month.

## The other two engines

```console runnable
$ sqlite3 ":memory:" "CREATE TABLE t (p TEXT CHECK (p IN ('low','high'))); INSERT INTO t VALUES ('low'); INSERT INTO t VALUES ('bad');"
Error: stepping, CHECK constraint failed: p IN ('low','high') (19)
```

SQLite has neither enums nor domains: the list is a check constraint, the values sort as text, and the first insert succeeded before the second failed because each statement is its own transaction here.

```console runnable
$ mysql learner -N -B -e "DROP TABLE IF EXISTS te; CREATE TABLE te (p ENUM('low','normal','high')); INSERT INTO te VALUES ('high'),('low'); SELECT p, p+0 FROM te ORDER BY p"
low	1
high	3

$ mysql learner -N -B -e "SELECT COLUMN_TYPE FROM information_schema.COLUMNS WHERE TABLE_NAME = 'te' AND COLUMN_NAME = 'p' AND TABLE_SCHEMA = 'learner'"
enum('low','normal','high')
```

MySQL's enum is not a type but a column definition: the list is part of the column, so two columns with the same list are two independent lists and `ALTER TABLE` is how either changes. The labels do have numbers, visible as `p+0`, which also means the empty string is 0 and that an enum of numeric-looking labels is a trap. Sorting is by that number, so the order is the declared one here too.

```console runnable
$ mysql learner -N -B -e "INSERT INTO te VALUES ('critical')"
ERROR 1265 (01000) at line 1: Data truncated for column 'p' at row 1

$ mysql learner -N -B -e "DROP TABLE IF EXISTS ts; CREATE TABLE ts (s SET('a','b','c')); INSERT INTO ts VALUES ('a,c'); SELECT s, s+0 FROM ts"
a,c	5
```

A value outside the list is a truncation error in strict mode and was silently stored as the empty string in the modes that preceded it. MySQL also has `SET`, a column holding any subset of a list as a bitmask, which has no counterpart here; the Postgres answer is an array or a child table.

```quiz
id: enum-order
question: Where does an enum type's ordering come from?
options:
  - text: The order the labels were declared in, recorded as a sort number in pg_enum
    correct: true
  - Alphabetical order of the labels
  - The order rows were inserted
  - The OID of each label, which increases as labels are added
explain: That ordering is the main reason to use an enum rather than text with a check. The sort number is a float so a new label can be inserted between two others.
```

```quiz
id: enum-add-in-transaction
question: Why can a newly added enum label not be used in the same transaction that added it?
options:
  - text: Until the transaction commits, the label may not exist for other sessions, so the server refuses to let uncommitted data depend on it
    correct: true
  - Because ALTER TYPE takes an exclusive lock that blocks the SELECT
  - Because the label has no sort order until commit
  - Because the table must be rewritten first
explain: One practical consequence is that a migration which adds a label and then backfills rows with it needs two transactions.
```

```quiz
id: enum-remove-value
question: What does it take to remove a value from an enum type?
options:
  - text: Create a new type without it, move the column to the new type through text, drop the old type and rename the new one
    correct: true
  - ALTER TYPE ... DROP VALUE
  - Delete the row from pg_enum
  - Nothing; an unused label can simply be left alone, and that is the only option
explain: The swap rewrites the table and takes an exclusive lock, unlike adding a label. The cast through text is where a row holding the removed label fails.
```

```quiz
id: domain-not-expression
question: pg_typeof(id) is positive_int but pg_typeof(id + 1) is integer. What does that mean in practice?
options:
  - text: The domain constrains what the column can hold, not what expressions over it produce
    correct: true
  - The column is really an integer and the domain is only documentation
  - Arithmetic on a domain is an error that was silently ignored
  - The domain applies again when the result is stored anywhere
explain: A domain is checked on input to the type. It is not a way to make arithmetic safe, and it cannot see any column but VALUE.
```

```mistakes
- **Choosing an enum for a list that changes often.** Adding is cheap, removing is a table rewrite. A lookup table makes both an INSERT.
- **Adding a label and using it in the same transaction.** The server refuses; split the migration.
- **Expecting an enum to have a number.** There is no cast to integer; use array_position over enum_range.
- **Using text with a check constraint and then sorting it.** Text sorts alphabetically, so high comes before low.
- **Expecting a domain to constrain an expression.** The domain is lost the moment the value is used in arithmetic.
- **Writing a domain check that mentions another column.** A domain sees only VALUE; that rule belongs on the table.
- **Relying on a domain's NOT NULL to keep nulls out of a result.** An outer join can still produce one.
- **Adding a domain constraint on a large table during a deployment.** It scans every column of that type; add it NOT VALID and validate later.
- **Porting a MySQL enum as though it were a type.** There it is part of one column definition, and its labels have numbers.
```

## Practice

```task
id: enum-the-order-and-the-new-value
title: The order, and the new value
goal: |
  The button below empties the working folder and drops the type if it is there.

  Create an enum type `priority` with the labels `low`, `normal`, `high`, `urgent` in that order.

  - `labels.txt`: four lines, one per label in sort order, each pipe separated: the label and its sort number, from `pg_enum`.
  - `shape.txt`: one line, pipe separated, the stored size of one value, the `typtype` letter and the `typlen` of the type.
  - `sorted.txt`: one line, pipe separated, those four labels joined with commas sorted as the enum, and the same four sorted as text.
  - `added.txt`: five lines, one per label in sort order, each pipe separated, after adding a label `critical` immediately after `high`.
folder: /home/learner/lab/data-types/enum-order
setup: |
  mkdir -p /home/learner/lab/data-types/enum-order
  rm -f /home/learner/lab/data-types/enum-order/*.txt
  psql -q -c "DROP TYPE IF EXISTS priority CASCADE" 2>/dev/null || true
hints:
  - 'pg_enum holds one row per label, with enumtypid identifying the type and enumsortorder giving the position.'
  - 'Casting a value to text and sorting by that gives the alphabetical order instead of the declared one.'
  - 'ALTER TYPE takes AFTER or BEFORE to say where the new label belongs.'
checks:
  - name: Four labels, numbered as declared
    run: cd /home/learner/lab/data-types/enum-order && test -s labels.txt && cat labels.txt
    expect: |
      low|1
      normal|2
      high|3
      urgent|4
  - name: Four bytes and an e
    run: cd /home/learner/lab/data-types/enum-order && test -s shape.txt && cat shape.txt
    expect: "4|e|4"
  - name: The declared order against the alphabet
    run: cd /home/learner/lab/data-types/enum-order && test -s sorted.txt && cat sorted.txt
    expect: "low,normal,high,urgent|high,low,normal,urgent"
  - name: The new label lands between three and four
    run: cd /home/learner/lab/data-types/enum-order && test -s added.txt && cat added.txt
    expect: |
      low|1
      normal|2
      high|3
      critical|3.5
      urgent|4
solution: |
  cd ~/lab/data-types/enum-order
  psql -q -c "CREATE TYPE priority AS ENUM ('low','normal','high','urgent')"
  psql -tAc "SELECT enumlabel, enumsortorder FROM pg_enum WHERE enumtypid = 'priority'::regtype ORDER BY enumsortorder" > labels.txt
  psql -tAc "SELECT pg_column_size('low'::priority), typtype, typlen FROM pg_type WHERE typname = 'priority'" > shape.txt
  psql -tAc "SELECT string_agg(p::text, ',' ORDER BY p), string_agg(p::text, ',' ORDER BY p::text) FROM (VALUES ('urgent'::priority),('low'),('high'),('normal')) v(p)" > sorted.txt
  psql -q -c "ALTER TYPE priority ADD VALUE 'critical' AFTER 'high'"
  psql -tAc "SELECT enumlabel, enumsortorder FROM pg_enum WHERE enumtypid = 'priority'::regtype ORDER BY enumsortorder" > added.txt
  cat labels.txt shape.txt sorted.txt added.txt
```

```task
id: enum-the-label-that-has-to-go
title: The label that has to go
goal: |
  The button below empties a second folder and drops the table and types if they are there.

  Create an enum `priority` with `low`, `normal`, `high`, `urgent`, a table `tickets (id int, p priority NOT NULL)` holding `(1,'low')` and `(2,'urgent')`, and then remove the label `normal` from the type by swapping the type for a new one.

  - `txn.txt`: one line, the count of lines mentioning an unsafe use of a new value when a single psql invocation begins a transaction, adds the label `blocker`, selects it and commits.
  - `nodrop.txt`: one line, the count of lines saying that dropping an enum value is not implemented, from an attempt to drop `low`.
  - `after.txt`: one line, pipe separated, the range of the type after the swap and the number of rows still in `tickets`.
  - `inuse.txt`: one line, the count of lines saying other objects depend on the type, from an attempt to drop it while the column has it.
folder: /home/learner/lab/data-types/enum-swap
setup: |
  mkdir -p /home/learner/lab/data-types/enum-swap
  rm -f /home/learner/lab/data-types/enum-swap/*.txt
  psql -q -c "DROP TABLE IF EXISTS tickets CASCADE" -c "DROP TYPE IF EXISTS priority, priority2 CASCADE" 2>/dev/null || true
hints:
  - 'Redirect the standard error of psql into the pipeline with 2>&1 to count what it printed.'
  - 'The swap is four steps - create the new type, ALTER TABLE ... ALTER COLUMN p TYPE with a USING that goes through text, drop the old type, rename the new one.'
  - 'enum_range takes a typed null and returns an array of the labels.'
checks:
  - name: A new label cannot be used before it is committed
    run: cd /home/learner/lab/data-types/enum-swap && test -s txn.txt && cat txn.txt
    expect: "1"
  - name: There is no DROP VALUE
    run: cd /home/learner/lab/data-types/enum-swap && test -s nodrop.txt && cat nodrop.txt
    expect: "1"
  - name: The swapped type lost a label and the table kept its rows
    run: cd /home/learner/lab/data-types/enum-swap && test -s after.txt && cat after.txt
    expect: "{low,high,urgent}|2"
  - name: A type in use cannot be dropped
    run: cd /home/learner/lab/data-types/enum-swap && test -s inuse.txt && cat inuse.txt
    expect: "1"
solution: |
  cd ~/lab/data-types/enum-swap
  psql -q -c "CREATE TYPE priority AS ENUM ('low','normal','high','urgent')"
  psql -q -c "CREATE TABLE tickets (id int, p priority NOT NULL)" -c "INSERT INTO tickets VALUES (1,'low'),(2,'urgent')"
  psql -c "BEGIN; ALTER TYPE priority ADD VALUE 'blocker'; SELECT 'blocker'::priority; COMMIT" 2>&1 | grep -c 'unsafe use of new value' > txn.txt
  psql -c "ALTER TYPE priority DROP VALUE 'low'" 2>&1 | grep -c 'not implemented' > nodrop.txt
  psql -q -c "CREATE TYPE priority2 AS ENUM ('low','high','urgent')"
  psql -q -c "ALTER TABLE tickets ALTER COLUMN p TYPE priority2 USING p::text::priority2"
  psql -q -c "DROP TYPE priority" -c "ALTER TYPE priority2 RENAME TO priority"
  psql -tAc "SELECT enum_range(NULL::priority), (SELECT count(*) FROM tickets)" > after.txt
  psql -c "DROP TYPE priority" 2>&1 | grep -c 'other objects depend on it' > inuse.txt
  cat txn.txt nodrop.txt after.txt inuse.txt
```

```task
id: domain-the-rule-with-a-name
title: The rule with a name
goal: |
  The button below empties a third folder and drops the table and domains if they are there.

  Create a domain `positive_int` over `integer` that is `NOT NULL` and checks that the value is greater than zero, a domain `email` over `text` whose check is the regular expression used in this lesson, and a table `accounts (id positive_int, addr email)` holding one row of `(1,'a@b.co')`.

  - `types.txt`: two lines, one per domain in name order, each pipe separated: the name, the `typtype` letter, the base type and whether the type is marked not null.
  - `refusals.txt`: three lines, the counts of matching lines from three failing inserts: a negative id, an address of `nope`, and a null id. Count `violates check constraint` for the first two and `does not allow null values` for the third.
  - `constraints.txt`: two lines, one per constraint in name order, each pipe separated: the constraint name and its definition, for the constraints attached to `positive_int`.
  - `scan.txt`: one line, the count of lines saying a column contains values that violate the new constraint, from adding a constraint that the stored row fails. Insert a row of `(999,'a@b.co')` first, then add a check that the value is under 100.
folder: /home/learner/lab/data-types/domain-rules
setup: |
  mkdir -p /home/learner/lab/data-types/domain-rules
  rm -f /home/learner/lab/data-types/domain-rules/*.txt
  psql -q -c "DROP TABLE IF EXISTS accounts CASCADE" -c "DROP DOMAIN IF EXISTS positive_int, email CASCADE" 2>/dev/null || true
hints:
  - 'VALUE is the keyword standing for whatever is being checked, and it is the only thing a domain check can see.'
  - 'pg_constraint attaches a domain constraint through contypid rather than conrelid, and pg_get_constraintdef prints it.'
  - 'Adding a constraint scans every column of that type in every table, and names the column where it found a bad row.'
checks:
  - name: Two domains over two base types
    run: cd /home/learner/lab/data-types/domain-rules && test -s types.txt && cat types.txt
    expect: |
      email|d|text|f
      positive_int|d|integer|t
  - name: Three refusals, each naming the domain
    run: cd /home/learner/lab/data-types/domain-rules && test -s refusals.txt && cat refusals.txt
    expect: |
      1
      1
      1
  - name: The check and the not-null are both constraints
    run: cd /home/learner/lab/data-types/domain-rules && test -s constraints.txt && cat constraints.txt
    expect: |
      positive_int_check|CHECK ((VALUE > 0))
      positive_int_not_null|NOT NULL
  - name: A new constraint scans what is already stored
    run: cd /home/learner/lab/data-types/domain-rules && test -s scan.txt && cat scan.txt
    expect: "1"
solution: |
  cd ~/lab/data-types/domain-rules
  psql -q -c "CREATE DOMAIN positive_int AS integer NOT NULL CHECK (VALUE > 0)"
  psql -q -c "CREATE DOMAIN email AS text CHECK (VALUE ~ '^[^@]+@[^@]+[.][^@]+$')"
  psql -q -c "CREATE TABLE accounts (id positive_int, addr email)" -c "INSERT INTO accounts VALUES (1,'a@b.co')"
  psql -tAc "SELECT typname, typtype, typbasetype::regtype, typnotnull FROM pg_type WHERE typname IN ('positive_int','email') ORDER BY typname" > types.txt
  psql -c "INSERT INTO accounts VALUES (-1,'a@b.co')" 2>&1 | grep -c 'violates check constraint' > refusals.txt
  psql -c "INSERT INTO accounts VALUES (2,'nope')" 2>&1 | grep -c 'violates check constraint' >> refusals.txt
  psql -c "INSERT INTO accounts VALUES (NULL,'a@b.co')" 2>&1 | grep -c 'does not allow null values' >> refusals.txt
  psql -tAc "SELECT conname, pg_get_constraintdef(oid) FROM pg_constraint WHERE contypid = 'positive_int'::regtype ORDER BY conname" > constraints.txt
  psql -q -c "INSERT INTO accounts VALUES (999,'a@b.co')"
  psql -c "ALTER DOMAIN positive_int ADD CONSTRAINT under_100 CHECK (VALUE < 100)" 2>&1 | grep -c 'contains values that violate' > scan.txt
  cat types.txt refusals.txt constraints.txt scan.txt
```
