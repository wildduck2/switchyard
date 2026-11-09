---
id: messages-in-another-language
title: "Messages in another language"
summary: "The server's error messages are translatable, and which language they come out in is one setting away. This lesson sets it, finds that nothing changes because the packager left the translation catalogs out, and then builds a catalog by hand to prove the mechanism - after which the server really does report a division by zero in German. That is the setup for the point the lesson exists to make. The message text moved; the five-character SQLSTATE did not, and neither did the condition name, the constraint name or the table name. Code that tests the text breaks the day somebody changes a setting, and the lesson ends by watching exactly that happen inside a PL/pgSQL handler."
minutes: 50
objectives:
  - Say which of the message-related settings is reserved to a superuser and why
  - Set lc_messages, and read the refusal a locale the machine lacks produces
  - Find the text domain and the directory the server looks in for translations
  - Explain what a message catalog is, and what happens to a message that is not in one
  - Name the parts of an error that a change of language does not move
  - Catch an error by condition name and by SQLSTATE rather than by its text
  - Read the structured diagnostic fields, and say which of them are safe to test
sources:
  - title: "PostgreSQL error reporting and logging"
    url: https://www.postgresql.org/docs/18/runtime-config-logging.html
  - title: "PostgreSQL error codes"
    url: https://www.postgresql.org/docs/18/errcodes-appendix.html
resources:
  - kind: reference
    title: "PostgreSQL PL/pgSQL trapping errors"
    url: https://www.postgresql.org/docs/18/plpgsql-control-structures.html#PLPGSQL-ERROR-TRAPPING
  - kind: reference
    title: "GNU gettext MO file format"
    url: https://www.gnu.org/software/gettext/manual/html_node/MO-Files.html
  - kind: reference
    title: "MySQL error message languages"
    url: https://dev.mysql.com/doc/refman/8.4/en/error-message-language.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

Every message the server sends - the errors, the warnings, the notices, the hints and details attached to them - is written in the source code in English and wrapped in a call that looks the message up in a translation catalog before it goes out. Which catalog it looks in is decided by a setting, and the setting can be changed per session by anyone with the right to change it.

That is a feature for a person reading a terminal and a hazard for everything else. This lesson does both halves: it gets the server to report an error in German, and then shows what that does to code written by somebody who assumed the English.

## The one category that is a superuser setting

The previous lessons went through the locale categories. Four of them are ordinary settings; read all four at once.

```console runnable
$ psql -tA -F '|' -c "select name, setting, context, source from pg_settings where name like 'lc_%' order by name"
lc_messages|C.UTF-8|superuser|configuration file
lc_monetary|C.UTF-8|user|configuration file
lc_numeric|C.UTF-8|user|configuration file
lc_time|C.UTF-8|user|configuration file
```
All four are at `C.UTF-8`, all four came from the configuration file, and one of them has a different `context` from the others. `context` is the column that says when and by whom a setting can be changed - [[configuration]] goes through the whole list of values - and `user` means any session can set it for itself while `superuser` means only a superuser can.

Count them to be sure which is which.

```console runnable
$ psql -tA -c "select count(*) from pg_settings where name like 'lc_%' and context = 'superuser'"
1
```
Exactly one. The monetary, numeric and time categories decide how this session formats and parses values, which affects nobody else, so any user may set them. The message locale is different: it decides what the server writes into the server log, and the log is a shared resource. A user who could set it freely could make everybody else's log unreadable, one line at a time, so the setting is reserved.

The value has to name a locale the machine actually has. Ask for one it does not.

```console runnable
$ psql -c "set lc_messages = 'fr_FR.utf8'" 2>&1 | head -2
ERROR:  invalid value for parameter "lc_messages": "fr_FR.utf8"
```
`invalid value for parameter`, which is the generic refusal a setting gives for a value it cannot accept, and the value is quoted back. There is no detail and no hint, because there is nothing specific to say - the server asked the C library to switch to that locale, the library said no, and the setting was rejected.

The German locale is on this machine, because the locales lesson generated it. On a machine where it is not, the command is a single `locale-gen` and then a restart of the cluster, for the reason that lesson works through - the postmaster holds the locale archive open, so a locale generated after it started is invisible to the backends it forks.

```console runnable
$ locale -a | grep -E "^de_DE" && echo "the locale exists"
de_DE.utf8
the locale exists
$ psql -c "set lc_messages = 'de_DE.utf8'" -c "select 1/0" 2>&1 | head -3
SET
ERROR:  division by zero
```
`SET` was accepted this time, so the session really is running with the German message locale. And the error came back in English.

Nothing is broken. The setting selected a language; it did not supply one. The translation has to exist somewhere on disk, and the next three commands find out where the server looks and whether anything is there.

```console runnable
$ pg_config --localedir
/usr/share/locale
$ strings /usr/lib/postgresql/18/bin/postgres | grep -x "postgres-18"
postgres-18
```
Two halves of one lookup. `pg_config --localedir` is the directory the server was built to search, and `postgres-18` - a literal string inside the server binary - is the text domain, the name of the catalog file it asks for. Put them together and the file the German lookup wants is a `postgres-18.mo` under a `de` directory inside `/usr/share/locale`.

Count how many of those exist anywhere on the machine.

```console runnable
$ find /usr/share/locale -name postgres-18.mo | wc -l
0
```
None. Not for German, not for any language. The translations are real and maintained upstream, but this distribution ships them in a package that is not installed here, so the catalog the server politely went looking for is simply absent and every message falls back to the English in the source.

The directory itself is not empty, which is worth seeing - other programs on the machine do have their German catalogs.

```console runnable
$ ls /usr/share/locale/de/LC_MESSAGES/
apt.mo
dpkg.mo
libapt-pkg7.0.mo
man-db-gnulib.mo
man-db.mo
nvim.mo
shadow.mo
```
Seven catalogs, for the package manager, the manual pager, an editor and the account tools, and no `postgres-18.mo` among them. That is the whole of the mystery: the mechanism works, the setting is correct, and the one file it needs was never installed.

## A catalog of your own

A catalog is a small binary file and there is no gettext toolchain on this machine to compile one, which leaves writing it directly. The format is a header of seven 32-bit numbers, then a table of lengths and offsets for the original strings, then the same for the translations, then the strings themselves.

```console runnable
$ python3 -c 'import struct, itertools; E = [("division by zero", "Division durch Null"), ("relation \"%s\" does not exist", "Relation \"%s\" existiert nicht"), ("table \"%s\" does not exist, skipping", "Tabelle \"%s\" existiert nicht, wird ignoriert")]; A = [s.encode() for s in [k for k, v in E] + [v for k, v in E]]; n = len(E); H = 28 + 16 * n; O = [H + s for s in itertools.accumulate([0] + [len(b) + 1 for b in A][:-1])]; open("/var/tmp/postgres-18.mo", "wb").write(struct.pack("<7I", 0x950412de, 0, n, 28, 28 + 8 * n, 0, H) + b"".join(struct.pack("<II", len(b), o) for b, o in zip(A, O)) + b"".join(b + b"\0" for b in A))' && wc -c < /var/tmp/postgres-18.mo
253
```
253 bytes. Reading the command from the inside out: `E` is three pairs of an English message and its German translation, kept in order because the lookup does a binary search over the originals and expects them sorted. `A` is every original followed by every translation, encoded to bytes. `H` is where the strings start, which is 28 bytes of header plus two tables of eight bytes per entry. `itertools.accumulate` turns the lengths into running offsets, adding one to each for the terminating zero byte that every string in the file carries.

Then the header. `0x950412de` is the magic number that identifies the file and its byte order, `0` is the format revision, `n` is the number of entries, `28` is where the originals table starts, `28 + 8 * n` is where the translations table starts, and the `0` is the size of an optional hash table this file does not have.

The three messages are worth noticing. One is a plain sentence. Two contain `%s`, and the placeholder appears in the German as well - the translation is a format string, and the server fills it in after the lookup, which is why the substitution still works in a language whose word order differs.

Install it where the server will look.

```console runnable
$ sudo install -m 644 /var/tmp/postgres-18.mo /usr/share/locale/de/LC_MESSAGES/postgres-18.mo && stat -c "%U %G %a %s" /usr/share/locale/de/LC_MESSAGES/postgres-18.mo
root root 644 253
```
Owned by root, mode 644, 253 bytes, in the directory the lookup searches. `install` rather than `cp` because it sets the mode in the same step, and `sudo` because `/usr/share` is not writable by a normal user.

Nothing was restarted and nothing was reloaded. Ask again.

```console runnable
$ psql -c "set lc_messages = 'de_DE.utf8'" -c "select 1/0" 2>&1 | head -3
SET
ERROR:  Division durch Null
```
`ERROR:  Division durch Null`. A new backend starts, the session sets its message locale, the first message to go out triggers the catalog lookup, and the file is there now.

The one with a placeholder in it.

```console runnable
$ psql -c "set lc_messages = 'de_DE.utf8'" -c "select * from no_such_table" 2>&1 | head -4
SET
ERROR:  Relation "no_such_table" existiert nicht
LINE 1: select * from no_such_table
                      ^
$ psql -c "select 1/0" 2>&1 | head -2
ERROR:  division by zero
```
The German sentence with the table name substituted into it, followed by the `LINE` and the caret, which psql drew locally from the position the server reported - those are not translated because they are not text, they are a number and a copy of the statement.

The second command is the control. A session that did not set the message locale gets the English, because the setting is per session and the default is still what the configuration file says.

## What a partial catalog looks like

The catalog has three entries. The server has thousands of messages.

```console runnable
$ psql -q -c "create table mg_t (id int primary key)" -c "insert into mg_t values (1)" && psql -c "set lc_messages = 'de_DE.utf8'" -c "insert into mg_t values (1)" 2>&1 | head -4
SET
ERROR:  duplicate key value violates unique constraint "mg_t_pkey"
DETAIL:  Key (id)=(1) already exists.
```
The duplicate key error, in English, in a session whose message locale is German. The lookup ran, found no entry for that message, and returned the original - which is exactly what gettext is supposed to do and exactly what an incomplete translation looks like in practice. A real catalog is not complete either: a new message added upstream has no translation until somebody writes one, so a server running in any language other than English mixes the two permanently.

The notice, on the other hand, is one of the three.

```console runnable
$ psql -q -c "set lc_messages = 'de_DE.utf8'" -c "drop table if exists nothing_here" 2>&1 | head -2
NOTICE:  Tabelle "nothing_here" existiert nicht, wird ignoriert
```
A translated `NOTICE`. Errors are not special here - every message the server emits goes through the same lookup, which includes the notices, the warnings, and the detail and hint lines attached to them.

## The five characters that did not move

Turn up psql's verbosity and ask for the same failure in each language. [[psql-in-depth]] covers the verbosity settings properly; what matters here is that `verbose` prints the error code in front of the message.

```console runnable
$ printf 'set lc_messages = %s;\n\\set VERBOSITY verbose\nselect 1/0;\n' "'de_DE.utf8'" | psql 2>&1 | head -4
SET
ERROR:  22012: Division durch Null
LOCATION:  int4div, int.c:870
$ printf '\\set VERBOSITY verbose\nselect 1/0;\n' | psql 2>&1 | head -4
ERROR:  22012: division by zero
LOCATION:  int4div, int.c:870
```
`22012` both times. The text changed language and the code did not, because the code is not text - it is a five-character identifier from the SQL standard, listed in the PostgreSQL documentation's error codes appendix, and it is the same five characters in every language the server has ever been translated into.

The `LOCATION` line is the function and source file inside the server that raised the error. It is useful in a bug report and nowhere else; it moves between releases, and nothing should ever read it.

If the error has already gone past, psql can print the verbose form of the last one on demand.

```console runnable
$ printf 'select 1/0;\n\\errverbose\n' | psql 2>&1 | head -4
ERROR:  division by zero
ERROR:  22012: division by zero
LOCATION:  int4div, int.c:870
```
The first line is the error as it was reported, the second and third are the same error printed again with the code and the location. `\errverbose` is the command to reach for when something failed and the code is wanted without running it again.

## Code that reads an error

So there is a stable identifier and an unstable one. This section is about what happens to code that picks the wrong one, and the demonstrations are in PL/pgSQL because that is where an error handler can be written in a single statement - [[functions-and-procedures]] covers the language itself.

Start with what a handler can see.

```console runnable
$ psql -q -tA -c "set lc_messages = 'de_DE.utf8'" -c "do \$\$ declare s text; m text; begin perform 1/0; exception when others then get stacked diagnostics s = returned_sqlstate, m = message_text; raise notice '%|%', s, m; end \$\$" 2>&1 | head -2
NOTICE:  22012|Division durch Null
```
Two fields out of the diagnostics of the error that was just caught: `returned_sqlstate` is `22012`, and `message_text` is the German. That second one is the important half. The translation is not a presentation layer applied on the way to a terminal - it happens before the message becomes a value, so server-side code that captures the message captures whatever language the session was set to. A trigger that logs `message_text` into an audit table writes German rows for a German session and English rows for everybody else, in the same column.

Now the two ways to catch an error that do not depend on language.

```console runnable
$ psql -q -tA -c "set lc_messages = 'de_DE.utf8'" -c "do \$\$ begin perform 1/0; exception when division_by_zero then raise notice 'caught by condition name'; end \$\$" 2>&1 | head -2
NOTICE:  caught by condition name
$ psql -q -tA -c "set lc_messages = 'de_DE.utf8'" -c "do \$\$ begin perform 1/0; exception when sqlstate '22012' then raise notice 'caught by sqlstate'; end \$\$" 2>&1 | head -2
NOTICE:  caught by sqlstate
```
Both caught it, in a session running in German. `division_by_zero` is a condition name - a readable alias for a SQLSTATE, defined in the appendix beside the codes - and `sqlstate '22012'` is the code written out. They are the same test spelled two ways, and neither one touches the message text.

And the way that does not work.

```console runnable
$ psql -q -tA -c "set lc_messages = 'de_DE.utf8'" -c "do \$\$ declare m text; begin perform 1/0; exception when others then get stacked diagnostics m = message_text; if m like 'division%' then raise notice 'matched the english text'; else raise notice 'the text match failed'; end if; end \$\$" 2>&1 | head -2
NOTICE:  the text match failed
```
`the text match failed`. The handler tests whether the message starts with the English word, the message is in German, the test is false, and the branch that was supposed to run did not. Nothing raised; the error was caught; the code simply took the wrong path and carried on.

That is the whole warning of this lesson in one line of output, and the thing to notice is how the failure arrives. It is not a crash and not an exception. It is a condition that silently stops being true, in code that was tested and worked, because somebody changed a setting on the server or shipped an image with a different base. [[from-application-code]] makes the same point for client libraries, where the equivalent mistake is matching on the string a driver hands back rather than reading its SQLSTATE field.

The other stable fields are worth knowing, because a code alone is often not enough. A unique violation is `23505` whichever constraint it was.

```console runnable
$ psql -q -tA -c "do \$\$ declare s text; c text; t text; begin insert into mg_t values (1); exception when others then get stacked diagnostics s = returned_sqlstate, c = constraint_name, t = table_name; raise notice '%|%|%', s, c, t; end \$\$" 2>&1 | head -2
NOTICE:  23505|mg_t_pkey|mg_t
```
The code, the constraint name and the table name, and none of the three is translated - they are identifiers, copied out of the catalogs. Those are the fields to branch on: `23505` says a uniqueness rule was broken and `mg_t_pkey` says which one, which is enough to decide whether to retry, to report a duplicate signup, or to give up. The full set a handler can ask for includes the column name, the schema, the datatype name and the constraint's schema, and all of them are names rather than prose.

## Where else the text goes

The client is one destination for a message. The log is the other, and the two have separate thresholds.

```console runnable
$ psql -tA -F '|' -c "select name, setting, context from pg_settings where name in ('client_min_messages', 'log_min_messages', 'logging_collector', 'log_destination') order by name"
client_min_messages|notice|user
log_destination|stderr|sighup
log_min_messages|warning|superuser
logging_collector|off|postmaster
```
`client_min_messages` at `notice` is why the notices in this lesson reached the terminal, and it is a `user` setting because it only affects the session that sets it. `log_min_messages` at `warning` is the threshold for the log, and it is `superuser` for the same reason the message locale is.

`logging_collector` is `off` and `log_destination` is `stderr` on this machine, which means the server writes its log to the standard error it was started with rather than to files it manages itself - [[monitoring]] covers the collector and what turning it on changes.

The part that matters here is that the log is written in `lc_messages` too, and the setting is per session. A session that sets itself to German writes German lines into the shared log while every other session writes English, and a log parser that greps for a message gets a file where some of the lines it wants are in a language it was never taught. That is the operational reason the setting is reserved to superusers, and the reason to set it in the configuration file once rather than per session.

## Other engines

MySQL ships what this machine was missing. Read the setting and the directory it searches.

```console runnable
$ mysql learner -N -B -e "select @@lc_messages, @@lc_messages_dir"
en_US	/usr/share/mysql/
$ find /usr/share/mysql -name errmsg.sys | wc -l
24
```
`en_US` by default, `/usr/share/mysql/` as the directory, and twenty-four compiled catalogs in it. The file is called `errmsg.sys` rather than ending in `.mo`, because it is MySQL's own format rather than gettext's, and it sits in a directory named for the language.

So the thing that needed a hand-built file in PostgreSQL works out of the box here.

```console runnable
$ mysql learner -e "set lc_messages = 'de_DE'; select * from no_such_mysql_table" 2>&1 | head -2
ERROR 1146 (42S02) at line 1: Tabelle 'learner.no_such_mysql_table' existiert nicht
$ mysql learner -e "set lc_messages = 'en_US'; select * from no_such_mysql_table" 2>&1 | head -2
ERROR 1146 (42S02) at line 1: Table 'learner.no_such_mysql_table' doesn't exist
```
The same statement, two languages, and the interesting part is on the left of the colon. `ERROR 1146 (42S02)` is identical in both. MySQL reports two stable identifiers rather than one: its own error number, `1146`, which is MySQL's and documented as such, and `42S02`, which is the SQLSTATE and the same five characters PostgreSQL would use for a missing table. Either is safe to branch on; the sentence after them is not.

Worth noting what MySQL does with the division.

```console runnable
$ mysql learner -N -B -e "select 1/0 from dual; show warnings" 2>&1 | head -2
NULL
Warning	1365	Division by 0
```
`NULL` and a warning rather than an error. Dividing by zero is not a failure in MySQL's default configuration - it produces a null and records `Warning 1365 Division by 0`, which the client only sees if it asks. PostgreSQL raises `22012` and the statement does not run. That is a difference in behaviour rather than in messages, and it is the kind that a migration finds the hard way when a column that should never have been null is full of them.

SQLite has no setting for this at all.

```console runnable
$ cd /home/learner/lab && sqlite3 mg.db "create table t (id integer primary key); insert into t values (1); insert into t values (1);" 2>&1 | head -2
Error: stepping, UNIQUE constraint failed: t.id (19)
```
One message, in English, and no way to ask for another. SQLite is a library compiled into a program, its messages are English string literals, and the lookup this lesson has been dismantling does not exist in it.

It does report a code. The `(19)` at the end is the result code, `SQLITE_CONSTRAINT`, and the message names the constraint that failed down to the column. A program using the library reads the code from the API rather than parsing the sentence, which is the same discipline this lesson has been arguing for, enforced by the absence of any alternative.

Clean up, which includes taking the hand-made catalog back off the machine.

```console runnable
$ sudo rm -f /usr/share/locale/de/LC_MESSAGES/postgres-18.mo && psql -q -c "DROP TABLE IF EXISTS mg_t" && mysql learner -N -B -e "drop table if exists mg_m" && rm -f /home/learner/lab/mg.db /var/tmp/postgres-18.mo && echo tidy
tidy
```

```quiz
id: mg-why-superuser
question: "Of the four lc_ settings, only lc_messages has context superuser. Why is that one reserved?"
options:
  - text: It decides the language of the server log, which every session shares
    correct: true
  - text: Changing it requires reloading the configuration file
    correct: false
  - text: It can only be set to a locale that a superuser generated
    correct: false
  - text: It affects how values are stored on disk
    correct: false
explain: "The monetary, numeric and time categories only change how the session that set them formats and parses values, so they are harmless to hand out. The message locale decides what goes into the shared log as well as what comes back to the client, so an unprivileged session could make everybody else's log unreadable one line at a time."
```

```quiz
id: mg-set-but-english
question: "A session sets lc_messages to a German locale, the SET is accepted, and the next error still comes back in English. What is the explanation?"
options:
  - text: The translation catalog for that language is not installed on the machine
    correct: true
  - text: The setting needs a configuration reload before it takes effect
    correct: false
  - text: Errors are never translated, only notices and warnings
    correct: false
  - text: The session has to reconnect for a new locale to apply
    correct: false
explain: "The setting selects a language; it does not supply one. The server looks for a catalog file named after its text domain under the locale directory, and if there is no file it returns the English string from the source. On this machine there was no postgres-18.mo for any language at all."
```

```quiz
id: mg-domain-and-dir
question: "Which two pieces of information together name the file the server looks for when translating a message?"
options:
  - text: The locale directory from pg_config and the text domain compiled into the binary
    correct: true
  - text: The lc_messages value and the database encoding
    correct: false
  - text: The data directory and the server version
    correct: false
  - text: The locale directory and the name of the current database
    correct: false
explain: "pg_config --localedir gives /usr/share/locale, and the text domain, a literal string in the server binary, is postgres-18 for this release. The German lookup therefore wants a postgres-18.mo in the de directory under that path, and the version in the domain name is what lets two major versions be installed side by side."
```

```quiz
id: mg-missing-entry
question: "A catalog is installed with three entries. A message that is not one of the three is emitted in a session set to that language. What comes out?"
options:
  - text: The original English string
    correct: true
  - text: An empty message
    correct: false
  - text: An error about the incomplete catalog
    correct: false
  - text: The message with its placeholders unfilled
    correct: false
explain: "A lookup that finds nothing returns what it was given, which is the English source string. That is also what an incomplete real translation looks like - a message added upstream has no translation until somebody writes one, so a server running in any language other than English mixes the two permanently."
```

```quiz
id: mg-what-did-not-move
question: "The same failure is reported in two languages with VERBOSITY set to verbose. What is identical in both?"
options:
  - text: The five-character SQLSTATE
    correct: true
  - text: The message text, since the error is the same
    correct: false
  - text: Nothing; the whole report is translated
    correct: false
  - text: The DETAIL line, which is never translated
    correct: false
explain: "22012 came back both times. The code is an identifier from the SQL standard rather than prose, and it is the same in every language the server has been translated into. The LOCATION line is also untranslated, but it names a function and a line number inside the server source and moves between releases, so nothing should read it."
```

```quiz
id: mg-message-text-is-translated
question: "A PL/pgSQL handler reads message_text with GET STACKED DIAGNOSTICS in a session running in German. What does it get?"
options:
  - text: The German text, because the translation happens before the message becomes a value
    correct: true
  - text: The English text, because diagnostics are untranslated
    correct: false
  - text: The German text only if the handler also reads returned_sqlstate
    correct: false
  - text: An empty string, since the message was caught rather than sent
    correct: false
explain: "Translation is not a presentation step applied on the way to a terminal. The message is looked up when it is constructed, so server-side code that captures it captures whatever language the session was set to. A trigger that logs message_text into an audit table writes German rows for a German session and English rows for everyone else, in the same column."
```

```quiz
id: mg-how-to-catch
question: "Which two ways of catching a specific error are unaffected by the message language?"
options:
  - text: The condition name, and sqlstate with the code written out
    correct: true
  - text: Matching the message text with like, and reading the DETAIL line
    correct: false
  - text: The condition name, and matching the message text case-insensitively
    correct: false
  - text: Only sqlstate; condition names are localised aliases
    correct: false
explain: "A condition name such as division_by_zero is a readable alias for a SQLSTATE defined in the error codes appendix, and sqlstate '22012' is the same test with the code spelled out. Both were caught in a session running in German, because neither one looks at the message."
```

```quiz
id: mg-how-the-text-match-fails
question: "A handler branches on whether message_text starts with an English word. The server language changes. How does the failure present itself?"
options:
  - text: The condition is false, the branch does not run, and nothing raises
    correct: true
  - text: The handler raises an error about the unmatched text
    correct: false
  - text: The original error is re-raised to the client
    correct: false
  - text: The handler runs twice, once per language
    correct: false
explain: "The lesson's run printed that the text match failed. The error was caught, the test was simply false, and the code took the other path and carried on. That is the shape to be afraid of - not a crash, but a condition that silently stops being true in code that was tested and worked, because somebody changed a setting or shipped a different base image."
```

```quiz
id: mg-mysql-identifiers
question: "MySQL reports the same missing table in German and in English. What does the line carry that is safe to branch on?"
options:
  - text: Both its own error number and a SQLSTATE, identical in the two languages
    correct: true
  - text: Only the SQLSTATE; the error number is localised
    correct: false
  - text: Only the error number, since MySQL has no SQLSTATE
    correct: false
  - text: Neither; MySQL only reports a message
    correct: false
explain: "ERROR 1146 (42S02) came out identically both times. 1146 is MySQL's own documented error number and 42S02 is the SQLSTATE, the same five characters PostgreSQL would use for a missing table. Either is safe; the sentence after them is not. MySQL also ships twenty-four compiled catalogs, so unlike PostgreSQL here, the other language needs no extra package."
```

```mistakes
- mistake: Branching on the text of an error message, in the server or in application code.
  fix: Branch on the SQLSTATE or on a condition name. The text is a translation lookup away from being a different string, and the lesson watched a handler silently take the wrong path when the language changed.
- mistake: Assuming a SET of lc_messages that was accepted means messages will appear in that language.
  fix: The setting selects a language and nothing more. Check that a catalog named after the text domain exists under the locale directory, because a missing one makes every message fall back to English with no complaint.
- mistake: Expecting a translated server to be translated consistently.
  fix: A catalog covers the messages somebody has translated, and anything newer or missed comes out in English. A server running in another language mixes the two permanently, so text matching is unreliable even within one language.
- mistake: Reading the LOCATION line from a verbose error because it looks structured.
  fix: It names a function and a line number in the server's own source. It is for bug reports, it changes between releases, and it has no stable meaning to anything outside the project.
- mistake: Treating message_text from GET STACKED DIAGNOSTICS as a canonical English string.
  fix: It is whatever the session's message locale produced. Store returned_sqlstate beside it if the row will ever be queried, and remember that an audit table filled by sessions with different settings holds more than one language in one column.
- mistake: Setting lc_messages per session on a server whose log is being parsed.
  fix: The log takes its language from the same setting, so one session can write lines a log parser was never taught to read. Set it once in the configuration file, which is also why the setting is reserved to superusers.
- mistake: Using a SQLSTATE alone to decide what to do about a constraint violation.
  fix: 23505 says a uniqueness rule was broken, not which one. The constraint name, table name, column name and schema are all in the diagnostics and none of them is translated, so branch on the code and then on the name.
- mistake: Setting lc_messages to a locale the machine has not generated.
  fix: It is refused with invalid value for parameter, with no detail and no hint, because the C library simply declined to switch. Generate the locale first, and restart the cluster, since the postmaster holds the locale archive open and backends it forks cannot see a locale created after it started.
- mistake: Expecting a division by zero to behave the same way after a move from MySQL.
  fix: MySQL's default configuration returns null and records a warning the client only sees if it asks, where PostgreSQL raises 22012 and the statement does not run. Columns that should never have been null are the usual evidence.
- mistake: Parsing SQLite's error strings because it has no message locale to worry about.
  fix: The messages are English literals and will not change language, but they are still prose and still rewritten between releases. The result code - 19 for a constraint failure - is the stable part, and the API hands it over without any parsing.
```

## Practice

```task
id: xg-a-catalog-with-one-entry
title: One message in German, and everything else in English
goal: |
  Work in `/home/learner/lab/mg-lab/one`.

  First collect the refusal. Ask the server to set `lc_messages` to `fr_FR.utf8`, which this machine has not generated, and keep the one line it produces.

  Then count how many PostgreSQL message catalogs exist anywhere under the locale directory - use `find` rather than a shell glob, which would abort before running if nothing matched.

  Then build a catalog with exactly one entry, translating `division by zero` to `Division durch Null`, and install it as `postgres-18.mo` in the `de` directory under the locale directory, owned by root and mode 644.

  Finally ask a German session for two different failures - a division by zero, and a select from a table that does not exist - keeping only the `ERROR` line of each. One of them is in your catalog and the other is not, which is the point of the exercise.

  Write four files:

  - `refused.txt`: one line, the refusal.
  - `before.txt`: one line, how many catalogs there were to begin with.
  - `german.txt`: one line, the error that was translated.
  - `english.txt`: one line, the error that was not.

  Then take the catalog back off the machine, so the next lesson finds it as you did.
folder: /home/learner/lab/mg-lab/one
setup: |
  mkdir -p /home/learner/lab/mg-lab/one
  rm -f /home/learner/lab/mg-lab/one/*.txt
  sudo rm -f /usr/share/locale/de/LC_MESSAGES/postgres-18.mo
hints:
  - 'The header is seven 32-bit little-endian numbers - the magic 0x950412de, a zero revision, the entry count, 28, 28 plus eight times the count, a zero, and the offset where the strings begin.'
  - 'Every string in the file is followed by a terminating zero byte, so each offset advances by the length plus one.'
  - 'install -m 644 sets the mode in the same step as the copy, and /usr/share needs sudo.'
checks:
  - name: A locale the machine does not have
    run: cd /home/learner/lab/mg-lab/one && test -s refused.txt && cat refused.txt
    expect: |
      ERROR:  invalid value for parameter "lc_messages": "fr_FR.utf8"
  - name: No catalogs to begin with
    run: cd /home/learner/lab/mg-lab/one && test -s before.txt && cat before.txt
    expect: |
      0
  - name: The message that was in the catalog
    run: cd /home/learner/lab/mg-lab/one && test -s german.txt && cat german.txt
    expect: |
      ERROR:  Division durch Null
  - name: The message that was not
    run: cd /home/learner/lab/mg-lab/one && test -s english.txt && cat english.txt
    expect: |
      ERROR:  relation "no_such_table" does not exist
solution: |
  mkdir -p /home/learner/lab/mg-lab/one
  cd /home/learner/lab/mg-lab/one
  psql -c "set lc_messages = 'fr_FR.utf8'" 2>&1 | head -1 > refused.txt
  find /usr/share/locale -name postgres-18.mo | wc -l > before.txt
  python3 -c 'import struct, itertools; E = [("division by zero", "Division durch Null")]; A = [s.encode() for s in [k for k, v in E] + [v for k, v in E]]; n = len(E); H = 28 + 16 * n; O = [H + s for s in itertools.accumulate([0] + [len(b) + 1 for b in A][:-1])]; open("/var/tmp/xg.mo", "wb").write(struct.pack("<7I", 0x950412de, 0, n, 28, 28 + 8 * n, 0, H) + b"".join(struct.pack("<II", len(b), o) for b, o in zip(A, O)) + b"".join(b + b"\0" for b in A))'
  sudo install -m 644 /var/tmp/xg.mo /usr/share/locale/de/LC_MESSAGES/postgres-18.mo
  psql -c "set lc_messages = 'de_DE.utf8'" -c "select 1/0" 2>&1 | grep "^ERROR" > german.txt
  psql -c "set lc_messages = 'de_DE.utf8'" -c "select * from no_such_table" 2>&1 | grep "^ERROR" > english.txt
  sudo rm -f /usr/share/locale/de/LC_MESSAGES/postgres-18.mo
```

```task
id: xg-the-code-that-did-not-move
title: The text changed and the code did not
goal: |
  Work in `/home/learner/lab/mg-lab/codes`.

  Install the same one-entry German catalog as before, translating `division by zero` to `Division durch Null`.

  Then ask for the same division by zero four ways and record what each one gives you.

  First with psql's verbosity turned up, once in a German session and once in a default one, keeping only the `ERROR` lines, German first. Both should carry the same five characters in front of the text.

  Then inside a PL/pgSQL block in a German session, catch the error with a handler for everything, read `returned_sqlstate` and `message_text` out of the diagnostics, and raise them as a notice joined by a vertical bar.

  Then catch the same error twice more in German sessions, once with a handler named for the condition and once with a handler written as the SQLSTATE, each raising a notice that says which way caught it - condition name first.

  Finally, in a German session, catch it with a handler for everything, read `message_text`, and test whether it starts with the English word; raise a notice saying the text match failed if it does not.

  Write four files:

  - `codes.txt`: two lines, the verbose German error then the verbose English one.
  - `diag.txt`: one line, the notice with the state and the message.
  - `caught.txt`: two lines, the condition-name notice then the SQLSTATE one.
  - `match.txt`: one line, the notice the text test produced.

  Then take the catalog back off the machine, so the next lesson finds it as you did.
folder: /home/learner/lab/mg-lab/codes
setup: |
  mkdir -p /home/learner/lab/mg-lab/codes
  rm -f /home/learner/lab/mg-lab/codes/*.txt
  sudo rm -f /usr/share/locale/de/LC_MESSAGES/postgres-18.mo
hints:
  - 'A backslash command such as the verbosity setting is a psql command rather than SQL, so it cannot go in a -c; pipe a small script into psql instead, and write the backslash twice so printf emits one.'
  - 'The condition name for this error is division_by_zero, and the same handler written the other way is when sqlstate followed by the code in quotes.'
  - 'GET STACKED DIAGNOSTICS assigns into variables you declared, and RAISE NOTICE takes a format string whose percent signs are filled from the arguments after it.'
checks:
  - name: The same code in both languages
    run: cd /home/learner/lab/mg-lab/codes && test -s codes.txt && cat codes.txt
    expect: |
      ERROR:  22012: Division durch Null
      ERROR:  22012: division by zero
  - name: What the handler could see
    run: cd /home/learner/lab/mg-lab/codes && test -s diag.txt && cat diag.txt
    expect: |
      NOTICE:  22012|Division durch Null
  - name: Caught two language-independent ways
    run: cd /home/learner/lab/mg-lab/codes && test -s caught.txt && cat caught.txt
    expect: |
      NOTICE:  caught by condition name
      NOTICE:  caught by sqlstate
  - name: And the way that breaks
    run: cd /home/learner/lab/mg-lab/codes && test -s match.txt && cat match.txt
    expect: |
      NOTICE:  the text match failed
solution: |
  mkdir -p /home/learner/lab/mg-lab/codes
  cd /home/learner/lab/mg-lab/codes
  python3 -c 'import struct, itertools; E = [("division by zero", "Division durch Null")]; A = [s.encode() for s in [k for k, v in E] + [v for k, v in E]]; n = len(E); H = 28 + 16 * n; O = [H + s for s in itertools.accumulate([0] + [len(b) + 1 for b in A][:-1])]; open("/var/tmp/xg.mo", "wb").write(struct.pack("<7I", 0x950412de, 0, n, 28, 28 + 8 * n, 0, H) + b"".join(struct.pack("<II", len(b), o) for b, o in zip(A, O)) + b"".join(b + b"\0" for b in A))'
  sudo install -m 644 /var/tmp/xg.mo /usr/share/locale/de/LC_MESSAGES/postgres-18.mo
  printf 'set lc_messages = %s;\n\\set VERBOSITY verbose\nselect 1/0;\n' "'de_DE.utf8'" | psql 2>&1 | grep "^ERROR" > codes.txt
  printf '\\set VERBOSITY verbose\nselect 1/0;\n' | psql 2>&1 | grep "^ERROR" >> codes.txt
  psql -q -tA -c "set lc_messages = 'de_DE.utf8'" -c "do \$\$ declare s text; m text; begin perform 1/0; exception when others then get stacked diagnostics s = returned_sqlstate, m = message_text; raise notice '%|%', s, m; end \$\$" 2>&1 | head -1 > diag.txt
  psql -q -tA -c "set lc_messages = 'de_DE.utf8'" -c "do \$\$ begin perform 1/0; exception when division_by_zero then raise notice 'caught by condition name'; end \$\$" 2>&1 | head -1 > caught.txt
  psql -q -tA -c "set lc_messages = 'de_DE.utf8'" -c "do \$\$ begin perform 1/0; exception when sqlstate '22012' then raise notice 'caught by sqlstate'; end \$\$" 2>&1 | head -1 >> caught.txt
  psql -q -tA -c "set lc_messages = 'de_DE.utf8'" -c "do \$\$ declare m text; begin perform 1/0; exception when others then get stacked diagnostics m = message_text; if m like 'division%' then raise notice 'matched the english text'; else raise notice 'the text match failed'; end if; end \$\$" 2>&1 | head -1 > match.txt
  sudo rm -f /usr/share/locale/de/LC_MESSAGES/postgres-18.mo
```

```task
id: xg-the-fields-that-are-identifiers
title: The fields that are names, across three engines
goal: |
  Work in `/home/learner/lab/mg-lab/fields`.

  Make a table `xg_t` with an integer primary key and one row in it, then try to insert that row again inside a PL/pgSQL block. Catch everything, read `returned_sqlstate`, `constraint_name` and `table_name` out of the diagnostics, and raise them as one notice joined by vertical bars. None of the three is prose, which is the point.

  Then ask MySQL for a table that does not exist, twice - once with its message language set to `de_DE` and once to `en_US` - keeping the first line each time. The sentence will differ and what comes before the colon will not.

  Finally let SQLite refuse a duplicate primary key in a database file `xg.db`, keeping the one line it prints. It has no message language at all, and the number in brackets at the end is the part a program should read.

  Write four files:

  - `fields.txt`: one line, the notice with the state, the constraint and the table.
  - `mysql_de.txt`: one line, the German refusal.
  - `mysql_en.txt`: one line, the English refusal.
  - `sqlite.txt`: one line, what SQLite said.
folder: /home/learner/lab/mg-lab/fields
setup: |
  mkdir -p /home/learner/lab/mg-lab/fields
  rm -f /home/learner/lab/mg-lab/fields/*.txt /home/learner/lab/mg-lab/fields/xg.db
  psql -q -c "DROP TABLE IF EXISTS xg_t" >/dev/null 2>&1
hints:
  - 'The diagnostic items for a constraint violation include constraint_name, table_name, column_name and schema_name, and all of them are identifiers copied out of the catalogs.'
  - 'The mysql client takes the statements for one session with -e, so a set of lc_messages and the failing select can go in one string separated by a semicolon.'
  - 'The sqlite3 command writes its error to the error stream, so merge it into the output before taking the first line.'
checks:
  - name: Three fields, none of them prose
    run: cd /home/learner/lab/mg-lab/fields && test -s fields.txt && cat fields.txt
    expect: |
      NOTICE:  23505|xg_t_pkey|xg_t
  - name: MySQL in German
    run: cd /home/learner/lab/mg-lab/fields && test -s mysql_de.txt && cat mysql_de.txt
    expect: |
      ERROR 1146 (42S02) at line 1: Tabelle 'learner.no_such_mysql_table' existiert nicht
  - name: MySQL in English, same number
    run: cd /home/learner/lab/mg-lab/fields && test -s mysql_en.txt && cat mysql_en.txt
    expect: |
      ERROR 1146 (42S02) at line 1: Table 'learner.no_such_mysql_table' doesn't exist
  - name: SQLite, English and a result code
    run: cd /home/learner/lab/mg-lab/fields && test -s sqlite.txt && cat sqlite.txt
    expect: |
      Error: stepping, UNIQUE constraint failed: t.id (19)
solution: |
  mkdir -p /home/learner/lab/mg-lab/fields
  cd /home/learner/lab/mg-lab/fields
  psql -q -c "create table xg_t (id int primary key)" -c "insert into xg_t values (1)"
  psql -q -tA -c "do \$\$ declare s text; c text; t text; begin insert into xg_t values (1); exception when others then get stacked diagnostics s = returned_sqlstate, c = constraint_name, t = table_name; raise notice '%|%|%', s, c, t; end \$\$" 2>&1 | head -1 > fields.txt
  mysql learner -e "set lc_messages = 'de_DE'; select * from no_such_mysql_table" 2>&1 | head -1 > mysql_de.txt
  mysql learner -e "set lc_messages = 'en_US'; select * from no_such_mysql_table" 2>&1 | head -1 > mysql_en.txt
  sqlite3 xg.db "create table t (id integer primary key); insert into t values (1); insert into t values (1);" 2>&1 | head -1 > sqlite.txt
```
