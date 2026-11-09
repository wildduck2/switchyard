---
id: plperl-and-pltcl
title: PL/Perl and PL/Tcl
summary: The same functions written twice, once in Perl and once in Tcl, with the argument conventions, what each language does with a null, the SPI interface of each, triggers, and the two things only one of them has.
minutes: 55
objectives:
  - Install both languages and read what each one registered in the catalogue
  - Write the same function in each and know how the arguments arrive
  - Say exactly what a null does on the way in and on the way out of each language
  - Read a composite and an array in each, and see where Tcl stops converting
  - Run SQL from a body with the interface each language provides
  - Trap a failed query in each, and know which one needs a block round it
  - Write a trigger in each and use the per session data each one offers
---

The two lessons before this one were about one language each. This one is about two at once, because the point of reading PL/Perl and PL/Tcl side by side is not either language in itself but what the differences between them say about the procedural language interface. Both are trusted, both are extensions, both get installed with one statement, and both exist because somebody had a job that was easier in that language than in SQL. Underneath, one of them has everything the interface offers and the other has about half of it, and the half it is missing turns up in places nobody expects.

Perl is the one to reach for when the job is text: a body that has to pull something apart with a pattern match is a Perl body, and the language has been in the server since before most of the rest of this course existed. Tcl is the older of the two and the smaller, and it is in the tree for a reason worth knowing, which is that it was the first procedural language PostgreSQL ever had.

The one thing both of them are genuinely about, and the reason this lesson has an objective to itself, is what happens to a null. Perl has a value for it and Tcl does not, and the consequence is one of the sharpest edges anywhere in this course.

The lab is the course database with one table of three rows, a log table, a composite type, a file of one line the last section needs, and every function body written into a file first so it can be read before it is created. The course MySQL and a SQLite file are at the end, where the answer is the same one the two lessons before this one got.

## Two languages, one statement each

The reset script installed both. The catalogue has a row for each, and the rows are not the same shape.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select lanname, lanpltrusted, lanplcallfoid::regproc::text as handler, laninline::regproc::text as inline, lanvalidator::regproc::text as validator from pg_language where lanname in ('plperl', 'pltcl') order by lanname"
plperl|t|plperl_call_handler|plperl_inline_handler|plperl_validator
pltcl|t|pltcl_call_handler|-|-
```

Both are trusted, which is the flag the first lesson of this module was about, so a role that may create objects in the database can install either and anybody can write a function in either. What differs is the three function columns. Perl registered a call handler, an inline handler and a validator. Tcl registered a call handler and nothing else, and the two dashes are the server printing a zero oid, which means there is no such function.

Those two gaps are worth keeping in mind for two whole sections later in this lesson, because a language with no inline handler cannot run a block of code with no function in it, and a language with no validator cannot check a body when the function is created.

The functions themselves say the same thing more plainly.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select proname, probin from pg_proc where proname like 'plperl#_%' escape '#' or proname like 'pltcl#_%' escape '#' order by proname"
plperl_call_handler|$libdir/plperl
plperl_inline_handler|$libdir/plperl
plperl_validator|$libdir/plperl
pltcl_call_handler|$libdir/pltcl
```

Four functions and two libraries, three of them in one and one in the other. Each language is one shared library that the backend loads the first time a function in it is called, and the number of entry points the library exposes is the number of things the server knows how to ask it to do.

## Which Perl and which Tcl

Both libraries have an interpreter linked into them, and both interpreters can be asked about themselves.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select pt_pver() as perl_in_the_server, pt_tver() as tcl_in_the_server"
5.40.1|8.6.17
```

```console runnable
$ perl -e 'printf("%vd\n", $^V);'
5.40.1
```

```console runnable
$ command -v tclsh || echo "there is no tcl program on this machine"
there is no tcl program on this machine
```

The Perl in the server and the Perl on the path are the same build, for the same reason the Python of the lesson before this one was: the extension was built against the system Perl and loads the same library the program does. Tcl is the other case and is the more interesting one, because there is no Tcl program on this machine at all. The language is there, the interpreter is there, and the only way to reach it is through the server. That is worth saying because it means a Tcl body cannot be tested outside the database without installing something, while a Perl body can be run at a shell prompt first.

## The same function twice

Here is the same function in both languages, which is the right place to start because the bodies are the shortest they will ever be and the whole of the calling convention is visible in two lines.

```console runnable
$ cat padd.sql tadd.sql
create function pt_padd(a int, b int) returns int language plperl as $x$
  my ($a, $b) = @_;
  return $a + $b;
$x$;
create function pt_tadd(a int, b int) returns int language pltcl as $x$
  return [expr {$1 + $2}]
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat padd.sql)" -c "$(cat tadd.sql)"
CREATE FUNCTION
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select pt_padd(2, 3) as from_perl, pt_tadd(2, 3) as from_tcl"
5|5
```

Perl gets its arguments in the array every Perl subroutine gets its arguments in, so the first line of a Perl body is almost always the line that names them. Tcl gets them as variables named after their position, so the first argument is a variable whose name is the digit one. Neither language has anything to declare and neither body says what it returns; the declaration in the SQL statement is the only place that is written down.

## The argument names Tcl ignores

The SQL statement that created those two functions gave both arguments names. Perl ignored the names because Perl was always going to use the array. Tcl ignored them too, which is the first surprise of the lesson.

```console runnable
$ cat tnamed.sql
create function pt_tnamed(a int, b int) returns int language pltcl as $x$
  return [expr {$a + $b}]
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat tnamed.sql)"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -tAc "select pt_tnamed(2, 3)"; echo "exit $?"
ERROR:  can't read "a": no such variable
CONTEXT:  while executing
"expr {$a + $b}"
    (procedure "__PLTcl_proc_pt_tnamed_integer_integer" line 3)
    invoked from within
"__PLTcl_proc_pt_tnamed_integer_integer 2 3"
in PL/Tcl function pt_tnamed(integer,integer)
exit 1
```

The function was created without a word of complaint, because there is no validator to complain, and the first call fails with an error from Tcl's own interpreter. The context lines are worth reading all the way down: the server wrapped the body in a procedure whose name is built from the function name and the argument types, and the invocation line shows the two values being passed positionally with no names anywhere. So in PL/Tcl the argument names in the SQL statement are documentation and nothing else, and a body that uses them is a body that compiles and fails.

## What a null does in each

This is the section the lesson exists for.

```console runnable
$ cat pnull.sql tnull.sql
create function pt_pnull(a text) returns text language plperl as $x$
  my ($a) = @_;
  if (!defined $a) {
    return "the argument arrived as undef";
  }
  return "the argument arrived as a string of length " . length($a);
$x$;
create function pt_tnull(a text) returns text language pltcl as $x$
  if {$1 eq ""} {
    return "the argument is an empty string"
  }
  return "the argument is a string of length [string length $1]"
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat pnull.sql)" -c "$(cat tnull.sql)"
CREATE FUNCTION
CREATE FUNCTION
```

The Perl body tests whether the argument is defined, which is the question Perl has for exactly this situation. The Tcl body tests whether the argument is the empty string, because that is the only test available.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select pt_pnull('xy') as given_two_letters, pt_pnull('') as given_empty, pt_pnull(null) as given_null"
the argument arrived as a string of length 2|the argument arrived as a string of length 0|the argument arrived as undef
```

Perl can tell the three cases apart. A two letter string arrives as a two letter string, an empty string arrives as a string of length zero, and a null arrives as the undefined value, which is a thing Perl has in its own right and which the body can ask about.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select pt_tnull('xy') as given_two_letters, pt_tnull('') as given_empty, pt_tnull(null) as given_null"
the argument is a string of length 2|the argument is an empty string|the argument is an empty string
```

Tcl cannot. A two letter string arrives as a two letter string, and both the empty string and the null arrive as the empty string, and there is no way at all to tell which of the two happened. Tcl has no undefined value, so the server has nothing to map a null onto, and it maps it onto the empty string. For a text column that is a genuine ambiguity, and for a function doing anything important with a possibly null text argument it is a bug the language cannot help with.

The fix is the same for both languages and is not written in the body at all.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select coalesce(pt_pstrict(null), 'the function was not called') as perl_with_null, pt_pstrict('') as perl_with_empty, coalesce(pt_tstrict(null), 'the function was not called') as tcl_with_null, pt_tstrict('') as tcl_with_empty"
the function was not called|the function ran|the function was not called|the function ran
```

A function declared strict is not called when any argument is null, so the server returns null without entering the body. That turns the ambiguity into something the declaration handles: a strict Tcl function that receives an empty string knows it is an empty string, because a null would never have got that far. Any Tcl function taking a text argument that could be null should be strict, and if it cannot be strict because it has to do something with the null, the argument has to arrive some other way.

## And a null on the way out

The same asymmetry runs in the other direction, and here Tcl has an answer.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select pt_pnullout(0) is null as perl_undef_is_null, pt_pnullout(1) is null as perl_empty_is_null, length(pt_pnullout(1)) as perl_empty_length"
t|f|0
```

Perl returns the undefined value for null and an empty string for an empty string, and the two come back as different things.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select pt_tnullout(0) is null as tcl_return_null_is_null, pt_tnullout(1) is null as tcl_empty_is_null, length(pt_tnullout(1)) as tcl_empty_length"
t|f|0
```

Tcl cannot return a value that means null, because every Tcl value is a string, so instead it has a command. Calling it ends the function with a null result. Returning an empty string returns an empty string, so the two cases are distinguishable on the way out even though they are not on the way in, as long as the body remembers to call the command rather than returning something.

## A composite

A composite value has to arrive as something each language can take apart, and the two answers are both idiomatic and completely different.

```console runnable
$ cat pcomp.sql tcomp.sql
create function pt_pcomp(p pt_pair) returns setof text language plperl as $x$
  my ($p) = @_;
  return [ "what arrived is a " . ref($p),
           "its keys are " . join(" ", sort keys %{$p}),
           "k is " . $p->{k},
           "v is " . $p->{v} ];
$x$;
create function pt_tcomp(p pt_pair) returns setof text language pltcl as $x$
  return_next "the names of the array are [lsort [array names 1]]"
  return_next "k is $1(k)"
  return_next "v is $1(v)"
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat pcomp.sql)" -c "$(cat tcomp.sql)"
CREATE FUNCTION
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -tAc "select pt_pcomp(row('left', 7)::pt_pair)"
what arrived is a HASH
its keys are k v
k is left
v is 7
```

Perl gets a reference to a hash, keyed by attribute name, with the values already converted. That is the same shape PL/Python used a dictionary for, and a Perl body gets at an attribute with the arrow.

```console runnable
$ psql -w -d learner -tAc "select pt_tcomp(row('left', 7)::pt_pair)"
the names of the array are k v
k is left
v is 7
```

Tcl gets a Tcl array, which in Tcl is a different thing from a list and is the nearest thing the language has to a dictionary. The array's name is the digit one, exactly like a scalar argument's, and the body reads an element with the parenthesis syntax and the list of its names with the command for that. What it must not do is treat the argument as a string, because the variable is not a scalar at all and reading it as one is an error.

## An array

An array argument is where the two languages part company for real.

```console runnable
$ cat parr.sql tarr.sql
create function pt_parr(a int[]) returns setof text language plperl as $x$
  my ($a) = @_;
  return [ "what arrived is a " . ref($a),
           "the first element is " . $a->[0],
           "the count is " . scalar(@{$a}),
           "all of them are " . join(" ", @{$a}) ];
$x$;
create function pt_tarr(a int[]) returns setof text language pltcl as $x$
  return_next "what arrived is $1"
  return_next "its tcl length is [llength $1]"
  return_next "its first tcl element is [lindex $1 0]"
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat parr.sql)" -c "$(cat tarr.sql)"
CREATE FUNCTION
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -tAc "select pt_parr(array[1, 2, 3])"
what arrived is a PostgreSQL::InServer::ARRAY
the first element is 1
the count is 3
all of them are 1 2 3
```

Perl gets an object of the server's own class, which behaves like a reference to an array, so the body indexes it with the arrow, counts it with the usual idiom and flattens it with the usual sigil. It is an object rather than a plain reference because it also knows how to turn itself back into the server's text format, which is what happens if a body uses it as a string.

```console runnable
$ psql -w -d learner -tAc "select pt_tarr(array[1, 2, 3])"
what arrived is {1,2,3}
its tcl length is 1
its first tcl element is 1,2,3
```

Tcl gets the text. Not a Tcl list of three elements but one string containing the array's SQL representation, braces and commas and all. The proof is in the second and third lines, where Tcl's length command says the value is one element long and the first element is the whole thing. So a Tcl body that is given an array and wants to work through it has to parse that text itself, and a body written in the natural way, with the list commands, silently does the wrong thing on every array it is given. This is the single largest gap between the two languages and the reason an array argument to a Tcl function is usually a mistake in the declaration.

## Returning a set

Both languages have the same mechanism for returning many rows, and it is the one PL/Python did not have.

```console runnable
$ cat pset.sql tset.sql
create function pt_pset() returns setof pt_pair language plperl as $x$
  return_next({ k => "a", v => 1 });
  return_next({ k => "b", v => 2 });
  return;
$x$;
create function pt_tset() returns setof pt_pair language pltcl as $x$
  return_next [list k a v 1]
  return_next [list k b v 2]
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat pset.sql)" -c "$(cat tset.sql)"
CREATE FUNCTION
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -c "select * from pt_pset()"
 k | v 
---+---
 a | 1
 b | 2
(2 rows)
```

```console runnable
$ psql -w -d learner -c "select * from pt_tset()"
 k | v 
---+---
 a | 1
 b | 2
(2 rows)
```

A command called once per row, with the row as its argument, and the function simply ends when there are no more. Perl takes a hash reference for a composite row and Tcl takes a list of name and value pairs, which is the same list a Tcl array converts to. Perl can also return a reference to an array of rows in one go, which several bodies earlier in this lesson did, and Tcl has no equivalent of that because it has no reference type.

For a set of plain values it is the same command with a plain value.

```console runnable
$ psql -w -d learner -tAc "select * from pt_psetint()"
30
40
```

```console runnable
$ psql -w -d learner -tAc "select * from pt_tsetint()"
10
20
```

Nothing in the catalogue says which mechanism a body used, and nothing in the result says it either. A row at a time and a whole list are the same function from outside.

## Going back into the database

Each language has its own interface for running SQL, and the two are shaped by the language rather than by the server.

```console runnable
$ cat pspi.sql tspi.sql
create function pt_pspi() returns setof text language plperl as $x$
  my $r = spi_exec_query("select id, note from pt_t1 order by id");
  return_next("what came back is a " . ref($r));
  return_next("its keys are " . join(" ", sort keys %{$r}));
  return_next("processed is " . $r->{processed});
  return_next("status is " . $r->{status});
  foreach my $row (@{$r->{rows}}) {
    return_next("row " . $row->{id} . " is " . $row->{note});
  }
  return;
$x$;
create function pt_tspi() returns setof text language pltcl as $x$
  set n [spi_exec -array R "select id, note from pt_t1 order by id" {
    return_next "row $R(id) is $R(note)"
  }]
  return_next "the call returned $n"
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat pspi.sql)" -c "$(cat tspi.sql)"
CREATE FUNCTION
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -tAc "select * from pt_pspi()"
what came back is a HASH
its keys are processed rows status
processed is 3
status is SPI_OK_SELECT
row 1 is one
row 2 is two
row 3 is three
```

Perl's call returns a hash reference with three keys. The processed count is the number of rows, the rows key holds a reference to an array of hash references, one per row, and the status is a string naming the SPI status code rather than the number PL/Python returned. A Perl body therefore gets the whole result in memory and walks it with the usual loop.

```console runnable
$ psql -w -d learner -tAc "select * from pt_tspi()"
row 1 is one
row 2 is two
row 3 is three
the call returned 3
```

Tcl's call is the other design. It takes the name of an array to put each row into and a block of Tcl code to run for each row, so the loop is inside the call rather than outside it, and what the call returns is the number of rows it processed. There is no result object at all, which means a Tcl body cannot look at the whole result and then decide what to do with it; it decides one row at a time. The block is ordinary Tcl, so the command that returns a row to the caller works inside it, which is how a Tcl set returning function reading a table is written.

## A prepared plan

Both languages have the same two step mechanism and the same reason for it.

```console runnable
$ cat pprep.sql tprep.sql
create function pt_pprep(cut int) returns setof text language plperl as $x$
  my ($cut) = @_;
  my $plan = spi_prepare("select note from pt_t1 where id > \$1 order by id", "int4");
  my $r = spi_exec_prepared($plan, $cut);
  return_next("processed " . $r->{processed});
  foreach my $row (@{$r->{rows}}) {
    return_next("note " . $row->{note});
  }
  spi_freeplan($plan);
  return;
$x$;
create function pt_tprep(cut int) returns setof text language pltcl as $x$
  set plan [spi_prepare "select note from pt_t1 where id > \$1 order by id" {int4}]
  set n [spi_execp -array R $plan [list $1] {
    return_next "note $R(note)"
  }]
  return_next "the call returned $n"
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat pprep.sql)" -c "$(cat tprep.sql)"
CREATE FUNCTION
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -tAc "select * from pt_pprep(1)"
processed 2
note two
note three
```

```console runnable
$ psql -w -d learner -tAc "select * from pt_tprep(1)"
note two
note three
the call returned 2
```

The placeholder is the server's, a dollar sign and a number, and the type list is a string in Perl and a Tcl list in Tcl. Perl hands back a plan it can execute and then free, and Tcl hands back a plan and has a second command for executing one, with the values in a list. Everything the module on [[from-application-code]] says about parameterised queries applies, and so does everything the lesson on PL/Python said about caching the plan, because both languages have somewhere to keep it, which the section on session data comes to.

## Quoting

For the cases a placeholder cannot cover, which is mainly an identifier, Perl has a handful of functions and Tcl has one.

```console runnable
$ cat pquote.sql tquote.sql
create function pt_pquote() returns setof text language plperl as $x$
  return [ "a literal is " . quote_literal("O'Brien"),
           "a nullable undef is " . quote_nullable(undef),
           "an identifier is " . quote_ident("odd name"),
           "looks like a number " . (looks_like_number("12.5") ? "yes" : "no"),
           "and this one does not " . (looks_like_number("abc") ? "yes" : "no"),
           "an array literal is " . encode_array_literal([1, 2, 3]) ];
$x$;
create function pt_tquote() returns setof text language pltcl as $x$
  return_next "quote gives [quote "O'Brien"]"
  return_next "and nothing else is provided"
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat pquote.sql)" -c "$(cat tquote.sql)"
CREATE FUNCTION
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -tAc "select * from pt_pquote()"
a literal is 'O''Brien'
a nullable undef is NULL
an identifier is "odd name"
looks like a number yes
and this one does not no
an array literal is {"1", "2", "3"}
```

The first three are the same three PL/Python had, under the same names, and the other three are Perl's own. The one that tests whether a string looks like a number is the kind of thing a language with no types needs. The one that builds an array literal is how a Perl body passes an array back into a query as text.

```console runnable
$ psql -w -d learner -tAc "select * from pt_tquote()"
quote gives O''Brien
and nothing else is provided
```

Tcl has one command and it is not quite the same thing as the others, because it doubles the quotes inside the value and does not put quotes round the outside. So the body is expected to write the quotes itself and use the command for the middle. For anything more than that a Tcl body is on its own.

## Messages

Both languages reach the server's message levels, and Perl has a second way in.

```console runnable
$ cat pmsg.sql tmsg.sql
create function pt_pmsg() returns int language plperl as $x$
  elog(INFO, "an info line");
  elog(NOTICE, "a notice line");
  warn "a warning through warn";
  return 1;
$x$;
create function pt_tmsg() returns int language pltcl as $x$
  elog INFO "an info line"
  elog NOTICE "a notice line"
  elog WARNING "a warning line"
  return 1
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat pmsg.sql)" -c "$(cat tmsg.sql)"
CREATE FUNCTION
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -c "select pt_pmsg()"
INFO:  an info line
NOTICE:  a notice line
WARNING:  a warning through warn at line 4.
 pt_pmsg 
---------
       1
(1 row)
```

The three levels arrive before the result row, each at its own level, by the route the module on [[functions-and-procedures]] established. Perl's own warning statement is wired to the warning level too, and the server appends the line number inside the body, which no other message in either language does.

```console runnable
$ psql -w -d learner -c "select pt_tmsg()"
INFO:  an info line
NOTICE:  a notice line
WARNING:  a warning line
 pt_tmsg 
---------
       1
(1 row)
```

Tcl has one command with the level as its first word and nothing else, which is the whole of its message interface.

## Errors

Raising an error is where Perl has two spellings and Tcl has one, and where the shape of what the client sees differs most.

```console runnable
$ psql -w -d learner -c "create function pt_pdie() returns int language plperl as 'die \"something went wrong\";'" -c "create function pt_terr() returns int language pltcl as 'error \"something went wrong\"'"
CREATE FUNCTION
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -c "select pt_pdie()"; echo "exit $?"
ERROR:  something went wrong at line 1.
CONTEXT:  PL/Perl function "pt_pdie"
exit 1
```

Perl's own way of raising an exception is the one to use, and the server turns it into an error with the body's line number appended and a context line naming the function. That is one line of context, which is less than a PL/pgSQL error gives and less than the Python traceback of the lesson before this one.

```console runnable
$ psql -w -d learner -c "select pt_terr()"; echo "exit $?"
ERROR:  something went wrong
CONTEXT:  while executing
"error "something went wrong""
    (procedure "__PLTcl_proc_pt_terr" line 2)
    invoked from within
"__PLTcl_proc_pt_terr"
in PL/Tcl function pt_terr()
exit 1
```

Tcl's error command gives the message with no line number, and then the whole Tcl stack: the command that was executing, the generated procedure name and the line inside it, and the invocation. For a body of any size that is more useful than Perl's one line, because it names the command that failed rather than only the function that failed.

```console runnable
$ psql -w -d learner -c "create function pt_pelog() returns int language plperl as 'elog(ERROR, \"raised with elog\");'"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -c "select pt_pelog()"; echo "exit $?"
ERROR:  raised with elog at line 1.
CONTEXT:  PL/Perl function "pt_pelog"
exit 1
```

Perl also has the server's own message function at the error level, which produces exactly the same shape as its native one. Which of the two a body uses is a style question and nothing more.

## The two things only Perl has

Back to the two zero oids from the first section, which are now about to matter.

```console runnable
$ cat doperl.sql dotcl.sql
do $x$
  elog(NOTICE, "a block of perl with no function anywhere");
$x$ language plperl;
do $x$
  elog NOTICE "a block of tcl with no function anywhere"
$x$ language pltcl;
```

```console runnable
$ psql -w -d learner -c "$(cat doperl.sql)"; echo "exit $?"
NOTICE:  a block of perl with no function anywhere
DO
exit 0
```

```console runnable
$ psql -w -d learner -c "$(cat dotcl.sql)"; echo "exit $?"
ERROR:  language "pltcl" does not support inline code execution
exit 1
```

A block of code with no function in it goes through the inline handler, and Tcl does not have one, so the server refuses before anything is compiled. The message is the clearest the server has on the subject, and the first lesson of this module met it from the other side, where SQL is the surprising member of the list of languages with no inline handler. For PL/Tcl it means every piece of Tcl has to be a function, which in practice means a Tcl body cannot be tried out without creating something and dropping it again.

The validator is the other missing one, and its absence is easier to overlook and more expensive.

```console runnable
$ psql -w -d learner -c "create function pt_tbad() returns int language pltcl as 'return [expr {1 +}]'"; echo "exit $?"
CREATE FUNCTION
exit 0
```

```console runnable
$ psql -w -d learner -tAc "select pt_tbad()" 2>&1 | sed -n '1,4p'
ERROR:  missing operand at _@_
in expression "1 +_@_"
CONTEXT:  (parsing expression "1 +")
    invoked from within
```

A body that is not valid Tcl is created without a word, because there is nothing to check it, and the error arrives at the first call. The marker in the message is Tcl's own way of pointing at where in the expression it ran out of operands.

```console runnable
$ psql -w -d learner -c "create function pt_pbad() returns int language plperl as 'return 1 +;'"; echo "exit $?"
ERROR:  syntax error at line 1, at EOF
Execution of aborted due to compilation errors.
CONTEXT:  compilation of PL/Perl function "pt_pbad"
exit 1
```

A body that is not valid Perl is refused at creation, with the compiler's own complaint and a context line saying the compilation of that function is what failed. So the same mistake in the two languages is caught at two completely different times: in Perl while somebody is looking at it, and in Tcl at whatever hour the function first gets called. That is the strongest practical argument in this lesson for preferring Perl, and the reason a PL/Tcl function wants a test that calls it.

## Trapping a failure

Both languages can catch a failed query, and the difference is in what the catch leaves behind.

```console runnable
$ cat peval.sql tsub.sql
create function pt_peval() returns setof text language plperl as $x$
  eval { spi_exec_query("select 1 / 0"); };
  if ($@) {
    my $m = $@;
    $m =~ s/\n.*//s;
    return_next("trapped " . $m);
  }
  my $r = spi_exec_query("select count(*) as n from pt_t1");
  return_next("still running, and the count is " . $r->{rows}[0]{n});
  return;
$x$;
create function pt_tsub() returns setof text language pltcl as $x$
  spi_exec "insert into pt_log values (1, 'kept')"
  if {[catch {
    subtransaction {
      spi_exec "insert into pt_log values (2, 'rolled back')"
      spi_exec "select 1 / 0"
    }
  } msg]} {
    return_next "the inner block was rolled back"
  }
  spi_exec -array R "select id, what from pt_log order by id" {
    return_next "row $R(id) is $R(what)"
  }
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat peval.sql)" -c "$(cat tsub.sql)"
CREATE FUNCTION
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -tAc "select * from pt_peval()"
trapped division by zero at line 2.
still running, and the count is 3
```

Perl's eval block traps the error, the error variable holds the message with the body's line number on it, and the body carries on and runs another query successfully. That second query working is the part to notice: PL/Perl wraps every SPI call in an implicit subtransaction, so the failed division did not leave the surrounding transaction unusable.

```console runnable
$ psql -w -d learner -q -c "delete from pt_log" > /dev/null
```

```console runnable
$ psql -w -d learner -tAc "select * from pt_tsub()"
the inner block was rolled back
row 1 is kept
```

Tcl's catch command traps the error in the same way, but on its own it leaves the transaction in the state the failed query put it in, so the body needs the subtransaction command round the work. With it, the row written inside the block is rolled back, the row written before the block survives, and the body carries on. That is the same savepoint the module on [[transactions]] created by hand, with a Tcl shape, and it is not optional in the way Perl's is.

## Data that lives in the session

Both languages give a body somewhere to keep something between calls.

```console runnable
$ cat tshared.sql
create function pt_tshared() returns int language pltcl as $x$
  global GD
  if {![info exists GD(calls)]} {
    set GD(calls) 0
  }
  incr GD(calls)
  return $GD(calls)
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat tshared.sql)"
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select pt_pshared() as perl_first, pt_pshared() as perl_second, pt_tshared() as tcl_first, pt_tshared() as tcl_second"
1|2|1|2
```

Perl has a hash every function in the session shares, and Tcl has an array by the same convention. Two calls in one statement see one and then two in both languages, which is what a counter in session storage should do.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select pt_pshared() as perl_in_a_new_session, pt_tshared() as tcl_in_a_new_session"
1|1
```

A new session starts both at one, because a new connection starts a new interpreter. This is a cache and not storage, exactly as the lesson before this one said about PL/Python, and a body that depends on something already being in it is a body that breaks on the first call of every session.

```console runnable
$ psql -w -d learner -tAc "select pt_tshare_a()" -c "select pt_tshare_b()"
7
function b can see what function a left, which is 7
```

The sharing is worth proving rather than asserting, because in Tcl it reaches further than people expect: all the Tcl functions in a session run in one interpreter, so a value one function leaves in the shared array is visible to a completely different function. That is convenient and it is also a way for two unrelated functions to interfere with each other, and the only protection is the names they choose.

## A trigger in each

A trigger function is where the calling convention stops looking like a function call at all, and both languages have their own arrangement for it.

```console runnable
$ cat ptrig.sql ttrig.sql
create function pt_ptrig() returns trigger language plperl as $x$
  my @keys = grep { $_ ne "new" and $_ ne "old" and $_ ne "args" } sort keys %{$_TD};
  elog(NOTICE, "the keys are " . join(" ", @keys));
  elog(NOTICE, "event " . $_TD->{event} . " when " . $_TD->{when} . " level " . $_TD->{level} . " name " . $_TD->{name} . " table " . $_TD->{table_name});
  if ($_TD->{new}{note} eq "skip me") {
    return "SKIP";
  }
  $_TD->{new}{note} = uc($_TD->{new}{note});
  return "MODIFY";
$x$;
create function pt_ttrig() returns trigger language pltcl as $x$
  elog NOTICE "op $TG_op when $TG_when level $TG_level name $TG_name table $TG_table_name"
  if {$NEW(note) eq "skip me"} {
    return SKIP
  }
  set NEW(note) [string toupper $NEW(note)]
  return [array get NEW]
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat ptrig.sql)" -c "$(cat ttrig.sql)"
CREATE FUNCTION
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -c "create trigger pt_tr1 before insert on pt_t1 for each row execute function pt_ptrig()"
CREATE TRIGGER
```

```console runnable
$ psql -w -d learner -c "insert into pt_t1 values (4, 'four')"
NOTICE:  the keys are argc event level name relid relname table_name table_schema when
NOTICE:  event INSERT when BEFORE level ROW name pt_tr1 table pt_t1
INSERT 0 1
```

```console runnable
$ psql -w -d learner -c "insert into pt_t1 values (5, 'skip me')"
NOTICE:  the keys are argc event level name relid relname table_name table_schema when
NOTICE:  event INSERT when BEFORE level ROW name pt_tr1 table pt_t1
INSERT 0 0
```

Perl's trigger data is one hash reference with everything in it: the event, the timing, the level, the trigger name, the table and its schema, the relation oid, the argument count, and the old and new rows as hashes of their own. The two words a Perl trigger can return are the same two PL/Python used, one to use the modified row and one to suppress the operation, and suppressing shows as a tag of no rows.

```console runnable
$ psql -w -d learner -c "drop trigger pt_tr1 on pt_t1" -c "create trigger pt_tr2 before insert on pt_t1 for each row execute function pt_ttrig()"
DROP TRIGGER
CREATE TRIGGER
```

```console runnable
$ psql -w -d learner -c "insert into pt_t1 values (6, 'six')"
NOTICE:  op INSERT when BEFORE level ROW name pt_tr2 table pt_t1
INSERT 0 1
```

```console runnable
$ psql -w -d learner -c "insert into pt_t1 values (7, 'skip me')"
NOTICE:  op INSERT when BEFORE level ROW name pt_tr2 table pt_t1
INSERT 0 0
```

Tcl's arrangement is a set of variables rather than one structure, each named for what it holds, and the new row is a Tcl array. The word for suppressing is the same, and returning the modified row means returning the array converted to a list, which is the same list conversion the composite section used. So a Tcl trigger returns a list of names and values where a Perl trigger returns a word.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select id, note from pt_t1 order by id"
1|one
2|two
3|three
4|FOUR
6|SIX
```

Two rows modified and two suppressed, which is both triggers doing their job, and the module on [[triggers]] has everything else about when a trigger fires and in what order.

```console runnable
$ psql -w -d learner -q -c "drop trigger pt_tr2 on pt_t1" -c "delete from pt_t1 where id > 3" > /dev/null
```

## What trusted takes away

The first lesson of this module made the case with Perl. Tcl is the better demonstration, because what a trusted Tcl interpreter is missing is not a mask over an operation but the commands themselves.

```console runnable
$ cat topen.sql tsys.sql popen.sql
create function pt_topen() returns text language pltcl as $x$
  set f [open /tmp/pt-note.txt r]
  return [gets $f]
$x$;
create function pt_tsys() returns int language pltcl as $x$
  exec /bin/true
  return 1
$x$;
create function pt_popen() returns text language plperl as $x$
  open my $fh, "<", "/tmp/pt-note.txt" or return "cannot open";
  my $line = <$fh>;
  close $fh;
  return $line;
$x$;
```

```console runnable
$ psql -w -d learner -c "$(cat topen.sql)" -c "$(cat tsys.sql)"
CREATE FUNCTION
CREATE FUNCTION
```

```console runnable
$ psql -w -d learner -tAc "select pt_topen()" 2>&1 | sed -n '1,3p'
ERROR:  invalid command name "open"
CONTEXT:  while executing
"open /tmp/pt-note.txt r"
```

```console runnable
$ psql -w -d learner -tAc "select pt_tsys()" 2>&1 | sed -n '1,2p'
ERROR:  invalid command name "exec"
CONTEXT:  while executing
```

Tcl's file command and its process command are not refused by a mask: they do not exist in the interpreter at all, so the error is that the command name is invalid. A trusted Tcl body has no way to name the things it is not allowed to do.

```console runnable
$ psql -w -d learner -c "$(cat popen.sql)"; echo "exit $?"
ERROR:  'open' trapped by operation mask at line 2.
CONTEXT:  compilation of PL/Perl function "pt_popen"
exit 1
```

Perl gets there by the other route. The operation is known, the operation mask refuses it, and the refusal arrives during compilation, so a body that tries to open a file cannot be created. Both languages end up equally unable to touch the machine, and the untrusted sibling of each is the one that can.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select name, comment from pg_available_extensions where name in ('plperl', 'plperlu', 'pltcl', 'pltclu') order by name"
plperl|PL/Perl procedural language
plperlu|PL/PerlU untrusted procedural language
pltcl|PL/Tcl procedural language
pltclu|PL/TclU untrusted procedural language
```

Four extensions, two per language, with the comment column repeating the convention the first lesson of this module read.

## The settings each library registers

A language that has settings registers them when its library loads, which is not when the extension is installed.

```console runnable
$ psql -w -d learner -tAc "select count(*) from pg_settings where name like 'pltcl%'" -c "select pt_tadd(1, 1) > 0 as a_tcl_function_ran" -c "select name from pg_settings where name like 'pltcl%' order by name"
0
t
pltcl.start_proc
pltclu.start_proc
```

```console runnable
$ psql -w -d learner -tAc "select count(*) from pg_settings where name like 'plperl%'" -c "select pt_padd(1, 1) > 0 as a_perl_function_ran" -c "select name, setting from pg_settings where name like 'plperl%' order by name"
0
t
plperl.on_init|
plperl.on_plperl_init|
plperl.on_plperlu_init|
plperl.use_strict|off
```

Both counts start at zero in a fresh session, and after one function call in that language the settings are there. Tcl registers one per language, naming a procedure to run when an interpreter starts. Perl registers four: three initialisation hooks and one that controls whether bodies are compiled under Perl's strict pragma, which is off by default and is worth turning on for anything serious.

The reading to take away is the general one, which the module on [[extensions]] comes back to: a setting belonging to a loadable module is invisible until the module is loaded in that session, so a query for it finding nothing does not mean the module is not installed.

## The same question in MySQL

MySQL has one language for a routine body and the clause that would name another one is settled by the grammar.

```console runnable
$ mysql learner -e "drop function if exists pt_m1; create function pt_m1(a int) returns int language perl deterministic return a"; echo "exit $?"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near '' at line 1
exit 1
```

```console runnable
$ mysql learner -e "drop function if exists pt_m1; create function pt_m1(a int) returns int language tcl deterministic return a"; echo "exit $?"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near '' at line 1
exit 1
```

Both names give the same syntax error, which is the parser refusing the clause rather than the server refusing the language, and the first lesson of this module explained why: there is one accepted value and no catalogue of languages to consult.

```console runnable
$ mysql learner -e "drop function if exists pt_m1; create function pt_m1(a int) returns int deterministic return a * 2; select pt_m1(21) as what_it_has_instead"
what_it_has_instead
42
```

```console runnable
$ mysql learner -e "drop function if exists pt_m1"
```

What it has instead is its own dialect, which is perfectly capable of the kind of work the functions in this lesson did. For a body that genuinely needs Perl or Tcl, the only answer there is a shared object compiled in C, which the module on [[other-engines]] sets beside the rest.

## And in SQLite

SQLite is a library inside an application, so a function belongs to the application rather than to the database.

```console runnable
$ sqlite3 pt.db "create function pt_s1() returns int as 1"; echo "exit $?"
Error: in prepare, near "function": syntax error
  create function pt_s1() returns int as 1
         ^--- error here
exit 1
```

There is no statement for creating one, because there is nowhere in the file to put a body. The caret is the engine pointing at the word it did not expect.

```console runnable
$ sqlite3 pt.db "select count(*) as functions_this_program_registered from pragma_function_list where name in ('readfile', 'writefile')"
2
```

What it has is an application registering functions with its own connection, which is what the command line tool does for the two file functions in that count: they are the tool's, not the library's. The lesson before this one did the same thing from Python in one call.

## Clearing up

Both languages are held in place by everything written in them.

```console runnable
$ psql -w -d learner -tAc "select count(*) from pg_depend d where d.refclassid = 'pg_language'::regclass and d.refobjid in (select oid from pg_language where lanname in ('plperl', 'pltcl'))"
41
```

Every function in either language has a dependency row pointing at it, which is why neither extension can be removed while a single one exists, and why a cascade is the only way to remove it along with its functions.

```console runnable
$ psql -w -q -c "drop extension plperl cascade" -c "drop extension pltcl cascade" -c "drop table pt_t1, pt_log" -c "drop type pt_pair cascade" 2>/dev/null
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select count(*) as languages, (select count(*) from pg_proc where proname like 'pt#_%' escape '#' and pronamespace = 'public'::regnamespace) as lab_functions, (select count(*) from pg_class where relname like 'pt#_%' escape '#') as lab_relations from pg_language"
4|0|0
```

Four languages, no lab functions, no lab relations.

## What to remember

PL/Perl and PL/Tcl are both trusted extensions and both install with one statement, and the catalogue row of each tells you most of what the rest of the lesson shows. Perl registered a call handler, an inline handler and a validator. Tcl registered a call handler and nothing else.

Arguments arrive in Perl's argument array and in Tcl as variables named for their position, so the argument names in the SQL statement mean nothing in either language, and a Tcl body that uses a name fails at the first call rather than at creation.

Perl can tell a null from an empty string, because a null arrives as Perl's undefined value. Tcl cannot, because every Tcl value is a string and a null arrives as the empty string. Declaring the function strict is the fix in both languages: the body is not entered at all when an argument is null, so a value that reaches a strict Tcl body is never a null.

On the way out, Perl returns the undefined value for null and Tcl calls a command for it, and in both languages returning an empty string returns an empty string.

A composite arrives as a hash reference in Perl and as a Tcl array, both keyed by attribute name. An array arrives as an object behaving like an array reference in Perl, and in Tcl as the raw text of the array literal, which is one string and not a list. Tcl bodies taking arrays are usually a mistake in the declaration.

Both languages return a set by calling a command once per row. Perl can also return a reference to an array of all the rows at once, and Tcl has no equivalent.

Perl's SPI call hands back a hash with the row count, the rows as an array of hashes, and the status as a string. Tcl's takes the name of an array and a block of code and runs the block once per row, returning the count, so a Tcl body sees one row at a time and never the whole result.

Both have a two step prepared plan with the server's dollar placeholders. Perl has several quoting functions and Tcl has one, which doubles inner quotes without adding outer ones.

Perl raises an error with its own exception statement or with the server's message function at the error level, and the client gets the message with a line number and one line of context. Tcl's error command gives the message plus a Tcl stack trace naming the command that failed.

Only Perl has an inline handler, so a block of code with no function works in Perl and is refused for Tcl by name. Only Perl has a validator, so an invalid Perl body is refused when the function is created and an invalid Tcl body is created happily and fails at the first call.

Perl wraps each SPI call in an implicit subtransaction, so trapping a failed query with an eval block leaves the body able to carry on. Tcl's catch command traps the error but needs the subtransaction command round the work for the same guarantee.

Both have per session shared storage, a hash in Perl and an array in Tcl, both empty in a new session. In Tcl every function in the session shares one interpreter, so one function can see what another left behind.

A Perl trigger gets everything in one hash reference and returns a word. A Tcl trigger gets a set of variables and a Tcl array for the new row, and returns the array converted to a list to modify the row. Both use the same word to suppress the operation, and suppressing reports a tag of no rows.

Trusted Tcl does not have the file and process commands at all, so the error is an invalid command name. Trusted Perl has them and the operation mask refuses them during compilation, so the function cannot be created. Each language has an untrusted sibling extension that removes the restriction.

Each library registers its settings when it is first loaded in a session, not when the extension is installed, so a query that finds none proves nothing about whether the language is there.

MySQL settles the question in its grammar, with one accepted value for the language clause and a syntax error for anything else, and its answer for a body needing another language is a shared object in C. SQLite has no statement for creating a function at all, because an application registers them with its own connection.

```quiz
id: pt-q1
question: The language catalogue shows plperl with three function names and pltcl with one. What does PL/Tcl not have?
options:
  - text: An inline handler and a validator
    correct: true
    explain: The two dash columns are the server printing a zero oid for the inline handler and the validator. The consequence is a block of code with no function being refused for pltcl by name, and an invalid Tcl body being created without complaint and failing at its first call.
  - text: A call handler, which is why a Tcl body is interpreted rather than compiled
    why: The call handler is the one function PL/Tcl does register. Without it the language could not run a body at all.
  - text: An untrusted sibling extension
    why: It has one. The available extension list holds plperl and plperlu beside pltcl and pltclu, two per language.
  - text: Access to the server's SPI interface
    why: It has its own SPI commands, which run a query with the loop inside the call. The missing functions are the inline handler and the validator.
```

```quiz
id: pt-q2
question: A PL/Tcl function is declared with two named integer arguments and its body refers to them by name. What happens?
options:
  - text: The function is created, and the first call fails with an error saying the variable cannot be read
    correct: true
    explain: PL/Tcl passes arguments as variables named for their position, so the name in the SQL statement is documentation and nothing else. There is no validator to notice the body refers to something that will not exist, so the refusal comes at the first call with the generated procedure name in the context lines.
  - text: The statement that creates the function is refused, because the body refers to an unknown variable
    why: That is what a validator would do, and PL/Tcl has none. The create succeeds.
  - text: It works, because PL/Tcl binds the declared names as well as the positions
    why: It binds only the positions. A body using the declared name fails.
  - text: The names are bound as an array keyed by name
    why: An array is how a composite argument arrives, not how scalar arguments are named. Scalars are positional variables.
```

```quiz
id: pt-q3
question: A text argument is null. What does the body see in each language?
options:
  - text: Perl sees its undefined value, and Tcl sees the empty string
    correct: true
    explain: Perl has a value that means nothing, so a Perl body can ask whether the argument is defined and distinguish a null from a string of length zero. Every Tcl value is a string, so a null has nowhere to go and arrives as the empty string, indistinguishable from an empty string that was really passed.
  - text: Both see the empty string, which is why both need a strict declaration
    why: Only Tcl sees the empty string. Perl sees its undefined value and can tell the two apart.
  - text: Both see a null value of their own, since each language has one
    why: Tcl does not have one. That asymmetry is the centre of this lesson.
  - text: Neither is called, because a null argument always ends the call
    why: That is only true for a function declared strict. Without that declaration both bodies run.
```

```quiz
id: pt-q4
question: Why is a strict declaration the fix for PL/Tcl's inability to tell a null from an empty string?
options:
  - text: Because the body is never entered when an argument is null, so an empty string that reaches the body really is an empty string
    correct: true
    explain: The server returns null without calling the function, which takes the ambiguous case out of the body's hands entirely. Anything the body then sees as the empty string was passed as the empty string.
  - text: Because strict makes the server pass a special marker value for null
    why: It passes nothing at all. The function is not called.
  - text: Because strict makes Tcl raise an error on a null argument, which the caller can catch
    why: No error is raised. The call returns null quietly.
  - text: Because strict converts a null argument to the empty string before the call
    why: That conversion is what already happens without strict, and is the problem. Strict skips the call.
```

```quiz
id: pt-q5
question: An integer array is passed to a PL/Tcl function. What does the body receive?
options:
  - text: One string holding the array's SQL text, braces and commas included
    correct: true
    explain: Tcl's length command reports one element and the first element is the whole value, which proves nothing was converted. A Tcl body that wants the elements has to parse that text itself, and a body written with the list commands silently does the wrong thing on every array.
  - text: A Tcl list with one element per array element
    why: That is the natural assumption and it is wrong. The value is a single string.
  - text: A Tcl array keyed by subscript
    why: A Tcl array is how a composite arrives. An array argument arrives as text.
  - text: An object of a server class that behaves like a list
    why: That is PL/Perl's answer. Tcl gets no conversion at all.
```

```quiz
id: pt-q6
question: How does the PL/Tcl command for running a query differ from PL/Perl's?
options:
  - text: Tcl takes the name of an array and a block of code and runs the block once per row, returning the row count
    correct: true
    explain: The loop is inside the call, so a Tcl body sees one row at a time and never has the whole result in hand. Perl's call returns a hash with the row count, the rows as an array of hashes, and the status as a string, so a Perl body can look at everything and then decide.
  - text: Tcl returns a result object with the rows in it, and Perl runs a callback per row
    why: The two are the other way round. Perl returns the result, Tcl runs the block.
  - text: Tcl cannot run a query at all, because it has no SPI interface
    why: It has one. The difference is its shape.
  - text: Tcl needs a prepared plan for every query, while Perl can run text directly
    why: Both can run query text directly, and both have a separate two step mechanism for prepared plans.
```

```quiz
id: pt-q7
question: The same syntax mistake is made in a PL/Perl body and a PL/Tcl body. When is each one caught?
options:
  - text: Perl at creation, Tcl at the first call
    correct: true
    explain: PL/Perl registered a validator, so the body is compiled when the function is created and a bad one is refused with Perl's own complaint. PL/Tcl registered none, so the create succeeds and the error arrives whenever something first calls the function.
  - text: Both at creation, because the server parses every body before storing it
    why: The server stores the body as text and leaves the checking to the language's validator. Tcl has none.
  - text: Both at the first call, because neither language compiles anything early
    why: Perl's validator compiles the body at creation. A bad Perl body cannot be created.
  - text: Perl at the first call, Tcl at creation
    why: That is the reverse. Perl is the one with the validator.
```

```quiz
id: pt-q8
question: A body catches an error from a failed query and then runs another query. Which language needs something extra for the second query to work?
options:
  - text: Tcl, which needs the subtransaction command round the work
    correct: true
    explain: PL/Perl wraps each SPI call in an implicit subtransaction, so trapping with an eval block leaves the surrounding transaction usable. Tcl's catch command traps the error but not the damage, so the body puts the failing work inside a subtransaction block, which is the same savepoint the module on transactions builds by hand.
  - text: Perl, because an eval block only traps Perl errors and not database ones
    why: It traps database errors too, and the error variable holds the message with the body's line number.
  - text: Neither, because the server rolls back only the failed statement in both languages
    why: Perl gets that behaviour from its implicit subtransaction. Tcl does not get it for free.
  - text: Both, because catching an error never makes the transaction usable again
    why: In PL/Perl it does, which is what the implicit subtransaction per SPI call is for.
```

```quiz
id: pt-q9
question: A fresh session reports zero settings whose names begin with the language's name. What does that prove?
options:
  - text: Nothing about whether the language is installed, since a library registers its settings when it is first loaded in that session
    correct: true
    explain: Calling one function in the language loads the library, and the settings appear immediately afterwards. The general rule, which the module on extensions returns to, is that a setting belonging to a loadable module is invisible until the module is loaded in that session.
  - text: That the extension is not installed in this database
    why: It is installed. One function call in that language makes the settings appear without anything being installed in between.
  - text: That the language has no settings of its own
    why: Tcl registers one per language and Perl registers four, including the one controlling the strict pragma.
  - text: That the settings were removed by a superuser
    why: Nothing was removed. They had not been registered yet in this session.
```

```task
id: p-pt-basics
title: "The two languages, their arguments and null"
folder: /home/learner/lab/pt-basics
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pt-basics
  rm -f /home/learner/lab/pt-basics/languages.txt /home/learner/lab/pt-basics/args.txt /home/learner/lab/pt-basics/nulls.txt /home/learner/lab/pt-basics/strict.txt
goal: |
  Install both languages, read what each one registered, then find out how an
  argument reaches a body and what each language does with a null.

  1. `languages.txt` -- the catalogue row of each language with its trusted flag
     and its three function columns, the functions behind them with their
     library, and the Perl and the Tcl the server embeds beside the Perl on the
     path
  2. `args.txt` -- the same two line function written in both languages and
     called in both, then a Tcl body that uses the declared argument names, with
     what its first call says
  3. `nulls.txt` -- a text argument given two letters, an empty string and a
     null, in both languages
  4. `strict.txt` -- the same two functions declared strict and given null, null
     on the way out of each language, and nothing left behind
hints:
  - 'Perl takes its arguments from the array every Perl subroutine takes them from, and Tcl from variables named for their position.'
  - 'There is no validator for Tcl, so a body that cannot work is created without complaint and the error waits for the first call.'
  - 'Perl has a value that means nothing and Tcl has only strings, which is the whole of the difference on the way in.'
  - 'A strict function is not called when an argument is null, so prove it with a coalesce rather than by reading a null result.'
solution: |
  cd /home/learner/lab/pt-basics
  rm -f languages.txt args.txt nulls.txt strict.txt padd.sql tadd.sql tnamed.sql pnull.sql tnull.sql pver.sql tver.sql
  psql -w -q -d learner -c "drop extension if exists plperl cascade" -c "drop extension if exists pltcl cascade" > /dev/null 2>&1
  psql -w -q -d learner -c "create extension plperl" -c "create extension pltcl" > /dev/null
  echo "the two catalogue rows:" >> languages.txt
  psql -w -d learner -tA -F '|' -c "select lanname, lanpltrusted, lanplcallfoid::regproc::text as handler, laninline::regproc::text as inline, lanvalidator::regproc::text as validator from pg_language where lanname in ('plperl', 'pltcl') order by lanname" >> languages.txt
  echo "the functions behind them:" >> languages.txt
  psql -w -d learner -tA -F '|' -c "select proname, probin from pg_proc where proname like 'plperl#_%' escape '#' or proname like 'pltcl#_%' escape '#' order by proname" >> languages.txt
  cat > pver.sql <<'XA1'
  create function xa_pver() returns text language plperl as $x$
    return sprintf("%vd", $^V);
  $x$;
  XA1
  cat > tver.sql <<'XA2'
  create function xa_tver() returns text language pltcl as $x$
    return [info patchlevel]
  $x$;
  XA2
  psql -w -q -d learner -c "$(cat pver.sql)" -c "$(cat tver.sql)" > /dev/null
  echo "the perl and the tcl the server embeds:" >> languages.txt
  psql -w -d learner -tA -F '|' -c "select xa_pver() as perl_in_the_server, xa_tver() as tcl_in_the_server" >> languages.txt
  echo "and the perl on the path:" >> languages.txt
  perl -e 'printf("%vd\n", $^V);' >> languages.txt
  cat > padd.sql <<'XA3'
  create function xa_padd(a int, b int) returns int language plperl as $x$
    my ($a, $b) = @_;
    return $a + $b;
  $x$;
  XA3
  cat > tadd.sql <<'XA4'
  create function xa_tadd(a int, b int) returns int language pltcl as $x$
    return [expr {$1 + $2}]
  $x$;
  XA4
  echo "the two bodies:" >> args.txt
  cat padd.sql tadd.sql >> args.txt
  psql -w -q -d learner -c "$(cat padd.sql)" -c "$(cat tadd.sql)" > /dev/null
  echo "the same call in each:" >> args.txt
  psql -w -d learner -tA -F '|' -c "select xa_padd(2, 3) as from_perl, xa_tadd(2, 3) as from_tcl" >> args.txt
  cat > tnamed.sql <<'XA5'
  create function xa_tnamed(a int, b int) returns int language pltcl as $x$
    return [expr {$a + $b}]
  $x$;
  XA5
  echo "a tcl body that uses the declared names:" >> args.txt
  psql -w -d learner -c "$(cat tnamed.sql)" >> args.txt
  echo "what its first call says:" >> args.txt
  psql -w -d learner -tAc "select xa_tnamed(2, 3)" 2>&1 | sed -n '1p' >> args.txt
  cat > pnull.sql <<'XA6'
  create function xa_pnull(a text) returns text language plperl as $x$
    my ($a) = @_;
    if (!defined $a) {
      return "the argument arrived as undef";
    }
    return "the argument arrived as a string of length " . length($a);
  $x$;
  XA6
  cat > tnull.sql <<'XA7'
  create function xa_tnull(a text) returns text language pltcl as $x$
    if {$1 eq ""} {
      return "the argument is an empty string"
    }
    return "the argument is a string of length [string length $1]"
  $x$;
  XA7
  psql -w -q -d learner -c "$(cat pnull.sql)" -c "$(cat tnull.sql)" > /dev/null
  echo "the three cases in perl:" >> nulls.txt
  psql -w -d learner -tA -F '|' -c "select xa_pnull('xy') as given_two_letters, xa_pnull('') as given_empty, xa_pnull(null) as given_null" >> nulls.txt
  echo "the three cases in tcl:" >> nulls.txt
  psql -w -d learner -tA -F '|' -c "select xa_tnull('xy') as given_two_letters, xa_tnull('') as given_empty, xa_tnull(null) as given_null" >> nulls.txt
  psql -w -q -d learner -c "create function xa_pstrict(a text) returns text language plperl as 'return \"the function ran\";' strict" -c "create function xa_tstrict(a text) returns text language pltcl as 'return \"the function ran\"' strict" > /dev/null
  echo "the same functions declared strict:" >> strict.txt
  psql -w -d learner -tA -F '|' -c "select coalesce(xa_pstrict(null), 'the function was not called') as perl_with_null, xa_pstrict('') as perl_with_empty, coalesce(xa_tstrict(null), 'the function was not called') as tcl_with_null, xa_tstrict('') as tcl_with_empty" >> strict.txt
  psql -w -q -d learner -c "create function xa_pnullout(w int) returns text language plperl as 'return \$_[0] == 0 ? undef : \"\";'" -c "create function xa_tnullout(w int) returns text language pltcl as 'if {\$1 == 0} { return_null } ; return \"\"'" > /dev/null
  echo "null on the way out of perl:" >> strict.txt
  psql -w -d learner -tA -F '|' -c "select xa_pnullout(0) is null as perl_undef_is_null, xa_pnullout(1) is null as perl_empty_is_null, length(xa_pnullout(1)) as perl_empty_length" >> strict.txt
  echo "null on the way out of tcl:" >> strict.txt
  psql -w -d learner -tA -F '|' -c "select xa_tnullout(0) is null as tcl_return_null_is_null, xa_tnullout(1) is null as tcl_empty_is_null, length(xa_tnullout(1)) as tcl_empty_length" >> strict.txt
  psql -w -q -d learner -c "drop extension plperl cascade" -c "drop extension pltcl cascade" > /dev/null 2>&1
  echo "what is left:" >> strict.txt
  psql -w -d learner -tA -F '|' -c "select count(*) as languages, (select count(*) from pg_proc where proname like 'xa#_%' escape '#' and pronamespace = 'public'::regnamespace) as lab_functions from pg_language" >> strict.txt
checks:
  - name: "the two languages and their interpreters"
    run: cd /home/learner/lab/pt-basics && test -s languages.txt && cat languages.txt
    expect: |
      the two catalogue rows:
      plperl|t|plperl_call_handler|plperl_inline_handler|plperl_validator
      pltcl|t|pltcl_call_handler|-|-
      the functions behind them:
      plperl_call_handler|$libdir/plperl
      plperl_inline_handler|$libdir/plperl
      plperl_validator|$libdir/plperl
      pltcl_call_handler|$libdir/pltcl
      the perl and the tcl the server embeds:
      5.40.1|8.6.17
      and the perl on the path:
      5.40.1
  - name: "how an argument arrives"
    run: cd /home/learner/lab/pt-basics && test -s args.txt && cat args.txt
    expect: |
      the two bodies:
      create function xa_padd(a int, b int) returns int language plperl as $x$
        my ($a, $b) = @_;
        return $a + $b;
      $x$;
      create function xa_tadd(a int, b int) returns int language pltcl as $x$
        return [expr {$1 + $2}]
      $x$;
      the same call in each:
      5|5
      a tcl body that uses the declared names:
      CREATE FUNCTION
      what its first call says:
      ERROR:  can't read "a": no such variable
  - name: "a null in each language"
    run: cd /home/learner/lab/pt-basics && test -s nulls.txt && cat nulls.txt
    expect: |
      the three cases in perl:
      the argument arrived as a string of length 2|the argument arrived as a string of length 0|the argument arrived as undef
      the three cases in tcl:
      the argument is a string of length 2|the argument is an empty string|the argument is an empty string
  - name: "strict, and null on the way out"
    run: cd /home/learner/lab/pt-basics && test -s strict.txt && cat strict.txt
    expect: |
      the same functions declared strict:
      the function was not called|the function ran|the function was not called|the function ran
      null on the way out of perl:
      t|f|0
      null on the way out of tcl:
      t|f|0
      what is left:
      4|0
```

```task
id: p-pt-values
title: "Composites, arrays, sets and queries in both languages"
folder: /home/learner/lab/pt-values
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pt-values
  rm -f /home/learner/lab/pt-values/composite.txt /home/learner/lab/pt-values/arrays.txt /home/learner/lab/pt-values/sets.txt /home/learner/lab/pt-values/query.txt
goal: |
  Pass a composite and an array into each language, return a set from each,
  then run a query from inside a body with the interface each one provides.

  1. `composite.txt` -- the two bodies that take a composite, and what each
     language receives
  2. `arrays.txt` -- an array of three integers in Perl, then the same array in
     Tcl with its Tcl length and its first Tcl element
  3. `sets.txt` -- the two set returning bodies, the rows each one produces, and
     a count of the plain values each language returns its own way
  4. `query.txt` -- the two bodies that run a query, what Perl gets back and what
     Tcl does instead, the same query through a prepared plan in each language,
     and nothing left behind
hints:
  - 'A composite is a hash reference in Perl and a Tcl array whose name is the digit one.'
  - 'Tcl is given the array literal as text, so ask it for its own length and its own first element to prove nothing was converted.'
  - 'Both languages return a set by calling a command once per row, and Perl can also return a reference to an array of all of them.'
  - 'The placeholder in a prepared plan is a dollar sign and a number, escaped so the language does not read it as one of its own variables.'
solution: |
  cd /home/learner/lab/pt-values
  rm -f composite.txt arrays.txt sets.txt query.txt pcomp.sql tcomp.sql parr.sql tarr.sql pset.sql tset.sql pspi.sql tspi.sql pprep.sql tprep.sql
  psql -w -q -d learner -c "drop extension if exists plperl cascade" -c "drop extension if exists pltcl cascade" -c "drop table if exists xb_t1" -c "drop type if exists xb_pair cascade" > /dev/null 2>&1
  psql -w -q -d learner -c "create extension plperl" -c "create extension pltcl" -c "create type xb_pair as (k text, v int)" -c "create table xb_t1 (id int, note text)" -c "insert into xb_t1 values (1, 'one'), (2, 'two'), (3, 'three')" > /dev/null
  cat > pcomp.sql <<'XB1'
  create function xb_pcomp(p xb_pair) returns setof text language plperl as $x$
    my ($p) = @_;
    return [ "what arrived is a " . ref($p),
             "its keys are " . join(" ", sort keys %{$p}),
             "k is " . $p->{k} ];
  $x$;
  XB1
  cat > tcomp.sql <<'XB2'
  create function xb_tcomp(p xb_pair) returns setof text language pltcl as $x$
    return_next "the names of the array are [lsort [array names 1]]"
    return_next "k is $1(k)"
  $x$;
  XB2
  echo "the two bodies:" >> composite.txt
  cat pcomp.sql tcomp.sql >> composite.txt
  psql -w -q -d learner -c "$(cat pcomp.sql)" -c "$(cat tcomp.sql)" > /dev/null
  echo "what perl gets:" >> composite.txt
  psql -w -d learner -tAc "select xb_pcomp(row('left', 7)::xb_pair)" >> composite.txt
  echo "what tcl gets:" >> composite.txt
  psql -w -d learner -tAc "select xb_tcomp(row('left', 7)::xb_pair)" >> composite.txt
  cat > parr.sql <<'XB3'
  create function xb_parr(a int[]) returns setof text language plperl as $x$
    my ($a) = @_;
    return [ "what arrived is a " . ref($a),
             "the first element is " . $a->[0],
             "the count is " . scalar(@{$a}) ];
  $x$;
  XB3
  cat > tarr.sql <<'XB4'
  create function xb_tarr(a int[]) returns setof text language pltcl as $x$
    return_next "what arrived is $1"
    return_next "its tcl length is [llength $1]"
    return_next "its first tcl element is [lindex $1 0]"
  $x$;
  XB4
  psql -w -q -d learner -c "$(cat parr.sql)" -c "$(cat tarr.sql)" > /dev/null
  echo "an array in perl:" >> arrays.txt
  psql -w -d learner -tAc "select xb_parr(array[1, 2, 3])" >> arrays.txt
  echo "the same array in tcl:" >> arrays.txt
  psql -w -d learner -tAc "select xb_tarr(array[1, 2, 3])" >> arrays.txt
  cat > pset.sql <<'XB5'
  create function xb_pset() returns setof xb_pair language plperl as $x$
    return_next({ k => "a", v => 1 });
    return_next({ k => "b", v => 2 });
    return;
  $x$;
  XB5
  cat > tset.sql <<'XB6'
  create function xb_tset() returns setof xb_pair language pltcl as $x$
    return_next [list k a v 1]
    return_next [list k b v 2]
  $x$;
  XB6
  echo "the two set returning bodies:" >> sets.txt
  cat pset.sql tset.sql >> sets.txt
  psql -w -q -d learner -c "$(cat pset.sql)" -c "$(cat tset.sql)" > /dev/null
  echo "rows from perl:" >> sets.txt
  psql -w -d learner -tA -F '|' -c "select * from xb_pset()" >> sets.txt
  echo "rows from tcl:" >> sets.txt
  psql -w -d learner -tA -F '|' -c "select * from xb_tset()" >> sets.txt
  psql -w -q -d learner -c "create function xb_psetint() returns setof int language plperl as 'return [30, 40];'" -c "create function xb_tsetint() returns setof int language pltcl as 'return_next 10 ; return_next 20'" > /dev/null
  echo "plain values from each:" >> sets.txt
  psql -w -d learner -tA -F '|' -c "select (select count(*) from xb_psetint()) as from_a_perl_array_ref, (select count(*) from xb_tsetint()) as from_two_tcl_calls" >> sets.txt
  cat > pspi.sql <<'XB7'
  create function xb_pspi() returns setof text language plperl as $x$
    my $r = spi_exec_query("select id, note from xb_t1 order by id");
    return_next("what came back is a " . ref($r));
    return_next("its keys are " . join(" ", sort keys %{$r}));
    return_next("processed is " . $r->{processed});
    return_next("status is " . $r->{status});
    foreach my $row (@{$r->{rows}}) {
      return_next("row " . $row->{id} . " is " . $row->{note});
    }
    return;
  $x$;
  XB7
  cat > tspi.sql <<'XB8'
  create function xb_tspi() returns setof text language pltcl as $x$
    set n [spi_exec -array R "select id, note from xb_t1 order by id" {
      return_next "row $R(id) is $R(note)"
    }]
    return_next "the call returned $n"
  $x$;
  XB8
  echo "the two spi bodies:" >> query.txt
  cat pspi.sql tspi.sql >> query.txt
  psql -w -q -d learner -c "$(cat pspi.sql)" -c "$(cat tspi.sql)" > /dev/null
  echo "what perl gets back:" >> query.txt
  psql -w -d learner -tAc "select * from xb_pspi()" >> query.txt
  echo "what tcl does instead:" >> query.txt
  psql -w -d learner -tAc "select * from xb_tspi()" >> query.txt
  cat > pprep.sql <<'XB9'
  create function xb_pprep(cut int) returns setof text language plperl as $x$
    my ($cut) = @_;
    my $plan = spi_prepare("select note from xb_t1 where id > \$1 order by id", "int4");
    my $r = spi_exec_prepared($plan, $cut);
    return_next("processed " . $r->{processed});
    foreach my $row (@{$r->{rows}}) {
      return_next("note " . $row->{note});
    }
    spi_freeplan($plan);
    return;
  $x$;
  XB9
  cat > tprep.sql <<'XBA'
  create function xb_tprep(cut int) returns setof text language pltcl as $x$
    set plan [spi_prepare "select note from xb_t1 where id > \$1 order by id" {int4}]
    set n [spi_execp -array R $plan [list $1] {
      return_next "note $R(note)"
    }]
    return_next "the call returned $n"
  $x$;
  XBA
  psql -w -q -d learner -c "$(cat pprep.sql)" -c "$(cat tprep.sql)" > /dev/null
  echo "a prepared plan in perl:" >> query.txt
  psql -w -d learner -tAc "select * from xb_pprep(1)" >> query.txt
  echo "and in tcl:" >> query.txt
  psql -w -d learner -tAc "select * from xb_tprep(1)" >> query.txt
  psql -w -q -d learner -c "drop extension plperl cascade" -c "drop extension pltcl cascade" -c "drop table xb_t1" -c "drop type xb_pair cascade" > /dev/null 2>&1
  echo "what is left:" >> query.txt
  psql -w -d learner -tA -F '|' -c "select count(*) as languages, (select count(*) from pg_proc where proname like 'xb#_%' escape '#' and pronamespace = 'public'::regnamespace) as lab_functions, (select count(*) from pg_class where relname like 'xb#_%' escape '#') as lab_relations from pg_language" >> query.txt
checks:
  - name: "a composite in each language"
    run: cd /home/learner/lab/pt-values && test -s composite.txt && cat composite.txt
    expect: |
      the two bodies:
      create function xb_pcomp(p xb_pair) returns setof text language plperl as $x$
        my ($p) = @_;
        return [ "what arrived is a " . ref($p),
                 "its keys are " . join(" ", sort keys %{$p}),
                 "k is " . $p->{k} ];
      $x$;
      create function xb_tcomp(p xb_pair) returns setof text language pltcl as $x$
        return_next "the names of the array are [lsort [array names 1]]"
        return_next "k is $1(k)"
      $x$;
      what perl gets:
      what arrived is a HASH
      its keys are k v
      k is left
      what tcl gets:
      the names of the array are k v
      k is left
  - name: "an array in each language"
    run: cd /home/learner/lab/pt-values && test -s arrays.txt && cat arrays.txt
    expect: |
      an array in perl:
      what arrived is a PostgreSQL::InServer::ARRAY
      the first element is 1
      the count is 3
      the same array in tcl:
      what arrived is {1,2,3}
      its tcl length is 1
      its first tcl element is 1,2,3
  - name: "returning a set"
    run: cd /home/learner/lab/pt-values && test -s sets.txt && cat sets.txt
    expect: |
      the two set returning bodies:
      create function xb_pset() returns setof xb_pair language plperl as $x$
        return_next({ k => "a", v => 1 });
        return_next({ k => "b", v => 2 });
        return;
      $x$;
      create function xb_tset() returns setof xb_pair language pltcl as $x$
        return_next [list k a v 1]
        return_next [list k b v 2]
      $x$;
      rows from perl:
      a|1
      b|2
      rows from tcl:
      a|1
      b|2
      plain values from each:
      2|2
  - name: "running a query from a body"
    run: cd /home/learner/lab/pt-values && test -s query.txt && cat query.txt
    expect: |
      the two spi bodies:
      create function xb_pspi() returns setof text language plperl as $x$
        my $r = spi_exec_query("select id, note from xb_t1 order by id");
        return_next("what came back is a " . ref($r));
        return_next("its keys are " . join(" ", sort keys %{$r}));
        return_next("processed is " . $r->{processed});
        return_next("status is " . $r->{status});
        foreach my $row (@{$r->{rows}}) {
          return_next("row " . $row->{id} . " is " . $row->{note});
        }
        return;
      $x$;
      create function xb_tspi() returns setof text language pltcl as $x$
        set n [spi_exec -array R "select id, note from xb_t1 order by id" {
          return_next "row $R(id) is $R(note)"
        }]
        return_next "the call returned $n"
      $x$;
      what perl gets back:
      what came back is a HASH
      its keys are processed rows status
      processed is 3
      status is SPI_OK_SELECT
      row 1 is one
      row 2 is two
      row 3 is three
      what tcl does instead:
      row 1 is one
      row 2 is two
      row 3 is three
      the call returned 3
      a prepared plan in perl:
      processed 2
      note two
      note three
      and in tcl:
      note two
      note three
      the call returned 2
      what is left:
      4|0|0
```

```task
id: p-pt-errors
title: "Messages, the missing handlers, triggers and what trusted takes away"
folder: /home/learner/lab/pt-errors
timeout: 300
setup: |
  mkdir -p /home/learner/lab/pt-errors
  rm -f /home/learner/lab/pt-errors/errors.txt /home/learner/lab/pt-errors/handlers.txt /home/learner/lab/pt-errors/trigger.txt /home/learner/lab/pt-errors/others.txt
goal: |
  Print messages and raise errors from both languages, meet the two things only
  one of them has, write a trigger in each, then ask the other two engines the
  same question.

  1. `errors.txt` -- the three message levels from each language with the result
     the same call returned, what each one raises, and a failed query trapped in
     Perl and rolled back by a subtransaction in Tcl
  2. `handlers.txt` -- a block of code with no function in each language, a Tcl
     body that is not Tcl with what its first call says, and a Perl body that is
     not Perl
  3. `trigger.txt` -- a row modified and a row skipped through a trigger in each
     language with their tags, and what the table holds afterwards
  4. `others.txt` -- a trusted body that opens a file in each language, the four
     extensions, what MySQL says about another language and what it accepts
     instead, what SQLite says, and nothing left behind
hints:
  - 'Only one of the two languages has an inline handler, so only one of the two blocks runs.'
  - 'Only one of the two languages has a validator, so one bad body is refused at creation and the other is refused at the first call.'
  - 'Perl gets everything in one hash reference and returns a word, while Tcl gets a set of variables and returns its array converted to a list.'
  - 'Trusted Tcl does not have the file command at all, while trusted Perl has it and the operation mask refuses it during compilation.'
solution: |
  cd /home/learner/lab/pt-errors
  rm -f errors.txt handlers.txt trigger.txt others.txt pmsg.sql tmsg.sql peval.sql tsub.sql doperl.sql dotcl.sql ptrig.sql ttrig.sql topen.sql popen.sql xc.db
  psql -w -q -d learner -c "drop extension if exists plperl cascade" -c "drop extension if exists pltcl cascade" -c "drop table if exists xc_t1, xc_log" > /dev/null 2>&1
  psql -w -q -d learner -c "create extension plperl" -c "create extension pltcl" -c "create table xc_t1 (id int, note text)" -c "create table xc_log (id int, what text)" -c "insert into xc_t1 values (1, 'one')" > /dev/null
  cat > pmsg.sql <<'XC1'
  create function xc_pmsg() returns int language plperl as $x$
    elog(INFO, "an info line");
    elog(NOTICE, "a notice line");
    warn "a warning through warn";
    return 1;
  $x$;
  XC1
  cat > tmsg.sql <<'XC2'
  create function xc_tmsg() returns int language pltcl as $x$
    elog INFO "an info line"
    elog NOTICE "a notice line"
    elog WARNING "a warning line"
    return 1
  $x$;
  XC2
  psql -w -q -d learner -c "$(cat pmsg.sql)" -c "$(cat tmsg.sql)" > /dev/null
  echo "the three levels from perl:" >> errors.txt
  psql -w -q -d learner -c "select xc_pmsg()" >> errors.txt 2>&1
  echo "the three levels from tcl:" >> errors.txt
  psql -w -q -d learner -c "select xc_tmsg()" >> errors.txt 2>&1
  psql -w -q -d learner -c "create function xc_pdie() returns int language plperl as 'die \"something went wrong\";'" -c "create function xc_terr() returns int language pltcl as 'error \"something went wrong\"'" > /dev/null
  echo "what perl raises:" >> errors.txt
  psql -w -d learner -tAc "select xc_pdie()" 2>&1 | sed -n '1,2p' >> errors.txt
  echo "what tcl raises:" >> errors.txt
  psql -w -d learner -tAc "select xc_terr()" 2>&1 | sed -n '1,4p' >> errors.txt
  cat > peval.sql <<'XC3'
  create function xc_peval() returns setof text language plperl as $x$
    eval { spi_exec_query("select 1 / 0"); };
    if ($@) {
      my $m = $@;
      $m =~ s/\n.*//s;
      return_next("trapped " . $m);
    }
    my $r = spi_exec_query("select count(*) as n from xc_t1");
    return_next("still running, and the count is " . $r->{rows}[0]{n});
    return;
  $x$;
  XC3
  cat > tsub.sql <<'XC4'
  create function xc_tsub() returns setof text language pltcl as $x$
    spi_exec "insert into xc_log values (1, 'kept')"
    if {[catch {
      subtransaction {
        spi_exec "insert into xc_log values (2, 'rolled back')"
        spi_exec "select 1 / 0"
      }
    } msg]} {
      return_next "the inner block was rolled back"
    }
    spi_exec -array R "select id, what from xc_log order by id" {
      return_next "row $R(id) is $R(what)"
    }
  $x$;
  XC4
  psql -w -q -d learner -c "$(cat peval.sql)" -c "$(cat tsub.sql)" > /dev/null
  echo "perl traps a failed query:" >> errors.txt
  psql -w -d learner -tAc "select * from xc_peval()" >> errors.txt
  echo "tcl needs a subtransaction:" >> errors.txt
  psql -w -d learner -tAc "select * from xc_tsub()" >> errors.txt
  cat > doperl.sql <<'XC5'
  do $x$
    elog(NOTICE, "a block of perl with no function anywhere");
  $x$ language plperl;
  XC5
  cat > dotcl.sql <<'XC6'
  do $x$
    elog NOTICE "a block of tcl with no function anywhere"
  $x$ language pltcl;
  XC6
  echo "a block of code in perl:" >> handlers.txt
  psql -w -q -d learner -c "$(cat doperl.sql)" >> handlers.txt 2>&1
  echo "the same block in tcl:" >> handlers.txt
  psql -w -d learner -q -c "$(cat dotcl.sql)" >> handlers.txt 2>&1
  echo "a tcl body that is not tcl:" >> handlers.txt
  psql -w -d learner -c "create function xc_tbad() returns int language pltcl as 'return [expr {1 +}]'" >> handlers.txt 2>&1
  echo "what its first call says:" >> handlers.txt
  psql -w -d learner -tAc "select xc_tbad()" 2>&1 | sed -n '1,2p' >> handlers.txt
  echo "a perl body that is not perl:" >> handlers.txt
  psql -w -d learner -c "create function xc_pbad() returns int language plperl as 'return 1 +;'" 2>&1 | sed -n '1,3p' >> handlers.txt
  cat > ptrig.sql <<'XC7'
  create function xc_ptrig() returns trigger language plperl as $x$
    my @keys = grep { $_ ne "new" and $_ ne "old" and $_ ne "args" } sort keys %{$_TD};
    elog(NOTICE, "the keys are " . join(" ", @keys));
    if ($_TD->{new}{note} eq "skip me") {
      return "SKIP";
    }
    $_TD->{new}{note} = uc($_TD->{new}{note});
    return "MODIFY";
  $x$;
  XC7
  cat > ttrig.sql <<'XC8'
  create function xc_ttrig() returns trigger language pltcl as $x$
    elog NOTICE "op $TG_op when $TG_when level $TG_level name $TG_name table $TG_table_name"
    if {$NEW(note) eq "skip me"} {
      return SKIP
    }
    set NEW(note) [string toupper $NEW(note)]
    return [array get NEW]
  $x$;
  XC8
  psql -w -q -d learner -c "$(cat ptrig.sql)" -c "$(cat ttrig.sql)" > /dev/null
  psql -w -q -d learner -c "create trigger xc_tr1 before insert on xc_t1 for each row execute function xc_ptrig()" > /dev/null
  echo "a row through the perl trigger:" >> trigger.txt
  psql -w -d learner -c "insert into xc_t1 values (2, 'two')" >> trigger.txt 2>&1
  echo "a row it skips:" >> trigger.txt
  psql -w -d learner -c "insert into xc_t1 values (3, 'skip me')" >> trigger.txt 2>&1
  psql -w -q -d learner -c "drop trigger xc_tr1 on xc_t1" -c "create trigger xc_tr2 before insert on xc_t1 for each row execute function xc_ttrig()" > /dev/null
  echo "a row through the tcl trigger:" >> trigger.txt
  psql -w -d learner -c "insert into xc_t1 values (4, 'four')" >> trigger.txt 2>&1
  echo "a row it skips:" >> trigger.txt
  psql -w -d learner -c "insert into xc_t1 values (5, 'skip me')" >> trigger.txt 2>&1
  echo "what the table holds:" >> trigger.txt
  psql -w -d learner -tA -F '|' -c "select id, note from xc_t1 order by id" >> trigger.txt
  cat > topen.sql <<'XC9'
  create function xc_topen() returns text language pltcl as $x$
    set f [open /etc/hostname r]
    return [gets $f]
  $x$;
  XC9
  cat > popen.sql <<'XCA'
  create function xc_popen() returns text language plperl as $x$
    open my $fh, "<", "/etc/hostname" or return "cannot open";
    my $line = <$fh>;
    close $fh;
    return $line;
  $x$;
  XCA
  psql -w -q -d learner -c "$(cat topen.sql)" > /dev/null
  echo "a trusted tcl body that opens a file:" >> others.txt
  psql -w -d learner -tAc "select xc_topen()" 2>&1 | sed -n '1,3p' >> others.txt
  echo "the same thing in trusted perl:" >> others.txt
  psql -w -d learner -c "$(cat popen.sql)" 2>&1 | sed -n '1,2p' >> others.txt
  echo "the four extensions:" >> others.txt
  psql -w -d learner -tA -F '|' -c "select name, comment from pg_available_extensions where name in ('plperl', 'plperlu', 'pltcl', 'pltclu') order by name" >> others.txt
  echo "what MySQL says about another language:" >> others.txt
  mysql learner -e "drop function if exists xc_m1; create function xc_m1(a int) returns int language perl deterministic return a" >> others.txt 2>&1
  echo "what it accepts instead:" >> others.txt
  mysql learner -e "drop function if exists xc_m1; create function xc_m1(a int) returns int deterministic return a * 2; select xc_m1(21) as what_it_has_instead" >> others.txt 2>&1
  mysql learner -e "drop function if exists xc_m1"
  echo "what SQLite says:" >> others.txt
  sqlite3 xc.db "create function xc_s1() returns int as 1" >> others.txt 2>&1
  psql -w -q -d learner -c "drop trigger xc_tr2 on xc_t1" -c "drop extension plperl cascade" -c "drop extension pltcl cascade" -c "drop table xc_t1, xc_log" > /dev/null 2>&1
  echo "what is left:" >> others.txt
  psql -w -d learner -tA -F '|' -c "select count(*) as languages, (select count(*) from pg_proc where proname like 'xc#_%' escape '#' and pronamespace = 'public'::regnamespace) as lab_functions, (select count(*) from pg_class where relname like 'xc#_%' escape '#') as lab_relations from pg_language" >> others.txt
checks:
  - name: "messages, errors and trapping"
    run: cd /home/learner/lab/pt-errors && test -s errors.txt && cat errors.txt
    expect: |
      the three levels from perl:
      INFO:  an info line
      NOTICE:  a notice line
      WARNING:  a warning through warn at line 4.
       xc_pmsg 
      ---------
             1
      (1 row)

      the three levels from tcl:
      INFO:  an info line
      NOTICE:  a notice line
      WARNING:  a warning line
       xc_tmsg 
      ---------
             1
      (1 row)

      what perl raises:
      ERROR:  something went wrong at line 1.
      CONTEXT:  PL/Perl function "xc_pdie"
      what tcl raises:
      ERROR:  something went wrong
      CONTEXT:  while executing
      "error "something went wrong""
          (procedure "__PLTcl_proc_xc_terr" line 2)
      perl traps a failed query:
      trapped division by zero at line 2.
      still running, and the count is 1
      tcl needs a subtransaction:
      the inner block was rolled back
      row 1 is kept
  - name: "the inline handler and the validator"
    run: cd /home/learner/lab/pt-errors && test -s handlers.txt && cat handlers.txt
    expect: |
      a block of code in perl:
      NOTICE:  a block of perl with no function anywhere
      the same block in tcl:
      ERROR:  language "pltcl" does not support inline code execution
      a tcl body that is not tcl:
      CREATE FUNCTION
      what its first call says:
      ERROR:  missing operand at _@_
      in expression "1 +_@_"
      a perl body that is not perl:
      ERROR:  syntax error at line 1, at EOF
      Execution of aborted due to compilation errors.
      CONTEXT:  compilation of PL/Perl function "xc_pbad"
  - name: "a trigger in each language"
    run: cd /home/learner/lab/pt-errors && test -s trigger.txt && cat trigger.txt
    expect: |
      a row through the perl trigger:
      NOTICE:  the keys are argc event level name relid relname table_name table_schema when
      INSERT 0 1
      a row it skips:
      NOTICE:  the keys are argc event level name relid relname table_name table_schema when
      INSERT 0 0
      a row through the tcl trigger:
      NOTICE:  op INSERT when BEFORE level ROW name xc_tr2 table xc_t1
      INSERT 0 1
      a row it skips:
      NOTICE:  op INSERT when BEFORE level ROW name xc_tr2 table xc_t1
      INSERT 0 0
      what the table holds:
      1|one
      2|TWO
      4|FOUR
  - name: "trusted, and the other engines"
    run: cd /home/learner/lab/pt-errors && test -s others.txt && cat others.txt
    expect: |
      a trusted tcl body that opens a file:
      ERROR:  invalid command name "open"
      CONTEXT:  while executing
      "open /etc/hostname r"
      the same thing in trusted perl:
      ERROR:  'open' trapped by operation mask at line 2.
      CONTEXT:  compilation of PL/Perl function "xc_popen"
      the four extensions:
      plperl|PL/Perl procedural language
      plperlu|PL/PerlU untrusted procedural language
      pltcl|PL/Tcl procedural language
      pltclu|PL/TclU untrusted procedural language
      what MySQL says about another language:
      ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near '' at line 1
      what it accepts instead:
      what_it_has_instead
      42
      what SQLite says:
      Error: in prepare, near "function": syntax error
        create function xc_s1() returns int as 1
               ^--- error here
      what is left:
      4|0|0
```
