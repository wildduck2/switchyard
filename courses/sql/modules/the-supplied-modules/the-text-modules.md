---
id: the-text-modules
title: "The text modules"
summary: |
  Install pg_trgm, fuzzystrmatch, unaccent and the two dictionary templates,
  read the operator classes and the thresholds, index a phonetic code, build a
  dictionary of your own, and compare the same jobs against MySQL and SQLite.
minutes: 48
objectives:
  - "Install the text modules and read what each one puts in the catalogue."
  - "Read the trigram thresholds, the two operator classes and the spelling an index can answer."
  - "Index a phonetic code, and give an expression index a function it will accept."
  - "Build dictionaries from the two templates and put them in a configuration."
---

Four of the modules on the shelf are about text that is nearly right. A name
spelled two ways, a word with an accent, a number inside a sentence, a word
that somebody else calls something else. The course has used three of them
before now, in the module on [[text-search]] and again in the module on
[[the-other-index-types]], always for one function at a time.

This lesson is about the modules rather than the functions. What each one
installs, which half of it is a function and which half is a catalogue entry,
which operators an index can answer and which spelling of the same question it
cannot, and what the two modules nobody installs are for. Two of the six are
dictionary templates, which is a kind of object the course has not built one of
yet, and they are the reason this lesson exists rather than a longer version of
the similarity lesson.

The lab is the course database beside the course MySQL and a SQLite file. One
table of two thousand names is built and dropped on the way through, and
everything is read back out of the catalogue rather than taken on trust.

## The six on the shelf

Six modules on this server have text in their job description.

```console runnable
$ psql -w -X -d learner -c "select name, default_version, comment from pg_available_extensions where name in ('pg_trgm','fuzzystrmatch','unaccent','citext','dict_int','dict_xsyn') order by 1"
     name      | default_version |                              comment                              
---------------+-----------------+-------------------------------------------------------------------
 citext        | 1.8             | data type for case-insensitive character strings
 dict_int      | 1.0             | text search dictionary template for integers
 dict_xsyn     | 1.0             | text search dictionary template for extended synonym processing
 fuzzystrmatch | 1.2             | determine similarities and distance between strings
 pg_trgm       | 1.6             | text similarity measurement and index searching based on trigrams
 unaccent      | 1.1             | text search dictionary that removes accents
(6 rows)
```

Three of those are types or functions the course has met: the trigram module,
the phonetic one and the accent remover. One is the case insensitive string
type from the module on [[extensions]]. The last two are the interesting ones,
because a dictionary template is not something you call. It is something you
make a dictionary out of.

The flags are worth a look before anything is installed.

```console runnable
$ psql -w -X -d learner -c "select v.name, v.trusted, v.superuser, coalesce(array_to_string(v.requires, ' '), '') as requires from pg_available_extension_versions v join pg_available_extensions a using (name) where v.name in ('pg_trgm','fuzzystrmatch','unaccent','citext','dict_int','dict_xsyn') and v.version = a.default_version order by 1"
     name      | trusted | superuser | requires 
---------------+---------+-----------+----------
 citext        | t       | t         | 
 dict_int      | t       | t         | 
 dict_xsyn     | f       | t         | 
 fuzzystrmatch | t       | t         | 
 pg_trgm       | t       | t         | 
 unaccent      | t       | t         | 
(6 rows)
```

Five of the six are trusted, which means an ordinary role with create privilege
on the schema may install them. One is not, and the one that is not is the
synonym template.

The reason is in the control file, where the flag is set or left out.

```console runnable
$ grep -h -E "^(comment|module_pathname|relocatable|trusted)" /usr/share/postgresql/18/extension/dict_int.control /usr/share/postgresql/18/extension/dict_xsyn.control
comment = 'text search dictionary template for integers'
module_pathname = '$libdir/dict_int'
relocatable = true
trusted = true
comment = 'text search dictionary template for extended synonym processing'
module_pathname = '$libdir/dict_xsyn'
relocatable = true
```

The integer template says trusted equals true and the synonym template says
nothing, which makes it false by default. The difference between the two is
what their dictionaries read. The integer one reads nothing: its whole
behaviour comes from three options you give it. The synonym one reads a file
whose name you choose, from the directory the server keeps its dictionary data
in. A role that may install the synonym template may therefore name any file in
that directory and see what is in it, which is the kind of thing a trusted flag
exists to say no to.

## What five statements added

Install all five.

```console runnable
$ psql -w -X -d learner -c "create extension pg_trgm" -c "create extension fuzzystrmatch" -c "create extension unaccent" -c "create extension dict_int" -c "create extension dict_xsyn"
CREATE EXTENSION
CREATE EXTENSION
CREATE EXTENSION
CREATE EXTENSION
CREATE EXTENSION
```

Five statements, five tags. Now the bill, per module and per catalogue.

```console runnable
$ psql -w -X -d learner -c "select e.extname, d.classid::regclass::text as catalogue, count(*) from pg_depend d join pg_extension e on e.oid = d.refobjid where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e' and e.extname in ('pg_trgm','fuzzystrmatch','unaccent','dict_int','dict_xsyn') group by 1, 2 order by 1, 2"
    extname    |   catalogue    | count 
---------------+----------------+-------
 dict_int      | pg_proc        |     2
 dict_int      | pg_ts_dict     |     1
 dict_int      | pg_ts_template |     1
 dict_xsyn     | pg_proc        |     2
 dict_xsyn     | pg_ts_dict     |     1
 dict_xsyn     | pg_ts_template |     1
 fuzzystrmatch | pg_proc        |    11
 pg_trgm       | pg_opclass     |     2
 pg_trgm       | pg_operator    |    10
 pg_trgm       | pg_opfamily    |     2
 pg_trgm       | pg_proc        |    31
 pg_trgm       | pg_type        |     2
 unaccent      | pg_proc        |     4
 unaccent      | pg_ts_dict     |     1
 unaccent      | pg_ts_template |     1
(15 rows)
```

Fifteen rows and four very different shapes.

The trigram module is a module in the ordinary sense: two types, thirty one
functions, ten operators, two operator families and two operator classes. The
phonetic one is eleven functions and nothing else at all: no operator, no
class, no type. The accent remover is four functions plus a template plus a
dictionary. The two templates are two functions each plus a template plus a
dictionary, and that is the whole module.

That difference decides what you can do with each of them, and the rest of the
lesson is largely about it. A module with operator classes can be indexed on
the operator. A module with eleven functions and no operators can be indexed
only through an expression, and only if the function is immutable. A module
whose entire output is a template cannot be called at all until you have made
something out of it.

The two types the trigram module brings are not types you store.

```console runnable
$ psql -w -X -d learner -c "select t.typname, t.typlen, t.typcategory from pg_type t join pg_depend d on d.objid = t.oid join pg_extension e on e.oid = d.refobjid where d.refclassid = 'pg_extension'::regclass and e.extname = 'pg_trgm' order by 1"
 typname | typlen | typcategory 
---------+--------+-------------
 _gtrgm  |     -1 | A
 gtrgm   |     -1 | U
(2 rows)
```

The signature type and its array. Both are variable length, and the plain one
is in category U, which is the catalogue's way of saying it has no category,
because nothing ever declares a column of it. It is the key type of the GiST
operator class, which is to say the thing the index stores instead of the
string.

## Settings that are not there yet

The trigram module has three settings, and this is what they look like before
anything has used it.

```console runnable
$ psql -w -X -d learner -c "select count(*) from pg_settings where name like 'pg_trgm%'"
 count 
-------
     0
(1 row)
```

Nothing. The module is installed, its functions are in the catalogue, and the
settings it defines do not exist.

They appear the moment the library is loaded, and the library is loaded the
first time a backend calls one of its functions.

```console runnable
$ psql -w -X -d learner -c "select similarity('a', 'a')" -c "select name, setting, context from pg_settings where name like 'pg_trgm%' order by 1"
 similarity 
------------
          1
(1 row)

                   name                   | setting | context 
------------------------------------------+---------+---------
 pg_trgm.similarity_threshold             | 0.3     | user
 pg_trgm.strict_word_similarity_threshold | 0.5     | user
 pg_trgm.word_similarity_threshold        | 0.6     | user
(3 rows)
```

One trivial call, and three settings arrive with a default and a context of
user, which means any role may set them in their own session. This is the same
arrangement as the preloaded libraries in the module on [[configuration]],
and the reason is the same: the
settings are registered by the library's initialisation code, and installing an
extension does not run any library code.

There is an older way to read and write the first of the three, from before
Postgres had per module settings at all.

```console runnable
$ psql -w -X -d learner -c "select show_limit() as before, set_limit(0.5) as set_to, show_limit() as after, current_setting('pg_trgm.similarity_threshold') as the_setting"
 before | set_to | after | the_setting 
--------+--------+-------+-------------
    0.3 |    0.5 |   0.5 | 0.5
(1 row)
```

Two functions, one reading and one setting, and the setting one returns its new
value. The fourth column is the point of the block: the function and the
setting are the same thing, so a session that calls the function and a session
that sets the variable are doing one thing in two spellings. The function is
the deprecated spelling, and the only reason to know it is that older code and
older answers on the internet are full of it.

## Ten operators

The module's ten operators are all text against text.

```console runnable
$ psql -w -X -d learner -c "select oprname, oprresult::regtype::text as result, oprcode::text as function from pg_operator where oprleft = 'text'::regtype and oprright = 'text'::regtype and oprcode::text ~ 'similarity' order by oprresult, oprname"
 oprname | result  |                 function                  
---------+---------+-------------------------------------------
 %       | boolean | similarity_op
 %>      | boolean | word_similarity_commutator_op
 %>>     | boolean | strict_word_similarity_commutator_op
 <%      | boolean | word_similarity_op
 <<%     | boolean | strict_word_similarity_op
 <->     | real    | similarity_dist
 <->>    | real    | word_similarity_dist_commutator_op
 <->>>   | real    | strict_word_similarity_dist_commutator_op
 <<->    | real    | word_similarity_dist_op
 <<<->   | real    | strict_word_similarity_dist_op
(10 rows)
```

Four return a boolean and six return a real, and they come in three strictness
levels.

The first group asks whether two strings are similar enough: the plain one
compares whole strings, the word one asks whether a continuous extent of the
second string matches the first, and the strict word one asks the same with the
extent forced to begin and end at word boundaries. Each of the three has its
own threshold setting, which is why there are three settings rather than one.

The second group is the same three questions as a distance rather than a
boolean, where the distance is one minus the similarity. A distance operator is
what an index can sort on, which makes those three the nearest neighbour half
of the module.

The commutators are in there twice over because an operator with its arguments
swapped is a different operator in the catalogue, and the index can only answer
one of the two spellings. That turns out to matter enough to get its own
section below.

What all of them are built on is a set of three character substrings.

```console runnable
$ psql -w -X -d learner -c "select show_trgm('Hello, world!')"
                           show_trgm                           
---------------------------------------------------------------
 {"  h","  w"," he"," wo",ell,hel,"ld ",llo,"lo ",orl,rld,wor}
(1 row)
```

Punctuation is dropped, the string is lower cased, and each word is padded with
two spaces in front and one behind, so a five letter word contributes seven
trigrams rather than three. The padding is why a short string still has
something to match on.

```console runnable
$ psql -w -X -d learner -c "select array_length(show_trgm('abc'), 1) as trigrams_in_abc, show_trgm('abc')"
 trigrams_in_abc |        show_trgm        
-----------------+-------------------------
               4 | {"  a"," ab",abc,"bc "}
(1 row)
```

Three characters give four trigrams, which is the shortest useful case.

The three similarity functions on one pair of strings, which is the clearest
way to see what the three levels mean.

```console runnable
$ psql -w -X -d learner -c "select round(similarity('word', 'two words')::numeric, 6) as plain, round(word_similarity('word', 'two words')::numeric, 6) as word, round(strict_word_similarity('word', 'two words')::numeric, 6) as strict"
  plain   |   word   |  strict  
----------+----------+----------
 0.363636 | 0.800000 | 0.571429
(1 row)
```

The same two strings give 0.36, 0.80 and 0.57. The plain similarity is low
because it compares the whole of both strings and the second is twice as long
as the first. The word similarity is high because there is an extent inside the
second string that matches the first almost exactly. The strict word similarity
is in between, because it insists the extent start and end on a word boundary
and the matching extent does not quite.

One more reading before the table, to make a point about where those settings
live.

```console runnable
$ psql -w -X -d learner -c "select name, setting from pg_settings where name like 'pg_trgm%' order by 1"
 name | setting 
------+---------
(0 rows)
```

Empty again. The settings came back for the session that called a function and
went away with it, which means every one of those readings is per session and
nothing about the module is configured server wide unless somebody preloads the
library.

## A table to index

Two thousand names, ten surnames with a number stuck on the end so that every
value is distinct.

```console runnable
$ psql -w -X -q -d learner -c "create table tx_name (id int primary key, name text not null)" -c "insert into tx_name select i, (array['Smith','Smyth','Schmidt','Smithson','Ekstrom','Thompson','Tomson','Thomsen','Anderson','Andersen'])[1 + (i % 10)] || ' ' || i from generate_series(1, 2000) i" -c "analyze tx_name"
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from tx_name"
2000
```

A GIN index on the text column, written the way you would write one for any
other type.

```console runnable
$ psql -w -X -d learner -c "create index tx_name_gin on tx_name using gin (name)"
ERROR:  data type text has no default operator class for access method "gin"
HINT:  You must specify an operator class for the index or define a default operator class for the data type.
```

Refused, and the message is the important part. There is no default operator
class for text in GIN, so the access method has nothing to store. The classes
that make this work are the ones the module installed, and they have to be
named.

```console runnable
$ psql -w -X -q -d learner -c "create index tx_name_gin on tx_name using gin (name gin_trgm_ops)"
```

That one works. The two classes are the module's whole index contribution.

```console runnable
$ psql -w -X -d learner -c "select o.opcname, a.amname, o.opcdefault, o.opckeytype::regtype::text as key_type from pg_opclass o join pg_am a on a.oid = o.opcmethod join pg_depend d on d.objid = o.oid join pg_extension e on e.oid = d.refobjid where d.refclassid = 'pg_extension'::regclass and e.extname = 'pg_trgm' order by 1"
    opcname    | amname | opcdefault | key_type 
---------------+--------+------------+----------
 gin_trgm_ops  | gin    | f          | integer
 gist_trgm_ops | gist   | f          | gtrgm
(2 rows)
```

A GIN class whose keys are integers, which is the hash of each trigram, and a
GiST class whose keys are the signature type from earlier. Neither is marked
default, which is the catalogue reason for the refusal above: a class that is
not the default for its type and access method must be written out in the index
definition.

The strategies each class carries are what decide which queries the index can
answer.

```console runnable
$ psql -w -X -d learner -c "select amopopr::regoperator::text as operator, amopstrategy from pg_amop where amopfamily = (select opcfamily from pg_opclass o join pg_am m on m.oid = o.opcmethod where o.opcname = 'gin_trgm_ops' and m.amname = 'gin') order by amopstrategy"
    operator    | amopstrategy 
----------------+--------------
 %(text,text)   |            1
 ~~(text,text)  |            3
 ~~*(text,text) |            4
 ~(text,text)   |            5
 ~*(text,text)  |            6
 %>(text,text)  |            7
 %>>(text,text) |            9
 =(text,text)   |           11
(8 rows)
```

Eight for GIN: the plain similarity operator, the two case sensitive and case
insensitive pattern operators, the two regular expression operators, two of the
word similarity operators and equality.

```console runnable
$ psql -w -X -d learner -c "select amopopr::regoperator::text as operator, amopstrategy, amoppurpose from pg_amop where amopfamily = (select opcfamily from pg_opclass o join pg_am m on m.oid = o.opcmethod where o.opcname = 'gist_trgm_ops' and m.amname = 'gist') order by amoppurpose, amopstrategy"
     operator     | amopstrategy | amoppurpose 
------------------+--------------+-------------
 <->(text,text)   |            2 | o
 <->>(text,text)  |            8 | o
 <->>>(text,text) |           10 | o
 %(text,text)     |            1 | s
 ~~(text,text)    |            3 | s
 ~~*(text,text)   |            4 | s
 ~(text,text)     |            5 | s
 ~*(text,text)    |            6 | s
 %>(text,text)    |            7 | s
 %>>(text,text)   |            9 | s
 =(text,text)     |           11 | s
(11 rows)
```

Eleven for GiST, in two groups. The eight the purpose column marks s are search
strategies and are the same eight the GIN class carries. The three marked o are
ordering strategies, and they are the three distance operators. That is the one
thing the GiST class can do that the GIN class cannot, and the reason both
classes exist.

## What the index is actually used for

The pattern the course has used before, and a more selective one.

```console runnable
$ psql -w -X -d learner -c "select count(*) as mith from tx_name where name like '%mith%'" -c "select count(*) as hmidt_19 from tx_name where name like '%hmidt 19%'"
 mith 
------
  400
(1 row)

 hmidt_19 
----------
       11
(1 row)
```

Four hundred rows out of two thousand match the first and eleven match the
second.

```console runnable
$ psql -w -X -d learner -c "explain (costs off) select id from tx_name where name like '%hmidt 19%'"
               QUERY PLAN               
----------------------------------------
 Seq Scan on tx_name
   Filter: (name ~~ '%hmidt 19%'::text)
(2 rows)
```

A sequential scan, and the planner is right. On a two thousand row table a
sequential scan beats reading an index and then the heap, whatever the index
is. The trigram index earns its place at a size where that stops being true,
and nothing in this lab is that size.

To see what it would do, make the alternative expensive.

```console runnable
$ psql -w -X -d learner -c "set enable_seqscan = off" -c "explain (costs off) select id from tx_name where name like '%hmidt 19%'" | head -7
SET
                    QUERY PLAN                    
--------------------------------------------------
 Bitmap Heap Scan on tx_name
   Recheck Cond: (name ~~ '%hmidt 19%'::text)
   ->  Bitmap Index Scan on tx_name_gin
         Index Cond: (name ~~ '%hmidt 19%'::text)
```

A bitmap index scan with a recheck condition, which is the shape every trigram
query takes. The index returns candidate rows whose trigrams overlap the
pattern's and the recheck applies the real pattern to each of them, because
trigram overlap is a necessary condition for a match and not a sufficient one.

The similarity operator reads the same way.

```console runnable
$ psql -w -X -d learner -c "select count(*) from tx_name where name % 'Smithson 1500'"
 count 
-------
   320
(1 row)
```

Three hundred and twenty rows are within the default threshold of that string,
which is most of the Smithsons plus some of the Smiths.

```console runnable
$ psql -w -X -d learner -c "set enable_seqscan = off" -c "explain (costs off) select id from tx_name where name % 'Smithson 1500'" | head -7
SET
                     QUERY PLAN                     
----------------------------------------------------
 Bitmap Heap Scan on tx_name
   Recheck Cond: (name % 'Smithson 1500'::text)
   ->  Bitmap Index Scan on tx_name_gin
         Index Cond: (name % 'Smithson 1500'::text)
```

The same bitmap shape, with the operator itself as the index condition. Notice
what that means about the threshold: the index condition is written as an
operator with no number in it, and the number comes from the session's setting
at the moment the query runs. Two sessions with different thresholds reading the
same index get different answers from the same index condition, which is fine
and worth knowing.

## The spelling the index can answer

The word similarity operators are the ones where the two spellings matter.

```console runnable
$ psql -w -X -d learner -c "select count(*) as column_in_the_phrase from tx_name where name <% 'Smithson 1500 and Sons'" -c "select count(*) as the_same_swapped from tx_name where 'Smithson 1500 and Sons' %> name" -c "select count(*) as phrase_in_the_column from tx_name where name %> 'Smithson 1500 and Sons'" -c "select count(*) as strictly from tx_name where name %>> 'Smithson 1500 and Sons'"
 column_in_the_phrase 
----------------------
                  201
(1 row)

 the_same_swapped 
------------------
              201
(1 row)

 phrase_in_the_column 
----------------------
                    0
(1 row)

 strictly 
----------
        1
(1 row)
```

Four counts of the same two strings. The first says the column is a word inside
the phrase and finds two hundred and one rows. The second is the same question
with the arguments swapped onto the commutator, and finds the same two hundred
and one. The third looks the same and is not: it asks whether the phrase is a
word inside the column, which is false for every short name, and finds nothing.
The fourth is the strict version of the third and finds one row, which is the
name that is the whole phrase up to a word boundary.

Now the plans.

```console runnable
$ psql -w -X -d learner -c "set enable_seqscan = off" -c "explain (costs off) select id from tx_name where name <% 'Smithson 1500 and Sons'" | head -6
SET
                     QUERY PLAN                     
----------------------------------------------------
 Seq Scan on tx_name
   Disabled: true
   Filter: (name <% 'Smithson 1500 and Sons'::text)
```

A sequential scan marked disabled. The planner had no index path at any cost,
because the operator in the query is not one of the eight the class carries.

```console runnable
$ psql -w -X -d learner -c "set enable_seqscan = off" -c "explain (costs off) select id from tx_name where name %> 'Smithson 1500 and Sons'" | head -7
SET
                          QUERY PLAN                          
--------------------------------------------------------------
 Bitmap Heap Scan on tx_name
   Recheck Cond: (name %> 'Smithson 1500 and Sons'::text)
   ->  Bitmap Index Scan on tx_name_gin
         Index Cond: (name %> 'Smithson 1500 and Sons'::text)
```

A bitmap index scan. Same table, same index, same pair of strings, and the only
difference is which of the two commutating spellings was written.

So the rule is that the index answers the spelling whose left argument is the
indexed column, and that spelling asks whether the query string appears inside
the column. That is the right way round for a column of documents and the wrong
way round for a column of short names being matched against a long query, which
is a case the index cannot help with at all. Knowing that before you design the
query is worth more than knowing the ten operator names.

## The other class, and the signature

Swap the GIN index for a GiST one.

```console runnable
$ psql -w -X -q -d learner -c "drop index tx_name_gin" -c "create index tx_name_gist on tx_name using gist (name gist_trgm_ops)"
```

```console runnable
$ psql -w -X -d learner -c "select substring(indexdef from 'USING .*') as using_clause from pg_indexes where indexname = 'tx_name_gist'"
          using_clause           
---------------------------------
 USING gist (name gist_trgm_ops)
(1 row)
```

The definition prints the class because it is not the default.

```console runnable
$ psql -w -X -d learner -c "explain (costs off) select name from tx_name order by name <-> 'Smyth 7' limit 3"
                   QUERY PLAN                   
------------------------------------------------
 Limit
   ->  Index Scan using tx_name_gist on tx_name
         Order By: (name <-> 'Smyth 7'::text)
(3 rows)
```

An index scan with an order by inside it and no sort above it, which is the
nearest neighbour plan from the lesson on [[the-other-index-types]]. The GiST
class can produce it because it carries the three ordering strategies.

```console runnable
$ psql -w -X -d learner -c "select name, round((name <-> 'Smyth 7')::numeric, 3) as distance from tx_name order by name <-> 'Smyth 7', name limit 3"
   name    | distance 
-----------+----------
 Smyth 71  |    0.300
 Smyth 701 |    0.364
 Smyth 711 |    0.364
(3 rows)
```

The three nearest names to a string that is not in the table, with their
distances. The first is the name that differs from the query only by digits.

The signature the GiST class stores has a length, and the length is an operator
class parameter.

```console runnable
$ psql -w -X -d learner -c "select count(*) as under_the_shipped_signature from tx_name where name % 'Smithson 1500'"
 under_the_shipped_signature 
-----------------------------
                         320
(1 row)
```

```console runnable
$ psql -w -X -q -d learner -c "drop index tx_name_gist" -c "create index tx_name_g8 on tx_name using gist (name gist_trgm_ops(siglen = 8))"
```

```console runnable
$ psql -w -X -d learner -c "select substring(indexdef from 'gist_trgm_ops.*') as the_class from pg_indexes where indexname = 'tx_name_g8'"
          the_class          
-----------------------------
 gist_trgm_ops (siglen='8'))
(1 row)
```

The definition prints the parameter back. Eight bytes is sixty four bits to
hold every trigram of a string, which collides heavily.

```console runnable
$ psql -w -X -d learner -c "select count(*) as under_eight_bytes from tx_name where name % 'Smithson 1500'"
 under_eight_bytes 
-------------------
               320
(1 row)
```

The same three hundred and twenty rows. A shorter signature does not change the
answer, because the recheck is doing the real comparison.

```console runnable
$ psql -w -X -d learner -c "set enable_seqscan = off" -c "explain (costs off) select id from tx_name where name % 'Smithson 1500'" | head -7
SET
                     QUERY PLAN                     
----------------------------------------------------
 Bitmap Heap Scan on tx_name
   Recheck Cond: (name % 'Smithson 1500'::text)
   ->  Bitmap Index Scan on tx_name_g8
         Index Cond: (name % 'Smithson 1500'::text)
```

And the plan is the same shape. What a shorter signature changes is how many
rows reach the recheck, which is work rather than correctness.

```console runnable
$ psql -w -X -q -d learner -c "drop index tx_name_g8" -c "create index tx_name_g256 on tx_name using gist (name gist_trgm_ops(siglen = 256))"
```

```console runnable
$ psql -w -X -d learner -c "select count(*) as under_256_bytes from tx_name where name % 'Smithson 1500'"
 under_256_bytes 
-----------------
             320
(1 row)
```

Two hundred and fifty six bytes, and the same answer again. The signature length
is a space and false positive trade off and nothing else, which is a comforting
thing to know about a parameter you are tempted to tune.

Put the GIN index back for the next section.

```console runnable
$ psql -w -X -q -d learner -c "drop index tx_name_g256" -c "create index tx_name_gin on tx_name using gin (name gin_trgm_ops)"
```

## Eleven functions and no operators

The phonetic module's whole contents.

```console runnable
$ psql -w -X -d learner -c "select proname, pronargs, pg_get_function_result(oid) as result, provolatile, proparallel from pg_proc d where pronamespace = 'public'::regnamespace and exists (select 1 from pg_depend dd join pg_extension e on e.oid = dd.refobjid where dd.objid = d.oid and dd.refclassid = 'pg_extension'::regclass and e.extname = 'fuzzystrmatch') order by 1, 2"
        proname         | pronargs | result  | provolatile | proparallel 
------------------------+----------+---------+-------------+-------------
 daitch_mokotoff        |        1 | text[]  | i           | s
 difference             |        2 | integer | i           | s
 dmetaphone             |        1 | text    | i           | s
 dmetaphone_alt         |        1 | text    | i           | s
 levenshtein            |        2 | integer | i           | s
 levenshtein            |        5 | integer | i           | s
 levenshtein_less_equal |        3 | integer | i           | s
 levenshtein_less_equal |        6 | integer | i           | s
 metaphone              |        2 | text    | i           | s
 soundex                |        1 | text    | i           | s
 text_soundex           |        1 | text    | i           | s
(11 rows)
```

Eleven functions, every one of them immutable and parallel safe, which is the
best thing about them. Four names appear once and three appear twice because
they have an optional group of cost arguments.

The edit distance function, four ways.

```console runnable
$ psql -w -X -d learner -c "select levenshtein('kitten', 'sitting') as plain, levenshtein('kitten', 'sitting', 10, 1, 10) as deletion_costs_ten, levenshtein_less_equal('kitten', 'sitting', 2) as capped_at_two, levenshtein_less_equal('kitten', 'sitting', 5) as capped_at_five"
 plain | deletion_costs_ten | capped_at_two | capped_at_five 
-------+--------------------+---------------+----------------
     3 |                 30 |             3 |              3
(1 row)
```

Three is the plain distance between those two words. The second reading is the
same comparison with the cost of an insertion and a deletion set to ten and a
substitution left at one, which gives thirty, because the cheapest route is
three substitutions. The third and fourth are the capped version, which stops
early once it knows the answer exceeds the cap, and returns the cap plus one
when it does. Both read three here because three is the real answer and it is
within both caps.

The phonetic codes, all of them at once.

```console runnable
$ psql -w -X -d learner -c "select metaphone('Thompson', 4) as four, metaphone('Thompson', 10) as ten, dmetaphone('Thompson') as double, dmetaphone_alt('Thompson') as alternate, soundex('Thompson') as soundex, difference('Thompson', 'Tomson') as difference"
 four |  ten  | double | alternate | soundex | difference 
------+-------+--------+-----------+---------+------------
 0MPS | 0MPSN | TMPS   | TMPS      | T512    |          2
(1 row)
```

The metaphone function takes an output length and the zero in its result is how
it writes a TH sound. The double metaphone pair returns a primary and an
alternate code, which are the same for this name and differ for names whose
pronunciation is ambiguous. The soundex code is the old four character one, a
letter and three digits. The difference function is soundex applied to both
arguments and the number of matching positions counted, from zero to four, so
two means the two codes agree on half of it.

The newest function in the module returns something different.

```console runnable
$ psql -w -X -d learner -c "select daitch_mokotoff('Smith') as smith, daitch_mokotoff('Schmidt') as schmidt, daitch_mokotoff('Smith') && daitch_mokotoff('Schmidt') as they_overlap"
  smith   | schmidt  | they_overlap 
----------+----------+--------------
 {463000} | {463000} | t
(1 row)
```

An array, not a string, and the two spellings of that surname produce the same
single code. The overlap operator is the comparison this function is designed
for.

```console runnable
$ psql -w -X -d learner -c "select daitch_mokotoff('Peters') as peters"
     peters      
-----------------
 {739400,734000}
(1 row)
```

And here is why it is an array: a name whose pronunciation branches gets a code
per branch, and two names match if any of their codes agree. That is a cleaner
model than a single code with a tie break, and it is the reason the function
cannot return text.

## Indexing a module that has no classes

The module has no operator class, so nothing in it can be an index condition.
An expression index is the way round that, and the operator comes from
somewhere else entirely.

```console runnable
$ psql -w -X -q -d learner -c "create index tx_name_dm on tx_name using gin (daitch_mokotoff(name))"
```

That works, and the reason it works is a class the server already had.

```console runnable
$ psql -w -X -d learner -c "select amopopr::regoperator::text as operator, amopstrategy from pg_amop where amopfamily = (select opcfamily from pg_opclass o join pg_am a on a.oid = o.opcmethod where o.opcname = 'array_ops' and a.amname = 'gin') order by amopstrategy"
       operator        | amopstrategy 
-----------------------+--------------
 &&(anyarray,anyarray) |            1
 @>(anyarray,anyarray) |            2
 <@(anyarray,anyarray) |            3
 =(anyarray,anyarray)  |            4
(4 rows)
```

The built in GIN class for arrays, with four strategies of which the first is
the overlap operator. The index stores the array elements of the expression and
the overlap test is a search strategy on them, so the phonetic module gets index
support without ever shipping an operator class.

```console runnable
$ psql -w -X -d learner -c "set enable_seqscan = off" -c "explain (costs off) select id from tx_name where daitch_mokotoff(name) && daitch_mokotoff('Schmit 7')" | head -7
SET
                            QUERY PLAN                             
-------------------------------------------------------------------
 Bitmap Heap Scan on tx_name
   Recheck Cond: (daitch_mokotoff(name) && '{463000}'::text[])
   ->  Bitmap Index Scan on tx_name_dm
         Index Cond: (daitch_mokotoff(name) && '{463000}'::text[])
```

A bitmap index scan on the expression index, with the query's code array as a
constant in the index condition.

```console runnable
$ psql -w -X -d learner -c "select count(*) from tx_name where daitch_mokotoff(name) && daitch_mokotoff('Schmit 7')"
 count 
-------
   600
(1 row)
```

Six hundred rows share a code with that misspelling, which is three of the ten
surnames in the table.

## A dictionary with a function wrapped round it

The accent remover is the module whose two halves are easiest to confuse. The
half everybody uses is a function. The half that does the work is a dictionary,
and the dictionary reads a file.

```console runnable
$ wc -l /usr/share/postgresql/18/tsearch_data/unaccent.rules
2661 /usr/share/postgresql/18/tsearch_data/unaccent.rules
```

Two and a half thousand rules in the shipped file.

```console runnable
$ head -4 /usr/share/postgresql/18/tsearch_data/unaccent.rules | cat -A
M-BM-!^I!$
M-BM-)^I(C)$
M-BM-*^Ia$
M-BM-+^I<<$
```

Four lines with the tabs and the line ends made visible, because the characters
in the first column are not ASCII and would not survive being printed here any
other way. Each line is a character and its replacement separated by a tab, and
the replacement may be more than one character, which is how the copyright sign
becomes three.

```console runnable
$ stat -c '%a %U:%G %n' /usr/share/postgresql/18/tsearch_data/unaccent.rules
644 root:root /usr/share/postgresql/18/tsearch_data/unaccent.rules
```

Owned by root and readable by everybody, in the directory the server keeps
dictionary data in. That is the file the trusted flag at the top of this lesson
was about.

The dictionaries the five modules created.

```console runnable
$ psql -w -X -d learner -c "select d.dictname, t.tmplname, d.dictinitoption from pg_ts_dict d join pg_ts_template t on t.oid = d.dicttemplate where d.dictnamespace = 'public'::regnamespace order by 1"
 dictname |     tmplname     |   dictinitoption   
----------+------------------+--------------------
 intdict  | intdict_template | 
 unaccent | unaccent         | rules = 'unaccent'
 xsyn     | xsyn_template    | 
(3 rows)
```

Three dictionaries from three templates, and only one of them arrives with an
option. The accent remover's dictionary names its rules file, which is the file
just read.

```console runnable
$ psql -w -X -d learner -c "select ts_lexize('unaccent', 'Ekstr' || U&'\00F6' || 'm') as accented, ts_lexize('unaccent', 'Ekstrom') as plain, ts_lexize('unaccent', 'Ekstrom') is null as declined"
 accented  | plain | declined 
-----------+-------+----------
 {Ekstrom} |       | t
(1 row)
```

The dictionary returns an array of lexemes for a word it recognises and nothing
at all for a word it does not. A dictionary that returns null is declining the
token, which in a chain of dictionaries means pass it on to the next one. That
is not the same as returning an empty array, and the difference comes up again
two sections below.

The function is a wrapper over that dictionary.

```console runnable
$ psql -w -X -d learner -c "select proname, pronargs, pg_get_function_arguments(oid) as args, provolatile from pg_proc where proname = 'unaccent' order by pronargs"
 proname  | pronargs |        args         | provolatile 
----------+----------+---------------------+-------------
 unaccent |        1 | text                | s
 unaccent |        2 | regdictionary, text | s
(2 rows)
```

Two forms, one of which names a dictionary. Both are stable rather than
immutable, and that is the whole difficulty with this module, because the
function reads a file that can change under it. A function that may give a
different answer tomorrow cannot be used in an index expression.

```console runnable
$ psql -w -X -d learner -c "select unaccent('H' || U&'\00F4' || 'tel') as one_argument, unaccent('unaccent', 'H' || U&'\00F4' || 'tel') as two_arguments"
 one_argument | two_arguments 
--------------+---------------
 Hotel        | Hotel
(1 row)
```

Both forms give the same answer here. The one argument form uses a dictionary
called unaccent in the search path, which is the one the module created.

```console runnable
$ psql -w -X -d learner -c "create index tx_name_u on tx_name (unaccent(name))"
ERROR:  functions in index expression must be marked IMMUTABLE
```

Refused, and correctly. The index would be built from values the function
returned today and queried with values it returns tomorrow, and nothing would
notice the difference.

The way round it is a wrapper that makes the promise the module would not.

```console runnable
$ psql -w -X -q -d learner -c "create function tx_unaccent(text) returns text language sql immutable parallel safe strict as \$\$ select public.unaccent('public.unaccent', \$1) \$\$"
```

```console runnable
$ psql -w -X -d learner -c "select provolatile, proparallel, prosecdef from pg_proc where proname = 'tx_unaccent'"
 provolatile | proparallel | prosecdef 
-------------+-------------+-----------
 i           | s           | f
(1 row)
```

Immutable, parallel safe, and not a security definer. The function is a lie in
the strict sense: it promises an answer that will never change, over a function
that does not promise that, over a file that could be edited. The promise is
yours to keep, and the way to keep it is to rebuild the index if the rules file
ever changes.

```console runnable
$ psql -w -X -q -d learner -c "create index tx_name_u on tx_name (tx_unaccent(name))"
```

```console runnable
$ psql -w -X -d learner -tAc "select count(*) from pg_indexes where tablename = 'tx_name'"
4
```

Four indexes on the table now. And the dependency the wrapper created is worth
seeing once.

```console runnable
$ psql -w -X -d learner -c "drop function tx_unaccent(text)" 2>&1 | head -4
ERROR:  cannot drop function tx_unaccent(text) because other objects depend on it
DETAIL:  index tx_name_u depends on function tx_unaccent(text)
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

The index depends on the function, so the function cannot be dropped while the
index exists. That is the same dependency rule as everywhere else in the
catalogue, and it is the mechanism that stops somebody redefining the function
under a built index.

## A template is not a dictionary

The server ships eight dictionary templates.

```console runnable
$ psql -w -X -d learner -c "select tmplname, tmplinit::regproc::text as init, tmpllexize::regproc::text as lexize from pg_ts_template order by 1"
     tmplname     |      init      |      lexize      
------------------+----------------+------------------
 intdict_template | dintdict_init  | dintdict_lexize
 ispell           | dispell_init   | dispell_lexize
 simple           | dsimple_init   | dsimple_lexize
 snowball         | dsnowball_init | dsnowball_lexize
 synonym          | dsynonym_init  | dsynonym_lexize
 thesaurus        | thesaurus_init | thesaurus_lexize
 unaccent         | unaccent_init  | unaccent_lexize
 xsyn_template    | dxsyn_init     | dxsyn_lexize
(8 rows)
```

Each is a pair of C functions, one that reads the options and one that answers
for a token. Six of the eight come with the server and two came from the two
modules installed at the top of this lesson.

A template cannot be used in a configuration. What goes in a configuration is a
dictionary, which is a template plus a set of options, and both modules created
one as a sample.

The integer one first, as it ships.

```console runnable
$ psql -w -X -d learner -c "select ts_lexize('intdict', '123456789') as long_number, ts_lexize('intdict', '42') as short_number, ts_lexize('intdict', 'word') as not_a_number"
 long_number | short_number | not_a_number 
-------------+--------------+--------------
 {123456}    | {42}         | {word}
(1 row)
```

Three readings. A nine digit number comes back as its first six digits. A two
digit number comes back whole. A word comes back unchanged, because this
dictionary is only ever given number tokens by a real configuration and will
pass anything else through.

The six is a default, and it is an option.

```console runnable
$ psql -w -X -q -d learner -c "alter text search dictionary intdict (maxlen = 4)"
```

```console runnable
$ psql -w -X -d learner -c "select ts_lexize('intdict', '123456789') as maxlen_four, (select dictinitoption from pg_ts_dict where dictname = 'intdict') as the_option"
 maxlen_four | the_option 
-------------+------------
 {1234}      | maxlen = 4
(1 row)
```

Four digits now, and the option is visible in the catalogue beside the
dictionary. This is what a dictionary is: a template, plus that string.

The other behaviour for a long number.

```console runnable
$ psql -w -X -q -d learner -c "alter text search dictionary intdict (rejectlong = true)"
```

```console runnable
$ psql -w -X -d learner -c "select ts_lexize('intdict', '123456789') as too_long, ts_lexize('intdict', '1234') as short_enough, ts_lexize('intdict', '123456789') = '{}' as an_empty_array"
 too_long | short_enough | an_empty_array 
----------+--------------+----------------
 {}       | {1234}       | t
(1 row)
```

An empty array rather than a truncated one. An empty array from a dictionary
means the token is a stop word: recognised, and deliberately producing no
lexeme at all. That is the difference from the null two sections above, and it
is the whole reason this option exists. A number longer than the limit is either
worth indexing by its prefix or not worth indexing at all, and those are
different decisions for different data.

One more option, and the whole option string.

```console runnable
$ psql -w -X -q -d learner -c "alter text search dictionary intdict (rejectlong = false, absval = true)"
```

```console runnable
$ psql -w -X -d learner -c "select ts_lexize('intdict', '-42') as absolute_value, (select dictinitoption from pg_ts_dict where dictname = 'intdict') as the_options"
 absolute_value |                    the_options                    
----------------+---------------------------------------------------
 {42}           | maxlen = 4, rejectlong = 'false', absval = 'true'
(1 row)
```

A negative number loses its sign. The option string now carries all three
settings in the order they were set, and a dictionary that has been altered
three times is still one catalogue row.

## The synonym template

The other module's dictionary, as it ships.

```console runnable
$ psql -w -X -d learner -c "select ts_lexize('xsyn', 'supernova') as with_no_rules, (select dictinitoption from pg_ts_dict where dictname = 'xsyn') as the_options"
 with_no_rules | the_options 
---------------+-------------
               | 
(1 row)
```

Nothing, and no options. A synonym dictionary with no rules file recognises no
words at all, which makes it useless and harmless. It needs a file.

```console runnable
$ cat /usr/share/postgresql/18/tsearch_data/xsyn_sample.rules
# Sample rules file for eXtended Synonym (xsyn) dictionary
# format is as follows:
#
# word synonym1 synonym2 ...
#
supernova sn sne 1987a
```

The shipped sample, which is four comment lines and one rule. The format is a
word and its synonyms separated by spaces.

```console runnable
$ psql -w -X -q -d learner -c "alter text search dictionary xsyn (rules = 'xsyn_sample')"
```

```console runnable
$ psql -w -X -d learner -c "select ts_lexize('xsyn', 'supernova') as the_defaults, ts_lexize('xsyn', 'sn') as a_synonym"
       the_defaults       | a_synonym 
--------------------------+-----------
 {supernova,sn,sne,1987a} | 
(1 row)
```

The word now produces four lexemes: itself and its three synonyms. The synonym
on its own produces nothing, which is the first of the four options.

```console runnable
$ psql -w -X -q -d learner -c "alter text search dictionary xsyn (keeporig = false)"
```

```console runnable
$ psql -w -X -d learner -c "select ts_lexize('xsyn', 'supernova') as without_the_original"
 without_the_original 
----------------------
 {sn,sne,1987a}
(1 row)
```

Without the original, the word produces only its synonyms. That is the setting
to use when the synonyms are the canonical form and the word is the one people
type.

```console runnable
$ psql -w -X -q -d learner -c "alter text search dictionary xsyn (keeporig = true, matchsynonyms = true)"
```

```console runnable
$ psql -w -X -d learner -c "select ts_lexize('xsyn', 'sn') as the_synonym_matches, ts_lexize('xsyn', 'supernova') as and_so_does_the_word"
   the_synonym_matches    |   and_so_does_the_word   
--------------------------+--------------------------
 {supernova,sn,sne,1987a} | {supernova,sn,sne,1987a}
(1 row)
```

Now the synonym matches too, and gives the same four lexemes as the word does.
This is the setting that makes the dictionary symmetric: any spelling finds any
other.

```console runnable
$ psql -w -X -q -d learner -c "alter text search dictionary xsyn (matchorig = false)"
```

```console runnable
$ psql -w -X -d learner -c "select ts_lexize('xsyn', 'supernova') as the_word_is_declined, ts_lexize('xsyn', 'sne') as the_synonym_is_not"
 the_word_is_declined |    the_synonym_is_not    
----------------------+--------------------------
                      | {supernova,sn,sne,1987a}
(1 row)
```

And this is the opposite corner. The word itself is declined and the synonyms
are not, which indexes a document by the synonyms of the words in it and not by
the words. It is a strange thing to want and it is one option away.

Four options, four questions, and they are independent. Whether the original
word is matched, whether the synonyms are matched, whether the original is kept
in the output, and whether the synonyms are kept. Set them back to something
sensible before the next section.

```console runnable
$ psql -w -X -q -d learner -c "alter text search dictionary xsyn (matchorig = true, matchsynonyms = false, keeporig = true, keepsynonyms = true)"
```

## Both of them in a configuration

A configuration is a map from token type to a chain of dictionaries. Copy the
simplest one the server ships and change two entries.

```console runnable
$ psql -w -X -q -d learner -c "create text search configuration tx_cfg (copy = simple)" -c "alter text search configuration tx_cfg alter mapping for int, uint with intdict" -c "alter text search configuration tx_cfg alter mapping for asciiword, word with xsyn, simple"
```

```console runnable
$ psql -w -X -d learner -c "select t.alias, array_agg(d.dictname order by m.mapseqno) as dictionaries from pg_ts_config c join pg_ts_config_map m on m.mapcfg = c.oid join pg_ts_dict d on d.oid = m.mapdict join (select * from ts_token_type('default')) t on t.tokid = m.maptokentype where c.cfgname = 'tx_cfg' and d.dictname <> 'simple' group by 1 order by 1"
   alias   | dictionaries 
-----------+--------------
 asciiword | {xsyn}
 int       | {intdict}
 uint      | {intdict}
 word      | {xsyn}
(4 rows)
```

Four token types changed. The two integer ones go to the integer dictionary
alone, and the two word ones go to the synonym dictionary followed by the
simple one, which is the fallback for every word the synonym dictionary
declines.

The same sentence through the configuration it was copied from, and through the
new one.

```console runnable
$ psql -w -X -d learner -c "select to_tsvector('simple', 'A supernova in 1987 with serial 123456789 and -42 degrees')"
                                            to_tsvector                                             
----------------------------------------------------------------------------------------------------
 '-42':9 '123456789':7 '1987':4 'a':1 'and':8 'degrees':10 'in':3 'serial':6 'supernova':2 'with':5
(1 row)
```

```console runnable
$ psql -w -X -d learner -c "select to_tsvector('tx_cfg', 'A supernova in 1987 with serial 123456789 and -42 degrees')"
                                                      to_tsvector                                                      
-----------------------------------------------------------------------------------------------------------------------
 '1234':7 '1987':4 '1987a':2 '42':9 'a':1 'and':8 'degrees':10 'in':3 'serial':6 'sn':2 'sne':2 'supernova':2 'with':5
(1 row)
```

Ten lexemes become thirteen, and three things happened. The nine digit serial
became its first four digits, because of the integer dictionary and the maxlen
option set earlier. The negative number lost its sign. And the word supernova
contributed four lexemes at the same position, itself and its three synonyms,
which is what a synonym dictionary is for: the document is indexed under every
spelling, so a query for any of them finds it.

Which dictionary answered which token.

```console runnable
$ psql -w -X -d learner -c "select alias, token, dictionaries::text as chain, dictionary::text as answered, lexemes::text as lexemes from ts_debug('tx_cfg', 'supernova 123456789') where alias <> 'blank'"
   alias   |   token   |     chain     | answered |         lexemes          
-----------+-----------+---------------+----------+--------------------------
 asciiword | supernova | {xsyn,simple} | xsyn     | {supernova,sn,sne,1987a}
 uint      | 123456789 | {intdict}     | intdict  | {1234}
(2 rows)
```

The debug function gives the token type, the chain the configuration maps it to,
the dictionary that actually answered, and the lexemes it produced. For the word
the chain had two entries and the first one answered. For the number the chain
had one. A chain is tried in order until a dictionary returns something other
than null, which is why the simple dictionary sits at the end of the word chain
and why the order in the alter statement is not arbitrary.

## The same jobs in MySQL

MySQL has one of these four things built in and no mechanism for the other
three.

```console runnable
$ mysql learner -e "select soundex('Thompson') as thompson, soundex('Tomson') as tomson, soundex('Thompson') = soundex('Tomson') as the_same, length(soundex('Thompson')) as code_length"
thompson	tomson	the_same	code_length
T5125	T525	0	5
```

The phonetic code is there as a function, and the code it gives is not the one
Postgres gives. Five characters rather than four, because MySQL does not
truncate the code at four, and the two names therefore disagree where the four
character codes would have agreed.

There is also an operator for it.

```console runnable
$ mysql learner -e "select 'Thompson' sounds like 'Tomson' as sounds_like, 'Robert' sounds like 'Rupert' as robert_rupert"
sounds_like	robert_rupert
0	1
```

The comparison is a soundex equality test with its own syntax, and it answers
false for the pair that the four character code would have matched and true for
a pair that is phonetically closer.

The edit distance is not there.

```console runnable
$ mysql learner -e "select levenshtein('kitten','sitting')" 2>&1 | head -2
ERROR 1305 (42000) at line 1: FUNCTION learner.levenshtein does not exist
```

No such function, and nothing to install that would provide one. It is twenty
lines of SQL if you need it.

For the substring question, MySQL has something that looks closer than it is.

```console runnable
$ mysql learner -e "select plugin_name, plugin_type, plugin_status, load_option from information_schema.plugins where plugin_type = 'FTPARSER'"
plugin_name	plugin_type	plugin_status	load_option
ngram	FTPARSER	ACTIVE	ON
```

A full text parser plugin, active and loaded, whose job is to cut text into
fixed length pieces rather than words. That is the same idea as a trigram.

```console runnable
$ mysql learner -e "show variables like 'ngram_token_size'; show variables like 'innodb_ft_min_token_size'; show variables like 'innodb_ft_enable_stopword'"
Variable_name	Value
ngram_token_size	2
Variable_name	Value
innodb_ft_min_token_size	3
Variable_name	Value
innodb_ft_enable_stopword	ON
```

The piece length is two on this server, and the minimum token length is three,
and the two settings are about different things in a way that matters in a
moment.

```console runnable
$ mysql learner -e "set session ngram_token_size = 3" 2>&1 | head -2
ERROR 1238 (HY000) at line 1: Variable 'ngram_token_size' is a read only variable
```

Read only, so neither of those numbers can be changed for a session. Changing
them means editing the server configuration and restarting, and rebuilding
every full text index that used them.

A table with such an index, and the same substring question.

```console runnable
$ mysql learner -e "create table tx_m_name (id int primary key, name varchar(50) not null, fulltext ngram_idx (name) with parser ngram) engine=innodb; insert into tx_m_name values (1,'Smith'),(2,'Smyth'),(3,'Schmidt'),(4,'Smithson'),(5,'Thompson')"
```

```console runnable
$ mysql learner -e "select count(*) as two_letters from tx_m_name where match (name) against ('mi' in boolean mode); select count(*) as three_letters from tx_m_name where match (name) against ('mit' in boolean mode); select count(*) as natural_language from tx_m_name where match (name) against ('mit')"
two_letters
0
three_letters
0
natural_language
0
```

Three searches, three counts of zero.

```console runnable
$ mysql learner -e "select id, name from tx_m_name where match (name) against ('\"smith\"' in boolean mode) order by id"
id	name
1	Smith
4	Smithson
```

A quoted phrase search finds the two rows. So does the pattern that uses no
index at all.

```console runnable
$ mysql learner -e "select id, name from tx_m_name where name like '%mit%' order by id"
id	name
1	Smith
4	Smithson
```

```console runnable
$ mysql learner -e "explain select id from tx_m_name where match (name) against ('mit' in boolean mode)" | cut -f2,5,6,7,10
select_type	type	possible_keys	key	rows
SIMPLE	fulltext	ngram_idx	ngram_idx	1
```

And the plan claims the index for the search that found nothing. The honest
reading of those four blocks is that the index exists, the plan names it, and
getting a substring answer out of it needed the query written as a phrase. What
the trigram module gives instead is a fixed three character piece, a threshold
you can change per session, and a recheck that guarantees the answer is right
whatever the index returned.

## The same jobs in SQLite

SQLite has the phonetic function compiled in.

```console runnable
$ sqlite3 :memory: "select soundex('Thompson') as thompson, soundex('Tomson') as tomson, length(soundex('Thompson')) as code_length"
T512|T525|4
```

The four character code, the same as the Postgres one, in a library with no
extensions installed and nothing to install.

The edit distance is a different story.

```console runnable
$ sqlite3 :memory: "select editdist3('kitten','sitting')" 2>&1 | head -2
Error: in prepare, no such function: editdist3
  select editdist3('kitten','sitting')
```

The function that would provide it lives in an extension that this build does
not include.

```console runnable
$ sqlite3 :memory: "select name from pragma_module_list() where name in ('fts3','fts4','fts5','spellfix1','rtree') order by name"
fts3
fts4
fts5
rtree
```

Four of the five modules asked about are here and the spelling corrector is not.
That is the pattern for SQLite throughout this course: what you have is what was
compiled in, and the answer to can I add it is a question about the build rather
than about the database.

For the substring question, the full text module has a tokenizer that is exactly
a trigram.

```console runnable
$ sqlite3 /home/learner/disc/tx1/tx.db "create virtual table tx_s_name using fts5(name, tokenize='trigram')" "insert into tx_s_name values ('Smith'),('Smyth'),('Schmidt'),('Smithson'),('Thompson')" "select name from tx_s_name where name like '%mit%'"
Smith
Smithson
```

Five rows in, and a pattern search finds the two that contain those three
letters. No threshold, no operator class, and no index to name.

```console runnable
$ sqlite3 /home/learner/disc/tx1/tx.db "explain query plan select name from tx_s_name where name like '%mit%'"
QUERY PLAN
`--SCAN tx_s_name VIRTUAL TABLE INDEX 0:L0
```

The plan says the virtual table handled the pattern itself, which is the
tokenizer doing the work: with three character tokens, a pattern of three or
more characters becomes a lookup rather than a scan.

```console runnable
$ sqlite3 /home/learner/disc/tx1/tx.db "select name from tx_s_name where tx_s_name match 'mit'" "select count(*) from sqlite_master where name like 'tx_s_name%'"
Smith
Smithson
6
```

The same two rows from the module's own match syntax, and six tables in the
schema, which is the virtual table plus the five it keeps its data in.

## Clearing up

```console runnable
$ psql -w -X -q -d learner -c "drop text search configuration tx_cfg" -c "drop table tx_name" -c "drop function tx_unaccent(text)"
```

```console runnable
$ psql -w -X -q -d learner -c "drop extension dict_xsyn" -c "drop extension dict_int" -c "drop extension unaccent" -c "drop extension fuzzystrmatch" -c "drop extension pg_trgm"
```

```console runnable
$ psql -w -X -d learner -c "select (select count(*) from pg_extension) as extensions, (select count(*) from pg_class where relnamespace = 'public'::regnamespace and relname like 'tx%') as relations, (select count(*) from pg_ts_dict where dictnamespace = 'public'::regnamespace) as dictionaries, (select count(*) from pg_proc where pronamespace = 'public'::regnamespace and proname like 'tx%') as functions"
 extensions | relations | dictionaries | functions 
------------+-----------+--------------+-----------
          1 |         0 |            0 |         0
(1 row)
```

One extension, which is the procedural language the template database had. No
relations, no dictionaries and no functions of ours left in public.

```console runnable
$ mysql learner -e "drop table tx_m_name"
```

```console runnable
$ mysql learner -e "select count(*) as tables_left from information_schema.tables where table_schema = 'learner' and table_name like 'tx%'"
tables_left
0
```

```console runnable
$ rm -f /home/learner/disc/tx1/tx.db
```

```console runnable
$ /bin/ls /home/learner/disc/tx1/tx.db
ls: cannot access '/home/learner/disc/tx1/tx.db': No such file or directory
```

## What to remember

A text module's shape tells you what you can do with it. Operator classes mean
the operator can be an index condition; functions with no classes mean an
expression index or nothing.

The trigram module's three settings do not exist until a backend has called one
of its functions, and they go away with the session, because installing an
extension does not run any library code.

Both trigram operator classes have to be named in the index definition, because
neither is the default class for text in its access method.

The GiST class carries three ordering strategies and the GIN class carries
none, which is why the nearest neighbour plan needs GiST.

Of the two commutating spellings of a word similarity test the index answers
only one, and the one it answers asks whether the query appears inside the
indexed column.

The signature length of a GiST trigram index changes its size and the number of
rows that reach the recheck, and never the answer.

A function with no operator class can still be indexed if it is immutable, and
the operator can come from a class the server already had, which is how an
array of phonetic codes gets a GIN index.

The accent removing function is stable because it reads a file, so an index
expression needs an immutable wrapper, and keeping that promise means
rebuilding the index if the file changes.

A dictionary template is not a dictionary. A dictionary is a template plus an
option string, it lives in one catalogue row, and a configuration maps token
types to chains of them.

A dictionary that returns null is declining a token and the next dictionary in
the chain gets it. A dictionary that returns an empty array is calling it a stop
word, and nothing gets it.
```quiz
id: tx-q1
question: One text module installs thirty one functions, ten operators and two operator classes. Another installs eleven functions and nothing else. What does that difference decide?
options:
  - text: Whether a query can use the module through an index condition on its own operator, or only through an expression index
    correct: true
    explain: An operator class is the thing that lets an access method store a value and answer a comparison on it, so a module with classes can be named in an index definition and its operator can be an index condition. A module with functions and no classes has to be indexed through an expression, which means the function must be immutable, and the operator doing the comparison has to come from somewhere else. The phonetic module gets its operator from the built in array class.
  - text: Which of the two is trusted and can be installed by an ordinary role
    why: Both are trusted on this server, as the version listing shows. The flag depends on what the module reads and writes rather than on how many objects it creates.
  - text: Which of the two needs its library loaded before its functions work
    why: Both load their library the first time a backend calls one of their functions, and neither needs anything preloaded. What the trigram module has that the other does not is three settings, which arrive with the library.
  - text: How much of the module survives a dump and restore
    why: A dump carries one create extension statement for either of them and none of the definitions, so both survive exactly as well as the other, provided the module is installed on the machine being restored to.
```
```quiz
id: tx-q2
question: A session installs the trigram module and then asks for its three settings, and gets nothing. One trivial function call later all three are there. Why?
options:
  - text: The settings are registered by the library's initialisation code, and installing an extension runs no library code at all
    correct: true
    explain: An install statement runs a script of SQL declarations, which puts functions and operators and classes in the catalogue with a pointer to a shared object. Nothing maps that shared object into the backend. The first call to one of those functions makes the dynamic loader map it, the module's initialisation function runs, and that is what defines the settings. They are per backend, so a new session starts with none of them again.
  - text: The settings are only visible to a superuser until the module has been used
    why: The context column reads user, which means any role may read and set them in its own session. Before the library is loaded there is nothing to read at any privilege level, because the setting does not exist.
  - text: The install statement is transactional and the settings appear after the commit
    why: The install was not inside an explicit transaction, and in any case a setting is not a catalogue object. It is a backend level registration that does not take part in a transaction.
  - text: The settings are read from the configuration file, which the install did not reload
    why: None of the three is in the configuration file on this server, and setting them in a session needs no reload. A reload cannot create a setting for a library the backend has not loaded.
```
```quiz
id: tx-q3
question: A GIN index on a text column is refused with a message about there being no default operator class. What is actually missing?
options:
  - text: The name of one of the two classes the module installed, because neither is marked as the default class for text in its access method
    correct: true
    explain: The catalogue listing shows both classes with the default flag false. A default class is what lets you leave the class out of an index definition, and the module deliberately does not claim that position for text in either access method, because a trigram index is one of several things you might want. Naming the class fixes it, and the same is true of the GiST one.
  - text: The library, which has not been loaded into this backend yet
    why: The error came from the catalogue lookup for an operator class, which happens before any index code runs. A missing library gives an error from the dynamic loader naming the file.
  - text: The extension, which was installed into another schema
    why: Both classes were installed into public and the search path includes it, which is why naming the class works in the very next statement.
  - text: An operator class parameter, which GIN indexes on text require
    why: The GIN class takes no parameters at all. The GiST one takes a signature length and defaults it when you leave it out.
```
```quiz
id: tx-q4
question: The same table, the same column and the same module, and only the GiST index can produce the nearest neighbour plan. What in the catalogue says so?
options:
  - text: Three of the GiST class's eleven strategies have a purpose of o, which marks them as ordering operators, and the GIN class has none
    correct: true
    explain: The strategy listing for the GiST class shows eight search strategies and three ordering ones, and the three ordering ones are the distance operators. An ordering strategy is what an access method needs in order to return rows in distance order from inside the index scan, with no sort above it. The GIN class carries the same eight search strategies and nothing with purpose o, so there is no plan for it to produce.
  - text: The GiST class stores the whole string and the GIN class stores only hashes
    why: Neither stores the whole string. The GiST class stores a fixed length signature of the trigram set and the GIN class stores one integer per trigram, and both need a recheck against the heap.
  - text: The GiST index is smaller, so the planner prefers it
    why: Size decides between two plans that both exist. Here only one of the two indexes has any plan at all for an order by on a distance operator.
  - text: GIN indexes cannot be used for an order by of any kind
    why: A GIN index can perfectly well feed rows into a sort, which is an order by above the scan. What it cannot do is produce the ordering from inside the index scan, which is what the nearest neighbour plan needs.
```
```quiz
id: tx-q5
question: Two spellings of a word similarity test on the same two strings give two hundred and one rows and nothing at all, and only one of them gets an index. What is the rule?
options:
  - text: The index answers the spelling whose left argument is the indexed column, and that spelling asks whether the query string appears inside the column
    correct: true
    explain: The operator and its commutator are two catalogue entries and only one of them is in the class, so only one of them can be an index condition. The one in the class takes the indexed column on the left, and its meaning is that some extent of the left operand matches the whole of the right. For a column of documents and a short query that is the question you wanted. For a column of short names matched against a long phrase it is the opposite question, and the index cannot help with that at all.
  - text: Both spellings mean the same thing and the planner failed to commute one of them
    why: The counts are two hundred and one and zero on the same pair of strings, so they cannot be the same question. The commutator of the one that finds two hundred and one also finds two hundred and one, and that is the pair that means the same thing.
  - text: The index answers whichever spelling is written with the operator that has no angle bracket
    why: The plain similarity operator has no angle brackets and is in both classes, but the two spellings in question are both word similarity operators and both have them. Which one the class carries is a fact to read out of the strategy listing, not something to guess from the name.
  - text: The spelling that found nothing was rejected because the threshold was too high
    why: Both spellings ran under the same threshold and the one with the column on the right returned two hundred and one rows. The zero is the honest answer to a different question, which is whether the whole phrase appears inside a short name.
```
```quiz
id: tx-q6
question: A GiST trigram index is built with a signature of eight bytes and then with two hundred and fifty six, and a similarity query returns the same three hundred and twenty rows both times. What does the parameter change?
options:
  - text: How many rows reach the recheck, and the size of the index, and never the answer
    correct: true
    explain: The signature is a fixed length bit map of the trigram set, so a short one makes different strings collide and the index returns more candidate rows than it should. Every one of those candidates is then compared properly against the heap row by the recheck, which is why the answer is identical. What you are choosing is index size against wasted heap visits, which is a performance decision with no correctness risk attached to it.
  - text: How precise the similarity score is
    why: The score is computed from the real strings during the recheck, not from the signature. Nothing about the number the similarity function returns depends on how the index stored the row.
  - text: Which operators the index can answer
    why: The strategies come from the operator class and the parameter does not change them. A signature of eight bytes answers the same eight search strategies and the same three ordering ones.
  - text: Whether the index needs a recheck at all
    why: A trigram index always needs a recheck, at any signature length, because trigram overlap is a necessary condition for a match and not a sufficient one.
```
```quiz
id: tx-q7
question: An index on the accent removing function is refused because the function is not immutable. What is the real risk the refusal is pointing at, and what does the wrapper that fixes it actually promise?
options:
  - text: The function reads a rules file that can be edited, so the wrapper promises that the file will not change under the built index, and keeping that promise is yours
    correct: true
    explain: The dictionary behind the function reads a file from the server's dictionary data directory, and a function whose answer depends on a file cannot be immutable, because an index built today would be queried tomorrow with different values and nothing would notice. The wrapper declares immutable over the same function, which makes the promise on your behalf. The way to keep it is to rebuild the index if the rules file ever changes.
  - text: The function is slow, and the wrapper lets the planner cache its result
    why: Speed has nothing to do with it. An immutable declaration is a statement about whether the same input always gives the same output, and the planner's caching follows from that rather than the other way round.
  - text: The function can fail on some inputs, and the wrapper makes it strict so nulls are handled
    why: The strict declaration on the wrapper only says what to do with a null argument. The refusal was specifically about volatility, and a strict stable function would have been refused in exactly the same way.
  - text: The two argument form is the immutable one, and the wrapper hides the one argument form
    why: The catalogue listing shows both forms marked stable. The wrapper names the dictionary explicitly so the result does not depend on the search path either, but that is a second problem, not the one the refusal was about.
```
```quiz
id: tx-q8
question: One dictionary returns null for a token and another returns an empty array. What happens to the token in each case?
options:
  - text: The null means the dictionary declined it and the next dictionary in the chain gets it, and the empty array means it is a stop word and nothing gets it
    correct: true
    explain: A configuration maps a token type to a chain of dictionaries, which is tried in order until one of them returns something other than null. Returning null is therefore how a dictionary says that this token is not its business. An empty array is a positive answer that the token is recognised and should produce no lexeme at all, which ends the chain and leaves the token out of the vector. The integer module's reject option exists to choose between those two outcomes for a long number.
  - text: Both end the chain, and the difference is only in what the debug function prints
    why: A null does not end the chain, which is the whole reason the simple dictionary can sit at the end of a word chain and catch everything the synonym dictionary declined.
  - text: The null is an error that aborts the statement and the empty array is the normal case
    why: A null from a dictionary is ordinary and expected. The accent removing dictionary returns null for every word with no accent in it, which is most of them.
  - text: The null means the token is a stop word and the empty array means the dictionary had no rules file
    why: It is the other way round for the stop word, and a dictionary with no rules file simply recognises nothing, which it signals by returning null for every token.
```
```quiz
id: tx-q9
question: The eight rows in the template catalogue cannot be used in a text search configuration. What has to happen first, and what is the thing that gets created?
options:
  - text: A dictionary has to be created from the template, which is one catalogue row holding the template plus a string of options
    correct: true
    explain: A template is a pair of C functions, one that parses options and one that answers for a token, and it has no settings of its own. A dictionary is a row in the dictionary catalogue that names a template and carries an option string, and that string is the whole of its configuration. Altering a dictionary rewrites the string, which is why three alter statements leave one row with three options in it, and a configuration maps token types to chains of those rows.
  - text: The template has to be loaded with a load statement, after which it can be named in a configuration
    why: Nothing needs loading. The template's functions are in the catalogue already and the library behind them is mapped when they are first called.
  - text: The template has to be copied, in the way a configuration is copied from another configuration
    why: There is no copy syntax for a template. The create dictionary statement names a template rather than copying it, and several dictionaries can name the same one.
  - text: A dictionary of the same name has to exist in the search path, which the module's install statement creates
    why: Both modules did create a sample dictionary, which is why there was something to alter in this lesson, but a module is not obliged to and the create statement works with no sample present.
```

```task
id: p-tx-trigram
title: "Six modules and the spelling an index can answer"
folder: /home/learner/lab/text-1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/text-1
  cd /home/learner/lab/text-1
  rm -f modules.txt settings.txt classes.txt plans.txt
  psql -w -X -q -d learner -c "drop table if exists tx1_name" -c "drop extension if exists dict_xsyn" -c "drop extension if exists dict_int" -c "drop extension if exists unaccent" -c "drop extension if exists fuzzystrmatch" -c "drop extension if exists pg_trgm" > /dev/null 2>&1
  psql -w -X -q -d learner -c "create table tx1_name (id int primary key, name text not null)" -c "insert into tx1_name select i, (array['Smith','Smyth','Schmidt','Smithson','Ekstrom','Thompson','Tomson','Thomsen','Anderson','Andersen'])[1 + (i % 10)] || ' ' || i from generate_series(1, 2000) i" -c "analyze tx1_name" > /dev/null 2>&1
goal: |
  Read the six text modules off the shelf, install five of them, and find out which spelling of a similarity test an index will answer, writing four files in /home/learner/lab/text-1. The table tx1_name of two thousand names is already there and nothing is installed. Clear out anything left from an earlier run first, and leave nothing behind at the end.

  1. `modules.txt` -- the six modules with their default version and comment, then each one with its trusted and superuser flags, then the comment and trusted lines of the two template modules read straight off their control files, then the catalogue bill of the five you installed per catalogue, then the two types the trigram module brings with their length and category.
  2. `settings.txt` -- how many of the module settings a session that has called nothing can see, then a trivial call and the three settings with their value and context in the session that made it, then the old reading and setting functions beside the setting itself, then the ten operators with the type each returns, then the trigrams of a string with punctuation in it and the number of trigrams in a three letter word, then the three similarity functions on one pair of strings rounded to six places.
  3. `classes.txt` -- the error and hint a GIN index with no operator class named gives, then the two classes with their access method and default flag and key type, then every strategy the GIN class carries, then every strategy the GiST class carries with its purpose.
  4. `plans.txt` -- the rows two patterns match, then the plan the planner chooses for the selective one and the plan it gives when sequential scans are switched off, then the rows the similarity operator matches and its plan, then four spellings of one word similarity comparison with the rows each finds, then the plan for the spelling the index cannot answer and the plan for the one it can, then the three counts that prove nothing is left.
hints:
  - 'The trusted flag is on the version listing rather than the extension listing, so join the two and keep only the default version'
  - 'The bill is one row per extension per catalogue: join pg_depend to pg_extension on the referenced object and group by the class identifier cast to its name'
  - 'The settings do not exist until the library is loaded, so the call and the reading have to be in one psql invocation'
  - 'A strategy listing comes from pg_amop for the family behind a named operator class, and the purpose column is what separates search from ordering'
solution: |
  cd /home/learner/lab/text-1
  rm -f modules.txt settings.txt classes.txt plans.txt
  echo "on the shelf:" > modules.txt
  psql -w -X -d learner -tA -F '|' -c "select name, default_version, comment from pg_available_extensions where name in ('pg_trgm','fuzzystrmatch','unaccent','citext','dict_int','dict_xsyn') order by 1" >> modules.txt
  echo "trusted and superuser:" >> modules.txt
  psql -w -X -d learner -tA -F '|' -c "select v.name, v.trusted, v.superuser from pg_available_extension_versions v join pg_available_extensions a using (name) where v.name in ('pg_trgm','fuzzystrmatch','unaccent','citext','dict_int','dict_xsyn') and v.version = a.default_version order by 1" >> modules.txt
  echo "the two control files:" >> modules.txt
  grep -h -E "^(comment|trusted)" /usr/share/postgresql/18/extension/dict_int.control /usr/share/postgresql/18/extension/dict_xsyn.control >> modules.txt
  psql -w -X -q -d learner -c "create extension pg_trgm" -c "create extension fuzzystrmatch" -c "create extension unaccent" -c "create extension dict_int" -c "create extension dict_xsyn"
  echo "the bill:" >> modules.txt
  psql -w -X -d learner -tA -F '|' -c "select e.extname, d.classid::regclass::text as catalogue, count(*) from pg_depend d join pg_extension e on e.oid = d.refobjid where d.refclassid = 'pg_extension'::regclass and d.deptype = 'e' and e.extname in ('pg_trgm','fuzzystrmatch','unaccent','dict_int','dict_xsyn') group by 1,2 order by 1,2" >> modules.txt
  echo "the two types:" >> modules.txt
  psql -w -X -d learner -tA -F '|' -c "select t.typname, t.typlen, t.typcategory from pg_type t join pg_depend d on d.objid = t.oid join pg_extension e on e.oid = d.refobjid where d.refclassid = 'pg_extension'::regclass and e.extname = 'pg_trgm' order by 1" >> modules.txt
  echo "settings in a session that has used nothing:" > settings.txt
  psql -w -X -d learner -tAc "select count(*) from pg_settings where name like 'pg_trgm%'" >> settings.txt
  echo "a trivial call and the settings it brought:" >> settings.txt
  psql -w -X -d learner -tA -F '|' -c "select similarity('a', 'a')" -c "select name, setting, context from pg_settings where name like 'pg_trgm%' order by 1" >> settings.txt
  echo "the function and the setting:" >> settings.txt
  psql -w -X -d learner -tA -F '|' -c "select show_limit() as before, set_limit(0.5) as set_to, show_limit() as after, current_setting('pg_trgm.similarity_threshold') as the_setting" >> settings.txt
  echo "the ten operators:" >> settings.txt
  psql -w -X -d learner -tA -F '|' -c "select oprname, oprresult::regtype::text as result from pg_operator o join pg_depend d on d.objid = o.oid join pg_extension e on e.oid = d.refobjid where d.refclassid = 'pg_extension'::regclass and e.extname = 'pg_trgm' order by 2, 1" >> settings.txt
  echo "the trigrams of two strings:" >> settings.txt
  psql -w -X -d learner -tAc "select show_trgm('Hello, world!')" >> settings.txt
  psql -w -X -d learner -tA -F '|' -c "select array_length(show_trgm('abc'), 1) as trigrams_in_abc, show_trgm('abc')::text" >> settings.txt
  echo "the three similarities:" >> settings.txt
  psql -w -X -d learner -tA -F '|' -c "select round(similarity('word', 'two words')::numeric, 6) as plain, round(word_similarity('word', 'two words')::numeric, 6) as word, round(strict_word_similarity('word', 'two words')::numeric, 6) as strict" >> settings.txt
  echo "a gin index with no class named:" > classes.txt
  psql -w -X -d learner -c "create index tx1_name_gin on tx1_name using gin (name)" 2>&1 | head -2 >> classes.txt
  psql -w -X -q -d learner -c "create index tx1_name_gin on tx1_name using gin (name gin_trgm_ops)"
  echo "the two classes:" >> classes.txt
  psql -w -X -d learner -tA -F '|' -c "select o.opcname, a.amname, o.opcdefault, o.opckeytype::regtype::text as key_type from pg_opclass o join pg_am a on a.oid = o.opcmethod join pg_depend d on d.objid = o.oid join pg_extension e on e.oid = d.refobjid where d.refclassid = 'pg_extension'::regclass and e.extname = 'pg_trgm' order by 1" >> classes.txt
  echo "what the gin class carries:" >> classes.txt
  psql -w -X -d learner -tA -F '|' -c "select amopopr::regoperator::text as operator, amopstrategy from pg_amop where amopfamily = (select opcfamily from pg_opclass o join pg_am m on m.oid = o.opcmethod where o.opcname = 'gin_trgm_ops' and m.amname = 'gin') order by amopstrategy" >> classes.txt
  echo "what the gist class carries:" >> classes.txt
  psql -w -X -d learner -tA -F '|' -c "select amopopr::regoperator::text as operator, amopstrategy, amoppurpose from pg_amop where amopfamily = (select opcfamily from pg_opclass o join pg_am m on m.oid = o.opcmethod where o.opcname = 'gist_trgm_ops' and m.amname = 'gist') order by amoppurpose, amopstrategy" >> classes.txt
  echo "two patterns:" > plans.txt
  psql -w -X -d learner -tA -F '|' -c "select count(*) as mith from tx1_name where name like '%mith%'" -c "select count(*) as hmidt_19 from tx1_name where name like '%hmidt 19%'" >> plans.txt
  echo "the plan the planner chose:" >> plans.txt
  psql -w -X -d learner -c "explain (costs off) select id from tx1_name where name like '%hmidt 19%'" | head -4 >> plans.txt
  echo "the plan with no sequential scan allowed:" >> plans.txt
  psql -w -X -d learner -c "set enable_seqscan = off" -c "explain (costs off) select id from tx1_name where name like '%hmidt 19%'" | head -7 >> plans.txt
  echo "the similarity operator:" >> plans.txt
  psql -w -X -d learner -tAc "select count(*) from tx1_name where name % 'Smithson 1500'" >> plans.txt
  psql -w -X -d learner -c "set enable_seqscan = off" -c "explain (costs off) select id from tx1_name where name % 'Smithson 1500'" | head -7 >> plans.txt
  echo "four spellings of one comparison:" >> plans.txt
  psql -w -X -d learner -tA -F '|' -c "select count(*) as column_in_the_phrase from tx1_name where name <% 'Smithson 1500 and Sons'" -c "select count(*) as the_same_swapped from tx1_name where 'Smithson 1500 and Sons' %> name" -c "select count(*) as phrase_in_the_column from tx1_name where name %> 'Smithson 1500 and Sons'" -c "select count(*) as strictly from tx1_name where name %>> 'Smithson 1500 and Sons'" >> plans.txt
  echo "the spelling the index cannot answer:" >> plans.txt
  psql -w -X -d learner -c "set enable_seqscan = off" -c "explain (costs off) select id from tx1_name where name <% 'Smithson 1500 and Sons'" | head -6 >> plans.txt
  echo "the spelling it can:" >> plans.txt
  psql -w -X -d learner -c "set enable_seqscan = off" -c "explain (costs off) select id from tx1_name where name %> 'Smithson 1500 and Sons'" | head -7 >> plans.txt
  psql -w -X -q -d learner -c "drop table tx1_name" -c "drop extension dict_xsyn" -c "drop extension dict_int" -c "drop extension unaccent" -c "drop extension fuzzystrmatch" -c "drop extension pg_trgm"
  echo "left behind:" >> plans.txt
  psql -w -X -d learner -tA -F '|' -c "select (select count(*) from pg_extension) as extensions, (select count(*) from pg_class where relnamespace = 'public'::regnamespace and relname like 'tx1%') as relations, (select count(*) from pg_ts_dict where dictnamespace = 'public'::regnamespace) as dictionaries" >> plans.txt
checks:
  - name: "the six modules and what five of them installed"
    run: cd /home/learner/lab/text-1 && test -s modules.txt && cat modules.txt
    expect: |
      on the shelf:
      citext|1.8|data type for case-insensitive character strings
      dict_int|1.0|text search dictionary template for integers
      dict_xsyn|1.0|text search dictionary template for extended synonym processing
      fuzzystrmatch|1.2|determine similarities and distance between strings
      pg_trgm|1.6|text similarity measurement and index searching based on trigrams
      unaccent|1.1|text search dictionary that removes accents
      trusted and superuser:
      citext|t|t
      dict_int|t|t
      dict_xsyn|f|t
      fuzzystrmatch|t|t
      pg_trgm|t|t
      unaccent|t|t
      the two control files:
      comment = 'text search dictionary template for integers'
      trusted = true
      comment = 'text search dictionary template for extended synonym processing'
      the bill:
      dict_int|pg_proc|2
      dict_int|pg_ts_dict|1
      dict_int|pg_ts_template|1
      dict_xsyn|pg_proc|2
      dict_xsyn|pg_ts_dict|1
      dict_xsyn|pg_ts_template|1
      fuzzystrmatch|pg_proc|11
      pg_trgm|pg_opclass|2
      pg_trgm|pg_operator|10
      pg_trgm|pg_opfamily|2
      pg_trgm|pg_proc|31
      pg_trgm|pg_type|2
      unaccent|pg_proc|4
      unaccent|pg_ts_dict|1
      unaccent|pg_ts_template|1
      the two types:
      _gtrgm|-1|A
      gtrgm|-1|U
  - name: "the settings and the operators"
    run: cd /home/learner/lab/text-1 && test -s settings.txt && cat settings.txt
    expect: |
      settings in a session that has used nothing:
      0
      a trivial call and the settings it brought:
      1
      pg_trgm.similarity_threshold|0.3|user
      pg_trgm.strict_word_similarity_threshold|0.5|user
      pg_trgm.word_similarity_threshold|0.6|user
      the function and the setting:
      0.3|0.5|0.5|0.5
      the ten operators:
      %|boolean
      %>|boolean
      %>>|boolean
      <%|boolean
      <<%|boolean
      <->|real
      <->>|real
      <->>>|real
      <<->|real
      <<<->|real
      the trigrams of two strings:
      {"  h","  w"," he"," wo",ell,hel,"ld ",llo,"lo ",orl,rld,wor}
      4|{"  a"," ab",abc,"bc "}
      the three similarities:
      0.363636|0.800000|0.571429
  - name: "the two operator classes"
    run: cd /home/learner/lab/text-1 && test -s classes.txt && cat classes.txt
    expect: |
      a gin index with no class named:
      ERROR:  data type text has no default operator class for access method "gin"
      HINT:  You must specify an operator class for the index or define a default operator class for the data type.
      the two classes:
      gin_trgm_ops|gin|f|integer
      gist_trgm_ops|gist|f|gtrgm
      what the gin class carries:
      %(text,text)|1
      ~~(text,text)|3
      ~~*(text,text)|4
      ~(text,text)|5
      ~*(text,text)|6
      %>(text,text)|7
      %>>(text,text)|9
      =(text,text)|11
      what the gist class carries:
      <->(text,text)|2|o
      <->>(text,text)|8|o
      <->>>(text,text)|10|o
      %(text,text)|1|s
      ~~(text,text)|3|s
      ~~*(text,text)|4|s
      ~(text,text)|5|s
      ~*(text,text)|6|s
      %>(text,text)|7|s
      %>>(text,text)|9|s
      =(text,text)|11|s
  - name: "which spelling the index answers"
    run: cd /home/learner/lab/text-1 && test -s plans.txt && cat plans.txt
    expect: |
      two patterns:
      400
      11
      the plan the planner chose:
                     QUERY PLAN               
      ----------------------------------------
       Seq Scan on tx1_name
         Filter: (name ~~ '%hmidt 19%'::text)
      the plan with no sequential scan allowed:
      SET
                          QUERY PLAN                    
      --------------------------------------------------
       Bitmap Heap Scan on tx1_name
         Recheck Cond: (name ~~ '%hmidt 19%'::text)
         ->  Bitmap Index Scan on tx1_name_gin
               Index Cond: (name ~~ '%hmidt 19%'::text)
      the similarity operator:
      320
      SET
                           QUERY PLAN                     
      ----------------------------------------------------
       Bitmap Heap Scan on tx1_name
         Recheck Cond: (name % 'Smithson 1500'::text)
         ->  Bitmap Index Scan on tx1_name_gin
               Index Cond: (name % 'Smithson 1500'::text)
      four spellings of one comparison:
      201
      201
      0
      1
      the spelling the index cannot answer:
      SET
                           QUERY PLAN                     
      ----------------------------------------------------
       Seq Scan on tx1_name
         Disabled: true
         Filter: (name <% 'Smithson 1500 and Sons'::text)
      the spelling it can:
      SET
                                QUERY PLAN                          
      --------------------------------------------------------------
       Bitmap Heap Scan on tx1_name
         Recheck Cond: (name %> 'Smithson 1500 and Sons'::text)
         ->  Bitmap Index Scan on tx1_name_gin
               Index Cond: (name %> 'Smithson 1500 and Sons'::text)
      left behind:
      1|0|0
```

```task
id: p-tx-gist
title: "The signature, the distance and a phonetic index"
folder: /home/learner/lab/text-2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/text-2
  cd /home/learner/lab/text-2
  rm -f gist.txt signature.txt phonetic.txt indexed.txt
  psql -w -X -q -d learner -c "drop table if exists tx2_name" -c "drop extension if exists fuzzystrmatch" -c "drop extension if exists pg_trgm" > /dev/null 2>&1
  psql -w -X -q -d learner -c "create table tx2_name (id int primary key, name text not null)" -c "insert into tx2_name select i, (array['Smith','Smyth','Schmidt','Smithson','Ekstrom','Thompson','Tomson','Thomsen','Anderson','Andersen'])[1 + (i % 10)] || ' ' || i from generate_series(1, 2000) i" -c "analyze tx2_name" > /dev/null 2>&1
goal: |
  Build the other trigram operator class, change its signature length, then index a function from a module that ships no operator class at all, writing four files in /home/learner/lab/text-2. The table tx2_name of two thousand names is already there and nothing is installed. Clear out anything left from an earlier run first, and leave nothing behind at the end.

  1. `gist.txt` -- the using clause of the GiST index read back out of the catalogue, then the plan for the three nearest names to a string that is not in the table, then those three names with their distance rounded to three places, then the rows the similarity operator matches under the shipped signature.
  2. `signature.txt` -- the operator class and its parameter read back for an index built with eight bytes of signature, then the rows the same query matches, then its plan with sequential scans switched off, then the same class and parameter for an index built with two hundred and fifty six bytes and the rows that one matches.
  3. `phonetic.txt` -- the eleven functions of the phonetic module with their argument count and result type and volatility and parallel safety, then the edit distance between two words four ways, then six codes for one name, then the newest function on two spellings of a surname with the overlap test between them, then the codes for a name whose pronunciation branches.
  4. `indexed.txt` -- the four strategies of the built in array class that make an expression index on that function work, then the plan for the overlap test against it, then the rows it finds, then how many indexes the table has, then the two counts that prove nothing is left.
hints:
  - 'A signature length is an operator class parameter, written in brackets after the class name in the index definition'
  - 'The index definition is in pg_indexes, and a substring of it is enough to show the class and its parameter'
  - 'The phonetic module is found through pg_depend rather than by name, since several of its functions have names that could belong to anything'
  - 'The operator class that makes the expression index work belongs to no extension at all, so look for it by name under the GIN access method'
solution: |
  cd /home/learner/lab/text-2
  rm -f gist.txt signature.txt phonetic.txt indexed.txt
  psql -w -X -q -d learner -c "create extension pg_trgm" -c "create extension fuzzystrmatch"
  psql -w -X -q -d learner -c "create index tx2_name_gist on tx2_name using gist (name gist_trgm_ops)"
  echo "the index definition:" > gist.txt
  psql -w -X -d learner -tAc "select substring(indexdef from 'USING .*') from pg_indexes where indexname = 'tx2_name_gist'" >> gist.txt
  echo "the nearest neighbour plan:" >> gist.txt
  psql -w -X -d learner -c "explain (costs off) select name from tx2_name order by name <-> 'Smyth 7' limit 3" >> gist.txt
  echo "the three nearest:" >> gist.txt
  psql -w -X -d learner -tA -F '|' -c "select name, round((name <-> 'Smyth 7')::numeric, 3) as distance from tx2_name order by name <-> 'Smyth 7', name limit 3" >> gist.txt
  echo "the similarity count under the shipped signature:" >> gist.txt
  psql -w -X -d learner -tAc "select count(*) from tx2_name where name % 'Smithson 1500'" >> gist.txt
  psql -w -X -q -d learner -c "drop index tx2_name_gist" -c "create index tx2_name_g8 on tx2_name using gist (name gist_trgm_ops(siglen = 8))"
  echo "eight bytes of signature:" > signature.txt
  psql -w -X -d learner -tAc "select substring(indexdef from 'gist_trgm_ops.*') from pg_indexes where indexname = 'tx2_name_g8'" >> signature.txt
  echo "the same count:" >> signature.txt
  psql -w -X -d learner -tAc "select count(*) from tx2_name where name % 'Smithson 1500'" >> signature.txt
  echo "and the same plan:" >> signature.txt
  psql -w -X -d learner -c "set enable_seqscan = off" -c "explain (costs off) select id from tx2_name where name % 'Smithson 1500'" | head -7 >> signature.txt
  psql -w -X -q -d learner -c "drop index tx2_name_g8" -c "create index tx2_name_g256 on tx2_name using gist (name gist_trgm_ops(siglen = 256))"
  echo "two hundred and fifty six bytes:" >> signature.txt
  psql -w -X -d learner -tAc "select substring(indexdef from 'gist_trgm_ops.*') from pg_indexes where indexname = 'tx2_name_g256'" >> signature.txt
  echo "the same count again:" >> signature.txt
  psql -w -X -d learner -tAc "select count(*) from tx2_name where name % 'Smithson 1500'" >> signature.txt
  echo "the eleven functions:" > phonetic.txt
  psql -w -X -d learner -tA -F '|' -c "select proname, pronargs, pg_get_function_result(oid) as result, provolatile, proparallel from pg_proc d where pronamespace = 'public'::regnamespace and exists (select 1 from pg_depend dd join pg_extension e on e.oid = dd.refobjid where dd.objid = d.oid and dd.refclassid = 'pg_extension'::regclass and e.extname = 'fuzzystrmatch') order by 1, 2" >> phonetic.txt
  echo "the edit distance four ways:" >> phonetic.txt
  psql -w -X -d learner -tA -F '|' -c "select levenshtein('kitten', 'sitting') as plain, levenshtein('kitten', 'sitting', 10, 1, 10) as deletion_costs_ten, levenshtein_less_equal('kitten', 'sitting', 2) as capped_at_two, levenshtein_less_equal('kitten', 'sitting', 5) as capped_at_five" >> phonetic.txt
  echo "the codes for one name:" >> phonetic.txt
  psql -w -X -d learner -tA -F '|' -c "select metaphone('Thompson', 4) as four, metaphone('Thompson', 10) as ten, dmetaphone('Thompson') as double, dmetaphone_alt('Thompson') as alternate, soundex('Thompson') as soundex, difference('Thompson', 'Tomson') as difference" >> phonetic.txt
  echo "the newest one returns an array:" >> phonetic.txt
  psql -w -X -d learner -tA -F '|' -c "select daitch_mokotoff('Smith') as smith, daitch_mokotoff('Schmidt') as schmidt, daitch_mokotoff('Smith') && daitch_mokotoff('Schmidt') as they_overlap" >> phonetic.txt
  echo "a name whose pronunciation branches:" >> phonetic.txt
  psql -w -X -d learner -tAc "select daitch_mokotoff('Peters')" >> phonetic.txt
  psql -w -X -q -d learner -c "create index tx2_name_dm on tx2_name using gin (daitch_mokotoff(name))"
  echo "the class that makes it work:" > indexed.txt
  psql -w -X -d learner -tA -F '|' -c "select amopopr::regoperator::text as operator, amopstrategy from pg_amop where amopfamily = (select opcfamily from pg_opclass o join pg_am a on a.oid = o.opcmethod where o.opcname = 'array_ops' and a.amname = 'gin') order by amopstrategy" >> indexed.txt
  echo "the plan:" >> indexed.txt
  psql -w -X -d learner -c "set enable_seqscan = off" -c "explain (costs off) select id from tx2_name where daitch_mokotoff(name) && daitch_mokotoff('Schmit 7')" | head -7 >> indexed.txt
  echo "the rows it finds:" >> indexed.txt
  psql -w -X -d learner -tAc "select count(*) from tx2_name where daitch_mokotoff(name) && daitch_mokotoff('Schmit 7')" >> indexed.txt
  echo "the indexes on the table:" >> indexed.txt
  psql -w -X -d learner -tAc "select count(*) from pg_indexes where tablename = 'tx2_name'" >> indexed.txt
  psql -w -X -q -d learner -c "drop table tx2_name" -c "drop extension fuzzystrmatch" -c "drop extension pg_trgm"
  echo "left behind:" >> indexed.txt
  psql -w -X -d learner -tA -F '|' -c "select (select count(*) from pg_extension) as extensions, (select count(*) from pg_class where relnamespace = 'public'::regnamespace and relname like 'tx2%') as relations" >> indexed.txt
checks:
  - name: "the GiST class and the nearest rows"
    run: cd /home/learner/lab/text-2 && test -s gist.txt && cat gist.txt
    expect: |
      the index definition:
      USING gist (name gist_trgm_ops)
      the nearest neighbour plan:
                          QUERY PLAN                    
      --------------------------------------------------
       Limit
         ->  Index Scan using tx2_name_gist on tx2_name
               Order By: (name <-> 'Smyth 7'::text)
      (3 rows)

      the three nearest:
      Smyth 71|0.300
      Smyth 701|0.364
      Smyth 711|0.364
      the similarity count under the shipped signature:
      320
  - name: "what the signature length changes"
    run: cd /home/learner/lab/text-2 && test -s signature.txt && cat signature.txt
    expect: |
      eight bytes of signature:
      gist_trgm_ops (siglen='8'))
      the same count:
      320
      and the same plan:
      SET
                           QUERY PLAN                     
      ----------------------------------------------------
       Bitmap Heap Scan on tx2_name
         Recheck Cond: (name % 'Smithson 1500'::text)
         ->  Bitmap Index Scan on tx2_name_g8
               Index Cond: (name % 'Smithson 1500'::text)
      two hundred and fifty six bytes:
      gist_trgm_ops (siglen='256'))
      the same count again:
      320
  - name: "eleven functions and no operators"
    run: cd /home/learner/lab/text-2 && test -s phonetic.txt && cat phonetic.txt
    expect: |
      the eleven functions:
      daitch_mokotoff|1|text[]|i|s
      difference|2|integer|i|s
      dmetaphone|1|text|i|s
      dmetaphone_alt|1|text|i|s
      levenshtein|2|integer|i|s
      levenshtein|5|integer|i|s
      levenshtein_less_equal|3|integer|i|s
      levenshtein_less_equal|6|integer|i|s
      metaphone|2|text|i|s
      soundex|1|text|i|s
      text_soundex|1|text|i|s
      the edit distance four ways:
      3|30|3|3
      the codes for one name:
      0MPS|0MPSN|TMPS|TMPS|T512|2
      the newest one returns an array:
      {463000}|{463000}|t
      a name whose pronunciation branches:
      {739400,734000}
  - name: "indexing a module with no classes"
    run: cd /home/learner/lab/text-2 && test -s indexed.txt && cat indexed.txt
    expect: |
      the class that makes it work:
      &&(anyarray,anyarray)|1
      @>(anyarray,anyarray)|2
      <@(anyarray,anyarray)|3
      =(anyarray,anyarray)|4
      the plan:
      SET
                                  QUERY PLAN                             
      -------------------------------------------------------------------
       Bitmap Heap Scan on tx2_name
         Recheck Cond: (daitch_mokotoff(name) && '{463000}'::text[])
         ->  Bitmap Index Scan on tx2_name_dm
               Index Cond: (daitch_mokotoff(name) && '{463000}'::text[])
      the rows it finds:
      600
      the indexes on the table:
      3
      left behind:
      1|0
```

```task
id: p-tx-dict
title: "Two templates, a configuration and the other engines"
folder: /home/learner/lab/text-3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/text-3
  cd /home/learner/lab/text-3
  rm -f unaccent.txt intdict.txt xsyn.txt others.txt tx3.db tx3.db-wal tx3.db-shm
  psql -w -X -q -d learner -c "drop text search configuration if exists tx3_cfg" -c "drop table if exists tx3_name" -c "drop function if exists tx3_unaccent(text)" -c "drop extension if exists dict_xsyn" -c "drop extension if exists dict_int" -c "drop extension if exists unaccent" > /dev/null 2>&1
  psql -w -X -q -d learner -c "create table tx3_name (id int primary key, name text not null)" -c "insert into tx3_name values (1, 'Ekstr' || U&'\00F6' || 'm'), (2, 'Ekstrom'), (3, 'H' || U&'\00F4' || 'tel'), (4, 'Hotel'), (5, 'Caf' || U&'\00E9'), (6, 'Cafe')" -c "analyze tx3_name" > /dev/null 2>&1
  mysql learner -e "drop table if exists tx3_m_name" > /dev/null 2>&1
  mysql learner -e "create table tx3_m_name (id int primary key, name varchar(50) not null, fulltext ngram_idx (name) with parser ngram) engine=innodb; insert into tx3_m_name values (1,'Smith'),(2,'Smyth'),(3,'Schmidt'),(4,'Smithson'),(5,'Thompson')" > /dev/null 2>&1
goal: |
  Make dictionaries out of the two templates, put them in a configuration of your own, and ask the same questions of the other two engines, writing four files in /home/learner/lab/text-3. The table tx3_name of six names with accents in some of them and the MySQL table tx3_m_name are already there. Use a SQLite file named tx3.db in the same folder. Clear out anything left from an earlier run first, and leave nothing in any of the three engines at the end.

  1. `unaccent.txt` -- the length and first four lines of the rules file with its tabs made visible and its mode and owner, then the three dictionaries the three modules created with their template and options, then what the dictionary answers for an accented word and a plain one, then the two forms of the function with their volatility and both giving the same answer, then the error an index on it gives, then the volatility and parallel safety and security of a wrapper that fixes it, then the indexes on the table and the rows the folded expression matches, then the refusal to drop the wrapper with its detail and hint lines.
  2. `intdict.txt` -- the eight dictionary templates with their two functions, then what the integer dictionary answers for a long number and a short one and a word, then the same long number with a shorter maximum beside the option string, then the same number rejected instead of truncated with the test that it is an empty array, then a negative number with the whole option string.
  3. `xsyn.txt` -- what the synonym dictionary answers before it has any rules and the options it has, then the sample rules file, then the word and one of its synonyms with the shipped options, then the word with the original dropped, then both with the synonyms matched, then both with the original no longer matched.
  4. `others.txt` -- the token types your configuration maps to something other than the simple dictionary, then one sentence through the configuration you copied and through yours, then which dictionary answered each token of two words, then the MySQL phonetic code and the operator for it and the function it does not have and the parser plugin and the two token size variables and the refusal to change one and three counts for a substring search and the rows a quoted phrase and a pattern find, then the SQLite phonetic code and the function it does not have and four modules and a trigram tokenizer answering a pattern with its plan and the module syntax and its table count, then the counts and the missing file that prove nothing is left in any of the three engines.
hints:
  - 'Making the tabs visible needs a flag on cat, and the first column of that file is not ASCII so nothing else will show it honestly'
  - 'The wrapper has to promise immutability over a function that only promises stability, and it should name the dictionary rather than trust the search path'
  - 'A dictionary option string is rewritten by every alter statement, so read it back out of the dictionary catalogue each time'
  - 'The MySQL phrase search needs its quotes inside the boolean mode string, which means escaping them for the shell'
solution: |
  cd /home/learner/lab/text-3
  rm -f unaccent.txt intdict.txt xsyn.txt others.txt
  psql -w -X -q -d learner -c "create extension unaccent" -c "create extension dict_int" -c "create extension dict_xsyn"
  echo "the rules file:" > unaccent.txt
  wc -l /usr/share/postgresql/18/tsearch_data/unaccent.rules >> unaccent.txt
  head -4 /usr/share/postgresql/18/tsearch_data/unaccent.rules | cat -A >> unaccent.txt
  stat -c '%a %U:%G %n' /usr/share/postgresql/18/tsearch_data/unaccent.rules >> unaccent.txt
  echo "the three dictionaries:" >> unaccent.txt
  psql -w -X -d learner -tA -F '|' -c "select d.dictname, t.tmplname, coalesce(d.dictinitoption, '') as options from pg_ts_dict d join pg_ts_template t on t.oid = d.dicttemplate where d.dictnamespace = 'public'::regnamespace order by 1" >> unaccent.txt
  echo "what the dictionary answers:" >> unaccent.txt
  psql -w -X -d learner -tA -F '|' -c "select ts_lexize('unaccent', 'Ekstr' || U&'\00F6' || 'm') as accented, ts_lexize('unaccent', 'Ekstrom') as plain, ts_lexize('unaccent', 'Ekstrom') is null as declined" >> unaccent.txt
  echo "the two function forms:" >> unaccent.txt
  psql -w -X -d learner -tA -F '|' -c "select proname, pronargs, pg_get_function_arguments(oid) as args, provolatile from pg_proc where proname = 'unaccent' order by pronargs" >> unaccent.txt
  psql -w -X -d learner -tA -F '|' -c "select unaccent('H' || U&'\00F4' || 'tel') as one_argument, unaccent('unaccent', 'H' || U&'\00F4' || 'tel') as two_arguments" >> unaccent.txt
  echo "an index on the function:" >> unaccent.txt
  psql -w -X -d learner -d learner -c "create index tx3_name_u on tx3_name (unaccent(name))" 2>&1 | head -2 >> unaccent.txt
  psql -w -X -q -d learner -c 'create function tx3_unaccent(text) returns text language sql immutable parallel safe strict as $f$ select public.unaccent($d$public.unaccent$d$, $1) $f$'
  echo "the wrapper:" >> unaccent.txt
  psql -w -X -d learner -tA -F '|' -c "select provolatile, proparallel, prosecdef from pg_proc where proname = 'tx3_unaccent'" >> unaccent.txt
  psql -w -X -q -d learner -c "create index tx3_name_u on tx3_name (tx3_unaccent(name))"
  echo "the indexes and the rows it covers:" >> unaccent.txt
  psql -w -X -d learner -tA -F '|' -c "select (select count(*) from pg_indexes where tablename = 'tx3_name') as indexes, (select count(*) from tx3_name where tx3_unaccent(name) = 'Ekstrom') as folded_matches" >> unaccent.txt
  echo "the dependency:" >> unaccent.txt
  psql -w -X -d learner -c "drop function tx3_unaccent(text)" 2>&1 | head -3 >> unaccent.txt
  echo "the eight templates:" > intdict.txt
  psql -w -X -d learner -tA -F '|' -c "select tmplname, tmplinit::regproc::text as init, tmpllexize::regproc::text as lexize from pg_ts_template order by 1" >> intdict.txt
  echo "the integer dictionary as it ships:" >> intdict.txt
  psql -w -X -d learner -tA -F '|' -c "select ts_lexize('intdict', '123456789') as long_number, ts_lexize('intdict', '42') as short_number, ts_lexize('intdict', 'word') as not_a_number" >> intdict.txt
  psql -w -X -q -d learner -c "alter text search dictionary intdict (maxlen = 4)"
  echo "with a shorter maximum:" >> intdict.txt
  psql -w -X -d learner -tA -F '|' -c "select ts_lexize('intdict', '123456789') as maxlen_four, (select dictinitoption from pg_ts_dict where dictname = 'intdict') as the_option" >> intdict.txt
  psql -w -X -q -d learner -c "alter text search dictionary intdict (rejectlong = true)"
  echo "rejecting instead of truncating:" >> intdict.txt
  psql -w -X -d learner -tA -F '|' -c "select ts_lexize('intdict', '123456789') as too_long, ts_lexize('intdict', '1234') as short_enough, ts_lexize('intdict', '123456789') = '{}' as an_empty_array" >> intdict.txt
  psql -w -X -q -d learner -c "alter text search dictionary intdict (rejectlong = false, absval = true)"
  echo "and the sign:" >> intdict.txt
  psql -w -X -d learner -tA -F '|' -c "select ts_lexize('intdict', '-42') as absolute_value, (select dictinitoption from pg_ts_dict where dictname = 'intdict') as the_options" >> intdict.txt
  echo "the synonym dictionary with no rules:" > xsyn.txt
  psql -w -X -d learner -tA -F '|' -c "select coalesce(ts_lexize('xsyn', 'supernova')::text, 'null') as with_no_rules, coalesce((select dictinitoption from pg_ts_dict where dictname = 'xsyn'), 'none') as the_options" >> xsyn.txt
  echo "the sample rules:" >> xsyn.txt
  cat /usr/share/postgresql/18/tsearch_data/xsyn_sample.rules >> xsyn.txt
  psql -w -X -q -d learner -c "alter text search dictionary xsyn (rules = 'xsyn_sample')"
  echo "the defaults:" >> xsyn.txt
  psql -w -X -d learner -tA -F '|' -c "select ts_lexize('xsyn', 'supernova') as the_defaults, coalesce(ts_lexize('xsyn', 'sn')::text, 'null') as a_synonym" >> xsyn.txt
  psql -w -X -q -d learner -c "alter text search dictionary xsyn (keeporig = false)"
  echo "without the original:" >> xsyn.txt
  psql -w -X -d learner -tAc "select ts_lexize('xsyn', 'supernova')" >> xsyn.txt
  psql -w -X -q -d learner -c "alter text search dictionary xsyn (keeporig = true, matchsynonyms = true)"
  echo "matching the synonyms too:" >> xsyn.txt
  psql -w -X -d learner -tA -F '|' -c "select ts_lexize('xsyn', 'sn') as the_synonym_matches, ts_lexize('xsyn', 'supernova') as and_so_does_the_word" >> xsyn.txt
  psql -w -X -q -d learner -c "alter text search dictionary xsyn (matchorig = false)"
  echo "the other corner:" >> xsyn.txt
  psql -w -X -d learner -tA -F '|' -c "select coalesce(ts_lexize('xsyn', 'supernova')::text, 'null') as the_word_is_declined, ts_lexize('xsyn', 'sne') as the_synonym_is_not" >> xsyn.txt
  psql -w -X -q -d learner -c "alter text search dictionary xsyn (matchorig = true, matchsynonyms = false, keeporig = true, keepsynonyms = true)"
  psql -w -X -q -d learner -c "create text search configuration tx3_cfg (copy = simple)" -c "alter text search configuration tx3_cfg alter mapping for int, uint with intdict" -c "alter text search configuration tx3_cfg alter mapping for asciiword, word with xsyn, simple"
  echo "the mapping:" > others.txt
  psql -w -X -d learner -tA -F '|' -c "select t.alias, array_agg(d.dictname order by m.mapseqno)::text as dictionaries from pg_ts_config c join pg_ts_config_map m on m.mapcfg = c.oid join pg_ts_dict d on d.oid = m.mapdict join (select * from ts_token_type('default')) t on t.tokid = m.maptokentype where c.cfgname = 'tx3_cfg' and d.dictname <> 'simple' group by 1 order by 1" >> others.txt
  echo "one sentence through both configurations:" >> others.txt
  psql -w -X -d learner -tAc "select to_tsvector('simple', 'A supernova in 1987 with serial 123456789 and -42 degrees')" >> others.txt
  psql -w -X -d learner -tAc "select to_tsvector('tx3_cfg', 'A supernova in 1987 with serial 123456789 and -42 degrees')" >> others.txt
  echo "which dictionary answered:" >> others.txt
  psql -w -X -d learner -tA -F '|' -c "select alias, token, dictionaries::text as chain, dictionary::text as answered, lexemes::text as lexemes from ts_debug('tx3_cfg', 'supernova 123456789') where alias <> 'blank'" >> others.txt
  echo "the same jobs in mysql:" >> others.txt
  mysql learner -e "select soundex('Thompson') as thompson, soundex('Tomson') as tomson, soundex('Thompson') = soundex('Tomson') as the_same, length(soundex('Thompson')) as code_length" >> others.txt
  mysql learner -e "select 'Thompson' sounds like 'Tomson' as sounds_like, 'Robert' sounds like 'Rupert' as robert_rupert" >> others.txt
  mysql learner -e "select levenshtein('kitten','sitting')" 2>&1 | head -2 >> others.txt
  mysql learner -e "select plugin_name, plugin_type, plugin_status from information_schema.plugins where plugin_type = 'FTPARSER'" >> others.txt
  mysql learner -e "show variables like 'ngram_token_size'; show variables like 'innodb_ft_min_token_size'" >> others.txt
  mysql learner -e "set session ngram_token_size = 3" 2>&1 | head -2 >> others.txt
  mysql learner -e "select count(*) as two_letters from tx3_m_name where match (name) against ('mi' in boolean mode); select count(*) as three_letters from tx3_m_name where match (name) against ('mit' in boolean mode); select count(*) as natural_language from tx3_m_name where match (name) against ('mit')" >> others.txt
  mysql learner -e "select id, name from tx3_m_name where match (name) against ('\"smith\"' in boolean mode) order by id" >> others.txt
  mysql learner -e "select id, name from tx3_m_name where name like '%mit%' order by id" >> others.txt
  echo "the same jobs in sqlite:" >> others.txt
  sqlite3 :memory: "select soundex('Thompson') as thompson, soundex('Tomson') as tomson, length(soundex('Thompson')) as code_length" >> others.txt
  sqlite3 :memory: "select editdist3('kitten','sitting')" 2>&1 | head -2 >> others.txt
  sqlite3 :memory: "select name from pragma_module_list() where name in ('fts3','fts4','fts5','spellfix1','rtree') order by name" >> others.txt
  sqlite3 /home/learner/lab/text-3/tx3.db "create virtual table tx3_s_name using fts5(name, tokenize='trigram')" "insert into tx3_s_name values ('Smith'),('Smyth'),('Schmidt'),('Smithson'),('Thompson')" "select name from tx3_s_name where name like '%mit%'" >> others.txt
  sqlite3 /home/learner/lab/text-3/tx3.db "explain query plan select name from tx3_s_name where name like '%mit%'" >> others.txt
  sqlite3 /home/learner/lab/text-3/tx3.db "select name from tx3_s_name where tx3_s_name match 'mit'" "select count(*) from sqlite_master where name like 'tx3_s_name%'" >> others.txt
  psql -w -X -q -d learner -c "drop text search configuration tx3_cfg" -c "drop table tx3_name" -c "drop function tx3_unaccent(text)"
  psql -w -X -q -d learner -c "drop extension dict_xsyn" -c "drop extension dict_int" -c "drop extension unaccent"
  mysql learner -e "drop table tx3_m_name"
  rm -f /home/learner/lab/text-3/tx3.db
  echo "left behind:" >> others.txt
  psql -w -X -d learner -tA -F '|' -c "select (select count(*) from pg_extension) as extensions, (select count(*) from pg_class where relnamespace = 'public'::regnamespace and relname like 'tx3%') as relations, (select count(*) from pg_ts_dict where dictnamespace = 'public'::regnamespace) as dictionaries, (select count(*) from pg_proc where pronamespace = 'public'::regnamespace and proname like 'tx3%') as functions" >> others.txt
  mysql learner -e "select count(*) as tables_left from information_schema.tables where table_schema = 'learner' and table_name like 'tx3%'" >> others.txt
  /bin/ls /home/learner/lab/text-3/tx3.db 2>&1 | head -1 >> others.txt
checks:
  - name: "the file, the dictionary and the function"
    run: cd /home/learner/lab/text-3 && test -s unaccent.txt && cat unaccent.txt
    expect: |
      the rules file:
      2661 /usr/share/postgresql/18/tsearch_data/unaccent.rules
      M-BM-!^I!$
      M-BM-)^I(C)$
      M-BM-*^Ia$
      M-BM-+^I<<$
      644 root:root /usr/share/postgresql/18/tsearch_data/unaccent.rules
      the three dictionaries:
      intdict|intdict_template|
      unaccent|unaccent|rules = 'unaccent'
      xsyn|xsyn_template|
      what the dictionary answers:
      {Ekstrom}||t
      the two function forms:
      unaccent|1|text|s
      unaccent|2|regdictionary, text|s
      Hotel|Hotel
      an index on the function:
      ERROR:  functions in index expression must be marked IMMUTABLE
      the wrapper:
      i|s|f
      the indexes and the rows it covers:
      2|2
      the dependency:
      ERROR:  cannot drop function tx3_unaccent(text) because other objects depend on it
      DETAIL:  index tx3_name_u depends on function tx3_unaccent(text)
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
  - name: "three options on one template"
    run: cd /home/learner/lab/text-3 && test -s intdict.txt && cat intdict.txt
    expect: |
      the eight templates:
      intdict_template|dintdict_init|dintdict_lexize
      ispell|dispell_init|dispell_lexize
      simple|dsimple_init|dsimple_lexize
      snowball|dsnowball_init|dsnowball_lexize
      synonym|dsynonym_init|dsynonym_lexize
      thesaurus|thesaurus_init|thesaurus_lexize
      unaccent|unaccent_init|unaccent_lexize
      xsyn_template|dxsyn_init|dxsyn_lexize
      the integer dictionary as it ships:
      {123456}|{42}|{word}
      with a shorter maximum:
      {1234}|maxlen = 4
      rejecting instead of truncating:
      {}|{1234}|t
      and the sign:
      {42}|maxlen = 4, rejectlong = 'false', absval = 'true'
  - name: "four options on the other"
    run: cd /home/learner/lab/text-3 && test -s xsyn.txt && cat xsyn.txt
    expect: |
      the synonym dictionary with no rules:
      null|none
      the sample rules:
      # Sample rules file for eXtended Synonym (xsyn) dictionary
      # format is as follows:
      #
      # word synonym1 synonym2 ...
      #
      supernova sn sne 1987a
      the defaults:
      {supernova,sn,sne,1987a}|null
      without the original:
      {sn,sne,1987a}
      matching the synonyms too:
      {supernova,sn,sne,1987a}|{supernova,sn,sne,1987a}
      the other corner:
      null|{supernova,sn,sne,1987a}
  - name: "a configuration, and the same jobs elsewhere"
    run: cd /home/learner/lab/text-3 && test -s others.txt && cat others.txt
    expect: |
      the mapping:
      asciiword|{xsyn}
      int|{intdict}
      uint|{intdict}
      word|{xsyn}
      one sentence through both configurations:
      '-42':9 '123456789':7 '1987':4 'a':1 'and':8 'degrees':10 'in':3 'serial':6 'supernova':2 'with':5
      '1234':7 '1987':4 '1987a':2 '42':9 'a':1 'and':8 'degrees':10 'in':3 'serial':6 'sn':2 'sne':2 'supernova':2 'with':5
      which dictionary answered:
      asciiword|supernova|{xsyn,simple}|xsyn|{supernova,sn,sne,1987a}
      uint|123456789|{intdict}|intdict|{1234}
      the same jobs in mysql:
      thompson	tomson	the_same	code_length
      T5125	T525	0	5
      sounds_like	robert_rupert
      0	1
      ERROR 1305 (42000) at line 1: FUNCTION learner.levenshtein does not exist
      plugin_name	plugin_type	plugin_status
      ngram	FTPARSER	ACTIVE
      Variable_name	Value
      ngram_token_size	2
      Variable_name	Value
      innodb_ft_min_token_size	3
      ERROR 1238 (HY000) at line 1: Variable 'ngram_token_size' is a read only variable
      two_letters
      0
      three_letters
      0
      natural_language
      0
      id	name
      1	Smith
      4	Smithson
      id	name
      1	Smith
      4	Smithson
      the same jobs in sqlite:
      T512|T525|4
      Error: in prepare, no such function: editdist3
        select editdist3('kitten','sitting')
      fts3
      fts4
      fts5
      rtree
      Smith
      Smithson
      QUERY PLAN
      `--SCAN tx3_s_name VIRTUAL TABLE INDEX 0:L0
      Smith
      Smithson
      6
      left behind:
      1|0|0|0
      tables_left
      0
      ls: cannot access '/home/learner/lab/text-3/tx3.db': No such file or directory
```
