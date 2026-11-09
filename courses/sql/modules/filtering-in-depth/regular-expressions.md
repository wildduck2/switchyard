---
id: regular-expressions
title: Regular expressions
summary: "The four regex operators, the classes and escapes Postgres accepts, and the functions that test, extract, replace, count and split. Which flags change the match, why one quantifier returns more than you expect, and the one index that can still help."
minutes: 35
objectives:
  - Test text with the four regex operators and say which one folds case
  - Write a character class as a POSIX class or as a backslash escape
  - Extract a capture group with regexp_match and read the array it returns
  - Replace, count, split and locate with the regexp functions and their flags
  - Explain what a greedy quantifier does differently from a lazy one
sources:
  - title: "PostgreSQL pattern matching, POSIX regular expressions"
    url: https://www.postgresql.org/docs/18/functions-matching.html
  - title: "PostgreSQL string functions and operators"
    url: https://www.postgresql.org/docs/18/functions-string.html
  - title: "PostgreSQL error codes appendix"
    url: https://www.postgresql.org/docs/18/errcodes-appendix.html
resources:
  - title: "SQLite query language, the REGEXP operator"
    url: https://www.sqlite.org/lang_expr.html
    kind: docs
    note: "The paragraph that explains why REGEXP is a call to a function the application has to supply, which is the difference at the end of this lesson."
  - title: "PostgreSQL pg_trgm, regular expression search"
    url: https://www.postgresql.org/docs/18/pgtrgm.html
    kind: reference
    note: "How a trigram index extracts the fixed parts of a regular expression and uses them, which is the only index that helps a regex at all."
---

## A table of text nobody validated

```console runnable
$ psql -c "CREATE TABLE contacts (id int PRIMARY KEY, raw text)"
CREATE TABLE
```

```console runnable
$ psql -c "INSERT INTO contacts VALUES (1,'Ana Benali <ana@example.org>'),(2,'tel 0612-345-678'),(3,'Ben Cherkaoui <ben@example.com>'),(4,NULL),(5,'no contact here'),(6,'CID <cid@example.org> tel 0611-222-333')"
INSERT 0 6
```

Six rows of the kind of text that arrives from a form with no validation on it. Three hold a mail address, two hold a phone number, one holds neither and one holds nothing at all.

## Four operators

`~` asks whether the pattern matches anywhere in the value, and the other three are its case-folding and negating variants:

```console runnable
$ psql -tAc "SELECT 'abc' ~ 'b' AS m, 'abc' ~ '^b' AS anchored, 'ABC' ~* 'b' AS ci, 'abc' !~ 'z' AS neg"
t|f|t|t
```

This is the first real difference from LIKE. A regex is unanchored by default, so it matches a substring, and `^` and `$` are how you ask for the whole value. The four spellings are `~`, `~*` for case-insensitive, `!~` for no match and `!~*` for both.

Finding the rows with something that looks like an address in angle brackets:

```console runnable
$ psql -tAc "SELECT id FROM contacts WHERE raw ~ '<[^>]+@[^>]+>' ORDER BY id"
1
3
6
```

The row with no value is absent for the usual reason. A regex against a missing value is unknown, exactly as a LIKE is.

## Classes, two ways

Postgres accepts the POSIX bracket classes and the backslash escapes most other languages use:

```console runnable
$ psql -tAc "SELECT 'a1' ~ '[[:digit:]]' AS posix, 'a1' ~ '\d' AS backslash, 'a 1' ~ '\s' AS space, 'a_1' ~ '^\w+$' AS word"
t|t|t|t
```

The POSIX spellings are the portable ones, since they are what the standard's `SIMILAR TO` and other engines' POSIX modes accept, and they are the ones to reach for inside a check constraint that may outlive this server. The double brackets catch people out. `[[:digit:]]` is a class inside a bracket expression, so a class on its own still needs its own brackets.

Postgres also has two escapes of its own for word boundaries, which saves a bracket expression around every search for a whole word:

```console runnable
$ psql -tAc "SELECT 'the cat sat' ~ '\mcat\M' AS boundary, 'concatenate' ~ '\mcat\M' AS inside"
t|f
```

`\m` is the start of a word, `\M` the end, and `\y` is either edge. The more familiar `\b` means something else here, a backspace, which is a good reason to learn the two letters.

## Extracting what matched

`regexp_match` returns the capture groups of the first match, as an array of text, and a null when nothing matched:

```console runnable
$ psql -tAc "SELECT id, regexp_match(raw, '<([^@]+)@([^>]+)>') FROM contacts ORDER BY id"
1|{ana,example.org}
2|
3|{ben,example.com}
4|
5|
6|{cid,example.org}
```

An array, not a row, which means a subscript picks the group you wanted:

```console runnable
$ psql -tAc "SELECT id, (regexp_match(raw, '<([^@]+)@([^>]+)>'))[2] AS domain FROM contacts ORDER BY id"
1|example.org
2|
3|example.com
4|
5|
6|example.org
```

Arrays are one-based and the parentheses around the call are not optional, because a subscript binds tighter than a function call would like. If the pattern has no capture group at all, the array holds the whole match as its only element.

`regexp_matches` is the set-returning version, one row per match with the `g` flag, which is how to get at every match rather than the first:

```console runnable
$ psql -tAc "SELECT id, m[1] FROM contacts, regexp_matches(raw, '[0-9]{4}', 'g') AS m ORDER BY id"
2|0612
6|0611
```

Note what that join did to the rows that matched nothing. A set-returning function in the FROM clause behaves like a join, so the four rows with no four-digit run disappeared from the result entirely. [[functions-and-operators]] comes back to set-returning functions and the `LEFT JOIN LATERAL` that keeps those rows.

## Replacing

`regexp_replace` replaces the first match, and the `g` flag makes it replace them all:

```console runnable
$ psql -tAc "SELECT regexp_replace('tel 0612-345-678', '[0-9]', 'x')"
tel x612-345-678
```

```console runnable
$ psql -tAc "SELECT regexp_replace('tel 0612-345-678', '[0-9]', 'x', 'g')"
tel xxxx-xxx-xxx
```

Forgetting the flag is the single most common mistake with this function, and it is quiet, because the result still looks processed.

The replacement text can refer back to the capture groups by number, and to the whole match with an ampersand:

```console runnable
$ psql -tAc "SELECT regexp_replace('Ana Benali', '^(\w+) (\w+)$', '\2, \1')"
Benali, Ana
```

```console runnable
$ psql -tAc "SELECT regexp_replace('abc', 'b', '[\&]')"
a[b]c
```

## Counting, locating, splitting

The newer functions cover the questions that used to need a subquery. Each takes the string, the pattern, and optionally a starting position and which match to use:

```console runnable
$ psql -tAc "SELECT regexp_count('0612-345-678', '[0-9]+'), regexp_like('abc', 'B', 'i'), regexp_substr('0612-345-678', '[0-9]+', 1, 2), regexp_instr('abc', 'c')"
3|t|345|3
```

Three runs of digits, a case-insensitive test that answers true, the second run of digits, and the position of the letter c. `regexp_like` is the function spelling of the `~` operator and takes its flags as an argument, which is easier to build dynamically than choosing between two operators.

Splitting gives either an array or a set of rows:

```console runnable
$ psql -tAc "SELECT regexp_split_to_array('a, b,c', ',\s*')"
{a,b,c}
```

```console runnable
$ psql -c "SELECT * FROM regexp_split_to_table('a, b,c', ',\s*') AS part"
 part 
------
 a
 b
 c
(3 rows)
```

A pattern as the separator is what makes these worth having over `string_to_array`, which takes a fixed string.

## Flags

The flags are a string of letters, and three of them come up constantly:

```console runnable
$ psql -tAc "SELECT 'A' ~ 'a' AS plain, regexp_like('A', 'a', 'i') AS i_flag, E'a\nb' ~ '^b' AS default_m, regexp_like(E'a\nb', '^b', 'n') AS n_flag"
f|t|f|t
```

`i` ignores case. `g` replaces or returns every match rather than the first. `n` makes the match newline-sensitive, so that `^` and `$` mean the start and end of a line rather than of the whole string, which is how to search inside a column holding several lines. There is also `x` for extended syntax, where whitespace in the pattern is ignored and `#` starts a comment, which turns an unreadable pattern into a readable one.

## Greedy, and the length rule

A quantifier takes as much as it can by default:

```console runnable
$ psql -tAc "SELECT substring('<a><b>' from '<.*>') AS greedy, substring('<a><b>' from '<.*?>') AS lazy"
<a><b>|<a>
```

`.*` ran to the last `>` it could reach, and `.*?` stopped at the first. That part is the same in every regex engine. What is not the same is how Postgres decides when a pattern mixes the two. Its rule is that the whole match is as long as possible or as short as possible depending on the first quantifier in the pattern, and the others then fit inside that total. The practical advice is to avoid mixing greedy and lazy quantifiers in one pattern and to test the pattern against real data, rather than reasoning it out from another language's rules.

## What goes wrong

An unbalanced pattern is a run-time error, not a syntax error, because the pattern is a value like any other:

```console runnable
$ psql -c "SELECT 'a' ~ '('"
ERROR:  invalid regular expression: parentheses () not balanced
```

```console runnable
$ psql -v VERBOSITY=sqlstate -tAc "SELECT 'a' ~ '('"
ERROR:  2201B
```

Class 22 again, a data exception, since the data at fault is the pattern. When the pattern comes from user input, that is an error to catch rather than a 500.

## What an index can do with a regex

A B-tree can do nothing with a regex at all, because a regex describes no range of values. A trigram index can, by pulling the fixed substrings out of the pattern and looking those up:

```console runnable
$ psql -c "CREATE TABLE words (id serial PRIMARY KEY, w text)"
CREATE TABLE
```

```console runnable
$ psql -c "INSERT INTO words (w) SELECT 'word' || g FROM generate_series(1,5000) g"
INSERT 0 5000
```

```console runnable
$ psql -c "CREATE EXTENSION pg_trgm"
CREATE EXTENSION
```

```console runnable
$ psql -c "CREATE INDEX words_trgm ON words USING gin (w gin_trgm_ops)"
CREATE INDEX
```

```console runnable
$ psql -c "ANALYZE words"
ANALYZE
```

```console runnable
$ psql -c "EXPLAIN (COSTS OFF) SELECT w FROM words WHERE w ~ 'word1234'"
                 QUERY PLAN                 
--------------------------------------------
 Bitmap Heap Scan on words
   Recheck Cond: (w ~ 'word1234'::text)
   ->  Bitmap Index Scan on words_trgm
         Index Cond: (w ~ 'word1234'::text)
(4 rows)
```

That works because the pattern contains a run of ordinary characters. A pattern made only of classes and quantifiers gives the index nothing to look up, and the plan goes back to a scan of the whole table. Whether the index is worth its write cost is a question for [[the-other-index-types]].

## The other two engines

SQLite has no regular expressions of its own. Its `REGEXP` operator is defined as a call to a function named `regexp` that the application has to register, and the command-line shell happens to register one, so it works here and not in a program that has not added it:

```console runnable
$ sqlite3 ":memory:" "SELECT 'abc' REGEXP 'b';"
1
```

MySQL has had a regex engine since 8.0, with the operator and the four functions under names close to the ones above:

```console runnable
$ mysql learner -N -B -e "SELECT 'abc' REGEXP 'b', REGEXP_LIKE('ABC','b'), REGEXP_REPLACE('tel 06','[0-9]','x'), REGEXP_SUBSTR('0612-345','[0-9]+',1,2)"
1	1	tel xx	345
```

Note the second column. MySQL's regex is case insensitive by default, because it follows the collation, so the same pattern asks a different question there.

```quiz
id: regex-unanchored
question: "Why does `raw ~ 'example'` match a row holding `Ana Benali <ana@example.org>` while `raw LIKE 'example'` does not?"
options:
  - text: A regex is unanchored and matches anywhere in the value, while a LIKE pattern has to match the whole value
    correct: true
    why: The LIKE equivalent is the pattern with a wildcard at each end, and the regex equivalent of LIKE is the pattern anchored with caret and dollar.
  - text: LIKE is case sensitive and the regex operator is not
    why: Both are case sensitive. The case-folding spellings are ILIKE and the starred regex operators.
  - text: The regex operator ignores the angle brackets as punctuation
    why: Every character in a pattern is significant unless it is a metacharacter.
  - text: LIKE cannot be used on a column holding spaces
    why: Nothing in LIKE treats a space specially.
explain: Moving a pattern between the two operators means adding or removing the anchors, and forgetting that is how a migration from LIKE to a regex starts matching far more rows than it did.
```

```quiz
id: regex-match-returns
question: What does `regexp_match('a@b', '([^@]+)@(.+)')` return?
options:
  - text: A one-dimensional text array holding the two capture groups
    correct: true
    why: It returns the groups of the first match as an array, so a subscript picks one out, and the call needs parentheses around it before the subscript.
  - text: Two rows, one per group
    why: That is the shape of regexp_matches with the g flag, which is a set-returning function.
  - text: The whole matched text as a single value
    why: That is what substring with a pattern gives, or the array's only element when the pattern has no group.
  - text: A boolean saying whether it matched
    why: That is the operator, or regexp_like.
explain: Treating the result as an array is the whole knack of this function. A null array means nothing matched, which is different from an array holding a null.
```

```quiz
id: regex-global-flag
question: "`regexp_replace(phone, '[^0-9]', '')` leaves punctuation in the result. Why?"
options:
  - text: Without the g flag it replaces only the first match
    correct: true
    why: The first non-digit is removed and every later one survives, which looks like the function half worked.
  - text: A negated class cannot be used in a replacement
    why: The class is fine, and the negation is doing what it says.
  - text: The empty replacement string is ignored
    why: An empty replacement is a perfectly ordinary deletion.
  - text: Punctuation is matched by a different class
    why: '`[^0-9]` is everything that is not a digit, punctuation included.'
explain: This is the single most common regex bug in SQL, and it is quiet, because the output is still changed and still looks processed.
```

```mistakes
- **Carrying LIKE's anchoring over to a regex.** A regex matches a substring unless you anchor it.
- **Leaving out the g flag in regexp_replace.** Only the first match is replaced, and the result still looks processed.
- **Writing `\b` for a word boundary.** In Postgres that is a backspace. The word-boundary escapes are `\m`, `\M` and `\y`.
- **Forgetting the parentheses before a subscript.** `regexp_match(...)[1]` is a syntax error; the call needs to be wrapped.
- **Joining to regexp_matches and losing rows.** A set-returning function in FROM is a join, so rows with no match vanish unless the join is a lateral left join.
- **Mixing greedy and lazy quantifiers in one pattern.** Postgres decides the total match length from the first quantifier, which is not what other engines do.
- **Letting a user-supplied pattern reach the server unguarded.** A malformed one is an error in class 22, and a pathological one can be made to run for a very long time.
```

## Practice

```task
id: regex-extract-the-parts
title: Pull the pieces out of unvalidated text
goal: |
  The button below empties the working folder and recreates a table `contacts (id, raw)` with six rows of text that nobody validated, one of which is missing.

  Write three files, as bare lines with no headers:

  - `addressed.txt`: the ids of the rows holding something of the shape `<name@domain>`, one per line, in id order.
  - `domains.txt`: for those rows, the id and the domain part, as `id|domain`, in id order, taken from a capture group rather than by cutting the string up.
  - `digits.txt`: one line per row that holds a run of at least four digits, as `id|run`, in id order, using the first such run in each row.
folder: /home/learner/lab/filtering-in-depth/extract
setup: |
  mkdir -p /home/learner/lab/filtering-in-depth/extract
  rm -f /home/learner/lab/filtering-in-depth/extract/*.txt
  psql -q -c "DROP TABLE IF EXISTS contacts CASCADE" \
    -c "CREATE TABLE contacts (id int PRIMARY KEY, raw text)" \
    -c "INSERT INTO contacts VALUES (1,'Ana Benali <ana@example.org>'),(2,'tel 0612-345-678'),(3,'Ben Cherkaoui <ben@example.com>'),(4,NULL),(5,'no contact here'),(6,'CID <cid@example.org> tel 0611-222-333')"
hints:
  - 'A negated bracket expression, such as the one this lesson used for the address, is safer than a dot when the text around it is unpredictable.'
  - 'regexp_match returns an array, so the call needs parentheses around it before a subscript, and arrays start at one.'
  - 'A row that matches nothing gives a null array, which WHERE can filter out with IS NOT NULL.'
checks:
  - name: The three rows with an address are listed
    run: cd /home/learner/lab/filtering-in-depth/extract && test -s addressed.txt && test "$(cat addressed.txt)" = "$(psql -tAc "SELECT id FROM contacts WHERE raw ~ '<[^>]+@[^>]+>' ORDER BY id")" && cat addressed.txt
    expect: |
      1
      3
      6
  - name: The domain came out of a capture group
    run: cd /home/learner/lab/filtering-in-depth/extract && test -s domains.txt && test "$(cat domains.txt)" = "$(psql -tAc "SELECT id, (regexp_match(raw, '<([^@]+)@([^>]+)>'))[2] FROM contacts WHERE regexp_match(raw, '<([^@]+)@([^>]+)>') IS NOT NULL ORDER BY id")" && cat domains.txt
    expect: |
      1|example.org
      3|example.com
      6|example.org
  - name: The first run of four digits is reported for the rows that have one
    run: cd /home/learner/lab/filtering-in-depth/extract && test -s digits.txt && test "$(cat digits.txt)" = "$(psql -tAc "SELECT id, regexp_substr(raw, '[0-9]{4,}') FROM contacts WHERE raw ~ '[0-9]{4,}' ORDER BY id")" && cat digits.txt
    expect: |
      2|0612
      6|0611
solution: |
  cd ~/lab/filtering-in-depth/extract
  psql -tAc "SELECT id FROM contacts WHERE raw ~ '<[^>]+@[^>]+>' ORDER BY id" > addressed.txt
  psql -tAc "SELECT id, (regexp_match(raw, '<([^@]+)@([^>]+)>'))[2] FROM contacts WHERE regexp_match(raw, '<([^@]+)@([^>]+)>') IS NOT NULL ORDER BY id" > domains.txt
  psql -tAc "SELECT id, regexp_substr(raw, '[0-9]{4,}') FROM contacts WHERE raw ~ '[0-9]{4,}' ORDER BY id" > digits.txt
  cat addressed.txt domains.txt digits.txt
```

```task
id: regex-clean-and-split
title: Clean a phone number, and split a list
goal: |
  The button below empties a second folder. This task needs no table.

  Write four files, each one line, using the regexp functions and nothing else:

  - `digits.txt`: the string `tel 0612-345-678` with every character that is not a digit removed.
  - `first.txt`: the same string with only the first non-digit character removed, to show what the missing flag costs.
  - `swapped.txt`: the name `Ana Benali` rewritten as `Benali, Ana`, using capture groups in the replacement.
  - `parts.txt`: the list `a, b,c` split on a comma with any spaces after it, printed as an array literal.
folder: /home/learner/lab/filtering-in-depth/clean
setup: |
  mkdir -p /home/learner/lab/filtering-in-depth/clean
  rm -f /home/learner/lab/filtering-in-depth/clean/*.txt
hints:
  - 'The flag that replaces every match rather than the first is a one-letter string in the fourth argument.'
  - 'A capture group is referred to in the replacement as a backslash and its number, and zsh passes a backslash inside single quotes through untouched.'
  - 'The separator pattern is a comma followed by any number of whitespace characters, which is a class and a quantifier.'
checks:
  - name: Every non-digit is gone
    run: cd /home/learner/lab/filtering-in-depth/clean && test -s digits.txt && cat digits.txt
    expect: "0612345678"
  - name: Without the flag only the first one goes
    run: cd /home/learner/lab/filtering-in-depth/clean && test -s first.txt && test "$(cat first.txt)" = "$(psql -tAc "SELECT regexp_replace('tel 0612-345-678', '[^0-9]', '')")" && cat first.txt
    expect: "el 0612-345-678"
  - name: The name was rewritten with its groups
    run: cd /home/learner/lab/filtering-in-depth/clean && test -s swapped.txt && cat swapped.txt
    expect: "Benali, Ana"
  - name: The list split into three parts
    run: cd /home/learner/lab/filtering-in-depth/clean && test -s parts.txt && cat parts.txt
    expect: "{a,b,c}"
solution: |
  cd ~/lab/filtering-in-depth/clean
  psql -tAc "SELECT regexp_replace('tel 0612-345-678', '[^0-9]', '', 'g')" > digits.txt
  psql -tAc "SELECT regexp_replace('tel 0612-345-678', '[^0-9]', '')" > first.txt
  psql -tAc "SELECT regexp_replace('Ana Benali', '^(\w+) (\w+)$', '\2, \1')" > swapped.txt
  psql -tAc "SELECT regexp_split_to_array('a, b,c', ',\s*')" > parts.txt
  cat digits.txt first.txt swapped.txt parts.txt
```

```task
id: regex-four-flags
title: One pattern, four answers
goal: |
  The button below empties a third folder. This task needs no table either.

  Write one file, `flags.txt`, holding four lines as `label|answer`, in this order:

  - `plain`, for whether `A` matches the pattern `a` with no flags.
  - `ignore`, for whether it matches with the flag that ignores case.
  - `whole`, for whether the two-line string made of `a`, a newline and `b` matches the pattern `^b` with no flags.
  - `lines`, for whether it matches with the flag that makes the match newline-sensitive.

  Write each answer as the single letter psql prints for a boolean, with no spaces.
folder: /home/learner/lab/filtering-in-depth/flags
setup: |
  mkdir -p /home/learner/lab/filtering-in-depth/flags
  rm -f /home/learner/lab/filtering-in-depth/flags/*.txt
hints:
  - 'regexp_like takes the flags as a third argument, which is easier than choosing between two operators.'
  - 'A newline inside a constant needs the escape-string syntax, which is an E before the opening quote.'
  - 'One query with four columns and a union, or four queries appending to the file, both get there.'
checks:
  - name: The four answers are the four the server gives
    run: cd /home/learner/lab/filtering-in-depth/flags && test -s flags.txt && cat flags.txt
    expect: |
      plain|f
      ignore|t
      whole|f
      lines|t
solution: |
  cd ~/lab/filtering-in-depth/flags
  psql -tAc "SELECT 'plain|' || CASE WHEN regexp_like('A', 'a') THEN 't' ELSE 'f' END UNION ALL SELECT 'ignore|' || CASE WHEN regexp_like('A', 'a', 'i') THEN 't' ELSE 'f' END UNION ALL SELECT 'whole|' || CASE WHEN regexp_like(E'a\nb', '^b') THEN 't' ELSE 'f' END UNION ALL SELECT 'lines|' || CASE WHEN regexp_like(E'a\nb', '^b', 'n') THEN 't' ELSE 'f' END" > flags.txt
  cat flags.txt
```
