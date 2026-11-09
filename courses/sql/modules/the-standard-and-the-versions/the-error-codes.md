---
id: the-error-codes
title: "The error codes"
objective: "Look up an SQLSTATE in the error code appendix, and group the classes an application must handle."
objectives:
  - "Read a SQLSTATE as a two-character class and a three-character subclass, and look its condition name up in the error code appendix."
  - "Tell a standard code from a PostgreSQL one by the letter in its subclass, and branch on the class rather than the message."
  - "Group the classes an application handles -- integrity, transient, your-bug and the aborted transaction -- and the response each calls for."
---

## The code, not the message

When a statement fails, PostgreSQL gives you two things: a message meant for a human to read, and a five-character **SQLSTATE** meant for a program to branch on. The message wording changes between versions and translates with the server's locale; the SQLSTATE does not. It is defined by the SQL standard, and it is the thing to key your error handling on. The lab is a single cluster in `/home/learner/ec` on port 6520 with a database `app`, a table `t` with a primary key, a not-null column, a self-referencing foreign key and a check constraint, and a driver `ec.py` that reads the port from `ECPORT` and provokes each error below.

```console runnable
$ ECPORT=6520 python3 ec.py shape
########## shape
every error PostgreSQL raises carries a five-character SQLSTATE, defined by the SQL standard.
it is what you branch on -- stable across versions and locales, where the message is neither:
  insert into t values (1, 2, null, 2)     -> 23505
  select 1/0                               -> 22012
  select * from nosuchtable                -> 42P01
the message text can change with the server version or the locale; the SQLSTATE does not
```

Three different failures, three different codes. If your handling reads the message text, it breaks the day the wording changes; if it reads the SQLSTATE, it does not. The rest of the lesson is about reading that code.

## The class and the subclass

A SQLSTATE is not opaque. It is two parts: a two-character **class** and a three-character **subclass**. The class is the broad category; the subclass pins the specific fault within it. The four integrity violations make the structure plain -- they all share class `23`, and only the subclass differs.

```console runnable
$ ECPORT=6520 python3 ec.py structure
########## structure
a SQLSTATE is two parts: a two-character class and a three-character subclass.
the four integrity violations share class 23; the subclass pins which one:
  class 23 subclass 505  unique_violation             (a duplicate id)
  class 23 subclass 502  not_null_violation           (a null in n)
  class 23 subclass 503  foreign_key_violation        (a missing parent)
  class 23 subclass 514  check_violation              (c not > 0)
same class, four subclasses: read the class for the category, the subclass for the specific fault
```

So you can handle at two levels of detail. Branch on the class (`23`) to catch every integrity violation at once, or on the full code (`23505`) to single out a duplicate key. The class is the category, the subclass is the specifics, and you choose which you need.

## The error code appendix

Every SQLSTATE has a name. The **error code appendix** -- Appendix A of the manual -- lists each code against a **condition name**: `23505` is `unique_violation`, `22012` is `division_by_zero`. The name is the stable, readable handle for the code, and a driver exposes the same names as exception classes, so you rarely type the digits at all.

```console runnable
$ ECPORT=6520 python3 ec.py appendix
########## appendix
the error code appendix maps every SQLSTATE to a condition name -- the stable, readable handle.
you look a code up there; a driver exposes the same name as an exception class:
  23505 -> unique_violation           (UniqueViolation)
  22012 -> division_by_zero           (DivisionByZero)
  42703 -> undefined_column           (UndefinedColumn)
  42P01 -> undefined_table            (UndefinedTable)
23505 is unique_violation whichever version you run; look up the code, not the wording of the message
```

This is the lookup the lesson's title asks for: you meet a code, you find it in the appendix, and the condition name tells you what it is. The code and its name are fixed across versions; only the message that accompanies them is free to change.

## Read the class first

For deciding what to *do*, the class is usually the right level. A whole class shares a kind of cause and, often, a kind of response. Group a scatter of codes by their class and the shape of your error handling appears.

```console runnable
$ ECPORT=6520 python3 ec.py byclass
########## byclass
the class is the first thing to read: it is the general category, and often the level to branch on.
a handful of codes, grouped by the class each belongs to:
  class 22  Data Exception                          22012, 22P02
  class 23  Integrity Constraint Violation          23505, 23502
  class 42  Syntax Error or Access Rule Violation   42703, 42P01
class 22 is bad data, 23 a broken constraint, 42 a statement the server cannot make sense of
```

Class `22` is bad data reaching the database, `23` is a write that broke a constraint, `42` is a statement the server could not make sense of. You will not memorize every subclass, but the handful of classes an application actually meets is a short list -- and that list is the rest of this lesson.

## Standard codes and PostgreSQL's own

SQLSTATE comes from the standard, but the standard does not name every error a real database can raise. PostgreSQL defines its own codes for those, and it marks them so you can tell which is which: a subclass made only of digits is the standard's, while a subclass containing a letter is PostgreSQL's own extension.

```console runnable
$ ECPORT=6520 python3 ec.py standardvspg
########## standardvspg
SQLSTATE is a standard, but PostgreSQL defines codes the standard does not. It marks its own
with a letter in the subclass: an all-digit subclass is the standard's, a letter is PostgreSQL's:
  23505  unique_violation           subclass 505 -> standard
  22012  division_by_zero           subclass 012 -> standard
  22P02  invalid_text_representation subclass P02 -> PostgreSQL
  42P01  undefined_table            subclass P01 -> PostgreSQL
  42P07  duplicate_table            subclass P07 -> PostgreSQL
23505 and 22012 are the standard's; 22P02, 42P01 and 42P07 are PostgreSQL's own, flagged by the P
```

`23505` and `22012` are the standard's codes; `22P02`, `42P01` and `42P07` carry a `P` in the subclass because PostgreSQL defined them. The distinction matters for the same reason it did with key words: the standard's codes you can expect on another engine, while a lettered one is PostgreSQL telling you this is its own.

## The classes to handle: integrity

Now the classes an application must actually handle, starting with the most common. Class `23`, integrity constraint violation, is the write you expected the schema to reject: a duplicate, a missing parent, a null where none is allowed, a failed check.

```console runnable
$ ECPORT=6520 python3 ec.py integrity
########## integrity
class 23, integrity constraint violation: the writes an application expects to be rejected.
these are deterministic -- the same write fails the same way every time; you fix the data, not retry:
  23505  unique_violation
  23502  not_null_violation
  23503  foreign_key_violation
  23514  check_violation
a 23-class error means the write broke a rule the schema enforces; retrying it changes nothing
```

These are **deterministic**. The same write fails the same way every time, because it breaks a rule the data itself violates. Retrying it is pointless; the response is to fix the data or report it to the user, never to try again and hope.

## The classes to handle: transient

Class `40`, transaction rollback, and class `08`, connection, are the opposite kind. Nothing is wrong with your statement -- the transaction hit a serialization conflict or a deadlock, or the connection dropped. These need concurrency or a network to provoke, so you look them up by code rather than force them in a single session.

```console runnable
$ ECPORT=6520 python3 ec.py transient
########## transient
class 40, transaction rollback, and class 08, connection: the errors that are safe to retry.
they need concurrency or a network to provoke, so look them up by code in the appendix:
  40001  serialization_failure      Transaction Rollback
  40P01  deadlock_detected          Transaction Rollback
  08006  connection_failure         Connection Exception
  08003  connection_does_not_exist  Connection Exception
  57014  query_canceled             Operator Intervention
a 40-class failure is the server telling you to try the whole transaction again; a lost connection, likewise
```

A class-`40` error is the server explicitly asking you to run the whole transaction again; `40001` and `40P01` are the two retryable codes the previous lesson's retry loop was built around. A class-`08` connection loss is likewise worth a retry, once you have made the write safe to repeat. These are the codes where retrying is the *correct* response.

## The classes to handle: your bug

Class `42`, syntax error or access rule violation, is neither bad data nor bad luck: it is a statement the server cannot run as written -- a typo, a column that does not exist, a function with no such name. It is your bug.

```console runnable
$ ECPORT=6520 python3 ec.py bug
########## bug
class 42, syntax error or access rule violation: not bad data but a broken statement -- your bug.
retrying never helps; the fix is in the code or the schema:
  42601  syntax_error
  42703  undefined_column
  42P01  undefined_table
  42883  undefined_function
a 42-class error, like a 0A-class feature_not_supported, is a program to change, not a write to retry
```

Retrying a `42`-class error never helps, because nothing about it will change on a second attempt; the fix is in the code or the schema. The same is true of `0A000`, `feature_not_supported`. When you see one of these in production, it is a defect that shipped, not a transient fault to paper over.

## The aborted transaction

One class catches almost everyone at least once. Class `25`, invalid transaction state, and specifically `25P02`, `in_failed_sql_transaction`: once any statement fails inside a transaction, the whole transaction is poisoned, and every statement after it -- however correct -- fails with `25P02` until you end the transaction.

```console runnable
$ ECPORT=6520 python3 ec.py aborted
########## aborted
class 25, invalid transaction state: the one every application meets. Once a statement fails
inside a transaction, the transaction is aborted and every later statement gets 25P02:
  inside begin: the failing insert -> 23505  unique_violation
  the next statement, itself valid -> 25P02  in_failed_sql_transaction
  after rollback, the session works -> none (ok)
25P02 does not mean your query is wrong; it means an earlier one failed -- end the transaction and retry
```

The trap is that `25P02` points at an innocent statement while the real fault was an earlier one. When you see it, do not debug the query it names; find the first failure, and remember that recovering inside a transaction needs a `ROLLBACK` (or a savepoint) before the session will accept work again.

## The rule

An error's message is written for you; its SQLSTATE is written for your program.

```console runnable
$ ECPORT=6520 python3 ec.py rule
########## rule
the error codes, in one rule:
  every error carries a five-character SQLSTATE: a two-character class and a three-character subclass
  look the code up in the error code appendix for its condition name; branch on the class, not the message
  class 23 is integrity -- fix the data; class 40 and 08 are transient -- retry
  class 42 and 0A are your bug -- fix the code; class 25 means an earlier statement aborted the transaction
  a letter in the subclass marks a PostgreSQL code the standard does not define
the message tells a human what went wrong; the SQLSTATE tells the program what to do about it
```

Look the code up in the appendix to learn what it is, then branch on its class to decide what to do: integrity means fix the data, transient means retry, your-bug means fix the code, and a poisoned transaction means roll back and start over. The next lesson stays in the reference manual, turning from the codes the server raises to the limits it documents -- how many databases, tables, columns and bytes it will hold.

```quiz
id: q-ec-code
question: "A statement fails. What should your error handling branch on, and why?"
options:
  - text: "The five-character SQLSTATE, because it is stable across versions and locales where the message text is not."
    correct: true
    explain: "The SQLSTATE is defined for programs to read; the message is for humans and changes with the version and the locale, so keying on it is fragile."
  - text: "The message text, matched with a substring search."
    why: "Message wording changes between versions and translates with the locale; a substring match on it breaks on an upgrade or a non-English server."
  - text: "The exception class name alone, ignoring the code."
    why: "The exception class is derived from the SQLSTATE; reading the code directly is what stays reliable, and some handling needs the class/subclass split the code gives."
  - text: "The line number in your source code."
    why: "That tells you where you called from, not what the database rejected; the SQLSTATE carries the database's verdict."
```

```quiz
id: q-ec-structure
question: "How is a SQLSTATE like `23505` structured?"
options:
  - text: "A two-character class (`23`) plus a three-character subclass (`505`); the class is the category, the subclass the specific fault."
    correct: true
    explain: "`23` is integrity constraint violation and `505` narrows it to a unique violation; you can branch on the class or the full code."
  - text: "A random five-digit identifier with no internal structure."
    why: "The code is structured: the first two characters are the class, the last three the subclass."
  - text: "A version number followed by an error index."
    why: "It is a class plus a subclass, not a version; `23` means the same category on every supported version."
  - text: "Three characters of class and two of subclass."
    why: "It is the other way round: two characters of class, three of subclass."
```

```quiz
id: q-ec-appendix
question: "What does the error code appendix give you for a SQLSTATE?"
options:
  - text: "A condition name -- the stable, readable handle for the code, like `unique_violation` for `23505`."
    correct: true
    explain: "The appendix maps each code to a condition name that does not change across versions; a driver exposes the same names as exception classes."
  - text: "The exact message text the server will print."
    why: "The message varies and is not what the appendix pins; the appendix gives the condition name, which is stable."
  - text: "The line of C source where the error is raised."
    why: "That is an implementation detail; the appendix maps codes to condition names for application use."
  - text: "A severity level from 1 to 10."
    why: "SQLSTATEs do not carry a numeric severity; the appendix gives the condition name and groups codes by class."
```

```quiz
id: q-ec-class
question: "For deciding how to respond to an error, why is the class usually the right level to branch on?"
options:
  - text: "A whole class shares a kind of cause and often a kind of response, so branching on it handles related faults together."
    correct: true
    explain: "Class 23 is integrity, 40 is transaction rollback, 42 is a bad statement; the response tends to follow the class, not each subclass."
  - text: "The class is the only part of the code you are allowed to read."
    why: "You can read the full code; the point is that the class is often the useful granularity for choosing a response."
  - text: "Subclasses are not stable, so only the class can be trusted."
    why: "Both class and subclass are stable; the class is simply the broader category you often branch on."
  - text: "The class tells you which table failed."
    why: "The class tells you the category of error, not which object was involved; that is in the diagnostics, not the class."
```

```quiz
id: q-ec-standard
question: "How can you tell a PostgreSQL-specific SQLSTATE from a standard one?"
options:
  - text: "A subclass containing a letter (like `42P01`) is PostgreSQL's own; an all-digit subclass (like `23505`) is the standard's."
    correct: true
    explain: "The standard does not name every error, so PostgreSQL defines its own and flags them with a letter in the subclass."
  - text: "PostgreSQL codes are always longer than five characters."
    why: "Every SQLSTATE is exactly five characters; the marker is a letter in the subclass, not a different length."
  - text: "There is no way to tell them apart."
    why: "The letter in the subclass is exactly the marker; a lettered subclass is PostgreSQL's own."
  - text: "Standard codes start with a letter, PostgreSQL codes with a digit."
    why: "It is the reverse idea and about the subclass: a letter in the subclass marks PostgreSQL's own code."
```

```quiz
id: q-ec-integrity
question: "An `INSERT` fails with `23505`, a unique violation. Should the application retry it?"
options:
  - text: "No -- class 23 is deterministic; the same write breaks the same constraint every time, so you fix the data, not retry."
    correct: true
    explain: "An integrity violation is the schema rejecting data that breaks a rule; retrying changes nothing because the data is still wrong."
  - text: "Yes -- retry it a few times and it will eventually succeed."
    why: "A unique violation is deterministic; the duplicate is still a duplicate on the next attempt. Retrying is pointless."
  - text: "Yes -- all database errors are transient."
    why: "Only some classes are transient (40, 08); integrity violations in class 23 are deterministic and will not change on retry."
  - text: "No -- because `23505` means the connection was lost."
    why: "A lost connection is class 08; `23505` is a unique violation, a broken constraint, not a connection problem."
```

```quiz
id: q-ec-transient
question: "Which codes are the ones it is actually correct to retry?"
options:
  - text: "Class 40, transaction rollback (`40001` serialization_failure, `40P01` deadlock_detected), and class 08 connection losses."
    correct: true
    explain: "A class-40 error is the server asking you to run the whole transaction again; a dropped connection is likewise worth a retry once the write is made safe to repeat."
  - text: "Class 42 syntax errors, since the server might parse it differently next time."
    why: "A `42` error is a broken statement; it parses the same way every time. Retrying never helps -- fix the code."
  - text: "Class 23 integrity violations, since the data might become valid."
    why: "An integrity violation is deterministic; the data is still invalid on retry. Class 40 and 08 are the retryable ones."
  - text: "Every error should be retried the same number of times."
    why: "Retrying a deterministic error or a bug wastes work and can double a side effect; only transient classes should be retried."
```

```quiz
id: q-ec-aborted
question: "Inside a transaction, one statement fails; the next valid statement then fails with `25P02`. What does that mean?"
options:
  - text: "The transaction is aborted by the earlier failure; every statement now fails with `25P02` until you roll back."
    correct: true
    explain: "`25P02` is in_failed_sql_transaction: the real fault was the first failure, and the session will not accept work until the transaction ends."
  - text: "The second statement has its own bug that needs fixing."
    why: "The second statement is innocent; `25P02` means an earlier statement poisoned the transaction. Find the first failure, not this one."
  - text: "The database has crashed and must be restarted."
    why: "Nothing crashed; the transaction is simply in a failed state. A `ROLLBACK` (or a savepoint) clears it."
  - text: "`25P02` means the row was locked by another session."
    why: "A lock wait is a different situation; `25P02` specifically means the current transaction already failed and is aborted."
```

```quiz
id: q-ec-rule
question: "You hit a SQLSTATE you have never seen. What is the reliable way to decide how to handle it?"
options:
  - text: "Look the code up in the appendix for its condition name, then branch on its class: fix data, retry, fix code, or roll back."
    correct: true
    explain: "The appendix turns an unknown code into a named condition, and the class tells you which of the four responses applies."
  - text: "Guess from the message and hope the wording is stable."
    why: "The message is not stable across versions or locales; the code and its class are, so look the code up."
  - text: "Retry it a fixed number of times regardless of class."
    why: "Only transient classes are safe to retry; retrying an integrity violation or a bug wastes work and can repeat a side effect."
  - text: "Treat every unknown code as fatal and crash the process."
    why: "Many codes have a defined, non-fatal response; the class tells you which, so look it up rather than crash blindly."
```

Every error carries a five-character SQLSTATE, and that code -- not the message -- is what a program branches on, because the code is defined by the standard and stable across versions and locales while the message is free to change. A SQLSTATE is a two-character class plus a three-character subclass: the class is the category (`23` integrity, `22` data, `42` a bad statement), the subclass the specific fault (`23505` unique, `23502` not-null). The error code appendix maps every code to a condition name -- `23505` is `unique_violation` -- which is the stable, readable handle a driver also exposes as an exception class. Looking a code up there is how you turn an unfamiliar SQLSTATE into something you know how to handle.

A subclass made only of digits is the standard's; a subclass with a letter, like `42P01` or `22P02`, is a code PostgreSQL defined because the standard does not name that error. For deciding what to do, branch on the class, and group the classes into the handful an application meets: class `23`, integrity, is deterministic -- fix the data, never retry; classes `40` (`40001` serialization_failure, `40P01` deadlock_detected) and `08` (connection) are transient -- retry, once the write is safe to repeat; classes `42` and `0A` are your own bug -- fix the code or schema; and class `25`, `25P02` in_failed_sql_transaction, means an earlier statement already aborted the transaction.

The trap in `25P02` is that it names an innocent statement while the real failure was earlier: when you see it, find the first error and roll back, because the session will not accept work until the transaction ends. The message tells a human what went wrong; the SQLSTATE tells the program what to do about it -- look the code up, read its class, and respond by class.

## Practical tasks

```task
id: ec-t1
title: "The code and its structure"
folder: /home/learner/lab/ec-t1
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/ec-t1
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6521
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/ec-t1'
  fsync = off
  cluster_name = 'ecl-1'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  createdb -h 127.0.0.1 -p 6521 -U learner app
  cp /var/tmp/ec.py $W/ec.py
  echo "setup done"
goal: |
  A cluster is running on port 6521 with a database `app` and a table `t` with every kind of constraint, and `ec.py` is already written and reads the port from `ECPORT`. Show the SQLSTATE an error carries, how it splits into class and subclass, how the appendix names it, and how codes group by class.
  shape.txt: three failures, three SQLSTATEs -- the code you branch on, not the message.
  structure.txt: the four integrity violations sharing class 23, each a different subclass.
  appendix.txt: codes mapped to their condition names, as the error code appendix lists them.
  byclass.txt: a handful of codes grouped by the class each belongs to.
hints:
  - 'Set ECPORT to 6521 so ec.py reaches this task cluster, not the lesson one.'
  - 'The subcommands are shape for shape.txt, structure for structure.txt, appendix for appendix.txt, byclass for byclass.txt.'
  - 'A SQLSTATE is five characters: a two-character class and a three-character subclass.'
  - 'The condition name (unique_violation for 23505) is the stable handle the appendix gives each code.'
  - 'The class is the category an application usually branches on; the subclass is the specific fault.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/ec-t1
  W=/home/learner/lab/ec-t1
  export ECPORT=6521
  echo "=== the code, not the message" > $W/shape.txt
  python3 ec.py shape >> $W/shape.txt
  echo "=== class and subclass" > $W/structure.txt
  python3 ec.py structure >> $W/structure.txt
  echo "=== the error code appendix" > $W/appendix.txt
  python3 ec.py appendix >> $W/appendix.txt
  echo "=== read the class first" > $W/byclass.txt
  python3 ec.py byclass >> $W/byclass.txt
  cd $W
  for F in shape.txt structure.txt appendix.txt byclass.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' shape.txt structure.txt appendix.txt byclass.txt
  ls -1 shape.txt structure.txt appendix.txt byclass.txt
checks:
  - name: "the code, not the message"
    run: cd /home/learner/lab/ec-t1 && test -s shape.txt && cat shape.txt
    expect: |
      === the code, not the message
      ########## shape
      every error PostgreSQL raises carries a five-character SQLSTATE, defined by the SQL standard.
      it is what you branch on -- stable across versions and locales, where the message is neither:
        insert into t values (1, 2, null, 2)     -> 23505
        select 1/0                               -> 22012
        select * from nosuchtable                -> 42P01
      the message text can change with the server version or the locale; the SQLSTATE does not
  - name: "class and subclass"
    run: cd /home/learner/lab/ec-t1 && test -s structure.txt && cat structure.txt
    expect: |
      === class and subclass
      ########## structure
      a SQLSTATE is two parts: a two-character class and a three-character subclass.
      the four integrity violations share class 23; the subclass pins which one:
        class 23 subclass 505  unique_violation             (a duplicate id)
        class 23 subclass 502  not_null_violation           (a null in n)
        class 23 subclass 503  foreign_key_violation        (a missing parent)
        class 23 subclass 514  check_violation              (c not > 0)
      same class, four subclasses: read the class for the category, the subclass for the specific fault
  - name: "the error code appendix"
    run: cd /home/learner/lab/ec-t1 && test -s appendix.txt && cat appendix.txt
    expect: |
      === the error code appendix
      ########## appendix
      the error code appendix maps every SQLSTATE to a condition name -- the stable, readable handle.
      you look a code up there; a driver exposes the same name as an exception class:
        23505 -> unique_violation           (UniqueViolation)
        22012 -> division_by_zero           (DivisionByZero)
        42703 -> undefined_column           (UndefinedColumn)
        42P01 -> undefined_table            (UndefinedTable)
      23505 is unique_violation whichever version you run; look up the code, not the wording of the message
  - name: "read the class first"
    run: cd /home/learner/lab/ec-t1 && test -s byclass.txt && cat byclass.txt
    expect: |
      === read the class first
      ########## byclass
      the class is the first thing to read: it is the general category, and often the level to branch on.
      a handful of codes, grouped by the class each belongs to:
        class 22  Data Exception                          22012, 22P02
        class 23  Integrity Constraint Violation          23505, 23502
        class 42  Syntax Error or Access Rule Violation   42703, 42P01
      class 22 is bad data, 23 a broken constraint, 42 a statement the server cannot make sense of
```

```task
id: ec-t2
title: "Standard codes and the classes to handle"
folder: /home/learner/lab/ec-t2
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/ec-t2
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6522
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/ec-t2'
  fsync = off
  cluster_name = 'ecl-2'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  createdb -h 127.0.0.1 -p 6522 -U learner app
  cp /var/tmp/ec.py $W/ec.py
  echo "setup done"
goal: |
  A cluster is running on port 6522 with a database `app` and a table `t`, and `ec.py` reads the port from `ECPORT`. Tell a PostgreSQL code from a standard one, then group the classes an application must handle: integrity, transient, and your own bugs.
  standardvspg.txt: standard codes and PostgreSQL's own, marked by a letter in the subclass.
  integrity.txt: the class 23 constraint violations, deterministic, fixed in the data.
  transient.txt: the class 40 and 08 codes, looked up, that are safe to retry.
  bug.txt: the class 42 codes, a broken statement, fixed in the code.
hints:
  - 'Set ECPORT to 6522 so ec.py reaches this task cluster.'
  - 'The subcommands are standardvspg for standardvspg.txt, integrity for integrity.txt, transient for transient.txt, bug for bug.txt.'
  - 'A subclass with a letter (42P01) is PostgreSQL''s own; an all-digit subclass (23505) is the standard''s.'
  - 'Class 23 is deterministic -- the same write fails the same way, so you fix the data, never retry.'
  - 'Class 40 and 08 are the transient codes that are safe to retry; class 42 is a bug, fixed in the code.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/ec-t2
  W=/home/learner/lab/ec-t2
  export ECPORT=6522
  echo "=== standard codes and PostgreSQL's own" > $W/standardvspg.txt
  python3 ec.py standardvspg >> $W/standardvspg.txt
  echo "=== the classes to handle: integrity" > $W/integrity.txt
  python3 ec.py integrity >> $W/integrity.txt
  echo "=== the classes to handle: transient" > $W/transient.txt
  python3 ec.py transient >> $W/transient.txt
  echo "=== the classes to handle: your bug" > $W/bug.txt
  python3 ec.py bug >> $W/bug.txt
  cd $W
  for F in standardvspg.txt integrity.txt transient.txt bug.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' standardvspg.txt integrity.txt transient.txt bug.txt
  ls -1 standardvspg.txt integrity.txt transient.txt bug.txt
checks:
  - name: "standard codes and PostgreSQL's own"
    run: cd /home/learner/lab/ec-t2 && test -s standardvspg.txt && cat standardvspg.txt
    expect: |
      === standard codes and PostgreSQL's own
      ########## standardvspg
      SQLSTATE is a standard, but PostgreSQL defines codes the standard does not. It marks its own
      with a letter in the subclass: an all-digit subclass is the standard's, a letter is PostgreSQL's:
        23505  unique_violation           subclass 505 -> standard
        22012  division_by_zero           subclass 012 -> standard
        22P02  invalid_text_representation subclass P02 -> PostgreSQL
        42P01  undefined_table            subclass P01 -> PostgreSQL
        42P07  duplicate_table            subclass P07 -> PostgreSQL
      23505 and 22012 are the standard's; 22P02, 42P01 and 42P07 are PostgreSQL's own, flagged by the P
  - name: "the classes to handle: integrity"
    run: cd /home/learner/lab/ec-t2 && test -s integrity.txt && cat integrity.txt
    expect: |
      === the classes to handle: integrity
      ########## integrity
      class 23, integrity constraint violation: the writes an application expects to be rejected.
      these are deterministic -- the same write fails the same way every time; you fix the data, not retry:
        23505  unique_violation
        23502  not_null_violation
        23503  foreign_key_violation
        23514  check_violation
      a 23-class error means the write broke a rule the schema enforces; retrying it changes nothing
  - name: "the classes to handle: transient"
    run: cd /home/learner/lab/ec-t2 && test -s transient.txt && cat transient.txt
    expect: |
      === the classes to handle: transient
      ########## transient
      class 40, transaction rollback, and class 08, connection: the errors that are safe to retry.
      they need concurrency or a network to provoke, so look them up by code in the appendix:
        40001  serialization_failure      Transaction Rollback
        40P01  deadlock_detected          Transaction Rollback
        08006  connection_failure         Connection Exception
        08003  connection_does_not_exist  Connection Exception
        57014  query_canceled             Operator Intervention
      a 40-class failure is the server telling you to try the whole transaction again; a lost connection, likewise
  - name: "the classes to handle: your bug"
    run: cd /home/learner/lab/ec-t2 && test -s bug.txt && cat bug.txt
    expect: |
      === the classes to handle: your bug
      ########## bug
      class 42, syntax error or access rule violation: not bad data but a broken statement -- your bug.
      retrying never helps; the fix is in the code or the schema:
        42601  syntax_error
        42703  undefined_column
        42P01  undefined_table
        42883  undefined_function
      a 42-class error, like a 0A-class feature_not_supported, is a program to change, not a write to retry
```

```task
id: ec-t3
title: "The aborted transaction, lookups, and the rule"
folder: /home/learner/lab/ec-t3
timeout: 300
setup: |
  set -e
  W=/home/learner/lab/ec-t3
  if [ -d $W/a ]; then pg_ctl -D $W/a -m fast stop >/dev/null 2>&1 || true; fi
  rm -rf $W; mkdir -p $W; cd $W
  initdb -D a -U learner --auth=trust -E UTF8 --no-sync >/dev/null 2>&1
  cat >> a/postgresql.conf <<'CONF'
  port = 6523
  listen_addresses = '127.0.0.1'
  unix_socket_directories = '/home/learner/lab/ec-t3'
  fsync = off
  cluster_name = 'ecl-3'
  log_statement = 'all'
  log_line_prefix = '%m [%p] %q%u@%d '
  log_min_messages = warning
  CONF
  pg_ctl -D a -l a/server.log -w start >/dev/null
  createdb -h 127.0.0.1 -p 6523 -U learner app
  cp /var/tmp/ec.py $W/ec.py
  echo "setup done"
goal: |
  A cluster is running on port 6523 with a database `app` and a table `t`, and `ec.py` reads the port from `ECPORT`. Show the aborted-transaction code every application meets, look a batch of codes up in the appendix, take a code apart into class and subclass, and state the rule.
  aborted.txt: a failure inside a transaction poisoning it, so the next statement gets 25P02.
  lookup.txt: a batch of codes, each resolved to its condition name and class.
  subclass.txt: codes taken apart into class and subclass, standard or PostgreSQL.
  rule.txt: the rule, the error codes in practice.
hints:
  - 'Set ECPORT to 6523 so ec.py reaches this task cluster.'
  - 'The subcommands are aborted for aborted.txt, lookup for lookup.txt, subclass for subclass.txt, rule for rule.txt.'
  - '25P02 (in_failed_sql_transaction) means an earlier statement failed and aborted the transaction; roll back to recover.'
  - 'Looking a code up in the appendix turns an unfamiliar SQLSTATE into a class you know how to handle.'
  - 'A letter in the subclass marks a PostgreSQL code the standard does not define.'
  - 'Expand tabs and strip trailing whitespace before listing the files, or the capture will not reproduce.'
solution: |
  cd /home/learner/lab/ec-t3
  W=/home/learner/lab/ec-t3
  export ECPORT=6523
  echo "=== the aborted transaction" > $W/aborted.txt
  python3 ec.py aborted >> $W/aborted.txt
  echo "=== reading the appendix" > $W/lookup.txt
  python3 ec.py lookup >> $W/lookup.txt
  echo "=== class and subclass taken apart" > $W/subclass.txt
  python3 ec.py subclass >> $W/subclass.txt
  echo "=== the rule" > $W/rule.txt
  python3 ec.py rule >> $W/rule.txt
  cd $W
  for F in aborted.txt lookup.txt subclass.txt rule.txt; do expand -t 8 $F > $F.e && mv $F.e $F; done
  sed -i -E 's/[[:space:]]+$//' aborted.txt lookup.txt subclass.txt rule.txt
  ls -1 aborted.txt lookup.txt subclass.txt rule.txt
checks:
  - name: "the aborted transaction"
    run: cd /home/learner/lab/ec-t3 && test -s aborted.txt && cat aborted.txt
    expect: |
      === the aborted transaction
      ########## aborted
      class 25, invalid transaction state: the one every application meets. Once a statement fails
      inside a transaction, the transaction is aborted and every later statement gets 25P02:
        inside begin: the failing insert -> 23505  unique_violation
        the next statement, itself valid -> 25P02  in_failed_sql_transaction
        after rollback, the session works -> none (ok)
      25P02 does not mean your query is wrong; it means an earlier one failed -- end the transaction and retry
  - name: "reading the appendix"
    run: cd /home/learner/lab/ec-t3 && test -s lookup.txt && cat lookup.txt
    expect: |
      === reading the appendix
      ########## lookup
      reading the appendix: given a code, find its condition name and the class it belongs to.
        23505  unique_violation           Integrity Constraint Violation
        40001  serialization_failure      Transaction Rollback
        08006  connection_failure         Connection Exception
        53300  too_many_connections       Insufficient Resources
        0A000  feature_not_supported      Feature Not Supported
        25P02  in_failed_sql_transaction  Invalid Transaction State
      one lookup turns an unfamiliar code into a category you already know how to handle
  - name: "class and subclass taken apart"
    run: cd /home/learner/lab/ec-t3 && test -s subclass.txt && cat subclass.txt
    expect: |
      === class and subclass taken apart
      ########## subclass
      the class and subclass, taken apart: the class is shared, the subclass distinguishes, and a
      letter in the subclass marks a PostgreSQL extension to the standard's set:
        code   class subclass  kind        condition
        23505  23    505       standard    unique_violation
        22P02  22    P02       PostgreSQL  invalid_text_representation
        42P01  42    P01       PostgreSQL  undefined_table
        42P07  42    P07       PostgreSQL  duplicate_table
      the shared class is the category; the subclass is the exact fault, standard or PostgreSQL-specific
  - name: "the rule"
    run: cd /home/learner/lab/ec-t3 && test -s rule.txt && cat rule.txt
    expect: |
      === the rule
      ########## rule
      the error codes, in one rule:
        every error carries a five-character SQLSTATE: a two-character class and a three-character subclass
        look the code up in the error code appendix for its condition name; branch on the class, not the message
        class 23 is integrity -- fix the data; class 40 and 08 are transient -- retry
        class 42 and 0A are your bug -- fix the code; class 25 means an earlier statement aborted the transaction
        a letter in the subclass marks a PostgreSQL code the standard does not define
      the message tells a human what went wrong; the SQLSTATE tells the program what to do about it
```
