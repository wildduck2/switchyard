---
id: obsolete-and-renamed-features
title: "Obsolete and renamed features"
objective: "Recognize what old code is doing with serial, WITH OIDS, money and the parameters that were renamed."
objectives:
  - "Read a serial column as an integer plus an owned sequence, and prefer GENERATED AS IDENTITY in new tables."
  - "Recognize that WITH OIDS and the hidden oid column were removed, and that the money type is locale-dependent where numeric is not."
  - "Spot a configuration parameter that was renamed or removed, and look up the current name."
---

## What serial really is

Open any PostgreSQL schema written before a few years ago and the auto-incrementing keys are `serial` columns. `serial` looks like a type, but it is not one: it is a shorthand that expands into an ordinary integer column whose default pulls the next value from a sequence. The lab is a single cluster in `/home/learner/ob` on port 6540 with a database `app`, and a driver `ob.py` that reads the port from `OBPORT` and shows each old feature below.

```console runnable
$ OBPORT=6540 python3 ob.py serial
########## serial
`serial` is the old way to get an auto-incrementing key. It is not a real type: it is a
macro that expands into an integer column fed by a sequence. The table still works:
  row: id=1 v=a
  row: id=2 v=b
  the id column's default: nextval('s_id_seq'::regclass)
the column is a plain integer; the auto-increment is a sequence named behind it
```

The rows number themselves because the column's default is `nextval(...)` on a sequence PostgreSQL created for you. The column itself is a plain `integer`; the auto-increment lives in the sequence behind it. So `serial` is not a thing the table *has*, it is three separate objects the shorthand set up.

## The three objects serial sets up

Those three objects are a sequence, a column default that calls it, and an ownership link that ties the sequence to the column. Knowing they are separate is what lets you read -- and fix -- a `serial` column, because each can be inspected and each can be changed.

```console runnable
$ OBPORT=6540 python3 ob.py serialobjects
########## serialobjects
`serial` creates three things: a sequence, a column default that calls it, and an
ownership link so the sequence belongs to the column. You can see each one:
  the sequence serial made: o.s_id_seq
  the column default: nextval('s_id_seq'::regclass)
  that object's relkind: S (S = sequence)
  after DROP TABLE s, sequences named s_id_seq left: 0
the sequence is owned by the column, so dropping the table drops the sequence too
```

`pg_get_serial_sequence` names the sequence; the column default calls it; the sequence's `relkind` is `S`. The ownership link is the subtle one: the sequence is *owned by* the column, so dropping the table drops the sequence with it -- which is why the count is `0` after the `DROP TABLE`. Without that link the sequence would be left orphaned.

## The modern replacement: identity

Since the SQL standard's identity columns arrived, `serial` is the old spelling. The current way to write the same auto-incrementing key is `GENERATED ... AS IDENTITY`, and new tables should use it.

```console runnable
$ OBPORT=6540 python3 ob.py identity
########## identity
the modern, standard replacement is an identity column: GENERATED ... AS IDENTITY.
It does the same job and is the SQL standard's spelling:
  row: id=1 v=a
  row: id=2 v=b
  is_identity: YES  identity_generation: BY DEFAULT
  the column default: (null) (none -- identity is not a default)
same result, but the catalog marks it an identity column, not a column with a sequence default
```

The rows number themselves exactly as before, but the catalog describes the column differently: `is_identity` is `YES` and there is no column default at all. The sequence still exists, but it is an internal part of the identity column rather than a separate object you default against. Same behaviour, standard spelling, and -- as the next section shows -- a column that actually guards itself.

## Why identity is better than serial

The difference that matters in practice is protection. A `serial` column does nothing to stop you writing an explicit value past the sequence; an identity column declared `GENERATED ALWAYS` refuses it.

```console runnable
$ OBPORT=6540 python3 ob.py serialvsidentity
########## serialvsidentity
the difference that bites: serial does not guard the column, identity ALWAYS does.
  serial, inserting an explicit id=100 -> OK
  serial, next auto id -> 2 (the sequence never saw 100; a later key collides)
  identity ALWAYS, inserting an explicit id=5 -> 428C9 cannot insert a non-DEFAULT value into column "id"
serial lets a hand-written id slip past the sequence; GENERATED ALWAYS refuses it
```

Writing `id = 100` into the serial table succeeds, and the sequence -- which never saw that write -- hands out `2` next, so a future key will collide with the `100` already there. The identity column declared `ALWAYS` rejects the hand-written `5` outright with `428C9`. That is the bug `serial` quietly allows and identity prevents, and it is the reason to prefer identity in new code.

## WITH OIDS was removed

Older DDL sometimes declares a table `WITH OIDS`, asking for a hidden object-identifier column on every row. PostgreSQL removed that feature in version 12, so the clause no longer parses.

```console runnable
$ OBPORT=6540 python3 ob.py oids
########## oids
tables once carried a hidden object identifier, declared with WITH OIDS. PostgreSQL
removed it in version 12, so the old clause no longer works:
  create table ... with oids -> 42601 syntax error at or near "oids"
  create table ... without oids -> OK (still accepted, and a no-op)
WITH OIDS in old DDL is a hard error now; WITHOUT OIDS is tolerated but does nothing
```

`WITH OIDS` is now a hard syntax error, `42601` -- old DDL carrying it will not run as written. Its opposite, `WITHOUT OIDS`, is still accepted but does nothing, because there are no OIDs to turn off; it survives only so that old scripts asking for the default behaviour still run. When you meet `WITH OIDS`, the fix is to delete the clause and give the table a real primary key.

## The oid column is gone too

Because the hidden column was removed, code that *read* the OID breaks as well -- a query that selected the system `oid` column from a user table no longer finds it.

```console runnable
$ OBPORT=6540 python3 ob.py oidcolumn
########## oidcolumn
the hidden oid column is gone from ordinary tables too, so code that read it breaks:
  select oid from t -> 42703 column "oid" does not exist
  select v from t -> OK (the real column is fine)
a query selecting the system oid column from a user table fails; only the data columns remain
```

Selecting `oid` from an ordinary table fails with `42703`, column does not exist, while the real data columns are untouched. An application that leaned on the row OID as an identifier -- some old ones did -- has to be changed to use a proper key column instead. The OID lives on only in the system catalogs, never in your tables.

## The money type and its locale

The `money` type stores a currency amount, and it is tempting because it prints with a currency symbol. The catch is that the symbol and the grouping come from the server's `lc_monetary` locale, not from your data, so the same value prints differently on differently-configured servers.

```console runnable
$ OBPORT=6540 python3 ob.py money
########## money
the `money` type stores a currency amount, but its formatting depends on the server's
lc_monetary locale, so the same value prints differently on differently-configured servers:
  lc_monetary in this session: C
  '1234.56'::money -> $1,234.56
  '1234.56'::money + '1'::money -> $1,235.56
the value carries a currency symbol and grouping fixed by the server locale, not by your data
```

Pinned to the `C` locale the value prints as `$1,234.56`; on a server configured for another locale the symbol, the decimal mark and the grouping all change. The amount is the same, but its text form is a property of the server. That coupling of a stored value to server configuration is why `money` is discouraged.

## Store amounts as numeric

The recommended type for money amounts is `numeric`, which is exact, carries no locale, and lets you choose the precision and scale yourself.

```console runnable
$ OBPORT=6540 python3 ob.py moneynumeric
########## moneynumeric
the recommended type is numeric, which is exact, locale-free and lets you choose the scale:
  numeric(10,2) stores: 1.00
  numeric(10,2) stores: 1234.56
  sum -> 1235.56
numeric holds the amount with no currency symbol and no locale; format it for display, store it plain
```

`numeric(10,2)` stores the amount as a plain number -- no symbol, no grouping, no dependence on the server -- and arithmetic on it is exact. You format it for display at the edge of the application, where you also decide the currency and the locale, and you store only the number. The rule is: compute and store in `numeric`, format for people separately.

## Parameters that were renamed

The last kind of obsolete thing is in the configuration, not the SQL. Parameters get renamed and removed between versions, so an old `postgresql.conf` setting -- or a `SHOW` in old code -- can name a parameter the server no longer recognizes.

```console runnable
$ OBPORT=6540 python3 ob.py renamed
########## renamed
configuration parameters get renamed between versions, so old postgresql.conf settings
stop being recognized. Two that were renamed, old name then new:
  SHOW wal_keep_segments -> 42704 unrecognized configuration parameter "wal_keep_segments" (renamed in 13)
  SHOW wal_keep_size     -> 0 (the new name)
  SHOW checkpoint_segments -> 42704 unrecognized configuration parameter "checkpoint_segments" (removed in 9.5)
  SHOW max_wal_size        -> 1GB (its replacement)
an old name raises unrecognized configuration parameter; the manual's appendix lists what each became
```

`wal_keep_segments` was renamed to `wal_keep_size` in version 13; `checkpoint_segments` was replaced by `max_wal_size` back in 9.5. The old names raise `42704`, unrecognized configuration parameter, while the new names resolve. When a setting the server rejects turns up in old configuration, it is almost always one of these renames, and the appendix of release notes lists what each one became.

## The rule

None of these features make old code *wrong to read* -- they make it code you read with the history in mind, and write differently today.

```console runnable
$ OBPORT=6540 python3 ob.py rule
########## rule
old code leans on features PostgreSQL has moved past. Read them for what they mean now:
  serial      -> an integer plus a sequence; prefer GENERATED AS IDENTITY in new tables
  WITH OIDS   -> removed in 12; the clause errors and the hidden oid column is gone
  money       -> a locale-dependent currency type; prefer numeric for amounts
  a renamed GUC -> an old parameter name that no longer resolves; look up its new name
none of these make old code wrong to read, but new code should use the current spelling
```

Read `serial` as an integer plus an owned sequence and reach for `GENERATED AS IDENTITY` in new tables; treat `WITH OIDS` and the `oid` column as removed; prefer `numeric` to `money`; and when a configuration parameter will not resolve, look up the name it was given. The next lesson stays with versions, turning from the features a version removed to the version policy itself -- what a major and a minor release change, how long each is supported, and what an upgrade asks of you.

```quiz
id: q-ob-serial
question: "You find a column declared `id serial`. What is it, really?"
options:
  - text: "An ordinary integer column whose default calls nextval() on a sequence PostgreSQL created for it."
    correct: true
    explain: "serial is not a type; it is a shorthand that expands into an integer column, a sequence, and a default that pulls the next value from the sequence."
  - text: "A special auto-incrementing data type stored differently from an integer."
    why: "The stored column is a plain integer; serial is only shorthand for that integer plus a sequence and a default, not a distinct storage type."
  - text: "A column that PostgreSQL increments internally with no sequence involved."
    why: "There is a real sequence behind it -- you can see it with pg_get_serial_sequence -- and the default calls nextval() on that sequence."
  - text: "The same thing as a primary key; the two always go together."
    why: "serial sets up auto-increment; a primary key is a separate constraint. A serial column need not be a primary key, and a primary key need not be serial."
```

```quiz
id: q-ob-objects
question: "A `serial` column sets up a sequence. What happens to that sequence when you `DROP TABLE`?"
options:
  - text: "It is dropped too, because the sequence is owned by the column."
    correct: true
    explain: "serial creates an ownership link tying the sequence to the column, so dropping the table (or the column) drops the sequence with it rather than leaving it orphaned."
  - text: "It is left behind as an orphaned sequence you must drop separately."
    why: "The ownership link means the sequence is dropped with the column; it is not left orphaned. (Dropping just the default without the ownership would orphan it.)"
  - text: "Nothing -- sequences are independent and never dropped automatically."
    why: "A serial sequence is owned by its column, so it is dropped automatically with the table; it is not independent."
  - text: "It is converted into an identity column automatically."
    why: "Dropping the table simply drops the owned sequence; nothing is converted to identity."
```

```quiz
id: q-ob-identity
question: "What is the modern, standard replacement for `serial` in a new table?"
options:
  - text: "A column declared GENERATED ... AS IDENTITY, which the catalog marks is_identity = YES with no column default."
    correct: true
    explain: "Identity columns are the SQL standard's spelling; they give the same auto-increment but are recorded as an identity column rather than a column with a sequence default."
  - text: "There is no replacement; serial is still the recommended way."
    why: "serial is the older spelling; GENERATED AS IDENTITY is the standard replacement recommended for new tables."
  - text: "A plain integer with a trigger that increments it."
    why: "A trigger is unnecessary and error-prone; GENERATED AS IDENTITY is the built-in, standard replacement."
  - text: "A uuid column, which auto-increments by default."
    why: "A uuid does not auto-increment; the replacement for serial's auto-increment is an identity column."
```

```quiz
id: q-ob-vs
question: "Why is an identity column declared GENERATED ALWAYS safer than a serial column?"
options:
  - text: "serial lets you insert an explicit value past the sequence (so a later key collides); GENERATED ALWAYS refuses a hand-written value."
    correct: true
    explain: "Writing id=100 into a serial column succeeds while the sequence stays at 2, setting up a future collision; an ALWAYS identity column rejects the explicit value with 428C9."
  - text: "serial is slower because the sequence is stored on disk and identity is in memory."
    why: "Both use a real sequence; the difference is protection, not speed. serial does not guard the column against explicit writes; ALWAYS identity does."
  - text: "identity columns cannot be used as primary keys, which avoids conflicts."
    why: "Identity columns are commonly primary keys; the safety comes from ALWAYS refusing hand-written values, not from any restriction on keys."
  - text: "There is no real difference; the two behave identically."
    why: "They differ: serial allows an explicit value that bypasses the sequence, while GENERATED ALWAYS rejects it -- exactly the bug that matters."
```

```quiz
id: q-ob-oids
question: "Old DDL declares a table `WITH OIDS`. What happens when you run it on a current PostgreSQL?"
options:
  - text: "It fails with a syntax error (42601); WITH OIDS was removed in version 12."
    correct: true
    explain: "The clause no longer parses; the fix is to delete WITH OIDS and give the table a real primary key. (WITHOUT OIDS is still tolerated as a no-op.)"
  - text: "It works exactly as before, adding a hidden oid column to every row."
    why: "WITH OIDS was removed in version 12; the clause now raises a syntax error rather than adding a hidden column."
  - text: "It is silently ignored and the table is created without OIDs."
    why: "WITH OIDS is a hard syntax error, not silently ignored. Only WITHOUT OIDS is tolerated as a no-op."
  - text: "It creates the table but prints a deprecation warning."
    why: "There is no warning path; the clause fails outright with a syntax error."
```

```quiz
id: q-ob-oidcol
question: "Legacy code runs `SELECT oid FROM my_table` on an ordinary table. What happens now?"
options:
  - text: "It fails with 42703, column does not exist -- the hidden oid column was removed with the WITH OIDS feature."
    correct: true
    explain: "User tables no longer carry a system oid column, so selecting it fails; the data columns are unaffected. Such code must use a real key column instead."
  - text: "It returns a unique oid for each row as it always did."
    why: "Ordinary tables no longer have a system oid column, so the select fails; the OID survives only in the system catalogs."
  - text: "It returns NULL for every row."
    why: "The column does not exist at all, so the query errors with 42703 rather than returning NULLs."
  - text: "It returns the row's primary key value."
    why: "oid and the primary key are unrelated; the oid column is simply gone, so the query fails."
```

```quiz
id: q-ob-money
question: "Why is the `money` type discouraged for storing amounts?"
options:
  - text: "Its text form -- the currency symbol, decimal mark and grouping -- comes from the server's lc_monetary locale, coupling a stored value to server configuration."
    correct: true
    explain: "The same money value prints differently depending on the server's locale, so its representation is a property of the server, not of your data."
  - text: "It cannot store values larger than 1000."
    why: "money handles large values; the problem is its locale-dependent formatting, not its range."
  - text: "It rounds every value to whole units, losing the cents."
    why: "money keeps fractional units; the issue is that its formatting depends on the server locale, not rounding."
  - text: "It is slower to add than numeric."
    why: "Performance is not the concern; the concern is that money's representation is tied to the server's lc_monetary locale."
```

```quiz
id: q-ob-numeric
question: "What should you use instead of `money` for currency amounts, and why?"
options:
  - text: "numeric(p,s): it is exact, carries no locale, and you format it for display at the application's edge."
    correct: true
    explain: "numeric stores the plain amount with no symbol or grouping; you choose precision and scale, compute exactly, and apply currency and locale only when formatting for people."
  - text: "float8, because currency math needs floating point."
    why: "Floating point is inexact and wrong for money; numeric is exact and is the recommended type."
  - text: "text, so you can store the currency symbol with the amount."
    why: "Storing amounts as text prevents arithmetic and invites formatting bugs; numeric stores the plain number and you format separately."
  - text: "money is fine as long as the server locale never changes."
    why: "Tying correctness to a server setting is exactly the fragility to avoid; numeric removes the dependency entirely."
```

```quiz
id: q-ob-renamed
question: "An old postgresql.conf sets `wal_keep_segments`, and the server rejects it as an unrecognized parameter. What is going on?"
options:
  - text: "The parameter was renamed (to wal_keep_size in version 13); old names raise 42704, and the current name must be used instead."
    correct: true
    explain: "Configuration parameters are renamed and removed between versions; a setting the server rejects is almost always a rename, and the release notes list what each became."
  - text: "The parameter is misspelled and the correct spelling is wal_keep_segments."
    why: "The spelling is the old-but-correct name for its era; it was renamed to wal_keep_size in version 13, which is why the current server rejects it."
  - text: "The server is broken and needs reinstalling."
    why: "Nothing is broken; the parameter was renamed between versions, so the old name no longer resolves."
  - text: "That parameter can only be set at compile time, not in the config file."
    why: "It is a normal GUC that was renamed; the rejection is because the old name was replaced, not because of where it can be set."
```

Old PostgreSQL code leans on features the project has moved past, and reading it correctly means knowing what each one is now. A `serial` column is not a type: it is shorthand for an ordinary integer column, a sequence, and a default that calls `nextval()` on that sequence, plus an ownership link so the sequence is dropped with the column. The modern, standard replacement is `GENERATED ... AS IDENTITY` -- the catalog records it as an identity column with no column default -- and it is better than `serial` for one concrete reason: a `serial` column lets you write an explicit value straight past the sequence, so a later generated key collides, while a column declared `GENERATED ALWAYS` refuses the hand-written value with `428C9`. Use identity in new tables.

`WITH OIDS` asked for a hidden object-identifier column on every row; PostgreSQL removed it in version 12, so the clause is now a syntax error (`42601`) and the hidden `oid` column is gone from user tables -- a query selecting it fails with `42703`. The companion `WITHOUT OIDS` is still tolerated as a no-op. The `money` type is discouraged because its text form -- currency symbol, decimal mark, grouping -- comes from the server's `lc_monetary` locale, coupling a stored value to server configuration; store amounts in `numeric(p,s)`, which is exact and locale-free, and format them for people at the application's edge.

The last obsolete thing is in the configuration: parameters get renamed and removed between versions, so an old setting can name a parameter the server no longer recognizes and raise `42704`. `wal_keep_segments` became `wal_keep_size` in version 13; `checkpoint_segments` was replaced by `max_wal_size` in 9.5. None of these make old code wrong to read, but new code should use the current spelling -- an identity column, a real primary key, a `numeric` amount, and the parameter's current name.

## Practical tasks

```task
id: ob-t1
title: "Serial and the identity column"
folder: /home/learner/lab/ob-t1
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/ob-t1
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6541
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/ob-t1'
  fsync = off
  cluster_name = 'obl-1'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  createdb -h 127.0.0.1 -p 6541 -U learner app
  cp /var/tmp/ob.py $W/ob.py
  echo "setup done"
goal: |
  A cluster is running on port 6541 with a database `app`, and `ob.py` is already written and reads the port from `OBPORT`. Show what a serial column really is, the three objects it sets up, the modern identity replacement, and why identity is safer.
  serial.txt: a serial column auto-incrementing, its default a nextval() on a sequence.
  serialobjects.txt: the sequence, the default and the ownership link, and the sequence dropped with the table.
  identity.txt: the same key written as GENERATED AS IDENTITY, marked is_identity in the catalog.
  serialvsidentity.txt: serial letting an explicit id past the sequence, identity ALWAYS refusing it.
hints:
  - 'Set OBPORT to 6541 so ob.py reaches this task cluster, not the lesson one.'
  - 'The subcommands are serial for serial.txt, serialobjects for serialobjects.txt, identity for identity.txt, serialvsidentity for serialvsidentity.txt.'
  - 'serial is not a type: it is an integer column, a sequence, and a default that calls nextval() on it.'
  - 'The serial sequence is owned by its column, so dropping the table drops the sequence too.'
  - 'GENERATED ALWAYS AS IDENTITY refuses a hand-written value (428C9) where serial accepts it.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/ob-t1
  W=/home/learner/lab/ob-t1
  export OBPORT=6541
  echo "=== what serial really is" > $W/serial.txt
  python3 ob.py serial >> $W/serial.txt
  echo "=== the three objects serial sets up" > $W/serialobjects.txt
  python3 ob.py serialobjects >> $W/serialobjects.txt
  echo "=== the modern replacement: identity" > $W/identity.txt
  python3 ob.py identity >> $W/identity.txt
  echo "=== why identity is better than serial" > $W/serialvsidentity.txt
  python3 ob.py serialvsidentity >> $W/serialvsidentity.txt
  cd $W
  for F in serial.txt serialobjects.txt identity.txt serialvsidentity.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' serial.txt serialobjects.txt identity.txt serialvsidentity.txt
  ls -1 serial.txt serialobjects.txt identity.txt serialvsidentity.txt
checks:
  - name: "what serial really is"
    run: cd /home/learner/lab/ob-t1 && test -s serial.txt && cat serial.txt
    expect: |
      === what serial really is
      ########## serial
      `serial` is the old way to get an auto-incrementing key. It is not a real type: it is a
      macro that expands into an integer column fed by a sequence. The table still works:
        row: id=1 v=a
        row: id=2 v=b
        the id column's default: nextval('s_id_seq'::regclass)
      the column is a plain integer; the auto-increment is a sequence named behind it
  - name: "the three objects serial sets up"
    run: cd /home/learner/lab/ob-t1 && test -s serialobjects.txt && cat serialobjects.txt
    expect: |
      === the three objects serial sets up
      ########## serialobjects
      `serial` creates three things: a sequence, a column default that calls it, and an
      ownership link so the sequence belongs to the column. You can see each one:
        the sequence serial made: o.s_id_seq
        the column default: nextval('s_id_seq'::regclass)
        that object's relkind: S (S = sequence)
        after DROP TABLE s, sequences named s_id_seq left: 0
      the sequence is owned by the column, so dropping the table drops the sequence too
  - name: "the modern replacement: identity"
    run: cd /home/learner/lab/ob-t1 && test -s identity.txt && cat identity.txt
    expect: |
      === the modern replacement: identity
      ########## identity
      the modern, standard replacement is an identity column: GENERATED ... AS IDENTITY.
      It does the same job and is the SQL standard's spelling:
        row: id=1 v=a
        row: id=2 v=b
        is_identity: YES  identity_generation: BY DEFAULT
        the column default: (null) (none -- identity is not a default)
      same result, but the catalog marks it an identity column, not a column with a sequence default
  - name: "why identity is better than serial"
    run: cd /home/learner/lab/ob-t1 && test -s serialvsidentity.txt && cat serialvsidentity.txt
    expect: |
      === why identity is better than serial
      ########## serialvsidentity
      the difference that bites: serial does not guard the column, identity ALWAYS does.
        serial, inserting an explicit id=100 -> OK
        serial, next auto id -> 2 (the sequence never saw 100; a later key collides)
        identity ALWAYS, inserting an explicit id=5 -> 428C9 cannot insert a non-DEFAULT value into column "id"
      serial lets a hand-written id slip past the sequence; GENERATED ALWAYS refuses it
```

```task
id: ob-t2
title: "The removed OIDs and the money type"
folder: /home/learner/lab/ob-t2
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/ob-t2
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6542
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/ob-t2'
  fsync = off
  cluster_name = 'obl-2'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  createdb -h 127.0.0.1 -p 6542 -U learner app
  cp /var/tmp/ob.py $W/ob.py
  echo "setup done"
goal: |
  A cluster is running on port 6542 with a database `app`, and `ob.py` reads the port from `OBPORT`. Show that WITH OIDS and the hidden oid column were removed, and that the money type is locale-dependent where numeric is not.
  oids.txt: WITH OIDS now a syntax error, WITHOUT OIDS tolerated as a no-op.
  oidcolumn.txt: selecting the system oid column from a user table failing with 42703.
  money.txt: the money type printing with a locale-fixed currency symbol and grouping.
  moneynumeric.txt: numeric storing the plain amount, exact and locale-free.
hints:
  - 'Set OBPORT to 6542 so ob.py reaches this task cluster.'
  - 'The subcommands are oids for oids.txt, oidcolumn for oidcolumn.txt, money for money.txt, moneynumeric for moneynumeric.txt.'
  - 'WITH OIDS was removed in version 12; the clause raises a syntax error (42601) and the oid column is gone (42703).'
  - 'The money type''s symbol and grouping come from the server''s lc_monetary locale, not from the data.'
  - 'numeric(p,s) stores the amount exactly with no symbol and no locale; format it for display separately.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/ob-t2
  W=/home/learner/lab/ob-t2
  export OBPORT=6542
  echo "=== WITH OIDS was removed" > $W/oids.txt
  python3 ob.py oids >> $W/oids.txt
  echo "=== the oid column is gone too" > $W/oidcolumn.txt
  python3 ob.py oidcolumn >> $W/oidcolumn.txt
  echo "=== the money type and its locale" > $W/money.txt
  python3 ob.py money >> $W/money.txt
  echo "=== store amounts as numeric" > $W/moneynumeric.txt
  python3 ob.py moneynumeric >> $W/moneynumeric.txt
  cd $W
  for F in oids.txt oidcolumn.txt money.txt moneynumeric.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' oids.txt oidcolumn.txt money.txt moneynumeric.txt
  ls -1 oids.txt oidcolumn.txt money.txt moneynumeric.txt
checks:
  - name: "WITH OIDS was removed"
    run: cd /home/learner/lab/ob-t2 && test -s oids.txt && cat oids.txt
    expect: |
      === WITH OIDS was removed
      ########## oids
      tables once carried a hidden object identifier, declared with WITH OIDS. PostgreSQL
      removed it in version 12, so the old clause no longer works:
        create table ... with oids -> 42601 syntax error at or near "oids"
        create table ... without oids -> OK (still accepted, and a no-op)
      WITH OIDS in old DDL is a hard error now; WITHOUT OIDS is tolerated but does nothing
  - name: "the oid column is gone too"
    run: cd /home/learner/lab/ob-t2 && test -s oidcolumn.txt && cat oidcolumn.txt
    expect: |
      === the oid column is gone too
      ########## oidcolumn
      the hidden oid column is gone from ordinary tables too, so code that read it breaks:
        select oid from t -> 42703 column "oid" does not exist
        select v from t -> OK (the real column is fine)
      a query selecting the system oid column from a user table fails; only the data columns remain
  - name: "the money type and its locale"
    run: cd /home/learner/lab/ob-t2 && test -s money.txt && cat money.txt
    expect: |
      === the money type and its locale
      ########## money
      the `money` type stores a currency amount, but its formatting depends on the server's
      lc_monetary locale, so the same value prints differently on differently-configured servers:
        lc_monetary in this session: C
        '1234.56'::money -> $1,234.56
        '1234.56'::money + '1'::money -> $1,235.56
      the value carries a currency symbol and grouping fixed by the server locale, not by your data
  - name: "store amounts as numeric"
    run: cd /home/learner/lab/ob-t2 && test -s moneynumeric.txt && cat moneynumeric.txt
    expect: |
      === store amounts as numeric
      ########## moneynumeric
      the recommended type is numeric, which is exact, locale-free and lets you choose the scale:
        numeric(10,2) stores: 1.00
        numeric(10,2) stores: 1234.56
        sum -> 1235.56
      numeric holds the amount with no currency symbol and no locale; format it for display, store it plain
```

```task
id: ob-t3
title: "Renamed parameters, and reading old code"
folder: /home/learner/lab/ob-t3
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/ob-t3
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6543
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/ob-t3'
  fsync = off
  cluster_name = 'obl-3'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  createdb -h 127.0.0.1 -p 6543 -U learner app
  cp /var/tmp/ob.py $W/ob.py
  echo "setup done"
goal: |
  A cluster is running on port 6543 with a database `app`, and `ob.py` reads the port from `OBPORT`. Show a renamed configuration parameter, a reference for recognizing old features, a serial-to-identity migration, and the rule.
  renamed.txt: an old parameter name rejected, its current name resolving.
  recognize.txt: each old feature, what it is, and the modern replacement.
  migrate.txt: a serial column converted to an identity column in place, keeping the data.
  rule.txt: the rule, the obsolete features in practice.
hints:
  - 'Set OBPORT to 6543 so ob.py reaches this task cluster.'
  - 'The subcommands are renamed for renamed.txt, recognize for recognize.txt, migrate for migrate.txt, rule for rule.txt.'
  - 'wal_keep_segments became wal_keep_size in 13; checkpoint_segments became max_wal_size in 9.5; old names raise 42704.'
  - 'To migrate serial to identity: drop the default, drop the owned sequence, add GENERATED AS IDENTITY, reset the counter.'
  - 'None of these make old code wrong to read; new code should use the current spelling.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/ob-t3
  W=/home/learner/lab/ob-t3
  export OBPORT=6543
  echo "=== parameters that were renamed" > $W/renamed.txt
  python3 ob.py renamed >> $W/renamed.txt
  echo "=== recognizing old features" > $W/recognize.txt
  python3 ob.py recognize >> $W/recognize.txt
  echo "=== migrating serial to identity" > $W/migrate.txt
  python3 ob.py migrate >> $W/migrate.txt
  echo "=== the rule" > $W/rule.txt
  python3 ob.py rule >> $W/rule.txt
  cd $W
  for F in renamed.txt recognize.txt migrate.txt rule.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' renamed.txt recognize.txt migrate.txt rule.txt
  ls -1 renamed.txt recognize.txt migrate.txt rule.txt
checks:
  - name: "parameters that were renamed"
    run: cd /home/learner/lab/ob-t3 && test -s renamed.txt && cat renamed.txt
    expect: |
      === parameters that were renamed
      ########## renamed
      configuration parameters get renamed between versions, so old postgresql.conf settings
      stop being recognized. Two that were renamed, old name then new:
        SHOW wal_keep_segments -> 42704 unrecognized configuration parameter "wal_keep_segments" (renamed in 13)
        SHOW wal_keep_size     -> 0 (the new name)
        SHOW checkpoint_segments -> 42704 unrecognized configuration parameter "checkpoint_segments" (removed in 9.5)
        SHOW max_wal_size        -> 1GB (its replacement)
      an old name raises unrecognized configuration parameter; the manual's appendix lists what each became
  - name: "recognizing old features"
    run: cd /home/learner/lab/ob-t3 && test -s recognize.txt && cat recognize.txt
    expect: |
      === recognizing old features
      ########## recognize
      recognize each old feature by what the catalog or the error tells you, and name its replacement:
        seen in code            what it is                         use instead
        serial / bigserial      int/bigint + an owned sequence     GENERATED AS IDENTITY
        WITH OIDS               a removed hidden row identifier     a real primary key
        the money type          a locale-dependent currency type   numeric(p,s)
        a GUC that won't SHOW    a parameter renamed or removed     its current name (Appendix)
      the point is to read old SQL and DDL correctly, not to leave it unchanged
  - name: "migrating serial to identity"
    run: cd /home/learner/lab/ob-t3 && test -s migrate.txt && cat migrate.txt
    expect: |
      === migrating serial to identity
      ########## migrate
      a serial column can be converted to an identity column in place, keeping the data:
        after migration, is_identity: YES
        the next key continues from the data: 3
      drop the serial default and its sequence, add an identity, and reset the counter past the existing rows
  - name: "the rule"
    run: cd /home/learner/lab/ob-t3 && test -s rule.txt && cat rule.txt
    expect: |
      === the rule
      ########## rule
      old code leans on features PostgreSQL has moved past. Read them for what they mean now:
        serial      -> an integer plus a sequence; prefer GENERATED AS IDENTITY in new tables
        WITH OIDS   -> removed in 12; the clause errors and the hidden oid column is gone
        money       -> a locale-dependent currency type; prefer numeric for amounts
        a renamed GUC -> an old parameter name that no longer resolves; look up its new name
      none of these make old code wrong to read, but new code should use the current spelling
```
