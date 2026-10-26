---
id: locales-and-lc-settings
title: "Locales"
summary: "A locale is a named set of cultural rules - how to sort, how to spell a month, where to put the thousands separator, what the currency symbol is - and PostgreSQL takes all of them from the operating system. Four of the six categories are ordinary settings you can change per session, per database or per role. The other two, collate and ctype, are fixed when the database is created and are not settings at all. This lesson reads both kinds, generates a locale that does not exist yet and finds the server still refusing it until it is restarted, changes the number, money and date formats in a session, and builds a second database whose sort order differs from the first one in the same cluster."
minutes: 45
objectives:
  - List the LC categories and say which of them PostgreSQL exposes as settings
  - Find out which locales the operating system has, and generate one that it does not
  - Explain why a newly generated locale is invisible to a running server
  - Change the number, currency and date formats for one session
  - Say why application code must match on SQLSTATE rather than on message text
  - Create a database whose collate and ctype differ from the cluster default
  - Read where a setting's current value came from, and set a default per database
sources:
  - title: "PostgreSQL locale support"
    url: https://www.postgresql.org/docs/18/locale.html
  - title: "PostgreSQL data type formatting functions"
    url: https://www.postgresql.org/docs/18/functions-formatting.html
resources:
  - kind: reference
    title: "PostgreSQL error codes"
    url: https://www.postgresql.org/docs/18/errcodes-appendix.html
  - kind: reference
    title: "MySQL locale support for date and number formatting"
    url: https://dev.mysql.com/doc/refman/8.4/en/locale-support.html
  - kind: reference
    title: "SQLite collating sequences"
    url: https://www.sqlite.org/datatype3.html#collating_sequences
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

A locale is a name for a bundle of cultural conventions. The name `de_DE.utf8` means German as written in Germany, encoded in UTF-8, and behind that name the C library holds tables for how to sort strings, how to classify a character as a letter, how to spell the months, where the thousands separator goes and what the currency symbol is.

PostgreSQL does not implement any of that. It asks the operating system, through the same C library functions any other program uses, which has two consequences that run through this whole module. The first is that a locale has to exist on the machine before the server can name it. The second is that if the C library changes its mind about how to sort - which happens on upgrades - the server's indexes were built under the old answer. That second consequence has a lesson of its own later in this module; this lesson is about the first.

The conventions come in categories, and the C library's names for them all begin with `LC_`. There are six that matter: `LC_COLLATE` for sort order, `LC_CTYPE` for character classification and case, `LC_MESSAGES` for the language of error messages, `LC_MONETARY`, `LC_NUMERIC` and `LC_TIME` for the three formatting jobs. PostgreSQL treats them in two groups, and the split is the first thing to learn.

## Six categories, four settings

Four of the six are ordinary configuration parameters.
```console runnable
$ psql -tA -F '|' -c "select name, setting, context, source from pg_settings where name like 'lc_%' order by name"
lc_messages|C.UTF-8|superuser|configuration file
lc_monetary|C.UTF-8|user|configuration file
lc_numeric|C.UTF-8|user|configuration file
lc_time|C.UTF-8|user|configuration file
```
Four rows, and three columns worth reading. All four are set to `C.UTF-8`, which is what the sandbox's `initdb` found in its environment. All four have source `configuration file`, so they are written down in `postgresql.conf` rather than being compiled-in defaults. And the `context` column splits them: `lc_monetary`, `lc_numeric` and `lc_time` are `user`, meaning any session may change them, while `lc_messages` is `superuser`, because the language of the server's own messages is closer to an administrative decision.

Now ask for one of the other two.
```console runnable
$ psql -c "set lc_collate to 'C'" 2>&1 | head -2
ERROR:  unrecognized configuration parameter "lc_collate"
```
`unrecognized configuration parameter "lc_collate"`. Not "cannot be changed" - unrecognized. In PostgreSQL 18 these two are not parameters at all. They are properties of a database, recorded in the catalog, and the only statement that can set them is `CREATE DATABASE`.
```console runnable
$ psql -tA -F '|' -c "select datname, datcollate, datctype, datlocprovider from pg_database where datname = current_database()"
learner|C.UTF-8|C.UTF-8|c
```
`C.UTF-8` for both, and a locale provider of `c`, meaning the C library. These three columns were decided when this database was created and nothing can change them afterwards - no `SET`, no `ALTER DATABASE`, no superuser. The last section of this lesson creates a second database with different values to show what difference they make.

Before going further, look at the same system from the shell, because the server is only borrowing it.
```console runnable
$ locale
LANG=
LANGUAGE=
LC_CTYPE="POSIX"
LC_NUMERIC="POSIX"
LC_TIME="POSIX"
LC_COLLATE="POSIX"
LC_MONETARY="POSIX"
LC_MESSAGES="POSIX"
LC_PAPER="POSIX"
LC_NAME="POSIX"
LC_ADDRESS="POSIX"
LC_TELEPHONE="POSIX"
LC_MEASUREMENT="POSIX"
LC_IDENTIFICATION="POSIX"
LC_ALL=
```
Every category is `POSIX`, and `LANG`, `LANGUAGE` and `LC_ALL` are all empty. `POSIX` is a synonym for `C`: the minimal locale, defined by the standard, with no cultural conventions at all. The sandbox's shell has no locale set, which is normal for a container and is why nothing in the terminal has been formatting itself in any particular style.

And here is the list of what this machine actually has.
```console runnable
$ locale -a
C
C.utf8
POSIX
```
Three. `C`, its UTF-8 variant, and `POSIX`. That is the whole set, which is also normal for a container - locale data is bulky and base images ship almost none of it. Anything else has to be generated, which is the next section.

## A locale has to exist first

Ask the server for German.
```console runnable
$ psql -c "set lc_time to 'de_DE.utf8'" 2>&1 | head -2
ERROR:  invalid value for parameter "lc_time": "de_DE.utf8"
```
`invalid value for parameter "lc_time": "de_DE.utf8"`. The parameter exists and is settable by any user; the value is the problem. PostgreSQL passed the string to the C library, the C library said it had never heard of it, and the server reported that as an invalid value. This is the error you get for a locale that is not installed, and it is identical to the error you get for a locale name you misspelled - the server cannot tell the two apart.

Generate it. `locale-gen` is Debian's and Ubuntu's front end for compiling locale data, and it needs root because it writes into the system locale archive.
```console runnable
$ sudo locale-gen de_DE.UTF-8
Generating locales (this might take a while)...
  de_DE.UTF-8... done
Generation complete.
```
It compiled the data and said so. Now the list.
```console runnable
$ locale -a
C
C.utf8
POSIX
de_DE.utf8
```
Four entries, and notice the spelling: it was asked for `de_DE.UTF-8` and it produced `de_DE.utf8`. The C library normalizes the codeset part of the name, so the canonical spelling has no hyphen and is lowercase. Both spellings work when you name the locale later, but `locale -a` prints the canonical one, which is the one to use in anything you write down.

Prove the shell can use it, which takes any program that formats a date.
```console runnable
$ LC_ALL=de_DE.utf8 date -d 2026-01-15 '+%A %B'
Donnerstag Januar
```
`Donnerstag Januar`. The locale works. `date` asked the C library for the names of that weekday and month in the locale named by `LC_ALL`, and got German.

So the locale exists and works. Ask the server again.
```console runnable
$ psql -c "set lc_time to 'de_DE.utf8'" 2>&1 | head -2
ERROR:  invalid value for parameter "lc_time": "de_DE.utf8"
```
The same refusal. The locale is on the disk, a program that started two seconds ago can use it, and the database server cannot see it.

This is the part nobody writes down. The C library maps the system locale archive into each process when that process first needs it, and the PostgreSQL server processes have been running since before the archive was rewritten. They are holding the old file. No amount of reloading configuration will help, because the problem is not configuration - it is a file mapping inside a running process.

The fix is a restart.
```console runnable
$ sudo pg_ctlcluster 18 main restart; for i in 1 2 3 4 5; do psql -tA -c "select 1" >/dev/null 2>&1 && break; sleep 1; done; psql -tA -c "select 'up'"
up
```
`up`. The cluster went down and came back, which took under a second on an idle sandbox and is a planned outage on anything real. [[the-server]] has the start, stop and reload commands and the difference between them, and the thing to carry from here is that a reload is not enough for this particular change.

Now ask again.
```console runnable
$ psql -q -tA -c "set lc_time to 'de_DE.utf8'" -c "select 'accepted'" 2>&1 | head -2
accepted
```
`accepted`. The same statement that failed twice now works, and nothing changed but the age of the server process. If you ever find yourself certain that a locale is installed while PostgreSQL insists it is not, this is the first thing to check and the last thing anyone suggests.

## What each category changes

Start with numbers. The `to_char` format string uses `G` for the group separator and `D` for the decimal point, and both of those come from `lc_numeric`.
```console runnable
$ psql -q -tA -c "set lc_numeric to 'de_DE.utf8'" -c "select to_char(1234567.89, '9G999G999D99')"
 1.234.567,89
$ psql -q -tA -c "select to_char(1234567.89, '9G999G999D99')"
 1,234,567.89
```
`1.234.567,89` under the German locale, `1,234,567.89` under `C.UTF-8`. The same number, the same format string, and the two conventions are exact mirrors of each other - which is why a number parsed with the wrong locale can be wrong by a factor of a thousand and look perfectly reasonable.

Money is a separate category, and the format string's `L` is its placeholder.
```console runnable
$ psql -q -tA -F '|' -c "set lc_monetary to 'de_DE.utf8'" -c "select octet_length(to_char(1234.56, 'L9G999D99')), encode(convert_to(to_char(1234.56, 'L9G999D99'), 'UTF8'), 'hex')"
12|e282ac20312c3233342e3536
$ psql -q -tA -F '|' -c "select octet_length(to_char(1234.56, 'L9G999D99')), encode(convert_to(to_char(1234.56, 'L9G999D99'), 'UTF8'), 'hex')"
10|2020312c3233342e3536
```
Twelve bytes against ten, and the hexadecimal says where they went: `e2 82 ac` is the three-byte UTF-8 sequence for the euro sign, followed by `20` for a space and then the digits. Under `C.UTF-8` the currency symbol is empty and the field is two spaces, `20 20`. This lesson prints the bytes rather than the character for the reason the previous one gave, and the bytes are also the more useful form here: a currency symbol that arrives as three bytes and gets stored in a column sized for one character is a real bug.

Look closely at the digits in both outputs: `312c3233342e3536` is `1,234.56`, with a comma and a full stop, in both. The group separator and decimal point did not change, because they are `lc_numeric`'s business and only the symbol is `lc_monetary`'s. Two categories, two settings, and changing the one you did not mean is easy.

Dates are the third, and they need a flag. By default `to_char` spells month and day names in English regardless of locale, and the `TM` prefix - for translate mode - is what asks for the locale's own spelling.
```console runnable
$ psql -q -tA -F '|' -c "set lc_time to 'de_DE.utf8'" -c "select to_char(date '2026-01-15', 'TMMonth'), to_char(date '2026-01-15', 'TMDay')"
Januar|Donnerstag
$ psql -q -tA -F '|' -c "set lc_time to 'de_DE.utf8'" -c "select to_char(date '2026-01-15', 'Month'), to_char(date '2026-01-15', 'Day')"
January  |Thursday
```
`Januar|Donnerstag` with the prefix, `January  |Thursday ` without it. The second result also shows the padding: the bare `Month` and `Day` patterns are blank-padded to nine characters, which is the width of `September` and `Wednesday`, and the `TM` forms are not padded at all. If you have ever wondered where the trailing spaces in a formatted date came from, that is where.

The German spelling of March is a good test of whether you believe the previous lesson.
```console runnable
$ psql -q -tA -F '|' -c "set lc_time to 'de_DE.utf8'" -c "select rtrim(to_char(date '2026-03-15', 'TMMonth')) = 'March', length(rtrim(to_char(date '2026-03-15', 'TMMonth'))), octet_length(rtrim(to_char(date '2026-03-15', 'TMMonth'))), encode(convert_to(rtrim(to_char(date '2026-03-15', 'TMMonth')), 'UTF8'), 'hex')"
f|4|5|4dc3a4727a
```
Four values. It is not `March`. It is four characters. It is five bytes. And the bytes are `4d c3a4 72 7a` - M, the two-byte a-umlaut, r, z. One character of that word is outside ASCII, which is exactly the case that a column sized in bytes, a buffer sized in bytes, or a fixed-width report gets wrong.

The `TM` prefix works in the other direction too, which is less well known.
```console runnable
$ psql -q -tA -c "set lc_time to 'de_DE.utf8'" -c "select to_timestamp('15 Januar 2026', 'DD TMMonth YYYY')" 2>&1 | head -2
2026-01-15 00:00:00+00
```
`2026-01-15`. `to_timestamp` parsed a German month name because the format string asked it to and the session's `lc_time` said which language. That is a genuinely useful way to read a file produced by a system in another country, and [[type-conversion]] has the rest of the format patterns.

## The language of messages, and the code to match on

`lc_messages` is the one with a `superuser` context. Set it and produce an error.
```console runnable
$ psql -q -c "set lc_messages to 'de_DE.utf8'" -c "select nosuchcolumn" 2>&1 | head -2
ERROR:  column "nosuchcolumn" does not exist
LINE 1: select nosuchcolumn
```
The setting was accepted and the message is still in English. Nothing is broken: PostgreSQL's message translations are separate files, compiled from the project's translation catalogs, and this image does not have them.
```console runnable
$ find /usr/share/locale -name 'postgres*.mo' | wc -l
0
```
Zero. The Debian and Ubuntu packaging puts the translations in a separate package which is not installed here and not in the sandbox's mirror, so `lc_messages` has nothing to switch to. On a machine where they are installed, the same session would have produced that error in German.

This is a good moment for the most practically important rule in this lesson. Whatever language the message is in, the error has a code, and the code never changes.
```console runnable
$ psql -q -c "\set VERBOSITY sqlstate" -c "select nosuchcolumn" 2>&1 | head -1
ERROR:  42703
$ psql -q -c "\set VERBOSITY sqlstate" -c "set lc_messages to 'de_DE.utf8'" -c "select nosuchcolumn" 2>&1 | head -1
ERROR:  42703
```
`ERROR:  42703` both times - once under the default and once with `lc_messages` set to German. `\set VERBOSITY sqlstate` makes psql print only the code, and `42703` is `undefined_column`, which is what the condition is called in every language and every version.

The verbose setting shows the code beside the text.
```console runnable
$ psql -q -c "\set VERBOSITY verbose" -c "select nosuchcolumn" 2>&1 | head -4
ERROR:  42703: column "nosuchcolumn" does not exist
LINE 1: select nosuchcolumn
               ^
LOCATION:  errorMissingColumn, parse_relation.c:3854
```
Four lines: the code and the message, the statement, a caret pointing at the offending word, and a `LOCATION` line naming the C function and the line number in the server source that raised it. That last line is for people reading server code and changes between versions, so nothing should ever parse it.

What should be parsed is the code. Every driver exposes it - `SQLSTATE` in JDBC, `pgcode` in Python, `code` in Go - and matching on it is the only way to tell a unique violation from a foreign key violation that works when the server is in another language, or when somebody rewords a message in a minor release. [[from-application-code]] has the driver side.
```console runnable
$ psql -tA -F '|' -c "select name, context from pg_settings where name = 'lc_messages'"
lc_messages|superuser
```
`superuser`, which is the context that stops an ordinary role changing the language of the messages the log file is about to fill up with.

## The two that are not settings

Now the other group. `LC_COLLATE` and `LC_CTYPE` are given to `CREATE DATABASE`, and a database created from `template0` may have whatever values the machine supports.
```console runnable
$ psql -c "CREATE DATABASE lo_de TEMPLATE template0 LC_COLLATE 'de_DE.utf8' LC_CTYPE 'de_DE.utf8' ENCODING 'UTF8'"
CREATE DATABASE
$ psql -tA -F '|' -c "select datname, datcollate, datctype, datlocprovider, datcollversion from pg_database where datname in ('learner', 'lo_de') order by datname"
learner|C.UTF-8|C.UTF-8|c|
lo_de|de_DE.utf8|de_DE.utf8|c|2.43
```
Two rows worth comparing. `learner` has `C.UTF-8` for both and an empty `datcollversion`. `lo_de` has `de_DE.utf8` for both and a `datcollversion` of `2.43`.

That version number is the C library's version, recorded at creation time so that the server can notice if it ever changes. The `C` locales get no version because their sort order is defined by the standard and cannot change. That mechanism is the whole subject of a later lesson in this module, and this is where the number comes from.

Now the difference the setting makes. The same four strings, sorted, in each database.
```console runnable
$ psql -q -tA -c "select string_agg(w, ',' order by w) from (values ('a'), ('B'), ('c'), ('D')) v(w)"
B,D,a,c
$ psql -d lo_de -q -tA -c "select string_agg(w, ',' order by w) from (values ('a'), ('B'), ('c'), ('D')) v(w)"
a,B,c,D
```
`B,D,a,c` against `a,B,c,D`. Under `C.UTF-8` the comparison is by code point, and every uppercase letter is below every lowercase one because that is how ASCII was laid out in 1963. Under the German locale the letters sort as a dictionary would, with case as a tiebreaker.

Neither is wrong. They are different conventions, both are what somebody asked for, and the second is almost always what a person expects when they look at a list on a screen.

Accented letters make the gap wider. Print the hex so the ordering is visible without relying on any font.
```console runnable
$ psql -q -tA -c "select string_agg(encode(convert_to(w, 'UTF8'), 'hex'), ',' order by w) from (values (U&'\00E9' || 'a'), ('eb'), ('ez'), ('fa')) v(w)"
6562,657a,6661,c3a961
$ psql -d lo_de -q -tA -c "select string_agg(encode(convert_to(w, 'UTF8'), 'hex'), ',' order by w) from (values (U&'\00E9' || 'a'), ('eb'), ('ez'), ('fa')) v(w)"
c3a961,6562,657a,6661
```
Under `C.UTF-8`: `6562, 657a, 6661, c3a961` - that is `eb`, `ez`, `fa`, and then the accented e last, because its first byte is above all of them. Under the German locale: `c3a961, 6562, 657a, 6661` - the accented e sorts with the other e's, before `eb`, because the locale knows it is a kind of e.

That is the difference between a sort order and a byte comparison, and it is why a user list sorted in `C` puts every name with an accent in it at the bottom of the page.

`LC_CTYPE` is the other half, and it decides case mapping and character classification.
```console runnable
$ psql -d lo_de -q -tA -F '|' -c "select encode(convert_to(upper(U&'\00E9'), 'UTF8'), 'hex'), U&'\00E9' ~ '[[:alpha:]]', lower('I') = 'i'"
c389|t|t
```
`c389` is the UTF-8 for the capital accented E, so upper-casing worked. The accented letter matches the `[[:alpha:]]` character class, so the regular expression engine knows it is a letter. And `lower('I')` is `i`, which is true here and is famously false in a Turkish locale, where the capital I lower-cases to a dotless one. Case folding is a locale decision, not a property of the alphabet.

The one thing you cannot do is change your mind.
```console runnable
$ psql -c "ALTER DATABASE lo_de SET LC_COLLATE TO 'C'" 2>&1 | head -2
ERROR:  unrecognized configuration parameter "lc_collate"
```
`unrecognized configuration parameter` again, from `ALTER DATABASE` this time. There is no statement that changes a database's collation. The route is to create another database with the values you want and move the data, which for a large database means a dump and a restore and a maintenance window. Choosing this at `CREATE DATABASE` time is therefore a decision worth five minutes of thought - and the reason the column-level and expression-level collations in the next lesson exist.

## Where a setting came from, and where to put it

The four real settings can be defaulted per database, which is how you give one application its own date format without touching anything else.
```console runnable
$ psql -c "ALTER DATABASE lo_de SET lc_time TO 'de_DE.utf8'"
ALTER DATABASE
$ psql -d lo_de -tA -F '|' -c "select setting, source, reset_val from pg_settings where name = 'lc_time'"
de_DE.utf8|database|de_DE.utf8
```
`de_DE.utf8|database|de_DE.utf8`. The `source` column says `database`, which is the whole point of reading it: a value can come from a compiled-in default, `postgresql.conf`, a command line option, a per-database setting, a per-role setting, or a `SET` in this session, and `source` tells you which. The `reset_val` column says what `RESET` would go back to, which here is the database default rather than the file's value.

The per-database settings live in a catalog of their own.
```console runnable
$ psql -tA -F '|' -c "select (select datname from pg_database where oid = setdatabase), setrole, setconfig from pg_db_role_setting"
lo_de|0|{lc_time=de_DE.utf8}
```
One row: the database, a `setrole` of zero meaning it applies to every role, and the setting as a text array. The same table holds per-role settings from `ALTER ROLE ... SET` and per-role-per-database settings from `ALTER ROLE ... IN DATABASE ... SET`, which is a precedence ladder worth knowing exists before you debug one. [[configuration]] has the full order.

A session can still override it.
```console runnable
$ psql -d lo_de -q -tA -c "set lc_time to 'C.UTF-8'" -c "select to_char(date '2026-01-15', 'TMMonth')"
January
```
`January`. The database default said German, the session said `C.UTF-8`, and the session won - which is the order for every `user` context parameter.

In the cluster-wide direction, the setting is a line in a file, and `pg_settings` will tell you which line.
```console runnable
$ psql -tA -F '|' -c "select setting, source, sourcefile is not null as from_a_file, sourceline from pg_settings where name = 'lc_time'"
C.UTF-8|configuration file|t|801
$ sudo grep -n -E "^lc_" /etc/postgresql/18/main/postgresql.conf
797:lc_messages = 'C.UTF-8'			# locale for system error message
799:lc_monetary = 'C.UTF-8'			# locale for monetary formatting
800:lc_numeric = 'C.UTF-8'			# locale for number formatting
801:lc_time = 'C.UTF-8'			# locale for time formatting
```
Line 801 of `postgresql.conf`, and there it is, with its comment. Three of the four are consecutive and `lc_messages` is a few lines above with the other message-related parameters. Editing these and reloading is how you change the cluster default, and unlike `lc_collate` there is nothing special about them - they are ordinary parameters in an ordinary file.

The two that are not parameters are decided one step earlier, by `initdb`, when the cluster is created.
```console runnable
$ /usr/lib/postgresql/18/bin/initdb --help | grep -A 4 -E '^      --lc-collate'
      --lc-collate=, --lc-ctype=, --lc-messages=LOCALE
      --lc-monetary=, --lc-numeric=, --lc-time=LOCALE
                            set default locale in the respective category for
                            new databases (default taken from environment)
      --no-locale           equivalent to --locale=C
```
Six options, one per category, plus `--locale` to set all of them at once and `--no-locale` as a shorthand for `C`. And the parenthetical is the sentence to remember: **default taken from environment**. The locale of a cluster is inherited from the shell that ran `initdb`, which means a cluster built from a cron job, a Dockerfile or a packaging script gets whatever locale that context happened to have - and that is how a production cluster ends up in `C` when everybody believed it was in `en_US`. [[installing-and-starting]] has the rest of `initdb`.

One last thing about the environment, because it is a reasonable thing to try.
```console runnable
$ LC_ALL=de_DE.utf8 psql -tA -c "show lc_time"
C.UTF-8
```
`C.UTF-8`. Setting `LC_ALL` in the client's shell did nothing to the server's setting, because the locale categories are server-side state and psql does not forward them. The client's environment affects the client - its own messages, its own formatting - and nothing else. If you want the server to format differently, set the parameter.

## Other engines

MySQL took a different route: its date and message locales are built into the server rather than borrowed from the operating system.
```console runnable
$ mysql -N -B -e "select @@lc_time_names, @@lc_messages, @@lc_messages_dir"
en_US	en_US	/usr/share/mysql/
```
`en_US` for both, and a directory where the message files live. Change the first one and format a date.
```console runnable
$ mysql -N -B -e "set lc_time_names = 'de_DE'; select date_format('2026-01-15', '%M %W')"
Januar Donnerstag
$ mysql -N -B -e "select date_format('2026-01-15', '%M %W')"
January Thursday
```
`Januar Donnerstag` against `January Thursday`. No locale was generated, no package was installed and the server was not restarted - MySQL compiles the month and day names for about a hundred locales into the binary. That is a real advantage for exactly this job, and the price is that the list is whatever MySQL shipped rather than whatever the machine has.

A name it does not know is refused with a number.
```console runnable
$ mysql -N -B -e "set lc_time_names = 'xx_YY'; select 1" 2>&1 | head -2
ERROR 1649 (HY000) at line 1: Unknown locale: 'xx_YY'
```
`ERROR 1649 (HY000): Unknown locale: 'xx_YY'` - a clearer message than PostgreSQL's `invalid value for parameter`, because MySQL owns the list and can be sure.

The messages are shipped the same way.
```console runnable
$ ls /usr/share/mysql/ | head -6; find /usr/share/mysql -name 'errmsg*' | wc -l
bulgarian
charsets
czech
danish
debian_create_root_user.sql
dictionary.txt
24
```
A directory per language and twenty-four compiled message files, in the server's own data directory rather than in the system locale tree. So `lc_messages` in MySQL works out of the box in twenty-odd languages where PostgreSQL's needs a package - and again, the price is that it is MySQL's list.

Number formatting is a function argument rather than a session setting.
```console runnable
$ mysql -N -B -e "select format(1234567.89, 2), format(1234567.89, 2, 'de_DE')"
1,234,567.89	1.234.567,89
```
`1,234,567.89` and `1.234.567,89` from one statement. Passing the locale per call is arguably the better design, since a report formatting numbers for two audiences does not have to change session state between rows.

SQLite has none of this.
```console runnable
$ cd /home/learner/lab && rm -f lo.db && sqlite3 lo.db "select strftime('%Y-%m-%d %w', '2026-01-15'), date('2026-01-15')"
2026-01-15 4|2026-01-15
```
`2026-01-15 4` - a numeric weekday and an ISO date, which is all SQLite's date functions offer. There are no month names in any language, because there is no locale concept to hold them. A program using SQLite formats its own dates.

Sorting is the one place it does have a choice, and the choice is small.
```console runnable
$ cd /home/learner/lab && sqlite3 lo.db "pragma collation_list"
0|decimal
1|uint
2|RTRIM
3|NOCASE
4|BINARY
```
Five collations, three of which are real: `BINARY`, which compares bytes; `NOCASE`, which folds the twenty-six ASCII letters and nothing else; and `RTRIM`, which ignores trailing spaces. `decimal` and `uint` are extension collations loaded by this build of the shell. There is no locale-aware collation at all unless the application registers one through the C API.
```console runnable
$ cd /home/learner/lab && sqlite3 lo.db "select group_concat(w) from (select 'a' as w union all select 'B' union all select 'c' union all select 'D' order by w)"
B,D,a,c
$ cd /home/learner/lab && sqlite3 lo.db "select group_concat(w) from (select 'a' as w union all select 'B' union all select 'c' union all select 'D' order by w collate nocase)"
a,B,c,D
```
`B,D,a,c` under the default and `a,B,c,D` with `COLLATE NOCASE`, which is the same pair of orderings the two PostgreSQL databases produced. The difference is that `NOCASE` reaches exactly as far as ASCII: an accented letter is not folded, not sorted as a letter, and not case-insensitive, because the rule is twenty-six characters long. For an English-only application that is often enough, and knowing where the line is drawn is the point.
```console runnable
$ psql -q -c "ALTER DATABASE lo_de RESET lc_time" && psql -q -c "DROP DATABASE lo_de" && echo dropped
dropped
```
Tidied up. The generated locale stays on the machine, which is harmless, and the server is still running under the restart from the middle of this lesson.

```quiz
id: lo-four-settings
question: "Of the six LC categories, how many does PostgreSQL 18 expose as configuration parameters you can read in pg_settings?"
options:
  - text: Four - messages, monetary, numeric and time
    correct: true
  - text: All six
    correct: false
  - text: Two - collate and ctype
    correct: false
  - text: None, because all of them are fixed when the cluster is created
    correct: false
explain: "Only lc_messages, lc_monetary, lc_numeric and lc_time are parameters. Collate and ctype are properties of a database, stored in pg_database as datcollate and datctype, and there is no parameter of either name."
```

```quiz
id: lo-collate-refusal
question: "What does SET lc_collate TO 'C' report, and what does the wording tell you?"
options:
  - text: unrecognized configuration parameter, which means there is no such parameter at any level
    correct: true
  - text: parameter cannot be changed, which means it exists but is read-only
    correct: false
  - text: permission denied, which means a superuser could do it
    correct: false
  - text: It succeeds for the current session only
    correct: false
explain: "The distinction matters. A parameter that exists but is fixed reports that it cannot be changed, as server_encoding does. An unrecognized parameter is not in the table at all, which is the case for lc_collate, and no privilege or syntax will change that."
```

```quiz
id: lo-needs-a-restart
question: "locale-gen has just created de_DE.utf8, locale -a lists it, and date formats with it correctly - but the server still refuses it as an invalid value. What fixes it?"
options:
  - text: Restarting the cluster, because the running processes are holding the old locale archive
    correct: true
  - text: Reloading the configuration with pg_ctlcluster reload
    correct: false
  - text: Granting the role permission to use the locale
    correct: false
  - text: Setting LANG in the server's environment and reconnecting
    correct: false
  - text: Nothing - the locale name has to be spelled de_DE.UTF-8 for the server
    correct: false
explain: "The C library maps the system locale archive into a process the first time it needs it, and locale-gen rewrote that file underneath the already running postmaster. A reload rereads postgresql.conf, which is not the problem. Only new processes see the new archive, so the cluster has to be restarted."
```

```quiz
id: lo-tm-prefix
question: "What is the difference between to_char(d, 'Month') and to_char(d, 'TMMonth')?"
options:
  - text: TM gives the locale's own spelling and no padding; the bare form gives English blank-padded to nine characters
    correct: true
  - text: TM gives uppercase and the bare form gives mixed case
    correct: false
  - text: They are identical unless lc_time is set
    correct: false
  - text: TM abbreviates the month to three letters
    correct: false
explain: "TM stands for translate mode and is what asks the C library for the locale's names. The bare patterns are deliberately locale-independent and are padded to the width of the longest English name, which is nine characters for September and Wednesday."
```

```quiz
id: lo-separator-source
question: "In to_char(1234.56, 'L9G999D99'), which setting decides the G and the D?"
options:
  - text: lc_numeric - lc_monetary only supplies the L
    correct: true
  - text: lc_monetary, because the format string contains a currency symbol
    correct: false
  - text: lc_time, which owns all the formatting patterns
    correct: false
  - text: Both, and whichever was set last wins
    correct: false
explain: "The categories do not overlap. Setting lc_monetary to a German locale changes the currency symbol to a euro sign and leaves the group separator a comma and the decimal point a full stop, because those come from lc_numeric. Changing the one you did not mean to is an easy mistake and the output looks plausible either way."
```

```quiz
id: lo-sqlstate
question: "Why should application code match on SQLSTATE rather than on the text of an error message?"
options:
  - text: The code is fixed for a condition, while the text varies with lc_messages and is reworded between releases
    correct: true
  - text: The text is not sent to the client unless VERBOSITY is verbose
    correct: false
  - text: SQLSTATE is faster for the driver to compare
    correct: false
  - text: The text is only in English, so matching on it is unreliable in other countries
    correct: false
explain: "42703 is undefined_column in every language and every version. The message for it is translated when the translations are installed and has been reworded in minor releases, so code that greps it breaks for reasons that have nothing to do with the code."
```

```quiz
id: lo-initdb-environment
question: "A cluster is created by a packaging script that runs initdb with no locale options and an empty environment. What collation does it get?"
options:
  - text: C, taken from the empty environment, whatever the machine's interactive shells use
    correct: true
  - text: The machine's default locale from /etc/default/locale
    correct: false
  - text: en_US.UTF-8, which is initdb's built-in default
    correct: false
  - text: initdb refuses to run without a locale
    correct: false
explain: "initdb's help says the default is taken from the environment, and a cron job, a Dockerfile or a packaging script usually has no LANG or LC_ALL at all. That is the common route to a production cluster sorting by byte value while everybody believed it was sorting by dictionary order, and the only cure is a new database and a dump and restore."
```

```quiz
id: lo-source-column
question: "pg_settings.source for lc_time reads database. What does that tell you?"
options:
  - text: The value came from ALTER DATABASE ... SET, and is recorded in pg_db_role_setting
    correct: true
  - text: The value came from the database's datctype column
    correct: false
  - text: The value was set by a SET statement in this session
    correct: false
  - text: The value is the compiled-in default for this database's encoding
    correct: false
explain: "The source column names the level a value arrived from - default, configuration file, command line, database, user, or session. Reading it is the fastest way to answer why a setting is not what postgresql.conf says, and pg_db_role_setting is the table holding the database and role level entries."
```

```quiz
id: lo-client-environment
question: "A script sets LC_ALL to de_DE.utf8 in psql's environment and asks the server to show lc_time. What does it print?"
options:
  - text: The server's value, unchanged, because psql does not forward locale categories
    correct: true
  - text: de_DE.utf8, because psql passes its environment to the backend
    correct: false
  - text: An error, because the locale is not installed on the server
    correct: false
  - text: The server's value, but formatting in that session uses the client's locale
    correct: false
explain: "Locale categories are server-side state. The client's environment affects the client - the language of psql's own messages and its own formatting - and nothing the server does. If you want the server to format differently, set the parameter, in the session or as a database default."
```

```mistakes
- mistake: Trying to change a database's collation with SET or ALTER DATABASE.
  fix: There is no parameter called lc_collate. The values in datcollate and datctype are fixed at CREATE DATABASE and the only route to different ones is a new database and a dump and restore. Decide them when you create the database.
- mistake: Reloading the configuration after generating a locale, and concluding the locale is broken.
  fix: A reload rereads postgresql.conf. The problem is that the running processes hold the old system locale archive, so only a restart helps. Check this before suspecting the locale name, the packaging or the server.
- mistake: Treating locale -a as proof that the server can use a locale.
  fix: locale -a reports what the archive holds now; the server reports what its processes mapped when they started. The two disagree exactly between a locale-gen and the next restart, which is the window most of this confusion lives in.
- mistake: Matching on error message text to tell one failure from another.
  fix: Match on SQLSTATE. The text depends on lc_messages, on whether translations are installed, and on whether anybody reworded it in a minor release. The code for a condition never changes.
- mistake: Expecting lc_messages to translate anything without the translation files installed.
  fix: Setting it to an installed locale always succeeds, because the value only has to be a valid locale. The messages stay in English until the server's compiled translation files are on the machine, which on Debian and Ubuntu is a separate package.
- mistake: Formatting a date and wondering why the month is still in English.
  fix: The bare Month, Day, MON and DY patterns are locale-independent by design. The TM prefix is what asks for the locale's spelling, in to_char and in to_timestamp alike.
- mistake: Being surprised by trailing spaces in a formatted date.
  fix: The bare Month and Day patterns are blank-padded to nine characters, the width of September and Wednesday. The TM forms are not padded. Wrap the call in rtrim if the padding is not wanted.
- mistake: Setting lc_monetary and expecting the thousands separator to change.
  fix: lc_monetary supplies only the currency symbol that the L pattern prints. The group separator and the decimal point come from lc_numeric, in a monetary format string as much as in any other.
- mistake: Setting LC_ALL in the shell before psql and expecting the server to format differently.
  fix: The client's environment is the client's business. Locale categories are server state, changed with SET for a session, ALTER DATABASE SET for a database, or postgresql.conf for the cluster.
- mistake: Letting a packaging script or a container build decide the cluster's locale.
  fix: initdb takes its default from the environment, and build contexts usually have none, which silently produces a C cluster. Pass --locale or the individual --lc- options explicitly, and read datcollate back afterwards.
```

## Practice

```task
id: xl-a-locale-the-server-cannot-see
title: A locale that exists and still is not there
goal: |
  Work in `/home/learner/lab/lo-lab/newlocale`. The setup has rebuilt the system locale archive with nothing in it but `C.UTF-8`, and restarted the cluster, so the machine has three locales and the server knows about three locales.

  Generate the Spanish locale `es_ES.UTF-8` with `locale-gen`, and record that the machine now lists it under its canonical name. Then, before restarting anything, ask the server to set `lc_time` to it and keep the first line of the answer.

  Restart the cluster, wait for it to answer, and then do the two things the locale was generated for - spell a date's month and weekday in Spanish, and format a number with Spanish separators.

  Write four files:

  - `listed.txt`: one line, the number of lines in `locale -a` that are exactly the canonical name of the new locale.
  - `still.txt`: one line, what the server said about `lc_time` after the locale existed but before the restart.
  - `after.txt`: one line, `month|weekday` for 15 January 2026 in Spanish.
  - `num.txt`: one line, 1234567.89 through the format `9G999G999D99`, with the surrounding spaces trimmed off.
folder: /home/learner/lab/lo-lab/newlocale
setup: |
  mkdir -p /home/learner/lab/lo-lab/newlocale
  rm -f /home/learner/lab/lo-lab/newlocale/*.txt
  sudo rm -f /usr/lib/locale/locale-archive
  sudo locale-gen --purge C.UTF-8 >/dev/null 2>&1
  sudo pg_ctlcluster 18 main restart >/dev/null 2>&1
  for i in 1 2 3 4 5; do psql -tA -c "select 1" >/dev/null 2>&1 && break; sleep 1; done
hints:
  - 'locale-gen normalizes the codeset part of the name, so the name you ask for and the name locale -a prints are spelled differently.'
  - 'grep -c with an anchored pattern counts matching lines, and the count is what the check wants rather than the name.'
  - 'The month and weekday names need the TM prefix on the Month and Day patterns, and the number needs lc_numeric rather than lc_time.'
checks:
  - name: The new locale is listed under its canonical name
    run: cd /home/learner/lab/lo-lab/newlocale && test -s listed.txt && cat listed.txt
    expect: |
      1
  - name: The server still refuses it before the restart
    run: cd /home/learner/lab/lo-lab/newlocale && test -s still.txt && cat still.txt
    expect: |
      ERROR:  invalid value for parameter "lc_time": "es_ES.utf8"
  - name: Month and weekday in Spanish after the restart
    run: cd /home/learner/lab/lo-lab/newlocale && test -s after.txt && cat after.txt
    expect: |
      Enero|Jueves
  - name: Spanish number separators
    run: cd /home/learner/lab/lo-lab/newlocale && test -s num.txt && cat num.txt
    expect: |
      1.234.567,89
solution: |
  cd /home/learner/lab/lo-lab/newlocale
  sudo locale-gen es_ES.UTF-8
  locale -a | grep -c '^es_ES.utf8$' > listed.txt
  psql -c "set lc_time to 'es_ES.utf8'" 2>&1 | head -1 > still.txt
  sudo pg_ctlcluster 18 main restart
  for i in 1 2 3 4 5; do psql -tA -c "select 1" >/dev/null 2>&1 && break; sleep 1; done
  psql -q -tA -F '|' -c "set lc_time to 'es_ES.utf8'" -c "select to_char(date '2026-01-15', 'TMMonth'), to_char(date '2026-01-15', 'TMDay')" > after.txt
  psql -q -tA -c "set lc_numeric to 'es_ES.utf8'" -c "select trim(to_char(1234567.89, '9G999G999D99'))" > num.txt
  cat listed.txt still.txt after.txt num.txt
```

```task
id: xl-where-the-value-came-from
title: Four levels, and the column that names them
goal: |
  Work in `/home/learner/lab/lo-lab/source`. The setup has made sure `es_ES.utf8` exists and the cluster has been restarted since, so the locale is usable.

  Give the `learner` database a default `lc_time` of `es_ES.utf8`, and then read three things out of `pg_settings` for that parameter in a fresh session - the value, where it came from, and what a RESET would go back to. Read the per-database setting out of the catalog that holds it, for this database only, as the role number and the setting array.

  Then show that a session still wins: in one session, set `lc_time` back to `C.UTF-8` and spell January.

  Finally take the database default away again and read the value, the source and the line number of the file it now comes from.

  Write four files:

  - `src.txt`: one line, `setting|source|reset_val`.
  - `role.txt`: one line, `setrole|setconfig` for this database.
  - `sess.txt`: one line, the month name the overriding session produced.
  - `reset.txt`: one line, `setting|source|sourceline` after the database default is gone.
folder: /home/learner/lab/lo-lab/source
setup: |
  mkdir -p /home/learner/lab/lo-lab/source
  rm -f /home/learner/lab/lo-lab/source/*.txt
  sudo locale-gen es_ES.UTF-8 >/dev/null 2>&1
  sudo pg_ctlcluster 18 main restart >/dev/null 2>&1
  for i in 1 2 3 4 5; do psql -tA -c "select 1" >/dev/null 2>&1 && break; sleep 1; done
  psql -q -c "ALTER DATABASE learner RESET lc_time" >/dev/null 2>&1
hints:
  - 'A database default takes effect for sessions that start after it is set, so run the read in a separate psql call from the ALTER.'
  - 'pg_db_role_setting stores the database by oid in setdatabase, so the lookup needs a subquery against pg_database.'
  - 'The last file is read after ALTER DATABASE ... RESET, and the source should no longer say database.'
checks:
  - name: The setting, its source and its reset value
    run: cd /home/learner/lab/lo-lab/source && test -s src.txt && cat src.txt
    expect: |
      es_ES.utf8|database|es_ES.utf8
  - name: The per-database entry in the catalog
    run: cd /home/learner/lab/lo-lab/source && test -s role.txt && cat role.txt
    expect: |
      0|{lc_time=es_ES.utf8}
  - name: A session overrides the database default
    run: cd /home/learner/lab/lo-lab/source && test -s sess.txt && cat sess.txt
    expect: |
      January
  - name: Back to the configuration file, with its line number
    run: cd /home/learner/lab/lo-lab/source && test -s reset.txt && cat reset.txt
    expect: |
      C.UTF-8|configuration file|801
solution: |
  cd /home/learner/lab/lo-lab/source
  psql -q -c "ALTER DATABASE learner SET lc_time TO 'es_ES.utf8'"
  psql -tA -F '|' -c "select setting, source, reset_val from pg_settings where name = 'lc_time'" > src.txt
  psql -tA -F '|' -c "select setrole, setconfig from pg_db_role_setting where setdatabase = (select oid from pg_database where datname = 'learner')" > role.txt
  psql -q -tA -c "set lc_time to 'C.UTF-8'" -c "select to_char(date '2026-01-15', 'TMMonth')" > sess.txt
  psql -q -c "ALTER DATABASE learner RESET lc_time"
  psql -tA -F '|' -c "select setting, source, sourceline from pg_settings where name = 'lc_time'" > reset.txt
  cat src.txt role.txt sess.txt reset.txt
```

```task
id: xl-two-sort-orders-in-one-cluster
title: Two sort orders in one cluster
goal: |
  Work in `/home/learner/lab/lo-lab/twosorts`. The setup has made sure `es_ES.utf8` exists, the cluster has been restarted since, and any database called `lo_es` has been removed.

  Create a database called `lo_es` from `template0`, with both `LC_COLLATE` and `LC_CTYPE` set to `es_ES.utf8` and the encoding UTF8. Read its collation, its locale provider, and whether the server recorded a collation version for it - as a boolean rather than the version itself, because the version is whatever this machine's C library happens to be.

  Then sort the same four strings `a`, `B`, `c`, `D` into one comma separated value twice - once in the `learner` database and once in the new one.

  Finally try to change the new database's collation to `C` with ALTER DATABASE, and keep the first line of the answer.

  Write four files:

  - `db.txt`: one line, `datcollate|datlocprovider|has_version`.
  - `here.txt`: one line, the four strings sorted in the `learner` database.
  - `there.txt`: one line, the four strings sorted in `lo_es`.
  - `refused.txt`: one line, what ALTER DATABASE said.
folder: /home/learner/lab/lo-lab/twosorts
setup: |
  mkdir -p /home/learner/lab/lo-lab/twosorts
  rm -f /home/learner/lab/lo-lab/twosorts/*.txt
  sudo locale-gen es_ES.UTF-8 >/dev/null 2>&1
  sudo pg_ctlcluster 18 main restart >/dev/null 2>&1
  for i in 1 2 3 4 5; do psql -tA -c "select 1" >/dev/null 2>&1 && break; sleep 1; done
  psql -q -c "DROP DATABASE IF EXISTS lo_es" >/dev/null 2>&1
hints:
  - 'A database with a locale the template does not have must be created from template0, which makes no assumptions.'
  - 'string_agg with an order by inside it sorts under the collation of the database the query runs in.'
  - 'datcollversion is text and is empty for the C locales, so the boolean wants both an is not null and a comparison against the empty string.'
checks:
  - name: The new database reports its locale and a version
    run: cd /home/learner/lab/lo-lab/twosorts && test -s db.txt && cat db.txt
    expect: |
      es_ES.utf8|c|t
  - name: Byte order in the original database
    run: cd /home/learner/lab/lo-lab/twosorts && test -s here.txt && cat here.txt
    expect: |
      B,D,a,c
  - name: Dictionary order in the new one
    run: cd /home/learner/lab/lo-lab/twosorts && test -s there.txt && cat there.txt
    expect: |
      a,B,c,D
  - name: The collation cannot be changed afterwards
    run: cd /home/learner/lab/lo-lab/twosorts && test -s refused.txt && cat refused.txt
    expect: |
      ERROR:  unrecognized configuration parameter "lc_collate"
solution: |
  cd /home/learner/lab/lo-lab/twosorts
  psql -c "CREATE DATABASE lo_es TEMPLATE template0 LC_COLLATE 'es_ES.utf8' LC_CTYPE 'es_ES.utf8' ENCODING 'UTF8'"
  psql -tA -F '|' -c "select datcollate, datlocprovider, datcollversion is not null and datcollversion <> '' from pg_database where datname = 'lo_es'" > db.txt
  psql -q -tA -c "select string_agg(w, ',' order by w) from (values ('a'), ('B'), ('c'), ('D')) v(w)" > here.txt
  psql -d lo_es -q -tA -c "select string_agg(w, ',' order by w) from (values ('a'), ('B'), ('c'), ('D')) v(w)" > there.txt
  psql -c "ALTER DATABASE lo_es SET LC_COLLATE TO 'C'" 2>&1 | head -1 > refused.txt
  cat db.txt here.txt there.txt refused.txt
```
