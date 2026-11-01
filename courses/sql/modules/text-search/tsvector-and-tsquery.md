---
id: tsvector-and-tsquery
title: "tsvector and tsquery"
summary: "The two types full text search is built on, how text becomes lexemes with positions and weights, and the four ways to write a query."
minutes: 45
objectives:
  - "Convert text to a tsvector and read its lexemes, positions and weights"
  - "Write a query with each of the four builders and know which one takes operators"
  - "Say what the match operator answers and what a phrase, a prefix and a weight add"
  - "Name the limits a tsvector has and what the other two engines do in its place"
---

A query that looks for a word with `like '%fox%'` finds the word inside other
words, misses the plural, cannot say which of two matches is the better one, and
reads every row of the table to find out. Full text search in Postgres replaces
all four of those with one idea, which is that the text and the question are both
converted into a normalised form before they are compared.

The normalised text is a `tsvector`, which is a sorted list of the words of a
document reduced to their stems, with the positions each stem appeared at. The
normalised question is a `tsquery`, which is a small boolean expression over
stems. One operator compares them and answers true or false. Everything else in
this module is about the pieces of those two types, the configuration that
decides what a stem is, the index that makes the comparison cheap, and the score
that puts the matches in order.

This lesson is the two types themselves. The lab is a handful of sentences and a
three row table, and the whole of it fits in a terminal, because the readings
that matter here are what the conversion produces rather than how fast it is.
The course MySQL server and a SQLite file at the end show what the same search
looks like in the two engines that do not have these types.

## The two types

Both of them are ordinary types in the catalogue, which means a column can hold
one, a function can return one, and a value of one can be written as a literal.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select typname, typlen, typcategory, typalign, typstorage from pg_type where typname in ('tsvector', 'tsquery') order by typname"
tsquery|-1|U|i|p
tsvector|-1|U|i|x
```

A length of minus one means a variable length value, and the category `U` is the
category for types that belong to no standard family, which is the same pair of
columns the two document types had in the module on [[json-and-documents]]. The
last column is the difference worth noticing. A `tsvector` has storage `x`, which
means it is compressible and can be pushed out of line when it is large, and a
`tsquery` has storage `p`, which means it is always stored as it is. That is the
right way round, since a document's vector can be long and a question is short.

## What a tsvector holds

The conversion function takes the name of a configuration and the text.

```console runnable
$ psql -w -d learner -tA -c "select to_tsvector('english', 'The quick brown foxes jumped over the lazy dogs')"
'brown':3 'dog':9 'fox':4 'jump':5 'lazi':8 'quick':2
```

Six lexemes came out of nine words. They are sorted, they are lower case, they
are stemmed, and each one carries the position it appeared at. The plural dogs
became `dog`, the plural foxes became `fox`, the past tense jumped became `jump`,
and lazy became `lazi`, which is not a word in any language and does not need to
be, because it is only ever compared against the stem of another word that went
through the same function.

The three words that are missing are the two the stemmer threw away as stop words
and the preposition. Running the same text through the configuration that does
nothing shows what was removed.

```console runnable
$ psql -w -d learner -tA -c "select to_tsvector('simple', 'The quick brown foxes jumped over the lazy dogs')"
'brown':3 'dogs':9 'foxes':4 'jumped':5 'lazy':8 'over':6 'quick':2 'the':1,7
```

Eight lexemes rather than six, none of them stemmed, and the article is there
twice with both of its positions. The two readings side by side are the whole of
what a configuration does, and the next lesson is about changing it.

The length function counts lexemes, not words.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select length(to_tsvector('english', 'The quick brown foxes jumped over the lazy dogs')) as english, length(to_tsvector('simple', 'The quick brown foxes jumped over the lazy dogs')) as simple"
6|8
```

The parts of a vector can be read as rows, which is the only way to see the
weights.

```console runnable
$ psql -w -d learner -c "select lexeme, positions, weights from unnest(to_tsvector('english', 'The quick brown foxes jumped over the lazy dogs')) order by lexeme"
 lexeme | positions | weights 
--------+-----------+---------
 brown  | {3}       | {D}
 dog    | {9}       | {D}
 fox    | {4}       | {D}
 jump   | {5}       | {D}
 lazi   | {8}       | {D}
 quick  | {2}       | {D}
(6 rows)
```

Each lexeme has an array of positions and an array of weights, one weight per
position, and the weight here is `D` for every one of them because `D` is the
default and nothing has set anything else. Weights are the subject of the section
after next.

The positions can be thrown away, which is what the stripping function does.

```console runnable
$ psql -w -d learner -tA -c "select strip(to_tsvector('english', 'The quick brown foxes jumped over the lazy dogs'))"
'brown' 'dog' 'fox' 'jump' 'lazi' 'quick'
```

The lexemes are the same and the positions are gone. That matters for two
reasons. A stripped vector is smaller, and a stripped vector cannot answer a
question about words being next to each other, which is proved at the end of the
section on asking the question.

A repeated word is one lexeme with several positions, so the length of a vector
is not the number of words in the document.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select length(to_tsvector('english', 'Cafe cafe CAFE')) as lexemes, (select count(*) from unnest(to_tsvector('english', 'Cafe cafe CAFE')) t, unnest(t.positions) p) as positions"
1|3
```

```console runnable
$ psql -w -d learner -tA -c "select to_tsvector('english', 'Cafe cafe CAFE')"
'cafe':1,2,3
```

One lexeme, three positions, and the three spellings of the word collapsed into
one because the configuration lower cases every token.

A vector is usually larger than the text it came from, and stripping gets some of
that back.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select pg_column_size(t) as text_bytes, pg_column_size(to_tsvector('english', t)) as tsvector_bytes, pg_column_size(strip(to_tsvector('english', t))) as stripped_bytes from (select 'The quick brown foxes jumped over the lazy dogs'::text as t) z"
51|84|56
```

Fifty one bytes of text became eighty four bytes of vector, and fifty six once
the positions were removed. The vector is bigger because it stores each lexeme
with its length and its positions, and it buys the search in exchange. That trade
is the reason the vector normally lives in its own column rather than being
computed for every query, which is the lesson on indexing.

## Writing one by hand

A vector can be written as a literal, which is useful for understanding the type
and almost never useful in a query.

```console runnable
$ psql -w -d learner -tA -c "select 'dog cat fish'::tsvector"
'cat' 'dog' 'fish'
```

The words were sorted on input, and with no positions written down there are
none. Positions are written after a colon.

```console runnable
$ psql -w -d learner -tA -c "select 'dog:3 cat:1 fish:2'::tsvector"
'cat':1 'dog':3 'fish':2
```

The words are still sorted, and each one kept the position it was given. Nothing
checks that the positions make sense, because the type has no idea what document
they came from.

## Stop words

A configuration can decide a word carries no information and drop it. Text made
of nothing but such words produces a vector with nothing in it.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select to_tsvector('english', 'the and or but') = ''::tsvector as is_empty, length(to_tsvector('english', 'the and or but')) as lexemes"
t|0
```

That is a vector, not a null, and it is equal to the empty vector. A column of
them is perfectly legal and matches nothing.

A dropped word still counts for the positions of the words around it.

```console runnable
$ psql -w -d learner -tA -c "select to_tsvector('english', 'the cat and the dog')"
'cat':2 'dog':5
```

The cat is at position two rather than one and the dog is at position five rather
than two, because the article was parsed, numbered and then discarded. That is
what makes a phrase search work across a stop word, and it is also why the
positions in a vector cannot be used to reconstruct the document.

## Weights

A weight is a letter from `A` to `D` attached to a position, and the only thing
the server does with it is let a query insist on it and let the ranking function
score it differently. Setting one is an operation on a whole vector.

```console runnable
$ psql -w -d learner -tA -c "select setweight(to_tsvector('english', 'quick brown fox'), 'A')"
'brown':2A 'fox':3A 'quick':1A
```

Every position is now `A`. The default `D` is not printed, and any other weight
is, which is why the first readings in this lesson had no letters in them.

A second argument limits the change to the lexemes listed.

```console runnable
$ psql -w -d learner -tA -c "select setweight(to_tsvector('english', 'quick brown fox'), 'B', '{quick}')"
'brown':2 'fox':3 'quick':1B
```

Only the word asked for changed, and the lexeme in the list has to be the lexeme
rather than the word, since `quick` happens to stem to itself and a word that did
not would not be found.

Every position of a lexeme takes the weight.

```console runnable
$ psql -w -d learner -tA -c "select setweight('cat:1,2,3'::tsvector, 'B')"
'cat':1B,2B,3B
```

The usual reason to set a weight is that a document has parts, and the parts are
joined with the concatenation operator.

```console runnable
$ psql -w -d learner -tA -c "select setweight(to_tsvector('english', 'title words'), 'A') || to_tsvector('english', 'body words')"
'bodi':3 'titl':1A 'word':2A,4
```

Two things happened there. The title keeps its `A` and the body is at the default,
which is the point of the exercise. And the positions of the right hand side were
shifted up by the length of the left hand side, so the word that appeared in both
parts has two positions with different weights. Concatenation is how a document
with a title and a body and a summary becomes one vector in which a query can
still tell which part a word came from.

The weights can be filtered, which keeps only the positions that carry one of the
letters asked for.

```console runnable
$ psql -w -d learner -tA -c "select ts_filter(setweight(to_tsvector('english', 'title here'), 'A') || to_tsvector('english', 'body words'), '{a}')"
'titl':1A
```

Concatenating the empty vector changes nothing, which makes the operator safe to
fold over a list of parts where some of them are missing.

```console runnable
$ psql -w -d learner -tA -c "select to_tsvector('english', 'one two') || ''::tsvector"
'one':1 'two':2
```

A weight cannot be set on a vector with no positions, because a weight belongs to
a position.

```console runnable
$ psql -w -d learner -tA -c "select setweight(strip(to_tsvector('english', 'cat dog')), 'A')"
'cat' 'dog'
```

No error and no change. Stripping a vector throws away the ability to weight it
as well as the ability to search a phrase in it.

## The four ways to write a query

A `tsquery` is a boolean expression, so the function that parses one does not
accept a plain sentence.

```console runnable
$ psql -w -d learner -tA -c "select to_tsquery('english', 'quick brown')"
ERROR:  syntax error in tsquery: "quick brown"
```

That error is the most common first surprise in the subject, and the fix is to
choose the builder that matches what the input is. There are four of them.

The first takes the operator language, which is `&` for and, `|` for or, `!` for
not, and angle brackets for a distance.

```console runnable
$ psql -w -d learner -tA -c "select to_tsquery('english', 'quick & brown')"
'quick' & 'brown'
```

The words were stemmed on the way in, exactly as the text was, which is the
reason a query and a document can be compared at all.

The second takes a plain sentence and joins the words with and.

```console runnable
$ psql -w -d learner -tA -c "select plainto_tsquery('english', 'The quick brown foxes')"
'quick' & 'brown' & 'fox'
```

It ignores anything that looks like an operator rather than failing on it.

```console runnable
$ psql -w -d learner -tA -c "select plainto_tsquery('english', 'quick | brown')"
'quick' & 'brown'
```

The or became an and, because the input is not the operator language and the bar
is just a character to be thrown away. That is a quiet wrong answer rather than an
error, and it is the reason to know which of the four builders a query is going
through.

The third takes a plain sentence and joins the words with the phrase operator.

```console runnable
$ psql -w -d learner -tA -c "select phraseto_tsquery('english', 'The quick brown foxes')"
'quick' <-> 'brown' <-> 'fox'
```

The fourth takes the syntax people type into a search box.

```console runnable
$ psql -w -d learner -tA -c "select websearch_to_tsquery('english', 'quick brown -lazy')"
'quick' & 'brown' & !'lazi'
```

```console runnable
$ psql -w -d learner -tA -c "select websearch_to_tsquery('english', 'quick or lazy')"
'quick' | 'lazi'
```

```console runnable
$ psql -w -d learner -tA -c "select websearch_to_tsquery('english', '\"quick brown\" fox')"
'quick' <-> 'brown' & 'fox'
```

A leading minus became a negation, the word or became the or operator, and a
quoted run of words became a phrase. This is the builder to put behind a text
input, and the other three are for queries the application writes itself.

A query is stemmed by the configuration it is given, so the same text produces
different queries under different configurations.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select to_tsquery('english', 'foxes') as a_stemmed_query, to_tsquery('simple', 'foxes') as an_unstemmed_query"
'fox'|'foxes'
```

Parentheses and the phrase operator nest in the way the printing suggests.

```console runnable
$ psql -w -d learner -tA -c "select to_tsquery('english', '(quick | lazy) & fox')"
( 'quick' | 'lazi' ) & 'fox'
```

```console runnable
$ psql -w -d learner -tA -c "select to_tsquery('english', 'quick <-> (brown | red)')"
'quick' <-> ( 'brown' | 'red' )
```

The size of a query can be read, which is one way to refuse an input that is too
broad before running it.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select numnode('fox'::tsquery) as one_lexeme, numnode('fox & dog'::tsquery) as two_and_an_operator, numnode(phraseto_tsquery('english', 'the quick brown fox')) as a_phrase"
1|3|5
```

The count is nodes rather than lexemes, so an and of two words is three and a
phrase of three words is five.

A query made entirely of stop words is a query with nothing in it, and the server
says so.

```console runnable
$ psql -w -d learner -tA -c "select querytree(to_tsquery('english', '!(the)'))" > /dev/null
NOTICE:  text-search query contains only stop words or doesn't contain lexemes, ignored
```

The notice is on the standard error stream, so a script that only reads the result
sees nothing wrong.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select length(querytree(to_tsquery('english', '!(the)'))) as query_length, querytree(to_tsquery('english', '!(the)')) is null as is_null" 2>/dev/null
0|f
```

The printed form of such a query is the empty string rather than a null, which
means a test for a null will not catch it and a test for the length will.

An operator with nothing to apply to is an error in both spellings.

```console runnable
$ psql -w -d learner -tA -c "select to_tsquery('english', 'cat &')"
ERROR:  no operand in tsquery: "cat &"
```

```console runnable
$ psql -w -d learner -tA -c "select 'cat &'::tsquery"
ERROR:  no operand in tsquery: "cat &"
LINE 1: select 'cat &'::tsquery
               ^
```

The second form names the position in the statement because the cast happens
while the statement is being parsed rather than inside a function call.

## Asking the question

One operator compares a vector and a query, and it answers a boolean.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select to_tsvector('english', 'The quick brown foxes jumped over the lazy dogs') @@ to_tsquery('english', 'quick & dog') as both_present, to_tsvector('english', 'The quick brown foxes jumped over the lazy dogs') @@ to_tsquery('english', 'cat | dog') as either_present"
t|t
```

An and and an or over a document, and both are true because the document has the
stems of quick and of dogs. There is nothing more to the operator than that, and
everything else in this section is a property of the query rather than of the
operator.

A phrase query is true only when the lexemes are adjacent.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select to_tsvector('english', 'the quick brown fox') @@ phraseto_tsquery('english', 'quick brown') as adjacent, to_tsvector('english', 'the quick brown fox') @@ phraseto_tsquery('english', 'quick fox') as not_adjacent"
t|f
```

Both words are in the document and only one of the two questions is true, which
is the difference between a search for words and a search for a phrase. This is
the part of the type that the positions pay for.

The distance can be any number, and it is the distance between positions rather
than a count of words between them.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select to_tsvector('english', 'the quick brown fox') @@ to_tsquery('english', 'quick <2> fox') as two_apart, to_tsvector('english', 'the quick brown fox') @@ to_tsquery('english', 'quick <-> fox') as right_after"
t|f
```

Quick is at position two and fox is at position four, so a distance of two matches
and the phrase operator, which means a distance of one, does not.

A distance of zero is allowed and means the same position, which only a document
that put two lexemes at one position can satisfy.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select to_tsquery('english', 'quick <0> quick') as zero_distance, to_tsvector('english', 'quick quick') @@ to_tsquery('english', 'quick <0> quick') as same_position"
'quick' <0> 'quick'|t
```

A query can end with a star, which matches every lexeme that starts with it.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select to_tsvector('simple', 'the runner runs') @@ to_tsquery('simple', 'run:*') as prefix_matches, to_tsvector('simple', 'the runner runs') @@ to_tsquery('simple', 'run') as whole_word_matches"
t|f
```

The unstemmed configuration is the honest way to show that, since under the
stemming configuration the whole word form would have matched too. A prefix is
the only kind of partial word a query can ask for, and there is no way to ask for
a suffix or for a word with something in the middle.

A query can insist on a weight.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select to_tsvector('english', 'cat dog') @@ to_tsquery('english', 'cat:A') as unweighted, setweight(to_tsvector('english', 'cat dog'), 'A') @@ to_tsquery('english', 'cat:A') as weighted"
f|t
```

The same document and the same query, false before the weight was set and true
after. That is how a search of titles only is written, and it works because the
weight travels with the position inside the vector.

The left hand side can be text, in which case the server converts it with the
default configuration.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select 'The quick brown foxes' @@ to_tsquery('english', 'fox') as text_on_the_left, current_setting('default_text_search_config') as configuration"
t|pg_catalog.english
```

That spelling is convenient for a one off question and wrong for a table, because
the conversion then happens for every row and no index can help. The setting it
uses is worth knowing about, and the module on [[localization]] is where the rest
of the per database text settings live.

The operator has a form with the arguments the other way round.

```console runnable
$ psql -w -d learner -tA -c "select to_tsquery('english', 'fox') @@ to_tsvector('english', 'The quick brown foxes')"
t
```

And here is the promised proof that stripping a vector costs the phrase.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select to_tsvector('english', 'the quick fox') @@ phraseto_tsquery('english', 'quick fox') as with_positions, strip(to_tsvector('english', 'the quick fox')) @@ phraseto_tsquery('english', 'quick fox') as stripped"
t|f
```

Both of those documents contain the two words next to each other. The one that
remembers where they were answers true and the one that does not answers false,
with no error and nothing to say why. A stripped vector is the right choice only
when nothing will ever ask a phrase of it.

## Looking at the parser

The conversion is two steps rather than one. A parser cuts the text into tokens
and says what kind each one is, and a dictionary turns each token into zero or
more lexemes. There is a function that shows both.

```console runnable
$ psql -w -d learner -c "select alias, token, dictionary, lexemes from ts_debug('english', 'The quick brown foxes')"
   alias   | token |  dictionary  | lexemes 
-----------+-------+--------------+---------
 asciiword | The   | english_stem | {}
 blank     |       |              | 
 asciiword | quick | english_stem | {quick}
 blank     |       |              | 
 asciiword | brown | english_stem | {brown}
 blank     |       |              | 
 asciiword | foxes | english_stem | {fox}
(7 rows)
```

The columns are the kind of token, the token itself, the dictionary it was given
to, and what came back. The article came back as an empty array, which is how a
stop word is reported, and the blank rows are the spaces, which are tokens with
no dictionary at all.

The parser knows more kinds of token than words.

```console runnable
$ psql -w -d learner -c "select alias, token, dictionary, lexemes from ts_debug('english', 'mail fox@example.org 3.14 well-known')"
      alias      |      token      |  dictionary  |      lexemes      
-----------------+-----------------+--------------+-------------------
 asciiword       | mail            | english_stem | {mail}
 blank           |                 |              | 
 email           | fox@example.org | simple       | {fox@example.org}
 blank           |                 |              | 
 float           | 3.14            | simple       | {3.14}
 blank           |                 |              | 
 asciihword      | well-known      | english_stem | {well-known}
 hword_asciipart | well            | english_stem | {well}
 blank           | -               |              | 
 hword_asciipart | known           | english_stem | {known}
(10 rows)
```

An address and a number were recognised as what they are and passed to the
simple dictionary, which leaves them alone, so a search for an address finds it
whole. The hyphenated word is the interesting one. It produced three rows, the
compound as one lexeme and then each part on its own, so the document holds all
three and a search for either half finds it.

The kinds of token are a list the parser publishes.

```console runnable
$ psql -w -d learner -c "select tokid, alias, description from ts_token_type('default') order by tokid limit 8"
 tokid |   alias   |       description        
-------+-----------+--------------------------
     1 | asciiword | Word, all ASCII
     2 | word      | Word, all letters
     3 | numword   | Word, letters and digits
     4 | email     | Email address
     5 | url       | URL
     6 | host      | Host
     7 | sfloat    | Scientific notation
     8 | version   | Version number
(8 rows)
```

```console runnable
$ psql -w -d learner -tA -c "select count(*) as token_types from ts_token_type('default')"
23
```

Twenty three kinds, of which the first eight are above, and the module on
[[extensions]] is where a parser that knows different ones would come from.

The parsing step can be run on its own.

```console runnable
$ psql -w -d learner -c "select tokid, token from ts_parse('default', 'The quick brown foxes')"
 tokid | token 
-------+-------
     1 | The
    12 |  
     1 | quick
    12 |  
     1 | brown
    12 |  
     1 | foxes
(7 rows)
```

The dictionary step can be run on its own too, which is the fastest way to find
out what a configuration will do to a word.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select ts_lexize('english_stem', 'foxes') as a_word, ts_lexize('english_stem', 'the') as a_stop_word"
{fox}|{}
```

A word came back as an array with its stem and a stop word came back as an empty
array. A word the dictionary does not recognise at all comes back as a null,
which is how a chain of dictionaries knows to try the next one, and that chain is
the next lesson.

## Conversions and comparisons

A vector can be turned into an array of its lexemes and back.

```console runnable
$ psql -w -d learner -tA -c "select tsvector_to_array(to_tsvector('english', 'The quick brown foxes'))"
{brown,fox,quick}
```

```console runnable
$ psql -w -d learner -tA -c "select array_to_tsvector('{quick,brown,fox}'::text[])"
'brown' 'fox' 'quick'
```

The round trip loses the positions and the weights, because an array of text has
nowhere to put them.

Queries can be compared for containment.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select 'fox'::tsquery @> 'fox & dog'::tsquery as single_contains_pair, 'fox & dog'::tsquery @> 'fox'::tsquery as pair_contains_single"
f|t
```

The pair contains the single and not the other way round, which is the reading to
expect once it is clear that containment here is about the expression tree rather
than about which documents match.

Two queries can be joined into a phrase.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select tsquery_phrase('fox'::tsquery, 'dog'::tsquery) as adjacent, tsquery_phrase('fox'::tsquery, 'dog'::tsquery, 3) as within_three"
'fox' <-> 'dog'|'fox' <3> 'dog'
```

That is the function form of the operator, and the three argument version is the
only way to build a distance other than one without writing the query as text.

Vectors compare as values, which means they can be sorted and used in a unique
constraint.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select 'dog cat'::tsvector = 'cat dog'::tsvector as order_does_not_matter, 'cat'::tsvector < 'dog'::tsvector as ordering_works"
t|t
```

Equality ignores the order the lexemes were written in, because the type sorts
them on input, and the ordering is a bytewise ordering of the lexemes rather than
anything about relevance.

## The limits

A null text gives a null vector and an empty text gives an empty vector.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select to_tsvector('english', null) is null as a_null_text, to_tsvector('english', '') = ''::tsvector as an_empty_text"
t|t
```

Those are two different things, and a column that holds both needs two tests.

A word longer than two thousand and forty seven characters is dropped with a
notice.

```console runnable
$ psql -w -d learner -tA -c "select length(to_tsvector('simple', repeat('x', 2100)))" > /dev/null
NOTICE:  word is too long to be indexed
DETAIL:  Words longer than 2047 characters are ignored.
```

```console runnable
$ psql -w -d learner -tA -c "select length(to_tsvector('simple', repeat('x', 2100))) as lexemes" 2>/dev/null
0
```

The notice goes to the standard error stream and the statement succeeds, so the
only sign in the result is that the vector is empty.

The positions are stored in a fixed number of bits, so there is a highest
position a lexeme can have.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select length(t) as lexemes, (select max(p) from unnest(t) u, unnest(u.positions) p) as highest_position from (select to_tsvector('simple', (select string_agg('w' || g, ' ') from generate_series(1, 20000) g)) as t) z"
20000|16383
```

Twenty thousand lexemes were stored and the highest position is sixteen thousand
three hundred and eighty three. Everything past that point is in the vector
without a position, which means a phrase search over a long document silently
stops working near the end of it. That is the strongest argument for splitting a
very large document into rows before indexing it.

Case folding happens before stemming, and a mixed case word that the stemmer
recognises is not the same lexeme as its lower case form.

```console runnable
$ psql -w -d learner -tA -c "select to_tsvector('english', 'PostgreSQL and postgres and PostgreSQL')"
'postgr':3 'postgresql':1,5
```

The product name appears twice and its lower case spelling once, and they are two
different lexemes because the stemmer treated one as a word to stem and the other
as a name to leave alone. A search has to go through the same function to find
either.

A token with punctuation in it can produce more lexemes than it looks like it
should.

```console runnable
$ psql -w -d learner -tA -c "select to_tsvector('simple', 'ISO-8859-1 and iso 8859')"
'-1':3 '-8859':2 '8859':6 'and':4 'iso':1,5
```

Four lexemes from one standard name, two of them starting with a hyphen, because
the parser read the parts as negative numbers. Nothing is wrong with that and
nothing in the output says it is surprising, which is why the parsing function
above is worth reaching for whenever a search for an exact string does not find
it.

A document can be a JSON value, in which case there is a function that takes the
kinds of value to index.

```console runnable
$ psql -w -d learner -tA -c "select json_to_tsvector('english', '{\"title\": \"Quick foxes\", \"body\": \"Lazy dogs\", \"n\": 7}'::json, '[\"string\"]')"
'dog':5 'fox':2 'lazi':4 'quick':1
```

The strings were indexed and the number was not, and the positions run across the
values in the order the document stores them. The second spelling takes the word
for everything.

```console runnable
$ psql -w -d learner -tA -c "select jsonb_to_tsvector('english', '{\"title\": \"Quick foxes\", \"n\": 7}'::jsonb, '\"all\"')"
'7':3 'fox':8 'n':1 'quick':7 'titl':5
```

The key names are in the vector too, which is almost never wanted and is easy to
produce by accident.

## Documents in a table

Everything so far has been one value at a time. A table with a vector column is
the shape every real use of this has.

```console runnable
$ psql -w -d learner -q -c "create table ts_docs (id int primary key, title text not null, body text not null, tsv tsvector)" -c "insert into ts_docs values (1, 'Quick foxes', 'The quick brown foxes jumped over the lazy dogs'), (2, 'Lazy dogs sleeping', 'Two dogs slept all day while the fox watched'), (3, 'Nothing to see', 'The the the and the but')" -c "update ts_docs set tsv = setweight(to_tsvector('english', title), 'A') || to_tsvector('english', body)" > /dev/null 2>&1
```

```console runnable
$ psql -w -d learner -c "select id, tsv from ts_docs order by id"
 id |                                      tsv                                      
----+-------------------------------------------------------------------------------
  1 | 'brown':5 'dog':11 'fox':2A,6 'jump':7 'lazi':10 'quick':1A,4
  2 | 'day':8 'dog':2A,5 'fox':11 'lazi':1A 'sleep':3A 'slept':6 'two':4 'watch':12
  3 | 'noth':1A 'see':3A
(3 rows)
```

The title was weighted and concatenated with the body, so each row's vector
carries both parts and remembers which was which. The third row is the one made
of stop words, and its vector holds only what its title contributed.

A search is then the operator in a where clause.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select id from ts_docs where tsv @@ to_tsquery('english', 'fox') order by id"
1
2
```

```console runnable
$ psql -w -d learner -tA -F '|' -c "select id from ts_docs where tsv @@ to_tsquery('english', 'foxes') order by id"
1
2
```

Two spellings of the same question, because both the document and the query go
through the stemmer, which is the whole point of the normalised form. No index
exists yet, so both of those read every row.

A phrase question over the table.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select id from ts_docs where tsv @@ phraseto_tsquery('english', 'lazy dogs') order by id"
1
2
```

Both rows match, which is worth checking against the data rather than assuming,
since the second row's title supplied the two adjacent lexemes.

A weighted question asks about the titles only.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select id from ts_docs where tsv @@ to_tsquery('english', 'dog:A') order by id"
2
```

One row, because only the second document has that stem in its title.

The lexemes of a whole column can be counted, which is how to find the words that
are too common in a corpus to be worth searching for.

```console runnable
$ psql -w -d learner -c "select word, ndoc, nentry from ts_stat('select tsv from ts_docs') order by nentry desc, word limit 5"
 word  | ndoc | nentry 
-------+------+--------
 dog   |    2 |      3
 fox   |    2 |      3
 lazi  |    2 |      2
 quick |    1 |      2
 brown |    1 |      1
(5 rows)
```

The two columns are the number of documents the word appears in and the total
number of times it appears. This function reads the whole table and is a tool for
looking at a corpus rather than part of a query.

The column costs what it costs.

```console runnable
$ psql -w -d learner -tA -F '|' -c "select sum(pg_column_size(title) + pg_column_size(body)) as text_bytes, sum(pg_column_size(tsv)) as tsvector_bytes from ts_docs"
163|223
```

A hundred and sixty three bytes of text and two hundred and twenty three of
vector over three rows, which is the same ratio the single sentence gave. A
vector column is not free and is smaller than the index that will go on it.

```console runnable
$ psql -w -d learner -tA -c "select count(*) as rows_left from ts_docs"
3
```

```console runnable
$ psql -w -d learner -q -c "drop table ts_docs" > /dev/null
```

## The same search in MySQL

MySQL has no vector type and no query type. It has an index kind, and the search
is written against the column.

```console runnable
$ mysql learner -e "create table ts_m1 (id int primary key, body text not null, fulltext ft (body)) engine = innodb; insert into ts_m1 values (1, 'The quick brown foxes jumped over the lazy dogs'), (2, 'Two dogs slept all day while the fox watched'), (3, 'The the the and the but'); select id from ts_m1 where match (body) against ('fox')"
id
2
```

The index is declared in the table and the search is a function call with its own
syntax rather than an operator on a converted value. The row that came back is the
one with the exact word.

```console runnable
$ mysql learner -e "select id as the_row_for_foxes from ts_m1 where match (body) against ('foxes')"
the_row_for_foxes
1
```

That is the reading that separates the two engines. The other document has the
plural, and searching for the singular does not find it and searching for the
plural does not find the first. There is no stemming here at all, so a search for
a word finds documents containing that word and nothing else.

The same expression used in the select list is a score rather than a boolean.

```console runnable
$ mysql learner -e "select id, round(match (body) against ('fox'), 4) as score from ts_m1 order by id"
id	score
1	0
2	0.2276
3	0
```

Zero means no match, and the ranking lesson later in this module is where the
Postgres equivalent is measured.

A second mode gives the operator language.

```console runnable
$ mysql learner -e "select id from ts_m1 where match (body) against ('+fox -dog' in boolean mode)"
id
2
```

```console runnable
$ mysql learner -e "select id from ts_m1 where match (body) against ('\"quick brown\"' in boolean mode)"
id
1
```

```console runnable
$ mysql learner -e "select id from ts_m1 where match (body) against ('fox*' in boolean mode)"
id
1
2
```

A plus and a minus for required and forbidden, double quotes for a phrase, and a
star for a prefix, which covers the same ground as the operator query and the
phrase query and the prefix query in Postgres, with the difference that it is
parsed from a string by the server at every execution.

Stop words exist here too and are a fixed list rather than a dictionary.

```console runnable
$ mysql learner -e "select count(*) as rows_for_the from ts_m1 where match (body) against ('the'); select @@innodb_ft_min_token_size as min_token_size; select count(*) as default_stop_words from information_schema.innodb_ft_default_stopword"
rows_for_the
0
min_token_size
3
default_stop_words
36
```

```console runnable
$ mysql learner -e "select value from information_schema.innodb_ft_default_stopword order by value limit 5"
value
a
about
an
are
as
```

A word has to be at least three characters to be indexed at all, and thirty six
words are dropped by default. Both of those are server settings rather than
properties of the column, so changing them means rebuilding every full text index
in the instance, which is the practical difference from a configuration that is
named in each call.

The plan says which index was used.

```console runnable
$ mysql learner -e "explain select id from ts_m1 where match (body) against ('fox')" | cut -f4,5,6
partitions	type	possible_keys
NULL	fulltext	ft
```

```console runnable
$ mysql learner -e "drop table ts_m1; select count(*) as tables_left from information_schema.tables where table_schema = 'learner' and table_name like 'ts#_%' escape '#'"
tables_left
0
```

## The same search in SQLite

SQLite has no full text type either, and what it has is a whole table
implementation, which means the searchable copy of the text is a table of its own.

```console runnable
$ sqlite3 -table ts.db "select count(*) as fts5_present from pragma_compile_options where compile_options = 'ENABLE_FTS5'"
+--------------+
| fts5_present |
+--------------+
| 1            |
+--------------+
```

```console runnable
$ sqlite3 -table ts.db "create virtual table ts_s1 using fts5(body)" "insert into ts_s1 values ('The quick brown foxes jumped over the lazy dogs'), ('Two dogs slept all day while the fox watched'), ('The the the and the but')" "select rowid from ts_s1 where ts_s1 match 'fox'"
+-------+
| rowid |
+-------+
| 2     |
+-------+
```

The table holds the documents and the index at once, and the match operator takes
the table name on the left rather than a column. The same single word found the
same single document, because the default tokenizer does not stem either.

```console runnable
$ sqlite3 -table ts.db "select rowid as the_row_for_foxes from ts_s1 where ts_s1 match 'foxes'" "select rowid from ts_s1 where ts_s1 match 'fox*'"
+-------------------+
| the_row_for_foxes |
+-------------------+
| 1                 |
+-------------------+
+-------+
| rowid |
+-------+
| 1     |
| 2     |
+-------+
```

```console runnable
$ sqlite3 -table ts.db "select rowid, round(bm25(ts_s1), 4) as score from ts_s1 where ts_s1 match 'fox' order by rowid"
+-------+--------+
| rowid | score  |
+-------+--------+
| 2     | -0.486 |
+-------+--------+
```

The score is negative and a better match is more negative, which is the opposite
sign to every other engine and is the kind of detail that makes a score worth
reading rather than guessing at.

There is an operator for words being near each other, and it is a function rather
than an infix word.

```console runnable
$ sqlite3 -table ts.db "select rowid from ts_s1 where ts_s1 match 'NEAR(quick brown, 2)'" "select count(*) as infix_spelling from ts_s1 where ts_s1 match 'quick NEAR brown'"
+-------+
| rowid |
+-------+
| 1     |
+-------+
+----------------+
| infix_spelling |
+----------------+
| 0              |
+----------------+
```

The first spelling found the document and the second found nothing, because the
word in the middle was read as a third search term. Nothing in that result says
the query was misunderstood.

There are no stop words at all.

```console runnable
$ sqlite3 -table ts.db "select count(*) as rows_for_the from ts_s1 where ts_s1 match 'the'"
+--------------+
| rows_for_the |
+--------------+
| 3            |
+--------------+
```

Every document matched the article, which is correct for an engine that indexes
what it is given, and is why a search box in front of this needs to drop the
common words itself.

Stemming is available as a tokenizer chosen when the table is made.

```console runnable
$ sqlite3 -table ts.db "create virtual table ts_s2 using fts5(body, tokenize = 'porter unicode61')" "insert into ts_s2 select body from ts_s1" "select rowid from ts_s2 where ts_s2 match 'foxes'"
+-------+
| rowid |
+-------+
| 1     |
| 2     |
+-------+
```

The same three documents in a table with the stemming tokenizer, and now the
plural finds both. That is one declaration at creation time and it applies to
everything in the table forever, which is the whole of the configurability here.

The terms of the index can be read, which is the closest thing to the vector of a
document.

```console runnable
$ sqlite3 -table ts.db "create virtual table ts_v1 using fts5vocab(ts_s1, instance)" "select term, offset from ts_v1 where doc = 1 and term in ('the', 'quick', 'foxes') order by offset limit 4"
+-------+--------+
| term  | offset |
+-------+--------+
| the   | 0      |
| quick | 1      |
| foxes | 3      |
| the   | 6      |
+-------+--------+
```

```console runnable
$ sqlite3 -table ts.db "create virtual table ts_v2 using fts5vocab(ts_s1, row)" "select term, doc, cnt from ts_v2 order by cnt desc, term limit 4"
+------+-----+-----+
| term | doc | cnt |
+------+-----+-----+
| the  | 3   | 7   |
| dogs | 2   | 2   |
| all  | 1   | 1   |
| and  | 1   | 1   |
+------+-----+-----+
```

The first of those is one row per occurrence with its position, which is the
information the positions in a vector hold, and the second is one row per term
with the number of documents and the number of occurrences, which is what the
corpus statistics function gave in Postgres. The module on [[other-engines]] has
more on what each engine calls the pieces of this.

## Clearing up

Both of the tables are already gone and the database file is removed with the
rest of the SQLite work.

```console runnable
$ rm -f ts.db
```

```console runnable
$ psql -w -d learner -tA -c "select count(*) as postgres_tables_left from pg_class where relname like 'ts#_%' escape '#' and relnamespace = 'public'::regnamespace"
0
```

## What to remember

A tsvector is a sorted list of stems with their positions and weights, and a
tsquery is a boolean expression over stems. One operator compares them. The whole
of full text search in Postgres is those three things plus a configuration that
decides what a stem is and an index that makes the comparison cheap.

The conversion function takes the configuration by name and the configuration
decides everything. The same sentence gives six lexemes under the stemming
configuration and eight unstemmed ones under the configuration that does nothing.
Both the document and the query must go through the same one, which is why a
search for a plural finds the singular.

The length of a vector is the number of lexemes, not the number of words. A
repeated word is one lexeme with several positions, and a stop word is no lexeme
at all while still consuming a position, which is what lets a phrase search work
across one.

Stripping a vector removes the positions, which makes it smaller and makes every
phrase query against it false. There is no error and no warning, so a stripped
column is a decision that no question will ever ask about adjacency.

A weight is a letter attached to a position, set on a whole vector or on named
lexemes, and the concatenation operator shifts the right hand side's positions up
so that a document built from a weighted title and an unweighted body can still be
asked about one part.

There are four query builders. One takes the operator language and fails on a
plain sentence, one joins the words of a sentence with and and silently throws
away anything that looks like an operator, one joins them into a phrase, and one
parses what a person types into a search box. Choosing the wrong one is a quiet
wrong answer rather than an error.

A query of nothing but stop words is not an error. It prints as the empty string,
it raises a notice on the standard error stream, and it matches nothing, so a test
for a null will not catch it.

A phrase query needs the positions and a distance is a distance between positions
rather than a count of the words between them. A prefix query is the only partial
word the language has, and a weighted query is how a search of titles only is
written.

The parser and the dictionaries can both be run on their own, which is the way to
find out why a search does not find something. The parser knows twenty three kinds
of token, it recognises addresses and numbers and versions, and it turns a
hyphenated word into the compound plus each of its parts.

A vector has limits worth knowing before a long document goes into one. A word
over two thousand and forty seven characters is dropped with a notice, and no
position above sixteen thousand three hundred and eighty three is recorded at all,
so phrase search quietly stops working near the end of a very long document.

A vector is larger than the text it came from, by about two thirds for ordinary
prose. That is the price of the search and the reason the vector lives in its own
column rather than being computed per query.

MySQL and SQLite both do this without a vector type and without stemming by
default. In MySQL the index is declared on the column and the query is a function
call with a mode, the minimum word length and the stop word list are server
settings, and nothing is stemmed. In SQLite the searchable copy is a virtual table
of its own, the stemming tokenizer is chosen when that table is created, there are
no stop words, and the score is negative with a better match being more negative.
```quiz
id: tv-q1
question: A query passes the string quick brown to to_tsquery and the server answers with a syntax error in tsquery. What is wrong and which function should the string have gone to?
options:
  - text: Nothing is wrong with the string, but to_tsquery parses the operator language, so a plain sentence needs plainto_tsquery or websearch_to_tsquery instead
    correct: true
    explain: to_tsquery expects an expression, which means the words have to be joined by an operator such as the ampersand. Two bare words with a space between them are not an expression. There are four builders and three of them take plain text, so the fix is choosing the one that matches the input rather than escaping anything.
  - text: The words have to be quoted individually before to_tsquery will accept them
    why: Quoting does not help. The function wants an operator between the words, and no amount of quoting supplies one.
  - text: The configuration name is missing, and with it the string would parse
    why: The configuration was given as the first argument in the error shown. The problem is the shape of the second argument.
  - text: Both words are stop words under the english configuration, so the query is empty
    why: A query of only stop words produces a notice and an empty query rather than a syntax error, and neither of these words is a stop word.
```
```quiz
id: tv-q2
question: A document is the text Cafe cafe CAFE. The length function on its tsvector answers one while counting the positions of every lexeme answers three. Why do the two numbers disagree?
options:
  - text: The length is the number of distinct lexemes, and one lexeme can carry several positions
    correct: true
    explain: Case folding happens before the lexeme is stored, so the three spellings became the single lexeme cafe with positions one, two and three. The length of a tsvector is never the number of words in the document, which matters as soon as somebody tries to use it as a word count.
  - text: Two of the three words were dropped as stop words
    why: Nothing was dropped. The printed vector shows the lexeme with all three positions.
  - text: The length function counts only the positions that carry a weight other than the default
    why: The length function does not look at weights at all. Every position here carries the default weight.
  - text: The upper case spelling was stored as a separate lexeme and the length counts only the first
    why: The printed vector has one lexeme. Case folding collapsed all three spellings into it.
```
```quiz
id: tv-q3
question: A table stores a stripped tsvector to save space. Every phrase query against that column now answers false, with no error and no warning. What happened?
options:
  - text: Stripping removes the positions, and a phrase query is a question about positions
    correct: true
    explain: The proof in the lesson is one document written twice. The vector with positions answers true to the phrase and the stripped one answers false, because there is nothing left in it to say which lexeme came first. Stripping is the right choice only when nothing will ever ask about adjacency, and the cost of getting it wrong is a query that quietly returns no rows.
  - text: Stripping also removes the lexemes that appear only once
    why: Every lexeme survives stripping. The printed stripped vector in the lesson has the same six lexemes as the one it came from.
  - text: A stripped vector can only be compared with a stripped query, and there is no such thing
    why: The comparison works. The and and the or queries against a stripped vector answer normally.
  - text: The phrase builder raises on a stripped vector and the false is the error being swallowed
    why: No error is raised anywhere. The operator simply finds no adjacency to satisfy.
```
```quiz
id: tv-q4
question: An application passes the string quick | brown to plainto_tsquery, intending an or. The query comes back as quick and brown. What should it have used?
options:
  - text: to_tsquery, which parses the operator language, or websearch_to_tsquery, which reads the word or
    correct: true
    explain: plainto_tsquery treats everything that is not a word as punctuation and joins what is left with and, so the bar was thrown away rather than rejected. That is a wrong answer with no error attached to it, which makes the choice of builder worth knowing for every query an application sends.
  - text: plainto_tsquery with the operator escaped as two bars
    why: plainto_tsquery has no operators at all, so there is nothing an escape could reach.
  - text: phraseto_tsquery, which keeps the order of the words
    why: That joins the words with the phrase operator, which is stricter still rather than an or.
  - text: plainto_tsquery is correct and the or was applied, it is only printed as an ampersand
    why: The printed query is the query. An ampersand is an and.
```
```quiz
id: tv-q5
question: The text the cat and the dog becomes a vector in which cat is at position two and dog at position five, although only two lexemes were stored. Why are the positions not one and two?
options:
  - text: The stop words were parsed and numbered before being discarded, so they used up their positions
    correct: true
    explain: The parser cuts the text into tokens and numbers them, and the dictionary then returns nothing for the stop words. The numbers that were spent are not reclaimed. That is what lets a phrase search span a stop word, and it is also why the positions in a vector cannot be used to rebuild the document.
  - text: Positions start at two because position one is reserved for the document itself
    why: Positions start at one. The first reading in the lesson has a lexeme at position two because the article took position one.
  - text: The two lexemes were stored in alphabetical order and the positions follow that order
    why: The lexemes are stored sorted, but each one keeps the position it appeared at. Sorting does not renumber anything.
  - text: Something set the positions by hand when the vector was built
    why: The vector came straight out of to_tsvector, which numbers the tokens the parser produced.
```
```quiz
id: tv-q6
question: A title is converted and weighted A, then concatenated with the converted body. A word that appears in both parts comes out with two positions, one of them weighted. What does the concatenation operator do to the right hand side?
options:
  - text: It shifts every position of the right hand side up by the length of the left hand side, and each position keeps its own weight
    correct: true
    explain: The reading in the lesson is a title of two words concatenated with a body of two, giving a shared word at position two with weight A and position four with the default. That is how a document made of several parts becomes one vector in which a query can still insist on a part, and it is the reason the parts have to be concatenated rather than converted together.
  - text: It renumbers both sides from one, so the positions no longer mean anything
    why: Only the right hand side moves. The left hand side keeps the positions it had.
  - text: It drops the weights of the right hand side so that the result has one weight throughout
    why: Both sides keep their weights. The printed result has one weighted position and one at the default.
  - text: It merges equal lexemes into one position, which is why there is no duplicate
    why: There is a duplicate. The shared word has two positions in the result.
```
```quiz
id: tv-q7
question: A very long document is stored as a single tsvector. Phrase searches work for words near the start and silently fail for words near the end. What is the cause?
options:
  - text: No position above sixteen thousand three hundred and eighty three is recorded, so the later lexemes are in the vector without positions
    correct: true
    explain: The measurement in the lesson stores twenty thousand lexemes and finds the highest position is sixteen thousand three hundred and eighty three. The lexemes past that point are still there and still match a word query, which is exactly what makes the failure quiet. A document long enough to reach that limit belongs in several rows.
  - text: The vector was truncated at one megabyte and the end of the document is missing
    why: There is a size limit on a vector, but the measurement here kept all twenty thousand lexemes. The positions are what ran out.
  - text: The later words were dropped as too long to be indexed
    why: That limit is two thousand and forty seven characters for a single word and it raises a notice. These were ordinary short words.
  - text: Phrase search only looks at the first few positions of a vector for speed
    why: The operator examines every position it is given. The positions at the end of this document were never recorded.
```
```quiz
id: tv-q8
question: An application builds a query from user input and the user types only the word the. The query matches nothing and the application logs no problem. What did the server actually produce?
options:
  - text: An empty query, which prints as the empty string and is not null, with a notice on the standard error stream
    correct: true
    explain: The reading in the lesson shows the notice about a query containing only stop words, and then a length of zero with the null test answering false. A test for a null will not catch this and a test for the length will, which is the check to put in front of a search box unless an empty result for a common word is acceptable.
  - text: A null query, which the operator then treated as unknown
    why: The null test on the printed query answered false. The value is the empty string.
  - text: A query for the lexeme the, which simply appears in no document
    why: The english configuration drops that word, so there is no lexeme to look for. The notice says so.
  - text: An error, which the application swallowed
    why: The statement succeeded. What it raised was a notice, which goes to a different stream and does not fail anything.
```
```quiz
id: tv-q9
question: The same three documents are loaded into Postgres, MySQL and SQLite. A search for fox finds two documents in Postgres and one in each of the other two, and a search for foxes finds the same two in Postgres and the other single document in MySQL. What explains the difference?
options:
  - text: Postgres stems both the document and the query, while MySQL and the default SQLite tokenizer index the words as written
    correct: true
    explain: In Postgres both foxes and fox become the lexeme fox, so either spelling finds both documents. In the other two engines the singular finds only the document that contains the singular and the plural only the document that contains the plural. SQLite can be told to stem with a tokenizer named when the table is created, and MySQL has no stemming at all, which is the single most important difference between the three.
  - text: The two other engines dropped the plural as a stop word
    why: MySQL has thirty six stop words and none of them is a noun, and the default SQLite tokenizer has no stop words at all.
  - text: The Postgres search used a prefix query and the others did not
    why: No star appears in any of those searches. The queries are plain words.
  - text: The other two engines need an index rebuild before a new word is searchable
    why: Both indexes were current. The documents were inserted before the searches ran.
```

```task
id: p-tv-vectors
title: "A vector, its weights, and the four query builders"
folder: /home/learner/lab/text-vectors
timeout: 300
setup: |
  mkdir -p /home/learner/lab/text-vectors
  cd /home/learner/lab/text-vectors
  rm -f lexemes.txt weights.txt queries.txt matching.txt
goal: |
  Convert one sentence under both configurations and read every part of what
  comes out, then weight a document that has two parts, then write the same
  question with each of the four builders and ask it.

  1. `lexemes.txt` -- the sentence under both configurations, the two lengths, the
     parts as rows, the stripped form, a repeated word with its positions, and what
     the text and the vector and the stripped vector cost
  2. `weights.txt` -- a weight on a whole vector and on one lexeme, a weighted title
     concatenated with a body, the filter, the empty vector, a weight on a stripped
     vector, and the positions a stop word used up
  3. `queries.txt` -- the refusal from the operator builder, the same query written
     properly, the plain builder with an operator in its input, the phrase builder,
     two web searches, the node counts, the stop word query both ways, and the
     operator with nothing to apply to
  4. `matching.txt` -- the and and the or, a phrase and a pair that is not one, a
     distance of two, a prefix, a weighted query before and after the weight is set,
     a stripped vector against a phrase, and text on the left
hints:
  - 'The operator builder wants an expression, and three of the four builders take plain text.'
  - 'Concatenation shifts the positions of the right hand side up by the length of the left.'
  - 'The notice from a stop word query is on the standard error stream, so the two readings need different redirections.'
  - 'A distance is the distance between positions, not the number of words in between.'
solution: |
  cd /home/learner/lab/text-vectors
  rm -f lexemes.txt weights.txt queries.txt matching.txt
  psql -w -d learner -tA -c "select to_tsvector('english', 'The quick brown foxes jumped over the lazy dogs')" >> lexemes.txt 2>&1
  psql -w -d learner -tA -c "select to_tsvector('simple', 'The quick brown foxes jumped over the lazy dogs')" >> lexemes.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select length(to_tsvector('english', 'The quick brown foxes jumped over the lazy dogs')) as english, length(to_tsvector('simple', 'The quick brown foxes jumped over the lazy dogs')) as simple" >> lexemes.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select lexeme, positions, weights from unnest(to_tsvector('english', 'The quick brown foxes jumped over the lazy dogs')) order by lexeme" >> lexemes.txt 2>&1
  psql -w -d learner -tA -c "select strip(to_tsvector('english', 'The quick brown foxes jumped over the lazy dogs'))" >> lexemes.txt 2>&1
  psql -w -d learner -tA -c "select to_tsvector('english', 'Cafe cafe CAFE')" >> lexemes.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select length(to_tsvector('english', 'Cafe cafe CAFE')) as lexemes, (select count(*) from unnest(to_tsvector('english', 'Cafe cafe CAFE')) t, unnest(t.positions) p) as positions" >> lexemes.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select pg_column_size(t) as text_bytes, pg_column_size(to_tsvector('english', t)) as tsvector_bytes, pg_column_size(strip(to_tsvector('english', t))) as stripped_bytes from (select 'The quick brown foxes jumped over the lazy dogs'::text as t) z" >> lexemes.txt 2>&1
  psql -w -d learner -tA -c "select setweight(to_tsvector('english', 'quick brown fox'), 'A')" >> weights.txt 2>&1
  psql -w -d learner -tA -c "select setweight(to_tsvector('english', 'quick brown fox'), 'B', '{quick}')" >> weights.txt 2>&1
  psql -w -d learner -tA -c "select setweight(to_tsvector('english', 'title words'), 'A') || to_tsvector('english', 'body words')" >> weights.txt 2>&1
  psql -w -d learner -tA -c "select ts_filter(setweight(to_tsvector('english', 'title here'), 'A') || to_tsvector('english', 'body words'), '{a}')" >> weights.txt 2>&1
  psql -w -d learner -tA -c "select to_tsvector('english', 'one two') || ''::tsvector" >> weights.txt 2>&1
  psql -w -d learner -tA -c "select setweight(strip(to_tsvector('english', 'cat dog')), 'A')" >> weights.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select to_tsvector('english', 'the and or but') = ''::tsvector as is_empty, to_tsvector('english', 'the cat and the dog') as positions_kept" >> weights.txt 2>&1
  psql -w -d learner -tA -c "select to_tsquery('english', 'quick brown')" >> queries.txt 2>&1
  psql -w -d learner -tA -c "select to_tsquery('english', 'quick & brown')" >> queries.txt 2>&1
  psql -w -d learner -tA -c "select plainto_tsquery('english', 'The quick brown foxes')" >> queries.txt 2>&1
  psql -w -d learner -tA -c "select plainto_tsquery('english', 'quick | brown')" >> queries.txt 2>&1
  psql -w -d learner -tA -c "select phraseto_tsquery('english', 'The quick brown foxes')" >> queries.txt 2>&1
  psql -w -d learner -tA -c "select websearch_to_tsquery('english', 'quick brown -lazy')" >> queries.txt 2>&1
  psql -w -d learner -tA -c "select websearch_to_tsquery('english', '\"quick brown\" fox')" >> queries.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select numnode('fox & dog'::tsquery) as two_and_an_operator, numnode(phraseto_tsquery('english', 'the quick brown fox')) as a_phrase" >> queries.txt 2>&1
  psql -w -d learner -tA -c "select querytree(to_tsquery('english', '!(the)'))" > /dev/null 2>> queries.txt
  psql -w -d learner -tA -F '|' -c "select length(querytree(to_tsquery('english', '!(the)'))) as query_length, querytree(to_tsquery('english', '!(the)')) is null as is_null" >> queries.txt 2>/dev/null
  psql -w -d learner -tA -c "select to_tsquery('english', 'cat &')" >> queries.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select to_tsvector('english', 'The quick brown foxes jumped over the lazy dogs') @@ to_tsquery('english', 'quick & dog') as both_present, to_tsvector('english', 'The quick brown foxes jumped over the lazy dogs') @@ to_tsquery('english', 'cat | dog') as either_present" >> matching.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select to_tsvector('english', 'the quick brown fox') @@ phraseto_tsquery('english', 'quick brown') as adjacent, to_tsvector('english', 'the quick brown fox') @@ phraseto_tsquery('english', 'quick fox') as not_adjacent" >> matching.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select to_tsvector('english', 'the quick brown fox') @@ to_tsquery('english', 'quick <2> fox') as two_apart, to_tsvector('english', 'the quick brown fox') @@ to_tsquery('english', 'quick <-> fox') as right_after" >> matching.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select to_tsvector('simple', 'the runner runs') @@ to_tsquery('simple', 'run:*') as prefix_matches, to_tsvector('simple', 'the runner runs') @@ to_tsquery('simple', 'run') as whole_word_matches" >> matching.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select to_tsvector('english', 'cat dog') @@ to_tsquery('english', 'cat:A') as unweighted, setweight(to_tsvector('english', 'cat dog'), 'A') @@ to_tsquery('english', 'cat:A') as weighted" >> matching.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select to_tsvector('english', 'the quick fox') @@ phraseto_tsquery('english', 'quick fox') as with_positions, strip(to_tsvector('english', 'the quick fox')) @@ phraseto_tsquery('english', 'quick fox') as stripped" >> matching.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select 'The quick brown foxes' @@ to_tsquery('english', 'fox') as text_on_the_left, current_setting('default_text_search_config') as configuration" >> matching.txt 2>&1
checks:
  - name: "what a vector holds"
    run: cd /home/learner/lab/text-vectors && test -s lexemes.txt && cat lexemes.txt
    expect: |
      'brown':3 'dog':9 'fox':4 'jump':5 'lazi':8 'quick':2
      'brown':3 'dogs':9 'foxes':4 'jumped':5 'lazy':8 'over':6 'quick':2 'the':1,7
      6|8
      brown|{3}|{D}
      dog|{9}|{D}
      fox|{4}|{D}
      jump|{5}|{D}
      lazi|{8}|{D}
      quick|{2}|{D}
      'brown' 'dog' 'fox' 'jump' 'lazi' 'quick'
      'cafe':1,2,3
      1|3
      51|84|56
  - name: "weights and concatenation"
    run: cd /home/learner/lab/text-vectors && test -s weights.txt && cat weights.txt
    expect: |
      'brown':2A 'fox':3A 'quick':1A
      'brown':2 'fox':3 'quick':1B
      'bodi':3 'titl':1A 'word':2A,4
      'titl':1A
      'one':1 'two':2
      'cat' 'dog'
      t|'cat':2 'dog':5
  - name: "the four query builders"
    run: cd /home/learner/lab/text-vectors && test -s queries.txt && cat queries.txt
    expect: |
      ERROR:  syntax error in tsquery: "quick brown"
      'quick' & 'brown'
      'quick' & 'brown' & 'fox'
      'quick' & 'brown'
      'quick' <-> 'brown' <-> 'fox'
      'quick' & 'brown' & !'lazi'
      'quick' <-> 'brown' & 'fox'
      3|5
      NOTICE:  text-search query contains only stop words or doesn't contain lexemes, ignored
      0|f
      ERROR:  no operand in tsquery: "cat &"
  - name: "asking the question"
    run: cd /home/learner/lab/text-vectors && test -s matching.txt && cat matching.txt
    expect: |
      t|t
      t|f
      t|f
      t|f
      f|t
      t|f
      t|pg_catalog.english
```

```task
id: p-tv-parsing
title: "The parser, the limits, and a table of documents"
folder: /home/learner/lab/text-parsing
timeout: 300
setup: |
  mkdir -p /home/learner/lab/text-parsing
  cd /home/learner/lab/text-parsing
  rm -f parser.txt limits.txt table.txt stats.txt
  psql -w -d learner -q -c "drop table if exists tv_docs" -c "create table tv_docs (id int primary key, title text not null, body text not null, tsv tsvector)" -c "insert into tv_docs values (1, 'Quick foxes', 'The quick brown foxes jumped over the lazy dogs'), (2, 'Lazy dogs sleeping', 'Two dogs slept all day while the fox watched'), (3, 'Nothing to see', 'The the the and the but')" -c "update tv_docs set tsv = setweight(to_tsvector('english', title), 'A') || to_tsvector('english', body)" > /dev/null 2>&1
goal: |
  Three documents with a title and a body are already in the database with
  their vectors built. Take the conversion apart into its two steps, measure the
  limits a vector has, then search the table and read what the column costs.

  1. `parser.txt` -- the two steps for a sentence and for an address and a number
     and a hyphenated word, the first eight kinds of token and how many there are,
     the parsing step on its own, and the dictionary on a word and on a stop word
  2. `limits.txt` -- a null and an empty text, the long word as a notice and as a
     result, the highest position a vector records, a mixed case name, a token with
     punctuation in it, and a JSON document converted
  3. `table.txt` -- the three vectors, the singular and the plural search, a phrase
     search, and a search of the titles only
  4. `stats.txt` -- the five commonest words of the corpus, what the text and the
     vectors cost, and nothing left behind
hints:
  - 'A hyphenated word produces the compound and each of its parts.'
  - 'A statement that raises a notice and returns a row has to be run twice to be captured in order.'
  - 'Both the document and the query go through the stemmer, so the singular and the plural are the same question.'
  - 'A weighted query is how a search of titles only is written.'
solution: |
  cd /home/learner/lab/text-parsing
  rm -f parser.txt limits.txt table.txt stats.txt
  psql -w -d learner -tA -F '|' -c "select alias, token, dictionary, lexemes from ts_debug('english', 'The quick brown foxes')" >> parser.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select alias, token, dictionary, lexemes from ts_debug('english', 'mail fox@example.org 3.14 well-known')" >> parser.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select tokid, alias, description from ts_token_type('default') order by tokid limit 8" >> parser.txt 2>&1
  psql -w -d learner -tA -c "select count(*) as token_types from ts_token_type('default')" >> parser.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select tokid, token from ts_parse('default', 'well-known')" >> parser.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select ts_lexize('english_stem', 'foxes') as a_word, ts_lexize('english_stem', 'the') as a_stop_word" >> parser.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select to_tsvector('english', null) is null as a_null_text, to_tsvector('english', '') = ''::tsvector as an_empty_text" >> limits.txt 2>&1
  psql -w -d learner -tA -c "select length(to_tsvector('simple', repeat('x', 2100)))" > /dev/null 2>> limits.txt
  psql -w -d learner -tA -c "select length(to_tsvector('simple', repeat('x', 2100))) as lexemes" >> limits.txt 2>/dev/null
  psql -w -d learner -tA -F '|' -c "select length(t) as lexemes, (select max(p) from unnest(t) u, unnest(u.positions) p) as highest_position from (select to_tsvector('simple', (select string_agg('w' || g, ' ') from generate_series(1, 20000) g)) as t) z" >> limits.txt 2>&1
  psql -w -d learner -tA -c "select to_tsvector('english', 'PostgreSQL and postgres and PostgreSQL')" >> limits.txt 2>&1
  psql -w -d learner -tA -c "select to_tsvector('simple', 'ISO-8859-1 and iso 8859')" >> limits.txt 2>&1
  psql -w -d learner -tA -c "select json_to_tsvector('english', '{\"title\": \"Quick foxes\", \"body\": \"Lazy dogs\", \"n\": 7}'::json, '[\"string\"]')" >> limits.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select id, tsv from tv_docs order by id" >> table.txt 2>&1
  psql -w -d learner -tA -c "select string_agg(id::text, ',' order by id) as singular from tv_docs where tsv @@ to_tsquery('english', 'fox')" >> table.txt 2>&1
  psql -w -d learner -tA -c "select string_agg(id::text, ',' order by id) as plural from tv_docs where tsv @@ to_tsquery('english', 'foxes')" >> table.txt 2>&1
  psql -w -d learner -tA -c "select string_agg(id::text, ',' order by id) as a_phrase from tv_docs where tsv @@ phraseto_tsquery('english', 'lazy dogs')" >> table.txt 2>&1
  psql -w -d learner -tA -c "select string_agg(id::text, ',' order by id) as titles_only from tv_docs where tsv @@ to_tsquery('english', 'dog:A')" >> table.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select word, ndoc, nentry from ts_stat('select tsv from tv_docs') order by nentry desc, word limit 5" >> stats.txt 2>&1
  psql -w -d learner -tA -F '|' -c "select sum(pg_column_size(title) + pg_column_size(body)) as text_bytes, sum(pg_column_size(tsv)) as tsvector_bytes from tv_docs" >> stats.txt 2>&1
  psql -w -d learner -q -c "drop table tv_docs" >> stats.txt 2>&1
  psql -w -d learner -tA -c "select count(*) as tables_left from pg_class where relname like 'tv#_%' escape '#' and relnamespace = 'public'::regnamespace" >> stats.txt 2>&1
checks:
  - name: "the parser and the dictionary"
    run: cd /home/learner/lab/text-parsing && test -s parser.txt && cat parser.txt
    expect: |
      asciiword|The|english_stem|{}
      blank| ||
      asciiword|quick|english_stem|{quick}
      blank| ||
      asciiword|brown|english_stem|{brown}
      blank| ||
      asciiword|foxes|english_stem|{fox}
      asciiword|mail|english_stem|{mail}
      blank| ||
      email|fox@example.org|simple|{fox@example.org}
      blank| ||
      float|3.14|simple|{3.14}
      blank| ||
      asciihword|well-known|english_stem|{well-known}
      hword_asciipart|well|english_stem|{well}
      blank|-||
      hword_asciipart|known|english_stem|{known}
      1|asciiword|Word, all ASCII
      2|word|Word, all letters
      3|numword|Word, letters and digits
      4|email|Email address
      5|url|URL
      6|host|Host
      7|sfloat|Scientific notation
      8|version|Version number
      23
      16|well-known
      11|well
      12|-
      11|known
      {fox}|{}
  - name: "the limits of a vector"
    run: cd /home/learner/lab/text-parsing && test -s limits.txt && cat limits.txt
    expect: |
      t|t
      NOTICE:  word is too long to be indexed
      DETAIL:  Words longer than 2047 characters are ignored.
      0
      20000|16383
      'postgr':3 'postgresql':1,5
      '-1':3 '-8859':2 '8859':6 'and':4 'iso':1,5
      'dog':5 'fox':2 'lazi':4 'quick':1
  - name: "searching a table"
    run: cd /home/learner/lab/text-parsing && test -s table.txt && cat table.txt
    expect: |
      1|'brown':5 'dog':11 'fox':2A,6 'jump':7 'lazi':10 'quick':1A,4
      2|'day':8 'dog':2A,5 'fox':11 'lazi':1A 'sleep':3A 'slept':6 'two':4 'watch':12
      3|'noth':1A 'see':3A
      1,2
      1,2
      1,2
      2
  - name: "the corpus and what it costs"
    run: cd /home/learner/lab/text-parsing && test -s stats.txt && cat stats.txt
    expect: |
      dog|2|3
      fox|2|3
      lazi|2|2
      quick|1|2
      brown|1|1
      163|223
      0
```

```task
id: p-tv-engines
title: "The same search in MySQL and SQLite"
folder: /home/learner/lab/text-engines
timeout: 300
setup: |
  mkdir -p /home/learner/lab/text-engines
  cd /home/learner/lab/text-engines
  rm -f mysql.txt boolean.txt sqlite.txt engines.txt tv.db
  mysql learner -e "drop table if exists tv_m1; create table tv_m1 (id int primary key, body text not null, fulltext ft (body)) engine = innodb; insert into tv_m1 values (1, 'The quick brown foxes jumped over the lazy dogs'), (2, 'Two dogs slept all day while the fox watched'), (3, 'The the the and the but')" > /dev/null 2>&1
goal: |
  The same three documents are already in MySQL with a full text index on the
  body. Ask the same questions there, then build the SQLite equivalent from
  nothing and ask them again, and show what each engine does about stemming.

  1. `mysql.txt` -- the index as the catalogue describes it, the singular and the
     plural, and the score for every row
  2. `boolean.txt` -- the required and forbidden spelling, a phrase, a prefix, the
     stop word, the two server settings, and the plan
  3. `sqlite.txt` -- the virtual table and the singular, the plural and a prefix,
     the score, the near function and its infix spelling, and the stop word
  4. `engines.txt` -- the same documents under the stemming tokenizer, one row per
     occurrence with its position, one row per term with its counts, and nothing
     left behind in either engine
hints:
  - 'Neither engine stems by default, so the singular and the plural find different documents.'
  - 'The score is a function call in the select list in MySQL and a function of the table name in SQLite.'
  - 'The near operator in SQLite is a function, and the infix spelling is read as three search terms.'
  - 'The stemming tokenizer is named when the virtual table is created and cannot be changed afterwards.'
solution: |
  cd /home/learner/lab/text-engines
  rm -f mysql.txt boolean.txt sqlite.txt engines.txt tv.db
  mysql learner -e "select index_name, index_type, column_name from information_schema.statistics where table_schema = 'learner' and table_name = 'tv_m1'" >> mysql.txt 2>&1
  mysql learner -e "select id as the_row_for_fox from tv_m1 where match (body) against ('fox')" >> mysql.txt 2>&1
  mysql learner -e "select id as the_row_for_foxes from tv_m1 where match (body) against ('foxes')" >> mysql.txt 2>&1
  mysql learner -e "select id, round(match (body) against ('fox'), 4) as score from tv_m1 order by id" >> mysql.txt 2>&1
  mysql learner -e "select id from tv_m1 where match (body) against ('+fox -dog' in boolean mode)" >> boolean.txt 2>&1
  mysql learner -e "select id from tv_m1 where match (body) against ('\"quick brown\"' in boolean mode)" >> boolean.txt 2>&1
  mysql learner -e "select group_concat(id order by id) as a_prefix from tv_m1 where match (body) against ('fox*' in boolean mode)" >> boolean.txt 2>&1
  mysql learner -e "select count(*) as rows_for_the from tv_m1 where match (body) against ('the')" >> boolean.txt 2>&1
  mysql learner -e "select @@innodb_ft_min_token_size as min_token_size; select count(*) as default_stop_words from information_schema.innodb_ft_default_stopword" >> boolean.txt 2>&1
  mysql learner -e "explain select id from tv_m1 where match (body) against ('fox')" | cut -f5,6,7 >> boolean.txt
  sqlite3 -table tv.db "create virtual table tv_s1 using fts5(body)" "insert into tv_s1 values ('The quick brown foxes jumped over the lazy dogs'), ('Two dogs slept all day while the fox watched'), ('The the the and the but')" "select rowid as the_row_for_fox from tv_s1 where tv_s1 match 'fox'" >> sqlite.txt 2>&1
  sqlite3 -table tv.db "select rowid as the_row_for_foxes from tv_s1 where tv_s1 match 'foxes'" "select group_concat(rowid) as a_prefix from tv_s1 where tv_s1 match 'fox*'" >> sqlite.txt 2>&1
  sqlite3 -table tv.db "select rowid, round(bm25(tv_s1), 4) as score from tv_s1 where tv_s1 match 'fox' order by rowid" >> sqlite.txt 2>&1
  sqlite3 -table tv.db "select rowid from tv_s1 where tv_s1 match 'NEAR(quick brown, 2)'" "select count(*) as infix_spelling from tv_s1 where tv_s1 match 'quick NEAR brown'" >> sqlite.txt 2>&1
  sqlite3 -table tv.db "select count(*) as rows_for_the from tv_s1 where tv_s1 match 'the'" >> sqlite.txt 2>&1
  sqlite3 -table tv.db "create virtual table tv_s2 using fts5(body, tokenize = 'porter unicode61')" "insert into tv_s2 select body from tv_s1" "select group_concat(rowid) as stemmed from tv_s2 where tv_s2 match 'foxes'" >> engines.txt 2>&1
  sqlite3 -table tv.db "create virtual table tv_v1 using fts5vocab(tv_s1, instance)" "select term, offset from tv_v1 where doc = 1 and term in ('the', 'quick', 'foxes') order by offset limit 4" >> engines.txt 2>&1
  sqlite3 -table tv.db "create virtual table tv_v2 using fts5vocab(tv_s1, row)" "select term, doc, cnt from tv_v2 order by cnt desc, term limit 3" >> engines.txt 2>&1
  mysql learner -e "drop table tv_m1; select count(*) as mysql_tables_left from information_schema.tables where table_schema = 'learner' and table_name like 'tv#_%' escape '#'" >> engines.txt 2>&1
  rm -f tv.db
  ls tv.db 2>&1 | sed 's/.*: //' >> engines.txt
checks:
  - name: "the index and the two spellings"
    run: cd /home/learner/lab/text-engines && test -s mysql.txt && cat mysql.txt
    expect: |
      INDEX_NAME	INDEX_TYPE	COLUMN_NAME
      ft	FULLTEXT	body
      PRIMARY	BTREE	id
      the_row_for_fox
      2
      the_row_for_foxes
      1
      id	score
      1	0
      2	0.2276
      3	0
  - name: "the operator language"
    run: cd /home/learner/lab/text-engines && test -s boolean.txt && cat boolean.txt
    expect: |
      id
      2
      id
      1
      a_prefix
      1,2
      rows_for_the
      0
      min_token_size
      3
      default_stop_words
      36
      type	possible_keys	key
      fulltext	ft	ft
  - name: "the same search in SQLite"
    run: cd /home/learner/lab/text-engines && test -s sqlite.txt && cat sqlite.txt
    expect: |
      +-----------------+
      | the_row_for_fox |
      +-----------------+
      | 2               |
      +-----------------+
      +-------------------+
      | the_row_for_foxes |
      +-------------------+
      | 1                 |
      +-------------------+
      +----------+
      | a_prefix |
      +----------+
      | 1,2      |
      +----------+
      +-------+--------+
      | rowid | score  |
      +-------+--------+
      | 2     | -0.486 |
      +-------+--------+
      +-------+
      | rowid |
      +-------+
      | 1     |
      +-------+
      +----------------+
      | infix_spelling |
      +----------------+
      | 0              |
      +----------------+
      +--------------+
      | rows_for_the |
      +--------------+
      | 3            |
      +--------------+
  - name: "tokenizers and the terms"
    run: cd /home/learner/lab/text-engines && test -s engines.txt && cat engines.txt
    expect: |
      +---------+
      | stemmed |
      +---------+
      | 1,2     |
      +---------+
      +-------+--------+
      | term  | offset |
      +-------+--------+
      | the   | 0      |
      | quick | 1      |
      | foxes | 3      |
      | the   | 6      |
      +-------+--------+
      +------+-----+-----+
      | term | doc | cnt |
      +------+-----+-----+
      | the  | 3   | 7   |
      | dogs | 2   | 2   |
      | all  | 1   | 1   |
      +------+-----+-----+
      mysql_tables_left
      0
      No such file or directory
```
