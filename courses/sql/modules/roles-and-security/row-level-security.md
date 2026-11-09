---
id: row-level-security
title: Row-level security
summary: Enable RLS with policies for select and write, and prove a role cannot see another tenant's rows.
minutes: 55
objectives:
  - Enable row-level security on a table and measure what a role sees before any policy exists
  - Write policies for select, insert, update and delete and read them back out of the catalog
  - Tell a USING expression from a WITH CHECK expression by the refusal each one produces
  - Name the four kinds of role that are not subject to a policy and the setting that asks to be exempt
  - Measure what a policy does not hide, from a unique-key refusal to the policy text itself
  - Build the same per-caller filtering in MySQL with a definer view, and say why SQLite has no version of it
---

Everything in the previous four lessons has been about tables. A role may read a
table or it may not, a role owns a table or it does not, a schema is reachable or
it is not. None of that machinery can express the thing an application most often
wants, which is that this role may read some of the rows of this table and not the
others.

Row-level security is the feature that expresses it. A policy is an expression
attached to a table, and when the table has row-level security enabled every
statement against it is rewritten to include that expression, so that the rows
which fail it are not refused but are simply not there. That last part is the
whole character of the feature and the reason it needs a lesson of its own: a
privilege failure is an error and a policy failure is an empty result, and an
empty result looks exactly like a table that has nothing in it.

This lesson builds the arrangement a multi-tenant application uses, takes it
apart to show which half of it is the boundary, and then spends a section on what
it does not cover, because the list is longer than most people expect and every
item on it has been somebody's incident.

## The lab

One cluster of its own on port 5999, a database called shop, and one table in it
with a tenant column. Everything in the lesson happens to this table.

```console runnable
$ psql -w -tAc "select current_setting('port') as port, current_database() as db"
5999|shop
```

Four columns, one of which decides who may see the row.

```console runnable
$ psql -w -c "select attname, format_type(atttypid, atttypmod) as type from pg_attribute where attrelid = 'orders'::regclass and attnum > 0 order by attnum"
 attname |     type      
---------+---------------
 id      | integer
 tenant  | text
 item    | text
 amount  | numeric(10,2)
(4 rows)
```

Five rows, three for one tenant and two for the other, with different totals so
that every later measurement says which rows it actually read.

```console runnable
$ psql -w -c "select tenant, count(*) as rows, sum(amount) as total from orders group by tenant order by tenant"
  tenant  | rows | total  
----------+------+--------
 tenant_a |    3 | 150.00
 tenant_b |    2 |  29.50
(2 rows)
```

Six roles. The first owns the table. Two stand in for tenants. One is a reporting
role that will be given a policy of its own. One has the attribute that makes
policies not apply, and the last is a superuser, which is the other way to be
exempt.

```console runnable
$ psql -w -c "select rolname, rolsuper, rolbypassrls, rolcanlogin from pg_roles where rolname in ('appown', 'tenant_a', 'tenant_b', 'reporter', 'exempt', 'super_r') order by rolname"
 rolname  | rolsuper | rolbypassrls | rolcanlogin 
----------+----------+--------------+-------------
 appown   | f        | f            | t
 exempt   | f        | t            | t
 reporter | f        | f            | t
 super_r  | t        | f            | t
 tenant_a | f        | f            | t
 tenant_b | f        | f            | t
(6 rows)
```

The table is owned by a role that is not a superuser, which matters because a
superuser cannot be used to test any of this, and row-level security is off, which
is the state every table is in until somebody turns it on.

```console runnable
$ psql -w -c "select relname, relowner::regrole::text as owner, relrowsecurity, relforcerowsecurity from pg_class where relname = 'orders'"
 relname | owner  | relrowsecurity | relforcerowsecurity 
---------+--------+----------------+---------------------
 orders  | appown | f              | f
(1 row)
```

Every role that is not the owner has been granted the four statements. This is the
point the lesson keeps returning to, so it is worth being clear about now: these
roles hold full privileges on the whole table, and the only thing that will keep
them apart is the policy.

```console runnable
$ psql -w -c "select grantee, string_agg(privilege_type, ', ' order by privilege_type) as privileges from information_schema.table_privileges where table_name = 'orders' group by grantee order by grantee"
 grantee  |                          privileges                           
----------+---------------------------------------------------------------
 appown   | DELETE, INSERT, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE
 exempt   | DELETE, INSERT, SELECT, TRUNCATE, UPDATE
 reporter | DELETE, INSERT, SELECT, TRUNCATE, UPDATE
 tenant_a | DELETE, INSERT, SELECT, TRUNCATE, UPDATE
 tenant_b | DELETE, INSERT, SELECT, TRUNCATE, UPDATE
(5 rows)
```

No policies yet.

```console runnable
$ psql -w -tAc "select count(*) as policies from pg_policy where polrelid = 'orders'::regclass"
0
```

The MySQL half of the lesson uses a table of the same shape on the course server,
with the two tenants named for the accounts that will read them.

```console runnable
$ mysql learner -t -e "select tenant, count(*) as n from rls_orders group by tenant order by tenant"
+--------+---+
| tenant | n |
+--------+---+
| rta    | 3 |
| rtb    | 2 |
+--------+---+
```

And a SQLite file with three rows in it, which will do for the one thing SQLite
can contribute.

```console runnable
$ sqlite3 lite/shop.db "select tenant, count(*) from orders group by tenant order by tenant;"
a|2
b|1
```
## Enabling it denies everything

Before anything is enabled, all three roles read the whole table, which is what
their privileges say they may do.

```console runnable
$ psql -w -U tenant_a -tAc "select count(*) from orders"
5
```

```console runnable
$ psql -w -U tenant_b -tAc "select count(*) from orders"
5
```

```console runnable
$ psql -w -U reporter -tAc "select count(*) from orders"
5
```

One statement turns the feature on for the table.

```console runnable
$ psql -w -U appown -c "alter table orders enable row level security"
ALTER TABLE
```

It is a flag on the table's catalog row, beside a second flag that is the subject
of a later section.

```console runnable
$ psql -w -tAc "select relrowsecurity, relforcerowsecurity from pg_class where oid = 'orders'::regclass"
t|f
```

And now the measurement that surprises everybody the first time.

```console runnable
$ psql -w -U tenant_a -tAc "select count(*) from orders"
0
```

Not an error. Zero. The role holds select on the table, the table has five rows in
it, and the count is zero, because enabling row-level security without writing a
policy means there is no expression that any row can satisfy, and the default is to
deny. A select returns the empty result rather than complaining.

```console runnable
$ psql -w -U tenant_a -c "select * from orders"
 id | tenant | item | amount 
----+--------+------+--------
(0 rows)
```

Four column headers and no rows, which is the shape of a table that exists and is
readable and happens to be empty. There is nothing in that output to tell the
reader that five rows were hidden, and nothing in a client library's response
either. An application that quietly returns an empty list to its user is the normal
symptom of row-level security enabled on a table whose policies were never written
or whose policies no longer match.

The owner still reads all five, which is a section of its own later.

```console runnable
$ psql -w -U appown -tAc "select count(*) from orders"
5
```

Writing is refused rather than ignored, which is the first asymmetry worth
learning.

```console runnable
$ psql -w -U tenant_a -c "insert into orders values (99, 'tenant_a', 'mug', 3.00)"
ERROR:  new row violates row-level security policy for table "orders"
```

An insert has to produce a row, and the row it produces has to be allowed, so when
nothing is allowed the statement fails and says so in those words. Remember this
message: it is the one you get for any write that a policy will not permit, and it
is deliberately the same message for several different causes.

An update and a delete behave like the select rather than like the insert.

```console runnable
$ psql -w -U tenant_a -c "update orders set amount = 1.00 where id = 1"
UPDATE 0
```

```console runnable
$ psql -w -U tenant_a -c "delete from orders where id = 1"
DELETE 0
```

Zero rows changed, no error. The statement found no rows to work on, because the
rows it would have worked on were filtered out before the update ran. This is the
rule for the rest of the lesson: a write that cannot find a row reports zero, and a
write that produces a disallowed row raises that error.
## The first policy

A policy has a name, a table, a list of statements it applies to, a list of roles
it applies to, and one or two expressions. The simplest useful one compares a
column against the current role.

```console runnable
$ psql -w -U appown -c "create policy own_rows on orders for select using (tenant = current_user)"
CREATE POLICY
```

The convenience view spells all of it out.

```console runnable
$ psql -w -c "select policyname, permissive, roles, cmd, qual, coalesce(with_check, 'null') as with_check from pg_policies where tablename = 'orders'"
 policyname | permissive |  roles   |  cmd   |          qual           | with_check 
------------+------------+----------+--------+-------------------------+------------
 own_rows   | PERMISSIVE | {public} | SELECT | (tenant = CURRENT_USER) | null
(1 row)
```

Permissive is the default and is the subject of a later section. The roles column
holding the pseudo-role that means everybody is also a default, so this policy
applies to every role in the cluster. The command is the one statement named. The
qual is the USING expression, written back in the server's own rendering with the
function spelled in upper case. And the with_check column is null because the
statement named select, which produces no rows and therefore needs no check.

The underlying catalog says the same thing in its own encoding, which is worth
seeing once because the single letters turn up in error messages and in dumps.

```console runnable
$ psql -w -tAc "select polname, polcmd::text, polpermissive, polroles::regrole[]::text from pg_policy where polrelid = 'orders'::regclass"
own_rows|r|t|{-}
```

The letter for select is the same r the privilege lists use, the permissive flag is
a boolean, and a policy that applies to everybody stores an array holding the oid
zero, which renders as a dash through the role cast exactly as it did for a grant
to everybody in the lesson on grant and revoke.

Now the same query by two different roles.

```console runnable
$ psql -w -U tenant_a -c "select id, tenant, item from orders order by id"
 id |  tenant  | item  
----+----------+-------
  1 | tenant_a | desk
  2 | tenant_a | lamp
  3 | tenant_a | chair
(3 rows)
```

```console runnable
$ psql -w -U tenant_b -c "select id, tenant, item from orders order by id"
 id |  tenant  | item  
----+----------+-------
  4 | tenant_b | cable
  5 | tenant_b | hub
(2 rows)
```

Three rows and two rows, from the same table, with the same privileges, from the
same text. The policy was evaluated with the session's current role substituted in,
so the expression means something different per session, and this is the whole
mechanism: an application's SQL does not mention the tenant, and each tenant's
connection reads its own rows.

The reporting role gets nothing, because the policy applies to it too and its name
matches no tenant.

```console runnable
$ psql -w -U reporter -tAc "select count(*) from orders"
0
```

A policy is a filter on the query rather than a check on the result, which the
plan shows directly, as the lesson in the module on [[explain-and-the-planner]]
would read it.

```console runnable
$ psql -w -U tenant_a -c "explain (costs off) select * from orders where id = 4"
               QUERY PLAN               
----------------------------------------
 Index Scan using orders_pkey on orders
   Index Cond: (id = 4)
   Filter: (tenant = CURRENT_USER)
(3 rows)
```

The expression is an ordinary Filter node on the scan, which means the planner
sees it, can use an index for the rest of the predicate, and applies the policy
after the index condition. The row with that identifier exists, the index found it,
and the filter removed it, so the count is zero rather than one.

```console runnable
$ psql -w -U tenant_a -tAc "select count(*) from orders where id = 4"
0
```

## A policy is a filter, not a privilege

The two mechanisms stack, and taking the privilege away shows which is which.

```console runnable
$ psql -w -U appown -c "revoke select on orders from tenant_a"
REVOKE
```

```console runnable
$ psql -w -U tenant_a -tAc "select count(*) from orders"
ERROR:  permission denied for table orders
```

Permission denied, naming the table, which is the message from the lesson on grant
and revoke and has nothing to do with policies. The privilege is checked first, and
only a statement that gets past it is rewritten with the policy. So a role needs
both: the privilege to touch the table at all, and a policy that admits the rows.
The refusal tells you which of the two is missing, because one is an error naming
the table and the other is an empty result.

```console runnable
$ psql -w -U appown -c "grant select on orders to tenant_a"
GRANT
```

```console runnable
$ psql -w -U tenant_a -tAc "select count(*) from orders"
3
```

## A policy for one role

The roles column defaults to everybody, and naming a role instead is how a
reporting account gets a view across tenants.

```console runnable
$ psql -w -U appown -c "create policy report_all on orders for select to reporter using (true)"
CREATE POLICY
```

```console runnable
$ psql -w -c "select policyname, roles, qual from pg_policies where tablename = 'orders' order by policyname"
 policyname |   roles    |          qual           
------------+------------+-------------------------
 own_rows   | {public}   | (tenant = CURRENT_USER)
 report_all | {reporter} | true
(2 rows)
```

Two policies on one table now, one applying to every role and one applying to a
single named role.

```console runnable
$ psql -w -U reporter -tAc "select count(*) from orders"
5
```

```console runnable
$ psql -w -U tenant_a -tAc "select count(*) from orders"
3
```

The reporting role reads everything and the tenant still reads its own three. The
policy that names a role is simply not consulted for a session whose role is not in
the list.

## Two policies are a union

When more than one permissive policy applies to a statement, the server ORs them
together. This is the part of the design that catches people, because adding a
policy can only ever widen what a role sees.

```console runnable
$ psql -w -U appown -c "create policy b_rows on orders for select using (tenant = 'tenant_b')"
CREATE POLICY
```

```console runnable
$ psql -w -U tenant_a -tAc "select count(*) from orders"
5
```

Five, for a role whose own policy admits three. The second policy admits the other
two, the two expressions are OR'd, and the role now reads the whole table. Nothing
was granted and nothing was altered about the first policy. If a tenant separation
is built out of permissive policies then every policy anybody adds to that table is
a potential hole, and the only safe reading of a table with several permissive
policies is the union of all of them.

```console runnable
$ psql -w -U appown -c "drop policy b_rows on orders"
DROP POLICY
```
## Writing needs its own policies

The select policy admits rows for reading and does nothing for writing, so the
insert is still refused.

```console runnable
$ psql -w -U tenant_a -c "insert into orders values (99, 'tenant_a', 'mug', 3.00)"
ERROR:  new row violates row-level security policy for table "orders"
```

A policy for insert carries a WITH CHECK expression rather than a USING one,
because an insert has no existing row to filter and does have a new row to approve.

```console runnable
$ psql -w -U appown -c "create policy own_insert on orders for insert with check (tenant = current_user)"
CREATE POLICY
```

```console runnable
$ psql -w -U tenant_a -c "insert into orders values (99, 'tenant_a', 'mug', 3.00)"
INSERT 0 1
```

```console runnable
$ psql -w -U tenant_a -c "insert into orders values (98, 'tenant_b', 'spy', 1.00)"
ERROR:  new row violates row-level security policy for table "orders"
```

The first insert produced a row the expression accepts and the second did not. That
is the whole of WITH CHECK: it is evaluated against the row the statement is about
to write, and a false result is the error rather than a silent skip, because there
is nothing to skip.

An update is the statement that needs both expressions, since it has an existing
row to find and a new row to approve.

```console runnable
$ psql -w -U appown -c "create policy own_update on orders for update using (tenant = current_user) with check (tenant = current_user)"
CREATE POLICY
```

```console runnable
$ psql -w -U tenant_a -c "update orders set amount = 4.00 where id = 99"
UPDATE 1
```

```console runnable
$ psql -w -U tenant_a -c "update orders set amount = 4.00 where id = 4"
UPDATE 0
```

```console runnable
$ psql -w -U tenant_a -c "update orders set tenant = 'tenant_b' where id = 99"
ERROR:  new row violates row-level security policy for table "orders"
```

Three readings and three different outcomes from one policy. The first updated a
row the USING expression admits. The second named a row the USING expression hides,
so the statement found no row and reported zero, with no error and no indication
that a row with that identifier exists. The third tried to move a row out of the
tenant it belongs to, which the WITH CHECK expression refuses, in the same words
the insert produced.

That is the rule for every write: USING decides which rows the statement may touch,
WITH CHECK decides what the rows are allowed to look like afterwards, and an update
is checked by both. If an update policy is written with only a USING expression
then the server uses it for both halves, which is usually what is wanted and is
worth writing out explicitly anyway so that the next reader does not have to know
the rule.

A delete needs only USING, for the same reason an insert needs only WITH CHECK.

```console runnable
$ psql -w -U appown -c "create policy own_delete on orders for delete using (tenant = current_user)"
CREATE POLICY
```

```console runnable
$ psql -w -U tenant_a -c "delete from orders where id = 4"
DELETE 0
```

```console runnable
$ psql -w -U tenant_a -c "delete from orders where id = 99"
DELETE 1
```

Zero for the invisible row and one for the visible one. A delete that reports zero
on a row you can see in another session is the normal way a policy announces
itself.

Four policies now, and reading the two expression columns side by side is the
clearest summary of the rule.

```console runnable
$ psql -w -c "select policyname, cmd, qual, coalesce(with_check, 'null') as with_check from pg_policies where tablename = 'orders' order by policyname"
 policyname |  cmd   |          qual           |       with_check        
------------+--------+-------------------------+-------------------------
 own_delete | DELETE | (tenant = CURRENT_USER) | null
 own_insert | INSERT |                         | (tenant = CURRENT_USER)
 own_rows   | SELECT | (tenant = CURRENT_USER) | null
 own_update | UPDATE | (tenant = CURRENT_USER) | (tenant = CURRENT_USER)
 report_all | SELECT | true                    | null
(5 rows)
```

The select and delete policies have a USING expression and no check, the insert
policy has a check and no USING, and the update policy has both.

## One policy for all four

Writing four policies that say the same thing is the common case, and the statement
that covers every command exists for exactly that.

```console runnable
$ psql -w -U appown -c "drop policy own_rows on orders"
DROP POLICY
```

```console runnable
$ psql -w -U appown -c "drop policy own_insert on orders"
DROP POLICY
```

```console runnable
$ psql -w -U appown -c "drop policy own_update on orders"
DROP POLICY
```

```console runnable
$ psql -w -U appown -c "drop policy own_delete on orders"
DROP POLICY
```

```console runnable
$ psql -w -U appown -c "create policy own_all on orders for all using (tenant = current_user) with check (tenant = current_user)"
CREATE POLICY
```

```console runnable
$ psql -w -tAc "select polname, polcmd::text from pg_policy where polrelid = 'orders'::regclass order by polname"
own_all|*
report_all|r
```

The letter for a policy that applies to every command is an asterisk rather than a
letter per statement, and one policy with both expressions now does the work of the
four. This is the form to reach for when the rule is the same for reading and
writing, which for a tenant column it almost always is. The thing to be careful
about is that an ALL policy's USING expression is also applied to the rows an
update may touch and its WITH CHECK to the rows an insert may produce, so a single
expression that is right for reading is not automatically right for writing: a
policy of USING true and WITH CHECK true on an ALL policy means every role may
write any row, which is not what anybody means by enabling the feature.
## RETURNING needs the row to be visible

A write that returns rows is doing both things at once, which produces a refusal
worth knowing about.

```console runnable
$ psql -w -U tenant_a -c "insert into orders values (97, 'tenant_a', 'pad', 2.00) returning id, tenant"
 id |  tenant  
----+----------
 97 | tenant_a
(1 row)

INSERT 0 1
```

A role may insert a row and read it back, because the policy admits it for both.
Now the same insert of a row that the WITH CHECK expression refuses.

```console runnable
$ psql -w -U tenant_a -c "insert into orders values (96, 'tenant_b', 'spy', 1.00) returning id"
ERROR:  new row violates row-level security policy for table "orders"
```

That is the WITH CHECK failing, as before. The interesting case is a table where
the check is wide and the read is narrow, which is what an audit table looks like:
anybody may append and only some roles may read.

```console runnable
$ psql -w -U appown -c "create policy any_insert on orders for insert with check (true)"
CREATE POLICY
```

```console runnable
$ psql -w -U tenant_a -c "insert into orders values (95, 'tenant_b', 'spy', 1.00)"
INSERT 0 1
```

```console runnable
$ psql -w -U tenant_a -c "insert into orders values (94, 'tenant_b', 'spy', 1.00) returning id"
ERROR:  new row violates row-level security policy for table "orders"
```

The same insert, twice, differing only in the clause at the end. Without RETURNING
it succeeded, because the insert policy admits it. With RETURNING it failed,
because returning a row means reading it, and the select policy does not admit it.
The message is the same sentence either way, which is the unhelpful part: a
statement that works in one application and fails in another after somebody added a
RETURNING clause produces an error that says nothing about reading.

```console runnable
$ psql -w -U appown -c "drop policy any_insert on orders"
DROP POLICY
```

```console runnable
$ psql -w -U appown -c "delete from orders where id in (95, 97)"
DELETE 2
```

## What a policy does not hide

A policy filters rows. Everything that is not a row stays visible, and the list is
long enough to be worth going through, because an arrangement chosen to keep
tenants from learning about each other leaks all of it.

The first is the one that reaches a real application. A tenant inserts a row whose
key collides with a row it cannot see.

```console runnable
$ psql -w -U tenant_a -c "insert into orders values (4, 'tenant_a', 'guess', 1.00)"
ERROR:  duplicate key value violates unique constraint "orders_pkey"
```

The row is admitted by the policy, the key is already taken by a row the policy
hides, and the unique index refuses it by name. The role has just learned that a
row with that identifier exists in a table it believes has three rows in it, and
there is no way to write a policy that prevents this, because the index is checked
after the policy and has to be: a unique index that skipped invisible rows would not
be unique. Any table whose primary key is guessable will leak the existence of its
rows this way, which is one of the better arguments for keys that are not
consecutive integers.

The second is that the policies themselves are readable.

```console runnable
$ psql -w -U tenant_a -c "select policyname, qual from pg_policies where tablename = 'orders' order by policyname"
 policyname |          qual           
------------+-------------------------
 own_all    | (tenant = CURRENT_USER)
 report_all | true
(2 rows)
```

The tenant can read the expression that filters it, out of a view every role may
query, which means the rule is not a secret and neither is the name of the column
it filters on. This is the same catalog openness the previous lesson measured for
tables and columns, and the same conclusion follows: the arrangement separates data
and does not separate the description of the data.

The third is reassuring rather than alarming. Bulk copy out respects the policy,
in both of its forms.

```console runnable
$ psql -w -U tenant_a -c "copy orders to stdout"
1	tenant_a	desk	90.00
2	tenant_a	lamp	15.00
3	tenant_a	chair	45.00
```

```console runnable
$ psql -w -U tenant_a -c "copy (select * from orders) to stdout"
1	tenant_a	desk	90.00
2	tenant_a	lamp	15.00
3	tenant_a	chair	45.00
```

Three rows either way. The table form was once refused outright on a table with
row-level security and now works and filters, which is worth knowing if you are
reading older advice that tells you to wrap it in a subquery.

The fourth is the one to be careful with, and it needs a table of its own because
it destroys the rows.

```console runnable
$ psql -w -U appown -c "create table copy_t as select * from orders"
SELECT 5
```

```console runnable
$ psql -w -U appown -c "alter table copy_t enable row level security"
ALTER TABLE
```

```console runnable
$ psql -w -U appown -c "create policy nothing on copy_t for select using (false)"
CREATE POLICY
```

```console runnable
$ psql -w -U appown -c "grant select, delete, truncate on copy_t to tenant_a"
GRANT
```

A table with five rows, a policy that admits nothing, and a role granted three
statements on it. The role sees no rows.

```console runnable
$ psql -w -U tenant_a -tAc "select count(*) from copy_t"
0
```

A delete removes none of them, because the USING expression hides them all.

```console runnable
$ psql -w -U tenant_a -c "delete from copy_t"
DELETE 0
```

And then this.

```console runnable
$ psql -w -U tenant_a -c "truncate copy_t"
TRUNCATE TABLE
```

```console runnable
$ psql -w -tAc "select count(*) from copy_t"
0
```

Every row gone, by a role that could not see a single one of them. Truncate is not
a row operation and is not rewritten with the policy: it is checked against the
truncate privilege and nothing else. A role that must not read a table's rows must
not hold truncate on it, and the same caution applies to anything else checked
against ownership rather than against rows, which the previous lesson listed. This
is the single sharpest edge in the feature.

```console runnable
$ psql -w -U appown -c "drop table copy_t"
DROP TABLE
```
## Four ways to not be subject to a policy

The owner has been reading all five rows throughout, which is the first of them.

```console runnable
$ psql -w -U appown -tAc "select count(*) from orders"
5
```

A table's owner is not subject to its policies, because a policy is a thing the
owner writes and the owner is assumed to be the one who decides. For a table owned
by the migration account this is almost always what is wanted, and for a table
owned by the application account it is the hole in the arrangement, because the
application connects as the owner and the policies do nothing.

The second flag on the catalog row is the answer.

```console runnable
$ psql -w -U appown -c "alter table orders force row level security"
ALTER TABLE
```

```console runnable
$ psql -w -tAc "select relrowsecurity, relforcerowsecurity from pg_class where oid = 'orders'::regclass"
t|t
```

```console runnable
$ psql -w -U appown -tAc "select count(*) from orders"
0
```

The owner now reads nothing, and its writes are checked as well.

```console runnable
$ psql -w -U appown -c "insert into orders values (93, 'tenant_a', 'late', 5.00)"
ERROR:  new row violates row-level security policy for table "orders"
```

That is forcing, and it is the setting to turn on for any table whose owner is also
the role the application connects as. It does not apply to a superuser.

The third is the role attribute.

```console runnable
$ psql -w -U appown -c "alter table orders no force row level security"
ALTER TABLE
```

```console runnable
$ psql -w -U exempt -tAc "select count(*) from orders"
5
```

A role with the bypass attribute is not subject to any policy on any table in the
cluster, forced or not, which makes it the right shape for a backup account or a
reporting account that must see everything, and a thing to grant carefully because
it is cluster-wide and per-table policies cannot narrow it.

The fourth is being a superuser, which bypasses this as it bypasses everything.

```console runnable
$ psql -w -U super_r -tAc "select count(*) from orders"
5
```

And then there is a setting that asks for the exemption rather than holding it.

```console runnable
$ psql -w -U tenant_a -c "set row_security = off" -tAc "select count(*) from orders"
SET
ERROR:  query would be affected by row-level security policy for table "orders"
```

A role that is not exempt gets an error rather than its rows, which is the correct
design: the setting is not a way to turn policies off but a way for a role that is
already exempt to say that it wants to know if it is relying on that. The error
names the table and is raised at planning time.

```console runnable
$ psql -w -U appown -c "set row_security = off" -tAc "select count(*) from orders"
SET
5
```

```console runnable
$ psql -w -U exempt -c "set row_security = off" -tAc "select count(*) from orders"
SET
5
```

The owner gets its rows because it was never subject to the policy, and the exempt
role gets its rows for the same reason. The use for the setting is in a dump or a
maintenance job that must either see everything or fail loudly rather than quietly
copy a filtered subset, which is exactly what a backup wants, and is why the
backup programs set it.

## A restrictive policy is an AND

Every policy so far has been permissive, which means it widens. The other kind
narrows.

```console runnable
$ psql -w -U appown -c "create policy not_cheap on orders as restrictive for all using (amount > 20)"
CREATE POLICY
```

```console runnable
$ psql -w -tAc "select polname, polpermissive from pg_policy where polrelid = 'orders'::regclass order by polname"
not_cheap|f
own_all|t
report_all|t
```

```console runnable
$ psql -w -U tenant_a -c "select id, amount from orders order by id"
 id | amount 
----+--------
  1 |  90.00
  3 |  45.00
(2 rows)
```

Two rows where the tenant policy admits three, because the restrictive policy is
AND'd with the result of OR-ing the permissive ones. The row with the small amount
passes the tenant test and fails the restrictive one, so it is gone.

```console runnable
$ psql -w -U reporter -c "select id, tenant, amount from orders order by id"
 id |  tenant  | amount 
----+----------+--------
  1 | tenant_a |  90.00
  3 | tenant_a |  45.00
  5 | tenant_b |  22.00
(3 rows)
```

And the reporting role, whose own policy admits everything, is narrowed too: three
rows out of five, one of which belongs to the other tenant. That is the property
that makes restrictive policies useful. A permissive policy can only be widened by
another permissive policy, so a rule that must hold whatever anybody else adds has
to be restrictive. The usual pattern is one restrictive policy expressing the
boundary that must never be crossed, and permissive policies above it expressing
who may see what inside it.

```console runnable
$ psql -w -U appown -c "drop policy not_cheap on orders"
DROP POLICY
```
## The arrangement an application actually uses

Comparing a column against the current role is the clearest way to show the
mechanism and the wrong way to build it, because an application behind a connection
pool does not connect as the tenant. It connects as one role and sets something per
transaction, and a policy can read that something.

```console runnable
$ psql -w -U appown -c "alter policy own_all on orders using (tenant = current_setting('app.tenant', true)) with check (tenant = current_setting('app.tenant', true))"
ALTER POLICY
```

```console runnable
$ psql -w -c "select policyname, qual from pg_policies where tablename = 'orders' and policyname = 'own_all'"
 policyname |                         qual                         
------------+------------------------------------------------------
 own_all    | (tenant = current_setting('app.tenant'::text, true))
(1 row)
```

The policy now compares the column against a session setting, with the second
argument asking for a null rather than an error when the setting has never been
set. With nothing set the policy admits nothing.

```console runnable
$ psql -w -U tenant_a -tAc "select count(*) from orders"
0
```

```console runnable
$ psql -w -U tenant_a -c "set app.tenant = 'tenant_a'" -tAc "select count(*) from orders"
SET
3
```

```console runnable
$ psql -w -U tenant_a -c "set app.tenant = 'tenant_b'" -tAc "select id, tenant from orders order by id"
SET
4|tenant_b
5|tenant_b
```

Three readings. Unset reads nothing, which is the right default: a connection that
forgot to say which tenant it is gets an empty table rather than everybody's rows.
Set to one tenant it reads that tenant. And set to the other tenant, by the same
role, it reads the other tenant's rows.

That last reading is the thing to understand about this pattern. The session
setting is set by the client, so the boundary is only as good as the client, and
any role that can run a statement can set it to anything. This arrangement
separates tenants from each other when the client is the application's own pooling
layer, as the module on [[from-application-code]] builds it, and separates nothing
at all when the client is the tenant. The two patterns are for two different
situations, and mixing them up is how a policy that reads a setting ends up on a
database that tenants connect to directly.

```console runnable
$ psql -w -U appown -c "alter policy own_all on orders using (tenant = current_user) with check (tenant = current_user)"
ALTER POLICY
```

## Renaming, dropping, and turning it off

A policy can be renamed, and the catalog is the only place the old name existed.

```console runnable
$ psql -w -U appown -c "alter policy own_all on orders rename to by_tenant"
ALTER POLICY
```

```console runnable
$ psql -w -tAc "select polname from pg_policy where polrelid = 'orders'::regclass order by polname"
by_tenant
report_all
```

```console runnable
$ psql -w -U appown -c "alter policy by_tenant on orders rename to own_all"
ALTER POLICY
```

Dropping one that does not exist is a notice or an error depending on the clause.

```console runnable
$ psql -w -U appown -c "drop policy if exists nosuch on orders"
NOTICE:  policy "nosuch" for relation "orders" does not exist, skipping
DROP POLICY
```

```console runnable
$ psql -w -U appown -c "drop policy nosuch on orders"
ERROR:  policy "nosuch" for table "orders" does not exist
```

A policy that names a role is a dependency on that role, which is the other half of
why the first lesson's role could not be dropped.

```console runnable
$ psql -w -c "drop role reporter"
ERROR:  role "reporter" cannot be dropped because some objects depend on it
DETAIL:  privileges for table orders
target of policy report_all on table orders
```

Two reasons in the detail, one for the privileges the role holds and one naming the
policy it is the target of. The privileges go away with the drop owned statement
from that lesson and the policy does not: a policy naming a role has to be dropped
or altered before the role can be.

And the feature can be turned off for a table without losing anything.

```console runnable
$ psql -w -U appown -c "alter table orders disable row level security"
ALTER TABLE
```

```console runnable
$ psql -w -U tenant_a -tAc "select count(*) from orders"
5
```

```console runnable
$ psql -w -tAc "select count(*) from pg_policy where polrelid = 'orders'::regclass"
2
```

Five rows for the tenant again, with both policies still sitting in the catalog
doing nothing. This is the pair of statements to know for an incident: turning it
off restores full access instantly and reversibly, and turning it back on restores
the policies exactly as they were.

```console runnable
$ psql -w -U appown -c "alter table orders enable row level security"
ALTER TABLE
```

```console runnable
$ psql -w -U tenant_a -tAc "select count(*) from orders"
3
```
## The same job in MySQL

MySQL has no row-level security. There are no policies, nothing to enable on a
table, and no way to attach an expression to a table that filters every statement
against it. What it has instead is the thing the previous lesson ended on, which is
a view that runs with the privileges of the account that created it, and the whole
of this section is about making that do the job.

The first thing to establish is which account a view's own statement thinks it is,
because the answer is not the obvious one.

```console runnable
$ mysql learner -e "create view rls_who as select current_user() as view_sees, user() as connected_as"
```

```console runnable
$ mysql learner -e "grant select on learner.rls_who to rta@localhost"
```

```console runnable
$ MYSQL_PWD=labpass mysql -t -h localhost -u rta learner -e "select * from rls_who"
+-------------------+---------------+
| view_sees         | connected_as  |
+-------------------+---------------+
| learner@localhost | rta@localhost |
+-------------------+---------------+
```

Two functions with almost the same name and different answers. The view ran with
the definer's privileges, so inside it the function that names the privilege-holding
account returns the definer rather than the reader. The other function returns the
account that actually connected, and it is not affected by the view's security
type.

That distinction is the entire trick. A view filtering on the first function
filters on its own creator and returns the same rows to everybody, which is a
silent bug rather than an error. A view filtering on the second one filters per
reader.

```console runnable
$ mysql learner -e "create view rls_mine as select id, tenant, item from rls_orders where tenant = substring_index(user(), '@', 1)"
```

```console runnable
$ mysql learner -e "grant select on learner.rls_mine to rta@localhost"
```

```console runnable
$ mysql learner -e "grant select on learner.rls_mine to rtb@localhost"
```

```console runnable
$ MYSQL_PWD=labpass mysql -t -h localhost -u rta learner -e "select * from rls_mine order by id"
+----+--------+-------+
| id | tenant | item  |
+----+--------+-------+
|  1 | rta    | desk  |
|  2 | rta    | lamp  |
|  3 | rta    | chair |
+----+--------+-------+
```

```console runnable
$ MYSQL_PWD=labpass mysql -t -h localhost -u rtb learner -e "select * from rls_mine order by id"
+----+--------+-------+
| id | tenant | item  |
+----+--------+-------+
|  4 | rtb    | cable |
|  5 | rtb    | hub   |
+----+--------+-------+
```

Three rows for one account and two for the other, from one view, by two accounts
that hold nothing whatever on the table underneath it.

```console runnable
$ MYSQL_PWD=labpass mysql -h localhost -u rta learner -e "select count(*) from rls_orders"
ERROR 1142 (42000) at line 1: SELECT command denied to user 'rta'@'localhost' for table 'rls_orders'
```

Refused by name, which is the point: the accounts have no access to the table and
reach exactly the rows the view's WHERE clause allows. That is the MySQL equivalent
of a select policy, and it is a reasonable one, with the differences being that it
is a separate object rather than a property of the table, that nothing stops
somebody also granting the table, and that every statement the application writes
has to name the view rather than the table.

The other security type exists and does not help here.

```console runnable
$ mysql learner -e "create sql security invoker view rls_inv as select id, tenant, item from rls_orders where tenant = substring_index(current_user(), '@', 1)"
```

```console runnable
$ mysql learner -e "grant select on learner.rls_inv to rta@localhost"
```

```console runnable
$ MYSQL_PWD=labpass mysql -h localhost -u rta learner -e "select * from rls_inv order by id"
ERROR 1356 (HY000) at line 1: View 'learner.rls_inv' references invalid table(s) or column(s) or function(s) or definer/invoker of view lack rights to use them
```

An invoker view's statement runs with the reader's privileges, so it needs the
reader to hold select on the base table, and the error is the vague four-cause one
from the previous lesson rather than anything about the table. Granting the table
makes it work, and an account that holds select on the base table does not need the
view. So the definer kind is the only one of the two that can be used for this, and
the point of the module on [[views]] about definer views carrying privileges across
is here a feature rather than a hazard.

The write half has an equivalent too, in the clause that makes a view refuse rows
that would not be visible through it.

```console runnable
$ mysql learner -e "create view rls_checked as select id, tenant, item, amount from rls_orders where tenant = 'rta' with check option"
```

```console runnable
$ mysql learner -e "grant select, insert on learner.rls_checked to rta@localhost"
```

```console runnable
$ MYSQL_PWD=labpass mysql -h localhost -u rta learner -e "insert into rls_checked values (20, 'rtb', 'spy', 1.00)"
ERROR 1369 (HY000) at line 1: CHECK OPTION failed 'learner.rls_checked'
```

```console runnable
$ MYSQL_PWD=labpass mysql -h localhost -u rta learner -e "insert into rls_checked values (21, 'rta', 'mug', 2.00)"
```

A row outside the view's WHERE clause is refused by name and a row inside it is
accepted, which is WITH CHECK in a different spelling. It is weaker than a policy
in one specific way: the condition is a fixed expression in the view, so a view
that admits one account's rows has to be one view per account, where a policy
comparing against a function is one expression for every account.

```console runnable
$ mysql learner -e "delete from rls_orders where id = 21"
```

The catalog records both properties on the view.

```console runnable
$ mysql learner -t -e "select table_name, definer, security_type, check_option from information_schema.views where table_schema = 'learner' order by table_name"
+-------------+-------------------+---------------+--------------+
| TABLE_NAME  | DEFINER           | SECURITY_TYPE | CHECK_OPTION |
+-------------+-------------------+---------------+--------------+
| rls_checked | learner@localhost | DEFINER       | CASCADED     |
| rls_inv     | learner@localhost | INVOKER       | NONE         |
| rls_mine    | learner@localhost | DEFINER       | NONE         |
| rls_who     | learner@localhost | DEFINER       | NONE         |
+-------------+-------------------+---------------+--------------+
```

And the metadata is privilege-filtered, as the previous lesson established, so an
account granted the views sees the views and nothing else.

```console runnable
$ MYSQL_PWD=labpass mysql -h localhost -u rta learner -e "select table_name from information_schema.tables where table_schema = 'learner' order by table_name"
TABLE_NAME
rls_checked
rls_inv
rls_mine
rls_who
```

The summary is that MySQL can do per-account row filtering, through definer views
on the connected-account function, and that the arrangement is a convention the
application has to follow rather than a property of the table. Nothing stops a
statement from naming the table, so the separation holds only because no account
was granted anything on it. Postgres puts the expression on the table, which means
it holds for every statement including the ones nobody thought of.

## And in SQLite

SQLite has views, and a view with a WHERE clause is a filtered view of a table.

```console runnable
$ sqlite3 lite/shop.db "create view mine as select id, item from orders where tenant = 'a';" "select count(*) from mine;" "select count(*) from orders;"
2
3
```

Two rows of three, which is as far as it goes, because the piece that makes a
policy a policy is missing.

```console runnable
$ sqlite3 lite/shop.db "select count(*) from pragma_function_list where name like '%user%';"
0
```

There is no function naming a current user, because there is no user. Nothing in
the file knows who opened it, so there is no expression that could filter per
caller, and a view's filter is therefore the same for every reader.

Nor is the view a restriction on anything.

```console runnable
$ sqlite3 lite/shop.db "select type, name from sqlite_master order by type, name;"
table|orders
view|mine
```

Both objects are in the one file and anybody who can open the file can read either
of them, so a reader confined to the view is a reader who has not been told about
the table. The boundary in SQLite is the file, as the first two lessons of this
module concluded, and the enforcement is its mode.

```console runnable
$ stat -c '%a %n' lite/shop.db
644 lite/shop.db
```

Which means the SQLite answer to the question this lesson is about is one file per
tenant, with the operating system deciding who may open which, and the cost being
that nothing can query across two tenants without a process that opens both files.

## What to remember

Enabling row-level security on a table with no policies denies every row to every
role but the owner, and denies them by returning nothing rather than by raising an
error.

A role needs both the privilege and a policy. The privilege is checked first and
its failure is an error naming the table; the policy is applied after and its
failure is an empty result.

A USING expression decides which existing rows a statement may see or touch. A WITH
CHECK expression decides what a row may look like after a write. A select and a
delete use the first, an insert uses the second, and an update uses both.

A write that cannot find a row reports zero rows affected with no error. A write
that would produce a disallowed row raises the row-level security error. Those two
outcomes are how you tell which expression refused you.

Permissive policies are OR'd together, so every permissive policy anybody adds can
only widen what a role reads. A rule that must hold regardless of what else is
added has to be restrictive, and restrictive policies are AND'd with the result.

A policy named for the ALL command applies its USING to reads and to the rows an
update may touch, and its WITH CHECK to the rows a write may produce.

RETURNING reads the row it returns, so a write that passes the write policy can
still fail on the select policy, with the same error text and no mention of
reading.

The table's owner is not subject to its policies unless the table is forced, a role
with the bypass attribute is never subject to them, and a superuser is never
subject to anything. Any application that connects as the table's owner needs
forcing turned on.

Setting row_security off does not disable policies: it asks to be told, with an
error, if any policy would have applied. Only a role that is already exempt gets
its rows.

A policy filters rows and nothing else. A unique index still refuses a key held by
an invisible row, the policy text is readable by every role, and a role holding
truncate can empty a table it cannot read a single row of.

Comparing a column against the current role is the shape to use when each tenant
connects as its own role. Comparing it against a session setting is the shape to
use behind a connection pool, and it is only a boundary if the client setting the
value is the application rather than the tenant.

Turning the feature off for a table leaves every policy in the catalog, so it is a
reversible switch during an incident rather than a change to undo afterwards.

MySQL has no policies and gets per-account filtering from a definer view that
filters on the connected-account function rather than the privilege-holding one,
which is a convention the application must follow rather than a property of the
table. SQLite has no caller to filter on at all, so the boundary there is one file
per tenant and its mode.
```quiz
id: rls-q1
question: A table has row-level security enabled and no policies. A role that holds select on it runs a count. What happens?
options:
  - text: It returns zero, with no error and nothing to say that any row was hidden
    correct: true
    explain: With the feature enabled and no policy, no row can satisfy any expression, so every row is filtered out. A select is not refused, it simply returns nothing, which is why this state looks like an empty table.
  - text: It returns every row, because policies only take effect once one exists
    why: Enabling the feature is what turns on the filtering. With no policy the default is to deny, not to allow.
  - text: It raises permission denied for the table
    why: That is the privilege refusal. The role holds the privilege here, so the statement runs and is filtered.
  - text: It raises an error saying the table has no policies
    why: There is no such error. The silence is the whole difficulty with this state.
```

```quiz
id: rls-q2
question: Which expression does an insert policy need, and what does a failure of it produce?
options:
  - text: WITH CHECK, and a failure is an error
    correct: true
    explain: An insert has no existing row to filter and does have a new row to approve, so it is checked by WITH CHECK. There is nothing to silently skip, so the refusal is an error naming the table.
  - text: USING, and a failure is zero rows inserted
    why: USING filters existing rows. An insert has none to filter, and an insert that inserted nothing silently would be worse than an error.
  - text: Both, because every write needs both
    why: Only an update needs both. An insert needs only the check and a delete needs only the filter.
  - text: USING, and a failure is an error
    why: The error is right but the expression is not. An insert policy written with USING is rejected at creation time.
```

```quiz
id: rls-q3
question: A table has one permissive policy admitting a role's own rows. Somebody adds a second permissive select policy admitting rows of another kind. What does the role now read?
options:
  - text: The union of the two, because permissive policies are OR'd together
    correct: true
    explain: Every permissive policy that applies to the statement is OR'd, so adding one can only widen what a role reads. A rule that must hold whatever else is added has to be a restrictive policy, which is AND'd instead.
  - text: Only its own rows, because the first policy still applies
    why: Both apply. The first policy is not a limit on the second.
  - text: Nothing, because the two expressions conflict
    why: There is no conflict detection. The expressions are combined, not compared.
  - text: Its own rows, intersected with the second policy's rows
    why: That is what a restrictive policy would do. Permissive is the default and it widens.
```

```quiz
id: rls-q4
question: A role has a policy that admits a row but its select privilege on the table has been revoked. What does a select return?
options:
  - text: An error naming the table, because the privilege is checked before the policy is applied
    correct: true
    explain: The two mechanisms stack in order. A statement that fails the privilege check never reaches the rewriting step, so the result is the ordinary permission denied message and the policy is irrelevant.
  - text: The rows the policy admits, because a policy grants access to them
    why: A policy never grants anything. It can only narrow what a privilege already allows.
  - text: Zero rows, like any other policy failure
    why: The empty result is what a policy failure looks like. A missing privilege is an error.
  - text: An error naming the policy
    why: No refusal in the feature names a policy. This one names the table.
```

```quiz
id: rls-q5
question: An insert passes the insert policy's WITH CHECK but the row it writes is not admitted by the select policy. What happens when the statement carries a RETURNING clause?
options:
  - text: It fails with the row-level security error, because returning a row means reading it
    correct: true
    explain: RETURNING is a read of the row just written, so the select policy applies to it. The error text is the same sentence a WITH CHECK failure produces, which makes this one hard to recognise.
  - text: It succeeds and returns the row, because the write was allowed
    why: The write was allowed. Reading the result is a separate thing and is subject to the select policy.
  - text: It succeeds and returns no rows
    why: RETURNING either returns the row or the statement fails. It is not filtered silently.
  - text: It fails with permission denied for the table
    why: That is the privilege refusal, and the privilege is not the problem here.
```

```quiz
id: rls-q6
question: A role holds select and truncate on a table whose policy admits none of its rows. What can it do?
options:
  - text: It reads nothing and can still empty the table, because truncate is not rewritten with the policy
    correct: true
    explain: Truncate is not a row operation. It is checked against the truncate privilege and nothing else, so a role that cannot see a single row can remove all of them. A role that must not read a table must not hold truncate on it.
  - text: Nothing at all, because the policy applies to every statement against the table
    why: It applies to the statements that work on rows. Truncate does not.
  - text: It reads nothing and a truncate reports zero rows removed
    why: Truncate does not report a row count and does not filter.
  - text: It reads nothing and a truncate raises the row-level security error
    why: There is no check to fail. The statement succeeds.
```

```quiz
id: rls-q7
question: An application connects as the role that owns the table. Policies are written and correct. What does the application see?
options:
  - text: Every row, until the table is forced, because a table's owner is not subject to its policies
    correct: true
    explain: The owner is exempt by default on the assumption that the owner is the one deciding the rules. Forcing the table is the statement that makes the owner subject to them too, and it is what any arrangement whose application connects as the owner needs.
  - text: Only the rows its policies admit, like any other role
    why: That is true for every role except the owner, a role with the bypass attribute, and a superuser.
  - text: Nothing, because the owner has no policy naming it
    why: A policy with no role list applies to everybody, and the owner is exempt regardless.
  - text: Every row, and there is no way to change that
    why: Forcing row-level security on the table changes exactly that.
```

```quiz
id: rls-q8
question: What does setting row_security to off do for a role that is not exempt from policies?
options:
  - text: It makes the next statement that would be filtered raise an error instead
    correct: true
    explain: The setting is a request to be told rather than a way to switch policies off. A role that is already exempt gets its rows, and a role that is not gets an error saying the query would be affected, which is what a backup wants rather than a quietly filtered copy.
  - text: It turns the policies off for that session
    why: No session setting can do that. Only the table's own switch and exemption do.
  - text: Nothing at all, because the setting is superuser-only
    why: Any role may set it. What differs is the result.
  - text: It raises an error at the time the setting is changed
    why: The setting itself is accepted. The error comes from the next statement that a policy would have affected.
```

```quiz
id: rls-q9
question: In MySQL, a definer view filters a table with a WHERE clause comparing a column against current_user(). What does each account read through it?
options:
  - text: The same rows, because in a definer view that function returns the definer rather than the reader
    correct: true
    explain: The view runs with the definer's privileges, and that function names the privilege-holding account, which is the definer. Filtering per reader needs the other function, the one that names the account that actually connected, which a definer view does not change.
  - text: Its own rows, because the function names the connected account
    why: That is the other function. This one returns the definer inside a definer view, which makes the filter the same for everybody.
  - text: Nothing, because the function is not allowed in a view definition
    why: It is allowed. It just does not mean what the author intended.
  - text: Its own rows, but only if it also holds select on the base table
    why: That is the invoker security type. A definer view needs no privilege on the base table at all.
```
```task
id: rls-tenants
title: One table and two tenants
folder: /home/learner/lab/rls-tenants
timeout: 300
setup: |
  d=/home/learner/lab/rls-tenants
  mkdir -p "$d"
  rm -f "$d"/*.txt
goal: |
  Build a cluster on port 6019 with a database called shop in it, holding a table called `orders` of three rows with a tenant column and two roles that can log in, and put a select policy on the table so that each role reads only its own rows. Then take one role's privilege away and record what it is told. Write four files:

  1. `policy.txt` -- the policy's name, whether it is permissive, the command it applies to and its USING expression, read from the convenience view, on one line separated by pipes
  2. `tenant-a.txt` -- the identifier and item of every row the first tenant role reads, one row per line separated by a pipe
  3. `tenant-b.txt` -- the same for the second tenant role
  4. `denied.txt` -- what the first role is told once its select privilege on the table has been revoked
hints:
  - 'The table has to be created by a role that is not one of its readers, so create it as learner and grant select on it to the two tenant roles.'
  - 'One statement enables the feature on the table and a second creates the policy. Enabling it without the policy denies every row to both roles.'
  - 'The policy expression compares the tenant column against current_user, which is evaluated per session rather than at the time the policy is created.'
  - 'Read the policy out of pg_policies rather than pg_policy, with unaligned tuples-only output so the line carries no padding.'
solution: |
  cd /home/learner/lab/rls-tenants
  rm -f policy.txt tenant-a.txt tenant-b.txt denied.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "port = 6019" "unix_socket_directories = '/home/learner/lab/rls-tenants'" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  export PGHOST=/home/learner/lab/rls-tenants
  export PGPORT=6019
  export PGDATABASE=postgres
  timeout 90 sh -c 'until psql -w -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -c "create database shop"
  export PGDATABASE=shop
  psql -w -q -c "create role ta login"
  psql -w -q -c "create role tb login"
  psql -w -q -c "create table orders (id int primary key, tenant text not null, item text not null)"
  psql -w -q -c "insert into orders values (1, 'ta', 'desk'), (2, 'ta', 'lamp'), (3, 'tb', 'cable')"
  psql -w -q -c "grant select on orders to ta, tb"
  psql -w -q -c "alter table orders enable row level security"
  psql -w -q -c "create policy own_rows on orders for select using (tenant = current_user)"
  psql -w -q -A -t -c "select policyname, permissive, cmd, qual from pg_policies where tablename = 'orders'" > policy.txt
  psql -w -q -A -t -U ta -c "select id, item from orders order by id" > tenant-a.txt
  psql -w -q -A -t -U tb -c "select id, item from orders order by id" > tenant-b.txt
  psql -w -q -c "revoke select on orders from ta"
  psql -w -q -A -t -U ta -c "select count(*) from orders" > denied.txt 2>&1
  pg_ctl -D p -m fast stop
checks:
  - name: "the policy as the catalog has it"
    run: cd /home/learner/lab/rls-tenants && test -s policy.txt && cat policy.txt
    expect: |
      own_rows|PERMISSIVE|SELECT|(tenant = CURRENT_USER)
  - name: "one tenant's rows"
    run: cd /home/learner/lab/rls-tenants && test -s tenant-a.txt && cat tenant-a.txt
    expect: |
      1|desk
      2|lamp
  - name: "and the other tenant's"
    run: cd /home/learner/lab/rls-tenants && test -s tenant-b.txt && cat tenant-b.txt
    expect: |
      3|cable
  - name: "the privilege is still checked first"
    run: cd /home/learner/lab/rls-tenants && test -s denied.txt && cat denied.txt
    match: ERROR.*permission denied for table orders
```

```task
id: rls-writes
title: The two expressions and the three outcomes
folder: /home/learner/lab/rls-writes
timeout: 300
setup: |
  d=/home/learner/lab/rls-writes
  mkdir -p "$d"
  rm -f "$d"/*.txt
goal: |
  Build a cluster on port 6020 with the same table of three rows and one tenant role, and write the four policies that role needs, each with the expression its command requires. Then produce the three different things a write can do while a policy is in force. Write four files:

  1. `policies.txt` -- one line per policy in name order, with its command, its USING expression and its WITH CHECK expression separated by pipes, and the word null where an expression is absent
  2. `accepted.txt` -- the command tag of an insert of a row the policy admits
  3. `refused.txt` -- what an update that would move one of the role's own rows to the other tenant is told
  4. `zero.txt` -- the command tag of an update that names a row the policy hides
hints:
  - 'Four policies are needed in all, one per command, because the select policy is what lets the role find its own rows in the first place.'
  - 'An insert policy takes WITH CHECK and no USING, a delete policy takes USING and no check, and an update policy takes both.'
  - 'The update that is refused changes the tenant column of a row the role owns. The one that reports zero names the row belonging to the other tenant.'
  - 'Wrap both expression columns in coalesce so that an absent expression prints the word null rather than an empty field.'
solution: |
  cd /home/learner/lab/rls-writes
  rm -f policies.txt accepted.txt refused.txt zero.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "port = 6020" "unix_socket_directories = '/home/learner/lab/rls-writes'" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  export PGHOST=/home/learner/lab/rls-writes
  export PGPORT=6020
  export PGDATABASE=postgres
  timeout 90 sh -c 'until psql -w -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -c "create database shop"
  export PGDATABASE=shop
  psql -w -q -c "create role ta login"
  psql -w -q -c "create table orders (id int primary key, tenant text not null, item text not null)"
  psql -w -q -c "insert into orders values (1, 'ta', 'desk'), (2, 'ta', 'lamp'), (3, 'tb', 'cable')"
  psql -w -q -c "grant select, insert, update, delete on orders to ta"
  psql -w -q -c "alter table orders enable row level security"
  psql -w -q -c "create policy own_rows on orders for select using (tenant = current_user)"
  psql -w -q -c "create policy own_insert on orders for insert with check (tenant = current_user)"
  psql -w -q -c "create policy own_update on orders for update using (tenant = current_user) with check (tenant = current_user)"
  psql -w -q -c "create policy own_delete on orders for delete using (tenant = current_user)"
  psql -w -q -A -t -c "select policyname, cmd, coalesce(qual, 'null'), coalesce(with_check, 'null') from pg_policies where tablename = 'orders' order by policyname" > policies.txt
  psql -w -U ta -c "insert into orders values (4, 'ta', 'mug')" > accepted.txt 2>&1
  psql -w -U ta -c "update orders set tenant = 'tb' where id = 4" > refused.txt 2>&1
  psql -w -U ta -c "update orders set item = 'other' where id = 3" > zero.txt 2>&1
  pg_ctl -D p -m fast stop
checks:
  - name: "four policies and their expressions"
    run: cd /home/learner/lab/rls-writes && test -s policies.txt && cat policies.txt
    expect: |
      own_delete|DELETE|(tenant = CURRENT_USER)|null
      own_insert|INSERT|null|(tenant = CURRENT_USER)
      own_rows|SELECT|(tenant = CURRENT_USER)|null
      own_update|UPDATE|(tenant = CURRENT_USER)|(tenant = CURRENT_USER)
  - name: "a row the check admits"
    run: cd /home/learner/lab/rls-writes && test -s accepted.txt && cat accepted.txt
    match: INSERT 0 1
  - name: "and one it does not"
    run: cd /home/learner/lab/rls-writes && test -s refused.txt && cat refused.txt
    match: ERROR.*new row violates row-level security policy for table "orders"
  - name: "a row the filter hides"
    run: cd /home/learner/lab/rls-writes && test -s zero.txt && cat zero.txt
    match: UPDATE 0
```

```task
id: rls-exempt
title: The roles a policy does not apply to
folder: /home/learner/lab/rls-exempt
timeout: 300
setup: |
  d=/home/learner/lab/rls-exempt
  mkdir -p "$d"
  rm -f "$d"/*.txt
  mysql learner -e "drop view if exists ex_mine"
  mysql learner -e "drop table if exists ex_orders"
  mysql learner -e "drop user if exists exa@localhost"
goal: |
  Build a cluster on port 6021 with a table called `orders` of three rows owned by a role that is not a superuser, a policy on it that admits nothing, a role holding the attribute that bypasses policies and a role without it. Measure who is subject to the policy and who is not, then build the MySQL equivalent of a per-account filter on the course server. Write four files:

  1. `owner.txt` -- the owner's count of the table on two lines, the first taken before the table is forced and the second after
  2. `exempt.txt` -- the count read by the role holding the bypass attribute
  3. `asked.txt` -- what a role with no exemption is told when it sets row_security off and then reads the table
  4. `mysql-view.txt` -- the rows one MySQL account reads through a definer view that filters on the connected account, the account holding nothing on the table underneath it, one row per line as identifier and item separated by a tab
hints:
  - 'The owning role needs CREATE on the public schema before it can create a table there, which has been true since version 15.'
  - 'A policy of USING false admits nothing, which makes the difference between a subject role and an exempt one a difference between zero and three.'
  - 'Forcing the table is one statement and is what makes the owner subject to its own policies. The attribute that bypasses them is set on the role instead.'
  - 'For the MySQL half, filter on the function naming the account that connected rather than the one naming the privilege holder, and grant the account the view and nothing else.'
solution: |
  cd /home/learner/lab/rls-exempt
  rm -f owner.txt exempt.txt asked.txt mysql-view.txt p.log
  if [ -f p/postmaster.pid ]; then pg_ctl -D p -m immediate stop; fi
  rm -rf p
  initdb -D p -U learner --locale=C --encoding=UTF8 --no-sync > /dev/null
  printf '%s\n' "log_line_prefix = ''" "autovacuum = off" "port = 6021" "unix_socket_directories = '/home/learner/lab/rls-exempt'" >> p/postgresql.conf
  pg_ctl -D p -l p.log start
  export PGHOST=/home/learner/lab/rls-exempt
  export PGPORT=6021
  export PGDATABASE=postgres
  timeout 90 sh -c 'until psql -w -c "select 1" > /dev/null 2>&1; do sleep 1; done'
  psql -w -q -c "create database shop"
  export PGDATABASE=shop
  psql -w -q -c "create role own1 login"
  psql -w -q -c "create role plain1 login"
  psql -w -q -c "create role free1 login bypassrls"
  psql -w -q -c "grant create on schema public to own1"
  psql -w -q -U own1 -c "create table orders (id int primary key, tenant text not null, item text not null)"
  psql -w -q -U own1 -c "insert into orders values (1, 'ta', 'desk'), (2, 'ta', 'lamp'), (3, 'tb', 'cable')"
  psql -w -q -U own1 -c "grant select on orders to plain1, free1"
  psql -w -q -U own1 -c "alter table orders enable row level security"
  psql -w -q -U own1 -c "create policy nothing on orders for select using (false)"
  psql -w -q -A -t -U own1 -c "select count(*) from orders" > owner.txt
  psql -w -q -U own1 -c "alter table orders force row level security"
  psql -w -q -A -t -U own1 -c "select count(*) from orders" >> owner.txt
  psql -w -q -A -t -U free1 -c "select count(*) from orders" > exempt.txt
  psql -w -q -A -t -U plain1 -c "set row_security = off" -c "select count(*) from orders" > asked.txt 2>&1
  mysql learner -e "create table ex_orders (id int primary key, tenant varchar(20) not null, item varchar(20) not null)"
  mysql learner -e "insert into ex_orders values (1, 'exa', 'desk'), (2, 'exa', 'lamp'), (3, 'exb', 'cable')"
  mysql learner -e "create user exa@localhost identified by 'labpass'"
  mysql learner -e "create view ex_mine as select id, item from ex_orders where tenant = substring_index(user(), '@', 1)"
  mysql learner -e "grant select on learner.ex_mine to exa@localhost"
  MYSQL_PWD=labpass mysql -N -B -h localhost -u exa learner -e "select id, item from ex_mine order by id" > mysql-view.txt
  pg_ctl -D p -m fast stop
checks:
  - name: "the owner before and after forcing"
    run: cd /home/learner/lab/rls-exempt && test -s owner.txt && cat owner.txt
    expect: |
      3
      0
  - name: "the role that bypasses policies"
    run: cd /home/learner/lab/rls-exempt && test -s exempt.txt && cat exempt.txt
    expect: |
      3
  - name: "and the one that asked to be told"
    run: cd /home/learner/lab/rls-exempt && test -s asked.txt && cat asked.txt
    match: ERROR.*query would be affected by row-level security policy for table "orders"
  - name: "one account through a definer view"
    run: cd /home/learner/lab/rls-exempt && test -s mysql-view.txt && cat mysql-view.txt
    expect: |
      1	desk
      2	lamp
```
