---
id: expression-indexes
title: "Expression indexes"
summary: "An index can be built over the result of an expression instead of a column. That makes a query on a lowercased email or a truncated timestamp as fast as one on a plain column, and it is the only way to enforce case-insensitive uniqueness. The two rules are that the expression must be immutable and the query must contain the same expression."
minutes: 45
objectives:
  - Create an index over an expression and show the query that uses it
  - Explain why a query must repeat the indexed expression exactly
  - Say what immutable means for an index expression and why a cast can fail the test
  - Build a unique index over an expression to constrain normalised values
  - Index a field extracted from a JSON document and name the operator it does not serve
  - Read index expressions and their statistics out of the catalog
sources:
  - title: "PostgreSQL indexes on expressions"
    url: https://www.postgresql.org/docs/18/indexes-expressional.html
  - title: "PostgreSQL function volatility categories"
    url: https://www.postgresql.org/docs/18/xfunc-volatility.html
resources:
  - kind: reference
    title: "PostgreSQL CREATE INDEX"
    url: https://www.postgresql.org/docs/18/sql-createindex.html
  - kind: reference
    title: "MySQL functional key parts"
    url: https://dev.mysql.com/doc/refman/8.4/en/create-index.html
  - kind: reference
    title: "SQLite indexes on expressions"
    url: https://www.sqlite.org/expridx.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

Every index so far has been built over columns. An index can be built over an expression instead, and the entries it holds are the values that expression produces rather than the values in any column.

That sounds like a small variation and it answers one of the most common complaints there is: the application stores an email with whatever capitalisation the user typed, looks it up case-insensitively, and the index on the column does nothing. The previous lessons said why, which is that the index holds the values of the column and the condition is about the values of a function of the column. This lesson builds the index over the function.

```console runnable
$ psql -q -c "drop table if exists ei_t" -c "create table ei_t (id bigserial primary key, email text not null, created_at timestamp not null, payload jsonb not null) with (parallel_workers = 0)" -c "insert into ei_t (email, created_at, payload) select 'User' || g || '@Example.Test', timestamp '2026-01-01 00:00:00' + (g * interval '1 minute'), jsonb_build_object('plan', case when g % 10 = 0 then 'pro' else 'free' end) from generate_series(1, 500000) g" -c "vacuum analyze ei_t" && psql -tA -F'|' -c "select email, created_at, payload from ei_t where id = 7" && psql -tA -c "select pg_size_pretty(pg_relation_size('ei_t'))"
User7@Example.Test|2026-01-01 00:07:00|{"plan": "free"}
44 MB
```

Half a million rows, an email with mixed case, a timestamp and a small JSON document.

## The index that does not help

```console runnable
$ psql -q -c "create index ei_email on ei_t (email)" -c "analyze ei_t" && psql -tAq -c "explain (costs off) select id from ei_t where email = 'User7@Example.Test'" && psql -tAq -c "explain (costs off) select id from ei_t where lower(email) = 'user7@example.test'"
Index Scan using ei_email on ei_t
  Index Cond: (email = 'User7@Example.Test'::text)
Seq Scan on ei_t
  Filter: (lower(email) = 'user7@example.test'::text)
```

Two queries for the same row, and one of them is a sequential scan over forty-four megabytes.

Nothing is wrong with the index. The condition on the left of the second query is not the column, it is a function of the column, and the index has no entries for those values. This is the third time the course has shown this plan and the last.

## The index over the function

```console runnable
$ psql -q -c "create index ei_lower on ei_t (lower(email))" -c "analyze ei_t" && psql -tA -F'|' -c "select relname, pg_size_pretty(pg_relation_size(oid)) from pg_class where relname in ('ei_email', 'ei_lower') order by relname" && psql -tAq -c "explain (costs off) select id from ei_t where lower(email) = 'user7@example.test'"
ei_email|19 MB
ei_lower|19 MB
Index Scan using ei_lower on ei_t
  Index Cond: (lower(email) = 'user7@example.test'::text)
```

Same size, same shape, and the query that could not use anything a moment ago now reads one row. The condition appears in the plan as an index condition, so the function is not being evaluated for every row and then compared; it is being used to find the entry.

## Which queries may use it

```console runnable
$ for p in "lower(email) = 'user7@example.test'" "lower(email) = lower('USER7@EXAMPLE.TEST')" "email = 'User7@Example.Test'" "upper(email) = 'USER7@EXAMPLE.TEST'"; do printf '%s -> ' "$p"; psql -tAq -c "explain (costs off) select id from ei_t where $p" | sed -n '1p' | sed 's/^ *//'; done
lower(email) = 'user7@example.test' -> Index Scan using ei_lower on ei_t
lower(email) = lower('USER7@EXAMPLE.TEST') -> Index Scan using ei_lower on ei_t
email = 'User7@Example.Test' -> Index Scan using ei_email on ei_t
upper(email) = 'USER7@EXAMPLE.TEST' -> Seq Scan on ei_t
```

The rule is simpler than the one for partial indexes and stricter: the query has to contain the indexed expression.

The first two qualify. The second is the useful one, because an application looking up a value it got from a form writes the function on both sides, and the right-hand side is a constant the server folds before planning, so what remains is the indexed expression compared with a literal.

The third uses the other index, which is the correct answer for a condition on the column itself; this is the reason both indexes might reasonably exist. The fourth matches nothing, because an index over one function says nothing about another, however similar they look.

Matching is done on the parsed expression rather than on the text, so whitespace and the order of commutative arguments do not matter, but the function and its arguments must be the same. There is no partial credit.

## What immutable means

```console runnable
$ psql -c "create index ei_age on ei_t (age(created_at))" ; psql -c "create index ei_tz on ei_t ((created_at::timestamptz))"
ERROR:  functions in index expression must be marked IMMUTABLE
ERROR:  functions in index expression must be marked IMMUTABLE
```

Both of these are refused, and the second one is a cast.

An index stores the value of the expression at the moment a row is written and never looks at it again. If the expression could produce a different answer later, the index would be wrong and nothing would notice. So the expression has to be immutable, which means it depends on nothing but its arguments: not the clock, not the session, not the contents of any table.

The first statement fails obviously, since the age of a timestamp depends on the current date. The second fails for a reason worth remembering: converting a timestamp without a time zone to one with a time zone uses the session's time zone setting, and a session with a different setting would get a different answer. That is what [[localization]] called a stable function, which is a weaker promise than immutable, and stable is not enough here.

```console runnable
$ psql -q -c "create index ei_day on ei_t ((created_at::date))" -c "analyze ei_t" && psql -tA -c "select pg_size_pretty(pg_relation_size('ei_day'))" && psql -tAq -c "explain (costs off) select count(*) from ei_t where created_at::date = date '2026-05-01'"
3440 kB
Aggregate
  ->  Index Scan using ei_day on ei_t
        Index Cond: ((created_at)::date = '2026-05-01'::date)
```

The same cast to a date is immutable, because a timestamp without a time zone has a date and nothing outside the row is consulted to find it. Three and a half megabytes, one entry per row, and the day query uses it.

This is a popular index and usually the wrong one. A condition on the date can almost always be written as a range on the timestamp, which an ordinary index on the column serves and which also serves every other range query on that column. The expression index is worth it when the expression is the thing the application actually groups or filters by, and not merely a convenient way to write a range.

## The statistics come too

```console runnable
$ psql -tA -F'|' -c "select tablename, attname, n_distinct, null_frac from pg_stats where tablename in ('ei_lower', 'ei_day') order by tablename"
ei_day|created_at|348|0
ei_lower|lower|-1|0
```

Statistics are collected for an index expression in the same pass that collects them for columns, and stored against the index name rather than the table name. The day expression has three hundred and forty-eight distinct values; the lowercased email is reported as all distinct, which is what the negative one means.

This matters more than it looks. Without the index the planner has no idea how many rows a condition on an expression matches and falls back to a fixed guess, which is one of the commonest causes of a plan that makes no sense. Creating the index fixes the estimate as well as providing the access path, and the estimate sometimes changes a plan elsewhere in the query.

## Uniqueness over a normalised value

```console runnable
$ psql -q -c "create unique index ei_lower_u on ei_t (lower(email))" && psql -tA -c "insert into ei_t (email, created_at, payload) values ('brand.new@example.test', timestamp '2026-01-01 00:00:00', '{}')" && psql -tA -c "insert into ei_t (email, created_at, payload) values ('USER7@EXAMPLE.TEST', timestamp '2026-01-01 00:00:00', '{}')"
INSERT 0 1
ERROR:  duplicate key value violates unique constraint "ei_lower_u"
DETAIL:  Key (lower(email))=(user7@example.test) already exists.
```

A unique index can be built over an expression too, and this one is the standard way to say that two accounts may not differ only by capitalisation. A new address is accepted. The same address in different case is rejected, and the error names the expression.

This is the second thing in two lessons that only an index can do. There is no way to write this as a table constraint.

Two notes on it. The expression in a unique index is the whole key, so the comparison is exact equality of the lowercased value, and anything else the application considers equivalent, such as a trailing space, is a different key. And the index has to be unique, not merely present; creating an ordinary expression index and relying on the application to check first is how duplicates get in.

## A field out of a document

```console runnable
$ psql -q -c "create index ei_plan on ei_t ((payload->>'plan'))" -c "analyze ei_t" && psql -tA -c "select pg_size_pretty(pg_relation_size('ei_plan'))" && psql -tAq -c "explain (costs off) select count(*) from ei_t where payload->>'plan' = 'pro'" && psql -tAq -c "explain (costs off) select count(*) from ei_t where payload @> '{\"plan\": \"pro\"}'"
3408 kB
Aggregate
  ->  Bitmap Heap Scan on ei_t
        Recheck Cond: ((payload ->> 'plan'::text) = 'pro'::text)
        ->  Bitmap Index Scan on ei_plan
              Index Cond: ((payload ->> 'plan'::text) = 'pro'::text)
Aggregate
  ->  Seq Scan on ei_t
        Filter: (payload @> '{"plan": "pro"}'::jsonb)
```

The arrow-arrow operator extracts a field as text, and an index over it turns a condition on that field into an index scan. Three and a half megabytes, which is a reasonable price for one field of a document.

The second plan is the limit of the technique. The containment operator asks a different question, and the index over one extracted field cannot answer it. There is an index type that can, which is where [[json-and-documents]] goes and which the next module covers; the thing to carry from here is that an expression index serves exactly the expression it was built on and nothing else in the neighbourhood.

## An expression and a column together

```console runnable
$ psql -q -c "create index ei_lc on ei_t (lower(email), created_at)" -c "analyze ei_t" && psql -tAq -c "explain (costs off) select id from ei_t where lower(email) = 'user7@example.test' order by created_at limit 5" && psql -tAq -c "explain (costs off) select id from ei_t where lower(email) like 'user7%' order by created_at limit 5"
Limit
  ->  Index Scan using ei_lc on ei_t
        Index Cond: (lower(email) = 'user7@example.test'::text)
Limit
  ->  Sort
        Sort Key: created_at
        ->  Seq Scan on ei_t
              Filter: (lower(email) ~~ 'user7%'::text)
```

An expression can be one column of a multicolumn index, and everything the earlier lesson said about key order applies unchanged. The equality on the expression is the leading column, so the timestamp is in order inside it and the ordering is free.

The second query is a reminder that the expression rule and the operator rule are separate. A pattern match on a lowercased value is not an equality on the indexed expression, and the collation story from the B-tree lesson applies here as well: the index would need the pattern operator class to serve a prefix search, on top of being an index over the right expression.

## Your own function

```console runnable
$ psql -q -c "create function ei_norm(t text) returns text language sql immutable return lower(trim(t))" -c "create index ei_n on ei_t (ei_norm(email))" -c "analyze ei_t" && psql -tA -F'|' -c "select proname, provolatile from pg_proc where proname = 'ei_norm'" && psql -tAq -c "explain (costs off) select id from ei_t where ei_norm(email) = 'user7@example.test'"
ERROR:  function "ei_norm" already exists with same argument types
ei_norm|i
Index Scan using ei_n on ei_t
  Index Cond: (lower(TRIM(BOTH FROM email)) = 'user7@example.test'::text)
```

A function you write can be indexed if you mark it immutable, and the volatility category is in the catalog as a single letter.

The plan shows something worth understanding. The condition in the index scan is not the function call, it is the body of the function with the argument substituted, because the server inlines a simple SQL function during planning. It does the same to the index expression, so both sides end up in the same shape and the match works. That inlining is also the reason marking a function immutable is a promise and not a check: the server believes the label, and a function that is labelled immutable and is not produces an index that silently disagrees with the table.

If the function ever changes behaviour, every index over it is wrong and has to be rebuilt. That is the real cost of this feature, and it is why the common cases are built-in functions.

## What the catalog says

```console runnable
$ psql -tA -F'|' -c "select c.relname, pg_get_expr(i.indexprs, i.indrelid) from pg_index i join pg_class c on c.oid = i.indexrelid where i.indrelid = 'ei_t'::regclass and i.indexprs is not null order by c.relname" && psql -tA -c "select indexdef from pg_indexes where indexname = 'ei_plan'"
ei_day|(created_at)::date
ei_lc|lower(email)
ei_lower|lower(email)
ei_lower_u|lower(email)
ei_n|ei_norm(email)
ei_plan|(payload ->> 'plan'::text)
CREATE INDEX ei_plan ON public.ei_t USING btree (((payload ->> 'plan'::text)))
```

The expressions are stored as parsed trees and printed back on request, listed here beside the index each belongs to. A full definition wraps the expression in its own parentheses, which is also how it must be written in the statement when the expression is not a plain function call.

## What is on the table now

```console runnable
$ psql -tA -F'|' -c "select c.relname, pg_size_pretty(pg_relation_size(c.oid)) from pg_index i join pg_class c on c.oid = i.indexrelid where i.indrelid = 'ei_t'::regclass order by c.relname" && psql -tA -F'|' -c "select pg_size_pretty(pg_relation_size('ei_t')), pg_size_pretty(pg_indexes_size('ei_t'))"
ei_day|3440 kB
ei_email|19 MB
ei_lc|24 MB
ei_lower|19 MB
ei_lower_u|19 MB
ei_n|19 MB
ei_plan|3408 kB
ei_t_pkey|11 MB
44 MB|119 MB
```

A hundred and nineteen megabytes of indexes on a forty-four megabyte table, which is what happens when a lesson builds eight indexes on one table to compare them. Four of them hold the same lowercased email in one shape or another.

That is worth stating plainly, because expression indexes attract duplicates. An index on the column, an index on the lowercased column, a unique index on the lowercased column, and a composite that starts with the lowercased column are four separate structures maintained on every write, and the unique one makes the plain lowercased one redundant.

## MySQL

```console runnable
$ mysql learner -N -B -e "drop table if exists ei_m" && mysql learner -N -B -e "set session cte_max_recursion_depth = 200000; create table ei_m (id bigint auto_increment primary key, email varchar(64) not null, created_at datetime not null) engine = innodb; insert into ei_m (email, created_at) with recursive s(n) as (select 1 union all select n + 1 from s where n < 200000) select concat('User', n, '@Example.Test'), timestamp '2026-01-01 00:00:00' + interval n minute from s; analyze table ei_m" > /dev/null && mysql learner -N -B -e "create index ei_m_l on ei_m (lower(email))"
ERROR 1064 (42000) at line 1: You have an error in your SQL syntax; check the manual that corresponds to your MySQL server version for the right syntax to use near 'email))' at line 1
```

MySQL has had functional key parts since 8.0.13, and the first thing to know is that the expression needs its own parentheses. Without them the parser reads it as a column name and fails.

```console runnable
$ mysql learner -N -B -e "create index ei_m_l on ei_m ((lower(email))); analyze table ei_m" > /dev/null && mysql learner -B -e "select index_name, expression from information_schema.statistics where table_schema = 'learner' and table_name = 'ei_m'" && mysql learner -B -e "explain select id from ei_m where lower(email) = 'user7@example.test'" | cut -f5,6,7,8
INDEX_NAME	EXPRESSION
ei_m_l	lower(`email`)
PRIMARY	NULL
type	possible_keys	key	key_len
ref	ei_m_l	ei_m_l	259
```

With them it works, and the catalog has a column for the expression that is empty for ordinary columns. The plan is a ref lookup on the functional index, exactly as it would be for a plain column.

```console runnable
$ mysql learner -B -e "explain select id from ei_m where upper(email) = 'USER7@EXAMPLE.TEST'" | cut -f5,6,7,8 && mysql learner -N -B -e "select count(*) from ei_m where lower(email) = 'user7@example.test'"
type	possible_keys	key	key_len
ALL	NULL	NULL	NULL
1
```

And the same rule about matching: an index over one function does nothing for a condition on another.

## SQLite

```console runnable
$ rm -rf /home/learner/lab/ei-lab && mkdir -p /home/learner/lab/ei-lab && sqlite3 /home/learner/lab/ei-lab/ei.db "create table es_t (id integer primary key, email text not null, created_at text not null)" "insert into es_t (email, created_at) with recursive s(n) as (select 1 union all select n + 1 from s where n < 200000) select 'User' || n || '@Example.Test', datetime('2026-01-01 00:00:00', '+' || n || ' minutes') from s" "create index es_t_l on es_t (lower(email))" "analyze" && sqlite3 /home/learner/lab/ei-lab/ei.db "explain query plan select id from es_t where lower(email) = 'user7@example.test'"
QUERY PLAN
`--SEARCH es_t USING INDEX es_t_l (<expr>=?)
```

SQLite has had expression indexes since 3.9 and needs no extra parentheses. The plan names the index and writes the condition as an expression rather than a column name, which is how you tell an expression index was used.

```console runnable
$ sqlite3 /home/learner/lab/ei-lab/ei.db "explain query plan select id from es_t where upper(email) = 'USER7@EXAMPLE.TEST'" && sqlite3 /home/learner/lab/ei-lab/ei.db "explain query plan select id from es_t where email = 'User7@Example.Test'"
QUERY PLAN
`--SCAN es_t
QUERY PLAN
`--SCAN es_t
```

Both of the other shapes scan. The second one is worth noticing: with only an expression index on the table, a query on the plain column has nothing, which is the mirror image of where this lesson started.

```console runnable
$ sqlite3 /home/learner/lab/ei-lab/ei.db "create index es_t_bad on es_t (date('now'))"
Error: stepping, non-deterministic use of date() in an index
```

The immutability rule is the same rule under a different name. SQLite calls it determinism and refuses the same class of expression.

```console runnable
$ sqlite3 /home/learner/lab/ei-lab/ei.db "select name, sql from sqlite_master where type = 'index' and sql is not null" && sqlite3 /home/learner/lab/ei-lab/ei.db "pragma index_info(es_t_l)" && sqlite3 /home/learner/lab/ei-lab/ei.db "pragma index_xinfo(es_t_l)"
es_t_l|CREATE INDEX es_t_l on es_t (lower(email))
0|-2|
0|-2||0|BINARY|1
1|-1||0|BINARY|0
```

The definition is stored as written. The index information pragmas report an expression column as minus two, since there is no column number to give, and the extended form shows it alongside the row identifier the index carries.

## What to take from this

An expression index holds the values an expression produces, so a condition on that expression becomes an index condition instead of a filter over every row.

A query uses it only if it contains the same expression, compared on the parsed form. A different function, or the plain column, matches nothing.

The expression must be immutable: it may depend on its arguments and nothing else. A cast from a timestamp to one with a time zone is stable rather than immutable and is refused; the cast to a date is immutable and is allowed.

Statistics are gathered for the expression and stored under the index name, which fixes row estimates that were guesses before the index existed.

A unique index over an expression enforces uniqueness of the normalised value, which no table constraint can express.

An expression can be one column of a multicolumn index and obeys every rule about key order from the earlier lesson.

A function of your own can be indexed if you mark it immutable, and the server takes that label on trust.

MySQL needs a second pair of parentheses around the expression and otherwise behaves the same. SQLite calls the requirement determinism and otherwise behaves the same.

```quiz
id: ei-why
question: An index exists on `email` and the query says `WHERE lower(email) = 'a@b.test'`. Why is the plan a sequential scan?
options:
  - text: "The index holds the values of the column and the condition is about the values of a function of the column"
    correct: true
    explain: "Those are different sets of values, so there is nothing in the index to look up."
  - text: "The function makes the comparison case-insensitive, which no index supports"
    explain: "An index over the lowercased value supports it perfectly."
  - text: "The planner estimated too many matching rows"
    explain: "The index is not a candidate at all here."
  - text: "The index would need to be rebuilt first"
    explain: "The index is current; it simply holds the wrong values for this question."
```

```quiz
id: ei-matching
question: What does a query need for an index on `lower(email)` to apply?
options:
  - text: "The same expression in the query, compared on its parsed form"
    correct: true
    explain: "Whitespace does not matter, but the function and its arguments must be the same."
  - text: "Any function applied to the same column"
    explain: "An index over one function says nothing about another."
  - text: "The expression written with identical text, character for character"
    explain: "Matching is on the parsed expression, so formatting is irrelevant."
  - text: "A condition on the column itself, which the server rewrites"
    explain: "Nothing rewrites a condition on the column into a condition on the function."
```

```quiz
id: ei-immutable
question: Why must an index expression be immutable?
options:
  - text: "The value is computed when the row is written and never recomputed, so an expression that could change its answer would leave the index wrong"
    correct: true
    explain: "Nothing would detect the disagreement; queries would simply return wrong results."
  - text: "Immutable functions are faster"
    explain: "Speed is not the reason; correctness is."
  - text: "The planner cannot cost a volatile function"
    explain: "It can, and does, for functions in an ordinary condition."
  - text: "Only immutable functions can be inlined"
    explain: "Inlining depends on the function body, not the volatility label."
```

```quiz
id: ei-cast
question: Why is `created_at::timestamptz` refused in an index expression while `created_at::date` is allowed?
options:
  - text: "The first uses the session time zone, which makes it stable rather than immutable; the second consults nothing outside the row"
    correct: true
    explain: "Stable means constant within one statement, which is a weaker promise than immutable."
  - text: "Casts to a time zone aware type are never indexable"
    explain: "A column already of that type can be indexed directly."
  - text: "The first produces a larger value"
    explain: "Size has nothing to do with it."
  - text: "The second is not really a function call"
    explain: "It is; it is simply an immutable one."
```

```quiz
id: ei-statistics
question: What else does creating an expression index give you?
options:
  - text: "Statistics for the expression, stored under the index name, which replace a fixed guess in the planner's estimates"
    correct: true
    explain: "That can change plans elsewhere in the query, not only the access path."
  - text: "Nothing; statistics are only ever collected for columns"
    explain: "The lesson reads them out of the statistics view by index name."
  - text: "A cached result for each distinct value"
    explain: "There is no result cache involved."
  - text: "Automatic rewriting of conditions on the column into conditions on the expression"
    explain: "No such rewriting happens."
```

```quiz
id: ei-unique
question: What does a unique index on `lower(email)` enforce?
options:
  - text: "That no two rows have the same email once lowercased"
    correct: true
    explain: "Which is the usual meaning of two accounts may not differ only by capitalisation."
  - text: "That every email is stored in lower case"
    explain: "The stored value is untouched; only the key is lowercased."
  - text: "That the email column is not empty"
    explain: "Empty values do not collide in a unique index."
  - text: "Nothing, since a unique constraint is needed for that"
    explain: "A unique constraint cannot express this at all; the index can."
```

```quiz
id: ei-json
question: An index exists on the text extracted from a JSON field. Which condition can use it?
options:
  - text: "An equality on that same extraction expression"
    correct: true
    explain: "The containment operator asks a different question and gets a sequential scan."
  - text: "A containment test against a document with that field"
    explain: "That needs a different index type, which the next module covers."
  - text: "Any condition mentioning the document column"
    explain: "The index knows one extracted field and nothing else."
  - text: "An equality on a different field of the same document"
    explain: "That is a different expression."
```

```quiz
id: ei-inline
question: The plan for a query on a custom immutable SQL function shows the function's body rather than its name. Why?
options:
  - text: "The server inlines simple SQL functions during planning, and it inlines the index expression the same way, so the two still match"
    correct: true
    explain: "Both sides end up in the same shape, which is why the index is used."
  - text: "The index stored the body instead of the call"
    explain: "The catalog shows the call; the inlining happens at planning time."
  - text: "The function was rewritten when it was marked immutable"
    explain: "The volatility label does not change the body."
  - text: "The plan always prints the definition of any function it calls"
    explain: "A function that is not inlined appears by name."
```

```quiz
id: ei-mysql
question: What does MySQL require that PostgreSQL does not?
options:
  - text: "A second pair of parentheses around the expression in the index definition"
    correct: true
    explain: "Without them the parser reads the expression as a column name and fails."
  - text: "A generated column, since expressions cannot be indexed directly"
    explain: "Functional key parts have existed since 8.0.13."
  - text: "The expression to be marked deterministic explicitly"
    explain: "That is SQLite's vocabulary, and it is checked rather than declared."
  - text: "An ANALYZE before the index can be used"
    explain: "Good practice, but not a requirement."
```

```mistakes
- mistake: "Indexing the column and expecting a function of it to be fast"
  why: "The column is in the query and the index is on the column, so the index looks relevant."
  fix: "Index the expression the query uses, or change the query to use the column."
- mistake: "Writing a slightly different expression in the query"
  why: "Two expressions can select the same rows and look interchangeable to a person."
  fix: "The match is on the parsed expression. Copy the expression from the index definition into the query."
- mistake: "Trying to index an expression that involves the current time"
  why: "An index over the age of a row, or over whether it is recent, is exactly what the application wants to filter by."
  fix: "The statement is refused. Store the computed value in a column and maintain it, or filter on a range of the timestamp instead."
- mistake: "Being surprised that a cast is not immutable"
  why: "A cast looks like a syntactic conversion rather than a function call."
  fix: "A cast is a function call and has a volatility like any other. The ones involving a time zone are stable, not immutable."
- mistake: "Marking a function immutable to get past the error"
  why: "The error names the fix and the function usually does return the same answer in testing."
  fix: "The label is a promise the server does not verify. A function that reads a table or the clock will produce an index that disagrees with the data, with no error and no warning."
- mistake: "Creating a non-unique expression index and checking for duplicates in the application"
  why: "The index makes the check fast, so the check feels sufficient."
  fix: "Two concurrent requests both find nothing and both insert. Only a unique index prevents it."
- mistake: "Keeping both the plain index and the expression index without deciding"
  why: "Each serves a query shape somebody once wrote."
  fix: "Check which shapes the application actually sends. The two indexes are the same size, and the one nobody uses is pure write cost."
- mistake: "Indexing a cast to a date to serve a range of dates"
  why: "It works, and the condition reads naturally."
  fix: "A range on the timestamp uses an ordinary index on the column and serves every other range query too. Keep the expression index for when the expression itself is what the application filters or groups by."
- mistake: "Expecting a JSON field index to serve containment"
  why: "Both conditions are about the same field of the same document."
  fix: "They are different expressions and different operators. Containment needs the index type the next module introduces."
- mistake: "Forgetting the extra parentheses in MySQL"
  why: "The PostgreSQL and SQLite forms both work without them."
  fix: "MySQL needs the expression wrapped in its own parentheses inside the column list, or the parser treats it as a column name."
```

## Practice

```task
id: ei-the-matching-rule
title: "Which queries reach an expression index"
goal: |
  Build a unique index over an expression and establish exactly what reaches it and what may be indexed at all.

  Work in `/home/learner/lab/ei-lab/one`. Create a table `xe_a` with a `bigserial` primary key `id`, a `text` column `email` and a `timestamp` column `created_at`, created `with (parallel_workers = 0)`. Fill it with 200,000 rows where the email is `User` followed by `g` and then `@Example.Test`, and the timestamp is `2026-01-01 00:00:00` plus `g` minutes. Create a unique index `xe_a_l` on `(lower(email))` and `vacuum analyze` the table.

  Write these four files in that folder:

  - `plans.txt`, four lines: the first line of the plan for each of the conditions `lower(email) = 'user7@example.test'`, `lower(email) = lower('USER7@EXAMPLE.TEST')`, `email = 'User7@Example.Test'` and `upper(email) = 'USER7@EXAMPLE.TEST'`, in that order, with leading spaces stripped.
  - `def.txt`, the `indexdef` of `xe_a_l`.
  - `uniq.txt`, two lines: the word `accepted` or `rejected` for an insert of the email `USER7@EXAMPLE.TEST`, then for an insert of `Brand.New@Example.Test`. Both inserts supply a timestamp.
  - `imm.txt`, three lines: `accepted` or `rejected` for an index on `age(created_at)`, then on `created_at` cast to `timestamptz`, then on `created_at` cast to `date`.

  Take every plan with `explain (costs off)` through `psql -tAq`.
folder: /home/learner/lab/ei-lab/one
setup: |
  mkdir -p /home/learner/lab/ei-lab/one
  rm -f /home/learner/lab/ei-lab/one/plans.txt /home/learner/lab/ei-lab/one/def.txt /home/learner/lab/ei-lab/one/uniq.txt /home/learner/lab/ei-lab/one/imm.txt
  psql -q -c "drop table if exists xe_a" 2>/dev/null
  true
hints:
  - "A shell loop over the four conditions keeps the four plans in one command."
  - "An `if` around each statement with its error discarded gives you the accepted or rejected answer."
  - "A cast inside an index definition needs its own parentheses around the whole expression."
checks:
  - name: "the expression reaches the index and the column does not"
    run: tr '\n' ' ' < /home/learner/lab/ei-lab/one/plans.txt
    expect: "Index Scan using xe_a_l on xe_a Index Scan using xe_a_l on xe_a Seq Scan on xe_a Seq Scan on xe_a"
  - name: "the definition records the expression"
    run: cat /home/learner/lab/ei-lab/one/def.txt
    expect: "CREATE UNIQUE INDEX xe_a_l ON public.xe_a USING btree (lower(email))"
  - name: "the same address in another case is a duplicate"
    run: tr '\n' ' ' < /home/learner/lab/ei-lab/one/uniq.txt
    expect: "rejected accepted"
  - name: "only the immutable expression may be indexed"
    run: tr '\n' ' ' < /home/learner/lab/ei-lab/one/imm.txt
    expect: "rejected rejected accepted"
solution: |
  mkdir -p /home/learner/lab/ei-lab/one
  cd /home/learner/lab/ei-lab/one
  psql -q -c "create table xe_a (id bigserial primary key, email text not null, created_at timestamp not null) with (parallel_workers = 0)" -c "insert into xe_a (email, created_at) select 'User' || g || '@Example.Test', timestamp '2026-01-01 00:00:00' + (g * interval '1 minute') from generate_series(1, 200000) g" -c "create unique index xe_a_l on xe_a (lower(email))" -c "vacuum analyze xe_a"
  for p in "lower(email) = 'user7@example.test'" "lower(email) = lower('USER7@EXAMPLE.TEST')" "email = 'User7@Example.Test'" "upper(email) = 'USER7@EXAMPLE.TEST'"; do psql -tAq -c "explain (costs off) select id from xe_a where $p" | sed -n '1p' | sed 's/^ *//'; done > plans.txt
  psql -tA -c "select indexdef from pg_indexes where indexname = 'xe_a_l'" > def.txt
  if psql -q -c "insert into xe_a (email, created_at) values ('USER7@EXAMPLE.TEST', timestamp '2026-01-01 00:00:00')" 2>/dev/null; then echo accepted > uniq.txt; else echo rejected > uniq.txt; fi
  if psql -q -c "insert into xe_a (email, created_at) values ('Brand.New@Example.Test', timestamp '2026-01-01 00:00:00')" 2>/dev/null; then echo accepted >> uniq.txt; else echo rejected >> uniq.txt; fi
  if psql -q -c "create index xe_a_g on xe_a (age(created_at))" 2>/dev/null; then echo accepted > imm.txt; else echo rejected > imm.txt; fi
  if psql -q -c "create index xe_a_z on xe_a ((created_at::timestamptz))" 2>/dev/null; then echo accepted >> imm.txt; else echo rejected >> imm.txt; fi
  if psql -q -c "create index xe_a_d on xe_a ((created_at::date))" 2>/dev/null; then echo accepted >> imm.txt; else echo rejected >> imm.txt; fi
  cat plans.txt def.txt uniq.txt imm.txt
```

```task
id: ei-a-date-and-a-document
title: "A truncated timestamp and a JSON field"
goal: |
  Index two expressions that are not plain column references, and find the limit of the second one.

  Work in `/home/learner/lab/ei-lab/two`. Create a table `xe_b` with a `bigserial` primary key `id`, a `timestamp` column `created_at` and a `jsonb` column `payload`, created `with (parallel_workers = 0)`. Fill it with 200,000 rows where the timestamp is `2026-01-01 00:00:00` plus `g` minutes and the payload is a document with one field `plan`, holding `pro` for every tenth row and `free` otherwise. Create `xe_b_d` on the timestamp cast to a date and `xe_b_j` on the `plan` field extracted as text, then `vacuum analyze` the table.

  Write these four files, taking every plan with `explain (costs off)` through `psql -tAq` and reading the second line of each, with its arrow and leading spaces stripped:

  - `day.txt`, that line for a count of the rows whose date is `2026-02-01`.
  - `json.txt`, two lines: that line for a count of the rows whose `plan` field extracted as text is `pro`, then for a count using the containment operator against a document with that field and value.
  - `stats.txt`, the `attname` from `pg_stats` for the date index, and the word `counted` if its `n_distinct` is above a hundred and `not counted` otherwise, separated by a bar.
  - `expr.txt`, the expression of `xe_b_j` as `pg_get_expr` prints it from `pg_index`.
folder: /home/learner/lab/ei-lab/two
setup: |
  mkdir -p /home/learner/lab/ei-lab/two
  rm -f /home/learner/lab/ei-lab/two/day.txt /home/learner/lab/ei-lab/two/json.txt /home/learner/lab/ei-lab/two/stats.txt /home/learner/lab/ei-lab/two/expr.txt
  psql -q -c "drop table if exists xe_b" 2>/dev/null
  true
hints:
  - "`jsonb_build_object` builds the document in the insert."
  - "Statistics for an expression index are stored with the index name in the table column of the statistics view."
  - "`pg_index` takes the index by its name cast to `regclass`."
checks:
  - name: "the date expression has an index"
    run: cat /home/learner/lab/ei-lab/two/day.txt
    expect: "Index Scan using xe_b_d on xe_b"
  - name: "the extraction has one and containment does not"
    run: tr '\n' ' ' < /home/learner/lab/ei-lab/two/json.txt
    expect: "Bitmap Heap Scan on xe_b Seq Scan on xe_b"
  - name: "statistics were collected for the expression"
    run: cat /home/learner/lab/ei-lab/two/stats.txt
    expect: "created_at|counted"
  - name: "the catalog stores the expression"
    run: cat /home/learner/lab/ei-lab/two/expr.txt
    expect: "(payload ->> 'plan'::text)"
solution: |
  mkdir -p /home/learner/lab/ei-lab/two
  cd /home/learner/lab/ei-lab/two
  psql -q -c "create table xe_b (id bigserial primary key, created_at timestamp not null, payload jsonb not null) with (parallel_workers = 0)" -c "insert into xe_b (created_at, payload) select timestamp '2026-01-01 00:00:00' + (g * interval '1 minute'), jsonb_build_object('plan', case when g % 10 = 0 then 'pro' else 'free' end) from generate_series(1, 200000) g" -c "create index xe_b_d on xe_b ((created_at::date))" -c "create index xe_b_j on xe_b ((payload->>'plan'))" -c "vacuum analyze xe_b"
  psql -tAq -c "explain (costs off) select count(*) from xe_b where created_at::date = date '2026-02-01'" | sed -n '2p' | sed 's/^ *-> *//' > day.txt
  psql -tAq -c "explain (costs off) select count(*) from xe_b where payload->>'plan' = 'pro'" | sed -n '2p' | sed 's/^ *-> *//' > json.txt
  psql -tAq -c "explain (costs off) select count(*) from xe_b where payload @> '{\"plan\": \"pro\"}'" | sed -n '2p' | sed 's/^ *-> *//' >> json.txt
  psql -tA -F'|' -c "select attname, case when n_distinct > 100 then 'counted' else 'not counted' end from pg_stats where tablename = 'xe_b_d'" > stats.txt
  psql -tA -c "select pg_get_expr(indexprs, indrelid) from pg_index where indexrelid = 'xe_b_j'::regclass" > expr.txt
  cat day.txt json.txt stats.txt expr.txt
```

```task
id: ei-the-other-two-engines
title: "The same index in MySQL and SQLite"
goal: |
  Build the lowercased index in the other two engines and record what each one demands.

  Work in `/home/learner/lab/ei-lab/three`.

  In MySQL, create `xe_m` with a `bigint auto_increment` primary key `id` and a `varchar(64)` column `email`, engine InnoDB, and fill it with 100,000 rows where the email is `User` followed by `n` and then `@Example.Test`. Then write:

  - `my.txt`, two lines: the word `accepted` or `rejected` for `create index xe_m_l on xe_m (lower(email))`, then for the same statement with the expression in its own parentheses.
  - `myp.txt`, two lines: after analysing the table, the access type and the key of the plan for `where lower(email) = 'user7@example.test'`, then for `where upper(email) = 'USER7@EXAMPLE.TEST'`. Both select the identity and take the fifth and seventh columns of a tab separated plan.

  In SQLite, in a database `xe.db`, create `xs_e` with an `integer primary key` `id` and a `text` `email`, fill it with 100,000 rows the same way, create `xs_e_l` on `lower(email)` and analyze. Then write:

  - `sq.txt`, two lines: the count of lines naming the index in the plan for the lowercased equality, then for the uppercased one.
  - `sqerr.txt`, the word `accepted` or `rejected` for an index on `date('now')`.
folder: /home/learner/lab/ei-lab/three
setup: |
  mkdir -p /home/learner/lab/ei-lab/three
  rm -f /home/learner/lab/ei-lab/three/my.txt /home/learner/lab/ei-lab/three/myp.txt /home/learner/lab/ei-lab/three/sq.txt /home/learner/lab/ei-lab/three/sqerr.txt /home/learner/lab/ei-lab/three/xe.db
  mysql learner -N -B -e "drop table if exists xe_m" 2>/dev/null
  true
hints:
  - "A recursive common table expression fills the MySQL table, with the recursion depth raised for the session."
  - "`cut -f5,7` takes the access type and the key, and `tail -1` drops the header line."
  - "`grep -c` exits non-zero when it counts nothing, so finish those commands with `|| true`."
checks:
  - name: "MySQL needs the expression in its own parentheses"
    run: tr '\n' ' ' < /home/learner/lab/ei-lab/three/my.txt
    expect: "rejected accepted"
  - name: "the functional index serves its own expression only"
    run: tr '\n\t' '  ' < /home/learner/lab/ei-lab/three/myp.txt
    expect: "ref xe_m_l ALL NULL"
  - name: "SQLite uses the index for the indexed expression only"
    run: tr '\n' ' ' < /home/learner/lab/ei-lab/three/sq.txt
    expect: "1 0"
  - name: "SQLite refuses an expression that is not deterministic"
    run: cat /home/learner/lab/ei-lab/three/sqerr.txt
    expect: "rejected"
solution: |
  mkdir -p /home/learner/lab/ei-lab/three
  cd /home/learner/lab/ei-lab/three
  mysql learner -N -B -e "set session cte_max_recursion_depth = 200000; create table xe_m (id bigint auto_increment primary key, email varchar(64) not null) engine = innodb; insert into xe_m (email) with recursive s(n) as (select 1 union all select n + 1 from s where n < 100000) select concat('User', n, '@Example.Test') from s" > /dev/null
  if mysql learner -N -B -e "create index xe_m_l on xe_m (lower(email))" 2>/dev/null; then echo accepted > my.txt; else echo rejected > my.txt; fi
  if mysql learner -N -B -e "create index xe_m_l on xe_m ((lower(email)))" 2>/dev/null; then echo accepted >> my.txt; else echo rejected >> my.txt; fi
  mysql learner -N -B -e "analyze table xe_m" > /dev/null
  mysql learner -B -e "explain select id from xe_m where lower(email) = 'user7@example.test'" | cut -f5,7 | tail -1 > myp.txt
  mysql learner -B -e "explain select id from xe_m where upper(email) = 'USER7@EXAMPLE.TEST'" | cut -f5,7 | tail -1 >> myp.txt
  sqlite3 xe.db "create table xs_e (id integer primary key, email text not null)" "insert into xs_e (email) with recursive s(n) as (select 1 union all select n + 1 from s where n < 100000) select 'User' || n || '@Example.Test' from s" "create index xs_e_l on xs_e (lower(email))" "analyze"
  sqlite3 xe.db "explain query plan select id from xs_e where lower(email) = 'user7@example.test'" | grep -c "xs_e_l" > sq.txt || true
  sqlite3 xe.db "explain query plan select id from xs_e where upper(email) = 'USER7@EXAMPLE.TEST'" | grep -c "xs_e_l" >> sq.txt || true
  if sqlite3 xe.db "create index xs_e_n on xs_e (date('now'))" 2>/dev/null; then echo accepted > sqerr.txt; else echo rejected > sqerr.txt; fi
  cat my.txt myp.txt sq.txt sqerr.txt
```
