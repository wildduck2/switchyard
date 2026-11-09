---
id: the-stages-of-a-query
title: "The stages of a query"
objective: "Name the parse, rewrite, plan and execute stages, and say what each one receives and produces."
objectives:
  - "Name the four stages a statement goes through and what each one hands to the next."
  - "Read a parse tree, a rewritten tree and a plan tree out of the server's own debug output."
  - "Say which stage refused a statement from the error it printed."
  - "Explain what the server caches between the stages, and what makes it throw a cached plan away."
---

A statement arrives at this server as a string of bytes and leaves as rows. Between those two things are four stages, and every one of them is a tree in, a tree out.

The parser takes the text and produces a raw parse tree: a structure that says this is a `SELECT`, its target list has one entry, its `FROM` clause names one thing. The parser knows the grammar and nothing else. It has never heard of your tables. Then parse analysis takes that raw tree and resolves it against the catalogs: the name `t` becomes an oid, the name `id` becomes an attribute number of a type, the operator `=` becomes a particular function, and anything that cannot be resolved is an error. What comes out is a `Query` node, which is the server's internal form of your statement.

The rewriter takes the `Query` and applies rules. You probably think of rules as an exotic feature, and the explicit `CREATE RULE` form is, but the rewriter runs for every statement because a view is a rule, and expanding a view is the rewriter's main job: everything the [[views]] module did rests on this stage. What comes out is zero or more `Query` nodes.

The planner takes each `Query` and produces a `PlannedStmt`: a tree of plan nodes with costs attached, which is the thing `EXPLAIN` prints and the thing the [[explain-and-the-planner]] module read from the outside. Then the executor walks that tree and produces rows.

Those four stages are not a teaching abstraction. Each one has a setting that dumps its output into the log, the errors they raise are distinguishable, and the stage boundaries are where the server caches things. This lesson reads all of that.

The lab is a cluster of our own, with a table of five rows and a view on it.

```console runnable
$ cd /home/learner/lab && rm -rf sq && mkdir -p sq && cd /home/learner/lab/sq && W=/home/learner/lab/sq && initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1 && printf '%s\n' "port = 5571" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" "compute_query_id = on" "shared_preload_libraries = 'pg_stat_statements'" >> pgd/postgresql.conf && pg_ctl -D pgd -l lab.log start > /dev/null 2>&1 && for I in 1 2 3 4 5 6 7 8; do pg_isready -h $W -p 5571 -q && break; sleep 1; done; Q="psql -w -X -h $W -p 5571 -d postgres"; $Q -tAc "select current_setting('port') as the_port, current_setting('compute_query_id') as compute_query_id"
5571|on
```

```console runnable
$ $Q -q -c "create extension pg_stat_statements" -c "create table t (id int primary key, note text) with (autovacuum_enabled = false)" -c "insert into t select i, 'row ' || i from generate_series(1, 5) as i" -c "create view v as select id, note from t where id > 2" -c "analyze t" && $Q -tAc "select (select count(*) from t) as the_rows, (select count(*) from pg_views where viewname = 'v') as views_of_mine, extversion as the_extension_version from pg_extension where extname = 'pg_stat_statements'"
5|1|1.12
```

The extension and the view are for later sections. For now, the four settings that print the trees.

```console runnable
$ $Q -tAc "select name, setting from pg_settings where name like 'debug_print%' or name like 'debug_pretty%' order by name"
debug_pretty_print|on
debug_print_parse|off
debug_print_plan|off
debug_print_rewritten|off
```

Each one dumps the output of one stage into the server log at `LOG` level. `debug_print_parse` prints the `Query` after parse analysis, `debug_print_rewritten` prints it after the rewriter, and `debug_print_plan` prints the `PlannedStmt`. The fourth one, `debug_pretty_print`, is on by default and only controls whether the dump is indented. There is no setting that prints the raw parse tree before analysis: that tree is internal to one function and never leaves it.

Four more settings time the stages rather than printing them.

```console runnable
$ $Q -tAc "select name, setting from pg_settings where name like 'log_%_stats' order by name"
log_executor_stats|off
log_parser_stats|off
log_planner_stats|off
log_statement_stats|off
```

Those are for later in the lesson. They are off, as everything in this family is off, because each of them writes several lines to the log for every statement the server runs.

## Which stage refused

You do not need the debug settings to tell the stages apart, because they fail differently. A statement the grammar cannot read fails in the parser.

```console runnable
$ $Q -c "selct 1" 2>&1 | head -3
ERROR:  syntax error at or near "selct"
LINE 1: selct 1
        ^
```

The parser got as far as the first word, could not match it against any production in the grammar, and said so. Notice what it did not say: it did not say there is no such table, because it never got as far as looking. Now a statement the grammar accepts and the catalogs do not.

```console runnable
$ $Q -c "select * from nosuchtable" 2>&1 | head -3
ERROR:  relation "nosuchtable" does not exist
LINE 1: select * from nosuchtable
                      ^
```

The grammar is happy with `select * from nosuchtable`: that is a perfectly well formed statement about a table. Parse analysis is where the name is looked up, and this is what it says when the lookup fails. The same stage resolves column names.

```console runnable
$ $Q -c "select nosuchcol from t" 2>&1 | head -3
ERROR:  column "nosuchcol" does not exist
LINE 1: select nosuchcol from t
               ^
```

And the same stage enforces the rules that are about meaning rather than shape.

```console runnable
$ $Q -c "select id from t group by note" 2>&1 | head -4
ERROR:  column "t.id" must appear in the GROUP BY clause or be used in an aggregate function
LINE 1: select id from t group by note
               ^
```

That one is worth reading twice. The grammar has no objection to `select id from t group by note`, and the catalogs resolve both names without trouble. What fails is a semantic rule: a column in the target list of a grouped query has to be grouped or aggregated. That rule lives in parse analysis, which is why the error points at the column rather than at a syntax position.

The planner refuses things too, and the planner is also where constant expressions get folded.

```console runnable
$ $Q -c "explain (costs off) select 1/0" 2>&1 | head -2
ERROR:  division by zero
```

There was no table in that statement and no rows to divide, and the server still raised the error, because `1/0` is an expression of two constants and the planner evaluates those while it is building the plan. Constant folding is one of the planner's jobs and this is what it looks like when folding fails. Put a column in the expression and the planner has nothing to fold.

```console runnable
$ $Q -c "explain (costs off) select id / 0 from t" 2>&1 | head -4
  QUERY PLAN   
---------------
 Seq Scan on t
(1 row)
```

That plans perfectly well: a sequential scan whose target list contains a division. The error arrives when a row goes through it.

```console runnable
$ $Q -tAc "select id / 0 from t" 2>&1 | head -2
ERROR:  division by zero
```

Same error, different stage. The first one came from the planner before any row existed; this one came from the executor on the first row it tried to produce. If you ever wondered why a statement can fail with a division by zero that `EXPLAIN` was happy to plan, that is the reason.

## The parse tree

The dumps are the stage output written out as text, and they are large. Here are the first fourteen lines of one, for the simplest statement there is.

```console runnable
$ PGOPTIONS="-c debug_print_parse=on -c debug_pretty_print=on -c client_min_messages=log" $Q -c "select 1" 2>&1 | head -14
LOG:  parse tree:
DETAIL:     {QUERY 
   :commandType 1 
   :querySource 0 
   :canSetTag true 
   :utilityStmt <> 
   :resultRelation 0 
   :hasAggs false 
   :hasWindowFuncs false 
   :hasTargetSRFs false 
   :hasSubLinks false 
   :hasDistinctOn false 
   :hasRecursive false 
   :hasModifyingCTE false 
```

`LOG:  parse tree:` is the label the server prints before a parse-analysis dump, and the `DETAIL` is the tree itself. The format is Lisp-like: a node is a brace and a type name, and then a `:field value` for every field of that structure, including every field that is empty, which is why the whole thing is so long. `:commandType 1` is the enum value for `CMD_SELECT`, which is how the server records what kind of statement this is; an `INSERT` would be 3. `:querySource 0` says the query came from a client rather than from a rule. `:canSetTag true` says this is the query whose row count the client is told about, which matters when a rule has turned one statement into several. `:utilityStmt` is empty because this is not a utility statement, and the booleans after it are the flags the later stages test: whether the query has aggregates, window functions, set returning functions, sublinks, `DISTINCT ON`, a recursive CTE, a data modifying CTE. All false, for `select 1`.

```console runnable
$ PGOPTIONS="-c debug_print_parse=on -c debug_pretty_print=on -c client_min_messages=log" $Q -c "select 1" 2>&1 | grep -c .
76
```

Seventy six lines of log output for `select 1`, which is the thing to know about these dumps before you turn one on in anger. You are not meant to read one top to bottom. You are meant to grep it.

```console runnable
$ PGOPTIONS="-c debug_print_parse=on -c debug_pretty_print=on -c client_min_messages=log" $Q -c "select id from t where id = 3" 2>&1 | grep -E "commandType|rtekind|relid|resname|opno" | sed -E "s/[0-9]{4,}/<oid>/g" | head -12
   :commandType 1 
      :rtekind 0 
      :relid <oid> 
      :relid <oid> 
         :opno 96 
      :resname id 
```

Six lines out of the dump for `select id from t where id = 3`, and between them they are the whole statement. `:commandType 1` is the `SELECT` again. `:rtekind 0` is the range table entry kind, and zero is `RTE_RELATION`: a plain table. The two `:relid` values are the oid of that table, masked here because a fresh cluster hands out its own, and there are two of them because the range table entry names the relation and the permission info list names it again. `:opno 96` is the oid of the operator the comparison resolved to, and 96 is `int4eq`, the `=` for two four byte integers: by this stage the symbol in your text is one particular function. `:resname id` is the name of the one output column.

The range table is the part of a `Query` worth understanding, because the stages after parse analysis work on it rather than on names. Every table, view, subquery, join and function in the statement becomes one entry in a list, and the rest of the tree refers to them by position: a `Var` node is a range table index and an attribute number, not a name. `t.id` in your text became entry 1, attribute 1, with an oid for the type. That is why renaming a column in the middle of a transaction cannot confuse a plan: there are no names left in the tree by then.

## The rewriter

A view is a rule. That is not an analogy, it is how views are implemented, and the catalog the [[the-catalogs]] module walked shows it.

```console runnable
$ $Q -tAc "select c.relname as on_what, r.rulename, r.ev_type, r.is_instead from pg_rewrite as r join pg_class as c on c.oid = r.ev_class where c.relname = 'v'"
v|_RETURN|1|t
```

One row in `pg_rewrite` for our view. The name `_RETURN` is what the server calls the rule it creates when you say `CREATE VIEW`, `ev_type` 1 is `SELECT`, and `is_instead` is true: a `SELECT` on this relation is replaced by the rule's action rather than running against the view's own storage, of which there is none. Now watch the rewriter use it.

```console runnable
$ PGOPTIONS="-c debug_print_rewritten=on -c debug_pretty_print=on -c client_min_messages=log" $Q -c "select * from v" 2>&1 | grep -E "relid|inFromCl|rtekind|resname" | sed -E "s/[0-9]{4,}/<oid>/g" | head -12
      :rtekind 1 
            :rtekind 0 
            :relid <oid> 
            :inFromCl true 
            :relid <oid> 
            :resname id 
            :resname note 
      :relid <oid> 
      :inFromCl true 
      :relid <oid> 
      :resname id 
      :resname note 
```

Those are the range table entries of the rewritten tree, and there are two shapes in it. `:rtekind 1` is `RTE_SUBQUERY`: the view reference became a subquery entry whose own range table holds the table. Below it, `:rtekind 0` is the table itself, with the relid the catalog gave it and `:inFromCl true` saying it was named in a `FROM` clause.

```console runnable
$ PGOPTIONS="-c debug_print_rewritten=on -c debug_pretty_print=on -c client_min_messages=log" $Q -c "select * from v" 2>&1 | grep -c "rtekind"
2
```

Two range table entry kinds in the whole dump, which is the shape of a view expansion: one subquery standing where the view was, one relation inside it. The planner then flattens that subquery into the outer query if it can, which for a simple view it can, and that is why the plan has no trace of the view in it.

```console runnable
$ $Q -c "explain (verbose, costs off) select * from v"
              QUERY PLAN               
---------------------------------------
 Seq Scan on public.t
   Output: t.id, t.note
   Filter: (t.id > 2)
 Query Identifier: 1059543297626971791
(4 rows)
```

The plan names `public.t`, not `v`. The filter `t.id > 2` is the view's own `WHERE` clause, pulled up into the scan. Nothing in the plan remembers that you asked about a view, which is also why you cannot see view names in `pg_stat_statements` entries or in the activity view: by the time anything records the query, the view is gone.

## Rules that add, and rules that cancel

The explicit rule system, which the [[event-triggers-and-rules]] module wrote by hand, is the same machinery with the training wheels off. A rule can add a query to the list the rewriter produces.

```console runnable
$ $Q -q -c "create table parent (id int primary key, note text)" -c "create table audit (id int, what text)" -c "create rule logins as on insert to parent do also insert into audit values (new.id, 'inserted')" && $Q -tAc "select r.rulename, r.ev_type, r.is_instead from pg_rewrite as r join pg_class as c on c.oid = r.ev_class where c.relname = 'parent'"
logins|3|f
```

`ev_type` 3 is `INSERT`, and `is_instead` false means the original query stays and the rule's action is added to it. The plan for one insert says the rest.

```console runnable
$ $Q -c "explain (costs off) insert into parent values (1, 'one')"
    QUERY PLAN    
------------------
 Insert on parent
   ->  Result
 
 Insert on audit
   ->  Result
(5 rows)
```

Two `Insert` nodes for one statement, because the rewriter produced two queries and both of them were planned. This is the part people find surprising: a rule is not a trigger, and nothing here runs per row. The rewriter rewrote one statement into two statements before the planner ever saw them.

```console runnable
$ $Q -q -c "insert into parent values (1, 'one')" && $Q -tAc "select (select count(*) from parent) as rows_in_parent, (select count(*) from audit) as rows_in_audit"
1|1
```

One row in each table, from one `INSERT`. A rule can also go the other way and produce nothing at all.

```console runnable
$ $Q -q -c "create rule nothing as on delete to parent do instead nothing" && $Q -c "explain (costs off) delete from parent where id = 1" 2>&1 | head -3
        QUERY PLAN         
---------------------------
 Query rewrites to nothing
```

`DO INSTEAD NOTHING` on `DELETE` means the rewriter replaces the query with an empty list, and the planner, handed nothing to plan, says so in the one line `EXPLAIN` has for that case. The statement is not an error and it affects no rows.

```console runnable
$ $Q -tAc "select count(*) as rows_still_there from parent"
1
```

The row is still there, because the delete never reached a plan, let alone the executor. That is a rule, and it is also exactly what the row level security of the [[roles-and-security]] module does under the covers: a policy is a qualification the rewriter adds to your query, which is why `EXPLAIN` on a table with policies shows filters you did not write.

## The plan tree

The third dump is the plan, and it has a different shape from the first two.

```console runnable
$ PGOPTIONS="-c debug_print_plan=on -c debug_pretty_print=on -c client_min_messages=log" $Q -c "select id from t where id = 3" 2>&1 | grep -E "commandType|planTree|targetlist" | sed -E "s/[0-9]{4,}/<oid>/g" | head -6
   :commandType 1 
   :planTree 
      :scan.plan.targetlist (
```

`:planTree` is the field that holds the tree of plan nodes, and the fields inside it are prefixed with the structure they inherit from, which is why the target list of a sequential scan is called `:scan.plan.targetlist`. A census of the node types is a better reading than the dump itself.

```console runnable
$ PGOPTIONS="-c debug_print_plan=on -c debug_pretty_print=on -c client_min_messages=log" $Q -c "select id from t where id = 3" 2>&1 | grep -oE "\{[A-Z]+" | sort | uniq -c | sort -rn | head -8
      2 {VAR
      1 {TARGETENTRY
      1 {SEQSCAN
      1 {RTEPERMISSIONINFO
      1 {RANGETBLENTRY
      1 {PLANNEDSTMT
      1 {OPEXPR
      1 {CONST
```

Eleven nodes for `select id from t where id = 3`, and every one of them is something the stages put there. `PLANNEDSTMT` is the top of the plan. `SEQSCAN` is the one real plan node. `RANGETBLENTRY` and `ALIAS` are the range table the planner carried over from the `Query`. `RTEPERMISSIONINFO` is the list of privilege checks the executor has to make before it reads anything. `TARGETENTRY` is the one column you asked for, `OPEXPR` is the `=`, and the two `VAR` nodes and one `CONST` are its arguments: the column reference in the target list, the column reference in the qualification, and the number 3.

That is the whole chain for one statement: text, a raw tree nobody can see, a `Query` with a range table, a rewritten `Query` with the same shape, a `PlannedStmt` with eleven nodes, and then rows.

## The plans the server keeps

Doing all four stages for every statement would be wasteful for a statement the application sends a thousand times a second, so the server can keep the result. `PREPARE` is the explicit form of that, and every client library that uses the extended protocol of the [[the-wire-protocol]] module does the same thing without telling you.

```console runnable
$ $Q -tA -c "prepare p1 as select id, note from t where id = \$1" -c "select name, parameter_types::text as parameter_types, generic_plans, custom_plans from pg_prepared_statements" | grep -v "^PREPARE$"
p1|{integer}|0|0
```

The statement was parsed, analysed, rewritten and then stopped. `parameter_types` is `{integer}` because parse analysis worked out that `$1` is compared with an `int` column and therefore is an `int`. The last two columns are zero and zero: nothing has been planned yet, because a prepared statement holds the rewritten `Query`, not a plan.

That `Query` lives in the session and nowhere else.

```console runnable
$ $Q -tAc "select count(*) as prepared_statements_a_new_session_sees from pg_prepared_statements"
0
```

A second connection sees none of your prepared statements. There is no shared cache of them, no catalog table listing them, and nothing in the data directory: `pg_prepared_statements` is a view over your own backend's memory.

Parse analysis has already happened by the time `PREPARE` returns, which you can prove by preparing something that cannot be analysed.

```console runnable
$ $Q -tA -c "prepare bad as select nosuchcol from t" 2>&1 | head -1
ERROR:  column "nosuchcol" does not exist
```

The error arrived at `PREPARE` time rather than at `EXECUTE` time, which is the difference between this and a string your application concatenates. A prepared statement that mentions a column that does not exist cannot be created at all.

## Generic plans and custom plans

Now the interesting part. The server has a choice for every `EXECUTE`: plan the statement again with this execution's parameter values substituted as constants, which is a custom plan, or plan it once with the parameters left as parameters and reuse that, which is a generic plan.

```console runnable
$ $Q -tA -c "prepare p1 as select id, note from t where id = \$1" -c "explain (costs off) execute p1(3)" -c "explain (costs off) execute p1(3)" -c "explain (costs off) execute p1(3)" -c "explain (costs off) execute p1(3)" -c "explain (costs off) execute p1(3)" -c "select generic_plans, custom_plans from pg_prepared_statements" | grep -vE "^PREPARE$|^$"
Seq Scan on t
  Filter: (id = 3)
Seq Scan on t
  Filter: (id = 3)
Seq Scan on t
  Filter: (id = 3)
Seq Scan on t
  Filter: (id = 3)
Seq Scan on t
  Filter: (id = 3)
0|5
```

Five executions, and the filter says `id = 3` every time: these are custom plans, planned afresh with the constant in them, and the counter agrees at five custom plans and no generic ones. The server does that deliberately for the first five executions, to find out what a custom plan costs.

```console runnable
$ $Q -tA -c "prepare p1 as select id, note from t where id = \$1" -c "execute p1(3)" -c "execute p1(3)" -c "execute p1(3)" -c "execute p1(3)" -c "execute p1(3)" -c "explain (costs off) execute p1(3)" -c "select generic_plans, custom_plans from pg_prepared_statements" | tail -5
3|row 3
3|row 3
Seq Scan on t
  Filter: (id = $1)
1|5
```

The sixth time, the plan says `id = $1`. The server built a generic plan, compared its cost with the average of the five custom plans, found it no worse, and from now on it will reuse it. The rule is exactly that: five custom plans first, then a generic plan if its estimated cost is not worse than the average custom cost. A statement whose best plan depends on the value, such as one with a very selective parameter on a skewed column, keeps failing that comparison and keeps getting custom plans forever.

You can force either side of it.

```console runnable
$ $Q -tA -c "set plan_cache_mode = 'force_generic_plan'" -c "prepare p2 as select id from t where id = \$1" -c "explain (costs off) execute p2(3)" -c "select generic_plans, custom_plans from pg_prepared_statements where name = 'p2'" | grep -vE "^SET$|^PREPARE$"
Seq Scan on t
  Filter: (id = $1)
1|0
```

`force_generic_plan` skipped the trial period: one generic plan, no custom plans, and the filter has a parameter in it on the first execution. The other direction is the one to reach for when a generic plan is hurting you.

```console runnable
$ $Q -tA -c "set plan_cache_mode = 'force_custom_plan'" -c "prepare p3 as select id from t where id = \$1" -c "explain (costs off) execute p3(3)" -c "select generic_plans, custom_plans from pg_prepared_statements where name = 'p3'" | grep -vE "^SET$|^PREPARE$"
Seq Scan on t
  Filter: (id = 3)
0|1
```

With `force_custom_plan`, every execution is planned with its constants and the generic plan is never built. The setting applies per session and has no privilege attached to it.

```console runnable
$ $Q -tAc "select name, setting, context from pg_settings where name = 'plan_cache_mode'"
plan_cache_mode|auto|user
```

`auto` is the default, which is the five-then-compare behaviour, and the context is `user`, so any session can change it and an application can change it for one statement with `SET LOCAL`.

## When a cached plan stops being valid

A cached plan refers to tables by oid and columns by attribute number, so a schema change can make it wrong. The server handles that with invalidation messages: every `ALTER TABLE` broadcasts one, and a backend holding a cached plan for that relation throws it away and replans at the next execution.

```console runnable
$ $Q -tA -c "prepare q1 as select id from t" -c "alter table t add column extra int" -c "execute q1" -c "deallocate q1" | grep -vE "^PREPARE$|^ALTER TABLE$|^DEALLOCATE$"
1
2
3
4
5
```

The statement was prepared, the table gained a column, and the execution worked and returned the five rows: the plan was rebuilt silently. There is one case the server cannot rebuild silently.

```console runnable
$ $Q -tA -c "prepare q2 as select * from t" -c "alter table t add column extra2 int" -c "execute q2" 2>&1 | tail -2
ALTER TABLE
ERROR:  cached plan must not change result type
```

`select *` is the case. The column list of a `select *` is expanded at parse analysis time, so the prepared statement has a fixed result shape: five columns of these types with these names. After the `ALTER TABLE` the shape would be six columns, and the client has already been told what it is getting. The server refuses rather than send a different result type, and the application has to prepare the statement again. This is the error behind every mysterious failure after a deployment that added a column, and it is why connection poolers that hold prepared statements need to be told about migrations.

```console runnable
$ $Q -q -c "alter table t drop column extra" -c "alter table t drop column extra2" && $Q -tAc "select count(*) as columns_now from pg_attribute where attrelid = 't'::regclass and attnum > 0 and not attisdropped"
2
```

Two columns again, which is where the table started. There is also a setting for making the server throw its caches away constantly, which exists for finding exactly this class of bug.

```console runnable
$ $Q -tAc "select name, setting, short_desc from pg_settings where name = 'debug_discard_caches'" 2>&1 | head -2
debug_discard_caches|0|Aggressively flush system caches for debugging purposes.
```

Zero is off. One makes the server discard its catalog and relation caches at every possible opportunity, which makes everything about a hundred times slower and turns an invalidation bug that reproduces once a month into one that reproduces immediately. It is a debugging setting and the description says so.

## One entry for every constant

The stage boundaries are also where the statistics extension of the [[monitoring]] module hooks in. `pg_stat_statements` records one row per statement, and the normalization it does is a parse-tree walk: constants are replaced with parameter markers after parse analysis, before anything is planned.

```console runnable
$ $Q -q -c "select pg_stat_statements_reset()" > /dev/null && $Q -q -c "select id from t where id = 1" -c "select id from t where id = 2" -c "select id from t where id = 3" > /dev/null && $Q -tAc "select calls, query from pg_stat_statements where query like 'select id from t where%'"
3|select id from t where id = $1
```

Three statements with three different constants, one row, three calls, and a query text with `$1` in it where the constants were. The rows column counts what came back.

```console runnable
$ $Q -tAc "select calls, rows, query from pg_stat_statements where query like 'select id from t where%'"
3|3|select id from t where id = $1
```

Three calls and three rows, because each of those statements returned one row. The entry also carries the query id, which is a hash of the parse tree.

```console runnable
$ $Q -tAc "select queryid is not null as it_has_a_query_id, length(queryid::text) > 0 as the_id_is_a_number from pg_stat_statements where query like 'select id from t where%'"
t|t
```

The id is a 64 bit number computed from the tree with the constants removed, which is why all three statements have the same one. It is not a hash of the text: whitespace and the constants do not change it, while a different column or a different table does.

```console runnable
$ $Q -tA -c "begin" -c "select query_id is not null as the_activity_view_reports_one from pg_stat_activity where pid = pg_backend_pid()" -c "commit" | sed -n '2p'
t
```

With `compute_query_id` on, the same id appears in the activity view for the statement a backend is running, which is what lets you join a slow statement in `pg_stat_activity` to its history in `pg_stat_statements`.

```console runnable
$ $Q -tAc "select count(distinct queryid) as one_entry_for_three_constants from pg_stat_statements where query like 'select id from t where%'"
1
```

One entry for three constants, which is the whole point of normalization: an application that sends a million statements that differ only in their parameters gets one row rather than a million.

The last reading of this group is the executor's own numbers rather than the planner's.

```console runnable
$ $Q -c "explain (analyze, costs off, timing off, buffers off) select count(*) from t" 2>&1 | sed -E "s/[0-9]+\.[0-9]+ ms/N ms/" | head -6
                   QUERY PLAN                   
------------------------------------------------
 Aggregate (actual rows=1.00 loops=1)
   ->  Seq Scan on t (actual rows=5.00 loops=1)
 Planning Time: N ms
 Execution Time: N ms
```

`EXPLAIN ANALYZE` runs the statement and reports what each node actually did: one row out of the aggregate, five rows out of the scan, one loop each. The two timings at the bottom are the planner's time and the executor's time, measured separately, and they are the reason this lesson can tell you that planning a simple statement costs tens of microseconds while planning a ten table join can cost more than running it. The numbers are masked here because they move.

## What the stages cost

`EXPLAIN ANALYZE` reports planning and execution. The three settings from the beginning of the lesson break that down per stage, for every statement, into the log.

```console runnable
$ pg_ctl -D pgd -m fast stop > /dev/null 2>&1 && printf '%s\n' "log_parser_stats = on" "log_planner_stats = on" "log_executor_stats = on" >> pgd/postgresql.conf && pg_ctl -D pgd -l lab.log start > /dev/null 2>&1 && for I in 1 2 3 4 5 6 7 8; do pg_isready -h $W -p 5571 -q && break; sleep 1; done; $Q -tAc "select setting from pg_settings where name = 'log_parser_stats'"
on
```

Turning them on takes a restart only because this lesson changes them in the configuration file; all three can be set per session. The setting reports on, and now every statement writes its stage timings.

```console runnable
$ $Q -q -c "select count(*) from t" > /dev/null && grep -c "STATISTICS" lab.log
10
```

Ten stage reports in the log after one `SELECT`, which is two statements worth: the `select count(*)` and the `select setting` that read the setting back. Five reports per statement, and here they are.

```console runnable
$ grep -A 1 "PARSER STATISTICS" lab.log | tail -2 | sed -E "s/[0-9]+\.[0-9]+/N/g; s/[0-9]+/N/g"
LOG:  PARSER STATISTICS
DETAIL:  ! system usage stats:
```

Each report is a `LOG` line naming the stage and a `DETAIL` line with the usage. The numbers are masked because they are microsecond timings and they move, but the shape is worth seeing.

```console runnable
$ grep -A 3 "PLANNER STATISTICS" lab.log | head -4 | tr '\t' ' ' | sed -E "s/[0-9]+\.[0-9]+/N/g; s/[0-9]+/N/g"
LOG:  PLANNER STATISTICS
DETAIL:  ! system usage stats:
 ! N s user, N s system, N s elapsed
 ! [N s user, N s system total]
```

Two lines of resource usage per stage: the time this stage took in user and system time, and the process totals so far. A statement that spends all its time in the planner looks completely different here from one that spends it in the executor, and this is the cheapest way to find out which one you have without a profiler.

```console runnable
$ grep -oE "(PARSER|PARSE ANALYSIS|REWRITER|PLANNER|EXECUTOR) STATISTICS" lab.log | sort | uniq -c
      2 EXECUTOR STATISTICS
      2 PARSE ANALYSIS STATISTICS
      2 PARSER STATISTICS
      2 PLANNER STATISTICS
      2 REWRITER STATISTICS
```

Five stages, twice each, which answers the question this lesson opened with: the server itself counts five stages, not four, because it times the parser and parse analysis separately. `PARSER STATISTICS` is the grammar, `PARSE ANALYSIS STATISTICS` is the catalog resolution, then the rewriter, the planner and the executor.

Not every statement goes through all five.

```console runnable
$ $Q -q -c "create table u (i int)" > /dev/null 2>&1; grep -oE "(PARSER|PARSE ANALYSIS|REWRITER|PLANNER|EXECUTOR) STATISTICS" lab.log | sort | uniq -c
      2 EXECUTOR STATISTICS
      3 PARSE ANALYSIS STATISTICS
      3 PARSER STATISTICS
      2 PLANNER STATISTICS
      3 REWRITER STATISTICS
```

A `CREATE TABLE` added a parser report, a parse analysis report and a rewriter report, and no planner report at all. A utility statement is not planned: it is parsed, analysed, handed to the rewriter which has nothing to do with it, and then executed by its own code. That is why `EXPLAIN CREATE TABLE` is a syntax error, and why `pg_stat_statements` reports a utility statement with no planning time.

```console runnable
$ pg_ctl -D pgd -m fast stop > /dev/null 2>&1 && printf '%s\n' "log_parser_stats = off" "log_planner_stats = off" "log_executor_stats = off" >> pgd/postgresql.conf && pg_ctl -D pgd -l lab.log start > /dev/null 2>&1 && for I in 1 2 3 4 5 6 7 8; do pg_isready -h $W -p 5571 -q && break; sleep 1; done; $Q -tAc "select setting as log_parser_stats from pg_settings where name = 'log_parser_stats'"
off
```

Off again, which is where these settings should stay on anything that is not a lab.

## MySQL

The other server engine has the same stages and shows you much less of them. The errors are distinguishable in the same way.

```console runnable
$ mysql learner -N -e "select 'mysql is up'" ; mysql learner -e "selct 1" 2>&1 | head -2
mysql is up
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'selct 1' at line 1
```

A syntax error from the parser, with the offending text quoted. The message is trimmed here because the rest of it is a pointer into the statement.

```console runnable
$ mysql learner -e "select * from nosuchtable" 2>&1 | head -2
ERROR 1146 (42S02) at line 1: Table 'learner.nosuchtable' doesn't exist
```

And a name resolution error, which is this engine's version of the second stage failing. There is no family of settings that dumps the trees, and there is no equivalent of `debug_print_plan`. What there is instead is one feature that reports the optimizer's own decisions as JSON.

```console runnable
$ mysql learner -e "select @@optimizer_trace as the_default_setting"
the_default_setting
enabled=off,one_line=off
```

Off by default, as it should be, because it keeps the whole trace of every statement in memory. Turn it on in a session and the trace of the last statement is readable from a table.

```console runnable
$ mysql learner -e "set session optimizer_trace = 'enabled=on'; select count(*) from information_schema.tables where table_schema = 'learner'; select length(trace) > 0 as the_trace_is_there, json_length(trace, '\$.steps') as the_steps_it_names from information_schema.optimizer_trace"
count(*)
0
the_trace_is_there	the_steps_it_names
1	3
```

The trace is there and it names three steps. Those three are the stages this engine admits to.

```console runnable
$ mysql learner -e "select @@optimizer_trace_max_mem_size as the_trace_memory_limit, @@optimizer_trace_offset as the_trace_offset, @@optimizer_trace_limit as the_trace_limit"
the_trace_memory_limit	the_trace_offset	the_trace_limit
1048576	-1	1
```

The settings around it are a memory limit of a megabyte, an offset and a limit, which exist because the feature keeps a ring of traces rather than one. The default limit of one with an offset of minus one means keep the most recent trace only.

```console runnable
$ mysql learner -e "create table xt (id int primary key, note varchar(20)) engine = innodb" && mysql learner -e "insert into xt values (1, 'one'), (2, 'two'), (3, 'three')" && mysql learner -N -e "select concat('rows in a table of mine ', count(*)) from xt"
rows in a table of mine 3
```

A table of three rows, and the trace of a statement against it names its stages.

```console runnable
$ mysql learner -e "set session optimizer_trace = 'enabled=on'; select note from xt where id = 2; select json_keys(json_extract(trace, '\$.steps[0]')) as the_first_stage, json_keys(json_extract(trace, '\$.steps[1]')) as the_second_stage, json_keys(json_extract(trace, '\$.steps[2]')) as the_third_stage from information_schema.optimizer_trace"
note
two
the_first_stage	the_second_stage	the_third_stage
["join_preparation"]	["join_optimization"]	["join_execution"]
```

`join_preparation`, `join_optimization` and `join_execution`: everything this engine does to a statement is described in terms of joins, including a statement with one table in it, because the optimizer's core is the join planner and a single table is a join of one. Inside those three steps are the substeps that matter in practice, such as the rows considered for each access path and the cost of each, which is the subject of the next lessons rather than this one.

```console runnable
$ mysql learner --raw -e "explain format=tree select note from xt where id = 2" | sed -E "s/cost=[0-9.]+/cost=N/g; s/rows=[0-9.]+/rows=N/g" | head -4
EXPLAIN
-> Rows fetched before execution  (cost=N rows=N)
```

`EXPLAIN FORMAT=TREE` prints the chosen plan in the shape of the plan tree, which is as close as this engine comes to showing you the structure the planner built. The first of those is a plan with no scan in it at all: a primary key lookup against a single row is resolved by the optimizer before the statement runs, which the tree reports as rows fetched before execution. The second is an ordinary plan of three nodes, an aggregate over a filter over a table scan, read from the inside out exactly as this server's plans are.

## SQLite

One file, one process, and a compiler. This engine has the same front end and a completely different back end.

```console runnable
$ rm -f s1.db && stdbuf -oL sqlite3 s1.db "create table t (id integer primary key, note text)" "insert into t values (1, 'one'), (2, 'two'), (3, 'three')" "select count(*) as the_rows from t"
3
```

```console runnable
$ stdbuf -oL sqlite3 s1.db "selct 1" 2>&1 | head -2
Error: in prepare, near "selct": syntax error
  selct 1
```

The error is from `prepare`, which is this library's name for everything up to and including producing bytecode, and the line beneath it echoes the statement. Name resolution fails in the same place.

```console runnable
$ stdbuf -oL sqlite3 s1.db "select * from nosuchtable" 2>&1 | head -2
Error: in prepare, no such table: nosuchtable
```

Both of those happen in `sqlite3_prepare`, which is the one function that does parsing, analysis and code generation. There are no separate stages to turn on and nothing to dump, because the stages are not separable: the parser calls the code generator as it goes.

```console runnable
$ stdbuf -oL sqlite3 -table s1.db "explain query plan select note from t where id = 2"
QUERY PLAN
`--SEARCH t USING INTEGER PRIMARY KEY (rowid=?)
```

`EXPLAIN QUERY PLAN` is the human readable form, and this is the whole of it: one line saying the search uses the integer primary key, which is the rowid, with `?` standing for the value. There is no cost, no row estimate and no node tree, because there are no alternative plan shapes to choose between beyond which index to use.

```console runnable
$ stdbuf -oL sqlite3 s1.db "explain select note from t where id = 2" | wc -l | tr -d ' '
11
```

The real plan is bytecode, and `EXPLAIN` prints it: nine instructions for `select note from t where id = 2`.

```console runnable
$ stdbuf -oL sqlite3 s1.db "explain select note from t where id = 2" | awk '{print $2}' | head -12
opcode
-------------
Init
OpenRead
Integer
SeekRowid
Column
ResultRow
Halt
Transaction
Goto
```

Read those as a program, because that is what they are. `Init` jumps to the setup, `OpenRead` opens a cursor on the table, `Integer` loads the constant 2 into a register, `SeekRowid` positions the cursor at that rowid, `Column` reads a column out of the row into a register, `ResultRow` hands the register to the caller, `Halt` ends, and `Transaction` and `Goto` are the setup at the end that the `Init` jumped to. There is no plan tree anywhere in this engine: the planner's output is this instruction sequence, and the executor is a loop over it.

```console runnable
$ stdbuf -oL sqlite3 s1.db "select count(*) as pragmas_about_a_plan from pragma_pragma_list where name like '%plan%' or name like '%explain%'"
0
```

No pragmas about plans either, because the two `EXPLAIN` forms are statements rather than settings.

The three engines do the same four jobs with three different amounts of visibility. This server shows you every stage as a tree you can dump, the other server engine shows you the optimizer's reasoning as JSON and the chosen plan as a tree, and the smallest of them shows you a program.

```console runnable
$ rm -f s1.db && cd /home/learner/lab/sq && pg_ctl -D pgd -m fast stop > /dev/null 2>&1; cd /home/learner/lab && rm -rf sq && mysql learner -e "drop table if exists xt" && mysql learner -N -e "select concat('tables of mine left ', count(*)) from information_schema.tables where table_schema = 'learner'" && pgrep -c postgres
tables of mine left 0
9
[exit 0]
```

The cluster is gone, our table in the other engine is gone, and the nine processes of the course cluster are the only thing still running.

```quiz
id: q-sq-what-the-parser-knows
question: "What does the parser know about your schema?"
options:
  - text: "Nothing, it only matches the text against the grammar"
    correct: true
    explain: "A statement about a table that does not exist parses perfectly well, and the error about it comes from the next stage."
  - text: "The table names, so that it can reject a missing one early"
    why: "The reading showed select star from nosuchtable getting past the grammar and failing in parse analysis."
  - text: "The column types, so that it can check the comparisons"
    why: "Resolving a column to an attribute number and a type is parse analysis, which runs after the grammar has finished."
  - text: "Everything, because the parse tree has oids in it"
    why: "The oids in the dump were put there by parse analysis, which replaces every name with a catalog reference."
```

```quiz
id: q-sq-group-by-error
question: "Which stage raises the error that a column must appear in the GROUP BY clause?"
options:
  - text: "Parse analysis, because it is a rule about meaning rather than shape"
    correct: true
    explain: "The grammar accepts the statement and the catalogs resolve both names; what fails is a semantic check in the analyser."
  - text: "The parser, because the clause is in the wrong place"
    why: "A syntax error names a position in the text and quotes the token, as the error for selct did."
  - text: "The planner, when it builds the aggregate node"
    why: "The planner never sees this statement, because analysis refuses to produce a Query for it."
  - text: "The executor, on the first row"
    why: "No rows are read at all, and the error arrives before any plan exists."
```

```quiz
id: q-sq-constant-folding
question: "Why does EXPLAIN on a statement containing 1/0 raise the error rather than print a plan?"
options:
  - text: "The planner folds constant expressions while it builds the plan, and the folding is what divided by zero"
    correct: true
    explain: "With a column in the expression instead of a constant there is nothing to fold, the plan prints, and the error waits for the executor."
  - text: "EXPLAIN runs the statement"
    why: "Plain EXPLAIN does not execute anything; the same statement with a column in it printed a plan and read no rows."
  - text: "The parser evaluates arithmetic on constants"
    why: "The parser produces a tree with a division node in it; evaluating that node is the planner's constant folding."
  - text: "Division by zero is a syntax error in this server"
    why: "It is a runtime error with its own SQLSTATE, and the same expression over a column reaches the executor."
```

```quiz
id: q-sq-a-view-is-a-rule
question: "What does CREATE VIEW actually create?"
options:
  - text: "A relation with no storage and a rule named _RETURN that replaces a SELECT on it"
    correct: true
    explain: "The row in pg_rewrite had rulename _RETURN, ev_type 1 for SELECT and is_instead true."
  - text: "A table whose contents are kept up to date by a trigger"
    why: "There is no storage and no trigger; the rewriter substitutes the view's query into yours at every statement."
  - text: "A function that returns a set of rows"
    why: "A set returning function is a different thing with its own range table entry kind; a view becomes a subquery entry."
  - text: "An entry in pg_views only, with the expansion done by the planner"
    why: "pg_views is a readable view over pg_rewrite, and the expansion happens in the rewriter, before the planner runs."
```

```quiz
id: q-sq-do-also
question: "A rule says DO ALSO INSERT INTO audit. What does the server do with one INSERT?"
options:
  - text: "The rewriter turns one query into two, and both are planned and executed"
    correct: true
    explain: "The plan for the single insert showed two Insert nodes, one on each table, and one row landed in each."
  - text: "It runs the insert and then fires a trigger per row"
    why: "A rule is not a trigger and nothing here runs per row; the rewriting happens once, before planning."
  - text: "It rewrites the insert into the audit insert and the original is lost"
    why: "That is what DO INSTEAD does; DO ALSO keeps the original query and adds the action."
  - text: "It refuses, because a rule cannot write to another table"
    why: "Writing to another table is the usual reason to write one, and the reading showed it working."
```

```quiz
id: q-sq-what-prepare-holds
question: "What does a prepared statement hold after PREPARE returns?"
options:
  - text: "The rewritten query with its parameter types resolved, and no plan at all"
    correct: true
    explain: "The view reported parameter_types as integer with zero generic plans and zero custom plans."
  - text: "A plan, which is why EXECUTE is faster"
    why: "Both plan counters were zero until the first EXECUTE; planning happens then, not at PREPARE."
  - text: "The statement text, reparsed at every execution"
    why: "Parse analysis has already run, which is why preparing a statement with a missing column fails immediately."
  - text: "A row in a catalog table, visible to other sessions"
    why: "A second session saw none of them: the view reads your own backend's memory."
```

```quiz
id: q-sq-generic-plan
question: "When does the server switch a prepared statement to a generic plan?"
options:
  - text: "After five custom plans, if the generic plan's estimated cost is no worse than the average custom cost"
    correct: true
    explain: "The first five executions showed the constant in the filter and the sixth showed a parameter, with the counters at one generic and five custom."
  - text: "On the first execution, because a generic plan is cheaper to make"
    why: "The counters said zero generic and five custom after five executions; the trial period is deliberate."
  - text: "Never, unless plan_cache_mode is changed"
    why: "The default auto did switch on the sixth execution; the setting only forces one side or the other."
  - text: "Whenever the parameter values repeat"
    why: "The values were the same in all five custom plans, and the switch still waited for the comparison."
```

```quiz
id: q-sq-result-type
question: "Why does a prepared SELECT star fail with cached plan must not change result type after an ALTER TABLE?"
options:
  - text: "The star was expanded at analysis time, so the statement has a fixed result shape the client has already been told"
    correct: true
    explain: "A prepared statement naming its columns replanned silently and returned its rows; only the star form refused."
  - text: "The plan could not be rebuilt for the new column"
    why: "Rebuilding is exactly what happened for the other prepared statement; the refusal is about the result shape, not the plan."
  - text: "ALTER TABLE invalidates every prepared statement in the session"
    why: "It invalidates the plans of statements on that relation, and they are rebuilt at the next execution."
  - text: "The new column has no default, so the rows cannot be produced"
    why: "The error has nothing to do with the column's contents; naming the columns instead of the star makes it go away."
```

```quiz
id: q-sq-utility-statement
question: "The stage timers are on. A CREATE TABLE runs. Which report is missing from the log?"
options:
  - text: "The planner report, because a utility statement is not planned"
    correct: true
    explain: "The census after the create table showed the parser, analysis and rewriter counts going up and the planner count standing still."
  - text: "The executor report, because nothing is executed"
    why: "The statement is executed by its own code, and the executor count in the census is unrelated to it."
  - text: "The parser report, because the grammar for utility statements is separate"
    why: "The parser count went up, which is how a utility statement is recognised in the first place."
  - text: "None of them, every statement reports all five stages"
    why: "The planner count was the same before and after, which is why EXPLAIN CREATE TABLE is a syntax error."
```

## What to remember

A statement goes through four stages: the parser produces a raw tree from the text alone, parse analysis resolves it against the catalogs into a `Query`, the rewriter applies rules and produces zero or more queries, and the planner turns each one into a `PlannedStmt` for the executor to walk.

The server itself counts five, because the stage timers report the parser and parse analysis separately.

You can tell the stages apart by their errors: a syntax error quotes a token, a missing relation or column comes from analysis, a folded constant expression fails in the planner, and the same expression over a column fails in the executor on the first row.

`debug_print_parse`, `debug_print_rewritten` and `debug_print_plan` dump the tree each stage produced into the log; there is no setting that prints the raw parse tree before analysis.

A `Query` holds a range table, and everything after analysis refers to tables and columns by position and attribute number rather than by name.

A view is a rule named `_RETURN` with `is_instead` true, expanded by the rewriter into a subquery range table entry that the planner usually flattens away, which is why no plan mentions a view.

An explicit rule can add a query to the statement or replace it with nothing, and both happen before planning, which is why one `INSERT` can show two `Insert` nodes and a `DELETE` can report that the query rewrites to nothing.

`PREPARE` stops after the rewriter: a prepared statement holds a rewritten query with resolved parameter types, lives in one backend's memory, and has no plan until the first `EXECUTE`.

The server plans the first five executions as custom plans, then builds a generic plan and keeps it if its cost is no worse than the average custom cost; `plan_cache_mode` forces either side.

A schema change invalidates a cached plan and it is rebuilt silently, except for `SELECT *`, whose result shape is fixed at analysis time and which fails with `cached plan must not change result type`.

`pg_stat_statements` normalizes by walking the analysed tree, so three statements differing only in a constant are one entry with one query id, and `compute_query_id` puts that id in the activity view too.

MySQL shows the optimizer's reasoning as a JSON trace of three steps and the chosen plan with `EXPLAIN FORMAT=TREE`; SQLite has no separable stages at all, and its plan is a sequence of bytecode instructions you can read with `EXPLAIN`.

## Practical tasks

```task
id: p-sq-which-stage-refused
title: "Which stage refused, and what each one produced"
folder: /home/learner/lab/sq-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/sq-t1
  cd /home/learner/lab/sq-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f facts.txt errors.txt trees.txt rewrite.txt initdb.log lab.log
goal: |
  1. Make a cluster of your own on port 5572 with autovacuum off, a table of five rows and a view on it, then write facts.txt with the port and the rows and the views of yours, the four settings whose names start with debug_print or debug_pretty with their values, and how many settings time a stage.
  2. Write errors.txt with the first line of the error a misspelled keyword gets, the error a table that does not exist gets, the error a column that does not exist gets and the error an ungrouped column gets, then the error an explain of a constant divided by zero gets, the plan the same division over a column gets, and the error that statement gets when it runs.
  3. Write trees.txt with how many lines the parse tree dump is for one statement, the label and the command type and the range table entry kind out of that dump, the label and the plan tree field out of the plan dump, and a census of the node types in the plan.
  4. Write rewrite.txt with the rule behind your view and its type and whether it is instead, how many range table entry kinds the rewritten tree has, and the plan a select on the view gets, then a rule of your own that adds an insert to another table with its type, the plan one insert gets, the rows in both tables, the plan a delete gets once a rule says to do instead nothing, and the rows still there afterwards.
hints:
  - 'initdb -D pgd -U learner --auth=trust -E UTF8 and then append the port and the socket directory and autovacuum off to pgd/postgresql.conf'
  - 'PGOPTIONS with debug_print_parse=on and client_min_messages=log puts the dump on your own terminal rather than only in the log'
  - 'grep -oE on a brace followed by capitals, then sort and uniq -c, is how you count the node types in a dump'
  - 'pg_rewrite joined to pg_class names the rule on a relation, where ev_type 1 is a select and 3 is an insert'
solution: |
  cd /home/learner/lab/sq-t1
  W=/home/learner/lab/sq-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5572" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5572 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5572 -d postgres"
  $Q -q -c "create table t (id int primary key, note text) with (autovacuum_enabled = false)" -c "insert into t select i, 'row ' || i from generate_series(1, 5) as i" -c "create view v as select id, note from t where id > 2" -c "analyze t"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from t) as the_rows, (select count(*) from pg_views where viewname = 'v') as views_of_mine" > facts.txt
  $Q -tAc "select name, setting from pg_settings where name like 'debug_print%' or name like 'debug_pretty%' order by name" >> facts.txt
  $Q -tAc "select count(*) as settings_that_time_a_stage from pg_settings where name like 'log_%_stats'" >> facts.txt
  $Q -c "selct 1" 2>&1 | head -1 > errors.txt
  $Q -c "select * from nosuchtable" 2>&1 | head -1 >> errors.txt
  $Q -c "select nosuchcol from t" 2>&1 | head -1 >> errors.txt
  $Q -c "select id from t group by note" 2>&1 | head -1 >> errors.txt
  $Q -c "explain (costs off) select 1/0" 2>&1 | head -1 >> errors.txt
  $Q -tAc "explain (costs off) select id / 0 from t" 2>&1 | head -1 >> errors.txt
  $Q -tAc "select id / 0 from t" 2>&1 | head -1 >> errors.txt
  PGOPTIONS="-c debug_print_parse=on -c debug_pretty_print=on -c client_min_messages=log" $Q -c "select id from t where id = 3" 2>&1 | grep -c . > trees.txt
  PGOPTIONS="-c debug_print_parse=on -c debug_pretty_print=on -c client_min_messages=log" $Q -c "select id from t where id = 3" 2>&1 | grep -E "parse tree|commandType|rtekind" | sed -E "s/^ +//; s/ +$//" >> trees.txt
  PGOPTIONS="-c debug_print_plan=on -c debug_pretty_print=on -c client_min_messages=log" $Q -c "select id from t where id = 3" 2>&1 | grep -E "LOG:|:planTree" | sed -E "s/^ +//; s/ +$//" >> trees.txt
  PGOPTIONS="-c debug_print_plan=on -c debug_pretty_print=on -c client_min_messages=log" $Q -c "select id from t where id = 3" 2>&1 | grep -oE "\{[A-Z]+" | sort | uniq -c | sed -E "s/^ +//; s/ +$//" >> trees.txt
  $Q -tAc "select c.relname as on_what, r.rulename, r.ev_type, r.is_instead from pg_rewrite as r join pg_class as c on c.oid = r.ev_class where c.relname = 'v'" > rewrite.txt
  PGOPTIONS="-c debug_print_rewritten=on -c debug_pretty_print=on -c client_min_messages=log" $Q -c "select * from v" 2>&1 | grep -c "rtekind" >> rewrite.txt
  $Q -tAc "explain (verbose, costs off) select * from v" >> rewrite.txt
  $Q -q -c "create table parent (id int primary key, note text)" -c "create table audit (id int, what text)" -c "create rule logins as on insert to parent do also insert into audit values (new.id, 'inserted')"
  $Q -tAc "select r.rulename, r.ev_type, r.is_instead from pg_rewrite as r join pg_class as c on c.oid = r.ev_class where c.relname = 'parent'" >> rewrite.txt
  $Q -tAc "explain (costs off) insert into parent values (1, 'one')" >> rewrite.txt
  $Q -q -c "insert into parent values (1, 'one')"
  $Q -tAc "select (select count(*) from parent) as rows_in_parent, (select count(*) from audit) as rows_in_audit" >> rewrite.txt
  $Q -q -c "create rule nothing as on delete to parent do instead nothing"
  $Q -tAc "explain (costs off) delete from parent where id = 1" >> rewrite.txt
  $Q -tAc "select count(*) as rows_still_there from parent" >> rewrite.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "facts.txt has the settings that print a stage"
    run: cd /home/learner/lab/sq-t1 && test -s facts.txt && cat facts.txt
    expect: |
      5572|5|1
      debug_pretty_print|on
      debug_print_parse|off
      debug_print_plan|off
      debug_print_rewritten|off
      4
  - name: "errors.txt has one error per stage"
    run: cd /home/learner/lab/sq-t1 && test -s errors.txt && cat errors.txt
    expect: |
      ERROR:  syntax error at or near "selct"
      ERROR:  relation "nosuchtable" does not exist
      ERROR:  column "nosuchcol" does not exist
      ERROR:  column "t.id" must appear in the GROUP BY clause or be used in an aggregate function
      ERROR:  division by zero
      Seq Scan on t
      ERROR:  division by zero
  - name: "trees.txt has the dumps read with grep"
    run: cd /home/learner/lab/sq-t1 && test -s trees.txt && cat trees.txt
    expect: |
      146
      LOG:  parse tree:
      :commandType 1
      :rtekind 0
      LOG:  plan:
      :planTree
      1 {ALIAS
      1 {CONST
      1 {OPEXPR
      1 {PLANNEDSTMT
      1 {RANGETBLENTRY
      1 {RTEPERMISSIONINFO
      1 {SEQSCAN
      1 {TARGETENTRY
      2 {VAR
  - name: "rewrite.txt has the view and the rules"
    run: cd /home/learner/lab/sq-t1 && test -s rewrite.txt && cat rewrite.txt
    expect: |
      v|_RETURN|1|t
      2
      Seq Scan on public.t
        Output: t.id, t.note
        Filter: (t.id > 2)
      logins|3|f
      Insert on parent
        ->  Result

      Insert on audit
        ->  Result
      1|1
      Query rewrites to nothing
      1
```
```task
id: p-sq-the-plans-the-server-keeps
title: "The plans the server keeps"
folder: /home/learner/lab/sq-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/sq-t2
  cd /home/learner/lab/sq-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f facts.txt generic.txt invalid.txt stats.txt initdb.log lab.log
goal: |
  1. Make a cluster of your own on port 5573 with autovacuum off and the statement statistics extension loaded and query ids computed, with a table of five rows, then write facts.txt with the setting that computes query ids and the rows and the plan cache mode, a prepared statement of your own with its parameter types and both plan counters, how many prepared statements a second session sees, and the error a prepare of a missing column gets.
  2. Write generic.txt with the plan the fifth execution of a prepared statement gets and both counters, the plan the sixth gets and both counters, then the plan and the counters when the generic plan is forced and when the custom plan is forced.
  3. Write invalid.txt with the rows a prepared statement still returns after a column has been added to its table on one line, the error the same sequence gets when the statement selects every column, and the columns the table has once both additions have been dropped.
  4. Write stats.txt with the calls and rows and normalized text of three statements that differ only in a constant, how many distinct query ids they have and how many entries carry one, whether the activity view reports a query id for your own backend, and the explain analyze of a count with the timings masked.
hints:
  - 'shared_preload_libraries has to be in the configuration file before the server starts, and the extension is created afterwards'
  - 'a prepared statement lives in one session, so the prepare and every reading of it belong in one psql invocation'
  - 'plan_cache_mode takes force_generic_plan and force_custom_plan and is a plain session setting'
  - 'sed -E over the millisecond values is what stops the planning and execution times from moving between runs'
solution: |
  cd /home/learner/lab/sq-t2
  W=/home/learner/lab/sq-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5573" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" "compute_query_id = on" "shared_preload_libraries = 'pg_stat_statements'" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5573 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5573 -d postgres"
  $Q -q -c "create extension pg_stat_statements" -c "create table t (id int primary key, note text) with (autovacuum_enabled = false)" -c "insert into t select i, 'row ' || i from generate_series(1, 5) as i" -c "analyze t"
  $Q -tAc "select current_setting('compute_query_id') as compute_query_id, (select count(*) from t) as the_rows, (select setting from pg_settings where name = 'plan_cache_mode') as plan_cache_mode" > facts.txt
  $Q -tA -c "prepare p1 as select id, note from t where id = \$1" -c "select name, parameter_types::text as parameter_types, generic_plans, custom_plans from pg_prepared_statements" | grep -v "^PREPARE$" >> facts.txt
  $Q -tAc "select count(*) as prepared_statements_a_new_session_sees from pg_prepared_statements" >> facts.txt
  $Q -tA -c "prepare bad as select nosuchcol from t" 2>&1 | head -1 >> facts.txt
  $Q -tA -c "prepare p1 as select id, note from t where id = \$1" -c "explain (costs off) execute p1(3)" -c "explain (costs off) execute p1(3)" -c "explain (costs off) execute p1(3)" -c "explain (costs off) execute p1(3)" -c "explain (costs off) execute p1(3)" -c "select generic_plans, custom_plans from pg_prepared_statements" | grep -vE "^PREPARE$|^$" | tail -3 > generic.txt
  $Q -tA -c "prepare p1 as select id, note from t where id = \$1" -c "execute p1(3)" -c "execute p1(3)" -c "execute p1(3)" -c "execute p1(3)" -c "execute p1(3)" -c "explain (costs off) execute p1(3)" -c "select generic_plans, custom_plans from pg_prepared_statements" | tail -3 >> generic.txt
  $Q -tA -c "set plan_cache_mode = 'force_generic_plan'" -c "prepare p2 as select id from t where id = \$1" -c "explain (costs off) execute p2(3)" -c "select generic_plans, custom_plans from pg_prepared_statements where name = 'p2'" | grep -vE "^SET$|^PREPARE$" >> generic.txt
  $Q -tA -c "set plan_cache_mode = 'force_custom_plan'" -c "prepare p3 as select id from t where id = \$1" -c "explain (costs off) execute p3(3)" -c "select generic_plans, custom_plans from pg_prepared_statements where name = 'p3'" | grep -vE "^SET$|^PREPARE$" >> generic.txt
  $Q -tA -c "prepare q1 as select id from t" -c "alter table t add column extra int" -c "execute q1" -c "deallocate q1" | grep -vE "^PREPARE$|^ALTER TABLE$|^DEALLOCATE$" | tr '\n' ' ' | sed -E "s/ +$//" > invalid.txt
  $Q -tA -c "prepare q2 as select * from t" -c "alter table t add column extra2 int" -c "execute q2" 2>&1 | tail -1 >> invalid.txt
  $Q -q -c "alter table t drop column extra" -c "alter table t drop column extra2"
  $Q -tAc "select count(*) as columns_now from pg_attribute where attrelid = 't'::regclass and attnum > 0 and not attisdropped" >> invalid.txt
  $Q -q -c "select pg_stat_statements_reset()" > /dev/null
  $Q -q -c "select id from t where id = 1" -c "select id from t where id = 2" -c "select id from t where id = 3" > /dev/null
  $Q -tAc "select calls, rows, query from pg_stat_statements where query like 'select id from t where%'" > stats.txt
  $Q -tAc "select count(distinct queryid) as one_entry_for_three_constants, count(*) filter (where queryid is not null) as entries_with_a_query_id from pg_stat_statements where query like 'select id from t where%'" >> stats.txt
  $Q -tA -c "begin" -c "select query_id is not null as the_activity_view_reports_one from pg_stat_activity where pid = pg_backend_pid()" -c "commit" | sed -n '2p' >> stats.txt
  $Q -tAc "explain (analyze, costs off, timing off, buffers off) select count(*) from t" 2>&1 | sed -E "s/[0-9]+\.[0-9]+ ms/N ms/" >> stats.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "facts.txt has the prepared statement"
    run: cd /home/learner/lab/sq-t2 && test -s facts.txt && cat facts.txt
    expect: |
      on|5|auto
      p1|{integer}|0|0
      0
      ERROR:  column "nosuchcol" does not exist
  - name: "generic.txt has both kinds of plan"
    run: cd /home/learner/lab/sq-t2 && test -s generic.txt && cat generic.txt
    expect: |
      Seq Scan on t
        Filter: (id = 3)
      0|5
      Seq Scan on t
        Filter: (id = $1)
      1|5
      Seq Scan on t
        Filter: (id = $1)
      1|0
      Seq Scan on t
        Filter: (id = 3)
      0|1
  - name: "invalid.txt has the refusal"
    run: cd /home/learner/lab/sq-t2 && test -s invalid.txt && cat invalid.txt
    expect: |
      1 2 3 4 5ERROR:  cached plan must not change result type
      2
  - name: "stats.txt has the normalized entry"
    run: cd /home/learner/lab/sq-t2 && test -s stats.txt && cat stats.txt
    expect: |
      3|3|select id from t where id = $1
      1|1
      t
      Aggregate (actual rows=1.00 loops=1)
        ->  Seq Scan on t (actual rows=5.00 loops=1)
      Planning Time: N ms
      Execution Time: N ms
```
```task
id: p-sq-stage-timers-and-the-others
title: "The stage timers, and the other two engines"
folder: /home/learner/lab/sq-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/sq-t3
  cd /home/learner/lab/sq-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f facts.txt stages.txt mysql.txt engines.txt initdb.log lab.log s1.db s2.db
  mysql learner -e "drop table if exists xt"
goal: |
  1. Make a cluster of your own on port 5574 with autovacuum off and a table of five rows, then write facts.txt with the port and the rows, the four settings that time a stage with their values, and the same four again after a restart that turns three of them on.
  2. Write stages.txt with a census of the stage reports in the log after one statement, the four lines one planner report wrote with every number masked, the census again after a create table, and how many of the timers are on after a restart that turns them off.
  3. Write mysql.txt with the syntax error the other server engine gives trimmed of the part that quotes your text, the error a table that does not exist gets, the default trace setting with its offset and its limit, then a table of three rows of your own, the steps the trace names with the keys of each one, the plans two statements get in tree form with the costs and the row counts masked, and the tables of yours left at the end.
  4. Write engines.txt with the rows a SQLite table of three has, the error a misspelled keyword gets, the error a missing table gets, the plan a lookup by primary key gets, the opcodes of the same statement on one line, how many pragmas are about a plan, and a three row table naming what shows the plan in each of the three engines and what it shows.
hints:
  - 'the three stage timers can be appended to pgd/postgresql.conf and picked up with a restart'
  - 'grep -oE on the five stage names, then sort and uniq -c, counts the reports without reading them'
  - 'the trace is one row in information_schema.optimizer_trace, and json_keys of a step names that step'
  - 'the second field of a line of sqlite3 explain output is the opcode, which awk prints and tr puts on one line'
solution: |
  cd /home/learner/lab/sq-t3
  W=/home/learner/lab/sq-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  initdb -D pgd -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  printf '%s\n' "port = 5574" "unix_socket_directories = '$W'" "log_line_prefix = ''" "autovacuum = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5574 -q && break; sleep 1; done
  Q="psql -w -X -h $W -p 5574 -d postgres"
  $Q -q -c "create table t (id int primary key, note text) with (autovacuum_enabled = false)" -c "insert into t select i, 'row ' || i from generate_series(1, 5) as i" -c "analyze t"
  $Q -tAc "select current_setting('port') as the_port, (select count(*) from t) as the_rows" > facts.txt
  $Q -tAc "select name, setting from pg_settings where name like 'log_%_stats' order by name" >> facts.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  printf '%s\n' "log_parser_stats = on" "log_planner_stats = on" "log_executor_stats = on" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5574 -q && break; sleep 1; done
  $Q -tAc "select name, setting from pg_settings where name like 'log_%_stats' order by name" >> facts.txt
  $Q -q -c "select count(*) from t" > /dev/null
  grep -oE "(PARSER|PARSE ANALYSIS|REWRITER|PLANNER|EXECUTOR) STATISTICS" lab.log | sort | uniq -c | sed -E "s/^ +//" > stages.txt
  grep -A 3 "PLANNER STATISTICS" lab.log | head -4 | tr '\t' ' ' | sed -E "s/[0-9]+\.[0-9]+/N/g; s/[0-9]+/N/g" >> stages.txt
  $Q -q -c "create table u (i int)" > /dev/null
  grep -oE "(PARSER|PARSE ANALYSIS|REWRITER|PLANNER|EXECUTOR) STATISTICS" lab.log | sort | uniq -c | sed -E "s/^ +//" >> stages.txt
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  printf '%s\n' "log_parser_stats = off" "log_planner_stats = off" "log_executor_stats = off" >> pgd/postgresql.conf
  pg_ctl -D pgd -l lab.log start > /dev/null 2>&1
  for I in 1 2 3 4 5 6 7 8 9 10; do pg_isready -h $W -p 5574 -q && break; sleep 1; done
  $Q -tAc "select count(*) as stage_timers_on_again from pg_settings where name like 'log_%_stats' and setting = 'on'" >> stages.txt
  mysql learner -e "selct 1" 2>&1 | head -1 | sed -E "s/ near.*//" > mysql.txt
  mysql learner -e "select * from nosuchtable" 2>&1 | head -1 >> mysql.txt
  mysql learner -e "select @@optimizer_trace as the_default_setting, @@optimizer_trace_offset as the_trace_offset, @@optimizer_trace_limit as the_trace_limit" >> mysql.txt
  mysql learner -e "create table xt (id int primary key, note varchar(20)) engine = innodb"
  mysql learner -e "insert into xt values (1, 'one'), (2, 'two'), (3, 'three')"
  mysql learner -e "set session optimizer_trace = 'enabled=on'; select note from xt where id = 2; select json_length(trace, '\$.steps') as the_steps_it_names, json_keys(json_extract(trace, '\$.steps[0]')) as the_first_stage, json_keys(json_extract(trace, '\$.steps[1]')) as the_second_stage, json_keys(json_extract(trace, '\$.steps[2]')) as the_third_stage from information_schema.optimizer_trace" >> mysql.txt
  mysql learner --raw -e "explain format=tree select note from xt where id = 2" | sed -E "s/cost=[0-9.]+/cost=N/g; s/rows=[0-9.]+/rows=N/g" | grep -v "^$" >> mysql.txt
  mysql learner --raw -e "explain format=tree select count(*) from xt where note like 'o%'" | sed -E "s/cost=[0-9.]+/cost=N/g; s/rows=[0-9.]+/rows=N/g" | grep -v "^$" >> mysql.txt
  mysql learner -e "drop table xt"
  mysql learner -N -e "select concat('tables of mine left ', count(*)) from information_schema.tables where table_schema = 'learner'" >> mysql.txt
  rm -f s1.db
  stdbuf -oL sqlite3 s1.db "create table t (id integer primary key, note text)" "insert into t values (1, 'one'), (2, 'two'), (3, 'three')" "select count(*) as the_rows from t" > engines.txt
  stdbuf -oL sqlite3 s1.db "selct 1" 2>&1 | head -1 >> engines.txt
  stdbuf -oL sqlite3 s1.db "select * from nosuchtable" 2>&1 | head -1 >> engines.txt
  stdbuf -oL sqlite3 -table s1.db "explain query plan select note from t where id = 2" >> engines.txt
  stdbuf -oL sqlite3 s1.db "explain select note from t where id = 2" | awk '{print $2}' | tail -n +3 | tr '\n' ' ' | sed -E "s/ +$//" >> engines.txt
  stdbuf -oL sqlite3 s1.db "select count(*) as pragmas_about_a_plan from pragma_pragma_list where name like '%plan%' or name like '%explain%'" >> engines.txt
  stdbuf -oL sqlite3 -table s1.db "select 'postgres' as the_engine, 'explain and debug_print_plan' as what_shows_the_plan, 'a tree of plan nodes' as what_it_shows union all select 'mysql', 'explain format=tree and optimizer_trace', 'a tree and a json trace' union all select 'sqlite', 'explain query plan and explain', 'a search line and bytecode'" >> engines.txt
  rm -f s1.db
  pg_ctl -D pgd -m fast stop > /dev/null 2>&1
  rm -rf pgd
checks:
  - name: "facts.txt has the stage timers"
    run: cd /home/learner/lab/sq-t3 && test -s facts.txt && cat facts.txt
    expect: |
      5574|5
      log_executor_stats|off
      log_parser_stats|off
      log_planner_stats|off
      log_statement_stats|off
      log_executor_stats|on
      log_parser_stats|on
      log_planner_stats|on
      log_statement_stats|off
  - name: "stages.txt has the five stages counted"
    run: cd /home/learner/lab/sq-t3 && test -s stages.txt && cat stages.txt
    expect: |
      2 EXECUTOR STATISTICS
      2 PARSE ANALYSIS STATISTICS
      2 PARSER STATISTICS
      2 PLANNER STATISTICS
      2 REWRITER STATISTICS
      LOG:  PLANNER STATISTICS
      DETAIL:  ! system usage stats:
       ! N s user, N s system, N s elapsed
       ! [N s user, N s system total]
      2 EXECUTOR STATISTICS
      3 PARSE ANALYSIS STATISTICS
      3 PARSER STATISTICS
      2 PLANNER STATISTICS
      3 REWRITER STATISTICS
      0
  - name: "mysql.txt has the trace and the tree"
    run: cd /home/learner/lab/sq-t3 && test -s mysql.txt && cat mysql.txt
    expect: |
      ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use
      ERROR 1146 (42S02) at line 1: Table 'learner.nosuchtable' doesn't exist
      the_default_setting	the_trace_offset	the_trace_limit
      enabled=off,one_line=off	-1	1
      note
      two
      the_steps_it_names	the_first_stage	the_second_stage	the_third_stage
      3	["join_preparation"]	["join_optimization"]	["join_execution"]
      EXPLAIN
      -> Rows fetched before execution  (cost=N rows=N)
      EXPLAIN
      -> Aggregate: count(0)  (cost=N rows=N)
          -> Filter: (xt.note like 'o%')  (cost=N rows=N)
              -> Table scan on xt  (cost=N rows=N)
      tables of mine left 0
  - name: "engines.txt has the bytecode and the table"
    run: cd /home/learner/lab/sq-t3 && test -s engines.txt && cat engines.txt
    expect: |
      3
      Error: in prepare, near "selct": syntax error
      Error: in prepare, no such table: nosuchtable
      QUERY PLAN
      `--SEARCH t USING INTEGER PRIMARY KEY (rowid=?)
      Init OpenRead Integer SeekRowid Column ResultRow Halt Transaction Goto0
      +------------+-----------------------------------------+----------------------------+
      | the_engine |           what_shows_the_plan           |       what_it_shows        |
      +------------+-----------------------------------------+----------------------------+
      | postgres   | explain and debug_print_plan            | a tree of plan nodes       |
      | mysql      | explain format=tree and optimizer_trace | a tree and a json trace    |
      | sqlite     | explain query plan and explain          | a search line and bytecode |
      +------------+-----------------------------------------+----------------------------+
```
