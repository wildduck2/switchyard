---
id: loops-and-cursors
title: "Loops and cursors"
summary: "A loop is the first thing people reach for in PL/pgSQL and usually the wrong one. This lesson writes every loop the language has, every cursor form it offers, and then measures what the loop actually costs, which turns out to depend entirely on whether the single statement it replaced could have used an index."
minutes: 55
objectives:
  - "Write every loop PL/pgSQL has, and read the two refusals they can give."
  - "Iterate over a query with a FOR loop, and say what the loop cannot see."
  - "Open, fetch, move and close a cursor, and read the five ways it goes wrong."
  - "Use the SQL level cursor statements, and say what WITH HOLD changes."
  - "Explain why a cursor gets a different plan from the same query run plainly."
  - "Measure a loop against the statement it replaced, and say when the gap is large."
---

A loop is the first thing a person reaching for PL/pgSQL writes, and in a
database it is usually the wrong shape for the job, because the server is
already a machine for applying one operation to many rows. That is the
received wisdom and it is mostly right, but it is stated so often and
measured so rarely that nobody can say how wrong a loop actually is. The
last section of this lesson measures it three times with three different
answers, and the useful finding is not that loops are slow. It is that a
loop costs almost nothing when the statement it replaced would have
touched one row anyway, and costs more than fifty times as much when the
statement it replaced was a join the planner could have done once.

Before that there is the machinery, which is worth knowing in full because
half of it is not loops at all. A cursor is the other half: a query the
server holds open so that rows can be taken from it a few at a time, in
either direction, by a function or by the client. Cursors are how a report
that cannot fit in memory is paged through, how a FOR loop is implemented
underneath, and the one piece of PL/pgSQL whose lifetime is tied to the
transaction rather than to the function, which the module on
[[transactions]] has the general rules for.

The lab is the course database with four tables under `~/lab/lo`. The
small one, `lo_t1`, has five rows and is what every readable example uses.
The large ones, `lo_t2` and `lo_t3`, have fifty thousand rows each, one
with an index and one without, and exist for the plan readings and the
measurement. Every function body is kept in a file so that it can be read
before it is created, and the files are ordinary text.

## The loop statements

There are four loop statements and the integer `FOR` is the simplest.

```console runnable
$ cat a1.sql
create function lo_range() returns text language plpgsql as $$
declare
  s text := '';
  i int;
begin
  for i in 1..5 loop
    s := s || i || ' ';
  end loop;
  for i in reverse 5..1 loop
    s := s || i || ' ';
  end loop;
  for i in 1..10 by 3 loop
    s := s || i || ' ';
  end loop;
  return s;
end;
$$;
```

Three loops over the same variable. The first counts up from one to five.
The second has the word `reverse` in it, which counts down, and the bounds
are written in the same order as the first one even though the loop runs
the other way, which catches people. The third has a `by` clause, which is
the step.

```console runnable
$ psql -f a1.sql
CREATE FUNCTION
```

```console runnable
$ psql -tAc "select lo_range()"
1 2 3 4 5 5 4 3 2 1 1 4 7 10 
```

Read the three groups off the one line. The first loop printed one through
five, the second printed five through one, and the third printed one, four,
seven and ten, stopping before eleven because the step overshot the bound.
The loop variable is declared by the loop itself in the usual case, and
here it was declared in the block as well, which is legal and means the
variable keeps its last value after the loop ends.

The other three loops are the conditional one, the bare one, and the
labelled one.

```console runnable
$ cat a2.sql
create function lo_while() returns text language plpgsql as $$
declare
  s text := '';
  n int := 1;
begin
  while n <= 3 loop
    s := s || 'w' || n || ' ';
    n := n + 1;
  end loop;
  n := 0;
  loop
    n := n + 1;
    exit when n > 3;
    continue when n = 2;
    s := s || 'p' || n || ' ';
  end loop;
  <<outer>>
  for i in 1..3 loop
    for j in 1..3 loop
      exit outer when i * j > 2;
      s := s || i || j || ' ';
    end loop;
  end loop;
  return s;
end;
$$;
```

The `while` loop tests before each pass. The bare `loop` has no condition
at all and runs until something leaves it, which is `exit when` here, and
the `continue when` on the line after it skips the rest of that pass
without leaving. The third is two nested loops with a label on the outer
one, and `exit outer` leaves both at once, which is the only reason labels
exist.

```console runnable
$ psql -f a2.sql
CREATE FUNCTION
```

```console runnable
$ psql -tAc "select lo_while()"
w1 w2 w3 p1 p3 11 12 
```

The while loop printed its three passes. The bare loop printed one and
three, because the pass where the counter was two hit the `continue` before
it could print, and the `exit when n > 3` fired on the fourth pass. The
nested pair printed eleven and twelve, which are `i` and `j` concatenated
for the passes before the product of the two exceeded two, and then left
both loops together.

Two of these can be refused. The first is a compile error.

```console runnable
$ cat r1.sql
create function lo_r1() returns int language plpgsql as $$
begin
  exit;
  return 1;
end;
$$;
```

```console runnable
$ psql -f r1.sql; echo "exit $?"
psql:r1.sql:6: ERROR:  EXIT cannot be used outside a loop, unless it has a label
LINE 3:   exit;
          ^
exit 0
```

The refusal names the statement and quotes the line, and the message says
exactly what the rule is, which is that `exit` needs a loop to leave
unless it carries a label. The important part of this block is the last
line. The exit status is zero, because the client was given a file and
nothing told it to stop at the first error, so it reported the failure and
carried on and finished normally. The module on [[psql-in-depth]] has the
setting that changes that, and the general reading is that a script of
creations which prints errors can still exit zero.

The second refusal waits for a caller.

```console runnable
$ cat r2.sql
create function lo_r2() returns int language plpgsql as $$
declare
  n int := 0;
begin
  for i in 1..3 by 0 loop
    n := n + 1;
  end loop;
  return n;
end;
$$;
```

```console runnable
$ psql -f r2.sql
CREATE FUNCTION
```

The creation succeeded. A step of zero is a legal expression and the
compiler does not evaluate it, so the mistake is only found when the loop
is about to run.

```console runnable
$ psql -c "select lo_r2()"; echo "exit $?"
ERROR:  BY value of FOR loop must be greater than zero
CONTEXT:  PL/pgSQL function lo_r2() line 5 at FOR with integer loop variable
exit 1
```

Two lines. The first is the rule, and the second is a context line naming
the function, the line number inside the body, and the kind of statement
that failed, which is spelled out as a `FOR` loop with an integer loop
variable so that it cannot be confused with the other kind of `FOR` loop
that the next section is about.

## A loop over a query

The `FOR` loop that matters in a database is the one whose bounds are a
query rather than two integers.

```console runnable
$ cat a3.sql
create function lo_rows() returns text language plpgsql as $$
declare
  s  text := '';
  r  record;
  nm text;
  q  int;
begin
  for r in select id, name, qty from lo_t1 order by id loop
    s := s || r.id || '=' || r.name || ' ';
  end loop;
  for nm, q in select name, qty from lo_t1 where qty = 0 order by id loop
    s := s || nm || '/' || q || ' ';
  end loop;
  for r in execute 'select count(*) as n from lo_t1' loop
    s := s || 'n' || r.n;
  end loop;
  return s;
end;
$$;
```

Three loops again, and the difference between them is what the loop
variable is. The first declares `r` as a `record`, which is a variable with
no fixed shape that takes whatever columns the query produced, read with a
dot. The second lists two variables instead, and the query's two columns
are assigned to them in order, which saves the dots when the shape is
known. The third runs a string rather than a query, which is the dynamic
form, and the only one of the three where the columns cannot be known until
the string is built.

```console runnable
$ psql -f a3.sql
CREATE FUNCTION
```

```console runnable
$ psql -tAc "select lo_rows()"
1=bolt 2=nut 3=washer 4=screw 5=nail nail/0 n5
```

The first loop walked all five rows in key order. The second found the one
row with a quantity of zero and printed the name and the quantity from the
two separate variables. The third ran its string, which was a count, and
printed the single row it returned through `r.n`. A record variable reaches
a column of a dynamic query by the name the query gave it, which is why the
count was written with an alias.

A loop sets one thing besides its own variable.

```console runnable
$ cat a4.sql
create function lo_found() returns text language plpgsql as $$
declare
  r record;
  n int := 0;
  s text := '';
begin
  for r in select id from lo_t1 where qty > 100 order by id loop
    n := n + 1;
  end loop;
  s := s || 'the empty loop ran ' || n || ' times and found is ' || found::text;
  for r in select id from lo_t1 order by id loop
    n := n + 1;
  end loop;
  s := s || ', after a loop with rows found is ' || found::text;
  return s;
end;
$$;
```

```console runnable
$ psql -f a4.sql
CREATE FUNCTION
```

```console runnable
$ psql -tAc "select lo_found()"
the empty loop ran 0 times and found is false, after a loop with rows found is true
```

`found` is a boolean the language maintains, and after a query loop it says
whether the loop ran at all. The first loop asked for rows with a quantity
over a hundred, found none, ran zero times, and left `found` false. The
second loop ran five times and left it true. The value is overwritten by
the next statement that sets it, which is most of them, so it has to be
read immediately or copied into a variable of your own.

The last loop form walks an array rather than a query.

```console runnable
$ cat a5.sql
create function lo_each() returns text language plpgsql as $$
declare
  s text := '';
  x int;
  p int[];
begin
  foreach x in array array[10, 20, 30] loop
    s := s || x || ' ';
  end loop;
  foreach p slice 1 in array array[[1, 2], [3, 4]] loop
    s := s || p::text || ' ';
  end loop;
  return s;
end;
$$;
```

The first `foreach` takes an array of three integers and gives the loop
variable one element at a time. The second has a `slice 1` clause and an
array of arrays, and the loop variable is an array rather than an integer,
because a slice of one dimension out of a two dimensional array is a one
dimensional array.

```console runnable
$ psql -f a5.sql
CREATE FUNCTION
```

```console runnable
$ psql -tAc "select lo_each()"
10 20 30 {1,2} {3,4} 
```

Three integers from the first loop, then two arrays printed in the array
literal form from the second. A `slice` clause is the only way to walk the
rows of a two dimensional array rather than its elements.

## What the loop does not see

A query loop runs over the rows the query found when it started, and the
cheapest way to prove that is to write a row into the table from inside the
loop.

```console runnable
$ cat a6.sql
create function lo_grow() returns text language plpgsql as $$
declare
  r record;
  n int := 0;
begin
  for r in select id from lo_t1 order by id loop
    n := n + 1;
    if n = 1 then
      insert into lo_t1 values (99, 'late', 1);
    end if;
  end loop;
  delete from lo_t1 where id = 99;
  return 'the loop saw ' || n || ' rows';
end;
$$;
```

The loop walks the five rows and on the first pass inserts a sixth, then
deletes it again at the end so the table is left as it was.

```console runnable
$ psql -f a6.sql
CREATE FUNCTION
```

```console runnable
$ psql -tAc "select lo_grow()"
the loop saw 5 rows
```

```console runnable
$ psql -tAc "select count(*) from lo_t1"
5
```

The loop saw five rows, and the table was back to five afterwards. This is
not a cursor trick or an optimisation: the loop is reading a result that
was fixed when the query started, so a row inserted after that moment is
not in it. The module on [[isolation-levels]] has the general rule, and the
practical reading is that a loop which modifies the table it is walking is
not walking a moving target, which is usually what you wanted and is
occasionally a surprise.

The other thing worth doing inside a loop is catching an error so that one
bad row does not end the whole pass.

```console runnable
$ cat a7.sql
create function lo_try() returns text language plpgsql as $$
declare
  r record;
  s text := '';
begin
  for r in select id, qty from lo_t1 order by id loop
    begin
      s := s || r.id || '=' || (100 / r.qty) || ' ';
    exception
      when division_by_zero then
        s := s || r.id || '=skip ';
    end;
  end loop;
  return s;
end;
$$;
```

The body of the loop is a block of its own with an exception section, which
is what makes the handler apply to one row rather than to the function.
The division is by the quantity, and one of the five rows has a quantity of
zero.

```console runnable
$ psql -f a7.sql
CREATE FUNCTION
```

```console runnable
$ psql -tAc "select lo_try()"
1=10 2=4 3=20 4=2 5=skip 
```

Four rows divided and the fifth was skipped, with the loop carrying on
afterwards. A handler placed on the function instead of inside the loop
would have ended the pass at the first bad row and returned whatever the
handler returned, which is the difference between skipping a row and
abandoning the job. The cost of the inner block is a savepoint per pass,
which the previous lesson measured.

## A cursor in a function

A cursor is a query the server keeps open and hands rows from on request.
In a function it is declared like a variable.

```console runnable
$ cat a8.sql
create function lo_cur() returns text language plpgsql as $$
declare
  c cursor for select id, name from lo_t1 order by id;
  r record;
  s text := '';
begin
  open c;
  loop
    fetch c into r;
    exit when not found;
    s := s || r.id || r.name || ' ';
  end loop;
  close c;
  return s;
end;
$$;
```

The declaration binds a query to the name `c` and nothing runs yet. `open`
runs the query and positions the cursor before the first row. `fetch` takes
one row into a record and moves the cursor forward one. The loop leaves
when `found` is false, which is how a fetch past the last row announces
itself, and `close` releases it.

```console runnable
$ psql -f a8.sql
CREATE FUNCTION
```

```console runnable
$ psql -tAc "select lo_cur()"
1bolt 2nut 3washer 4screw 5nail 
```

The same five rows the query loop produced. Written out like this a cursor
is a query loop with four extra statements, which is why a query loop is
the right default, and the reason to reach for a cursor is one of the three
things a query loop cannot do, which are passing the cursor somewhere else,
moving backwards, and stopping and resuming.

A declaration can take parameters.

```console runnable
$ cat a9.sql
create function lo_param(lim int) returns text language plpgsql as $$
declare
  c cursor (l int) for select id, qty from lo_t1 where qty < l order by id;
  r record;
  s text := '';
begin
  open c(lim);
  loop
    fetch c into r;
    exit when not found;
    s := s || r.id || ':' || r.qty || ' ';
  end loop;
  close c;
  return s;
end;
$$;
```

The name `c` now takes one argument, and the query uses it. The `open`
statement supplies the value, so the same declaration serves any bound.

```console runnable
$ psql -f a9.sql
CREATE FUNCTION
```

```console runnable
$ psql -tAc "select lo_param(11)"
1:10 3:5 5:0 
```

Three rows under eleven. A parameterised cursor is how one declaration
covers a family of queries without building a string, and the parameter is
a real parameter rather than text pasted into the query.

The third form adds the word `scroll`, which says the cursor can move
backwards.

```console runnable
$ cat a10.sql
create function lo_move() returns text language plpgsql as $$
declare
  c scroll cursor for select id from lo_t1 order by id;
  r record;
  s text := '';
begin
  open c;
  move 2 from c;
  fetch c into r;
  s := s || 'after moving two ' || r.id || ' ';
  fetch prior from c into r;
  s := s || 'prior ' || r.id || ' ';
  fetch last from c into r;
  s := s || 'last ' || r.id || ' ';
  fetch absolute 2 from c into r;
  return s || 'absolute two ' || r.id;
end;
$$;
```

Four kinds of movement. `move 2 from c` advances two rows without returning
them, which is how a page is skipped. `fetch prior` goes back one.
`fetch last` goes to the end, and `fetch absolute 2` goes to a row by
position.

```console runnable
$ psql -f a10.sql
CREATE FUNCTION
```

```console runnable
$ psql -tAc "select lo_move()"
after moving two 3 prior 2 last 5 absolute two 2
```

Read the four values. After moving past the first two rows the next fetch
returned the third. `prior` then returned the second. `last` returned the
fifth. `absolute 2` returned the second again, counting from one. A cursor
without the `scroll` word may still be able to move backwards if the plan
happens to allow it, and may refuse, which the SQL level section below
proves both ways.

## Updating the row the cursor is on

A cursor knows where it is, and an update can say so instead of repeating
the key.

```console runnable
$ cat a11.sql
create function lo_current() returns text language plpgsql as $$
declare
  c cursor for select id, qty from lo_t1 where qty = 0 for update;
  r record;
  n int := 0;
begin
  open c;
  loop
    fetch c into r;
    exit when not found;
    update lo_t1 set qty = 1 where current of c;
    n := n + 1;
  end loop;
  close c;
  return 'updated ' || n;
end;
$$;
create function lo_nofor() returns text language plpgsql as $$
declare
  c cursor for select id, qty from lo_t1 where qty = 1;
  r record;
begin
  open c;
  fetch c into r;
  update lo_t1 set qty = 0 where current of c;
  close c;
  return 'updated through a cursor with no for update';
end;
$$;
```

Two functions. The first declares its cursor `for update`, walks the rows
with a quantity of zero, and updates each one with `where current of c`,
which means the row this cursor is positioned on. The second does the same
thing with no `for update` anywhere.

```console runnable
$ psql -f a11.sql
CREATE FUNCTION
CREATE FUNCTION
```

```console runnable
$ psql -tAc "select lo_current()"
updated 1
```

```console runnable
$ psql -tAc "select qty from lo_t1 where id = 5"
1
```

One row updated, and the quantity of that row is now one.

```console runnable
$ psql -tAc "select lo_nofor()"
updated through a cursor with no for update
```

```console runnable
$ psql -tAc "select qty from lo_t1 where id = 5"
0
```

The second function worked too, and the quantity is back to zero. This is
the surprise worth keeping: `where current of` does not require the cursor
to have been declared `for update`. What `for update` buys is the row lock,
which the module on [[locking]] covers, and what `where current of` needs is
only that the cursor is positioned on a row of a table that can be
identified, which is a different requirement. Leaving out `for update` means
another transaction can change the row between the fetch and the update.

## The five ways a cursor goes wrong

Four of them are refusals and the fifth is silent, which makes it the one
to remember.

```console runnable
$ cat a12.sql
create function lo_twice() returns text language plpgsql as $$
declare
  c cursor for select id from lo_t1;
begin
  open c;
  open c;
  return 'no';
end;
$$;
create function lo_closed() returns text language plpgsql as $$
declare
  c cursor for select id from lo_t1;
begin
  open c;
  close c;
  close c;
  return 'no';
end;
$$;
```

```console runnable
$ psql -f a12.sql
CREATE FUNCTION
CREATE FUNCTION
```

```console runnable
$ psql -c "select lo_twice()"; echo "exit $?"
ERROR:  cursor "<unnamed portal 1>" already in use
CONTEXT:  PL/pgSQL function lo_twice() line 6 at OPEN
exit 1
```

Opening a cursor that is already open gives a refusal naming the portal
rather than the variable. A cursor declared in a function with no name of
its own gets one from the server, printed here as an unnamed portal with a
number, and that is the name every error about it will use. The context
line gives the function, the line and the statement, which is how the
portal is traced back to a variable.

```console runnable
$ psql -c "select lo_closed()"; echo "exit $?"
ERROR:  cursor "<unnamed portal 1>" does not exist
CONTEXT:  PL/pgSQL function lo_closed() line 7 at CLOSE
exit 1
```

Closing a cursor twice gives the same portal name and a different message,
which is that it does not exist. A closed cursor is gone rather than
reusable, so a loop that closes and reopens has to open again rather than
rewind.

```console runnable
$ cat r3.sql
create function lo_r3() returns int language plpgsql as $$
declare
  c cursor for select id from lo_t1;
  r record;
begin
  fetch c into r;
  return r.id;
end;
$$;
```

```console runnable
$ psql -f r3.sql
CREATE FUNCTION
```

```console runnable
$ psql -c "select lo_r3()"; echo "exit $?"
ERROR:  cursor variable "c" is null
CONTEXT:  PL/pgSQL function lo_r3() line 6 at FETCH
exit 1
```

Fetching from a cursor that was never opened is a third message, and this
one names the variable rather than the portal, because without an open
there is no portal. A bound cursor variable holds nothing until `open` puts
a portal in it, which is why the message says the variable is null.

```console runnable
$ cat r4.sql
create function lo_r4() returns text language plpgsql as $$
declare
  c cursor for select id from lo_t1;
begin
  open c;
  update lo_t1 set qty = qty where current of c;
  close c;
  return 'no';
end;
$$;
```

```console runnable
$ psql -f r4.sql
CREATE FUNCTION
```

```console runnable
$ psql -c "select lo_r4()"; echo "exit $?"
ERROR:  cursor "<unnamed portal 1>" is not positioned on a row
CONTEXT:  SQL statement "update lo_t1 set qty = qty where current of c"
PL/pgSQL function lo_r4() line 6 at SQL statement
exit 1
```

An update with `where current of` before any fetch gives a fourth message,
and this context stack is two lines rather than one, because the failing
thing was a SQL statement inside the body and the server reports the
statement and then the function that ran it.

The fifth one does not fail at all.

```console runnable
$ cat a13.sql
create function lo_wrong() returns text language plpgsql as $$
declare
  c cursor for select id, name from lo_t1 order by id;
  a int;
begin
  open c;
  fetch c into a;
  close c;
  return 'got ' || a;
end;
$$;
```

```console runnable
$ psql -f a13.sql
CREATE FUNCTION
```

```console runnable
$ psql -tAc "select lo_wrong()"
got 1
```

The cursor selects two columns and the fetch has one target. The function
returned the first column and said nothing about the second. There is no
warning and no setting that produces one for a fetch, so a query that grows
a column will silently start filling a variable with the wrong value. The
previous lesson had the same trap for `select into` and a check that catches
it there; for a cursor fetch, counting the targets is the only defence.

## Leaving early, and handing a cursor to the client

A cursor loop usually wants to stop on a condition rather than on the end
of the rows.

```console runnable
$ cat a16.sql
create function lo_early() returns text language plpgsql as $$
declare
  c cursor for select id from lo_t1 order by id;
  r record;
  s text := '';
begin
  open c;
  <<walk>>
  loop
    fetch c into r;
    exit walk when not found or r.id > 3;
    s := s || r.id || ' ';
  end loop;
  close c;
  return s || 'stopped';
end;
$$;
```

The loop is labelled and the exit condition is two tests joined by `or`,
the first being the end of the rows and the second a value in the row. The
order matters, because `r` is undefined when the fetch found nothing, so
the `not found` test has to come first.

```console runnable
$ psql -f a16.sql
CREATE FUNCTION
```

```console runnable
$ psql -tAc "select lo_early()"
1 2 3 stopped
```

Three rows and then the word that follows the loop. Written the other way
round the function would read a column of a record that holds nothing,
which is an error rather than a false test.

The other thing a cursor can do is leave the function.

```console runnable
$ cat a14.sql
create function lo_open(nm text) returns refcursor language plpgsql as $$
declare
  c refcursor := nm;
begin
  open c for select id, name from lo_t1 order by id;
  return c;
end;
$$;
```

The return type is `refcursor`, which is a cursor name rather than a cursor.
The variable is set to the name the caller asked for, and `open c for` runs
a query the declaration did not name, which is the unbound form.

```console runnable
$ psql -f a14.sql
CREATE FUNCTION
```

```console runnable
$ psql -c "begin" -c "select lo_open('mycur')" -c "fetch 2 from mycur" -c "move all in mycur" -c "fetch all from mycur" -c "close mycur" -c "commit"
BEGIN
 lo_open 
---------
 mycur
(1 row)

 id | name 
----+------
  1 | bolt
  2 | nut
(2 rows)

MOVE 3
 id | name 
----+------
(0 rows)

CLOSE CURSOR
COMMIT
```

Read the client session. The function returned the string `mycur`, which is
now the name of an open cursor in this transaction, and the next statement
fetched two rows from it by that name without the function being involved.
`move all in mycur` moved to the end and reported having passed three rows,
which is the `MOVE` tag with a count. `fetch all` then returned zero rows,
because the cursor is at the end. This is how a function hands a large
result to a client without materialising it, and the whole arrangement
lives inside one transaction.

The unbound form also takes a string.

```console runnable
$ cat a15.sql
create function lo_dyn(col text) returns text language plpgsql as $$
declare
  c refcursor;
  r record;
  s text := '';
begin
  open c for execute format('select %I as v from lo_t1 order by id', col);
  loop
    fetch c into r;
    exit when not found;
    s := s || r.v || ' ';
  end loop;
  close c;
  return s;
end;
$$;
```

`open c for execute` runs a built string, and `format` with the `%I`
placeholder quotes the column name as an identifier.

```console runnable
$ psql -f a15.sql
CREATE FUNCTION
```

```console runnable
$ psql -tAc "select lo_dyn('name')"
bolt nut washer screw nail 
```

The names, because the column asked for was the name column. Compare the
failure, which is where the dynamic form earns its warning.

```console runnable
$ psql -c "select lo_dyn('nosuch')"; echo "exit $?"
ERROR:  column "nosuch" does not exist
LINE 1: select nosuch as v from lo_t1 order by id
               ^
QUERY:  select nosuch as v from lo_t1 order by id
CONTEXT:  PL/pgSQL function lo_dyn(text) line 7 at OPEN
exit 1
```

Four lines. The error is the ordinary unknown column message, the `LINE`
and caret show the string the function built rather than anything the
author wrote, and the `QUERY` line prints that string in full. A dynamic
cursor moves the mistake from creation time to call time and from the
author's text to a string, which is why it is the last resort rather than
the first.

## Cursors at the SQL level

Every statement above has a form a client can type, and the first thing to
know is the transaction rule.

```console runnable
$ psql -c "declare oc cursor for select id from lo_t1"; echo "exit $?"
ERROR:  DECLARE CURSOR can only be used in transaction blocks
exit 1
```

One line and no context, because the statement never reached a function. A
cursor is a thing inside a transaction, so declaring one outside a
transaction block is refused rather than silently committed, and the module
on [[transactions]] has the reason, which is that a cursor outside a
transaction would have nothing to hold its snapshot.

```console runnable
$ psql -c "begin" -c "fetch 1 nosuch" -c "rollback"; echo "exit $?"
BEGIN
ERROR:  cursor "nosuch" does not exist
ROLLBACK
exit 0
```

A fetch from a name that does not exist is the same message the function
gave, and the block as a whole exits zero because the client was told three
statements and the third one succeeded.

The fetch statement has more forms than the function syntax uses.

```console runnable
$ cat b2.sql
begin;
declare fc scroll cursor for select id from lo_t1 order by id;
fetch next fc;
fetch relative 2 fc;
fetch relative -1 fc;
move forward 1 in fc;
fetch forward all fc;
fetch first fc;
close fc;
select count(*) as open_cursors from pg_cursors;
commit;
```

Seven statements. `next` is one row forward and is the default.
`relative 2` is two rows forward from where it is, and `relative -1` is
one back.
`move forward 1 in fc` advances without returning. `fetch forward all`
returns everything left. `fetch first` goes back to the beginning.

```console runnable
$ psql -f b2.sql
BEGIN
DECLARE CURSOR
 id 
----
  1
(1 row)

 id 
----
  3
(1 row)

 id 
----
  2
(1 row)

MOVE 1
 id 
----
  4
  5
(2 rows)

 id 
----
  1
(1 row)

CLOSE CURSOR
 open_cursors 
--------------
            0
(1 row)

COMMIT
```

Read the values down the block. Row one, then row three, then row two, then
a `MOVE 1` tag with no rows, then rows four and five together, then row one
again. The count of open cursors after the close is zero, which is the
catalogue view that lists them.

A cursor's query does not have to be a table.

```console runnable
$ psql -c "begin" -c "declare vc cursor for values (1, 'a'), (2, 'b')" -c "fetch all vc" -c "rollback"
BEGIN
DECLARE CURSOR
 column1 | column2 
---------+---------
       1 | a
       2 | b
(2 rows)

ROLLBACK
```

A values list has no column names, so the cursor produced the names the
server invents for a values list, which are `column1` and `column2`.

```console runnable
$ psql -c "begin" -c "declare c1 cursor for select 1" -c "declare c2 cursor for select 2" -c "select count(*) as open_cursors from pg_cursors" -c "close all" -c "select count(*) as open_cursors from pg_cursors" -c "commit"
BEGIN
DECLARE CURSOR
DECLARE CURSOR
 open_cursors 
--------------
            2
(1 row)

CLOSE CURSOR ALL
 open_cursors 
--------------
            0
(1 row)

COMMIT
```

Two cursors declared, the view showing both, then one statement that closes
every cursor in the session and a count of zero afterwards. `close all` is
the cleanup a long function wants in its exception handler.

Two of the cursors above moved backwards and these two cannot.

```console runnable
$ psql -c "begin" -c "declare hc cursor for select qty, count(*) from lo_t1 group by qty" -c "move 2 in hc" -c "fetch backward 1 hc" -c "commit"; echo "exit $?"
BEGIN
DECLARE CURSOR
MOVE 2
ERROR:  cursor can only scan forward
HINT:  Declare it with SCROLL option to enable backward scan.
ROLLBACK
exit 0
```

The cursor is over a grouped query. The `move 2` worked, because forward is
always possible, and the backward fetch was refused with a message saying
the cursor can only scan forward and a hint naming the option that would
have changed it. The reason is the plan: a grouped query is computed by a
node that cannot be run in reverse, and rather than materialise the whole
result the server declares the cursor forward only. The whole statement
block exits zero again, with the transaction rolled back by the client.

```console runnable
$ psql -c "begin" -c "declare nsc no scroll cursor for select id from lo_t1 order by id" -c "fetch 2 nsc" -c "fetch backward 1 nsc" -c "commit"; echo "exit $?"
BEGIN
DECLARE CURSOR
 id 
----
  1
  2
(2 rows)

ERROR:  cursor can only scan forward
HINT:  Declare it with SCROLL option to enable backward scan.
ROLLBACK
exit 0
```

The same refusal with nothing grouped, because this cursor carries the
words `no scroll`, which asks for it explicitly. The two rows before the
refusal show the forward fetches working. Asking for `no scroll` is a
promise that saves the server from materialising anything, and the saving
is real on a large query.

```console runnable
$ psql -c "begin" -c "declare ic insensitive cursor for select id from lo_t1" -c "declare bc binary cursor for select id from lo_t1" -c "select name, is_holdable, is_binary, is_scrollable from pg_cursors order by name" -c "commit"
BEGIN
DECLARE CURSOR
DECLARE CURSOR
 name | is_holdable | is_binary | is_scrollable 
------+-------------+-----------+---------------
 bc   | f           | t         | t
 ic   | f           | f         | t
(2 rows)

COMMIT
```

Three columns of the cursor catalogue for two cursors declared with the
other two options. `insensitive` is accepted and changes nothing, because
every Postgres cursor is already insensitive to other people's changes,
which the next section measures. `binary` sets the binary flag, which means
the rows come back in the server's internal format rather than as text, and
is for a client that asked for it. Both of them are scrollable here, which
is the server deciding the plan allows it rather than anybody asking.

## What a cursor sees, and how long it lives

A cursor holds a snapshot, and an update made after it was declared is
invisible to it.

```console runnable
$ cat b1.sql
begin;
declare sc cursor for select id, qty from lo_t1 order by id;
fetch 2 sc;
update lo_t1 set qty = 999 where id = 4;
fetch all sc;
rollback;
```

Two rows fetched, then a row further down the table is set to a wild value,
then the rest of the rows are fetched.

```console runnable
$ psql -f b1.sql
BEGIN
DECLARE CURSOR
 id | qty 
----+-----
  1 |  10
  2 |  25
(2 rows)

UPDATE 1
 id | qty 
----+-----
  3 |   5
  4 |  40
  5 |   0
(3 rows)

ROLLBACK
```

```console runnable
$ psql -tAc "select qty from lo_t1 where id = 4"
40
```

Read the second result. The row with an identifier of four came back with
its original quantity of forty rather than the nine hundred and ninety nine
that had just been written by the same transaction. The cursor is reading
the snapshot its query started with, and the transaction's own later writes
are not in it. The last line confirms the rollback left the table alone.
This is the whole reason a cursor is safe to page a report through: the
report cannot change under you, including from your own writes.

The exception is a cursor declared to outlive its transaction.

```console runnable
$ cat b3.sql
begin;
declare hc cursor with hold for select id, qty from lo_t1 order by id;
fetch 1 hc;
commit;
update lo_t1 set qty = 777 where id = 3;
select name, is_holdable, is_binary, is_scrollable from pg_cursors;
fetch all hc;
close hc;
update lo_t1 set qty = 5 where id = 3;
select count(*) as open_cursors from pg_cursors;
```

```console runnable
$ psql -f b3.sql
BEGIN
DECLARE CURSOR
 id | qty 
----+-----
  1 |  10
(1 row)

COMMIT
UPDATE 1
 name | is_holdable | is_binary | is_scrollable 
------+-------------+-----------+---------------
 hc   | t           | f         | t
(1 row)

 id | qty 
----+-----
  2 |  25
  3 |   5
  4 |  40
  5 |   0
(4 rows)

CLOSE CURSOR
UPDATE 1
 open_cursors 
--------------
            0
(1 row)
```

The words `with hold` are the difference. The first fetch happened inside
the transaction, the commit ended that transaction, and the fetch after it
still worked. Read the quantity of the row with an identifier of three in
the second result: five, not the seven hundred and seventy seven that was
written between the commit and the fetch. A held cursor is materialised at
commit, meaning the server computed the whole remaining result and stored
it, so it is both immune to later writes and no longer cheap. The
catalogue row shows the holdable flag set, which is the only one of the
three flags a person chose.

```console runnable
$ psql -c "begin" -c "declare nc cursor for select id from lo_t1 order by id" -c "commit" -c "fetch 2 nc"; echo "exit $?"
BEGIN
DECLARE CURSOR
COMMIT
ERROR:  cursor "nc" does not exist
exit 1
```

Without those two words the cursor is gone at commit and the fetch is the
same does-not-exist message, with a status of one because this was the last
statement.

```console runnable
$ psql -c "begin" -c "declare pc cursor with hold for select id from lo_t1" -c "commit" -c "select name, statement from pg_cursors" -c "close all"
BEGIN
DECLARE CURSOR
COMMIT
 name |                      statement                       
------+------------------------------------------------------
 pc   | declare pc cursor with hold for select id from lo_t1
(1 row)

CLOSE CURSOR ALL
```

The catalogue keeps the text of the declaration, which is the one place to
look when a session has cursors nobody can account for. The module on
[[monitoring]] has the rest of the per session views.

## The plan a cursor gets

The same query planned for a cursor and planned plainly can come out
differently, and there is a setting that says why.

```console runnable
$ psql -tA -F '|' -c "select name, setting, context from pg_settings where name = 'cursor_tuple_fraction'"
cursor_tuple_fraction|0.1|user
```

One tenth. The number is the fraction of the result the planner should
assume will actually be fetched, and any user can change it. A plain query
is planned on the assumption that every row will be wanted, so the cheapest
total cost wins. A cursor is planned on the assumption that a tenth will be
wanted, so a plan that produces its first rows quickly can win even if
finishing it would cost more.

```console runnable
$ psql -c "explain (costs off) select id from lo_t2 where v % 2 = 0 order by v"
          QUERY PLAN           
-------------------------------
 Sort
   Sort Key: v
   ->  Seq Scan on lo_t2
         Filter: ((v % 2) = 0)
(4 rows)
```

Planned plainly, the fifty thousand row table is read sequentially, filtered
and sorted. That is the cheapest way to produce all of it.

```console runnable
$ psql -c "begin" -c "explain (costs off) declare x1 cursor for select id from lo_t2 where v % 2 = 0 order by v" -c "rollback"
BEGIN
              QUERY PLAN               
---------------------------------------
 Index Scan using lo_t2_v_idx on lo_t2
   Filter: ((v % 2) = 0)
(2 rows)

ROLLBACK
```

The same query declared as a cursor gets an index scan with the filter
applied on top and no sort at all, because walking the index returns the
rows already in order and the first row arrives immediately. Finishing that
plan would cost more than the sequential scan plus sort, which is exactly
the trade the setting describes.

A join shows the same thing more sharply.

```console runnable
$ psql -c "explain (costs off) select lo_t2.id from lo_t2 join lo_t3 on lo_t3.k = lo_t2.id order by lo_t2.id"
               QUERY PLAN                
-----------------------------------------
 Sort
   Sort Key: lo_t2.id
   ->  Hash Join
         Hash Cond: (lo_t3.k = lo_t2.id)
         ->  Seq Scan on lo_t3
         ->  Hash
               ->  Seq Scan on lo_t2
(7 rows)
```

Planned plainly, a hash join under a sort.

```console runnable
$ psql -c "begin" -c "explain (costs off) declare x2 cursor for select lo_t2.id from lo_t2 join lo_t3 on lo_t3.k = lo_t2.id order by lo_t2.id" -c "rollback"
BEGIN
                   QUERY PLAN                    
-------------------------------------------------
 Merge Join
   Merge Cond: (lo_t2.id = lo_t3.k)
   ->  Index Only Scan using lo_t2_pkey on lo_t2
   ->  Sort
         Sort Key: lo_t3.k
         ->  Seq Scan on lo_t3
(6 rows)

ROLLBACK
```

Declared as a cursor, a merge join with an index only scan on one side, and
the sort has moved inside to the other input. A merge join can produce its
first row without reading either input to the end, which is what a
fast-start plan means.

```console runnable
$ psql -c "begin" -c "set cursor_tuple_fraction = 1.0" -c "explain (costs off) declare x3 cursor for select lo_t2.id from lo_t2 join lo_t3 on lo_t3.k = lo_t2.id order by lo_t2.id" -c "rollback"
BEGIN
SET
               QUERY PLAN                
-----------------------------------------
 Sort
   Sort Key: lo_t2.id
   ->  Hash Join
         Hash Cond: (lo_t3.k = lo_t2.id)
         ->  Seq Scan on lo_t3
         ->  Hash
               ->  Seq Scan on lo_t2
(7 rows)

ROLLBACK
```

With the fraction set to one, which says every row will be fetched, the
cursor gets the plain plan back. Nothing about the query changed and
nothing about the data changed; the planner was simply told a different
thing about how much of the answer would be read. The module on
[[explain-and-the-planner]] has the cost model this is an input to, and the
practical use of the setting is a session that pages through results and
wants the first page fast.

## What a loop actually costs

Everything above is machinery. This section is the reason to prefer a
statement, measured rather than asserted.

```console runnable
$ cat a17.sql
create function lo_loop() returns int language plpgsql as $$
declare
  r record;
  n int := 0;
begin
  for r in select id from lo_t2 order by id loop
    update lo_t2 set v = v + 1 where id = r.id;
    n := n + 1;
  end loop;
  return n;
end;
$$;
create function lo_set() returns int language plpgsql as $$
declare
  n int;
begin
  update lo_t2 set v = v + 1;
  get diagnostics n = row_count;
  return n;
end;
$$;
create function lo_bucket(a numeric, b numeric) returns text language plpgsql as $$
begin
  return case when a > 50 * b then 'more than fifty times as long'
              when a > 5 * b then 'between five and fifty times as long'
              else 'within five times of the one statement' end;
end;
$$;
create function lo_ratio() returns text language plpgsql as $$
declare
  t0 timestamptz;
  a numeric;
  b numeric;
  r record;
  n int;
  s text := '';
begin
  t0 := clock_timestamp();
  for r in select id from lo_t2 order by id loop
    update lo_t2 set v = v + 1 where id = r.id;
  end loop;
  a := extract(epoch from clock_timestamp() - t0);
  t0 := clock_timestamp();
  update lo_t2 set v = v + 1;
  b := extract(epoch from clock_timestamp() - t0);
  s := s || 'fifty thousand updates by key took ' || lo_bucket(a, b) || E'\n';
  delete from lo_t4;
  t0 := clock_timestamp();
  for r in select id, v from lo_t2 order by id limit 20000 loop
    insert into lo_t4 values (r.id, r.v);
  end loop;
  a := extract(epoch from clock_timestamp() - t0);
  delete from lo_t4;
  t0 := clock_timestamp();
  insert into lo_t4 select id, v from lo_t2 order by id limit 20000;
  b := extract(epoch from clock_timestamp() - t0);
  s := s || 'twenty thousand inserts took ' || lo_bucket(a, b) || E'\n';
  t0 := clock_timestamp();
  for r in select id from lo_t2 order by id limit 300 loop
    select count(*) into n from lo_t3 where k = r.id;
  end loop;
  a := extract(epoch from clock_timestamp() - t0);
  t0 := clock_timestamp();
  perform count(*) from (select id from lo_t2 order by id limit 300) x join lo_t3 on lo_t3.k = x.id;
  b := extract(epoch from clock_timestamp() - t0);
  return s || 'three hundred lookups with no index took ' || lo_bucket(a, b);
end;
$$;
```

Four functions. `lo_loop` walks fifty thousand keys and updates each row by
its key. `lo_set` updates the whole table in one statement and reads the
row count out of the diagnostics. `lo_bucket` turns a pair of elapsed
times into one of three phrases, so that the lesson prints a comparison
rather than a timing that would differ on every machine. `lo_ratio` runs
three pairs of the same work and reports which bucket each pair fell into.

```console runnable
$ psql -f a17.sql
CREATE FUNCTION
CREATE FUNCTION
CREATE FUNCTION
CREATE FUNCTION
```

First, prove the two do the same amount of work.

```console runnable
$ psql -tA -F '|' -c "select pg_stat_reset_single_table_counters('lo_t2'::regclass) is null as reset" -c "select lo_loop() as loop_rows" -c "select pg_stat_force_next_flush() is null as flushed" -c "select n_tup_upd from pg_stat_user_tables where relname = 'lo_t2'"
f
50000
f
50000
```

```console runnable
$ psql -tA -F '|' -c "select pg_stat_reset_single_table_counters('lo_t2'::regclass) is null as reset" -c "select lo_set() as set_rows" -c "select pg_stat_force_next_flush() is null as flushed" -c "select n_tup_upd from pg_stat_user_tables where relname = 'lo_t2'"
f
50000
f
50000
```

Read the four lines of each block. The counter reset returned false because
the reset function returns void and the test asked whether it is null. The
loop reported fifty thousand rows and the statement reported fifty thousand
rows. After forcing the statistics to flush, the table's updated-tuple
counter is fifty thousand in both cases. The two are not doing different
amounts of row work, so whatever difference the measurement finds is
overhead rather than work.

Now the three plans behind the three pairs.

```console runnable
$ psql -c "explain (costs off) update lo_t2 set v = v + 1 where id = 1"
                 QUERY PLAN                 
--------------------------------------------
 Update on lo_t2
   ->  Index Scan using lo_t2_pkey on lo_t2
         Index Cond: (id = 1)
(3 rows)
```

```console runnable
$ psql -c "explain (costs off) update lo_t2 set v = v + 1"
       QUERY PLAN        
-------------------------
 Update on lo_t2
   ->  Seq Scan on lo_t2
(2 rows)
```

```console runnable
$ psql -c "explain (costs off) select count(*) from lo_t3 where k = 1"
       QUERY PLAN        
-------------------------
 Aggregate
   ->  Seq Scan on lo_t3
         Filter: (k = 1)
(3 rows)
```

```console runnable
$ psql -c "explain (costs off) select count(*) from (select id from lo_t2 order by id limit 300) x join lo_t3 on lo_t3.k = x.id"
                            QUERY PLAN                             
-------------------------------------------------------------------
 Aggregate
   ->  Hash Join
         Hash Cond: (lo_t3.k = lo_t2.id)
         ->  Seq Scan on lo_t3
         ->  Hash
               ->  Limit
                     ->  Index Only Scan using lo_t2_pkey on lo_t2
(7 rows)
```

The first pair is the update by key against the update of everything, and
both are a single scan of something, one through the primary key index and
one sequentially. The second pair is twenty thousand inserts one at a time
against one insert of twenty thousand rows. The third pair is three hundred
counts over a table with no index on the column, against one join that
could be planned as a hash join with the small side built once.

```console runnable
$ psql -tAc "select lo_ratio()"
fifty thousand updates by key took within five times of the one statement
twenty thousand inserts took within five times of the one statement
three hundred lookups with no index took more than fifty times as long
```

Three readings and they are not the same answer.

The updates by key came out within five times of the single statement. The
loop ran fifty thousand separate update statements, each of which planned,
looked up one row through the index, and wrote it, and the single statement
did the same row work in one pass. The overhead per statement is real and
it is not a catastrophe.

The inserts came out within five times as well, for the same reason. A row
insert is a row insert either way.

The lookups came out more than fifty times as long, and this is the case
the received wisdom is really about. The loop ran three hundred statements,
each of which scanned a fifty thousand row table with no usable index,
because a count filtered on an unindexed column has nothing better to do.
The single statement ran one join, which hashed the three hundred keys once
and scanned the big table once. The loop did three hundred scans of the
same table to the statement's one, and three hundred is roughly where the
fifty times came from.

That is the honest shape of it. A loop whose body is a statement the
planner would have run once per row anyway costs you the per statement
overhead, which is a small multiple. A loop whose body repeats work the
planner could have shared across all the rows costs you that sharing, and
the multiple is the number of iterations. When a loop is slow, the question
to ask is not whether loops are slow but what the single statement would
have been allowed to share, which the module on [[query-tuning]] is the
general treatment of.

## The same job in MySQL

MySQL has the same loop statements with different spellings and cursors
that are considerably more restricted.

```console runnable
$ cat m1.sql
delimiter //
create procedure lo_cur()
begin
  declare done int default 0;
  declare i int;
  declare nm varchar(20);
  declare s varchar(200) default '';
  declare c cursor for select id, name from lo_t1 order by id;
  declare continue handler for not found set done = 1;
  open c;
  read_loop: loop
    fetch c into i, nm;
    if done = 1 then
      leave read_loop;
    end if;
    set s = concat(s, i, nm, ' ');
  end loop;
  close c;
  select s as walked;
end//
delimiter ;
```

A cursor walk in a procedure, and four things are different from the
Postgres version. The whole thing is wrapped in a client delimiter
directive, because the body contains semicolons and the client has to be
told where the statement ends. There is no `found` variable, so the end of
the rows has to be caught with a handler that sets a flag of your own. The
loop is labelled and left with `leave` rather than `exit`. And the result
comes back from a `select` with no `into`, which is how a procedure returns
a result set.

```console runnable
$ mysql learner < m1.sql; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -t -e "call lo_cur()"
+----------------------------------+
| walked                           |
+----------------------------------+
| 1bolt 2nut 3washer 4screw 5nail  |
+----------------------------------+
```

The same five rows. The handler is the part worth dwelling on, because
without it the fetch past the last row is an error rather than a signal,
which is proved below.

```console runnable
$ cat m2.sql
delimiter //
create procedure lo_loops()
begin
  declare n int default 0;
  declare total int default 0;
  while n < 5 do
    set n = n + 1;
    set total = total + n;
  end while;
  repeat
    set total = total + 1;
  until total > 20 end repeat;
  select n as counted, total as total;
end//
delimiter ;
```

The two other loops. `while` with the word `do` and `end while` rather than
`loop` and `end loop`, and `repeat` with an `until` clause, which is the
one loop form Postgres does not have and which tests after each pass rather
than before.

```console runnable
$ mysql learner < m2.sql; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -t -e "call lo_loops()"
+---------+-------+
| counted | total |
+---------+-------+
|       5 |    21 |
+---------+-------+
```

Five passes of the while loop summing to fifteen, then the repeat loop
adding one at a time until the total passed twenty, which stopped at
twenty-one. A repeat loop always runs at least once.

Four things a cursor cannot do here, in order of how surprising they are.

```console runnable
$ cat m3.sql
delimiter //
create procedure lo_back()
begin
  declare i int;
  declare c cursor for select id from lo_t1 order by id;
  open c;
  fetch prior from c into i;
  close c;
end//
delimiter ;
```

```console runnable
$ mysql learner < m3.sql; echo "exit $?"
ERROR 1064 (42000) at line 2: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'from c into i;
  close c;
end' at line 6
exit 1
```

There is no backward fetch at all. The parser fails at the word after
`fetch`, naming a syntax error, because the only direction MySQL implements
is the next row. There is no `scroll` option and no `move`, no absolute or
relative positioning, and no `where current of`. A MySQL cursor is a one
way read.

```console runnable
$ cat m4.sql
delimiter //
create procedure lo_order()
begin
  declare i int;
  declare continue handler for not found set i = 0;
  declare c cursor for select id from lo_t1;
  open c;
  close c;
end//
delimiter ;
```

```console runnable
$ mysql learner < m4.sql; echo "exit $?"
ERROR 1338 (42000) at line 2: Cursor declaration after handler declaration
exit 1
```

Declarations have an order. A cursor declaration has to come before every
handler declaration, and the message says so in as many words. The previous
lesson found the same shape for variables, which must all precede the
statements; here the rule is between two kinds of declaration and the
error names it precisely.

```console runnable
$ cat m5.sql
delimiter //
create procedure lo_nohand()
begin
  declare i int;
  declare c cursor for select id from lo_t1 where qty > 100;
  open c;
  fetch c into i;
  close c;
  select 'got here' as got;
end//
delimiter ;
```

```console runnable
$ mysql learner < m5.sql; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -e "call lo_nohand()"; echo "exit $?"
ERROR 1329 (02000) at line 1: No data - zero rows fetched, selected, or processed
exit 1
```

A cursor with no not-found handler. The procedure created without complaint
and the call failed, with a message that is the SQL standard's no-data
condition spelled out as a sentence and a status of one. The `select` after
the fetch never ran. In Postgres the same fetch sets `found` to false and
the loop carries on; here the fetch is an error unless somebody declared a
handler for it, which is why every MySQL cursor example in the world
carries that one line of boilerplate.

```console runnable
$ cat m6.sql
delimiter //
create procedure lo_mtwice()
begin
  declare c cursor for select id from lo_t1;
  open c;
  open c;
  close c;
end//
delimiter ;
```

```console runnable
$ mysql learner < m6.sql; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -e "call lo_mtwice()"; echo "exit $?"
ERROR 1325 (24000) at line 1: Cursor is already open
exit 1
```

Opening twice gives a refusal naming the condition rather than a portal,
because MySQL cursors are named by the declaration and there is no portal
layer.

```console runnable
$ cat m7.sql
delimiter //
create procedure lo_mr1()
begin
  declare i int;
  declare c cursor for select id, name from lo_t1 order by id;
  open c;
  fetch c into i;
  close c;
end//
delimiter ;
```

```console runnable
$ mysql learner < m7.sql; echo "exit $?"
exit 0
```

```console runnable
$ mysql learner -e "call lo_mr1()"; echo "exit $?"
ERROR 1328 (HY000) at line 1: Incorrect number of FETCH variables
exit 1
```

And the trap that was silent in Postgres is a refusal here. A fetch of two
columns into one variable is an error naming the count, which is the one
place in this comparison where MySQL is stricter. The procedure was created
without complaint, so the check happens at the fetch rather than at
creation.

```console runnable
$ mysql learner -NB -e "select routine_name, routine_type from information_schema.routines where routine_schema = 'learner' order by 1"
lo_cur	PROCEDURE
lo_loops	PROCEDURE
lo_mr1	PROCEDURE
lo_mtwice	PROCEDURE
lo_nohand	PROCEDURE
```

```console runnable
$ mysql learner -NB -e "select @@max_sp_recursion_depth, @@thread_stack"
0	1048576
```

The five procedures that were created, and two session variables worth
knowing. The recursion depth is zero, which means a procedure calling
itself is refused outright rather than limited, and the thread stack is one
megabyte, which is the ceiling on how deeply procedures can nest at all.
The module on [[other-procedural-languages]] is where the other engines'
procedural languages are compared properly.

## The same job in SQLite

There is no procedural language here, so there is nothing to loop with.

```console runnable
$ sqlite3 lo.db "declare c cursor for select id from t1"; echo "exit $?"
Error: in prepare, near "declare": syntax error
  declare c cursor for select id from t1
  ^--- error here
exit 1
```

```console runnable
$ sqlite3 lo.db "create procedure p() begin end"; echo "exit $?"
Error: in prepare, near "procedure": syntax error
  create procedure p() begin end
         ^--- error here
exit 1
```

The parser fails at the second word in both cases, naming the position with
a caret. There is no cursor statement and no procedure statement, because
SQLite has no server to hold either one and no language to put them in.

```console runnable
$ sqlite3 lo.db "select count(*) from pragma_function_list where name like '%cursor%'"
0
```

No function in the build has a name mentioning a cursor, and the help text
of the shell mentions the word zero times.

```console runnable
$ sqlite3 -table lo.db "with recursive n(i) as (select 1 union all select i + 1 from n where i < 5) select group_concat(i, ' ') as walked from n"
+-----------+
|  walked   |
+-----------+
| 1 2 3 4 5 |
+-----------+
```

The nearest thing a SQL file can hold is a recursive common table
expression, which is iteration written as a query. Five rows generated by a
query that refers to itself, collapsed into one string. That covers
counting and walking a hierarchy, which is most of what a loop over
integers is for, and it is a better answer than a loop in every engine that
has both.

```console runnable
$ sqlite3 lo.db ".help" 2>&1 | grep -ci cursor
0
```

What a recursive expression cannot do is the other half of this lesson,
which is holding a result open and taking rows from it on request. SQLite's
answer to that is the client library rather than the language: a statement
prepared and stepped one row at a time from C or Python is exactly a
cursor, and the shell's own paging is the same mechanism.

```console runnable
$ sqlite3 -table lo.db "select id, name, qty from t1 order by id limit 3"
+----+--------+-----+
| id |  name  | qty |
+----+--------+-----+
| 1  | bolt   | 10  |
| 2  | nut    | 25  |
| 3  | washer | 5   |
+----+--------+-----+
```

The three rows the course table starts with, read the ordinary way, which
is the point. In an embedded database the loop is in the application and
the database is a library it calls, so the question this lesson asks about
Postgres does not arise in the same form.

## What to remember

There are four loop statements, the integer `for`, the conditional `while`,
the bare `loop` and the array walking `foreach`, and labels exist so that
`exit` can leave more than the innermost one.

A `for` loop over a query reads the result the query had when it started, so
a row inserted by the loop itself is not in it, and `found` afterwards says
whether the loop ran at all.

A block with an exception section inside the loop body skips one bad row
and carries on, while the same handler on the function abandons the whole
pass at the first one.

A cursor is a query held open, declared like a variable, opened and fetched
and closed, and the three reasons to use one over a query loop are passing
it somewhere else, moving backwards and stopping and resuming.

`where current of` works whether or not the cursor was declared
`for update`; what that clause adds is the row lock, not the ability to
name the current row.

The four cursor refusals name a portal rather than your variable, except
the one before any open, which names the variable because there is no
portal yet; the fifth way is a fetch with too few targets, which is silent.

A cursor is refused outside a transaction, and dies at commit unless it was
declared `with hold`, which materialises the remaining rows at commit and
makes it immune to later writes.

A cursor's query is planned for a tenth of the rows rather than all of them,
so it can get a fast-start plan the same query would never get plainly, and
the setting that says so is `cursor_tuple_fraction`.

A loop costs the per statement overhead, which is a small multiple, plus
whatever the single statement would have been able to share across rows,
which is a multiple of the row count; the fifty times in this lesson came
from three hundred scans of a table a join would have scanned once.

MySQL cursors go forward only, must be declared before any handler, and
raise a no-data error at the end of the rows unless a handler was declared
for it; SQLite has no loop at all, only recursive queries and the
application's own stepping.

```quiz
id: lo-q1
question: A loop is written as for i in reverse 5..1 by 2 loop. Which values does i take?
options:
  - text: Five, three and one
    correct: true
    explain: The word reverse makes the loop count down, the bounds are still written low to high, and the by clause is the step size rather than a signed increment. So the loop starts at five, subtracts two each pass, and stops when it would pass one.
  - text: One, three and five
    why: That is what the loop would do without the word reverse. The bounds are written in the same order either way, which is exactly what makes this form easy to misread.
  - text: Nothing, because the bounds are the wrong way round for a reverse loop
    why: A reverse loop takes its bounds in the same order as a forward one. Writing them the other way round is what produces no passes.
  - text: Five, three, one and minus one
    why: The loop stops at the lower bound rather than passing it. A step that would take the variable below one ends the loop instead.
```

```quiz
id: lo-q2
question: A query loop over a table finds no rows. What is the value of found immediately after the loop?
options:
  - text: False, and it would be true if the loop had run at least once
    correct: true
    explain: A query loop sets found to say whether it ran at all. Zero passes leaves it false and one or more passes leaves it true. The value is overwritten by the next statement that sets it, so it has to be read immediately or copied.
  - text: Null, because nothing was fetched
    why: found is a boolean that is always either true or false after a statement that sets it. It is never null.
  - text: True, because the query itself succeeded
    why: found reports rows rather than success. A query that runs cleanly and returns nothing leaves it false.
  - text: Unchanged from before the loop
    why: A query loop always sets it. That is the whole purpose of the variable.
```

```quiz
id: lo-q3
question: A for loop walks the five rows of a table and inserts a sixth row on its first pass. How many passes does the loop make?
options:
  - text: Five, because the loop reads the result the query had when it started
    correct: true
    explain: The loop is reading rows from a result that was fixed when its query began, so a row written afterwards is not in it. This holds for the loop's own writes as much as anybody else's, which is usually what you wanted and is occasionally a surprise.
  - text: Six, because the insert committed before the loop reached the end
    why: Nothing committed, and even a committed insert would not appear. The result the loop walks was determined when the query started.
  - text: It loops for ever, because each pass adds a row
    why: An insert on the first pass only would not loop for ever in any case, but the general point stands too. A loop cannot grow its own result.
  - text: Five, because the inserted key sorts after the loop's order by
    why: The ordering is not what excludes the row. A row that sorted first would be just as invisible.
```

```quiz
id: lo-q4
question: A cursor is declared without the words for update, and the body runs an update with where current of. What happens?
options:
  - text: The update succeeds, because where current of only needs the cursor to be positioned on a row
    correct: true
    explain: What for update adds is the row lock, not the ability to name the current row. The update works either way, and leaving the clause out means another transaction can change the row between the fetch and the update.
  - text: It is refused, because where current of requires for update
    why: That is a common belief and the probe disproves it. The two clauses answer different questions.
  - text: It silently updates nothing
    why: The update finds the row the cursor is on and writes it. There is no silent case here.
  - text: It locks the whole table instead of the row
    why: Nothing escalates a lock. Without for update the row is simply not locked by the cursor at all.
```

```quiz
id: lo-q5
question: A function fetches from a cursor variable it never opened. Which name does the error use?
options:
  - text: The variable, because without an open there is no portal to name
    correct: true
    explain: A bound cursor variable holds nothing until open puts a portal in it, so the message says the cursor variable is null. Every other cursor error in a function names the portal instead, printed as an unnamed portal with a number, and the context line is what traces that back to a variable.
  - text: The portal, printed as an unnamed portal with a number
    why: That is the name used by the errors that happen after an open. Before the open there is no portal in existence to be named.
  - text: The query the cursor was declared for
    why: No cursor message prints the query. The catalogue of open cursors holds the declaration text, but an error does not.
  - text: Neither, because the fetch would simply set found to false
    why: A fetch from an unopened cursor is an error rather than an empty result. A false found means a fetch past the last row of an open cursor.
```

```quiz
id: lo-q6
question: A cursor selects two columns and a fetch names one target variable. What does the server do?
options:
  - text: It assigns the first column and discards the second, with no message of any kind
    correct: true
    explain: This is the one cursor mistake that is entirely silent. There is no warning and no setting that produces one for a fetch, so a query that grows a column will quietly start filling the variable with a different value. Counting the targets is the only defence.
  - text: It refuses the fetch, naming the number of variables
    why: That is what MySQL does, and the comparison in this lesson is the one place where MySQL is the stricter engine. Postgres takes the first column and says nothing.
  - text: It assigns a composite value holding both columns
    why: The target is a scalar and gets a scalar. Nothing is packed into it.
  - text: It warns, if the extra warnings setting asks for it
    why: That setting covers a shadowed variable, a strict multi-assignment and a few other checks of a select into. A cursor fetch is not among them.
```

```quiz
id: lo-q7
question: A cursor is declared with hold, one row is fetched, and the transaction commits. Which statement is true of the rows fetched afterwards?
options:
  - text: They come from a result the server computed and stored at commit, so later writes do not appear in them
    correct: true
    explain: Holding a cursor across a commit means materialising whatever is left of its result at commit time. That makes it immune to writes made afterwards and it also makes it no longer cheap, because the work the cursor was deferring has all been done.
  - text: They are read from the table as the fetch runs, so later writes do appear
    why: That would make a held cursor see a different database from the one it started in. The server avoids it by computing the rest of the result at commit.
  - text: The cursor is gone at commit, so there are no rows to fetch
    why: That is what happens without the two extra words. With hold is precisely the request to survive the commit.
  - text: They appear only if the cursor was also declared scroll
    why: Scrollability is a separate flag and decides direction rather than lifetime.
```

```quiz
id: lo-q8
question: A query planned plainly gets a sequential scan and a sort. Declared as a cursor it gets an index scan with no sort. Why?
options:
  - text: A cursor is planned on the assumption that only a fraction of the rows will be fetched, so a plan whose first rows arrive quickly can win
    correct: true
    explain: The fraction is a setting any user can change, and its default is one tenth. A plain query is planned for the cheapest total cost because every row is assumed to be wanted; a cursor is planned for the cheapest cost of the first tenth. Setting the fraction to one gives the plain plan back.
  - text: A cursor cannot sort, so the planner has to find an ordered path
    why: A cursor can sort perfectly well, and one of the plans in this lesson has a sort inside it.
  - text: Declaring a cursor refreshes the statistics on the table
    why: Nothing about a declaration touches statistics. Both plans in the comparison were made from the same ones.
  - text: The index scan is cheaper overall and the planner missed it the first time
    why: It is not cheaper overall. Finishing the index scan would cost more than the scan plus the sort, which is exactly the trade the fraction describes.
```

```quiz
id: lo-q9
question: A MySQL procedure opens a cursor, fetches in a loop, and declares no handler. What happens when the fetch passes the last row?
options:
  - text: The call fails with a no data error and nothing after the fetch runs
    correct: true
    explain: MySQL raises the standard no-data condition at the end of the rows rather than setting a flag, so a cursor loop needs a continue handler for not found that sets a variable of your own. That one line of boilerplate is why every MySQL cursor example carries it.
  - text: The loop ends quietly, the same way a Postgres fetch sets found to false
    why: That is the Postgres behaviour. In MySQL the end of the rows is a condition that has to be handled.
  - text: The fetch leaves the target variables unchanged and the loop runs for ever
    why: The call stops with an error rather than continuing. There is no silent case here.
  - text: The procedure is refused at creation, because a cursor requires a handler
    why: The procedure is created without complaint. The rule about declaration order is checked at creation, but the missing handler is only felt at the fetch.
```

```task
id: p-lo-loops
title: "Every loop the language has"
folder: /home/learner/lab/lo-loops
timeout: 300
setup: |
  mkdir -p /home/learner/lab/lo-loops
  rm -f /home/learner/lab/lo-loops/loops.txt /home/learner/lab/lo-loops/rows.txt /home/learner/lab/lo-loops/grow.txt /home/learner/lab/lo-loops/refuse.txt
goal: |
  Build a table `k_t1` of five rows and write every loop PL/pgSQL has
  over it. Write four files.

  1. `loops.txt` -- one line from a function that runs an integer loop up,
     the same loop with the word reverse, the same loop with a step of
     three, a while loop, a bare loop with an exit and a continue in it,
     and two nested loops left together by a labelled exit, then a second
     line from a function that walks an array and then walks a slice of an
     array of arrays.
  2. `rows.txt` -- one line from a function that loops over a query with a
     record variable, then over a query into two separate variables, then
     over a query built as a string, and a second line reporting the value
     of `found` after a loop that found nothing and after a loop that found
     rows.
  3. `grow.txt` -- what a loop reports when it inserts a row into the table
     it is walking, the number of rows in the table afterwards, and what a
     loop returns when the body is a block with an exception section and
     one of the five rows divides by zero.
  4. `refuse.txt` -- three refusals with their exit statuses: an exit
     outside any loop, a continue outside any loop with the client told to
     stop at the first error, and a loop with a step of zero, which is
     created without complaint and fails at its first call.
hints:
  - 'The word reverse takes its bounds in the same order as a forward loop, and the by clause is the step size.'
  - 'A loop over a query takes either one record variable read with a dot or a list of variables in the column order.'
  - 'Keep every function body in a file of its own and create it with psql -f, so that the body can be read before it is created.'
  - 'The exit status of a client given a file is zero unless it was told to stop at the first error.'
solution: |
  cd /home/learner/lab/lo-loops
  rm -f loops.txt rows.txt grow.txt refuse.txt
  psql -q -c "drop table if exists k_t1 cascade" 2>/dev/null
  psql -q -c "drop function if exists k_loops()" -c "drop function if exists k_each()" -c "drop function if exists k_rows()" -c "drop function if exists k_found()" -c "drop function if exists k_grow()" -c "drop function if exists k_try()" -c "drop function if exists k_exit()" -c "drop function if exists k_cont()" -c "drop function if exists k_zero()" 2>/dev/null
  psql -q -c "create table k_t1 (id int primary key, name text, qty int)"
  psql -q -c "insert into k_t1 values (1, 'bolt', 10), (2, 'nut', 25), (3, 'washer', 5), (4, 'screw', 40), (5, 'nail', 0)"
  cat > kloops.sql <<'SQL1'
  create function k_loops() returns text language plpgsql as $$
  declare
    s text := '';
    i int;
    n int := 1;
  begin
    for i in 1..5 loop
      s := s || i || ' ';
    end loop;
    for i in reverse 5..1 loop
      s := s || i || ' ';
    end loop;
    for i in 1..10 by 3 loop
      s := s || i || ' ';
    end loop;
    while n <= 3 loop
      s := s || 'w' || n || ' ';
      n := n + 1;
    end loop;
    n := 0;
    loop
      n := n + 1;
      exit when n > 3;
      continue when n = 2;
      s := s || 'p' || n || ' ';
    end loop;
    <<outer>>
    for i in 1..3 loop
      for n in 1..3 loop
        exit outer when i * n > 2;
        s := s || i || n || ' ';
      end loop;
    end loop;
    return s;
  end;
  $$;
  create function k_each() returns text language plpgsql as $$
  declare
    s text := '';
    x int;
    p int[];
  begin
    foreach x in array array[10, 20, 30] loop
      s := s || x || ' ';
    end loop;
    foreach p slice 1 in array array[[1, 2], [3, 4]] loop
      s := s || p::text || ' ';
    end loop;
    return s;
  end;
  $$;
  SQL1
  psql -q -f kloops.sql
  psql -tAc "select k_loops()" > loops.txt
  psql -tAc "select k_each()" >> loops.txt
  cat > krows.sql <<'SQL2'
  create function k_rows() returns text language plpgsql as $$
  declare
    s  text := '';
    r  record;
    nm text;
    q  int;
  begin
    for r in select id, name, qty from k_t1 order by id loop
      s := s || r.id || '=' || r.name || ' ';
    end loop;
    for nm, q in select name, qty from k_t1 where qty = 0 order by id loop
      s := s || nm || '/' || q || ' ';
    end loop;
    for r in execute 'select count(*) as n from k_t1' loop
      s := s || 'n' || r.n;
    end loop;
    return s;
  end;
  $$;
  create function k_found() returns text language plpgsql as $$
  declare
    r record;
    n int := 0;
    s text := '';
  begin
    for r in select id from k_t1 where qty > 100 order by id loop
      n := n + 1;
    end loop;
    s := s || 'the empty loop ran ' || n || ' times and found is ' || found::text;
    for r in select id from k_t1 order by id loop
      n := n + 1;
    end loop;
    return s || ', after a loop with rows found is ' || found::text;
  end;
  $$;
  SQL2
  psql -q -f krows.sql
  psql -tAc "select k_rows()" > rows.txt
  psql -tAc "select k_found()" >> rows.txt
  cat > kgrow.sql <<'SQL3'
  create function k_grow() returns text language plpgsql as $$
  declare
    r record;
    n int := 0;
  begin
    for r in select id from k_t1 order by id loop
      n := n + 1;
      if n = 1 then
        insert into k_t1 values (99, 'late', 1);
      end if;
    end loop;
    delete from k_t1 where id = 99;
    return 'the loop saw ' || n || ' rows';
  end;
  $$;
  create function k_try() returns text language plpgsql as $$
  declare
    r record;
    s text := '';
  begin
    for r in select id, qty from k_t1 order by id loop
      begin
        s := s || r.id || '=' || (100 / r.qty) || ' ';
      exception
        when division_by_zero then
          s := s || r.id || '=skip ';
      end;
    end loop;
    return s;
  end;
  $$;
  SQL3
  psql -q -f kgrow.sql
  psql -tAc "select k_grow()" > grow.txt
  psql -tAc "select count(*) from k_t1" >> grow.txt
  psql -tAc "select k_try()" >> grow.txt
  cat > kexit.sql <<'SQL4'
  create function k_exit() returns int language plpgsql as $$
  begin
    exit;
    return 1;
  end;
  $$;
  SQL4
  psql -f kexit.sql > refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  cat > kcont.sql <<'SQL5'
  create function k_cont() returns int language plpgsql as $$
  begin
    continue;
    return 1;
  end;
  $$;
  SQL5
  psql -v ON_ERROR_STOP=1 -f kcont.sql >> refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  cat > kzero.sql <<'SQL6'
  create function k_zero() returns int language plpgsql as $$
  declare
    n int := 0;
  begin
    for i in 1..3 by 0 loop
      n := n + 1;
    end loop;
    return n;
  end;
  $$;
  SQL6
  psql -f kzero.sql >> refuse.txt 2>&1
  psql -c "select k_zero()" >> refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
checks:
  - name: "Every loop statement and the array walk"
    run: cd /home/learner/lab/lo-loops && test -s loops.txt && cat loops.txt
    expect: |
      1 2 3 4 5 5 4 3 2 1 1 4 7 10 w1 w2 w3 p1 p3 11 12 
      10 20 30 {1,2} {3,4} 
  - name: "A loop over a query and the found variable"
    run: cd /home/learner/lab/lo-loops && test -s rows.txt && cat rows.txt
    expect: |
      1=bolt 2=nut 3=washer 4=screw 5=nail nail/0 n5
      the empty loop ran 0 times and found is false, after a loop with rows found is true
  - name: "What the loop does not see, and one bad row"
    run: cd /home/learner/lab/lo-loops && test -s grow.txt && cat grow.txt
    expect: |
      the loop saw 5 rows
      5
      1=10 2=4 3=20 4=2 5=skip 
  - name: "Three refusals with their statuses"
    run: cd /home/learner/lab/lo-loops && test -s refuse.txt && cat refuse.txt
    expect: |
      psql:kexit.sql:6: ERROR:  EXIT cannot be used outside a loop, unless it has a label
      LINE 3:   exit;
                ^
      exit 0
      psql:kcont.sql:6: ERROR:  CONTINUE cannot be used outside a loop
      LINE 3:   continue;
                ^
      exit 3
      CREATE FUNCTION
      ERROR:  BY value of FOR loop must be greater than zero
      CONTEXT:  PL/pgSQL function k_zero() line 5 at FOR with integer loop variable
      exit 1
```

```task
id: p-lo-cursor
title: "A cursor in a function, and its five mistakes"
folder: /home/learner/lab/lo-cursor
timeout: 300
setup: |
  mkdir -p /home/learner/lab/lo-cursor
  rm -f /home/learner/lab/lo-cursor/walk.txt /home/learner/lab/lo-cursor/current.txt /home/learner/lab/lo-cursor/refuse.txt /home/learner/lab/lo-cursor/silent.txt
goal: |
  Build a table `k_t2` of five rows and drive it with cursors from
  inside functions. Write four files.

  1. `walk.txt` -- one line from a function that opens a bound cursor and
     fetches until the rows run out, one from a function whose cursor takes
     a parameter and is opened with a bound of eleven, and one from a
     function with a scrollable cursor that moves past two rows, fetches,
     fetches the prior row, fetches the last row and fetches the second row
     by position.
  2. `current.txt` -- what a function returns when it updates each row
     through `where current of` with the cursor declared for update, the
     quantity of the row with an identifier of five afterwards, then what a
     function returns doing the same thing with no for update anywhere, and
     that quantity again.
  3. `refuse.txt` -- four refusals with their exit statuses: a cursor
     opened twice, a cursor closed twice, a fetch from a cursor that was
     never opened, and an update with `where current of` before any fetch.
  4. `silent.txt` -- the creation of two more functions with the status of
     that creation, then what a function returns when its cursor selects
     two columns and its fetch names one variable, and what a function
     returns when a labelled exit leaves on either the end of the rows or a
     value in the row.
hints:
  - 'A bound cursor is declared like a variable, and the loop leaves when found is false after a fetch.'
  - 'A cursor declaration can take parameters, and the values are supplied by the open statement.'
  - 'Moving backwards needs the word scroll in the declaration, and the four movements are move, prior, last and absolute.'
  - 'Three of the four refusals name a portal rather than your variable; the one before any open names the variable.'
solution: |
  cd /home/learner/lab/lo-cursor
  rm -f walk.txt current.txt refuse.txt silent.txt
  psql -q -c "drop table if exists k_t2 cascade" 2>/dev/null
  psql -q -c "drop function if exists k_walk()" -c "drop function if exists k_param(int)" -c "drop function if exists k_move()" -c "drop function if exists k_cur()" -c "drop function if exists k_nofor()" -c "drop function if exists k_twice()" -c "drop function if exists k_closed()" -c "drop function if exists k_null()" -c "drop function if exists k_unpos()" -c "drop function if exists k_short()" -c "drop function if exists k_early()" 2>/dev/null
  psql -q -c "create table k_t2 (id int primary key, name text, qty int)"
  psql -q -c "insert into k_t2 values (1, 'bolt', 10), (2, 'nut', 25), (3, 'washer', 5), (4, 'screw', 40), (5, 'nail', 0)"
  cat > kwalk.sql <<'SQL1'
  create function k_walk() returns text language plpgsql as $$
  declare
    c cursor for select id, name from k_t2 order by id;
    r record;
    s text := '';
  begin
    open c;
    loop
      fetch c into r;
      exit when not found;
      s := s || r.id || r.name || ' ';
    end loop;
    close c;
    return s;
  end;
  $$;
  create function k_param(lim int) returns text language plpgsql as $$
  declare
    c cursor (l int) for select id, qty from k_t2 where qty < l order by id;
    r record;
    s text := '';
  begin
    open c(lim);
    loop
      fetch c into r;
      exit when not found;
      s := s || r.id || ':' || r.qty || ' ';
    end loop;
    close c;
    return s;
  end;
  $$;
  create function k_move() returns text language plpgsql as $$
  declare
    c scroll cursor for select id from k_t2 order by id;
    r record;
    s text := '';
  begin
    open c;
    move 2 from c;
    fetch c into r;
    s := s || 'after moving two ' || r.id || ' ';
    fetch prior from c into r;
    s := s || 'prior ' || r.id || ' ';
    fetch last from c into r;
    s := s || 'last ' || r.id || ' ';
    fetch absolute 2 from c into r;
    return s || 'absolute two ' || r.id;
  end;
  $$;
  SQL1
  psql -q -f kwalk.sql
  psql -tAc "select k_walk()" > walk.txt
  psql -tAc "select k_param(11)" >> walk.txt
  psql -tAc "select k_move()" >> walk.txt
  cat > kcur.sql <<'SQL2'
  create function k_cur() returns text language plpgsql as $$
  declare
    c cursor for select id, qty from k_t2 where qty = 0 for update;
    r record;
    n int := 0;
  begin
    open c;
    loop
      fetch c into r;
      exit when not found;
      update k_t2 set qty = 1 where current of c;
      n := n + 1;
    end loop;
    close c;
    return 'updated ' || n;
  end;
  $$;
  create function k_nofor() returns text language plpgsql as $$
  declare
    c cursor for select id, qty from k_t2 where qty = 1;
    r record;
  begin
    open c;
    fetch c into r;
    update k_t2 set qty = 0 where current of c;
    close c;
    return 'updated through a cursor with no for update';
  end;
  $$;
  SQL2
  psql -q -f kcur.sql
  psql -tAc "select k_cur()" > current.txt
  psql -tAc "select qty from k_t2 where id = 5" >> current.txt
  psql -tAc "select k_nofor()" >> current.txt
  psql -tAc "select qty from k_t2 where id = 5" >> current.txt
  cat > krefuse.sql <<'SQL3'
  create function k_twice() returns text language plpgsql as $$
  declare
    c cursor for select id from k_t2;
  begin
    open c;
    open c;
    return 'no';
  end;
  $$;
  create function k_closed() returns text language plpgsql as $$
  declare
    c cursor for select id from k_t2;
  begin
    open c;
    close c;
    close c;
    return 'no';
  end;
  $$;
  create function k_null() returns int language plpgsql as $$
  declare
    c cursor for select id from k_t2;
    r record;
  begin
    fetch c into r;
    return r.id;
  end;
  $$;
  create function k_unpos() returns text language plpgsql as $$
  declare
    c cursor for select id from k_t2;
  begin
    open c;
    update k_t2 set qty = qty where current of c;
    close c;
    return 'no';
  end;
  $$;
  SQL3
  psql -q -f krefuse.sql
  psql -c "select k_twice()" > refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  psql -c "select k_closed()" >> refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  psql -c "select k_null()" >> refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  psql -c "select k_unpos()" >> refuse.txt 2>&1
  echo "exit $?" >> refuse.txt
  cat > kshort.sql <<'SQL4'
  create function k_short() returns text language plpgsql as $$
  declare
    c cursor for select id, name from k_t2 order by id;
    a int;
  begin
    open c;
    fetch c into a;
    close c;
    return 'got ' || a;
  end;
  $$;
  create function k_early() returns text language plpgsql as $$
  declare
    c cursor for select id from k_t2 order by id;
    r record;
    s text := '';
  begin
    open c;
    <<walk>>
    loop
      fetch c into r;
      exit walk when not found or r.id > 3;
      s := s || r.id || ' ';
    end loop;
    close c;
    return s || 'stopped';
  end;
  $$;
  SQL4
  psql -f kshort.sql > silent.txt 2>&1
  echo "exit $?" >> silent.txt
  psql -tAc "select k_short()" >> silent.txt
  psql -tAc "select k_early()" >> silent.txt
checks:
  - name: "Three cursor walks from inside functions"
    run: cd /home/learner/lab/lo-cursor && test -s walk.txt && cat walk.txt
    expect: |
      1bolt 2nut 3washer 4screw 5nail 
      1:10 3:5 5:0 
      after moving two 3 prior 2 last 5 absolute two 2
  - name: "Updating the row the cursor is on"
    run: cd /home/learner/lab/lo-cursor && test -s current.txt && cat current.txt
    expect: |
      updated 1
      1
      updated through a cursor with no for update
      0
  - name: "Four refusals with their statuses"
    run: cd /home/learner/lab/lo-cursor && test -s refuse.txt && cat refuse.txt
    expect: |
      ERROR:  cursor "<unnamed portal 1>" already in use
      CONTEXT:  PL/pgSQL function k_twice() line 6 at OPEN
      exit 1
      ERROR:  cursor "<unnamed portal 1>" does not exist
      CONTEXT:  PL/pgSQL function k_closed() line 7 at CLOSE
      exit 1
      ERROR:  cursor variable "c" is null
      CONTEXT:  PL/pgSQL function k_null() line 6 at FETCH
      exit 1
      ERROR:  cursor "<unnamed portal 1>" is not positioned on a row
      CONTEXT:  SQL statement "update k_t2 set qty = qty where current of c"
      PL/pgSQL function k_unpos() line 6 at SQL statement
      exit 1
  - name: "The silent one, and a labelled early exit"
    run: cd /home/learner/lab/lo-cursor && test -s silent.txt && cat silent.txt
    expect: |
      CREATE FUNCTION
      CREATE FUNCTION
      exit 0
      got 1
      1 2 3 stopped
```

```task
id: p-lo-sql
title: "Cursors at the SQL level, the plan, and the other engines"
folder: /home/learner/lab/lo-sql
timeout: 300
setup: |
  mkdir -p /home/learner/lab/lo-sql
  rm -f /home/learner/lab/lo-sql/fetch.txt /home/learner/lab/lo-sql/hold.txt /home/learner/lab/lo-sql/plan.txt /home/learner/lab/lo-sql/other.txt
goal: |
  Build a small table `k_t4` of five rows and two large ones, `k_t3`
  of fifty thousand rows with an index on its second column and `k_t5` of
  fifty thousand rows with no index, then drive cursors from a client
  rather than from a function. Write four files.

  1. `fetch.txt` -- a script that declares a scrollable cursor and runs the
     six fetch and move forms, closes it and counts the open cursors, then
     a cursor over a values list, then two cursors closed by one statement
     with the count before and after, then a cursor declared with the words
     no scroll and the refusal its backward fetch meets with the status of
     that whole block, and the refusal a declaration outside a transaction
     meets with its status.
  2. `hold.txt` -- a script that fetches two rows, updates a row further
     down the table and fetches the rest, with the quantity of the updated
     row after the rollback, then a script that declares a cursor with
     hold, commits, updates a row the cursor has not reached and fetches
     the rest, then the refusal a plain cursor meets after a commit with
     its status, and the catalogue row holding the text of a declaration.
  3. `plan.txt` -- the catalogue row of the setting that decides this, then
     four plans with no costs: a filtered and ordered query over the large
     table planned plainly, the same query planned as a cursor, a join of
     the two large tables planned as a cursor, and the same join planned as
     a cursor with the setting at one.
  4. `other.txt` -- the status of creating four MySQL procedures, the row a
     cursor walk returns, then three refusals with their statuses which are
     a cursor with no not-found handler, a cursor opened twice and a fetch
     of two columns into one variable, then the recursion depth variable,
     and from SQLite the refusal a declare cursor meets with its status,
     the number of its functions whose name mentions a cursor, and a walk
     of five values written as a recursive query.
hints:
  - 'Capture every plan with psql -tA so that each line of the file starts in the first column, and use -q so the transaction tags are not in it.'
  - 'A values list has no column names of its own, so the cursor over it produces the names the server invents.'
  - 'The large tables need autovacuum turned off and an analyze, or the plans will not be the same twice.'
  - 'MySQL needs a client delimiter directive around each procedure body, and its cursor declarations must precede every handler declaration.'
solution: |
  cd /home/learner/lab/lo-sql
  rm -f fetch.txt hold.txt plan.txt other.txt k.db
  psql -q -c "drop table if exists k_t3 cascade" -c "drop table if exists k_t4 cascade" -c "drop table if exists k_t5 cascade" 2>/dev/null
  psql -q -c "create table k_t4 (id int primary key, name text, qty int) with (autovacuum_enabled = off)"
  psql -q -c "insert into k_t4 values (1, 'bolt', 10), (2, 'nut', 25), (3, 'washer', 5), (4, 'screw', 40), (5, 'nail', 0)"
  psql -q -c "create table k_t3 (id int primary key, v int) with (autovacuum_enabled = off)"
  psql -q -c "insert into k_t3 select g, g % 1000 from generate_series(1, 50000) g"
  psql -q -c "create index k_t3_v_idx on k_t3 (v)"
  psql -q -c "create table k_t5 (k int, w int) with (autovacuum_enabled = off)"
  psql -q -c "insert into k_t5 select g, g from generate_series(1, 50000) g"
  psql -q -c "analyze k_t3" -c "analyze k_t4" -c "analyze k_t5"
  cat > kfetch.sql <<'SQL1'
  begin;
  declare fc scroll cursor for select id from k_t4 order by id;
  fetch next fc;
  fetch relative 2 fc;
  fetch relative -1 fc;
  move forward 1 in fc;
  fetch forward all fc;
  fetch first fc;
  close fc;
  select count(*) as open_cursors from pg_cursors;
  commit;
  SQL1
  psql -f kfetch.sql > fetch.txt 2>&1
  psql -c "begin" -c "declare vc cursor for values (1, 'a'), (2, 'b')" -c "fetch all vc" -c "rollback" >> fetch.txt 2>&1
  psql -c "begin" -c "declare c1 cursor for select 1" -c "declare c2 cursor for select 2" -c "select count(*) as open_cursors from pg_cursors" -c "close all" -c "select count(*) as open_cursors from pg_cursors" -c "commit" >> fetch.txt 2>&1
  psql -c "begin" -c "declare nsc no scroll cursor for select id from k_t4 order by id" -c "fetch 2 nsc" -c "fetch backward 1 nsc" -c "commit" >> fetch.txt 2>&1
  echo "exit $?" >> fetch.txt
  psql -c "declare oc cursor for select id from k_t4" >> fetch.txt 2>&1
  echo "exit $?" >> fetch.txt
  cat > khold.sql <<'SQL2'
  begin;
  declare sc cursor for select id, qty from k_t4 order by id;
  fetch 2 sc;
  update k_t4 set qty = 999 where id = 4;
  fetch all sc;
  rollback;
  SQL2
  psql -f khold.sql > hold.txt 2>&1
  psql -tAc "select qty from k_t4 where id = 4" >> hold.txt
  cat > khold2.sql <<'SQL3'
  begin;
  declare hc cursor with hold for select id, qty from k_t4 order by id;
  fetch 1 hc;
  commit;
  update k_t4 set qty = 777 where id = 3;
  select name, is_holdable, is_binary, is_scrollable from pg_cursors;
  fetch all hc;
  close hc;
  update k_t4 set qty = 5 where id = 3;
  SQL3
  psql -f khold2.sql >> hold.txt 2>&1
  psql -c "begin" -c "declare nc cursor for select id from k_t4 order by id" -c "commit" -c "fetch 2 nc" >> hold.txt 2>&1
  echo "exit $?" >> hold.txt
  psql -c "begin" -c "declare pc cursor with hold for select id from k_t4" -c "commit" -c "select name, statement from pg_cursors" -c "close all" >> hold.txt 2>&1
  psql -tA -F '|' -c "select name, setting, context from pg_settings where name = 'cursor_tuple_fraction'" > plan.txt
  psql -q -tA -c "explain (costs off) select id from k_t3 where v % 2 = 0 order by v" >> plan.txt
  psql -q -tA -c "begin" -c "explain (costs off) declare x1 cursor for select id from k_t3 where v % 2 = 0 order by v" -c "rollback" >> plan.txt
  psql -q -tA -c "begin" -c "explain (costs off) declare x2 cursor for select k_t3.id from k_t3 join k_t5 on k_t5.k = k_t3.id order by k_t3.id" -c "rollback" >> plan.txt
  psql -q -tA -c "begin" -c "set cursor_tuple_fraction = 1.0" -c "explain (costs off) declare x3 cursor for select k_t3.id from k_t3 join k_t5 on k_t5.k = k_t3.id order by k_t3.id" -c "rollback" >> plan.txt
  mysql learner -e "drop procedure if exists k_cur; drop procedure if exists k_nohand; drop procedure if exists k_mtwice; drop procedure if exists k_mr1; drop table if exists k_m1"
  mysql learner -e "create table k_m1 (id int primary key, name varchar(20), qty int)"
  mysql learner -e "insert into k_m1 values (1, 'bolt', 10), (2, 'nut', 25), (3, 'washer', 5), (4, 'screw', 40), (5, 'nail', 0)"
  cat > km1.sql <<'SQL4'
  delimiter //
  create procedure k_cur()
  begin
    declare done int default 0;
    declare i int;
    declare nm varchar(20);
    declare s varchar(200) default '';
    declare c cursor for select id, name from k_m1 order by id;
    declare continue handler for not found set done = 1;
    open c;
    read_loop: loop
      fetch c into i, nm;
      if done = 1 then
        leave read_loop;
      end if;
      set s = concat(s, i, nm, ' ');
    end loop;
    close c;
    select s as walked;
  end//
  create procedure k_nohand()
  begin
    declare i int;
    declare c cursor for select id from k_m1 where qty > 100;
    open c;
    fetch c into i;
    close c;
    select 'got here' as got;
  end//
  create procedure k_mtwice()
  begin
    declare c cursor for select id from k_m1;
    open c;
    open c;
    close c;
  end//
  create procedure k_mr1()
  begin
    declare i int;
    declare c cursor for select id, name from k_m1 order by id;
    open c;
    fetch c into i;
    close c;
  end//
  delimiter ;
  SQL4
  mysql learner < km1.sql > other.txt 2>&1
  echo "exit $?" >> other.txt
  mysql learner -NB -e "call k_cur()" >> other.txt 2>&1
  mysql learner -e "call k_nohand()" >> other.txt 2>&1
  echo "exit $?" >> other.txt
  mysql learner -e "call k_mtwice()" >> other.txt 2>&1
  echo "exit $?" >> other.txt
  mysql learner -e "call k_mr1()" >> other.txt 2>&1
  echo "exit $?" >> other.txt
  mysql learner -NB -e "select @@max_sp_recursion_depth" >> other.txt 2>&1
  sqlite3 k.db "create table t1 (id int primary key, name text, qty int)"
  sqlite3 k.db "insert into t1 values (1, 'bolt', 10), (2, 'nut', 25), (3, 'washer', 5), (4, 'screw', 40), (5, 'nail', 0)"
  sqlite3 k.db "declare c cursor for select id from t1" >> other.txt 2>&1
  echo "exit $?" >> other.txt
  sqlite3 k.db "select count(*) from pragma_function_list where name like '%cursor%'" >> other.txt
  sqlite3 k.db "with recursive n(i) as (select 1 union all select i + 1 from n where i < 5) select group_concat(i, ' ') as walked from n" >> other.txt
checks:
  - name: "The fetch forms and two refusals"
    run: cd /home/learner/lab/lo-sql && test -s fetch.txt && cat fetch.txt
    expect: |
      BEGIN
      DECLARE CURSOR
       id 
      ----
        1
      (1 row)

       id 
      ----
        3
      (1 row)

       id 
      ----
        2
      (1 row)

      MOVE 1
       id 
      ----
        4
        5
      (2 rows)

       id 
      ----
        1
      (1 row)

      CLOSE CURSOR
       open_cursors 
      --------------
                  0
      (1 row)

      COMMIT
      BEGIN
      DECLARE CURSOR
       column1 | column2 
      ---------+---------
             1 | a
             2 | b
      (2 rows)

      ROLLBACK
      BEGIN
      DECLARE CURSOR
      DECLARE CURSOR
       open_cursors 
      --------------
                  2
      (1 row)

      CLOSE CURSOR ALL
       open_cursors 
      --------------
                  0
      (1 row)

      COMMIT
      BEGIN
      DECLARE CURSOR
       id 
      ----
        1
        2
      (2 rows)

      ERROR:  cursor can only scan forward
      HINT:  Declare it with SCROLL option to enable backward scan.
      ROLLBACK
      exit 0
      ERROR:  DECLARE CURSOR can only be used in transaction blocks
      exit 1
  - name: "What a cursor sees and how long it lives"
    run: cd /home/learner/lab/lo-sql && test -s hold.txt && cat hold.txt
    expect: |
      BEGIN
      DECLARE CURSOR
       id | qty 
      ----+-----
        1 |  10
        2 |  25
      (2 rows)

      UPDATE 1
       id | qty 
      ----+-----
        3 |   5
        4 |  40
        5 |   0
      (3 rows)

      ROLLBACK
      40
      BEGIN
      DECLARE CURSOR
       id | qty 
      ----+-----
        1 |  10
      (1 row)

      COMMIT
      UPDATE 1
       name | is_holdable | is_binary | is_scrollable 
      ------+-------------+-----------+---------------
       hc   | t           | f         | t
      (1 row)

       id | qty 
      ----+-----
        2 |  25
        3 |   5
        4 |  40
        5 |   0
      (4 rows)

      CLOSE CURSOR
      UPDATE 1
      BEGIN
      DECLARE CURSOR
      COMMIT
      ERROR:  cursor "nc" does not exist
      exit 1
      BEGIN
      DECLARE CURSOR
      COMMIT
       name |                      statement                      
      ------+-----------------------------------------------------
       pc   | declare pc cursor with hold for select id from k_t4
      (1 row)

      CLOSE CURSOR ALL
  - name: "The plan a cursor gets"
    run: cd /home/learner/lab/lo-sql && test -s plan.txt && cat plan.txt
    expect: |
      cursor_tuple_fraction|0.1|user
      Sort
        Sort Key: v
        ->  Seq Scan on k_t3
              Filter: ((v % 2) = 0)
      Index Scan using k_t3_v_idx on k_t3
        Filter: ((v % 2) = 0)
      Merge Join
        Merge Cond: (k_t3.id = k_t5.k)
        ->  Index Only Scan using k_t3_pkey on k_t3
        ->  Sort
              Sort Key: k_t5.k
              ->  Seq Scan on k_t5
      Sort
        Sort Key: k_t3.id
        ->  Hash Join
              Hash Cond: (k_t5.k = k_t3.id)
              ->  Seq Scan on k_t5
              ->  Hash
                    ->  Seq Scan on k_t3
  - name: "The same job in MySQL and SQLite"
    run: cd /home/learner/lab/lo-sql && test -s other.txt && cat other.txt
    expect: |
      exit 0
      1bolt 2nut 3washer 4screw 5nail 
      ERROR 1329 (02000) at line 1: No data - zero rows fetched, selected, or processed
      exit 1
      ERROR 1325 (24000) at line 1: Cursor is already open
      exit 1
      ERROR 1328 (HY000) at line 1: Incorrect number of FETCH variables
      exit 1
      0
      Error: in prepare, near "declare": syntax error
        declare c cursor for select id from t1
        ^--- error here
      exit 1
      0
      1 2 3 4 5
```
