---
id: procedures-and-transaction-control
title: "Procedures and transaction control"
summary: "A procedure is a function that may commit. That one difference, and the rules around it, is the whole feature."
minutes: 46
objectives:
  - "Create a procedure, call it, and read the two refusals that come from confusing one with a function"
  - "Give a procedure arguments and output parameters, and know why a call has to supply placeholders for them"
  - "Commit and roll back inside a procedure body, and name the three contexts where that is refused"
  - "Explain why a block with an exception section cannot commit, and what it costs when one tries"
  - "Measure what a commit per batch buys, and say which two statements a procedure still cannot run"
---

A function computes a value. The server calls it inside a statement, the
statement is inside a transaction, and the function has no say in when
that transaction ends. That is not a limitation anybody chose. It falls
out of where a function is called from.

A procedure is called on its own. There is no enclosing statement waiting
for a value, so there is nothing for a commit to break, and a procedure is
therefore allowed to commit. That is the whole difference. Everything else
in this lesson is either a consequence of it or a rule that keeps it safe.

The lab is the course database with a table of two hundred thousand rows
and a small log table, beside the course MySQL and a SQLite file for the
two comparisons. Every procedure body is kept in a file under the home
directory so it can be read before it is created.

```console runnable
$ cd /home/learner/lab/pc
```

## What the server already has

The kind of a routine is one letter in the catalogue. Four letters are
possible and the tally finds three of them.

```console runnable
$ psql -tA -F '|' -c "select prokind, count(*) from pg_proc group by 1 order by 1"
a|161
f|3237
w|15
```

There is no row for the letter that means procedure. The server ships with
one hundred and sixty one aggregates, three thousand two hundred and
thirty seven ordinary functions and fifteen window functions, and not one
procedure. Narrowing the count to the two system schemas says the same
thing from the other side.

```console runnable
$ psql -tA -F '|' -c "select count(*) filter (where prokind = 'p') as procedures, count(*) filter (where prokind = 'f') as functions from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('pg_catalog','information_schema')"
0|3237
```

Zero procedures against three thousand two hundred and thirty seven
functions. Nothing in Postgres itself is written as a procedure, which is
worth knowing before you reach for one, because it means every example you
will ever read of a procedure is somebody's application code and not the
server's own. The catalogue it lives in is described in the module on
[[the-catalogs]].

## Creating one

Six routines, five of them procedures. The bodies are in a file so they
can be read first.

```console runnable
$ cat a1.sql
create procedure c_hello(n int) language plpgsql as $$
begin
  raise notice 'called with %', n;
end;
$$;
create procedure c_out(a int, inout b int) language plpgsql as $$
begin
  b := a * b;
end;
$$;
create procedure c_o2(a int, out b int, out c text) language plpgsql as $$
begin
  b := a + 1;
  c := 'the text';
end;
$$;
create procedure c_none() language plpgsql as $$
begin
  raise notice 'no arguments';
end;
$$;
create function c_fn(n int) returns int language plpgsql as $$
begin
  return n * 2;
end;
$$;
create procedure c_sql(n int) language sql begin atomic
  insert into c_log values (n, 'from a plain SQL procedure');
end;
```

```console runnable
$ psql -f a1.sql
CREATE PROCEDURE
CREATE PROCEDURE
CREATE PROCEDURE
CREATE PROCEDURE
CREATE FUNCTION
CREATE PROCEDURE
```

Each one is reported as a procedure except the function, and the catalogue
rows show what the server made of them.

```console runnable
$ psql -tA -F '|' -c "select proname, prokind, prorettype::regtype, pg_get_function_identity_arguments(oid) from pg_proc where proname in ('c_hello','c_out','c_o2','c_none','c_fn','c_sql') order by 1"
c_fn|f|integer|n integer
c_hello|p|void|IN n integer
c_none|p|void|
c_o2|p|record|IN a integer, OUT b integer, OUT c text
c_out|p|record|IN a integer, INOUT b integer
c_sql|p|void|IN n integer
```

Four things to read there. The kind is the letter p for the five
procedures and f for the function. The return type of a procedure with no
output parameters is void, which is not a value a caller can use but a
placeholder meaning there is nothing to return. The return type of a
procedure that has an output parameter is record, no matter how many
output parameters there are, which is a difference from functions we come
back to below. And the argument list prints the mode of every argument, so
a procedure with one plain argument prints it as IN.

The printed definition of a procedure is the same shape as a function's,
with the word procedure where the word function would be and no returns
clause anywhere.

```console runnable
$ psql -tAc "select pg_get_functiondef(oid) from pg_proc where proname = 'c_hello'"
CREATE OR REPLACE PROCEDURE public.c_hello(IN n integer)
 LANGUAGE plpgsql
AS $procedure$
begin
  raise notice 'called with %', n;
end;
$procedure$
```

The plain SQL one prints the same way the module's first lesson showed,
with the body parsed and printed back rather than reproduced.

```console runnable
$ psql -tAc "select pg_get_functiondef(oid) from pg_proc where proname = 'c_sql'"
CREATE OR REPLACE PROCEDURE public.c_sql(IN n integer)
 LANGUAGE sql
BEGIN ATOMIC
 INSERT INTO c_log (seq, note)
   VALUES (c_sql.n, 'from a plain SQL procedure'::text);
END
```

Calling one takes its own statement.

```console runnable
$ psql -q -c "call c_hello(7)"
NOTICE:  called with 7
```

## The two refusals that come from mixing them up

A procedure is not a function, and the server will not let you pretend
either way. The messages are unusually helpful.

```console runnable
$ psql -c "select c_hello(7)" 2>&1; echo "exit $?"
ERROR:  c_hello(integer) is a procedure
LINE 1: select c_hello(7)
               ^
HINT:  To call a procedure, use CALL.
exit 1
```

```console runnable
$ psql -c "call c_fn(7)" 2>&1; echo "exit $?"
ERROR:  c_fn(integer) is not a procedure
LINE 1: call c_fn(7)
             ^
HINT:  To call a function, use SELECT.
exit 1
```

Those two hints are the whole of the distinction as the server sees it.
Notice that the refusal is not about what the body does. It is about the
kind recorded in the catalogue, so a procedure whose body is a single
select still cannot be put in a select list.

The parentheses are not optional, even for a procedure that takes nothing.

```console runnable
$ psql -c "call c_none" 2>&1; echo "exit $?"
ERROR:  syntax error at end of input
LINE 1: call c_none
                   ^
exit 1
```

```console runnable
$ psql -q -c "call c_none()"
NOTICE:  no arguments
```

## Arguments, and the one trap in them

An output parameter works, and a call that has one gets a row back.

```console runnable
$ psql -c "call c_out(3, 4)"
 b  
----
 12
(1 row)
```

A procedure with two output parameters gets a row of two columns.

```console runnable
$ psql -c "call c_o2(5, null, null)"
 b |    c     
---+----------
 6 | the text
(1 row)
```

That call passed null for both output parameters, which looks pointless
and is in fact required. Leaving them out does not work.

```console runnable
$ psql -c "call c_o2(5)" 2>&1; echo "exit $?"
ERROR:  procedure c_o2(integer) does not exist
LINE 1: call c_o2(5)
             ^
HINT:  No procedure matches the given name and argument types. You might need to add explicit type casts.
exit 1
```

The message says the procedure does not exist, which is true as far as the
parser is concerned, because a call has to supply a value for every
argument including the output ones. The values are thrown away. They are
there so that the argument list the parser sees has the right length.
Postgres is unusual in this; most engines let a call name the output
parameters only. From inside PL/pgSQL the rule is different and better, as
the section on calling from a function below shows.

Everything else an argument list can do, a procedure can do.

```console runnable
$ cat a15.sql
create procedure c_def(a int, b int default 10) language plpgsql as $$
begin
  raise notice 'a % b %', a, b;
end;
$$;
create procedure c_var(variadic xs int[]) language plpgsql as $$
begin
  raise notice 'got % values summing to %', array_length(xs, 1), (select sum(x) from unnest(xs) x);
end;
$$;
create procedure c_over(a int) language plpgsql as $$
begin
  raise notice 'the integer one';
end;
$$;
create procedure c_over(a text) language plpgsql as $$
begin
  raise notice 'the text one';
end;
$$;
create procedure c_one(inout a int) language plpgsql as $$
begin
  a := a + 1;
end;
$$;
create function c_fone(inout a int) returns int language plpgsql as $$
begin
  a := a + 1;
end;
$$;
```

```console runnable
$ psql -f a15.sql
CREATE PROCEDURE
CREATE PROCEDURE
CREATE PROCEDURE
CREATE PROCEDURE
CREATE PROCEDURE
CREATE FUNCTION
```

A procedure with exactly one output parameter still returns record, while
the function with the same argument list returns the type of that
parameter.

```console runnable
$ psql -tA -F '|' -c "select proname, prokind, prorettype::regtype from pg_proc where proname in ('c_one','c_fone','c_o2') order by 1"
c_fone|f|integer
c_o2|p|record
c_one|p|record
```

A default makes one of the two calls legal, named arguments work with the
arrow form, a variadic list collects what it is given, and two procedures
of the same name are two procedures.

```console runnable
$ psql -q -c "call c_def(1)"
NOTICE:  a 1 b 10
```

```console runnable
$ psql -q -c "call c_def(1, 2)"
NOTICE:  a 1 b 2
```

```console runnable
$ psql -q -c "call c_def(b => 5, a => 1)"
NOTICE:  a 1 b 5
```

```console runnable
$ psql -q -c "call c_var(1, 2, 3)"
NOTICE:  got 3 values summing to 6
```

```console runnable
$ psql -q -c "call c_over(1)"
NOTICE:  the integer one
```

```console runnable
$ psql -q -c "call c_over('x')"
NOTICE:  the text one
```

Overloading makes a drop ambiguous, exactly as it does for functions.

```console runnable
$ psql -c "drop procedure c_over" 2>&1; echo "exit $?"
ERROR:  procedure name "c_over" is not unique
HINT:  Specify the argument list to select the procedure unambiguously.
exit 1
```

```console runnable
$ psql -c "drop procedure c_over(int)" 2>&1; echo "exit $?"
DROP PROCEDURE
exit 0
```

```console runnable
$ psql -c "drop procedure c_over(text)" 2>&1; echo "exit $?"
DROP PROCEDURE
exit 0
```

And the word in the drop has to match the kind.

```console runnable
$ psql -c "drop function c_def(int, int)" 2>&1; echo "exit $?"
ERROR:  c_def(integer, integer) is not a function
exit 1
```

```console runnable
$ psql -c "drop procedure c_fn(int)" 2>&1; echo "exit $?"
ERROR:  c_fn(integer) is not a procedure
exit 1
```

The command that does not care is the one that names neither.

```console runnable
$ psql -c "drop routine c_def(int, int)" 2>&1; echo "exit $?"
DROP ROUTINE
exit 0
```

The client lists both kinds together with a column saying which is which.

```console runnable
$ psql -c "\df c_f*"
                        List of functions
 Schema |  Name  | Result data type | Argument data types | Type 
--------+--------+------------------+---------------------+------
 public | c_fn   | integer          | n integer           | func
 public | c_fone | integer          | INOUT a integer     | func
(2 rows)
```

The listing has a form that shows procedures only.

```console runnable
$ psql -c "\dfp c_o*"
                                 List of functions
 Schema | Name  | Result data type |           Argument data types           | Type 
--------+-------+------------------+-----------------------------------------+------
 public | c_o2  |                  | IN a integer, OUT b integer, OUT c text | proc
 public | c_one |                  | INOUT a integer                         | proc
 public | c_out |                  | IN a integer, INOUT b integer           | proc
(3 rows)
```

The client is covered in the module on [[psql-in-depth]].

## What a procedure cannot do

It cannot return a result set. A body whose last statement is a select
has nowhere to put the rows.

```console runnable
$ cat a2.sql
create procedure c_bare() language plpgsql as $$
begin
  select id from c_t1 order by id limit 3;
end;
$$;
```

```console runnable
$ psql -f a2.sql
CREATE PROCEDURE
```

```console runnable
$ psql -c "call c_bare()" 2>&1; echo "exit $?"
ERROR:  query has no destination for result data
HINT:  If you want to discard the results of a SELECT, use PERFORM instead.
CONTEXT:  PL/pgSQL function c_bare() line 3 at SQL statement
exit 1
```

This is the first real difference from MySQL, where a bare select in a
procedure body is the normal way to return rows, and it means a Postgres
procedure that wants to hand rows back has to write them somewhere or use
an output parameter. The module's lesson on returning sets covers the
alternative.

It cannot return a value either, and that one is caught at creation.

```console runnable
$ cat a3.sql
create procedure c_retval() language plpgsql as $$
begin
  return 1;
end;
$$;
```

```console runnable
$ psql -v ON_ERROR_STOP=1 -f a3.sql 2>&1; echo "exit $?"
psql:a3.sql:5: ERROR:  RETURN cannot have a parameter in a procedure
LINE 3:   return 1;
                 ^
exit 3
```

A bare return with nothing after it is legal and ends the procedure. A
return with a value is not a value the caller could receive, so the
compiler refuses it.

## Committing

Here is the feature. A procedure that commits twice.

```console runnable
$ cat a4.sql
create procedure c_commit() language plpgsql as $$
begin
  insert into c_log values (1, 'first');
  commit;
  insert into c_log values (2, 'second');
  commit;
  raise notice 'two commits done';
end;
$$;
create function c_wrap() returns void language plpgsql as $$
begin
  call c_commit();
end;
$$;
```

```console runnable
$ psql -f a4.sql
CREATE PROCEDURE
CREATE FUNCTION
```

```console runnable
$ psql -q -c "truncate c_log"
```

```console runnable
$ psql -q -c "call c_commit()"
NOTICE:  two commits done
```

```console runnable
$ psql -tAc "select count(*) from c_log"
2
```

Two rows, two transactions, one call. Nothing in the body said where the
first transaction began; the call started it, the commit ended it, and the
next statement started another. A procedure body is always inside a
transaction. What a commit does is end the current one and start a fresh
one at the same point in the body.

Now the same call from inside a transaction block.

```console runnable
$ psql -q -c "truncate c_log"
```

```console runnable
$ psql -q -c "begin; call c_commit(); commit;" 2>&1; echo "exit $?"
ERROR:  invalid transaction termination
CONTEXT:  PL/pgSQL function c_commit() line 4 at COMMIT
exit 1
```

```console runnable
$ psql -tAc "select count(*) from c_log"
0
```

The procedure is unchanged and the commit is refused, with a context line
naming the line of the body. Nothing was written. The rule is that a
procedure may commit only when the call is the outermost thing happening,
because a commit inside a transaction block would end a transaction the
client thinks it owns.

That rule is easier to trip over than it looks, because a client that
sends two statements in one round trip wraps them in a transaction block
of its own.

```console runnable
$ psql -q -c "truncate c_log"
```

```console runnable
$ psql -q -c "select 1; call c_commit();" 2>&1; echo "exit $?"
 ?column? 
----------
        1
(1 row)

ERROR:  invalid transaction termination
CONTEXT:  PL/pgSQL function c_commit() line 4 at COMMIT
exit 1
```

```console runnable
$ psql -tAc "select count(*) from c_log"
0
```

The select succeeded and the call failed, in a command that contains no
begin anywhere. This is the single most common way the refusal is first
met, and the fix is to send the call on its own. Transaction blocks are the
subject of the module on [[transactions]].

The third place a commit is refused is inside a function, which is the
answer to what a function cannot do.

```console runnable
$ psql -c "select c_wrap()" 2>&1; echo "exit $?"
ERROR:  invalid transaction termination
CONTEXT:  PL/pgSQL function c_commit() line 4 at COMMIT
SQL statement "call c_commit()"
PL/pgSQL function c_wrap() line 3 at CALL
exit 1
```

```console runnable
$ psql -tAc "select count(*) from c_log"
0
```

Three context lines this time, read from the bottom up, and the point is
that the refusal is not about the function's own body at all. The function
contained no transaction control. It called a procedure that did, and that
is enough, because a function is always called from inside a statement.
There is no arrangement of functions that gets around this. A function
cannot commit, cannot roll back, and cannot call anything that does.

## Rolling back

A rollback inside a procedure ends the current transaction too, throwing
away whatever has not been committed.

```console runnable
$ cat a5.sql
create procedure c_rb() language plpgsql as $$
begin
  insert into c_log values (10, 'kept');
  commit;
  insert into c_log values (11, 'thrown away');
  rollback;
  insert into c_log values (12, 'kept too');
end;
$$;
```

```console runnable
$ psql -f a5.sql
CREATE PROCEDURE
```

```console runnable
$ psql -q -c "truncate c_log"
```

```console runnable
$ psql -c "call c_rb()"
CALL
```

```console runnable
$ psql -tA -F '|' -c "select seq, note from c_log order by 1"
10|kept
12|kept too
```

The first row was committed and survives. The second was written after
that commit and before the rollback, so it is gone. The third was written
after the rollback, in the transaction the rollback started, and was
committed by the implicit commit at the end of the call. So a rollback is
not an abort. The procedure carried on past it with a clean transaction,
and the row counts prove which writes landed on which side.

## The rule about subtransactions

A commit is refused when a subtransaction is open. Finding out what opens
one is the useful part, because the answer is not what most people guess.

```console runnable
$ cat a6.sql
create procedure c_blk() language plpgsql as $$
begin
  insert into c_log values (20, 'row');
  begin
    commit;
  end;
  raise notice 'a plain block committed';
end;
$$;
create procedure c_exc() language plpgsql as $$
begin
  insert into c_log values (30, 'row');
  begin
    commit;
  exception when others then
    raise notice 'state % message %', sqlstate, sqlerrm;
  end;
end;
$$;
create procedure c_exc2() language plpgsql as $$
begin
  insert into c_log values (40, 'row');
  commit;
exception when others then
  raise notice 'state % message %', sqlstate, sqlerrm;
end;
$$;
```

```console runnable
$ psql -f a6.sql
CREATE PROCEDURE
CREATE PROCEDURE
CREATE PROCEDURE
```

A plain nested block opens nothing.

```console runnable
$ psql -q -c "truncate c_log"
```

```console runnable
$ psql -q -c "call c_blk()"
NOTICE:  a plain block committed
```

```console runnable
$ psql -tAc "select count(*) from c_log"
1
```

The commit inside the block worked and the row is there. So a block is not
the problem. Now the same block with an exception section.

```console runnable
$ psql -q -c "truncate c_log"
```

```console runnable
$ psql -q -c "call c_exc()"
NOTICE:  state 2D000 message cannot commit while a subtransaction is active
```

```console runnable
$ psql -tAc "select count(*) from c_log"
1
```

That is the refusal, caught and printed rather than raised, and the state
and message say exactly what the rule is. An exception section is
implemented as a savepoint taken on entry to the block, which is a
subtransaction, and a commit cannot end a transaction that has one open.
The row is still there because the commit failed, the handler swallowed
the error, and the implicit commit at the end of the call wrote it.

The same commit in a procedure whose whole body has an exception section
is where it costs something.

```console runnable
$ psql -q -c "truncate c_log"
```

```console runnable
$ psql -q -c "call c_exc2()"
NOTICE:  state 2D000 message cannot commit while a subtransaction is active
```

```console runnable
$ psql -tAc "select count(*) from c_log"
0
```

The same notice and no row at all. The handler caught the failed commit as
before, but this time the savepoint it rolled back to was taken before the
insert, so the insert went with it. This is the shape of the mistake worth
remembering, because it is the natural way to write a procedure that
should be robust. Wrapping a batch loop in a handler so that a bad batch
does not abort the job turns every commit in that loop into a failure, and
with the error caught there is nothing in the output to say so. The fix is
to put the handler inside the loop around the work and keep the commit
outside it, never the other way round.

A plain SQL procedure cannot commit at all, and the refusal says why in a
way that is worth reading twice.

```console runnable
$ cat a7.sql
create procedure c_sqlc() language sql begin atomic
  insert into c_log values (50, 'row');
  commit;
end;
```

```console runnable
$ psql -v ON_ERROR_STOP=1 -f a7.sql 2>&1; echo "exit $?"
psql:a7.sql:4: ERROR:  COMMIT is not yet supported in unquoted SQL function body
exit 3
```

The body of a standard SQL procedure is parsed and stored as a tree, which
is why that lesson called it the safer form, and transaction control is
not something that form can hold. So transaction control means a
procedural language. For this engine that is PL/pgSQL or one of the
languages in the module on [[other-procedural-languages]].

## What a commit in a procedure actually commits

This is the fact that catches people with the most expensive consequences,
so it gets its own reading. A procedure calling a procedure, where only
the inner one commits.

```console runnable
$ cat a8.sql
create procedure c_inner() language plpgsql as $$
begin
  insert into c_log values (2, 'the inner row');
  commit;
  raise notice 'the inner procedure committed';
end;
$$;
create procedure c_outer() language plpgsql as $$
begin
  insert into c_log values (1, 'the outer row');
  call c_inner();
  raise notice 'back in the outer procedure';
  rollback;
end;
$$;
```

```console runnable
$ psql -f a8.sql
CREATE PROCEDURE
CREATE PROCEDURE
```

```console runnable
$ psql -q -c "truncate c_log"
```

```console runnable
$ psql -q -c "call c_outer()"
NOTICE:  the inner procedure committed
NOTICE:  back in the outer procedure
```

```console runnable
$ psql -tA -F '|' -c "select seq, note from c_log order by 1"
1|the outer row
2|the inner row
```

Both rows are there, and the outer procedure's rollback did nothing. The
inner commit committed the outer procedure's insert along with its own,
because they were in the same transaction, and there is no other
transaction for them to have been in. Postgres has no autonomous
transactions. A commit anywhere in a call stack commits everything written
so far by everybody in that stack.

So a procedure that commits is not a self contained unit of work you can
drop into a larger one. It is a declaration that the caller's transaction
ends here. A library of procedures where the leaves commit cannot be
composed, which is why transaction control belongs in the top level job
and not in the helpers it calls.

An anonymous block gets the same permission, since it is called the same
way.

```console runnable
$ psql -q -c "truncate c_log"
```

```console runnable
$ psql -q -c "do 'begin insert into c_log values (3, ''from a do block''); commit; raise notice ''the do block committed''; end'"
NOTICE:  the do block committed
```

```console runnable
$ psql -tAc "select count(*) from c_log"
1
```

And loses it in a transaction block for the same reason.

```console runnable
$ psql -q -c "begin; do 'begin commit; end';" 2>&1; echo "exit $?"
ERROR:  invalid transaction termination
CONTEXT:  PL/pgSQL function inline_code_block line 1 at COMMIT
exit 1
```

## Carrying the transaction characteristics across a commit

A fresh transaction takes the session defaults, which means the isolation
level a procedure set for itself is gone after a commit. Unless the commit
says otherwise.

```console runnable
$ cat a9.sql
create procedure c_chain() language plpgsql as $$
begin
  insert into c_log values (1, 'a');
  commit;
  set transaction isolation level repeatable read;
  raise notice 'after the set the level is %', current_setting('transaction_isolation');
  insert into c_log values (2, 'b');
  commit and chain;
  raise notice 'after a chained commit the level is %', current_setting('transaction_isolation');
  insert into c_log values (3, 'c');
  commit;
  raise notice 'after a plain commit the level is %', current_setting('transaction_isolation');
end;
$$;
create procedure c_rbchain() language plpgsql as $$
begin
  insert into c_log values (9, 'gone');
  rollback and chain;
  insert into c_log values (10, 'kept');
  commit;
end;
$$;
```

```console runnable
$ psql -f a9.sql
CREATE PROCEDURE
CREATE PROCEDURE
```

```console runnable
$ psql -q -c "truncate c_log"
```

```console runnable
$ psql -q -c "call c_chain()"
NOTICE:  after the set the level is repeatable read
NOTICE:  after a chained commit the level is repeatable read
NOTICE:  after a plain commit the level is read committed
```

Three readings in order. The isolation level can be set at all only
because the commit before it left a transaction that had run no query yet;
at the top of a body the call itself has already counted as one. After the
chained commit the level is still repeatable read, and after the plain
commit it is back to read committed. That is the only thing the clause
does, and it matters for a batch job that has to read at one isolation
level throughout, which the module on [[isolation-levels]] takes apart.

```console runnable
$ psql -tAc "select count(*) from c_log"
3
```

The rollback has the same clause with the same meaning.

```console runnable
$ psql -q -c "truncate c_log"
```

```console runnable
$ psql -c "call c_rbchain()"
CALL
```

```console runnable
$ psql -tA -F '|' -c "select seq, note from c_log order by 1"
10|kept
```

## Cursors across a commit

A cursor is a portal and a portal belongs to its transaction, so the
default behaviour is the one you would fear.

```console runnable
$ cat a10.sql
create procedure c_cur() language plpgsql as $$
declare
  c cursor for select id from c_t1 order by id;
  r record;
begin
  open c;
  fetch c into r;
  raise notice 'first id %', r.id;
  commit;
  fetch c into r;
  raise notice 'second id %', r.id;
  close c;
end;
$$;
create procedure c_hold() language plpgsql as $$
declare
  r record;
begin
  execute 'declare ch cursor with hold for select id from c_t1 order by id';
  execute 'fetch next from ch' into r;
  raise notice 'first id %', r.id;
  commit;
  execute 'fetch next from ch' into r;
  raise notice 'second id % after the commit', r.id;
  execute 'close ch';
end;
$$;
```

```console runnable
$ psql -f a10.sql
CREATE PROCEDURE
CREATE PROCEDURE
```

```console runnable
$ psql -q -c "call c_cur()" 2>&1; echo "exit $?"
NOTICE:  first id 1
ERROR:  cursor "<unnamed portal 1>" does not exist
CONTEXT:  PL/pgSQL function c_cur() line 10 at FETCH
exit 1
```

The fetch before the commit worked, the commit ended the transaction, and
the portal went with it. The message names an unnamed portal because a
cursor declared in a procedural body is named by the server. So the
obvious shape of a batch job, which is open a cursor and commit every
thousand rows, does not work.

The cursor that does survive is the holdable one, and PL/pgSQL has no
syntax for declaring it, so it has to be declared through a string.

```console runnable
$ psql -q -c "call c_hold()"
NOTICE:  first id 1
NOTICE:  second id 2 after the commit
```

Second row, after the commit, from the same cursor. The cost is the one
the module's lesson on loops and cursors measured, which is that a
holdable cursor is materialised at the commit, so the whole result is
computed and stored at that moment. For a batch job that is usually the
wrong trade and the better pattern is the one measured below, where each
batch runs its own query against a key range.

## The two statements that still cannot run

A non atomic procedure can commit, so you might expect that after a commit
it can run the statements that insist on not being in a transaction. It
cannot.

```console runnable
$ cat a11.sql
create procedure c_vac() language plpgsql as $$
begin
  update c_t1 set qty = qty + 1 where id <= 1000;
  commit;
  vacuum c_t1;
end;
$$;
create procedure c_cic() language plpgsql as $$
begin
  commit;
  create index concurrently c_t1_q on c_t1 (qty);
end;
$$;
```

```console runnable
$ psql -f a11.sql
CREATE PROCEDURE
CREATE PROCEDURE
```

```console runnable
$ psql -c "call c_vac()" 2>&1; echo "exit $?"
ERROR:  VACUUM cannot be executed from a function
CONTEXT:  SQL statement "vacuum c_t1"
PL/pgSQL function c_vac() line 5 at SQL statement
exit 1
```

```console runnable
$ psql -c "call c_cic()" 2>&1; echo "exit $?"
ERROR:  CREATE INDEX CONCURRENTLY cannot be executed from a function
CONTEXT:  SQL statement "create index concurrently c_t1_q on c_t1 (qty)"
PL/pgSQL function c_cic() line 4 at SQL statement
exit 1
```

Both messages say from a function, which is the server's word for any
routine body. The reason is that these two statements manage their own
transactions internally and the machinery that lets a procedure commit is
not the same machinery. So a nightly job that wants to update in batches
and then vacuum has to be two things, the procedure and a client that
calls it and then vacuums. Vacuum is the subject of the module on
[[mvcc-and-vacuum]].

A trigger function is the third place a commit is refused, for the same
reason a function is.

```console runnable
$ cat a14.sql
create function c_trg() returns trigger language plpgsql as $$
begin
  commit;
  return new;
end;
$$;
```

```console runnable
$ psql -f a14.sql
CREATE FUNCTION
```

```console runnable
$ psql -q -c "create trigger c_log_tr after insert on c_log for each row execute function c_trg()"
```

```console runnable
$ psql -c "insert into c_log values (1, 'x')" 2>&1; echo "exit $?"
ERROR:  invalid transaction termination
CONTEXT:  PL/pgSQL function c_trg() line 3 at COMMIT
exit 1
```

```console runnable
$ psql -q -c "drop trigger c_log_tr on c_log"
```

The insert that fired the trigger failed. Triggers are the subject of the
module on [[triggers]].

## Calling a procedure from PL/pgSQL

Inside a procedural body the call statement is better behaved about output
parameters than a client call is, because it can be given a variable.

```console runnable
$ cat a13.sql
create procedure c_double(inout v int) language plpgsql as $$
begin
  v := v * 2;
end;
$$;
create function c_caller(n int) returns int language plpgsql as $$
declare
  x int := n;
begin
  call c_double(x);
  return x;
end;
$$;
create function c_bad(n int) returns int language plpgsql as $$
begin
  call c_double(7);
  return n;
end;
$$;
```

```console runnable
$ psql -f a13.sql
CREATE PROCEDURE
CREATE FUNCTION
CREATE FUNCTION
```

```console runnable
$ psql -tAc "select c_caller(21) as answer"
42
```

The variable was passed in, modified by the procedure and read back, which
is how a procedure returns something to a procedural caller. The argument
has to be something that can be written to.

```console runnable
$ psql -c "select c_bad(1)" 2>&1; echo "exit $?"
ERROR:  procedure parameter "v" is an output parameter but corresponding argument is not writable
CONTEXT:  PL/pgSQL function c_bad(integer) line 3 at CALL
exit 1
```

A literal is refused with a message that names the parameter, which is the
error you get the first time you copy a client call into a body.

## The measurement

Everything above is about what is allowed. This is about what it buys. The
same batch loop with a flag that decides whether to commit.

```console runnable
$ cat a12.sql
create procedure c_batch(sz int, docommit boolean) language plpgsql as $$
declare
  n int := 0;
  moved int;
  prev xid8 := '0';
  cur xid8;
  ids xid8[] := '{}';
begin
  loop
    update c_t1 set done = true where id > n * sz and id <= (n + 1) * sz;
    get diagnostics moved = row_count;
    exit when moved = 0;
    n := n + 1;
    cur := pg_snapshot_xmin(pg_current_snapshot());
    raise notice 'batch % moved % rows and the snapshot moved %', n, moved, (cur > prev);
    prev := cur;
    ids := ids || pg_current_xact_id();
    if docommit then
      commit;
    end if;
  end loop;
  raise notice 'batches % and distinct transaction ids %', n, (select count(distinct x) from unnest(ids) x);
end;
$$;
create procedure c_slow(docommit boolean) language plpgsql as $$
declare
  n int;
begin
  for n in 1 .. 4 loop
    update c_t1 set done = true where id > (n - 1) * 50000 and id <= n * 50000;
    if docommit then
      commit;
    end if;
    perform pg_sleep(2);
  end loop;
end;
$$;
```

```console runnable
$ psql -f a12.sql
CREATE PROCEDURE
CREATE PROCEDURE
```

Each pass updates fifty thousand rows by key range, reports whether the
snapshot it is reading moved since the last pass, and collects the
transaction id it ran under. First with a commit per batch.

```console runnable
$ psql -q -c "update c_t1 set done = false"
```

```console runnable
$ psql -q -c "call c_batch(50000, true)"
NOTICE:  batch 1 moved 50000 rows and the snapshot moved t
NOTICE:  batch 2 moved 50000 rows and the snapshot moved t
NOTICE:  batch 3 moved 50000 rows and the snapshot moved t
NOTICE:  batch 4 moved 50000 rows and the snapshot moved t
NOTICE:  batches 4 and distinct transaction ids 4
```

Four batches, four distinct transaction ids, and the snapshot moved every
time. Now the identical loop with the commit switched off.

```console runnable
$ psql -q -c "update c_t1 set done = false"
```

```console runnable
$ psql -q -c "call c_batch(50000, false)"
NOTICE:  batch 1 moved 50000 rows and the snapshot moved t
NOTICE:  batch 2 moved 50000 rows and the snapshot moved f
NOTICE:  batch 3 moved 50000 rows and the snapshot moved f
NOTICE:  batch 4 moved 50000 rows and the snapshot moved f
NOTICE:  batches 4 and distinct transaction ids 1
```

Four batches, one transaction id, and the snapshot moved once and then
never again. The work done is identical. What differs is that the second
form is one transaction two hundred thousand rows long.

Two things follow from that, and both are measurable. The first is what
anybody else can see. The procedure is slowed to two seconds a batch and a
second session looks at the table while it runs.

```console runnable
$ psql -q -c "update c_t1 set done = false"
```

```console runnable
$ psql -q -c "call c_slow(true)" > /dev/null 2>&1 < /dev/null &
```

```console runnable
$ sleep 3; psql -tAc "select count(*) > 0 as the_first_batch_is_visible from c_t1 where done"; wait
t
```

With a commit per batch the first batch is visible to another session
before the job is half done. Without it, the same look finds nothing.

```console runnable
$ psql -q -c "update c_t1 set done = false"
```

```console runnable
$ psql -q -c "call c_slow(false)" > /dev/null 2>&1 < /dev/null &
```

```console runnable
$ sleep 3; psql -tAc "select count(*) > 0 as anything_is_visible from c_t1 where done"; wait
f
```

```console runnable
$ psql -tAc "select count(*) from c_t1 where done"
200000
```

Nothing at all until the whole call finished, and then everything at once.
For a job that runs for an hour this is the difference between a table
that is progressively updated and a table that is unchanged for an hour
and then changes completely, with every reader in between getting the old
state and the locks held the whole time. Locking is the subject of the
module on [[locking]].

The second consequence is the one that bites hardest and is not visible in
these readings, so it is worth stating plainly rather than pretending the
numbers show it. A transaction that stays open holds back the oldest
snapshot the server has to preserve, and nothing can clean up a row
version that transaction might still need to see. The snapshot readings
above are that fact in miniature: the single transaction's snapshot never
moved, which is the same as saying the server could not forget anything
that happened during it. Over two hundred thousand rows that is a
measurable amount of bloat; over a hundred million it is an outage. Batch
jobs over large tables are the subject of the module on [[large-tables]].

## Who may call one

Execute privilege works the same way it does for functions, with one
wrinkle in the grant syntax. A new procedure records no grants.

```console runnable
$ psql -tA -F '|' -c "select proname, coalesce(array_to_string(proacl, ' '), 'no grants recorded') from pg_proc where proname in ('c_hello','c_fn') order by 1"
c_fn|no grants recorded
c_hello|no grants recorded
```

Revoking the default grant from everybody is the usual first step, and the
word in that statement decides which kinds it touches.

```console runnable
$ psql -q -c "revoke execute on all procedures in schema public from public"
```

```console runnable
$ psql -tA -F '|' -c "select proname, coalesce(array_to_string(proacl, ' '), 'no grants recorded') from pg_proc where proname in ('c_hello','c_fn') order by 1"
c_fn|no grants recorded
c_hello|learner=X/learner
```

Only the procedure has an entry. The function was not touched, because the
statement named procedures. So a careful lockdown of a schema has to use
both words or the one that means both.

```console runnable
$ psql -q -c "set role c_r1; call c_hello(1);" 2>&1; echo "exit $?"
ERROR:  permission denied for procedure c_hello
exit 1
```

```console runnable
$ psql -q -c "grant execute on procedure c_hello(int) to c_r1"
```

```console runnable
$ psql -q -c "set role c_r1; call c_hello(1);"
NOTICE:  called with 1
```

```console runnable
$ psql -q -c "revoke execute on all routines in schema public from public"
```

```console runnable
$ psql -tA -F '|' -c "select proname, array_to_string(proacl, ' ') from pg_proc where proname = 'c_fn'"
c_fn|learner=X/learner
```

```console runnable
$ psql -q -c "grant execute on all routines in schema public to public"
```

The word routines covers functions and procedures together, which is the
one to reach for. Privileges are the subject of the module on
[[roles-and-security]].

## The same job in MySQL

MySQL has had procedures since long before Postgres did, and the rules are
looser in every direction. Four routines, three of them procedures, each
body wrapped in a client directive that changes the statement separator so
that the semicolons inside the body reach the server.

```console runnable
$ cat m1.sql
delimiter $$
create procedure m_hello(n int)
begin
  select concat('called with ', n) as said;
end$$
create procedure m_out(in a int, out b int, inout c int)
begin
  set b = a * 2;
  set c = c + a;
end$$
create procedure m_rows()
begin
  select 1 as first_set;
  select 2 as second_set;
end$$
create function m_fn(n int) returns int deterministic
begin
  return n * 2;
end$$
delimiter ;
```

```console runnable
$ mysql learner < m1.sql; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -NB -e "select routine_name, routine_type, data_type, is_deterministic, sql_data_access, security_type, routine_body from information_schema.routines where routine_schema = 'learner' order by 1"
m_fn	FUNCTION	int	YES	CONTAINS SQL	DEFINER	SQL
m_hello	PROCEDURE		NO	CONTAINS SQL	DEFINER	SQL
m_out	PROCEDURE		NO	CONTAINS SQL	DEFINER	SQL
m_rows	PROCEDURE		NO	CONTAINS SQL	DEFINER	SQL
```

The catalogue says procedure or function, the data type column is empty
for a procedure, and every routine carries the determinism and data access
and security declarations the module's earlier lessons took apart.

Calling one looks the same and does something Postgres cannot.

```console runnable
$ mysql learner -t -e "call m_hello(7)"
+---------------+
| said          |
+---------------+
| called with 7 |
+---------------+
```

That is a result set, returned by a bare select in the body, and it is the
normal way a MySQL procedure hands rows back. It can hand back more than
one.

```console runnable
$ mysql learner -t -e "set @b = 0; set @c = 100; call m_out(5, @b, @c); select @b, @c;"
+------+------+
| @b   | @c   |
+------+------+
|   10 |  105 |
+------+------+
```

Output parameters are read through session variables rather than through
the row a Postgres call returns.

```console runnable
$ mysql learner -t -e "call m_rows()"
+-----------+
| first_set |
+-----------+
|         1 |
+-----------+
+------------+
| second_set |
+------------+
|          2 |
+------------+
```

Two result sets from one call, which no Postgres routine of any kind can
produce. A client library receives them in order and has to ask for the
next one.

The output parameter rule is the opposite of the Postgres one. A literal
is refused rather than required.

```console runnable
$ mysql learner -e "call m_out(5, 1, 1)" 2>&1; echo "exit $?"
ERROR 1414 (42000) at line 1: OUT or INOUT argument 2 for routine learner.m_out is not a variable or NEW pseudo-variable in BEFORE trigger
exit 1
```

Which is the better rule. The wrong number of arguments is caught by name
and count.

```console runnable
$ mysql learner -e "call m_hello()" 2>&1; echo "exit $?"
ERROR 1318 (42000) at line 1: Incorrect number of arguments for PROCEDURE learner.m_hello; expected 1, got 0
exit 1
```

And the two refusals from mixing up the kinds are the same mistake with
much less helpful messages.

```console runnable
$ mysql learner -e "call m_fn(2)" 2>&1; echo "exit $?"
ERROR 1305 (42000) at line 1: PROCEDURE learner.m_fn does not exist
exit 1
```

```console runnable
$ mysql learner -e "select m_hello(2)" 2>&1; echo "exit $?"
ERROR 1305 (42000) at line 1: FUNCTION learner.m_hello does not exist
exit 1
```

Both say the routine does not exist, because MySQL looks up procedures and
functions in separate namespaces and simply did not find one of the kind
asked for. There is no hint telling you to use the other word.

## Transaction control in MySQL

The permission is not conditional. A procedure may commit whenever it
likes, including from inside a transaction the client started. What
Postgres refuses, MySQL does, and the consequences are worth seeing
before you rely on it.

A function, on the other hand, cannot, and that refusal comes at creation.

```console runnable
$ cat m3.sql
delimiter $$
create function m_fcommit() returns int deterministic
begin
  commit;
  return 1;
end$$
delimiter ;
```

```console runnable
$ mysql learner < m3.sql 2>&1; echo "exit $?"
ERROR 1422 (HY000) at line 2: Explicit or implicit commit is not allowed in stored function or trigger.
exit 1
```

The message is blunter than the Postgres one and covers triggers in the
same breath.

```console runnable
$ cat m4.sql
delimiter $$
create trigger m_tr after insert on m_log for each row
begin
  commit;
end$$
delimiter ;
```

```console runnable
$ mysql learner < m4.sql 2>&1; echo "exit $?"
ERROR 1422 (HY000) at line 2: Explicit or implicit commit is not allowed in stored function or trigger.
exit 1
```

So on the question this lesson is named for the two engines agree
completely. A function cannot end a transaction. They disagree about
everything around it.

```console runnable
$ cat m2.sql
delimiter $$
create procedure m_commit()
begin
  insert into m_log values (1, 'first');
  commit;
  insert into m_log values (2, 'second');
  rollback;
  insert into m_log values (3, 'third');
end$$
delimiter ;
```

```console runnable
$ mysql learner < m2.sql; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -t -e "truncate m_log; call m_commit(); select seq, note from m_log order by seq;"
+------+--------+
| seq  | note   |
+------+--------+
|    1 | first  |
|    2 | second |
|    3 | third  |
+------+--------+
```

All three rows. That deserves a careful read, because the body contains a
rollback between the second and third inserts and the second row survived
it. The reason is that autocommit is on, so the commit in the middle of
the body ended the only transaction there was, and the insert after it was
its own transaction committed the moment it finished. The rollback had
nothing to undo. In MySQL a rollback in a procedure body does nothing at
all unless something started a transaction.

Now the same procedure called inside a transaction the client started.

```console runnable
$ mysql learner -t -e "truncate m_log; start transaction; insert into m_log values (90, 'the client row'); call m_commit(); rollback; select seq, note from m_log order by seq;"
+------+----------------+
| seq  | note           |
+------+----------------+
|    1 | first          |
|    2 | second         |
|    3 | third          |
|   90 | the client row |
+------+----------------+
```

Four rows, including the client's own, and the client's rollback undid
nothing. The procedure's commit committed the client's insert, exactly as
the nested Postgres reading did, and then the client's rollback found no
transaction to abort. This is the behaviour Postgres refuses outright with
its invalid termination error, and seeing it work is a good argument for
the refusal. A caller who wraps a call in a transaction has no way to know
whether the procedure will respect it.

With an explicit start the rollback does what it says.

```console runnable
$ cat m5.sql
delimiter $$
create procedure m_tx()
begin
  start transaction;
  insert into m_log values (1, 'inside a started transaction');
  rollback;
  start transaction;
  insert into m_log values (2, 'kept');
  commit;
end$$
create procedure m_sp()
begin
  start transaction;
  insert into m_log values (10, 'before the savepoint');
  savepoint s1;
  insert into m_log values (11, 'after the savepoint');
  rollback to savepoint s1;
  commit;
end$$
delimiter ;
```

```console runnable
$ mysql learner < m5.sql; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -t -e "truncate m_log; call m_tx(); select seq, note from m_log order by seq;"
+------+------+
| seq  | note |
+------+------+
|    2 | kept |
+------+------+
```

```console runnable
$ mysql learner -t -e "truncate m_log; call m_sp(); select seq, note from m_log order by seq;"
+------+----------------------+
| seq  | note                 |
+------+----------------------+
|   10 | before the savepoint |
+------+----------------------+
```

The savepoint behaves as savepoints do, and the row written after it is
gone while the one before it stays.

Data definition is the other way a transaction ends without anybody asking.

```console runnable
$ cat m8.sql
delimiter $$
create procedure m_ddl()
begin
  insert into m_log values (50, 'before the ddl');
  create table if not exists m_tmp (a int);
  insert into m_log values (51, 'after the ddl');
end$$
delimiter ;
```

```console runnable
$ mysql learner < m8.sql; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -t -e "drop table if exists m_tmp; truncate m_log; start transaction; call m_ddl(); rollback; select seq, note from m_log order by seq;"
+------+----------------+
| seq  | note           |
+------+----------------+
|   50 | before the ddl |
|   51 | after the ddl  |
+------+----------------+
```

Both rows survived a rollback, because the create table in the middle
committed everything before it. Over a hundred statements in MySQL do
this. It is the reason a MySQL migration cannot be wrapped in a
transaction and the reason a procedure that mixes data definition with
data cannot be trusted to be atomic.

## The MySQL batch pattern

The handler is not optional here, because there is no equivalent of the
Postgres behaviour where an unhandled error aborts the transaction
cleanly. A procedure that fails in the middle of a started transaction
leaves it open.

```console runnable
$ cat m7.sql
delimiter $$
create procedure m_fail()
begin
  declare exit handler for sqlexception
    begin
      rollback;
      select 'the handler rolled it back' as said;
    end;
  start transaction;
  insert into m_log values (20, 'the first row');
  insert into m_log values (21, repeat('x', 100));
  commit;
end$$
delimiter ;
```

```console runnable
$ mysql learner < m7.sql; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -t -e "truncate m_log; call m_fail(); select count(*) as rows_left from m_log;"
+----------------------------+
| said                       |
+----------------------------+
| the handler rolled it back |
+----------------------------+
+-----------+
| rows_left |
+-----------+
|         0 |
+-----------+
```

The second insert is too long for the column, the handler rolled the
transaction back and reported it, and the row written before the failure
is gone. That is the shape every MySQL batch procedure takes.

```console runnable
$ cat m6.sql
delimiter $$
create procedure m_bat(sz int)
begin
  declare n int default 0;
  declare moved int default 1;
  declare exit handler for sqlexception
    begin
      rollback;
      resignal;
    end;
  while moved > 0 do
    start transaction;
    update m_t1 set done = 1 where done = 0 order by id limit sz;
    set moved = row_count();
    commit;
    if moved > 0 then
      set n = n + 1;
    end if;
  end while;
  select n as batches, (select count(*) from m_t1 where done = 1) as rows_done;
end$$
delimiter ;
```

```console runnable
$ mysql learner < m6.sql; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -t -e "call m_bat(5000)"
+---------+-----------+
| batches | rows_done |
+---------+-----------+
|       4 |     20000 |
+---------+-----------+
```

Four batches of five thousand over twenty thousand rows, each its own
transaction, with the handler there to roll back and re raise if anything
goes wrong. The structure is the same as the Postgres one with two
differences: the transaction is started explicitly rather than inherited,
and the loop is a while rather than a bare loop with an exit.

The engine has a session variable that makes every commit a chained one,
which is the clause Postgres puts on the statement.

```console runnable
$ mysql learner -NB -e "select @@autocommit, @@completion_type"
1	NO_CHAIN
```

The default is the plain behaviour. And unlike Postgres, MySQL does ship
procedures of its own.

```console runnable
$ mysql learner -NB -e "select routine_type, count(*) from information_schema.routines where routine_schema = 'sys' group by 1 order by 1"
FUNCTION	22
PROCEDURE	26
```

Twenty six procedures and twenty two functions in the helper schema, which
is a working library of procedures to read if you want examples.

## The same job in SQLite

There is nothing to compare. SQLite has no procedural language and no way
to store a routine, so the parser stops at the second word.

```console runnable
$ sqlite3 pc.db "create procedure p1() begin select 1; end;" 2>&1; echo "exit $?"
Error: in prepare, near "procedure": syntax error
  create procedure p1() begin select 1; end;
         ^--- error here
exit 1
```

```console runnable
$ sqlite3 pc.db "call p1()" 2>&1; echo "exit $?"
Error: in prepare, near "call": syntax error
  call p1()
  ^--- error here
exit 1
```

The word that calls one is not a word the parser knows either. The
transaction statements exist, but not inside anything the file can hold.

```console runnable
$ sqlite3 pc.db "create trigger tr1 after insert on t1 begin commit; end;" 2>&1; echo "exit $?"
Error: in prepare, near "commit": syntax error
  create trigger tr1 after insert on t1 begin commit; end;
                                error here ---^
exit 1
```

A trigger body is restricted to data statements, and a commit is not one.
Nothing in the build has a name suggesting either feature.

```console runnable
$ sqlite3 pc.db "select count(*) from pragma_function_list where name like '%proc%' or name like '%commit%'"
0
```

Which leaves the batch job where it belongs in an embedded database, in
the program that opened the file. The equivalent of everything in this
lesson is a loop in the application with a transaction per pass.

```console runnable
$ cat s1.sql
begin;
update t1 set done = 1 where id = 1;
commit;
begin;
update t1 set done = 1 where id = 2;
commit;
select count(*) as done_rows from t1 where done = 1;
```

```console runnable
$ sqlite3 -table pc.db < s1.sql; echo "exit $?"
+-----------+
| done_rows |
+-----------+
| 2         |
+-----------+
exit 0
```

Two transactions, two rows, and the whole of the engine's answer to
transaction control is that the application does it. That is not a gap for
an embedded database. There is no server to run a procedure in and no
second connection to be isolated from, so the only place a batch loop
could live is the application, which is where it is.

## What to remember

A procedure differs from a function in one way that matters. It is called
on its own rather than inside a statement, and because nothing is waiting
for a value it is allowed to end the transaction. Everything else about
procedures follows from that.

The kind is recorded in the catalogue and the server enforces it both ways.
A procedure in a select list is refused with a hint telling you to use
call, a function called with call is refused with a hint telling you to use
select, and the drop statement has to name the right kind or name neither.

A procedure with output parameters returns record whatever the number of
them, and a client call has to supply a placeholder value for every one.
From inside a procedural body the call statement takes a variable instead,
which is how a procedure hands a value back to a procedural caller.

A commit in a procedure is allowed only when the call is the outermost
thing happening. Inside a client transaction block it is refused, inside a
function it is refused, inside a trigger it is refused, and two statements
sent in one round trip count as a transaction block.

A block with an exception section is a savepoint, and a commit cannot run
with a savepoint open. Putting a handler around a whole batch loop turns
every commit in it into a caught error and rolls back the work with it,
silently. The handler goes inside the loop and the commit stays outside it.

There are no autonomous transactions. A commit anywhere in a call stack
commits everything written so far by every caller in it, so transaction
control belongs in the top level job and not in the helpers it calls.

A commit ends the current transaction and starts a fresh one with the
session defaults. The and chain clause keeps the isolation level and the
read only and deferrable settings instead, and it is the only way to hold
them across a batch.

A plain cursor does not survive a commit, because a portal belongs to its
transaction. A holdable one does, at the cost of being materialised at the
commit. Batching by key range avoids the question.

Vacuum and create index concurrently still cannot run from a procedure
body even after a commit. A job that needs both has to be a procedure plus
a client that calls it.

The measurement is that a batch loop with a commit per batch does the same
row work in several transactions rather than one. What that buys is that
other sessions see the work as it lands, locks are released as it goes,
and the oldest snapshot the server has to preserve keeps moving. The cost
of not doing it grows with the size of the job, which is why it is the
first thing to reach for on a table large enough to matter.

MySQL allows transaction control in a procedure with no conditions at all,
including inside a transaction the client started, where the procedure's
commit silently commits the caller's work. Its functions and triggers
cannot commit, which is the one point the two engines agree on. Its data
definition statements commit by themselves. And SQLite has neither
procedures nor a procedural language, so the loop lives in the application.

```quiz
id: pc-q1
question: A procedure is allowed to commit and a function is not. What is the reason?
options:
  - text: A procedure is called on its own, so no statement is waiting for a value from it, while a function is always called from inside a statement that is inside a transaction
    correct: true
    explain: The permission follows from the call site rather than from any property of the body. A function runs as part of evaluating a statement, and ending the transaction under that statement is not something the server can make sense of, so a commit is refused wherever a function body appears. This is why a function that only calls a procedure which commits is also refused, with the context stack naming both.
  - text: A procedure body is compiled with transaction control enabled, which the create statement for a function does not do
    why: There is no such option on either statement. The two kinds are compiled by the same language handler and the difference is recorded as one letter in the catalogue.
  - text: A procedure runs in its own background worker, which has a transaction of its own to commit
    why: A procedure runs in the calling backend like everything else. Nothing about it is backgrounded or parallel.
  - text: A function may commit too, as long as it is declared volatile and returns void
    why: Neither the volatility mark nor the return type changes this. A function body that commits is refused whatever it is declared as.
```

```quiz
id: pc-q2
question: You put a procedure call in a select list and the server refuses it. What does the message say, and what decides it?
options:
  - text: It says the routine is a procedure and hints that a call statement should be used, and the decision comes from the kind recorded in the catalogue rather than from anything the body does
    correct: true
    explain: The server reads the one letter kind column and refuses on that alone, so a procedure whose body is a single select still cannot be used as a function. The mirror image is a function called with the call statement, which is refused with a hint telling you to use select. The drop statement enforces the same distinction, and the form that names neither kind accepts both.
  - text: It says the function does not exist, because procedures are kept in a separate namespace that a select list cannot reach
    why: That is the MySQL behaviour, where both mistakes produce an unhelpful message about a routine that does not exist. Postgres keeps both kinds in one catalogue and names the problem precisely.
  - text: It accepts the call and returns null, since a procedure returns void
    why: It is refused outright. The return type of void is not the reason and plays no part in the check.
  - text: It says the procedure cannot be used in a select list because it contains transaction control
    why: The refusal has nothing to do with the body. A procedure with no transaction control anywhere in it is refused in exactly the same way.
```

```quiz
id: pc-q3
question: A procedure is declared with one input and two output parameters. What does a client call have to pass, and what is the procedure's return type?
options:
  - text: Three values, with anything at all for the two output ones, and the return type is record
    correct: true
    explain: A client call has to supply a value for every argument including the output ones, because the parser matches the call against the argument list by length; the values passed for the output parameters are discarded. The return type is record whatever the number of output parameters, which differs from a function, where a single output parameter gives the function that parameter's own type. Leaving the placeholders out produces a message saying the procedure does not exist.
  - text: One value, because output parameters are supplied by the procedure
    why: That is the rule in most other engines and in PL/pgSQL itself, but not for a call sent by a client. Leaving them out makes the call fail to match the procedure at all.
  - text: Three values, and the return type is the type of the first output parameter
    why: The placeholders are right but the return type is not. A procedure with output parameters always reports record, even when there is only one of them.
  - text: One value, and the return type is void with the outputs read from session variables afterwards
    why: Session variables are how MySQL returns output parameters. A Postgres call returns the output parameters as a row.
```

```quiz
id: pc-q4
question: A procedure that commits works when called on its own but fails with an invalid transaction termination error when a client sends a select and the call in one round trip. Why?
options:
  - text: Several statements in one round trip are wrapped in an implicit transaction block, and a procedure may commit only when the call is the outermost thing happening
    correct: true
    explain: The rule is about whether a transaction block is open, not about whether the word begin was typed. A client that sends two statements together opens one implicitly, so the commit inside the procedure would be ending a transaction the client believes it owns. The fix is to send the call on its own. The same refusal comes from an explicit begin, from inside a function and from inside a trigger.
  - text: The select left a snapshot open which the commit cannot discard
    why: A snapshot is not what blocks the commit. A call sent on its own after any number of earlier statements works perfectly well.
  - text: The implicit transaction block takes a savepoint, and a commit cannot run with a savepoint open
    why: Savepoints are what an exception section takes, and that is a different refusal with a different message. An implicit transaction block takes none.
  - text: The procedure has to be declared as not atomic for this to work, and the declaration is only honoured outside a transaction block
    why: There is no such declaration in Postgres. A procedural body is non atomic and a standard SQL body is atomic, and neither is something the author writes.
```

```quiz
id: pc-q5
question: A batch loop inside a procedure is wrapped in a block with an exception section so that one bad batch does not abandon the job. What happens to the commits in that loop?
options:
  - text: Every one of them fails with a message about committing while a subtransaction is active, the handler catches it, and the handler then rolls the work back to the savepoint the block took on entry
    correct: true
    explain: An exception section is implemented as a savepoint, which is a subtransaction, and a commit cannot end a transaction with one open. The failure is caught by the very handler that caused it, so nothing in the output says anything went wrong, and the rollback to the entry savepoint discards the work the loop had done. The handler belongs inside the loop around the work, with the commit outside it.
  - text: They succeed, because the savepoint is released before each commit runs
    why: Nothing releases it. The savepoint is held for as long as the block is being executed, and the commit is inside the block.
  - text: They succeed, but each one releases the savepoint so the handler can no longer catch anything after the first batch
    why: The commits do not succeed at all. The refusal arrives on the first one.
  - text: The procedure is refused at creation, since the compiler sees a commit inside a block that has a handler
    why: It is created without a word of complaint. The check happens when the commit runs, which is what makes the mistake so easy to ship.
```

```quiz
id: pc-q6
question: Procedure A inserts a row and calls procedure B, which inserts a row and commits. A then rolls back. What is in the table?
options:
  - text: Both rows, because B's commit committed A's insert along with its own and A's rollback had nothing left to undo
    correct: true
    explain: There are no autonomous transactions in Postgres. A and B were running in the same transaction, because there is no other transaction for them to have been in, so a commit anywhere in the call stack commits everything written so far by every caller in it. This is why transaction control belongs in the top level job rather than in the helpers it calls, and why a library of procedures whose leaves commit cannot be composed.
  - text: Only B's row, since B's commit started a nested transaction of its own that A's rollback could not reach
    why: Nothing nested happened. A's insert was in the same transaction as B's and was committed with it.
  - text: Only A's row, because the rollback in A undid everything B did
    why: The rollback could not undo a committed write. Both rows were already committed when it ran.
  - text: Neither row, because A's rollback is the outermost statement and wins
    why: A rollback cannot reach past a commit. The rollback found a fresh transaction with nothing in it.
```

```quiz
id: pc-q7
question: What does the and chain clause on a commit inside a procedure do?
options:
  - text: It starts the next transaction with the same isolation level and read only and deferrable settings as the one just committed, rather than with the session defaults
    correct: true
    explain: A plain commit ends the transaction and the next one takes the session defaults, so an isolation level the procedure set for itself is lost. The chained form carries the characteristics over, which is the only way to hold one isolation level across a batch job that commits between batches. The isolation level can be set inside a body at all only right after a commit, because at the top of a body the call itself has already counted as a query.
  - text: It keeps the current snapshot across the commit, so the procedure carries on reading the data as it was
    why: Nothing carries a snapshot across a commit. The new transaction takes a new snapshot, which is the whole point of committing between batches.
  - text: It commits and then releases the connection, so a client pool can hand it to somebody else
    why: Releasing the connection is a third form of the statement in the standard, and it is not what the chain clause does. Postgres does not implement the release form at all.
  - text: It makes the commit asynchronous, so the procedure does not wait for the write to reach disk
    why: That is what the synchronous commit setting controls. The chain clause has nothing to do with durability.
```

```quiz
id: pc-q8
question: A procedure opens a cursor, fetches a row, commits, and fetches again. What happens?
options:
  - text: The second fetch fails saying the cursor does not exist, because a portal belongs to its transaction and the commit took it
    correct: true
    explain: The message names an unnamed portal rather than the variable, because a cursor declared in a procedural body is named by the server. So the obvious batch job shape, which is to open a cursor and commit every thousand rows, does not work. A holdable cursor survives, but PL/pgSQL has no syntax for declaring one so it has to go through a string, and it is materialised at the commit. Batching by key range avoids the question entirely.
  - text: The second fetch returns the next row, because a cursor declared in a procedure is automatically holdable
    why: Nothing is automatically holdable. The default is a cursor that ends with its transaction, and the declaration syntax that would change this is not available in the procedural language.
  - text: The commit is refused, because an open cursor counts as a subtransaction
    why: An open cursor is not a subtransaction. The commit succeeds and it is the fetch after it that fails.
  - text: The second fetch returns the first row again, because the cursor was reopened by the new transaction
    why: Nothing reopens it. The portal is gone and the fetch has nothing to read from.
```

```quiz
id: pc-q9
question: In MySQL, a client starts a transaction, inserts a row, and calls a procedure whose body commits. The client then rolls back. What is the result?
options:
  - text: Everything is committed, including the client's own row, and the rollback does nothing
    correct: true
    explain: MySQL puts no conditions on transaction control in a procedure, so the commit in the body ended the transaction the client had started and committed the client's insert with it. The rollback then found no transaction to abort. Postgres refuses this situation outright with its invalid transaction termination error, and seeing the MySQL behaviour work is the best argument for that refusal, because a caller has no way to know whether a procedure will respect the transaction it was given.
  - text: The call is refused, because a procedure may not commit inside a transaction the client started
    why: That is the Postgres rule. MySQL allows the commit with no check at all.
  - text: The procedure's writes are committed and the client's row is rolled back
    why: There is nothing to separate them. They were in the same transaction and the commit took all of it.
  - text: The commit inside the body is silently ignored while a client transaction is open
    why: It is not ignored. It commits, which is exactly the problem.
```

```task
id: p-pc-make
title: "What a procedure is, and what it is not"
folder: /home/learner/lab/pc-make
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pc-make
  rm -f /home/learner/lab/pc-make/kinds.txt /home/learner/lab/pc-make/refuse.txt /home/learner/lab/pc-make/args.txt /home/learner/lab/pc-make/drops.txt
goal: |
  Create five routines, four of them procedures and one a function, and
  find out what the server records about each and what it refuses. Write
  four files.

  1. `kinds.txt` -- a label line, then the tally of routine kinds in the two
     system schemas, then the count of procedures and of functions in those
     schemas, then the catalogue row of each of your five routines giving the
     kind and the return type and the argument list with its modes, then the
     printed definition of the one that takes an integer and raises a notice.
  2. `refuse.txt` -- a label line and six refusals with their exit statuses,
     which are a procedure in a select list, a function called with the call
     statement, a call of a procedure with no parentheses, a call of a
     procedure with two output parameters that supplies only the input one, a
     procedure whose body is a bare select, and a procedure whose body
     returns a value.
  3. `args.txt` -- a label line, the row a call with an inout parameter
     returns, the row a call with two output parameters returns, the
     catalogue rows of a procedure with one inout parameter and a function
     with the same argument list, and then one line each from a call using a
     default, a call supplying both arguments, a call with named arguments, a
     variadic call, both halves of an overloaded pair, and the two procedures
     from the first file that raise a notice.
  4. `drops.txt` -- a label line and six attempts with their exit statuses,
     which are a drop of an overloaded procedure with no argument list, a
     drop of each half of that pair by its argument list, a drop of a
     procedure using the word function, a drop of a function using the word
     procedure, and a drop that names neither kind.
hints:
  - 'Count the routine kinds only within pg_catalog and information_schema, or your own routines will be in the tally and the answer will change as you work.'
  - 'Keep every body in a file of its own and create it with psql -f, so that the body can be read before it is created.'
  - 'A call that raises a notice and nothing else is cleanest captured with psql -q, which leaves the notice and drops the command tag.'
  - 'A capture whose first line would be an aligned header needs a label line of your own before it, so that the file starts in the first column.'
solution: |
  cd /home/learner/lab/pc-make
  rm -f kinds.txt refuse.txt args.txt drops.txt
  psql -tAc "select 'drop routine if exists ' || p.oid::regprocedure || ' cascade;' from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'w\_%'" > wdrop.sql
  psql -q -f wdrop.sql
  psql -q -c "drop table if exists w_log cascade" 2>/dev/null
  psql -q -c "create table w_log (seq int, note text)"
  cat > w1.sql <<'SW1'
  create procedure w_hello(n int) language plpgsql as $$
  begin
    raise notice 'called with %', n;
  end;
  $$;
  create procedure w_out(a int, inout b int) language plpgsql as $$
  begin
    b := a * b;
  end;
  $$;
  create procedure w_o2(a int, out b int, out c text) language plpgsql as $$
  begin
    b := a + 1;
    c := 'the text';
  end;
  $$;
  create procedure w_none() language plpgsql as $$
  begin
    raise notice 'no arguments';
  end;
  $$;
  create function w_fn(n int) returns int language plpgsql as $$
  begin
    return n * 2;
  end;
  $$;
  SW1
  psql -q -f w1.sql
  echo "the kinds in the catalogue:" > kinds.txt
  psql -tA -F '|' -c "select prokind, count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('pg_catalog','information_schema') group by 1 order by 1" >> kinds.txt
  psql -tA -F '|' -c "select count(*) filter (where prokind = 'p') as procedures, count(*) filter (where prokind = 'f') as functions from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('pg_catalog','information_schema')" >> kinds.txt
  psql -tA -F '|' -c "select proname, prokind, prorettype::regtype, pg_get_function_identity_arguments(oid) from pg_proc where proname like 'w\_%' order by 1" >> kinds.txt
  psql -tAc "select pg_get_functiondef(oid) from pg_proc where proname = 'w_hello'" >> kinds.txt
  echo "a procedure in a select list:" > refuse.txt
  psql -c "select w_hello(7)" >> refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  psql -c "call w_fn(7)" >> refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  psql -c "call w_none" >> refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  psql -c "call w_o2(5)" >> refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  cat > w2.sql <<'SW2'
  create procedure w_bare() language plpgsql as $$
  begin
    select seq from w_log order by seq;
  end;
  $$;
  SW2
  psql -q -f w2.sql
  psql -c "call w_bare()" >> refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  cat > w3.sql <<'SW3'
  create procedure w_retval() language plpgsql as $$
  begin
    return 1;
  end;
  $$;
  SW3
  psql -v ON_ERROR_STOP=1 -f w3.sql >> refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  cat > w4.sql <<'SW4'
  create procedure w_def(a int, b int default 10) language plpgsql as $$
  begin
    raise notice 'a % b %', a, b;
  end;
  $$;
  create procedure w_var(variadic xs int[]) language plpgsql as $$
  begin
    raise notice 'got % values summing to %', array_length(xs, 1), (select sum(x) from unnest(xs) x);
  end;
  $$;
  create procedure w_over(a int) language plpgsql as $$
  begin
    raise notice 'the integer one';
  end;
  $$;
  create procedure w_over(a text) language plpgsql as $$
  begin
    raise notice 'the text one';
  end;
  $$;
  create procedure w_one(inout a int) language plpgsql as $$
  begin
    a := a + 1;
  end;
  $$;
  create function w_fone(inout a int) returns int language plpgsql as $$
  begin
    a := a + 1;
  end;
  $$;
  SW4
  psql -q -f w4.sql
  echo "the inout call:" > args.txt
  psql -c "call w_out(3, 4)" >> args.txt
  psql -c "call w_o2(5, null, null)" >> args.txt
  psql -tA -F '|' -c "select proname, prokind, prorettype::regtype from pg_proc where proname in ('w_one','w_fone','w_o2') order by 1" >> args.txt
  psql -q -c "call w_def(1)" >> args.txt 2>&1
  psql -q -c "call w_def(1, 2)" >> args.txt 2>&1
  psql -q -c "call w_def(b => 5, a => 1)" >> args.txt 2>&1
  psql -q -c "call w_var(1, 2, 3)" >> args.txt 2>&1
  psql -q -c "call w_over(1)" >> args.txt 2>&1
  psql -q -c "call w_over('x')" >> args.txt 2>&1
  psql -q -c "call w_hello(7)" >> args.txt 2>&1
  psql -q -c "call w_none()" >> args.txt 2>&1
  echo "dropping an overloaded procedure:" > drops.txt
  psql -c "drop procedure w_over" >> drops.txt 2>&1
  echo "exit $?" >> drops.txt
  psql -c "drop procedure w_over(int)" >> drops.txt 2>&1
  echo "exit $?" >> drops.txt
  psql -c "drop procedure w_over(text)" >> drops.txt 2>&1
  echo "exit $?" >> drops.txt
  psql -c "drop function w_def(int, int)" >> drops.txt 2>&1
  echo "exit $?" >> drops.txt
  psql -c "drop procedure w_fn(int)" >> drops.txt 2>&1
  echo "exit $?" >> drops.txt
  psql -c "drop routine w_def(int, int)" >> drops.txt 2>&1
  echo "exit $?" >> drops.txt
checks:
  - name: "What the catalogue records about each kind"
    run: cd /home/learner/lab/pc-make && test -s kinds.txt && cat kinds.txt
    expect: |
      the kinds in the catalogue:
      a|161
      f|3237
      w|15
      0|3237
      w_fn|f|integer|n integer
      w_hello|p|void|IN n integer
      w_none|p|void|
      w_o2|p|record|IN a integer, OUT b integer, OUT c text
      w_out|p|record|IN a integer, INOUT b integer
      CREATE OR REPLACE PROCEDURE public.w_hello(IN n integer)
       LANGUAGE plpgsql
      AS $procedure$
      begin
        raise notice 'called with %', n;
      end;
      $procedure$
  - name: "Six refusals with their statuses"
    run: cd /home/learner/lab/pc-make && test -s refuse.txt && cat refuse.txt
    expect: |
      a procedure in a select list:
      ERROR:  w_hello(integer) is a procedure
      LINE 1: select w_hello(7)
                     ^
      HINT:  To call a procedure, use CALL.
      exit 1
      ERROR:  w_fn(integer) is not a procedure
      LINE 1: call w_fn(7)
                   ^
      HINT:  To call a function, use SELECT.
      exit 1
      ERROR:  syntax error at end of input
      LINE 1: call w_none
                         ^
      exit 1
      ERROR:  procedure w_o2(integer) does not exist
      LINE 1: call w_o2(5)
                   ^
      HINT:  No procedure matches the given name and argument types. You might need to add explicit type casts.
      exit 1
      ERROR:  query has no destination for result data
      HINT:  If you want to discard the results of a SELECT, use PERFORM instead.
      CONTEXT:  PL/pgSQL function w_bare() line 3 at SQL statement
      exit 1
      psql:w3.sql:5: ERROR:  RETURN cannot have a parameter in a procedure
      LINE 3:   return 1;
                       ^
      exit 3
  - name: "Every argument list a procedure can take"
    run: cd /home/learner/lab/pc-make && test -s args.txt && cat args.txt
    expect: |
      the inout call:
       b  
      ----
       12
      (1 row)

       b |    c     
      ---+----------
       6 | the text
      (1 row)

      w_fone|f|integer
      w_o2|p|record
      w_one|p|record
      NOTICE:  a 1 b 10
      NOTICE:  a 1 b 2
      NOTICE:  a 1 b 5
      NOTICE:  got 3 values summing to 6
      NOTICE:  the integer one
      NOTICE:  the text one
      NOTICE:  called with 7
      NOTICE:  no arguments
  - name: "Dropping the right kind by the right name"
    run: cd /home/learner/lab/pc-make && test -s drops.txt && cat drops.txt
    expect: |
      dropping an overloaded procedure:
      ERROR:  procedure name "w_over" is not unique
      HINT:  Specify the argument list to select the procedure unambiguously.
      exit 1
      DROP PROCEDURE
      exit 0
      DROP PROCEDURE
      exit 0
      ERROR:  w_def(integer, integer) is not a function
      exit 1
      ERROR:  w_fn(integer) is not a procedure
      exit 1
      DROP ROUTINE
      exit 0
```

```task
id: p-pc-commit
title: "Committing inside a procedure, and the three places it is refused"
folder: /home/learner/lab/pc-commit
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pc-commit
  rm -f /home/learner/lab/pc-commit/commit.txt /home/learner/lab/pc-commit/blocked.txt /home/learner/lab/pc-commit/savepoint.txt /home/learner/lab/pc-commit/nested.txt
goal: |
  Build a log table `x_log` and drive transaction control from inside
  procedures. Write four files.

  1. `commit.txt` -- a label line, the notice a procedure that commits twice
     raises with the number of rows left afterwards, then what a procedure
     that commits and then rolls back and then writes again returns, with the
     rows it left behind.
  2. `blocked.txt` -- a label line and four refusals with their exit
     statuses and the row count after each of the first three, which are the
     same call inside an explicit transaction block, the same call sent in
     one round trip after a select, the same call made from inside a
     function, and an insert that fires a trigger whose function commits.
  3. `savepoint.txt` -- a label line, the notice a commit inside a plain
     nested block raises with the rows left afterwards, then the notice a
     commit inside a block with an exception section raises with the rows
     left, then the same for a procedure whose whole body has an exception
     section, and then the refusal a plain SQL procedure body meets with its
     status.
  4. `nested.txt` -- a label line, the notices a procedure calling a
     procedure that commits raises with the rows left after the outer one
     rolls back, then the three notices a procedure using a chained commit
     raises with the rows left, then the notice and refusal a cursor fetched
     after a commit gives with its status, then the two notices a holdable
     cursor gives, and then the refusal a vacuum inside a procedure meets
     with its status.
hints:
  - 'A commit is allowed only when the call is the outermost thing happening, so test the refusals by putting the same call somewhere that is not.'
  - 'Two statements sent to the client in one command are wrapped in a transaction block, which is enough to produce the refusal.'
  - 'An exception section is a savepoint, so write one procedure with a plain nested block and one with a handler and compare the rows left behind.'
  - 'PL/pgSQL has no syntax for declaring a holdable cursor, so declare and fetch that one through a string with the execute statement.'
solution: |
  cd /home/learner/lab/pc-commit
  rm -f commit.txt blocked.txt savepoint.txt nested.txt
  psql -tAc "select 'drop routine if exists ' || p.oid::regprocedure || ' cascade;' from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'x\_%'" > xdrop.sql
  psql -q -f xdrop.sql
  psql -q -c "drop table if exists x_log cascade" 2>/dev/null
  psql -q -c "create table x_log (seq int, note text)"
  cat > x1.sql <<'SX1'
  create procedure x_commit() language plpgsql as $$
  begin
    insert into x_log values (1, 'first');
    commit;
    insert into x_log values (2, 'second');
    commit;
    raise notice 'two commits done';
  end;
  $$;
  create procedure x_rb() language plpgsql as $$
  begin
    insert into x_log values (10, 'kept');
    commit;
    insert into x_log values (11, 'thrown away');
    rollback;
    insert into x_log values (12, 'kept too');
  end;
  $$;
  SX1
  psql -q -f x1.sql
  echo "two commits in one call:" > commit.txt
  psql -q -c "truncate x_log"
  psql -q -c "call x_commit()" >> commit.txt 2>&1
  psql -tAc "select count(*) as rows_after from x_log" >> commit.txt
  psql -q -c "truncate x_log"
  psql -c "call x_rb()" >> commit.txt 2>&1
  psql -tA -F '|' -c "select seq, note from x_log order by 1" >> commit.txt
  cat > x2.sql <<'SX2'
  create function x_wrap() returns void language plpgsql as $$
  begin
    call x_commit();
  end;
  $$;
  create function x_trg() returns trigger language plpgsql as $$
  begin
    commit;
    return new;
  end;
  $$;
  SX2
  psql -q -f x2.sql
  echo "the call inside a transaction block:" > blocked.txt
  psql -q -c "truncate x_log"
  psql -q -c "begin; call x_commit(); commit;" >> blocked.txt 2>&1
  echo "exit $?" >> blocked.txt
  psql -tAc "select count(*) as rows_after from x_log" >> blocked.txt
  psql -q -c "truncate x_log"
  psql -q -c "select 1; call x_commit();" >> blocked.txt 2>&1
  echo "exit $?" >> blocked.txt
  psql -tAc "select count(*) as rows_after from x_log" >> blocked.txt
  psql -q -c "truncate x_log"
  psql -c "select x_wrap()" >> blocked.txt 2>&1
  echo "exit $?" >> blocked.txt
  psql -tAc "select count(*) as rows_after from x_log" >> blocked.txt
  psql -q -c "create trigger x_log_tr after insert on x_log for each row execute function x_trg()"
  psql -c "insert into x_log values (1, 'x')" >> blocked.txt 2>&1
  echo "exit $?" >> blocked.txt
  psql -q -c "drop trigger x_log_tr on x_log"
  cat > x3.sql <<'SX3'
  create procedure x_blk() language plpgsql as $$
  begin
    insert into x_log values (20, 'row');
    begin
      commit;
    end;
    raise notice 'a plain block committed';
  end;
  $$;
  create procedure x_exc() language plpgsql as $$
  begin
    insert into x_log values (30, 'row');
    begin
      commit;
    exception when others then
      raise notice 'state % message %', sqlstate, sqlerrm;
    end;
  end;
  $$;
  create procedure x_exc2() language plpgsql as $$
  begin
    insert into x_log values (40, 'row');
    commit;
  exception when others then
    raise notice 'state % message %', sqlstate, sqlerrm;
  end;
  $$;
  SX3
  psql -q -f x3.sql
  echo "a plain nested block:" > savepoint.txt
  psql -q -c "truncate x_log"
  psql -q -c "call x_blk()" >> savepoint.txt 2>&1
  psql -tAc "select count(*) as rows_after from x_log" >> savepoint.txt
  psql -q -c "truncate x_log"
  psql -q -c "call x_exc()" >> savepoint.txt 2>&1
  psql -tAc "select count(*) as rows_after from x_log" >> savepoint.txt
  psql -q -c "truncate x_log"
  psql -q -c "call x_exc2()" >> savepoint.txt 2>&1
  psql -tAc "select count(*) as rows_after from x_log" >> savepoint.txt
  cat > x4.sql <<'SX4'
  create procedure x_sqlc() language sql begin atomic
    insert into x_log values (50, 'row');
    commit;
  end;
  SX4
  psql -v ON_ERROR_STOP=1 -f x4.sql >> savepoint.txt 2>&1
  echo "exit $?" >> savepoint.txt
  cat > x5.sql <<'SX5'
  create procedure x_inner() language plpgsql as $$
  begin
    insert into x_log values (2, 'the inner row');
    commit;
    raise notice 'the inner procedure committed';
  end;
  $$;
  create procedure x_outer() language plpgsql as $$
  begin
    insert into x_log values (1, 'the outer row');
    call x_inner();
    raise notice 'back in the outer procedure';
    rollback;
  end;
  $$;
  create procedure x_chain() language plpgsql as $$
  begin
    insert into x_log values (1, 'a');
    commit;
    set transaction isolation level repeatable read;
    raise notice 'after the set the level is %', current_setting('transaction_isolation');
    insert into x_log values (2, 'b');
    commit and chain;
    raise notice 'after a chained commit the level is %', current_setting('transaction_isolation');
    insert into x_log values (3, 'c');
    commit;
    raise notice 'after a plain commit the level is %', current_setting('transaction_isolation');
  end;
  $$;
  create procedure x_cur() language plpgsql as $$
  declare
    c cursor for select seq from x_log order by seq;
    r record;
  begin
    open c;
    fetch c into r;
    raise notice 'first seq %', r.seq;
    commit;
    fetch c into r;
    raise notice 'second seq %', r.seq;
    close c;
  end;
  $$;
  create procedure x_hold() language plpgsql as $$
  declare
    r record;
  begin
    execute 'declare xh cursor with hold for select seq from x_log order by seq';
    execute 'fetch next from xh' into r;
    raise notice 'first seq %', r.seq;
    commit;
    execute 'fetch next from xh' into r;
    raise notice 'second seq % after the commit', r.seq;
    execute 'close xh';
  end;
  $$;
  create procedure x_vac() language plpgsql as $$
  begin
    insert into x_log values (60, 'row');
    commit;
    vacuum x_log;
  end;
  $$;
  SX5
  psql -q -f x5.sql
  echo "the nested call:" > nested.txt
  psql -q -c "truncate x_log"
  psql -q -c "call x_outer()" >> nested.txt 2>&1
  psql -tA -F '|' -c "select seq, note from x_log order by 1" >> nested.txt
  psql -q -c "truncate x_log"
  psql -q -c "call x_chain()" >> nested.txt 2>&1
  psql -tAc "select count(*) as rows_after from x_log" >> nested.txt
  psql -q -c "truncate x_log"
  psql -q -c "insert into x_log values (1, 'a'), (2, 'b'), (3, 'c')"
  psql -q -c "call x_cur()" >> nested.txt 2>&1
  echo "exit $?" >> nested.txt
  psql -q -c "call x_hold()" >> nested.txt 2>&1
  psql -c "call x_vac()" >> nested.txt 2>&1
  echo "exit $?" >> nested.txt
checks:
  - name: "Committing and rolling back inside a body"
    run: cd /home/learner/lab/pc-commit && test -s commit.txt && cat commit.txt
    expect: |
      two commits in one call:
      NOTICE:  two commits done
      2
      CALL
      10|kept
      12|kept too
  - name: "The three places a commit is refused"
    run: cd /home/learner/lab/pc-commit && test -s blocked.txt && cat blocked.txt
    expect: |
      the call inside a transaction block:
      ERROR:  invalid transaction termination
      CONTEXT:  PL/pgSQL function x_commit() line 4 at COMMIT
      exit 1
      0
       ?column? 
      ----------
              1
      (1 row)

      ERROR:  invalid transaction termination
      CONTEXT:  PL/pgSQL function x_commit() line 4 at COMMIT
      exit 1
      0
      ERROR:  invalid transaction termination
      CONTEXT:  PL/pgSQL function x_commit() line 4 at COMMIT
      SQL statement "call x_commit()"
      PL/pgSQL function x_wrap() line 3 at CALL
      exit 1
      0
      ERROR:  invalid transaction termination
      CONTEXT:  PL/pgSQL function x_trg() line 3 at COMMIT
      exit 1
  - name: "What an exception section costs"
    run: cd /home/learner/lab/pc-commit && test -s savepoint.txt && cat savepoint.txt
    expect: |
      a plain nested block:
      NOTICE:  a plain block committed
      1
      NOTICE:  state 2D000 message cannot commit while a subtransaction is active
      1
      NOTICE:  state 2D000 message cannot commit while a subtransaction is active
      0
      psql:x4.sql:4: ERROR:  COMMIT is not yet supported in unquoted SQL function body
      exit 3
  - name: "Nesting, chaining, cursors and vacuum"
    run: cd /home/learner/lab/pc-commit && test -s nested.txt && cat nested.txt
    expect: |
      the nested call:
      NOTICE:  the inner procedure committed
      NOTICE:  back in the outer procedure
      1|the outer row
      2|the inner row
      NOTICE:  after the set the level is repeatable read
      NOTICE:  after a chained commit the level is repeatable read
      NOTICE:  after a plain commit the level is read committed
      3
      NOTICE:  first seq 1
      ERROR:  cursor "<unnamed portal 1>" does not exist
      CONTEXT:  PL/pgSQL function x_cur() line 10 at FETCH
      exit 1
      NOTICE:  first seq 1
      NOTICE:  second seq 2 after the commit
      ERROR:  VACUUM cannot be executed from a function
      CONTEXT:  SQL statement "vacuum x_log"
      PL/pgSQL function x_vac() line 5 at SQL statement
      exit 1
```

```task
id: p-pc-batch
title: "What a commit per batch buys, and the other two engines"
folder: /home/learner/lab/pc-batch
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pc-batch
  rm -f /home/learner/lab/pc-batch/batch.txt /home/learner/lab/pc-batch/visible.txt /home/learner/lab/pc-batch/mysql.txt /home/learner/lab/pc-batch/sqlite.txt
goal: |
  Build a table `y_t1` of two hundred thousand rows and measure what
  committing between batches actually does, then do the same job in the
  other two engines. Write four files.

  1. `batch.txt` -- a label line, then the notices a batch procedure raises
     when it commits after each pass, reporting the rows each pass moved and
     whether the snapshot moved since the last one and the number of distinct
     transaction ids at the end, then a second label line and the same
     notices from the identical loop with the commit switched off.
  2. `visible.txt` -- a label line, then whether another session can see any
     finished work three seconds into a batch job that commits as it goes,
     then the same reading for the same job with no commits, then the number
     of rows done once it has finished.
  3. `mysql.txt` -- a label line and the status of creating six routines,
     their catalogue rows, the two result sets a procedure returns, an output
     parameter read through a session variable, three refusals with their
     statuses which are an output parameter given a literal and a function
     called with the call statement and a procedure used in a select list,
     then two more refusals with their statuses which are a function that
     commits and a trigger that commits, then the rows a procedure that
     commits and rolls back leaves behind, the same procedure called inside a
     transaction the client started, the rows a procedure that creates a
     table leaves behind a rollback, the batches a batch procedure reports,
     and the two session variables that decide all of this.
  4. `sqlite.txt` -- a label line, three refusals with their exit statuses
     which are a create procedure statement and a call statement and a commit
     inside a trigger body, the count of its functions whose name mentions
     either feature, and the result of a batch loop written as a script of
     transactions with its status.
hints:
  - 'Report whether the snapshot moved rather than the transaction id itself, since the id changes every run and a boolean does not.'
  - 'Run the slow job in the background with its output discarded, sleep, read the table from the foreground, and wait for it before the next one.'
  - 'MySQL needs a client delimiter directive around each body, and its catalogue listing has to be filtered to your own routines or other work will be in it.'
  - 'Filter the MySQL routine listing with a like pattern and an escape clause, since an underscore is a wildcard there.'
solution: |
  cd /home/learner/lab/pc-batch
  rm -f batch.txt visible.txt mysql.txt sqlite.txt
  psql -tAc "select 'drop routine if exists ' || p.oid::regprocedure || ' cascade;' from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname like 'y\_%'" > ydrop.sql
  psql -q -f ydrop.sql
  psql -q -c "drop table if exists y_t1 cascade" 2>/dev/null
  psql -q -c "create table y_t1 (id int primary key, done boolean default false) with (autovacuum_enabled = off)"
  psql -q -c "insert into y_t1 select g from generate_series(1, 200000) g"
  psql -q -c "analyze y_t1"
  cat > y1.sql <<'SY1'
  create procedure y_batch(sz int, docommit boolean) language plpgsql as $$
  declare
    n int := 0;
    moved int;
    prev xid8 := '0';
    cur xid8;
    ids xid8[] := '{}';
  begin
    loop
      update y_t1 set done = true where id > n * sz and id <= (n + 1) * sz;
      get diagnostics moved = row_count;
      exit when moved = 0;
      n := n + 1;
      cur := pg_snapshot_xmin(pg_current_snapshot());
      raise notice 'batch % moved % rows and the snapshot moved %', n, moved, (cur > prev);
      prev := cur;
      ids := ids || pg_current_xact_id();
      if docommit then
        commit;
      end if;
    end loop;
    raise notice 'batches % and distinct transaction ids %', n, (select count(distinct x) from unnest(ids) x);
  end;
  $$;
  create procedure y_slow(docommit boolean) language plpgsql as $$
  declare
    n int;
  begin
    for n in 1 .. 4 loop
      update y_t1 set done = true where id > (n - 1) * 50000 and id <= n * 50000;
      if docommit then
        commit;
      end if;
      perform pg_sleep(2);
    end loop;
  end;
  $$;
  SY1
  psql -q -f y1.sql
  echo "with a commit per batch:" > batch.txt
  psql -q -c "update y_t1 set done = false"
  psql -q -c "call y_batch(50000, true)" >> batch.txt 2>&1
  echo "with no commit at all:" >> batch.txt
  psql -q -c "update y_t1 set done = false"
  psql -q -c "call y_batch(50000, false)" >> batch.txt 2>&1
  echo "what another session sees:" > visible.txt
  psql -q -c "update y_t1 set done = false"
  psql -q -c "call y_slow(true)" > /dev/null 2>&1 < /dev/null &
  sleep 3
  psql -tAc "select count(*) > 0 as the_first_batch_is_visible from y_t1 where done" >> visible.txt
  wait
  psql -q -c "update y_t1 set done = false"
  psql -q -c "call y_slow(false)" > /dev/null 2>&1 < /dev/null &
  sleep 3
  psql -tAc "select count(*) > 0 as anything_is_visible from y_t1 where done" >> visible.txt
  wait
  psql -tAc "select count(*) as rows_done_at_the_end from y_t1 where done" >> visible.txt
  mysql learner -NB -e "select concat('drop ', if(routine_type = 'FUNCTION', 'function', 'procedure'), ' if exists ', routine_name, ';') from information_schema.routines where routine_schema = 'learner' and routine_name like 'n#_%' escape '#'" > ndrop.sql
  mysql learner < ndrop.sql
  mysql learner -e "drop trigger if exists n_tr; drop table if exists n_log; drop table if exists n_tmp; drop table if exists n_t1;"
  mysql learner -e "create table n_log (seq int, note varchar(40))"
  mysql learner -e "set session cte_max_recursion_depth = 30000; create table n_t1 (id int primary key, done tinyint default 0); insert into n_t1 (id) with recursive s (n) as (select 1 union all select n + 1 from s where n < 20000) select n from s;"
  cat > n1.sql <<'SN1'
  delimiter $$
  create procedure n_rows()
  begin
    select 1 as first_set;
    select 2 as second_set;
  end$$
  create procedure n_out(in a int, out b int)
  begin
    set b = a * 2;
  end$$
  create function n_fn(x int) returns int deterministic
  begin
    return x * 2;
  end$$
  create procedure n_commit()
  begin
    insert into n_log values (1, 'first');
    commit;
    insert into n_log values (2, 'second');
    rollback;
    insert into n_log values (3, 'third');
  end$$
  create procedure n_ddl()
  begin
    insert into n_log values (50, 'before the ddl');
    create table if not exists n_tmp (a int);
    insert into n_log values (51, 'after the ddl');
  end$$
  create procedure n_bat(sz int)
  begin
    declare n int default 0;
    declare moved int default 1;
    declare exit handler for sqlexception
      begin
        rollback;
        resignal;
      end;
    while moved > 0 do
      start transaction;
      update n_t1 set done = 1 where done = 0 order by id limit sz;
      set moved = row_count();
      commit;
      if moved > 0 then
        set n = n + 1;
      end if;
    end while;
    select n as batches, (select count(*) from n_t1 where done = 1) as rows_done;
  end$$
  delimiter ;
  SN1
  cat > n2.sql <<'SN2'
  delimiter $$
  create function n_fcommit() returns int deterministic
  begin
    commit;
    return 1;
  end$$
  delimiter ;
  SN2
  cat > n3.sql <<'SN3'
  delimiter $$
  create trigger n_tr after insert on n_log for each row
  begin
    commit;
  end$$
  delimiter ;
  SN3
  echo "creating the MySQL routines:" > mysql.txt
  mysql learner < n1.sql >> mysql.txt 2>&1
  echo "exit $?" >> mysql.txt
  mysql learner -NB -e "select routine_name, routine_type, data_type, is_deterministic, sql_data_access, security_type from information_schema.routines where routine_schema = 'learner' and routine_name like 'n#_%' escape '#' order by 1" >> mysql.txt
  mysql learner -NB -e "call n_rows()" >> mysql.txt 2>&1
  mysql learner -NB -e "set @b = 0; call n_out(5, @b); select @b;" >> mysql.txt 2>&1
  mysql learner -e "call n_out(5, 1)" >> mysql.txt 2>&1
  echo "exit $?" >> mysql.txt
  mysql learner -e "call n_fn(2)" >> mysql.txt 2>&1
  echo "exit $?" >> mysql.txt
  mysql learner -e "select n_rows()" >> mysql.txt 2>&1
  echo "exit $?" >> mysql.txt
  mysql learner < n2.sql >> mysql.txt 2>&1
  echo "exit $?" >> mysql.txt
  mysql learner < n3.sql >> mysql.txt 2>&1
  echo "exit $?" >> mysql.txt
  mysql learner -NB -e "truncate n_log; call n_commit(); select seq, note from n_log order by seq;" >> mysql.txt 2>&1
  mysql learner -NB -e "truncate n_log; start transaction; insert into n_log values (90, 'the client row'); call n_commit(); rollback; select seq, note from n_log order by seq;" >> mysql.txt 2>&1
  mysql learner -NB -e "drop table if exists n_tmp; truncate n_log; start transaction; call n_ddl(); rollback; select seq, note from n_log order by seq;" >> mysql.txt 2>&1
  mysql learner -NB -e "call n_bat(5000)" >> mysql.txt 2>&1
  mysql learner -NB -e "select @@autocommit, @@completion_type" >> mysql.txt
  rm -f pb.db
  sqlite3 pb.db "create table t1 (id integer primary key, done int default 0); insert into t1 (id) values (1), (2), (3);"
  cat > s1.sql <<'SS1'
  begin;
  update t1 set done = 1 where id = 1;
  commit;
  begin;
  update t1 set done = 1 where id = 2;
  commit;
  select count(*) as done_rows from t1 where done = 1;
  SS1
  echo "the SQLite refusals:" > sqlite.txt
  sqlite3 pb.db "create procedure p1() begin select 1; end;" >> sqlite.txt 2>&1
  echo "exit $?" >> sqlite.txt
  sqlite3 pb.db "call p1()" >> sqlite.txt 2>&1
  echo "exit $?" >> sqlite.txt
  sqlite3 pb.db "create trigger tr1 after insert on t1 begin commit; end;" >> sqlite.txt 2>&1
  echo "exit $?" >> sqlite.txt
  sqlite3 pb.db "select count(*) as routine_words from pragma_function_list where name like '%proc%' or name like '%commit%'" >> sqlite.txt
  sqlite3 -table pb.db < s1.sql >> sqlite.txt
  echo "exit $?" >> sqlite.txt
checks:
  - name: "The same loop with and without a commit"
    run: cd /home/learner/lab/pc-batch && test -s batch.txt && cat batch.txt
    expect: |
      with a commit per batch:
      NOTICE:  batch 1 moved 50000 rows and the snapshot moved t
      NOTICE:  batch 2 moved 50000 rows and the snapshot moved t
      NOTICE:  batch 3 moved 50000 rows and the snapshot moved t
      NOTICE:  batch 4 moved 50000 rows and the snapshot moved t
      NOTICE:  batches 4 and distinct transaction ids 4
      with no commit at all:
      NOTICE:  batch 1 moved 50000 rows and the snapshot moved t
      NOTICE:  batch 2 moved 50000 rows and the snapshot moved f
      NOTICE:  batch 3 moved 50000 rows and the snapshot moved f
      NOTICE:  batch 4 moved 50000 rows and the snapshot moved f
      NOTICE:  batches 4 and distinct transaction ids 1
  - name: "What another session sees while it runs"
    run: cd /home/learner/lab/pc-batch && test -s visible.txt && cat visible.txt
    expect: |
      what another session sees:
      t
      f
      200000
  - name: "The same job in MySQL"
    run: cd /home/learner/lab/pc-batch && test -s mysql.txt && cat mysql.txt
    expect: |
      creating the MySQL routines:
      exit 0
      n_bat	PROCEDURE		NO	CONTAINS SQL	DEFINER
      n_commit	PROCEDURE		NO	CONTAINS SQL	DEFINER
      n_ddl	PROCEDURE		NO	CONTAINS SQL	DEFINER
      n_fn	FUNCTION	int	YES	CONTAINS SQL	DEFINER
      n_out	PROCEDURE		NO	CONTAINS SQL	DEFINER
      n_rows	PROCEDURE		NO	CONTAINS SQL	DEFINER
      1
      2
      10
      ERROR 1414 (42000) at line 1: OUT or INOUT argument 2 for routine learner.n_out is not a variable or NEW pseudo-variable in BEFORE trigger
      exit 1
      ERROR 1305 (42000) at line 1: PROCEDURE learner.n_fn does not exist
      exit 1
      ERROR 1305 (42000) at line 1: FUNCTION learner.n_rows does not exist
      exit 1
      ERROR 1422 (HY000) at line 2: Explicit or implicit commit is not allowed in stored function or trigger.
      exit 1
      ERROR 1422 (HY000) at line 2: Explicit or implicit commit is not allowed in stored function or trigger.
      exit 1
      1	first
      2	second
      3	third
      1	first
      2	second
      3	third
      90	the client row
      50	before the ddl
      51	after the ddl
      4	20000
      1	NO_CHAIN
  - name: "The same job in SQLite"
    run: cd /home/learner/lab/pc-batch && test -s sqlite.txt && cat sqlite.txt
    expect: |
      the SQLite refusals:
      Error: in prepare, near "procedure": syntax error
        create procedure p1() begin select 1; end;
               ^--- error here
      exit 1
      Error: in prepare, near "call": syntax error
        call p1()
        ^--- error here
      exit 1
      Error: in prepare, near "commit": syntax error
        create trigger tr1 after insert on t1 begin commit; end;
                                      error here ---^
      exit 1
      0
      +-----------+
      | done_rows |
      +-----------+
      | 2         |
      +-----------+
      exit 0
```
