---
id: ranking-results
title: "Ranking results"
summary: "What ts_rank and ts_rank_cd compute, how weights and normalization change the order, and what the number does not mean."
minutes: 45
objectives:
  - "Rank matches with ts_rank and ts_rank_cd and read what each argument changes"
  - "Weight the parts of a document and show the ordering change"
  - "Say why a score is not comparable between queries and why 997 documents tie"
  - "Show a match with ts_headline and put the call where it costs least"
---

A search that finds a thousand documents has not answered anything. The two
lessons before this one were about finding the matches, and the operator that
finds them answers a boolean, so every match is as good as every other. This
lesson is the ordering, which is a second function applied to the rows the
operator kept.

The important part is not how to call it. It is what the number means, because
it is a number and people treat numbers as measurements. The number this server
computes is a function of one document and one query and nothing else, with no
knowledge of the corpus, no upper bound, and no meaning outside the one query it
was computed for. Most of this lesson is the readings that show each of those.

The lab is a thousand documents with a title and a body where three of them
contain the word being searched for and nine hundred and ninety seven contain a
word that is in almost every document, because the difference between those two
cases is where ranking gets interesting.

## The two functions

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(*) filter (where proname like 'ts_rank%') as ranking_functions, count(*) filter (where proname = 'ts_headline') as headline_functions from pg_proc where proname like 'ts_rank%' or proname = 'ts_headline'"
8|12
```

Eight ranking functions and twelve for the one that marks up a match. The eight
are two functions with four signatures each.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select proname, pronargs from pg_proc where proname like 'ts_rank%' order by proname, pronargs"
ts_rank|2
ts_rank|3
ts_rank|3
ts_rank|4
ts_rank_cd|2
ts_rank_cd|3
ts_rank_cd|3
ts_rank_cd|4
```

The two argument form is the document and the query. The three argument forms
add either a weight array in front or a normalization flag at the end, and the
four argument form has both. Everything in this lesson is one of those four
shapes.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select round(ts_rank(to_tsvector('english', 'the quick brown fox'), to_tsquery('english', 'fox'))::numeric, 8) as plain, round(ts_rank('{0.1, 0.2, 0.4, 1.0}'::float4[], to_tsvector('english', 'the quick brown fox'), to_tsquery('english', 'fox'))::numeric, 8) as with_the_default_weights"
0.06079270|0.06079270
```

The two readings agree, which is what the array means. A weight array is four
numbers and the default is a tenth, a fifth, two fifths and one, so the plain
call is the weighted call with that array written out.

The order of the four is the part that catches people.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select round(ts_rank(setweight(to_tsvector('english', 'fox'), 'A'), to_tsquery('english', 'fox'))::numeric, 8) as weight_a, round(ts_rank(setweight(to_tsvector('english', 'fox'), 'B'), to_tsquery('english', 'fox'))::numeric, 8) as weight_b, round(ts_rank(setweight(to_tsvector('english', 'fox'), 'C'), to_tsquery('english', 'fox'))::numeric, 8) as weight_c, round(ts_rank(setweight(to_tsvector('english', 'fox'), 'D'), to_tsquery('english', 'fox'))::numeric, 8) as weight_d"
0.60792700|0.24317100|0.12158500|0.06079270
```

The same one word document under each of the four labels, and the four answers
are the four default weights multiplied by the same base number. The array is
written from D to A, which is the opposite of the order the labels are usually
said in.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select round(ts_rank('{1.0, 0.4, 0.2, 0.1}'::float4[], setweight(to_tsvector('english', 'fox'), 'A'), to_tsquery('english', 'fox'))::numeric, 8) as array_written_backwards"
0.06079270
```

The array written from A to D gives the lowest of the four scores to a document
whose only lexeme carries the highest label, which is the same mistake with no
error attached to it. The array is checked for length and not for sense.

```console runnable
$ psql -w -d learner -q -c "select ts_rank('{0.1, 0.2}'::float4[], to_tsvector('english', 'fox'), to_tsquery('english', 'fox'))"
ERROR:  array of weight is too short
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select ts_rank(null::tsvector, to_tsquery('english', 'fox')) is null as null_document, ts_rank(to_tsvector('english', 'fox'), null::tsquery) is null as null_query"
t|t
```

Both arguments are strict, so a row whose document column is null ranks null
rather than zero, and an order by on the result puts those rows wherever nulls
sort.

## What raises the score

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select round(ts_rank(to_tsvector('english', 'fox'), to_tsquery('english', 'fox'))::numeric, 8) as once, round(ts_rank(to_tsvector('english', 'fox fox'), to_tsquery('english', 'fox'))::numeric, 8) as twice, round(ts_rank(to_tsvector('english', 'fox fox fox'), to_tsquery('english', 'fox'))::numeric, 8) as three_times"
0.06079270|0.07599090|0.08274560
```

Three documents each holding only the word being searched for, once, twice and
three times. The score goes up and the increase gets smaller, which is the whole
of what the server knows about frequency.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select round(ts_rank(to_tsvector('english', 'fox'), to_tsquery('english', 'fox'))::numeric, 8) as a_one_word_document, round(ts_rank(to_tsvector('english', 'fox ' || repeat('other words here ', 20)), to_tsquery('english', 'fox'))::numeric, 8) as a_sixty_word_document"
0.06079270|0.06079270
```

The same word once in a one word document and once in a sixty word document
scores identically. There is no length normalization in the default call at all,
so a long document that mentions the word once ranks exactly as high as a one
word document that is the word. That is the single most surprising property of
this function and the reason the normalization flag exists.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select round(ts_rank(to_tsvector('english', 'dog'), to_tsquery('english', 'fox'))::numeric, 8) as rank_of_a_document_that_does_not_match, to_tsvector('english', 'dog') @@ to_tsquery('english', 'fox') as matches"
0.00000000|f
```

A document that does not match ranks zero. The function does not check the match
and will happily rank any pair, so the operator still has to be in the where
clause.

## Normalization

The last argument is a bit mask, and each bit divides the score by something.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select round(ts_rank(to_tsvector('english', 'fox ' || repeat('other words here ', 20)), to_tsquery('english', 'fox'), 0)::numeric, 8) as flag_0, round(ts_rank(to_tsvector('english', 'fox ' || repeat('other words here ', 20)), to_tsquery('english', 'fox'), 1)::numeric, 8) as flag_1, round(ts_rank(to_tsvector('english', 'fox ' || repeat('other words here ', 20)), to_tsquery('english', 'fox'), 2)::numeric, 8) as flag_2, round(ts_rank(to_tsvector('english', 'fox ' || repeat('other words here ', 20)), to_tsquery('english', 'fox'), 32)::numeric, 8) as flag_32"
0.06079270|0.01363240|0.00289489|0.05730880
```

No normalization, the logarithm of the document length, the document length
itself, and the last one which is the score divided by one more than itself.
Dividing by the length took the score for a sixty word document down by a factor
of twenty one, which is the fix for the reading two sections above.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select round(ts_rank(to_tsvector('english', 'fox ' || repeat('word ', 20)), to_tsquery('english', 'fox'), 8)::numeric, 8) as flag_8, round(ts_rank(to_tsvector('english', 'fox ' || repeat('word ', 20)), to_tsquery('english', 'fox'), 16)::numeric, 8) as flag_16, round(ts_rank(to_tsvector('english', 'fox ' || repeat('word ', 20)), to_tsquery('english', 'fox'), 1)::numeric, 8) as flag_1, round(ts_rank(to_tsvector('english', 'fox ' || repeat('word ', 20)), to_tsquery('english', 'fox'), 9)::numeric, 8) as flag_9"
0.03039640|0.03835590|0.01363240|0.00681619
```

Two more bits divide by the number of unique words and by its logarithm, and
bits can be added together, so nine is the first bit and the eighth bit applied
one after the other and gives half of what the first bit alone gives.

The flags are a decision about what a document being long should cost, and
nothing in the server has an opinion about which one is right. The thing to avoid
is changing the flag between two queries whose scores are then compared.

## Cover density

The second function differs in that it looks at how close the matched lexemes
are to each other.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select round(ts_rank(to_tsvector('english', 'the quick brown fox jumped'), to_tsquery('english', 'quick & fox'))::numeric, 8) as rank, round(ts_rank_cd(to_tsvector('english', 'the quick brown fox jumped'), to_tsquery('english', 'quick & fox'))::numeric, 8) as cover_density"
0.09850090|0.05000000
```

Two words in a five word document, ranked by frequency and by cover density. The
two numbers are not on the same scale and are not comparable with each other.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select round(ts_rank_cd(to_tsvector('english', 'quick fox'), to_tsquery('english', 'quick & fox'))::numeric, 8) as next_to_each_other, round(ts_rank_cd(to_tsvector('english', 'quick ' || repeat('word ', 10) || 'fox'), to_tsquery('english', 'quick & fox'))::numeric, 8) as ten_words_apart"
0.10000000|0.00909091
```

The same two words next to each other and ten words apart. The frequency
function would give both of those the same score, since the frequencies are
identical, and the cover density function gives the first one eleven times the
second. That is what it is for.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select round(ts_rank(strip(to_tsvector('english', 'quick fox')), to_tsquery('english', 'quick & fox'))::numeric, 8) as rank_without_positions, round(ts_rank_cd(strip(to_tsvector('english', 'quick fox')), to_tsquery('english', 'quick & fox'))::numeric, 8) as cover_density_without_positions"
0.00000000|0.00000000
```

Both functions give zero for a vector with no positions. The frequency function
needs the positions because the weights live on them, and the cover density
function needs them because distance is all it looks at, so a stripped vector
cannot be ranked at all by either of them.

## A table of documents

```console runnable
$ psql -w -d learner -q -c "create table rk_t1 (id int primary key, title text, body text)"
```

```console runnable
$ psql -w -d learner -q -c "insert into rk_t1 select g, 'title ' || g, 'the common word appears here in document number ' || g from generate_series(1, 1000) g"
```

```console runnable
$ psql -w -d learner -q -c "update rk_t1 set title = 'the rare fox', body = 'a fox in the body of this document' where id = 500"
```

```console runnable
$ psql -w -d learner -q -c "update rk_t1 set body = 'a fox in the body and a fox again' where id = 501"
```

```console runnable
$ psql -w -d learner -q -c "update rk_t1 set title = 'the fox in the title', body = 'nothing of interest in this body' where id = 502"
```

A thousand documents where one has the word in both its title and its body, one
has it twice in its body, and one has it in its title only. The column that gets
searched is generated, with the title labelled A and the body labelled D.

```console runnable
$ psql -w -d learner -c "alter table rk_t1 add column doc tsvector generated always as (setweight(to_tsvector('english', coalesce(title, '')), 'A') || setweight(to_tsvector('english', coalesce(body, '')), 'D')) stored"
ALTER TABLE
```

```console runnable
$ psql -w -d learner -q -c "vacuum (analyze) rk_t1"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select id, title, round(ts_rank(doc, to_tsquery('english', 'fox'))::numeric, 8) as rank from rk_t1 where doc @@ to_tsquery('english', 'fox') order by rank desc, id"
500|the rare fox|0.62312500
502|the fox in the title|0.60792700
501|title 501|0.07599090
```

The document with the word in its title and its body comes first, the one with it
in the title only comes second, and the one with it twice in the body comes last
at an eighth of the leader. A word in the title is worth ten times a word in the
body here, because that is what the two labels mean once the default array is
applied, and that is how a search puts a document whose subject is the search
term above a document that merely mentions it.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select id, round(ts_rank('{0.1, 0.2, 0.4, 1.0}'::float4[], doc, to_tsquery('english', 'fox'))::numeric, 8) as default_weights, round(ts_rank('{1.0, 1.0, 1.0, 1.0}'::float4[], doc, to_tsquery('english', 'fox'))::numeric, 8) as all_four_equal from rk_t1 where doc @@ to_tsquery('english', 'fox') order by id"
500|0.62312500|0.75990900
501|0.07599090|0.75990900
502|0.60792700|0.60792700
```

The same three documents with the default array and with an array of four ones.
With every label worth the same the first and the second rows tie and the
document with the word in its title drops to last, which is the whole ordering
reversed by one argument. The weights are not a detail of the call. They are the
ranking policy.

## No corpus statistics

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select word, ndoc as documents, nentry as occurrences from ts_stat('select doc from rk_t1') where word in ('common', 'fox') order by word"
common|997|997
fox|3|5
```

One word is in nine hundred and ninety seven of the thousand documents and the
other is in three. The function that reports this has to be asked for separately
and is never consulted by the ranking functions.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select round(ts_rank(doc, to_tsquery('english', 'common'))::numeric, 8) as a_word_in_997_documents, round(ts_rank(doc, to_tsquery('english', 'number'))::numeric, 8) as another_word_in_997_documents from rk_t1 where id = 1"
0.06079270|0.06079270
```

Two different words, both in nine hundred and ninety seven documents, both
appearing once in the document being ranked, both scoring the same as a word that
appears in three documents would. There is no inverse document frequency here.
The score of a document does not depend on anything outside that document.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(distinct round(ts_rank(doc, to_tsquery('english', 'common'))::numeric, 8)) as distinct_ranks, count(*) as rows_matched from rk_t1 where doc @@ to_tsquery('english', 'common')"
1|997
```

Nine hundred and ninety seven matching documents and exactly one distinct score
between them. An order by on the rank is therefore an order by on nothing for
this query, and whatever order the rows come back in is the order the plan
happened to produce. A ranked search always needs a tiebreaker column after the
rank, which both other engines in this lesson will need for the same reason.

## What the score does not mean

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select round(ts_rank(doc, to_tsquery('english', 'fox'))::numeric, 8) as one_word, round(ts_rank(doc, to_tsquery('english', 'fox | common'))::numeric, 8) as an_or, round(ts_rank(doc, to_tsquery('english', 'fox <-> body'))::numeric, 8) as a_phrase from rk_t1 where id = 500"
0.62312500|0.31156300|0.35850800
```

One document ranked against three queries. The number is different every time,
and none of the three differences says anything about the document, because each
query is a different question. A score is comparable between two rows of one
query and between nothing else. There is no scale, no maximum, and no
interpretation of a particular value, which is why a user interface that prints
a relevance percentage is printing a number it made up.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select round(ts_rank_cd(doc, to_tsquery('english', 'fox & body'))::numeric, 8) as cover_density, round(ts_rank_cd(doc, to_tsquery('english', 'fox & body'), 4)::numeric, 8) as flag_4, round(ts_rank(doc, to_tsquery('english', 'fox & body'), 8)::numeric, 8) as flag_8 from rk_t1 where id = 500"
0.03333330|0.03333330|0.08962700
```

The two functions and two flags on the same row, all four answers different and
all four correct. Any of them is a reasonable ordering and none of them is the
true one.

## What the ordering costs

```console runnable
$ psql -w -d learner -q -c "create index rk_i1 on rk_t1 using gin (doc)"
```

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from rk_t1 where doc @@ to_tsquery('english', 'common') order by ts_rank(doc, to_tsquery('english', 'common')) desc limit 5" 2>&1 | grep -v "Time:"
                          QUERY PLAN                          
--------------------------------------------------------------
 Limit (actual rows=5.00 loops=1)
   ->  Sort (actual rows=5.00 loops=1)
         Sort Key: (ts_rank(doc, '''common'''::tsquery)) DESC
         Sort Method: top-N heapsort  Memory: 25kB
         ->  Seq Scan on rk_t1 (actual rows=997.00 loops=1)
               Filter: (doc @@ '''common'''::tsquery)
               Rows Removed by Filter: 3
(9 rows)
```

The index is there and the plan read the table, which is correct, because nine
hundred and ninety seven of a thousand rows match and an index that returns
almost every row is slower than the scan. The part to read is the sort, which saw
nine hundred and ninety seven rows to return five, because the rank has to be
computed for every match before the best five can be known. An index can find
the matches and nothing can find the best matches, which is the cost the module
on [[explain-and-the-planner]] describes for any order by on an expression.

## Showing why it matched

```console runnable
$ psql -w -d learner -q -tA -c "select ts_headline('english', 'The quick brown fox jumped over the lazy dog', to_tsquery('english', 'fox'))"
The quick brown <b>fox</b> jumped over the lazy dog
```

The marking up function takes the original text, the query, and an options
string, and returns the text with the matched words wrapped. The default wrapping
is a bold tag.

```console runnable
$ psql -w -d learner -q -tA -c "select ts_headline('english', 'The quick brown fox jumped over the lazy dog', to_tsquery('english', 'fox'), 'StartSel=[, StopSel=], MaxWords=5, MinWords=3')"
[fox] jumped over
```

The options are a comma separated list of assignments, and these three set the
wrapping and cut the result down to five words from the three nearest the match.

```console runnable
$ psql -w -d learner -q -tA -c "select ts_headline('english', repeat('filler here ', 8) || 'a fox here ' || repeat('filler here ', 8) || 'and a dog here', to_tsquery('english', 'fox | dog'), 'MaxFragments=2, MaxWords=6, MinWords=3, FragmentDelimiter= ... , StartSel=[, StopSel=]')"
here a [fox] here filler here...[dog] here
```

Two fragments from a longer text with the delimiter between them, which is how a
search result page shows two separate places a document matched. The delimiter
loses its surrounding spaces.

```console runnable
$ psql -w -d learner -q -tA -c "select ts_headline('english', 'The quick brown fox', to_tsquery('english', 'dog'))"
The quick brown fox
```

A query the text does not match returns the beginning of the text with nothing
marked up, rather than null or an empty string, so a result row that came from
somewhere else still prints something.

```console runnable
$ psql -w -d learner -q -c "select ts_headline('english', to_tsvector('english', 'the quick fox'), to_tsquery('english', 'fox'))"
ERROR:  function ts_headline(unknown, tsvector, tsquery) does not exist
LINE 1: select ts_headline('english', to_tsvector('english', 'the qu...
               ^
HINT:  No function matches the given name and argument types. You might need to add explicit type casts.
```

And the function will not take a vector. It re-parses the original text every
time it is called, which is both why it can show the words as they were written
and why it is the most expensive function in this lesson.

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select ts_headline('english', body, to_tsquery('english', 'common')) from rk_t1 where doc @@ to_tsquery('english', 'common')" 2>&1 | grep -v "Time:"
                   QUERY PLAN                   
------------------------------------------------
 Seq Scan on rk_t1 (actual rows=997.00 loops=1)
   Filter: (doc @@ '''common'''::tsquery)
   Rows Removed by Filter: 3
(5 rows)
```

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select ts_headline('english', body, to_tsquery('english', 'common')) from (select body from rk_t1 where doc @@ to_tsquery('english', 'common') order by ts_rank(doc, to_tsquery('english', 'common')) desc limit 5) s" 2>&1 | grep -v "Time:"
                                QUERY PLAN                                
--------------------------------------------------------------------------
 Subquery Scan on s (actual rows=5.00 loops=1)
   ->  Limit (actual rows=5.00 loops=1)
         ->  Sort (actual rows=5.00 loops=1)
               Sort Key: (ts_rank(rk_t1.doc, '''common'''::tsquery)) DESC
               Sort Method: top-N heapsort  Memory: 25kB
               ->  Seq Scan on rk_t1 (actual rows=997.00 loops=1)
                     Filter: (doc @@ '''common'''::tsquery)
                     Rows Removed by Filter: 3
(10 rows)
```

The same marking up, over the matching rows and over the five rows that are
being shown. The first plan produced nine hundred and ninety seven rows with the
function in their target list and the second produced five. Putting the limit in
a subquery and the markup outside it is not a style preference. It is the
difference between calling the expensive function five times and calling it two
hundred times as often.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select pg_size_pretty(pg_relation_size('rk_t1')) as table_size, pg_size_pretty(pg_relation_size('rk_i1')) as index_size"
200 kB|80 kB
```

```console runnable
$ psql -w -d learner -q -c "drop table rk_t1"
```

## The same ranking in MySQL

```console runnable
$ mysql learner -e "create table rk_m1 (id int primary key, title varchar(100), body text, fulltext (title, body)) engine = innodb"
```

```console runnable
$ mysql learner -e "set session cte_max_recursion_depth = 5000; insert into rk_m1 with recursive n as (select 1 as i union all select i + 1 from n where i < 1000) select i, concat('title ', i), concat('the common word appears here in document number ', i) from n"
```

```console runnable
$ mysql learner -e "update rk_m1 set title = 'the rare fox', body = 'a fox in the body of this document' where id = 500; update rk_m1 set body = 'a fox in the body and a fox again' where id = 501; update rk_m1 set title = 'the fox in the title', body = 'nothing of interest in this body' where id = 502"
```

The same thousand documents and the same three that contain the word, with a
full text index over both columns.

```console runnable
$ mysql learner -e "select id, title, round(match (title, body) against ('fox') / (select max(match (title, body) against ('fox')) from rk_m1), 3) as share_of_the_best from rk_m1 where match (title, body) against ('fox') order by share_of_the_best desc, id"
id	title	share_of_the_best
500	the rare fox	1
501	title 501	1
502	the fox in the title	0.5
```

Each document's score as a share of the best score, which is how it has to be
printed here because the raw numbers depend on index statistics that change as
the index is written. The ranking is the one the reading above called the whole
ordering reversed. The document with the word in its title and its body and the
document with it twice in its body tie, and the document with it in its title
only scores half of them, because a full text index here has no labels at all
and counts an occurrence as an occurrence wherever it is.

```console runnable
$ mysql learner -e "select count(*) as matched, sum(case when match (title, body) against ('common') > 1 then 1 else 0 end) as scoring_above_one from rk_m1 where match (title, body) against ('common')"
matched	scoring_above_one
997	0
```

```console runnable
$ mysql learner -e "select count(*) as matched, sum(case when match (title, body) against ('fox') > 1 then 1 else 0 end) as scoring_above_one from rk_m1 where match (title, body) against ('fox')"
matched	scoring_above_one
3	3
```

And the thing this server has that Postgres does not. A word in nine hundred and
ninety seven of a thousand documents scores below one for every single document
that matches, and a word in three of them scores above one for all three,
because the score includes a factor for how rare the word is in the table. That
is inverse document frequency, and it is the reason the common word ranks like
noise here and ranks like a match in Postgres.

```console runnable
$ mysql learner -e "select count(distinct round(match (title, body) against ('number'), 6)) as distinct_scores, count(*) as matched from rk_m1 where match (title, body) against ('number')"
distinct_scores	matched
1	997
```

The ties are the same, though. Nine hundred and ninety seven documents with the
same word once each have one distinct score between them, so this server needs
the tiebreaker just as much.

```console runnable
$ mysql learner -e "select id, round(match (title) against ('fox'), 6) as the_title_alone from rk_m1 where id = 500"
ERROR 1191 (HY000) at line 1: Can't find FULLTEXT index matching the column list
```

Asking for the score of one of the two indexed columns is refused, and the
message is about the index rather than the column. A score here belongs to a full
text index, so the only way to weight a title above a body is two indexes on two
columns and an expression that combines two scores, which is a long way from one
label on a vector.

```console runnable
$ mysql learner -e "explain select id from rk_m1 where match (title, body) against ('fox') order by match (title, body) against ('fox') desc limit 2" | cut -f5,6,7,10
type	possible_keys	key	rows
fulltext	title	title	1
```

The plan names the index and the access type, and the ordering is a sort like
anywhere else.

```console runnable
$ mysql learner -e "drop table rk_m1; select count(*) as tables_left from information_schema.tables where table_schema = 'learner' and table_name like 'rk_%'"
tables_left
0
```

## The same ranking in SQLite

```console runnable
$ sqlite3 -table rk.db "create virtual table rk_s1 using fts5(title, body)" "with recursive n(i) as (select 1 union all select i + 1 from n where i < 1000) insert into rk_s1(title, body) select 'title ' || i, 'the common word appears here in document number ' || i from n" "update rk_s1 set title = 'the rare fox', body = 'a fox in the body of this document' where rowid = 500" "update rk_s1 set body = 'a fox in the body and a fox again' where rowid = 501" "update rk_s1 set title = 'the fox in the title', body = 'nothing of interest in this body' where rowid = 502" "select count(*) as loaded from rk_s1"
+--------+
| loaded |
+--------+
| 1000   |
+--------+
```

```console runnable
$ sqlite3 -table rk.db "select rowid, title, round(rank, 6) as rank from rk_s1 where rk_s1 match 'fox' order by rank"
+-------+----------------------+-----------+
| rowid |        title         |   rank    |
+-------+----------------------+-----------+
| 500   | the rare fox         | -7.772173 |
| 501   | title 501            | -7.772173 |
| 502   | the fox in the title | -5.652489 |
+-------+----------------------+-----------+
```

The ranking column is part of the virtual table, there is no function call in the
query, and the scores are negative. The convention is that a more negative score
is a better match, so the ordering is ascending, and a query that orders by that
column descending gets the worst matches first with nothing to warn it.

The scores themselves come from the BM25 algorithm, which is what the other two
engines are approximating by hand.

```console runnable
$ sqlite3 -table rk.db "select rowid, round(bm25(rk_s1), 6) as bm25, round(bm25(rk_s1, 10.0, 1.0), 6) as title_weighted_ten_to_one from rk_s1 where rk_s1 match 'fox' order by title_weighted_ten_to_one"
+-------+-----------+---------------------------+
| rowid |   bm25    | title_weighted_ten_to_one |
+-------+-----------+---------------------------+
| 500   | -7.772173 | -11.212315                |
| 502   | -5.652489 | -11.103104                |
| 501   | -7.772173 | -7.772173                 |
+-------+-----------+---------------------------+
```

The same scores through the function the column is a synonym for, and then the
same function with a weight per column. Weighting the title ten to one changes
the order, and the document with the word in its title only moves above the
document with it twice in its body, which is the Postgres labelling arrived at by
another route. The weights are arguments to a function in the query rather than
part of the stored document, which means they can be changed per query here and
cannot be changed per query in Postgres without rebuilding the vector.

```console runnable
$ sqlite3 -table rk.db "select round(min(rank), 6) as best_rank_for_common, count(*) as matched from rk_s1 where rk_s1 match 'common'"
+----------------------+---------+
| best_rank_for_common | matched |
+----------------------+---------+
| -1.0e-06             | 997     |
+----------------------+---------+
```

```console runnable
$ sqlite3 -table rk.db "select count(distinct round(rank, 6)) as distinct_ranks, count(*) as matched from rk_s1 where rk_s1 match 'number'"
+----------------+---------+
| distinct_ranks | matched |
+----------------+---------+
| 1              | 997     |
+----------------+---------+
```

The common word scores a millionth of a point for even its best match, because
BM25 has the same rarity factor MySQL has, and the ties are identical again.

```console runnable
$ sqlite3 -table rk.db "select rowid, snippet(rk_s1, -1, '[', ']', ' ... ', 6) as snippet from rk_s1 where rk_s1 match 'fox' order by rowid"
+-------+------------------------------+
| rowid |           snippet            |
+-------+------------------------------+
| 500   | a [fox] in the body of ...   |
| 501   | a [fox] in the body and ...  |
| 502   | the [fox] in the title       |
+-------+------------------------------+
```

```console runnable
$ sqlite3 -table rk.db "select rowid, highlight(rk_s1, 1, '[', ']') as body from rk_s1 where rk_s1 match 'fox' order by rowid limit 1"
+-------+--------------------------------------+
| rowid |                 body                 |
+-------+--------------------------------------+
| 500   | a [fox] in the body of this document |
+-------+--------------------------------------+
```

Two functions for showing the match, one giving a fragment around it and one
marking up a whole column, which together do what the one Postgres function does
with its options string.

```console runnable
$ sqlite3 -table rk.db "explain query plan select rowid from rk_s1 where rk_s1 match 'fox' order by rank"
QUERY PLAN
`--SCAN rk_s1 VIRTUAL TABLE INDEX 32:M2
```

The plan says the virtual table was given the ordering, which is the one thing in
this lesson no other engine could do. The index itself produces the rows in score
order, so the limit stops reading rather than sorting what it read.

```console runnable
$ sqlite3 -table rk.db "select count(*) as every_rank_is_negative from rk_s1 where rk_s1 match 'fox' and rank < 0"
+------------------------+
| every_rank_is_negative |
+------------------------+
| 3                      |
+------------------------+
```

## Clearing up

```console runnable
$ rm -f rk.db
```

```console runnable
$ ls rk.db 2>&1 | sed 's/.*: //'
No such file or directory
```

## What to remember

Ranking is a second function applied to the rows the search operator kept. The
operator answers a boolean, so without a ranking function every match is as good
as every other.

The frequency function and the cover density function are both pairs of a
document and a query, with an optional weight array in front and an optional
normalization flag at the end. The array is four numbers written from D to A,
which is the reverse of the order the labels are usually said in, and it is
checked for length rather than for sense.

The score rises with the number of occurrences and the rise gets smaller. With no
normalization flag it does not fall with the length of the document at all, so a
long document that mentions the word once scores exactly what a one word document
scores.

The normalization flags each divide the score by something, by the length or its
logarithm or the number of unique words, and they can be added together. Which
one is right is a judgment about what being long should cost, and the only wrong
answer is using two different flags for scores that get compared.

Cover density looks at how close the matched lexemes are and gives the same two
words eleven times the score when they are adjacent rather than ten words apart.
Both functions return zero for a vector whose positions have been stripped.

Labelling the parts of a document is the ranking policy. A word in a part
labelled A is worth ten times the same word in a part labelled D under the
default array, and replacing the array with four equal numbers reverses the whole
ordering.

The score knows nothing about the corpus. Two words, one in three documents and
one in nine hundred and ninety seven of a thousand, score the same for a document
that contains one of them once, and all nine hundred and ninety seven matches of
the common word have exactly one distinct score between them, so a ranked search
always needs a tiebreaker after the rank.

A score is comparable between two rows of one query and nothing else. The same
document scores differently against three different queries, there is no maximum,
and no particular value means anything, so a relevance percentage in a user
interface is a number somebody invented.

An index can find the matches and nothing can find the best matches. Every
matching row has to be ranked before the best five are known, which is a sort
over the whole match set.

The marking up function re-parses the original text and will not take a vector,
which makes it the most expensive thing in the search. Put it outside a subquery
that already has the limit, so it runs for the rows being shown rather than for
every match.

MySQL and SQLite both include a rarity factor, so a word in almost every document
ranks like noise there and ranks like a match in Postgres. MySQL has no labels at
all and no way to score one column of an index, while SQLite takes a weight per
column as an argument in the query, which is the only one of the three where the
weights can change between two queries over the same stored documents.
```quiz
id: rk-q1
question: A document whose only lexeme carries the label A is ranked with the weight array written as 1.0 then 0.4 then 0.2 then 0.1, and it scores a tenth of what the plain call gives it. What happened?
options:
  - text: The array is written from D to A, so the array in that order gave the A label the weight 0.1
    correct: true
    explain: The default array is a tenth, a fifth, two fifths and one, in that order, which is D then C then B then A. Writing it the other way round is the same mistake with no error attached, because the array is checked for length and not for sense. An array of the wrong length is refused outright.
  - text: The weights apply to the query rather than to the document, so the array had no effect and the difference came from somewhere else
    why: The weights apply to the labels on the document's positions. The four labels scored exactly the four default weights in the reading above.
  - text: A weight above one is clamped to one and the rest were renormalized
    why: Nothing is clamped or renormalized. Each label is multiplied by its own entry in the array.
  - text: An explicit array turns off the frequency part of the score, leaving only the weight
    why: The frequency part is still there. The plain call and the call with the default array written out give the same number.
```
```quiz
id: rk-q2
question: One document is the single word fox. Another is sixty words long and mentions fox once. With the two argument form of ts_rank they score identically. Is that a bug, and what changes it?
options:
  - text: It is the documented behaviour, since the two argument form has no length normalization at all, and a normalization flag divides the score by the length or its logarithm
    correct: true
    explain: With flag 2 the sixty word document scores a twenty first of what it scored before, and with flag 1 it scores a quarter of that. Which flag is right is a judgment about what being long should cost, and the only wrong answer is comparing scores computed with different flags.
  - text: It is a bug that the normalization flag works around
    why: The function is defined as a function of frequencies and weights. Length is deliberately not part of it unless a flag asks for it.
  - text: They score the same because both documents contain the word exactly once, and no flag can change that
    why: Several flags change it. Dividing by the document length is one of them.
  - text: The longer document would score lower if the search word were not the first word in it
    why: Position affects cover density, not the frequency function. The position of the word in the document does not enter this score.
```
```quiz
id: rk-q3
question: A search for a word that appears in 997 of 1000 documents returns 997 rows, and counting the distinct ranks of those rows gives one. Why, and what does a query have to do about it?
options:
  - text: The score is a function of one document and one query with no corpus statistics in it, so every document containing the word once scores the same, and the query needs a tiebreaker column after the rank
    correct: true
    explain: There is no inverse document frequency in either ranking function, so a word in three documents and a word in nine hundred and ninety seven score the same for a document that holds one of them once. Without a second ordering column the rows come back in whatever order the plan produced, which can change between runs and between plans.
  - text: The ranks were all rounded to the same value and would differ at a higher precision
    why: They are equal, not nearly equal. The documents are identical in everything the function looks at.
  - text: The planner stopped computing ranks once it saw they were equal
    why: The rank was computed for every matching row. The plan shows all of them going into the sort.
  - text: A word in more than half the documents is dropped from the index, so every row got the default score
    why: Nothing is dropped for being common in Postgres. Both the index and the scores are complete.
```
```quiz
id: rk-q4
question: One document scores 0.62 against one query, 0.31 against another and 0.36 against a third. A user interface wants to print a relevance percentage. What should it print?
options:
  - text: Nothing of the sort, because a score is comparable between two rows of one query and between nothing else, with no maximum and no meaning for any particular value
    correct: true
    explain: Each query is a different question, so the three numbers say nothing about the document. A percentage needs a scale and the function has none. The one honest use of the number is ordering the rows of the query it was computed for.
  - text: The score divided by the highest score in the result, which makes it comparable
    why: That is a share of the best match in this result, which changes when the result set changes. It is not a relevance measurement and should not be labelled as one.
  - text: The score with normalization flag 32 applied, since that one is bounded above by one
    why: That flag divides the score by one more than itself, which bounds the number but does not give it a meaning. A bounded arbitrary number is still arbitrary.
  - text: The score multiplied by one hundred, since ranks are already between zero and one
    why: Ranks are not bounded by one. A document with the word in a weighted part scored above six tenths and a higher weight or more occurrences goes higher.
```
```quiz
id: rk-q5
question: A column holds vectors that were stored through the stripping function to save space. Both ranking functions return zero for every row. Why?
options:
  - text: Both of them need the positions, the frequency function because the weights live on the positions and the cover density function because distance is all it looks at
    correct: true
    explain: A stripped vector is a sorted list of lexemes with nothing else, so there is nothing for either function to compute with. The matching operator still works, which is exactly how a schema ends up with a searchable column that cannot be ranked.
  - text: The stripping function also removes the lexemes the query asks about
    why: The lexemes are all still there, which is why the matching operator still answers true for those rows.
  - text: A stripped vector has to be ranked with the four argument form and a weight array
    why: No argument brings back information the vector does not hold.
  - text: The functions return zero because the query has no positions either
    why: A query never has positions. The document is where they are needed.
```
```quiz
id: rk-q6
question: Two documents each contain the words quick and fox exactly once. In one they are next to each other and in the other they are ten words apart. Which function tells them apart and by how much?
options:
  - text: Cover density gives the adjacent pair eleven times the score of the distant pair, while the frequency function gives them the same score
    correct: true
    explain: The frequencies are identical, so the frequency function has nothing to go on. Cover density looks only at how close the matched lexemes are, which is what makes it the right choice when a phrase matters, and its numbers are not on the same scale as the other function's.
  - text: The frequency function tells them apart, because adjacency raises the frequency of the pair
    why: Frequency counts occurrences of lexemes. Two single occurrences are two single occurrences wherever they are.
  - text: Neither tells them apart, and only a phrase query can
    why: The cover density function tells them apart by a factor of eleven in the reading above.
  - text: Both tell them apart, by the same factor, since both use the positions
    why: Both use the positions, but only one of them measures the distance between them.
```
```quiz
id: rk-q7
question: A GIN index exists on the searched column, and a query asks for the five best matches of a word that 997 of 1000 documents contain. The plan reads the whole table and sorts 997 rows. Which part of that is a problem?
options:
  - text: Neither part, because an index that returns almost every row is slower than the scan, and the best five cannot be known until every match has been ranked
    correct: true
    explain: An index can find the matches and nothing can find the best matches, so a top five over a million matching rows ranks a million rows. That is the real cost of a ranked search, and it is why the practical fix is a more selective query rather than a better index.
  - text: The sort, which an index on the rank expression would remove
    why: The rank depends on the query, which is not known when the index is built, so there is no expression to index.
  - text: The table scan, which means the index is unusable and should be rebuilt
    why: The index is usable and was correctly not used. The word matches almost every row.
  - text: Both, since a limit should let the plan stop early
    why: The limit does stop early, above the sort. The sort still has to see every row to know which five to pass up.
```
```quiz
id: rk-q8
question: A search page shows five results with a marked up extract of each. Where should the call to ts_headline go, and why will it not take the stored vector?
options:
  - text: Outside a subquery that already has the order by and the limit, because the function re-parses the original text and so has to be given the text
    correct: true
    explain: In the select list of the searching query the function appears in the target list of a node producing every matching row, which was nine hundred and ninety seven rows against the five being shown. The function needs the original text because it returns the words as they were written, which a vector no longer holds.
  - text: In the select list of the searching query, since the limit already stops it running for every row
    why: The plan for that spelling produced nine hundred and ninety seven rows with the function in their target list. Moving the limit into a subquery brought it down to five.
  - text: Anywhere, since the function is cheap compared with the search itself
    why: It is the most expensive function in the lesson. It parses the text again for every row it is called on.
  - text: On the vector column, which is cheaper than re-parsing the text
    why: There is no such signature, and the server refuses it. The vector does not hold the words as written.
```
```quiz
id: rk-q9
question: The same thousand documents are ranked in MySQL and in SQLite. In both, a word in 997 of them scores near zero while a word in three scores high. What are those two servers doing that Postgres is not, and which of the three can weight a title above a body per query?
options:
  - text: Both include a factor for how rare the word is in the table, and only SQLite takes the weights as arguments in the query
    correct: true
    explain: That factor is inverse document frequency, which is why a common word ranks like noise in both of them and ranks like a match in Postgres. SQLite passes a weight per column to the ranking function, Postgres stores the labels in the vector so changing them means rebuilding it, and MySQL has no labels at all and refuses to score one column of an index.
  - text: Both are using a phrase ranking rather than a frequency ranking, and all three can weight a title per query
    why: Neither is measuring distance by default, and MySQL cannot weight a column at all.
  - text: Both drop words that appear in more than half the rows, and only MySQL can weight a column
    why: Nothing is dropped here, the common word matched and scored. The scores are low because the word is common, not absent.
  - text: Both normalize by document length, which Postgres cannot do, and only Postgres can weight a title
    why: Postgres has normalization flags that divide by the length. The difference measured here is the rarity factor.
```

```task
id: p-rk-scores
title: "The two functions, the weights and the normalization flags"
folder: /home/learner/lab/text-ranking
timeout: 300
setup: |
  mkdir -p /home/learner/lab/text-ranking
  cd /home/learner/lab/text-ranking
  rm -f functions.txt weights.txt normalization.txt density.txt
goal: |
  Call both ranking functions on documents written out in the query, and find out
  what each of their arguments changes.

  1. `functions.txt` -- how many ranking and marking up functions there are, the
     signatures of the ranking ones, the plain call beside the same call with the
     default weight array written out, the refusal for an array of the wrong
     length, and what a null argument gives
  2. `weights.txt` -- the same one word document under each of the four labels, the
     array written the other way round, and a title concatenated with a body under
     the default array and under four equal numbers
  3. `normalization.txt` -- the same word once and twice and three times, a one word
     document beside a sixty word one, and four normalization flags with two of
     them added together
  4. `density.txt` -- the two functions on one pair of words, the same pair next to
     each other and ten words apart under both of them, a vector with no positions,
     and a document that does not match
hints:
  - 'The weight array is four numbers written from D to A, and the default is a tenth, a fifth, two fifths and one.'
  - 'The last argument of the three argument form is a bit mask, and bits can be added together.'
  - 'Cover density looks at the distance between the matched positions, which the frequency function does not.'
  - 'The stripping function removes the positions, and both ranking functions need them.'
solution: |
  cd /home/learner/lab/text-ranking
  rm -f functions.txt weights.txt normalization.txt density.txt
  psql -w -d learner -q -tA -F '|' -c "select count(*) filter (where proname like 'ts_rank%') as ranking_functions, count(*) filter (where proname = 'ts_headline') as headline_functions from pg_proc where proname like 'ts_rank%' or proname = 'ts_headline'" >> functions.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select proname, pronargs from pg_proc where proname like 'ts_rank%' order by proname, pronargs" >> functions.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select round(ts_rank(to_tsvector('english', 'the quick brown fox'), to_tsquery('english', 'fox'))::numeric, 8) as plain, round(ts_rank('{0.1, 0.2, 0.4, 1.0}'::float4[], to_tsvector('english', 'the quick brown fox'), to_tsquery('english', 'fox'))::numeric, 8) as with_the_default_weights" >> functions.txt 2>&1
  psql -w -d learner -q -c "select ts_rank('{0.1, 0.2}'::float4[], to_tsvector('english', 'fox'), to_tsquery('english', 'fox'))" >> functions.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select ts_rank(null::tsvector, to_tsquery('english', 'fox')) is null as null_document, ts_rank(to_tsvector('english', 'fox'), null::tsquery) is null as null_query" >> functions.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select round(ts_rank(setweight(to_tsvector('english', 'fox'), 'A'), to_tsquery('english', 'fox'))::numeric, 8) as weight_a, round(ts_rank(setweight(to_tsvector('english', 'fox'), 'B'), to_tsquery('english', 'fox'))::numeric, 8) as weight_b, round(ts_rank(setweight(to_tsvector('english', 'fox'), 'C'), to_tsquery('english', 'fox'))::numeric, 8) as weight_c, round(ts_rank(setweight(to_tsvector('english', 'fox'), 'D'), to_tsquery('english', 'fox'))::numeric, 8) as weight_d" >> weights.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select round(ts_rank('{1.0, 0.4, 0.2, 0.1}'::float4[], setweight(to_tsvector('english', 'fox'), 'A'), to_tsquery('english', 'fox'))::numeric, 8) as array_written_backwards" >> weights.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select round(ts_rank(setweight(to_tsvector('english', 'the rare fox'), 'A') || setweight(to_tsvector('english', 'a fox in the body'), 'D'), to_tsquery('english', 'fox'))::numeric, 8) as title_and_body, round(ts_rank('{1.0, 1.0, 1.0, 1.0}'::float4[], setweight(to_tsvector('english', 'the rare fox'), 'A') || setweight(to_tsvector('english', 'a fox in the body'), 'D'), to_tsquery('english', 'fox'))::numeric, 8) as all_four_equal" >> weights.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select round(ts_rank(to_tsvector('english', 'fox'), to_tsquery('english', 'fox'))::numeric, 8) as once, round(ts_rank(to_tsvector('english', 'fox fox'), to_tsquery('english', 'fox'))::numeric, 8) as twice, round(ts_rank(to_tsvector('english', 'fox fox fox'), to_tsquery('english', 'fox'))::numeric, 8) as three_times" >> normalization.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select round(ts_rank(to_tsvector('english', 'fox'), to_tsquery('english', 'fox'))::numeric, 8) as a_one_word_document, round(ts_rank(to_tsvector('english', 'fox ' || repeat('other words here ', 20)), to_tsquery('english', 'fox'))::numeric, 8) as a_sixty_word_document" >> normalization.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select round(ts_rank(to_tsvector('english', 'fox ' || repeat('other words here ', 20)), to_tsquery('english', 'fox'), 0)::numeric, 8) as flag_0, round(ts_rank(to_tsvector('english', 'fox ' || repeat('other words here ', 20)), to_tsquery('english', 'fox'), 1)::numeric, 8) as flag_1, round(ts_rank(to_tsvector('english', 'fox ' || repeat('other words here ', 20)), to_tsquery('english', 'fox'), 2)::numeric, 8) as flag_2, round(ts_rank(to_tsvector('english', 'fox ' || repeat('other words here ', 20)), to_tsquery('english', 'fox'), 32)::numeric, 8) as flag_32" >> normalization.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select round(ts_rank(to_tsvector('english', 'fox ' || repeat('word ', 20)), to_tsquery('english', 'fox'), 8)::numeric, 8) as flag_8, round(ts_rank(to_tsvector('english', 'fox ' || repeat('word ', 20)), to_tsquery('english', 'fox'), 16)::numeric, 8) as flag_16, round(ts_rank(to_tsvector('english', 'fox ' || repeat('word ', 20)), to_tsquery('english', 'fox'), 9)::numeric, 8) as flag_9" >> normalization.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select round(ts_rank(to_tsvector('english', 'the quick brown fox jumped'), to_tsquery('english', 'quick & fox'))::numeric, 8) as rank, round(ts_rank_cd(to_tsvector('english', 'the quick brown fox jumped'), to_tsquery('english', 'quick & fox'))::numeric, 8) as cover_density" >> density.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select round(ts_rank_cd(to_tsvector('english', 'quick fox'), to_tsquery('english', 'quick & fox'))::numeric, 8) as next_to_each_other, round(ts_rank_cd(to_tsvector('english', 'quick ' || repeat('word ', 10) || 'fox'), to_tsquery('english', 'quick & fox'))::numeric, 8) as ten_words_apart" >> density.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select round(ts_rank(to_tsvector('english', 'quick fox'), to_tsquery('english', 'quick & fox'))::numeric, 8) as frequency_next_to_each_other, round(ts_rank(to_tsvector('english', 'quick ' || repeat('word ', 10) || 'fox'), to_tsquery('english', 'quick & fox'))::numeric, 8) as frequency_ten_words_apart" >> density.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select round(ts_rank(strip(to_tsvector('english', 'quick fox')), to_tsquery('english', 'quick & fox'))::numeric, 8) as rank_without_positions, round(ts_rank_cd(strip(to_tsvector('english', 'quick fox')), to_tsquery('english', 'quick & fox'))::numeric, 8) as cover_density_without_positions" >> density.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select round(ts_rank(to_tsvector('english', 'dog'), to_tsquery('english', 'fox'))::numeric, 8) as rank_of_a_document_that_does_not_match, to_tsvector('english', 'dog') @@ to_tsquery('english', 'fox') as matches" >> density.txt 2>&1
checks:
  - name: "the two functions"
    run: cd /home/learner/lab/text-ranking && test -s functions.txt && cat functions.txt
    expect: |
      8|12
      ts_rank|2
      ts_rank|3
      ts_rank|3
      ts_rank|4
      ts_rank_cd|2
      ts_rank_cd|3
      ts_rank_cd|3
      ts_rank_cd|4
      0.06079270|0.06079270
      ERROR:  array of weight is too short
      t|t
  - name: "the four labels and the array"
    run: cd /home/learner/lab/text-ranking && test -s weights.txt && cat weights.txt
    expect: |
      0.60792700|0.24317100|0.12158500|0.06079270
      0.06079270
      0.62312500|0.75990900
  - name: "frequency and normalization"
    run: cd /home/learner/lab/text-ranking && test -s normalization.txt && cat normalization.txt
    expect: |
      0.06079270|0.07599090|0.08274560
      0.06079270|0.06079270
      0.06079270|0.01363240|0.00289489|0.05730880
      0.03039640|0.03835590|0.00681619
  - name: "cover density"
    run: cd /home/learner/lab/text-ranking && test -s density.txt && cat density.txt
    expect: |
      0.09850090|0.05000000
      0.10000000|0.00909091
      0.09910320|0.02966780
      0.00000000|0.00000000
      0.00000000|f
```

```task
id: p-rk-documents
title: "A thousand documents, the ties and the cost of the ordering"
folder: /home/learner/lab/text-ordering
timeout: 300
setup: |
  mkdir -p /home/learner/lab/text-ordering
  cd /home/learner/lab/text-ordering
  rm -f ranks.txt corpus.txt plans.txt headline.txt
  psql -w -d learner -q -c "drop table if exists rk_t2" > /dev/null 2>&1
  psql -w -d learner -q -c "create table rk_t2 (id int primary key, title text, body text)" > /dev/null 2>&1
  psql -w -d learner -q -c "insert into rk_t2 select g, 'title ' || g, 'the common word appears here in document number ' || g from generate_series(1, 1000) g" > /dev/null 2>&1
  psql -w -d learner -q -c "update rk_t2 set title = 'the rare fox', body = 'a fox in the body of this document' where id = 500" > /dev/null 2>&1
  psql -w -d learner -q -c "update rk_t2 set body = 'a fox in the body and a fox again' where id = 501" > /dev/null 2>&1
  psql -w -d learner -q -c "update rk_t2 set title = 'the fox in the title', body = 'nothing of interest in this body' where id = 502" > /dev/null 2>&1
  psql -w -d learner -q -c "alter table rk_t2 add column doc tsvector generated always as (setweight(to_tsvector('english', coalesce(title, '')), 'A') || setweight(to_tsvector('english', coalesce(body, '')), 'D')) stored" > /dev/null 2>&1
  psql -w -d learner -q -c "create index rk_j2 on rk_t2 using gin (doc)" > /dev/null 2>&1
  psql -w -d learner -q -c "vacuum (analyze) rk_t2" > /dev/null 2>&1
goal: |
  A thousand documents are already in a table called rk_t2, with a generated
  column holding the title labelled A and the body labelled D and an index on it.
  Rank them, find out what the score does not know, and read what the ordering
  costs.

  1. `ranks.txt` -- the three matching documents in rank order, the same three under
     the default array and under four equal numbers, and one document against three
     different queries
  2. `corpus.txt` -- how many documents hold each of two words, the rank of a
     document holding one of the common ones, and how many distinct ranks the whole
     match set has
  3. `plans.txt` -- the plan for the best five of a common word and for the best two
     of a rare one, then the marking up function in the select list and the same
     function outside a subquery that has the limit
  4. `headline.txt` -- one body marked up by default and with four options and with
     a query it does not match, the refusal for the vector, what the table and the
     index cost, and the table dropped
hints:
  - 'An order by on the rank needs a second column after it, because the ranks of a common word are all equal.'
  - 'The explain options that make a plan readable are analyze with timing and costs and buffers turned off.'
  - 'The marking up function takes the original text, so it cannot be given the generated column.'
  - 'Nine hundred and ninety seven matching rows out of a thousand is not a job for an index.'
solution: |
  cd /home/learner/lab/text-ordering
  rm -f ranks.txt corpus.txt plans.txt headline.txt
  psql -w -d learner -q -tA -F '|' -c "select id, title, round(ts_rank(doc, to_tsquery('english', 'fox'))::numeric, 8) as rank from rk_t2 where doc @@ to_tsquery('english', 'fox') order by rank desc, id" >> ranks.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select id, round(ts_rank('{0.1, 0.2, 0.4, 1.0}'::float4[], doc, to_tsquery('english', 'fox'))::numeric, 8) as default_weights, round(ts_rank('{1.0, 1.0, 1.0, 1.0}'::float4[], doc, to_tsquery('english', 'fox'))::numeric, 8) as all_four_equal from rk_t2 where doc @@ to_tsquery('english', 'fox') order by id" >> ranks.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select round(ts_rank(doc, to_tsquery('english', 'fox'))::numeric, 8) as one_word, round(ts_rank(doc, to_tsquery('english', 'fox | common'))::numeric, 8) as an_or, round(ts_rank(doc, to_tsquery('english', 'fox <-> body'))::numeric, 8) as a_phrase from rk_t2 where id = 500" >> ranks.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select word, ndoc as documents, nentry as occurrences from ts_stat('select doc from rk_t2') where word in ('common', 'fox') order by word" >> corpus.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select round(ts_rank(doc, to_tsquery('english', 'common'))::numeric, 8) as a_word_in_997_documents, round(ts_rank(doc, to_tsquery('english', 'number'))::numeric, 8) as another_word_in_997_documents from rk_t2 where id = 1" >> corpus.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select count(distinct round(ts_rank(doc, to_tsquery('english', 'common'))::numeric, 8)) as distinct_ranks, count(*) as rows_matched from rk_t2 where doc @@ to_tsquery('english', 'common')" >> corpus.txt 2>&1
  echo "the best five of a common word:" >> plans.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from rk_t2 where doc @@ to_tsquery('english', 'common') order by ts_rank(doc, to_tsquery('english', 'common')) desc limit 5" 2>&1 | grep -v "Time:" >> plans.txt
  echo "the best two of a rare one:" >> plans.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from rk_t2 where doc @@ to_tsquery('english', 'fox') order by ts_rank(doc, to_tsquery('english', 'fox')) desc limit 2" 2>&1 | grep -v "Time:" >> plans.txt
  echo "marking up every match:" >> plans.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select ts_headline('english', body, to_tsquery('english', 'common')) from rk_t2 where doc @@ to_tsquery('english', 'common')" 2>&1 | grep -v "Time:" >> plans.txt
  echo "the same function outside the limit:" >> plans.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select ts_headline('english', body, to_tsquery('english', 'common')) from (select body from rk_t2 where doc @@ to_tsquery('english', 'common') order by ts_rank(doc, to_tsquery('english', 'common')) desc limit 5) s" 2>&1 | grep -v "Time:" >> plans.txt
  psql -w -d learner -q -tA -c "select ts_headline('english', body, to_tsquery('english', 'fox')) from rk_t2 where id = 500" >> headline.txt 2>&1
  psql -w -d learner -q -tA -c "select ts_headline('english', body, to_tsquery('english', 'fox'), 'StartSel=[, StopSel=], MaxWords=5, MinWords=3') from rk_t2 where id = 500" >> headline.txt 2>&1
  psql -w -d learner -q -tA -c "select ts_headline('english', body, to_tsquery('english', 'dog')) from rk_t2 where id = 500" >> headline.txt 2>&1
  psql -w -d learner -q -c "select ts_headline('english', doc, to_tsquery('english', 'fox')) from rk_t2 where id = 500" >> headline.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select pg_size_pretty(pg_relation_size('rk_t2')) as table_size, pg_size_pretty(pg_relation_size('rk_j2')) as index_size" >> headline.txt 2>&1
  psql -w -d learner -c "drop table rk_t2" >> headline.txt 2>&1
checks:
  - name: "ranking a table"
    run: cd /home/learner/lab/text-ordering && test -s ranks.txt && cat ranks.txt
    expect: |
      500|the rare fox|0.62312500
      502|the fox in the title|0.60792700
      501|title 501|0.07599090
      500|0.62312500|0.75990900
      501|0.07599090|0.75990900
      502|0.60792700|0.60792700
      0.62312500|0.31156300|0.35850800
  - name: "what the score does not know"
    run: cd /home/learner/lab/text-ordering && test -s corpus.txt && cat corpus.txt
    expect: |
      common|997|997
      fox|3|5
      0.06079270|0.06079270
      1|997
  - name: "what the ordering costs"
    run: cd /home/learner/lab/text-ordering && test -s plans.txt && cat plans.txt
    expect: |
      the best five of a common word:
                                QUERY PLAN                          
      --------------------------------------------------------------
       Limit (actual rows=5.00 loops=1)
         ->  Sort (actual rows=5.00 loops=1)
               Sort Key: (ts_rank(doc, '''common'''::tsquery)) DESC
               Sort Method: top-N heapsort  Memory: 25kB
               ->  Seq Scan on rk_t2 (actual rows=997.00 loops=1)
                     Filter: (doc @@ '''common'''::tsquery)
                     Rows Removed by Filter: 3
      (9 rows)

      the best two of a rare one:
                                     QUERY PLAN                                
      -------------------------------------------------------------------------
       Limit (actual rows=2.00 loops=1)
         ->  Sort (actual rows=2.00 loops=1)
               Sort Key: (ts_rank(doc, '''fox'''::tsquery)) DESC
               Sort Method: quicksort  Memory: 25kB
               ->  Bitmap Heap Scan on rk_t2 (actual rows=3.00 loops=1)
                     Recheck Cond: (doc @@ '''fox'''::tsquery)
                     Heap Blocks: exact=2
                     ->  Bitmap Index Scan on rk_j2 (actual rows=3.00 loops=1)
                           Index Cond: (doc @@ '''fox'''::tsquery)
                           Index Searches: 1
      (12 rows)

      marking up every match:
                         QUERY PLAN                   
      ------------------------------------------------
       Seq Scan on rk_t2 (actual rows=997.00 loops=1)
         Filter: (doc @@ '''common'''::tsquery)
         Rows Removed by Filter: 3
      (5 rows)

      the same function outside the limit:
                                      QUERY PLAN                                
      --------------------------------------------------------------------------
       Subquery Scan on s (actual rows=5.00 loops=1)
         ->  Limit (actual rows=5.00 loops=1)
               ->  Sort (actual rows=5.00 loops=1)
                     Sort Key: (ts_rank(rk_t2.doc, '''common'''::tsquery)) DESC
                     Sort Method: top-N heapsort  Memory: 25kB
                     ->  Seq Scan on rk_t2 (actual rows=997.00 loops=1)
                           Filter: (doc @@ '''common'''::tsquery)
                           Rows Removed by Filter: 3
      (10 rows)
  - name: "showing why it matched"
    run: cd /home/learner/lab/text-ordering && test -s headline.txt && cat headline.txt
    expect: |
      a <b>fox</b> in the body of this document
      [fox] in the body
      a fox in the body of this document
      ERROR:  function ts_headline(unknown, tsvector, tsquery) does not exist
      LINE 1: select ts_headline('english', doc, to_tsquery('english', 'fo...
                     ^
      HINT:  No function matches the given name and argument types. You might need to add explicit type casts.
      200 kB|80 kB
      DROP TABLE
```

```task
id: p-rk-engines
title: "The same ranking in MySQL and in SQLite"
folder: /home/learner/lab/text-relevance
timeout: 300
setup: |
  mkdir -p /home/learner/lab/text-relevance
  cd /home/learner/lab/text-relevance
  rm -f mysql.txt idf.txt sqlite.txt snippets.txt rk2.db
  mysql learner -e "drop table if exists rk_m2" > /dev/null 2>&1
goal: |
  Load the same thousand documents into the other two engines and compare what
  their ranking does with what Postgres does.

  1. `mysql.txt` -- the table and its thousand rows, each matching document's score
     as a share of the best score, the refusal for the score of one column, and the
     plan
  2. `idf.txt` -- how many documents a common word matches and how many of those
     score above one, the same for a rare word, the distinct scores of the whole
     match set, the table dropped, and then the best rank and the distinct ranks
     for the same two questions in SQLite
  3. `sqlite.txt` -- the documents loaded, the ranking column beside the titles, the
     same scores through the function with and without a weight per column, and the
     sign every one of them has
  4. `snippets.txt` -- a fragment around the match for each document, one whole
     column marked up, the plan for a query ordered by the ranking column, and the
     file removed
hints:
  - 'The raw score in MySQL moves with the index statistics, so divide each one by the best score in the table.'
  - 'A score in MySQL belongs to a full text index rather than to a column, which is what the refusal is about.'
  - 'In SQLite the ranking column is a synonym for a function that takes one weight per column.'
  - 'A more negative rank is a better match in SQLite, so the ordering is ascending.'
solution: |
  cd /home/learner/lab/text-relevance
  rm -f mysql.txt idf.txt sqlite.txt snippets.txt rk2.db
  mysql learner -e "create table rk_m2 (id int primary key, title varchar(100), body text, fulltext (title, body)) engine = innodb" >> mysql.txt 2>&1
  mysql learner -e "set session cte_max_recursion_depth = 5000; insert into rk_m2 with recursive n as (select 1 as i union all select i + 1 from n where i < 1000) select i, concat('title ', i), concat('the common word appears here in document number ', i) from n" >> mysql.txt 2>&1
  mysql learner -e "update rk_m2 set title = 'the rare fox', body = 'a fox in the body of this document' where id = 500; update rk_m2 set body = 'a fox in the body and a fox again' where id = 501; update rk_m2 set title = 'the fox in the title', body = 'nothing of interest in this body' where id = 502" >> mysql.txt 2>&1
  mysql learner -e "select id, title, round(match (title, body) against ('fox') / (select max(match (title, body) against ('fox')) from rk_m2), 3) as share_of_the_best from rk_m2 where match (title, body) against ('fox') order by share_of_the_best desc, id" >> mysql.txt 2>&1
  mysql learner -e "select id, round(match (title) against ('fox'), 6) as the_title_alone from rk_m2 where id = 500" >> mysql.txt 2>&1
  mysql learner -e "explain select id from rk_m2 where match (title, body) against ('fox') order by match (title, body) against ('fox') desc limit 2" 2>&1 | cut -f5,6,7,10 >> mysql.txt
  mysql learner -e "select count(*) as matched, sum(case when match (title, body) against ('common') > 1 then 1 else 0 end) as scoring_above_one from rk_m2 where match (title, body) against ('common')" >> idf.txt 2>&1
  mysql learner -e "select count(*) as matched, sum(case when match (title, body) against ('fox') > 1 then 1 else 0 end) as scoring_above_one from rk_m2 where match (title, body) against ('fox')" >> idf.txt 2>&1
  mysql learner -e "select count(distinct round(match (title, body) against ('number'), 6)) as distinct_scores, count(*) as matched from rk_m2 where match (title, body) against ('number')" >> idf.txt 2>&1
  mysql learner -e "drop table rk_m2; select count(*) as tables_left from information_schema.tables where table_schema = 'learner' and table_name like 'rk#_m2' escape '#'" >> idf.txt 2>&1
  sqlite3 -table rk2.db "create virtual table rk_s2 using fts5(title, body)" "with recursive n(i) as (select 1 union all select i + 1 from n where i < 1000) insert into rk_s2(title, body) select 'title ' || i, 'the common word appears here in document number ' || i from n" "update rk_s2 set title = 'the rare fox', body = 'a fox in the body of this document' where rowid = 500" "update rk_s2 set body = 'a fox in the body and a fox again' where rowid = 501" "update rk_s2 set title = 'the fox in the title', body = 'nothing of interest in this body' where rowid = 502" "select count(*) as loaded from rk_s2" >> sqlite.txt 2>&1
  sqlite3 -table rk2.db "select rowid, title, round(rank, 6) as rank from rk_s2 where rk_s2 match 'fox' order by rank" >> sqlite.txt 2>&1
  sqlite3 -table rk2.db "select rowid, round(bm25(rk_s2), 6) as bm25, round(bm25(rk_s2, 10.0, 1.0), 6) as title_weighted_ten_to_one from rk_s2 where rk_s2 match 'fox' order by title_weighted_ten_to_one" >> sqlite.txt 2>&1
  sqlite3 -table rk2.db "select count(*) as every_rank_is_negative from rk_s2 where rk_s2 match 'fox' and rank < 0" >> sqlite.txt 2>&1
  sqlite3 -table rk2.db "select round(min(rank), 6) as best_rank_for_common, count(*) as matched from rk_s2 where rk_s2 match 'common'" >> idf.txt 2>&1
  sqlite3 -table rk2.db "select count(distinct round(rank, 6)) as distinct_ranks, count(*) as matched from rk_s2 where rk_s2 match 'number'" >> idf.txt 2>&1
  sqlite3 -table rk2.db "select rowid, snippet(rk_s2, -1, '[', ']', ' ... ', 6) as snippet from rk_s2 where rk_s2 match 'fox' order by rowid" >> snippets.txt 2>&1
  sqlite3 -table rk2.db "select rowid, highlight(rk_s2, 1, '[', ']') as body from rk_s2 where rk_s2 match 'fox' order by rowid limit 1" >> snippets.txt 2>&1
  sqlite3 -table rk2.db "explain query plan select rowid from rk_s2 where rk_s2 match 'fox' order by rank" >> snippets.txt 2>&1
  rm -f rk2.db
  ls rk2.db 2>&1 | sed 's/.*: //' >> snippets.txt
checks:
  - name: "relevance in MySQL"
    run: cd /home/learner/lab/text-relevance && test -s mysql.txt && cat mysql.txt
    expect: |
      id	title	share_of_the_best
      500	the rare fox	1
      501	title 501	1
      502	the fox in the title	0.5
      ERROR 1191 (HY000) at line 1: Can't find FULLTEXT index matching the column list
      type	possible_keys	key	rows
      fulltext	title	title	1
  - name: "the rarity factor in both engines"
    run: cd /home/learner/lab/text-relevance && test -s idf.txt && cat idf.txt
    expect: |
      matched	scoring_above_one
      997	0
      matched	scoring_above_one
      3	3
      distinct_scores	matched
      1	997
      tables_left
      0
      +----------------------+---------+
      | best_rank_for_common | matched |
      +----------------------+---------+
      | -1.0e-06             | 997     |
      +----------------------+---------+
      +----------------+---------+
      | distinct_ranks | matched |
      +----------------+---------+
      | 1              | 997     |
      +----------------+---------+
  - name: "bm25 in SQLite"
    run: cd /home/learner/lab/text-relevance && test -s sqlite.txt && cat sqlite.txt
    expect: |
      +--------+
      | loaded |
      +--------+
      | 1000   |
      +--------+
      +-------+----------------------+-----------+
      | rowid |        title         |   rank    |
      +-------+----------------------+-----------+
      | 500   | the rare fox         | -7.772173 |
      | 501   | title 501            | -7.772173 |
      | 502   | the fox in the title | -5.652489 |
      +-------+----------------------+-----------+
      +-------+-----------+---------------------------+
      | rowid |   bm25    | title_weighted_ten_to_one |
      +-------+-----------+---------------------------+
      | 500   | -7.772173 | -11.212315                |
      | 502   | -5.652489 | -11.103104                |
      | 501   | -7.772173 | -7.772173                 |
      +-------+-----------+---------------------------+
      +------------------------+
      | every_rank_is_negative |
      +------------------------+
      | 3                      |
      +------------------------+
  - name: "snippets and the ordering"
    run: cd /home/learner/lab/text-relevance && test -s snippets.txt && cat snippets.txt
    expect: |
      +-------+------------------------------+
      | rowid |           snippet            |
      +-------+------------------------------+
      | 500   | a [fox] in the body of ...   |
      | 501   | a [fox] in the body and ...  |
      | 502   | the [fox] in the title       |
      +-------+------------------------------+
      +-------+--------------------------------------+
      | rowid |                 body                 |
      +-------+--------------------------------------+
      | 500   | a [fox] in the body of this document |
      +-------+--------------------------------------+
      QUERY PLAN
      `--SCAN rk_s2 VIRTUAL TABLE INDEX 32:M2
      No such file or directory
```
