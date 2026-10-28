---
id: sargable-predicates
title: "Sargable predicates"
summary: "A condition the index can answer is one where the column stands alone on one side. Wrap it in a function, a cast or a piece of arithmetic and the index is unreachable, whatever it says in the plan. This is the shape of the rewrite, for every way there is of hiding a column, and what to do in the two cases where there is no rewrite."
minutes: 45
objectives:
  - Tell an index condition from a filter and say which one your predicate produced
  - Rewrite a function, a cast and an arithmetic predicate into sargable form
  - Build an expression index when the predicate cannot be rewritten
  - Say why a prefix pattern needs a different operator class in most collations
  - Recognise the predicates that cannot be made sargable at all
  - Explain what MySQL and SQLite do with the same predicates
---

The word is ugly and the idea is simple. A predicate is sargable when the planner can hand it to an index as a search argument, and it can do that only when the indexed column stands alone on one side of the operator. The moment you wrap the column in anything, the index on it is unreachable, because the index stores values of the column and your condition is about values of something else.

The previous module gave you the tool to see this: an index condition narrows the index walk, a filter is applied to rows that have already been produced. Everything in this lesson is one of those two lines in a plan, and the job is to move your predicate from the second to the first.

There are three ways out, in order of preference. Rewrite the predicate so the column stands alone. Index the expression instead of the column. Or accept the scan, which is the right answer twice in this lesson. The index machinery is from [[indexes]] and [[the-other-index-types]], the casts are from [[type-conversion]], and the collation trap near the end is from [[localization]].

## The table

Two hundred thousand rows, four columns worth indexing, and an index on each of them. Nothing in this lesson needs more than one table.

```console runnable
$ psql -q -c "set client_min_messages = warning" -c "drop table if exists sp_t" -c "create table sp_t (id bigint generated always as identity primary key, email text not null, created_at timestamptz not null, amount numeric(10,2) not null, tag int) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into sp_t (email, created_at, amount, tag) select 'User' || g || '@Example.com', timestamptz '2024-01-01 00:00:00+00' + (g || ' minutes')::interval, ((g % 10000) + 1)::numeric / 100, case when g % 100 = 0 then null else (g % 50) + 1 end from generate_series(1, 200000) g" -c "create index sp_t_email on sp_t (email)" -c "create index sp_t_created on sp_t (created_at)" -c "create index sp_t_amount on sp_t (amount)" -c "create index sp_t_tag on sp_t (tag)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) sp_t" -c "select pg_prewarm('sp_t'), pg_prewarm('sp_t_email'), pg_prewarm('sp_t_created'), pg_prewarm('sp_t_amount'), pg_prewarm('sp_t_tag')" > /dev/null && psql -tAq -c "select 'rows ' || count(*) || ', pages ' || (pg_relation_size('sp_t') / 8192) || ', nulls in tag ' || count(*) filter (where tag is null) from sp_t"
rows 200000, pages 2062, nulls in tag 2000
```

Two thousand of the tag values are null, which matters in one section. Every index is prewarmed and the statistics were collected at a target of ten thousand, so no estimate in the lesson is a sample.

## One question, two ways

The same row, asked for twice. First with the column on its own.

```console runnable
$ psql -tAq -c "explain (analyze, buffers, timing off, summary off) select id from sp_t where email = 'User42@Example.com'" | sed '/^Planning/,$d'
Index Scan using sp_t_email on sp_t  (cost=0.42..8.44 rows=1 width=8) (actual rows=1.00 loops=1)
  Index Cond: (email = 'User42@Example.com'::text)
  Index Searches: 1
  Buffers: shared hit=4
```

Four buffers, which is three index pages and the one table page the row is on. That is what an index is for.

Now the same row, found by the case-insensitive form of the same question.

```console runnable
$ psql -tAq -c "explain (analyze, buffers, timing off, summary off) select id from sp_t where lower(email) = 'user42@example.com'" | sed '/^Planning/,$d'
Seq Scan on sp_t  (cost=0.00..5062.00 rows=1000 width=8) (actual rows=1.00 loops=1)
  Filter: (lower(email) = 'user42@example.com'::text)
  Rows Removed by Filter: 199999
  Buffers: shared hit=2062
```

The condition is in a filter rather than an index condition, the scan read all two thousand and sixty-two pages of the table, and the line that says it threw away a hundred and ninety-nine thousand nine hundred and ninety-nine rows is the whole lesson in one number. The index on the email column is still there, is still perfectly healthy, and cannot answer this question, because it holds the values of the column and the question is about the values of a function of the column.

## The expression index

The predicate cannot be rewritten here, because the whole point of it is that it is case insensitive. So index the expression.

```console runnable
$ psql -q -c "create index sp_t_lower on sp_t (lower(email))" -c "select pg_prewarm('sp_t_lower')" > /dev/null && psql -tAq -c "explain (analyze, buffers, timing off, summary off) select id from sp_t where lower(email) = 'user42@example.com'" | sed '/^Planning/,$d'
Bitmap Heap Scan on sp_t  (cost=28.17..1754.23 rows=1000 width=8) (actual rows=1.00 loops=1)
  Recheck Cond: (lower(email) = 'user42@example.com'::text)
  Heap Blocks: exact=1
  Buffers: shared hit=4
  ->  Bitmap Index Scan on sp_t_lower  (cost=0.00..27.92 rows=1000 width=0) (actual rows=1.00 loops=1)
        Index Cond: (lower(email) = 'user42@example.com'::text)
        Index Searches: 1
        Buffers: shared hit=3
```

The expression is now what is indexed, so the condition reaches it, and the same query that touched two thousand and sixty-two pages now touches four. The estimate of a thousand rows is wrong in both plans and does not matter: this is the estimate from the previous module's lesson on function calls, and an expression index fixes the access path whether or not it fixes the estimate.

The cost of an expression index is that the expression is evaluated on every insert and every update of the column, and that the index is only usable by a condition that matches the expression exactly. An index on the lower of the column does nothing for a condition on the upper of it.

## A cast on the column

A cast is a function with nicer syntax, so it behaves exactly the same way. Here is the same identity looked up twice, once with the column cast to text and once not.

```console runnable
$ psql -tAq -c "explain (costs off) select id from sp_t where id::text = '42'" -c "explain (costs off) select id from sp_t where id = 42"
Seq Scan on sp_t
  Filter: ((id)::text = '42'::text)
Index Only Scan using sp_t_pkey on sp_t
  Index Cond: (id = 42)
```

The first plan has the cast in the filter and reads the table. The second is an index scan on the primary key. Nothing about the data changed, only which side of the comparison the conversion happened on.

This one usually arrives from an application layer that sends every parameter as a string. The fix is not in the database, and the plan is how you find out that is where to look.

## A date that is not a date

The commonest version of the cast problem in real code, because it reads so naturally.

```console runnable
$ psql -tAq -c "explain (costs off) select count(*) from sp_t where created_at::date = date '2024-03-01'" -c "explain (costs off) select count(*) from sp_t where created_at >= timestamptz '2024-03-01 00:00:00+00' and created_at < timestamptz '2024-03-02 00:00:00+00'"
Aggregate
  ->  Seq Scan on sp_t
        Filter: ((created_at)::date = '2024-03-01'::date)
Aggregate
  ->  Index Only Scan using sp_t_created on sp_t
        Index Cond: ((created_at >= '2024-03-01 00:00:00+00'::timestamp with time zone) AND (created_at < '2024-03-02 00:00:00+00'::timestamp with time zone))
```

Casting a timestamp to a date is an expression over the column, so the first plan scans. The second asks the same question as a half-open range, with the column alone on the left of both comparisons, and gets an index-only scan with both bounds as the index condition.

Half-open is the right shape for this rewrite: greater than or equal to the start of the day, strictly less than the start of the next day. A closed range up to the end of the day has to pick a last instant, and whichever one you pick is wrong for some precision.

## Pulling a part out of a date

The same thing in another costume.

```console runnable
$ psql -tAq -c "explain (costs off) select count(*) from sp_t where extract(month from created_at) = 3"
Aggregate
  ->  Seq Scan on sp_t
        Filter: (EXTRACT(month FROM created_at) = '3'::numeric)
```

Extracting the month gives you a number, which is not what the index holds, so the condition is a filter over every row. This one has no single-range rewrite, because the months of different years are not next to each other in the index. What it has is a rewrite per year, as a range or a list of ranges, or an expression index on the extracted part if the query is common enough to deserve one.

## Arithmetic on the column

Multiplication is a function too.

```console runnable
$ psql -tAq -c "explain (costs off) select count(*) from sp_t where amount * 2 > 199.98" -c "explain (costs off) select count(*) from sp_t where amount > 99.99"
Aggregate
  ->  Seq Scan on sp_t
        Filter: ((amount * '2'::numeric) > 199.98)
Aggregate
  ->  Index Only Scan using sp_t_amount on sp_t
        Index Cond: (amount > 99.99)
```

The first plan multiplies the column by two for every row of the table. The second divides the constant by two instead and gets an index-only scan. Moving the arithmetic to the constant side is the cheapest rewrite in this lesson and the easiest to miss, because the two conditions look equally innocent.

## The index that does nothing

Now the case that teaches the most, because the index is in the plan and is useless anyway.

```console runnable
$ psql -tAq -c "explain (costs off) select count(*) from sp_t where coalesce(tag, 0) = 0" -c "explain (costs off) select count(*) from sp_t where tag = 0 or tag is null"
Aggregate
  ->  Index Only Scan using sp_t_tag on sp_t
        Filter: (COALESCE(tag, 0) = 0)
Aggregate
  ->  Bitmap Heap Scan on sp_t
        Recheck Cond: ((tag = 0) OR (tag IS NULL))
        ->  BitmapOr
              ->  Bitmap Index Scan on sp_t_tag
                    Index Cond: (tag = 0)
              ->  Bitmap Index Scan on sp_t_tag
                    Index Cond: (tag IS NULL)
```

The first plan says Index Only Scan, which looks like a success, and then says Filter, which is the truth. The planner used the index as a cheaper source of rows than the table, since the index has fewer pages than the table and the query only needs the tag, and then tested every row of it. Nothing was narrowed. A condition in a filter on an index-only scan is doing no searching at all.

The second plan is the rewrite. Written as the value or the null, both halves are sargable, and both reach the index. That is the shape to remember for a coalesce around a nullable column, and it also says something worth knowing on its own: a null test is sargable in PostgreSQL, because a B-tree index stores nulls and can be searched for them.

## The function on the other side is fine

Nothing about a function call is the problem. The problem is a function call around the column.

```console runnable
$ psql -tAq -c "explain (costs off) select id from sp_t where created_at >= now() - interval '1 day'"
Index Scan using sp_t_created on sp_t
  Index Cond: (created_at >= (now() - '1 day'::interval))
```

The condition calls two functions and subtracts one from the other, and is still an index condition, because all of that happens on the constant side. The planner evaluates it once before the scan starts. A predicate with now, a date arithmetic expression, a string built from parameters or a subquery returning one value on the right of the operator is sargable, however complicated the right side is.

## A list is still an equality

A short list is not a reason to lose the index.

```console runnable
$ psql -tAq -c "explain (costs off) select id from sp_t where email in ('User42@Example.com', 'User99@Example.com')"
Index Scan using sp_t_email on sp_t
  Index Cond: (email = ANY ('{User42@Example.com,User99@Example.com}'::text[]))
```

The planner rewrites the list into an equality against an array and runs the index scan once for each element, which is why the condition prints as an equality to any of an array. The same is true of a BETWEEN, which is two range comparisons on the bare column.

## A prefix pattern

Here is the one that surprises people who have done everything right.

```console runnable
$ psql -tAq -c "explain (costs off) select id from sp_t where email like 'User42%'"
Seq Scan on sp_t
  Filter: (email ~~ 'User42%'::text)
```

A pattern anchored at the front is a range in disguise, since every string starting with those six characters sorts together, and the plan still scans the table.

The reason is the collation. A prefix pattern can be turned into a range only if the index sorts the way byte comparison does, and the database here is collated as C.UTF-8, which is a libc locale and not the C collation that the optimisation is written for. In any collation other than C and POSIX, the ordinary index is unusable for a pattern.

The fix is an index with the pattern operator class, which sorts by byte value whatever the collation of the column.

```console runnable
$ psql -q -c "create index sp_t_email_pat on sp_t (email text_pattern_ops)" -c "select pg_prewarm('sp_t_email_pat')" > /dev/null && psql -tAq -c "explain (costs off) select id from sp_t where email like 'User42%'"
Bitmap Heap Scan on sp_t
  Filter: (email ~~ 'User42%'::text)
  ->  Bitmap Index Scan on sp_t_email_pat
        Index Cond: ((email ~>=~ 'User42'::text) AND (email ~<~ 'User43'::text))
```

The condition is now two comparisons with the operators that mean prefix comparison, from the string to the next one after it, and the pattern itself stays behind as a filter on the rows that come back. That second part is not a failure: the index narrowed the work to eleven hundred rows and the filter checked them.

This is also the index that makes an ORDER BY on the column useless, because it sorts by bytes rather than by the collation, so a table that needs both a pattern search and a collated sort needs both indexes.

## A wildcard at the front

And the one that really cannot be rewritten.

```console runnable
$ psql -tAq -c "explain (costs off) select id from sp_t where email like '%42@Example.com'"
Seq Scan on sp_t
  Filter: (email ~~ '%42@Example.com'::text)
```

A pattern that starts with a wildcard is not a range in any collation, and there is no rewrite, because the question genuinely is about the middle of the value. The ordinary index and the pattern index are both unreachable.

What answers it is an index of a different kind.

```console runnable
$ psql -q -c "create index sp_t_email_trgm on sp_t using gin (email gin_trgm_ops)" -c "select pg_prewarm('sp_t_email_trgm')" > /dev/null && psql -tAq -c "explain (costs off) select id from sp_t where email like '%42@Example.com'"
Bitmap Heap Scan on sp_t
  Recheck Cond: (email ~~ '%42@Example.com'::text)
  ->  Bitmap Index Scan on sp_t_email_trgm
        Index Cond: (email ~~ '%42@Example.com'::text)
```

A trigram index holds the three-character runs of every value, so a pattern anywhere in the string becomes a lookup of the runs the pattern contains. It is the one case in this lesson where the answer is neither a rewrite nor an expression index but a different access method, and it belongs to [[the-other-index-types]].

## The one you cannot fix

The last shape, and the shortest section.

```console runnable
$ psql -tAq -c "explain (costs off) select count(*) from sp_t where tag <> 7"
Aggregate
  ->  Index Only Scan using sp_t_tag on sp_t
        Filter: (tag <> 7)
```

An inequality against a single value matches almost every row, so there is nothing for an index to narrow. The index-only scan here is the same trick as the coalesce case, of reading the smaller object and filtering it, and it is the best the planner can do. There is no rewrite for this and no index that helps, and the honest conclusion is that this predicate is a scan.

## What you built

Three indexes were added during the lesson, and the catalog spells out what each one is.

```console runnable
$ psql -tAq -c "select indexname || ' | ' || substring(indexdef from 'USING (.*)$') from pg_indexes where tablename = 'sp_t' order by indexname"
sp_t_amount | btree (amount)
sp_t_created | btree (created_at)
sp_t_email | btree (email)
sp_t_email_pat | btree (email text_pattern_ops)
sp_t_email_trgm | gin (email gin_trgm_ops)
sp_t_lower | btree (lower(email))
sp_t_pkey | btree (id)
sp_t_tag | btree (tag)
```

The expression index is an ordinary B-tree over the result of a function, the pattern index is an ordinary B-tree with a different operator class, and the trigram index is a different access method with an operator class of its own. Reading this list is how you check that the index you think you have is the one you built.

## MySQL

The same rule, a different way of reading the answer. A MySQL plan does not print index conditions and filters; it prints an access type and the key it chose, and those two fields carry the same information.

```console runnable
$ mysql learner -N -B --raw -e "set session cte_max_recursion_depth = 200000; drop table if exists sp_m; create table sp_m (id int primary key auto_increment, email varchar(60) not null, created_at datetime not null, amount decimal(10,2) not null, index sp_m_e (email), index sp_m_c (created_at)) engine = innodb; insert into sp_m (email, created_at, amount) with recursive s (n) as (select 1 union all select n + 1 from s where n < 200000) select concat('User', n, '@Example.com'), timestamp '2024-01-01 00:00:00' + interval n minute, ((n % 10000) + 1) / 100 from s; analyze table sp_m;" | tail -1
learner.sp_m	analyze	status	OK
```

With the column on its own the access type is a reference lookup on the email index.

```console runnable
$ mysql learner -N -B --raw -e "explain select amount from sp_m where email = 'User42@Example.com'" | awk -F'\t' '{print "type " $5 " | key " $7 " | extra " $12}'
type ref | key sp_m_e | extra NULL
```

```console runnable
$ mysql learner -N -B --raw -e "explain select amount from sp_m where lower(email) = 'user42@example.com'" | awk -F'\t' '{print "type " $5 " | key " $7 " | extra " $12}'
type ALL | key NULL | extra Using where
```

With the function around it the access type is a full table scan, the key is null and the extra column says the condition was applied as a where clause. That trio is the MySQL spelling of a filter.

MySQL has indexes on expressions, called functional key parts, and the double brackets are required so that the server can tell an expression from a column name.

```console runnable
$ mysql learner -N -B --raw -e "create index sp_m_lower on sp_m ((lower(email)))" && mysql learner -N -B --raw -e "explain select amount from sp_m where lower(email) = 'user42@example.com'" | awk -F'\t' '{print "type " $5 " | key " $7 " | extra " $12}'
type ref | key sp_m_lower | extra NULL
```

The access type goes back to a reference lookup on the new index. From version 8.0.13 onwards this is available, and before it the only answer was a generated column with an index on it.

A cast on the column behaves as it does everywhere.

```console runnable
$ mysql learner -N -B --raw -e "explain select amount from sp_m where cast(id as char) = '42'" | awk -F'\t' '{print "type " $5 " | key " $7 " | extra " $12}'
type ALL | key NULL | extra Using where
```

And here is the one case MySQL quietly handles that is worth knowing about.

```console runnable
$ mysql learner -N -B --raw -e "explain select amount from sp_m where id = '42'" | awk -F'\t' '{print "type " $5 " | key " $7 " | extra " $12}'
type const | key PRIMARY | extra NULL
```

A string literal compared against an integer column is converted the other way, so the column is left alone and the primary key is used. The access type of a constant means the server knows there is at most one matching row. Do not read too much into this: the conversion goes the helpful way only because the literal is the thing being converted, and the reverse case, a number compared against a string column, converts the column and loses the index.

A prefix pattern is a range in MySQL without any special index, because its indexes sort by the collation of the column and the optimizer builds the range from the pattern directly.

```console runnable
$ mysql learner -N -B --raw -e "explain select amount from sp_m where email like 'User42%'" | awk -F'\t' '{print "type " $5 " | key " $7 " | extra " $12}'
type range | key sp_m_e | extra Using index condition
```

The extra field says the condition was pushed into the storage engine, which is MySQL evaluating what it can at the index rather than above it.

A function around a date column is a scan, exactly as in PostgreSQL, and the same half-open range fixes it.

```console runnable
$ mysql learner -N -B --raw -e "explain select amount from sp_m where date(created_at) = date '2024-03-01'" | awk -F'\t' '{print "type " $5 " | key " $7 " | extra " $12}'
type ALL | key NULL | extra Using where
```

```console runnable
$ mysql learner -N -B --raw -e "explain select amount from sp_m where created_at >= '2024-03-01 00:00:00' and created_at < '2024-03-02 00:00:00'" | awk -F'\t' '{print "type " $5 " | key " $7 " | extra " $12}'
type range | key sp_m_c | extra Using index condition
```

## SQLite

One table, one index, two questions.

```console runnable
$ rm -f /home/learner/lab/sp-probe/sp.db && mkdir -p /home/learner/lab/sp-probe && sqlite3 /home/learner/lab/sp-probe/sp.db "create table sp_s (id integer primary key, email text not null, amount real not null); with recursive s (n) as (select 1 union all select n + 1 from s where n < 200000) insert into sp_s (email, amount) select 'User' || n || '@Example.com', ((n % 10000) + 1) / 100.0 from s; create index sp_s_email on sp_s (email); analyze;" && sqlite3 /home/learner/lab/sp-probe/sp.db "select 'rows ' || count(*) from sp_s"
rows 200000
```

```console runnable
$ sqlite3 /home/learner/lab/sp-probe/sp.db "explain query plan select amount from sp_s where email = 'User42@Example.com';" "explain query plan select amount from sp_s where lower(email) = 'user42@example.com';"
QUERY PLAN
`--SEARCH sp_s USING INDEX sp_s_email (email=?)
QUERY PLAN
`--SCAN sp_s
```

The first is a search using the index, with the condition shown as an equality against a bound parameter even though the value was written out, because SQLite prints its plans with placeholders. The second is a scan, and it does not even use the index as a cheaper source of rows here.

SQLite has expression indexes too, with the same requirement that the expression in the index and the expression in the query match.

```console runnable
$ sqlite3 /home/learner/lab/sp-probe/sp.db "create index sp_s_lower on sp_s (lower(email));" "explain query plan select amount from sp_s where lower(email) = 'user42@example.com';"
QUERY PLAN
`--SEARCH sp_s USING INDEX sp_s_lower (<expr>=?)
```

The plan now searches the expression index, and what it prints in place of a column name is the word for an expression, because the thing being searched has no name.

## What to take from this

A predicate is sargable when the indexed column stands alone on one side of the operator. That is the whole rule, and every section of this lesson is one way of breaking it.

An index condition narrows the index walk and a filter does not. Checking which one your predicate became is how you find out whether the index is working, and the node name alone will not tell you.

An index-only scan with your condition in its filter is not a working index. The planner is reading the index because it is smaller than the table, and testing every row of it.

A function around the column, a cast on the column and arithmetic on the column are the same mistake three times over. Move the function to the constant side, send the parameter in the column's own type, or divide the constant instead of multiplying the column.

A timestamp cast to a date becomes a half-open range on the bare column, greater than or equal to the start and strictly less than the next start.

A part extracted from a date has no single-range rewrite, because the same month of different years is not contiguous in the index. It gets a range per year or an expression index.

Where the predicate cannot be rewritten, index the expression. The index is only used by a condition that matches the expression exactly, and it costs an evaluation on every write.

A coalesce around a nullable column becomes the value or a null test, and both halves reach the index, because a B-tree stores nulls.

Anything on the constant side is free. A call to now, a subtraction of an interval, a scalar subquery: the planner evaluates the lot once and searches with the answer.

A list of values and a BETWEEN are both sargable. The list is rewritten as an equality against an array.

A prefix pattern needs the pattern operator class unless the database is collated as C or POSIX, and the collation C.UTF-8 is not the C collation. A pattern with a wildcard at the front needs a trigram index, because no amount of rewriting makes it a range.

An inequality against a single value is a scan, and saying so is the right answer.

MySQL says the same things with an access type and a key, where a full scan with a null key and a where clause in the extra column is the shape to recognise. It has functional key parts for expression indexes, it handles a string literal against an integer column by converting the literal, and it makes a prefix pattern a range without a special index. SQLite prints a search or a scan, and has expression indexes under the same matching rule.

```quiz
id: sp-q1
question: What makes a predicate sargable?
options:
  - text: The indexed column stands alone on one side of the operator
    correct: true
  - text: The predicate uses an operator the index supports
    why: That is necessary and not sufficient. An equality is supported and still unreachable if the column is wrapped in a function.
  - text: The predicate is selective enough to be worth an index
    why: Selectivity decides whether the planner uses the index. Sargability decides whether it can.
  - text: The index was created after the column was last analyzed
    why: Order of creation has nothing to do with it. An index built today is just as unreachable through a function call.
explain: The index stores values of the column. A condition about values of a function of the column is a condition about something the index does not hold.
```
```quiz
id: sp-q2
question: A plan says Index Only Scan and your condition appears on a Filter line under it. What is happening?
options:
  - text: The index is being read because it is smaller than the table, and every row of it is being tested
    correct: true
  - text: The index is narrowing the search and then rechecking the condition
    why: A recheck appears as a Recheck Cond on a bitmap heap scan. A filter on an index scan is applied after the rows are produced.
  - text: The index is corrupt and the server is verifying its entries
    why: Nothing in a plan reports corruption. This is an ordinary scan of an index.
  - text: The condition could not be evaluated, so the rows will be filtered by the client
    why: The filter is evaluated by the node. The row count it removes is in the measured plan.
explain: Nothing was narrowed. This is the most misleading plan in the lesson, because the node name says index and the work says scan.
```
```quiz
id: sp-q3
question: An application sends every parameter as a string, so a query arrives as a comparison of an integer column cast to text against a text literal. Where is the fix?
options:
  - text: In the application, which should send the parameter in the column type
    correct: true
  - text: In an expression index on the column cast to text
    why: That would work and it is the wrong trade. You would be indexing a second copy of the primary key to work around a client bug.
  - text: In a view that casts the column back
    why: A view does not change the condition the client sends, so the cast is still around the column.
  - text: In the statistics, which cannot estimate a cast
    why: The estimate is not the problem. The index being unreachable is the problem.
explain: The plan is how you find out that the fix is outside the database, which is a perfectly good outcome for a tuning session.
```
```quiz
id: sp-q4
question: Which is the sargable form of a condition selecting one day out of a timestamp column?
options:
  - text: Greater than or equal to that midnight and strictly less than the next midnight
    correct: true
  - text: The column cast to a date, equal to that date
    why: The cast is an expression over the column, so the index is unreachable.
  - text: Between that midnight and the same day at 23 hours 59 minutes and 59 seconds
    why: It is sargable, and it is wrong, because it misses everything in the last second.
  - text: The year, the month and the day extracted and compared separately
    why: Three expressions over the column instead of one, and no range anywhere.
explain: Half-open is the shape that is both sargable and correct whatever precision the column has.
```
```quiz
id: sp-q5
question: Why does extracting the month from a date column have no single-range rewrite?
options:
  - text: The same month of different years is not contiguous in the index
    correct: true
  - text: Extract returns a numeric, which no index can hold
    why: A numeric indexes perfectly well. The problem is that the index is on the timestamp.
  - text: The planner cannot evaluate extract at plan time
    why: It evaluates it per row quite happily. That is what the filter is doing.
  - text: Months have different lengths
    why: True and irrelevant. A single month of a single year is a range.
explain: One year gets one range. Several years get one range each, or an expression index on the extracted part.
```
```quiz
id: sp-q6
question: A condition reads created_at greater than or equal to now minus one day. Is it sargable?
options:
  - text: Yes, because the function calls are all on the constant side and the column stands alone
    correct: true
  - text: No, because it contains a function call
    why: A function call is only a problem when it is wrapped around the column.
  - text: No, because now changes on every row
    why: It is evaluated once per statement, before the scan starts.
  - text: Only if now is replaced by a literal timestamp
    why: The planner evaluates the right side once either way, and the plan prints the expression as the index condition.
explain: However complicated the right side is, including a subquery that returns one value, the planner works it out once and searches with the answer.
```
```quiz
id: sp-q7
question: A prefix pattern on an indexed text column still scans the table. The database collation is C.UTF-8. Why?
options:
  - text: The prefix to range rewrite only applies in the C and POSIX collations, and C.UTF-8 is a libc locale rather than the C collation
    correct: true
  - text: The index needs reindexing after a collation change
    why: Nothing changed collation here. The index is current and simply cannot serve the pattern.
  - text: Patterns are never indexable in PostgreSQL
    why: A pattern operator class makes a prefix pattern a range in any collation.
  - text: The pattern matched too many rows to be worth an index
    why: Eleven hundred rows out of two hundred thousand is well inside the range the planner would use an index for.
explain: The similar name is the trap. An index with the pattern operator class sorts by byte value whatever the column collation is, which is what the rewrite needs.
```
```quiz
id: sp-q8
question: What does a pattern operator class index cost you?
options:
  - text: It sorts by byte value, so it cannot serve an ORDER BY in the column collation
    correct: true
  - text: It cannot serve an equality on the column
    why: An equality works, because equal bytes are equal values.
  - text: It has to be rebuilt whenever the pattern changes
    why: The index knows nothing about any particular pattern.
  - text: It only works on columns declared with a fixed length
    why: The operator class is for variable length text types.
explain: A table that needs both a pattern search and a collated sort needs both indexes, which is the ordinary trade of a second index.
```
```quiz
id: sp-q9
question: A query has a pattern with a wildcard at the front. What answers it?
options:
  - text: A trigram index, which holds the three-character runs of every value
    correct: true
  - text: A pattern operator class index
    why: That turns a prefix into a range. A wildcard at the front is not a range in any collation.
  - text: An expression index on the reverse of the column
    why: That answers a pattern anchored at the end, which is a different question.
  - text: Nothing, so the scan is the answer
    why: The scan is the answer without an index of this kind, which is why the kind exists.
explain: It is the one case in the lesson where the fix is neither a rewrite nor an expression index but a different access method.
```

```mistakes
- claim: If an index appears in the plan, the index is doing its job.
  reality: Check whether your condition is on an Index Cond line or a Filter line. An index-only scan with the condition in its filter narrows nothing.
- claim: An index on the column serves a condition on a function of the column.
  reality: It holds values of the column. Index the expression, or rewrite the predicate so the column stands alone.
- claim: A cast is different from a function call, so it is harmless.
  reality: A cast is a function with nicer syntax, and a cast around the column is as fatal as any other function around it.
- claim: Casting a timestamp column to a date is the natural way to ask for one day.
  reality: It scans. The half-open range on the bare column is the sargable form, and the only one that is correct at every precision.
- claim: An expression index on the lower of a column helps a query on the upper of it.
  reality: An expression index serves conditions matching that exact expression and nothing else.
- claim: Rewriting the predicate also fixes the row estimate.
  reality: Sometimes. An expression index fixes the access path, and the estimate for a function call stays wrong until there are statistics on the expression.
- claim: A function on either side of the operator kills the index.
  reality: Only the side the column is on. Everything on the constant side is evaluated once before the scan starts.
- claim: A list of values with IN cannot use an index.
  reality: It becomes an equality against an array, and the index is searched once per element.
- claim: A prefix pattern uses an ordinary B-tree index on the column.
  reality: Only where the collation is C or POSIX. Everywhere else it needs the pattern operator class, and C.UTF-8 is not the C collation.
- claim: Every slow predicate can be made sargable with the right rewrite.
  reality: An inequality against a single value matches nearly every row and has no rewrite and no index. Saying a predicate is a scan is sometimes the right answer.
```

## Practice

```task
id: sp-hide-the-column
title: Hide the column and find it again
folder: /home/learner/lab/sp-lab/one
goal: |
  Prove what a function around the column costs, and then fix it.

  Create a table xs_a with an identity primary key, an email column holding the word User, the row number, the at sign and the text Example.com, and a note column holding the word note and the row number, filled with 200000 rows. Set parallel_workers to 0, switch autovacuum off on the table, index the email column as xs_a_email, collect statistics with a target of 10000, and prewarm the table and the index.

  Measure the plan of a query selecting the identity where the lower of the email equals the lower of the email of row 42, with buffers on and timing and summary off.

  Write the scan node and its condition line to before.txt, with the leading spaces stripped and nothing of the cost and measurement brackets left on the node line, and the number of rows removed by the filter to removed.txt.

  Then index the lower of the email as xs_a_lower, prewarm it, and measure the same query again. Write the two scan node names of the new plan to after.txt, with the leading spaces and the arrow stripped and nothing else on either line, and write to buffers.txt two lines, the buffer count of the first plan and then the buffer count of the top node of the second.
setup: |
  rm -f before.txt removed.txt after.txt buffers.txt
hints:
  - Keep each measured plan in a file of its own so you can take several lines out of it without running it twice.
  - A node line can be reduced to its name by stripping the leading spaces, then the arrow, then everything from the two spaces before the first bracket.
  - The buffer count you want from the second plan is the one on the top node, which is the first buffers line in the file.
checks:
  - name: the condition landed in a filter
    run: cd /home/learner/lab/sp-lab/one && test -s before.txt && cat before.txt
    expect: |
      Seq Scan on xs_a
      Filter: (lower(email) = 'user42@example.com'::text)
  - name: and the scan threw away everything else
    run: cd /home/learner/lab/sp-lab/one && test -s removed.txt && cat removed.txt
    expect: |
      199999
  - name: the expression index is reached
    run: cd /home/learner/lab/sp-lab/one && test -s after.txt && cat after.txt
    expect: |
      Bitmap Heap Scan on xs_a
      Bitmap Index Scan on xs_a_lower
  - name: two thousand pages against four
    run: cd /home/learner/lab/sp-lab/one && test -s buffers.txt && cat buffers.txt
    expect: |
      1860
      4
solution: |
  cd /home/learner/lab/sp-lab/one
  rm -f before.txt removed.txt after.txt buffers.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xs_a" -c "create table xs_a (id bigint generated always as identity primary key, email text not null, note text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into xs_a (email, note) select 'User' || g || '@Example.com', 'note ' || g from generate_series(1, 200000) g" -c "create index xs_a_email on xs_a (email)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xs_a" -c "select pg_prewarm('xs_a'), pg_prewarm('xs_a_email')" > /dev/null
  psql -tAq -c "explain (analyze, buffers, timing off, summary off) select id from xs_a where lower(email) = 'user42@example.com'" | sed '/^Planning/,$d' > p1.txt
  sed -n '1,2p' p1.txt | sed 's/^ *//; s/  (.*//' > before.txt
  grep "Rows Removed by Filter" p1.txt | sed 's/.*Filter: //' > removed.txt
  psql -q -c "create index xs_a_lower on xs_a (lower(email))" -c "select pg_prewarm('xs_a_lower')" > /dev/null
  psql -tAq -c "explain (analyze, buffers, timing off, summary off) select id from xs_a where lower(email) = 'user42@example.com'" | sed '/^Planning/,$d' > p2.txt
  grep "Scan" p2.txt | sed 's/^ *//; s/^-> *//; s/  (.*//' > after.txt
  : > buffers.txt
  grep "Buffers" p1.txt | sed -n '1p' | sed 's/.*shared hit=//' >> buffers.txt
  grep "Buffers" p2.txt | sed -n '1p' | sed 's/.*shared hit=//' >> buffers.txt
```

```task
id: sp-rewrite-the-predicate
title: Rewrite the predicate
folder: /home/learner/lab/sp-lab/two
goal: |
  Three predicates that hide a column, and the three rewrites that free it.

  Create a table xs_b with an identity primary key, a created_at column holding the first of January 2024 at midnight UTC plus the row number in minutes, and an amount column holding the row number modulo 10000 plus one divided by one hundred, filled with 200000 rows. Set parallel_workers to 0, switch autovacuum off on the table, index created_at as xs_b_created and amount as xs_b_amount, collect statistics with a target of 10000, and prewarm the table and both indexes.

  For each of the three pairs below, take both plans with costs off and write the scan node of each to a file, two lines, the hidden form first, with the leading spaces and the arrow stripped and nothing else on either line.

  In cast.txt, selecting the amount where the identity cast to text equals the text 42, against the identity equal to the number 42.

  In date.txt, counting the rows where created_at cast to a date equals the first of March 2024, against created_at from that midnight UTC up to but not including the next.

  In arith.txt, counting the rows where the amount times two is greater than 199.98, against the amount greater than 99.99.

  Write the index condition line of the amount rewrite to cond.txt, with its leading spaces stripped.
setup: |
  rm -f cast.txt date.txt arith.txt cond.txt
hints:
  - Each pair is two separate explain commands, and appending to the file keeps the order right.
  - A plan line can be reduced to its node name by stripping the leading spaces, then the arrow, then everything from the two spaces before the bracket, and with costs off there is no bracket to strip.
  - The lines you want are the ones holding the word Scan, which skips the aggregate on the counting plans.
checks:
  - name: the cast and the column
    run: cd /home/learner/lab/sp-lab/two && test -s cast.txt && cat cast.txt
    expect: |
      Seq Scan on xs_b
      Index Scan using xs_b_pkey on xs_b
  - name: the date cast and the half-open range
    run: cd /home/learner/lab/sp-lab/two && test -s date.txt && cat date.txt
    expect: |
      Seq Scan on xs_b
      Index Only Scan using xs_b_created on xs_b
  - name: the multiplied column and the divided constant
    run: cd /home/learner/lab/sp-lab/two && test -s arith.txt && cat arith.txt
    expect: |
      Seq Scan on xs_b
      Index Only Scan using xs_b_amount on xs_b
  - name: and the condition that reached the index
    run: cd /home/learner/lab/sp-lab/two && test -s cond.txt && cat cond.txt
    expect: |
      Index Cond: (amount > 99.99)
solution: |
  cd /home/learner/lab/sp-lab/two
  rm -f cast.txt date.txt arith.txt cond.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xs_b" -c "create table xs_b (id bigint generated always as identity primary key, created_at timestamptz not null, amount numeric(10,2) not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into xs_b (created_at, amount) select timestamptz '2024-01-01 00:00:00+00' + (g || ' minutes')::interval, ((g % 10000) + 1)::numeric / 100 from generate_series(1, 200000) g" -c "create index xs_b_created on xs_b (created_at)" -c "create index xs_b_amount on xs_b (amount)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xs_b" -c "select pg_prewarm('xs_b'), pg_prewarm('xs_b_created'), pg_prewarm('xs_b_amount')" > /dev/null
  : > cast.txt
  psql -tAq -c "explain (costs off) select amount from xs_b where id::text = '42'" | grep "Scan" | sed 's/^ *//; s/^-> *//' >> cast.txt
  psql -tAq -c "explain (costs off) select amount from xs_b where id = 42" | grep "Scan" | sed 's/^ *//; s/^-> *//' >> cast.txt
  : > date.txt
  psql -tAq -c "explain (costs off) select count(*) from xs_b where created_at::date = date '2024-03-01'" | grep "Scan" | sed 's/^ *//; s/^-> *//' >> date.txt
  psql -tAq -c "explain (costs off) select count(*) from xs_b where created_at >= timestamptz '2024-03-01 00:00:00+00' and created_at < timestamptz '2024-03-02 00:00:00+00'" | grep "Scan" | sed 's/^ *//; s/^-> *//' >> date.txt
  : > arith.txt
  psql -tAq -c "explain (costs off) select count(*) from xs_b where amount * 2 > 199.98" | grep "Scan" | sed 's/^ *//; s/^-> *//' >> arith.txt
  psql -tAq -c "explain (costs off) select count(*) from xs_b where amount > 99.99" | grep "Scan" | sed 's/^ *//; s/^-> *//' >> arith.txt
  psql -tAq -c "explain (costs off) select count(*) from xs_b where amount > 99.99" | grep "Index Cond" | sed 's/^ *//' > cond.txt
```

```task
id: sp-the-pattern
title: The pattern and the two indexes
folder: /home/learner/lab/sp-lab/three
goal: |
  Find out what each kind of index does for a pattern.

  Create a table xs_c with an identity primary key and an email column holding the word User, the row number, the at sign and the text Example.com, filled with 200000 rows. Set parallel_workers to 0, switch autovacuum off on the table, index the email column as xs_c_email, collect statistics with a target of 10000, and prewarm the table and the index.

  Take the plan of a query selecting the identity where the email is like the text User42 followed by a wildcard, with costs off, and write its scan node to plain.txt with the leading spaces stripped.

  Add an index xs_c_email_pat on the email column with the pattern operator class, prewarm it, and take the same plan again. Write to pattern.txt two lines, the index scan node and the index condition under it, each with the leading spaces and the arrow stripped.

  Take the plan of a query selecting the identity where the email is like a wildcard followed by 42@Example.com, and write its scan node to wild.txt the same way.

  Add a trigram index xs_c_email_trgm on the email column using the generalised inverted index method, prewarm it, take that plan again, and write its index scan node to trgm.txt.
setup: |
  rm -f plain.txt pattern.txt wild.txt trgm.txt
hints:
  - The pattern operator class for a text column is named for pattern operations and goes after the column name inside the brackets.
  - The trigram operator class is named for trigram operations, and the index method goes after the word using.
  - Each file wants node lines only, so strip the leading spaces and then the arrow, and pick the lines by what they contain.
checks:
  - name: the ordinary index cannot do a prefix here
    run: cd /home/learner/lab/sp-lab/three && test -s plain.txt && cat plain.txt
    expect: |
      Seq Scan on xs_c
  - name: the pattern index turns it into a range
    run: cd /home/learner/lab/sp-lab/three && test -s pattern.txt && cat pattern.txt
    expect: |
      Bitmap Index Scan on xs_c_email_pat
      Index Cond: ((email ~>=~ 'User42'::text) AND (email ~<~ 'User43'::text))
  - name: a wildcard at the front beats both of them
    run: cd /home/learner/lab/sp-lab/three && test -s wild.txt && cat wild.txt
    expect: |
      Seq Scan on xs_c
  - name: and the trigram index answers it
    run: cd /home/learner/lab/sp-lab/three && test -s trgm.txt && cat trgm.txt
    expect: |
      Bitmap Index Scan on xs_c_email_trgm
solution: |
  cd /home/learner/lab/sp-lab/three
  rm -f plain.txt pattern.txt wild.txt trgm.txt
  psql -q -c "set client_min_messages = warning" -c "drop table if exists xs_c" -c "create table xs_c (id bigint generated always as identity primary key, email text not null) with (parallel_workers = 0, autovacuum_enabled = off)" -c "insert into xs_c (email) select 'User' || g || '@Example.com' from generate_series(1, 200000) g" -c "create index xs_c_email on xs_c (email)" -c "set default_statistics_target = 10000" -c "vacuum (analyze) xs_c" -c "select pg_prewarm('xs_c'), pg_prewarm('xs_c_email')" > /dev/null
  psql -tAq -c "explain (costs off) select id from xs_c where email like 'User42%'" | grep "Scan" | sed 's/^ *//; s/^-> *//' > plain.txt
  psql -q -c "create index xs_c_email_pat on xs_c (email text_pattern_ops)" -c "select pg_prewarm('xs_c_email_pat')" > /dev/null
  psql -tAq -c "explain (costs off) select id from xs_c where email like 'User42%'" | grep -e "Bitmap Index Scan" -e "Index Cond" | sed 's/^ *//; s/^-> *//' > pattern.txt
  psql -tAq -c "explain (costs off) select id from xs_c where email like '%42@Example.com'" | grep "Seq Scan" | sed 's/^ *//; s/^-> *//' > wild.txt
  psql -q -c "create index xs_c_email_trgm on xs_c using gin (email gin_trgm_ops)" -c "select pg_prewarm('xs_c_email_trgm')" > /dev/null
  psql -tAq -c "explain (costs off) select id from xs_c where email like '%42@Example.com'" | grep "Bitmap Index Scan" | sed 's/^ *//; s/^-> *//' > trgm.txt
```
