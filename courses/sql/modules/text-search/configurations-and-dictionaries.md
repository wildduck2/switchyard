---
id: configurations-and-dictionaries
title: "Configurations and dictionaries"
summary: "What decides which lexemes come out of a document, how to build a configuration of your own, and the five kinds of dictionary the server ships with."
minutes: 45
objectives:
  - "Read the four catalogues a configuration is made of and the mapping from token kind to dictionary"
  - "Build a configuration from a copy and change the mapping for one kind of token"
  - "Use a synonym, a stop word file, an ispell and a thesaurus dictionary and read what each one answers"
  - "Say why an index needs the configuration named and what the one argument form costs"
---

The previous lesson converted the same sentence twice and got six lexemes one
way and eight the other. The only difference was a name, and that name is a text
search configuration. This lesson is what a configuration is made of, how to
build one, and what the five kinds of dictionary the server ships with can do.

The reason to care is that a configuration is the only place where the meaning of
a search is decided. Whether the plural finds the singular, whether the word the
is searchable, whether a product name survives being stemmed, whether an address
is one lexeme or three, and whether two different words count as the same word
are all answered by the configuration and by nothing else. A configuration is
also the thing an index is built with, so changing one means rebuilding, which is
the last section before the other two engines.

The lab is a handful of sentences again, with the sample dictionary files that
come with the server standing in for the real ones, and everything created in it
is dropped at the end.

## The four catalogues

A configuration is assembled from four kinds of object, and all four are rows in
the catalogue the module on [[the-catalogs]] describes.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select (select count(*) from pg_ts_parser) as parsers, (select count(*) from pg_ts_template) as templates, (select count(*) from pg_ts_dict) as dictionaries, (select count(*) from pg_ts_config) as configurations"
1|5|30|30
```

One parser, five templates, thirty dictionaries and thirty configurations on a
server nobody has configured. The parser is the thing that cut the text into
tokens in the previous lesson, and there being exactly one of it is the reason
the kinds of token were the same under every configuration.

A template is the C code of a kind of dictionary.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select tmplname, tmplinit::text, tmpllexize::text from pg_ts_template order by tmplname"
ispell|dispell_init|dispell_lexize
simple|dsimple_init|dsimple_lexize
snowball|dsnowball_init|dsnowball_lexize
synonym|dsynonym_init|dsynonym_lexize
thesaurus|thesaurus_init|thesaurus_lexize
```

Five templates and that is the whole list, so every dictionary on this server and
every dictionary anybody can create without writing C is one of those five with
its options filled in. The two function names are the initialisation function and
the function that turns a token into lexemes.

The configurations that come with the server are one per language.

```console runnable
$ psql -w -d learner -tA -c "select string_agg(cfgname, ' ' order by cfgname) as the_first_twelve from (select cfgname from pg_ts_config order by cfgname limit 12) z"
arabic armenian basque catalan danish dutch english estonian finnish french german greek
```

A dictionary is a template plus its options.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select dictname, (select tmplname from pg_ts_template t where t.oid = d.dicttemplate) as template, dictinitoption from pg_ts_dict d where dictname in ('simple', 'english_stem', 'french_stem') order by dictname"
english_stem|snowball|language = 'english', stopwords = 'english'
french_stem|snowball|language = 'french', stopwords = 'french'
simple|simple|
```

The stemming dictionary for English is the snowball template with two options,
the language and the name of the stop word file, and the dictionary called simple
is the simple template with no options at all. Those two are the only dictionaries
the stock configurations use.

A configuration is a mapping from a kind of token to a list of dictionaries.

```console runnable
$ psql -w -d learner -c "select t.alias, d.dictname from pg_ts_config_map m join pg_ts_config c on c.oid = m.mapcfg join pg_ts_dict d on d.oid = m.mapdict, ts_token_type('default') t where c.cfgname = 'english' and t.tokid = m.maptokentype order by m.maptokentype, m.mapseqno"
      alias      |   dictname   
-----------------+--------------
 asciiword       | english_stem
 word            | english_stem
 numword         | simple
 email           | simple
 url             | simple
 host            | simple
 sfloat          | simple
 version         | simple
 hword_numpart   | simple
 hword_part      | english_stem
 hword_asciipart | english_stem
 numhword        | simple
 asciihword      | english_stem
 hword           | english_stem
 url_path        | simple
 file            | simple
 float           | simple
 int             | simple
 uint            | simple
(19 rows)
```

Nineteen rows, one per kind of token the parser can produce that this
configuration has an opinion about. Words and compound words go to the stemmer
and everything that is not a word goes to the dictionary that leaves things
alone, which is why an address came back whole in the previous lesson.

The configuration that does nothing has the same nineteen rows and one dictionary.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select count(*) as mappings_for_simple, count(distinct d.dictname) as dictionaries_used from pg_ts_config_map m join pg_ts_config c on c.oid = m.mapcfg join pg_ts_dict d on d.oid = m.mapdict where c.cfgname = 'simple'"
19|1
```

That is the entire difference between the two configurations used in the previous
lesson, and reading it this way makes the next section obvious, since a
configuration of your own is this table with some of its rows changed.

## What a dictionary answers

A dictionary is given one token and returns one of three things, and the three
are worth separating because the whole behaviour of a chain depends on them.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select ts_lexize('english_stem', 'running') as stemmed, ts_lexize('simple', 'Running') as simple, ts_lexize('simple', 'the') as simple_stop_word, ts_lexize('english_stem', 'the') as snowball_stop_word"
{run}|{running}|{the}|{}
```

An array with a lexeme in it means the dictionary recognised the token and this
is what to store. An empty array means the dictionary recognised the token as a
stop word, which is not the same as not recognising it. A null, which appears
later in this lesson, means the dictionary has nothing to say and the next
dictionary in the list should be asked.

The last two columns above are the pair to remember. The simple dictionary keeps
the word the, because it has no stop word list at all, and the snowball
dictionary for English drops it. A configuration built on the simple dictionary
has no stop words, and that is a property of the dictionary rather than of the
configuration.

## The stop list is read before the stemmer

Stemming and stop words are both the snowball dictionary's job, and the order it
does them in is visible.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select to_tsvector('french', 'Les chats dorment') as french, to_tsvector('english', 'Les chats dorment') as english"
'chat':2 'dorment':3 'le':1|'chat':2 'dorment':3 'les':1
```

A French sentence under its own configuration and under the English one. The noun
is stemmed by both, since the two algorithms happen to agree about it, and the
article is stemmed only by the French one.

The interesting part is that the article is still there.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select ts_lexize('french_stem', 'le') as a_stop_word, ts_lexize('french_stem', 'les') as its_plural"
{}|{le}
```

```console runnable
$ grep -c -x le /usr/share/postgresql/18/tsearch_data/french.stop
1
```

The word that is in the stop list came back as a stop word and its plural came
back as the stop word's stem. The stop list is consulted on the token as it was
written, and only a token that survives that check is handed to the stemmer, so a
stop list that lists only the singular lets the plural through as a lexeme equal
to the singular. Every stock stop list has this property somewhere in it, and the
fix is to add the inflected forms to the list rather than to expect the stemmer to
run first.

The list itself is a file of one word per line.

```console runnable
$ wc -l < /usr/share/postgresql/18/tsearch_data/english.stop
127
```

```console runnable
$ head -5 /usr/share/postgresql/18/tsearch_data/english.stop
i
me
my
myself
we
```

A hundred and twenty seven words for English. The file lives beside the server's
other shared data, which is the directory the whole of the next section depends
on.

## A configuration of my own

A configuration is almost never built from nothing. It is copied from one that
works and then changed.

```console runnable
$ psql -w -d learner -c "create text search configuration cf_eng (copy = english)"
CREATE TEXT SEARCH CONFIGURATION
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select count(*) as mappings from pg_ts_config_map m join pg_ts_config c on c.oid = m.mapcfg where c.cfgname = 'cf_eng'"
19
```

The copy has all nineteen mappings. Changing one of them is a statement per kind
of token, or per group of them.

```console runnable
$ psql -w -d learner -c "alter text search configuration cf_eng alter mapping for asciiword, asciihword, hword_asciipart with simple"
ALTER TEXT SEARCH CONFIGURATION
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select to_tsvector('english', 'The quick brown foxes') as english, to_tsvector('cf_eng', 'The quick brown foxes') as cf_eng"
'brown':3 'fox':4 'quick':2|'brown':3 'foxes':4 'quick':2 'the':1
```

Two changes came out of that one statement. The words are no longer stemmed, and
the word the is no longer dropped, because the dictionary that replaced the
stemmer has no stop list. That pair is the commonest surprise when mapping a kind
of token to the simple dictionary, and the way to keep the stop words is to put
the stemmer back in the list after whatever comes first.

A mapping can also be removed entirely.

```console runnable
$ psql -w -d learner -q -c "alter text search configuration cf_eng drop mapping for email"
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select to_tsvector('english', 'mail fox@example.org') as english, to_tsvector('cf_eng', 'mail fox@example.org') as cf_eng"
'fox@example.org':2 'mail':1|'mail':1
```

The address is gone from the second vector, and the token is still being produced.

```console runnable
$ psql -w -d learner -c "select alias, token, dictionary, lexemes from ts_debug('cf_eng', 'mail fox@example.org')"
   alias   |      token      | dictionary | lexemes 
-----------+-----------------+------------+---------
 asciiword | mail            | simple     | {mail}
 blank     |                 |            | 
 email     | fox@example.org |            | 
(3 rows)
```

The kind of token is there, the token is there, and the dictionary column is
empty, which is what a kind of token with no mapping looks like. Nothing is
indexed for it and nothing complains, so a configuration that quietly drops
addresses looks exactly like a parser that does not recognise them.

Removing a mapping twice is an error, and the clause that makes it not one turns
it into a notice.

```console runnable
$ psql -w -d learner -c "alter text search configuration cf_eng drop mapping for email"
ERROR:  mapping for token type "email" does not exist
```

```console runnable
$ psql -w -d learner -c "alter text search configuration cf_eng drop mapping if exists for email"
NOTICE:  mapping for token type "email" does not exist, skipping
ALTER TEXT SEARCH CONFIGURATION
```

That is the same pair of behaviours every drop statement in the server has, and
it matters here because a script that sets up a configuration is usually run more
than once.

## The dictionaries the server ships with

Four of the five templates need a file, and the files live in the shared data
directory. The server comes with a sample of each so that all of this can be
tried without writing one.

```console runnable
$ ls /usr/share/postgresql/18/tsearch_data | wc -l
26
```

```console runnable
$ ls /usr/share/postgresql/18/tsearch_data | grep -v stop$
hunspell_sample.affix
hunspell_sample_long.affix
hunspell_sample_long.dict
hunspell_sample_num.affix
hunspell_sample_num.dict
ispell_sample.affix
ispell_sample.dict
synonym_sample.syn
thesaurus_sample.ths
unaccent.rules
xsyn_sample.rules
```

Eleven files that are not stop word lists, which are the ispell and hunspell
samples, a synonym sample, a thesaurus sample, the rules for the accent removing
dictionary that the module on [[extensions]] installs, and the rules for the
extended synonym dictionary that comes from the same place.

A synonym dictionary is a two column file.

```console runnable
$ cat /usr/share/postgresql/18/tsearch_data/synonym_sample.syn
postgres	pgsql
postgresql	pgsql
postgre	pgsql
gogle	googl
indices	index*
```

```console runnable
$ psql -w -d learner -c "create text search dictionary cf_syn (template = synonym, synonyms = 'synonym_sample')"
CREATE TEXT SEARCH DICTIONARY
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select ts_lexize('cf_syn', 'postgres') as a_synonym, ts_lexize('cf_syn', 'indices') as a_prefix_rule, coalesce(ts_lexize('cf_syn', 'fox')::text, 'null') as an_unknown_word"
{pgsql}|{index}|null
```

Three spellings of a product name all became the same lexeme, which is what a
synonym dictionary is for, and the entry whose replacement ends in a star is a
rule that the replacement is to be treated as a prefix, which the lexize function
shows as the plain lexeme. The word that is not in the file came back as a null
rather than as an empty array, and that is the signal the chain needs.

```console runnable
$ psql -w -d learner -q -c "alter text search configuration cf_eng alter mapping for asciiword with cf_syn, english_stem"
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select to_tsvector('cf_eng', 'postgresql and the quick foxes') as with_the_chain, to_tsvector('english', 'postgresql and the quick foxes') as plain"
'fox':5 'pgsql':1 'quick':4|'fox':5 'postgresql':1 'quick':4
```

The configuration now has two dictionaries for ASCII words, the synonym one first
and the stemmer second. The product name was answered by the first and the plural
by the second, and the word that is in the English stop list is missing from both
vectors because the stemmer still has its list.

```console runnable
$ psql -w -d learner -c "select alias, token, dictionary, lexemes from ts_debug('cf_eng', 'postgresql foxes')"
   alias   |   token    |  dictionary  | lexemes 
-----------+------------+--------------+---------
 asciiword | postgresql | cf_syn       | {pgsql}
 blank     |            |              | 
 asciiword | foxes      | english_stem | {fox}
(3 rows)
```

The dictionary column says which one answered each token, which is the reading
that makes a chain debuggable. Nothing else in the server tells you this.

A stop word list of your own is one word per line in a file in the same
directory, named in the options of a snowball dictionary.

```console runnable
$ printf 'fox\nquick\n' | sudo tee /usr/share/postgresql/18/tsearch_data/cf_lab.stop > /dev/null
```

```console runnable
$ ls -l /usr/share/postgresql/18/tsearch_data/cf_lab.stop | awk '{print $1, $3, $4}'
-rw-r--r-- root root
```

```console runnable
$ psql -w -d learner -c "create text search dictionary cf_stop (template = snowball, language = english, stopwords = cf_lab)"
CREATE TEXT SEARCH DICTIONARY
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select ts_lexize('cf_stop', 'fox') as a_lab_stop_word, ts_lexize('cf_stop', 'the') as an_english_stop_word, ts_lexize('cf_stop', 'dogs') as a_word"
{}|{the}|{dog}
```

Both of the words in the file are gone, the word the is now kept, and an ordinary
word is still stemmed. The second of those is the part to read twice. Naming a
stop word file replaces the language's own list rather than adding to it, so a
custom list has to contain every word that is to be dropped, which in practice
means starting from a copy of the shipped file.

An ispell dictionary is a word list plus an affix file, and what it adds over the
stemmer is that it knows real words and can split a compound into them.

```console runnable
$ head -7 /usr/share/postgresql/18/tsearch_data/ispell_sample.dict
book/GJUS
booking/SB
footballklubber
foot/ZS
football/Z
ball/SZ\
klubber/Z
```

```console runnable
$ head -3 /usr/share/postgresql/18/tsearch_data/ispell_sample.affix
compoundwords controlled Z

prefixes
```

```console runnable
$ psql -w -d learner -c "create text search dictionary cf_isp (template = ispell, dictfile = ispell_sample, afffile = ispell_sample)"
CREATE TEXT SEARCH DICTIONARY
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select ts_lexize('cf_isp', 'footballklubber') as a_compound, ts_lexize('cf_isp', 'booking') as inflected, coalesce(ts_lexize('cf_isp', 'fox')::text, 'null') as an_unknown_word"
{footballklubber,foot,ball,klubber,football,klubber}|{booking,book}|null
```

One compound word produced six lexemes, which are the whole word and each of the
parts and two of them twice, because there is more than one way to split it and
the dictionary reports all of them. The inflected word produced the form as
written and the root. And the word the sample file does not contain produced a
null, so a configuration using this dictionary has to have the stemmer after it
or ordinary words will not be indexed at all.

A thesaurus dictionary replaces a sequence of words rather than one word, which
makes it the only one of the five that can see more than one token at a time.

```console runnable
$ sed -n '8,16p' /usr/share/postgresql/18/tsearch_data/thesaurus_sample.ths

one two three : *123
one two : *12
one : *1
two : *2

supernovae stars : *sn
supernovae : *sn
booking tickets : order invitation cards
```

```console runnable
$ psql -w -d learner -c "create text search dictionary cf_ths (template = thesaurus, dictfile = thesaurus_sample, dictionary = english_stem)"
CREATE TEXT SEARCH DICTIONARY
```

```console runnable
$ psql -w -d learner -tA -c "select ts_lexize('cf_ths', 'supernovae')"
{sn}
```

The file maps phrases to replacements and a star in front of a replacement means
do not stem that one. A thesaurus has to name a dictionary to normalise its own
input with, which is why the creation statement has a dictionary option.

In a configuration it replaces the phrase.

```console runnable
$ psql -w -d learner -q -c "create text search configuration cf_ths_cfg (copy = english)" -c "alter text search configuration cf_ths_cfg alter mapping for asciiword, asciihword, hword_asciipart with cf_ths, english_stem"
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select to_tsvector('cf_ths_cfg', 'supernovae stars are bright') as thesaurus, to_tsvector('english', 'supernovae stars are bright') as plain"
'bright':3 'sn':1|'bright':4 'star':2 'supernova':1
```

Two words became one lexeme, and the position of the word after them is three
rather than four because the two tokens that were consumed took one position
between them. A thesaurus is the only dictionary in the list that changes the
positions, and that is worth knowing before a phrase query is written against a
column built with one.

The longest match wins.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select to_tsvector('cf_ths_cfg', 'one two three') as three_words, to_tsvector('cf_ths_cfg', 'one two') as two_words"
'123':1|'12':1
```

Three words matched the three word rule and two words matched the two word rule,
so the rules are tried longest first rather than in the order they appear in the
file.

## Naming the configuration

Both forms of the conversion function have been used so far, and they are not the
same function.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select pronargs, provolatile from pg_proc where proname = 'to_tsvector' order by pronargs, provolatile"
1|s
1|s
1|s
2|i
2|i
2|i
```

Three of them take one argument and are stable, and three take two and are
immutable. The difference is the configuration. The one argument form reads a
setting, a setting can change, and a function whose answer can change is not
allowed in an index.

```console runnable
$ psql -w -d learner -q -c "create table cf_t1 (id int primary key, body text not null)" -c "insert into cf_t1 values (1, 'the quick brown foxes')"
```

```console runnable
$ psql -w -d learner -c "create index cf_i1 on cf_t1 using gin (to_tsvector(body))"
ERROR:  functions in index expression must be marked IMMUTABLE
```

That error is the one every first attempt at a full text index hits, and the fix
is to name the configuration.

```console runnable
$ psql -w -d learner -c "create index cf_i1 on cf_t1 using gin (to_tsvector('cf_eng', body))"
CREATE INDEX
```

```console runnable
$ psql -w -d learner -tA -c "select indexdef from pg_indexes where indexname = 'cf_i1'"
CREATE INDEX cf_i1 ON public.cf_t1 USING gin (to_tsvector('cf_eng'::regconfig, body))
```

The index definition shows what was stored, which is the name resolved to the
type that holds a configuration reference. An index built this way is tied to that
configuration, and the next lesson but one is about what happens when the
configuration changes underneath it.

The setting the one argument form reads is a per session setting with a database
wide default, which the module on [[configuration]] covers in general.

```console runnable
$ psql -w -d learner -tA -c "show default_text_search_config"
pg_catalog.english
```

```console runnable
$ psql -w -d learner -q -tA -c "set default_text_search_config = 'cf_eng'" -c "select to_tsvector('the quick brown foxes') as one_argument" -c "select to_tsvector('english', 'the quick brown foxes') as named"
'brown':3 'fox':4 'quick':2
'brown':3 'fox':4 'quick':2
```

Setting it made the one argument form behave like the named one, and that is the
convenience it buys. It is also why a query written with one argument gives a
different answer to two different clients with two different settings, which the
module on [[localization]] makes the same point about for collations.

## What depends on what

A dictionary used by a configuration cannot be dropped while the configuration
exists.

```console runnable
$ psql -w -d learner -c "drop text search dictionary cf_syn"
ERROR:  cannot drop text search dictionary cf_syn because other objects depend on it
DETAIL:  text search configuration cf_eng depends on text search dictionary cf_syn
index cf_i1 depends on text search configuration cf_eng
HINT:  Use DROP ... CASCADE to drop the dependent objects too.
```

The detail lines are the chain. The dictionary is used by the configuration, the
configuration is used by the index, and dropping the first would silently change
what the third contains. The server refuses rather than cascading, which is the
right default for an object that decides what a search means.

Dropping in the right order needs no cascade.

```console runnable
$ psql -w -d learner -q -c "drop table cf_t1" -c "drop text search configuration cf_eng" -c "drop text search dictionary cf_syn" -c "drop text search configuration cf_ths_cfg" -c "drop text search dictionary cf_ths" -c "drop text search dictionary cf_stop" -c "drop text search dictionary cf_isp"
```

```console runnable
$ sudo rm -f /usr/share/postgresql/18/tsearch_data/cf_lab.stop
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select (select count(*) from pg_ts_config where cfgname like 'cf#_%' escape '#') as configs_left, (select count(*) from pg_ts_dict where dictname like 'cf#_%' escape '#') as dicts_left, (select count(*) from pg_class where relname like 'cf#_%' escape '#' and relnamespace = 'public'::regnamespace) as tables_left"
0|0|0
```

```console runnable
$ ls /usr/share/postgresql/18/tsearch_data | wc -l
26
```

Nothing of mine is left in either catalogue, the table is gone, and the shared
data directory has the same twenty six files it started with.

## The same choices in MySQL

MySQL has no configuration object. What it has instead is a parser plugin chosen
per index and a handful of server variables, and the differences are worth the
space because they are all about when the choice can be made.

```console runnable
$ mysql learner -e "create table cf_m1 (id int primary key, body text not null, fulltext ft (body)) engine = innodb; insert into cf_m1 values (1, 'The quick brown foxes jumped'), (2, 'Two dogs and the fox'); select count(*) as rows_for_the from cf_m1 where match (body) against ('the'); select count(*) as rows_for_fox from cf_m1 where match (body) against ('fox')"
rows_for_the
0
rows_for_fox
1
```

The default stop list dropped the article and left the noun, which is the
behaviour the previous lesson measured.

A stop list of your own is a table rather than a file.

```console runnable
$ mysql learner -e "create table cf_sw (value varchar(30)) engine = innodb; insert into cf_sw values ('fox'), ('dogs'); select count(*) as stop_words from cf_sw"
stop_words
2
```

```console runnable
$ mysql learner -e "set session innodb_ft_user_stopword_table = 'learner/cf_sw'; select @@session.innodb_ft_user_stopword_table as user_stopword_table; create table cf_m2 (id int primary key, body text not null, fulltext ft (body)) engine = innodb; insert into cf_m2 select id, body from cf_m1; select count(*) as rows_for_fox from cf_m2 where match (body) against ('fox'); select count(*) as rows_for_quick from cf_m2 where match (body) against ('quick')"
user_stopword_table
learner/cf_sw
rows_for_fox
0
rows_for_quick
1
```

The table has to have one column called value, the variable has to be set before
the index is created, and the words in it are gone from that index. The variable
is read at index creation time, so the first table still finds the word.

```console runnable
$ mysql learner -e "select count(*) as rows_for_fox from cf_m1 where match (body) against ('fox')"
rows_for_fox
1
```

Two indexes on the same text in the same database with different stop words,
which is the closest thing here to two configurations.

The rest of the choices are server variables.

```console runnable
$ mysql learner -e "select @@session.innodb_ft_enable_stopword as enable_stopword, @@global.innodb_ft_min_token_size as min_token_size, @@global.ngram_token_size as ngram_token_size"
enable_stopword	min_token_size	ngram_token_size
1	3	2
```

```console runnable
$ mysql learner -e "set session innodb_ft_min_token_size = 2"
ERROR 1238 (HY000) at line 1: Variable 'innodb_ft_min_token_size' is a read only variable
```

```console runnable
$ mysql learner -e "select variable_name, variable_source from performance_schema.variables_info where variable_name in ('innodb_ft_min_token_size', 'ngram_token_size', 'innodb_ft_user_stopword_table') order by variable_name"
variable_name	variable_source
innodb_ft_min_token_size	COMPILED
innodb_ft_user_stopword_table	DYNAMIC
ngram_token_size	COMPILED
```

The minimum word length and the size of an ngram are compiled in and cannot be
set for a session at all, so changing either is a server restart plus a rebuild of
every full text index in the instance. Only the stop word table is dynamic. That
is the practical difference from a configuration that is named in each call, and
it is the reason a MySQL schema usually lives with the defaults.

Switching the stop words off entirely is a session variable and still needs the
index built afterwards.

```console runnable
$ mysql learner -e "set session innodb_ft_enable_stopword = off; create table cf_m3 (id int primary key, body text not null, fulltext ft (body)) engine = innodb; insert into cf_m3 select id, body from cf_m1; select count(*) as rows_for_the from cf_m3 where match (body) against ('the')"
rows_for_the
2
```

Both rows now match the article, because the index was built while the variable
was off.

The one real alternative to the word parser is the ngram parser, which indexes
every run of a fixed number of characters instead of words.

```console runnable
$ mysql learner -e "create table cf_m4 (id int primary key, body text not null, fulltext ft (body) with parser ngram) engine = innodb; insert into cf_m4 values (1, 'The quick brown foxes jumped'); select count(*) as rows_for_ox_with_ngram from cf_m4 where match (body) against ('ox'); select count(*) as rows_for_ox_with_words from cf_m1 where match (body) against ('ox')"
rows_for_ox_with_ngram
1
rows_for_ox_with_words
0
```

```console runnable
$ mysql learner -e "select plugin_name, plugin_type, plugin_status from information_schema.plugins where plugin_type = 'FTPARSER'"
plugin_name	plugin_type	plugin_status
ngram	FTPARSER	ACTIVE
```

Two characters out of the middle of a word are found by the ngram index and not
found by the word index. That is how substring search is done here and how
languages that do not put spaces between words are handled, and it is chosen per
index at creation time with no way to change it afterwards.

```console runnable
$ mysql learner -e "drop table cf_m1, cf_m2, cf_m3, cf_m4, cf_sw; select count(*) as tables_left from information_schema.tables where table_schema = 'learner' and table_name like 'cf#_%' escape '#'"
tables_left
0
```

## The same choices in SQLite

SQLite has no configuration object either. It has tokenizers, named in the
declaration of the virtual table, and they are the whole of it.

```console runnable
$ sqlite3 -table cf.db "create virtual table cf_s1 using fts5(body)" "insert into cf_s1 values ('The quick brown Foxes jumped'), ('Cafe au lait and cafes')" "select rowid as the_plural from cf_s1 where cf_s1 match 'foxes'" "select count(*) as rows_for_the_singular from cf_s1 where cf_s1 match 'fox'"
+------------+
| the_plural |
+------------+
| 1          |
+------------+
+-----------------------+
| rows_for_the_singular |
+-----------------------+
| 0                     |
+-----------------------+
```

```console runnable
$ sqlite3 -table cf.db "create virtual table cf_s2 using fts5(body, tokenize = 'porter')" "insert into cf_s2 select body from cf_s1" "select rowid as the_singular from cf_s2 where cf_s2 match 'fox'"
+--------------+
| the_singular |
+--------------+
| 1            |
+--------------+
```

The default tokenizer does not stem, and the porter one does, which is the
measurement from the previous lesson repeated here as the thing a tokenizer
chooses.

The terms of each table can be read side by side.

```console runnable
$ sqlite3 -table cf.db "create virtual table cf_v1 using fts5vocab(cf_s1, row)" "create virtual table cf_v2 using fts5vocab(cf_s2, row)" "select term from cf_v1 order by term limit 6" "select term from cf_v2 order by term limit 6"
+-------+
| term  |
+-------+
| and   |
| au    |
| brown |
| cafe  |
| cafes |
| foxes |
+-------+
+-------+
| term  |
+-------+
| and   |
| au    |
| brown |
| cafe  |
| fox   |
| jump  |
+-------+
```

The same two documents produced different terms, which is what choosing a
tokenizer means. There is no way to ask for the terms of a document under a
tokenizer the table was not created with.

The third tokenizer indexes runs of three characters.

```console runnable
$ sqlite3 -table cf.db "create virtual table cf_s3 using fts5(body, tokenize = 'trigram')" "insert into cf_s3 select body from cf_s1" "select rowid as part_of_a_word from cf_s3 where cf_s3 match 'oxe'" "select count(*) as rows_in_the_default from cf_s1 where cf_s1 match 'oxe'"
+----------------+
| part_of_a_word |
+----------------+
| 1              |
+----------------+
+---------------------+
| rows_in_the_default |
+---------------------+
| 0                   |
+---------------------+
```

```console runnable
$ sqlite3 -table cf.db "select rowid as two_words from cf_s3 where cf_s3 match 'quick brown'" "select count(*) as a_like_pattern from cf_s3 where body like '%oxe%'"
+-----------+
| two_words |
+-----------+
| 1         |
+-----------+
+----------------+
| a_like_pattern |
+----------------+
| 1              |
+----------------+
```

Part of a word is found, two whole words still work because a trigram index can
answer a phrase, and the default tokenizer cannot answer the first question at
all. This is the same idea as the ngram parser in MySQL, with one addition.

```console runnable
$ sqlite3 cf.db "explain query plan select rowid from cf_s3 where body like '%oxe%'"
QUERY PLAN
`--SCAN cf_s3 VIRTUAL TABLE INDEX 0:L0
```

```console runnable
$ sqlite3 cf.db "explain query plan select rowid from cf_s1 where body like '%oxe%'"
QUERY PLAN
`--SCAN cf_s1 VIRTUAL TABLE INDEX 0:
```

The plan for the pattern query says the virtual table was given the pattern, and
the plan for the same query against the default table says it was not. A trigram
table is the only arrangement in any of the three engines where an ordinary
pattern match with a wildcard at both ends can use an index.

The tokenizer takes options, which is where the equivalent of a parser choice
lives.

```console runnable
$ sqlite3 -table cf.db "create virtual table cf_s5 using fts5(body, tokenize = 'unicode61 tokenchars ''-''')" "insert into cf_s5 values ('well-known and other')" "create virtual table cf_v5 using fts5vocab(cf_s5, row)" "select term from cf_v5 order by term"
+------------+
|    term    |
+------------+
| and        |
| other      |
| well-known |
+------------+
```

```console runnable
$ sqlite3 -table cf.db "create virtual table cf_s6 using fts5(body, tokenize = 'ascii')" "insert into cf_s6 values ('well-known and other')" "create virtual table cf_v6 using fts5vocab(cf_s6, row)" "select term from cf_v6 order by term"
+-------+
| term  |
+-------+
| and   |
| known |
| other |
| well  |
+-------+
```

Telling the tokenizer that the hyphen is part of a word kept the compound as one
term, and the tokenizer that only understands ASCII split it, which is the same
decision the Postgres parser made for itself when it produced three rows for that
word.

The cost of all this is that each of these tables is five tables.

```console runnable
$ sqlite3 -table cf.db "select name from sqlite_master where type = 'table' and name like 'cf#_s3#_%' escape '#' order by name"
+---------------+
|     name      |
+---------------+
| cf_s3_config  |
| cf_s3_content |
| cf_s3_data    |
| cf_s3_docsize |
| cf_s3_idx     |
+---------------+
```

One of them holds the text, one the index, one the sizes, one the configuration
and one the term index, and the module on [[other-engines]] has more on what that
shape costs.

## Clearing up

```console runnable
$ rm -f cf.db
```

```console runnable
$ ls cf.db 2>&1 | sed 's/.*: //'
No such file or directory
```

## What to remember

A text search configuration is a mapping from a kind of token to a list of
dictionaries, and it is the only place where the meaning of a search is decided.
The server ships with one parser, five dictionary templates, thirty dictionaries
and thirty configurations, and the stock configurations use exactly two of the
dictionaries.

A dictionary answers one of three things for a token. An array of lexemes means
it recognised the token, an empty array means it is a stop word, and a null means
it has nothing to say and the next dictionary in the list should be asked. Those
three answers are the whole of how a chain of dictionaries works.

The dictionary called simple has no stop word list, so mapping a kind of token to
it makes the words unstemmed and makes every stop word searchable at the same
time. Keeping the stop words means putting the stemmer after whatever comes first
in the list.

The stop list is consulted on the token as written and before the stemmer runs,
so a list that contains only the singular of a word lets the plural through as a
lexeme equal to the singular. Naming a stop word file in a snowball dictionary
replaces the language's list rather than adding to it.

A configuration of your own is copied from one that works and then changed one
kind of token at a time. A kind of token with no mapping at all produces its
tokens and indexes nothing, which looks exactly like a parser that does not
recognise them.

The debug function names the dictionary that answered each token, and it is the
only thing in the server that will tell you which member of a chain produced a
lexeme.

A synonym dictionary maps one word to one lexeme, an ispell dictionary knows real
words and can split a compound into several lexemes, and a thesaurus replaces a
sequence of words with a shorter one, which makes it the only one that changes
the positions. All three can return a null, so all three need the stemmer after
them.

The one argument conversion function reads a setting and is therefore stable
rather than immutable, which means an index cannot be built on it. Naming the
configuration makes the function immutable and ties the index to that
configuration for as long as it exists.

A dictionary cannot be dropped while a configuration uses it and a configuration
cannot be dropped while an index uses it. The server names the whole chain in the
detail lines and refuses rather than cascading.

MySQL makes the same choices in different places and at different times. The stop
word table is a dynamic variable read when the index is created, the minimum word
length and the ngram size are compiled in and need a restart and a rebuild, and
the parser is chosen per index with no way to change it afterwards.

SQLite makes every one of these choices in the declaration of the virtual table.
The tokenizer decides stemming and what counts as part of a word, and the trigram
tokenizer is the only arrangement in any of the three engines where a pattern
with a wildcard at both ends can use an index.
```quiz
id: cd-q1
question: A server nobody has configured reports one row in the parser catalogue, five in the template catalogue, thirty dictionaries and thirty configurations. What does the five mean in practice?
options:
  - text: There are five kinds of dictionary, each implemented in C, and every dictionary anybody creates without writing C is one of those five with its options filled in
    correct: true
    explain: A template is the code, a dictionary is a template plus its options, and a configuration is a mapping from a kind of token to a list of dictionaries. The thirty dictionaries on a stock server are almost all the snowball template with a different language, and the five templates are the real limit on what a dictionary can do.
  - text: Five of the thirty configurations are usable and the rest are samples
    why: Every one of the thirty configurations is usable. The five is the count of templates, which is a different catalogue.
  - text: There are five parsers to choose between and one of them is the default
    why: There is exactly one parser, which is the single row in the parser catalogue, and it is why the kinds of token are the same under every configuration.
  - text: A configuration may list at most five dictionaries for a kind of token
    why: There is no such limit. The number is the count of rows in the template catalogue.
```
```quiz
id: cd-q2
question: Under the english configuration the lexize function answers an empty array for the word the and a null for a word an ispell dictionary does not contain. Why are those two answers different?
options:
  - text: An empty array means the dictionary recognised the token as a stop word, and a null means it has nothing to say so the next dictionary in the list should be asked
    correct: true
    explain: Those are two of the three answers a dictionary can give, the third being an array holding a lexeme. The distinction is the whole mechanism behind a chain of dictionaries, which is why an ispell or synonym dictionary needs the stemmer after it and a snowball dictionary is always last.
  - text: Both mean the token is not indexed, and the difference is only in how the function prints it
    why: The difference decides whether the next dictionary in the list is consulted. A stop word stops the chain and an unknown word continues it.
  - text: The null means the dictionary raised an error that the function swallowed
    why: No error happened. A null is the dictionary's ordinary way of saying it does not recognise the token.
  - text: The empty array means the token produced no lexemes because it was too long to store
    why: A word over the length limit produces a notice and is dropped by the conversion function, not reported as an empty array by the dictionary.
```
```quiz
id: cd-q3
question: A configuration is copied from english and the mapping for ASCII words is altered to use the simple dictionary. Two things change in the vectors it produces rather than one. What is the second one?
options:
  - text: The words are no longer stemmed, and the stop words are no longer dropped, because the simple dictionary has no stop word list
    correct: true
    explain: Stemming and stop words are both the snowball dictionary's job, so replacing it gives up both. Keeping the stop words out means listing the stemmer after whatever comes first, which is why almost every chain in practice ends in a snowball dictionary.
  - text: The positions are no longer recorded, because the simple dictionary does not report them
    why: Positions come from the parser and the conversion function rather than from the dictionary. Every lexeme still has one.
  - text: The weights become the default on every position
    why: Weights are the default on every position before anything sets them, under both configurations.
  - text: Compound words are no longer split, because only the snowball template splits them
    why: The snowball template does not split compound words. The ispell template is the one that can.
```
```quiz
id: cd-q4
question: Under the french configuration the lexize function answers an empty array for the word le and the single lexeme le for its plural les. What does that pair prove about the order of the work inside a snowball dictionary?
options:
  - text: The stop list is checked against the token as it was written, and only a token that survives the check is handed to the stemmer
    correct: true
    explain: The word in the list was recognised as a stop word before any stemming happened, and the plural was not in the list so it reached the stemmer and came out as the stem, which happens to be the stop word. A stop list that holds only one form of a word lets the other forms through as searchable lexemes, and the fix is to add the forms to the list rather than to expect the stemmer to run first.
  - text: The stemmer runs first and the stop list is then checked against the stem, which is why the plural was dropped
    why: The plural was not dropped. It came back as a lexeme, which is only possible if the stop list was checked before the stemmer.
  - text: The two words are in different stop lists, one for singulars and one for plurals
    why: There is one file per language and it contains whatever words it contains. There is no separate list for plurals.
  - text: The plural is not a French word, so the dictionary passed it through unchanged
    why: It did not come back unchanged. It came back as the stem, which is the stemmer having run.
```
```quiz
id: cd-q5
question: A snowball dictionary is created with a stopwords option naming a file holding two words. Under a configuration using it, those two words are gone and the word the is now indexed. Why?
options:
  - text: Naming a stop word file replaces the language's own list rather than adding to it
    correct: true
    explain: The dictionary has exactly the words in the file and no others, so a custom list has to contain every word that is to be dropped. In practice that means starting from a copy of the shipped file for the language and adding to it, since the English list alone holds a hundred and twenty seven words.
  - text: The file was created after the dictionary, so the language list is still being used for the older words
    why: The file is read when the dictionary is used rather than once at creation, and the two words from it were dropped, so it is in effect.
  - text: The word the is kept because it is shorter than the minimum length the dictionary indexes
    why: A snowball dictionary has no minimum length. That is a MySQL setting.
  - text: The option only adds words for the parser's word tokens, and the word the is a different kind of token
    why: Both are ASCII words to the parser and both reach the same dictionary.
```
```quiz
id: cd-q6
question: A configuration has its mapping for the email kind of token dropped. Afterwards an address in a document produces no lexemes, the debug function still shows the token, and nothing reports an error. What should be taken from that?
options:
  - text: A kind of token with no mapping produces its tokens and indexes nothing, silently, which looks exactly like a parser that does not recognise them
    correct: true
    explain: The debug function shows the kind of token and the token itself with an empty dictionary column, which is the only way to tell the two situations apart. Nothing in the vector, the query or any error message says that a kind of token has been dropped from the configuration.
  - text: The parser stops producing that kind of token once no dictionary wants it
    why: The debug function still reports the token with its kind. The parser does not know what the configuration maps.
  - text: Dropping the mapping is an error that was suppressed because the clause for a missing mapping was used
    why: That clause turns a second drop into a notice. The first drop succeeded outright.
  - text: The address will fall back to the dictionary mapped for ASCII words
    why: There is no fallback between kinds of token. A kind with no mapping produces nothing at all.
```
```quiz
id: cd-q7
question: Under a configuration with a thesaurus dictionary, the sentence supernovae stars are bright gives a vector where bright is at position three, while the english configuration puts it at position four. Why does the position move?
options:
  - text: The thesaurus replaced two tokens with one lexeme, and the two tokens it consumed took one position between them
    correct: true
    explain: A thesaurus is the only one of the five kinds of dictionary that sees more than one token at a time, and replacing a phrase with a shorter one is what shifts everything after it. That is worth knowing before a phrase query or a distance query is written against a column built with a thesaurus, because the distances are not the distances in the original text.
  - text: The thesaurus dropped a stop word that the english configuration kept
    why: Both configurations drop the same stop word, which is why the english vector has bright at four rather than five.
  - text: The thesaurus dictionary does not record positions, so the server renumbered them
    why: The positions are recorded. The vector shows them.
  - text: The replacement lexeme sorted earlier, and the positions follow the sort order
    why: Positions are assigned from the document and do not change when the lexemes are sorted for storage.
```
```quiz
id: cd-q8
question: Creating a GIN index on the one argument form of to_tsvector over a column fails with a message that functions in an index expression must be marked immutable. What is the actual cause and the fix?
options:
  - text: The one argument form reads a setting to find its configuration, which makes it stable rather than immutable, so the configuration has to be named as a first argument
    correct: true
    explain: The catalogue shows three one argument forms marked stable and three two argument forms marked immutable. A setting can change between sessions, so an index built on a function that reads one could disagree with the table. Naming the configuration makes the expression immutable, and the stored index definition then shows the name resolved to the type that holds a configuration reference.
  - text: GIN indexes cannot be built on expressions at all, only on plain columns
    why: A GIN index on an expression is the normal way to index a document column. The two argument form builds one successfully.
  - text: The column needs a cast to the vector type before the index will accept it
    why: The function already returns the vector type. The complaint is about volatility rather than about types.
  - text: The default setting had not been set in that session, so the function had no configuration to use
    why: The setting has a database wide default and the function works fine in a query. The refusal is about the possibility of it changing, not about its current value.
```
```quiz
id: cd-q9
question: In MySQL the stop word table is a dynamic variable while the minimum word length and the ngram size report their source as compiled. What does that mean for someone who wants to change how text is indexed?
options:
  - text: The stop words can be changed and the index rebuilt, but the other two need a server restart as well as a rebuild of every full text index in the instance
    correct: true
    explain: A compiled variable cannot be set for a session at all, and the refusal is an error rather than a warning. Both of them are also instance wide rather than per index, which is the practical difference from a configuration that is named in each call, and it is why a MySQL schema usually lives with the defaults.
  - text: All three can be set per session, and the compiled source only describes where the default came from
    why: Setting the minimum word length for a session is refused outright with an error saying the variable is read only.
  - text: All three are read when the index is created, so a rebuild is enough for any of them
    why: A rebuild is enough for the stop word table. The other two cannot be given a new value without restarting the server.
  - text: The two compiled ones can be changed for a single index by naming them in the index definition
    why: There is no such clause. The parser is chosen per index, but these two are server wide.
```

```task
id: p-cd-catalogues
title: "The four catalogues and what a dictionary answers"
folder: /home/learner/lab/text-config
timeout: 300
setup: |
  mkdir -p /home/learner/lab/text-config
  cd /home/learner/lab/text-config
  rm -f catalogues.txt answers.txt mappings.txt stoplist.txt
goal: |
  Read what a configuration is made of, then ask the stock dictionaries the same
  kinds of question and work out the order the stop list and the stemmer happen in.

  1. `catalogues.txt` -- the counts in the four catalogues, the five templates with
     their lexize functions, the template and the options of two dictionaries, and
     the name of the parser
  2. `answers.txt` -- the three kinds of answer a dictionary gives, a stop word and
     its plural under one dictionary, and one French sentence under two
     configurations
  3. `mappings.txt` -- how many mappings the english configuration has and how many
     go to each of its two dictionaries, the same counts for the simple
     configuration, which kinds of token go to the simple dictionary, and one
     sentence under both
  4. `stoplist.txt` -- how many words the English stop list holds, its first five,
     whether the French one holds the word le, and how many stop word files there
     are
hints:
  - 'The four catalogues are pg_ts_parser, pg_ts_template, pg_ts_dict and pg_ts_config, and the mappings are in pg_ts_config_map.'
  - 'ts_lexize answers an array, an empty array or a null, and the three of them mean different things.'
  - 'ts_token_type names the kinds of token, so joining it to the mapping gives the alias beside the dictionary.'
  - 'The stop word files live under tsearch_data in the directory pg_config --sharedir reports.'
solution: |
  cd /home/learner/lab/text-config
  rm -f catalogues.txt answers.txt mappings.txt stoplist.txt
  psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_ts_parser) as parsers, (select count(*) from pg_ts_template) as templates, (select count(*) from pg_ts_dict) = (select count(*) from pg_ts_config) as one_dictionary_per_configuration" >> catalogues.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select tmplname, tmpllexize from pg_ts_template order by tmplname" >> catalogues.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select d.dictname, t.tmplname, coalesce(d.dictinitoption, 'no options') as options from pg_ts_dict d join pg_ts_template t on t.oid = d.dicttemplate where d.dictname in ('english_stem', 'simple') order by d.dictname" >> catalogues.txt 2>&1
  psql -w -d learner -q -tA -c "select prsname from pg_ts_parser" >> catalogues.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select ts_lexize('english_stem', 'running') as stemmed, ts_lexize('simple', 'Running') as simple, ts_lexize('simple', 'the') as simple_keeps_it, ts_lexize('english_stem', 'the') as snowball_drops_it" >> answers.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select ts_lexize('french_stem', 'le') as a_stop_word, ts_lexize('french_stem', 'les') as its_plural" >> answers.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select to_tsvector('french', 'Les chats dorment') as french, to_tsvector('english', 'Les chats dorment') as english" >> answers.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select count(*) as english_mappings, count(*) filter (where d.dictname = 'english_stem') as to_the_stemmer, count(*) filter (where d.dictname = 'simple') as to_simple from pg_ts_config_map m join pg_ts_config c on c.oid = m.mapcfg join pg_ts_dict d on d.oid = m.mapdict where c.cfgname = 'english'" >> mappings.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select count(*) as simple_mappings, count(distinct mapdict) as simple_dictionaries from pg_ts_config_map m join pg_ts_config c on c.oid = m.mapcfg where c.cfgname = 'simple'" >> mappings.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select t.alias, d.dictname from pg_ts_config_map m join pg_ts_config c on c.oid = m.mapcfg join pg_ts_dict d on d.oid = m.mapdict, ts_token_type('default') t where c.cfgname = 'english' and t.tokid = m.maptokentype and d.dictname = 'simple' order by t.alias" >> mappings.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select to_tsvector('english', 'The quick brown foxes') as english, to_tsvector('simple', 'The quick brown foxes') as simple" >> mappings.txt 2>&1
  wc -l < /usr/share/postgresql/18/tsearch_data/english.stop >> stoplist.txt 2>&1
  head -5 /usr/share/postgresql/18/tsearch_data/english.stop >> stoplist.txt 2>&1
  grep -c '^le$' /usr/share/postgresql/18/tsearch_data/french.stop >> stoplist.txt 2>&1
  ls /usr/share/postgresql/18/tsearch_data | grep -c stop >> stoplist.txt 2>&1
checks:
  - name: "the four catalogues"
    run: cd /home/learner/lab/text-config && test -s catalogues.txt && cat catalogues.txt
    expect: |
      1|5|t
      ispell|dispell_lexize
      simple|dsimple_lexize
      snowball|dsnowball_lexize
      synonym|dsynonym_lexize
      thesaurus|thesaurus_lexize
      english_stem|snowball|language = 'english', stopwords = 'english'
      simple|simple|no options
      default
  - name: "what a dictionary answers"
    run: cd /home/learner/lab/text-config && test -s answers.txt && cat answers.txt
    expect: |
      {run}|{running}|{the}|{}
      {}|{le}
      'chat':2 'dorment':3 'le':1|'chat':2 'dorment':3 'les':1
  - name: "the mappings of a configuration"
    run: cd /home/learner/lab/text-config && test -s mappings.txt && cat mappings.txt
    expect: |
      19|6|13
      19|1
      email|simple
      file|simple
      float|simple
      host|simple
      hword_numpart|simple
      int|simple
      numhword|simple
      numword|simple
      sfloat|simple
      uint|simple
      url|simple
      url_path|simple
      version|simple
      'brown':3 'fox':4 'quick':2|'brown':3 'foxes':4 'quick':2 'the':1
  - name: "the stop lists"
    run: cd /home/learner/lab/text-config && test -s stoplist.txt && cat stoplist.txt
    expect: |
      127
      i
      me
      my
      myself
      we
      1
      15
```

```task
id: p-cd-building
title: "Building a configuration and chaining dictionaries"
folder: /home/learner/lab/text-dicts
timeout: 300
setup: |
  mkdir -p /home/learner/lab/text-dicts
  cd /home/learner/lab/text-dicts
  rm -f config.txt mapping.txt chain.txt cleanup.txt
  psql -w -d learner -q -c "drop text search configuration if exists cd_cfg" > /dev/null 2>&1
  psql -w -d learner -q -c "drop text search dictionary if exists cd_syn" > /dev/null 2>&1
goal: |
  Copy a configuration, change one kind of token and drop another, then put a
  synonym dictionary in front of the stemmer and take the whole thing apart again.

  1. `config.txt` -- the configuration created from a copy, how many mappings came
     with it, and one sentence under it and under english
  2. `mapping.txt` -- the mapping for words altered to the simple dictionary with
     the sentence again, the mapping for an address dropped with the address both
     ways and what the debug function then says about it, and the same drop twice
     with and without the clause for a missing mapping
  3. `chain.txt` -- a synonym dictionary built from the sample file, what it answers
     for a word it has and a word it does not, a chain of two dictionaries for
     ASCII words, one sentence under it and under english, and which dictionary
     answered each token
  4. `cleanup.txt` -- the refusal to drop the dictionary while the configuration
     uses it, the two drops in the right order, and nothing of yours left in
     either catalogue
hints:
  - 'A configuration is created with the copy clause and changed one kind of token at a time with alter mapping.'
  - 'The server ships a synonym sample, so the synonyms option can name synonym_sample without writing a file.'
  - 'The debug function has a dictionary column, and it is empty for a kind of token with no mapping.'
  - 'The dependency refusal names the configuration in its detail line, so the configuration has to go first.'
solution: |
  cd /home/learner/lab/text-dicts
  rm -f config.txt mapping.txt chain.txt cleanup.txt
  psql -w -d learner -c "create text search configuration cd_cfg (copy = english)" >> config.txt 2>&1
  psql -w -d learner -q -tA -c "select count(*) as mappings_copied from pg_ts_config_map m join pg_ts_config c on c.oid = m.mapcfg where c.cfgname = 'cd_cfg'" >> config.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select to_tsvector('english', 'The quick brown foxes') as english, to_tsvector('cd_cfg', 'The quick brown foxes') as mine" >> config.txt 2>&1
  psql -w -d learner -c "alter text search configuration cd_cfg alter mapping for asciiword, word with simple" >> mapping.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select to_tsvector('english', 'The quick brown foxes') as english, to_tsvector('cd_cfg', 'The quick brown foxes') as mine" >> mapping.txt 2>&1
  psql -w -d learner -c "alter text search configuration cd_cfg drop mapping for email" >> mapping.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select to_tsvector('english', 'mail sales@example.com') as english, to_tsvector('cd_cfg', 'mail sales@example.com') as mine" >> mapping.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select alias, token, coalesce(dictionary::text, 'no dictionary') as dictionary from ts_debug('cd_cfg', 'sales@example.com') where alias = 'email'" >> mapping.txt 2>&1
  psql -w -d learner -c "alter text search configuration cd_cfg drop mapping for email" >> mapping.txt 2>&1
  psql -w -d learner -c "alter text search configuration cd_cfg drop mapping if exists for email" >> mapping.txt 2>&1
  psql -w -d learner -c "create text search dictionary cd_syn (template = synonym, synonyms = 'synonym_sample')" >> chain.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select ts_lexize('cd_syn', 'postgres') as a_synonym, coalesce(ts_lexize('cd_syn', 'fox')::text, 'null') as an_unknown_word" >> chain.txt 2>&1
  psql -w -d learner -c "alter text search configuration cd_cfg alter mapping for asciiword with cd_syn, english_stem" >> chain.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select to_tsvector('cd_cfg', 'postgres foxes the') as mine, to_tsvector('english', 'postgres foxes the') as english" >> chain.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select token, dictionary, lexemes from ts_debug('cd_cfg', 'postgres foxes') where alias = 'asciiword' order by token" >> chain.txt 2>&1
  psql -w -d learner -c "drop text search dictionary cd_syn" >> cleanup.txt 2>&1
  psql -w -d learner -c "drop text search configuration cd_cfg" >> cleanup.txt 2>&1
  psql -w -d learner -c "drop text search dictionary cd_syn" >> cleanup.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select (select count(*) from pg_ts_config where cfgname like 'cd_%') as configurations_left, (select count(*) from pg_ts_dict where dictname like 'cd_%') as dictionaries_left" >> cleanup.txt 2>&1
checks:
  - name: "a configuration from a copy"
    run: cd /home/learner/lab/text-dicts && test -s config.txt && cat config.txt
    expect: |
      CREATE TEXT SEARCH CONFIGURATION
      19
      'brown':3 'fox':4 'quick':2|'brown':3 'fox':4 'quick':2
  - name: "changing and dropping a mapping"
    run: cd /home/learner/lab/text-dicts && test -s mapping.txt && cat mapping.txt
    expect: |
      ALTER TEXT SEARCH CONFIGURATION
      'brown':3 'fox':4 'quick':2|'brown':3 'foxes':4 'quick':2 'the':1
      ALTER TEXT SEARCH CONFIGURATION
      'mail':1 'sales@example.com':2|'mail':1
      email|sales@example.com|no dictionary
      ERROR:  mapping for token type "email" does not exist
      NOTICE:  mapping for token type "email" does not exist, skipping
      ALTER TEXT SEARCH CONFIGURATION
  - name: "a chain of dictionaries"
    run: cd /home/learner/lab/text-dicts && test -s chain.txt && cat chain.txt
    expect: |
      CREATE TEXT SEARCH DICTIONARY
      {pgsql}|null
      ALTER TEXT SEARCH CONFIGURATION
      'fox':2 'pgsql':1|'fox':2 'postgr':1
      foxes|english_stem|{fox}
      postgres|cd_syn|{pgsql}
  - name: "what depends on what"
    run: cd /home/learner/lab/text-dicts && test -s cleanup.txt && cat cleanup.txt
    expect: |
      ERROR:  cannot drop text search dictionary cd_syn because other objects depend on it
      DETAIL:  text search configuration cd_cfg depends on text search dictionary cd_syn
      HINT:  Use DROP ... CASCADE to drop the dependent objects too.
      DROP TEXT SEARCH CONFIGURATION
      DROP TEXT SEARCH DICTIONARY
      0|0
```

```task
id: p-cd-tokenizers
title: "Naming the configuration, and the same choices in the other two engines"
folder: /home/learner/lab/text-tokenizers
timeout: 300
setup: |
  mkdir -p /home/learner/lab/text-tokenizers
  cd /home/learner/lab/text-tokenizers
  rm -f index.txt setting.txt mysql.txt sqlite.txt cd.db
  psql -w -d learner -q -c "drop table if exists cd_t1" > /dev/null 2>&1
  psql -w -d learner -q -c "create table cd_t1 (id int primary key, body text)" > /dev/null 2>&1
  psql -w -d learner -q -c "insert into cd_t1 values (1, 'the quick brown foxes'), (2, 'the lazy dog')" > /dev/null 2>&1
  mysql learner -e "drop table if exists cd_m1, cd_m2, cd_sw" > /dev/null 2>&1
goal: |
  Two documents are already in a table called cd_t1. Build an index over them and
  find out why the shortest spelling of the conversion function will not do, then
  make the same choices about stop words and tokenizers in the other two engines.

  1. `index.txt` -- the refusal for the one argument form, the index built with the
     configuration named, the definition the server stored, and the index and the
     table dropped again
  2. `setting.txt` -- the volatility of both forms of the conversion function, the
     setting the one argument form reads, one sentence both ways, and the same
     sentence again with the setting changed
  3. `mysql.txt` -- a full text index with the default stop words and what it finds,
     a stop word table of your own with an index built while it is in force and
     what that one finds, where the three variables come from, the refusal for a
     read only one, and nothing left behind
  4. `sqlite.txt` -- the same two documents under the default tokenizer and under
     the porter one with the terms each of them stored, a trigram table and what it
     finds that the default cannot, the plan for a pattern query in both, two
     tokenizers that disagree about a hyphen, and the file removed
hints:
  - 'The one argument form of the conversion function reads a setting, which is what makes it stable rather than immutable.'
  - 'In MySQL the stop word table needs a column called value, and the variable has to be set in the same session that creates the index.'
  - 'In SQLite the tokenizer is named in the declaration of the virtual table, and a vocabulary table shows the terms it stored.'
  - 'A trigram table can answer a pattern with a wildcard at both ends, which the query plan confirms.'
solution: |
  cd /home/learner/lab/text-tokenizers
  rm -f index.txt setting.txt mysql.txt sqlite.txt cd.db
  psql -w -d learner -c "create index cd_i1 on cd_t1 using gin (to_tsvector(body))" >> index.txt 2>&1
  psql -w -d learner -c "create index cd_i1 on cd_t1 using gin (to_tsvector('english', body))" >> index.txt 2>&1
  psql -w -d learner -q -tA -c "select indexdef from pg_indexes where indexname = 'cd_i1'" >> index.txt 2>&1
  psql -w -d learner -c "drop index cd_i1" >> index.txt 2>&1
  psql -w -d learner -c "drop table cd_t1" >> index.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select pronargs, provolatile from pg_proc where proname = 'to_tsvector' order by pronargs, provolatile" >> setting.txt 2>&1
  psql -w -d learner -q -tA -c "show default_text_search_config" >> setting.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "select to_tsvector('the foxes') as one_argument, to_tsvector('english', 'the foxes') as named" >> setting.txt 2>&1
  psql -w -d learner -q -tA -F '|' -c "set default_text_search_config = 'simple'" -c "select to_tsvector('the foxes') as one_argument, to_tsvector('english', 'the foxes') as named" >> setting.txt 2>&1
  psql -w -d learner -q -tA -c "show default_text_search_config" >> setting.txt 2>&1
  mysql learner -e "create table cd_m1 (id int primary key, body text, fulltext (body)) engine = innodb; insert into cd_m1 values (1, 'the quick brown fox'), (2, 'the lazy dog')" >> mysql.txt 2>&1
  mysql learner -e "select count(*) as rows_for_the from cd_m1 where match (body) against ('the'); select count(*) as rows_for_fox from cd_m1 where match (body) against ('fox')" >> mysql.txt 2>&1
  mysql learner -e "create table cd_sw (value varchar(30)) engine = innodb; insert into cd_sw values ('fox'), ('dog')" >> mysql.txt 2>&1
  mysql learner -e "set session innodb_ft_user_stopword_table = 'learner/cd_sw'; create table cd_m2 (id int primary key, body text, fulltext (body)) engine = innodb; insert into cd_m2 values (1, 'the quick brown fox'), (2, 'the lazy dog'); select count(*) as rows_for_fox from cd_m2 where match (body) against ('fox'); select count(*) as rows_for_quick from cd_m2 where match (body) against ('quick')" >> mysql.txt 2>&1
  mysql learner -e "select count(*) as rows_for_fox from cd_m1 where match (body) against ('fox')" >> mysql.txt 2>&1
  mysql learner -e "select variable_name, variable_source from performance_schema.variables_info where variable_name in ('innodb_ft_min_token_size', 'ngram_token_size', 'innodb_ft_user_stopword_table') order by variable_name" >> mysql.txt 2>&1
  mysql learner -e "set session innodb_ft_min_token_size = 2" >> mysql.txt 2>&1
  mysql learner -e "drop table cd_m1, cd_m2, cd_sw; select count(*) as tables_left from information_schema.tables where table_schema = 'learner' and table_name like 'cd_%'" >> mysql.txt 2>&1
  sqlite3 -table cd.db "create virtual table cd_s1 using fts5(body)" "create virtual table cd_s2 using fts5(body, tokenize = 'porter')" "insert into cd_s1 values ('the quick brown foxes'), ('the lazy dog')" "insert into cd_s2 select body from cd_s1" "select count(*) as default_for_fox from cd_s1 where cd_s1 match 'fox'" "select count(*) as porter_for_fox from cd_s2 where cd_s2 match 'fox'" >> sqlite.txt 2>&1
  sqlite3 -table cd.db "create virtual table cd_v1 using fts5vocab(cd_s1, row)" "create virtual table cd_v2 using fts5vocab(cd_s2, row)" "select term from cd_v1 where term like 'f%' or term like 'd%' order by term" "select term from cd_v2 where term like 'f%' or term like 'd%' order by term" >> sqlite.txt 2>&1
  sqlite3 -table cd.db "create virtual table cd_s3 using fts5(body, tokenize = 'trigram')" "insert into cd_s3 select body from cd_s1" "select count(*) as trigram_for_part from cd_s3 where cd_s3 match 'oxe'" "select count(*) as default_for_part from cd_s1 where cd_s1 match 'oxe'" >> sqlite.txt 2>&1
  sqlite3 cd.db "explain query plan select rowid from cd_s3 where body like '%oxe%'" >> sqlite.txt 2>&1
  sqlite3 cd.db "explain query plan select rowid from cd_s1 where body like '%oxe%'" >> sqlite.txt 2>&1
  sqlite3 -table cd.db "create virtual table cd_s4 using fts5(body, tokenize = 'unicode61 tokenchars ''-''')" "insert into cd_s4 values ('well-known and other')" "create virtual table cd_v4 using fts5vocab(cd_s4, row)" "select term from cd_v4 order by term" >> sqlite.txt 2>&1
  sqlite3 -table cd.db "create virtual table cd_s5 using fts5(body, tokenize = 'ascii')" "insert into cd_s5 values ('well-known and other')" "create virtual table cd_v5 using fts5vocab(cd_s5, row)" "select term from cd_v5 order by term" >> sqlite.txt 2>&1
  rm -f cd.db
  ls cd.db 2>&1 | sed 's/.*: //' >> sqlite.txt
checks:
  - name: "naming the configuration"
    run: cd /home/learner/lab/text-tokenizers && test -s index.txt && cat index.txt
    expect: |
      ERROR:  functions in index expression must be marked IMMUTABLE
      CREATE INDEX
      CREATE INDEX cd_i1 ON public.cd_t1 USING gin (to_tsvector('english'::regconfig, body))
      DROP INDEX
      DROP TABLE
  - name: "the setting and the volatility"
    run: cd /home/learner/lab/text-tokenizers && test -s setting.txt && cat setting.txt
    expect: |
      1|s
      1|s
      1|s
      2|i
      2|i
      2|i
      pg_catalog.english
      'fox':2|'fox':2
      'foxes':2 'the':1|'fox':2
      pg_catalog.english
  - name: "stop words in MySQL"
    run: cd /home/learner/lab/text-tokenizers && test -s mysql.txt && cat mysql.txt
    expect: |
      rows_for_the
      0
      rows_for_fox
      1
      rows_for_fox
      0
      rows_for_quick
      1
      rows_for_fox
      1
      variable_name	variable_source
      innodb_ft_min_token_size	COMPILED
      innodb_ft_user_stopword_table	DYNAMIC
      ngram_token_size	COMPILED
      ERROR 1238 (HY000) at line 1: Variable 'innodb_ft_min_token_size' is a read only variable
      tables_left
      0
  - name: "tokenizers in SQLite"
    run: cd /home/learner/lab/text-tokenizers && test -s sqlite.txt && cat sqlite.txt
    expect: |
      +-----------------+
      | default_for_fox |
      +-----------------+
      | 0               |
      +-----------------+
      +----------------+
      | porter_for_fox |
      +----------------+
      | 1              |
      +----------------+
      +-------+
      | term  |
      +-------+
      | dog   |
      | foxes |
      +-------+
      +------+
      | term |
      +------+
      | dog  |
      | fox  |
      +------+
      +------------------+
      | trigram_for_part |
      +------------------+
      | 1                |
      +------------------+
      +------------------+
      | default_for_part |
      +------------------+
      | 0                |
      +------------------+
      QUERY PLAN
      `--SCAN cd_s3 VIRTUAL TABLE INDEX 0:L0
      QUERY PLAN
      `--SCAN cd_s1 VIRTUAL TABLE INDEX 0:
      +------------+
      |    term    |
      +------------+
      | and        |
      | other      |
      | well-known |
      +------------+
      +-------+
      | term  |
      +-------+
      | and   |
      | known |
      | other |
      | well  |
      +-------+
      No such file or directory
```
