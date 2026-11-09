---
id: reading-the-manual-for-an-answer
title: "Reading the manual for an answer"
objective: "Use the glossary, the acronym list and the command reference to answer a question you have not met before."
objectives:
  - "Read a command's reference entry with psql's \\h, including the syntax synopsis notation and the manual URL."
  - "Find a function, an operator or a setting in the queryable catalog, and look a term or acronym up in the glossary and acronym list."
  - "Match a question to the reference that answers it, and confirm the answer against the running server."
---

## The command reference, in the shell

The module closes with the skill that outlasts any one fact: answering a question you have not met before by reading the manual. Start with the part of the manual you already carry. Every SQL command has a reference page, and psql ships it: `\h COMMAND` prints the command's description, its full syntax, and the URL of that same page online. The lab is a single cluster in `/home/learner/mn` on port 6560 with a database `app` and a driver `mn.py` that reads the port from `MNPORT`.

```console runnable
$ MNPORT=6560 python3 mn.py commandref
########## commandref
every SQL command has a reference page, and psql ships it: \h COMMAND prints the command's
description, its syntax, and the URL of the very same page in the manual. For TRUNCATE:
  Command:     TRUNCATE
  Description: empty a table or set of tables
  Syntax:
  TRUNCATE [ TABLE ] [ ONLY ] name [ * ] [, ... ]
      [ RESTART IDENTITY | CONTINUE IDENTITY ] [ CASCADE | RESTRICT ]

  URL: https://www.postgresql.org/docs/18/sql-truncate.html
the URL is the manual page for your exact version; \h is that page without leaving the shell
```

That is the command reference for your exact version, without leaving the shell. The description tells you what the command does in a line; the syntax tells you how to write it; the URL takes you to the fuller prose when the synopsis is not enough. For a command you half-know, `\h` is faster than a web search and always matches the server you are on.

## Reading a synopsis

The syntax block uses a fixed notation, and once you can read it you can read every reference page. The pieces are few: square brackets mark something optional, a vertical bar separates alternatives, parentheses group, `...` means the thing before it repeats, words in capitals are literal key words, and lower-case words are the names you supply.

```console runnable
$ MNPORT=6560 python3 mn.py synopsis
########## synopsis
a syntax synopsis uses a fixed notation. Read ANALYZE's and the brackets tell you the shape:
  Command:     ANALYZE
  Description: collect statistics about a database
  Syntax:
  ANALYZE [ ( option [, ...] ) ] [ table_and_columns [, ...] ]

  where option can be one of:

      VERBOSE [ boolean ]
      SKIP_LOCKED [ boolean ]
      BUFFER_USAGE_LIMIT size

  and table_and_columns is:

      [ ONLY ] table_name [ * ] [ ( column_name [, ...] ) ]

  URL: https://www.postgresql.org/docs/18/sql-analyze.html
  [ x ]   means x is optional        |     separates alternatives
  ( ... ) groups, ... means repeat   CAPS  are literal key words, lower-case are your names
the notation is the same on every reference page, so learning it once reads them all
```

So `ANALYZE`'s synopsis reads: an optional parenthesised list of options, then an optional list of tables and columns -- and each of those expands below into its own small synopsis. You do not memorize a command's grammar; you read it off the page in a notation that never changes between pages.

## The configuration reference, queried

Not every reference is prose. The configuration parameters are documented in the manual, but they are also *queryable*: `pg_settings` carries a one-line `short_desc` for every parameter, and a `context` that says when a change takes effect.

```console runnable
$ MNPORT=6560 python3 mn.py settingref
########## settingref
the configuration reference is queryable: pg_settings has a one-line short_desc for every
parameter, plus the context that says when a change takes effect. Three parameters:
  work_mem         user        Sets the maximum memory to be used for query workspaces.
  fsync            sighup      Forces synchronization of updates to disk.
  max_connections  postmaster  Sets the maximum number of concurrent connections.
so a setting you do not recognize is one query away from its description and its reload rules
```

A parameter you do not recognize is one query away from its description and its reload rules -- `user` means a session can change it, `sighup` means a reload suffices, `postmaster` means only a restart will do. For settings, the running server is itself the reference, and it is never out of date for the version in front of you.

## Finding a function

When you half-remember a function -- the right idea, the wrong spelling -- the catalog finds it. Search `pg_proc` by name and read the signature the catalog prints for you: its argument types and its result type, drawn straight from the server.

```console runnable
$ MNPORT=6560 python3 mn.py findfunction
########## findfunction
to find a function you half-remember, search pg_catalog by name and read the signature the
catalog prints -- its arguments and its result -- without guessing at the manual's spelling:
  date_trunc(text, interval) -> interval
  date_trunc(text, timestamp with time zone) -> timestamp with time zone
  date_trunc(text, timestamp with time zone, text) -> timestamp with time zone
  date_trunc(text, timestamp without time zone) -> timestamp without time zone
the signature tells you what to pass and what you get back; the name search finds it to begin with
```

`date_trunc` comes back with each of its overloads, so you see exactly which argument types it accepts and what each returns. The name search is how you find it; the printed signature is how you learn to call it -- without guessing at the manual's spelling or scrolling its function tables.

## Finding an operator

Operators hide the same way, and the catalog answers the same way. A symbol you saw in code -- `@>`, `||`, `<@` -- lives in `pg_operator`, which names its two operand types, its result type, and the function it actually runs.

```console runnable
$ MNPORT=6560 python3 mn.py operators
########## operators
an operator you saw in code -- @> , || , <@ -- is in a reference too, pg_operator, which
names its two operand types, its result type, and the function it actually runs:
  || applied to text text -> text, run by the function textcat()
the same symbol means different things by operand type, so you look it up by its operands, not just its name
```

The key is that one symbol means different things by operand type: `||` on two `text` values concatenates them, but `||` on arrays, or on `jsonb`, is a different operator with a different function behind it. So you look an operator up by its operands, not by its name alone, and the catalog tells you which one you have.

## The glossary

Some questions are not about a command or a function but about a *word*. The manual's glossary defines the vocabulary it uses elsewhere, and the definitions are worth reading because the words are precise. "Tuple" is the classic one: it means a row, and the glossary entry points you at the hidden system columns every row carries.

```console runnable
$ MNPORT=6560 python3 mn.py glossary
########## glossary
the glossary defines the words the manual uses. 'Tuple' is one: it means a row, and every row
carries hidden system columns the glossary entry points you to -- its location and its visibility:
  a tuple's ctid (its physical location): (0,1)
  a tuple's xmin is present (its MVCC version): True
so a glossary word like 'tuple' is not just a definition; it names something you can select
```

A row's `ctid` is its physical location, and its `xmin` is the transaction that created its version -- both things you can select, not just abstractions. A glossary word, read well, usually names something concrete in the server; the definition and the thing it names are two views of one fact.

## The acronym list

PostgreSQL's prose is dense with short names -- WAL, GUC, MVCC, TOAST, OID -- and it drops them without ceremony, because the acronym list expands them all in one place. Reading it once turns a wall of initials into plain language.

```console runnable
$ MNPORT=6560 python3 mn.py acronyms
########## acronyms
the acronym list expands the short names the manual drops without ceremony. Four common ones,
each expanded and shown as something real in the running server:
  WAL  Write-Ahead Log            -- there is a current position: True
  GUC  Grand Unified Configuration -- work_mem is one such setting: True
  MVCC Multi-Version Concurrency   -- every row carries an xmin: True
  OID  Object Identifier           -- pg_class's own oid is: 1259
an acronym you cannot place is in the list; its expansion usually points at a real feature
```

Each expansion points at something real: WAL is the Write-Ahead Log and the server has a current position in it; GUC is the Grand Unified Configuration, the settings you just queried; MVCC is the Multi-Version Concurrency Control that gives every row its `xmin`; OID is the Object Identifier that numbers every catalog object. An acronym you cannot place is in the list, and its expansion is usually the thread to the feature.

## Confirm it against the server

Reading gives you an answer; the running server tells you whether the answer is true *here*. This is the last step of every lookup, and the module has leaned on it throughout: a figure you read is a claim until the server confirms it.

```console runnable
$ MNPORT=6560 python3 mn.py confirm
########## confirm
the last step of a lookup is to confirm what you read against the running server. The manual
says an identifier is capped at 63 bytes; you do not take that on faith, you ask the server:
  the manual's claim: an identifier is capped at 63 bytes
  SHOW max_identifier_length -> 63
  they agree, so the claim holds for this server and this version
reading answers the question; confirming proves the answer is true for the server in front of you
```

The manual says an identifier is capped at 63 bytes; rather than trust the number, you ask -- `SHOW max_identifier_length` -- and the server agrees. For anything version-specific or configurable, the manual tells you what to expect and the server tells you what is. Confirming costs one query and turns a remembered fact into a checked one.

## Which reference answers which question

The whole skill comes down to matching the question to the reference built for it. The manual is organized by kind of question, and naming the kind is most of the work.

```console runnable
$ MNPORT=6560 python3 mn.py whereto
########## whereto
the manual has a reference for each kind of thing you do not know. Match the question to it:
  you do not know ...        go to ...
  a SQL command's syntax     the command reference (psql \h COMMAND)
  a built-in function        the functions reference (search pg_proc, read the signature)
  a configuration parameter  the config reference (pg_settings.short_desc)
  what a word means          the glossary
  what a short name expands to  the acronym list
knowing which reference answers which question is most of the skill of reading the manual
```

A command's syntax goes to the command reference; a function or operator to the catalog; a parameter to `pg_settings`; a word to the glossary; a short name to the acronym list. You will not know every answer, but you can always know *where the answer lives*, and that is what lets you work with parts of PostgreSQL you have never used.

## The rule

A question you have not met is not a wall; it is a lookup you have not done yet.

```console runnable
$ MNPORT=6560 python3 mn.py rule
########## rule
to answer a question you have not met, name what kind of thing you are missing, then read its
reference and confirm the answer against the server:
  a command  -> \h COMMAND for the synopsis and the manual URL
  a function -> search pg_proc and read pg_get_function_arguments/result
  a setting  -> pg_settings for the short_desc and the context
  a term     -> the glossary; an acronym -> the acronym list
  then confirm: ask the running server, do not trust a half-remembered number
the manual is organized by kind of question, and the server is the check on every answer
```

Name what kind of thing you are missing -- a command, a function, a setting, a term, an acronym -- read its reference, and confirm the answer against the server rather than trust a half-remembered number. That method does not depend on knowing PostgreSQL by heart; it depends on knowing how the manual is arranged and keeping the server close to check against. It is the skill the rest of this course was quietly teaching all along, and it is where the module, and this corner of the manual, ends.

```quiz
id: q-mn-commandref
question: "You forget the exact syntax of a SQL command. What is the fastest reliable way to get it?"
options:
  - text: "Run psql's \\h COMMAND, which prints the command's description, its syntax synopsis, and the manual URL for your version."
    correct: true
    explain: "psql ships the command reference; \\h is local, instant, and always matches the server's version -- no web search needed."
  - text: "Guess and run it; the error message will contain the full syntax."
    why: "An error gives a hint at one point, not the whole synopsis; \\h COMMAND prints the complete reference entry."
  - text: "Read the C source for the command's parser."
    why: "That is far slower and harder than \\h COMMAND, which gives the synopsis directly."
  - text: "There is no local reference; you must be online to see the syntax."
    why: "psql's \\h is entirely local and prints the synopsis offline; the URL it shows is just a pointer to the fuller page."
```

```quiz
id: q-mn-synopsis
question: "In a syntax synopsis, what do square brackets `[ ]` and `...` mean?"
options:
  - text: "Square brackets mark something optional; `...` means the preceding item may repeat."
    correct: true
    explain: "The notation is fixed across every reference page: [ ] optional, | alternatives, ( ) grouping, ... repeat, CAPS literal, lower-case your own names."
  - text: "Square brackets mark something required; `...` means the command is deprecated."
    why: "Brackets mark optional parts, not required ones, and ... means repetition, not deprecation."
  - text: "Both are just typographic decoration with no meaning."
    why: "The notation is precise: [ ] is optional and ... is repeatable; reading it is how you read the synopsis."
  - text: "Square brackets are literal characters you must type."
    why: "Brackets are notation, not literal text; you type what is inside them only if you want that optional part."
```

```quiz
id: q-mn-settingref
question: "You meet a configuration parameter you do not recognize. Where is its description, and what else does that source tell you?"
options:
  - text: "pg_settings has a short_desc for every parameter and a context saying when a change takes effect (user, sighup, postmaster)."
    correct: true
    explain: "The configuration reference is queryable; pg_settings gives the one-line description and the reload rules straight from the running server."
  - text: "Only the external manual has it; the server keeps no description."
    why: "The server does keep it: pg_settings.short_desc is the queryable description, and context gives the reload rules."
  - text: "pg_settings lists only the value, never a description."
    why: "pg_settings has short_desc (and extra_desc) alongside the value and the context."
  - text: "The description is in the server log at startup."
    why: "The log does not describe every parameter; pg_settings.short_desc does, and it is always available."
```

```quiz
id: q-mn-findfunction
question: "You half-remember a function's purpose but not its exact name or arguments. How do you pin it down?"
options:
  - text: "Search pg_proc by name and read the signature the catalog prints -- its argument types and result type, including every overload."
    correct: true
    explain: "pg_get_function_arguments and pg_get_function_result print the signature from the server, so you find the function and learn how to call it without guessing."
  - text: "Only the manual's function tables can tell you the arguments."
    why: "The catalog prints the signature directly; pg_proc with pg_get_function_arguments/result finds it faster and matches the server."
  - text: "Functions are not introspectable; you must already know the name."
    why: "pg_proc is fully queryable by name pattern, and the catalog prints each matching function's signature."
  - text: "Run the function with no arguments and read the error."
    why: "That is unreliable and noisy; searching pg_proc gives the exact signature, overloads and all."
```

```quiz
id: q-mn-operator
question: "The same operator symbol like `||` can mean different things. How do you find which operator you actually have?"
options:
  - text: "Look it up in pg_operator by its operand types -- the symbol plus its left and right types identify the specific operator and the function it runs."
    correct: true
    explain: "One symbol is overloaded by type: `||` on text concatenates via textcat, but on arrays or jsonb it is a different operator; the operands disambiguate it."
  - text: "Operators are never overloaded, so the symbol alone is enough."
    why: "Operators are overloaded by operand type; `||` on text, arrays and jsonb are different operators, so you must look up by operands."
  - text: "You cannot inspect operators; only functions are in the catalog."
    why: "pg_operator lists every operator with its operand types, result type, and backing function."
  - text: "The operator's meaning depends on the client, not the operands."
    why: "It depends on the operand types in pg_operator, not the client; the catalog names the function each operand pairing runs."
```

```quiz
id: q-mn-glossary
question: "You read the word 'tuple' in the manual and want to be sure what it means. What does the glossary give you, and how do you make it concrete?"
options:
  - text: "The glossary defines 'tuple' as a row, and you can see it concretely: every row carries system columns like ctid (its location) and xmin (its version)."
    correct: true
    explain: "A glossary word usually names something real in the server; 'tuple' is a row, and its ctid and xmin are columns you can actually select."
  - text: "The glossary gives only an abstract definition with nothing to inspect."
    why: "The definition points at something concrete; a tuple's ctid and xmin are selectable, so the word names a real thing."
  - text: "'Tuple' means a table, not a row."
    why: "A tuple is a row, not a table; the glossary is precise about this, which is why reading it is worthwhile."
  - text: "The glossary is only about mathematical set theory and does not apply to tables."
    why: "PostgreSQL's glossary defines its own vocabulary; 'tuple' there means a row, with concrete system columns behind it."
```

```quiz
id: q-mn-acronym
question: "The manual uses 'WAL', 'GUC' and 'MVCC' without expanding them. Where do you find what they mean?"
options:
  - text: "The acronym list expands them all in one place -- Write-Ahead Log, Grand Unified Configuration, Multi-Version Concurrency Control -- each pointing at a real feature."
    correct: true
    explain: "The acronym list is the single place the short names are spelled out, and each expansion is the thread to the feature it names."
  - text: "You have to infer each one from context; there is no list."
    why: "There is a dedicated acronym list in the manual that expands every short name in one place."
  - text: "They are internal codes with no expansion."
    why: "They are documented acronyms -- WAL, GUC, MVCC and more -- each expanded in the acronym list and tied to a real feature."
  - text: "Each acronym is defined only in the source code comments."
    why: "The manual's acronym list defines them for readers; you do not need the source to expand WAL or MVCC."
```

```quiz
id: q-mn-confirm
question: "You read in the manual that an identifier is capped at 63 bytes. Before relying on it, what is the last step?"
options:
  - text: "Confirm it against the running server -- SHOW max_identifier_length -- so the claim is checked for this server and version, not just remembered."
    correct: true
    explain: "Reading answers the question; the server proves the answer is true here. For anything version-specific or configurable, confirm rather than trust the number."
  - text: "Nothing -- if the manual says 63, it is 63 everywhere, always."
    why: "Values can be version-specific or configurable; confirming against the server costs one query and catches the cases where the remembered number is wrong."
  - text: "Recompile the server to check the limit."
    why: "No rebuild is needed; SHOW max_identifier_length (or the relevant query) confirms it directly."
  - text: "Ask another person instead of the server."
    why: "The authoritative check is the server in front of you, which reports the actual value for this version and configuration."
```

```quiz
id: q-mn-rule
question: "What is the general method for answering a PostgreSQL question you have never met before?"
options:
  - text: "Name what kind of thing you are missing (command, function, setting, term, acronym), read its matching reference, then confirm the answer against the server."
    correct: true
    explain: "The manual is organized by kind of question; knowing which reference answers which question, plus confirming on the server, works even for parts you have never used."
  - text: "Memorize the entire manual so you never have to look anything up."
    why: "The skill is not memorization; it is knowing where each kind of answer lives and checking it against the server."
  - text: "Try random commands until one works."
    why: "That is slow and unreliable; matching the question to its reference and confirming on the server is the dependable method."
  - text: "Only ask a more experienced colleague; the manual is too hard."
    why: "The manual is arranged by question type and the server confirms answers, so you can resolve most questions yourself."
```

Answering a question you have not met before is a lookup, and the manual is organized by the kind of thing you are missing. For a SQL command, psql ships the command reference: `\h COMMAND` prints the description, the syntax synopsis, and the manual URL for your exact version, offline. Read the synopsis in its fixed notation -- `[ ]` optional, `|` alternatives, `( )` grouping, `...` repeatable, CAPS literal key words, lower-case the names you supply -- and it reads the same on every page. For a configuration parameter, the reference is queryable: `pg_settings` carries a one-line `short_desc` and a `context` (`user`, `sighup`, `postmaster`) that says when a change takes effect.

For a function you half-remember, search `pg_proc` by name and read the signature the catalog prints with `pg_get_function_arguments` and `pg_get_function_result`, overloads and all; for an operator, look it up in `pg_operator` by its operand types, because one symbol like `||` is overloaded -- text concatenation on `text`, something else on arrays or `jsonb` -- and the operands pick the operator and its backing function. For a word, the glossary defines the manual's vocabulary precisely ("tuple" is a row, with concrete system columns `ctid` and `xmin` behind it); for a short name, the acronym list expands it (WAL, GUC, MVCC, OID), and each expansion points at a real feature.

The last step of every lookup is to confirm the answer against the running server: a number you read -- the 63-byte identifier cap, say -- is a claim until `SHOW` (or a catalog query) agrees, and for anything version-specific or configurable the server is the authority. So the method does not require knowing PostgreSQL by heart: name the kind of thing you are missing, read its reference, and check it against the server in front of you. That is the skill the whole course was quietly teaching.

## Practical tasks

```task
id: mn-t1
title: "The command reference and the configuration reference"
folder: /home/learner/lab/mn-t1
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/mn-t1
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6561
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/mn-t1'
  fsync = off
  cluster_name = 'mnl-1'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  createdb -h 127.0.0.1 -p 6561 -U learner app
  cp /var/tmp/mn.py $W/mn.py
  echo "setup done"
goal: |
  A cluster is running on port 6561 with a database `app`, and `mn.py` is already written and reads the port from `MNPORT`. Read a command's reference entry, the synopsis notation, the queryable configuration reference, and the guide to which reference answers which question.
  commandref.txt: a command's description, syntax and manual URL from psql's \h.
  synopsis.txt: a syntax synopsis read in its fixed notation.
  settingref.txt: parameters' short_desc and context from pg_settings.
  whereto.txt: which reference answers which kind of question.
hints:
  - 'Set MNPORT to 6561 so mn.py reaches this task cluster, not the lesson one.'
  - 'The subcommands are commandref for commandref.txt, synopsis for synopsis.txt, settingref for settingref.txt, whereto for whereto.txt.'
  - 'psql''s \h COMMAND prints the description, the syntax synopsis and the manual URL for this version.'
  - 'In a synopsis, [ ] is optional, | separates alternatives, ( ) groups, ... repeats, CAPS are literal.'
  - 'pg_settings has a short_desc for every parameter and a context (user, sighup, postmaster) for when a change takes effect.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/mn-t1
  W=/home/learner/lab/mn-t1
  export MNPORT=6561
  echo "=== the command reference, in the shell" > $W/commandref.txt
  python3 mn.py commandref >> $W/commandref.txt
  echo "=== reading a synopsis" > $W/synopsis.txt
  python3 mn.py synopsis >> $W/synopsis.txt
  echo "=== the configuration reference, queried" > $W/settingref.txt
  python3 mn.py settingref >> $W/settingref.txt
  echo "=== which reference answers which question" > $W/whereto.txt
  python3 mn.py whereto >> $W/whereto.txt
  cd $W
  for F in commandref.txt synopsis.txt settingref.txt whereto.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' commandref.txt synopsis.txt settingref.txt whereto.txt
  ls -1 commandref.txt synopsis.txt settingref.txt whereto.txt
checks:
  - name: "the command reference, in the shell"
    run: cd /home/learner/lab/mn-t1 && test -s commandref.txt && cat commandref.txt
    expect: |
      === the command reference, in the shell
      ########## commandref
      every SQL command has a reference page, and psql ships it: \h COMMAND prints the command's
      description, its syntax, and the URL of the very same page in the manual. For TRUNCATE:
        Command:     TRUNCATE
        Description: empty a table or set of tables
        Syntax:
        TRUNCATE [ TABLE ] [ ONLY ] name [ * ] [, ... ]
            [ RESTART IDENTITY | CONTINUE IDENTITY ] [ CASCADE | RESTRICT ]

        URL: https://www.postgresql.org/docs/18/sql-truncate.html
      the URL is the manual page for your exact version; \h is that page without leaving the shell
  - name: "reading a synopsis"
    run: cd /home/learner/lab/mn-t1 && test -s synopsis.txt && cat synopsis.txt
    expect: |
      === reading a synopsis
      ########## synopsis
      a syntax synopsis uses a fixed notation. Read ANALYZE's and the brackets tell you the shape:
        Command:     ANALYZE
        Description: collect statistics about a database
        Syntax:
        ANALYZE [ ( option [, ...] ) ] [ table_and_columns [, ...] ]

        where option can be one of:

            VERBOSE [ boolean ]
            SKIP_LOCKED [ boolean ]
            BUFFER_USAGE_LIMIT size

        and table_and_columns is:

            [ ONLY ] table_name [ * ] [ ( column_name [, ...] ) ]

        URL: https://www.postgresql.org/docs/18/sql-analyze.html
        [ x ]   means x is optional        |     separates alternatives
        ( ... ) groups, ... means repeat   CAPS  are literal key words, lower-case are your names
      the notation is the same on every reference page, so learning it once reads them all
  - name: "the configuration reference, queried"
    run: cd /home/learner/lab/mn-t1 && test -s settingref.txt && cat settingref.txt
    expect: |
      === the configuration reference, queried
      ########## settingref
      the configuration reference is queryable: pg_settings has a one-line short_desc for every
      parameter, plus the context that says when a change takes effect. Three parameters:
        work_mem         user        Sets the maximum memory to be used for query workspaces.
        fsync            sighup      Forces synchronization of updates to disk.
        max_connections  postmaster  Sets the maximum number of concurrent connections.
      so a setting you do not recognize is one query away from its description and its reload rules
  - name: "which reference answers which question"
    run: cd /home/learner/lab/mn-t1 && test -s whereto.txt && cat whereto.txt
    expect: |
      === which reference answers which question
      ########## whereto
      the manual has a reference for each kind of thing you do not know. Match the question to it:
        you do not know ...        go to ...
        a SQL command's syntax     the command reference (psql \h COMMAND)
        a built-in function        the functions reference (search pg_proc, read the signature)
        a configuration parameter  the config reference (pg_settings.short_desc)
        what a word means          the glossary
        what a short name expands to  the acronym list
      knowing which reference answers which question is most of the skill of reading the manual
```

```task
id: mn-t2
title: "Finding functions, operators and terms"
folder: /home/learner/lab/mn-t2
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/mn-t2
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6562
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/mn-t2'
  fsync = off
  cluster_name = 'mnl-2'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  createdb -h 127.0.0.1 -p 6562 -U learner app
  cp /var/tmp/mn.py $W/mn.py
  echo "setup done"
goal: |
  A cluster is running on port 6562 with a database `app`, and `mn.py` reads the port from `MNPORT`. Find a function and an operator in the catalog, make a glossary term concrete, and expand the common acronyms.
  findfunction.txt: a function found in pg_proc with its signature.
  operators.txt: an operator found in pg_operator by its operand types.
  glossary.txt: a glossary term (tuple) shown as real system columns.
  acronyms.txt: WAL, GUC, MVCC and OID expanded and shown in the server.
hints:
  - 'Set MNPORT to 6562 so mn.py reaches this task cluster.'
  - 'The subcommands are findfunction for findfunction.txt, operators for operators.txt, glossary for glossary.txt, acronyms for acronyms.txt.'
  - 'pg_proc with pg_get_function_arguments/result prints a function''s signature, overloads and all.'
  - 'pg_operator names each operator''s operand types, result type and backing function; one symbol is overloaded by type.'
  - 'A glossary term like tuple names something real -- a row''s ctid and xmin are columns you can select.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/mn-t2
  W=/home/learner/lab/mn-t2
  export MNPORT=6562
  echo "=== finding a function" > $W/findfunction.txt
  python3 mn.py findfunction >> $W/findfunction.txt
  echo "=== finding an operator" > $W/operators.txt
  python3 mn.py operators >> $W/operators.txt
  echo "=== the glossary" > $W/glossary.txt
  python3 mn.py glossary >> $W/glossary.txt
  echo "=== the acronym list" > $W/acronyms.txt
  python3 mn.py acronyms >> $W/acronyms.txt
  cd $W
  for F in findfunction.txt operators.txt glossary.txt acronyms.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' findfunction.txt operators.txt glossary.txt acronyms.txt
  ls -1 findfunction.txt operators.txt glossary.txt acronyms.txt
checks:
  - name: "finding a function"
    run: cd /home/learner/lab/mn-t2 && test -s findfunction.txt && cat findfunction.txt
    expect: |
      === finding a function
      ########## findfunction
      to find a function you half-remember, search pg_catalog by name and read the signature the
      catalog prints -- its arguments and its result -- without guessing at the manual's spelling:
        date_trunc(text, interval) -> interval
        date_trunc(text, timestamp with time zone) -> timestamp with time zone
        date_trunc(text, timestamp with time zone, text) -> timestamp with time zone
        date_trunc(text, timestamp without time zone) -> timestamp without time zone
      the signature tells you what to pass and what you get back; the name search finds it to begin with
  - name: "finding an operator"
    run: cd /home/learner/lab/mn-t2 && test -s operators.txt && cat operators.txt
    expect: |
      === finding an operator
      ########## operators
      an operator you saw in code -- @> , || , <@ -- is in a reference too, pg_operator, which
      names its two operand types, its result type, and the function it actually runs:
        || applied to text text -> text, run by the function textcat()
      the same symbol means different things by operand type, so you look it up by its operands, not just its name
  - name: "the glossary"
    run: cd /home/learner/lab/mn-t2 && test -s glossary.txt && cat glossary.txt
    expect: |
      === the glossary
      ########## glossary
      the glossary defines the words the manual uses. 'Tuple' is one: it means a row, and every row
      carries hidden system columns the glossary entry points you to -- its location and its visibility:
        a tuple's ctid (its physical location): (0,1)
        a tuple's xmin is present (its MVCC version): True
      so a glossary word like 'tuple' is not just a definition; it names something you can select
  - name: "the acronym list"
    run: cd /home/learner/lab/mn-t2 && test -s acronyms.txt && cat acronyms.txt
    expect: |
      === the acronym list
      ########## acronyms
      the acronym list expands the short names the manual drops without ceremony. Four common ones,
      each expanded and shown as something real in the running server:
        WAL  Write-Ahead Log            -- there is a current position: True
        GUC  Grand Unified Configuration -- work_mem is one such setting: True
        MVCC Multi-Version Concurrency   -- every row carries an xmin: True
        OID  Object Identifier           -- pg_class's own oid is: 1259
      an acronym you cannot place is in the list; its expansion usually points at a real feature
```

```task
id: mn-t3
title: "Confirming, worked lookups, and the rule"
folder: /home/learner/lab/mn-t3
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/mn-t3
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6563
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/mn-t3'
  fsync = off
  cluster_name = 'mnl-3'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  createdb -h 127.0.0.1 -p 6563 -U learner app
  cp /var/tmp/mn.py $W/mn.py
  echo "setup done"
goal: |
  A cluster is running on port 6563 with a database `app`, and `mn.py` reads the port from `MNPORT`. Confirm a claim against the server, work two lookups end to end, and state the rule.
  confirm.txt: a claim from the manual confirmed against the running server.
  lookup.txt: a worked lookup that names a command and reads its reference.
  answer.txt: a worked lookup that names an acronym and confirms it on the server.
  rule.txt: the rule, reading the manual for an answer.
hints:
  - 'Set MNPORT to 6563 so mn.py reaches this task cluster.'
  - 'The subcommands are confirm for confirm.txt, lookup for lookup.txt, answer for answer.txt, rule for rule.txt.'
  - 'The last step of a lookup is to confirm the answer against the server, for example SHOW max_identifier_length.'
  - 'A question that names a command goes to the command reference; one that names an acronym goes to the acronym list.'
  - 'The method: name what kind of thing you are missing, read its reference, then confirm on the server.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/mn-t3
  W=/home/learner/lab/mn-t3
  export MNPORT=6563
  echo "=== confirm it against the server" > $W/confirm.txt
  python3 mn.py confirm >> $W/confirm.txt
  echo "=== a worked lookup" > $W/lookup.txt
  python3 mn.py lookup >> $W/lookup.txt
  echo "=== a second worked lookup" > $W/answer.txt
  python3 mn.py answer >> $W/answer.txt
  echo "=== the rule" > $W/rule.txt
  python3 mn.py rule >> $W/rule.txt
  cd $W
  for F in confirm.txt lookup.txt answer.txt rule.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' confirm.txt lookup.txt answer.txt rule.txt
  ls -1 confirm.txt lookup.txt answer.txt rule.txt
checks:
  - name: "confirm it against the server"
    run: cd /home/learner/lab/mn-t3 && test -s confirm.txt && cat confirm.txt
    expect: |
      === confirm it against the server
      ########## confirm
      the last step of a lookup is to confirm what you read against the running server. The manual
      says an identifier is capped at 63 bytes; you do not take that on faith, you ask the server:
        the manual's claim: an identifier is capped at 63 bytes
        SHOW max_identifier_length -> 63
        they agree, so the claim holds for this server and this version
      reading answers the question; confirming proves the answer is true for the server in front of you
  - name: "a worked lookup"
    run: cd /home/learner/lab/mn-t3 && test -s lookup.txt && cat lookup.txt
    expect: |
      === a worked lookup
      ########## lookup
      a worked lookup: 'what does TRUNCATE do, and can I restart identity columns with it?'
        step 1, the command reference: Description: empty a table or set of tables
        step 2, read the synopsis for the option -> RESTART IDENTITY present: True
        answer: TRUNCATE empties the tables, and RESTART IDENTITY resets their identity sequences
      the question named a command, so the command reference answered it, option and all
  - name: "a second worked lookup"
    run: cd /home/learner/lab/mn-t3 && test -s answer.txt && cat answer.txt
    expect: |
      === a second worked lookup
      ########## answer
      a second worked lookup: 'the logs mention the WAL -- what is it, and is there a position I can read?'
        step 1, the acronym list: WAL = Write-Ahead Log
        step 2, confirm a position exists on this server: True
      the question named an acronym, so the acronym list expanded it and the server confirmed it is real
  - name: "the rule"
    run: cd /home/learner/lab/mn-t3 && test -s rule.txt && cat rule.txt
    expect: |
      === the rule
      ########## rule
      to answer a question you have not met, name what kind of thing you are missing, then read its
      reference and confirm the answer against the server:
        a command  -> \h COMMAND for the synopsis and the manual URL
        a function -> search pg_proc and read pg_get_function_arguments/result
        a setting  -> pg_settings for the short_desc and the context
        a term     -> the glossary; an acronym -> the acronym list
        then confirm: ask the running server, do not trust a half-remembered number
      the manual is organized by kind of question, and the server is the check on every answer
```
