---
id: nondeterministic-collations
title: "Case and accent insensitivity"
summary: "The last lesson weakened a comparison to one level and found that it still did not make two spellings of a name equal, because a deterministic collation breaks its own ties on bytes. This lesson turns that promise off. One word in CREATE COLLATION produces a column where four spellings are one name - the unique constraint refuses the other three, an equality finds all four, and a GROUP BY folds them into one row whose representative value is whichever one got there first. Then it goes through the bill - the regular expressions that are refused outright, the operator class that cannot be built, the functions that keep comparing bytes anyway, and the foreign key that insists both sides name the same collation."
minutes: 50
objectives:
  - Create a nondeterministic collation, and say what promise the flag turns off
  - Separate the strength dial from the determinism flag, and build all four combinations
  - Make a column case insensitive, accent insensitive, or exactly one of the two
  - Say what a GROUP BY over such a column returns, and which value it reports
  - Name the operations a nondeterministic collation refuses, and why each one is refused
  - Explain why a unique constraint over such a column is the reason to want one
  - Say why a foreign key between two different nondeterministic collations is rejected
sources:
  - title: "PostgreSQL collation support"
    url: https://www.postgresql.org/docs/18/collation.html
  - title: "PostgreSQL CREATE COLLATION"
    url: https://www.postgresql.org/docs/18/sql-createcollation.html
resources:
  - kind: reference
    title: "ICU collation concepts and strength levels"
    url: https://unicode-org.github.io/icu/userguide/collation/concepts.html
  - kind: reference
    title: "PostgreSQL citext"
    url: https://www.postgresql.org/docs/18/citext.html
  - kind: reference
    title: "MySQL unicode character sets"
    url: https://dev.mysql.com/doc/refman/8.4/en/charset-unicode-sets.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

The last lesson built a collation at comparison strength level one, which tells ICU to compare base letters and ignore accents and case, and then found that it did not do what it looked like it should do. Two spellings of a name that differed only in case still came back unequal, and the lowercase one sorted second rather than first.

The reason was a column in the catalog that had been `t` in every row the previous lessons read. `collisdeterministic` is a promise the server makes about a collation: that two values compare equal only when their bytes are identical. ICU reported a tie, the promise required an answer that was not a tie, and the server broke it by comparing bytes.

This lesson turns the promise off. That is one word in `CREATE COLLATION`, and everything else in the lesson is the consequence - some of it exactly what you wanted, some of it a list of operations that stop working, and one piece of it a trap that puts a row in a child table whose value does not appear in the parent.

## The one word that was missing

The flag is `deterministic`, and it defaults to true. Set it to false and the rest of the statement is unchanged from the previous lesson:
```console runnable
$ psql -c "CREATE COLLATION fd_ci (provider = icu, locale = 'und-u-ks-level1', deterministic = false)"
CREATE COLLATION
```

Read the row back, because the catalog is where the difference shows:
```console runnable
$ psql -tA -F '|' -c "select collname, colllocale, collisdeterministic, collencoding from pg_collation where collname = 'fd_ci'"
fd_ci|und-u-ks-level1|f|-1
```

`und-u-ks-level1` is the same locale tag the previous lesson used. `collencoding` is still `-1`, so this is still an ICU collation usable in any encoding. The one changed column is the third - `f` where every collation so far has said `t`.

Now the two comparisons. The first pair differs only in case, and the second pair differs only in an accent - `cafe` against the same four letters with an acute accent on the `e`:
```console runnable
$ psql -q -tA -F '|' -c "select 'ana' = 'Ana' collate fd_ci, 'cafe' = ('caf' || U&'\00E9') collate fd_ci"
t|t
```

Both `t`. The collation ignores case, ignores accents, and now that nothing breaks the tie on bytes, ignoring them means the values are equal. That is the whole of what the flag changed, and it is worth being precise about what it did *not* change: the locale tag is identical, so ICU's answer was identical in both lessons. What moved is whether the server accepts a tie as equality.

Proving that is one statement, because the previous lesson's collation is still available to build:
```console runnable
$ psql -q -c "CREATE COLLATION fd_det (provider = icu, locale = 'und-u-ks-level1')" && psql -q -tA -F '|' -c "select 'ana' = 'Ana' collate fd_det, 'cafe' = ('caf' || U&'\00E9') collate fd_det"
f|f
```

`f` and `f`, from the same tag with the flag left at its default. Same ICU, same rules, same tie - different handling of it.

## Four collations, two dials

The strength and the determinism flag are separate dials, and the strength dial has a position between the two the previous lesson used. Level two compares base letters *and* accents, and still ignores case:
```console runnable
$ psql -q -c "CREATE COLLATION fd_as (provider = icu, locale = 'und-u-ks-level2', deterministic = false)" && psql -q -tA -F '|' -c "select 'ana' = 'Ana' collate fd_as, 'cafe' = ('caf' || U&'\00E9') collate fd_as"
t|f
```

`t` for the case pair and `f` for the accent pair. Case insensitive, accent sensitive. For most applications holding European names this is the one you actually want - `Ana` and `ana` are the same person, and two names that differ by an accent are two names.

The fourth combination is the one almost nobody knows exists. ICU has a keyword `kc`, the case level, which re-enables case comparison on top of a weakened strength. So level one with `kc` means ignore accents, respect case:
```console runnable
$ psql -c "CREATE COLLATION fd_cs (provider = icu, locale = 'und-u-ks-level1-kc-true', deterministic = false)" 2>&1 | head -2
NOTICE:  using standard form "und-u-kc-ks-level1" for ICU locale "und-u-ks-level1-kc-true"
CREATE COLLATION
```

The `NOTICE` is the normalisation the previous lesson introduced, and look at what it did - it did not just drop the `-true`, it reordered the keywords. `kc` now comes before `ks`, because ICU sorts the extension keywords alphabetically when it writes the canonical form. A tag you wrote in one order comes back in another.

The behaviour:
```console runnable
$ psql -q -tA -F '|' -c "select 'ana' = 'Ana' collate fd_cs, 'cafe' = ('caf' || U&'\00E9') collate fd_cs"
f|t
```

`f` for the case pair and `t` for the accent pair - the exact mirror of the level two collation. Four collations now exist, and the catalog shows the whole grid:
```console runnable
$ psql -tA -F '|' -c "select collname, colllocale, collisdeterministic from pg_collation where collname in ('fd_ci', 'fd_as', 'fd_cs', 'fd_det') order by collname"
fd_as|und-u-ks-level2|f
fd_ci|und-u-ks-level1|f
fd_cs|und-u-kc-ks-level1|f
fd_det|und-u-ks-level1|t
```

Read that as a table with two columns. `fd_ci` folds case and accents. `fd_as` folds case only. `fd_cs` folds accents only. `fd_det` folds neither, because its promise forbids it. Three of the four are nondeterministic, and the one that is not is the one that cannot fold anything no matter what its tag says.

One more thing about the nondeterministic ones, because it is where the previous lesson's result finally makes sense. Under the fully folding collation, ask which of the two spellings sorts first:
```console runnable
$ psql -q -tA -F '|' -c "select 'ana' < 'Ana' collate fd_ci, 'ana' > 'Ana' collate fd_ci, 'Ana' < 'anb' collate fd_ci"
f|f|t
```

Neither. `<` is false and `>` is false, so the two values are genuinely tied in the sort order as well as in equality, and a third string that differs in a base letter still compares correctly. Now the same two questions under the deterministic collation:
```console runnable
$ psql -q -tA -F '|' -c "select 'ana' < 'Ana' collate fd_det, 'ana' > 'Ana' collate fd_det"
f|t
```

`<` is false and `>` is `t`. The deterministic collation has an opinion, and the opinion came from the bytes rather than from the locale. That is the whole of what the previous lesson observed, read from the other side.

## A column where four spellings are one name

Put the folding collation on a column and fill it with five rows - three spellings of one name differing only in case, a fourth with an accent on the first letter, and one unrelated name:
```console runnable
$ psql -q -c "create table nd_t (n text collate fd_ci)" -c "insert into nd_t values ('Ana'), ('ana'), ('ANA'), (U&'\00C1' || 'na'), ('Ben')" && psql -q -tA -c "select count(*) from nd_t"
5
```

Five rows went in. No constraint stopped them, because the table has no constraint yet. Read them back in the collation's own order, with the hex as a tiebreaker so the output is reproducible - the four spellings tie under the collation, so without a second sort key their order would be whatever the sort happened to produce:
```console runnable
$ psql -q -tA -c "select encode(convert_to(n, 'UTF8'), 'hex') from nd_t order by n, 1"
414e41
416e61
616e61
c3816e61
42656e
```

Five values. `414e41` is `ANA`, `416e61` is `Ana`, `616e61` is `ana`, `c3816e61` is an accented capital A followed by `na`, and `42656e` is `Ben`. All four of the first group sort together ahead of `Ben`, which is what a tie means.

Now the query that is the point of the whole exercise:
```console runnable
$ psql -q -tA -c "select encode(convert_to(n, 'UTF8'), 'hex') from nd_t where n = 'ana' order by 1"
414e41
416e61
616e61
c3816e61
```

One lowercase literal with no accent in it, and four rows come back - including the one with an accent the literal does not have. Nothing in the query mentions case or accents. The column's collation is doing it.

What a `GROUP BY` makes of this is the first genuine surprise:
```console runnable
$ psql -q -tA -F '|' -c "select encode(convert_to(n, 'UTF8'), 'hex'), count(*) from nd_t group by n order by 2 desc"
416e61|4
42656e|1
```

Two groups out of five rows, and the larger one has a count of four. Look at what it reports as the group's value: `416e61`, which is `Ana` - the first of the four that was inserted. The grouping folded four distinct byte strings into one group and then had to print *something*, so it printed one of the inputs. Which one is not something you should rely on; it is whichever row the aggregate happened to meet first. If the application shows a group label to a user, the label is an arbitrary one of the spellings.

`DISTINCT` counts the same way:
```console runnable
$ psql -q -tA -F '|' -c "select count(distinct n), count(*) from nd_t"
2|5
```

Two distinct values out of five rows. And this is worth sitting with: `count(distinct n)` over a column whose values are five different byte strings returns two, because distinctness is a question about equality and equality is the collation's business.

The plan shows the server is not doing anything slow to achieve it:
```console runnable
$ psql -q -c "set max_parallel_workers_per_gather = 0" -c "explain (costs off) select n, count(*) from nd_t group by n"
       QUERY PLAN
------------------------
 HashAggregate
   Group Key: n
   ->  Seq Scan on nd_t
(3 rows)
```

A `HashAggregate`, not a sort. Hashing a nondeterministic collation works because the server does not hash the bytes - it asks ICU for the collation key, which is the canonical form the comparison is really over, and hashes that. Two values that compare equal produce the same key and therefore the same hash, which is the property a hash aggregate needs. [[explain-and-the-planner]] is where plan shapes are read in general; the point here is that the folding is not paid for with a sort.

`LIKE` folds too:
```console runnable
$ psql -q -tA -c "select count(*) from nd_t where n like 'an%'"
4
```

Four rows for a lowercase unaccented pattern. And in the other direction, a pattern with the accent in it:
```console runnable
$ psql -q -tA -c "select count(*) from nd_t where n like ('%' || U&'\00C1' || '%')"
4
```

Also four - the pattern's accented letter matched the rows that do not have one. Pattern matching under a nondeterministic collation is genuinely folding, which is a real convenience and which [[filtering-in-depth]] approached from the case-insensitive side with `ILIKE` and a folded index.

One more thing before the bill. The collation propagates through expressions:
```console runnable
$ psql -q -tA -F '|' -c "select pg_collation_for('x' collate fd_ci), pg_collation_for(('x' collate fd_ci) || 'y'), pg_collation_for(substr('xyz' collate fd_ci, 1, 2)), pg_collation_for(upper('x' collate fd_ci))"
fd_ci|fd_ci|fd_ci|fd_ci
```

`fd_ci` four times. A concatenation, a substring and an `upper` of a value in this collation all produce values still in this collation, so a case-insensitive column does not quietly become case-sensitive halfway through an expression. That is the thing `citext` cannot promise - the previous treatment of this subject noted that concatenating a `citext` gives plain `text` back - and it is the reason the `citext` documentation itself points at nondeterministic collations for new work.

## What a nondeterministic collation will not do

Regular expressions are refused outright:
```console runnable
$ psql -q -tA -c "select count(*) from nd_t where n ~ '^an'" 2>&1 | head -2
ERROR:  nondeterministic collations are not supported for regular expressions
```

Not a wrong answer, not a slow answer - a refusal. The regular expression engine works on characters and has no concept of a collation key, so there is no correct way to run `^an` against a column where `A` and an accented `A` are both the same letter as `a`. `LIKE` is implementable because its only operations are equality of single characters and the wildcards; a regex has character classes, backreferences and alternation, and the semantics simply are not defined. Plan for this: a column with this collation cannot be searched with `~` at all, and code that does so fails rather than degrading.

The pattern operator class is unavailable:
```console runnable
$ psql -c "create index nd_t_p on nd_t (n text_pattern_ops)" 2>&1 | head -2
ERROR:  nondeterministic collations are not supported for operator class "text_pattern_ops"
```

That is the operator class the previous lesson used to make a prefix `LIKE` indexable, and it works by comparing bytes - which is exactly the thing this collation has stopped doing. So `LIKE` on such a column folds correctly and reads the whole table every time. The collation buys you a column that compares the way people expect, and it costs the index on every pattern query over it.

And then the trap that catches people who assume the folding is universal:
```console runnable
$ psql -q -tA -F '|' -c "select md5('Ana' collate fd_ci) = md5('ana' collate fd_ci), upper('Ana' collate fd_ci) = upper('ana' collate fd_ci), length('Ana' collate fd_ci)"
f|t|3
```

Three results. `md5` of the two spellings differ - `f` - because `md5` hashes the bytes of its argument, and the two arguments have different bytes. The collation changed what comparison means, not what the value is. `upper` of the two spellings *are* equal - `t` - but that is because `upper` folds case itself, not because of the collation. And `length` is `3`, counting characters, exactly as it would in any other collation.

The rule worth remembering is that a collation governs comparison and ordering. Anything that reads the bytes - a hash, a checksum, an encoding, a byte length - sees the bytes that are there.

## The unique constraint, which is the reason to do this

Everything above is interesting. This is the part that makes it worth doing.

Try to build a unique index over the column as it stands:
```console runnable
$ psql -c "create unique index nd_t_u on nd_t (n)" 2>&1 | head -3
ERROR:  could not create unique index "nd_t_u"
DETAIL:  Key (n)=(Ana) is duplicated.
```

Refused, with a `DETAIL` naming the duplicated key. Four of those five rows are the same name as far as this collation is concerned, so a unique index cannot be built over them - which is precisely the enforcement you want, applied retroactively to data that was already wrong.

Build the table with the constraint from the start, store the accented spelling, and then try the unaccented one:
```console runnable
$ psql -q -c "create table nd_name (n text collate fd_ci unique)" -c "insert into nd_name values (U&'\00C1' || 'na')" && psql -c "insert into nd_name values ('ana')" 2>&1 | head -3
ERROR:  duplicate key value violates unique constraint "nd_name_n_key"
DETAIL:  Key (n)=(ana) already exists.
```

`duplicate key value violates unique constraint`, and the `DETAIL` names the key that was rejected. The stored row has an accent. The rejected row does not. Nothing in the schema mentions accents.

And the capitalised spelling:
```console runnable
$ psql -c "insert into nd_name values ('ANA')" 2>&1 | head -2
ERROR:  duplicate key value violates unique constraint "nd_name_n_key"
DETAIL:  Key (n)=(ANA) already exists.
```

Also refused. One row exists, and it is the only spelling of that name this table will ever hold:
```console runnable
$ psql -q -tA -F '|' -c "select encode(convert_to(n, 'UTF8'), 'hex'), count(*) from nd_name group by 1"
c3816e61|1
```

`c3816e61` - the accented spelling, because that is the one that got there first. Which is the operational consequence worth stating plainly: the collation decides *which spellings collide*, and the insertion order decides *which spelling wins*. A signup table with this collation on the username gives the name to whoever registered first, in whatever spelling they used, and everyone else gets the duplicate-key error. That is almost always what you want from a username, and it is the single best reason to reach for this feature. [[constraints]] covers the constraint machinery itself.

The constraint's index is still a usable index for equality:
```console runnable
$ psql -q -c "set enable_seqscan = off" -c "explain (costs off) select n from nd_name where n = 'ANA'"
                   QUERY PLAN
------------------------------------------------
 Index Only Scan using nd_name_n_key on nd_name
   Index Cond: (n = 'ANA'::text)
(2 rows)
```

`Index Only Scan`, with the capitalised literal in the index condition. Equality over a nondeterministic collation is indexable - it is only the pattern operator classes that are not. So the common case, looking a name up by any spelling of it, costs an index lookup rather than a scan.

## A foreign key has to agree exactly

The last piece is a rule that looks like bureaucracy and is actually protecting you. Point a child table at that parent with a different collation on the referencing column:
```console runnable
$ psql -c "create table nd_child (n text collate \"C\" references nd_name(n))" 2>&1 | head -3
ERROR:  foreign key constraint "nd_child_n_fkey" cannot be implemented
DETAIL:  Key columns "n" of the referencing table and "n" of the referenced table have incompatible collations: "C" and "fd_ci".  If either collation is nondeterministic, then both collations have to be the same.
```

Refused before any data exists, with a `DETAIL` that states the rule in full - if either collation is nondeterministic, both have to be the same one. The reason is that a foreign key is a promise that every child value matches a parent value, and "matches" has to mean one thing. If the parent folds case and the child does not, two child rows that the child table considers distinct both point at one parent row, and a cascading update has no single correct answer.

Give the child the same collation and it works - and then look at what is in the two tables:
```console runnable
$ psql -q -c "create table nd_child (n text collate fd_ci references nd_name(n))" -c "insert into nd_child values ('ANA')" && psql -q -tA -F '|' -c "select (select encode(convert_to(n, 'UTF8'), 'hex') from nd_name), (select encode(convert_to(n, 'UTF8'), 'hex') from nd_child)"
c3816e61|414e41
```

The parent holds `c3816e61`, the accented spelling. The child holds `414e41`, which is `ANA` - a different string, different bytes, different length in bytes. The foreign key is satisfied, the constraint is valid, and a join between the two tables matches those rows.

This is correct and it is also a reporting hazard. A query that reads the child's value and shows it to a user shows `ANA`; a query that joins to the parent and shows that value shows the accented spelling. Both are the same key. If the two ever need to agree as *text* rather than as a key, the parent's value is the one to display, and that has to be a deliberate decision rather than whichever table the query happened to read.

## Other engines

MySQL has had this behaviour since long before PostgreSQL did, and it is the default rather than an opt-in. The naming says what each collation folds:
```console runnable
$ mysql learner -N -B -e "select collation_name, is_default from information_schema.collations where collation_name like 'utf8mb4_0900%' order by collation_name"
utf8mb4_0900_ai_ci	Yes
utf8mb4_0900_as_ci
utf8mb4_0900_as_cs
utf8mb4_0900_bin
```

`ai` is accent insensitive, `as` is accent sensitive, `ci` is case insensitive, `cs` is case sensitive, and `bin` is byte order. The default - the `Yes` in the second column - is `ai_ci`, which folds both. Three of the four combinations exist:
```console runnable
$ mysql learner -N -B -e "set names utf8mb4; select 'ana' = 'Ana' collate utf8mb4_0900_ai_ci, 'cafe' = _utf8mb4 0x636166C3A9 collate utf8mb4_0900_ai_ci, 'ana' = 'Ana' collate utf8mb4_0900_as_ci, 'cafe' = _utf8mb4 0x636166C3A9 collate utf8mb4_0900_as_ci, 'ana' = 'Ana' collate utf8mb4_0900_as_cs"
1	1	1	0	0
```

`1 1` for the fully folding one, `1 0` for the accent sensitive one, and `0` for the fully sensitive one. What is missing from that list is the combination PostgreSQL reached with the `kc` keyword - accent insensitive but case sensitive. There is no `ai_cs` collation, and no way to construct one, because MySQL's collations are a fixed compiled-in list rather than a tag you assemble.

The folding itself behaves the same way PostgreSQL's does:
```console runnable
$ mysql learner -N -B -e "set names utf8mb4; create table nd_m (n varchar(20) charset utf8mb4 collate utf8mb4_0900_ai_ci); insert into nd_m values ('Ana'), ('ana'), (0xC3816E61), ('Ben'); select count(*), count(distinct n) from nd_m; select hex(n), count(*) from nd_m group by n order by 2 desc"
4	2
416E61	3
42656E	1
```

Four rows, two distinct values, and a group of three reported under `416E61` - the first spelling inserted, exactly as PostgreSQL chose. And the equality and pattern queries:
```console runnable
$ mysql learner -N -B -e "set names utf8mb4; select count(*) from nd_m where n = 'ANA'; select count(*) from nd_m where n like 'an%'; select count(*) from nd_m where n regexp '^an'"
3
3
2
```

Three and three for equality and `LIKE`, matching PostgreSQL. And then `REGEXP` returns two - and this is the sharp difference. PostgreSQL refuses a regular expression over a nondeterministic collation. MySQL runs it, folding case but not accents, so the accented row does not match while the capitalised one does. The operator silently disagrees with the `=` operator on the same column, and nothing says so. Of the two behaviours, the refusal is the one that cannot produce a wrong report.

The unique key refuses the duplicate as PostgreSQL's did:
```console runnable
$ mysql learner -N -B -e "set names utf8mb4; create unique index nd_m_u on nd_m (n)" 2>&1 | head -2
ERROR 1062 (23000) at line 1: Duplicate entry 'Ana' for key 'nd_m.nd_m_u'
```

And because `ai_ci` is the *default* collation, every `varchar` column in a stock MySQL database already behaves this way. A table of product codes where `abc` and `ABC` must be different things needs an explicit collation to get that, and the schema that forgot one has been folding since the day it was created. This is the single most important thing to know when moving a schema in either direction between the two servers.

SQLite has one folding collation, and its reach is the twenty-six ASCII letters:
```console runnable
$ cd /home/learner/lab && sqlite3 nd.db "create table t (n text collate nocase); insert into t values ('Ana'), ('ana'), ('ANA'); select count(*), count(distinct n) from t; select n from t where n = 'ANA' limit 1; select 'cafe' = 'caf' || char(233) collate nocase"
3|1
Ana
0
```

Three rows, one distinct value, and `Ana` reported as the representative. Then `0` for the accent comparison - `nocase` does not fold accents, and there is no option that makes it. The accent is outside ASCII and outside what this collation knows.

And one SQLite quirk worth knowing, because it catches people:
```console runnable
$ cd /home/learner/lab && sqlite3 nd.db "select 'ANA' like 'an%', 'ANA' glob 'an*'"
1|0
```

`1` and `0`. `LIKE` folded the case even though nothing asked it to - SQLite's `LIKE` is case insensitive for ASCII by default regardless of any collation, controlled by a pragma rather than by the column - while `GLOB` is case sensitive always. Two pattern operators on the same value with opposite behaviour, neither of them taking the column's collation into account.

Clean up:
```console runnable
$ psql -q -c "DROP TABLE IF EXISTS nd_child" -c "DROP TABLE IF EXISTS nd_name" -c "DROP TABLE IF EXISTS nd_t" -c "DROP COLLATION IF EXISTS fd_ci" -c "DROP COLLATION IF EXISTS fd_as" -c "DROP COLLATION IF EXISTS fd_cs" -c "DROP COLLATION IF EXISTS fd_det" && mysql learner -N -B -e "drop table if exists nd_m" && rm -f /home/learner/lab/nd.db && echo tidy
tidy
```

```quiz
id: nd-what-the-flag-changes
question: "A collation is created with the same ICU locale tag twice, once with deterministic left at its default and once with it set to false. What differs between them?"
options:
  - text: Whether the server accepts a tie reported by ICU as equality
    correct: true
  - text: Which comparison strength ICU uses
    correct: false
  - text: Whether the collation can be used on a column
    correct: false
  - text: Whether the collation applies to accents as well as case
    correct: false
explain: "ICU gives the same answer in both cases, because the tag is the same. The deterministic promise is that two values compare equal only when their bytes are identical, so a tie has to be broken on bytes. Turning the promise off lets a tie mean equal. The strength keyword is what decides which differences ICU ignores."
```

```quiz
id: nd-level1-deterministic
question: "A deterministic collation uses the tag und-u-ks-level1, which tells ICU to ignore accents and case. Why does it still report that ana and Ana are unequal?"
options:
  - text: The tie ICU reported was broken by comparing bytes, which differ
    correct: true
  - text: Level one does not actually ignore case
    correct: false
  - text: The equality operator ignores the collation
    correct: false
  - text: The strings would be equal, but only inside an index
    correct: false
explain: "The collation itself reported a tie. The deterministic promise forbids calling two different byte strings equal, so the server fell through to a byte comparison, where capital A precedes lowercase a. This is also why the order came out opposite to the full-strength rule, which puts lowercase first."
```

```quiz
id: nd-which-combination
question: "An application wants Ana and ana to be the same name, but a name with an accent to be a different name. Which nondeterministic tag does that?"
options:
  - text: und-u-ks-level2
    correct: true
  - text: und-u-ks-level1
    correct: false
  - text: und-u-ks-level1-kc-true
    correct: false
  - text: und-u-ks-level3
    correct: false
explain: "Level two compares base letters and accents and ignores case. Level one ignores both. Level one with the case level re-enabled is the mirror image - accents ignored, case respected. Level two is almost always the right choice for a column holding people's names."
```

```quiz
id: nd-keyword-order
question: "A collation is created with the locale tag und-u-ks-level1-kc-true and the server prints a NOTICE about a standard form. What is stored in colllocale?"
options:
  - text: und-u-kc-ks-level1, with the keywords reordered alphabetically
    correct: true
  - text: und-u-ks-level1-kc-true, exactly as written
    correct: false
  - text: und-u-ks-level1, with the case keyword dropped
    correct: false
  - text: und, because the keywords are stored elsewhere
    correct: false
explain: "ICU canonicalises the tag by dropping the redundant true and sorting the extension keywords, so kc comes before ks. Both changes happen in one NOTICE. Code that writes a tag in one order and then compares the catalog against that string will not match."
```

```quiz
id: nd-group-by-value
question: "Five rows hold four spellings of one name and one other name, in a column with a fully folding collation. A GROUP BY on that column returns two rows. What is the value of the larger group?"
options:
  - text: One of the four spellings, chosen arbitrarily by the aggregate
    correct: true
  - text: The collation key, which is a canonical form of all four
    correct: false
  - text: The lexicographically smallest of the four
    correct: false
  - text: NULL, because the four values disagree
    correct: false
explain: "The grouping folded four distinct byte strings into one group and then had to report a value, so it reported one of its inputs - in practice whichever it met first. There is no canonical spelling to report, because the collation defines equality rather than a normal form. A group label shown to a user is therefore an arbitrary one of the spellings."
```

```quiz
id: nd-regex-refused
question: "A column has a nondeterministic collation. What happens when a query applies the regular expression match operator to it?"
options:
  - text: An error - regular expressions are not supported for nondeterministic collations
    correct: true
  - text: It works, folding case and accents like LIKE does
    correct: false
  - text: It works but always reads the whole table
    correct: false
  - text: It works, comparing bytes and ignoring the collation
    correct: false
explain: "The regex engine works on characters and has no notion of a collation key, and the semantics of a character class over a collation where several characters are one letter are simply not defined, so the server refuses. LIKE is implementable because its only operations are single-character equality and the wildcards. Code using the match operator on such a column fails rather than degrading."
```

```quiz
id: nd-md5-does-not-fold
question: "Two spellings of a name compare equal under a column's nondeterministic collation. What does md5 of each one give?"
options:
  - text: Different hashes, because md5 reads the bytes
    correct: true
  - text: The same hash, because the values are equal
    correct: false
  - text: An error, because md5 is not supported for the collation
    correct: false
  - text: The same hash only if the strings are the same length
    correct: false
explain: "A collation governs comparison and ordering. Anything that reads the bytes - a hash, a checksum, an encoding conversion, a byte length - sees the bytes that are actually stored. The values compare equal and are not the same value, and a column of hashes derived from them will not fold."
```

```quiz
id: nd-foreign-key-collations
question: "A parent column has a nondeterministic collation. A child table references it with a column collated C. What does CREATE TABLE do?"
options:
  - text: Refuses, because if either collation is nondeterministic both must be the same
    correct: true
  - text: Succeeds, because a foreign key compares values rather than collations
    correct: false
  - text: Succeeds, using the parent's collation for the check
    correct: false
  - text: Succeeds but the constraint is never enforced
    correct: false
explain: "A foreign key promises that every child value matches a parent value, and matches has to mean one thing. If the parent folds case and the child does not, two child rows the child considers distinct both point at one parent row, and a cascading update has no single right answer. The server rejects it before any data exists."
```

```quiz
id: nd-mysql-default
question: "A table is created in a stock MySQL 8.4 database with a plain varchar column and no collation named anywhere. How does that column compare two spellings of a name differing only in case?"
options:
  - text: Equal, because the default collation folds both case and accents
    correct: true
  - text: Unequal, because the default is byte order
    correct: false
  - text: Unequal, because the default folds accents but not case
    correct: false
  - text: It depends on the client's character set
    correct: false
explain: "The default is utf8mb4_0900_ai_ci - accent insensitive and case insensitive - so every varchar column in a stock database already folds both. A schema that needs abc and ABC to be different things has to say so explicitly, and one that forgot has been folding since it was created. This is the most important fact to carry when moving a schema between the two servers."
```

```mistakes
- mistake: Setting the comparison strength to level one and expecting two spellings to compare equal.
  fix: The strength decides what ICU ignores; the deterministic flag decides whether the server may call a tie equality. Without deterministic = false the tie is broken on bytes and the answer is false, with the case order coming out backwards as a bonus.
- mistake: Relying on the value a GROUP BY reports for a folded group.
  fix: It is one of the inputs, chosen by whichever row the aggregate met first, not a canonical form. If a label has to be stable, store the canonical spelling in its own column and group by that, or take min of the value so at least the choice is defined.
- mistake: Expecting md5, a digest or a byte length to fold the way the comparison does.
  fix: A collation governs comparison and ordering only. Everything that reads bytes sees the bytes that are stored, so a hash of two equal values differs. Fold explicitly with lower or unaccent before hashing if the hash has to match.
- mistake: Using the regular expression operators on a nondeterministic column.
  fix: They are refused outright, because a character class over a collation where several characters are one letter has no defined meaning. Plan the schema around it - either the column is nondeterministic and never searched with a regex, or it is deterministic and the folding happens in the query.
- mistake: Expecting a prefix LIKE on such a column to be indexable.
  fix: The pattern operator classes compare bytes, which is the thing the collation stopped doing, so they cannot be built. LIKE still folds correctly and reads the whole table every time. That cost is the price of the column, and it is worth knowing before the table is large.
- mistake: Pointing a foreign key at a nondeterministic parent from a column with a different collation.
  fix: It is rejected at CREATE TABLE with a detail saying that if either side is nondeterministic both have to be the same collation. Put the same collation on the referencing column, which also means a later change to the parent's collation is a change to every child.
- mistake: Assuming a child row's text equals the parent row's text because the foreign key is satisfied.
  fix: Satisfied means the collation considers them equal, which permits different bytes, different spellings and different byte lengths. A report that reads the child's value and a report that joins to the parent will print different strings for the same key, so pick which one is the display value deliberately.
- mistake: Writing extension keywords in a chosen order and expecting the catalog to echo it.
  fix: ICU sorts them alphabetically and drops redundant values, announcing both in one NOTICE. Read colllocale back after creating the collation and use whatever is there.
- mistake: Assuming a MySQL varchar compares case sensitively unless told otherwise.
  fix: The default collation is accent and case insensitive, so the folding is already on. It is also impossible to get accent insensitivity with case sensitivity there, because the fixed list has no ai_cs member, where PostgreSQL assembles that combination from a tag.
- mistake: Expecting SQLite's nocase to fold accents, or its LIKE to follow a column's collation.
  fix: nocase reaches exactly the twenty-six ASCII letters and nothing else. LIKE folds ASCII case regardless of any collation, controlled by a pragma, while GLOB never folds - two pattern operators on one value with opposite behaviour, neither consulting the column.
```

## Practice

```task
id: xn-four-combinations
title: Two dials, four collations, one grid
goal: |
  Work in `/home/learner/lab/nd-lab/grid`.

  Build four ICU collations on the root locale `und`, named `xn_ci`, `xn_as`, `xn_cs` and `xn_det`. Three are nondeterministic - one at comparison strength level one, one at level two, and one at level one with the case level re-enabled, which you must write in the long boolean form so that the server corrects you and you can keep the NOTICE. The fourth is at level one with the deterministic flag left at its default.

  Then ask each of the four the same two questions in one row - whether `leon` equals `Leon`, and whether `leon` equals the same word with an acute accent on the `o`, written with the `U&` escape form so your command stays ASCII. Label each line with the collation's name.

  Then read the four collations out of the catalog, and finally ask the fully folding collation and the deterministic one which of `leon` and `Leon` sorts first.

  Write four files:

  - `notice.txt`: one line, the NOTICE the long form earned.
  - `grid.txt`: four lines, `collation|case|accent`, in the order `xn_ci`, `xn_as`, `xn_cs`, `xn_det`.
  - `catalog.txt`: four lines, `name|locale|deterministic`, sorted by name.
  - `tie.txt`: two lines of `less|greater`, the folding collation then the deterministic one.
folder: /home/learner/lab/nd-lab/grid
setup: |
  mkdir -p /home/learner/lab/nd-lab/grid
  rm -f /home/learner/lab/nd-lab/grid/*.txt
  psql -q -c "DROP TABLE IF EXISTS xn_child" -c "DROP TABLE IF EXISTS xn_parent" -c "DROP TABLE IF EXISTS xn_t" >/dev/null 2>&1
  psql -q -c "DROP COLLATION IF EXISTS xn_ci" -c "DROP COLLATION IF EXISTS xn_as" -c "DROP COLLATION IF EXISTS xn_cs" -c "DROP COLLATION IF EXISTS xn_det" >/dev/null 2>&1
hints:
  - 'The case level keyword is kc, and the long boolean form is the keyword followed by -true. The strength keyword is ks and its values are level1 through level4.'
  - 'A shell for loop over the four names, each iteration running one psql, writes the grid in the order you listed them, and the name can be selected as a literal so each line is labelled.'
  - 'The deterministic flag is a clause in the parenthesised list beside provider and locale, and leaving it out is the same as writing true.'
checks:
  - name: The tag the server rewrote
    run: cd /home/learner/lab/nd-lab/grid && test -s notice.txt && cat notice.txt
    expect: |
      NOTICE:  using standard form "und-u-kc-ks-level1" for ICU locale "und-u-ks-level1-kc-true"
  - name: Four collations, two dials
    run: cd /home/learner/lab/nd-lab/grid && test -s grid.txt && cat grid.txt
    expect: |
      xn_ci|t|t
      xn_as|t|f
      xn_cs|f|t
      xn_det|f|f
  - name: What the catalog kept
    run: cd /home/learner/lab/nd-lab/grid && test -s catalog.txt && cat catalog.txt
    expect: |
      xn_as|und-u-ks-level2|f
      xn_ci|und-u-ks-level1|f
      xn_cs|und-u-kc-ks-level1|f
      xn_det|und-u-ks-level1|t
  - name: A tie, and a tie broken on bytes
    run: cd /home/learner/lab/nd-lab/grid && test -s tie.txt && cat tie.txt
    expect: |
      f|f
      f|t
solution: |
  cd /home/learner/lab/nd-lab/grid
  psql -c "CREATE COLLATION xn_cs (provider = icu, locale = 'und-u-ks-level1-kc-true', deterministic = false)" 2>&1 | grep '^NOTICE' > notice.txt
  psql -q -c "CREATE COLLATION xn_ci (provider = icu, locale = 'und-u-ks-level1', deterministic = false)" -c "CREATE COLLATION xn_as (provider = icu, locale = 'und-u-ks-level2', deterministic = false)" -c "CREATE COLLATION xn_det (provider = icu, locale = 'und-u-ks-level1')"
  for c in xn_ci xn_as xn_cs xn_det; do psql -q -tA -F '|' -c "select '$c', 'leon' = 'Leon' collate $c, 'leon' = ('le' || U&'\00F3' || 'n') collate $c"; done > grid.txt
  psql -q -tA -F '|' -c "select collname, colllocale, collisdeterministic from pg_collation where collname in ('xn_ci', 'xn_as', 'xn_cs', 'xn_det') order by collname" > catalog.txt
  psql -q -tA -F '|' -c "select 'leon' < 'Leon' collate xn_ci, 'leon' > 'Leon' collate xn_ci" > tie.txt
  psql -q -tA -F '|' -c "select 'leon' < 'Leon' collate xn_det, 'leon' > 'Leon' collate xn_det" >> tie.txt
  cat notice.txt grid.txt catalog.txt tie.txt
```

```task
id: xn-one-name-four-spellings
title: One name, four spellings, and the constraint that notices
goal: |
  Work in `/home/learner/lab/nd-lab/fold`. The setup has created the fully folding collation `xn_ci` for you.

  Build a table `xn_t` with one column `n` collated `xn_ci`, and insert five rows - `Leon`, `leon`, `LEON`, the same word with an acute accent on the `o` written with the `U&` escape form, and `Mia`.

  Then ask three questions and collect one refusal.

  Find every row equal to the lowercase unaccented spelling and record the hex of each, sorted. Group the table by the column and record the hex of each group's value with its count, largest group first. Count the distinct values and the rows. Then try to build a unique index on the column and keep the first two lines of what comes back.

  Write four files:

  - `found.txt`: the hex of each matching row, one per line, sorted ascending.
  - `groups.txt`: two lines of `hex|count`, largest count first.
  - `counts.txt`: one line, `distinct|total`.
  - `refused.txt`: two lines, the refusal and its detail.
folder: /home/learner/lab/nd-lab/fold
setup: |
  mkdir -p /home/learner/lab/nd-lab/fold
  rm -f /home/learner/lab/nd-lab/fold/*.txt
  psql -q -c "DROP TABLE IF EXISTS xn_child" -c "DROP TABLE IF EXISTS xn_parent" -c "DROP TABLE IF EXISTS xn_t" >/dev/null 2>&1
  psql -q -c "DROP COLLATION IF EXISTS xn_ci" >/dev/null 2>&1
  psql -q -c "CREATE COLLATION xn_ci (provider = icu, locale = 'und-u-ks-level1', deterministic = false)" >/dev/null 2>&1
hints:
  - 'encode of convert_to with UTF8 and hex turns a value into its bytes as ASCII text, which keeps an accented row printable.'
  - 'The equality query needs its own order by on the hex, because the four matching rows tie under the collation and would otherwise come back in whatever order the scan produced.'
  - 'A unique index over a column whose values already collide cannot be built, and the detail names one of the colliding keys.'
checks:
  - name: One literal, four rows
    run: cd /home/learner/lab/nd-lab/fold && test -s found.txt && cat found.txt
    expect: |
      4c454f4e
      4c656f6e
      4c65c3b36e
      6c656f6e
  - name: Five rows, two groups
    run: cd /home/learner/lab/nd-lab/fold && test -s groups.txt && cat groups.txt
    expect: |
      4c656f6e|4
      4d6961|1
  - name: Distinct counts the collation's way
    run: cd /home/learner/lab/nd-lab/fold && test -s counts.txt && cat counts.txt
    expect: |
      2|5
  - name: The index that cannot be built
    run: cd /home/learner/lab/nd-lab/fold && test -s refused.txt && cat refused.txt
    expect: |
      ERROR:  could not create unique index "xn_t_u"
      DETAIL:  Key (n)=(Leon) is duplicated.
solution: |
  cd /home/learner/lab/nd-lab/fold
  psql -q -c "create table xn_t (n text collate xn_ci)" -c "insert into xn_t values ('Leon'), ('leon'), ('LEON'), ('Le' || U&'\00F3' || 'n'), ('Mia')"
  psql -q -tA -c "select encode(convert_to(n, 'UTF8'), 'hex') from xn_t where n = 'leon' order by 1" > found.txt
  psql -q -tA -F '|' -c "select encode(convert_to(n, 'UTF8'), 'hex'), count(*) from xn_t group by n order by 2 desc" > groups.txt
  psql -q -tA -F '|' -c "select count(distinct n), count(*) from xn_t" > counts.txt
  psql -c "create unique index xn_t_u on xn_t (n)" 2>&1 | head -2 > refused.txt
  cat found.txt groups.txt counts.txt refused.txt
```

```task
id: xn-the-bill
title: The refusals, the bytes, and a key that is not the text
goal: |
  Work in `/home/learner/lab/nd-lab/bill`. The setup has created the folding collation `xn_ci` and the table `xn_t` from the previous task.

  Collect the two refusals that a nondeterministic collation produces. Run a regular expression match against the column and keep the first line. Then try to build an index on the column with the pattern operator class and keep the first line of that too. Both lines go in one file.

  Then show that the folding does not reach the bytes - in one row, compare the md5 of two spellings of the name, compare the upper of the same two, and take the octet length of the accented spelling.

  Then build a parent table `xn_parent` whose column is collated `xn_ci` and unique, holding the accented spelling, and try to reference it from a child table `xn_child` whose column is collated `C`. Keep the first two lines of the refusal.

  Finally give the child the same collation as the parent, insert the fully capitalised unaccented spelling into it, and print the hex of the parent's row beside the hex of the child's row.

  Write four files:

  - `regex.txt`: two lines, the regular expression refusal and the operator class refusal.
  - `bytes.txt`: one line, `md5_equal|upper_equal|accented_bytes`.
  - `fk.txt`: two lines, the refusal and its detail.
  - `pair.txt`: one line, `parent_hex|child_hex`.
folder: /home/learner/lab/nd-lab/bill
setup: |
  mkdir -p /home/learner/lab/nd-lab/bill
  rm -f /home/learner/lab/nd-lab/bill/*.txt
  psql -q -c "DROP TABLE IF EXISTS xn_child" -c "DROP TABLE IF EXISTS xn_parent" -c "DROP TABLE IF EXISTS xn_t" >/dev/null 2>&1
  psql -q -c "DROP COLLATION IF EXISTS xn_ci" >/dev/null 2>&1
  psql -q -c "CREATE COLLATION xn_ci (provider = icu, locale = 'und-u-ks-level1', deterministic = false)" >/dev/null 2>&1
  psql -q -c "create table xn_t (n text collate xn_ci)" -c "insert into xn_t values ('Leon'), ('leon'), ('LEON'), ('Le' || U&'\00F3' || 'n'), ('Mia')" >/dev/null 2>&1
hints:
  - 'Both refusals are single lines, so head -1 on each and a redirect that appends for the second one builds the file.'
  - 'octet_length counts bytes where length counts characters, and an accented letter outside ASCII is two bytes in UTF-8.'
  - 'The foreign key refusal arrives at CREATE TABLE, before any row exists, and its detail names both collations and states the rule.'
checks:
  - name: Two things it will not do
    run: cd /home/learner/lab/nd-lab/bill && test -s regex.txt && cat regex.txt
    expect: |
      ERROR:  nondeterministic collations are not supported for regular expressions
      ERROR:  nondeterministic collations are not supported for operator class "text_pattern_ops"
  - name: The folding stops at the bytes
    run: cd /home/learner/lab/nd-lab/bill && test -s bytes.txt && cat bytes.txt
    expect: |
      f|t|5
  - name: Both sides have to name one collation
    run: cd /home/learner/lab/nd-lab/bill && test -s fk.txt && cat fk.txt
    expect: |
      ERROR:  foreign key constraint "xn_child_n_fkey" cannot be implemented
      DETAIL:  Key columns "n" of the referencing table and "n" of the referenced table have incompatible collations: "C" and "xn_ci".  If either collation is nondeterministic, then both collations have to be the same.
  - name: A satisfied key whose two sides are different text
    run: cd /home/learner/lab/nd-lab/bill && test -s pair.txt && cat pair.txt
    expect: |
      4c65c3b36e|4c454f4e
solution: |
  cd /home/learner/lab/nd-lab/bill
  psql -q -tA -c "select count(*) from xn_t where n ~ '^le'" 2>&1 | head -1 > regex.txt
  psql -c "create index xn_t_p on xn_t (n text_pattern_ops)" 2>&1 | head -1 >> regex.txt
  psql -q -tA -F '|' -c "select md5('Leon' collate xn_ci) = md5('leon' collate xn_ci), upper('Leon' collate xn_ci) = upper('leon' collate xn_ci), octet_length('Le' || U&'\00F3' || 'n' collate xn_ci)" > bytes.txt
  psql -q -c "create table xn_parent (n text collate xn_ci unique)" -c "insert into xn_parent values ('Le' || U&'\00F3' || 'n')"
  psql -c "create table xn_child (n text collate \"C\" references xn_parent(n))" 2>&1 | head -2 > fk.txt
  psql -q -c "create table xn_child (n text collate xn_ci references xn_parent(n))" -c "insert into xn_child values ('LEON')"
  psql -q -tA -F '|' -c "select (select encode(convert_to(n, 'UTF8'), 'hex') from xn_parent), (select encode(convert_to(n, 'UTF8'), 'hex') from xn_child)" > pair.txt
  cat regex.txt bytes.txt fk.txt pair.txt
```
