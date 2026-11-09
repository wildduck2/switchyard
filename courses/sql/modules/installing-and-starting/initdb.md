---
id: initdb
title: "initdb"
summary: "Create a cluster with initdb, choose its encoding and locale provider and checksums and superuser name, and read back every decision from the control file and the configuration it wrote."
minutes: 50
objectives:
  - "Create a cluster and account for every line initdb prints while it does."
  - "Read the control file and say which of its numbers came from the build and which from the options you passed."
  - "Choose an encoding, a locale and a locale provider, and recognise the one combination initdb refuses."
  - "Set the superuser name, the authentication method, the checksum state, the WAL location and a server parameter at creation time."
  - "Say what the same step looks like in MySQL and in SQLite."
---

Twice already a cluster has appeared without anybody asking for one. In the first lesson of this module the package's maintainer script called `pg_createcluster`, which called this program. In the second lesson the source install created nothing at all until we ran this program by hand, and then there was a second server on port 5433. Both times the real work was done by `initdb`, and this lesson is about nothing else.

What it does is small enough to state in one sentence: it writes the files a server needs in order to start, including the catalogs, which it builds by running a bootstrap script against a server it starts and stops itself. What makes it worth a lesson of its own is that four or five of its decisions cannot be changed afterwards without dumping every database and starting again, and the only time anybody is offered the choice is at the moment they are least likely to be thinking about it.

## The program

```console runnable
$ command -v initdb
/usr/local/bin/initdb
```

```console runnable
$ readlink /usr/local/bin/initdb
/usr/lib/postgresql/18/bin/initdb
```

```console runnable
$ dpkg -S /usr/lib/postgresql/18/bin/initdb
postgresql-18: /usr/lib/postgresql/18/bin/initdb
```

The path in `/usr/local/bin` is a symbolic link this sandbox made, for the reason the first lesson of the module explained: on this packaging the server programs live in a versioned directory that is deliberately not on anybody's PATH, and the real program belongs to the server package. On a plain Ubuntu machine the command above is `/usr/lib/postgresql/18/bin/initdb` written out in full, or `pg_createcluster`, which is the wrapper the packaging prefers you to use.

```console runnable
$ initdb --version
initdb (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
```

```console runnable
$ initdb --help | grep -c .
50
```

Fifty lines of help, which is small for a program with this much consequence. The first five lines are the usage.

```console runnable
$ initdb --help | sed -n '1,5p'
initdb initializes a PostgreSQL database cluster.

Usage:
  initdb [OPTION]... [DATADIR]
```

A data directory is the only argument, and it can come either as a positional argument or as the value of `-D`, which is why you will see both spellings in the wild. Neither is required if `PGDATA` is set in the environment, and leaving it to the environment is a good way to initialise the wrong directory.

```console runnable
$ initdb --help | sed -n '6,24p' | cut -c1-92
Options:
  -A, --auth=METHOD         default authentication method for local connections
      --auth-host=METHOD    default authentication method for local TCP/IP connections
      --auth-local=METHOD   default authentication method for local-socket connections
 [-D, --pgdata=]DATADIR     location for this database cluster
  -E, --encoding=ENCODING   set default encoding for new databases
  -g, --allow-group-access  allow group read/execute on data directory
      --icu-locale=LOCALE   set ICU locale ID for new databases
      --icu-rules=RULES     set additional ICU collation rules for new databases
  -k, --data-checksums      use data page checksums
      --locale=LOCALE       set default locale for new databases
      --lc-collate=, --lc-ctype=, --lc-messages=LOCALE
      --lc-monetary=, --lc-numeric=, --lc-time=LOCALE
                            set default locale in the respective category for
                            new databases (default taken from environment)
      --no-locale           equivalent to --locale=C
      --builtin-locale=LOCALE
                            set builtin locale name for new databases
      --locale-provider={builtin|libc|icu}
```

The main options, and they divide into three subjects. Authentication is three options, because the file initdb writes has separate rules for socket connections and for TCP connections and you can set either or both. Encoding is one. Locale is eight, which tells you how much trouble locales are, and the shape of that group is the subject of its own section below. The remaining four are the ones this lesson spends most of its time on: a group access flag, a checksum flag, a superuser name, and a location for the write ahead log.

```console runnable
$ initdb --help | sed -n '25,44p' | cut -c1-92
                            set default locale provider for new databases
      --no-data-checksums   do not use data page checksums
      --pwfile=FILE         read password for the new superuser from file
  -T, --text-search-config=CFG
                            default text search configuration
  -U, --username=NAME       database superuser name
  -W, --pwprompt            prompt for a password for the new superuser
  -X, --waldir=WALDIR       location for the write-ahead log directory
      --wal-segsize=SIZE    size of WAL segments, in megabytes

Less commonly used options:
  -c, --set NAME=VALUE      override default setting for server parameter
  -d, --debug               generate lots of debugging output
      --discard-caches      set debug_discard_caches=1
  -L DIRECTORY              where to find the input files
  -n, --no-clean            do not clean up after errors
  -N, --no-sync             do not wait for changes to be written safely to disk
      --no-sync-data-files  do not sync files within database directories
      --no-instructions     do not print instructions for next steps
  -s, --show                show internal settings, then exit
```

And the rest, including the three that matter in practice. The password options read a password for the new superuser, either from a file or by asking. The `--set` option writes a server parameter into the configuration file as it creates it. And `-s` shows what the program would use without creating anything, which is the cheapest way to find out whether you are about to do what you think you are about to do.

```console runnable
$ initdb -s -D /home/learner/lab/id-lab/nothing
The files belonging to this database system will be owned by user "learner".
This user must also own the server process.

VERSION=18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
PGDATA=/home/learner/lab/id-lab/nothing
share_path=/usr/share/postgresql/18
PGPATH=/usr/lib/postgresql/18/bin
POSTGRES_SUPERUSERNAME=learner
POSTGRES_BKI=/usr/share/postgresql/18/postgres.bki
POSTGRESQL_CONF_SAMPLE=/usr/share/postgresql/18/postgresql.conf.sample
PG_HBA_SAMPLE=/usr/share/postgresql/18/pg_hba.conf.sample
PG_IDENT_SAMPLE=/usr/share/postgresql/18/pg_ident.conf.sample
```

Nine settings and not one file created. The version is the build, which matters because a cluster can only be read by a server of the same major. `PGDATA` is the directory it would have used. The share path and the program path are where it will read its input from and they are the versioned paths again. The superuser name defaults to the operating system user who is running the program, which here is the learner. And the last three lines are the three sample files it is about to copy, which is the mechanism the first lesson found when it worked out that nothing in `/etc/postgresql` came out of a package.

```console runnable
$ ls /home/learner/lab/id-lab | wc -l
0
```

Nothing. The directory is empty, because `-s` creates nothing at all.

## Creating one

Two options are passed deliberately. The locale and the encoding both default to whatever the environment says, and a later section shows exactly what that costs; saying them out loud makes the result the same on any machine. Everything else is left at its default.

```console runnable
$ initdb -D main --locale=C.UTF-8 --encoding=UTF8
The files belonging to this database system will be owned by user "learner".
This user must also own the server process.

The database cluster will be initialized with locale "C.UTF-8".
The default text search configuration will be set to "english".

Data page checksums are enabled.

creating directory main ... ok
creating subdirectories ... ok
selecting dynamic shared memory implementation ... posix
selecting default "max_connections" ... 100
selecting default "shared_buffers" ... 128MB
selecting default time zone ... Etc/UTC
creating configuration files ... ok
running bootstrap script ... ok
performing post-bootstrap initialization ... ok
syncing data to disk ... ok

initdb: warning: enabling "trust" authentication for local connections
initdb: hint: You can change this by editing pg_hba.conf or using the option -A, or --auth-local and --auth-host, the next time you run initdb.

Success. You can now start the database server using:

    pg_ctl -D main -l logfile start
```

Twenty five lines, and they are worth going through one at a time, because between them they name every decision this lesson is about.

The first two lines are about ownership, and they are a warning rather than a statement: the files will belong to whoever ran the program, and the server process must run as that same user later. This is the rule the packaging implements by doing everything as the `postgres` user, and the reason a cluster you created as yourself cannot be started by the system service.

The locale line is the one we asked for. The text search configuration line is derived from it: initdb looked at the language part of the locale and chose the English dictionary configuration, and if the locale had been German it would have chosen the German one. That is a default for new databases and nothing more; it can be changed per database afterwards, as [[text-search]] shows.

The checksum line says enabled, which is new in version eighteen. On every earlier release this said disabled unless you passed `-k`, so a cluster's checksum state tells you something about which version created it and how much thought went into the command line.

Then ten steps, each with its own line, and four of them are measurements rather than work. Creating the directory and the subdirectories is the directory layout. Selecting the dynamic shared memory implementation means it tried the available mechanisms and kept POSIX. Selecting a default for `max_connections` and then for `shared_buffers` means it actually tried to allocate semaphores and shared memory and worked downwards until it succeeded, which is why those two values are in the file rather than in the code, and why a machine with a tiny kernel limit gets a configuration file with smaller numbers in it. Selecting the time zone means it read the system's time zone and found the matching entry in the server's own time zone database. Then the configuration files are copied from the samples, the bootstrap script builds the catalogs, the post bootstrap initialisation runs the SQL that creates the system views and the information schema, and everything is pushed to disk with `fsync`.

The warning is the single most important line in the output, and it is a warning because initdb cannot know who else can reach this machine. With no authentication option, every local connection is trusted, which means any user on this host can connect as the superuser. The hint names the three ways to change it, and the section on authentication below uses one of them.

And then the instructions, which name the exact command to start what was just created, with the data directory filled in.

```console runnable
$ ls main | paste -sd' ' - | fold -s -w 92
PG_VERSION base global pg_commit_ts pg_dynshmem pg_hba.conf pg_ident.conf pg_logical 
pg_multixact pg_notify pg_replslot pg_serial pg_snapshots pg_stat pg_stat_tmp pg_subtrans 
pg_tblspc pg_twophase pg_wal pg_xact postgresql.auto.conf postgresql.conf
```

```console runnable
$ ls main | wc -l
22
```

Twenty two entries, and the first lesson of this module listed the same twenty two in `/var/lib/postgresql/18/main` without being able to read them, because the packaged directory is mode 700 and owned by `postgres`. This one is ours.

```console runnable
$ cat main/PG_VERSION
18
```

Three bytes, and this is the first thing every program reads. A server built for one major refuses a data directory stamped with another, which is what makes a major upgrade a migration rather than a restart.

```console runnable
$ stat -c '%a %U %G' main
700 learner learner
```

```console runnable
$ du -sh main
39M	main
```

Mode 700, owned by the user who ran the program, and thirty nine megabytes before a single row of your own data exists. The server also refuses to start if the mode is wider than it expects, which is the subject of the group access option later in this lesson.

```console runnable
$ du -sh main/base main/pg_wal main/global
23M	main/base
17M	main/pg_wal
528K	main/global
```

Of those thirty nine megabytes, seventeen are the write ahead log, which at this point is one sixteen megabyte segment and two small directories, and twenty three are the three databases, which are almost entirely catalogs and the indexes on them.

```console runnable
$ ls main/base | paste -sd' ' -
1 4 5
```

```console runnable
$ ls main/base/1 | wc -l
300
```

Three directories, one per database, named by OID rather than by name: one is `template1`, four is `template0` and five is `postgres`, which the next section confirms from inside a running server. Three hundred files in the first of them, every one of them a catalog or an index on a catalog, which is what the bootstrap script spent its time building.

## The control file

One file in that directory is not a table and not a configuration file, and it is the one every program reads before it touches anything else.

```console runnable
$ pg_controldata -D main | grep -c .
51
```

```console runnable
$ pg_controldata -D main | grep -E '^(pg_control version|Catalog version|Database cluster state)'
pg_control version number:            1800
Catalog version number:               202506291
Database cluster state:               shut down
```

Fifty one lines. The first three are identity: the control file format version, the catalog version, and the state the cluster was left in, which says shut down because nothing has started it yet. A server that finds anything other than a clean shutdown state here knows it has to recover.

```console runnable
$ pg_controldata -D main | grep -E 'setting:'
wal_level setting:                    replica
wal_log_hints setting:                off
max_connections setting:              100
max_worker_processes setting:         8
max_wal_senders setting:              10
max_prepared_xacts setting:           0
max_locks_per_xact setting:           64
track_commit_timestamp setting:       off
```

Eight settings copied into the control file, and the reason they are here rather than only in the configuration file is recovery. A standby replaying this cluster's WAL has to know that the primary allowed ten WAL senders and sixty four locks per transaction, because those numbers decide how large some of the structures it must build are. Change one of them on a primary and its standbys may refuse to continue until they are changed there too.

```console runnable
$ pg_controldata -D main | grep -E 'block size|Blocks per segment|Bytes per WAL|alignment|identifiers|columns in an index|TOAST chunk|large-object chunk|Date/time|Float8|checksum version'
Maximum data alignment:               8
Database block size:                  8192
Blocks per segment of large relation: 131072
WAL block size:                       8192
Bytes per WAL segment:                16777216
Maximum length of identifiers:        64
Maximum columns in an index:          32
Maximum size of a TOAST chunk:        1996
Size of a large-object chunk:         2048
Date/time type storage:               64-bit integers
Float8 argument passing:              by value
Data page checksum version:           1
```

And twelve numbers that came from neither the options nor the configuration file, because they came from the build. Every one of them appeared in the last lesson, either in `pg_config.h` or in `pg_config_manual.h`, and they are in the control file so that a binary can refuse a data directory it cannot read correctly. A server compiled with a sixteen kilobyte page cannot open a directory created by one with an eight kilobyte page, and the check that stops it is a comparison between these numbers and its own constants. This is where the two lessons meet: the build decides, the control file records, and the server verifies.

```console runnable
$ pg_controldata -D main | sed -n 's/^Database system identifier: *//p' | tr -d '\n' | wc -c
19
```

One more field, and it is the only number here that is unique to this cluster. Nineteen digits, generated from the creation time and the process, and it is how a standby knows it is replicating the right primary and how `pg_basebackup` knows it is restoring the right cluster. Two clusters created from the same binaries a second apart have different identifiers, which the next section demonstrates.

## What initdb wrote into the configuration

The configuration is the other half of what was created, and it is four files.

```console runnable
$ ls main/*.conf | sed 's|.*/||' | paste -sd' ' -
pg_hba.conf pg_ident.conf postgresql.auto.conf postgresql.conf
```

```console runnable
$ grep -c . main/postgresql.conf
741
```

```console runnable
$ grep -c . /usr/share/postgresql/18/postgresql.conf.sample
741
```

The same number twice, because `initdb` copies the sample and edits values in place rather than writing only the lines it changed. The first lesson of this module found exactly this on the packaged machine and said it was `pg_createcluster` doing it. It was not: it is `initdb`, and the packaging inherits the behaviour.

Which lines did it edit?

```console runnable
$ grep -n '^[a-z]' main/postgresql.conf | cut -c1-80
65:max_connections = 100			# (change requires restart)
132:shared_buffers = 128MB			# min 128kB
155:dynamic_shared_memory_type = posix	# the default is usually the first option
271:max_wal_size = 1GB
272:min_wal_size = 80MB
645:log_timezone = 'Etc/UTC'
687:autovacuum_worker_slots = 16		# autovacuum worker slots to allocate
781:datestyle = 'iso, mdy'
783:timezone = 'Etc/UTC'
797:lc_messages = 'C.UTF-8'			# locale for system error message
799:lc_monetary = 'C.UTF-8'			# locale for monetary formatting
800:lc_numeric = 'C.UTF-8'			# locale for number formatting
801:lc_time = 'C.UTF-8'			# locale for time formatting
807:default_text_search_config = 'pg_catalog.english'
```

Fourteen, with their line numbers, and every one of them is a decision from the run we just watched. Two are the measured values. One is the shared memory mechanism it picked. Two are the WAL size defaults, which are in the sample as commented lines and written out live here. One is the log time zone and one the session time zone, both from the system. One is the autovacuum worker slot count. One is the date style. Four are the locale categories, which is where the locale we passed ends up. And the last is the text search configuration that was chosen from the locale.

Everything else in those seven hundred and forty one lines is a comment, which means every other setting in the server is at its compiled in default and the file is telling you what that default is rather than setting it.

Now compare that with the cluster the packaging made.

```console runnable
$ grep -c '^[a-z]' /etc/postgresql/18/main/postgresql.conf
26
```

```console runnable
$ grep -o '^[a-z_]*' main/postgresql.conf | sort > mine.lst
```

```console runnable
$ grep -o '^[a-z_]*' /etc/postgresql/18/main/postgresql.conf | sort > pkg.lst
```

```console runnable
$ comm -13 mine.lst pkg.lst | paste -sd' ' - | fold -s -w 92
cluster_name data_directory external_pid_file hba_file ident_file include_dir 
log_line_prefix port ssl ssl_cert_file ssl_key_file unix_socket_directories
```

Twelve more lines, and this is the whole of what the Debian packaging adds on top of what `initdb` does. Three are paths that let the configuration live in `/etc` while the data lives in `/var/lib`, which is the arrangement the first lesson took apart. One is the pid file. One is the port, because the packaging allocates a port per cluster rather than leaving every cluster on 5432. One is the socket directory, which the last lesson showed is also the compiled in default on this build. Three are TLS, switched on with the system's self signed certificate. One is the log line prefix. One is the cluster name, which is what makes a process title say which cluster it belongs to. And the last is an include directory, so that your own settings can live in a file of their own.

```console runnable
$ comm -23 mine.lst pkg.lst | paste -sd' ' -
```

And nothing in the other direction. Every setting `initdb` wrote is also in the packaged file, so the packaging only ever added. That is worth knowing because it means a problem that exists on a packaged cluster and not on one of yours is in those twelve lines, not somewhere in the seven hundred.

```console runnable
$ cat main/postgresql.auto.conf
# Do not edit this file manually!
# It will be overwritten by the ALTER SYSTEM command.
```

The second configuration file is two lines of warning and nothing else. This is the file `alter system` writes, it is read after `postgresql.conf` so that it wins, and it is empty on a cluster nobody has configured yet. [[configuration]] is where it earns its place.

```console runnable
$ grep -c . /usr/share/postgresql/18/pg_hba.conf.sample
119
```

```console runnable
$ grep -c . main/pg_hba.conf
122
```

```console runnable
$ grep -E '^(local|host)' main/pg_hba.conf
local   all             all                                     trust
host    all             all             127.0.0.1/32            trust
host    all             all             ::1/128                 trust
local   replication     all                                     trust
host    replication     all             127.0.0.1/32            trust
host    replication     all             ::1/128                 trust
```

The authentication file is a template rather than a copy. The sample has a placeholder token wherever a method belongs, and another where a comment belongs, and `initdb` substitutes all of them, which is why the written file is three non-blank lines longer than the sample: the comment token expands into a four line caution when the method chosen is trust. The six rules at the bottom are the substituted ones, every one of them trust, which is what the warning in the output was about. Trust means the server asks for no credentials at all: it takes the user name the client offers and believes it.

```console runnable
$ sudo grep -E '^(local|host)' /etc/postgresql/18/main/pg_hba.conf
local   all             postgres                                peer
local   all             all                                     peer
host    all             all             127.0.0.1/32            scram-sha-256
host    all             all             ::1/128                 scram-sha-256
local   replication     all                                     peer
host    replication     all             127.0.0.1/32            scram-sha-256
host    replication     all             ::1/128                 scram-sha-256
```

And the packaged cluster, for contrast, where the local rules say peer instead. Peer means the server asks the kernel which user owns the other end of the socket and requires it to match the database user name, which is why the whole course has been able to connect with no password, and why connecting as `postgres` from the learner account needs `sudo`. Nothing in `initdb` chose that. The packaging did, which is the same division of labour as everything else in this module. [[client-authentication]] is the module that goes through all of the methods.

## The superuser

The one name in a new cluster that cannot be left for later is the superuser's, because every object in the cluster is about to be owned by it.

```console runnable
$ initdb -D admin -U dbadmin --locale=C.UTF-8 --encoding=UTF8 > admin.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -E 'owned by user|Success' admin.log
The files belonging to this database system will be owned by user "learner".
Success. You can now start the database server using:
```

The output says the files are owned by the learner, because that is about the operating system. The superuser name is not mentioned anywhere, which is a small trap: the only way to see it is to look inside. So we start the cluster and look.

```console runnable
$ mkdir -p sock
```

```console runnable
$ pg_ctl -D admin -o "-p 5434 -k /home/learner/lab/id-lab/sock" -l admin-srv.log start > start.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -c 'server started' start.log
1
```

The port and the socket directory are both given, and the socket directory is the interesting one. The last lesson showed that this build's compiled in socket directory is `/var/run/postgresql`, which belongs to the `postgres` user, so a server started by the learner cannot create a socket there and dies while starting with a permission error in its log. A directory of our own fixes it, and that is the normal way to run a cluster that is not the system's.

```console runnable
$ psql -h /home/learner/lab/id-lab/sock -p 5434 -tAc "select 1" postgres
psql: error: connection to server on socket "/home/learner/lab/id-lab/sock/.s.PGSQL.5434" failed: FATAL:  role "learner" does not exist
```

The first connection fails, and the message is the lesson. There is no role called `learner` in this cluster, because we named the superuser `dbadmin`, and `psql` defaults to the operating system user name. Trust authentication does not mean every name works; it means every name that exists works without a password.

```console runnable
$ psql -h /home/learner/lab/id-lab/sock -p 5434 -U dbadmin -tAc "select rolname, rolsuper, rolcanlogin from pg_roles where rolsuper" postgres
dbadmin|t|t
```

```console runnable
$ psql -h /home/learner/lab/id-lab/sock -p 5434 -U dbadmin -tAc "select count(*) from pg_roles" postgres
17
```

One superuser, which can log in, and seventeen roles in total. The other sixteen are the predefined roles that every cluster has, the ones whose names begin with `pg_`, and they exist so that you can grant a specific power without granting superuser. [[roles-and-security]] is where they are used.

```console runnable
$ psql -h /home/learner/lab/id-lab/sock -p 5434 -U dbadmin -tAc "select oid, datname, pg_get_userbyid(datdba), pg_encoding_to_char(encoding), datcollate, datlocprovider, datallowconn, datistemplate from pg_database order by oid" postgres
1|template1|dbadmin|UTF8|C.UTF-8|c|t|t
4|template0|dbadmin|UTF8|C.UTF-8|c|f|t
5|postgres|dbadmin|UTF8|C.UTF-8|c|t|f
```

Three databases, and now the OIDs from the directory listing have names. Every one of them is owned by the superuser we named. The encoding and the collation are the ones we passed, in all three. The provider is `c`, meaning libc. And the two interesting columns are the last two: `template0` is the one database that does not accept connections, while `template1` and `template0` are both marked as templates.

```console runnable
$ psql -h /home/learner/lab/id-lab/sock -p 5434 -U dbadmin -tAc "select 1" template0
psql: error: connection to server on socket "/home/learner/lab/id-lab/sock/.s.PGSQL.5434" failed: FATAL:  database "template0" is not currently accepting connections
```

Which is what that column means in practice. `template0` exists to be copied and nothing else: it is the pristine copy of what `initdb` created, so that a database created from it has no trace of anything anybody has done since. `template1` is the one `create database` copies by default, and it accepts connections precisely so that you can put things in it that you want every new database to have. [[databases-and-tablespaces]] uses both.

```console runnable
$ test "$(pg_controldata -D main | sed -n 's/^Database system identifier: *//p')" = "$(pg_controldata -D admin | sed -n 's/^Database system identifier: *//p')" && echo same || echo different
different
```

Two clusters, created seconds apart by the same binaries with almost the same options, and their identifiers differ. There is no way to make two clusters with the same identifier other than copying one, which is exactly what a base backup does and exactly why the identifier is the thing a standby checks.

```console runnable
$ pg_ctl -D admin stop > stop.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -c 'server stopped' stop.log
1
```

And stopped again, politely. We now have two clusters in a lab directory and the packaged one still running on 5432, which is the arrangement the rest of this module lives in.

## Locale and encoding

This is the part of `initdb` that catches people, for two reasons. The defaults come from the environment, which means the same command on two machines produces two different clusters. And the choice cannot be revisited: the encoding of a database is fixed when the database is created, and the cluster wide default is fixed here.

Watch what the environment does when nobody says anything.

```console runnable
$ initdb -D plain > plain.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ sed -n '4,8p' plain.log
The database cluster will be initialized with locale "C".
The default database encoding has accordingly been set to "SQL_ASCII".
The default text search configuration will be set to "english".

Data page checksums are enabled.
```

No options at all, and the result is a cluster with the C locale, because this machine has no `LANG` set and the C locale is what you get when there is nothing to inherit. The encoding then follows from the locale, and the encoding you get from the C locale is SQL_ASCII, which is not an encoding at all so much as the absence of one: it means the server stores whatever bytes you send and compares them as bytes. A cluster like this will accept a mixture of UTF-8 and Latin-1 in the same column and will sort both wrongly, and nothing will complain until somebody runs `upper` on a row with an accent in it. This is the single most common avoidable mistake in a hand made cluster, and the only defence is to pass the two options every time.

The other direction is a combination initdb refuses.

```console runnable
$ initdb -D bad -E LATIN1 --locale=C.UTF-8 > bad.log 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ tail -4 bad.log | fold -s -w 92
The database cluster will be initialized with locale "C.UTF-8".
initdb: error: encoding mismatch
initdb: detail: The encoding you selected (LATIN1) and the encoding that the selected 
locale uses (UTF8) do not match. This would lead to misbehavior in various character string 
processing functions.
initdb: hint: Rerun initdb and either do not specify an encoding explicitly, or choose a 
matching combination.
```

An exit code of one and three lines that say everything. The error is an encoding mismatch, the detail says which two things disagree and why it matters, and the hint offers the two ways out. What makes this check worth having is that the two values do not have to agree in order for the server to start: they have to agree in order for string functions to behave, because the collation routines will be told the bytes are UTF-8 while the server is storing them as Latin-1.

The same encoding with a locale that matches is accepted without comment.

```console runnable
$ initdb -D latin -E LATIN1 --locale=C > latin.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ sed -n '4,7p' latin.log
The database cluster will be initialized with locale "C".
The default text search configuration will be set to "english".

Data page checksums are enabled.
```

Nothing about the encoding in the output at all this time, because an explicit encoding that agrees with the locale is unremarkable. To see what we actually got, start it and ask.

```console runnable
$ mkdir -p sock2
```

```console runnable
$ pg_ctl -D latin -o "-p 5435 -k /home/learner/lab/id-lab/sock2" -l latin-srv.log start > start2.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ psql -h /home/learner/lab/id-lab/sock2 -p 5435 -tAc "select current_setting('server_encoding'), current_setting('client_encoding')" postgres
LATIN1|LATIN1
```

```console runnable
$ psql -h /home/learner/lab/id-lab/sock2 -p 5435 -tAc "select datname, pg_encoding_to_char(encoding), datcollate, datlocprovider from pg_database order by oid" postgres
template1|LATIN1|C|c
template0|LATIN1|C|c
postgres|LATIN1|C|c
```

A Latin-1 cluster, in all three databases, with the C collation. Notice that the client encoding is also Latin-1: `psql` asks the server what the database encoding is and sets its own to match unless told otherwise, which is why the output of a query is readable rather than a mess of bytes. [[localization]] is the module where the consequences of this choice are worked through properly.

```console runnable
$ pg_ctl -D latin stop > stop2.log 2>&1; echo "exit $?"
exit 0
```

There are three answers to the locale question in this release, which is what the eight locale options in the help were about. The default is `libc`, which is what both clusters so far used and which means the server calls the operating system's own collation routines. The other two are newer and each is worth a cluster of its own.

```console runnable
$ initdb -D builtin --locale-provider=builtin --builtin-locale=C.UTF-8 --encoding=UTF8 > builtin.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ sed -n '4,12p' builtin.log
The database cluster will be initialized with this locale configuration:
  locale provider:   builtin
  default collation: C.UTF-8
  LC_COLLATE:  C
  LC_CTYPE:    C
  LC_MESSAGES: C
  LC_MONETARY: C
  LC_NUMERIC:  C
  LC_TIME:     C
```

The builtin provider is the simplest thing in this section. It supports exactly two locales, `C` and `C.UTF-8`, and any other name is refused outright, because it implements them inside the server rather than calling the operating system. The gain is that a cluster using it sorts identically on every machine and every distribution, for ever, because nothing outside Postgres is involved; the cost is that it offers no language aware ordering at all. The output shows the shape that all three providers print in version eighteen: a provider line, a default collation, and the six LC categories, which stay with libc even when the collation provider is something else, because messages and money and number formatting are still the operating system's job.

```console runnable
$ initdb -D icu --locale-provider=icu --icu-locale=de-DE --encoding=UTF8 > icu.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ sed -n '4,13p' icu.log
Using language tag "de-DE" for ICU locale "de-DE".
The database cluster will be initialized with this locale configuration:
  locale provider:   icu
  default collation: de-DE
  LC_COLLATE:  C
  LC_CTYPE:    C
  LC_MESSAGES: C
  LC_MONETARY: C
  LC_NUMERIC:  C
  LC_TIME:     C
```

And ICU, which is the opposite trade. The first line is initdb telling you it has interpreted the locale you gave as a language tag. The default collation is the German one, and the six LC categories are still C, which is the division the previous paragraph described. ICU locales are named differently from libc ones, with a hyphen and no encoding suffix, because they are BCP 47 language tags rather than operating system locale names, and the error we saw in the mismatch hint earlier was pointing at exactly this difference.

```console runnable
$ mkdir -p sock3
```

```console runnable
$ pg_ctl -D icu -o "-p 5436 -k /home/learner/lab/id-lab/sock3" -l icu-srv.log start > start3.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ psql -h /home/learner/lab/id-lab/sock3 -p 5436 -tAc "select datname, datlocprovider, datlocale, datcollate from pg_database order by oid" postgres
template1|i|de-DE|C
template0|i|de-DE|C
postgres|i|de-DE|C
```

Three databases with the ICU provider, the locale recorded as a language tag, and the LC_COLLATE column still C. That is not an inconsistency: with ICU as the provider, the collation used for comparisons is the one in the locale column, and the libc collation is only what the categories outside collation fall back to.

```console runnable
$ psql -h /home/learner/lab/id-lab/sock3 -p 5436 -tAc "select collname, collprovider from pg_collation where collname in ('default', 'unicode', 'ucs_basic') order by 1" postgres
default|d
ucs_basic|b
unicode|i
```

Three collations that exist in every cluster and name the three providers in one query. The one called default is provider `d`, which means defer to the database. The one called `ucs_basic` is provider `b`, the builtin one, and it sorts by code point and is defined by the SQL standard. And the one called unicode is provider `i`, which is ICU with its root locale. A cluster created with libc and a cluster created with ICU both have all three; what differs is what the default resolves to.

```console runnable
$ psql -h /home/learner/lab/id-lab/sock3 -p 5436 -tAc "select 'a' < 'B' as icu_says" postgres
t
```

```console runnable
$ psql -tAc "select 'a' < 'B' as libc_says" postgres
f
```

Which is the difference in one query, run twice against two servers. In the ICU cluster a lower case letter sorts before an upper case letter of the next letter of the alphabet, because that is what a human expects of a dictionary. In the packaged cluster, whose provider is libc with the C.UTF-8 locale, the comparison is between the byte values, and a capital B is sixty six while a small a is ninety seven. Neither answer is wrong. They are two different questions, and the one your cluster answers was decided by the command that created it.

```console runnable
$ pg_ctl -D icu stop > stop3.log 2>&1; echo "exit $?"
exit 0
```

## Checksums

A data page checksum is sixteen bits in the page header, computed when the page is written and verified when it is read. It costs a little CPU on every read and write, and what it buys is finding out that a page came back from the disk wrong instead of trusting it.

```console runnable
$ initdb -D nosum --no-data-checksums --locale=C.UTF-8 --encoding=UTF8 > nosum.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -i 'checksum' nosum.log
Data page checksums are disabled.
```

```console runnable
$ pg_controldata -D nosum | grep -i 'checksum'
Data page checksum version:           0
```

```console runnable
$ pg_controldata -D main | grep -i 'checksum'
Data page checksum version:           1
```

Two clusters, two answers, and the control file is where a program looks. Version zero means no checksums; the only other value in practice is one.

The reason this option is in a lesson about creating clusters rather than a lesson about configuration is that it is not a setting. It is a property of every page in the cluster, so changing it means rewriting every page. There is a program for that, and it only works on a cluster that is stopped.

```console runnable
$ pg_checksums -D nosum --check 2>&1 | tail -1
pg_checksums: error: data checksums are not enabled in cluster
```

```console runnable
$ pg_checksums -D nosum --enable > ck.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ cat ck.log
Checksum operation completed
Files scanned:   950
Blocks scanned:  2884
Files written:  781
Blocks written: 2884
pg_checksums: syncing data directory
pg_checksums: updating control file
Checksums enabled in cluster
```

```console runnable
$ pg_controldata -D nosum | grep -i 'checksum'
Data page checksum version:           1
```

Nine hundred and fifty files scanned, seven hundred and eighty one written, and a cluster that now has checksums. The two counts differ because a file with no pages in it needs nothing written. This took under a second on a fresh cluster of thirty nine megabytes, and on a real one it is however long it takes to read and rewrite every byte of your data with the server down, which is why the sentence to remember is that checksums are free at creation time and expensive later. [[durability-and-recovery]] is where the verification side of this lives.

## Three more decisions you can only make now

```console runnable
$ initdb -D grp -g --locale=C.UTF-8 --encoding=UTF8 > grp.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ stat -c '%a' grp main
750
700
```

Group access, and the whole of what it does is in that one number. Mode 700 means only the owner can look; mode 750 means a second user in the same group can read every file in the data directory without being able to change anything. That is exactly what a backup user needs, and it is the difference between a backup that runs as an unprivileged account and one that runs as the database owner. The server checks the mode when it starts and refuses anything wider than 750, and the flag has to be given at creation time because the whole tree is created with the mode baked in.

```console runnable
$ initdb -D wal -X /home/learner/lab/id-lab/walhere --locale=C.UTF-8 --encoding=UTF8 > wal.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -c 'creating directory /home/learner/lab/id-lab/walhere' wal.log
1
```

```console runnable
$ readlink wal/pg_wal
/home/learner/lab/id-lab/walhere
```

```console runnable
$ ls walhere | paste -sd' ' -
000000010000000000000001 archive_status summaries
```

The write ahead log somewhere else, which is the oldest performance tuning advice in the database world: put the log on a different device from the data, because the log is written sequentially and constantly while the data is written in scattered bursts, and a spindle cannot do both well. What `initdb` actually does is create the directory you named and leave a symbolic link in its place inside the data directory, which is why the directory has to be given as an absolute path and has to be empty. The three things in it are the first segment, the directory that archiving uses, and the directory that WAL summarisation uses.

```console runnable
$ initdb -D seg --wal-segsize=32 --locale=C.UTF-8 --encoding=UTF8 > seg.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ pg_controldata -D seg | grep 'Bytes per WAL segment'
Bytes per WAL segment:                33554432
```

```console runnable
$ ls seg/pg_wal | paste -sd' ' -
000000010000000000000001 archive_status summaries
```

```console runnable
$ du -sh seg/pg_wal main/pg_wal
33M	seg/pg_wal
17M	main/pg_wal
```

And the segment size, which is sixteen megabytes by default and can be any power of two from one to a thousand and twenty four. Thirty two gives a control file that says thirty three million bytes and a first segment of thirty three megabytes, with the same three entries in the directory. Bigger segments mean fewer files and fewer file creations on a busy server; smaller ones mean archiving happens in smaller units and a quiet server does not hold sixteen megabytes hostage waiting to fill a segment. The name of that first file is the same in both clusters, because the name is the timeline and the logical position rather than anything about the size.

```console runnable
$ initdb -D setconf -c max_connections=50 -c shared_buffers=32MB --locale=C.UTF-8 --encoding=UTF8 > setconf.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -n -E '^(max_connections|shared_buffers)' setconf/postgresql.conf | cut -c1-70
65:max_connections = 50			# (change requires restart)
132:shared_buffers = 32MB			# min 128kB
```

```console runnable
$ grep -n -E '^(max_connections|shared_buffers)' main/postgresql.conf | cut -c1-70
65:max_connections = 100			# (change requires restart)
132:shared_buffers = 128MB			# min 128kB
```

Any server parameter at all can be set as the file is written, with one `-c` per setting, and the proof is the same two line numbers in two clusters with different values. This is the option that makes a cluster reproducible from a script: a shell line that creates the cluster with the ten settings your deployment needs is better documentation than a note telling the next person to edit the file. It writes the value where the sample already had the setting, so the file stays in the sample's order and the comments around the line still apply.

## The authentication the warning was about

```console runnable
$ echo labpass > pw
```

```console runnable
$ initdb -D auth -A scram-sha-256 --pwfile=pw --locale=C.UTF-8 --encoding=UTF8 > auth.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -c 'warning' auth.log
0
```

```console runnable
$ grep -E '^(local|host)' auth/pg_hba.conf
local   all             all                                     scram-sha-256
host    all             all             127.0.0.1/32            scram-sha-256
host    all             all             ::1/128                 scram-sha-256
local   replication     all                                     scram-sha-256
host    replication     all             127.0.0.1/32            scram-sha-256
host    replication     all             ::1/128                 scram-sha-256
```

No warning this time, and six rules that ask for a password. Two options did that. The authentication option names the method for every rule initdb writes, and the password file is where the superuser's password came from, which is the only way to set one without a terminal because the password has to be hashed by the time the cluster exists.

```console runnable
$ rm -f pw
```

The file is deleted immediately afterwards, which is the habit worth having: a file containing a password in plain text that survives the install is worse than no password at all, and `initdb` does not delete it for you.

Scram is the right answer for a cluster that anything other than you will connect to. Trust is defensible for a cluster on a laptop that nothing else can reach. Peer, which is what the packaging chose, is better than both for local administration because there is no password to leak, and it is the reason this course has never typed one.

## The option to be careful with

```console runnable
$ initdb -D nosync -N --locale=C.UTF-8 --encoding=UTF8 > nosync.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -i 'sync' nosync.log
creating directory nosync ... ok
Sync to disk skipped.
    pg_ctl -D nosync -l logfile start
```

The last line of the output has changed: where every other run said it was syncing data to disk, this one says the sync was skipped. The option exists because `initdb` is run by test suites thousands of times, where durability is pointless, and it makes the whole thing a good deal faster. On anything you intend to keep it is the wrong option, because a crash in the minutes after creation can leave a cluster that cannot start, and there is a separate flag, the one that syncs only, for the case where you created a cluster that way and then changed your mind.

```console runnable
$ ls */PG_VERSION | wc -l
13
```

Thirteen clusters in one directory, each one a complete and startable PostgreSQL installation, created in a few minutes with no privileges at all. That is the real answer to why this program deserves a lesson: creating a cluster is cheap, so there is no excuse for experimenting on the one that matters.

## The same step in MySQL

MySQL has the same problem and solves it with a flag on the server binary rather than with a separate program.

```console runnable
$ mysql -N -B -e "select @@datadir, @@version"
/var/lib/mysql/	8.4.11-0ubuntu0.26.04.1
```

```console runnable
$ mysqld --initialize-insecure --datadir=/home/learner/lab/id-lab/mydata --log-error=/home/learner/lab/id-lab/my.log > myout.log 2>&1; echo "exit $?"
exit 0
```

The data directory of the server that has been running all course, and then a second one made from scratch. The option is spelled insecure because the other spelling, without the suffix, generates a random password for the root account and writes it to the error log, which is the sensible default and the wrong one for a lesson. This one leaves the root account with no password at all.

```console runnable
$ ls mydata | paste -sd' ' - | fold -s -w 92
#ib_16384_0.dblwr #ib_16384_1.dblwr #innodb_redo #innodb_temp auto.cnf ca-key.pem ca.pem 
client-cert.pem client-key.pem ib_buffer_pool ibdata1 mysql mysql.ibd mysql_upgrade_history 
performance_schema private_key.pem public_key.pem server-cert.pem server-key.pem sys 
undo_001 undo_002
```

```console runnable
$ ls mydata | wc -l
22
```

```console runnable
$ du -sh mydata
122M	mydata
```

Twenty two entries and a hundred and twenty two megabytes, which is three times what `initdb` produced, and the contents explain why. Four of those entries are InnoDB machinery that exists before any data does: two doublewrite files, the redo log directory and the temporary tablespace directory, with two undo tablespaces beside them and the old shared tablespace file. Three are directories that look like databases and are the data dictionary and the two built in schemas. One, with the InnoDB extension, is the data dictionary itself, which in MySQL is stored in InnoDB tables rather than in flat files. And eight are a certificate authority and two key pairs, because the initialisation generates a self signed certificate set so that TLS works out of the box, which is a thing `initdb` does not do and the Debian packaging of Postgres does separately.

```console runnable
$ grep -c 'root@localhost is created with an empty password' my.log
1
```

```console runnable
$ grep -c 'InnoDB initialization has ended' my.log
1
```

Two lines out of the log worth checking for. The first is the warning that corresponds exactly to the trust warning from `initdb`, and it is the reason the insecure spelling exists. The second is the engine saying it finished building its own files. Everything else in that log is timestamps and NUMA warnings from running in a container, which is why the lesson greps rather than prints it.

What MySQL does not offer here is a choice of encoding or collation at initialisation, because its character set is a per column property with a server default that is a setting you can change at any time, so there is no equivalent of the irreversible decision this lesson has been circling. What it does offer, and Postgres does not, is a single binary that both initialises and serves.

## And in SQLite

There is no initialisation step, and that is not a simplification.

```console runnable
$ sqlite3 fresh.db "select 1" > /dev/null; wc -c < fresh.db
0
```

A query against a database file that does not exist creates the file and the file is zero bytes long. There is no header, no page, no schema, and nothing that says which version of the library made it. An empty SQLite database and an absent one are indistinguishable except for the directory entry.

```console runnable
$ sqlite3 fresh.db "create table t (a int)"
```

```console runnable
$ wc -c < fresh.db
8192
```

One table, and now there are two pages. The first is the header page, which holds the format version and the page size and the text encoding and the schema table, and the second is the table's own first page.

```console runnable
$ sqlite3 fresh.db "pragma page_size"
4096
```

```console runnable
$ sqlite3 fresh.db "pragma encoding"
UTF-8
```

```console runnable
$ sqlite3 fresh.db "pragma journal_mode"
delete
```

Four kilobyte pages, UTF-8 text, and a rollback journal. All three are defaults from the compile options the last lesson listed, and the first two of them are now fixed for the life of the file in the same way a cluster's block size and encoding are, which is the point of putting this section here.

```console runnable
$ sqlite3 big.db "pragma page_size = 8192; create table t (a int); pragma page_size"
8192
```

```console runnable
$ wc -c < big.db
16384
```

A different page size, chosen with a pragma before the first table is created, and the file is two pages of the new size. The pragma has to come first: on a database that already has a schema it is accepted, does nothing and reports the old value, which is the most SQLite kind of failure there is.

```console runnable
$ sqlite3 u16.db "pragma encoding = 'UTF-16'; create table t (a int); pragma encoding"
UTF-16le
```

```console runnable
$ sqlite3 u16.db "pragma encoding = 'UTF-8'; pragma encoding"
UTF-16le
```

And the encoding, which behaves the same way and demonstrates the trap more plainly. Asking for UTF-16 before the first table gives a file whose encoding is UTF-16 in little endian form, as the library's own name for it says. Asking for UTF-8 afterwards is accepted, changes nothing, and answers with the encoding the file has. A program that assumes its pragma worked will write UTF-8 bytes into a UTF-16 file for years without an error.

So all three engines have the same distinction in a different costume. Some decisions belong to the build, some to the moment of creation, and some to a configuration file you can edit this afternoon. The ones in the middle are the expensive ones, and for Postgres the program that makes them is this one.

```console runnable
$ du -sh /home/learner/lab/id-lab
645M	/home/learner/lab/id-lab
```

Six hundred and forty five megabytes of experiments, which the sandbox will forget, and the one thing worth keeping is the command line.

## What to remember

`initdb` makes the decisions that are fixed for the life of the cluster, which is why its command line is worth keeping somewhere a person will find it.

`initdb -s` prints the nine settings it would use and creates nothing, which is the cheapest way to find out what the defaults on this machine actually are.

A fresh data directory is twenty two entries and about forty megabytes, of which `base` is one directory per database and `global` holds the control file and the cluster wide catalogs.

`pg_controldata` reads the control file without a running server, and the eight lines with the word setting in them are the decisions you cannot change afterwards.

The system identifier is a nineteen digit number generated per cluster, which is how a backup tool can tell two clusters of the same version apart.

A source install's `postgresql.conf` is the sample file copied whole, so the live lines are the only thing to grep for, and the twelve extra live lines on a packaged machine are the packaging's doing rather than the server's.

`initdb` writes the configuration and both authentication files inside the data directory, and only the packaging moves them to `/etc` and adds a `data_directory` line to point back.

A learner owned cluster cannot use the compiled in socket directory on a packaged machine, so `pg_ctl` needs `-o` with a `-k` of its own or the server dies before it starts.

The encoding and the locale have to agree, so `LATIN1` with a `C.UTF-8` collation is refused at initialisation with an encoding mismatch rather than accepted and regretted later.

There are three locale providers, `libc` takes whatever the system has, `builtin` accepts only `C` and `C.UTF-8` and needs nothing from the system, and `icu` carries its own rules and sorts lowercase before uppercase where the C collation does not.

Checksums are on by default from version eighteen, `--no-data-checksums` turns them off, and `pg_checksums --enable` can put them back only while the server is stopped.

`-g` makes the data directory group readable at mode 750, which is the only width other than 700 the server will start on.

`-X` puts the write ahead log on another filesystem by making `pg_wal` a symbolic link, and `--wal-segsize` fixes the segment size for the life of the cluster.

`-c` writes settings straight into the generated `postgresql.conf`, which is how a cluster is born with the values you want rather than edited afterwards.

`-A scram-sha-256` with `--pwfile` is what removes the trust warning, and `-N` skips the fsync at the end and is for throwaway clusters only.

MySQL does the same job with `mysqld --initialize-insecure`, which also generates a certificate set, and leaves the character set as a setting you can change later.

SQLite creates a zero byte file and fixes its page size and text encoding at the first table, so a `pragma page_size` or `pragma encoding` after that is accepted, does nothing and reports the old value.

```quiz
id: id-q1
question: What does initdb -s do?
options:
  - text: It prints the settings initdb would use, including the locale and the encoding and the block size, and creates no files at all.
    correct: true
  - text: It starts the server in single user mode after creating the cluster, which is what the s stands for.
    why: Single user mode is a postgres option rather than an initdb one. The short form here is for show, and nothing is created.
  - text: It skips the fsync at the end so that the cluster is created faster.
    why: That is -N, spelled --no-sync in long form. The -s flag writes nothing to create.
  - text: It creates the cluster and prints a summary of what it chose afterwards.
    why: Nothing is created. The directory is still empty when the command exits, which is the point of asking.
explain: Reading the defaults before committing to them costs one command and nothing else, and the answer depends on the environment of the shell you are standing in.
```

```quiz
id: id-q2
question: A fresh cluster's base directory holds three subdirectories named 1, 4 and 5. What are they?
options:
  - text: One directory per database, named by the database OID, holding template1 and template0 and postgres.
    correct: true
  - text: One directory per tablespace, with 1 being the default tablespace.
    why: Tablespaces live in pg_tblspc as symbolic links. The directories under base are databases.
  - text: Three generations of the catalog, kept so that a failed upgrade can be rolled back.
    why: Nothing in Postgres keeps generations of the catalog like that. The numbers are OIDs from pg_database.
  - text: The first three segments of the first database's largest table.
    why: Segments are files rather than directories, and they are named after the relation's filenode with a numeric suffix.
explain: Joining a directory name under base to pg_database by OID is the first step in answering which database is using the space, and it works with nothing but a shell when the server will not start.
```

```quiz
id: id-q3
question: Why can pg_controldata answer questions about a cluster that is not running?
options:
  - text: The decisions it reports are written into a fixed size file in the global directory, so the program reads the file directly rather than asking a server.
    correct: true
  - text: It connects over the socket in read only mode, which works even when the server refuses ordinary connections.
    why: There is no such mode, and no socket exists when the server is stopped. The program never connects to anything.
  - text: It reads the postgresql.conf file and reports the settings it finds there.
    why: The block size and the checksum version are not in postgresql.conf and cannot be, because changing them would mean rewriting every page.
  - text: It starts a temporary single user server, reads the catalog and shuts it down again.
    why: It does nothing of the kind, which is exactly why it is the tool you reach for when the server will not start at all.
explain: The control file is the one place the server records what it cannot be talked out of, and reading it without a server is what makes it useful during an incident.
```

```quiz
id: id-q4
question: Why does the postgresql.conf that initdb writes have seven hundred and forty one non blank lines but only fourteen live settings?
options:
  - text: The file is the sample from the share directory copied whole, so every documented setting is present as a commented out line with its default beside it.
    correct: true
  - text: Most of the lines are the comment block at the top explaining the file format.
    why: That block is about twenty lines. The bulk of the file is one commented out line per setting.
  - text: The live settings were counted wrongly because include directives hide the rest in another file.
    why: A source install writes no include directory and the generated file has no include lines, which is one of the differences from a packaged machine.
  - text: initdb writes only the settings that differ from the compiled in defaults and the rest of the file is generated documentation.
    why: The first half is right and the second is not. The commented lines are the shipped sample rather than anything generated at initialisation.
explain: Knowing the file is a copy of the sample is what makes a grep for uncommented lines the fastest way to see what a machine has actually changed.
```

```quiz
id: id-q5
question: initdb refuses a cluster asked for with the LATIN1 encoding and a C.UTF-8 collation. Why?
options:
  - text: A locale implies an encoding, and a collation whose encoding is UTF-8 cannot order strings stored as LATIN1, so the pair is rejected at initialisation rather than accepted and broken later.
    correct: true
  - text: LATIN1 is not a supported server encoding on a machine whose locales are all UTF-8.
    why: LATIN1 is supported and the cluster is created happily when the collation matches, which the lesson does next with the C collation.
  - text: The server only supports UTF-8 for new clusters from version eighteen onwards.
    why: There is no such restriction. Several encodings are still supported and LATIN1 is one of them.
  - text: The C.UTF-8 locale does not exist on this machine, which is what the mismatch message means.
    why: It does exist, and locale -a lists it. The message names the encoding of the locale against the encoding asked for.
explain: Both halves of the decision are permanent, so the program checks that they agree while refusing costs you nothing but a second command line.
```

```quiz
id: id-q6
question: A cluster created with the icu provider answers true to the comparison of the string a against the string B, and the packaged cluster answers false. Why?
options:
  - text: ICU orders letters by its own rules, where case is a weaker difference than the letter itself, while the C collation compares byte values and every uppercase byte is lower.
    correct: true
  - text: The ICU cluster is case insensitive, so the two strings compare equal and the less than test is true by default.
    why: A default ICU collation is case sensitive. It orders a before B because of how it weights case, not by ignoring it.
  - text: The packaged cluster has a broken locale, since any correct collation puts a before B.
    why: The C collation is correct and documented. It is a byte ordering, which is a perfectly valid answer to a different question.
  - text: The difference is the encoding rather than the collation, because one cluster is UTF-8 and the other is not.
    why: Both are UTF-8 here. The encoding decides which bytes are legal and the collation decides their order.
explain: A comparison, an order by and every B-tree index depend on this, which is why the provider is fixed at initialisation and why moving a database between providers means rebuilding its indexes.
```

```quiz
id: id-q7
question: A cluster was created with --no-data-checksums and you want checksums on. What works?
options:
  - text: Stop the server and run pg_checksums --enable, which rewrites every page with its checksum.
    correct: true
  - text: Set data_checksums to on with alter system and reload.
    why: It is a read only setting that reports what the control file says. A reload cannot change what every existing page lacks.
  - text: Run vacuum full on every table, which rewrites the pages and adds the checksums as it goes.
    why: A rewrite writes the pages as the control file says to write them, so with checksums disabled it writes them without checksums.
  - text: Nothing works, since the decision is in the control file and is permanent.
    why: It is in the control file, but this is the one such decision an offline tool can change, and the tool exists for exactly that.
explain: Of the decisions in the control file this is the only one with a supported way back, and the price is that the cluster is down for as long as it takes to rewrite every page.
```

```quiz
id: id-q8
question: Why does pg_ctl need -o with a -k option to start a cluster the learner created on a packaged machine?
options:
  - text: The compiled in socket directory belongs to the postgres user, so the server cannot create its lock file there and dies before it finishes starting.
    correct: true
  - text: The packaged server is already using that directory, so a second cluster needs its own.
    why: Two clusters share one socket directory happily, because the socket name carries the port number. The problem is the directory's ownership.
  - text: pg_ctl always needs -o to pass a port, and -k comes along with it.
    why: A port can also come from the configuration file or the PGPORT variable, and the lesson sets the port that way in places. The socket directory is the part that has no other answer here.
  - text: The socket directory has to be inside the data directory for a cluster you own.
    why: It can be anywhere you can write. The lesson puts it in the data directory because that is a directory the learner certainly owns.
explain: This is the first difference between owning a cluster and being handed one, and the error message names a path rather than a permission problem, which is what makes it worth reading once in advance.
```

```quiz
id: id-q9
question: A program creates a SQLite database, creates its first table, then runs pragma page_size = 8192 and reads the value back as 4096. What happened?
options:
  - text: The page size is fixed when the first page is written, so the pragma was accepted, did nothing, and reported the size the file actually has.
    correct: true
  - text: The pragma failed with an error that the program ignored.
    why: There is no error. The statement succeeds, which is what makes the trap worth knowing about.
  - text: Eight kilobyte pages are not supported and the library silently used the largest it allows.
    why: Eight kilobytes is supported and the lesson creates such a file. The difference is only that the pragma came before the first table.
  - text: The value takes effect at the next connection, so reading it back in the same session shows the old one.
    why: It never takes effect on a file that already has pages. Only vacuum can rewrite an existing file at a new page size.
explain: The pragma has to come before the first table, which is the same shape as initdb's decisions in a library with no initialisation step, and the encoding pragma behaves identically.
```

```task
id: id-make
title: "A cluster of your own"
goal: |
  Create one cluster in a directory you own and then read back four things about it without starting a server. Write four files.

  1. `made.txt` -- one line with two fields, the contents of the cluster's `PG_VERSION` file and the permission bits of the data directory as an octal number.
  2. `ctl.txt` -- one line with three fields from the control file, the database cluster state, the database block size, and the data page checksum version.
  3. `oids.txt` -- one line, the names of the directories under `base`, in the order `ls` gives them, separated by single spaces.
  4. `conf.txt` -- one line with two numbers from the generated `postgresql.conf`, how many non blank lines it has and how many of them are live settings rather than comments.

  Create the cluster with the `C.UTF-8` locale and the `UTF8` encoding so that the answers do not depend on the environment.
folder: /home/learner/lab/id-lab/make
setup: |
  mkdir -p /home/learner/lab/id-lab/make
  rm -rf /home/learner/lab/id-lab/make/mine
  rm -f /home/learner/lab/id-lab/make/made.txt /home/learner/lab/id-lab/make/ctl.txt /home/learner/lab/id-lab/make/oids.txt /home/learner/lab/id-lab/make/conf.txt
hints:
  - 'initdb -D takes a relative path, and the only thing it needs besides the directory is the locale and the encoding.'
  - 'stat -c with a percent a prints the mode as an octal number and nothing else.'
  - 'pg_controldata prints one label per line with the value after a colon, so sed can cut the label away.'
  - 'A live setting in the generated file is a line that starts with a lowercase letter, since every other line is blank or begins with a hash or a space.'
checks:
  - name: version eighteen and a private directory
    run: cd /home/learner/lab/id-lab/make && test -s made.txt && cat made.txt
    expect: |
      18 700
  - name: the three decisions in the control file
    run: cd /home/learner/lab/id-lab/make && test -s ctl.txt && cat ctl.txt
    expect: |
      shut down 8192 1
  - name: three databases by OID
    run: cd /home/learner/lab/id-lab/make && test -s oids.txt && cat oids.txt
    expect: |
      1 4 5
  - name: the sample copied whole
    run: cd /home/learner/lab/id-lab/make && test -s conf.txt && cat conf.txt
    expect: |
      741 14
solution: |
  cd /home/learner/lab/id-lab/make
  rm -f made.txt ctl.txt oids.txt conf.txt
  rm -rf mine
  initdb -D mine --locale=C.UTF-8 --encoding=UTF8 > initdb.log 2>&1
  echo "$(cat mine/PG_VERSION) $(stat -c '%a' mine)" > made.txt
  echo "$(pg_controldata -D mine | sed -n 's/^Database cluster state: *//p') $(pg_controldata -D mine | sed -n 's/^Database block size: *//p') $(pg_controldata -D mine | sed -n 's/^Data page checksum version: *//p')" > ctl.txt
  ls mine/base | paste -sd' ' - > oids.txt
  echo "$(grep -c . mine/postgresql.conf) $(grep -c '^[a-z]' mine/postgresql.conf)" > conf.txt
```

```task
id: id-choices
title: "The decisions you can only make now"
goal: |
  Create four more clusters, each one making a decision the lesson said is fixed afterwards, and prove each one took. Every cluster gets the `C.UTF-8` locale and the `UTF8` encoding. Write four files.

  1. `sum.txt` -- one line with two numbers, the data page checksum version of a cluster created with checksums turned off, and the same number again after you have enabled them with the offline tool.
  2. `wal.txt` -- one line with two fields for a cluster whose write ahead log lives in a directory named `elsewhere` beside it and whose segments are thirty two megabytes, the last component of whatever its `pg_wal` entry points at, and the bytes per WAL segment from its control file.
  3. `set.txt` -- one line with two numbers for a cluster created with `max_connections` set to seventy at initialisation, the value written into its `postgresql.conf` and the max_connections setting from its control file.
  4. `auth.txt` -- one line with two fields for a cluster created with a password file and SCRAM authentication, the method in the last column of the first local all rule of its `pg_hba.conf`, and how many lines of the command's own output contained the word warning.

  Use `labpass` as the password, and remove the password file when you are done with it.
folder: /home/learner/lab/id-lab/choices
setup: |
  mkdir -p /home/learner/lab/id-lab/choices
  rm -rf /home/learner/lab/id-lab/choices/nosum /home/learner/lab/id-lab/choices/wal /home/learner/lab/id-lab/choices/set /home/learner/lab/id-lab/choices/auth /home/learner/lab/id-lab/choices/elsewhere
  rm -f /home/learner/lab/id-lab/choices/sum.txt /home/learner/lab/id-lab/choices/wal.txt /home/learner/lab/id-lab/choices/set.txt /home/learner/lab/id-lab/choices/auth.txt /home/learner/lab/id-lab/choices/pw
hints:
  - 'pg_checksums needs the cluster to be stopped, which a cluster that has never been started certainly is.'
  - 'initdb with -X creates the target directory itself, so there is nothing to make first, and readlink answers what pg_wal became.'
  - 'The -c flag takes one setting per occurrence, spelled exactly as it is in the configuration file.'
  - 'The --pwfile flag takes a file whose first line is the password, and the method goes in with -A.'
checks:
  - name: checksums off and then on
    run: cd /home/learner/lab/id-lab/choices && test -s sum.txt && cat sum.txt
    expect: |
      0 1
  - name: the log somewhere else, in bigger pieces
    run: cd /home/learner/lab/id-lab/choices && test -s wal.txt && cat wal.txt
    expect: |
      elsewhere 33554432
  - name: a setting written at birth
    run: cd /home/learner/lab/id-lab/choices && test -s set.txt && cat set.txt
    expect: |
      70 70
  - name: and no warning to print
    run: cd /home/learner/lab/id-lab/choices && test -s auth.txt && cat auth.txt
    expect: |
      scram-sha-256 0
solution: |
  cd /home/learner/lab/id-lab/choices
  rm -f sum.txt wal.txt set.txt auth.txt pw
  rm -rf nosum wal set auth elsewhere
  initdb -D nosum --no-data-checksums --locale=C.UTF-8 --encoding=UTF8 > nosum.log 2>&1
  BEFORE=$(pg_controldata -D nosum | sed -n 's/^Data page checksum version: *//p')
  pg_checksums -D nosum --enable > ck.log 2>&1
  echo "$BEFORE $(pg_controldata -D nosum | sed -n 's/^Data page checksum version: *//p')" > sum.txt
  initdb -D wal -X /home/learner/lab/id-lab/choices/elsewhere --wal-segsize=32 --locale=C.UTF-8 --encoding=UTF8 > wal.log 2>&1
  echo "$(basename $(readlink wal/pg_wal)) $(pg_controldata -D wal | sed -n 's/^Bytes per WAL segment: *//p')" > wal.txt
  initdb -D set -c max_connections=70 --locale=C.UTF-8 --encoding=UTF8 > set.log 2>&1
  echo "$(sed -n 's/^max_connections = \([0-9]*\).*/\1/p' set/postgresql.conf) $(pg_controldata -D set | sed -n 's/^max_connections setting: *//p')" > set.txt
  echo labpass > pw
  initdb -D auth -A scram-sha-256 --pwfile=pw --locale=C.UTF-8 --encoding=UTF8 > auth.log 2>&1
  rm -f pw
  echo "$(awk '$1 == "local" && $2 == "all" {print $NF; exit}' auth/pg_hba.conf) $(grep -c 'warning' auth.log)" > auth.txt
```

```task
id: id-others
title: "A refusal, the providers, and the other two engines"
goal: |
  Four short readings, one of which is supposed to fail. Write four files.

  1. `mis.txt` -- one line with two numbers for an attempt to create a cluster with the `LATIN1` encoding and the `C.UTF-8` locale, the exit status of the command and how many lines of its output mention an encoding mismatch.
  2. `prov.txt` -- one line, the three locale provider names that `initdb --help` offers, in the order it lists them, separated by single spaces.
  3. `my.txt` -- one line with two fields for a MySQL data directory you initialise yourself in a directory named `mydata` beside your work, how many entries it has and `yes` if the data dictionary file `mysql.ibd` is one of them.
  4. `sq.txt` -- one line with two numbers for a SQLite file created with a sixteen kilobyte page size and one table, the page size it reports and the size of the file in bytes.

  Initialise MySQL with the insecure spelling so that it does not generate a password, and give it a log file of its own in your own directory.
folder: /home/learner/lab/id-lab/others
setup: |
  mkdir -p /home/learner/lab/id-lab/others
  rm -rf /home/learner/lab/id-lab/others/mis /home/learner/lab/id-lab/others/mydata
  rm -f /home/learner/lab/id-lab/others/mis.txt /home/learner/lab/id-lab/others/prov.txt /home/learner/lab/id-lab/others/my.txt /home/learner/lab/id-lab/others/sq.txt /home/learner/lab/id-lab/others/sq.db
hints:
  - 'Capture the exit status into a variable on the line straight after the command, because the next command will replace it.'
  - 'The help text puts the three provider names inside braces, separated by vertical bars.'
  - 'mysqld takes --datadir and --log-error, and both want absolute paths.'
  - 'The page size pragma has to run before the table is created, and both statements fit in one sqlite3 argument separated by a semicolon.'
checks:
  - name: refused, and it says why
    run: cd /home/learner/lab/id-lab/others && test -s mis.txt && cat mis.txt
    expect: |
      1 1
  - name: three providers to choose from
    run: cd /home/learner/lab/id-lab/others && test -s prov.txt && cat prov.txt
    expect: |
      builtin libc icu
  - name: MySQL does the same job
    run: cd /home/learner/lab/id-lab/others && test -s my.txt && cat my.txt
    expect: |
      22 yes
  - name: and SQLite fixes its page size at the first table
    run: cd /home/learner/lab/id-lab/others && test -s sq.txt && cat sq.txt
    expect: |
      16384 32768
solution: |
  cd /home/learner/lab/id-lab/others
  rm -f mis.txt prov.txt my.txt sq.txt sq.db
  rm -rf mis mydata
  initdb -D mis -E LATIN1 --locale=C.UTF-8 > mis.log 2>&1
  RC=$?
  echo "$RC $(grep -c 'encoding mismatch' mis.log)" > mis.txt
  initdb --help | sed -n 's/.*--locale-provider={\(.*\)}.*/\1/p' | tr '|' ' ' > prov.txt
  mysqld --initialize-insecure --datadir=/home/learner/lab/id-lab/others/mydata --log-error=/home/learner/lab/id-lab/others/my.log > myout.log 2>&1
  echo "$(ls mydata | wc -l | tr -d ' ') $(test -f mydata/mysql.ibd && echo yes || echo no)" > my.txt
  sqlite3 sq.db "pragma page_size = 16384; create table t (a int)"
  echo "$(sqlite3 sq.db 'pragma page_size') $(wc -c < sq.db | tr -d ' ')" > sq.txt
```
