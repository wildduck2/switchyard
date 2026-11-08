---
id: the-key-words
title: "The key words"
objective: "Say which words are reserved in PostgreSQL and in the standard, and quote an identifier that collides with one."
objectives:
  - "List a word's category with `pg_get_keywords()`, and tell a reserved word from an unreserved one."
  - "Quote a reserved word to use it as an identifier, and know that quoting also pins the identifier's case."
  - "Say why the SQL standard's reserved set differs from PostgreSQL's, and prefer renaming a collision over quoting it."
---

## Key words and identifiers

Every SQL statement is read by a parser that knows a fixed vocabulary of **key words** -- `SELECT`, `FROM`, `WHERE`, `ORDER`, and hundreds more. An **identifier** is a name you choose: a table, a column, an index. The trouble is that the two namespaces overlap. The day you want a column called `order` or `user`, you are asking for a name the parser already spent on a key word, and it will not simply guess which you meant. PostgreSQL lists every key word it knows, with a category, in the function `pg_get_keywords()`. The lab is a single cluster in `/home/learner/kw` on port 6510 with a database `app`, and a driver `kw.py` that reads the port from `KWPORT` and runs each query below.

```console runnable
$ KWPORT=6510 python3 kw.py keywords
########## keywords
the parser knows a fixed set of key words (SELECT, FROM, WHERE); an identifier is a name you
choose for a table or column. The two can collide. pg_get_keywords() lists every key word:
  key words PostgreSQL knows: 494
  a few of them (word, category):
    between    C
    binary     T
    from       R
    order      R
    select     R
    value      U
every key word carries a category that says whether you may use it as a plain identifier
```

The count is in the hundreds, but the number is not the point. The category is: it is what tells you, for any one word, whether you can write it as a bare name or must quote it.

## How reserved a word is

The category sorts every key word into four buckets. Two are **reserved** and two are **unreserved**, and each pair is split again by a finer rule -- whether the word, even when it cannot be a plain column name, may still be used as a function or a type name.

```console runnable
$ KWPORT=6510 python3 kw.py categories
########## categories
not every key word is equally restricted. The category says how reserved a word is:
  C  unreserved (cannot be function or type name)   63
  R  reserved                                       78
  T  reserved (can be function or type name)        23
  U  unreserved                                     330
reserved words (R and T) cannot be a bare identifier; unreserved words (U and C) can --
the finer split is whether the word may still name a function or a type
```

For naming a column the line that matters is the first one: **reserved** (categories `R` and `T`) cannot be a bare identifier, **unreserved** (categories `U` and `C`) can. The function-or-type distinction is why the catalog keeps four categories instead of two, but it does not change the rule you apply when you name a column: reserved means quote it, unreserved means you are free.

## A reserved word as a name

Try to use a reserved word as a bare column name and the statement does not even parse. The parser reaches the word, reads it as the key word it is, and reports a syntax error where your name should have been.

```console runnable
$ KWPORT=6510 python3 kw.py reserved
########## reserved
a reserved word used as a bare column name does not parse:
  create table ta (order int)   -> 42601 syntax error at or near "order"
  create table tb (binary int)  -> 42601 syntax error at or near "binary"
  order is category R, binary is category T -- both are reserved for identifiers
the parser reads the reserved word as the key word it is, not as the name you meant
```

Both `order` and `binary` fail, though they sit in different categories -- `order` is `R`, `binary` is `T`. The `T` category means `binary` may still name a function or type, but as a plain column name it is as reserved as `order`. The error is not about your column type or the rest of the line; it is the parser refusing to read a key word as a name.

## Quote it to use it anyway

Double quotes turn any word into an identifier. Wrap the key word in `"..."` and the parser stops reading it as a key word and takes it as the name you wrote.

```console runnable
$ KWPORT=6510 python3 kw.py quote
########## quote
double-quote the word and it becomes an identifier, reserved or not:
  create table t ("order" int, qty int)  -> ok
  insert into t values (1, 5), (2, 9)
  select "order", qty from t order by "order":
    order=1  qty=5
    order=2  qty=9
once quoted, "order" is just a column name; you must quote it every time you use it
```

The column is created, holds data, and reads back -- but notice that every reference to it is quoted, in the `SELECT` list and in the `ORDER BY` alike. That is the catch with quoting: once a column is `"order"`, it is `"order"` forever, in every query, every view, every migration that touches it. Drop a quote anywhere and you are back to the syntax error.

## An unreserved word needs no quotes

Most key words are not reserved. An unreserved word is already a legal identifier, so you can name a column with it and never quote a thing.

```console runnable
$ KWPORT=6510 python3 kw.py unreserved
########## unreserved
an unreserved word needs no quotes -- it is already a legal identifier:
  create table t (value int, between int)  -> ok
  value is category U, between is category C -- both usable as a plain column name
PostgreSQL keeps the reserved set as small as it can, so most words you reach for are unreserved
```

`value` is `U` and `between` is `C`, and both work bare. PostgreSQL deliberately keeps the reserved set as small as the grammar allows, precisely so that common words stay usable as names. The reserved words are the exceptions; reach for a word and the odds are it is unreserved.

## Quoting also pins the case

Quoting does a second thing you did not ask for: it fixes the letter case. A bare identifier is folded to lower case before it is stored or looked up; a quoted identifier is kept exactly as written.

```console runnable
$ KWPORT=6510 python3 kw.py casefold
########## casefold
quoting does one more thing: it fixes the case. A bare identifier folds to lower case; a
quoted one is kept verbatim:
  create table "MixedCase" (id int)  -> stored as MixedCase
  create table PlainName (id int)    -> stored as plainname
  select * from MixedCase            -> 42P01 relation "mixedcase" does not exist
  select * from "MixedCase"          -> ok
so "order" and "Order" are two different identifiers, and both differ from the bare word order
```

So `create table "MixedCase"` stores a relation whose real name has capitals, and a later bare `select * from MixedCase` folds to `mixedcase` and finds nothing -- only the quoted spelling matches. This is the same mechanism as quoting a reserved word, seen from the other side: quotes mean "take this text literally," case and key-word-ness and all. The practical lesson is to name things in lower case with underscores, so a bare name and its stored name are the same, and you never have to remember where the capitals were.

## PostgreSQL and the standard reserve different words

Reserved is not one list. The SQL standard reserves its own set of words, and it is larger than PostgreSQL's. So a word can be perfectly usable as a bare name here and still be reserved in the standard -- which means the same `CREATE TABLE` can succeed on PostgreSQL and be rejected by another engine.

```console runnable
$ KWPORT=6510 python3 kw.py standard
########## standard
PostgreSQL and the SQL standard do not reserve the same words. The standard reserves more,
so a word unreserved here can still be reserved in the standard:
  word       in PostgreSQL
    value    U (unreserved)
    year     U (unreserved)
    month    U (unreserved)
    day      U (unreserved)
  these are reserved in the SQL standard but unreserved in PostgreSQL, so they work bare:
    create table t (value int, year int, month int, day int)  -> ok
they run today, but quote or rename them in SQL you want to port -- another engine may reject the bare word
```

`value`, `year`, `month` and `day` are all unreserved in PostgreSQL and all reserved in the standard. They work bare today, on this server, and that is exactly the trap: nothing warns you, because on PostgreSQL there is nothing wrong. If the SQL might ever run on another database, quote or rename these just as you would a locally reserved word. Portable naming follows the larger, stricter list, not the one your current server happens to enforce.

## Look the word up first

You do not have to memorize any of these lists. Before you commit to a column name, ask the catalog what category the word is in, and let the answer decide whether you need quotes, a rename, or nothing at all.

```console runnable
$ KWPORT=6510 python3 kw.py lookup
########## lookup
before you name a column, look the word up. The category tells you whether you must quote it:
  name     U    -> unreserved, use it bare
  id       .    -> not a key word at all, always safe
  user     R    -> reserved, must quote or rename
  order    R    -> reserved, must quote or rename
  check    R    -> reserved, must quote or rename
  value    U    -> unreserved, use it bare
one query answers it: select catcode from pg_get_keywords() where word = 'the name you want'
```

A word with no row at all -- like `id` -- is not a key word in any category and is always safe. A word in `R` or `T` is reserved and must be quoted or renamed. A word in `U` or `C` is fine bare. One query against `pg_get_keywords()` turns "will this name parse?" from a guess into a lookup.

## A real collision, and its two fixes

Put it together on the case you will actually hit: you want a column named `user`. It is reserved, so the bare form fails, and you have exactly two ways out.

```console runnable
$ KWPORT=6510 python3 kw.py collision
########## collision
a real collision: you want a column called user. Bare, it fails; there are two fixes:
  create table t (user text, email text)        -> 42601 syntax error at or near "user"
  fix 1, quote it:  create table t ("user" text, email text)   -> ok
  fix 2, rename it: create table t (username text, email text)  -> ok
reach for rename first; a quoted reserved word is a quote you can never drop
```

Both fixes work, but they are not equal. Quoting keeps the name `user` at the cost of a quote you can never remove -- every query, forever. Renaming to `username` spends the name once and buys back plain, unquoted SQL for the life of the table. Prefer the rename: a quoted reserved word is a small debt that every future query pays.

## The rule

Key words and identifiers share one namespace, and the parser resolves the overlap in the key words' favour.

```console runnable
$ KWPORT=6510 python3 kw.py rule
########## rule
the key words, in one rule:
  the parser knows a fixed set of key words; pg_get_keywords() lists them with a category
  reserved words (R and T) cannot be a bare identifier; unreserved words (U and C) can
  to use a reserved word as a name, double-quote it -- and then quote it every time, forever
  quoting also pins case, so "Name" and name are different identifiers; prefer bare lower-case names
  the SQL standard reserves a larger, different set, so quote or rename for portability
when a name will not parse, it is a key word; look it up, and rename it before you reach for a quote
```

Name things in lower case, check a doubtful word against `pg_get_keywords()`, and when a name collides, rename it rather than quote it -- and remember that the standard's reserved list is larger than PostgreSQL's, so SQL you mean to port follows the stricter list. The next lesson turns from the words the server rejects to the codes it raises when a statement goes wrong: the stable error codes that say exactly what failed.

```quiz
id: q-kw-listing
question: "What does `pg_get_keywords()` give you, and why does it matter when naming a column?"
options:
  - text: "Every key word the parser knows, each with a category that says whether the word can be used as a bare identifier."
    correct: true
    explain: "Key words and identifiers share one namespace; the category is what tells you whether a chosen column name will parse bare or must be quoted."
  - text: "The list of columns in the current table."
    why: "That is `information_schema.columns`; `pg_get_keywords()` lists the parser's reserved vocabulary, not a table's columns."
  - text: "The SQL statements a user is allowed to run."
    why: "It lists key words, not privileges; what a role may run comes from `GRANT`, not from this function."
  - text: "Only the words that are forbidden as identifiers, with no further detail."
    why: "It lists all key words, reserved and unreserved alike, each with a category -- not just the forbidden ones."
```

```quiz
id: q-kw-categories
question: "The catalog sorts key words into four categories. Which split decides whether a word can be a bare column name?"
options:
  - text: "Reserved (R and T) cannot be a bare identifier; unreserved (U and C) can."
    correct: true
    explain: "Both reserved categories are off-limits as a plain name; the R/T and U/C sub-splits are only about whether the word may also name a function or type."
  - text: "Only category R is forbidden; T, U and C all work bare."
    why: "T is reserved too -- a word like `binary` (category T) also fails as a bare column name; the T label only adds that it may still be a function or type name."
  - text: "The four categories are ranked by speed, not by whether a word is reserved."
    why: "The categories are about reservation, not performance; they say whether a word is usable as an identifier."
  - text: "Whether the word is upper or lower case."
    why: "Case is irrelevant to the category; the category is a fixed property of the word, and key words are matched case-insensitively."
```

```quiz
id: q-kw-reserved
question: "You run `create table t (order int)`. What happens and why?"
options:
  - text: "A syntax error at `order`, because the parser reads the reserved word as a key word, not as the name you meant."
    correct: true
    explain: "`order` is reserved (category R); the parser cannot take it as an identifier, so the statement fails to parse where the name should be."
  - text: "The table is created with a column named `order`."
    why: "A reserved word cannot be a bare column name; the statement does not parse, so no table is created."
  - text: "A warning, but the column is created anyway."
    why: "It is a hard syntax error, not a warning; nothing is created."
  - text: "It fails because `int` is not a valid type."
    why: "`int` is valid; the error is at `order`, the reserved word used as a name."
```

```quiz
id: q-kw-quote
question: "How do you use a reserved word like `order` as a column name, and what is the lasting cost?"
options:
  - text: "Double-quote it as `\"order\"` -- and then quote it in every query that ever touches it."
    correct: true
    explain: "Quotes make the parser take the word literally as an identifier; the column stays `\"order\"` forever, so every later reference must quote it too."
  - text: "Wrap it in single quotes, as `'order'`."
    why: "Single quotes make a string literal, not an identifier; a column name needs double quotes."
  - text: "Prefix it with the table name and nothing else is needed."
    why: "Qualifying with the table name does not escape the reserved word; the bare `order` still fails to parse. You must double-quote it."
  - text: "Quote it once at creation; afterwards you can write it bare."
    why: "A quoted identifier must be quoted every time it is used, not only at creation."
```

```quiz
id: q-kw-unreserved
question: "Why does `create table t (value int, between int)` succeed with no quoting?"
options:
  - text: "`value` and `between` are unreserved key words (categories U and C), which are already legal bare identifiers."
    correct: true
    explain: "Unreserved words can be used as names without quotes; PostgreSQL keeps the reserved set small so common words stay usable."
  - text: "Because PostgreSQL silently quotes them for you."
    why: "Nothing is quoted; unreserved words are legal identifiers as written, no escaping involved."
  - text: "Because `value` and `between` are not key words at all."
    why: "They are key words -- they appear in `pg_get_keywords()` -- but they are unreserved, so they still work as bare names."
  - text: "Because the columns are integers; the rule depends on the column type."
    why: "The column type is irrelevant; whether a bare name parses depends only on the word's category."
```

```quiz
id: q-kw-case
question: "What does quoting an identifier do to its letter case?"
options:
  - text: "It preserves the case exactly; a bare identifier is instead folded to lower case."
    correct: true
    explain: "`\"MixedCase\"` keeps its capitals, so a later bare `MixedCase` folds to `mixedcase` and does not match -- only the quoted spelling does."
  - text: "It folds the name to upper case."
    why: "Quoting preserves whatever case you wrote; it does not upper-case anything. It is the bare form that folds, and it folds to lower case."
  - text: "Case is always ignored, quoted or not."
    why: "Case is ignored only for bare identifiers, which fold to lower case; a quoted identifier is case-sensitive."
  - text: "Quoting has no effect on case, only on reserved words."
    why: "Quoting controls case as well as reserved-word escaping; `\"Name\"` and `name` are different identifiers."
```

```quiz
id: q-kw-standard
question: "Why can a column name work bare on PostgreSQL yet break on another database?"
options:
  - text: "The SQL standard reserves a larger, different set of words, so a word unreserved in PostgreSQL may be reserved elsewhere."
    correct: true
    explain: "`value`, `year`, `month` and `day` are unreserved in PostgreSQL but reserved in the standard; they parse here and may be rejected by an engine that follows the standard's list."
  - text: "Other databases are simply buggy and reject valid SQL."
    why: "Rejecting a standard-reserved word is correct behaviour; PostgreSQL is the one being lenient by leaving the word unreserved."
  - text: "Nothing -- if it parses on PostgreSQL it parses everywhere."
    why: "Reserved-word lists differ between engines, so a bare name that works here can fail on another database."
  - text: "Only quoted identifiers are ever portable."
    why: "Unreserved names are portable; the issue is specifically words the standard reserves but PostgreSQL does not -- quote or rename those."
```

```quiz
id: q-kw-lookup
question: "Before naming a column, how do you tell whether the word needs quoting?"
options:
  - text: "Look the word up in `pg_get_keywords()`: no row means safe, R or T means reserved, U or C means fine bare."
    correct: true
    explain: "One query turns the question into a lookup -- a word with no row is not a key word at all, and the category of a word that is tells you whether you must quote it."
  - text: "Try to create the table and see if it crashes the server."
    why: "A reserved name causes a parse error, not a crash, and you can answer the question without running any DDL by querying the catalog."
  - text: "Assume any short word is reserved and quote everything."
    why: "Most words are unreserved; quoting everything buys permanent quoting for no reason. Check the category instead."
  - text: "Check whether the word is upper case."
    why: "Case has nothing to do with it; the category in `pg_get_keywords()` is the answer."
```

```quiz
id: q-kw-fix
question: "You need a column that collides with the reserved word `user`. Which fix should you prefer, and why?"
options:
  - text: "Rename it, e.g. to `username`, so the SQL stays unquoted for the life of the table."
    correct: true
    explain: "Quoting `\"user\"` works but forces a quote in every future query; renaming spends the name once and keeps the SQL plain."
  - text: "Quote it as `\"user\"` -- it is the cleaner of the two."
    why: "Quoting works but is the costlier fix: the quote is permanent, required in every query, view and migration that touches the column."
  - text: "Leave it bare; `user` is special and the parser allows it."
    why: "`user` is reserved, so the bare form does not parse; you must quote or rename."
  - text: "Use single quotes, `'user'`, as the column name."
    why: "Single quotes make a string, not an identifier; and the better fix is to rename rather than to escape at all."
```

Key words and identifiers share one namespace, and the parser resolves the overlap in the key words' favour: a reserved word used as a bare column name does not parse. `pg_get_keywords()` lists every key word with a category -- `R` reserved, `T` reserved (can be function or type name), `U` unreserved, `C` unreserved (cannot be function or type name). The line that matters for naming is the simple one: reserved (`R` and `T`) cannot be a bare identifier, unreserved (`U` and `C`) can. Before committing to a doubtful name, look it up -- a word with no row, like `id`, is not a key word at all; an `R` or `T` word must be quoted or renamed.

To use a reserved word as an identifier, double-quote it: `"order"` parses as a name, not as the key word. The cost is permanent -- a quoted column is quoted in every query, view and migration forever. Quoting also pins the case: a bare identifier folds to lower case, while `"MixedCase"` keeps its capitals, so a later bare `MixedCase` folds to `mixedcase` and does not match. Name things in lower case with underscores and both problems disappear: the bare name equals the stored name, and common words stay usable.

Reserved is not one list. The SQL standard reserves a larger, different set than PostgreSQL, so `value`, `year`, `month` and `day` are unreserved here yet reserved in the standard -- they work bare on this server and may be rejected by another engine, with no warning. SQL you mean to port follows the stricter list. When a name collides, you have two fixes: quote it or rename it. Prefer the rename -- `user` becomes `username` once and the SQL stays plain, where `"user"` is a quote every future query has to pay.

## Practical tasks

```task
id: kw-t1
title: "Reserved words and quoting them"
folder: /home/learner/lab/kw-t1
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/kw-t1
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6511
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/kw-t1'
  fsync = off
  cluster_name = 'kwl-1'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  createdb -h 127.0.0.1 -p 6511 -U learner app
  cp /var/tmp/kw.py $W/kw.py
  echo "setup done"
goal: |
  A cluster is running on port 6511 with a database `app`, and `kw.py` is already written and reads the port from `KWPORT`. Show the key-word catalog, the categories, a reserved word failing as a bare column name, and how a double quote lets you use it anyway.
  keywords.txt: `pg_get_keywords()`, the key words and their categories.
  categories.txt: the four categories, their meaning, and how many words are in each.
  reserved.txt: a reserved word used as a bare column name failing to parse.
  quote.txt: the same word double-quoted, created, inserted and read back.
hints:
  - 'Set KWPORT to 6511 so kw.py reaches this task cluster, not the lesson one.'
  - 'The subcommands are keywords for keywords.txt, categories for categories.txt, reserved for reserved.txt, quote for quote.txt.'
  - 'pg_get_keywords() lists every key word with a category; reserved words (R and T) cannot be a bare identifier.'
  - 'A reserved word like order used as a bare column name is a syntax error, not a warning.'
  - 'Double-quoting a word makes the parser take it as an identifier; a quoted column must be quoted in every later reference.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/kw-t1
  W=/home/learner/lab/kw-t1
  export KWPORT=6511
  echo "=== the key words the parser knows" > $W/keywords.txt
  python3 kw.py keywords >> $W/keywords.txt
  echo "=== how reserved a word is" > $W/categories.txt
  python3 kw.py categories >> $W/categories.txt
  echo "=== a reserved word as a name" > $W/reserved.txt
  python3 kw.py reserved >> $W/reserved.txt
  echo "=== quote it to use it anyway" > $W/quote.txt
  python3 kw.py quote >> $W/quote.txt
  cd $W
  for F in keywords.txt categories.txt reserved.txt quote.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' keywords.txt categories.txt reserved.txt quote.txt
  ls -1 keywords.txt categories.txt reserved.txt quote.txt
checks:
  - name: "the key words the parser knows"
    run: cd /home/learner/lab/kw-t1 && test -s keywords.txt && cat keywords.txt
    expect: |
      === the key words the parser knows
      ########## keywords
      the parser knows a fixed set of key words (SELECT, FROM, WHERE); an identifier is a name you
      choose for a table or column. The two can collide. pg_get_keywords() lists every key word:
        key words PostgreSQL knows: 494
        a few of them (word, category):
          between    C
          binary     T
          from       R
          order      R
          select     R
          value      U
      every key word carries a category that says whether you may use it as a plain identifier
  - name: "how reserved a word is"
    run: cd /home/learner/lab/kw-t1 && test -s categories.txt && cat categories.txt
    expect: |
      === how reserved a word is
      ########## categories
      not every key word is equally restricted. The category says how reserved a word is:
        C  unreserved (cannot be function or type name)   63
        R  reserved                                       78
        T  reserved (can be function or type name)        23
        U  unreserved                                     330
      reserved words (R and T) cannot be a bare identifier; unreserved words (U and C) can --
      the finer split is whether the word may still name a function or a type
  - name: "a reserved word as a name"
    run: cd /home/learner/lab/kw-t1 && test -s reserved.txt && cat reserved.txt
    expect: |
      === a reserved word as a name
      ########## reserved
      a reserved word used as a bare column name does not parse:
        create table ta (order int)   -> 42601 syntax error at or near "order"
        create table tb (binary int)  -> 42601 syntax error at or near "binary"
        order is category R, binary is category T -- both are reserved for identifiers
      the parser reads the reserved word as the key word it is, not as the name you meant
  - name: "quote it to use it anyway"
    run: cd /home/learner/lab/kw-t1 && test -s quote.txt && cat quote.txt
    expect: |
      === quote it to use it anyway
      ########## quote
      double-quote the word and it becomes an identifier, reserved or not:
        create table t ("order" int, qty int)  -> ok
        insert into t values (1, 5), (2, 9)
        select "order", qty from t order by "order":
          order=1  qty=5
          order=2  qty=9
      once quoted, "order" is just a column name; you must quote it every time you use it
```

```task
id: kw-t2
title: "Unreserved words, case, and the standard"
folder: /home/learner/lab/kw-t2
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/kw-t2
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6512
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/kw-t2'
  fsync = off
  cluster_name = 'kwl-2'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  createdb -h 127.0.0.1 -p 6512 -U learner app
  cp /var/tmp/kw.py $W/kw.py
  echo "setup done"
goal: |
  A cluster is running on port 6512 with a database `app`, and `kw.py` reads the port from `KWPORT`. Show an unreserved word used bare, how quoting pins an identifier's case, words the standard reserves but PostgreSQL does not, and how to look a word up before you use it.
  unreserved.txt: unreserved words used as bare column names.
  casefold.txt: a bare identifier folding to lower case while a quoted one keeps its case.
  standard.txt: words reserved in the SQL standard but unreserved in PostgreSQL.
  lookup.txt: a batch of candidate names, each with its category and verdict.
hints:
  - 'Set KWPORT to 6512 so kw.py reaches this task cluster.'
  - 'The subcommands are unreserved for unreserved.txt, casefold for casefold.txt, standard for standard.txt, lookup for lookup.txt.'
  - 'Unreserved words (U and C) are already legal identifiers and need no quoting.'
  - 'A bare identifier folds to lower case; a quoted identifier keeps its case exactly, so MixedCase and "MixedCase" differ.'
  - 'The SQL standard reserves more words than PostgreSQL, so value, year, month and day work bare here but should be quoted for portability.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/kw-t2
  W=/home/learner/lab/kw-t2
  export KWPORT=6512
  echo "=== an unreserved word needs no quotes" > $W/unreserved.txt
  python3 kw.py unreserved >> $W/unreserved.txt
  echo "=== quoting also pins the case" > $W/casefold.txt
  python3 kw.py casefold >> $W/casefold.txt
  echo "=== PostgreSQL and the standard differ" > $W/standard.txt
  python3 kw.py standard >> $W/standard.txt
  echo "=== look the word up first" > $W/lookup.txt
  python3 kw.py lookup >> $W/lookup.txt
  cd $W
  for F in unreserved.txt casefold.txt standard.txt lookup.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' unreserved.txt casefold.txt standard.txt lookup.txt
  ls -1 unreserved.txt casefold.txt standard.txt lookup.txt
checks:
  - name: "an unreserved word needs no quotes"
    run: cd /home/learner/lab/kw-t2 && test -s unreserved.txt && cat unreserved.txt
    expect: |
      === an unreserved word needs no quotes
      ########## unreserved
      an unreserved word needs no quotes -- it is already a legal identifier:
        create table t (value int, between int)  -> ok
        value is category U, between is category C -- both usable as a plain column name
      PostgreSQL keeps the reserved set as small as it can, so most words you reach for are unreserved
  - name: "quoting also pins the case"
    run: cd /home/learner/lab/kw-t2 && test -s casefold.txt && cat casefold.txt
    expect: |
      === quoting also pins the case
      ########## casefold
      quoting does one more thing: it fixes the case. A bare identifier folds to lower case; a
      quoted one is kept verbatim:
        create table "MixedCase" (id int)  -> stored as MixedCase
        create table PlainName (id int)    -> stored as plainname
        select * from MixedCase            -> 42P01 relation "mixedcase" does not exist
        select * from "MixedCase"          -> ok
      so "order" and "Order" are two different identifiers, and both differ from the bare word order
  - name: "PostgreSQL and the standard differ"
    run: cd /home/learner/lab/kw-t2 && test -s standard.txt && cat standard.txt
    expect: |
      === PostgreSQL and the standard differ
      ########## standard
      PostgreSQL and the SQL standard do not reserve the same words. The standard reserves more,
      so a word unreserved here can still be reserved in the standard:
        word       in PostgreSQL
          value    U (unreserved)
          year     U (unreserved)
          month    U (unreserved)
          day      U (unreserved)
        these are reserved in the SQL standard but unreserved in PostgreSQL, so they work bare:
          create table t (value int, year int, month int, day int)  -> ok
      they run today, but quote or rename them in SQL you want to port -- another engine may reject the bare word
  - name: "look the word up first"
    run: cd /home/learner/lab/kw-t2 && test -s lookup.txt && cat lookup.txt
    expect: |
      === look the word up first
      ########## lookup
      before you name a column, look the word up. The category tells you whether you must quote it:
        name     U    -> unreserved, use it bare
        id       .    -> not a key word at all, always safe
        user     R    -> reserved, must quote or rename
        order    R    -> reserved, must quote or rename
        check    R    -> reserved, must quote or rename
        value    U    -> unreserved, use it bare
      one query answers it: select catcode from pg_get_keywords() where word = 'the name you want'
```

```task
id: kw-t3
title: "Collisions, both fixes, and the rule"
folder: /home/learner/lab/kw-t3
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/kw-t3
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6513
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/kw-t3'
  fsync = off
  cluster_name = 'kwl-3'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  createdb -h 127.0.0.1 -p 6513 -U learner app
  cp /var/tmp/kw.py $W/kw.py
  echo "setup done"
goal: |
  A cluster is running on port 6513 with a database `app`, and `kw.py` reads the port from `KWPORT`. Take a real collision and its two fixes, show the rename fix in full, show that a double quote escapes any identifier at all, and state the rule.
  collision.txt: a column named `user` failing bare, then quoted and renamed.
  rename.txt: the quoted column and the renamed column side by side, same data and query.
  anyword.txt: double quotes making spaces, mixed case and a reserved word into legal column names.
  rule.txt: the rule, the key words in practice.
hints:
  - 'Set KWPORT to 6513 so kw.py reaches this task cluster.'
  - 'The subcommands are collision for collision.txt, rename for rename.txt, anyword for anyword.txt, rule for rule.txt.'
  - 'A reserved word like user has two fixes: quote it or rename it; prefer the rename.'
  - 'Quoting keeps the name but forces a quote in every future query; renaming buys plain, unquoted SQL for the life of the table.'
  - 'Double quotes make any string a legal identifier -- spaces, capitals, even a reserved word -- at the price of quoting it forever.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/kw-t3
  W=/home/learner/lab/kw-t3
  export KWPORT=6513
  echo "=== a real collision and its two fixes" > $W/collision.txt
  python3 kw.py collision >> $W/collision.txt
  echo "=== the rename fix in full" > $W/rename.txt
  python3 kw.py rename >> $W/rename.txt
  echo "=== quotes escape any identifier" > $W/anyword.txt
  python3 kw.py anyword >> $W/anyword.txt
  echo "=== the rule" > $W/rule.txt
  python3 kw.py rule >> $W/rule.txt
  cd $W
  for F in collision.txt rename.txt anyword.txt rule.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' collision.txt rename.txt anyword.txt rule.txt
  ls -1 collision.txt rename.txt anyword.txt rule.txt
checks:
  - name: "a real collision and its two fixes"
    run: cd /home/learner/lab/kw-t3 && test -s collision.txt && cat collision.txt
    expect: |
      === a real collision and its two fixes
      ########## collision
      a real collision: you want a column called user. Bare, it fails; there are two fixes:
        create table t (user text, email text)        -> 42601 syntax error at or near "user"
        fix 1, quote it:  create table t ("user" text, email text)   -> ok
        fix 2, rename it: create table t (username text, email text)  -> ok
      reach for rename first; a quoted reserved word is a quote you can never drop
  - name: "the rename fix in full"
    run: cd /home/learner/lab/kw-t3 && test -s rename.txt && cat rename.txt
    expect: |
      === the rename fix in full
      ########## rename
      the rename fix in full: the reserved word becomes an ordinary name, read without quotes:
        quoted:  create table account ("user" text, kind text)
                 select "user", kind from account where "user" = 'ada'  -> ada admin
        renamed: create table member (username text, kind text)
                 select username, kind from member where username = 'ada'  -> ada admin
      same data, same query; the renamed column never needs a quote and never trips a future reader
  - name: "quotes escape any identifier"
    run: cd /home/learner/lab/kw-t3 && test -s anyword.txt && cat anyword.txt
    expect: |
      === quotes escape any identifier
      ########## anyword
      double quotes make any string a legal identifier, not just a key word: spaces, mixed case,
      even a word the parser would otherwise claim:
        create table t ("select" int, "total amount" int, "Id" int)  -> ok
        columns stored exactly as written:
          select
          total amount
          Id
      quoting is the escape hatch for every identifier rule at once; the price is quoting that name forever after
  - name: "the rule"
    run: cd /home/learner/lab/kw-t3 && test -s rule.txt && cat rule.txt
    expect: |
      === the rule
      ########## rule
      the key words, in one rule:
        the parser knows a fixed set of key words; pg_get_keywords() lists them with a category
        reserved words (R and T) cannot be a bare identifier; unreserved words (U and C) can
        to use a reserved word as a name, double-quote it -- and then quote it every time, forever
        quoting also pins case, so "Name" and name are different identifiers; prefer bare lower-case names
        the SQL standard reserves a larger, different set, so quote or rename for portability
      when a name will not parse, it is a key word; look it up, and rename it before you reach for a quote
```
