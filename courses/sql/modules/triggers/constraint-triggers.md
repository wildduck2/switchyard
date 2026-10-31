---
id: constraint-triggers
title: "Constraint triggers"
summary: "Enforce a rule across rows at commit time with a deferred constraint trigger, and provoke its error."
minutes: 45
objectives:
  - "Read why a check constraint cannot state a rule about more than one row"
  - "Create a deferred constraint trigger and read the two catalogue rows it makes"
  - "Prove that a deferred trigger runs at commit and an ordinary one at the end of the statement"
  - "Defer and undefer a constraint for one transaction with SET CONSTRAINTS"
  - "Name what the feature costs, and what the other two engines offer instead"
---

Every trigger in this module so far has run as part of a statement. A
constraint trigger can run later than that. It can be told to wait until the
transaction commits, and then run with every statement of the transaction
already applied, which is the only way to enforce a rule that no single row and
no single statement can satisfy on its own.

That one difference is the whole lesson. Everything else about a constraint
trigger is an after row trigger: same function, same row variables, same order.
Take the deferral away and you have written an ordinary trigger with a second
catalogue row beside it.

The lab is the course database with a table of two accounts that sum to zero, a
team and its one member, a view, a partitioned table, and every trigger function
body in a file under the home directory so it can be read before it is created.
The course MySQL server and a SQLite file are here for the two comparisons, and
this time they split: MySQL has neither half of the feature, and SQLite has the
declarative half without the code.

## What a check constraint cannot say

Start with the rule you cannot write. Two accounts that must sum to zero is a
rule about the table rather than about a row, and a check constraint is given
one row.

```console runnable
$ psql -c "alter table ct_acct add constraint ct_zero_sum check ((select sum(balance) from ct_acct) = 0)" 2>&1; echo "exit $?"
ERROR:  cannot use subquery in check constraint
exit 1
```

```console runnable
$ psql -c "alter table ct_team add constraint ct_has_members check ((select count(*) from ct_member m where m.team_id = id) > 0)" 2>&1; echo "exit $?"
ERROR:  cannot use subquery in check constraint
exit 1
```

The same refusal twice, in five words. A check constraint is an expression over
the row being written, and the moment the expression has to look at another row
it is not an expression over the row any more. There is no form of the statement
that allows it and no setting that relaxes it, which is worth knowing before you
go looking.

A foreign key does look at two tables, and it is the one cross table rule the
language states declaratively. The module on [[constraints]] built them; here is
what one looks like from the catalogue side, because the rest of this lesson is
about the machinery underneath it.

```console runnable
$ psql -tA -F '|' -c "select conname, contype, condeferrable, condeferred from pg_constraint where conrelid = 'ct_member'::regclass order by 1"
ct_member_id_not_null|n|f|f
ct_member_pkey|p|f|f
ct_member_team_id_fkey|f|f|f
```

Three rows for three constraints, and the letter in the second column is the
kind: **n** for the not null constraint, **p** for the primary key, **f** for the
foreign key. There is a fourth letter, and it is the subject of this lesson.

The function is an ordinary trigger function of the kind the module on
[[functions-and-procedures]] built. It raises when the table as a whole is wrong,
and the error code it raises with is the one the server uses for its own
integrity failures.

```console runnable
$ cat bal.sql
create function ct_balance() returns trigger language plpgsql as $$
declare
  total numeric;
begin
  select sum(balance) into total from ct_acct;
  if total <> 0 then
    raise exception 'the accounts do not balance: %', total
      using errcode = 'integrity_constraint_violation';
  end if;
  return null;
end;
$$;
```

## The two catalogue rows

Creating one takes a different statement from the one the module has been using,
with the word **constraint** in it.

```console runnable
$ psql -c "create constraint trigger ct_t1 after insert or update or delete on ct_acct for each row execute function ct_balance()"
CREATE TRIGGER
```

```console runnable
$ psql -tA -F '|' -c "select tgname, tgtype, tgtype & 1 as row_bit, tgtype & 2 as before_bit, tgconstraint <> 0 as has_a_constraint, tgdeferrable, tginitdeferred, tgenabled from pg_trigger where tgname = 'ct_t1'"
ct_t1|29|1|0|t|f|f|O
```

Read that row against the row triggers from the module's first lesson. The type
column is twenty nine, which is the row bit and the three event bits, exactly as
it would be for a plain after row trigger. The row bit is one and the before bit
is zero, because there is nothing else a constraint trigger may be. What is new
is the fourth column: this trigger has a constraint.

```console runnable
$ psql -tA -F '|' -c "select conname, contype, condeferrable, condeferred, conrelid::regclass::text as on_table from pg_constraint where conname = 'ct_t1'"
ct_t1|t|f|f|ct_acct
```

That is the fourth letter. **t** is a constraint whose enforcement is a trigger,
and this row is the other half of the object you just created: one statement, two
catalogue rows, one in `pg_trigger` and one in `pg_constraint`, with the same
name. The two columns after it are the deferral, and both say no, which is the
default.

```console runnable
$ psql -tA -c "select pg_get_triggerdef(oid) from pg_trigger where tgname = 'ct_t1'"
CREATE CONSTRAINT TRIGGER ct_t1 AFTER INSERT OR DELETE OR UPDATE ON public.ct_acct NOT DEFERRABLE INITIALLY IMMEDIATE FOR EACH ROW EXECUTE FUNCTION ct_balance()
```

The server prints the deferral it recorded whether you wrote it or not, so a
constraint trigger created without thinking about deferral is spelled out as NOT
DEFERRABLE INITIALLY IMMEDIATE. That is the shape to recognise in somebody
else's dump, because it is a constraint trigger that is not doing the one thing a
constraint trigger is for.

Dropping the trigger takes the constraint with it.

```console runnable
$ psql -q -c "drop trigger ct_t1 on ct_acct"
```

```console runnable
$ psql -tA -c "select count(*) as constraints_left from pg_constraint where conname = 'ct_t1'"
0
```

Now the one that waits.

```console runnable
$ psql -c "create constraint trigger ct_t2 after insert or update or delete on ct_acct deferrable initially deferred for each row execute function ct_balance()"
CREATE TRIGGER
```

```console runnable
$ psql -tA -F '|' -c "select tgname, tgtype, tgdeferrable, tginitdeferred from pg_trigger where tgname = 'ct_t2'"
ct_t2|29|t|t
```

```console runnable
$ psql -tA -F '|' -c "select conname, contype, condeferrable, condeferred from pg_constraint where conname = 'ct_t2'"
ct_t2|t|t|t
```

```console runnable
$ psql -tA -c "select pg_get_triggerdef(oid) from pg_trigger where tgname = 'ct_t2'"
CREATE CONSTRAINT TRIGGER ct_t2 AFTER INSERT OR DELETE OR UPDATE ON public.ct_acct DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION ct_balance()
```

Two booleans, two questions. **Deferrable** is whether this constraint may be
deferred at all, and it is fixed at creation. **Initially deferred** is whether
it starts each transaction deferred, and a transaction may change its mind. A
constraint trigger that is not deferrable cannot be deferred by anybody; one
that is deferrable but not initially deferred is immediate until somebody says
otherwise.

Before going further, look at what the standard view says about all this.

```console runnable
$ psql -tA -F '|' -c "select constraint_name, constraint_type, is_deferrable, initially_deferred from information_schema.table_constraints where table_name = 'ct_acct' order by 1"
ct_acct_balance_not_null|CHECK|NO|NO
ct_acct_id_not_null|CHECK|NO|NO
ct_acct_pkey|PRIMARY KEY|NO|NO
```

The constraint is not there. The standard has no notion of a constraint whose
enforcement is a trigger, so `table_constraints` lists the not null constraints
and the primary key and stops. The deferral columns it does have say NO for
everything, which is correct and unhelpful.

```console runnable
$ psql -tA -c "select count(*) as in_the_trigger_view from information_schema.triggers where trigger_name = 'ct_t2'"
3
```

The trigger half is visible, three times, because that view has one row per
event and this trigger covers three. The client's own listing is the one that
tells you the truth in one line.

```console runnable
$ psql -c "\d ct_acct"
               Table "public.ct_acct"
 Column  |  Type   | Collation | Nullable | Default 
---------+---------+-----------+----------+---------
 id      | integer |           | not null | 
 owner   | text    |           |          | 
 balance | numeric |           | not null | 
Indexes:
    "ct_acct_pkey" PRIMARY KEY, btree (id)
Triggers:
    ct_t2 AFTER INSERT OR DELETE OR UPDATE ON ct_acct DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION ct_balance()
```

## The grammar is the restriction

An INSTEAD OF trigger is refused in six places by the server. A constraint
trigger is refused in four places by the grammar, which is a different thing and
a better one, because a syntax error arrives before anything has happened.

```console runnable
$ psql -c "create constraint trigger ct_bad1 after insert on ct_acct for each statement execute function ct_balance()" 2>&1; echo "exit $?"
ERROR:  syntax error at or near "statement"
LINE 1: ... trigger ct_bad1 after insert on ct_acct for each statement ...
                                                             ^
exit 1
```

```console runnable
$ psql -c "create constraint trigger ct_bad2 before insert on ct_acct for each row execute function ct_balance()" 2>&1; echo "exit $?"
ERROR:  syntax error at or near "before"
LINE 1: create constraint trigger ct_bad2 before insert on ct_acct f...
                                          ^
exit 1
```

```console runnable
$ psql -c "create constraint trigger ct_bad3 instead of insert on ct_v for each row execute function ct_balance()" 2>&1; echo "exit $?"
ERROR:  syntax error at or near "instead"
LINE 1: create constraint trigger ct_bad3 instead of insert on ct_v ...
                                          ^
exit 1
```

```console runnable
$ psql -c "create constraint trigger ct_bad4 after insert on ct_acct referencing new table as n for each row execute function ct_balance()" 2>&1; echo "exit $?"
ERROR:  syntax error at or near "referencing"
LINE 1: ...onstraint trigger ct_bad4 after insert on ct_acct referencin...
                                                             ^
exit 1
```

Statement level, the before timing, the INSTEAD OF timing and a transition
table: all four are syntax errors rather than refusals, with a caret under the
word. The statement that creates a constraint trigger has no slot for any of
them. AFTER and FOR EACH ROW are not defaults here, they are the only spelling.

The remaining two refusals are the ordinary ones, met from the other side in the
module's earlier lessons.

```console runnable
$ psql -c "create constraint trigger ct_bad5 after insert on ct_v for each row execute function ct_balance()" 2>&1; echo "exit $?"
ERROR:  "ct_v" is a view
DETAIL:  Views cannot have row-level BEFORE or AFTER triggers.
exit 1
```

```console runnable
$ psql -c "create constraint trigger ct_bad6 after truncate on ct_acct for each row execute function ct_balance()" 2>&1; echo "exit $?"
ERROR:  TRUNCATE FOR EACH ROW triggers are not supported
exit 1
```

A view cannot have a row level after trigger at all, so it cannot have a
constraint trigger, and a truncate does not touch rows, so there is nothing for a
row level trigger to fire on.

## When it actually runs

This is the section the lesson exists for. The function reports the row it was
handed and then counts the table, which is enough to say when it ran.

```console runnable
$ cat state.sql
create function ct_state() returns trigger language plpgsql as $$
begin
  raise notice 'row % arrived holding %, and the table now holds % rows summing to %',
    new.id, new.balance,
    (select count(*) from ct_acct),
    (select coalesce(sum(balance), 0) from ct_acct);
  return null;
end;
$$;
```

Two statements in one transaction, each inserting one row, with the trigger
deferred.

```console runnable
$ psql -q -c "drop trigger ct_t2 on ct_acct"
```

```console runnable
$ psql -q -c "create constraint trigger ct_deferred after insert on ct_acct deferrable initially deferred for each row execute function ct_state()"
```

```console runnable
$ psql -q -c "begin; insert into ct_acct values (3, 'cy', 50); insert into ct_acct values (4, 'di', -50); commit" 2>&1
NOTICE:  row 3 arrived holding 50, and the table now holds 4 rows summing to 0
NOTICE:  row 4 arrived holding -50, and the table now holds 4 rows summing to 0
```

```console runnable
$ psql -tA -F '|' -c "select count(*) as rows, sum(balance) as total from ct_acct"
4|0
```

Both calls say the table holds four rows. Both of them ran after both statements
had been applied, which is to say at commit. The first call did not happen at the
end of the first statement, because at the end of the first statement the table
held three rows.

Now the same trigger without the deferral.

```console runnable
$ psql -q -c "drop trigger ct_deferred on ct_acct"
```

```console runnable
$ psql -q -c "create constraint trigger ct_immediate after insert on ct_acct for each row execute function ct_state()"
```

```console runnable
$ psql -q -c "begin; insert into ct_acct values (5, 'ed', 50); insert into ct_acct values (6, 'fay', -50); commit" 2>&1
NOTICE:  row 5 arrived holding 50, and the table now holds 5 rows summing to 50
NOTICE:  row 6 arrived holding -50, and the table now holds 6 rows summing to 0
```

Five rows then six. Each call ran at the end of its own statement, and the first
one saw a table that did not balance yet. If the body had been the balance check
rather than a notice, the first statement would have failed.

And now a plain after row trigger, which is not a constraint trigger at all.

```console runnable
$ psql -q -c "drop trigger ct_immediate on ct_acct"
```

```console runnable
$ psql -q -c "create trigger ct_plain after insert on ct_acct for each row execute function ct_state()"
```

```console runnable
$ psql -q -c "begin; insert into ct_acct values (7, 'gus', 50); insert into ct_acct values (8, 'hal', -50); commit" 2>&1
NOTICE:  row 7 arrived holding 50, and the table now holds 7 rows summing to 50
NOTICE:  row 8 arrived holding -50, and the table now holds 8 rows summing to 0
```

Seven rows then eight: the same shape. A constraint trigger that is not
deferrable behaves exactly like an ordinary after row trigger, and the only
difference between the two objects is the constraint row beside one of them and
what that row makes possible.

Nothing else can be deferred.

```console runnable
$ psql -c "create trigger ct_bad7 after insert on ct_acct deferrable initially deferred for each row execute function ct_state()" 2>&1; echo "exit $?"
ERROR:  syntax error at or near "deferrable"
LINE 1: create trigger ct_bad7 after insert on ct_acct deferrable in...
                                                       ^
exit 1
```

```console runnable
$ psql -c "begin; set constraints ct_plain deferred; commit" 2>&1; echo "exit $?"
BEGIN
ERROR:  constraint "ct_plain" does not exist
exit 1
```

The clause is a syntax error on a plain trigger, and the statement that defers
things does not find a plain trigger, because what it looks up is a constraint
and a plain trigger has none.

## Provoking the error

Put the balance check back, deferred, and write one side of a transfer.

```console runnable
$ psql -q -c "drop trigger ct_plain on ct_acct"
```

```console runnable
$ psql -q -c "create constraint trigger ct_bal after insert on ct_acct deferrable initially deferred for each row execute function ct_balance()"
```

```console runnable
$ psql -c "begin; insert into ct_acct values (9, 'ivy', 7); commit" 2>/dev/null
BEGIN
INSERT 0 1
```

The insert reported one row. The error arrived afterwards.

```console runnable
$ psql -c "begin; insert into ct_acct values (9, 'ivy', 7); commit" > /dev/null; echo "exit $?"
ERROR:  the accounts do not balance: 7
CONTEXT:  PL/pgSQL function ct_balance() line 7 at RAISE
exit 1
```

```console runnable
$ psql -tA -F '|' -c "select count(*) as rows, sum(balance) as total from ct_acct"
8|0
```

No row was written and the transaction is gone, which is the same outcome as any
other failed transaction. What is different is the order of events the client
saw: a statement that succeeded, then a failure with no statement of its own to
blame. The message names the function and the line of the body, and nothing in
it says the word commit.

The immediate version of the same trigger fails in the ordinary place.

```console runnable
$ psql -q -c "drop trigger ct_bal on ct_acct"
```

```console runnable
$ psql -q -c "create constraint trigger ct_bal after insert on ct_acct for each row execute function ct_balance()"
```

```console runnable
$ psql -c "begin; insert into ct_acct values (9, 'ivy', 7); commit" 2>/dev/null
BEGIN
```

```console runnable
$ psql -c "begin; insert into ct_acct values (9, 'ivy', 7); commit" > /dev/null; echo "exit $?"
ERROR:  the accounts do not balance: 7
CONTEXT:  PL/pgSQL function ct_balance() line 7 at RAISE
exit 1
```

No INSERT tag at all this time. The statement itself failed, which is what you
want when the rule is about one row, and is exactly what you cannot have when
the rule is about the table.

One more thing the client sees.

```console runnable
$ psql -q -c "drop trigger ct_bal on ct_acct"
```

```console runnable
$ psql -q -c "create constraint trigger ct_bal after insert on ct_acct deferrable initially deferred for each row execute function ct_balance()"
```

```console runnable
$ psql --set=VERBOSITY=sqlstate -c "begin" -c "insert into ct_acct values (9, 'ivy', 7)" -c "commit" 2>&1; echo "exit $?"
BEGIN
INSERT 0 1
ERROR:  23000
exit 1
```

The error code is the one the body asked for, and it is the code the server uses
for a check constraint and a foreign key and a unique index. A client that
branches on the code cannot tell a deferred trigger's refusal from any other
integrity failure, which is usually what you want and is worth deciding on
purpose rather than by accident.

## Changing your mind for one transaction

A constraint that is deferrable but not initially deferred is immediate until a
transaction says otherwise.

```console runnable
$ psql -q -c "drop trigger ct_bal on ct_acct"
```

```console runnable
$ psql -q -c "create constraint trigger ct_t3 after insert on ct_acct deferrable initially immediate for each row execute function ct_balance()"
```

```console runnable
$ psql -tA -F '|' -c "select tgname, tgdeferrable, tginitdeferred from pg_trigger where tgname = 'ct_t3'"
ct_t3|t|f
```

The first column says it may be deferred and the second says it is not deferred
right now, so it behaves like the immediate one.

```console runnable
$ psql -c "begin; insert into ct_acct values (10, 'jo', 3); commit" 2>&1; echo "exit $?"
BEGIN
ERROR:  the accounts do not balance: 3
CONTEXT:  PL/pgSQL function ct_balance() line 7 at RAISE
exit 1
```

Which it does. Now the statement that changes it, for this transaction only.

```console runnable
$ psql -c "begin; set constraints ct_t3 deferred; insert into ct_acct values (10, 'jo', 3); insert into ct_acct values (11, 'kit', -3); commit" 2>&1; echo "exit $?"
BEGIN
SET CONSTRAINTS
INSERT 0 1
INSERT 0 1
COMMIT
exit 0
```

The transfer went through. The statement takes a constraint name, and a
constraint trigger has a constraint name, which is the whole reason the second
catalogue row exists.

```console runnable
$ psql -c "begin; set constraints all deferred; insert into ct_acct values (12, 'lee', 4); insert into ct_acct values (13, 'moe', -4); set constraints all immediate; commit" 2>&1; echo "exit $?"
BEGIN
SET CONSTRAINTS
INSERT 0 1
INSERT 0 1
SET CONSTRAINTS
COMMIT
exit 0
```

```console runnable
$ psql -tA -F '|' -c "select count(*) as rows, sum(balance) as total from ct_acct"
12|0
```

The form with ALL is the one most code uses, because it does not have to know
what the constraints are called. Both directions work: the second ALL sets them
back to immediate, and setting a deferred constraint back to immediate fires
whatever is already queued, right there.

```console runnable
$ psql -c "begin; set constraints ct_t3 deferred; insert into ct_acct values (14, 'nan', 5); set constraints ct_t3 immediate; commit" 2>&1; echo "exit $?"
BEGIN
SET CONSTRAINTS
INSERT 0 1
ERROR:  the accounts do not balance: 5
CONTEXT:  PL/pgSQL function ct_balance() line 7 at RAISE
exit 1
```

The error arrived at the statement that undeferred the constraint rather than at
the insert or at the commit. That is the way to check early on purpose: queue the
work, then ask for the verdict at a point you chose.

What the statement will not do is deferral itself.

```console runnable
$ psql -q -c "drop trigger ct_t3 on ct_acct"
```

```console runnable
$ psql -q -c "create constraint trigger ct_nd after insert on ct_acct for each row execute function ct_balance()"
```

```console runnable
$ psql -c "begin; set constraints ct_nd deferred; commit" 2>&1; echo "exit $?"
BEGIN
ERROR:  constraint "ct_nd" is not deferrable
exit 1
```

A constraint that was not declared deferrable cannot be deferred, and the
message says so in four words. Outside a transaction the statement is accepted
and warns that it did nothing, because there is no transaction for the setting to
apply to and the next statement would start a fresh one.

```console runnable
$ psql -c "set constraints all deferred" 2>&1; echo "exit $?"
WARNING:  SET CONSTRAINTS can only be used in transaction blocks
SET CONSTRAINTS
exit 0
```

```console runnable
$ psql -c "alter table ct_acct alter constraint ct_nd deferrable initially deferred" 2>&1; echo "exit $?"
ERROR:  constraint "ct_nd" of relation "ct_acct" is not a foreign key constraint
exit 1
```

```console runnable
$ psql -tA -F '|' -c "select tgname, tgdeferrable, tginitdeferred from pg_trigger where tgname = 'ct_nd'"
ct_nd|f|f
```

And the deferrability itself cannot be altered afterwards. The statement that
alters a constraint exists, and it works on foreign keys, and it tells you in as
many words that this is not one. So the two booleans in the catalogue are decided
when the trigger is created, and the only thing a transaction can move is the
second one.

## The row is history and the query is the present

A deferred trigger runs at commit with the row it was handed when the event
happened. Those are two different moments, and the body can see both.

```console runnable
$ psql -q -c "drop trigger ct_nd on ct_acct"
```

```console runnable
$ psql -q -c "create constraint trigger ct_hist after insert on ct_acct deferrable initially deferred for each row execute function ct_state()"
```

```console runnable
$ psql -q -c "begin; insert into ct_acct values (20, 'gone', 0); delete from ct_acct where id = 20; commit" 2>&1
NOTICE:  row 20 arrived holding 0, and the table now holds 12 rows summing to 0
```

```console runnable
$ psql -tA -c "select count(*) as rows_with_20 from ct_acct where id = 20"
0
```

The trigger fired for a row that is not in the table. The insert queued an event
carrying the row, the delete in the same transaction removed the row, and at
commit the event was still in the queue. The body was handed a row that no longer
exists and a table that no longer contains it, and nothing in either tells it
what happened in between.

The same thing with a value rather than a row.

```console runnable
$ psql -q -c "begin; insert into ct_acct values (21, 'moved', 9); update ct_acct set balance = 0 where id = 21; commit" 2>&1
NOTICE:  row 21 arrived holding 9, and the table now holds 13 rows summing to 0
```

```console runnable
$ psql -tA -F '|' -c "select id, owner, balance as what_is_stored from ct_acct where id = 21"
21|moved|0
```

The body was told the row holds nine. The row holds zero. Both readings are true
of different moments: `NEW` is the row as the statement wrote it, and a query in
the body is the table as it is at commit. A body that compares the two is
comparing a value from the past against a table from the present, which is almost
never what the author intended.

The condition is evaluated at the same moment as the row, which is the part that
surprises people.

```console runnable
$ psql -q -c "drop trigger ct_hist on ct_acct"
```

```console runnable
$ psql -q -c "create constraint trigger ct_when after insert on ct_acct deferrable initially deferred for each row when (new.balance <> 0) execute function ct_state()"
```

```console runnable
$ psql -tA -c "select pg_get_triggerdef(oid) from pg_trigger where tgname = 'ct_when'"
CREATE CONSTRAINT TRIGGER ct_when AFTER INSERT ON public.ct_acct DEFERRABLE INITIALLY DEFERRED FOR EACH ROW WHEN ((new.balance <> (0)::numeric)) EXECUTE FUNCTION ct_state()
```

```console runnable
$ psql -q -c "begin; insert into ct_acct values (22, 'started at zero', 0); update ct_acct set balance = 9 where id = 22; update ct_acct set balance = 0 where id = 22; commit" 2>&1
```

```console runnable
$ psql -q -c "begin; insert into ct_acct values (23, 'started at nine', 9); update ct_acct set balance = 0 where id = 23; commit" 2>&1
NOTICE:  row 23 arrived holding 9, and the table now holds 15 rows summing to 0
```

The first transaction wrote a row holding zero, which did not satisfy the
condition, so no event was queued. Then it set the row to nine and back to zero,
and the trigger covers inserts only, so no event was queued for those either. At
commit there was nothing to check, and a row holding nine existed in the middle
of that transaction with the trigger that cares about nonzero rows never hearing
about it.

The second transaction wrote nine, so an event was queued, and the body reported
nine at commit although the row holds zero by then. The condition is a filter on
events at the moment they happen, not a filter on rows at the moment of the
check. If the rule is about the state at commit, the condition belongs in the
body.

A subtransaction that goes away takes its queued events with it. Savepoints
themselves belong to the module on [[transactions]]; what matters here is what
becomes of the queue.

```console runnable
$ psql -q -c "begin; savepoint s; insert into ct_acct values (24, 'rolled back', 1); rollback to savepoint s; commit" 2>&1
```

```console runnable
$ psql -tA -c "select count(*) as rows_with_24 from ct_acct where id = 24"
0
```

No notice and no row. The queue is part of the transaction, so rolling back to a
savepoint discards the events queued since it, which is the behaviour you would
want and is worth seeing once.

## The order they fire in

Two deferred triggers on one table, created in the order that is not their name
order.

```console runnable
$ psql -q -c "drop trigger ct_when on ct_acct"
```

```console runnable
$ psql -q -c "create constraint trigger ct_zz after insert on ct_acct deferrable initially deferred for each row execute function ct_named()"
```

```console runnable
$ psql -q -c "create constraint trigger ct_aa after insert on ct_acct deferrable initially deferred for each row execute function ct_named()"
```

```console runnable
$ psql -q -c "begin; insert into ct_acct values (25, 'both', 0); commit" 2>&1
NOTICE:  ct_aa fired for row 25
NOTICE:  ct_zz fired for row 25
```

```console runnable
$ psql -tA -F '|' -c "select tgname, tginitdeferred from pg_trigger where tgrelid = 'ct_acct'::regclass and not tgisinternal order by tgname"
ct_aa|t
ct_zz|t
```

```console runnable
$ psql -q -c "drop trigger ct_zz on ct_acct"
```

```console runnable
$ psql -q -c "drop trigger ct_aa on ct_acct"
```

Name order, exactly as for row triggers. All the deferred events of a transaction
are fired at commit in the order their triggers are named, so a constraint
trigger that depends on another one having run has to be named for it, and that is
the only tool there is.

## The rule nothing else can state

Here is the rule the lesson was built for: every team has at least one member.
It is not a check constraint, because it is about two tables. It is not a foreign
key, because a foreign key points the other way: it makes every member belong to a
team, and says nothing about a team with no members.

```console runnable
$ cat teams.sql
create function ct_team_has_members() returns trigger language plpgsql as $$
declare
  empty text;
begin
  select string_agg(t.name, ',' order by t.name) into empty
  from ct_team t
  where not exists (select 1 from ct_member m where m.team_id = t.id);
  if empty is not null then
    raise exception 'these teams have no members: %', empty
      using errcode = 'integrity_constraint_violation';
  end if;
  return null;
end;
$$;
```

The body names the teams that are empty, which makes the message useful, and
raises only if there are any.

```console runnable
$ psql -q -c "create constraint trigger ct_teams after insert or update or delete on ct_team deferrable initially deferred for each row execute function ct_team_has_members()"
```

```console runnable
$ psql -q -c "create constraint trigger ct_teams after insert or update or delete on ct_member deferrable initially deferred for each row execute function ct_team_has_members()"
```

```console runnable
$ psql -tA -F '|' -c "select tgname, tgrelid::regclass::text as on_table, tginitdeferred from pg_trigger where tgname = 'ct_teams' order by 2"
ct_teams|ct_member|t
ct_teams|ct_team|t
```

```console runnable
$ psql -tA -F '|' -c "select conname, contype, count(*) from pg_constraint where conname = 'ct_teams' group by 1, 2"
ct_teams|t|2
```

Two triggers, one on each table, both deferred, both pointing at the same
function, and both called `ct_teams`, which is legal because a trigger name is
unique per table. Two triggers means two constraint rows with the same name, and
the catalogue shows both.

The reason both tables need one is that there are two ways to break the rule: add
a team, or remove a member. Now write the pair of rows that no immediate check
could accept.

```console runnable
$ psql -c "begin; insert into ct_team values (2, 'blue'); insert into ct_member values (2, 2, 'bo'); commit" 2>&1; echo "exit $?"
BEGIN
INSERT 0 1
INSERT 0 1
COMMIT
exit 0
```

A team and its first member in one transaction. Between the two statements the
rule was broken, and that is exactly the state an immediate check would have
refused. Here is the state nobody fixed.

```console runnable
$ psql -c "begin; insert into ct_team values (3, 'green'); commit" 2>/dev/null
BEGIN
INSERT 0 1
```

```console runnable
$ psql -c "begin; insert into ct_team values (3, 'green'); commit" > /dev/null; echo "exit $?"
ERROR:  these teams have no members: green
CONTEXT:  PL/pgSQL function ct_team_has_members() line 9 at RAISE
exit 1
```

The insert succeeded and the commit did not, and the message names the team.
Now the other direction.

```console runnable
$ psql -c "begin; delete from ct_member where team_id = 2; commit" > /dev/null; echo "exit $?"
ERROR:  these teams have no members: blue
CONTEXT:  PL/pgSQL function ct_team_has_members() line 9 at RAISE
exit 1
```

The last member left and the rule broke the other way, with the same message from
the same function, because the function does not know or care which table fired
it.

```console runnable
$ psql -c "begin; delete from ct_team where id = 2; commit" 2>&1; echo "exit $?"
BEGIN
DELETE 1
COMMIT
exit 0
```

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from ct_team) as teams, (select count(*) from ct_member) as members"
1|1
```

And deleting the team is fine, because the rule is about teams that exist. The
cascade took the member with it, the trigger ran at commit, and there was nothing
to complain about.

## A foreign key is this feature

The module's first lesson counted twelve functions in the catalogue belonging to
the foreign key machinery. Here is what one foreign key actually built.

```console runnable
$ psql -tA -F '|' -c "select regexp_replace(tgname, '_[0-9]+$', '') as name, tgisinternal, tgtype, tgdeferrable, tginitdeferred, tgrelid::regclass::text as on_table from pg_trigger where tgconstraint in (select oid from pg_constraint where conname = 'ct_member_team_id_fkey') order by 6, 3"
RI_ConstraintTrigger_c|t|5|f|f|ct_member
RI_ConstraintTrigger_c|t|17|f|f|ct_member
RI_ConstraintTrigger_a|t|9|f|f|ct_team
RI_ConstraintTrigger_a|t|17|f|f|ct_team
```

Four triggers, all internal, all with a constraint, two on each table. The names
end in an object identifier that differs on every system, so they are printed here
with it stripped. The type columns are the interesting part: on the referencing
table, five is the row bit and the insert bit and seventeen is the row bit and
the update bit, which is a check that runs when a child row appears or changes.
On the referenced table, nine is the row bit and the delete bit and seventeen is
the update bit again, which is the action that runs when a parent row goes away
or changes key.

```console runnable
$ psql -tA -F '|' -c "select conname, contype, condeferrable, condeferred from pg_constraint where conname = 'ct_member_team_id_fkey'"
ct_member_team_id_fkey|f|f|f
```

So a foreign key is one constraint row of kind **f** and four constraint triggers
of its own, and the thing you declare in one line of a table definition is built
out of the feature this lesson is about. The two deferral columns on it say no,
which is the default for a foreign key as well.

Declare one that says yes, and it does the job of the first half of this lesson
without a line of code.

```console runnable
$ psql -q -c "drop trigger ct_teams on ct_team"
```

```console runnable
$ psql -q -c "drop trigger ct_teams on ct_member"
```

```console runnable
$ psql -q -c "create table ct_def (id int primary key, team_id int references ct_team deferrable initially deferred, name text)"
```

```console runnable
$ psql -tA -F '|' -c "select conname, contype, condeferrable, condeferred from pg_constraint where conrelid = 'ct_def'::regclass and contype = 'f'"
ct_def_team_id_fkey|f|t|t
```

```console runnable
$ psql -c "begin; insert into ct_def values (1, 99, 'early'); insert into ct_team values (99, 'late'); commit" 2>&1; echo "exit $?"
BEGIN
INSERT 0 1
INSERT 0 1
COMMIT
exit 0
```

```console runnable
$ psql -c "begin; insert into ct_def values (2, 77, 'orphan'); commit" 2>/dev/null
BEGIN
INSERT 0 1
```

```console runnable
$ psql -c "begin; insert into ct_def values (2, 77, 'orphan'); commit" > /dev/null; echo "exit $?"
ERROR:  insert or update on table "ct_def" violates foreign key constraint "ct_def_team_id_fkey"
DETAIL:  Key (team_id)=(77) is not present in table "ct_team".
exit 1
```

```console runnable
$ psql -tA -F '|' -c "select (select count(*) from ct_def) as rows, (select count(*) from ct_def d where not exists (select 1 from ct_team t where t.id = d.team_id)) as orphans"
1|0
```

The child arrived before the parent and the transaction committed, which is the
same shape as the team and its first member. The orphan that nobody fixed was
refused at commit, with the ordinary foreign key message rather than anything
about triggers, and the row count afterwards says the transaction left nothing.

The rule to carry away from this section is the order to reach for things. If the
rule is about one row, write a check constraint. If it is a reference, write a
foreign key, and add DEFERRABLE INITIALLY DEFERRED if the order of writes within a
transaction is inconvenient. Only when the rule is neither of those, as the team
rule is neither, does a constraint trigger earn its place.

## Partitions

Partitioned tables are the subject of the module on [[large-tables]], and they
treat the two kinds of trigger differently. A statement trigger on a partitioned
table is not cloned to the partitions. A constraint trigger is.

```console runnable
$ psql -c "create constraint trigger ct_p after insert on ct_part deferrable initially deferred for each row execute function ct_named()" 2>&1; echo "exit $?"
CREATE TRIGGER
exit 0
```

```console runnable
$ psql -tA -F '|' -c "select tgname, tgrelid::regclass::text as on_table, tgparentid <> 0 as is_a_clone, tgdeferrable, tginitdeferred from pg_trigger where tgname = 'ct_p' order by 2"
ct_p|ct_part|f|t|t
ct_p|ct_part_1|t|t|t
ct_p|ct_part_2|t|t|t
```

Three rows for one statement: the one you created on the parent and a clone on
each partition, each carrying the same two deferral booleans.

```console runnable
$ psql -q -c "begin; insert into ct_part values (1, 5, 0); insert into ct_part values (2, 15, 0); commit" 2>&1
NOTICE:  ct_p fired for row 1
NOTICE:  ct_p fired for row 2
```

```console runnable
$ psql -q -c "drop trigger ct_p on ct_part"
```

A write to either partition fires it, and the clone is the row that fires, which
is the same behaviour an ordinary row trigger has and the opposite of the
statement trigger in the module's second lesson.

## What it costs

One call per row, at commit.

```console runnable
$ psql -q -c "create constraint trigger ct_cnt after insert on ct_acct deferrable initially deferred for each row execute function ct_count()"
```

```console runnable
$ psql -q -c "insert into ct_acct select i, 'bulk', 0 from generate_series(1000, 1999) i" 2>&1
```

```console runnable
$ psql -tA -F '|' -c "select who, count(*) as calls from ct_log group by 1"
ct_cnt|1000
```

A thousand rows in one statement, a thousand calls at commit. That is the same
cost an ordinary after row trigger has, with one difference: the calls happen
later, so the work the transaction did is already done when the first one runs.

The other cost is the queue. Every row that fires a deferred trigger leaves an
event in memory until the transaction ends.

```console runnable
$ psql -q -c "drop trigger ct_cnt on ct_acct"
```

```console runnable
$ psql -q -c "create constraint trigger ct_queue after insert on ct_acct deferrable initially deferred for each row execute function ct_silent()"
```

```console runnable
$ psql -tA -F '|' -c "begin; insert into ct_acct select i, 'queued', 0 from generate_series(5000, 54999) i; select count(*) as contexts, coalesce(sum(total_bytes), 0) > 1000000 as over_a_megabyte from pg_backend_memory_contexts where name like '%AfterTrigger%'; rollback"
BEGIN
INSERT 0 50000
1|t
ROLLBACK
```

```console runnable
$ psql -q -c "drop trigger ct_queue on ct_acct"
```

```console runnable
$ psql -q -c "create constraint trigger ct_queue after insert on ct_acct for each row execute function ct_silent()"
```

```console runnable
$ psql -tA -F '|' -c "begin; insert into ct_acct select i, 'queued', 0 from generate_series(5000, 54999) i; select count(*) as contexts, coalesce(sum(total_bytes), 0) > 1000000 as over_a_megabyte from pg_backend_memory_contexts where name like '%AfterTrigger%'; rollback"
BEGIN
INSERT 0 50000
1|f
ROLLBACK
```

```console runnable
$ psql -q -c "drop trigger ct_queue on ct_acct"
```

Fifty thousand rows, one memory context, and more than a megabyte of it still
held while the transaction is open. The same statement with the same function and
the deferral removed leaves the context under a megabyte, because the events were
consumed at the end of the statement rather than kept.

Two practical readings follow. A deferred constraint trigger over a very large
statement holds one event per row in the backend until commit, so a migration
that writes ten million rows in one transaction with a deferred trigger on the
table is holding ten million events. And the check happens after all the work,
so a rule that would have failed on the first row fails after the last one, with
everything to roll back. Neither is a reason not to use the feature; both are
reasons to keep the deferred window small.

## The same job in MySQL

MySQL has row triggers and foreign keys and neither half of this feature.

```console runnable
$ mysql learner -e "create constraint trigger ct_t after insert on ct_member for each row begin select 1; end" 2>&1; echo "exit $?"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'constraint trigger ct_t after insert on ct_member for each row begin select 1' at line 1
exit 1
```

```console runnable
$ mysql learner -e "set constraints all deferred" 2>&1; echo "exit $?"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'all deferred' at line 1
exit 1
```

```console runnable
$ mysql learner -e "create table ct_def (id int primary key, team_id int, foreign key (team_id) references ct_team (id) deferrable initially deferred)" 2>&1; echo "exit $?"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'deferrable initially deferred)' at line 1
exit 1
```

Three syntax errors. There is no constraint trigger, there is no statement for
deferring anything, and the DEFERRABLE clause is not even parseable inside a
foreign key definition, which means a schema written for Postgres does not load.

```console runnable
$ mysql learner -e "select count(*) as columns_naming_deferral from information_schema.columns where column_name like '%defer%'"
columns_naming_deferral
0
```

Not one column in the entire information schema has a name mentioning deferral,
which is the clearest possible statement that the concept is absent.

```console runnable
$ mysql learner -e "select constraint_name, constraint_type, enforced from information_schema.table_constraints where table_schema = 'learner' and table_name = 'ct_member'"
CONSTRAINT_NAME	CONSTRAINT_TYPE	ENFORCED
PRIMARY	PRIMARY KEY	YES
ct_member_ibfk_1	FOREIGN KEY	YES
```

What it has instead of the deferral columns is a column saying whether the
constraint is enforced at all, which is a switch rather than a schedule.

```console runnable
$ mysql learner -e "start transaction; insert into ct_member values (2, 9, 'early'); insert into ct_team values (9, 'late'); commit" 2>&1; echo "exit $?"
ERROR 1452 (23000) at line 1: Cannot add or update a child row: a foreign key constraint fails (`learner`.`ct_member`, CONSTRAINT `ct_member_ibfk_1` FOREIGN KEY (`team_id`) REFERENCES `ct_team` (`id`))
exit 1
```

```console runnable
$ mysql learner -e "select count(*) as n from ct_member"
n
1
```

The child before the parent is refused at the statement, as it must be when every
constraint is immediate. The blunt instrument is a session variable.

```console runnable
$ mysql learner -e "set foreign_key_checks = 0; insert into ct_member values (3, 99, 'orphan'); set foreign_key_checks = 1" 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -e "select count(*) as n, (select count(*) from ct_member m left join ct_team t on t.id = m.team_id where t.id is null) as orphans from ct_member"
n	orphans
2	1
```

The orphan went in and it is still there, because turning the checks back on does
not recheck anything. That is the difference between a deferred constraint and a
disabled one: a deferred constraint is checked, later; a disabled one is not
checked, ever, and the row it let through stays.

```console runnable
$ mysql learner -e "alter table ct_team add constraint ct_has_members check ((select count(*) from ct_member) > 0)" 2>&1; echo "exit $?"
ERROR 3815 (HY000) at line 1: An expression of a check constraint 'ct_has_members' contains disallowed function.
exit 1
```

And the check constraint MySQL does have refuses a subquery too, in its own
words.

## The same job in SQLite

SQLite has the other half.

```console runnable
$ sqlite3 ct.db "create constraint trigger ct_t after insert on ct_member begin select 1; end" 2>&1; echo "exit $?"
Error: in prepare, near "constraint": syntax error
  create constraint trigger ct_t after insert on ct_member begin select 1; end
         ^--- error here
exit 1
```

```console runnable
$ sqlite3 ct.db "set constraints all deferred" 2>&1; echo "exit $?"
Error: in prepare, near "set": syntax error
  set constraints all deferred
  ^--- error here
exit 1
```

No constraint trigger and no statement for deferring. But look at the schema the
lab built.

```console runnable
$ cat s1.sql
pragma foreign_keys = on;
create table ct_team (id integer primary key, name text);
create table ct_member (
  id integer primary key,
  team_id integer references ct_team (id) deferrable initially deferred,
  name text
);
insert into ct_team values (1, 'red');
insert into ct_member values (1, 1, 'ana');
```

```console runnable
$ sqlite3 ct.db "pragma foreign_keys = on; begin; insert into ct_member values (2, 9, 'early'); insert into ct_team values (9, 'late'); commit; select count(*) as members from ct_member;" 2>&1; echo "exit $?"
2
exit 0
```

```console runnable
$ sqlite3 ct.db "pragma foreign_keys = on; begin; insert into ct_member values (3, 77, 'orphan'); commit;" 2>&1; echo "exit $?"
Error: stepping, FOREIGN KEY constraint failed (19)
exit 19
```

The clause is accepted on a foreign key, and it works: the child arrived before
the parent and the transaction committed. The orphan that nobody fixed is refused
at commit with a status of nineteen, which is the constraint violation code in
SQLite's own numbering.

```console runnable
$ sqlite3 -table ct.db "select id, team_id, name from ct_member order by id"
+----+---------+-------+
| id | team_id | name  |
+----+---------+-------+
| 1  | 1       | ana   |
| 2  | 9       | early |
+----+---------+-------+
```

```console runnable
$ sqlite3 ct.db "pragma defer_foreign_keys"
0
```

```console runnable
$ sqlite3 ct.db "pragma foreign_keys = on; pragma defer_foreign_keys = 1; begin; insert into ct_member values (4, 55, 'later'); insert into ct_team values (55, 'arrived'); commit; select count(*) as members from ct_member;" 2>&1; echo "exit $?"
3
exit 0
```

```console runnable
$ sqlite3 ct.db "pragma foreign_keys = on; select count(*) as orphans from ct_member m where not exists (select 1 from ct_team t where t.id = m.team_id)"
0
```

And there is a pragma that defers every foreign key for one transaction
regardless of how they were declared, which is the nearest thing in any of the
three engines to the ALL form of the Postgres statement. It is off by default, it
applies to the transaction it is set in, and the orphan count at the end says the
checks really did run.

So the engine with no procedural language and no constraint trigger has the
declarative half of the feature and uses it well, and the engine with the largest
feature list has neither. Which is a fair summary of what this feature is: a rule
that runs at commit is cheap to add to a database that already commits, and the
hard part was never the trigger.

## What to remember

A check constraint sees one row. The refusal is five words, there is no setting
that relaxes it, and that refusal is the reason this lesson exists.

A constraint trigger is an after row trigger with a second catalogue row beside
it, in `pg_constraint`, of kind **t**. The type column is the same bit field a
row trigger has. The statement that creates one has no slot for a statement
level, a before timing, an INSTEAD OF timing or a transition table, and writing
one of those is a syntax error rather than a refusal.

Deferral is the whole feature. Not deferrable and it is an ordinary trigger;
deferrable and it can be made to run at commit, with every statement of the
transaction applied.

Two booleans say it. Deferrable is fixed at creation and cannot be altered
afterwards, because the statement that alters constraints works on foreign keys
only. Initially deferred is the starting position, and SET CONSTRAINTS moves it
for one transaction, by name or for all of them.

Setting a deferred constraint back to immediate fires the queue right there,
which is how you ask for the verdict at a point you chose.

A deferred trigger is handed the row from the moment of the event and a table
from the moment of the commit. The row may have been deleted since. The value in
it may have been overwritten since. The WHEN condition was evaluated at the event
too, so a row that did not qualify when it was written is never checked, whatever
it holds at commit.

The order at commit is trigger name order, and that is the only tool for making
one run before another.

A foreign key is four internal constraint triggers and one constraint of kind
**f**. Reach for a check constraint first, a deferrable foreign key second, and a
constraint trigger only for the rule that is neither, such as every team having a
member.

Constraint triggers are cloned to the partitions of a partitioned table, unlike
statement triggers.

The cost is one call per row at commit, plus one queued event per row held until
the transaction ends, and a failure that arrives after all the work is done.

MySQL has neither half: no constraint trigger, no SET CONSTRAINTS, and the
DEFERRABLE clause is a syntax error. Its `foreign_key_checks` switch skips the
check rather than delaying it, and the rows it lets through are never rechecked.

SQLite has the declarative half. Deferred foreign keys work, there is a pragma
that defers all of them for one transaction, and there is no constraint trigger
at all.

```quiz
id: ct-q1
question: Why can a check constraint not state that two accounts must sum to zero?
options:
  - text: Because a check constraint is an expression over the row being written, and a subquery is refused outright
    correct: true
    explain: The refusal is five words long and there is no setting that relaxes it, which is why the rule has to be enforced by something that runs because a write happened rather than by something attached to the row.
  - text: Because the sum of a numeric column cannot be computed inside a constraint expression
    why: Aggregates over a column are perfectly ordinary expressions elsewhere; what the constraint refuses is reading any row other than the one being written.
  - text: Because a check constraint runs before the row is written and the sum would be wrong
    why: The timing is not the problem and is not what the message mentions; a constraint that could see the table would see it with the row applied.
  - text: Because a rule over several rows has to be declared as a unique constraint instead
    why: A unique constraint states that a set of columns has no duplicates, which is a different rule and not one that can express a sum.
```

```quiz
id: ct-q2
question: What does the statement that creates a constraint trigger leave in the catalogue?
options:
  - text: Two rows with the same name, one in the trigger catalogue and one in the constraint catalogue
    correct: true
    explain: The constraint row is what gives the trigger a name the deferral statement can look up, and dropping the trigger takes the constraint with it, which is why a count of the constraints afterwards is zero.
  - text: One row in the trigger catalogue, with the deferral recorded in two extra columns
    why: The deferral columns really are on the trigger row, but there is a second row in the constraint catalogue as well, and that is the row the deferral statement finds.
  - text: One row in the constraint catalogue, with a trigger created behind it that is marked internal
    why: That is what a foreign key does; a constraint trigger you create yourself is not marked internal and is yours to drop.
  - text: Two rows in the trigger catalogue, one for each timing the trigger can run at
    why: A constraint trigger has one timing, and a trigger covering three events is still one row in that catalogue.
```

```quiz
id: ct-q3
question: What is the single behavioural difference between a constraint trigger that is not deferrable and a plain after row trigger?
options:
  - text: Nothing, which is the point; the deferral is the whole feature
    correct: true
    explain: Both of them fired at the end of their own statement and both saw the same table, so a constraint trigger created without a deferral clause is an ordinary trigger with a constraint row beside it and no benefit from it.
  - text: The constraint trigger runs after all the other after row triggers on the table
    why: The order at the end of a statement is trigger name order for both kinds, and the two kinds are not separated into groups.
  - text: The constraint trigger can be switched off with the statement that sets constraints
    why: That statement only moves a deferrable constraint between deferred and immediate; it cannot defer one that was not declared deferrable and it does not switch anything off.
  - text: The constraint trigger sees the whole statement rather than one row
    why: Both of them are row level and are handed one row per call, which the level clause of the printed definition states.
```

```quiz
id: ct-q4
question: A deferred trigger fires at commit for a row that was inserted and then deleted in the same transaction. What does the body see?
options:
  - text: The row as the insert wrote it, and a table that no longer contains it
    correct: true
    explain: The event carries the row from the moment it happened and the body's own queries run at commit, so the two halves of what the body sees come from two different moments and nothing in either says what happened in between.
  - text: Nothing, because the delete cancelled the queued event
    why: Only a rollback to a savepoint discards queued events; an ordinary delete in the same transaction leaves the insert's event in the queue.
  - text: The row as the delete left it, which is to say null
    why: The row variable for an insert event holds the inserted row, and the event is an insert event however the row was treated afterwards.
  - text: The row as the insert wrote it, and a table that still contains it
    why: The body's queries see the state at commit time, and by then the delete had been applied.
```

```quiz
id: ct-q5
question: When is the condition on a deferred constraint trigger evaluated?
options:
  - text: At the moment of the event, so a row that did not satisfy it when it was written is never checked
    correct: true
    explain: A row written as zero never queued an event at all, and the later updates that gave it another value did not queue one either because the trigger covered inserts only, so at commit there was nothing to check whatever the row held by then.
  - text: At commit, against the row as it is then
    why: The reading shows the opposite, since the row that ended at zero was reported holding the value it arrived with and the row that started at zero produced no call at all.
  - text: Twice, once at the event to decide whether to queue it and again at commit
    why: There is one evaluation and it happens at the event; nothing re-tests the condition when the queue is fired.
  - text: At commit, against the row as it was at the event
    why: That would describe the row variable rather than the condition, and would mean every event is queued, which is not what the empty output shows.
```

```quiz
id: ct-q6
question: What does setting a deferred constraint back to immediate in the middle of a transaction do?
options:
  - text: It fires whatever is already queued, right there, and the error arrives at that statement
    correct: true
    explain: That makes it the way to ask for a verdict at a point you chose rather than at the commit, and the reading shows the refusal landing on the statement that undeferred the constraint rather than on the insert or on the commit.
  - text: It discards the queued events and checks only later statements
    why: Nothing discards queued events except a rollback; the statement fires them.
  - text: It is refused, because deferral can only be set at the start of a transaction
    why: The statement may be used at any point in a transaction, and both directions are accepted.
  - text: It changes the stored deferrability of the constraint for every later transaction
    why: The stored columns are not touched; the statement affects the current transaction only, and the deferrability itself cannot be altered at all on a constraint trigger.
```

```quiz
id: ct-q7
question: How many triggers does one ordinary foreign key create, and of what kind?
options:
  - text: Four internal constraint triggers, two on each of the two tables
    correct: true
    explain: On the referencing table the two cover insert and update, which is the check that a child row points at something, and on the referenced table they cover delete and update, which is the action taken when a parent row goes away or changes key.
  - text: Two internal constraint triggers, one on each table
    why: There are four, because each side needs one trigger for the event that creates a problem and one for the update that can create the same problem.
  - text: One internal trigger on the referencing table, with the referenced side checked by the index
    why: The index makes the lookup fast but enforces nothing; the referenced side has two triggers of its own.
  - text: None, because a foreign key is enforced in the server rather than by triggers
    why: It is enforced by triggers that the server creates and marks internal, which is what the catalogue reading shows.
```

```quiz
id: ct-q8
question: What does a deferred constraint trigger hold while the transaction is open?
options:
  - text: One queued event per row, in the backend, until the transaction ends
    correct: true
    explain: Fifty thousand rows left more than a megabyte in one memory context with the trigger deferred and under a megabyte with the deferral removed, because without it the events were consumed at the end of each statement instead of being kept.
  - text: A lock on every row it will check
    why: The rows are locked by the writes themselves exactly as they would be without a trigger; the queue is memory rather than locks.
  - text: A temporary table holding the rows, spilled to disk when it grows
    why: The events are held in a memory context rather than in a relation, and a transition table is the feature that uses a tuplestore.
  - text: Nothing, because the events are recomputed from the write ahead log at commit
    why: The log is for recovery and replication and is never read to build trigger events.
```

```quiz
id: ct-q9
question: Which half of this feature does each of the other two engines have?
options:
  - text: SQLite has deferred foreign keys and no constraint triggers; MySQL has neither
    correct: true
    explain: SQLite accepts the deferral clause on a foreign key and has a pragma that defers every foreign key for one transaction, while in MySQL the clause is a syntax error, the deferral statement is a syntax error, and not one column in the whole information schema has a name mentioning deferral.
  - text: MySQL has deferred foreign keys and SQLite has constraint triggers
    why: It is the other way round for the declarative half, and neither engine has a constraint trigger.
  - text: Both engines have deferred foreign keys and neither has constraint triggers
    why: MySQL refuses the clause outright, which is why a schema written for Postgres does not load there.
  - text: Both engines have constraint triggers but only SQLite can defer them
    why: The statement that creates one is a syntax error in both, in MySQL because of the word constraint and in SQLite for the same reason.
```

```task
id: p-ct-deferral
title: "A constraint trigger in the catalogue and in time"
folder: /home/learner/lab/ct-deferral
timeout: 300
setup: |
  mkdir -p /home/learner/lab/ct-deferral
  cd /home/learner/lab/ct-deferral
  rm -f rows.txt when.txt refused.txt set.txt f1.sql
goal: |
  Read what a constraint trigger is in the catalogue, and when the
  server decides to call it. Work in /home/learner/lab/ct-deferral and leave four files.

  1. `rows.txt` -- the refusal a check constraint gives for a rule about
     two rows, then the two catalogue rows of an immediate constraint
     trigger with its printed definition, the count of constraints left
     after the trigger is dropped, the same two rows for a deferred one,
     and what the two standard views say about it.
  2. `when.txt` -- the notices a transaction of two inserts raises with a
     deferred constraint trigger, with a not deferrable one, and with a
     plain after row trigger, and the rows and total at the end.
  3. `refused.txt` -- the four refusals the grammar gives, the two the
     server gives for a view and for a truncate, the refusal a plain
     trigger meets when it asks to be deferrable, and the refusal
     SET CONSTRAINTS gives for its name.
  4. `set.txt` -- the catalogue row of a deferrable but immediate
     trigger, the error it gives straight away, the two transactions that
     commit once it is deferred, the error when the verdict is asked for
     early, the three refusals a not deferrable one meets, and the rows
     and total at the end.
hints:
  - 'The function body that sums the table and raises belongs in a file, so you can read it before you create it; run it with psql -f'
  - 'The two catalogue rows are pg_trigger and pg_constraint: tgdeferrable and tginitdeferred on one, condeferrable and condeferred on the other'
  - 'information_schema.table_constraints does not list a constraint trigger at all, and information_schema.triggers lists one row per event'
  - 'A deferred trigger raises at COMMIT, so run begin, the inserts and commit in one psql -c and keep stderr'
solution: |
  cd /home/learner/lab/ct-deferral
  rm -f rows.txt when.txt refused.txt set.txt
  psql -q -c "drop view if exists ca_v cascade" 2>/dev/null
  psql -q -c "drop table if exists ca_acct cascade" 2>/dev/null
  psql -q -c "drop function if exists ca_balance(), ca_state() cascade" 2>/dev/null
  psql -q -c "create table ca_acct (id int primary key, owner text, balance numeric not null)"
  psql -q -c "insert into ca_acct values (1, 'ana', 100), (2, 'bo', -100)"
  psql -q -c "create view ca_v as select * from ca_acct"
  cat > f1.sql <<'B1EOF'
  create function ca_balance() returns trigger language plpgsql as $$
  declare
    total numeric;
  begin
    select sum(balance) into total from ca_acct;
    if total <> 0 then
      raise exception 'the accounts do not balance: %', total
        using errcode = 'integrity_constraint_violation';
    end if;
    return null;
  end;
  $$;
  create function ca_state() returns trigger language plpgsql as $$
  begin
    raise notice 'row % arrived holding %, and the table now holds % rows summing to %',
      new.id, new.balance,
      (select count(*) from ca_acct),
      (select coalesce(sum(balance), 0) from ca_acct);
    return null;
  end;
  $$;
  B1EOF
  psql -q -f f1.sql
  echo "what a check constraint says:" > rows.txt
  psql -c "alter table ca_acct add constraint ca_zero_sum check ((select sum(balance) from ca_acct) = 0)" >> rows.txt 2>&1
  echo "exit $?" >> rows.txt
  echo "the two catalogue rows:" >> rows.txt
  psql -q -c "create constraint trigger ca_t1 after insert or update or delete on ca_acct for each row execute function ca_balance()"
  psql -tA -F '|' -c "select tgname, tgtype, tgtype & 1 as row_bit, tgtype & 2 as before_bit, tgconstraint <> 0 as has_a_constraint, tgdeferrable, tginitdeferred from pg_trigger where tgname = 'ca_t1'" >> rows.txt
  psql -tA -F '|' -c "select conname, contype, condeferrable, condeferred, conrelid::regclass::text as on_table from pg_constraint where conname = 'ca_t1'" >> rows.txt
  psql -tA -c "select pg_get_triggerdef(oid) from pg_trigger where tgname = 'ca_t1'" >> rows.txt
  echo "and after dropping it:" >> rows.txt
  psql -q -c "drop trigger ca_t1 on ca_acct"
  psql -tA -c "select count(*) as constraints_left from pg_constraint where conname = 'ca_t1'" >> rows.txt
  echo "the deferred one:" >> rows.txt
  psql -q -c "create constraint trigger ca_t2 after insert or update or delete on ca_acct deferrable initially deferred for each row execute function ca_balance()"
  psql -tA -F '|' -c "select tgname, tgdeferrable, tginitdeferred from pg_trigger where tgname = 'ca_t2'" >> rows.txt
  psql -tA -F '|' -c "select conname, contype, condeferrable, condeferred from pg_constraint where conname = 'ca_t2'" >> rows.txt
  psql -tA -c "select pg_get_triggerdef(oid) from pg_trigger where tgname = 'ca_t2'" >> rows.txt
  echo "what the standard view says:" >> rows.txt
  psql -tA -F '|' -c "select constraint_name, constraint_type, is_deferrable, initially_deferred from information_schema.table_constraints where table_name = 'ca_acct' order by 1" >> rows.txt
  psql -tA -c "select count(*) as in_the_trigger_view from information_schema.triggers where trigger_name = 'ca_t2'" >> rows.txt
  echo "deferred, two statements in one transaction:" > when.txt
  psql -q -c "drop trigger ca_t2 on ca_acct"
  psql -q -c "create constraint trigger ca_deferred after insert on ca_acct deferrable initially deferred for each row execute function ca_state()"
  psql -q -c "begin; insert into ca_acct values (3, 'cy', 50); insert into ca_acct values (4, 'di', -50); commit" >> when.txt 2>&1
  echo "not deferrable, the same transaction:" >> when.txt
  psql -q -c "drop trigger ca_deferred on ca_acct"
  psql -q -c "create constraint trigger ca_immediate after insert on ca_acct for each row execute function ca_state()"
  psql -q -c "begin; insert into ca_acct values (5, 'ed', 50); insert into ca_acct values (6, 'fay', -50); commit" >> when.txt 2>&1
  echo "and a plain after row trigger:" >> when.txt
  psql -q -c "drop trigger ca_immediate on ca_acct"
  psql -q -c "create trigger ca_plain after insert on ca_acct for each row execute function ca_state()"
  psql -q -c "begin; insert into ca_acct values (7, 'gus', 50); insert into ca_acct values (8, 'hal', -50); commit" >> when.txt 2>&1
  psql -tA -F '|' -c "select count(*) as rows, sum(balance) as total from ca_acct" >> when.txt
  echo "four refusals from the grammar:" > refused.txt
  psql -c "create constraint trigger ca_bad1 after insert on ca_acct for each statement execute function ca_balance()" >> refused.txt 2>&1
  echo "exit $?" >> refused.txt
  psql -c "create constraint trigger ca_bad2 before insert on ca_acct for each row execute function ca_balance()" >> refused.txt 2>&1
  echo "exit $?" >> refused.txt
  psql -c "create constraint trigger ca_bad3 instead of insert on ca_v for each row execute function ca_balance()" >> refused.txt 2>&1
  echo "exit $?" >> refused.txt
  psql -c "create constraint trigger ca_bad4 after insert on ca_acct referencing new table as n for each row execute function ca_balance()" >> refused.txt 2>&1
  echo "exit $?" >> refused.txt
  echo "and two from the server:" >> refused.txt
  psql -c "create constraint trigger ca_bad5 after insert on ca_v for each row execute function ca_balance()" >> refused.txt 2>&1
  echo "exit $?" >> refused.txt
  psql -c "create constraint trigger ca_bad6 after truncate on ca_acct for each row execute function ca_balance()" >> refused.txt 2>&1
  echo "exit $?" >> refused.txt
  echo "what a plain trigger cannot do:" >> refused.txt
  psql -c "create trigger ca_bad7 after insert on ca_acct deferrable initially deferred for each row execute function ca_state()" >> refused.txt 2>&1
  echo "exit $?" >> refused.txt
  psql -c "begin; set constraints ca_plain deferred; commit" >> refused.txt 2>&1
  echo "exit $?" >> refused.txt
  echo "deferrable but not deferred:" > set.txt
  psql -q -c "drop trigger ca_plain on ca_acct"
  psql -q -c "create constraint trigger ca_t3 after insert on ca_acct deferrable initially immediate for each row execute function ca_balance()"
  psql -tA -F '|' -c "select tgname, tgdeferrable, tginitdeferred from pg_trigger where tgname = 'ca_t3'" >> set.txt
  psql -c "begin; insert into ca_acct values (10, 'jo', 3); commit" >> set.txt 2>&1
  echo "exit $?" >> set.txt
  echo "deferred for one transaction:" >> set.txt
  psql -c "begin; set constraints ca_t3 deferred; insert into ca_acct values (10, 'jo', 3); insert into ca_acct values (11, 'kit', -3); commit" >> set.txt 2>&1
  echo "exit $?" >> set.txt
  psql -c "begin; set constraints all deferred; insert into ca_acct values (12, 'lee', 4); insert into ca_acct values (13, 'moe', -4); set constraints all immediate; commit" >> set.txt 2>&1
  echo "exit $?" >> set.txt
  echo "and asking for the verdict early:" >> set.txt
  psql -c "begin; set constraints ca_t3 deferred; insert into ca_acct values (14, 'nan', 5); set constraints ca_t3 immediate; commit" >> set.txt 2>&1
  echo "exit $?" >> set.txt
  echo "the three refusals:" >> set.txt
  psql -q -c "drop trigger ca_t3 on ca_acct"
  psql -q -c "create constraint trigger ca_nd after insert on ca_acct for each row execute function ca_balance()"
  psql -c "begin; set constraints ca_nd deferred; commit" >> set.txt 2>&1
  echo "exit $?" >> set.txt
  psql -c "set constraints all deferred" >> set.txt 2>&1
  echo "exit $?" >> set.txt
  psql -c "alter table ca_acct alter constraint ca_nd deferrable initially deferred" >> set.txt 2>&1
  echo "exit $?" >> set.txt
  psql -tA -F '|' -c "select tgname, tgdeferrable, tginitdeferred from pg_trigger where tgname = 'ca_nd'" >> set.txt
  psql -tA -F '|' -c "select count(*) as rows, sum(balance) as total from ca_acct" >> set.txt
checks:
  - name: "the two catalogue rows and the two standard views"
    run: cd /home/learner/lab/ct-deferral && test -s rows.txt && cat rows.txt
    expect: |
      what a check constraint says:
      ERROR:  cannot use subquery in check constraint
      exit 1
      the two catalogue rows:
      ca_t1|29|1|0|t|f|f
      ca_t1|t|f|f|ca_acct
      CREATE CONSTRAINT TRIGGER ca_t1 AFTER INSERT OR DELETE OR UPDATE ON public.ca_acct NOT DEFERRABLE INITIALLY IMMEDIATE FOR EACH ROW EXECUTE FUNCTION ca_balance()
      and after dropping it:
      0
      the deferred one:
      ca_t2|t|t
      ca_t2|t|t|t
      CREATE CONSTRAINT TRIGGER ca_t2 AFTER INSERT OR DELETE OR UPDATE ON public.ca_acct DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION ca_balance()
      what the standard view says:
      ca_acct_balance_not_null|CHECK|NO|NO
      ca_acct_id_not_null|CHECK|NO|NO
      ca_acct_pkey|PRIMARY KEY|NO|NO
      3
  - name: "when the three triggers are called"
    run: cd /home/learner/lab/ct-deferral && test -s when.txt && cat when.txt
    expect: |
      deferred, two statements in one transaction:
      NOTICE:  row 3 arrived holding 50, and the table now holds 4 rows summing to 0
      NOTICE:  row 4 arrived holding -50, and the table now holds 4 rows summing to 0
      not deferrable, the same transaction:
      NOTICE:  row 5 arrived holding 50, and the table now holds 5 rows summing to 50
      NOTICE:  row 6 arrived holding -50, and the table now holds 6 rows summing to 0
      and a plain after row trigger:
      NOTICE:  row 7 arrived holding 50, and the table now holds 7 rows summing to 50
      NOTICE:  row 8 arrived holding -50, and the table now holds 8 rows summing to 0
      8|0
  - name: "the eight refusals"
    run: cd /home/learner/lab/ct-deferral && test -s refused.txt && cat refused.txt
    expect: |
      four refusals from the grammar:
      ERROR:  syntax error at or near "statement"
      LINE 1: ... trigger ca_bad1 after insert on ca_acct for each statement ...
                                                                   ^
      exit 1
      ERROR:  syntax error at or near "before"
      LINE 1: create constraint trigger ca_bad2 before insert on ca_acct f...
                                                ^
      exit 1
      ERROR:  syntax error at or near "instead"
      LINE 1: create constraint trigger ca_bad3 instead of insert on ca_v ...
                                                ^
      exit 1
      ERROR:  syntax error at or near "referencing"
      LINE 1: ...onstraint trigger ca_bad4 after insert on ca_acct referencin...
                                                                   ^
      exit 1
      and two from the server:
      ERROR:  "ca_v" is a view
      DETAIL:  Views cannot have row-level BEFORE or AFTER triggers.
      exit 1
      ERROR:  TRUNCATE FOR EACH ROW triggers are not supported
      exit 1
      what a plain trigger cannot do:
      ERROR:  syntax error at or near "deferrable"
      LINE 1: create trigger ca_bad7 after insert on ca_acct deferrable in...
                                                             ^
      exit 1
      BEGIN
      ERROR:  constraint "ca_plain" does not exist
      exit 1
  - name: "SET CONSTRAINTS and the three refusals"
    run: cd /home/learner/lab/ct-deferral && test -s set.txt && cat set.txt
    expect: |
      deferrable but not deferred:
      ca_t3|t|f
      BEGIN
      ERROR:  the accounts do not balance: 3
      CONTEXT:  PL/pgSQL function ca_balance() line 7 at RAISE
      exit 1
      deferred for one transaction:
      BEGIN
      SET CONSTRAINTS
      INSERT 0 1
      INSERT 0 1
      COMMIT
      exit 0
      BEGIN
      SET CONSTRAINTS
      INSERT 0 1
      INSERT 0 1
      SET CONSTRAINTS
      COMMIT
      exit 0
      and asking for the verdict early:
      BEGIN
      SET CONSTRAINTS
      INSERT 0 1
      ERROR:  the accounts do not balance: 5
      CONTEXT:  PL/pgSQL function ca_balance() line 7 at RAISE
      exit 1
      the three refusals:
      BEGIN
      ERROR:  constraint "ca_nd" is not deferrable
      exit 1
      WARNING:  SET CONSTRAINTS can only be used in transaction blocks
      SET CONSTRAINTS
      exit 0
      ERROR:  constraint "ca_nd" of relation "ca_acct" is not a foreign key constraint
      exit 1
      ca_nd|f|f
      12|0
```

```task
id: p-ct-rule
title: "The rule that needs the whole transaction"
folder: /home/learner/lab/ct-rule
timeout: 300
setup: |
  mkdir -p /home/learner/lab/ct-rule
  cd /home/learner/lab/ct-rule
  rm -f error.txt history.txt rule.txt keys.txt f2.sql
goal: |
  Use the deferral to state a rule no other feature in the language can
  state, and read the foreign key that is already built out of it. Work in
  /home/learner/lab/ct-rule and leave four files.

  1. `error.txt` -- the command tags and the error of an unbalanced
     insert with a deferred trigger and then with a not deferrable one,
     the rows and total after each, and the same failure printed as its
     error code alone.
  2. `history.txt` -- the notice a queued row raises after the row was
     deleted again with the count afterwards, the notice and the stored
     row when the row was changed after it arrived, the definition of a
     trigger with a condition, the two transactions that show when the
     condition is read, and the count after a rolled back savepoint.
  3. `rule.txt` -- the two triggers that carry one rule across two
     tables, the transaction that satisfies it, the two that do not with
     their refusals, the delete that is allowed, and the rows at the end.
  4. `keys.txt` -- the four internal triggers of one foreign key with its
     catalogue row, the row of a deferrable one, the transaction that
     inserts the child before the parent, the orphan that is refused at
     commit, the rows left, and the order two deferred triggers fire in.
hints:
  - 'With a deferred trigger the INSERT tag is printed before the error, because the statement succeeded and the commit failed'
  - 'psql --set=VERBOSITY=sqlstate prints the error code on its own, which is cheaper to compare than a message'
  - 'One function reading both tables, attached to each of them as a deferred trigger, is how a rule about two tables is stated'
  - 'The four triggers of a foreign key are the pg_trigger rows whose tgconstraint is the constraint oid; strip the oid from the name before printing it'
solution: |
  cd /home/learner/lab/ct-rule
  rm -f error.txt history.txt rule.txt keys.txt
  psql -q -c "drop table if exists cb_member, cb_team, cb_defm, cb_acct, cb_hist cascade" 2>/dev/null
  psql -q -c "drop function if exists cb_balance(), cb_state(), cb_teams(), cb_mark() cascade" 2>/dev/null
  psql -q -c "create table cb_acct (id int primary key, balance numeric not null)"
  psql -q -c "insert into cb_acct values (1, 100), (2, -100)"
  cat > f2.sql <<'B2EOF'
  create function cb_balance() returns trigger language plpgsql as $$
  declare
    total numeric;
  begin
    select sum(balance) into total from cb_acct;
    if total <> 0 then
      raise exception 'the accounts do not balance: %', total
        using errcode = 'integrity_constraint_violation';
    end if;
    return null;
  end;
  $$;
  create function cb_state() returns trigger language plpgsql as $$
  begin
    raise notice 'row % arrived holding %, and the table now holds % rows',
      new.id, new.balance, (select count(*) from cb_acct);
    return null;
  end;
  $$;
  create function cb_teams() returns trigger language plpgsql as $$
  declare
    empty text;
  begin
    select string_agg(t.name, ', ' order by t.name) into empty
      from cb_team t
      where not exists (select 1 from cb_member m where m.team_id = t.id);
    if empty is not null then
      raise exception 'these teams have no members: %', empty
        using errcode = 'integrity_constraint_violation';
    end if;
    return null;
  end;
  $$;
  create function cb_mark() returns trigger language plpgsql as $$
  begin
    raise notice '% fired for row %', tg_name, new.id;
    return null;
  end;
  $$;
  B2EOF
  psql -q -f f2.sql
  echo "deferred, the error arrives at commit:" > error.txt
  psql -q -c "create constraint trigger cb_t1 after insert or update or delete on cb_acct deferrable initially deferred for each row execute function cb_balance()"
  psql -c "begin; insert into cb_acct values (3, 7); commit" >> error.txt 2>&1
  echo "exit $?" >> error.txt
  psql -tA -F '|' -c "select count(*) as n, sum(balance) as total from cb_acct" >> error.txt
  echo "not deferrable, the error arrives at the statement:" >> error.txt
  psql -q -c "drop trigger cb_t1 on cb_acct"
  psql -q -c "create constraint trigger cb_t2 after insert or update or delete on cb_acct for each row execute function cb_balance()"
  psql -c "begin; insert into cb_acct values (4, 7); commit" >> error.txt 2>&1
  echo "exit $?" >> error.txt
  psql -tA -F '|' -c "select count(*) as n, sum(balance) as total from cb_acct" >> error.txt
  echo "the error code:" >> error.txt
  psql --set=VERBOSITY=sqlstate -c "begin" -c "insert into cb_acct values (5, 7)" -c "commit" >> error.txt 2>&1
  echo "exit $?" >> error.txt
  echo "the queued row outlives the row:" > history.txt
  psql -q -c "drop trigger cb_t2 on cb_acct"
  psql -q -c "create constraint trigger cb_t3 after insert on cb_acct deferrable initially deferred for each row execute function cb_state()"
  psql -q -c "begin; insert into cb_acct values (20, 0); delete from cb_acct where id = 20; commit" >> history.txt 2>&1
  psql -tA -c "select count(*) as rows_with_id_20 from cb_acct where id = 20" >> history.txt
  echo "and NEW is the row as it arrived:" >> history.txt
  psql -q -c "begin; insert into cb_acct values (21, 9); update cb_acct set balance = 0 where id = 21; commit" >> history.txt 2>&1
  psql -tA -F '|' -c "select id, balance from cb_acct where id = 21" >> history.txt
  echo "the condition is read at event time:" >> history.txt
  psql -q -c "drop trigger cb_t3 on cb_acct"
  psql -q -c "create constraint trigger cb_when after insert on cb_acct deferrable initially deferred for each row when (new.balance <> 0) execute function cb_state()"
  psql -tA -c "select pg_get_triggerdef(oid) from pg_trigger where tgname = 'cb_when'" >> history.txt
  echo "a row that starts at zero:" >> history.txt
  psql -q -c "begin; insert into cb_acct values (22, 0); update cb_acct set balance = 9 where id = 22; commit" >> history.txt 2>&1
  echo "a row that starts at nine:" >> history.txt
  psql -q -c "begin; insert into cb_acct values (23, 9); update cb_acct set balance = 0 where id = 23; commit" >> history.txt 2>&1
  echo "and a savepoint that was rolled back:" >> history.txt
  psql -q -c "begin; savepoint s1; insert into cb_acct values (24, 9); rollback to savepoint s1; commit" >> history.txt 2>&1
  psql -tA -c "select count(*) as rows_with_id_24 from cb_acct where id = 24" >> history.txt
  echo "the rule nothing else can state:" > rule.txt
  psql -q -c "create table cb_team (id int primary key, name text not null)"
  psql -q -c "create table cb_member (id int primary key, team_id int not null references cb_team(id) on delete cascade, name text not null)"
  psql -q -c "create constraint trigger cb_teams_t after insert or update or delete on cb_team deferrable initially deferred for each row execute function cb_teams()"
  psql -q -c "create constraint trigger cb_teams_m after insert or update or delete on cb_member deferrable initially deferred for each row execute function cb_teams()"
  psql -tA -F '|' -c "select tgname, tgrelid::regclass::text as on_table, tginitdeferred from pg_trigger where tgname like 'cb_teams%' order by 1" >> rule.txt
  echo "a team and its first member in one transaction:" >> rule.txt
  psql -c "begin; insert into cb_team values (1, 'red'); insert into cb_member values (1, 1, 'ana'); commit" >> rule.txt 2>&1
  echo "exit $?" >> rule.txt
  echo "a team on its own:" >> rule.txt
  psql -c "begin; insert into cb_team values (2, 'blue'); commit" >> rule.txt 2>&1
  echo "exit $?" >> rule.txt
  echo "and the last member of a team:" >> rule.txt
  psql -c "begin; delete from cb_member where team_id = 1; commit" >> rule.txt 2>&1
  echo "exit $?" >> rule.txt
  echo "deleting the team itself:" >> rule.txt
  psql -c "begin; delete from cb_team where id = 1; commit" >> rule.txt 2>&1
  echo "exit $?" >> rule.txt
  psql -tA -F '|' -c "select (select count(*) from cb_team) as teams, (select count(*) from cb_member) as members" >> rule.txt
  echo "the four triggers of one foreign key:" > keys.txt
  psql -tA -F '|' -c "select regexp_replace(tgname, '_[0-9]+$', '') as name, tgisinternal, tgtype, tgdeferrable, tginitdeferred, tgrelid::regclass::text as on_table from pg_trigger where tgconstraint = (select oid from pg_constraint where conname = 'cb_member_team_id_fkey') order by 1, 3" >> keys.txt
  psql -tA -F '|' -c "select conname, contype, condeferrable, condeferred from pg_constraint where conname = 'cb_member_team_id_fkey'" >> keys.txt
  echo "a deferrable foreign key:" >> keys.txt
  psql -q -c "create table cb_defm (id int primary key, team_id int not null references cb_team(id) deferrable initially deferred)"
  psql -tA -F '|' -c "select conname, condeferrable, condeferred from pg_constraint where conname = 'cb_defm_team_id_fkey'" >> keys.txt
  echo "the child before the parent:" >> keys.txt
  psql -c "begin; insert into cb_defm values (1, 50); insert into cb_team values (50, 'green'); insert into cb_member values (50, 50, 'bo'); commit" >> keys.txt 2>&1
  echo "exit $?" >> keys.txt
  echo "and a child with no parent at all:" >> keys.txt
  psql -c "begin; insert into cb_defm values (2, 77); commit" >> keys.txt 2>&1
  echo "exit $?" >> keys.txt
  psql -tA -F '|' -c "select (select count(*) from cb_defm) as kept, (select count(*) from cb_defm where team_id = 77) as orphans" >> keys.txt
  echo "the order two of them fire in:" >> keys.txt
  psql -q -c "create table cb_hist (id int primary key)"
  psql -q -c "create constraint trigger cb_zz after insert on cb_hist deferrable initially deferred for each row execute function cb_mark()"
  psql -q -c "create constraint trigger cb_aa after insert on cb_hist deferrable initially deferred for each row execute function cb_mark()"
  psql -q -c "begin; insert into cb_hist values (25); commit" >> keys.txt 2>&1
  psql -tA -F '|' -c "select tgname, tginitdeferred from pg_trigger where tgrelid = 'cb_hist'::regclass order by tgname" >> keys.txt
checks:
  - name: "where the error arrives"
    run: cd /home/learner/lab/ct-rule && test -s error.txt && cat error.txt
    expect: |
      deferred, the error arrives at commit:
      BEGIN
      INSERT 0 1
      ERROR:  the accounts do not balance: 7
      CONTEXT:  PL/pgSQL function cb_balance() line 7 at RAISE
      exit 1
      2|0
      not deferrable, the error arrives at the statement:
      BEGIN
      ERROR:  the accounts do not balance: 7
      CONTEXT:  PL/pgSQL function cb_balance() line 7 at RAISE
      exit 1
      2|0
      the error code:
      BEGIN
      ERROR:  23000
      ROLLBACK
      exit 0
  - name: "the row is history and the condition is not"
    run: cd /home/learner/lab/ct-rule && test -s history.txt && cat history.txt
    expect: |
      the queued row outlives the row:
      NOTICE:  row 20 arrived holding 0, and the table now holds 2 rows
      0
      and NEW is the row as it arrived:
      NOTICE:  row 21 arrived holding 9, and the table now holds 3 rows
      21|0
      the condition is read at event time:
      CREATE CONSTRAINT TRIGGER cb_when AFTER INSERT ON public.cb_acct DEFERRABLE INITIALLY DEFERRED FOR EACH ROW WHEN ((new.balance <> (0)::numeric)) EXECUTE FUNCTION cb_state()
      a row that starts at zero:
      a row that starts at nine:
      NOTICE:  row 23 arrived holding 9, and the table now holds 5 rows
      and a savepoint that was rolled back:
      0
  - name: "one rule across two tables"
    run: cd /home/learner/lab/ct-rule && test -s rule.txt && cat rule.txt
    expect: |
      the rule nothing else can state:
      cb_teams_m|cb_member|t
      cb_teams_t|cb_team|t
      a team and its first member in one transaction:
      BEGIN
      INSERT 0 1
      INSERT 0 1
      COMMIT
      exit 0
      a team on its own:
      BEGIN
      INSERT 0 1
      ERROR:  these teams have no members: blue
      CONTEXT:  PL/pgSQL function cb_teams() line 9 at RAISE
      exit 1
      and the last member of a team:
      BEGIN
      DELETE 1
      ERROR:  these teams have no members: red
      CONTEXT:  PL/pgSQL function cb_teams() line 9 at RAISE
      exit 1
      deleting the team itself:
      BEGIN
      DELETE 1
      COMMIT
      exit 0
      0|0
  - name: "a foreign key is this feature"
    run: cd /home/learner/lab/ct-rule && test -s keys.txt && cat keys.txt
    expect: |
      the four triggers of one foreign key:
      RI_ConstraintTrigger_a|t|9|f|f|cb_team
      RI_ConstraintTrigger_a|t|17|f|f|cb_team
      RI_ConstraintTrigger_c|t|5|f|f|cb_member
      RI_ConstraintTrigger_c|t|17|f|f|cb_member
      cb_member_team_id_fkey|f|f|f
      a deferrable foreign key:
      cb_defm_team_id_fkey|t|t
      the child before the parent:
      BEGIN
      INSERT 0 1
      INSERT 0 1
      INSERT 0 1
      COMMIT
      exit 0
      and a child with no parent at all:
      BEGIN
      INSERT 0 1
      ERROR:  insert or update on table "cb_defm" violates foreign key constraint "cb_defm_team_id_fkey"
      DETAIL:  Key (team_id)=(77) is not present in table "cb_team".
      exit 1
      1|0
      the order two of them fire in:
      NOTICE:  cb_aa fired for row 25
      NOTICE:  cb_zz fired for row 25
      cb_aa|t
      cb_zz|t
```

```task
id: p-ct-cost
title: "What it costs, and the other two engines"
folder: /home/learner/lab/ct-cost
timeout: 300
setup: |
  mkdir -p /home/learner/lab/ct-cost
  cd /home/learner/lab/ct-cost
  rm -f partitions.txt cost.txt mysql.txt sqlite.txt f3.sql s3.sql s4.sql s5.sql s6.sql cc.db
goal: |
  Read what the feature costs, where it is cloned, and which half of
  it the other two engines have. Work in /home/learner/lab/ct-cost and leave four files.

  1. `partitions.txt` -- the three catalogue rows one constraint trigger
     on a partitioned parent leaves, the notices a write to the parent
     and a write to the partition raise, and the rows in the parent.
  2. `cost.txt` -- the call count and the rows a thousand row insert
     leaves, then the log count inside the transaction and after the
     commit with the trigger deferred and with the same trigger not
     deferrable.
  3. `mysql.txt` -- the refusals MySQL gives to the statement and to
     SET CONSTRAINTS, the count of catalogue columns naming deferral, the
     constraints of a child table with the column it does have, the
     refusal an orphan meets, the orphan the one switch lets through, and
     the refusal a check constraint with a subquery meets.
  4. `sqlite.txt` -- the refusals SQLite gives to the same two
     statements, the transaction that inserts the child before the parent
     through a deferred foreign key, the orphan that is refused at commit,
     the value of the pragma that does the same job for one transaction,
     and the rows and orphans after it is used.
hints:
  - 'A constraint trigger on a partitioned parent is cloned down, so pg_trigger has one row per partition and tgisinternal is false for all of them'
  - 'pg_stat_user_functions counts nothing unless track_functions is set, so set it in the same psql as the insert and read the count in another one'
  - 'Counting the log inside the transaction and again after the commit is what shows the difference, since the deferred trigger has not run yet'
  - 'MySQL has the ENFORCED column and no deferral at all, and SQLite has deferrable foreign keys and no constraint trigger'
solution: |
  cd /home/learner/lab/ct-cost
  rm -f partitions.txt cost.txt mysql.txt sqlite.txt
  psql -q -c "drop table if exists cc_part, cc_big, cc_log cascade" 2>/dev/null
  psql -q -c "drop function if exists cc_named(), cc_count() cascade" 2>/dev/null
  psql -q -c "create table cc_part (id int, grp int, primary key (id, grp)) partition by range (grp)"
  psql -q -c "create table cc_part_1 partition of cc_part for values from (0) to (10)"
  psql -q -c "create table cc_part_2 partition of cc_part for values from (10) to (20)"
  psql -q -c "create table cc_log (id bigserial primary key, note text)"
  cat > f3.sql <<'B3EOF'
  create function cc_named() returns trigger language plpgsql as $$
  begin
    raise notice '% fired on % for row %', tg_name, tg_relname, new.id;
    return null;
  end;
  $$;
  create function cc_count() returns trigger language plpgsql as $$
  begin
    insert into cc_log (note) values ('row ' || new.id);
    return null;
  end;
  $$;
  B3EOF
  psql -q -f f3.sql
  echo "one trigger on the parent:" > partitions.txt
  psql -q -c "create constraint trigger cc_p after insert on cc_part deferrable initially deferred for each row execute function cc_named()"
  psql -tA -F '|' -c "select tgrelid::regclass::text as on_table, tgisinternal, tgdeferrable, tginitdeferred from pg_trigger where tgname = 'cc_p' order by 1" >> partitions.txt
  echo "writing to the parent:" >> partitions.txt
  psql -q -c "begin; insert into cc_part values (1, 5); commit" >> partitions.txt 2>&1
  echo "writing to the partition:" >> partitions.txt
  psql -q -c "begin; insert into cc_part_2 values (2, 15); commit" >> partitions.txt 2>&1
  psql -tA -c "select count(*) as rows_in_the_parent from cc_part" >> partitions.txt
  echo "one call per row:" > cost.txt
  psql -q -c "create table cc_big (id int primary key)"
  psql -q -c "create constraint trigger cc_cnt after insert on cc_big deferrable initially deferred for each row execute function cc_count()"
  psql -q -c "select pg_stat_reset()" > /dev/null
  psql -q -c "set track_functions = 'all'" -c "insert into cc_big select g from generate_series(1, 1000) g" > /dev/null
  psql -tA -F '|' -c "select funcname, calls from pg_stat_user_functions where schemaname = 'public' and funcname = 'cc_count'" >> cost.txt
  psql -tA -c "select count(*) as rows_logged from cc_log" >> cost.txt
  echo "what deferral holds open:" >> cost.txt
  psql -q -c "truncate cc_big, cc_log" 2>/dev/null
  psql -tA -c "begin; insert into cc_big select g from generate_series(1, 1000) g; select count(*) as logged_before_commit from cc_log; commit" >> cost.txt 2>&1
  psql -tA -c "select count(*) as logged_after_commit from cc_log" >> cost.txt
  echo "and with the same trigger not deferrable:" >> cost.txt
  psql -q -c "drop trigger cc_cnt on cc_big"
  psql -q -c "create constraint trigger cc_imm after insert on cc_big for each row execute function cc_count()"
  psql -q -c "truncate cc_big, cc_log" 2>/dev/null
  psql -tA -c "begin; insert into cc_big select g from generate_series(1, 1000) g; select count(*) as logged_before_commit from cc_log; commit" >> cost.txt 2>&1
  psql -tA -c "select count(*) as logged_after_commit from cc_log" >> cost.txt
  mysql learner -e "drop table if exists cc_member; drop table if exists cc_team; create table cc_team (id int primary key, name varchar(20) not null); create table cc_member (id int primary key, team_id int not null, constraint cc_fk foreign key (team_id) references cc_team(id)); insert into cc_team values (1, 'red')" > /dev/null 2>&1
  echo "what MySQL says to the statement itself:" > mysql.txt
  mysql learner -e "create constraint trigger cc_t after insert on cc_team for each row set @x = 1" >> mysql.txt 2>&1
  echo "exit $?" >> mysql.txt
  mysql learner -e "set constraints all deferred" >> mysql.txt 2>&1
  echo "exit $?" >> mysql.txt
  echo "what the catalogue has to say:" >> mysql.txt
  mysql learner -e "select count(*) as columns_naming_deferral from information_schema.columns where table_schema = 'information_schema' and table_name = 'TABLE_CONSTRAINTS' and column_name like '%DEFER%'" >> mysql.txt 2>&1
  mysql learner -e "select constraint_name, constraint_type, enforced from information_schema.table_constraints where table_schema = 'learner' and table_name = 'cc_member' order by 1" >> mysql.txt 2>&1
  echo "the child before the parent:" >> mysql.txt
  mysql learner -e "insert into cc_member values (1, 77)" >> mysql.txt 2>&1
  echo "exit $?" >> mysql.txt
  echo "and the one switch it does have:" >> mysql.txt
  mysql learner -e "set session foreign_key_checks = 0; insert into cc_member values (2, 77); set session foreign_key_checks = 1; select count(*) as n, sum(team_id = 77) as orphans from cc_member" >> mysql.txt 2>&1
  echo "exit $?" >> mysql.txt
  echo "a check constraint that calls a function:" >> mysql.txt
  mysql learner -e "alter table cc_team add constraint cc_ck check (id < (select max(id) from cc_team))" >> mysql.txt 2>&1
  echo "exit $?" >> mysql.txt
  echo "what SQLite says to the statement itself:" > sqlite.txt
  rm -f cc.db
  cat > s3.sql <<'B4EOF'
  pragma foreign_keys = on;
  create table cc_team (id integer primary key, name text not null);
  create table cc_member (
    id integer primary key,
    team_id integer not null references cc_team(id) deferrable initially deferred
  );
  insert into cc_team values (1, 'red');
  B4EOF
  sqlite3 cc.db < s3.sql
  sqlite3 cc.db "create constraint trigger cc_t after insert on cc_team begin select 1; end" >> sqlite.txt 2>&1
  echo "exit $?" >> sqlite.txt
  sqlite3 cc.db "set constraints all deferred" >> sqlite.txt 2>&1
  echo "exit $?" >> sqlite.txt
  echo "the child before the parent:" >> sqlite.txt
  cat > s4.sql <<'B5EOF'
  pragma foreign_keys = on;
  begin;
  insert into cc_member values (1, 50);
  insert into cc_team values (50, 'green');
  commit;
  select count(*) as members from cc_member;
  B5EOF
  sqlite3 cc.db < s4.sql >> sqlite.txt 2>&1
  echo "exit $?" >> sqlite.txt
  echo "and a child with no parent at all:" >> sqlite.txt
  cat > s5.sql <<'B6EOF'
  pragma foreign_keys = on;
  begin;
  insert into cc_member values (2, 77);
  commit;
  B6EOF
  sqlite3 cc.db < s5.sql >> sqlite.txt 2>&1
  echo "exit $?" >> sqlite.txt
  echo "the pragma that does the same job for a statement:" >> sqlite.txt
  sqlite3 cc.db "pragma defer_foreign_keys" >> sqlite.txt 2>&1
  cat > s6.sql <<'B7EOF'
  pragma foreign_keys = on;
  begin;
  pragma defer_foreign_keys = on;
  insert into cc_member values (3, 60);
  insert into cc_team values (60, 'gold');
  commit;
  select count(*) as members from cc_member;
  select count(*) as orphans from cc_member m where not exists (select 1 from cc_team t where t.id = m.team_id);
  B7EOF
  sqlite3 cc.db < s6.sql >> sqlite.txt 2>&1
  echo "exit $?" >> sqlite.txt
checks:
  - name: "a constraint trigger on a partitioned table"
    run: cd /home/learner/lab/ct-cost && test -s partitions.txt && cat partitions.txt
    expect: |
      one trigger on the parent:
      cc_part|f|t|t
      cc_part_1|f|t|t
      cc_part_2|f|t|t
      writing to the parent:
      NOTICE:  cc_p fired on cc_part_1 for row 1
      writing to the partition:
      NOTICE:  cc_p fired on cc_part_2 for row 2
      2
  - name: "one call per row and what deferral holds"
    run: cd /home/learner/lab/ct-cost && test -s cost.txt && cat cost.txt
    expect: |
      one call per row:
      cc_count|1000
      1000
      what deferral holds open:
      BEGIN
      INSERT 0 1000
      0
      COMMIT
      1000
      and with the same trigger not deferrable:
      BEGIN
      INSERT 0 1000
      1000
      COMMIT
      1000
  - name: "the same job in MySQL"
    run: cd /home/learner/lab/ct-cost && test -s mysql.txt && cat mysql.txt
    expect: |
      what MySQL says to the statement itself:
      ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'constraint trigger cc_t after insert on cc_team for each row set @x = 1' at line 1
      exit 1
      ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'all deferred' at line 1
      exit 1
      what the catalogue has to say:
      columns_naming_deferral
      0
      CONSTRAINT_NAME	CONSTRAINT_TYPE	ENFORCED
      cc_fk	FOREIGN KEY	YES
      PRIMARY	PRIMARY KEY	YES
      the child before the parent:
      ERROR 1452 (23000) at line 1: Cannot add or update a child row: a foreign key constraint fails (`learner`.`cc_member`, CONSTRAINT `cc_fk` FOREIGN KEY (`team_id`) REFERENCES `cc_team` (`id`))
      exit 1
      and the one switch it does have:
      n	orphans
      1	1
      exit 0
      a check constraint that calls a function:
      ERROR 3815 (HY000) at line 1: An expression of a check constraint 'cc_ck' contains disallowed function.
      exit 1
  - name: "the same job in SQLite"
    run: cd /home/learner/lab/ct-cost && test -s sqlite.txt && cat sqlite.txt
    expect: |
      what SQLite says to the statement itself:
      Error: in prepare, near "constraint": syntax error
        create constraint trigger cc_t after insert on cc_team begin select 1; end
               ^--- error here
      exit 1
      Error: in prepare, near "set": syntax error
        set constraints all deferred
        ^--- error here
      exit 1
      the child before the parent:
      1
      exit 0
      and a child with no parent at all:
      Runtime error near line 4: FOREIGN KEY constraint failed (19)
      exit 1
      the pragma that does the same job for a statement:
      0
      2
      0
      exit 0
```
