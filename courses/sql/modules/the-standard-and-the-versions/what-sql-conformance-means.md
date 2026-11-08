---
id: what-sql-conformance-means
title: "What conformance means"
objective: "Read the conformance appendix, and name features PostgreSQL implements, omits and extends."
objectives:
  - "Read `information_schema.sql_features` as the conformance appendix, and tell a Core feature from an optional one by its id."
  - "Name features PostgreSQL implements, omits in favour of its own, and extends beyond the standard, and check one by its id."
  - "Say why the conformance list is version-specific, and use `information_schema.sql_sizing` for the limits the standard exposes."
---

## The standard, and the appendix that tracks it

SQL is not PostgreSQL's invention; it is an international standard, ISO/IEC 9075, revised every few years -- SQL:1999, 2003, 2008, 2011, 2016, 2023. Each revision defines features, and each feature has an identifier. A database that claims to support SQL says which of those features it has, and PostgreSQL publishes that claim where you can query it: the view `information_schema.sql_features`, one row per feature or sub-feature, each with a `YES` or `NO`. The lab is a single cluster in `/home/learner/cf` on port 6500 with a database `app`, a small table `t`, and a driver `cf.py` that reads the port from `CPORT` and runs each query below.

```console runnable
$ CPORT=6500 python3 cf.py appendix
########## appendix
SQL is an ISO standard (ISO/IEC 9075); PostgreSQL ships its conformance as a table:
  server: 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
  rows in information_schema.sql_features: 755
  its columns: feature_id, feature_name, sub_feature_id, sub_feature_name, is_supported
the conformance appendix is queryable: every standard feature has an id and a YES or NO
```

The conformance appendix in the manual is this same data in prose. Reading it -- as a table or as prose -- is how you answer "is this standard, and does PostgreSQL have it?" without guessing.

## Core and optional features

The standard is not one flat list. It has a mandatory **Core** that every conforming database must implement, and a large set of **optional** feature packages on top. The identifier says which is which: a Core feature's id begins with `E` (and a few `F` ids are Core too); optional packages use `F`, `S`, `T` and other letters. The id is stable across revisions, so `E011` means the same numeric-types feature whichever year's standard you read.

```console runnable
$ CPORT=6500 python3 cf.py core
########## core
the standard is a mandatory Core plus optional features, each with an id:
  a few of the Core features, whose ids begin with E:
  E011   Numeric data types                                     YES
  E021   Character data types                                   YES
  E031   Identifiers                                            YES
  E051   Basic query specification                              YES
  E061   Basic predicates and search conditions                 YES
an E-id is Core and every conforming database must have it; F, S, T and others are optional feature packages
```

You rarely need a feature's id by heart. What matters is the shape: Core is the floor, everything else is optional, and "supports SQL" means Core plus whichever optional packages a database chose to implement.

## What PostgreSQL implements

PostgreSQL implements the great majority of the standard. Count the rows marked `YES` and it is the larger share by far, and the ones you reach for daily -- joins, schema definition, `MERGE`, window and OLAP operations -- are all there.

```console runnable
$ CPORT=6500 python3 cf.py implements
########## implements
PostgreSQL implements most of the standard:
  features marked supported (is_supported = YES): 459
  a few of them:
  F041   Basic joined table                                     YES
  F311   Schema definition statement                            YES
  F312   MERGE statement                                        YES
  T611   Elementary OLAP operations                             YES
basic joins, schema definition, MERGE and OLAP operations are all present
```

This is why most SQL you write is portable without thinking about it: the common path is Core, and PostgreSQL covers Core and most of the rest. The cases worth knowing are the edges -- what it leaves out, and what it adds.

## What PostgreSQL omits

Some standard features are marked `NO`. Often the omission is deliberate: the standard specifies a feature PostgreSQL chose not to add because it already offers an equivalent of its own. The `BINARY` and `VARBINARY` types are the clearest example -- PostgreSQL has `bytea` instead, so it never implemented the standard spelling.

```console runnable
$ CPORT=6500 python3 cf.py omits
########## omits
and it omits some, often because it offers its own form instead:
  features marked unsupported (is_supported = NO): 296
  a few of them:
  T011   Timestamp in Information Schema                        NO
  T021   BINARY and VARBINARY data types                        NO
  T022   Advanced support for BINARY and VARBINARY data types   NO
the BINARY and VARBINARY types are omitted; PostgreSQL has bytea in their place
```

An omission is not a bug; it is a design decision recorded in the appendix. When you hit one, the question is not "why is this broken" but "what does PostgreSQL offer in its place" -- and the appendix, plus the type and function documentation, is where that answer lives.

## A standard feature, run as written

A feature marked `YES` runs exactly as the standard describes it. The standard's way to limit a result to the first few rows is `FETCH FIRST n ROWS ONLY`, and because PostgreSQL supports it, you can write it verbatim.

```console runnable
$ CPORT=6500 python3 cf.py standardfeature
########## standardfeature
a supported standard feature runs as written; FETCH FIRST is the standard's row limit:
  select id, v from t order by id fetch first 2 rows only:
     1 a
     2 b
FETCH FIRST ... ROWS ONLY is standard SQL and portable to other conforming databases
```

Written this way, the query is portable: any conforming database understands `FETCH FIRST ... ROWS ONLY`. That is the payoff of the standard -- the same text runs on more than one engine.

## Where PostgreSQL extends the standard

PostgreSQL also adds features the standard does not define. Its older, shorter spelling of the row limit is `LIMIT n`, which is not standard SQL at all, yet does exactly what `FETCH FIRST` does. Many of PostgreSQL's conveniences are extensions like this -- `RETURNING`, array types, and more -- outside the standard and outside `sql_features`.

```console runnable
$ CPORT=6500 python3 cf.py extends
########## extends
PostgreSQL also extends the standard; LIMIT is its own spelling of the same row limit:
  FETCH FIRST 2 ROWS ONLY -> [(1, 'a'), (2, 'b')]
  LIMIT 2                 -> [(1, 'a'), (2, 'b')]
  the two return the same rows: True
LIMIT is not standard SQL; prefer FETCH FIRST in queries you want to port, LIMIT where you do not care
```

The two return the same rows, but only one is portable. An extension is not wrong to use; it is a choice to trade portability for convenience. Prefer the standard spelling in SQL you may one day move to another engine, and reach for the extension where you know you will not.

## An omission and its substitute

Put an omission and its substitute side by side. Ask for the standard `BINARY` type and PostgreSQL refuses -- the type does not exist here, which is exactly what the `NO` on `T021` predicts. Ask for `bytea`, PostgreSQL's own binary type, and it is created.

```console runnable
$ CPORT=6500 python3 cf.py substitute
########## substitute
an omitted feature and its PostgreSQL substitute, side by side:
  create temp table b1(x binary(4)) -> 42704 type "binary" does not exist
  create temp table b2(x bytea)     -> ok
the standard BINARY type does not exist here (T021 is NO); bytea is the type PostgreSQL gives you instead
```

The error is not a mistake in your SQL; it is the appendix made concrete. A feature marked `NO` fails to parse because it was never implemented, and the fix is to use the substitute the database does provide, not to keep trying the standard name.

## The appendix is version-specific

The conformance list describes one server. A newer PostgreSQL implements more of the standard than an older one, so a feature that is `NO` today can become `YES` after an upgrade. The counts and the answers you read are the ones *this* version reports.

```console runnable
$ CPORT=6500 python3 cf.py versionspecific
########## versionspecific
the conformance list reflects this server's version, and a later one supports more:
  server: 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
  is_supported = NO  : 296
  is_supported = YES : 459
these counts are what this version reports; read the appendix for the version you run, not a number you memorized
```

This is why the lesson's numbers are tied to the server you ran them on, and why you check the appendix for the version you actually run. "PostgreSQL supports it" is never quite complete; "PostgreSQL 18 supports it" is the real claim.

## Sizes the standard exposes

The standard also defines a companion view for implementation limits, `information_schema.sql_sizing`: the maximum identifier length, the maximum number of columns in a `SELECT`, and more, each as a row with a number. PostgreSQL fills it in with its own limits -- an identifier is capped at 63 characters, and a `SELECT` at 1664 columns.

```console runnable
$ CPORT=6500 python3 cf.py sizing
########## sizing
the standard also exposes implementation limits as a table, information_schema.sql_sizing:
  MAXIMUM COLUMN NAME LENGTH   63
  MAXIMUM COLUMNS IN SELECT    1664
  an identifier past the limit is truncated, not rejected:
  stored as: a_name_that_is_far_too_long_to_fit_in_the_sixty_three_char_limi
63 is the identifier length and 1664 the column ceiling; the next lesson on limits takes these further
```

Notice that an over-long identifier is **truncated**, not rejected: PostgreSQL warns and keeps the first 63 characters. The limits themselves, and what happens when you reach one, are the subject of a later lesson; here they are one more thing the standard lets you query instead of guess.

## The rule

SQL conformance means there is a standard, and a database tells you how much of it you have. PostgreSQL implements most of the standard, omits a few features in favour of its own equivalents, and extends it with conveniences of its own. Read the conformance appendix -- it is the queryable view `information_schema.sql_features`, one row per feature with a `YES` or `NO` -- to know which is which. A feature marked `YES` runs as written, so prefer the standard spelling where you want to port and the extension where you do not, and remember the list is version-specific.

```console runnable
$ CPORT=6500 python3 cf.py rule
########## rule
what SQL conformance means in practice:
  SQL is an ISO standard with a mandatory Core and optional features, each with an id
  PostgreSQL implements most of it, omits some, and extends it with features of its own
  read the conformance appendix -- it is the queryable table information_schema.sql_features
  a feature marked YES runs as written; prefer the standard spelling where you want to port
  the list is version-specific, so check the appendix for the version you actually run
knowing what is standard and what is PostgreSQL is the difference between portable SQL and a lock-in you did not choose
```

Knowing where the line falls between standard SQL and PostgreSQL is the difference between SQL you can move and SQL that has quietly tied itself to one engine. The rest of this module walks that line: the reserved words, the error codes, the documented limits, and the old features you will meet in code that predates them.

```quiz
id: q-cf-standard
question: "What is SQL, and how does a database report how much of it it has?"
options:
  - text: "SQL is an ISO standard (ISO/IEC 9075); PostgreSQL reports its conformance in `information_schema.sql_features`, one row per feature with YES or NO."
    correct: true
    explain: "The standard defines identified features; the view publishes which PostgreSQL implements, so you can query the conformance appendix instead of guessing."
  - text: "SQL is defined by whichever database is most popular, and there is no formal list of features."
    why: "SQL is a formal ISO standard with identified features; `sql_features` lists them with a YES or NO per feature."
  - text: "SQL is a PostgreSQL feature, and other databases copy it."
    why: "SQL predates PostgreSQL and is an international standard; PostgreSQL is one implementation of it, not its origin."
  - text: "Conformance is only described in prose and cannot be queried."
    why: "PostgreSQL ships the appendix as the queryable view `information_schema.sql_features`, not only as prose."
```

```quiz
id: q-cf-core
question: "What distinguishes a Core feature from an optional one in the standard?"
options:
  - text: "Core features are mandatory for any conforming database and their ids begin with E; optional packages use F, S, T and other letters."
    correct: true
    explain: "The id encodes the category: Core is the floor every database must meet, and the rest are optional packages a database chooses to implement."
  - text: "Core features are the ones PostgreSQL wrote; optional ones come from other vendors."
    why: "Core and optional are defined by the standard, not by any vendor; the id says which category a feature is in."
  - text: "Core features are faster; optional ones are slow."
    why: "The distinction is about what is mandatory versus optional in the standard, not about performance."
  - text: "There is no distinction; all features are equally required."
    why: "The standard has a mandatory Core plus optional feature packages; they are not all required."
```

```quiz
id: q-cf-implements
question: "How much of the standard does PostgreSQL implement?"
options:
  - text: "The great majority -- most features are marked supported, including joins, schema definition, MERGE and OLAP operations."
    correct: true
    explain: "The YES rows are the larger share, and the common path is covered, which is why most SQL you write is portable without special effort."
  - text: "Only the Core and nothing optional."
    why: "PostgreSQL implements Core plus a large number of optional features; the supported count is far more than Core alone."
  - text: "Every feature in every revision of the standard."
    why: "Some features are marked NO; PostgreSQL implements most, not all, of the standard."
  - text: "Less than half, so most SQL is non-portable."
    why: "The supported features are the majority, so the common path is portable; the unsupported ones are the minority."
```

```quiz
id: q-cf-omits
question: "Why are the standard `BINARY` and `VARBINARY` types marked NO in PostgreSQL?"
options:
  - text: "PostgreSQL offers `bytea` as its own binary type, so it never implemented the standard spelling."
    correct: true
    explain: "The omission is deliberate: an equivalent of PostgreSQL's own already exists, so the standard types were not added. The appendix records the decision."
  - text: "Binary data cannot be stored in PostgreSQL at all."
    why: "PostgreSQL stores binary data in `bytea`; it is the standard `BINARY`/`VARBINARY` spelling that is absent, not the capability."
  - text: "The feature is too new for the current version."
    why: "It is a deliberate substitution, not a not-yet-implemented feature; `bytea` has long filled the role."
  - text: "Binary types were removed in a recent release."
    why: "They were never implemented under the standard names; PostgreSQL has always used `bytea` instead."
```

```quiz
id: q-cf-standardfeature
question: "What does it mean that `FETCH FIRST n ROWS ONLY` is a supported standard feature?"
options:
  - text: "It runs verbatim in PostgreSQL and in any other conforming database, so a query written that way is portable."
    correct: true
    explain: "A YES feature behaves as the standard describes, so the same text runs on more than one engine -- the point of writing to the standard."
  - text: "It runs only in PostgreSQL and nowhere else."
    why: "Being a standard feature is exactly what makes it portable; it is not PostgreSQL-specific."
  - text: "It is faster than other ways to limit rows."
    why: "Conformance is about behaviour matching the standard, not speed; it limits rows the same as the alternatives."
  - text: "It must be enabled with a setting before it works."
    why: "A supported feature runs as written with no special setting; it is simply part of the SQL PostgreSQL implements."
```

```quiz
id: q-cf-extends
question: "`LIMIT 2` and `FETCH FIRST 2 ROWS ONLY` return the same rows here. What is the difference?"
options:
  - text: "`FETCH FIRST` is standard SQL and portable; `LIMIT` is a PostgreSQL extension that does the same thing but is not standard."
    correct: true
    explain: "Extensions trade portability for convenience; prefer the standard spelling in SQL you may move, and the extension where you will not."
  - text: "`LIMIT` is standard and `FETCH FIRST` is the PostgreSQL extension."
    why: "It is the reverse: `FETCH FIRST ... ROWS ONLY` is the standard spelling, and `LIMIT` is PostgreSQL's non-standard one."
  - text: "They return the same rows by coincidence and are unrelated."
    why: "They are two spellings of the same row-limit operation, one standard and one an extension, not a coincidence."
  - text: "`LIMIT` is faster, which is why PostgreSQL added it."
    why: "They do the same work; the difference is portability -- `LIMIT` is an extension, not a faster path."
```

```quiz
id: q-cf-substitute
question: "A `CREATE TABLE` with a `BINARY(4)` column fails with `type \"binary\" does not exist`. What is the right response?"
options:
  - text: "Use the substitute PostgreSQL provides -- `bytea` -- because `BINARY` is an omitted feature (T021 is NO), not a typo."
    correct: true
    explain: "The error is the appendix made concrete: the type was never implemented, so the fix is the database's own binary type, not retrying the standard name."
  - text: "Install an extension that adds the `BINARY` type."
    why: "PostgreSQL's binary type is the built-in `bytea`; the standard `BINARY` spelling is simply not provided, and `bytea` is the intended substitute."
  - text: "Quote the type name so the parser accepts it."
    why: "Quoting does not create a type that does not exist; the feature is unimplemented, and `bytea` is the substitute."
  - text: "Upgrade to get the `BINARY` type, which exists in newer versions."
    why: "`BINARY` is a deliberate omission with `bytea` in its place, not a feature pending in a later release."
```

```quiz
id: q-cf-version
question: "Why does this lesson say its conformance counts are tied to the server you ran them on?"
options:
  - text: "A newer PostgreSQL implements more of the standard, so a feature that is NO today can be YES after an upgrade; the list describes one version."
    correct: true
    explain: "Conformance grows across releases, so you check the appendix for the version you actually run rather than memorizing a number."
  - text: "The counts change at random between runs on the same server."
    why: "On one server the counts are stable; they differ between versions, which is why they are version-specific, not random."
  - text: "The counts depend on how much data is in the database."
    why: "Conformance is about features the server implements, not the data; it varies with the version, not the row count."
  - text: "Each database in a cluster reports different conformance."
    why: "Conformance is a property of the server version, the same in every database; it changes across versions, not across databases."
```

```quiz
id: q-cf-sizing
question: "What is `information_schema.sql_sizing`, and what happens to an identifier longer than its limit?"
options:
  - text: "It is the standard's view of implementation limits; an over-long identifier is truncated to 63 characters with a warning, not rejected."
    correct: true
    explain: "PostgreSQL fills the view with its own limits and, rather than error, keeps the first 63 characters of a too-long name and warns."
  - text: "It is a list of the largest tables; a long identifier raises an error."
    why: "`sql_sizing` reports implementation limits like the identifier length, and an over-long name is truncated, not an error."
  - text: "It configures the limits; raising a value there lengthens identifiers."
    why: "The view reports fixed limits, it does not set them; the 63-character identifier cap is a compile-time constant here."
  - text: "It is empty in PostgreSQL because the standard view is unsupported."
    why: "PostgreSQL populates `sql_sizing` with its real limits, such as 63 for identifier length and 1664 for columns in a SELECT."
```

SQL is an ISO standard, ISO/IEC 9075, with a mandatory Core and optional feature packages, each with a stable id -- Core ids begin with `E`, optional ones with `F`, `S`, `T` and others. PostgreSQL publishes how much of it it has in `information_schema.sql_features`, one row per feature with a `YES` or `NO`. That view is the conformance appendix in queryable form, and reading it is how you answer "is this standard, and does PostgreSQL have it?" without guessing.

PostgreSQL implements the great majority of the standard, omits a few features in favour of its own equivalents, and extends it with conveniences the standard never defined. The omissions are deliberate -- `BINARY` and `VARBINARY` are `NO` because `bytea` already fills the role, so `BINARY(4)` fails to parse and `bytea` is the substitute. The extensions, like `LIMIT` beside the standard `FETCH FIRST`, do real work but are not portable; prefer the standard spelling in SQL you may move to another engine, and the extension where you will not.

The conformance list describes one version: a newer PostgreSQL supports more, so check the appendix for the server you actually run, and read "PostgreSQL 18 supports it" rather than "PostgreSQL supports it." The standard also exposes implementation limits through `information_schema.sql_sizing` -- the 63-character identifier cap, the 1664-column ceiling -- and an identifier past the limit is truncated with a warning, not rejected. Knowing where the line falls between standard SQL and PostgreSQL is the difference between SQL you can move and SQL quietly tied to one engine.

## Practical tasks

```task
id: cf-t1
title: "Reading the conformance appendix"
folder: /home/learner/lab/cf-t1
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/cf-t1
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6501
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/cf-t1'
  fsync = off
  cluster_name = 'cfl-1'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  createdb -h 127.0.0.1 -p 6501 -U learner app
  psql -h 127.0.0.1 -p 6501 -U learner -w -d app -q -c "create table t(id int, v text); insert into t values (1,'a'),(2,'b'),(3,'c')"
  cp /var/tmp/cf.py $W/cf.py
  echo "setup done"
goal: |
  A cluster is running on port 6501 with a database `app`, a small table `t`, logging every statement, and `cf.py` is already written and reads the port from `CPORT`. Read the conformance appendix: that it is a queryable view, Core versus optional features, what PostgreSQL implements, and what it omits.
  appendix.txt: SQL as an ISO standard, with conformance published as information_schema.sql_features.
  core.txt: a few Core features, whose ids begin with E.
  implements.txt: the count of supported features and a few of them.
  omits.txt: the count of unsupported features and the BINARY types among them.
hints:
  - 'Set CPORT to 6501 so cf.py reaches this task cluster, not the lesson one.'
  - 'The subcommands are appendix for appendix.txt, core for core.txt, implements for implements.txt, omits for omits.txt.'
  - 'The conformance appendix is the queryable view information_schema.sql_features, one row per feature with YES or NO.'
  - 'A Core feature''s id begins with E and is mandatory; F, S and T ids are optional packages.'
  - 'PostgreSQL implements most of the standard and omits a few features in favour of its own, like bytea for BINARY.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/cf-t1
  W=/home/learner/lab/cf-t1
  export CPORT=6501
  echo "=== the standard, and the appendix that tracks it" > $W/appendix.txt
  python3 cf.py appendix >> $W/appendix.txt
  echo "=== core and optional features" > $W/core.txt
  python3 cf.py core >> $W/core.txt
  echo "=== what PostgreSQL implements" > $W/implements.txt
  python3 cf.py implements >> $W/implements.txt
  echo "=== what PostgreSQL omits" > $W/omits.txt
  python3 cf.py omits >> $W/omits.txt
  cd $W
  for F in appendix.txt core.txt implements.txt omits.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' appendix.txt core.txt implements.txt omits.txt
  ls -1 appendix.txt core.txt implements.txt omits.txt
checks:
  - name: "the standard, and the appendix that tracks it"
    run: cd /home/learner/lab/cf-t1 && test -s appendix.txt && cat appendix.txt
    expect: |
      === the standard, and the appendix that tracks it
      ########## appendix
      SQL is an ISO standard (ISO/IEC 9075); PostgreSQL ships its conformance as a table:
        server: 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
        rows in information_schema.sql_features: 755
        its columns: feature_id, feature_name, sub_feature_id, sub_feature_name, is_supported
      the conformance appendix is queryable: every standard feature has an id and a YES or NO
  - name: "core and optional features"
    run: cd /home/learner/lab/cf-t1 && test -s core.txt && cat core.txt
    expect: |
      === core and optional features
      ########## core
      the standard is a mandatory Core plus optional features, each with an id:
        a few of the Core features, whose ids begin with E:
        E011   Numeric data types                                     YES
        E021   Character data types                                   YES
        E031   Identifiers                                            YES
        E051   Basic query specification                              YES
        E061   Basic predicates and search conditions                 YES
      an E-id is Core and every conforming database must have it; F, S, T and others are optional feature packages
  - name: "what PostgreSQL implements"
    run: cd /home/learner/lab/cf-t1 && test -s implements.txt && cat implements.txt
    expect: |
      === what PostgreSQL implements
      ########## implements
      PostgreSQL implements most of the standard:
        features marked supported (is_supported = YES): 459
        a few of them:
        F041   Basic joined table                                     YES
        F311   Schema definition statement                            YES
        F312   MERGE statement                                        YES
        T611   Elementary OLAP operations                             YES
      basic joins, schema definition, MERGE and OLAP operations are all present
  - name: "what PostgreSQL omits"
    run: cd /home/learner/lab/cf-t1 && test -s omits.txt && cat omits.txt
    expect: |
      === what PostgreSQL omits
      ########## omits
      and it omits some, often because it offers its own form instead:
        features marked unsupported (is_supported = NO): 296
        a few of them:
        T011   Timestamp in Information Schema                        NO
        T021   BINARY and VARBINARY data types                        NO
        T022   Advanced support for BINARY and VARBINARY data types   NO
      the BINARY and VARBINARY types are omitted; PostgreSQL has bytea in their place
```

```task
id: cf-t2
title: "Standard, extended, omitted"
folder: /home/learner/lab/cf-t2
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/cf-t2
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6502
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/cf-t2'
  fsync = off
  cluster_name = 'cfl-2'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  createdb -h 127.0.0.1 -p 6502 -U learner app
  psql -h 127.0.0.1 -p 6502 -U learner -w -d app -q -c "create table t(id int, v text); insert into t values (1,'a'),(2,'b'),(3,'c')"
  cp /var/tmp/cf.py $W/cf.py
  echo "setup done"
goal: |
  A cluster is running on port 6502 with a database `app`, a small table `t`, logging every statement, and `cf.py` reads the port from `CPORT`. Show a standard feature running as written, a PostgreSQL extension beside it, an omission with its substitute, and how to look a feature up by id.
  standardfeature.txt: FETCH FIRST, the standard's row limit, run verbatim.
  extends.txt: LIMIT, a PostgreSQL extension, returning the same rows as FETCH FIRST.
  substitute.txt: the standard BINARY type failing while bytea is created.
  lookup.txt: three feature ids looked up for their YES or NO.
hints:
  - 'Set CPORT to 6502 so cf.py reaches this task cluster.'
  - 'The subcommands are standardfeature for standardfeature.txt, extends for extends.txt, substitute for substitute.txt, lookup for lookup.txt.'
  - 'FETCH FIRST ... ROWS ONLY is standard SQL; LIMIT is PostgreSQL''s non-standard spelling of the same thing.'
  - 'An omitted feature fails to parse; the fix is the substitute PostgreSQL provides, not retrying the standard name.'
  - 'To check whether a feature is supported here, look up its id in information_schema.sql_features.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/cf-t2
  W=/home/learner/lab/cf-t2
  export CPORT=6502
  echo "=== a standard feature, run as written" > $W/standardfeature.txt
  python3 cf.py standardfeature >> $W/standardfeature.txt
  echo "=== where PostgreSQL extends the standard" > $W/extends.txt
  python3 cf.py extends >> $W/extends.txt
  echo "=== an omission and its substitute" > $W/substitute.txt
  python3 cf.py substitute >> $W/substitute.txt
  echo "=== look a feature up by id" > $W/lookup.txt
  python3 cf.py lookup >> $W/lookup.txt
  cd $W
  for F in standardfeature.txt extends.txt substitute.txt lookup.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' standardfeature.txt extends.txt substitute.txt lookup.txt
  ls -1 standardfeature.txt extends.txt substitute.txt lookup.txt
checks:
  - name: "a standard feature, run as written"
    run: cd /home/learner/lab/cf-t2 && test -s standardfeature.txt && cat standardfeature.txt
    expect: |
      === a standard feature, run as written
      ########## standardfeature
      a supported standard feature runs as written; FETCH FIRST is the standard's row limit:
        select id, v from t order by id fetch first 2 rows only:
           1 a
           2 b
      FETCH FIRST ... ROWS ONLY is standard SQL and portable to other conforming databases
  - name: "where PostgreSQL extends the standard"
    run: cd /home/learner/lab/cf-t2 && test -s extends.txt && cat extends.txt
    expect: |
      === where PostgreSQL extends the standard
      ########## extends
      PostgreSQL also extends the standard; LIMIT is its own spelling of the same row limit:
        FETCH FIRST 2 ROWS ONLY -> [(1, 'a'), (2, 'b')]
        LIMIT 2                 -> [(1, 'a'), (2, 'b')]
        the two return the same rows: True
      LIMIT is not standard SQL; prefer FETCH FIRST in queries you want to port, LIMIT where you do not care
  - name: "an omission and its substitute"
    run: cd /home/learner/lab/cf-t2 && test -s substitute.txt && cat substitute.txt
    expect: |
      === an omission and its substitute
      ########## substitute
      an omitted feature and its PostgreSQL substitute, side by side:
        create temp table b1(x binary(4)) -> 42704 type "binary" does not exist
        create temp table b2(x bytea)     -> ok
      the standard BINARY type does not exist here (T021 is NO); bytea is the type PostgreSQL gives you instead
  - name: "look a feature up by id"
    run: cd /home/learner/lab/cf-t2 && test -s lookup.txt && cat lookup.txt
    expect: |
      === look a feature up by id
      ########## lookup
      to check whether a feature is supported here, look up its id:
        E011   Numeric data types                                     YES
        F312   MERGE statement                                        YES
        T021   BINARY and VARBINARY data types                        NO
      E011 and MERGE are supported; the BINARY types are not -- the query a developer runs before relying on a feature
```

```task
id: cf-t3
title: "Granularity, sizing, version, and the rule"
folder: /home/learner/lab/cf-t3
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/cf-t3
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6503
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/cf-t3'
  fsync = off
  cluster_name = 'cfl-3'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  createdb -h 127.0.0.1 -p 6503 -U learner app
  psql -h 127.0.0.1 -p 6503 -U learner -w -d app -q -c "create table t(id int, v text); insert into t values (1,'a'),(2,'b'),(3,'c')"
  cp /var/tmp/cf.py $W/cf.py
  echo "setup done"
goal: |
  A cluster is running on port 6503 with a database `app`, a small table `t`, logging every statement, and `cf.py` reads the port from `CPORT`. Show the appendix's sub-feature granularity, the sizes the standard exposes, why the list is version-specific, and the rule.
  subfeatures.txt: a feature broken into the sub-features the standard names.
  sizing.txt: information_schema.sql_sizing, and an over-long identifier truncated.
  versionspecific.txt: the supported and unsupported counts this version reports.
  rule.txt: the rule, what conformance means in practice.
hints:
  - 'Set CPORT to 6503 so cf.py reaches this task cluster.'
  - 'The subcommands are subfeatures for subfeatures.txt, sizing for sizing.txt, versionspecific for versionspecific.txt, rule for rule.txt.'
  - 'A feature can have sub-features, each on its own row; E011 Numeric data types breaks into the specific numeric types.'
  - 'information_schema.sql_sizing reports limits; an identifier past 63 characters is truncated, not rejected.'
  - 'The conformance list describes one server version, so the counts are tied to the version you run.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/cf-t3
  W=/home/learner/lab/cf-t3
  export CPORT=6503
  echo "=== sub-feature granularity" > $W/subfeatures.txt
  python3 cf.py subfeatures >> $W/subfeatures.txt
  echo "=== sizes the standard exposes" > $W/sizing.txt
  python3 cf.py sizing >> $W/sizing.txt
  echo "=== the appendix is version-specific" > $W/versionspecific.txt
  python3 cf.py versionspecific >> $W/versionspecific.txt
  echo "=== the rule" > $W/rule.txt
  python3 cf.py rule >> $W/rule.txt
  cd $W
  for F in subfeatures.txt sizing.txt versionspecific.txt rule.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' subfeatures.txt sizing.txt versionspecific.txt rule.txt
  ls -1 subfeatures.txt sizing.txt versionspecific.txt rule.txt
checks:
  - name: "sub-feature granularity"
    run: cd /home/learner/lab/cf-t3 && test -s subfeatures.txt && cat subfeatures.txt
    expect: |
      === sub-feature granularity
      ########## subfeatures
      a feature can have sub-features, each tracked on its own row:
        E011.01  INTEGER and SMALLINT data types          YES
        E011.02  REAL, DOUBLE PRECISION, and FLOAT data types YES
        E011.03  DECIMAL and NUMERIC data types           YES
        E011.04  Arithmetic operators                     YES
        E011.05  Numeric comparison                       YES
        E011.06  Implicit casting among the numeric data types YES
      the appendix is granular: E011 Numeric data types breaks into the specific numeric types the standard names
  - name: "sizes the standard exposes"
    run: cd /home/learner/lab/cf-t3 && test -s sizing.txt && cat sizing.txt
    expect: |
      === sizes the standard exposes
      ########## sizing
      the standard also exposes implementation limits as a table, information_schema.sql_sizing:
        MAXIMUM COLUMN NAME LENGTH   63
        MAXIMUM COLUMNS IN SELECT    1664
        an identifier past the limit is truncated, not rejected:
        stored as: a_name_that_is_far_too_long_to_fit_in_the_sixty_three_char_limi
      63 is the identifier length and 1664 the column ceiling; the next lesson on limits takes these further
  - name: "the appendix is version-specific"
    run: cd /home/learner/lab/cf-t3 && test -s versionspecific.txt && cat versionspecific.txt
    expect: |
      === the appendix is version-specific
      ########## versionspecific
      the conformance list reflects this server's version, and a later one supports more:
        server: 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
        is_supported = NO  : 296
        is_supported = YES : 459
      these counts are what this version reports; read the appendix for the version you run, not a number you memorized
  - name: "the rule"
    run: cd /home/learner/lab/cf-t3 && test -s rule.txt && cat rule.txt
    expect: |
      === the rule
      ########## rule
      what SQL conformance means in practice:
        SQL is an ISO standard with a mandatory Core and optional features, each with an id
        PostgreSQL implements most of it, omits some, and extends it with features of its own
        read the conformance appendix -- it is the queryable table information_schema.sql_features
        a feature marked YES runs as written; prefer the standard spelling where you want to port
        the list is version-specific, so check the appendix for the version you actually run
      knowing what is standard and what is PostgreSQL is the difference between portable SQL and a lock-in you did not choose
```
