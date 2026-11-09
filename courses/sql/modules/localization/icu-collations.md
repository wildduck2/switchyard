---
id: icu-collations
title: "ICU collations"
summary: "The last two lessons both began by making the operating system produce a locale - generating it, restarting the server, importing it into the catalog. This one does not. ICU is a library compiled into the server, it ships its own locale data, and a collation built on it needs nothing installed and nothing restarted. In exchange it takes a tag that can ask for things libc cannot express at all: numbers sorted as numbers, a German phone book order, a comparison that ignores case, a sort that ignores punctuation, and rules you write yourself. This lesson builds each of those, reads what the catalog recorded, finds the one place ICU accepts nonsense where libc refuses it, and ends on the same index that the previous lesson ended on."
minutes: 50
objectives:
  - Say what the ICU provider is, and why it needs nothing installed in the operating system
  - Read an ICU collation out of the catalog and name the locale, the encoding and the version
  - Create an ICU collation from a locale tag, and from a tag with extension keywords
  - Sort numbers as numbers, and say why the default does not
  - Apply a second collation type to the same language, and compare it with the libc one
  - Weaken a comparison to one level, and say why two strings that tie are still not equal
  - Write collation rules by hand, and read them back out of the catalog
  - Explain the warning a bad ICU locale earns, and how to turn it into a refusal
sources:
  - title: "PostgreSQL collation support"
    url: https://www.postgresql.org/docs/18/collation.html
  - title: "PostgreSQL CREATE COLLATION"
    url: https://www.postgresql.org/docs/18/sql-createcollation.html
resources:
  - kind: reference
    title: "ICU locale and keyword documentation"
    url: https://unicode-org.github.io/icu/userguide/locale/
  - kind: reference
    title: "Unicode collation algorithm"
    url: https://www.unicode.org/reports/tr10/
  - kind: reference
    title: "MySQL unicode character sets"
    url: https://dev.mysql.com/doc/refman/8.4/en/charset-unicode-sets.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

Both of the last two lessons started the same way. Ask the server for German, get refused. Generate the locale. Restart the cluster, because the C library had mapped the old locale archive into the postmaster. Ask again, get it. Import the locale into the catalog as a collation before a column can name it.

That whole sequence is the cost of borrowing sort orders from the operating system. The rules live in files that belong to the machine, a package manager owns them, their version is the C library's version, and two machines that both say they run Linux can disagree about them.

There is a second provider, and it does none of that. ICU - International Components for Unicode - is a library the server is compiled against, and it carries its own locale data inside itself. Nothing has to be generated. Nothing has to be restarted. And because its data is Unicode's own, the rules it offers are richer than anything `LC_COLLATE` can name: a tag can ask for numbers to sort as numbers, for a German phone book order rather than a dictionary order, for a comparison that ignores case, or for one that ignores punctuation. You can also hand it rules you wrote yourself.

This lesson builds all of those, and then ends where the last lesson ended, on an index - because none of the richness changes that part.

## A library, not the operating system

Whether the server has ICU at all is a build-time decision, and the record of it is in the configure line the server was built with. [[the-catalogs]] has the general shape of reading build facts out of `pg_config`; here one flag is the whole question.
```console runnable
$ psql -tA -c "select setting from pg_config where name = 'CONFIGURE'" | tr ' ' '\n' | grep -i icu
'--with-icu'
```

That is a build flag, not a runtime one. A PostgreSQL compiled without it has no ICU provider at all and no ICU collations in its catalog, and no amount of installing packages afterwards adds them - the library is linked in or it is not. On the Debian and Ubuntu packages, and on the official container images, it is linked in.

What it brings with it is a large catalog. Count the collations whose provider is ICU:
```console runnable
$ psql -tA -c "select count(*) from pg_collation where collprovider = 'i'"
908
```

Nine hundred and eight. The previous lesson counted seven collations that were not ICU, which is the ratio that matters: almost every collation a stock cluster has came from this library, and `initdb` created them all by walking the list of locales ICU knows about.

Their names follow a convention. Look at three of them:
```console runnable
$ psql -tA -F '|' -c "select collname, collencoding, colllocale, collversion, collisdeterministic from pg_collation where collname in ('unicode', 'und-x-icu', 'de-DE-x-icu') order by collname"
de-DE-x-icu|-1|de-DE|153.136|t
und-x-icu|-1|und|153.136|t
unicode|-1|und|153.136|t
```

Four things to read there.

The name ends in `-x-icu`. That suffix is not part of the locale - it is a tag PostgreSQL appends so that an ICU collation and a libc collation for the same language cannot collide in the catalog. The previous lesson imported a libc collation called `de_DE`; this one is `de-DE-x-icu`. The locale itself, in `colllocale`, is `de-DE` with no suffix.

The locale spelling is different too. libc wants `de_DE.utf8`: underscore, and a codeset. ICU wants `de-DE`: hyphen, and no codeset at all. That is not a cosmetic difference, it is the first visible consequence of the next point.

`collencoding` is `-1`. For a libc collation that column holds an encoding number - the previous lesson read `6` for `C.utf8`, which is UTF8 - and the collation is usable only in a database of that encoding, because the C library's rules are defined over bytes in a particular codeset. ICU works on Unicode code points, so one ICU collation is valid in every encoding the server supports. `-1` is the catalog's way of writing "any".

`collversion` is `153.136`, and that is ICU's version, not the C library's. The previous lesson read `2.43` for a libc collation, which was glibc's version. The server records whichever one applies so that it can notice later if the rules underneath an index have changed - which is what one of the lessons after this one is entirely about.

`collisdeterministic` is `t` for all three. Hold on to that; the next lesson is about the collations where it is not.

One more number, because it says something about where the rules come from:
```console runnable
$ psql -tA -F '|' -c "select count(*) filter (where collversion = '153.136') as plain, count(*) filter (where collversion like '153.136.%') as tailored from pg_collation where collprovider = 'i'"
554|354
```

Five hundred and fifty-four of the nine hundred and eight carry the bare version `153.136`, and three hundred and fifty-four carry a version with a third component. The third component is the version of that locale's *tailoring* - the list of exceptions by which this language differs from Unicode's default order. A locale with no third component has no tailoring at all: it sorts exactly as the root locale does, and its entry exists only so that a column can name the language. `de-DE` above is one of those. German dictionary order *is* the default Unicode order.

That is a genuinely useful fact. If two locales have the same tailoring version and no tailoring, they sort identically, and choosing between them is documentation rather than behaviour.

## A name of your own

You can create an ICU collation the same way the previous lesson created a libc one, with `CREATE COLLATION` and a provider and a locale. Watch what it does *not* need:
```console runnable
$ psql -c "CREATE COLLATION ic_de (provider = icu, locale = 'de-DE')"
CREATE COLLATION
```

No `locale-gen`. No `pg_ctlcluster restart`. No `pg_import_system_collations`. The locale `de-DE` was never installed on this machine - the previous lesson had to generate `de_DE.UTF-8` before libc would admit it existed, and `locale -a` still lists only a handful of locales. ICU has the data compiled in, so the statement is a catalog insert and nothing more.

Read the row back:
```console runnable
$ psql -tA -F '|' -c "select collname, collprovider, collencoding, colllocale, collversion from pg_collation where collname = 'ic_de'"
ic_de|i|-1|de-DE|153.136
```

It is the same row as `de-DE-x-icu` above, under a different name: provider `i`, encoding `-1`, locale `de-DE`, version `153.136`. Creating your own name for a locale ICU already knew about buys you exactly the indirection the previous lesson described - the columns say `ic_de`, and what `ic_de` means is one `CREATE COLLATION` you can change.

## What the tag can ask for

The locale is not just a language and a region. It is a BCP 47 language tag, and BCP 47 has an extension mechanism: after `-u-` you can write keyword and value pairs that change how the locale behaves. ICU reads four of them that matter for sorting.

Start with `kn`, which means numeric ordering. Ask for it with the value `true`:
```console runnable
$ psql -c "CREATE COLLATION ic_num (provider = icu, locale = 'en-US-u-kn-true')" 2>&1 | head -3
NOTICE:  using standard form "en-US-u-kn" for ICU locale "en-US-u-kn-true"
CREATE COLLATION
```

The statement succeeded, but it corrected you first. `NOTICE` is the lowest of the message levels that reach a client by default, and it is telling you that `-u-kn-true` is not the canonical spelling - for a boolean keyword, naming the keyword is enough. What got stored is the standard form:
```console runnable
$ psql -tA -F '|' -c "select collname, colllocale from pg_collation where collname = 'ic_num'"
ic_num|en-US-u-kn
```

`en-US-u-kn`, with the `-true` gone. This matters more than it looks: the tag in `colllocale` is what the server compares when it needs to know whether two collations are the same, and it is what a dump writes out. Writing the long form once and getting the short form back is fine. Writing the long form in a migration and then grepping for it in the catalog is a bad afternoon.

Now the behaviour. Three strings with numbers in them, sorted under the new collation:
```console runnable
$ psql -q -tA -c "select string_agg(w, ',' order by w collate ic_num) from (values ('item2'), ('item10'), ('item1')) v(w)"
item1,item2,item10
```

`item1`, `item2`, `item10`. That is what a person means by sorted. Compare with byte order:
```console runnable
$ psql -q -tA -c "select string_agg(w, ',' order by w collate \"C\") from (values ('item2'), ('item10'), ('item1')) v(w)"
item1,item10,item2
```

`item1`, `item10`, `item2` - because the fourth character is compared as a character, and `1` is less than `2`, so every string beginning `item1` precedes every string beginning `item2` regardless of what follows. This is the single most commonly reported sorting bug in every database that has ever existed, and `kn` is a one-word fix for it. It is not free: the comparison has to find digit runs and compare them as numbers, which is slower than comparing characters, and an index in a `kn` collation is no use to a query that wants plain order. But it is a fix, and it lives in the collation rather than in every `ORDER BY` in the application.

Next, `co`, which selects a collation *type* - an alternative ordering that a locale defines for a particular purpose. German defines one called `phonebk`:
```console runnable
$ psql -c "CREATE COLLATION ic_pb (provider = icu, locale = 'de-DE-u-co-phonebk')"
CREATE COLLATION
```

To see what it changed, sort three German words where one begins with an umlaut. Output as hex, because this lesson's output is ASCII and the umlaut is not - `c3a4` is the two UTF-8 bytes of a lowercase a-umlaut, so `c3a47a` is that letter followed by `z`, `6166` is `af`, and `627a` is `bz`. First under the plain German collation:
```console runnable
$ psql -q -tA -c "select string_agg(encode(convert_to(w,'UTF8'),'hex'), ',' order by w collate ic_de) from (values (U&'\00E4' || 'z'), ('af'), ('bz')) v(w)"
6166,c3a47a,627a
```

`af`, then the umlaut word, then `bz`. Standard German dictionary order treats a-umlaut as a variant of `a`: it sorts among the a-words, after plain `a` but before `b`. Now the phone book order:
```console runnable
$ psql -q -tA -c "select string_agg(encode(convert_to(w,'UTF8'),'hex'), ',' order by w collate ic_pb) from (values (U&'\00E4' || 'z'), ('af'), ('bz')) v(w)"
c3a47a,6166,627a
```

The umlaut word moved to the front. Phone book order treats a-umlaut as `ae` - two letters - so the word sorts as if it were spelled `aez`, which comes after `af`... except that it did not, it came before. Look again: the comparison is `aez` against `af`, and `e` is less than `f`, so `aez` sorts first. Both orders are correct German. They are correct for different purposes, which is why the locale defines both and makes you pick.

And here is the comparison the lesson is really for. The same three words under the libc German collation that the previous lesson imported:
```console runnable
$ psql -q -tA -c "select string_agg(encode(convert_to(w,'UTF8'),'hex'), ',' order by w collate \"de_DE.utf8\") from (values (U&'\00E4' || 'z'), ('af'), ('bz')) v(w)"
6166,c3a47a,627a
```

Identical to ICU's plain `de-DE`. For this sample, on this machine, glibc's German and ICU's German agree - which they should, because both are implementing the same dictionary order. What libc has no way to express is the other one. There is no `LC_COLLATE` value for German phone book order, no locale you can generate to get it, and no argument you can pass to `CREATE COLLATION` with `provider = libc` that produces it. The tailoring exists in Unicode's data and ICU is the only provider that can reach it.

Third keyword: `ks`, the comparison *strength*, which says how many levels of difference to look at. Unicode's collation algorithm compares in levels - primary is the base letter, secondary is the accent, tertiary is the case - and `ks-level1` says to stop after the first:
```console runnable
$ psql -c "CREATE COLLATION ic_s1 (provider = icu, locale = 'de-DE-u-ks-level1')"
CREATE COLLATION
```

Now compare two spellings of a name that differ only in case:
```console runnable
$ psql -q -tA -F '|' -c "select 'ana' = 'Ana' collate ic_s1, 'ana' > 'Ana' collate ic_s1, 'Ana' < 'anb' collate ic_s1"
f|t|t
```

Read those three results carefully, because the first one is the surprise. Equality said `f`: the two strings are *not* equal, even though the collation was told to ignore everything but the base letters. And then `'ana' > 'Ana'` said `t`, so the collation does have an opinion about their order, and it put the capitalised one first.

What happened is that `collisdeterministic` is still `t`. A deterministic collation in PostgreSQL promises that two strings compare equal only if their bytes are identical; when the collation itself reports a tie, the server breaks it by comparing bytes. So `ks-level1` made the primary comparison tie, the byte comparison took over, and `A` is `0x41` against `a` at `0x61`. The third result, `'Ana' < 'anb'` as `t`, shows the primary comparison doing its job: those two differ in their base letters, `a` against `b`, so no tiebreak was needed and case was genuinely ignored.

For contrast, the full-strength German collation on the same pair:
```console runnable
$ psql -q -tA -F '|' -c "select 'ana' = 'Ana' collate ic_de, 'ana' < 'Ana' collate ic_de, 'Ana' < 'anb' collate ic_de"
f|t|t
```

Also `f` for equality, but `'ana' < 'Ana'` is `t` - lowercase first. That is a real tertiary-level rule, not a byte tiebreak, and it is the opposite of what the byte order produced. So weakening the collation to level 1 did not make case insensitive comparison; it made case *ignored by the collation* and then handed the question to the bytes, which have their own opinion and the opposite one.

Making `'ana' = 'Ana'` actually return true requires turning off the determinism promise, and that has consequences large enough to be the next lesson.

Fourth keyword: `ka`, alternate handling, which decides whether punctuation and spaces count as differences at the primary level. The value `shifted` demotes them:
```console runnable
$ psql -c "CREATE COLLATION ic_sh (provider = icu, locale = 'und-u-ka-shifted')"
CREATE COLLATION
```

Two strings, one with a hyphen in the middle. Under the root locale, where punctuation is a normal character:
```console runnable
$ psql -q -tA -c "select string_agg(w, ',' order by w collate \"und-x-icu\") from (values ('ab-cz'), ('abcd')) v(w)"
ab-cz,abcd
```

`ab-cz` first, because `-` is `0x2d` and `c` is `0x63`, so the hyphen loses to any letter at the third position. Under the shifted collation:
```console runnable
$ psql -q -tA -c "select string_agg(w, ',' order by w collate ic_sh) from (values ('ab-cz'), ('abcd')) v(w)"
abcd,ab-cz
```

The order reversed. With punctuation demoted, the primary comparison is between `abcz` and `abcd`, the hyphen having been set aside, and `abcd` wins at the fourth letter. This is the rule you want for anything people type with optional punctuation - part numbers, phone numbers, names with apostrophes - and the rule you do not want when the punctuation is meaningful.

## Rules of your own

If none of the locales and none of the keywords produce the order you need, you can write the rules. `CREATE COLLATION` takes a `rules` clause holding ICU tailoring syntax - the same syntax the locale data itself is written in. The smallest useful example moves one letter:
```console runnable
$ psql -c "CREATE COLLATION ic_r (provider = icu, locale = 'und', rules = '&a < g')"
CREATE COLLATION
```

`&a < g` reads as: starting at `a`, the next letter is `g`. Everything else keeps its place. So:
```console runnable
$ psql -q -tA -c "select string_agg(w, ',' order by w collate ic_r) from (values ('a'), ('b'), ('g'), ('z')) v(w)"
a,g,b,z
```

`a`, `g`, `b`, `z`. The `g` moved to sit immediately after `a`, and `b` and `z` stayed where they were relative to each other. Without the rules, the same four letters under the same root locale:
```console runnable
$ psql -q -tA -c "select string_agg(w, ',' order by w collate \"und-x-icu\") from (values ('a'), ('b'), ('g'), ('z')) v(w)"
a,b,g,z
```

`a`, `b`, `g`, `z`. The rules clause is the entire difference.

The syntax goes a long way beyond this - it can declare that two characters are equal at a given level, insert characters that the locale does not know, reorder whole scripts - and the ICU documentation in this lesson's resources is the reference for it. What matters here is that the server stores it:
```console runnable
$ psql -tA -F '|' -c "select collname, colllocale, collicurules from pg_collation where collname in ('ic_num', 'ic_r', 'ic_s1') order by collname"
ic_num|en-US-u-kn|
ic_r|und|&a < g
ic_s1|de-DE-u-ks-level1|
```

Three collations, three different columns carrying the information. `ic_num` has its keyword folded into `colllocale`, because a keyword is part of the locale tag. `ic_s1` likewise. `ic_r` has a plain locale of `und` - the Unicode name for the root, language unspecified - and its rules sitting in `collicurules` as the text you typed. A dump writes both columns back out, so a collation with rules survives a restore; a collation with rules the ICU version in the target cluster rejects does not.

## The same collation changes upper()

A collation in PostgreSQL carries the case and character classification rules as well as the sort order, and when those rules disagree between languages, functions see it. The famous case is Turkish, where the uppercase of a dotted `i` is a dotted capital `I` - a different character from the plain capital `I` that every other language uses.
```console runnable
$ psql -q -tA -F '|' -c "select 'i' < 'j' collate \"tr-x-icu\", encode(convert_to(upper('i' collate \"tr-x-icu\"), 'UTF8'), 'hex'), encode(convert_to(upper('i'), 'UTF8'), 'hex')"
t|c4b0|49
```

Three results. `'i' < 'j'` is `t`, so Turkish has not done anything strange to the alphabet's order here. Then `upper('i')` under the Turkish collation produced `c4b0` - the two UTF-8 bytes of U+0130, LATIN CAPITAL LETTER I WITH DOT ABOVE - and the same call with no collation produced `49`, which is ASCII `I`.

That is one character of difference and it is enough to break a login. An application that folds a username to uppercase for comparison, running against a Turkish-collated column, produces a string that does not match the one the same code produced yesterday against a default-collated column. The previous lesson made the same point from the other direction with `lower('I') = 'i'` returning true and noted it is famously false in Turkish; this is the demonstration.

Turkish is also a locale with real tailoring, which the version shows:
```console runnable
$ psql -tA -F '|' -c "select collname, colllocale, collversion from pg_collation where collprovider = 'i' and collname like 'tr%' order by collname"
tr-CY-x-icu|tr-CY|153.136.48
tr-TR-x-icu|tr-TR|153.136.48
tr-x-icu|tr|153.136.48
```

All three Turkish collations carry `153.136.48` - the third component that `de-DE` did not have. Turkish genuinely differs from the root order, so it has a tailoring, and that tailoring has its own version.

## When ICU does not refuse

Everything above makes ICU look strictly better than libc. Here is the place where it is worse.

Ask for a locale that does not exist:
```console runnable
$ psql -c "CREATE COLLATION ic_bad (provider = icu, locale = 'nonsense-locale')" 2>&1 | head -4
WARNING:  ICU locale "nonsense-locale" has unknown language "nonsense"
HINT:  To disable ICU locale validation, set the parameter "icu_validation_level" to "disabled".
CREATE COLLATION
```

Read the last line. `CREATE COLLATION` - it succeeded. The `WARNING` says the language is unknown, the `HINT` names the parameter that controls whether you get told at all, and then the statement went through and the catalog has a collation in it.

What does it sort like?
```console runnable
$ psql -q -tA -F '|' -c "select string_agg(w, ',' order by w collate ic_bad) from (values ('a'), ('B'), ('c')) v(w)"
a,B,c
```

`a`, `B`, `c`. That is the root locale's order - the same order `und-x-icu` gives. ICU parsed the tag, found nothing it recognised, and fell back to the root. Which means a typo in a locale tag produces a working collation with the wrong rules, announced by a message that scrolls past in a migration log.

The parameter the hint named is a setting:
```console runnable
$ psql -tA -F '|' -c "select name, setting, context from pg_settings where name = 'icu_validation_level'"
icu_validation_level|warning|user
```

`warning` is the default, and its context is `user`, so any session can change it. [[configuration]] covers the levels in general; what matters here is that one of the values turns this from a warning into a refusal:
```console runnable
$ psql -q -c "DROP COLLATION ic_bad" && psql -c "set icu_validation_level = 'error'" -c "CREATE COLLATION ic_bad (provider = icu, locale = 'nonsense-locale')" 2>&1 | head -3
SET
ERROR:  ICU locale "nonsense-locale" has unknown language "nonsense"
HINT:  To disable ICU locale validation, set the parameter "icu_validation_level" to "disabled".
```

`ERROR`, and no collation created. If you are writing migrations that name ICU locales, setting this to `error` at the top of the migration converts a silent wrong answer into a failed deploy, which is the trade you want. The other direction, `disabled`, exists for the case where you know the tag is valid and ICU's validation data is older than the tag.

For comparison, the same mistake with the libc provider:
```console runnable
$ psql -c "CREATE COLLATION ic_bad2 (provider = libc, locale = 'nonsense-locale')" 2>&1 | head -2
ERROR:  could not create locale "nonsense-locale": No such file or directory
DETAIL:  The operating system could not find any locale data for the locale name "nonsense-locale".
```

`ERROR`, unconditionally, with a `DETAIL` that says exactly what it looked for and did not find. libc cannot fall back to a root locale because there is no such thing - a locale is a file on disk, and the file is absent. The provider with the poorer rules has the better failure mode.

## The index, and the version

Everything the previous lesson said about indexes and collations is true here, and the mechanism does not care which provider the collation came from. Build a table with an ICU-collated column, index it, and let [[explain-and-the-planner]] show what the index is worth. The `vacuum analyze` rather than a plain `analyze` is deliberate - an index-only scan needs the visibility map, and only a vacuum sets it.
```console runnable
$ psql -q -c "create table ic_big (w text collate ic_de)" -c "insert into ic_big select md5(g::text) from generate_series(1, 200000) g" -c "create index ic_big_w on ic_big (w)" -c "vacuum analyze ic_big" && psql -tA -F '|' -c "select count(*), pg_size_pretty(pg_relation_size('ic_big_w')) from ic_big"
200000|11 MB
```

Two hundred thousand rows and an eleven megabyte index. The index has a collation of its own, taken from the column:
```console runnable
$ psql -tA -F '|' -c "select i.relname, c.collname, c.collprovider from pg_index x join pg_class i on i.oid = x.indexrelid join pg_collation c on c.oid = x.indcollation[0] where x.indrelid = 'ic_big'::regclass"
ic_big_w|ic_de|i
```

`ic_de`, provider `i`. The `[0]` subscript is not a typo - `indcollation` is an `oidvector`, and those are zero based, so the first indexed column's collation is at zero and `[1]` quietly returns nothing.

Ask for the order the index is in:
```console runnable
$ psql -q -c "set max_parallel_workers_per_gather = 0" -c "explain (costs off) select w from ic_big order by w limit 5"
                   QUERY PLAN
------------------------------------------------
 Limit
   ->  Index Only Scan using ic_big_w on ic_big
(2 rows)
```

`Index Only Scan`, no sort step, five rows read. Now ask for the phone book order over the same rows:
```console runnable
$ psql -q -c "set max_parallel_workers_per_gather = 0" -c "explain (costs off) select w from ic_big order by w collate ic_pb limit 5"
            QUERY PLAN
-----------------------------------
 Limit
   ->  Sort
         Sort Key: w COLLATE ic_pb
         ->  Seq Scan on ic_big
(4 rows)
```

A full `Seq Scan` and a `Sort` over two hundred thousand rows to return five. Same table, same column, same data, different collation - and the eleven megabyte index contributed nothing. [[indexes]] is where this generalises, but the specific lesson is worth repeating because ICU makes it easier to hit: the keywords are so cheap to write that a query ends up with a `COLLATE` clause nobody indexed for.

One last column, which is the hook into a lesson two from here:
```console runnable
$ psql -tA -F '|' -c "select collname, collversion, pg_collation_actual_version(oid) from pg_collation where collname in ('ic_de', 'ic_pb', 'de_DE.utf8') order by collname"
de_DE.utf8|2.43|2.43
ic_de|153.136|153.136
ic_pb|153.136.48|153.136.48
```

`collversion` is what the catalog recorded when the collation was created. `pg_collation_actual_version` asks the provider what version it is *now*. Here they match for all three, including the libc one at `2.43`, so nothing has moved. When they stop matching - because the machine was upgraded, or the image was rebuilt on a newer base - every index built in that collation is sorted by rules the server no longer has, and the server will tell you so. That is the whole subject of the lesson on a collation change breaking an index.

## Other engines

MySQL ships Unicode collations with the same tailorings, named rather than tagged. The `0900` in the name is the Unicode version, and the language is a component of the name:
```console runnable
$ mysql learner -N -B -e "select collation_name, is_default from information_schema.collations where collation_name like 'utf8mb4_de%' or collation_name like 'utf8mb4_tr%' order by collation_name"
utf8mb4_de_pb_0900_ai_ci
utf8mb4_de_pb_0900_as_cs
utf8mb4_tr_0900_ai_ci
utf8mb4_tr_0900_as_cs
```

There is the German phone book order - `de_pb` - and Turkish, each in an accent-and-case-insensitive and an accent-and-case-sensitive variant. What there is no name for is numeric ordering:
```console runnable
$ mysql learner -N -B -e "set names utf8mb4; select group_concat(w order by w collate utf8mb4_0900_ai_ci) from (select 'item2' as w union all select 'item10' union all select 'item1') v"
item1,item10,item2
```

`item1`, `item10`, `item2`. MySQL has no equivalent of `kn`; the fix there is a generated column or an expression in the `ORDER BY`, not a collation. The phone book order, though, works exactly as PostgreSQL's does:
```console runnable
$ mysql learner -N -B -e "set names utf8mb4; create table ic_m (w varchar(10) charset utf8mb4); insert into ic_m values (0xC3A47A), ('af'), ('bz'); select group_concat(hex(w) order by w collate utf8mb4_0900_ai_ci) from ic_m; select group_concat(hex(w) order by w collate utf8mb4_de_pb_0900_ai_ci) from ic_m"
6166,C3A47A,627A
C3A47A,6166,627A
```

`6166,C3A47A,627A` under the default and `C3A47A,6166,627A` under the phone book collation - the same two orders, from the same Unicode data, reached by naming a collation instead of writing a tag. Note the `set names utf8mb4` at the front: the client's character set defaults to `latin1` here, and a `utf8mb4` collation applied to a `latin1` literal is refused.

Where MySQL differs sharply is how far the collation reaches:
```console runnable
$ mysql learner -N -B -e "set names utf8mb4; select hex(upper('i' collate utf8mb4_tr_0900_ai_ci)), hex(upper('i'))" 2>&1 | head -3
49	49
```

`49` and `49` - the same answer both times. MySQL's `UPPER` takes its case mapping from the *character set*, not from the collation, so a Turkish collation does not give Turkish casing. PostgreSQL's did, two sections ago. If you are porting an application that relies on either behaviour, this is a difference that produces wrong data rather than an error.

SQLite has none of this. ICU support is an optional compile-time extension, and the standard builds do not include it:
```console runnable
$ cd /home/learner/lab && sqlite3 ic.db "select icu_load_collation('de_DE', 'de')" 2>&1 | head -2
Error: in prepare, no such function: icu_load_collation
  select icu_load_collation('de_DE', 'de')
```

No function, so no ICU. What is left is the same five collations the previous lessons found:
```console runnable
$ cd /home/learner/lab && sqlite3 ic.db "pragma collation_list" | head -6
0|decimal
1|uint
2|RTRIM
3|NOCASE
4|BINARY
```

`decimal` and `uint` are numeric helpers rather than text orders, `RTRIM` ignores trailing spaces, `NOCASE` folds the twenty-six ASCII letters and nothing else, and `BINARY` is byte order. For anything beyond that, SQLite's answer is that the application registers a collation function of its own through the C API.

Clean up:
```console runnable
$ psql -q -c "DROP TABLE IF EXISTS ic_big" -c "DROP COLLATION IF EXISTS ic_de" -c "DROP COLLATION IF EXISTS ic_num" -c "DROP COLLATION IF EXISTS ic_pb" -c "DROP COLLATION IF EXISTS ic_s1" -c "DROP COLLATION IF EXISTS ic_sh" -c "DROP COLLATION IF EXISTS ic_r" && mysql learner -N -B -e "drop table if exists ic_m" && rm -f /home/learner/lab/ic.db && echo tidy
tidy
```

```quiz
id: ic-no-locale-needed
question: "No German locale is installed on the machine and locale -a does not list one. What does CREATE COLLATION with provider = icu and locale = de-DE do?"
options:
  - text: Succeeds, because ICU carries its own locale data inside the library
    correct: true
  - text: Fails, because the operating system has no German locale
    correct: false
  - text: Succeeds but falls back to the root locale, with a warning
    correct: false
  - text: Succeeds only after the cluster is restarted
    correct: false
explain: "ICU is linked into the server and ships the locale data with it. That is the whole point of the provider - no locale-gen, no restart, no pg_import_system_collations. A libc collation for the same language needs all three."
```

```quiz
id: ic-encoding-minus-one
question: "A collation row has collencoding set to minus one. What does that mean?"
options:
  - text: The collation is valid in any database encoding
    correct: true
  - text: The collation has no encoding and cannot be used
    correct: false
  - text: The encoding is inherited from the database
    correct: false
  - text: The collation is deprecated
    correct: false
explain: "ICU works on Unicode code points rather than on bytes in a codeset, so one ICU collation applies in every encoding the server supports, and the catalog writes minus one for any. A libc collation holds a real encoding number there - 6 for UTF8 - and is usable only in databases of that encoding."
```

```quiz
id: ic-tag-normalized
question: "CREATE COLLATION with locale = en-US-u-kn-true prints a NOTICE about a standard form. What is in colllocale afterwards?"
options:
  - text: en-US-u-kn, with the true dropped
    correct: true
  - text: en-US-u-kn-true, exactly as written
    correct: false
  - text: en-US, with the extension dropped
    correct: false
  - text: Nothing, because the statement failed
    correct: false
explain: "For a boolean keyword, naming the keyword is the canonical form, so ICU normalises the tag and the server stores the normalised version. The statement still succeeds. Code that writes the long form and then looks for it in the catalog will not find it."
```

```quiz
id: ic-kn-ordering
question: "Three strings - item1, item2 and item10 - are sorted under a collation whose tag ends in -u-kn. In what order do they come back?"
options:
  - text: item1, item2, item10
    correct: true
  - text: item1, item10, item2
    correct: false
  - text: item10, item1, item2
    correct: false
  - text: The order is undefined because the strings are not numbers
    correct: false
explain: "The kn keyword asks ICU to find runs of digits and compare them as numbers, so 2 sorts before 10. Without it the fifth character is compared as a character, 1 is less than 2, and every string beginning item1 precedes every string beginning item2."
```

```quiz
id: ic-level1-equality
question: "Under a collation with -u-ks-level1, the comparison between the strings ana and Ana returns false for equality but true for greater-than. Why is equality false?"
options:
  - text: The collation is still deterministic, so a tie is broken by comparing bytes
    correct: true
  - text: Level one compares case, which is the tertiary level
    correct: false
  - text: The equality operator ignores the COLLATE clause
    correct: false
  - text: The two strings have different lengths
    correct: false
explain: "collisdeterministic is still true, which promises that two values compare equal only when their bytes are identical. ks-level1 made the collation itself report a tie, and the server then broke the tie on bytes, where capital A at 0x41 precedes lowercase a at 0x61. Real case-insensitive equality needs a nondeterministic collation."
```

```quiz
id: ic-phonebook-libc
question: "An application needs German phone book order, where a-umlaut sorts as the two letters a and e. Which provider can supply it?"
options:
  - text: Only ICU, through the co keyword in the locale tag
    correct: true
  - text: Either, since both implement Unicode
    correct: false
  - text: Only libc, after generating the right locale
    correct: false
  - text: Neither, it has to be done in the application
    correct: false
explain: "The tailoring exists in Unicode's data as a named collation type, and the co keyword selects it. There is no LC_COLLATE value for it, no locale to generate, and no argument to CREATE COLLATION with provider = libc that reaches it. The two providers agree about plain German dictionary order; only one of them has the alternative."
```

```quiz
id: ic-bad-locale
question: "CREATE COLLATION names an ICU locale with a misspelled language and the default settings are in force. What happens?"
options:
  - text: A WARNING is printed and the collation is created, sorting as the root locale
    correct: true
  - text: An ERROR is raised and nothing is created
    correct: false
  - text: The statement succeeds silently and the collation sorts as the root locale
    correct: false
  - text: The statement succeeds and the collation sorts as the database default
    correct: false
explain: "ICU parses the tag, recognises nothing, and falls back to the root locale. The server warns, and icu_validation_level is the setting that decides whether you get a warning, an error or nothing. Setting it to error at the top of a migration turns a silent wrong answer into a failed deploy. The libc provider refuses the same mistake unconditionally."
```

```quiz
id: ic-upper-collation
question: "A text value is passed to upper with a COLLATE clause naming a Turkish ICU collation. What comes back for the letter i?"
options:
  - text: A capital I with a dot above, which is a different character from ASCII I
    correct: true
  - text: ASCII capital I, because upper ignores the collation
    correct: false
  - text: The lowercase i unchanged
    correct: false
  - text: An error, because upper takes no collation
    correct: false
explain: "A collation carries case and character classification rules as well as the sort order, and PostgreSQL applies them in upper and lower. Turkish maps a dotted lowercase i to a dotted capital I, which is U+0130 and two bytes in UTF-8, where every other locale gives the one ASCII byte. MySQL does not do this - its UPPER takes case mapping from the character set rather than the collation."
```

```quiz
id: ic-index-and-collate
question: "A column is collated de-DE and has a btree index. A query orders by that column with a COLLATE clause naming a different collation. What does the planner do?"
options:
  - text: Sorts the whole table, because the index is in the wrong order for the query
    correct: true
  - text: Uses the index and re-sorts only the rows it returns
    correct: false
  - text: Uses the index, because both collations are ICU
    correct: false
  - text: Refuses the query as a collation conflict
    correct: false
explain: "An index stores entries in one collation's order, recorded in pg_index.indcollation. A query asking for another order cannot read the index in sequence, so the plan becomes a sequential scan and a sort. The provider makes no difference - this is the same result the libc collations produced in the previous lesson."
```

```mistakes
- mistake: Writing a libc-style locale name for the ICU provider.
  fix: ICU wants a BCP 47 tag - de-DE, with a hyphen and no codeset. libc wants de_DE.utf8, with an underscore and a codeset. Mixing them up produces a warning and a collation that silently sorts as the root locale, because ICU parses de_DE.utf8 as a language it does not know.
- mistake: Writing a boolean keyword as -u-kn-true and then looking for that spelling in the catalog.
  fix: ICU normalises it to -u-kn and the server stores the normalised form, announcing the change in a NOTICE. Write the short form, or read colllocale back and use what is there.
- mistake: Believing ks-level1 gives case-insensitive equality.
  fix: It makes the collation report a tie, and a deterministic collation then breaks the tie on bytes - so equality is still false and the order is byte order, which is the opposite of the full-strength rule. Real case insensitivity needs a nondeterministic collation, which is the next lesson.
- mistake: Assuming ICU refuses a locale it does not recognise.
  fix: By default it warns and falls back to the root locale, so a typo becomes a working collation with the wrong rules. Set icu_validation_level to error in migrations that name ICU locales.
- mistake: Expecting an index to help a query that names a different collation.
  fix: The index is sorted in exactly one collation, recorded in pg_index.indcollation. A COLLATE clause in the ORDER BY discards it entirely and the plan becomes a sequential scan and a sort. ICU makes this easier to hit than libc did, because the keywords are so cheap to write.
- mistake: Subscripting indcollation from one.
  fix: It is an oidvector, and those are zero based. The first indexed column's collation is at zero, and asking for element one returns nothing at all with no error.
- mistake: Treating a collation version with three components as interchangeable with one that has two.
  fix: The third component is the version of that locale's tailoring - its list of exceptions to the default Unicode order. A locale with only two components has no tailoring and sorts exactly as the root locale does, which is why German dictionary order and the root order agree.
- mistake: Assuming a rules clause is portable.
  fix: It is stored as the text you typed, dumped as that text, and parsed again by the ICU in the target cluster. A restore into a cluster whose ICU rejects the syntax fails at the CREATE COLLATION, not later, which is better than it sounds but still a restore that stopped.
- mistake: Expecting MySQL's Turkish collation to change what UPPER returns.
  fix: MySQL takes case mapping from the character set, not from the collation, so a Turkish collation sorts in Turkish but folds case the same way everything else does. PostgreSQL takes both from the collation. An application that relies on either behaviour produces wrong data rather than an error when it moves.
- mistake: Looking for ICU in SQLite.
  fix: ICU is an optional compile-time extension and the standard builds leave it out, so icu_load_collation does not exist. The five collations SQLite has are decimal, uint, RTRIM, NOCASE and BINARY, and NOCASE reaches exactly as far as the twenty-six ASCII letters.
```

## Practice

```task
id: xi-a-tag-and-its-keywords
title: A tag, its keywords, and the locale nobody installed
goal: |
  Work in `/home/learner/lab/ic-lab/tags`. Nothing is installed for this task and nothing needs to be.

  Create an ICU collation `xi_num` for French with numeric ordering, writing the keyword in its long boolean form so that the server corrects you. Keep the NOTICE it prints, and then read the collation's name, provider, encoding and stored locale out of the catalog.

  Sort three strings - `file2`, `file10` and `file1` - under that collation, and then under `C`, one comma separated value each.

  Then show that the French locale was never installed - count the lines of `locale -a` that start with `fr_FR`, and then try to create the same collation with the libc provider instead and keep the first line of what comes back.

  Finally ask ICU for a locale that does not exist, keep the first three lines, and sort `a`, `B` and `c` under the collation it created anyway.

  Write four files:

  - `made.txt`: two lines, the NOTICE and then `name|provider|encoding|locale`.
  - `nums.txt`: two lines, the numeric order then the byte order.
  - `nolocale.txt`: two lines, the count and then the libc refusal.
  - `bad.txt`: four lines, the warning, the hint, the result of the statement, and the order it sorts in.
folder: /home/learner/lab/ic-lab/tags
setup: |
  mkdir -p /home/learner/lab/ic-lab/tags
  rm -f /home/learner/lab/ic-lab/tags/*.txt
  psql -q -c "DROP COLLATION IF EXISTS xi_num" -c "DROP COLLATION IF EXISTS xi_bad" -c "DROP COLLATION IF EXISTS xi_lc" >/dev/null 2>&1
hints:
  - 'The long boolean form is the keyword followed by -true. The server accepts it, prints a NOTICE, and stores the short form.'
  - 'grep -c counts matching lines and prints zero when there are none, so it can be redirected straight into the file.'
  - 'The last file wants head -3 of the CREATE COLLATION output, which is the warning, the hint and the command tag.'
checks:
  - name: The tag the server stored, not the one you wrote
    run: cd /home/learner/lab/ic-lab/tags && test -s made.txt && cat made.txt
    expect: |
      NOTICE:  using standard form "fr-FR-u-kn" for ICU locale "fr-FR-u-kn-true"
      xi_num|i|-1|fr-FR-u-kn
  - name: Numbers as numbers, and numbers as characters
    run: cd /home/learner/lab/ic-lab/tags && test -s nums.txt && cat nums.txt
    expect: |
      file1,file2,file10
      file1,file10,file2
  - name: No French locale, and libc saying so
    run: cd /home/learner/lab/ic-lab/tags && test -s nolocale.txt && cat nolocale.txt
    expect: |
      0
      ERROR:  could not create locale "fr_FR.utf8": No such file or directory
  - name: A warning, a collation, and the root order
    run: cd /home/learner/lab/ic-lab/tags && test -s bad.txt && cat bad.txt
    expect: |
      WARNING:  ICU locale "nonsense-locale" has unknown language "nonsense"
      HINT:  To disable ICU locale validation, set the parameter "icu_validation_level" to "disabled".
      CREATE COLLATION
      a,B,c
solution: |
  cd /home/learner/lab/ic-lab/tags
  psql -c "CREATE COLLATION xi_num (provider = icu, locale = 'fr-FR-u-kn-true')" 2>&1 | grep '^NOTICE' > made.txt
  psql -q -tA -F '|' -c "select collname, collprovider, collencoding, colllocale from pg_collation where collname = 'xi_num'" >> made.txt
  psql -q -tA -c "select string_agg(w, ',' order by w collate xi_num) from (values ('file2'), ('file10'), ('file1')) v(w)" > nums.txt
  psql -q -tA -c "select string_agg(w, ',' order by w collate \"C\") from (values ('file2'), ('file10'), ('file1')) v(w)" >> nums.txt
  locale -a | grep -c '^fr_FR' > nolocale.txt
  psql -c "CREATE COLLATION xi_lc (provider = libc, locale = 'fr_FR.utf8')" 2>&1 | head -1 >> nolocale.txt
  psql -c "CREATE COLLATION xi_bad (provider = icu, locale = 'nonsense-locale')" 2>&1 | head -3 > bad.txt
  psql -q -tA -c "select string_agg(w, ',' order by w collate xi_bad) from (values ('a'), ('B'), ('c')) v(w)" >> bad.txt
  cat made.txt nums.txt nolocale.txt bad.txt
```

```task
id: xi-two-orders-and-the-index
title: Two German orders, and the index that only serves one
goal: |
  Work in `/home/learner/lab/ic-lab/index`.

  Create two ICU collations for German - `xi_de` for the plain locale, and `xi_pb` for the one that asks for the phone book collation type. Sort three words under each and record the orders as hex, because one of the words begins with a letter that is not ASCII. The three values are a lowercase a-umlaut followed by `z`, then `af`, then `bz`; write the first one with the `U&` escape form so the file stays ASCII.

  Then build a table `xi_big` with a column `w` collated `xi_de`, fill it with the md5 of each of a hundred thousand integers, index the column, and run a `vacuum analyze` rather than a plain `analyze` - an index-only scan needs the visibility map, and only a vacuum sets it.

  Take two plans with parallelism switched off and costs omitted - the first five rows in the column's own order, and the first five in the phone book order - stripping the leading and trailing spaces off each line. Then read the index's collation out of the catalog.

  Write four files:

  - `orders.txt`: two lines, the order under `xi_de` then under `xi_pb`.
  - `plan1.txt`: the plan for the column's own order.
  - `plan2.txt`: the plan for the phone book order.
  - `colls.txt`: one line, `index|collation|provider`.
folder: /home/learner/lab/ic-lab/index
setup: |
  mkdir -p /home/learner/lab/ic-lab/index
  rm -f /home/learner/lab/ic-lab/index/*.txt
  psql -q -c "DROP TABLE IF EXISTS xi_big" >/dev/null 2>&1
  psql -q -c "DROP COLLATION IF EXISTS xi_de" -c "DROP COLLATION IF EXISTS xi_pb" >/dev/null 2>&1
hints:
  - 'The phone book collation type is selected with the co keyword, and its value is phonebk.'
  - 'psql -tA on an explain gives the plan lines with no header and no row count, and a sed with two expressions strips the leading and trailing spaces.'
  - 'The index collation is in pg_index.indcollation, which is an oidvector and zero based, so join on element zero.'
checks:
  - name: Dictionary order and phone book order
    run: cd /home/learner/lab/ic-lab/index && test -s orders.txt && cat orders.txt
    expect: |
      6166,c3a47a,627a
      c3a47a,6166,627a
  - name: The index answers the order it was built in
    run: cd /home/learner/lab/ic-lab/index && test -s plan1.txt && cat plan1.txt
    expect: |
      Limit
      ->  Index Only Scan using xi_big_w on xi_big
  - name: And is worth nothing to the other order
    run: cd /home/learner/lab/ic-lab/index && test -s plan2.txt && cat plan2.txt
    expect: |
      Limit
      ->  Sort
      Sort Key: w COLLATE xi_pb
      ->  Seq Scan on xi_big
  - name: The collation the index recorded
    run: cd /home/learner/lab/ic-lab/index && test -s colls.txt && cat colls.txt
    expect: |
      xi_big_w|xi_de|i
solution: |
  cd /home/learner/lab/ic-lab/index
  psql -q -c "CREATE COLLATION xi_de (provider = icu, locale = 'de-DE')" -c "CREATE COLLATION xi_pb (provider = icu, locale = 'de-DE-u-co-phonebk')"
  psql -q -tA -c "select string_agg(encode(convert_to(w,'UTF8'),'hex'), ',' order by w collate xi_de) from (values (U&'\00E4' || 'z'), ('af'), ('bz')) v(w)" > orders.txt
  psql -q -tA -c "select string_agg(encode(convert_to(w,'UTF8'),'hex'), ',' order by w collate xi_pb) from (values (U&'\00E4' || 'z'), ('af'), ('bz')) v(w)" >> orders.txt
  psql -q -c "create table xi_big (w text collate xi_de)" -c "insert into xi_big select md5(g::text) from generate_series(1, 100000) g" -c "create index xi_big_w on xi_big (w)" -c "vacuum analyze xi_big"
  psql -q -tA -c "set max_parallel_workers_per_gather = 0" -c "explain (costs off) select w from xi_big order by w limit 5" | sed -e 's/^ *//' -e 's/ *$//' > plan1.txt
  psql -q -tA -c "set max_parallel_workers_per_gather = 0" -c "explain (costs off) select w from xi_big order by w collate xi_pb limit 5" | sed -e 's/^ *//' -e 's/ *$//' > plan2.txt
  psql -q -tA -F '|' -c "select i.relname, c.collname, c.collprovider from pg_index x join pg_class i on i.oid = x.indexrelid join pg_collation c on c.oid = x.indcollation[0] where x.indrelid = 'xi_big'::regclass" > colls.txt
  cat orders.txt plan1.txt plan2.txt colls.txt
```

```task
id: xi-rules-case-and-strictness
title: Rules of your own, a Turkish capital, and a validation level
goal: |
  Work in `/home/learner/lab/ic-lab/rules`.

  Create a collation `xi_r` on the root locale `und` with one tailoring rule that puts `g` immediately after `a`. Sort `a`, `b`, `g` and `z` under it as one comma separated value, and then read the collation's name, locale and rules out of the catalog - the rules land in their own column, not in the locale.

  Then take the letter `i` through `upper` twice in one row - once with a COLLATE clause naming the Turkish ICU collation that ships with the cluster, once with no clause at all - and record both results as hex rather than as characters, because one of them is not ASCII.

  Then create `xi_s1` for Spanish at comparison strength level one, and ask it three questions about the strings `ana` and `Ana` in one row - whether they are equal, whether the lowercase one is greater, and whether `Ana` is less than `anb`.

  Finally set `icu_validation_level` so that a bad ICU locale is refused rather than warned about, try to create a collation on a locale that does not exist, and keep only the lines that begin with `ERROR` or `HINT`.

  Write four files:

  - `rules.txt`: two lines, the sorted letters then `name|locale|rules`.
  - `upper.txt`: one line, `turkish|default`.
  - `strength.txt`: one line, `equal|greater|less`.
  - `strict.txt`: two lines, the refusal and its hint.
folder: /home/learner/lab/ic-lab/rules
setup: |
  mkdir -p /home/learner/lab/ic-lab/rules
  rm -f /home/learner/lab/ic-lab/rules/*.txt
  psql -q -c "DROP COLLATION IF EXISTS xi_r" -c "DROP COLLATION IF EXISTS xi_s1" -c "DROP COLLATION IF EXISTS xi_bad2" >/dev/null 2>&1
hints:
  - 'The rules clause goes beside provider and locale in the parenthesised list, and the smallest rule that moves one letter is an ampersand, the letter to start from, a less-than sign and the letter to move.'
  - 'The Turkish collation that initdb created is named for the language with the provider suffix appended, and a name with hyphens in it has to be double quoted in the COLLATE clause.'
  - 'The validation level is an ordinary user-settable parameter, so a set in the same psql call as the CREATE COLLATION is enough.'
checks:
  - name: One rule, and where the server kept it
    run: cd /home/learner/lab/ic-lab/rules && test -s rules.txt && cat rules.txt
    expect: |
      a,g,b,z
      xi_r|und|&a < g
  - name: Two capitals for one lowercase letter
    run: cd /home/learner/lab/ic-lab/rules && test -s upper.txt && cat upper.txt
    expect: |
      c4b0|49
  - name: A tie the collation reports and the bytes break
    run: cd /home/learner/lab/ic-lab/rules && test -s strength.txt && cat strength.txt
    expect: |
      f|t|t
  - name: The same mistake, refused this time
    run: cd /home/learner/lab/ic-lab/rules && test -s strict.txt && cat strict.txt
    expect: |
      ERROR:  ICU locale "nonsense-locale" has unknown language "nonsense"
      HINT:  To disable ICU locale validation, set the parameter "icu_validation_level" to "disabled".
solution: |
  cd /home/learner/lab/ic-lab/rules
  psql -q -c "CREATE COLLATION xi_r (provider = icu, locale = 'und', rules = '&a < g')"
  psql -q -tA -c "select string_agg(w, ',' order by w collate xi_r) from (values ('a'), ('b'), ('g'), ('z')) v(w)" > rules.txt
  psql -q -tA -F '|' -c "select collname, colllocale, collicurules from pg_collation where collname = 'xi_r'" >> rules.txt
  psql -q -tA -F '|' -c "select encode(convert_to(upper('i' collate \"tr-x-icu\"), 'UTF8'), 'hex'), encode(convert_to(upper('i'), 'UTF8'), 'hex')" > upper.txt
  psql -q -c "CREATE COLLATION xi_s1 (provider = icu, locale = 'es-ES-u-ks-level1')"
  psql -q -tA -F '|' -c "select 'ana' = 'Ana' collate xi_s1, 'ana' > 'Ana' collate xi_s1, 'Ana' < 'anb' collate xi_s1" > strength.txt
  psql -c "set icu_validation_level = 'error'" -c "CREATE COLLATION xi_bad2 (provider = icu, locale = 'nonsense-locale')" 2>&1 | grep -E '^(ERROR|HINT)' > strict.txt
  cat rules.txt upper.txt strength.txt strict.txt
```
