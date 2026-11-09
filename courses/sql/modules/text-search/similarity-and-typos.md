---
id: similarity-and-typos
title: "Similarity and typos"
summary: "Trigram similarity with a threshold you can defend, two index kinds for it, accent folding, and the edit distance that has no index at all."
minutes: 45
objectives:
  - "Read a trigram similarity score and explain where the number comes from"
  - "Choose a similarity threshold from a table of counts rather than a feeling"
  - "Index similarity with GIN and with GiST and say what each one can answer"
  - "Fold accents in an index and in a text search configuration"
  - "Name what edit distance and the phonetic codes are for, and what they cost"
---

The four lessons before this one compared a stem against a stem. That works when
both sides are spelled the way the dictionary expects, and it fails completely
when they are not. A stemmer turns pangolin into pangolin and pangolim into
pangolim, and nothing in a vector says those two are nearly the same word. A
search box has to deal with the second spelling, because somebody typed it.

This lesson is about the other kind of closeness. Three different questions get
asked about two strings that are not equal, and they have three different
answers. How many of their three letter runs do they share, which is trigram
similarity. How many single character edits turn one into the other, which is
edit distance. Do they sound the same when read out, which is a phonetic code.
None of the three is in the server by default, and all three arrive as
extensions, which the module on [[extensions]] goes through properly.

The lab is one table of fifty thousand and sixteen words. Fifty thousand of them
are the first eight characters of a hash, so they are made only of the sixteen
hexadecimal characters, and that alphabet has no g, no l, no i, no n, no o and
no p in it. Nothing in those fifty thousand rows can be accidentally close to
the word this lesson searches for, so every count printed below is a count of
the sixteen rows that were planted on purpose. The table is big enough that the
planner will use an index, which is the whole reason it is not a handful of
rows written out in the query.

## The three ways to be close

Five extensions in the catalogue are about comparing text that is not equal.
None of them is installed on a stock server.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select name, default_version, coalesce(installed_version, 'not installed') as installed from pg_available_extensions where name in ('pg_trgm', 'unaccent', 'fuzzystrmatch', 'citext', 'btree_gist') order by name"
btree_gist|1.8|not installed
citext|1.8|not installed
fuzzystrmatch|1.2|not installed
pg_trgm|1.6|not installed
unaccent|1.1|not installed
```

The two this lesson does not use are worth naming anyway. The first provides a
type that compares without regard to case, which is one specific fold done by
the type rather than by the query. The last provides the index support that
lets a tree index answer an exclusion constraint, and it turned up in the
previous lesson for a different reason. The three in the middle are the subject
here, and they install without arguments.

```console runnable
$ psql -w -d learner -q -c "create extension pg_trgm" -c "create extension unaccent" -c "create extension fuzzystrmatch"
```

Each one is a set of functions, and the counts say how much is in each.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select e.extname, count(*) as functions from pg_depend d join pg_extension e on e.oid = d.refobjid join pg_proc p on p.oid = d.objid where d.classid = 'pg_proc'::regclass and e.extname in ('pg_trgm', 'unaccent', 'fuzzystrmatch') group by e.extname order by e.extname"
fuzzystrmatch|11
pg_trgm|31
unaccent|4
```

Thirty one functions is a lot for one extension, and most of that is the
similarity family in its several spellings. The operators are the part worth
reading, because the operators are what an index can serve.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select o.oprname, o.oprleft::regtype, o.oprright::regtype, o.oprresult::regtype from pg_depend d join pg_extension e on e.oid = d.refobjid join pg_operator o on o.oid = d.objid where d.classid = 'pg_operator'::regclass and e.extname = 'pg_trgm' order by o.oprname"
%|text|text|boolean
%>|text|text|boolean
%>>|text|text|boolean
<%|text|text|boolean
<->|text|text|real
<->>|text|text|real
<->>>|text|text|real
<<%|text|text|boolean
<<->|text|text|real
<<<->|text|text|real
```

Ten operators, five of which answer a boolean and five of which answer a real.
They are five questions written twice. The boolean `%` asks whether the
similarity of two strings is above a threshold, and the real `<->` is the
distance between them. The boolean `<%` asks the same question about the best
run inside the right hand string, with `%>` being the same operator with its
arguments the other way round, and `<<->` is that distance, with `<->>` its
commuted form. The boolean `<<%` and the real `<<<->` are the strict version of
that pair, where only whole words count, with `%>>` and `<->>>` commuted.

The thresholds those boolean operators read are settings, and the settings have
a habit worth knowing about. A fresh session does not have them.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(*) as settings_before from pg_settings where name like 'pg_trgm%'" -c "select similarity('a', 'b') >= 0 as library_loaded" -c "select name, setting from pg_settings where name like 'pg_trgm%' order by name"
0
t
pg_trgm.similarity_threshold|0.3
pg_trgm.strict_word_similarity_threshold|0.5
pg_trgm.word_similarity_threshold|0.6
```

Three readings in one session. The count of settings whose name begins with the
extension's name is zero. Then a single call to one of the extension's functions
returns something, which is all that command does. Then the same catalogue query
finds three settings with their default values, which are three tenths for the
plain similarity, half for the strict word similarity and three fifths for the
word similarity. The settings did not exist until the shared library was loaded,
and the library is loaded by the first call into it. This is why a script that
sets one of these settings before touching the extension fails with an unknown
parameter, and the fix is to call a function first or to list the library in the
server configuration.

One more catalogue reading before the measurements, because it decides a whole
section later on.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select p.proname, p.pronargs, p.provolatile from pg_proc p where p.proname in ('unaccent', 'similarity', 'show_trgm', 'levenshtein') order by p.proname, p.pronargs"
levenshtein|2|i
levenshtein|5|i
show_trgm|1|i
similarity|2|i
unaccent|1|s
unaccent|2|s
```

Both spellings of the edit distance function, the trigram display function and
the similarity function are immutable, which means the server may evaluate them
at plan time and may index them. Both spellings of the accent folding function
are only stable. That single letter is the reason the accent section below has
to build a wrapper before it can build an index.

## What a trigram is

A trigram is three consecutive characters. The display function shows exactly
what the extension sees.

```console runnable
$ psql -w -d learner -q -tA -c "select show_trgm('hello')"
{"  h"," he",ell,hel,llo,"lo "}
```

Six trigrams for a five letter word. The word is padded with two spaces in front
and one behind before it is cut up, which is why there are six rather than
three, and the padding is what makes the beginning and the end of a word count
for more than the middle. The array is printed with the entries that contain a
space quoted, which is the ordinary way an array of text is printed and not
anything special about trigrams.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select array_length(show_trgm('hello'), 1) as trigrams, length('hello') as letters"
6|5
```

Six trigrams, five letters. The rule for a word of n letters is n plus one.

```console runnable
$ psql -w -d learner -q -tA -c "select show_trgm('hello world')"
{"  h","  w"," he"," wo",ell,hel,"ld ",llo,"lo ",orl,rld,wor}
```

Two words give twelve, which is six plus six. Each word is padded on its own and
the space between them is not part of any trigram, so a phrase is the trigrams
of its words and nothing else.

```console runnable
$ psql -w -d learner -q -tA -c "select show_trgm('a')"
{"  a"," a "}
```

One letter gives two.

```console runnable
$ psql -w -d learner -q -tA -c "select show_trgm('')"
{}
```

The empty string gives an empty array rather than a null, which matters because
an empty array compares against another array without raising.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select show_trgm('Hello-World') = show_trgm('hello world') as the_same_trigrams"
t
```

Case is folded and anything that is not a letter or a digit is a separator, so a
hyphenated word and the two words spelled with a space in between produce the
same set. That is the first thing trigram similarity gets right that an equality
test does not.

With the sets in hand the score is arithmetic. It is the number of trigrams the
two strings share divided by the number of distinct trigrams in the two of them
together.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select similarity('hello', 'hello') as same, similarity('hello', 'hallo') as one_letter, similarity('hello', 'hell') as shorter, similarity('hello', 'world') as unrelated, similarity('hello', '') as empty"
1|0.33333334|0.5714286|0|0
```

Five readings. The same string against itself is one. One substituted letter
takes two words of five letters down to a third, because the changed letter is
in three of the six trigrams on each side, leaving three shared out of nine
distinct. One letter shorter is four shared out of seven. An unrelated
word of the same length shares nothing and scores zero, and so does the empty
string. The return type is a real rather than a numeric, which is why the
printed numbers have eight significant digits and no more.

The numbers for a misspelled word are the reason the subject exists.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select w, round(similarity('pangolin', w)::numeric, 4) as sim from (values ('pangolin'), ('pangoline'), ('pangolins'), ('pangolim'), ('pangoln'), ('panolin'), ('penguin'), ('pangea')) v(w) order by similarity('pangolin', w) desc, w"
pangolin|1.0000
pangoline|0.7273
pangolins|0.7273
pangolim|0.6364
pangoln|0.5455
panolin|0.5455
pangea|0.3333
penguin|0.1333
```

Eight spellings against the right one, rounded to four places for reading. The
real spelling is one. A letter added to the end is just over seven tenths, and
so is a plural. A substituted last letter is nearly two thirds. A dropped letter
and a dropped letter in the middle are both near five ninths. A word that sounds
similar and shares two letters is just over an eighth, and a shorter word that
shares a prefix is a third. Everything a person is likely to type is above half,
and the two words that are different words are below it. That gap is where a
threshold goes.

## The threshold

The boolean operator does not take the threshold as an argument. It reads a
setting, and there is a function that prints the one it reads.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select show_limit() as threshold"
0.3
```

Three tenths, the same number the catalogue printed. The operator compares
against it.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select ('hello' % 'hallo') as above, ('hello' % 'world') as below"
t|f
```

One substituted letter is above three tenths and an unrelated word is not.

```console runnable
$ psql -w -d learner -q -c "set pg_trgm.similarity_threshold = 0.8" -c "select ('hello' % 'hallo') as above_at_0_8, show_limit() as threshold"
 above_at_0_8 | threshold 
--------------+-----------
 f            |       0.8
(1 row)
```

Setting the threshold in the same session changes the answer the operator gives
and the number the function prints. The two commands run in one session because
they are two arguments to one invocation of the client, which is the only way to
see a setting take effect. This is the same arrangement the one argument
conversion function had in the previous lessons, and it has the same
consequence. The operator is not a fixed test. Two clients with two different
settings get two different answers from the same query, and an index that serves
the operator has to be able to serve it at any threshold.

## Words inside a longer string

Plain similarity compares two whole strings, which is wrong when one of them is
a sentence and the other is a word.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select round(similarity('pangolin', 'the pangolin eats ants')::numeric, 4) as whole_string, round(word_similarity('pangolin', 'the pangolin eats ants')::numeric, 4) as best_word, round(strict_word_similarity('pangolin', 'the pangolin eats ants')::numeric, 4) as whole_words"
0.4091|1.0000|1.0000
```

Three functions, one pair of inputs. The whole string comparison is about four
tenths, because the sentence has trigrams the word does not and they all count
against it. The word similarity is one, because it looks for the best run of
characters inside the longer string and finds the word exactly. The strict word
similarity is also one, because that best run happens to be a whole word.

The difference between the last two shows up when the run is not a whole word.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select round(similarity('pangolin', 'pangolinesque')::numeric, 4) as sim, round(word_similarity('pangolin', 'pangolinesque')::numeric, 4) as word_sim, round(strict_word_similarity('pangolin', 'pangolinesque')::numeric, 4) as strict_sim"
0.5333|0.8889|0.5333
```

A word with a suffix glued on. Plain similarity is just over half. Word
similarity is nearly nine tenths, because the first eight characters of the
longer string are the search word. Strict word similarity drops back to the
plain number, because it will only consider runs that start and end at a word
boundary, and there is no such run here. The strict one is what a search over
names wants and the loose one is what a search over free text wants.

Each boolean operator has a distance beside it, and the distance is one minus
the similarity.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select round(('hello' <-> 'hallo')::numeric, 4) as distance, round((1 - similarity('hello', 'hallo'))::numeric, 4) as one_minus_similarity"
0.6667|0.6667
```

Two expressions, one number twice.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select round(('pangolin' <<-> 'the pangolin eats ants')::numeric, 4) as word_distance, round(('pangolin' <<<-> 'the pangolin eats ants')::numeric, 4) as strict_word_distance"
0.0000|0.0000
```

Both word distances against the sentence are zero, because both word
similarities were one. The reason to care about the distance spelling at all is
that a distance can be used in an order by and a boolean cannot, which is the
whole of the nearest neighbour section below.

## A table, and a threshold you can defend

The table is two columns. Fifty thousand rows of hexadecimal noise, and sixteen
rows planted by hand.

```console runnable
$ psql -w -d learner -q -c "create table sm_t2 (id int primary key, word text)"
```

```console runnable
$ psql -w -d learner -q -c "insert into sm_t2 select g, substr(md5(g::text), 1, 8) from generate_series(1, 50000) g"
```

```console runnable
$ psql -w -d learner -q -c "insert into sm_t2 values (50001, 'pangolin'), (50002, 'pangoline'), (50003, 'pangolins'), (50004, 'pangolim'), (50005, 'pangoln'), (50006, 'panolin'), (50007, 'penguin'), (50008, 'pangea'), (50009, 'the pangolin eats ants'), (50010, 'a pangolim with a typo'), (50011, 'nothing to do with it'), (50012, 'cafe'), (50013, U&'caf\00E9'), (50014, 'naive'), (50015, U&'na\00EFve'), (50016, U&'r\00E9sum\00E9')"
```

The sixteen planted rows are the eight spellings from the section above, two
sentences, a row that has nothing to do with any of it, and five rows that exist
for the accent section later. Two of those five are written with escapes for the
characters that are not ASCII, which is how a non ASCII character gets into this
course at all.

```console runnable
$ psql -w -d learner -q -c "vacuum (analyze) sm_t2"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(*) as rows_loaded, pg_relation_size('sm_t2') as table_bytes, pg_size_pretty(pg_relation_size('sm_t2')) as readable from sm_t2"
50016|2220032|2168 kB
```

Fifty thousand and sixteen rows in a little over two megabytes.

Now the measurement that a threshold argument should be made from. The same
count at six thresholds.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select 0.2 as threshold, count(*) as rows_above from sm_t2 where similarity(word, 'pangolin') >= 0.2 union all select 0.3, count(*) from sm_t2 where similarity(word, 'pangolin') >= 0.3 union all select 0.4, count(*) from sm_t2 where similarity(word, 'pangolin') >= 0.4 union all select 0.5, count(*) from sm_t2 where similarity(word, 'pangolin') >= 0.5 union all select 0.6, count(*) from sm_t2 where similarity(word, 'pangolin') >= 0.6 union all select 0.7, count(*) from sm_t2 where similarity(word, 'pangolin') >= 0.7 order by 1"
0.2|9
0.3|9
0.4|7
0.5|6
0.6|4
0.7|3
```

Read the shape rather than the numbers. From two tenths to three tenths nothing
changes, so anything below three tenths buys nothing here and only costs rows in
a corpus where the noise is real words. From three tenths to four tenths two
rows drop out. From four tenths to half one more goes. The step from half to
three fifths loses two, and the step to seven tenths loses one more. The rows
behind those steps are the point.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select word, round(similarity(word, 'pangolin')::numeric, 4) as sim from sm_t2 order by similarity(word, 'pangolin') desc, word limit 10"
pangolin|1.0000
pangoline|0.7273
pangolins|0.7273
pangolim|0.6364
pangoln|0.5455
panolin|0.5455
the pangolin eats ants|0.4091
pangea|0.3333
a pangolim with a typo|0.3043
penguin|0.1333
```

The ten best. At three tenths the result holds the five real misspellings, the
two sentences and a word that is not the word at all. At half the two sentences
and that word are gone and the five misspellings remain. At three fifths two of
the five misspellings go with them. For a search box over this data half is the
number to defend, and the defence is this table rather than a feeling. For a
sentence, the word operators from the previous section are the better tool and
the threshold for them is a different setting.

The counts the operator gives match the counts the function gave.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(*) as matches_at_the_default from sm_t2 where word % 'pangolin'"
9
```

```console runnable
$ psql -w -d learner -q -c "set pg_trgm.similarity_threshold = 0.5" -c "select count(*) as matches_at_0_5 from sm_t2 where word % 'pangolin'"
 matches_at_0_5 
----------------
              6
(1 row)
```

Nine at the default and six at half, which are the rows for three tenths and
half in the table above. The operator and the function agree because the
operator is the function with a comparison.

What it costs with no index is a sequential scan.

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select word from sm_t2 where word % 'pangolin'" 2>&1 | grep -v "Time:"
                  QUERY PLAN                  
----------------------------------------------
 Seq Scan on sm_t2 (actual rows=9.00 loops=1)
   Filter: (word % 'pangolin'::text)
   Rows Removed by Filter: 50007
(5 rows)
```

Nine rows found and fifty thousand and seven removed by the filter, which is
every other row in the table. The similarity of each row against the search word
was computed and thrown away.

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers) select word from sm_t2 where word % 'pangolin'" 2>&1 | grep "shared hit" | head -1
   Buffers: shared hit=271
```

Two hundred and seventy one buffers, which is the whole table. This is the
number the next section is about.

## Indexing similarity

The extension provides two operator classes, one for each of the index methods
that can hold a set. The inverted one comes first.

```console runnable
$ psql -w -d learner -q -c "create index sm_g1 on sm_t2 using gin (word gin_trgm_ops)"
```

The operator class has to be named. The default class for a text column is the
tree one, which answers equality and ordering and knows nothing about
similarity, so an index created without naming the class is a different index
answering different questions. The module on [[the-other-index-types]] is where
the methods themselves are gone through.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select pg_relation_size('sm_t2') as table_bytes, pg_relation_size('sm_g1') as index_bytes"
2220032|1900544
```

The index is most of the size of the table, which is what an index holding every
trigram of every row looks like. Fifty thousand rows of eight characters is four
hundred and fifty thousand trigrams, and the index has an entry per distinct
trigram with the rows listed under it.

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select word from sm_t2 where word % 'pangolin'" 2>&1 | grep -v "Time:"
                         QUERY PLAN                          
-------------------------------------------------------------
 Bitmap Heap Scan on sm_t2 (actual rows=9.00 loops=1)
   Recheck Cond: (word % 'pangolin'::text)
   Heap Blocks: exact=1
   ->  Bitmap Index Scan on sm_g1 (actual rows=9.00 loops=1)
         Index Cond: (word % 'pangolin'::text)
         Index Searches: 1
(8 rows)
```

The same query that read the whole table is now a bitmap scan. The index found
nine rows, the heap read one block, and the recheck condition is the operator
itself because the index is lossy and the exact similarity has to be computed
again on the rows it returns.

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers) select word from sm_t2 where word % 'pangolin'" 2>&1 | grep "shared hit" | head -1
   Buffers: shared hit=20
```

Twenty buffers against two hundred and seventy one. That is the measurement the
index exists for.

A trigram index serves more than the similarity operator, and the next three
plans are the reason people install this extension even when they do not care
about similarity at all.

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select word from sm_t2 where word like '%angoli%'" 2>&1 | grep -v "Time:"
                         QUERY PLAN                          
-------------------------------------------------------------
 Bitmap Heap Scan on sm_t2 (actual rows=6.00 loops=1)
   Recheck Cond: (word ~~ '%angoli%'::text)
   Heap Blocks: exact=1
   ->  Bitmap Index Scan on sm_g1 (actual rows=6.00 loops=1)
         Index Cond: (word ~~ '%angoli%'::text)
         Index Searches: 1
(8 rows)
```

A pattern with a wildcard at both ends uses the index. The condition in the
index scan is the pattern operator, not the similarity one. This works because
the server can cut the pattern into trigrams, look each one up, and intersect
the lists, which is exactly what the index is for.

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select word from sm_t2 where word ilike '%ANGOLI%'" 2>&1 | grep -v "Time:"
                         QUERY PLAN                          
-------------------------------------------------------------
 Bitmap Heap Scan on sm_t2 (actual rows=6.00 loops=1)
   Recheck Cond: (word ~~* '%ANGOLI%'::text)
   Heap Blocks: exact=1
   ->  Bitmap Index Scan on sm_g1 (actual rows=6.00 loops=1)
         Index Cond: (word ~~* '%ANGOLI%'::text)
         Index Searches: 1
(8 rows)
```

The case insensitive spelling of the same pattern works the same way, because
the trigrams in the index were lower cased when they were extracted.

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select word from sm_t2 where word like '%an%'" 2>&1 | grep -v "Time:"
                  QUERY PLAN                  
----------------------------------------------
 Seq Scan on sm_t2 (actual rows=9.00 loops=1)
   Filter: (word ~~ '%an%'::text)
   Rows Removed by Filter: 50007
(5 rows)
```

A pattern with only two characters between the wildcards is a sequential scan.
Two characters are not a trigram, so there is nothing to look up, and nothing in
the plan or the result says the index was skipped. A pattern search that is
sometimes fast and sometimes not is usually this.

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select word from sm_t2 where word ~ '^pangoli'" 2>&1 | grep -v "Time:"
                         QUERY PLAN                          
-------------------------------------------------------------
 Bitmap Heap Scan on sm_t2 (actual rows=4.00 loops=1)
   Recheck Cond: (word ~ '^pangoli'::text)
   Rows Removed by Index Recheck: 2
   Heap Blocks: exact=1
   ->  Bitmap Index Scan on sm_g1 (actual rows=6.00 loops=1)
         Index Cond: (word ~ '^pangoli'::text)
         Index Searches: 1
(9 rows)
```

A regular expression anchored at the front is served too, with four rows found
from six index rows and two removed by the recheck. The recheck is what makes
the answer right. The index knows which rows contain the trigrams of the
pattern, and whether the pattern actually matches is a question only the row can
answer.

What the inverted index cannot do is produce an order.

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select word from sm_t2 order by word <-> 'pangolin' limit 5" 2>&1 | grep -v "Time:"
                          QUERY PLAN                          
--------------------------------------------------------------
 Limit (actual rows=5.00 loops=1)
   ->  Sort (actual rows=5.00 loops=1)
         Sort Key: ((word <-> 'pangolin'::text))
         Sort Method: top-N heapsort  Memory: 25kB
         ->  Seq Scan on sm_t2 (actual rows=50016.00 loops=1)
(7 rows)
```

The five closest words are found by sorting every row in the table. The sort
reads fifty thousand and sixteen rows through a top-N heapsort, and the index is
not in the plan at all, because an inverted index has no idea which of two rows
is closer to anything. For that there is the other method.

```console runnable
$ psql -w -d learner -q -c "create index sm_s1 on sm_t2 using gist (word gist_trgm_ops)"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select pg_relation_size('sm_g1') as gin_bytes, pg_relation_size('sm_s1') > pg_relation_size('sm_g1') as the_tree_index_is_larger"
1900544|t
```

The tree index is the larger of the two here, which is not a general rule and
depends on the data.

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select word from sm_t2 order by word <-> 'pangolin' limit 5" 2>&1 | grep -v "Time:"
                            QUERY PLAN                            
------------------------------------------------------------------
 Limit (actual rows=5.00 loops=1)
   ->  Index Scan using sm_s1 on sm_t2 (actual rows=5.00 loops=1)
         Order By: (word <-> 'pangolin'::text)
         Index Searches: 1
(6 rows)
```

The same query is now an index scan with an order by line, and five rows came
out of the index in distance order with no sort anywhere. This is the one thing
only the tree index can do, and it is the reason to build one. A nearest
neighbour query needs no threshold at all, which makes it the right shape for a
suggestion list where you always want five answers.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select word, round((word <-> 'pangolin')::numeric, 4) as distance from sm_t2 order by word <-> 'pangolin', word limit 5"
pangolin|0.0000
pangoline|0.2727
pangolins|0.2727
pangolim|0.3636
pangoln|0.4545
```

The five nearest with their distances. The second column of the ordering is
there because two of the words are exactly the same distance away, and a tie
inside an index scan comes back in whatever order the index holds it.

The tree index can also answer the boolean operator.

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select word from sm_t2 where word % 'pangolin'" 2>&1 | grep -v "Time:"
                         QUERY PLAN                          
-------------------------------------------------------------
 Bitmap Heap Scan on sm_t2 (actual rows=9.00 loops=1)
   Recheck Cond: (word % 'pangolin'::text)
   Heap Blocks: exact=1
   ->  Bitmap Index Scan on sm_s1 (actual rows=9.00 loops=1)
         Index Cond: (word % 'pangolin'::text)
         Index Searches: 1
(8 rows)
```

With both indexes in place the planner picked the tree one for the plain
similarity query. That is a cost decision rather than a rule, and the nine rows
and one heap block are the same as the inverted index gave.

```console runnable
$ psql -w -d learner -q -c "set pg_trgm.similarity_threshold = 0.6" -c "explain (analyze, timing off, costs off, buffers off) select word from sm_t2 where word % 'pangolin'" 2>&1 | grep -v "Time:"
                         QUERY PLAN                          
-------------------------------------------------------------
 Bitmap Heap Scan on sm_t2 (actual rows=4.00 loops=1)
   Recheck Cond: (word % 'pangolin'::text)
   Heap Blocks: exact=1
   ->  Bitmap Index Scan on sm_s1 (actual rows=4.00 loops=1)
         Index Cond: (word % 'pangolin'::text)
         Index Searches: 1
(8 rows)
```

The threshold is pushed into the index. At three fifths the index itself returns
four rows rather than nine, so a higher threshold is not just a filter applied
afterwards, it is less work. This is why the operator reading a setting is
workable at all.

The word similarity operator is indexable too, in its commuted spelling.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(*) as word_matches from sm_t2 where 'pangolin' <% word"
7
```

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select word from sm_t2 where 'pangolin' <% word" 2>&1 | grep -v "Time:"
                         QUERY PLAN                          
-------------------------------------------------------------
 Bitmap Heap Scan on sm_t2 (actual rows=7.00 loops=1)
   Filter: ('pangolin'::text <% word)
   Rows Removed by Filter: 1
   Heap Blocks: exact=1
   ->  Bitmap Index Scan on sm_s1 (actual rows=8.00 loops=1)
         Index Cond: (word %> 'pangolin'::text)
         Index Searches: 1
(9 rows)
```

Seven rows, and the index condition is the commuted operator with the arguments
the other way round. The index returned eight rows and one was removed by the
filter, because the index can only answer the commuted form approximately.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select word, round(word_similarity('pangolin', word)::numeric, 4) as word_sim, round(similarity('pangolin', word)::numeric, 4) as sim from sm_t2 where 'pangolin' <% word order by word_similarity('pangolin', word) desc, word"
pangolin|1.0000|1.0000
the pangolin eats ants|1.0000|0.4091
pangoline|0.8889|0.7273
pangolins|0.8889|0.7273
a pangolim with a typo|0.7778|0.3043
pangolim|0.7778|0.6364
pangoln|0.6667|0.5455
```

The seven rows with both scores beside each other. The sentence holding the word
scores one by word similarity and about four tenths by plain similarity, and the
sentence holding the misspelling scores over three quarters by word similarity
and under a third by the plain one. A search box over free text wants this
column. A deduplication job over names wants the other one.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select indexrelname, idx_scan from pg_stat_user_indexes where relname = 'sm_t2' order by indexrelname"
sm_g1|5
sm_s1|7
sm_t2_pkey|0
```

Five scans of the inverted index and seven of the tree one, with no scans of the
primary key, which is the tally of everything above.

## Accents

An accent is not a typo, and folding one is not a similarity question. It has
its own extension, and the function is the whole of it.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select unaccent(U&'caf\00E9') as one_word, unaccent(U&'\00C9lan') as capital, unaccent('plain') as untouched, unaccent(U&'na\00EFve r\00E9sum\00E9') as two_words"
cafe|Elan|plain|naive resume
```

Four inputs. An accented word comes back without the accent. A capital with an
accent comes back as a capital, so the function folds accents and not case. A
word with nothing to fold comes back as it was. A string of two words is folded
word by word, because the function works a character at a time and has no idea
what a word is.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select unaccent('unaccent', U&'caf\00E9') as named_dictionary, ts_lexize('unaccent', U&'caf\00E9') as through_the_dictionary, ts_lexize('unaccent', 'plain') as a_word_with_no_accent"
cafe|{cafe}|
```

Three spellings of the same thing. The two argument form names the dictionary to
use, which is the form that matters for the index below. The dictionary can also
be called the way every text search dictionary is called, and it answers an
array with one lexeme in it. A word with no accent in it comes back as nothing
at all from that spelling, which is the null a dictionary returns when it has
nothing to say, and is exactly how a chain of dictionaries knows to try the next
one. That is the same three way answer the module on [[extensions]] will meet
again in other dictionaries.

The dictionary is a rules file, and it holds more than accents.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select unaccent(U&'\00A9') = U&'\00A9' as copyright_sign_unchanged, unaccent(U&'\00DF') as sharp_s, unaccent(U&'\0141') as crossed_l"
f|ss|L
```

Three characters that are not accented letters. The copyright sign does not come
back unchanged, so the comparison is false. The German sharp s becomes two
letters, which is a rule that makes one character into two. The crossed Polish L
becomes a plain L. Anybody who thinks of this as an accent stripper will be
surprised by the first of those three, and the way to find out what it does to a
character is to ask it.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(*) as rules from regexp_split_to_table(pg_read_file('/usr/share/postgresql/18/tsearch_data/unaccent.rules'), E'\n') t where t <> ''"
2661
```

Two thousand six hundred and sixty one rules in the file the stock server ships.
It lives in the shared data directory beside the stop word lists from the
lesson on configurations, and it is a plain text file that can be read.

Here is why the folding has to be in an index rather than in a query.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select (select count(*) from sm_t2 where word = 'cafe') as written_plainly, (select count(*) from sm_t2 where unaccent(word) = 'cafe') as folded, (select count(*) from sm_t2 where word like 'caf%') as by_prefix"
1|2|10
```

Three counts over the lab table. One row holds the word written plainly. Two
rows fold to it, which is that row and the accented one. Ten rows begin with the
same three letters, because eight of the fifty thousand hexadecimal words happen
to start that way. A prefix search is not a fold. It misses nothing here but it
catches eight rows that have nothing to do with the question, and over real data
it does both.

The obvious index is refused.

```console runnable
$ psql -w -d learner -q -c "create index sm_e1 on sm_t2 (unaccent(word))" 2>&1
ERROR:  functions in index expression must be marked IMMUTABLE
```

The function is stable rather than immutable, which the catalogue said at the
top of this lesson. It is stable because the one argument form looks the
dictionary up by name through the search path at run time, and a function whose
answer can change is not allowed in an index. This is the same refusal the one
argument conversion function gives, and it has the same fix.

```console runnable
$ psql -w -d learner -q -c "create function sm_unaccent(t text) returns text language sql immutable return unaccent('unaccent', t)"
```

A wrapper of my own, declared immutable, naming the dictionary so there is
nothing left to look up. It is written in the standard body form, which needs no
dollar quoting and lets the parameter be referred to by name.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select p.proname, p.provolatile, pg_get_function_arguments(p.oid) as arguments, pg_get_function_result(p.oid) as returns from pg_proc p where p.proname = 'sm_unaccent'"
sm_unaccent|i|t text|text
```

The catalogue agrees that it is immutable, takes one text argument and returns
text. Declaring a function immutable is a promise rather than a check, and the
promise here is that the named dictionary will not be changed under the index.
Changing that dictionary's rules file and restarting the server would leave the
index holding answers the function no longer gives, and nothing would complain.

```console runnable
$ psql -w -d learner -q -c "create index sm_e1 on sm_t2 (sm_unaccent(word))"
```

```console runnable
$ psql -w -d learner -q -c "vacuum (analyze) sm_t2"
```

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from sm_t2 where sm_unaccent(word) = 'cafe'" 2>&1 | grep -v "Time:"
                         QUERY PLAN                         
------------------------------------------------------------
 Index Scan using sm_e1 on sm_t2 (actual rows=2.00 loops=1)
   Index Cond: (sm_unaccent(word) = 'cafe'::text)
   Index Searches: 1
(5 rows)
```

An index scan on the expression, two rows. The query has to write the expression
exactly as the index holds it, which is the same rule every index on an
expression has.

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from sm_t2 where sm_unaccent(word) = sm_unaccent(U&'caf\00E9')" 2>&1 | grep -v "Time:"
                         QUERY PLAN                         
------------------------------------------------------------
 Index Scan using sm_e1 on sm_t2 (actual rows=2.00 loops=1)
   Index Cond: (sm_unaccent(word) = 'cafe'::text)
   Index Searches: 1
(5 rows)
```

The same plan with the accented spelling written on the right hand side. The
index condition shows the folded constant, because the wrapper is immutable and
the server evaluated it while planning. That constant folding is the second
thing the immutable declaration buys, after permission to index at all.

An equality index on the folded expression answers an exact question. A trigram
index on the same expression answers a fuzzy one.

```console runnable
$ psql -w -d learner -q -c "create index sm_g2 on sm_t2 using gin (sm_unaccent(word) gin_trgm_ops)"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select pg_relation_size('sm_e1') as equality_index, pg_relation_size('sm_g2') as trigram_index"
1589248|1900544
```

```console runnable
$ psql -w -d learner -q -c "set pg_trgm.similarity_threshold = 0.4" -c "explain (analyze, timing off, costs off, buffers off) select id from sm_t2 where sm_unaccent(word) % sm_unaccent(U&'caf\00E9')" 2>&1 | grep -v "Time:"
                          QUERY PLAN                           
---------------------------------------------------------------
 Bitmap Heap Scan on sm_t2 (actual rows=2.00 loops=1)
   Recheck Cond: (sm_unaccent(word) % 'cafe'::text)
   Rows Removed by Index Recheck: 231
   Heap Blocks: exact=160
   ->  Bitmap Index Scan on sm_g2 (actual rows=233.00 loops=1)
         Index Cond: (sm_unaccent(word) % 'cafe'::text)
         Index Searches: 1
(9 rows)
```

This is the honest reading of the section. At four tenths the index returned two
hundred and thirty three rows, two hundred and thirty one of which were thrown
away by the recheck, and the heap read a hundred and sixty blocks to do it. A
four letter word has five trigrams and three of them are padding, so the search
is for a handful of very common entries and the index is barely selective. The
plan is still cheaper than the whole table, and it is a long way from the one
heap block the eight letter search needed. Short search terms are where a
trigram index is weakest.

```console runnable
$ psql -w -d learner -q -c "set pg_trgm.similarity_threshold = 0.4" -c "select id, sm_unaccent(word) as folded, round(similarity(sm_unaccent(word), 'cafe')::numeric, 4) as sim from sm_t2 where sm_unaccent(word) % 'cafe' order by id"
  id   | folded |  sim   
-------+--------+--------
 50012 | cafe   | 1.0000
 50013 | cafe   | 1.0000
(2 rows)
```

The two rows it was looking for, both folding to the same four letters, both
scoring one.

## Accents in a configuration

The index above folds a column so an equality or a similarity can find it. A
full text search needs the fold to happen inside the conversion, which means the
dictionary goes into a configuration.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select to_tsvector('english', U&'caf\00E9s and r\00E9sum\00E9s') = to_tsvector('english', 'cafes and resumes') as the_stock_configuration_agrees"
f
```

The stock configuration for English does not fold accents, so an accented
document and the plain spelling of the same words produce different vectors.

```console runnable
$ psql -w -d learner -q -c "create text search configuration sm_cfg (copy = english)"
```

```console runnable
$ psql -w -d learner -q -c "alter text search configuration sm_cfg alter mapping for word, asciiword, hword, asciihword with unaccent, english_stem"
```

A copy of the stock configuration with the four kinds of word token remapped to
the folding dictionary followed by the stemmer. The order is the point. The
folding dictionary answers the tokens it has a rule for and passes the rest
along as nothing, and the stemmer behind it answers everything else.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select to_tsvector('sm_cfg', U&'caf\00E9s and r\00E9sum\00E9s') as with_unaccent, to_tsvector('sm_cfg', U&'caf\00E9s and r\00E9sum\00E9s') = to_tsvector('english', 'cafes and resumes') as now_agrees"
'cafe':1 'resum':3|t
```

The vector from the accented sentence now holds the plain lexemes, and it is
equal to the vector the stock configuration produces from the plain spelling.
The stop word in the middle is gone from both, which is the stemmer's list doing
its usual job.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select alias, dictionaries from ts_debug('sm_cfg', 'cafes') limit 1"
asciiword|{unaccent,english_stem}
```

The debug function names both dictionaries in the order they will be asked, and
that list is the only place the server will tell you what a token is actually
going through.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select to_tsvector('sm_cfg', U&'caf\00E9') @@ to_tsquery('sm_cfg', 'cafe') as with_the_configuration, to_tsvector('english', U&'caf\00E9') @@ to_tsquery('english', 'cafe') as without_it"
t|f
```

The question answered both ways. With the configuration an accented document
matches a query written without the accent, and with the stock configuration it
does not. A column indexed with one configuration and queried with the other
gives the second answer silently, which is the argument for naming the
configuration in both places.

Accent folding is also a collation question, and the module on [[localization]]
is where that side of it lives. A collation folds for comparison and sorting
without touching what is stored, and a dictionary folds what goes into a vector.
The two are different mechanisms answering the same complaint.

## Edit distance and the phonetic codes

The third extension holds the other two ways of being close. Edit distance
counts the single character changes between two strings.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select levenshtein('hello', 'hallo') as one_substitution, levenshtein('hello', 'hell') as one_deletion, levenshtein('hello', 'helloo') as one_insertion, levenshtein('hello', 'world') as unrelated, levenshtein('hello', 'hello') as same"
1|1|1|4|0
```

Five pairs. One substitution, one deletion and one insertion each cost one. Two
unrelated words of five letters cost four. A word against itself costs nothing.
That is a different number from similarity in a useful way, because it is a
count of mistakes rather than a proportion of shared runs, and a count of
mistakes is what a typing error actually is.

The costs are arguments.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select levenshtein('hello', 'hallo', 1, 1, 1) as all_one, levenshtein('hello', 'hallo', 1, 1, 5) as expensive_substitution, levenshtein_less_equal('hello', 'world', 2) as capped_at_two"
1|2|3
```

Three readings. The three argument costs for insertion, deletion and
substitution set to one each give the same answer as the two argument form, so
those are the defaults. Making a substitution cost five changes the answer to
two, because at that price the cheapest way to change a letter is to delete it
and insert the other one at a cost of one each. The capped form takes a maximum
and gives up once the distance passes it, returning one more than the cap rather
than the real distance, which here is three for a pair whose real distance is
four. The cap is how the function is made cheap, since the work is proportional
to the product of the two lengths and the cap bounds it.

There is a hard limit on the input.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select length(repeat('a', 256)) as input_length, levenshtein(repeat('a', 256), repeat('b', 256)) as distance" 2>&1
ERROR:  levenshtein argument exceeds maximum length of 255 characters
```

Two hundred and fifty five characters. A paragraph cannot be compared this way
at all, which is the strongest argument for keeping edit distance for names,
codes and search terms and not pointing it at documents.

The phonetic codes answer the other question.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select soundex('smith') as smith, soundex('smyth') as smyth, soundex('smith') = soundex('smyth') as the_same_code, difference('smith', 'smyth') as closeness, difference('smith', 'pangolin') as not_close"
S530|S530|t|4|1
```

Two spellings of one surname produce the same four character code, and the
comparison is a plain equality on that code. The scoring function beside it
answers how many of the four characters of the two codes agree, on a scale of
zero to four, and an unrelated word scores one rather than zero because the
first character of a code is a letter and two words beginning with the same
sound agree there.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select metaphone('pangolin', 10) as metaphone, dmetaphone('pangolin') as dmetaphone, dmetaphone_alt('pangolin') as alternate, dmetaphone('smith') = dmetaphone('smyth') as names_agree"
PNKLN|PNKL|PNKL|t
```

Three more codes for the same input. The first is a longer code with a maximum
length given as an argument. The second and third are the two codes of the
double metaphone algorithm, which produces a primary and an alternate so that
two pronunciations of one spelling can both be matched, and for this word both
are the same. The two surnames agree under the double metaphone too.

Now the three measures put side by side on a pair where they disagree.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select soundex('pangolin') = soundex('penguin') as a_false_friend, round(similarity('pangolin', 'penguin')::numeric, 4) as what_trigrams_say, levenshtein('pangolin', 'penguin') as what_levenshtein_says"
f|0.1333|3
```

Two words that sound rather alike to a person. The phonetic codes say no,
because the consonants in the middle are different. Trigram similarity says an
eighth, which is almost nothing. Edit distance says three, which out of eight
characters is not close either. All three agree that these are different words
and they get there by three different routes, which is the point. Pick the
measure that matches the mistake. Typing errors are edit distance. Hearing and
spelling errors over names are phonetic. Partial matches, substrings and
rearranged words are trigrams.

The catch with edit distance is in the plan.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select count(*) as within_two_edits from sm_t2 where levenshtein(word, 'pangolin') <= 2"
6
```

```console runnable
$ psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select word from sm_t2 where levenshtein(word, 'pangolin') <= 2" 2>&1 | grep -v "Time:"
                      QUERY PLAN                      
------------------------------------------------------
 Seq Scan on sm_t2 (actual rows=6.00 loops=1)
   Filter: (levenshtein(word, 'pangolin'::text) <= 2)
   Rows Removed by Filter: 50010
(5 rows)
```

Six rows within two edits, found by reading all fifty thousand and sixteen rows
and computing the distance for each one. There is no index on that question and
there is no way to write one.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_opclass where opcname like '%trgm%') as trigram_operator_classes, (select count(*) from pg_opclass where opcname like '%levenshtein%') as edit_distance_operator_classes"
2|0
```

Two operator classes for trigrams and none for edit distance. An index needs an
operator class and an operator class needs operators, and edit distance is a
function with no operators at all. The usual arrangement in a real search box is
therefore both. A trigram index narrows fifty thousand rows to a handful, and
edit distance ranks the handful, because a function with no index is perfectly
affordable over nine rows.

## What the whole set costs

The tree index goes first, because what is left is the set a real table would
keep.

```console runnable
$ psql -w -d learner -q -c "drop index sm_s1"
```

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select indexrelname, pg_relation_size(indexrelid) as bytes, idx_scan from pg_stat_user_indexes where relname = 'sm_t2' order by indexrelname"
sm_e1|1589248|2
sm_g1|1900544|5
sm_g2|1900544|2
sm_t2_pkey|1138688|0
```

Three indexes on one column of one table. The equality index on the folded
expression is the smallest. The two inverted indexes are the same size as each
other and each is most of the size of the table. Beside them are the scan
counts, which are the only honest input to the question of whether an index is
worth keeping.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select pg_relation_size('sm_t2') as table_bytes, pg_indexes_size('sm_t2') as all_indexes, pg_size_pretty(pg_total_relation_size('sm_t2')) as readable_total"
2220032|6529024|8584 kB
```

The table is a little over two megabytes and its indexes are a little over six,
for a total of eight and a half. Three ways of asking a fuzzy question about one
column costs three times the column. That is the number to put in front of
anybody who wants a fourth.

## The same job in MySQL

MySQL has no trigram similarity, no edit distance and no accent folding
function. What it has instead is a default collation that already folds, which
is a completely different answer to the same complaint.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "select @@collation_connection as connection_collation, @@collation_server as server_collation, @@character_set_client as client_charset"
connection_collation	server_collation	client_charset
utf8mb4_0900_ai_ci	utf8mb4_0900_ai_ci	utf8mb4
```

The connection and the server both use the same collation, whose name ends in
two pairs of letters that mean accent insensitive and case insensitive. Every
comparison in the server goes through it unless something overrides it.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "select convert(unhex('636166c3a9') using utf8mb4) = 'cafe' as default_collation, convert(unhex('636166c3a9') using utf8mb4) collate utf8mb4_0900_as_cs = 'cafe' as accent_sensitive, convert(unhex('636166c3a9') using utf8mb4) collate utf8mb4_bin = 'cafe' as binary_collation, 'Cafe' = 'cafe' as case_insensitive"
default_collation	accent_sensitive	binary_collation	case_insensitive
1	0	0	1
```

Four comparisons of an accented word against the plain spelling. Under the
default collation they are equal. Under the accent sensitive collation of the
same character set they are not. Under the binary collation they are not. And
case is folded as well, which is the second pair of letters in the name.

```console runnable
$ mysql --default-character-set=utf8mb4 learner -e "select length(convert(unhex('636166c3a9') using utf8mb4)) as bytes, char_length(convert(unhex('636166c3a9') using utf8mb4)) as characters, hex(weight_string(convert(unhex('636166c3a9') using utf8mb4))) = hex(weight_string('cafe')) as the_same_sort_key"
bytes	characters	the_same_sort_key
5	4	1
```

The accented string is five bytes and four characters, and its sort key is
identical to the sort key of the plain spelling. That is where the fold lives.
It is not a function applied to the column, it is a property of the collation,
so it applies to equality, to ordering, to grouping and to a unique index
without anybody writing anything. The cost is that it cannot be turned off for
one query without naming another collation, and the gain is that nobody can
forget to apply it.

Typos are a different story.

```console runnable
$ mysql learner -e "select soundex('smith') as smith, soundex('smyth') as smyth, soundex('smith') = soundex('smyth') as the_same_code, soundex('pangolin') as pangolin, soundex('pangolin') = soundex('penguin') as a_false_friend"
smith	smyth	the_same_code	pangolin	a_false_friend
S530	S530	1	P5245	0
```

The phonetic code is there, with the same four character codes for the two
surnames and the same answer for the two words that only sound alike to a
person.

```console runnable
$ mysql learner -e "select 'smith' sounds like 'smyth' as sounds_like"
sounds_like
1
```

There is an infix spelling of a comparison of two codes, which is the only
fuzzy matching operator the language has.

```console runnable
$ mysql learner -e "select levenshtein('hello', 'hallo') as distance" 2>&1
ERROR 1305 (42000) at line 1: FUNCTION learner.levenshtein does not exist
```

```console runnable
$ mysql learner -e "select similarity('hello', 'hallo') as sim" 2>&1
ERROR 1305 (42000) at line 1: FUNCTION learner.similarity does not exist
```

Neither of the other two measures exists. Both refusals name the function in the
current schema, because an unqualified function call there looks for a stored
function of that name, so the error message is about a missing routine rather
than about a missing feature.

The table, so that the plans can be read.

```console runnable
$ mysql learner -e "create table sm_m1 (id int primary key, word varchar(40)) engine = innodb"
```

```console runnable
$ mysql learner -e "set session cte_max_recursion_depth = 60000; insert into sm_m1 with recursive s(n) as (select 1 union all select n + 1 from s where n < 50000) select n, substr(md5(n), 1, 8) from s"
```

```console runnable
$ mysql learner -e "insert into sm_m1 values (50001, 'pangolin'), (50002, 'pangoline'), (50003, 'pangolins'), (50004, 'pangolim'), (50005, 'pangoln'), (50006, 'panolin'), (50007, 'penguin'), (50008, 'pangea')"
```

```console runnable
$ mysql learner -e "analyze table sm_m1" > /dev/null 2>&1; mysql learner -e "select count(*) as rows_loaded from sm_m1; select data_length, index_length from information_schema.tables where table_schema = 'learner' and table_name = 'sm_m1'"
rows_loaded
50008
DATA_LENGTH	INDEX_LENGTH
2637824	0
```

Fifty thousand and eight rows, a little over two and a half megabytes of data
and no index beyond the primary key, whose size the catalogue counts as nothing
here. The sizes come from the catalogue only after the table has been analyzed,
which is why that command runs first with its output thrown away.

```console runnable
$ mysql learner -e "select count(*) as substring_matches from sm_m1 where word like '%angoli%'"
substring_matches
4
```

```console runnable
$ mysql learner -e "explain select id from sm_m1 where word like '%angoli%'" 2>&1 | cut -f5,6,7
type	possible_keys	key
ALL	NULL	NULL
```

A substring search finds four rows by reading the whole table. The access type
is the one that means every row and there is no candidate index. There is no
trigram index to install, and the only index kind for text here is the full text
index from the previous lesson, which indexes words rather than character runs
and cannot answer a substring at all.

```console runnable
$ mysql learner -e "select count(*) as a_sounds_like_search from sm_m1 where soundex(word) = soundex('pangolin'); select word from sm_m1 where soundex(word) = soundex('pangolin') order by word"
a_sounds_like_search
4
word
pangolim
pangolin
pangoline
pangoln
```

The phonetic search finds four rows, and they are not the same four. The
spellings that end in a vowel or an extra consonant are there and the one with a
missing letter in the middle of the consonants is not, because the code is built
from the consonants. Two of the eight planted spellings are missing and one row
the trigram search would have ranked low is included. This is the measure being
coarser, not wrong.

```console runnable
$ mysql learner -e "explain select id from sm_m1 where soundex(word) = soundex('pangolin')" 2>&1 | cut -f5,6,7
type	possible_keys	key
ALL	NULL	NULL
```

A function in a where clause has no index, which is the same sentence Postgres
would have given before the expression index was built.

```console runnable
$ mysql learner -e "create index sm_mi1 on sm_m1 ((soundex(word)))"
```

```console runnable
$ mysql learner -e "analyze table sm_m1" > /dev/null 2>&1; mysql learner -e "select data_length, index_length from information_schema.tables where table_schema = 'learner' and table_name = 'sm_m1'"
DATA_LENGTH	INDEX_LENGTH
2637824	1589248
```

A functional index, which needs the extra pair of parentheses so the parser
knows it is an expression rather than a column. It costs about one and a half
megabytes against the table's two and a half.

```console runnable
$ mysql learner -e "explain select id from sm_m1 where soundex(word) = soundex('pangolin')" 2>&1 | cut -f5,6,7
type	possible_keys	key
ref	sm_mi1	sm_mi1
```

```console runnable
$ mysql learner -e "show index from sm_m1" 2>&1 | cut -f3,5,11
Key_name	Column_name	Index_type
PRIMARY	id	BTREE
sm_mi1	NULL	BTREE
```

The plan now names the index twice, as a candidate and as the one chosen, and
the access type is the one that means an index lookup returning several rows.
The index listing shows no column name for it, because there is no column, and
the index type is the ordinary tree. A functional index on a phonetic code is as
close as MySQL gets to a fuzzy index, and what it indexes is an exact equality
on a lossy code.

```console runnable
$ mysql learner -e "drop table sm_m1"
```

## The same job in SQLite

SQLite ships one of the phonetic functions and nothing else of this lesson.

```console runnable
$ sqlite3 sm.db "select soundex('smith') as smith, soundex('smyth') as smyth"
S530|S530
```

The same four character code for the two surnames, from a function compiled into
this build.

```console runnable
$ sqlite3 sm.db "select 'CAFE' like 'cafe' as ascii_case_folded, char(99, 97, 102, 233) = 'cafe' as accented_equal, upper(char(99, 97, 102, 233)) = 'CAFE' as upper_folds_the_accent"
1|0|0
```

Three comparisons. Case folding in the pattern operator works for ASCII. The
accented word is not equal to the plain one, and the case folding function does
not touch the accent either. The built in functions only know ASCII, and there
is no collation in the file that folds accents.

```console runnable
$ sqlite3 sm.db ".load spellfix1" 2>&1
Error: spellfix1.so: cannot open shared object file: No such file or directory
```

The extension that would add edit distance and a spelling corrector is not built
here, and the error is the ordinary one for a shared library that is not on
disk. That is worth knowing because every article about fuzzy matching in SQLite
starts with it, and whether it is available depends entirely on how the library
was built.

What is available is the tokenizer of a full text table, which has an option for
exactly this.

```console runnable
$ sqlite3 sm.db "create virtual table sm_s1 using fts5(w, tokenize='unicode61 remove_diacritics 2')"
```

```console runnable
$ sqlite3 sm.db "insert into sm_s1 values (char(99, 97, 102, 233)), ('cafe'), ('pangolin')"
```

```console runnable
$ sqlite3 sm.db "select count(*) as found_with_folding from sm_s1 where sm_s1 match 'cafe'"
2
```

The tokenizer option with a value of two folds accents as it indexes, so a
search for the plain spelling finds both documents.

```console runnable
$ sqlite3 sm.db "create virtual table sm_s2 using fts5(w, tokenize='unicode61 remove_diacritics 0')"
```

```console runnable
$ sqlite3 sm.db "insert into sm_s2 values (char(99, 97, 102, 233)), ('cafe'), ('pangolin')"
```

```console runnable
$ sqlite3 sm.db "select count(*) as found_without_folding from sm_s2 where sm_s2 match 'cafe'"
1
```

The same three documents in a table whose tokenizer does not fold, where the
same search finds one. The option is given when the table is created and there
is no way to change it afterwards, which makes it exactly the decision the
Postgres configuration is, taken once and for the life of the table.

```console runnable
$ sqlite3 sm.db "create virtual table sm_s3 using fts5(w, tokenize='trigram')"
```

```console runnable
$ sqlite3 sm.db "insert into sm_s3 values ('pangolin'), ('pangoline'), ('pangolim'), ('penguin')"
```

```console runnable
$ sqlite3 sm.db "select count(*) as substring_matches from sm_s3 where w like '%angoli%'"
3
```

```console runnable
$ sqlite3 sm.db "explain query plan select w from sm_s3 where w like '%angoli%'"
QUERY PLAN
`--SCAN sm_s3 VIRTUAL TABLE INDEX 0:L0
```

The trigram tokenizer indexes every run of three characters, and the plan says
the virtual table was handed the pattern. A pattern with a wildcard at both ends
using an index is a thing only a trigram index can do, and these are the only
two arrangements in this whole lesson that manage it.

```console runnable
$ sqlite3 sm.db "select w from sm_s3 where sm_s3 match 'angoli'"
pangolin
pangoline
pangolim
```

The same search written as a match finds the same three rows. What this is not
is a similarity score. There is no number here saying how close anything is, and
no threshold to set. A substring index answers whether a run of characters is
present, which is the cheap half of what the first extension in this lesson
does.

## Clearing up

The dependencies refuse to be dropped in the wrong order, and the refusal is
worth reading because it is the whole shape of the lesson in four lines.

```console runnable
$ psql -w -d learner -q -c "drop extension unaccent" 2>&1
ERROR:  cannot drop extension unaccent because other objects depend on it
DETAIL:  function sm_unaccent(text) depends on text search dictionary unaccent
index sm_e1 depends on function sm_unaccent(text)
index sm_g2 depends on function sm_unaccent(text)
text search configuration sm_cfg depends on text search dictionary unaccent
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

The function depends on the dictionary the extension provides. Two indexes
depend on the function. The configuration depends on the same dictionary. One
extension is underneath all four of those objects, and the server would rather
refuse than take them with it.

```console runnable
$ psql -w -d learner -q -c "drop table sm_t2"
```

```console runnable
$ psql -w -d learner -q -c "drop function sm_unaccent(text)"
```

```console runnable
$ psql -w -d learner -q -c "drop text search configuration sm_cfg"
```

```console runnable
$ psql -w -d learner -q -c "drop extension pg_trgm" -c "drop extension unaccent" -c "drop extension fuzzystrmatch"
```

```console runnable
$ rm -f sm.db
```

Dropping in the right order needs no cascade.

```console runnable
$ psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_class where relname like 'sm_%' and relnamespace = 'public'::regnamespace) as tables_left, (select count(*) from pg_proc where proname = 'sm_unaccent') as functions_left, (select count(*) from pg_ts_config where cfgname = 'sm_cfg') as configurations_left, (select count(*) from pg_extension where extname in ('pg_trgm', 'unaccent', 'fuzzystrmatch')) as extensions_left"
0|0|0|0
```

```console runnable
$ mysql learner -e "select count(*) as mysql_tables_left from information_schema.tables where table_schema = 'learner' and table_name like 'sm_%'"
mysql_tables_left
0
```

```console runnable
$ ls sm.db 2>&1 | sed 's/.*: //'
No such file or directory
```

No tables, no function, no configuration and no extensions in Postgres, no table
in MySQL, and no file.

## What to remember

Trigram similarity is the number of three character runs two strings share
divided by the number of distinct runs in both, with each word padded by two
spaces in front and one behind, so a word of n letters has n plus one trigrams.

The boolean operators read a session setting rather than taking a threshold as
an argument, and the three settings do not exist in a fresh session until the
first call into the extension loads its library.

Choose a threshold from a table of counts at several values and the rows that
drop out at each step, and expect to defend the number with that table.

Plain similarity compares whole strings and penalises a long one, word
similarity finds the best run inside the longer string, and the strict form only
considers runs that are whole words.

An inverted trigram index serves the similarity operator, a pattern with
wildcards at both ends, and an anchored regular expression, and it cannot
produce an order; a tree trigram index can answer a nearest neighbour query with
no threshold at all, which is the only reason to build one.

A pattern needs at least three characters between its wildcards to use a trigram
index, and nothing in the plan or the result warns you when it has fewer.

Accent folding is a dictionary rather than a similarity, the function is only
stable so it cannot go straight into an index, and the fix is an immutable
wrapper that names the dictionary.

The same dictionary in a text search configuration folds accents inside the
conversion, so an accented document and a plain query produce the same lexemes.

Edit distance counts single character changes, is capped at two hundred and
fifty five characters of input, and has no operator class and therefore no
index, so it belongs after a trigram index has narrowed the rows.

Phonetic codes answer whether two strings sound alike, which is a coarser
question than either of the others, and three measures disagreeing about one
pair of words is the normal case rather than a problem.

MySQL answers accents with an accent insensitive and case insensitive collation
that applies to every comparison without anybody writing a function, and answers
typos with a phonetic code behind a functional index, with no similarity score
and no edit distance anywhere.

SQLite has the phonetic function, an accent folding option on a full text
tokenizer chosen once when the table is created, and a trigram tokenizer that
makes a double wildcard pattern use an index, and no similarity score at all.
```quiz
id: sm-q1
question: A script sets the trigram similarity threshold as its very first statement in a fresh session, and the server answers that there is no such parameter. Why?
options:
  - text: The three settings are registered by the extension's shared library, which is not loaded until the first call into the extension
    correct: true
    explain: The lesson reads the catalogue three times in one session. Before anything is called there are no settings whose name begins with the extension's name. One call to a function of the extension loads the library, and the same query then finds three settings with their defaults. Calling a function first, or naming the library in the server configuration, both fix it.
  - text: The settings can only be changed by a superuser, and the error for a setting you may not change is the same as for one that does not exist
    why: The lesson sets the same parameter later in the session as the ordinary lab account, so permission is not what is missing.
  - text: The extension was installed in another schema, so the setting has to be written with the schema in front of it
    why: A setting name is not schema qualified. The three settings appear with exactly the names the catalogue prints once the library has loaded.
  - text: The settings exist only in the configuration file and cannot be set for one session
    why: The lesson sets one of them with a plain set statement and reads the new value back from the function in the same session.
```
```quiz
id: sm-q2
question: How many trigrams does the display function produce for a word of five letters, and why?
options:
  - text: Six, because the word is padded with two spaces in front and one behind before it is cut into runs of three
    correct: true
    explain: The padding is what makes the beginning and the end of a word count, and it gives a word of n letters n plus one trigrams. The lesson measures six for five letters, two for one letter, and an empty array for the empty string.
  - text: Three, because five characters hold three runs of three
    why: That would be the answer with no padding. The measured array has six entries and three of them contain a space.
  - text: Five, one per character
    why: Nothing in the extension produces one entry per character. The count is the letters plus one.
  - text: Six, because the word is lower cased first and the lower case form is one character longer
    why: Case folding does not change the length. The extra entries come from the padding spaces.
```
```quiz
id: sm-q3
question: Two five letter words differ in one letter and their similarity is a third. Where does that number come from?
options:
  - text: Three shared trigrams out of nine distinct trigrams in the two of them together
    correct: true
    explain: Each word has six trigrams and the changed letter appears in three of them, so three survive on each side and the two sets have nine distinct entries between them. Similarity is the shared count divided by the distinct count, which is why it is a real rather than a numeric and prints with eight significant digits.
  - text: One changed letter out of three, since the score counts characters rather than runs
    why: The score never looks at single characters. It is computed from the two sets of trigrams.
  - text: Two shared trigrams out of six, because only the padded entries can survive a change
    why: The measured arrays show three shared entries, and the denominator is the union of the two sets rather than the size of one of them.
  - text: It is a fixed penalty of two thirds for a substitution
    why: There is no table of penalties. A word one letter shorter scores four sevenths from the same formula, which no fixed penalty would give.
```
```quiz
id: sm-q4
question: The same similarity query returns nine rows for one client and six for another against the same unchanged table. What is the most likely cause?
options:
  - text: The two sessions have different values for the similarity threshold the boolean operator reads
    correct: true
    explain: The operator takes no threshold argument. It compares against a session setting whose default is three tenths, and the lesson measures nine rows at that value and six at half. Two clients with two different settings get two different answers, which is why a query that has to be stable names the function and the comparison instead.
  - text: One of the two sessions is reading a stale snapshot of the table
    why: Isolation changes which rows a session can see, not which rows satisfy the operator. The lesson changes the count by changing one setting inside one session.
  - text: One session used the index and the other read the table, and the index is lossy
    why: The lesson reads the same nine rows through a sequential scan, through the inverted index and through the tree index. A lossy index has a recheck precisely so the answer does not change.
  - text: The operator is not deterministic, so its answer varies between calls
    why: The function behind it is immutable, as the catalogue shows at the top of the lesson. The variable part is the threshold, not the arithmetic.
```
```quiz
id: sm-q5
question: A search word is compared against a sentence that contains it exactly. Plain similarity is about four tenths and both word similarities are one. Why do they disagree?
options:
  - text: Plain similarity compares the two whole strings, so every trigram the sentence has and the word does not counts against it, while the word functions look for the best run inside the longer string
    correct: true
    explain: The denominator of the plain score is the union of both sets of trigrams, so a long right hand side is penalised for its length. The word functions score the best matching run instead, and the strict one agrees here because that run is a whole word. On a word with a suffix glued on the two part company, since the best run is no longer a whole word and the strict form falls back to the plain number.
  - text: The word functions ignore the padding spaces, which is what the plain one is penalised for
    why: All three functions work from the same padded trigrams. The difference is what they compare, not how the trigrams are built.
  - text: The word functions read a lower threshold, so they round up to one
    why: A threshold decides whether a boolean operator says yes. The functions in the lesson return the score itself and no threshold is involved.
  - text: Plain similarity stops at the first word of the right hand side
    why: It uses the whole string, which is exactly why it is penalised for the rest of the sentence.
```
```quiz
id: sm-q6
question: One table has both an inverted and a tree trigram index on a text column. Which query can only be answered by the tree one?
options:
  - text: The five rows nearest a search word, written as an order by on the distance operator with a limit
    correct: true
    explain: An inverted index cannot impose an order, so that query is a sort over a sequential scan until the tree index exists, after which it becomes an index scan with an order by line and no sort at all. A nearest neighbour query also needs no threshold, which makes it the right shape for a suggestion list that always wants five answers.
  - text: A pattern with a wildcard at both ends and six characters between them
    why: The inverted index serves that, and the lesson measures it finding six rows with one heap block.
  - text: A similarity test against a threshold of three fifths
    why: Both index kinds serve the boolean operator, and the lesson reads a plan for each of them.
  - text: An anchored regular expression
    why: The lesson measures that through the inverted index, with four rows found from six index rows and two removed by the recheck.
```
```quiz
id: sm-q7
question: An index on the accent folding function is refused because the function is not immutable. What makes the wrapper in the lesson acceptable?
options:
  - text: It names the dictionary, so there is nothing left for the server to look up at run time, and it is declared immutable
    correct: true
    explain: The one argument form is only stable because it resolves the default dictionary by name through the search path when it runs. Naming the dictionary removes that, and the declaration is the promise the index is built on. It also lets the server fold an accented literal to its plain form while planning, which is why the index condition shows the folded constant.
  - text: It is written in the standard body form, which makes any function immutable
    why: The body syntax only decides how the function is written. The volatility is the word in the declaration, and the catalogue prints it.
  - text: A wrapper is always immutable because it has no table access
    why: Nothing about wrapping makes a promise. A wrapper around the one argument form, declared immutable, would compile and would be a lie.
  - text: The index on an expression does not care about volatility, only an index on a column does
    why: The refusal in the lesson is exactly an index on an expression. Volatility is checked because the index stores the answer the function gave.
```
```quiz
id: sm-q8
question: A search box has to find the rows within two edits of what somebody typed, over fifty thousand rows. What is the arrangement the lesson arrives at?
options:
  - text: A trigram index narrows the table to a handful of rows and edit distance ranks those, because edit distance has no operator class and therefore no index
    correct: true
    explain: The catalogue shows two operator classes for trigrams and none for edit distance, so a distance filter on its own reads every row. The function is also capped at two hundred and fifty five characters of input. Over the nine rows an indexed similarity search returns, a function with no index costs nothing.
  - text: An index on the edit distance expression, written the same way in the query
    why: An index on an expression still needs an operator class for the result, and a distance filter is a comparison on a value the index would have to hold for one fixed search word. There is no class and no way to write that index for an arbitrary term.
  - text: A phonetic code behind an equality index, since that is the only indexable fuzzy question
    why: That is the MySQL arrangement in the lesson and it answers a coarser question. Here two of the planted spellings are missing from the phonetic result.
  - text: Edit distance alone, since the function is cheap enough over fifty thousand rows
    why: The plan reads the whole table and computes the distance for every row, and the work is proportional to the product of the two lengths. The lesson measures it as a sequential scan removing fifty thousand and ten rows.
```
```quiz
id: sm-q9
question: What is the shape of the difference between the three engines in this lesson?
options:
  - text: Postgres folds accents with a dictionary that has to be put in an index or a configuration, MySQL folds them in the collation every comparison already uses, and SQLite folds them with an option on a tokenizer chosen when the table is created
    correct: true
    explain: The three answers differ in when the decision is made and what it applies to. The dictionary applies where somebody writes it, which means it can be forgotten. The collation applies to equality, ordering, grouping and unique indexes without anybody writing anything, and cannot be turned off for one query without naming another collation. The tokenizer option is fixed for the life of the table.
  - text: All three have trigram similarity, and only the spelling of the operator differs
    why: Only Postgres has a similarity score. MySQL has no similarity function at all, and the SQLite trigram tokenizer answers whether a substring is present with no number attached.
  - text: Only Postgres can make a pattern with wildcards at both ends use an index
    why: The SQLite trigram tokenizer does that too, and the lesson reads the plan that proves it.
  - text: MySQL and SQLite both have edit distance and Postgres does not
    why: Postgres has it through an extension. In MySQL the call fails as a missing routine, and in SQLite the extension that would add it is not built in this image.
```

```task
id: p-sm-trigrams
title: "Trigrams, scores, and a threshold you can defend"
folder: /home/learner/lab/fuzzy-trigrams
timeout: 300
setup: |
  mkdir -p /home/learner/lab/fuzzy-trigrams
  cd /home/learner/lab/fuzzy-trigrams
  rm -f parts.txt scores.txt threshold.txt words.txt
  psql -w -d learner -q -c "drop table if exists tz_t1" 2>/dev/null
  psql -w -d learner -q -c "create extension if not exists pg_trgm" 2>/dev/null
  psql -w -d learner -q -c "create table tz_t1 (id int primary key, w text)"
  psql -w -d learner -q -c "insert into tz_t1 values (1, 'pangolin'), (2, 'pangoline'), (3, 'pangolins'), (4, 'pangolim'), (5, 'pangoln'), (6, 'panolin'), (7, 'penguin'), (8, 'pangea'), (9, 'the pangolin eats ants')"
goal: |
  Nine spellings of one word are already in a table called tz_t1, eight of them
  single words and one of them a sentence. Find out what a trigram is, what the score
  is made of, and which threshold keeps the spellings a person would type.

  1. `parts.txt` -- the trigrams of a five letter word, how many there are beside the
     number of letters, the arrays for one letter and for the empty string, and
     whether a hyphenated word and the same two words spelled with a space agree
  2. `scores.txt` -- every spelling scored against the right one in descending order,
     then one substitution, one deletion and an unrelated word
  3. `threshold.txt` -- the threshold the boolean operator reads, how many rows are
     above each of four thresholds, and the count the operator gives at the default
     and at half
  4. `words.txt` -- the three similarity functions on a sentence and on a word with a
     suffix glued on, the distance beside the score, and nothing left behind
hints:
  - 'The display function for trigrams is show_trgm, and the score is similarity.'
  - 'The threshold the boolean operator reads has a function that prints it.'
  - 'A set inside one session needs both statements in one invocation of the client.'
  - 'The three functions are similarity, word_similarity and strict_word_similarity.'
solution: |
  cd /home/learner/lab/fuzzy-trigrams
  rm -f parts.txt scores.txt threshold.txt words.txt
  echo "the trigrams of one word:" >> parts.txt
  psql -w -d learner -q -tA -c "select show_trgm('hello')" >> parts.txt
  echo "how many, and how many letters:" >> parts.txt
  psql -w -d learner -q -tA -F '|' -c "select array_length(show_trgm('hello'), 1) as trigrams, length('hello') as letters" >> parts.txt
  echo "one letter and the empty string:" >> parts.txt
  psql -w -d learner -q -tA -F '|' -c "select show_trgm('a') as one_letter, show_trgm('') as empty" >> parts.txt
  echo "a hyphen and a space agree:" >> parts.txt
  psql -w -d learner -q -tA -F '|' -c "select show_trgm('Hello-World') = show_trgm('hello world') as the_same_trigrams" >> parts.txt
  echo "every spelling against the right one:" >> scores.txt
  psql -w -d learner -q -tA -F '|' -c "select w, round(similarity('pangolin', w)::numeric, 4) as sim from tz_t1 order by similarity('pangolin', w) desc, w" >> scores.txt
  echo "one substitution, one deletion, an unrelated word:" >> scores.txt
  psql -w -d learner -q -tA -F '|' -c "select round(similarity('hello', 'hallo')::numeric, 4) as one_substitution, round(similarity('hello', 'hell')::numeric, 4) as one_deletion, similarity('hello', 'world') as unrelated" >> scores.txt
  echo "the threshold the operator reads:" >> threshold.txt
  psql -w -d learner -q -tA -F '|' -c "select show_limit() as threshold" >> threshold.txt
  echo "how many rows at four thresholds:" >> threshold.txt
  psql -w -d learner -q -tA -F '|' -c "select 0.3 as threshold, count(*) as rows_above from tz_t1 where similarity(w, 'pangolin') >= 0.3 union all select 0.5, count(*) from tz_t1 where similarity(w, 'pangolin') >= 0.5 union all select 0.6, count(*) from tz_t1 where similarity(w, 'pangolin') >= 0.6 union all select 0.7, count(*) from tz_t1 where similarity(w, 'pangolin') >= 0.7 order by 1" >> threshold.txt
  echo "the operator at the default:" >> threshold.txt
  psql -w -d learner -q -tA -F '|' -c "select count(*) as matches from tz_t1 where w % 'pangolin'" >> threshold.txt
  echo "the operator at half:" >> threshold.txt
  psql -w -d learner -q -tA -F '|' -c "set pg_trgm.similarity_threshold = 0.5" -c "select count(*) as matches from tz_t1 where w % 'pangolin'" >> threshold.txt
  echo "three functions on a sentence:" >> words.txt
  psql -w -d learner -q -tA -F '|' -c "select round(similarity('pangolin', 'the pangolin eats ants')::numeric, 4) as whole_string, round(word_similarity('pangolin', 'the pangolin eats ants')::numeric, 4) as best_run, round(strict_word_similarity('pangolin', 'the pangolin eats ants')::numeric, 4) as whole_words" >> words.txt
  echo "the same three on a suffix:" >> words.txt
  psql -w -d learner -q -tA -F '|' -c "select round(similarity('pangolin', 'pangolinesque')::numeric, 4) as whole_string, round(word_similarity('pangolin', 'pangolinesque')::numeric, 4) as best_run, round(strict_word_similarity('pangolin', 'pangolinesque')::numeric, 4) as whole_words" >> words.txt
  echo "the distance beside the score:" >> words.txt
  psql -w -d learner -q -tA -F '|' -c "select round(('hello' <-> 'hallo')::numeric, 4) as distance, round((1 - similarity('hello', 'hallo'))::numeric, 4) as one_minus_similarity" >> words.txt
  psql -w -d learner -q -c "drop table tz_t1"
  psql -w -d learner -q -c "drop extension pg_trgm"
  echo "nothing left:" >> words.txt
  psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_class where relname = 'tz_t1' and relnamespace = 'public'::regnamespace) as tables_left, (select count(*) from pg_extension where extname = 'pg_trgm') as extensions_left" >> words.txt
checks:
  - name: "what a trigram is"
    run: cd /home/learner/lab/fuzzy-trigrams && test -s parts.txt && cat parts.txt
    expect: |
      the trigrams of one word:
      {"  h"," he",ell,hel,llo,"lo "}
      how many, and how many letters:
      6|5
      one letter and the empty string:
      {"  a"," a "}|{}
      a hyphen and a space agree:
      t
  - name: "every spelling scored"
    run: cd /home/learner/lab/fuzzy-trigrams && test -s scores.txt && cat scores.txt
    expect: |
      every spelling against the right one:
      pangolin|1.0000
      pangoline|0.7273
      pangolins|0.7273
      pangolim|0.6364
      pangoln|0.5455
      panolin|0.5455
      the pangolin eats ants|0.4091
      pangea|0.3333
      penguin|0.1333
      one substitution, one deletion, an unrelated word:
      0.3333|0.5714|0
  - name: "the threshold"
    run: cd /home/learner/lab/fuzzy-trigrams && test -s threshold.txt && cat threshold.txt
    expect: |
      the threshold the operator reads:
      0.3
      how many rows at four thresholds:
      0.3|8
      0.5|6
      0.6|4
      0.7|3
      the operator at the default:
      8
      the operator at half:
      6
  - name: "words inside a longer string"
    run: cd /home/learner/lab/fuzzy-trigrams && test -s words.txt && cat words.txt
    expect: |
      three functions on a sentence:
      0.4091|1.0000|1.0000
      the same three on a suffix:
      0.5333|0.8889|0.5333
      the distance beside the score:
      0.6667|0.6667
      nothing left:
      0|0
```

```task
id: p-sm-indexes
title: "The two index kinds for similarity"
folder: /home/learner/lab/fuzzy-indexes
timeout: 300
setup: |
  mkdir -p /home/learner/lab/fuzzy-indexes
  cd /home/learner/lab/fuzzy-indexes
  rm -f before.txt gin.txt pattern.txt gist.txt
  psql -w -d learner -q -c "drop table if exists ty_t1" 2>/dev/null
  psql -w -d learner -q -c "create extension if not exists pg_trgm" 2>/dev/null
  psql -w -d learner -q -c "create table ty_t1 (id int primary key, word text)"
  psql -w -d learner -q -c "insert into ty_t1 select g, substr(md5(g::text), 1, 8) from generate_series(1, 50000) g"
  psql -w -d learner -q -c "insert into ty_t1 values (50001, 'pangolin'), (50002, 'pangoline'), (50003, 'pangolins'), (50004, 'pangolim'), (50005, 'pangoln'), (50006, 'panolin'), (50007, 'penguin'), (50008, 'pangea')"
  psql -w -d learner -q -c "vacuum (analyze) ty_t1"
goal: |
  Fifty thousand and eight words are already in a table called ty_t1, fifty
  thousand of them hexadecimal noise and eight of them spellings of one word. Measure
  the search with no index, then build each of the two trigram index kinds and find
  out which questions each one answers.

  1. `before.txt` -- the row count and what the table costs, how many rows match, and
     the plan and the pages read with no index
  2. `gin.txt` -- what the inverted index costs, then the same plan and the same page
     count with it in place
  3. `pattern.txt` -- the plan for a pattern with six characters between its
     wildcards, for one with two, and for an anchored regular expression
  4. `gist.txt` -- the plan for the nearest five before and after a tree index exists,
     the five nearest with their distances, and nothing left behind
hints:
  - 'The operator class has to be named, since the default class for text is the tree one.'
  - 'A buffers reading is one line of the plan, so take the first line that mentions a shared hit.'
  - 'A trigram index needs at least three characters between the wildcards of a pattern.'
  - 'A nearest neighbour query is an order by on the distance operator with a limit.'
solution: |
  cd /home/learner/lab/fuzzy-indexes
  rm -f before.txt gin.txt pattern.txt gist.txt
  echo "the table:" >> before.txt
  psql -w -d learner -q -tA -F '|' -c "select count(*) as rows_loaded, pg_relation_size('ty_t1') as table_bytes from ty_t1" >> before.txt
  echo "how many rows match:" >> before.txt
  psql -w -d learner -q -tA -F '|' -c "select count(*) as matches from ty_t1 where word % 'pangolin'" >> before.txt
  echo "the plan with no index:" >> before.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select word from ty_t1 where word % 'pangolin'" 2>&1 | grep -v "Time:" >> before.txt
  echo "the pages it read:" >> before.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers) select word from ty_t1 where word % 'pangolin'" 2>&1 | grep "shared hit" | head -1 >> before.txt
  psql -w -d learner -q -c "create index ty_g1 on ty_t1 using gin (word gin_trgm_ops)"
  echo "what the index costs:" >> gin.txt
  psql -w -d learner -q -tA -F '|' -c "select pg_relation_size('ty_t1') as table_bytes, pg_relation_size('ty_g1') as index_bytes" >> gin.txt
  echo "the plan with the index:" >> gin.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select word from ty_t1 where word % 'pangolin'" 2>&1 | grep -v "Time:" >> gin.txt
  echo "the pages it read:" >> gin.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers) select word from ty_t1 where word % 'pangolin'" 2>&1 | grep "shared hit" | head -1 >> gin.txt
  echo "six characters between the wildcards:" >> pattern.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select word from ty_t1 where word like '%angoli%'" 2>&1 | grep -v "Time:" >> pattern.txt
  echo "two characters between the wildcards:" >> pattern.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select word from ty_t1 where word like '%an%'" 2>&1 | grep -v "Time:" >> pattern.txt
  echo "an anchored regular expression:" >> pattern.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select word from ty_t1 where word ~ '^pangoli'" 2>&1 | grep -v "Time:" >> pattern.txt
  echo "the nearest five with no tree index:" >> gist.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select word from ty_t1 order by word <-> 'pangolin' limit 5" 2>&1 | grep -v "Time:" >> gist.txt
  psql -w -d learner -q -c "create index ty_s1 on ty_t1 using gist (word gist_trgm_ops)"
  echo "the same query with one:" >> gist.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select word from ty_t1 order by word <-> 'pangolin' limit 5" 2>&1 | grep -v "Time:" >> gist.txt
  echo "the five nearest:" >> gist.txt
  psql -w -d learner -q -tA -F '|' -c "select word, round((word <-> 'pangolin')::numeric, 4) as distance from ty_t1 order by word <-> 'pangolin', word limit 5" >> gist.txt
  psql -w -d learner -q -c "drop table ty_t1"
  psql -w -d learner -q -c "drop extension pg_trgm"
  echo "nothing left:" >> gist.txt
  psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_class where relname like 'ty_%' and relnamespace = 'public'::regnamespace) as tables_left, (select count(*) from pg_extension where extname = 'pg_trgm') as extensions_left" >> gist.txt
checks:
  - name: "the search with no index"
    run: cd /home/learner/lab/fuzzy-indexes && test -s before.txt && cat before.txt
    expect: |
      the table:
      50008|2220032
      how many rows match:
      7
      the plan with no index:
                        QUERY PLAN                  
      ----------------------------------------------
       Seq Scan on ty_t1 (actual rows=7.00 loops=1)
         Filter: (word % 'pangolin'::text)
         Rows Removed by Filter: 50001
      (5 rows)

      the pages it read:
         Buffers: shared hit=271
  - name: "the inverted index"
    run: cd /home/learner/lab/fuzzy-indexes && test -s gin.txt && cat gin.txt
    expect: |
      what the index costs:
      2220032|1900544
      the plan with the index:
                               QUERY PLAN                          
      -------------------------------------------------------------
       Bitmap Heap Scan on ty_t1 (actual rows=7.00 loops=1)
         Recheck Cond: (word % 'pangolin'::text)
         Heap Blocks: exact=1
         ->  Bitmap Index Scan on ty_g1 (actual rows=7.00 loops=1)
               Index Cond: (word % 'pangolin'::text)
               Index Searches: 1
      (8 rows)

      the pages it read:
         Buffers: shared hit=20
  - name: "patterns through the same index"
    run: cd /home/learner/lab/fuzzy-indexes && test -s pattern.txt && cat pattern.txt
    expect: |
      six characters between the wildcards:
                               QUERY PLAN                          
      -------------------------------------------------------------
       Bitmap Heap Scan on ty_t1 (actual rows=4.00 loops=1)
         Recheck Cond: (word ~~ '%angoli%'::text)
         Heap Blocks: exact=1
         ->  Bitmap Index Scan on ty_g1 (actual rows=4.00 loops=1)
               Index Cond: (word ~~ '%angoli%'::text)
               Index Searches: 1
      (8 rows)

      two characters between the wildcards:
                        QUERY PLAN                  
      ----------------------------------------------
       Seq Scan on ty_t1 (actual rows=7.00 loops=1)
         Filter: (word ~~ '%an%'::text)
         Rows Removed by Filter: 50001
      (5 rows)

      an anchored regular expression:
                               QUERY PLAN                          
      -------------------------------------------------------------
       Bitmap Heap Scan on ty_t1 (actual rows=4.00 loops=1)
         Recheck Cond: (word ~ '^pangoli'::text)
         Heap Blocks: exact=1
         ->  Bitmap Index Scan on ty_g1 (actual rows=4.00 loops=1)
               Index Cond: (word ~ '^pangoli'::text)
               Index Searches: 1
      (8 rows)
  - name: "the nearest five"
    run: cd /home/learner/lab/fuzzy-indexes && test -s gist.txt && cat gist.txt
    expect: |
      the nearest five with no tree index:
                                QUERY PLAN                          
      --------------------------------------------------------------
       Limit (actual rows=5.00 loops=1)
         ->  Sort (actual rows=5.00 loops=1)
               Sort Key: ((word <-> 'pangolin'::text))
               Sort Method: top-N heapsort  Memory: 25kB
               ->  Seq Scan on ty_t1 (actual rows=50008.00 loops=1)
      (7 rows)

      the same query with one:
                                  QUERY PLAN                            
      ------------------------------------------------------------------
       Limit (actual rows=5.00 loops=1)
         ->  Index Scan using ty_s1 on ty_t1 (actual rows=5.00 loops=1)
               Order By: (word <-> 'pangolin'::text)
               Index Searches: 1
      (6 rows)

      the five nearest:
      pangolin|0.0000
      pangoline|0.2727
      pangolins|0.2727
      pangolim|0.3636
      pangoln|0.4545
      nothing left:
      0|0
```

```task
id: p-sm-folding
title: "Folding accents, counting edits, and the other two engines"
folder: /home/learner/lab/fuzzy-folding
timeout: 300
setup: |
  mkdir -p /home/learner/lab/fuzzy-folding
  cd /home/learner/lab/fuzzy-folding
  rm -f refused.txt folded.txt distance.txt engines.txt tx.db
  psql -w -d learner -q -c "drop table if exists tx_t1" 2>/dev/null
  psql -w -d learner -q -c "drop function if exists tx_unaccent(text)" 2>/dev/null
  psql -w -d learner -q -c "create extension if not exists unaccent" 2>/dev/null
  psql -w -d learner -q -c "create extension if not exists fuzzystrmatch" 2>/dev/null
  psql -w -d learner -q -c "create table tx_t1 (id int primary key, word text)"
  psql -w -d learner -q -c "insert into tx_t1 select g, substr(md5(g::text), 1, 8) from generate_series(1, 50000) g"
  psql -w -d learner -q -c "insert into tx_t1 values (50001, 'cafe'), (50002, U&'caf\00E9'), (50003, 'naive'), (50004, U&'na\00EFve')"
  psql -w -d learner -q -c "vacuum (analyze) tx_t1"
goal: |
  Fifty thousand and four words are already in a table called tx_t1, four of
  which are two spellings each of two words, one with an accent and one without. Fold
  the accents into an index, measure the two other ways of being close, and find out
  what the other two engines do about the same complaint.

  1. `refused.txt` -- what the catalogue says about the folding function, the refusal
     when it goes straight into an index, and the catalogue row for an immutable
     wrapper of your own
  2. `folded.txt` -- the same word counted plainly, folded and by prefix, the plan
     with the accent written out and without it, and the rows it found
  3. `distance.txt` -- five pairs by edit distance, the costs and the cap, the limit
     on the input, the phonetic codes, two measures on one pair, how many operator
     classes either of them has, and the plan for a distance filter
  4. `engines.txt` -- the MySQL collation and its phonetic code and what it does not
     have, the SQLite tokenizer with folding on and off and its trigram tokenizer with
     a plan, and nothing left behind in any of the three
hints:
  - 'The folding function is only stable, so an index needs an immutable wrapper that names the dictionary.'
  - 'A function with an argument list has to be dropped with that list in the brackets.'
  - 'The edit distance function and the phonetic codes are both in the fuzzystrmatch extension.'
  - 'A collation whose name ends in ai and ci folds accents and case for every comparison.'
solution: |
  cd /home/learner/lab/fuzzy-folding
  rm -f refused.txt folded.txt distance.txt engines.txt tx.db
  echo "what the folding function is:" >> refused.txt
  psql -w -d learner -q -tA -F '|' -c "select proname, provolatile, pronargs from pg_proc where proname = 'unaccent' order by pronargs" >> refused.txt
  echo "the refusal:" >> refused.txt
  psql -w -d learner -q -c "create index tx_e1 on tx_t1 (unaccent(word))" >> refused.txt 2>&1
  psql -w -d learner -q -c "create function tx_unaccent(t text) returns text language sql immutable return unaccent('unaccent', t)"
  echo "an immutable wrapper:" >> refused.txt
  psql -w -d learner -q -tA -F '|' -c "select proname, provolatile, pg_get_function_arguments(oid) as arguments, pg_get_function_result(oid) as returns from pg_proc where proname = 'tx_unaccent'" >> refused.txt
  echo "three ways to count one word:" >> folded.txt
  psql -w -d learner -q -tA -F '|' -c "select (select count(*) from tx_t1 where word = 'cafe') as written_plainly, (select count(*) from tx_t1 where tx_unaccent(word) = 'cafe') as folded, (select count(*) from tx_t1 where word like 'caf%') as by_prefix" >> folded.txt
  psql -w -d learner -q -c "create index tx_e1 on tx_t1 (tx_unaccent(word))"
  psql -w -d learner -q -c "vacuum (analyze) tx_t1"
  echo "the plan:" >> folded.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from tx_t1 where tx_unaccent(word) = 'cafe'" 2>&1 | grep -v "Time:" >> folded.txt
  echo "the same with the accent written out:" >> folded.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select id from tx_t1 where tx_unaccent(word) = tx_unaccent(U&'caf\00E9')" 2>&1 | grep -v "Time:" >> folded.txt
  echo "the rows it found:" >> folded.txt
  psql -w -d learner -q -tA -F '|' -c "select id, tx_unaccent(word) as folded from tx_t1 where tx_unaccent(word) = 'cafe' order by id" >> folded.txt
  echo "five pairs:" >> distance.txt
  psql -w -d learner -q -tA -F '|' -c "select levenshtein('hello', 'hallo') as one_substitution, levenshtein('hello', 'hell') as one_deletion, levenshtein('hello', 'helloo') as one_insertion, levenshtein('hello', 'world') as unrelated, levenshtein('hello', 'hello') as same" >> distance.txt
  echo "the costs and the cap:" >> distance.txt
  psql -w -d learner -q -tA -F '|' -c "select levenshtein('hello', 'hallo', 1, 1, 1) as all_one, levenshtein('hello', 'hallo', 1, 1, 5) as expensive_substitution, levenshtein_less_equal('hello', 'world', 2) as capped_at_two" >> distance.txt
  echo "the limit on the input:" >> distance.txt
  psql -w -d learner -q -tA -F '|' -c "select levenshtein(repeat('a', 256), repeat('b', 256)) as distance" >> distance.txt 2>&1
  echo "the phonetic codes:" >> distance.txt
  psql -w -d learner -q -tA -F '|' -c "select soundex('smith') as smith, soundex('smyth') as smyth, difference('smith', 'smyth') as closeness, metaphone('pangolin', 10) as metaphone, dmetaphone('pangolin') as dmetaphone" >> distance.txt
  echo "two measures on one pair:" >> distance.txt
  psql -w -d learner -q -tA -F '|' -c "select soundex('pangolin') = soundex('penguin') as the_codes_agree, levenshtein('pangolin', 'penguin') as edits" >> distance.txt
  echo "what an index could serve:" >> distance.txt
  psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_opclass where opcname like '%levenshtein%') as edit_distance_classes, (select count(*) from pg_opclass where opcname like '%soundex%') as phonetic_classes" >> distance.txt
  echo "the plan for a distance filter:" >> distance.txt
  psql -w -d learner -q -c "explain (analyze, timing off, costs off, buffers off) select word from tx_t1 where levenshtein(word, 'cafe') <= 2" 2>&1 | grep -v "Time:" >> distance.txt
  echo "the MySQL collation:" >> engines.txt
  mysql --default-character-set=utf8mb4 learner -e "select @@collation_connection as connection_collation, convert(unhex('636166c3a9') using utf8mb4) = 'cafe' as default_collation, convert(unhex('636166c3a9') using utf8mb4) collate utf8mb4_bin = 'cafe' as binary_collation, 'Cafe' = 'cafe' as case_insensitive" >> engines.txt 2>&1
  echo "the MySQL phonetic code:" >> engines.txt
  mysql learner -e "select soundex('smith') as smith, soundex('smyth') as smyth, 'smith' sounds like 'smyth' as sounds_like" >> engines.txt 2>&1
  echo "what MySQL does not have:" >> engines.txt
  mysql learner -e "select levenshtein('hello', 'hallo') as distance" >> engines.txt 2>&1
  sqlite3 tx.db "create virtual table tx_s1 using fts5(w, tokenize='unicode61 remove_diacritics 2')"
  sqlite3 tx.db "create virtual table tx_s2 using fts5(w, tokenize='unicode61 remove_diacritics 0')"
  sqlite3 tx.db "insert into tx_s1 values (char(99, 97, 102, 233)), ('cafe'), ('pangolin')"
  sqlite3 tx.db "insert into tx_s2 values (char(99, 97, 102, 233)), ('cafe'), ('pangolin')"
  echo "SQLite folding on and off:" >> engines.txt
  sqlite3 tx.db "select (select count(*) from tx_s1 where tx_s1 match 'cafe') as with_folding, (select count(*) from tx_s2 where tx_s2 match 'cafe') as without_folding" >> engines.txt 2>&1
  sqlite3 tx.db "create virtual table tx_s3 using fts5(w, tokenize='trigram')"
  sqlite3 tx.db "insert into tx_s3 values ('pangolin'), ('pangoline'), ('pangolim'), ('penguin')"
  echo "the SQLite trigram tokenizer:" >> engines.txt
  sqlite3 tx.db "select count(*) as substring_matches from tx_s3 where w like '%angoli%'" >> engines.txt 2>&1
  sqlite3 tx.db "explain query plan select w from tx_s3 where w like '%angoli%'" >> engines.txt 2>&1
  psql -w -d learner -q -c "drop table tx_t1"
  psql -w -d learner -q -c "drop function tx_unaccent(text)"
  psql -w -d learner -q -c "drop extension unaccent" -c "drop extension fuzzystrmatch"
  rm -f tx.db
  echo "nothing left:" >> engines.txt
  psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_class where relname like 'tx_%' and relnamespace = 'public'::regnamespace) as tables_left, (select count(*) from pg_proc where proname = 'tx_unaccent') as functions_left, (select count(*) from pg_extension where extname in ('unaccent', 'fuzzystrmatch')) as extensions_left" >> engines.txt
  ls tx.db 2>&1 | sed 's/.*: //' >> engines.txt
checks:
  - name: "the refusal and the wrapper"
    run: cd /home/learner/lab/fuzzy-folding && test -s refused.txt && cat refused.txt
    expect: |
      what the folding function is:
      unaccent|s|1
      unaccent|s|2
      the refusal:
      ERROR:  functions in index expression must be marked IMMUTABLE
      an immutable wrapper:
      tx_unaccent|i|t text|text
  - name: "the folded index"
    run: cd /home/learner/lab/fuzzy-folding && test -s folded.txt && cat folded.txt
    expect: |
      three ways to count one word:
      1|2|10
      the plan:
                               QUERY PLAN                         
      ------------------------------------------------------------
       Index Scan using tx_e1 on tx_t1 (actual rows=2.00 loops=1)
         Index Cond: (tx_unaccent(word) = 'cafe'::text)
         Index Searches: 1
      (5 rows)

      the same with the accent written out:
                               QUERY PLAN                         
      ------------------------------------------------------------
       Index Scan using tx_e1 on tx_t1 (actual rows=2.00 loops=1)
         Index Cond: (tx_unaccent(word) = 'cafe'::text)
         Index Searches: 1
      (5 rows)

      the rows it found:
      50001|cafe
      50002|cafe
  - name: "edit distance and the codes"
    run: cd /home/learner/lab/fuzzy-folding && test -s distance.txt && cat distance.txt
    expect: |
      five pairs:
      1|1|1|4|0
      the costs and the cap:
      1|2|3
      the limit on the input:
      ERROR:  levenshtein argument exceeds maximum length of 255 characters
      the phonetic codes:
      S530|S530|4|PNKLN|PNKL
      two measures on one pair:
      f|3
      what an index could serve:
      0|0
      the plan for a distance filter:
                          QUERY PLAN                    
      --------------------------------------------------
       Seq Scan on tx_t1 (actual rows=2.00 loops=1)
         Filter: (levenshtein(word, 'cafe'::text) <= 2)
         Rows Removed by Filter: 50002
      (5 rows)
  - name: "the same job elsewhere"
    run: cd /home/learner/lab/fuzzy-folding && test -s engines.txt && cat engines.txt
    expect: |
      the MySQL collation:
      connection_collation	default_collation	binary_collation	case_insensitive
      utf8mb4_0900_ai_ci	1	0	1
      the MySQL phonetic code:
      smith	smyth	sounds_like
      S530	S530	1
      what MySQL does not have:
      ERROR 1305 (42000) at line 1: FUNCTION learner.levenshtein does not exist
      SQLite folding on and off:
      2|1
      the SQLite trigram tokenizer:
      3
      QUERY PLAN
      `--SCAN tx_s3 VIRTUAL TABLE INDEX 0:L0
      nothing left:
      0|0|0
      No such file or directory
```
