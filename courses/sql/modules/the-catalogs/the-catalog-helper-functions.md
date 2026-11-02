---
id: the-catalog-helper-functions
title: "Turning catalog rows back into SQL"
summary: "Recover a definition with pg_get_viewdef, pg_get_indexdef and the rest of the pg_get family, resolve a name with the reg casts, and build a statement safely with quote_ident and format."
minutes: 45
objectives:
  - "Recover the definition of a view, an index, a constraint, a function, a trigger and a rule from the catalog."
  - "Read an expression out of a parsed tree with pg_get_expr, and say why it needs the relation oid."
  - "Resolve a name to an oid with the reg casts, and tell the error form from the null form."
  - "Build a statement out of catalog values with quote_ident, quote_literal and format, and say what the other two engines return instead."
---

The last two lessons read catalogue rows. Several of the columns they turned up were no use to read: the view's query, the index's predicate, the column's default and the partition's bound all came back as a parsed tree, which is the server's internal form and not something anybody can read.

This lesson is about the other direction. The server ships a family of functions that take an oid and give back SQL text, and between them they can reconstruct almost every definition in a database. They are the reason `psql` can print a table, the reason `pg_dump` can write a schema, and the reason you do not have to parse `pg_node_tree` yourself.

They are also the right tool for a job people routinely do badly. If you ever want to know what an index is, the answer is one function call, not a join across three catalogues and a guess about collations.

The lab is the course cluster, the course MySQL and one SQLite file. Nothing is installed and nothing is restarted.

```console runnable
$ cd /home/learner/lab/defs
```

```console runnable
$ Q="psql -w -X -d learner"
```

```console runnable
$ QQ="psql -w -X -q -d learner"
```

## The family

Forty six functions in `pg_catalog` have a name beginning with `pg_get`.

```console runnable
$ $Q -c "select count(*) as functions_whose_name_starts_with_pg_get from pg_proc where proname like 'pg_get%' and pronamespace = 'pg_catalog'::regnamespace"
 functions_whose_name_starts_with_pg_get 
-----------------------------------------
                                      46
(1 row)
```

Most of them are not about definitions at all. `pg_get_wait_events` and `pg_get_shmem_allocations` and `pg_get_replication_slots` are views onto the running server, and they belong to the lessons on monitoring and on replication. The ones this lesson is about are the handful that take an oid and return text.

```console runnable
$ $Q -c "select proname, pg_get_function_result(oid) as it_returns from pg_proc where proname in ('pg_get_viewdef', 'pg_get_indexdef', 'pg_get_constraintdef', 'pg_get_functiondef', 'pg_get_triggerdef', 'pg_get_ruledef', 'pg_get_expr', 'pg_get_partkeydef', 'pg_get_statisticsobjdef') and pronargs = 1 order by 1"
         proname         | it_returns 
-------------------------+------------
 pg_get_constraintdef    | text
 pg_get_functiondef      | text
 pg_get_indexdef         | text
 pg_get_partkeydef       | text
 pg_get_ruledef          | text
 pg_get_statisticsobjdef | text
 pg_get_triggerdef       | text
 pg_get_viewdef          | text
 pg_get_viewdef          | text
(9 rows)
```

Nine rows for eight names, because `pg_get_viewdef` has two one-argument forms: one that takes an oid and one that takes a name as text. Every one of them returns `text`. That is the whole interface.

There is one name that is not in the list, and its absence surprises people every time.

```console runnable
$ $Q -c "select count(*) as functions_named_pg_get_tabledef from pg_proc where proname = 'pg_get_tabledef'"
 functions_named_pg_get_tabledef 
---------------------------------
                               0
(1 row)
```

There is no function that gives you back a `CREATE TABLE`. The columns, the defaults, the constraints, the indexes and the storage parameters are all recoverable one at a time, and `pg_dump` assembles a `CREATE TABLE` out of exactly those pieces, but the server has no single call that does it for you. If you want the statement that would recreate a table, the supported answer is to run `pg_dump --schema-only --table=<name>`, and we did that in [[backup-and-restore]]. Anything else is you writing the assembler.

So the lab builds one ordinary table and then reads back everything the server will tell us about it.

```console runnable
$ $Q -c "create table hf_t (id serial primary key, cid int, note text, amount numeric(10,2) default 0, made_on date default current_date, check (amount >= 0))"
CREATE TABLE
```

```console runnable
$ $Q -c "create unique index hf_t_note on hf_t (lower(note)) where note is not null"
CREATE INDEX
```

## A view

```console runnable
$ $Q -c "create view hf_v as select id, note, amount from hf_t where amount > 0 order by id"
CREATE VIEW
```

`pg_get_viewdef` takes the view's oid and gives back the query.

```console runnable
$ $Q -tAc "select pg_get_viewdef('hf_v'::regclass)"
 SELECT id,
    note,
    amount
   FROM hf_t
  WHERE (amount > (0)::numeric)
  ORDER BY id;
```

That is not the text that was typed. The server did not keep the text. What it kept is the parsed tree, and this output is the tree printed back as SQL, which is why the column list has one name per line, why `FROM` and `WHERE` are indented the way they are, and why `amount > 0` has come back as `(amount > (0)::numeric)` with the comparison parenthesised and the literal given an explicit cast to the column's type.

The second argument asks for the pretty form.

```console runnable
$ $Q -tAc "select pg_get_viewdef('hf_v'::regclass, true)"
 SELECT id,
    note,
    amount
   FROM hf_t
  WHERE amount > 0::numeric
  ORDER BY id;
```

Same tree, fewer parentheses. The pretty form drops the parentheses that only the printer needed and leaves the ones that change the meaning. It is what you want for reading and what `psql` uses; the plain form is what you want if you are going to feed the text back to the server, because it is unambiguous whatever the operator precedence turns out to be.

An integer in the second argument is a wrap column.

```console runnable
$ $Q -tAc "select pg_get_viewdef('hf_v'::regclass, 40)"
 SELECT id, note, amount
   FROM hf_t
  WHERE amount > 0::numeric
  ORDER BY id;
```

The column list fits on one line now because forty characters is wide enough for it. This form exists for tools that print into a fixed width.

And the whole thing can be asked for by name instead of by oid.

```console runnable
$ $Q -tAc "select pg_get_viewdef('hf_v')"
 SELECT id,
    note,
    amount
   FROM hf_t
  WHERE (amount > (0)::numeric)
  ORDER BY id;
```

That form resolves the name the way a query would, through the search path, which is convenient from the command line and a trap in a script: two schemas with a view of the same name will give you whichever one the search path finds first. The oid form has no such ambiguity, which is why everything else in this lesson goes through a `::regclass` cast and not a bare name.

It is worth seeing what the function is reading. The tree is in `pg_rewrite.ev_action`, and it is not the text.

```console runnable
$ $Q -tAc "select pg_get_viewdef('hf_v'::regclass) = (select ev_action from pg_rewrite where ev_class = 'hf_v'::regclass)::text as the_same_text"
f
```

```console runnable
$ $Q -tAc "select length((select ev_action from pg_rewrite where ev_class = 'hf_v'::regclass)::text) > 10 * length(pg_get_viewdef('hf_v'::regclass)) as the_tree_is_an_order_of_magnitude_bigger"
t
```

An order of magnitude bigger, and in a form with no line breaks and no SQL keywords in it. That is the raw material. `pg_get_viewdef` is a printer for it, and the printer lives in the server because only the server knows what the tree means.

## An index

```console runnable
$ $Q -tAc "select indexrelid::regclass::text as the_index, pg_get_indexdef(indexrelid) as the_definition from pg_index where indrelid = 'hf_t'::regclass order by 1"
hf_t_note|CREATE UNIQUE INDEX hf_t_note ON public.hf_t USING btree (lower(note)) WHERE (note IS NOT NULL)
hf_t_pkey|CREATE UNIQUE INDEX hf_t_pkey ON public.hf_t USING btree (id)
```

Two indexes, two complete `CREATE INDEX` statements, each with the schema qualified, the access method named, the expression and the partial predicate in place. You could paste either of them into another database and get the same index.

This is the function to reach for whenever somebody asks what an index is. Everything in the output came out of `pg_index` and `pg_class` and `pg_am` and `pg_collation` and `pg_opclass`, and assembling it by hand is a half hour of joins that gets the include columns wrong.

There is a three-argument form that gives you one column at a time.

```console runnable
$ $Q -c "select pg_get_indexdef('hf_t_note'::regclass, 1, true) as the_first_column, pg_get_indexdef('hf_t_note'::regclass, 2, true) as there_is_no_second"
 the_first_column | there_is_no_second 
------------------+--------------------
 lower(note)      | 
(1 row)
```

Column one of the index is the expression `lower(note)`. Column two is null, because this index has one column. That form is how `psql` prints the per-column list in `\d`, and how you find out what an expression index is actually indexing without parsing the whole statement.

## Constraints

```console runnable
$ $Q -c "select conname, contype, pg_get_constraintdef(oid) as the_definition from pg_constraint where conrelid = 'hf_t'::regclass order by contype, conname"
      conname      | contype |          the_definition          
-------------------+---------+----------------------------------
 hf_t_amount_check | c       | CHECK ((amount >= (0)::numeric))
 hf_t_id_not_null  | n       | NOT NULL id
 hf_t_pkey         | p       | PRIMARY KEY (id)
(3 rows)
```

Three constraints, three definitions, each in the form that would recreate it. The letters in `contype` are from the last lesson: `c` is a check, `p` is a primary key, and `n` is the not-null constraint that has had a `pg_constraint` row of its own since version seventeen.

The pretty flag works here too, and does the same job as it does for a view.

```console runnable
$ $Q -c "select conname, pg_get_constraintdef(oid, true) as the_pretty_form from pg_constraint where conrelid = 'hf_t'::regclass and contype = 'c'"
      conname      |       the_pretty_form        
-------------------+------------------------------
 hf_t_amount_check | CHECK (amount >= 0::numeric)
(1 row)
```

`pg_get_constraintdef` is the only honest way to answer what a foreign key does. The rules, the referenced columns, the match type and the deferrability are all separate columns in `pg_constraint`, and reconstructing the clause from them is exactly the kind of work the function exists to save you.

## A function

```console runnable
$ $Q -c "create function hf_f(x int) returns int language sql immutable as 'select x * 2'"
CREATE FUNCTION
```

```console runnable
$ $Q -c 'create function hf_pl(x int) returns int language plpgsql as $q$ begin if x > 0 then return x; end if; return 0; end $q$'
CREATE FUNCTION
```

```console runnable
$ $Q -c "create function hf_d(a int, b int default 7) returns int language sql as 'select a + b'"
CREATE FUNCTION
```

`pg_get_functiondef` gives back a complete statement.

```console runnable
$ $Q -tAc "select pg_get_functiondef('hf_f(int)'::regprocedure)"
CREATE OR REPLACE FUNCTION public.hf_f(x integer)
 RETURNS integer
 LANGUAGE sql
 IMMUTABLE
AS $function$select x * 2$function$
```

`CREATE OR REPLACE`, not `CREATE`, because the output is meant to be runnable against a database that may already have the function. The argument got its type spelled out as `integer`, the volatility we declared is on its own line, and the body came back wrapped in `$function$` whatever quoting we originally used.

The same function against the plpgsql one.

```console runnable
$ $Q -tAc "select pg_get_functiondef('hf_pl(int)'::regprocedure)"
CREATE OR REPLACE FUNCTION public.hf_pl(x integer)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$ begin if x > 0 then return x; end if; return 0; end $function$
```

The body is the string we gave, byte for byte. The server does not parse a plpgsql body at creation time, so there is nothing to reprint: it kept our text in `prosrc` and handed it straight back. For a function in `sql` with a standard `BEGIN ATOMIC` body the story is different, because that body *is* parsed, and the last lesson's dependency rows were the evidence.

The pieces of a signature have functions of their own.

```console runnable
$ $Q -c "select pg_get_function_arguments('hf_d(int, int)'::regprocedure) as arguments, pg_get_function_identity_arguments('hf_d(int, int)'::regprocedure) as identity_arguments, pg_get_function_result('hf_d(int, int)'::regprocedure) as the_result"
           arguments            |  identity_arguments  | the_result 
--------------------------------+----------------------+------------
 a integer, b integer DEFAULT 7 | a integer, b integer | integer
(1 row)
```

Three answers to three different questions. `pg_get_function_arguments` is what you would write in a `CREATE`, defaults included. `pg_get_function_identity_arguments` is what you would write in a `DROP` or a `GRANT`, which is the same list with the defaults stripped, because a default is not part of a function's identity. `pg_get_function_result` is the return clause.

Those two argument forms being different is the answer to a question people ask a lot, which is why `DROP FUNCTION hf_d(a int, b int DEFAULT 7)` is a syntax error. The identity form is the one the server will accept.

```console runnable
$ $Q -c "select pg_get_function_arg_default('hf_d(int, int)'::regprocedure, 2) as the_second_default, pg_get_function_arg_default('hf_d(int, int)'::regprocedure, 1) is null as the_first_has_none"
 the_second_default | the_first_has_none 
--------------------+--------------------
 7                  | t
(1 row)
```

```console runnable
$ $Q -tAc "select pg_get_function_sqlbody('hf_f(int)'::regprocedure) is null as a_string_literal_body_has_none"
t
```

A function whose body is a string literal has no SQL body in the structured sense, so `pg_get_function_sqlbody` is null. It returns something only for the `BEGIN ATOMIC` form, where the server kept a parsed tree it can print.

## Triggers and rules

```console runnable
$ $Q -c "create function hf_trg() returns trigger language plpgsql as 'begin return new; end'"
CREATE FUNCTION
```

```console runnable
$ $Q -c "create trigger hf_t_bi before insert on hf_t for each row when (new.amount > 0) execute function hf_trg()"
CREATE TRIGGER
```

```console runnable
$ $Q -tAc "select pg_get_triggerdef(oid) from pg_trigger where tgrelid = 'hf_t'::regclass and not tgisinternal"
CREATE TRIGGER hf_t_bi BEFORE INSERT ON public.hf_t FOR EACH ROW WHEN ((new.amount > (0)::numeric)) EXECUTE FUNCTION hf_trg()
```

```console runnable
$ $Q -tAc "select pg_get_triggerdef(oid, true) from pg_trigger where tgrelid = 'hf_t'::regclass and not tgisinternal"
CREATE TRIGGER hf_t_bi BEFORE INSERT ON hf_t FOR EACH ROW WHEN (new.amount > 0::numeric) EXECUTE FUNCTION hf_trg()
```

One function, two forms, and the pretty one is what `psql` shows you. Everything that was separate in `pg_trigger` is back in one line: the timing, the event, the row-or-statement choice, the `WHEN` clause and the function call.

A rule is the same story.

```console runnable
$ $Q -c "create rule hf_no_delete as on delete to hf_t do instead nothing"
CREATE RULE
```

```console runnable
$ $Q -tAc "select rulename, pg_get_ruledef(oid) from pg_rewrite where ev_class = 'hf_t'::regclass order by 1"
hf_no_delete|CREATE RULE hf_no_delete AS
    ON DELETE TO public.hf_t DO INSTEAD NOTHING;
```

And since a view is a rule, the same function will print a view's rule, which is the long way round to the output we started the lesson with.

```console runnable
$ $Q -tAc "select pg_get_ruledef(oid, true) from pg_rewrite where ev_class = 'hf_v'::regclass"
CREATE RULE "_RETURN" AS
    ON SELECT TO hf_v DO INSTEAD  SELECT id,
    note,
    amount
   FROM hf_t
  WHERE amount > 0::numeric
  ORDER BY id;
```

`_RETURN` is the name every view's rule has, `DO INSTEAD` is what makes it a view rather than something that fires alongside the table, and the query after it is the view definition. There is nothing else to a view.

## Expressions

`pg_get_expr` is the general one. Everywhere a catalogue column holds a parsed tree, this is the function that prints it.

```console runnable
$ $Q -c "select attname, pg_get_expr(adbin, adrelid) as the_default from pg_attrdef d join pg_attribute a on a.attrelid = d.adrelid and a.attnum = d.adnum where adrelid = 'hf_t'::regclass order by attname"
 attname |           the_default            
---------+----------------------------------
 amount  | 0
 id      | nextval('hf_t_id_seq'::regclass)
 made_on | CURRENT_DATE
(3 rows)
```

Three defaults, three expressions, each in the form that was written. `0` is a literal, `CURRENT_DATE` is a keyword the server kept as a keyword, and the `serial` column's default is the `nextval` call the sequence lesson in [[creating-tables]] described.

The index's two trees come back the same way.

```console runnable
$ $Q -c "select pg_get_expr(indpred, indrelid) as the_predicate, pg_get_expr(indexprs, indrelid) as the_expression from pg_index where indexrelid = 'hf_t_note'::regclass"
   the_predicate    | the_expression 
--------------------+----------------
 (note IS NOT NULL) | lower(note)
(1 row)
```

The second argument is the relation the expression belongs to. It is not optional decoration: the tree refers to columns by number, and the function needs the relation to turn number three into `note`.

```console runnable
$ $Q -c "select pg_get_expr(indpred, 0) as with_no_relation from pg_index where indexrelid = 'hf_t_note'::regclass"
ERROR:  expression contains variables
```

That is what you get for passing zero. A tree with no column references in it would have printed, which is why the argument is allowed to be zero at all, but every tree in this lesson refers to a column and so every one of them needs the oid.

## Partitioning

```console runnable
$ $Q -c "create table hf_p (id int, region text) partition by range (region)"
CREATE TABLE
```

```console runnable
$ $Q -c "create table hf_p_a partition of hf_p for values from ('a') to ('n')"
CREATE TABLE
```

A partitioned table and a partition have two trees between them, and a function each.

```console runnable
$ $Q -c "select pg_get_partkeydef('hf_p'::regclass) as the_key, pg_get_expr(relpartbound, oid) as the_bound_as_written from pg_class where relname = 'hf_p_a'"
    the_key     |      the_bound_as_written      
----------------+--------------------------------
 RANGE (region) | FOR VALUES FROM ('a') TO ('n')
(1 row)
```

`pg_get_partkeydef` gives back the clause from the parent's `CREATE`. `pg_get_expr` on `relpartbound` gives back the clause from the child's. Both are what you wrote.

There is a second function that gives you what the clause means rather than what it says.

```console runnable
$ $Q -tAc "select pg_get_partition_constraintdef('hf_p_a'::regclass) as what_it_means"
((region IS NOT NULL) AND (region >= 'a'::text) AND (region < 'n'::text))
```

That is the check constraint the server enforces on the partition, which the partitioning lesson in [[large-tables]] used to explain why a row with a null in the key column has nowhere to go. The two functions are two views of the same tree: one in the syntax you typed, one in the logic the planner uses.

## Extended statistics

```console runnable
$ $Q -c "create statistics hf_st on id, note from hf_t"
CREATE STATISTICS
```

```console runnable
$ $Q -tAc "select pg_get_statisticsobjdef(oid) from pg_statistic_ext where stxname = 'hf_st'"
CREATE STATISTICS public.hf_st ON id, note FROM hf_t
```

```console runnable
$ $Q -c "select * from pg_get_statisticsobjdef_columns((select oid from pg_statistic_ext where stxname = 'hf_st'))"
 pg_get_statisticsobjdef_columns 
---------------------------------
 id, note
(1 row)
```

A `CREATE STATISTICS` back, and a column list on its own for a tool that wants to print it in a table. Extended statistics were the subject of a lesson in [[query-tuning]]; what matters here is that they are one more object with a definition the server will hand back.

## The small ones

Four functions that are each one line of work and each save a join.

```console runnable
$ $Q -c "select pg_get_serial_sequence('hf_t', 'id') as the_sequence, pg_get_serial_sequence('hf_t', 'note') is null as a_plain_column_has_none"
    the_sequence    | a_plain_column_has_none 
--------------------+-------------------------
 public.hf_t_id_seq | t
(1 row)
```

`pg_get_serial_sequence` answers the question you want answered about a `serial` column, which is what to call `setval` on. It gives null for a column with no sequence behind it, and it works for identity columns too.

```console runnable
$ $Q -c "select relname, pg_get_userbyid(relowner) as the_owner from pg_class where relname = 'hf_t'"
 relname | the_owner 
---------+-----------
 hf_t    | learner
(1 row)
```

`pg_get_userbyid` turns an oid into a role name without a join against `pg_authid`. Every `relowner`, `proowner` and `nspowner` in the catalogue is a candidate for it. The `::regrole` cast later in this lesson does the same job in a different syntax.

```console runnable
$ $Q -c "create sequence hf_s start 5 increment 3"
CREATE SEQUENCE
```

```console runnable
$ $Q -c "select * from pg_get_sequence_data('hf_s')"
 last_value | is_called 
------------+-----------
          5 | f
(1 row)
```

```console runnable
$ $Q -tAc "select nextval('hf_s') as the_first_value"
5
```

```console runnable
$ $Q -c "select * from pg_get_sequence_data('hf_s')"
 last_value | is_called 
------------+-----------
          5 | t
(1 row)
```

`pg_get_sequence_data` reads the sequence's own relation, which is the one row the last lesson found inside a sequence. The `is_called` flag going from false to true is the whole of why a fresh sequence's first `nextval` returns the start value rather than start plus increment.

```console runnable
$ $Q -c "create role hf_r"
CREATE ROLE
```

```console runnable
$ $Q -c "grant select, insert on hf_t to hf_r"
GRANT
```

```console runnable
$ $Q -c "select pg_get_acl('pg_class'::regclass, 'hf_t'::regclass, 0) as the_whole_list"
               the_whole_list               
--------------------------------------------
 {learner=arwdDxtm/learner,hf_r=ar/learner}
(1 row)
```

```console runnable
$ $Q -tAc "select array_to_string(pg_get_acl('pg_class'::regclass, 'hf_t'::regclass, 0), ' and ') like '%hf_r=ar/learner%' as the_grant_is_in_there"
t
```

`pg_get_acl` reads the privilege array out of whichever catalogue holds it, so one call covers tables and columns and functions and schemas instead of one column name each. The entries are the format the last lesson read: grantee, an equals sign, the privilege letters, a slash, the grantor. Our role has `a` for insert and `r` for select.

```console runnable
$ $Q -tAc "select pg_get_replica_identity_index('hf_t')::text as what_a_row_is_identified_by"
hf_t_pkey
```

And `pg_get_replica_identity_index` answers what logical replication will use to identify a row of this table, which is the primary key unless you have said otherwise. That is the subject of [[replication]], and the function is here because it is one more thing the catalogue will tell you if you ask it in one call rather than five.

## The reg casts

The other half of this lesson is the opposite direction: a name in, an oid out. Postgres does it with a family of types rather than a family of functions.

```console runnable
$ $Q -c "select 'hf_t'::regclass as a_relation, 'hf_f(int)'::regprocedure as a_function, 'numeric'::regtype as a_type, 'learner'::regrole as a_role, 'public'::regnamespace as a_schema"
 a_relation |  a_function   | a_type  | a_role  | a_schema 
------------+---------------+---------+---------+----------
 hf_t       | hf_f(integer) | numeric | learner | public
(1 row)
```

Each of those is a cast from text to a type whose output function prints a name. `hf_t::regclass` resolved the name through the search path and gave back an oid, and printing it turned the oid back into a name. The round trip looks like it did nothing, which is exactly why these casts are everywhere in catalogue queries: `where oid = 'hf_t'::regclass` is one index lookup, and `where relname = 'hf_t'` is a scan that finds the wrong table when two schemas have one.

`regprocedure` is worth a second look. It printed `hf_f(integer)`, with the argument types, because a function name is not unique and the oid belongs to one overload. `regproc` without the argument list exists too, and it fails when the name is ambiguous.

```console runnable
$ $Q -c "select '+(integer,integer)'::regoperator as an_operator, 'simple'::regconfig as a_text_search_configuration, '\"C\"'::regcollation as a_collation"
    an_operator     | a_text_search_configuration | a_collation 
--------------------+-----------------------------+-------------
 +(integer,integer) | simple                      | "C"
(1 row)
```

Three more of them. An operator needs its two operand types for the same reason a function does. A text search configuration and a collation each resolve a name through the search path. There are nine of these types in all, one per catalogue that holds named objects.

What they do with a name that does not resolve is the part to remember.

```console runnable
$ $Q -c "select to_regclass('hf_t') as it_exists, to_regclass('hf_nothing') is null as it_does_not"
 it_exists | it_does_not 
-----------+-------------
 hf_t      | t
(1 row)
```

```console runnable
$ $Q -c "select 'hf_nothing'::regclass" 2>&1
ERROR:  relation "hf_nothing" does not exist
LINE 1: select 'hf_nothing'::regclass
               ^
```

The cast raises. The `to_reg` function returns null. They are the same lookup with two error behaviours, and which one you want depends on whether a missing object is a bug or a question: a migration script that casts will stop, and a monitoring query that wants to know whether a table exists uses `to_regclass` and tests for null.

There is a pair of them that go together.

```console runnable
$ $Q -c "select to_regtype('numeric(10,2)') as the_type_only, to_regtypemod('numeric(10,2)') as the_modifier, format_type(to_regtype('numeric(10,2)'), to_regtypemod('numeric(10,2)')) as put_back_together"
 the_type_only | the_modifier | put_back_together 
---------------+--------------+-------------------
 numeric       |       655366 | numeric(10,2)
(1 row)
```

`to_regtype` throws the modifier away, because a type oid has nowhere to keep it. `to_regtypemod` gives the modifier on its own, as the single packed integer the last lesson met in `atttypmod`. `format_type` takes the two and prints the type as it was written. That is the round trip, and it is the only way to get `numeric(10,2)` back out of a string.

```console runnable
$ $Q -c "select format_type(atttypid, atttypmod) as as_written, format_type(atttypid, null) as without_the_modifier from pg_attribute where attrelid = 'hf_t'::regclass and attname = 'amount'"
  as_written   | without_the_modifier 
---------------+----------------------
 numeric(10,2) | numeric
(1 row)
```

The same function against a real column, which is where you will actually use it, and with a null modifier to show what the type is without one.

## An address, both ways

The last lesson used `pg_identify_object_as_address` to turn a dependency row into a type name and an array of names. There is a function that goes the other way.

```console runnable
$ $Q -c "select * from pg_identify_object_as_address('pg_class'::regclass, 'hf_v'::regclass, 0)"
 type | object_names  | object_args 
------+---------------+-------------
 view | {public,hf_v} | {}
(1 row)
```

```console runnable
$ $Q -c "select classid::regclass as the_catalogue, objid = 'hf_v'::regclass::oid as the_same_object, objsubid from pg_get_object_address('view', '{public,hf_v}', '{}')"
 the_catalogue | the_same_object | objsubid 
---------------+-----------------+----------
 pg_class      | t               |        0
(1 row)
```

A type name and the names, in and out. The oid came back the same as the one the cast gives, so the round trip is lossless.

The sub-id survives it too.

```console runnable
$ $Q -c "select classid::regclass as the_catalogue, objsubid as the_column_number from pg_get_object_address('table column', '{public,hf_t,note}', '{}')"
 the_catalogue | the_column_number 
---------------+-------------------
 pg_class      |                 3
(1 row)
```

`table column` as the type and three names, and the answer is the pair the last lesson called the identity of a column: the relation's oid and the number three.

A function needs its argument types, in the second array.

```console runnable
$ $Q -c "select classid::regclass as the_catalogue, objid = 'hf_f(int)'::regprocedure::oid as the_same_function, objsubid from pg_get_object_address('function', '{public,hf_f}', '{integer}')"
 the_catalogue | the_same_function | objsubid 
---------------+-------------------+----------
 pg_proc       | t                 |        0
(1 row)
```

That pair of functions is how a tool refers to an object across databases. A dump does not write oids, because they will be different on the other side. It writes the type and the names, which is this form, and the restore turns them back into oids with `pg_get_object_address`.

```console runnable
$ $Q -c "select pg_get_object_address('table', '{public,hf_nothing}', '{}')" 2>&1
ERROR:  relation "public.hf_nothing" does not exist
```

And a name that does not resolve raises, in the same words as the cast.

## Comments

```console runnable
$ $QQ -c "comment on table hf_t is 'the table this lesson builds'" && echo "the comment is on the table"
the comment is on the table
```

```console runnable
$ $QQ -c "comment on column hf_t.note is 'the text column'" && echo "and one on a column"
and one on a column
```

```console runnable
$ $QQ -c "comment on index hf_t_note is 'unique on the lowered note'" && echo "and one on the index"
and one on the index
```

A comment is a row in `pg_description` keyed by the same three-part address as a dependency, and three functions read it.

```console runnable
$ $Q -c "select obj_description('hf_t'::regclass, 'pg_class') as on_the_table, col_description('hf_t'::regclass, 3) as on_the_column"
         on_the_table         |  on_the_column  
------------------------------+-----------------
 the table this lesson builds | the text column
(1 row)
```

```console runnable
$ $Q -c "select obj_description('hf_t_note'::regclass) as on_the_index, obj_description('hf_f(int)'::regprocedure, 'pg_proc') is null as the_function_has_none"
        on_the_index        | the_function_has_none 
----------------------------+-----------------------
 unique on the lowered note | t
(1 row)
```

`obj_description` takes the oid and the catalogue name. `col_description` takes the relation and a column number, which is the same thing with the sub-id spelled out. The one-argument form of `obj_description` works without naming the catalogue and is deprecated for a good reason: two catalogues can have rows with the same oid, so the answer can be wrong. Pass the catalogue.

The rows themselves are no secret.

```console runnable
$ $Q -c "select objoid::regclass::text as the_object, objsubid, description from pg_description where objoid in ('hf_t'::regclass, 'hf_t_note'::regclass) order by 1, 2"
 the_object | objsubid |         description          
------------+----------+------------------------------
 hf_t       |        0 | the table this lesson builds
 hf_t       |        3 | the text column
 hf_t_note  |        0 | unique on the lowered note
(3 rows)
```

Three rows: the table, column three of the table, and the index. The sub-id is how one object's comment is told from its column's.

Shared objects have their own function, because their comments are in a shared catalogue.

```console runnable
$ $Q -tAc "select shobj_description((select oid from pg_database where datname = 'learner'), 'pg_database') is null as the_database_has_none"
t
```

```console runnable
$ $QQ -c "comment on database learner is 'the course database'" && echo "the database has one now"
the database has one now
```

```console runnable
$ $Q -tAc "select shobj_description((select oid from pg_database where datname = 'learner'), 'pg_database') as and_now"
the course database
```

```console runnable
$ $QQ -c "comment on database learner is NULL" && echo "and it is off again"
and it is off again
```

`shobj_description` is for databases and roles and tablespaces: the objects that belong to the cluster rather than to one database, which is the same split that gave the last lesson a second dependency catalogue.

## Building a statement safely

Everything so far has been the server handing you text. The other side of the job is you handing text to the server, which is where a catalogue query turns into a statement that runs.

```console runnable
$ $Q -c "select quote_ident('plain') as plain, quote_ident('Mixed Case') as it_needs_quotes, quote_ident('select') as so_does_a_keyword"
 plain | it_needs_quotes | so_does_a_keyword 
-------+-----------------+-------------------
 plain | "Mixed Case"    | "select"
(1 row)
```

`quote_ident` adds double quotes when a name needs them and leaves it alone when it does not. A plain lower-case word needs nothing. A name with a capital letter or a space needs quoting, and so does a reserved word.

```console runnable
$ $Q -c "select quote_literal('it''s') as a_literal, quote_literal(42) as a_number, quote_nullable(null) as a_null, quote_literal(null) is null as the_other_one_gives_null"
 a_literal | a_number | a_null | the_other_one_gives_null 
-----------+----------+--------+--------------------------
 'it''s'   | '42'     | NULL   | t
(1 row)
```

`quote_literal` wraps a value in single quotes and doubles any single quote inside it. It takes anything, not just text, which is why `42` came back as a quoted string: the function's job is to produce a literal, and the server will cast it back. The difference between the two null-handling forms is that `quote_nullable` gives you the four characters `NULL` and `quote_literal` gives you a null, which in string concatenation poisons the whole statement.

That is the reason to use `format` instead of concatenation.

```console runnable
$ $Q -tAc "select format('select %I from %I.%I where %I = %L', 'note', 'public', 'hf_t', 'id', 7) as the_statement"
select note from public.hf_t where id = '7'
```

`%I` is an identifier and `%L` is a literal, and the function applies the right quoting for each. The sequence lesson's dynamic SQL in [[functions-and-procedures]] used this; here it is with catalogue values, which is where it matters most, because the names you are interpolating came from a table and not from you.

```console runnable
$ $Q -tAc "select format('select %I from %I', 'note', 'hf_t; drop table hf_t') as what_quoting_is_for"
select note from "hf_t; drop table hf_t"
```

That is what the quoting is for. The second name is not a table name and the server will not find a table called that, but it is one name and not a statement, and the whole of SQL injection is the difference between those two.

## The catalogue's own foreign keys

One function in the family describes the catalogue instead of an object in it.

```console runnable
$ $Q -c "select count(*) as catalogue_foreign_keys from pg_get_catalog_foreign_keys()"
 catalogue_foreign_keys 
------------------------
                    219
(1 row)
```

Two hundred and nineteen references between catalogue tables, and not one of them is a real foreign key constraint. The system catalogues have no `pg_constraint` rows; the references are a property of the code, and this function is the list the server's own regression tests check them against.

```console runnable
$ $Q -c "select fktable, fkcols, pktable, pkcols, is_array, is_opt from pg_get_catalog_foreign_keys() where fktable = 'pg_depend'::regclass order by fkcols"
  fktable  |    fkcols    | pktable  | pkcols | is_array | is_opt 
-----------+--------------+----------+--------+----------+--------
 pg_depend | {classid}    | pg_class | {oid}  | f        | f
 pg_depend | {refclassid} | pg_class | {oid}  | f        | f
(2 rows)
```

Those are the two the last lesson spent its first section on: `classid` and `refclassid` both point at `pg_class`. Reading them here is the machine-readable version of the sentence that said so.

```console runnable
$ $Q -c "select count(*) as rows_with_an_array_column, count(*) filter (where is_opt) as rows_that_may_be_zero from pg_get_catalog_foreign_keys() where is_array"
 rows_with_an_array_column | rows_that_may_be_zero 
---------------------------+-----------------------
                        19 |                     6
(1 row)
```

Nineteen of the rows describe an array column, which is a reference from every element of an array to a row of another catalogue, and the six optional ones are the columns allowed to hold a zero meaning no reference. Both facts are the sort of thing a tool that walks the catalogue needs and a person reading it works out by hand.

## The keyword list

```console runnable
$ $Q -c "select count(*) as keywords from pg_get_keywords()"
 keywords 
----------
      494
(1 row)
```

```console runnable
$ $Q -c "select catcode, count(*) from pg_get_keywords() group by catcode order by catcode"
 catcode | count 
---------+-------
 C       |    63
 R       |    78
 T       |    23
 U       |   330
(4 rows)
```

The server will tell you its own keyword list, categorised. `U` is unreserved, which is three hundred and thirty words you may use as an identifier without quoting. `R` is reserved. `C` and `T` are the two awkward middle categories: one can be a column name or a function name but not a table name, the other can be a type or a function name.

```console runnable
$ $Q -c "select word, catcode, barelabel from pg_get_keywords() where word in ('select', 'between', 'name', 'value') order by word"
  word   | catcode | barelabel 
---------+---------+-----------
 between | C       | t
 name    | U       | t
 select  | R       | t
 value   | U       | t
(4 rows)
```

`select` is reserved and `name` is not, which is why the last lesson could have a column called `name` and could not have one called `select` without quoting it. `barelabel` says whether the word can be used as a column alias with no `AS`, and this build says yes for all four.

## What psql is doing

Everything in this lesson is what `psql` does when you type a backslash command, and `-E` prints the queries it sends.

```console runnable
$ psql -w -X -E -d learner -c "\d+ hf_v" 2>&1 | grep -c "QUERY"
5
```

Five queries for one `\d+` of a view. And for a table:

```console runnable
$ psql -w -X -E -d learner -c "\d hf_t" 2>&1 | grep -o 'pg_catalog\.pg_get[a-z_]*' | sort -u
pg_catalog.pg_get_constraintdef
pg_catalog.pg_get_expr
pg_catalog.pg_get_indexdef
pg_catalog.pg_get_ruledef
pg_catalog.pg_get_statisticsobjdef_columns
pg_catalog.pg_get_triggerdef
```

Six of the functions from this lesson, in the queries one backslash command sent. There is nothing in `psql` that the server did not tell it.

```console runnable
$ psql -w -X -E -d learner -c "\d+ hf_v" 2>&1 | grep "pg_get_viewdef" | sed "s/'[0-9]*'/'NNNNN'/"
SELECT pg_catalog.pg_get_viewdef('NNNNN'::pg_catalog.oid, true);
```

That is the view's definition being fetched by oid, in the pretty form, exactly as this lesson's second section did it. `psql` is a client with no special access: it reads the catalogue through the same functions you have, which means every `\d` you have ever run is a query you could have written.

```console runnable
$ $QQ -c "drop rule hf_no_delete on hf_t" -c "drop statistics hf_st" -c "drop view hf_v" -c "drop table hf_p cascade" -c "drop owned by hf_r" -c "drop role hf_r" && echo "the rule and the statistics and the view and the partitions and the role are gone"
the rule and the statistics and the view and the partitions and the role are gone
```

```console runnable
$ $QQ -c "drop function hf_f(int)" -c "drop function hf_pl(int)" -c "drop function hf_d(int, int)" -c "drop sequence hf_s" -c "drop table hf_t cascade" -c "drop function hf_trg()" && echo "and so are the functions and the sequence and the table"
and so are the functions and the sequence and the table
```

```console runnable
$ $Q -c "select count(*) as relations_left from pg_class where relname like 'hf_%'"
 relations_left 
----------------
              0
(1 row)
```

## MySQL: the statement, remembered

MySQL does not reconstruct a definition from a parsed form. It keeps the statement.

```console runnable
$ mysql learner -e "create table hf_t (id int primary key auto_increment, note text, amount decimal(10,2) default 0, check (amount >= 0))" && echo "the table is there"
the table is there
```

```console runnable
$ mysql learner --raw -e "show create table hf_t\G"
*************************** 1. row ***************************
       Table: hf_t
Create Table: CREATE TABLE `hf_t` (
  `id` int NOT NULL AUTO_INCREMENT,
  `note` text,
  `amount` decimal(10,2) DEFAULT '0.00',
  PRIMARY KEY (`id`),
  CONSTRAINT `hf_t_chk_1` CHECK ((`amount` >= 0))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
```

That is `SHOW CREATE TABLE`, and it is the one thing in this comparison that Postgres has no answer to at all. Everything is there: the columns with their types, the auto-increment, the default rendered as the engine stores it, the primary key, the check constraint under a name the engine generated, the storage engine, the character set and the collation.

It is not the text that was typed either. The quoting is the engine's, the `DEFAULT '0.00'` is the decimal default printed at the column's scale, and the constraint has a name we did not give it. This is the engine's own rendering of what it stored, which is the same thing Postgres is doing, with the difference that MySQL will render a whole table and Postgres will not.

A view, the same way.

```console runnable
$ mysql learner --default-character-set=utf8mb4 -e "create view hf_v as select id, note from hf_t where amount > 0 order by id" && echo "the view is there"
the view is there
```

```console runnable
$ mysql learner --raw -e "show create view hf_v\G"
*************************** 1. row ***************************
                View: hf_v
         Create View: CREATE ALGORITHM=UNDEFINED DEFINER=`learner`@`localhost` SQL SECURITY DEFINER VIEW `hf_v` AS select `hf_t`.`id` AS `id`,`hf_t`.`note` AS `note` from `hf_t` where (`hf_t`.`amount` > 0) order by `hf_t`.`id`
character_set_client: utf8mb4
collation_connection: utf8mb4_0900_ai_ci
```

```console runnable
$ mysql learner --raw -e "select view_definition from information_schema.views where table_schema = 'learner' and table_name = 'hf_v'\G"
*************************** 1. row ***************************
VIEW_DEFINITION: select `learner`.`hf_t`.`id` AS `id`,`learner`.`hf_t`.`note` AS `note` from `learner`.`hf_t` where (`learner`.`hf_t`.`amount` > 0) order by `learner`.`hf_t`.`id`
```

Two answers to the same question. `SHOW CREATE VIEW` gives a complete statement with the algorithm and the definer and the security mode. `information_schema.views` gives the query only, and it is the same rewritten form with every name qualified: `learner`.`hf_t`.`id` where we wrote `id`. Neither is the text we typed; both are the parsed query printed back, exactly as `pg_get_viewdef` does it.

The two extra lines under the view are the character set the session had when the view was created, which the engine keeps because it affects how the query compares strings. Those are the values the creating session had, not the ones the reading session has, so they are recorded with the object and never change again. We pinned them with `--default-character-set` on the three statements that created the view, the function and the trigger, because without the flag the client takes its character set from the environment and the stored value differs between a terminal and a script. Postgres keeps the equivalent as a collation on the column.

A function.

```console runnable
$ mysql learner --default-character-set=utf8mb4 -e "create function hf_f(x int) returns int deterministic return x * 2" && echo "the function is there"
the function is there
```

```console runnable
$ mysql learner --raw -e "show create function hf_f\G"
*************************** 1. row ***************************
            Function: hf_f
            sql_mode: ONLY_FULL_GROUP_BY,STRICT_TRANS_TABLES,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION
     Create Function: CREATE DEFINER=`learner`@`localhost` FUNCTION `hf_f`(x int) RETURNS int
    DETERMINISTIC
return x * 2
character_set_client: utf8mb4
collation_connection: utf8mb4_0900_ai_ci
  Database Collation: utf8mb4_0900_ai_ci
```

```console runnable
$ mysql learner --raw -e "select routine_definition from information_schema.routines where routine_schema = 'learner' and routine_name = 'hf_f'\G"
*************************** 1. row ***************************
ROUTINE_DEFINITION: return x * 2
```

Again two answers: the complete statement, with the definer and the `DETERMINISTIC` we declared and the `sql_mode` that was in effect, and then the body on its own out of `information_schema`. The body came back byte for byte, like the plpgsql one did in Postgres, and for the same reason: the engine kept the text.

A trigger.

```console runnable
$ printf 'create trigger hf_t_bi before insert on hf_t for each row set new.amount = abs(new.amount);\n' | mysql learner --default-character-set=utf8mb4 && echo "the trigger is there"
the trigger is there
```

```console runnable
$ mysql learner --raw -e "show create trigger hf_t_bi\G" | grep -v Created
*************************** 1. row ***************************
               Trigger: hf_t_bi
              sql_mode: ONLY_FULL_GROUP_BY,STRICT_TRANS_TABLES,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION
SQL Original Statement: CREATE DEFINER=`learner`@`localhost` TRIGGER `hf_t_bi` BEFORE INSERT ON `hf_t` FOR EACH ROW set new.amount = abs(new.amount)
  character_set_client: utf8mb4
  collation_connection: utf8mb4_0900_ai_ci
    Database Collation: utf8mb4_0900_ai_ci
```

```console runnable
$ mysql learner -e "select action_statement from information_schema.triggers where trigger_schema = 'learner'"
ACTION_STATEMENT
set new.amount = abs(new.amount)
```

`SQL Original Statement` is the engine's own name for what it is doing, and it is more honest than most. One line of that output is the creation timestamp, which we have filtered out here because it differs from one run to the next.

And a database.

```console runnable
$ mysql learner -e "show create database learner\G"
*************************** 1. row ***************************
       Database: learner
Create Database: CREATE DATABASE `learner` /*!40100 DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci */ /*!80016 DEFAULT ENCRYPTION='N' */
```

Postgres has nothing like that: there is no `SHOW CREATE DATABASE`, and the way to get a database's definition is to read `pg_database` and assemble it. The comment markers around two of the clauses are MySQL's version-gated comment syntax, which makes the statement portable to an older server that would not understand the clause.

```console runnable
$ mysql learner -e "show create table hf_nothing" 2>&1
ERROR 1146 (42S02) at line 1: Table 'learner.hf_nothing' doesn't exist
```

A name that does not resolve gives an error rather than a null, like the `::regclass` cast and unlike `to_regclass`. There is no null-returning form.

```console runnable
$ mysql learner -e "drop trigger hf_t_bi" && mysql learner -e "drop view hf_v" && mysql learner -e "drop function hf_f" && mysql learner -e "drop table hf_t" && echo "all four are gone"
all four are gone
```

## SQLite: the text, verbatim

```console runnable
$ sqlite3 defs.db "create table hf_t (  id integer primary key,   note text, amount real default 0 check (amount >= 0))" && echo "the table is there"
the table is there
```

```console runnable
$ sqlite3 defs.db "create unique index hf_t_note on hf_t (lower(note)) where note is not null" && echo "and the index"
and the index
```

```console runnable
$ sqlite3 defs.db "create view hf_v as select id, note from hf_t where amount > 0" && echo "and the view"
and the view
```

```console runnable
$ sqlite3 defs.db "create trigger hf_t_bi after insert on hf_t begin update hf_t set amount = abs(amount) where id = new.id; end" && echo "and the trigger"
and the trigger
```

```console runnable
$ sqlite3 defs.db "select type, name, sql from sqlite_schema order by type, name"
index|hf_t_note|CREATE UNIQUE INDEX hf_t_note on hf_t (lower(note)) where note is not null
table|hf_t|CREATE TABLE hf_t (  id integer primary key,   note text, amount real default 0 check (amount >= 0))
trigger|hf_t_bi|CREATE TRIGGER hf_t_bi after insert on hf_t begin update hf_t set amount = abs(amount) where id = new.id; end
view|hf_v|CREATE VIEW hf_v as select id, note from hf_t where amount > 0
```

That is the whole of the comparison. The `sql` column of `sqlite_schema` is the statement as it was typed, down to the two spaces after the opening parenthesis and the lower-case `on` in the index. Nothing has been parsed and reprinted, because nothing was stored in any other form: when the engine opens the file it reads these strings and parses them, which the last two lessons said and this is the proof.

There is therefore no function to recover a definition, because there is nothing to recover it from. There is a dot command that prints the column, which is a convenience of the command-line shell.

```console runnable
$ sqlite3 defs.db ".schema hf_t"
CREATE TABLE hf_t (  id integer primary key,   note text, amount real default 0 check (amount >= 0));
CREATE UNIQUE INDEX hf_t_note on hf_t (lower(note)) where note is not null;
CREATE TRIGGER hf_t_bi after insert on hf_t begin update hf_t set amount = abs(amount) where id = new.id; end;
```

```console runnable
$ sqlite3 defs.db ".dump hf_v"
PRAGMA foreign_keys=OFF;
BEGIN TRANSACTION;
CREATE VIEW hf_v as select id, note from hf_t where amount > 0;
COMMIT;
```

`.schema` printed the table's statement and everything attached to it, and `.dump` wrapped the view's statement in a transaction. Both of those are the shell selecting from `sqlite_schema` and adding a semicolon.

```console runnable
$ sqlite3 defs.db "select name from pragma_function_list where name like '%def%' or name like '%schema%' order by name"
shell_add_schema
shell_module_schema
```

The only two functions in this build whose names suggest they are about schemas are registered by the command-line shell, not by the library, and they are what `.schema` uses to rewrite a statement when you ask it for a table under a different name. The library itself offers no such thing.

The trade is clear enough in both directions. SQLite can give you back the statement you typed and cannot give you anything else: no normalised form, no pretty printer, no per-column index definition, no way to ask what a bound means rather than what it says. Postgres can answer all of those and cannot give you back a single character of what you typed.

## Clearing up

```console runnable
$ rm -f defs.db && echo "the file is gone"
the file is gone
```

```console runnable
$ $Q -c "select count(*) as relations_left from pg_class where relname like 'hf_%'"
 relations_left 
----------------
              0
(1 row)
```

```console runnable
$ mysql learner -e "select count(*) as mysql_tables_left from information_schema.tables where table_schema = 'learner' and table_name like 'hf_%'"
mysql_tables_left
0
```

```console runnable
$ ls -1 | wc -l
0
```

```console runnable
$ pgrep -c -x postgres
9
```

Nothing of ours in any of the three engines, an empty folder, and the nine processes the course cluster started with.

## What to remember

The server keeps a view's query, an index's predicate, a column's default and a partition's bound as a parsed tree, and the `pg_get` family is the printer for those trees.

What you get back is never the text you typed. It is the tree printed as SQL, which is why a view comes back reformatted with explicit casts.

The pretty flag drops the parentheses the printer did not need. The plain form is the one to feed back to a server.

There is no `pg_get_tabledef`. A whole `CREATE TABLE` is assembled from the pieces, and `pg_dump --schema-only` is the supported way to get one.

`pg_get_expr` needs the relation oid because a tree names columns by number, and passing zero fails for any tree that refers to one.

The reg casts resolve a name to an oid through the search path and raise when it does not resolve. The `to_reg` functions are the same lookup returning null instead.

`to_regtype` and `to_regtypemod` together with `format_type` are the round trip that keeps a type modifier.

`quote_ident`, `quote_literal` and `format` with `%I` and `%L` are how a statement is built out of catalogue values. Concatenation is how it is built out of somebody else's input.

`psql -E` prints the queries behind a backslash command, and they are these functions. The client has no access you do not have.

MySQL keeps the statement and will render a whole table with `SHOW CREATE TABLE`, which Postgres cannot do. SQLite keeps the text verbatim and has nothing to reconstruct.

```quiz
id: q-hf-what-viewdef-returns
question: What does pg_get_viewdef give you back?
options:
  - text: The view's parsed tree printed back as SQL, which is not the text that was typed
    correct: true
    explain: The server never kept your text. It kept the tree in pg_rewrite.ev_action, and the function is a printer for that tree, which is why the output comes back reformatted with explicit casts on the literals.
  - text: The exact statement you typed, stored when the view was created
    why: Nothing stores it. Our view came back with one column per line and the literal 0 cast to numeric, neither of which we wrote.
  - text: The contents of pg_rewrite.ev_action as text
    why: Casting that column to text gives the raw tree, which is an order of magnitude longer and has no SQL keywords in it. The function prints the tree, it does not dump it.
  - text: A CREATE VIEW statement ready to run
    why: It gives the query only, with no CREATE VIEW around it. The statement around it is something a dump adds.
```

```quiz
id: q-hf-pretty-flag
question: What does the second argument of pg_get_viewdef or pg_get_constraintdef change when it is true?
options:
  - text: It drops the parentheses the printer added but did not need, leaving the ones that change the meaning
    correct: true
    explain: It is the form psql shows you. The plain form is the one to feed back to a server, because it is unambiguous whatever the operator precedence turns out to be.
  - text: It adds the schema qualification to every name
    why: The schema qualification is in the plain form and the pretty one drops it for the trigger and rule definitions, which is the opposite way round.
  - text: It validates the definition against the current catalogue
    why: Nothing is validated. Both forms print the same tree and neither looks anything up twice.
  - text: It returns the definition as the user who created the object would see it
    why: There is no per-role rendering. The output depends on the tree and on the search path, not on who is asking.
```

```quiz
id: q-hf-no-tabledef
question: There is no pg_get_tabledef. How do you get the statement that would recreate a table?
options:
  - text: Run pg_dump --schema-only against that one table, which assembles it from the same pieces
    correct: true
    explain: The columns, defaults, constraints, indexes and storage parameters are each recoverable on their own, and pg_dump is the supported assembler. Writing your own is writing a dump tool.
  - text: Call pg_get_indexdef on the table's oid
    why: That function is for indexes. Given a table's oid it has nothing to print.
  - text: Read pg_class.relsource
    why: There is no such column. pg_class has thirty four and none of them holds statement text.
  - text: Use pg_get_object_address with the type 'table'
    why: That turns names into an address. It returns three oids and no text at all.
```

```quiz
id: q-hf-expr-relation
question: Why does pg_get_expr take a relation oid as its second argument?
options:
  - text: Because the tree refers to columns by number, and the relation is what turns a number into a name
    correct: true
    explain: Passing zero works only for a tree with no column references in it. Every tree in this lesson had one, and zero got the error about the expression containing variables.
  - text: Because the function checks that you have permission to read the relation
    why: No privilege check happens. Reading the catalogue needs no privilege at all, as the pg_class lesson showed.
  - text: Because one expression can belong to several relations and the oid picks one
    why: An expression belongs to the one relation whose catalogue row holds it. The oid is needed to resolve column numbers, not to disambiguate.
  - text: Because the function needs the relation's collation to print string literals
    why: A collation is printed from the tree itself when it is there. The relation is for column names.
```

```quiz
id: q-hf-identity-arguments
question: What is the difference between pg_get_function_arguments and pg_get_function_identity_arguments?
options:
  - text: The first includes the default values, the second does not, because a default is not part of a function's identity
    correct: true
    explain: The first is what you would write in a CREATE. The second is what DROP and GRANT will accept, which is why dropping a function by its full argument list including DEFAULT is a syntax error.
  - text: The first gives names and types, the second gives types only
    why: Both gave the names in our output. What the identity form dropped was DEFAULT 7.
  - text: The second qualifies each type with its schema
    why: Neither form qualifies the types. Both printed plain integer.
  - text: The first works for any function, the second only for ones with no overloads
    why: Both work for every function. The identity form exists precisely because overloads have to be told apart.
```

```quiz
id: q-hf-reg-vs-to-reg
question: A name does not resolve. What is the difference between casting it to regclass and calling to_regclass?
options:
  - text: The cast raises an error, the function returns null
    correct: true
    explain: Same lookup, two error behaviours. A migration that casts stops; a monitoring query that wants to know whether a table exists uses to_regclass and tests for null.
  - text: The cast returns null, the function raises
    why: It is the other way round. Our 'hf_nothing'::regclass gave the error about the relation not existing.
  - text: The cast ignores the search path and the function respects it
    why: Both resolve through the search path. That is the one thing they have in common.
  - text: They behave identically, and to_regclass is the older spelling
    why: They differ in exactly this, and the choice between them is the whole reason both exist.
```

```quiz
id: q-hf-format
question: What does %I do in format, and why does it matter for a statement built from catalogue values?
options:
  - text: It quotes the value as an identifier, so a name holding a semicolon becomes one quoted name rather than two statements
    correct: true
    explain: Our second example put a whole statement in a table name and got back a single quoted identifier the server will simply fail to find. %L does the same job for a value.
  - text: It inserts the value with no quoting, which is faster
    why: That is plain concatenation, and it is the thing format exists to replace.
  - text: It casts the value to text
    why: The casting is incidental. The quoting is the point.
  - text: It checks the name against pg_class and raises if it does not exist
    why: No lookup happens. format is pure string work and knows nothing about the catalogue.
```

```quiz
id: q-hf-psql-e
question: What does psql -E show you, and what does it prove?
options:
  - text: The queries psql sends for a backslash command, which are these same catalogue functions
    correct: true
    explain: One \d of our table sent queries naming six of them. The client has no access you do not have, so every \d you have run is a query you could have written yourself.
  - text: The server log lines produced by the command
    why: The server log is a different thing and the course cluster's is not readable by the learner account anyway.
  - text: The execution plan of each query
    why: That is EXPLAIN. The -E flag echoes the hidden queries and nothing about their plans.
  - text: The internal C function psql calls for each command
    why: There are no internal C calls to show. Everything psql knows it asked for in SQL.
```

```quiz
id: q-hf-other-engines
question: What do MySQL and SQLite return when you ask for a definition?
options:
  - text: MySQL prints its own rendering of what it stored, including a whole CREATE TABLE, and SQLite returns the statement text verbatim
    correct: true
    explain: SHOW CREATE TABLE is the one thing in this comparison Postgres cannot do at all, and SQLite's sqlite_schema.sql is the characters you typed, down to the spacing, because that text is the only form the definition has.
  - text: Both return the text as typed
    why: MySQL does not. Our view came back with every name qualified and our default came back as '0.00', neither of which we wrote.
  - text: Both reconstruct the definition from a parsed form
    why: SQLite does not. There is nothing to reconstruct from, which is why there is no function for it and the dot commands just select the column.
  - text: Neither has an equivalent, and both need an external dump tool
    why: Both answer the question from SQL. It is Postgres that needs a dump tool for a whole table.
```

```task
id: p-def-recover
title: "Recovering every definition the server will give you"
folder: /home/learner/lab/def1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/def1
  cd /home/learner/lab/def1
  rm -f views.txt indexes.txt pieces.txt functions.txt
  psql -w -X -q -d learner -c "drop rule if exists f1_no_delete on f1_t" -c "drop statistics if exists f1_st" -c "drop view if exists f1_v cascade" -c "drop table if exists f1_p cascade" -c "drop table if exists f1_t cascade" > /dev/null 2>&1
  psql -w -X -q -d learner -c "drop function if exists f1_f(int)" -c "drop function if exists f1_pl(int)" -c "drop function if exists f1_d(int, int)" -c "drop function if exists f1_trg() cascade" > /dev/null 2>&1
goal: |
  1. Build a table with a serial primary key, a numeric column with a default, a date column with a default and a check constraint, a unique partial index on an expression, and a view over the table.
  2. Show that the oid form and the name form of pg_get_viewdef agree, then print the plain form, the pretty form and the form wrapped at forty columns. Show that the parsed tree in pg_rewrite is more than ten times longer than the printed SQL, and print the view's rule with pg_get_ruledef.
  3. Count the indexes on the table and print a complete definition for each. Print column one and column two of the partial index with the three-argument form, then read its predicate and its expression with pg_get_expr, and try the same call with a relation oid of zero.
  4. Count the constraints and print a definition for each, then the pretty form of the check. Read all three column defaults. Make a partitioned table with one partition and print the partition key, the bound as written and the bound as a constraint. Create an extended statistics object and print its definition.
  5. Create a function with a string body, one in plpgsql, one with a default argument and a trigger function, then a trigger and a rule. Count the functions, print a complete definition for the first two, print the three signature helpers and the two argument defaults, show that the string body has no SQL body, and print the trigger and the rule. Clear up and show nothing is left.
hints:
  - 'Every one of these functions takes an oid, so cast the name with colon colon regclass or regprocedure.'
  - 'The wrap form takes an integer as the second argument and the pretty form takes true.'
  - 'Redirect the error from pg_get_expr into the file with 2 greater-than and 1.'
  - 'A function identity for a drop is not the same string as its arguments, which is what the two helpers are for.'
solution: |
  cd /home/learner/lab/def1
  Q="psql -w -X -d learner"
  QQ="psql -w -X -q -d learner"
  $QQ -c "create table f1_t (id serial primary key, cid int, note text, amount numeric(10,2) default 0, made_on date default current_date, check (amount >= 0))"
  $QQ -c "create unique index f1_t_note on f1_t (lower(note)) where note is not null"
  $QQ -c "create view f1_v as select id, note, amount from f1_t where amount > 0 order by id"
  $Q -tAc "select pg_get_viewdef('f1_v'::regclass) = pg_get_viewdef('f1_v') as by_oid_and_by_name_agree" > views.txt
  $Q -tAc "select pg_get_viewdef('f1_v'::regclass)" >> views.txt
  $Q -tAc "select pg_get_viewdef('f1_v'::regclass, true)" >> views.txt
  $Q -tAc "select pg_get_viewdef('f1_v'::regclass, 40)" >> views.txt
  $Q -tAc "select length((select ev_action from pg_rewrite where ev_class = 'f1_v'::regclass)::text) > 10 * length(pg_get_viewdef('f1_v'::regclass)) as the_tree_is_much_bigger" >> views.txt
  $Q -tAc "select pg_get_ruledef(oid, true) from pg_rewrite where ev_class = 'f1_v'::regclass" >> views.txt
  $Q -tAc "select count(*) as indexes_on_the_table from pg_index where indrelid = 'f1_t'::regclass" > indexes.txt
  $Q -tAc "select indexrelid::regclass::text as the_index, pg_get_indexdef(indexrelid) as the_definition from pg_index where indrelid = 'f1_t'::regclass order by 1" >> indexes.txt
  $Q -c "select pg_get_indexdef('f1_t_note'::regclass, 1, true) as the_first_column, pg_get_indexdef('f1_t_note'::regclass, 2, true) as there_is_no_second" >> indexes.txt
  $Q -c "select pg_get_expr(indpred, indrelid) as the_predicate, pg_get_expr(indexprs, indrelid) as the_expression from pg_index where indexrelid = 'f1_t_note'::regclass" >> indexes.txt
  $Q -c "select pg_get_expr(indpred, 0) as with_no_relation from pg_index where indexrelid = 'f1_t_note'::regclass" >> indexes.txt 2>&1
  $Q -tAc "select count(*) as constraints_on_the_table from pg_constraint where conrelid = 'f1_t'::regclass" > pieces.txt
  $Q -c "select conname, contype, pg_get_constraintdef(oid) as the_definition from pg_constraint where conrelid = 'f1_t'::regclass order by contype, conname" >> pieces.txt
  $Q -c "select conname, pg_get_constraintdef(oid, true) as the_pretty_form from pg_constraint where conrelid = 'f1_t'::regclass and contype = 'c'" >> pieces.txt
  $Q -c "select attname, pg_get_expr(adbin, adrelid) as the_default from pg_attrdef d join pg_attribute a on a.attrelid = d.adrelid and a.attnum = d.adnum where adrelid = 'f1_t'::regclass order by attname" >> pieces.txt
  $QQ -c "create table f1_p (id int, region text) partition by range (region)"
  $QQ -c "create table f1_p_a partition of f1_p for values from ('a') to ('n')"
  $Q -c "select pg_get_partkeydef('f1_p'::regclass) as the_key, pg_get_expr(relpartbound, oid) as the_bound_as_written from pg_class where relname = 'f1_p_a'" >> pieces.txt
  $Q -tAc "select pg_get_partition_constraintdef('f1_p_a'::regclass) as what_it_means" >> pieces.txt
  $QQ -c "create statistics f1_st on id, note from f1_t"
  $Q -tAc "select pg_get_statisticsobjdef(oid) from pg_statistic_ext where stxname = 'f1_st'" >> pieces.txt
  $QQ -c "create function f1_f(x int) returns int language sql immutable as 'select x * 2'"
  $QQ -c 'create function f1_pl(x int) returns int language plpgsql as $q$ begin return x; end $q$'
  $QQ -c "create function f1_d(a int, b int default 7) returns int language sql as 'select a + b'"
  $QQ -c "create function f1_trg() returns trigger language plpgsql as 'begin return new; end'"
  $QQ -c "create trigger f1_t_bi before insert on f1_t for each row when (new.amount > 0) execute function f1_trg()"
  $QQ -c "create rule f1_no_delete as on delete to f1_t do instead nothing"
  $Q -tAc "select count(*) as functions_of_ours from pg_proc where proname like 'f1\_%' and pronamespace = 'public'::regnamespace" > functions.txt
  $Q -tAc "select pg_get_functiondef('f1_f(int)'::regprocedure)" >> functions.txt
  $Q -tAc "select pg_get_functiondef('f1_pl(int)'::regprocedure)" >> functions.txt
  $Q -c "select pg_get_function_arguments('f1_d(int, int)'::regprocedure) as arguments, pg_get_function_identity_arguments('f1_d(int, int)'::regprocedure) as identity_arguments, pg_get_function_result('f1_d(int, int)'::regprocedure) as the_result" >> functions.txt
  $Q -c "select pg_get_function_arg_default('f1_d(int, int)'::regprocedure, 2) as the_second_default, pg_get_function_arg_default('f1_d(int, int)'::regprocedure, 1) is null as the_first_has_none" >> functions.txt
  $Q -tAc "select pg_get_function_sqlbody('f1_f(int)'::regprocedure) is null as a_string_body_has_none" >> functions.txt
  $Q -tAc "select pg_get_triggerdef(oid, true) from pg_trigger where tgrelid = 'f1_t'::regclass and not tgisinternal" >> functions.txt
  $Q -tAc "select pg_get_ruledef(oid) from pg_rewrite where ev_class = 'f1_t'::regclass and rulename = 'f1_no_delete'" >> functions.txt
  $QQ -c "drop rule f1_no_delete on f1_t" -c "drop statistics f1_st" -c "drop view f1_v" -c "drop table f1_p cascade" -c "drop table f1_t cascade"
  $QQ -c "drop function f1_f(int)" -c "drop function f1_pl(int)" -c "drop function f1_d(int, int)" -c "drop function f1_trg()"
  $Q -tAc "select count(*) as relations_left from pg_class where relname like 'f1\_%'" >> functions.txt
checks:
  - name: "A view, four ways"
    run: cd /home/learner/lab/def1 && test -s views.txt && cat views.txt
    expect: |
      t
       SELECT id,
          note,
          amount
         FROM f1_t
        WHERE (amount > (0)::numeric)
        ORDER BY id;
       SELECT id,
          note,
          amount
         FROM f1_t
        WHERE amount > 0::numeric
        ORDER BY id;
       SELECT id, note, amount
         FROM f1_t
        WHERE amount > 0::numeric
        ORDER BY id;
      t
      CREATE RULE "_RETURN" AS
          ON SELECT TO f1_v DO INSTEAD  SELECT id,
          note,
          amount
         FROM f1_t
        WHERE amount > 0::numeric
        ORDER BY id;
  - name: "An index, whole and by column"
    run: cd /home/learner/lab/def1 && test -s indexes.txt && cat indexes.txt
    expect: |
      2
      f1_t_note|CREATE UNIQUE INDEX f1_t_note ON public.f1_t USING btree (lower(note)) WHERE (note IS NOT NULL)
      f1_t_pkey|CREATE UNIQUE INDEX f1_t_pkey ON public.f1_t USING btree (id)
       the_first_column | there_is_no_second 
      ------------------+--------------------
       lower(note)      | 
      (1 row)

         the_predicate    | the_expression 
      --------------------+----------------
       (note IS NOT NULL) | lower(note)
      (1 row)

      ERROR:  expression contains variables
  - name: "Constraints, defaults, partitions and statistics"
    run: cd /home/learner/lab/def1 && test -s pieces.txt && cat pieces.txt
    expect: |
      3
            conname      | contype |          the_definition          
      -------------------+---------+----------------------------------
       f1_t_amount_check | c       | CHECK ((amount >= (0)::numeric))
       f1_t_id_not_null  | n       | NOT NULL id
       f1_t_pkey         | p       | PRIMARY KEY (id)
      (3 rows)

            conname      |       the_pretty_form        
      -------------------+------------------------------
       f1_t_amount_check | CHECK (amount >= 0::numeric)
      (1 row)

       attname |           the_default            
      ---------+----------------------------------
       amount  | 0
       id      | nextval('f1_t_id_seq'::regclass)
       made_on | CURRENT_DATE
      (3 rows)

          the_key     |      the_bound_as_written      
      ----------------+--------------------------------
       RANGE (region) | FOR VALUES FROM ('a') TO ('n')
      (1 row)

      ((region IS NOT NULL) AND (region >= 'a'::text) AND (region < 'n'::text))
      CREATE STATISTICS public.f1_st ON id, note FROM f1_t
  - name: "Functions, a trigger and a rule"
    run: cd /home/learner/lab/def1 && test -s functions.txt && cat functions.txt
    expect: |
      4
      CREATE OR REPLACE FUNCTION public.f1_f(x integer)
       RETURNS integer
       LANGUAGE sql
       IMMUTABLE
      AS $function$select x * 2$function$

      CREATE OR REPLACE FUNCTION public.f1_pl(x integer)
       RETURNS integer
       LANGUAGE plpgsql
      AS $function$ begin return x; end $function$

                 arguments            |  identity_arguments  | the_result 
      --------------------------------+----------------------+------------
       a integer, b integer DEFAULT 7 | a integer, b integer | integer
      (1 row)

       the_second_default | the_first_has_none 
      --------------------+--------------------
       7                  | t
      (1 row)

      t
      CREATE TRIGGER f1_t_bi BEFORE INSERT ON f1_t FOR EACH ROW WHEN (new.amount > 0::numeric) EXECUTE FUNCTION f1_trg()
      CREATE RULE f1_no_delete AS
          ON DELETE TO public.f1_t DO INSTEAD NOTHING;
      0
```
```task
id: p-def-names
title: "Names, oids, addresses and quoting"
folder: /home/learner/lab/def2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/def2
  cd /home/learner/lab/def2
  rm -f casts.txt address.txt comments.txt quoting.txt
  psql -w -X -q -d learner -c "drop view if exists f2_v cascade" -c "drop table if exists f2_t cascade" -c "drop function if exists f2_f(int)" > /dev/null 2>&1
  psql -w -X -q -d learner -c "comment on database learner is NULL" > /dev/null 2>&1
goal: |
  1. Build a table, a view over it and a function. Show that casting the table name to regclass gives the same oid as a lookup on relname, then print a relation, a function, a type, a role and a schema through their reg casts, and an operator, a text search configuration and a collation through three more.
  2. Show what to_regclass gives for a name that exists and for one that does not, and what to_regproc and to_regrole give, then cast a name that does not exist and let it fail. Take a type with a modifier apart with to_regtype and to_regtypemod and put it back together with format_type, then do the same for a real column, and show that pg_get_userbyid and the regrole cast agree.
  3. Read three objects back as addresses with pg_identify_object_as_address, including column two of the table and the function with its argument types. Then go the other way with pg_get_object_address for the view, the column and the function, showing each time that the oid matches the cast, and let one call fail on a name that does not exist.
  4. Comment on the table, on a column and on the view. Count the rows in pg_description, read all three comments back with obj_description and col_description, print the rows themselves with their sub-ids, and show the function has none. Then show the database has no comment, add one with shobj_description reading it back, and take it off again.
  5. Quote a plain name, a name with a capital, a keyword and a name with a space. Quote a string with an apostrophe in it, a number and a null both ways. Build a statement with format using %I and %L, then build one with a table name that is really a statement, first with %I and then with %s to see what quoting saves you from. Finish by rebuilding a comment statement out of catalogue values, clear up and show nothing is left.
hints:
  - 'A reg cast resolves through the search path, so a bare name is enough in this database.'
  - 'pg_identify_object_as_address takes three arguments and pg_get_object_address takes a type and two arrays.'
  - 'A comment is taken off by setting it to NULL, not by a drop.'
  - 'The two format placeholders are %I for an identifier and %L for a literal, and %s is neither.'
solution: |
  cd /home/learner/lab/def2
  Q="psql -w -X -d learner"
  QQ="psql -w -X -q -d learner"
  $QQ -c "create table f2_t (id int primary key, note text, amount numeric(10,2) default 0)"
  $QQ -c "create view f2_v as select id, note from f2_t"
  $QQ -c "create function f2_f(x int) returns int language sql immutable as 'select x * 2'"
  $Q -tAc "select 'f2_t'::regclass::oid = (select oid from pg_class where relname = 'f2_t') as the_cast_is_the_lookup" > casts.txt
  $Q -c "select 'f2_t'::regclass as a_relation, 'f2_f(int)'::regprocedure as a_function, 'numeric'::regtype as a_type, 'learner'::regrole as a_role, 'public'::regnamespace as a_schema" >> casts.txt
  $Q -c "select '+(integer,integer)'::regoperator as an_operator, 'simple'::regconfig as a_configuration, '\"C\"'::regcollation as a_collation" >> casts.txt
  $Q -c "select to_regclass('f2_t') as it_exists, to_regclass('f2_nothing') is null as it_does_not, to_regproc('f2_f') as a_function, to_regrole('f2_nobody') is null as no_such_role" >> casts.txt
  $Q -c "select 'f2_nothing'::regclass" >> casts.txt 2>&1
  $Q -c "select to_regtype('numeric(10,2)') as the_type_only, to_regtypemod('numeric(10,2)') as the_modifier, format_type(to_regtype('numeric(10,2)'), to_regtypemod('numeric(10,2)')) as put_back_together" >> casts.txt
  $Q -c "select format_type(atttypid, atttypmod) as as_written, format_type(atttypid, null) as without_the_modifier from pg_attribute where attrelid = 'f2_t'::regclass and attname = 'amount'" >> casts.txt
  $Q -tAc "select pg_get_userbyid(relowner) as the_owner, relowner = 'learner'::regrole::oid as the_cast_agrees from pg_class where relname = 'f2_t'" >> casts.txt
  $Q -tAc "select type from pg_identify_object_as_address('pg_class'::regclass, 'f2_v'::regclass, 0)" > address.txt
  $Q -c "select * from pg_identify_object_as_address('pg_class'::regclass, 'f2_v'::regclass, 0)" >> address.txt
  $Q -c "select * from pg_identify_object_as_address('pg_class'::regclass, 'f2_t'::regclass, 2)" >> address.txt
  $Q -c "select * from pg_identify_object_as_address('pg_proc'::regclass, 'f2_f(int)'::regprocedure, 0)" >> address.txt
  $Q -c "select classid::regclass as the_catalogue, objid = 'f2_v'::regclass::oid as the_same_object, objsubid from pg_get_object_address('view', '{public,f2_v}', '{}')" >> address.txt
  $Q -c "select classid::regclass as the_catalogue, objid = 'f2_t'::regclass::oid as the_same_table, objsubid as the_column_number from pg_get_object_address('table column', '{public,f2_t,note}', '{}')" >> address.txt
  $Q -c "select classid::regclass as the_catalogue, objid = 'f2_f(int)'::regprocedure::oid as the_same_function from pg_get_object_address('function', '{public,f2_f}', '{integer}')" >> address.txt
  $Q -c "select pg_get_object_address('table', '{public,f2_nothing}', '{}')" >> address.txt 2>&1
  $QQ -c "comment on table f2_t is 'the table the task builds'"
  $QQ -c "comment on column f2_t.note is 'the text column'"
  $QQ -c "comment on view f2_v is 'the view over it'"
  $Q -tAc "select count(*) as comment_rows from pg_description where objoid in ('f2_t'::regclass, 'f2_v'::regclass)" > comments.txt
  $Q -c "select obj_description('f2_t'::regclass, 'pg_class') as on_the_table, col_description('f2_t'::regclass, 2) as on_the_column, obj_description('f2_v'::regclass, 'pg_class') as on_the_view" >> comments.txt
  $Q -c "select objoid::regclass::text as the_object, objsubid, description from pg_description where objoid in ('f2_t'::regclass, 'f2_v'::regclass) order by 1, 2" >> comments.txt
  $Q -tAc "select obj_description('f2_f(int)'::regprocedure, 'pg_proc') is null as the_function_has_none" >> comments.txt
  $Q -tAc "select shobj_description((select oid from pg_database where datname = 'learner'), 'pg_database') is null as the_database_has_none" >> comments.txt
  $QQ -c "comment on database learner is 'the course database'"
  $Q -tAc "select shobj_description((select oid from pg_database where datname = 'learner'), 'pg_database') as and_now" >> comments.txt
  $QQ -c "comment on database learner is NULL"
  $Q -tAc "select shobj_description((select oid from pg_database where datname = 'learner'), 'pg_database') is null as and_off_again" >> comments.txt
  $Q -tAc "select quote_ident('plain') as it_needs_nothing" > quoting.txt
  $Q -c "select quote_ident('Mixed Case') as a_capital, quote_ident('select') as a_keyword, quote_ident('two words') as a_space" >> quoting.txt
  $Q -c "select quote_literal('it''s') as a_literal, quote_literal(42) as a_number, quote_nullable(null) as a_null, quote_literal(null) is null as the_other_one_gives_null" >> quoting.txt
  $Q -tAc "select format('select %I from %I.%I where %I = %L', 'note', 'public', 'f2_t', 'id', 7) as the_statement" >> quoting.txt
  $Q -tAc "select format('select %I from %I', 'note', 'f2_t; drop table f2_t') as what_quoting_is_for" >> quoting.txt
  $Q -tAc "select format('select %s from %s', 'note', 'f2_t; drop table f2_t') as and_what_it_saves_you_from" >> quoting.txt
  $Q -tAc "select format('comment on table %I.%I is %L', n.nspname, c.relname, obj_description(c.oid, 'pg_class')) as rebuilt_from_the_catalogue from pg_class c join pg_namespace n on n.oid = c.relnamespace where c.relname = 'f2_t'" >> quoting.txt
  $QQ -c "drop view f2_v" -c "drop table f2_t cascade" -c "drop function f2_f(int)"
  $Q -tAc "select count(*) as relations_left from pg_class where relname like 'f2\_%'" >> quoting.txt
checks:
  - name: "The reg casts and the to_reg functions"
    run: cd /home/learner/lab/def2 && test -s casts.txt && cat casts.txt
    expect: |
      t
       a_relation |  a_function   | a_type  | a_role  | a_schema 
      ------------+---------------+---------+---------+----------
       f2_t       | f2_f(integer) | numeric | learner | public
      (1 row)

          an_operator     | a_configuration | a_collation 
      --------------------+-----------------+-------------
       +(integer,integer) | simple          | "C"
      (1 row)

       it_exists | it_does_not | a_function | no_such_role 
      -----------+-------------+------------+--------------
       f2_t      | t           | f2_f       | t
      (1 row)

      ERROR:  relation "f2_nothing" does not exist
      LINE 1: select 'f2_nothing'::regclass
                     ^
       the_type_only | the_modifier | put_back_together 
      ---------------+--------------+-------------------
       numeric       |       655366 | numeric(10,2)
      (1 row)

        as_written   | without_the_modifier 
      ---------------+----------------------
       numeric(10,2) | numeric
      (1 row)

      learner|t
  - name: "An address, both ways"
    run: cd /home/learner/lab/def2 && test -s address.txt && cat address.txt
    expect: |
      view
       type | object_names  | object_args 
      ------+---------------+-------------
       view | {public,f2_v} | {}
      (1 row)

           type     |    object_names    | object_args 
      --------------+--------------------+-------------
       table column | {public,f2_t,note} | {}
      (1 row)

         type   | object_names  | object_args 
      ----------+---------------+-------------
       function | {public,f2_f} | {integer}
      (1 row)

       the_catalogue | the_same_object | objsubid 
      ---------------+-----------------+----------
       pg_class      | t               |        0
      (1 row)

       the_catalogue | the_same_table | the_column_number 
      ---------------+----------------+-------------------
       pg_class      | t              |                 2
      (1 row)

       the_catalogue | the_same_function 
      ---------------+-------------------
       pg_proc       | t
      (1 row)

      ERROR:  relation "public.f2_nothing" does not exist
  - name: "Comments on four kinds of object"
    run: cd /home/learner/lab/def2 && test -s comments.txt && cat comments.txt
    expect: |
      3
             on_the_table        |  on_the_column  |   on_the_view    
      ---------------------------+-----------------+------------------
       the table the task builds | the text column | the view over it
      (1 row)

       the_object | objsubid |        description        
      ------------+----------+---------------------------
       f2_t       |        0 | the table the task builds
       f2_t       |        2 | the text column
       f2_v       |        0 | the view over it
      (3 rows)

      t
      t
      the course database
      t
  - name: "Building a statement safely"
    run: cd /home/learner/lab/def2 && test -s quoting.txt && cat quoting.txt
    expect: |
      plain
        a_capital   | a_keyword |   a_space   
      --------------+-----------+-------------
       "Mixed Case" | "select"  | "two words"
      (1 row)

       a_literal | a_number | a_null | the_other_one_gives_null 
      -----------+----------+--------+--------------------------
       'it''s'   | '42'     | NULL   | t
      (1 row)

      select note from public.f2_t where id = '7'
      select note from "f2_t; drop table f2_t"
      select note from f2_t; drop table f2_t
      comment on table public.f2_t is 'the table the task builds'
      0
```
```task
id: p-def-engines
title: "What the server will say about itself, and the other engines"
folder: /home/learner/lab/def3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/def3
  cd /home/learner/lab/def3
  rm -f family.txt psql.txt mysql.txt sqlite.txt defs.db
  psql -w -X -q -d learner -c "drop view if exists f3_v cascade" -c "drop table if exists f3_t cascade" -c "drop sequence if exists f3_s cascade" > /dev/null 2>&1
  psql -w -X -q -d learner -c "drop owned by f3_r cascade" > /dev/null 2>&1
  psql -w -X -q -d learner -c "drop role if exists f3_r" > /dev/null 2>&1
  mysql learner -e "drop trigger if exists f3_t_bi" > /dev/null 2>&1
  mysql learner -e "drop view if exists f3_v" > /dev/null 2>&1
  mysql learner -e "drop function if exists f3_f" > /dev/null 2>&1
  mysql learner -e "drop table if exists f3_t" > /dev/null 2>&1
goal: |
  1. Count the functions in pg_catalog whose name begins with pg_get, print the nine one-argument ones that return text with what they return, and show there is no pg_get_tabledef. Then count the catalogue's own foreign keys, read the two that belong to pg_depend, and count the ones that describe an array column and how many of those may be zero.
  2. Count the server's keywords, group them by category, and read four words with their category and whether each can be a bare column label.
  3. Build a table, a view, a sequence, a role and a grant. Count the queries psql sends for one backslash-d-plus of the view, print the line that fetches the definition with the oid masked, and list the pg_get functions that appear in the queries behind a backslash-d of the table.
  4. Read the sequence behind the serial column and show a plain column has none, print the owner and what identifies a row, read the sequence's data before and after one nextval, print the privilege array and show the grant is in it. Clear up and show nothing is left.
  5. In MySQL, build a table with an auto-increment key and a check, a view, a function and a trigger, then print a complete definition for each with SHOW CREATE, and the view and function bodies again out of information_schema. Print the database's own definition, ask for a table that does not exist, and clear up. Then in SQLite, build a table, an index, a view and a trigger, count the catalogue rows and read them, print the schema and the dump for one object, list the only two functions whose names mention a schema, count the catalogue's columns, run an integrity check and clear up.
hints:
  - 'The psql flag that echoes its hidden queries is -E, and the oid in the viewdef line changes every run so mask it.'
  - 'MySQL prints a long definition more readably with a backslash-G at the end instead of a semicolon.'
  - 'The creation time in SHOW CREATE TRIGGER differs every run, so filter that line out.'
  - 'In SQLite the sql column of sqlite_schema is the whole answer, and the dot commands read the same column.'
solution: |
  cd /home/learner/lab/def3
  Q="psql -w -X -d learner"
  QQ="psql -w -X -q -d learner"
  $Q -tAc "select count(*) as functions_named_pg_get from pg_proc where proname like 'pg\_get%' and pronamespace = 'pg_catalog'::regnamespace" > family.txt
  $Q -c "select proname, pg_get_function_result(oid) as it_returns from pg_proc where proname in ('pg_get_viewdef', 'pg_get_indexdef', 'pg_get_constraintdef', 'pg_get_functiondef', 'pg_get_triggerdef', 'pg_get_ruledef', 'pg_get_expr', 'pg_get_partkeydef', 'pg_get_statisticsobjdef') and pronargs = 1 order by 1" >> family.txt
  $Q -tAc "select count(*) as functions_named_pg_get_tabledef from pg_proc where proname = 'pg_get_tabledef'" >> family.txt
  $Q -c "select count(*) as catalogue_foreign_keys from pg_get_catalog_foreign_keys()" >> family.txt
  $Q -c "select fktable, fkcols, pktable, pkcols, is_array, is_opt from pg_get_catalog_foreign_keys() where fktable = 'pg_depend'::regclass order by fkcols" >> family.txt
  $Q -c "select count(*) as rows_with_an_array_column, count(*) filter (where is_opt) as rows_that_may_be_zero from pg_get_catalog_foreign_keys() where is_array" >> family.txt
  $Q -c "select count(*) as keywords from pg_get_keywords()" >> family.txt
  $Q -c "select catcode, count(*) from pg_get_keywords() group by catcode order by catcode" >> family.txt
  $Q -c "select word, catcode, barelabel from pg_get_keywords() where word in ('select', 'between', 'name', 'value') order by word" >> family.txt
  $QQ -c "create table f3_t (id serial primary key, note text, amount numeric(10,2) default 0)"
  $QQ -c "create view f3_v as select id, note from f3_t where note is not null"
  $QQ -c "create sequence f3_s start 5 increment 3"
  $QQ -c "create role f3_r"
  $QQ -c "grant select, insert on f3_t to f3_r"
  psql -w -X -E -d learner -c "\d+ f3_v" 2>&1 | grep -c "QUERY" > psql.txt
  psql -w -X -E -d learner -c "\d+ f3_v" 2>&1 | grep "pg_get_viewdef" | sed "s/'[0-9]*'/'NNNNN'/" >> psql.txt
  psql -w -X -E -d learner -c "\d f3_t" 2>&1 | grep -o 'pg_catalog\.pg_get[a-z_]*' | sort -u >> psql.txt
  $Q -c "select pg_get_serial_sequence('f3_t', 'id') as the_sequence, pg_get_serial_sequence('f3_t', 'note') is null as a_plain_column_has_none" >> psql.txt
  $Q -c "select pg_get_userbyid(relowner) as the_owner, pg_get_replica_identity_index('f3_t')::text as what_identifies_a_row from pg_class where relname = 'f3_t'" >> psql.txt
  $Q -c "select * from pg_get_sequence_data('f3_s')" >> psql.txt
  $Q -tAc "select nextval('f3_s') as the_first_value" >> psql.txt
  $Q -c "select * from pg_get_sequence_data('f3_s')" >> psql.txt
  $Q -c "select pg_get_acl('pg_class'::regclass, 'f3_t'::regclass, 0) as the_whole_list" >> psql.txt
  $Q -tAc "select array_to_string(pg_get_acl('pg_class'::regclass, 'f3_t'::regclass, 0), ' and ') like '%f3_r=ar/learner%' as the_grant_is_in_there" >> psql.txt
  $QQ -c "drop view f3_v" -c "drop sequence f3_s" -c "drop owned by f3_r" -c "drop role f3_r" -c "drop table f3_t cascade"
  $Q -tAc "select count(*) as relations_left from pg_class where relname like 'f3\_%'" >> psql.txt
  mysql learner -e "create table f3_t (id int primary key auto_increment, note text, amount decimal(10,2) default 0, check (amount >= 0))"
  mysql learner --default-character-set=utf8mb4 -e "create view f3_v as select id, note from f3_t where amount > 0 order by id"
  mysql learner --default-character-set=utf8mb4 -e "create function f3_f(x int) returns int deterministic return x * 2"
  printf 'create trigger f3_t_bi before insert on f3_t for each row set new.amount = abs(new.amount);\n' | mysql learner --default-character-set=utf8mb4
  mysql learner -e "select count(*) as objects_of_ours from information_schema.tables where table_schema = 'learner' and table_name like 'f3%'" > mysql.txt
  mysql learner --raw -e "show create table f3_t\G" >> mysql.txt
  mysql learner --raw -e "show create view f3_v\G" >> mysql.txt
  mysql learner --raw -e "select view_definition from information_schema.views where table_schema = 'learner' and table_name = 'f3_v'\G" >> mysql.txt
  mysql learner --raw -e "show create function f3_f\G" >> mysql.txt
  mysql learner --raw -e "select routine_definition from information_schema.routines where routine_schema = 'learner' and routine_name = 'f3_f'\G" >> mysql.txt
  mysql learner --raw -e "show create trigger f3_t_bi\G" 2>&1 | grep -v Created >> mysql.txt
  mysql learner -e "show create database learner\G" >> mysql.txt
  mysql learner -e "show create table f3_nothing" >> mysql.txt 2>&1
  mysql learner -e "drop trigger f3_t_bi"
  mysql learner -e "drop view f3_v"
  mysql learner -e "drop function f3_f"
  mysql learner -e "drop table f3_t"
  mysql learner -e "select count(*) as objects_left from information_schema.tables where table_schema = 'learner' and table_name like 'f3%'" >> mysql.txt
  sqlite3 defs.db "create table f3_t (  id integer primary key,   note text, amount real default 0 check (amount >= 0))"
  sqlite3 defs.db "create unique index f3_t_note on f3_t (lower(note)) where note is not null"
  sqlite3 defs.db "create view f3_v as select id, note from f3_t where amount > 0"
  sqlite3 defs.db "create trigger f3_t_bi after insert on f3_t begin update f3_t set amount = abs(amount) where id = new.id; end"
  sqlite3 defs.db "select count(*) as rows_in_the_catalogue from sqlite_schema" > sqlite.txt
  sqlite3 defs.db "select type, name, sql from sqlite_schema order by type, name" >> sqlite.txt
  sqlite3 defs.db ".schema f3_t" >> sqlite.txt
  sqlite3 defs.db ".dump f3_v" >> sqlite.txt
  sqlite3 defs.db "select name from pragma_function_list where name like '%def%' or name like '%schema%' order by name" >> sqlite.txt
  sqlite3 defs.db "select count(*) as columns_in_the_catalogue from pragma_table_info('sqlite_schema')" >> sqlite.txt
  sqlite3 defs.db "pragma integrity_check" >> sqlite.txt
  rm -f defs.db
  ls -1 | wc -l >> sqlite.txt
checks:
  - name: "The family and the catalogue it describes"
    run: cd /home/learner/lab/def3 && test -s family.txt && cat family.txt
    expect: |
      46
               proname         | it_returns 
      -------------------------+------------
       pg_get_constraintdef    | text
       pg_get_functiondef      | text
       pg_get_indexdef         | text
       pg_get_partkeydef       | text
       pg_get_ruledef          | text
       pg_get_statisticsobjdef | text
       pg_get_triggerdef       | text
       pg_get_viewdef          | text
       pg_get_viewdef          | text
      (9 rows)

      0
       catalogue_foreign_keys 
      ------------------------
                          219
      (1 row)

        fktable  |    fkcols    | pktable  | pkcols | is_array | is_opt 
      -----------+--------------+----------+--------+----------+--------
       pg_depend | {classid}    | pg_class | {oid}  | f        | f
       pg_depend | {refclassid} | pg_class | {oid}  | f        | f
      (2 rows)

       rows_with_an_array_column | rows_that_may_be_zero 
      ---------------------------+-----------------------
                              19 |                     6
      (1 row)

       keywords 
      ----------
            494
      (1 row)

       catcode | count 
      ---------+-------
       C       |    63
       R       |    78
       T       |    23
       U       |   330
      (4 rows)

        word   | catcode | barelabel 
      ---------+---------+-----------
       between | C       | t
       name    | U       | t
       select  | R       | t
       value   | U       | t
      (4 rows)
  - name: "What psql is doing"
    run: cd /home/learner/lab/def3 && test -s psql.txt && cat psql.txt
    expect: |
      5
      SELECT pg_catalog.pg_get_viewdef('NNNNN'::pg_catalog.oid, true);
      pg_catalog.pg_get_constraintdef
      pg_catalog.pg_get_expr
      pg_catalog.pg_get_indexdef
      pg_catalog.pg_get_statisticsobjdef_columns
          the_sequence    | a_plain_column_has_none 
      --------------------+-------------------------
       public.f3_t_id_seq | t
      (1 row)

       the_owner | what_identifies_a_row 
      -----------+-----------------------
       learner   | f3_t_pkey
      (1 row)

       last_value | is_called 
      ------------+-----------
                5 | f
      (1 row)

      5
       last_value | is_called 
      ------------+-----------
                5 | t
      (1 row)

                     the_whole_list               
      --------------------------------------------
       {learner=arwdDxtm/learner,f3_r=ar/learner}
      (1 row)

      t
      0
  - name: "MySQL keeps the statement"
    run: cd /home/learner/lab/def3 && test -s mysql.txt && cat mysql.txt
    expect: |
      objects_of_ours
      2
      *************************** 1. row ***************************
             Table: f3_t
      Create Table: CREATE TABLE `f3_t` (
        `id` int NOT NULL AUTO_INCREMENT,
        `note` text,
        `amount` decimal(10,2) DEFAULT '0.00',
        PRIMARY KEY (`id`),
        CONSTRAINT `f3_t_chk_1` CHECK ((`amount` >= 0))
      ) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci
      *************************** 1. row ***************************
                      View: f3_v
               Create View: CREATE ALGORITHM=UNDEFINED DEFINER=`learner`@`localhost` SQL SECURITY DEFINER VIEW `f3_v` AS select `f3_t`.`id` AS `id`,`f3_t`.`note` AS `note` from `f3_t` where (`f3_t`.`amount` > 0) order by `f3_t`.`id`
      character_set_client: utf8mb4
      collation_connection: utf8mb4_0900_ai_ci
      *************************** 1. row ***************************
      VIEW_DEFINITION: select `learner`.`f3_t`.`id` AS `id`,`learner`.`f3_t`.`note` AS `note` from `learner`.`f3_t` where (`learner`.`f3_t`.`amount` > 0) order by `learner`.`f3_t`.`id`
      *************************** 1. row ***************************
                  Function: f3_f
                  sql_mode: ONLY_FULL_GROUP_BY,STRICT_TRANS_TABLES,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION
           Create Function: CREATE DEFINER=`learner`@`localhost` FUNCTION `f3_f`(x int) RETURNS int
          DETERMINISTIC
      return x * 2
      character_set_client: utf8mb4
      collation_connection: utf8mb4_0900_ai_ci
        Database Collation: utf8mb4_0900_ai_ci
      *************************** 1. row ***************************
      ROUTINE_DEFINITION: return x * 2
      *************************** 1. row ***************************
                     Trigger: f3_t_bi
                    sql_mode: ONLY_FULL_GROUP_BY,STRICT_TRANS_TABLES,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION
      SQL Original Statement: CREATE DEFINER=`learner`@`localhost` TRIGGER `f3_t_bi` BEFORE INSERT ON `f3_t` FOR EACH ROW set new.amount = abs(new.amount)
        character_set_client: utf8mb4
        collation_connection: utf8mb4_0900_ai_ci
          Database Collation: utf8mb4_0900_ai_ci
      *************************** 1. row ***************************
             Database: learner
      Create Database: CREATE DATABASE `learner` /*!40100 DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci */ /*!80016 DEFAULT ENCRYPTION='N' */
      ERROR 1146 (42S02) at line 1: Table 'learner.f3_nothing' doesn't exist
      objects_left
      0
  - name: "SQLite keeps the text"
    run: cd /home/learner/lab/def3 && test -s sqlite.txt && cat sqlite.txt
    expect: |
      4
      index|f3_t_note|CREATE UNIQUE INDEX f3_t_note on f3_t (lower(note)) where note is not null
      table|f3_t|CREATE TABLE f3_t (  id integer primary key,   note text, amount real default 0 check (amount >= 0))
      trigger|f3_t_bi|CREATE TRIGGER f3_t_bi after insert on f3_t begin update f3_t set amount = abs(amount) where id = new.id; end
      view|f3_v|CREATE VIEW f3_v as select id, note from f3_t where amount > 0
      CREATE TABLE f3_t (  id integer primary key,   note text, amount real default 0 check (amount >= 0));
      CREATE UNIQUE INDEX f3_t_note on f3_t (lower(note)) where note is not null;
      CREATE TRIGGER f3_t_bi after insert on f3_t begin update f3_t set amount = abs(amount) where id = new.id; end;
      PRAGMA foreign_keys=OFF;
      BEGIN TRANSACTION;
      CREATE VIEW f3_v as select id, note from f3_t where amount > 0;
      COMMIT;
      shell_add_schema
      shell_module_schema
      5
      ok
      4
```
