---
id: upgrades
title: "Upgrades"
summary: "What a major version number means on disk, why the new binaries refuse the old files, pg_upgrade in its three transfer modes, the distribution's wrapper around it, the logical replication path and what it does not carry, and the same question in MySQL and SQLite."
minutes: 60
objectives:
  - "Tell a minor upgrade from a major one by looking at the data directory, and say what each one costs."
  - "Run pg_upgrade end to end between two majors, read its checks, and verify what arrived."
  - "Choose between copy, link and swap, and say what each one does to the old cluster."
  - "Upgrade a packaged cluster with pg_upgradecluster, and say what it does that you would otherwise do by hand."
  - "Move a database to a new major with logical replication, and name the two things it does not bring."
---

Every other lesson in this module has been about one server. This one is about two, because an upgrade is the one operation where the old and the new software have to exist on the same machine at the same time, and almost everything that goes wrong goes wrong in the gap between them.

The work splits in two before it starts. A minor upgrade is a different build of the same major version, it reads and writes the same files, and it is a package change and a restart. A major upgrade is a different on-disk catalogue, the new binaries will not touch the old files at all, and something has to convert them. The whole of the planning is deciding which of three conversions to use and what each one costs in downtime.

This machine runs 18. To have an old cluster to upgrade we install 17 beside it, which is the mirror image of the real job, where you install the new major beside the old one. Everything else is the same. The work happens in `/home/learner/lab/ug`, and the cluster that the rest of the course uses is never touched. Getting data out and back in with the dump programs is [[backup-and-restore]]; what logical replication is for the rest of the time is [[replication]].

```console runnable
$ cd /home/learner/lab/ug
```

## Two numbers, and only one of them matters

```console runnable
$ psql -tAc "select version()"
PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1) on aarch64-unknown-linux-gnu, compiled by gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0, 64-bit
```

```console runnable
$ psql -tAc "show server_version_num"
180006
```

The long string is for people. The number is for programs, and it is the one to compare in a script, because it sorts correctly and has no distribution noise in it. It packs the major and the minor into one integer.

```console runnable
$ psql -tAc "select current_setting('server_version_num')::int / 10000 as major, current_setting('server_version_num')::int % 100 as minor"
18|6
```

Eighteen point six. The major is 18, the minor is 6, and those two halves behave so differently that it is worth being able to say which is which from the number alone. Everything the server writes on disk is decided by the major. The minor is a bug-fix build of the same code.

The data directory says the same thing in one byte-sized file.

```console runnable
$ sudo cat /var/lib/postgresql/18/main/PG_VERSION
18
```

That is the first thing the server reads when it starts, and if it does not match the binary, the server stops. The real compatibility test is a longer number inside the control file.

```console runnable
$ sudo -u postgres pg_controldata -D /var/lib/postgresql/18/main | head -4
pg_control version number:            1800
Catalog version number:               202506291
Database system identifier:           7700537586630301333
Database cluster state:               in production
```

The catalogue version is a date stamp that the developers bump whenever the layout of the system tables changes, which during a development cycle happens many times. It is what makes two servers compatible or not. Two builds of 18.x share it, which is why a minor upgrade can swap the binaries under a cluster and leave the files alone. Nothing of 17 shares it with anything of 18.

## A minor upgrade is a package and a restart

```console runnable
$ apt-cache policy postgresql-18 | sed -n '1,3p'
postgresql-18:
  Installed: 18.6-0ubuntu0.26.04.1
  Candidate: 18.6-0ubuntu0.26.04.1
```

```console runnable
$ apt-get install -s --only-upgrade postgresql-18 2>&1 | tail -1
0 upgraded, 0 newly installed, 0 to remove and 0 not upgraded.
```

Nothing to do on this machine, but the shape of the job is worth naming because it is so much smaller than people expect. Install the new package, restart the server, done. The data directory is not touched, there is no dump, no conversion, no second copy of the data and no window where the database is unavailable beyond the restart itself.

Two cautions, both from the release notes rather than from the tooling. A minor release occasionally fixes a bug in an index build, in which case the notes tell you to reindex afterwards, and the server will not tell you. And the restart is a restart: every connection is dropped. That is the whole risk register for a minor upgrade, and it is why the project's advice is to take them promptly.

## Putting the other major on the machine

Ubuntu ships one major per release. Anything else comes from the PostgreSQL project's own repository, which the `postgresql-common` package already carries a signing key for, so adding it is one file.

```console runnable
$ printf 'Types: deb\nURIs: https://apt.postgresql.org/pub/repos/apt\nSuites: resolute-pgdg\nComponents: main\nSigned-By: /usr/share/postgresql-common/pgdg/apt.postgresql.org.asc\n' | sudo tee /etc/apt/sources.list.d/pgdg.sources
Types: deb
URIs: https://apt.postgresql.org/pub/repos/apt
Suites: resolute-pgdg
Components: main
Signed-By: /usr/share/postgresql-common/pgdg/apt.postgresql.org.asc
```

The repository holds builds of every supported major for this distribution, including a build of 18 that is newer than Ubuntu's, so adding it without a pin would schedule an upgrade of the server we are standing on. One more file prevents that.

```console runnable
$ printf 'Package: *\nPin: origin apt.postgresql.org\nPin-Priority: 100\n' | sudo tee /etc/apt/preferences.d/no-pgdg
Package: *
Pin: origin apt.postgresql.org
Pin-Priority: 100
```

A priority of 100 is low enough that `apt` will never prefer those packages over something already installed, while still allowing a package that is not installed at all to be fetched by name. That is exactly the arrangement wanted here.

```console runnable
$ sudo apt-get update -qq > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ apt-cache policy postgresql-17 | sed -n '1,4p'
postgresql-17:
  Installed: (none)
  Candidate: 17.11-1.pgdg26.04+2
  Version table:
```

```console runnable
$ sudo apt-get install -y -q postgresql-17 > apt.log 2>&1; echo "exit $?"
exit 0
```

The output is a page of download progress that is different on every machine, so it is in a file. What matters is what it left behind.

```console runnable
$ ls /usr/lib/postgresql
17
18
```

```console runnable
$ pg_lsclusters
Ver Cluster Port Status Owner    Data directory              Log file
18  main    5432 online postgres /var/lib/postgresql/18/main /var/log/postgresql/postgresql-18-main.log
```

Two majors of binaries, and still one cluster. That surprises people who have installed Postgres from packages before, because installing the package usually creates a cluster. The reason it did not is in the shared function the maintainer script calls.

```console runnable
$ sed -n '86,92p' /usr/share/postgresql-common/maintscripts-functions

    # Skip if any other cluster already exists
    [ "$(ls /etc/postgresql/*/*/postgresql.conf 2>/dev/null)" ] && return 0

    # Skip if this isn't the newest major installed (assumes other packages are
    # unpacked first before this one is configured)
    [ "$(ls -v /usr/lib/postgresql/*/bin/postgres | tail -n1)" = "/usr/lib/postgresql/$VERSION/bin/postgres" ] || return 0
```

Four conditions make it skip, and two of them are true here: a cluster already exists, and 17 is not the newest major installed. So an older major installed beside a working one gives you its programs and nothing running, which is precisely what you want when the reason for installing it is an upgrade.

## Two clusters, by hand

The packaged layout has opinions, and they get in the way of seeing what `pg_upgrade` actually does, so the first run is on two clusters made by hand in the lab directory, in the upstream layout: configuration inside the data directory, nothing in `/etc`, everything owned by us.

```console runnable
$ /usr/lib/postgresql/17/bin/initdb -D old -U learner --locale=C --encoding=UTF8 > initdb17.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -E "initialized with locale|checksums" initdb17.log
The database cluster will be initialized with locale "C".
Data page checksums are disabled.
```

```console runnable
$ /usr/lib/postgresql/18/bin/initdb -D new -U learner --locale=C --encoding=UTF8 > initdb18.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -E "initialized with locale|checksums" initdb18.log
The database cluster will be initialized with locale "C".
Data page checksums are enabled.
```

Read those two pairs carefully, because the second line is the difference that stops the first attempt below. The locale is the same in both, because we asked for it. Checksums are not, because 18 is the release that turned them on by default and 17 is not. Two clusters created by the same command a year apart therefore disagree about the page format.

```console runnable
$ /usr/lib/postgresql/17/bin/pg_ctl -D old -o "-p 5541 -k /home/learner/lab/ug" -l old.log start 2>&1 | tail -1
server started
```

```console runnable
$ /usr/lib/postgresql/17/bin/psql -h /home/learner/lab/ug -p 5541 -d postgres -q -c "create table orders (id bigserial primary key, customer text, amount numeric(10,2))" -c "insert into orders (customer, amount) select 'cust' || (g % 900), (g % 7000) / 100.0 from generate_series(1, 50000) g" -c "create index orders_customer_idx on orders (customer)" -c "create extension hstore" -c "analyze orders"; echo "exit $?"
exit 0
```

```console runnable
$ /usr/lib/postgresql/17/bin/psql -h /home/learner/lab/ug -p 5541 -d postgres -tAc "select count(*) from orders"
50000
```

Fifty thousand rows, an index, an extension and an `ANALYZE`, so that there is something to carry across and something to lose.

```console runnable
$ /usr/lib/postgresql/17/bin/psql -h /home/learner/lab/ug -p 5541 -d postgres -tAc "select reltuples::bigint, relpages from pg_class where relname = 'orders'"
50000|319
```

```console runnable
$ /usr/lib/postgresql/17/bin/psql -h /home/learner/lab/ug -p 5541 -d postgres -tAc "select attname, round(n_distinct::numeric, 2) from pg_stats where tablename = 'orders' order by attname"
amount|-0.14
customer|900.00
id|-1.00
```

Those two readings are the ones to remember. The planner's idea of the table is 50000 rows in 319 pages, and the per-column statistics say the customer column has 900 distinct values and the id column is unique. Whether they survive the upgrade used to be the single biggest operational surprise in this whole procedure.

```console runnable
$ /usr/lib/postgresql/17/bin/pg_ctl -D old stop 2>&1 | tail -1
server stopped
```
## The first thing pg_upgrade refuses

`pg_upgrade` has a mode that changes nothing and reports what it would object to. Run it first, always, and run it on a copy of production weeks before the window rather than during it.

```console runnable
$ /usr/lib/postgresql/18/bin/pg_upgrade --check -b /usr/lib/postgresql/17/bin -B /usr/lib/postgresql/18/bin -d old -D new > chk1.log 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ cat chk1.log
Performing Consistency Checks
-----------------------------
Checking cluster versions                                     ok

old cluster does not use data checksums but the new one does
Failure, exiting
```

Three lines of output and an exit status of 1. The versions are fine; the page format is not. This is the one new obstacle in upgrading to 18 and it will meet everybody: the old cluster was created by a version whose `initdb` left checksums off, the new one by a version whose `initdb` turns them on, and `pg_upgrade` will not mix the two because the pages it is about to move do not carry the checksum the new cluster promises.

There are two ways out and they are not equivalent. Create the new cluster with `--no-data-checksums` and the upgrade goes ahead with the old format, which is what the distribution's wrapper does further down. Or turn checksums on in the old cluster first, while it is shut down, and keep them.

```console runnable
$ /usr/lib/postgresql/17/bin/pg_checksums --enable -D old
Checksum operation completed
Files scanned:   955
Blocks scanned:  3352
Files written:  787
Blocks written: 3349
pg_checksums: syncing data directory
pg_checksums: updating control file
Checksums enabled in cluster
```

```console runnable
$ /usr/lib/postgresql/17/bin/pg_controldata -D old | grep -i checksum
Data page checksum version:           1
```

```console runnable
$ /usr/lib/postgresql/18/bin/pg_controldata -D new | grep -i checksum
Data page checksum version:           1
```

That is the honest option and the one to plan for, because it is also the only chance you will get to enable checksums without a dump and restore. Note what it cost: every page of the cluster was read, checksummed and written back. Here that is three and a half thousand pages and no time at all. On a terabyte it is a terabyte of reads and writes, offline, before the upgrade has started, and it is the one step of this whole lesson that scales with the size of the data in a way nothing else does.

```console runnable
$ /usr/lib/postgresql/18/bin/pg_upgrade --check -b /usr/lib/postgresql/17/bin -B /usr/lib/postgresql/18/bin -d old -D new > chk2.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ cat chk2.log
Performing Consistency Checks
-----------------------------
Checking cluster versions                                     ok
Checking database connection settings                         ok
Checking database user is the install user                    ok
Checking for prepared transactions                            ok
Checking for contrib/isn with bigint-passing mismatch         ok
Checking for valid logical replication slots                  ok
Checking for subscription state                               ok
Checking data type usage                                      ok
Checking for objects affected by Unicode update               ok
Checking for not-null constraint inconsistencies              ok
Checking for presence of required libraries                   ok
Checking database user is the install user                    ok
Checking for prepared transactions                            ok
Checking for new cluster tablespace directories               ok

*Clusters are compatible*
```

Fourteen checks and a sentence. Read the list once, because each line is a class of upgrade failure somebody else has already had: a prepared transaction nobody committed, a logical replication slot that cannot be carried over, a data type whose on-disk form changed, an extension whose library is not installed for the new major. Finding any of them now costs nothing. Finding them in the window costs the window.

The check for data type usage is the one that fails most often. It covers the `reg*` types that store a system object's numeric identifier, and those identifiers are not preserved across an upgrade, so a table with a `regproc` column stops the run cold with a file listing the offending columns. Dropping the column or changing it to text is the fix, and it is a schema change, which is not a thing to be doing at three in the morning.

## The upgrade itself

The command is the same one with the check flag taken off.

```console runnable
$ /usr/lib/postgresql/18/bin/pg_upgrade -b /usr/lib/postgresql/17/bin -B /usr/lib/postgresql/18/bin -d old -D new > u1.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ sed -n '1,18p' u1.log
Performing Consistency Checks
-----------------------------
Checking cluster versions                                     ok
Checking database connection settings                         ok
Checking database user is the install user                    ok
Checking for prepared transactions                            ok
Checking for contrib/isn with bigint-passing mismatch         ok
Checking for valid logical replication slots                  ok
Checking for subscription state                               ok
Checking data type usage                                      ok
Checking for objects affected by Unicode update               ok
Checking for not-null constraint inconsistencies              ok
Creating dump of global objects                               ok
Creating dump of database schemas                             ok
Checking for presence of required libraries                   ok
Checking database user is the install user                    ok
Checking for prepared transactions                            ok
Checking for new cluster tablespace directories               ok
```

The checks run again, with two new lines in the middle: this time it dumps the global objects and the schemas of every database, because that dump is how the new cluster gets its catalogue. Only the definitions go through the dump. Not one row of data does.

```console runnable
$ sed -n '/Performing Upgrade/,/Checking for extension updates/p' u1.log
Performing Upgrade
------------------
Setting locale and encoding for new cluster                   ok
Analyzing all rows in the new cluster                         ok
Freezing all rows in the new cluster                          ok
Deleting files from new pg_xact                               ok
Copying old pg_xact to new server                             ok
Setting oldest XID for new cluster                            ok
Setting next transaction ID and epoch for new cluster         ok
Deleting files from new pg_multixact/offsets                  ok
Copying old pg_multixact/offsets to new server                ok
Deleting files from new pg_multixact/members                  ok
Copying old pg_multixact/members to new server                ok
Setting next multixact ID and offset for new cluster          ok
Resetting WAL archives                                        ok
Setting the default char signedness for new cluster           ok
Setting frozenxid and minmxid counters in new cluster         ok
Restoring global objects in the new cluster                   ok
Restoring database schemas in the new cluster                 ok
Copying user relation files                                   ok
Setting next OID for new cluster                              ok
Sync data directory to disk                                   ok
Creating script to delete old cluster                         ok
Checking for extension updates                                ok
```

That is the whole procedure, and it is worth reading as a list of decisions rather than a progress bar. It freezes every row it writes into the new catalogue, copies the commit log and the multixact state across so that transaction identifiers keep their meaning, resets the write-ahead log, sets the character signedness of the new cluster to match the platform the old one came from, restores the schemas, and then, in one line, copies the files that hold the data. Everything above that line is bookkeeping measured in kilobytes. The line itself is the entire cost of the operation.

```console runnable
$ tail -7 u1.log
----------------
Some statistics are not transferred by pg_upgrade.
Once you start the new server, consider running these two commands:
    /usr/lib/postgresql/18/bin/vacuumdb --all --analyze-in-stages --missing-stats-only
    /usr/lib/postgresql/18/bin/vacuumdb --all --analyze-only
Running this script will delete the old cluster's data files:
    ./delete_old_cluster.sh
```

```console runnable
$ cat delete_old_cluster.sh
#!/bin/sh

rm -rf 'old'
```

```console runnable
$ du -sh old new
59M	old
44M	new
```

Two directories, both complete, and the new one holding the same table as the old. That is copy mode: the old cluster is untouched and still startable, which is the safety net. If the new cluster turns out to be wrong, you start the old one and you have lost nothing but the time. The price is that you need room for both at once and you pay for a copy of every byte.

## What came across

```console runnable
$ /usr/lib/postgresql/18/bin/pg_ctl -D new -o "-p 5542 -k /home/learner/lab/ug" -l new.log start 2>&1 | tail -1
server started
```

```console runnable
$ /usr/lib/postgresql/18/bin/psql -h /home/learner/lab/ug -p 5542 -d postgres -tAc "select version()" | cut -c 1-24
PostgreSQL 18.6 (Ubuntu 
```

```console runnable
$ /usr/lib/postgresql/18/bin/psql -h /home/learner/lab/ug -p 5542 -d postgres -tAc "select count(*) from orders"
50000
```

```console runnable
$ /usr/lib/postgresql/18/bin/psql -h /home/learner/lab/ug -p 5542 -d postgres -tAc "select last_value from orders_id_seq"
50000
```

The rows are there and so is the sequence, which is a thing to check by hand after any upgrade path that is not this one.

```console runnable
$ /usr/lib/postgresql/18/bin/psql -h /home/learner/lab/ug -p 5542 -d postgres -tAc "select extname, extversion from pg_extension order by 1"
hstore|1.8
plpgsql|1.0
```

The extension came across at the version it had. `pg_upgrade` does not update extensions, it moves them, and the last step of its run was a check for extensions whose new major ships a newer version. If there had been any, it would have written a script of `ALTER EXTENSION ... UPDATE` statements for you to run. That is a separate decision from the upgrade and it belongs to [[extensions]].

```console runnable
$ /usr/lib/postgresql/18/bin/psql -h /home/learner/lab/ug -p 5542 -d postgres -tAc "select reltuples::bigint, relpages from pg_class where relname = 'orders'"
50000|319
```

```console runnable
$ /usr/lib/postgresql/18/bin/psql -h /home/learner/lab/ug -p 5542 -d postgres -tAc "select attname, round(n_distinct::numeric, 2) from pg_stats where tablename = 'orders' order by attname"
amount|-0.14
customer|900.00
id|-1.00
```

Identical to the readings taken before the upgrade, down to the sampled estimate. This is new. Until 18, `pg_upgrade` carried no statistics at all, so the new cluster started with no idea what was in any table and the first hour after an upgrade was a planner picking sequential scans over everything until somebody ran `ANALYZE` across the whole database. The advice at the end of the run is now about the few statistics that still do not transfer rather than about all of them, which is why it says to analyze what is missing. Run it anyway, in stages, as the output suggests.

```console runnable
$ /usr/lib/postgresql/18/bin/psql -h /home/learner/lab/ug -p 5542 -d postgres -tAc "select name, setting from pg_settings where name in ('data_checksums', 'server_version')"
data_checksums|on
server_version|18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
```

```console runnable
$ /usr/lib/postgresql/18/bin/pg_ctl -D new stop 2>&1 | tail -1
server stopped
```

The new cluster reports checksums on, which it inherited from the old one after `pg_checksums` enabled them there.

## Link mode, and what it costs you

Copying is simple and slow. The alternative is to not copy at all.

```console runnable
$ /usr/lib/postgresql/17/bin/initdb -D old2 -U learner --locale=C --encoding=UTF8 -k > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ /usr/lib/postgresql/18/bin/initdb -D new2 -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ /usr/lib/postgresql/17/bin/pg_ctl -D old2 -o "-p 5543 -k /home/learner/lab/ug" -l old2.log start 2>&1 | tail -1
server started
```

```console runnable
$ /usr/lib/postgresql/17/bin/psql -h /home/learner/lab/ug -p 5543 -d postgres -q -c "create table t as select g id, 'row ' || g v from generate_series(1, 1000) g"; echo "exit $?"
exit 0
```

```console runnable
$ /usr/lib/postgresql/17/bin/pg_ctl -D old2 stop 2>&1 | tail -1
server stopped
```

```console runnable
$ /usr/lib/postgresql/18/bin/pg_upgrade --link -b /usr/lib/postgresql/17/bin -B /usr/lib/postgresql/18/bin -d old2 -D new2 > u2.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -E "Linking|link" u2.log
Because "link" mode was used, the old cluster cannot be safely
Linking user relation files                                   ok
```

One word in the output changed, from copying to linking.

```console runnable
$ /usr/lib/postgresql/18/bin/pg_ctl -D new2 -o "-p 5544 -k /home/learner/lab/ug" -l new2.log start 2>&1 | tail -1
server started
```

```console runnable
$ /usr/lib/postgresql/18/bin/psql -h /home/learner/lab/ug -p 5544 -d postgres -tAc "select count(*) from t"
1000
```

```console runnable
$ /usr/lib/postgresql/18/bin/psql -h /home/learner/lab/ug -p 5544 -d postgres -tAc "select pg_relation_filepath('t')"
base/5/16384
```

```console runnable
$ stat -c '%h %n' new2/base/5/16384
2 new2/base/5/16384
```

A link count of 2. The file in the new cluster and the file in the old cluster are not two files.

```console runnable
$ test "$(stat -c %i new2/base/5/16384)" = "$(stat -c %i old2/base/5/16384)" && echo the same file
the same file
```

```console runnable
$ find old2 -inum $(stat -c %i new2/base/5/16384)
old2/base/5/16384
```

One inode, two names, no bytes moved. That is why link mode finishes in about the same time on a terabyte as it does on this toy: the work is one directory walk and a `link` call per relation file, and neither depends on how much data is in them. For a database measured in hundreds of gigabytes this is the difference between a maintenance window of hours and one of minutes, and it is the reason most large upgrades use it.

What it costs is the safety net, and the cost is total.

```console runnable
$ /usr/lib/postgresql/18/bin/pg_ctl -D new2 stop 2>&1 | tail -1
server stopped
```

```console runnable
$ /usr/lib/postgresql/17/bin/pg_ctl -D old2 -o "-p 5543 -k /home/learner/lab/ug" -l old2b.log start 2>&1 | tail -2
pg_ctl: could not start server
Examine the log output.
```

```console runnable
$ tail -3 old2b.log
postgres: could not find the database system
Expected to find it in the directory "/home/learner/lab/ug/old2",
but could not open file "/home/learner/lab/ug/old2/global/pg_control": No such file or directory
```

The old cluster is gone. Not damaged, not risky to start, gone: `pg_upgrade` deletes its control file at the end of a link-mode run precisely so that nobody can start it, because two servers writing through the same inodes would destroy both. If the new cluster is wrong, the fallback is the backup, which is why the rule for link mode is that you take one first and you know it restores.

## Swap mode, which is new

Eighteen added a third way, for the case where the old cluster is not wanted afterwards and the filesystem does not support cheap clones.

```console runnable
$ /usr/lib/postgresql/17/bin/initdb -D old3 -U learner --locale=C --encoding=UTF8 -k > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ /usr/lib/postgresql/18/bin/initdb -D new3 -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ /usr/lib/postgresql/17/bin/pg_ctl -D old3 -o "-p 5545 -k /home/learner/lab/ug" -l old3.log start 2>&1 | tail -1
server started
```

```console runnable
$ /usr/lib/postgresql/17/bin/psql -h /home/learner/lab/ug -p 5545 -d postgres -q -c "create table t as select g id from generate_series(1, 1000) g"; echo "exit $?"
exit 0
```

```console runnable
$ /usr/lib/postgresql/17/bin/pg_ctl -D old3 stop 2>&1 | tail -1
server stopped
```

```console runnable
$ /usr/lib/postgresql/18/bin/pg_upgrade --swap -b /usr/lib/postgresql/17/bin -B /usr/lib/postgresql/18/bin -d old3 -D new3 > u3.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ grep -E "Swapping|swap" u3.log
Because "swap" mode was used, the old cluster can no longer be
Swapping data directories                                     ok
```

```console runnable
$ cat old3/PG_VERSION new3/PG_VERSION
17
18
```

```console runnable
$ ls old3/base
4
moved_for_upgrade
```

```console runnable
$ ls old3/base/moved_for_upgrade
1
1_old_catalogs
5
5_old_catalogs
```

Instead of copying files or linking them, it moved the directories. The old data directory still has its version file and one database nobody ever connected to, and everything else has been moved aside into a directory whose name says exactly that, with a copy of each database's old catalogue beside it. The data is now under the new cluster. It is the fastest of the three and the least recoverable, and it exists because on many filesystems moving a directory is one metadata operation while linking a million files is a million of them.

```console runnable
$ /usr/lib/postgresql/18/bin/pg_ctl -D new3 -o "-p 5546 -k /home/learner/lab/ug" -l new3.log start 2>&1 | tail -1
server started
```

```console runnable
$ /usr/lib/postgresql/18/bin/psql -h /home/learner/lab/ug -p 5546 -d postgres -tAc "select count(*) from t"
1000
```

```console runnable
$ /usr/lib/postgresql/18/bin/pg_ctl -D new3 stop 2>&1 | tail -1
server stopped
```

Three modes, then, and the choice is a sentence long. Copy if there is room and time and you want the old cluster to stay startable. Link if the data is large and you have a backup you trust. Swap if you want link's speed on a filesystem where the directory walk itself is the bottleneck, and the old cluster is already written off. There is a fourth, `--clone`, for filesystems with reflinks, which gives you link's speed and copy's independence; this one does not have them.

## The same thing on a packaged cluster

Every cluster above was made by hand with `initdb`, which means its configuration lives in its data directory. The cluster the distribution made for you does not work that way, and that one difference is responsible for most of the confusion around this command.

```console runnable
$ ls -l /etc/postgresql/18/main/postgresql.conf
-rw-r--r-- 1 postgres postgres 32830 Oct 28 15:40 /etc/postgresql/18/main/postgresql.conf
```

```console runnable
$ sudo sh -c 'ls /var/lib/postgresql/18/main/postgresql.conf'; echo "exit $?"
ls: cannot access '/var/lib/postgresql/18/main/postgresql.conf': No such file or directory
exit 2
```

The configuration file is in `/etc`, and there is no copy of it in the data directory. The server finds it because the init script passes `-c config_file=...` on the command line, which is the arrangement [[installing-and-starting]] goes through in detail. `pg_upgrade` does not know about any of that. It starts both clusters itself, with its own command line, and it looks for the configuration where `initdb` would have put it.

Build a packaged cluster of the old major to see what happens.

```console runnable
$ sudo pg_createcluster 17 shop 2>&1 | tail -2
Ver Cluster Port Status Owner    Data directory              Log file
17  shop    5433 down   postgres /var/lib/postgresql/17/shop /var/log/postgresql/postgresql-17-shop.log
```

```console runnable
$ sudo pg_ctlcluster 17 shop start; echo "exit $?"
exit 0
```

```console runnable
$ pg_lsclusters
Ver Cluster Port Status Owner    Data directory              Log file
17  shop    5433 online postgres /var/lib/postgresql/17/shop /var/log/postgresql/postgresql-17-shop.log
18  main    5432 online postgres /var/lib/postgresql/18/main /var/log/postgresql/postgresql-18-main.log
```

The second cluster of the same machine got port 5433, because `pg_createcluster` allocates the next free one. Give it something to upgrade.

```console runnable
$ sudo -u postgres psql --cluster 17/shop -q -c "create role learner login superuser" -c "create database shop owner learner"; echo "exit $?"
exit 0
```

```console runnable
$ psql -p 5433 -d shop -q -c "create table orders (id bigserial primary key, customer text, amount numeric(10,2))" -c "insert into orders (customer, amount) select 'cust' || (g % 900), (g % 7000) / 100.0 from generate_series(1, 50000) g" -c "create extension hstore" -c "analyze"; echo "exit $?"
exit 0
```

```console runnable
$ psql -p 5433 -d shop -tAc "select count(*) from orders"
50000
```

```console runnable
$ sudo pg_ctlcluster 17 shop stop; echo "exit $?"
exit 0
```

Now the target. This one is created with the checksum flag turned off rather than fixed afterwards, which is the other way out of the refusal from earlier and the way the distribution's own tooling takes.

```console runnable
$ sudo pg_createcluster 18 next -- --no-data-checksums 2>&1 | tail -2
Ver Cluster Port Status Owner    Data directory              Log file
18  next    5434 down   postgres /var/lib/postgresql/18/next /var/log/postgresql/postgresql-18-next.log
```

```console runnable
$ sudo -u postgres /usr/lib/postgresql/18/bin/pg_upgrade --check -b /usr/lib/postgresql/17/bin -B /usr/lib/postgresql/18/bin -d /var/lib/postgresql/17/shop -D /var/lib/postgresql/18/next > dbchk1.log 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ tail -3 dbchk1.log

You must have read and write access in the current directory.
Failure, exiting
```

That is the first thing that goes wrong, and it has nothing to do with the clusters. `pg_upgrade` writes its working directory under the new cluster and also wants to write in whatever directory it was started from, and the postgres account cannot write in a directory owned by you. Start it from somewhere it owns.

```console runnable
$ sudo -u postgres sh -c 'cd /var/lib/postgresql && /usr/lib/postgresql/18/bin/pg_upgrade --check -b /usr/lib/postgresql/17/bin -B /usr/lib/postgresql/18/bin -d /var/lib/postgresql/17/shop -D /var/lib/postgresql/18/next' > dbchk2.log 2>&1; echo "exit $?"
exit 1
```

```console runnable
$ grep "could not connect to source postmaster" dbchk2.log
could not connect to source postmaster started with the command:
```

A connection failure, with no reason given. The reason is in the log of the server it tried to start, which is under the new cluster's data directory, and only root can get in there.

```console runnable
$ sudo sh -c 'grep -o "could not access the server configuration file.*" $(ls -dt /var/lib/postgresql/18/next/pg_upgrade_output.d/*/log/pg_upgrade_server.log | head -1)'
could not access the server configuration file "/var/lib/postgresql/17/shop/postgresql.conf": No such file or directory
```

There it is. It started the old server with `-D /var/lib/postgresql/17/shop` and the server looked for `postgresql.conf` inside that directory, where the Debian layout does not keep one.

The fix is the flag the Debian build adds for exactly this: give the configuration directory instead of the data directory and let the program find the data directory from the file.

```console runnable
$ sudo -u postgres sh -c 'cd /var/lib/postgresql && /usr/lib/postgresql/18/bin/pg_upgrade --check -b /usr/lib/postgresql/17/bin -B /usr/lib/postgresql/18/bin -d /etc/postgresql/17/shop -D /etc/postgresql/18/next' > dbchk3.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ head -2 dbchk3.log
Finding the real data directory for the source cluster        ok
Finding the real data directory for the target cluster        ok
```

```console runnable
$ tail -2 dbchk3.log

*Clusters are compatible*
```

Two extra lines at the top, saying it resolved the real data directory from each configuration file, and then the same clean report as before. That pair of lines is how you tell you are running the patched version with the right arguments.

```console runnable
$ sudo pg_dropcluster 18 next; echo "exit $?"
exit 0
```

## The wrapper that does all of it

Having seen the moving parts, use the thing that assembles them. The distribution ships a wrapper that takes one cluster, builds its replacement, runs the upgrade and leaves you with a working server on the old port.

```console runnable
$ sudo pg_upgradecluster -m upgrade 17 shop > wrap.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ sed -n '1,8p' wrap.log
Upgrading cluster 17/shop to 18/shop ...
Restarting old cluster with restricted connections...
Stopping old cluster...
Creating new PostgreSQL cluster 18/shop ...
/usr/lib/postgresql/18/bin/initdb -D /var/lib/postgresql/18/shop --auth-local peer --auth-host scram-sha-256 --no-instructions --encoding SQL_ASCII --lc-collate C --lc-ctype C --locale-provider libc --no-data-checksums
The files belonging to this database system will be owned by user "postgres".
This user must also own the server process.
```

The first four lines are the part nobody thinks to do by hand. It restarts the old cluster with connections restricted to superusers, so that an application reconnecting in the middle of the procedure cannot write a row that is about to be left behind, and only then stops it.

```console runnable
$ grep -E "^/usr/lib/postgresql/18/bin/(initdb|pg_upgrade)" wrap.log
/usr/lib/postgresql/18/bin/initdb -D /var/lib/postgresql/18/shop --auth-local peer --auth-host scram-sha-256 --no-instructions --encoding SQL_ASCII --lc-collate C --lc-ctype C --locale-provider libc --no-data-checksums
/usr/lib/postgresql/18/bin/pg_upgrade -b /usr/lib/postgresql/17/bin -B /usr/lib/postgresql/18/bin -p 5433 -P 5434 -d /etc/postgresql/17/shop -D /etc/postgresql/18/shop
```

Both commands, in full, which is the real value of reading this log. The `initdb` line carries the old cluster's encoding and locale across, because a new cluster with a different encoding cannot receive the old one's files, and it passes the no-checksum flag so that the pair matches. The `pg_upgrade` line uses the configuration directories rather than the data directories, which is the lesson from the section above, already applied.

```console runnable
$ grep -E "Finding the real data directory" wrap.log
Finding the real data directory for the source cluster        ok
Finding the real data directory for the target cluster        ok
```

```console runnable
$ sed -n '/Disabling automatic/,/Running finish/p' wrap.log
Disabling automatic startup of old cluster...
Starting upgraded cluster on port 5433...
Running finish phase upgrade hook scripts ...
```

```console runnable
$ grep -c "vacuumdb" wrap.log
14
```

The default method is a dump and restore, which is why `-m upgrade` is spelled out. At the end it disables automatic startup of the old cluster, moves the new one onto the old one's port, and runs a finish hook that analyzes the new cluster in stages. Fourteen lines mentioning the analyze program is what that hook looks like in the log.

```console runnable
$ tail -4 wrap.log
Ver Cluster Port Status Owner    Data directory              Log file
17  shop    5434 down   postgres /var/lib/postgresql/17/shop /var/log/postgresql/postgresql-17-shop.log
Ver Cluster Port Status Owner    Data directory              Log file
18  shop    5433 online postgres /var/lib/postgresql/18/shop /var/log/postgresql/postgresql-18-shop.log
```

```console runnable
$ pg_lsclusters
Ver Cluster Port Status Owner    Data directory              Log file
17  shop    5434 down   postgres /var/lib/postgresql/17/shop /var/log/postgresql/postgresql-17-shop.log
18  main    5432 online postgres /var/lib/postgresql/18/main /var/log/postgresql/postgresql-18-main.log
18  shop    5433 online postgres /var/lib/postgresql/18/shop /var/log/postgresql/postgresql-18-shop.log
```

Read the port column twice. The new cluster is on 5433, which is where applications were pointed, and the old cluster has been pushed to 5434 and marked down with automatic startup off. Nothing that connects by port notices anything except the restart.

```console runnable
$ psql -p 5433 -d shop -tAc "select version()" | cut -c 1-24
PostgreSQL 18.6 (Ubuntu 
```

```console runnable
$ psql -p 5433 -d shop -tAc "select count(*) from orders"
50000
```

```console runnable
$ psql -p 5433 -d shop -tAc "select count(*) from pg_stats where tablename = 'orders'"
3
```

```console runnable
$ sudo pg_dropcluster 17 shop; echo "exit $?"
exit 0
```

Three rows in the statistics view for the table, so the statistics came across here too. The old cluster is dropped by hand, which is the step the wrapper deliberately leaves to you.

## The other path, which is not an upgrade at all

There is a second way to move a database to a new major, and it has nothing in common with the one above except the result. Instead of rewriting the catalogue of a copy of the files, you run both versions at once and stream the changes from one into the other. Build two servers, an old one and a new one, side by side.

```console runnable
$ /usr/lib/postgresql/17/bin/initdb -D pub -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ /usr/lib/postgresql/18/bin/initdb -D sub -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ /usr/lib/postgresql/17/bin/pg_ctl -D pub -o "-p 5547 -k /home/learner/lab/ug -c wal_level=logical" -l pub.log start 2>&1 | tail -1
server started
```

```console runnable
$ /usr/lib/postgresql/18/bin/pg_ctl -D sub -o "-p 5548 -k /home/learner/lab/ug" -l sub.log start 2>&1 | tail -1
server started
```

```console runnable
$ /usr/lib/postgresql/17/bin/psql -h /home/learner/lab/ug -p 5547 -d postgres -tAc "show wal_level"
logical
```

The old server needs one setting the default does not give it, because the write-ahead log has to carry enough detail to reconstruct a row change rather than a page change. That is the subject of [[logical-decoding]]; here it is one parameter.

```console runnable
$ /usr/lib/postgresql/17/bin/psql -h /home/learner/lab/ug -p 5547 -d postgres -q -c "create table orders (id bigserial primary key, customer text, amount numeric(10,2))" -c "insert into orders (customer, amount) select 'cust' || (g % 900), (g % 7000) / 100.0 from generate_series(1, 20000) g" -c "create publication shop_pub for all tables"; echo "exit $?"
exit 0
```

```console runnable
$ /usr/lib/postgresql/18/bin/psql -h /home/learner/lab/ug -p 5548 -d postgres -q -c "create table orders (id bigserial primary key, customer text, amount numeric(10,2))"; echo "exit $?"
exit 0
```

The table is created twice, once on each side. This is the first real cost of this path: the subscription copies rows, not definitions, so every table has to exist on the new server before it can receive anything. In practice that is a schema dump restored into the new cluster.

```console runnable
$ /usr/lib/postgresql/18/bin/psql -h /home/learner/lab/ug -p 5548 -d postgres -c "create subscription shop_sub connection 'host=/home/learner/lab/ug port=5547 dbname=postgres user=learner' publication shop_pub"
NOTICE:  created replication slot "shop_sub" on publisher
CREATE SUBSCRIPTION
```

```console runnable
$ until [ "$(/usr/lib/postgresql/18/bin/psql -h /home/learner/lab/ug -p 5548 -d postgres -tAc 'select count(*) from orders')" = "20000" ]; do sleep 0.2; done; echo "the copy has finished"
the copy has finished
```

```console runnable
$ /usr/lib/postgresql/17/bin/psql -h /home/learner/lab/ug -p 5547 -d postgres -tAc "select slot_name, plugin, active from pg_replication_slots"
shop_sub|pgoutput|t
```

```console runnable
$ /usr/lib/postgresql/18/bin/psql -h /home/learner/lab/ug -p 5548 -d postgres -tAc "select subname, srsubstate from pg_subscription_rel r join pg_subscription s on s.oid = r.srsubid"
shop_sub|r
```

A slot on the publisher, a subscription on the subscriber, and a state of ready for the one table. The copy of the twenty thousand existing rows happened in the background while the subscription was being created.

```console runnable
$ /usr/lib/postgresql/17/bin/psql -h /home/learner/lab/ug -p 5547 -d postgres -q -c "insert into orders (customer, amount) values ('after the switch', 9.99)"; echo "exit $?"
exit 0
```

```console runnable
$ until [ "$(/usr/lib/postgresql/18/bin/psql -h /home/learner/lab/ug -p 5548 -d postgres -tAc 'select count(*) from orders')" = "20001" ]; do sleep 0.2; done; echo "the row has arrived"
the row has arrived
```

That is what the other path cannot do: a row written on the old server appears on the new one a moment later, while both are running and serving. The window is not the length of the copy, it is the length of one connection string change, and the old server stays correct the whole time, which is why this is how a database that may not be down for an hour gets moved.

The price is in the details, and here is the one that bites hardest.

```console runnable
$ /usr/lib/postgresql/17/bin/psql -h /home/learner/lab/ug -p 5547 -d postgres -tAc "select last_value from orders_id_seq"
20001
```

```console runnable
$ /usr/lib/postgresql/18/bin/psql -h /home/learner/lab/ug -p 5548 -d postgres -tAc "select last_value from orders_id_seq"
1
```

The rows came across. The sequence did not. The subscriber's sequence is still at its initial value, so the first insert after the switchover tries to reuse an identifier that already exists and fails on the primary key. Every sequence has to be moved by hand, after the last write to the old server and before the first write to the new one.

```console runnable
$ /usr/lib/postgresql/18/bin/psql -h /home/learner/lab/ug -p 5548 -d postgres -q -c "select setval('orders_id_seq', (select max(id) from orders))" > /dev/null; echo "exit $?"
exit 0
```

```console runnable
$ /usr/lib/postgresql/18/bin/psql -h /home/learner/lab/ug -p 5548 -d postgres -tAc "select last_value from orders_id_seq"
20001
```

```console runnable
$ /usr/lib/postgresql/18/bin/psql -h /home/learner/lab/ug -p 5548 -d postgres -c "drop subscription shop_sub"
NOTICE:  dropped replication slot "shop_sub" on publisher
DROP SUBSCRIPTION
```

```console runnable
$ /usr/lib/postgresql/17/bin/psql -h /home/learner/lab/ug -p 5547 -d postgres -tAc "select count(*) from pg_replication_slots"
0
```

Dropping the subscription dropped the slot on the publisher as well, which only works while the publisher is still reachable. A slot left behind on a server nobody is reading from holds write-ahead log segments forever, which is the failure described in the checkpoint lesson and the single most common way this path takes a production server down weeks after the migration is over. [[replication]] is where the rest of this lives.

## What a major version actually changed

Both servers are still running, one of each major, which is the cheapest way there is to answer the question everybody asks before an upgrade.

```console runnable
$ /usr/lib/postgresql/17/bin/psql -h /home/learner/lab/ug -p 5547 -d postgres -tAc "select name from pg_settings order by 1" > s17.txt; wc -l < s17.txt
380
```

```console runnable
$ /usr/lib/postgresql/18/bin/psql -h /home/learner/lab/ug -p 5548 -d postgres -tAc "select name from pg_settings order by 1" > s18.txt; wc -l < s18.txt
399
```

```console runnable
$ comm -23 s17.txt s18.txt
extension_destdir
ssl_ecdh_curve
```

```console runnable
$ comm -13 s17.txt s18.txt | head -12
autovacuum_vacuum_max_threshold
autovacuum_worker_slots
enable_distinct_reordering
enable_self_join_elimination
extension_control_path
file_copy_method
idle_replication_slot_timeout
io_max_combine_limit
io_max_concurrency
io_method
io_workers
log_lock_failures
```

```console runnable
$ comm -13 s17.txt s18.txt | wc -l
21
```

Nineteen more settings, and the arithmetic says twenty one added against two removed. The two that went away are the ones to check for in a configuration file before the upgrade, because a setting the new server does not recognise is not ignored, it is a startup failure, and finding that out when the new binaries first run is the avoidable incident of this whole lesson. Read the configuration file against this list, not against your memory of it.

```console runnable
$ /usr/lib/postgresql/18/bin/psql -h /home/learner/lab/ug -p 5548 -d postgres -tAc "select name, boot_val from pg_settings where name in ('io_method', 'autovacuum_worker_slots', 'vacuum_truncate') order by 1"
autovacuum_worker_slots|16
io_method|worker
vacuum_truncate|on
```

Three of the new ones, with the values they take if nobody says otherwise. The first is the new worker count for the vacuum daemon, the second is the setting that chooses how the server performs its reads now that it can do them asynchronously, and the third is a table option promoted to a server setting. None of these needs doing anything about on the day, which is the point: an upgrade moves you onto defaults somebody else chose, and the time to read them is before rather than after.

```console runnable
$ /usr/lib/postgresql/17/bin/pg_ctl -D pub stop 2>&1 | tail -1
server stopped
```

```console runnable
$ /usr/lib/postgresql/18/bin/pg_ctl -D sub stop 2>&1 | tail -1
server stopped
```

## Two things that outlive the upgrade

```console runnable
$ psql -tAc "select datname, datcollate, datcollversion from pg_database where datname = 'learner'"
learner|C.UTF-8|
```

```console runnable
$ psql -tAc "select collname, collversion, pg_collation_actual_version(oid) from pg_collation where collname = 'af-x-icu'"
af-x-icu|153.136.48|153.136.48
```

A database records the version of the collation it was built with, and so does each collation. When the operating system's collation library changes under a running cluster, which happens when the distribution is upgraded rather than when the server is, the recorded version and the actual version stop matching and the server warns that indexes on text may be corrupt. The database here has no recorded version at all, because its locale is the C one, where the order is the order of the bytes and there is nothing in it that could ever change. The international component has a real version on both sides, and they agree.

```console runnable
$ psql -c 'alter collation "af-x-icu" refresh version'
NOTICE:  version has not changed
ALTER COLLATION
```

Nothing had changed, so nothing was done, and that is the command to know about. After an operating system upgrade, the honest response to a version mismatch is to rebuild the affected indexes and then refresh the version so the warning stops. Refreshing without rebuilding silences the warning and keeps the corruption.

```console runnable
$ psql -tAc "select name, default_version, installed_version from pg_available_extensions where installed_version is not null order by 1"
amcheck|1.5|1.5
btree_gin|1.3|1.3
btree_gist|1.8|1.8
pageinspect|1.13|1.13
pg_buffercache|1.6|1.6
pg_prewarm|1.2|1.2
pg_trgm|1.6|1.6
pg_visibility|1.2|1.2
pgstattuple|1.5|1.5
plpgsql|1.0|1.0
```

The other thing that outlives an upgrade is this list. Every one of these is a library on disk plus a row in a catalogue, and `pg_upgrade` moves the row. If the matching library for the new major is not installed, the upgrade fails in its check phase, by name, which is one more reason the check is run weeks early. Installing them is [[extensions]].

## The same job in MySQL

```console runnable
$ mysql -NB -e "select @@version, @@version_comment, @@innodb_version"
8.4.11-0ubuntu0.26.04.1	(Ubuntu)	8.4.11
```

```console runnable
$ mysqld --help --verbose 2>/dev/null | grep -A4 "^  --upgrade"
  --upgrade=name      Set server upgrade mode. NONE to abort server if
                      automatic upgrade of the server is needed; MINIMAL to
                      start the server, but skip upgrade steps that are not
                      absolutely necessary; AUTO (default) to upgrade the
                      server if required; FORCE to force upgrade server.
```

There is no `pg_upgrade` here and there is no second data directory. The new server reads the old data directory and upgrades it in place when it starts, and the variable above is how you choose what it may do. The program that used to be run by hand after the restart was folded into the server in 8.0.16 and no longer exists. What this buys is an upgrade with no copy, no extra disk and no port juggling. What it costs is the thing copy mode gave for free: once the new server has touched the data directory, the old server will not open it, and the way back is the backup.

```console runnable
$ sudo stat -c '%U %a %n' /var/lib/mysql/mysql_upgrade_history
mysql 640 /var/lib/mysql/mysql_upgrade_history
```

```console runnable
$ sudo sed -E 's/"date":"[^"]+"/"date":"<when the directory was made>"/' /var/lib/mysql/mysql_upgrade_history
{"file_format":"1","upgrade_history":[{"date":"<when the directory was made>","version":"8.4.11-0ubuntu0.26.04.1","maturity":"LTS","initialize":true}]}
```

The server keeps its own record of every version that has had its hands on this data directory, in a file beside the data rather than in a table. The entry here says the directory was initialised by this version rather than upgraded into it. After an upgrade there is a second entry, and that file is the first thing to read when a directory of unknown history turns up.

```console runnable
$ mysql -e "select * from mysql.dd_properties" 2>&1 | head -1
ERROR 3554 (HY000) at line 1: Access to data dictionary table 'mysql.dd_properties' is rejected.
```

```console runnable
$ mysql -NB -e "select count(*) from information_schema.tables where table_schema = 'mysql'"
38
```

The data dictionary itself is thirty eight tables in the `mysql` schema and a handful of them cannot be read by anybody at all, which is the opposite of the Postgres arrangement where the catalogue is ordinary tables you can select from. It is also why the upgrade can be done in place: the server owns the format completely and does not have to agree with a program running outside it.

## SQLite upgrades the library, not the file

```console runnable
$ sqlite3 --version | cut -d ' ' -f 1
3.46.1
```

```console runnable
$ rm -f s.db; sqlite3 s.db "create table t (id integer primary key, v text); insert into t values (1, 'first'); select count(*) from t;"
1
```

```console runnable
$ od -An -t u1 -j 18 -N 2 s.db
   1   1
```

The file format has not changed since 2004 and is not going to. The two bytes at offset 18 and 19 are the write version and the read version, and a 1 in each means the ordinary journal format that every release since the beginning can open.

```console runnable
$ od -An -t x1 -j 96 -N 4 s.db
 00 2e 7a 71
```

```console runnable
$ printf '%d\n' 0x2e7a71
3046001
```

Four bytes at offset 96 hold the version number of the library that last wrote to the file, as a single integer built from the three parts of the version. That is the only thing in the file that moves when you upgrade the library, and it is a note rather than a requirement.

```console runnable
$ sqlite3 s.db "pragma journal_mode = wal"
wal
```

```console runnable
$ od -An -t u1 -j 18 -N 2 s.db
   2   2
```

Turning on the write-ahead log changes both bytes to 2, and that is the one change to a SQLite file that an older library cannot read. A library older than 3.7.0 cannot read it at all.

```console runnable
$ sqlite3 s.db "pragma journal_mode = delete"
delete
```

```console runnable
$ od -An -t u1 -j 18 -N 2 s.db
   1   1
```

Back to 1 and 1, readable by anything. Upgrading SQLite is replacing a shared library, and the only migration question is the one those two bytes answer.

## Tidying up

```console runnable
$ sudo pg_dropcluster 18 shop; echo "exit $?"
Error: This cluster is still running. Stop it or supply the --stop option
exit 1
```

```console runnable
$ pg_lsclusters
Ver Cluster Port Status Owner    Data directory              Log file
18  main    5432 online postgres /var/lib/postgresql/18/main /var/log/postgresql/postgresql-18-main.log
18  shop    5433 online postgres /var/lib/postgresql/18/shop /var/log/postgresql/postgresql-18-shop.log
```

```console runnable
$ sudo pg_dropcluster 18 shop --stop; echo "exit $?"
exit 0
```

```console runnable
$ pg_lsclusters
Ver Cluster Port Status Owner    Data directory              Log file
18  main    5432 online postgres /var/lib/postgresql/18/main /var/log/postgresql/postgresql-18-main.log
```

One cluster, which is what we started with.

## What to remember

A minor upgrade is a package and a restart, because the on-disk format is decided by the major alone.

The number to compare in a script is `server_version_num`, where the major is the value divided by ten thousand and the minor is what is left over a hundred.

The new binaries refuse the old data directory outright, so a major upgrade always has a conversion in it, and the only question is which one.

Run `pg_upgrade --check` weeks before the window, on a copy, because everything it finds is a schema change or an installed library and neither is a thing to discover at night.

An 18 cluster made by `initdb` has checksums on and a 17 one does not, so the pair has to be matched first, either by enabling them offline on the old cluster or by creating the new one without them.

Only the catalogue goes through a dump; the data files are moved as files, which is why the run takes the same time on a hundred megabytes and the copy takes a hundred times longer.

Copy keeps the old cluster startable, link finishes in minutes on any size and deletes the old control file so it cannot be started, and swap moves the directories and is faster still and just as final.

A packaged cluster keeps its configuration in `/etc`, so `pg_upgrade` has to be given the configuration directory rather than the data directory, and `pg_upgradecluster` does that for you along with the port swap and the restricted-connection stop.

Logical replication is the path with no downtime worth naming, and it carries rows but not table definitions and not sequences, both of which are moved by hand.

Since 18 the optimizer statistics come across, so the first hour after an upgrade no longer looks like a server that has never seen the data.

MySQL upgrades the data directory in place on the first start of the new binaries, which costs nothing in disk and leaves no way back except the backup.

A SQLite file written by any version is readable by any other, unless the write-ahead log is on, which is what the two bytes at offset 18 are saying.

## Check yourself

```quiz
id: ug-q1
question: What makes an upgrade major rather than minor, in terms of what is on disk?
options:
  - text: The catalogue layout changes, so the new binaries will not open the old data directory at all.
    correct: true
  - text: The number of settings changes, so the configuration file has to be rewritten.
    why: Settings do come and go, and a removed one will stop the new server from starting, but that is a file you edit rather than a format you convert.
  - text: The page format changes, so every table has to be rewritten.
    why: The page format has been stable for many majors. What changes is the catalogue that describes the tables, which is why the files themselves can be moved unchanged.
  - text: The write-ahead log format changes, so the old log cannot be replayed.
    why: True, and it is why the old cluster must be shut down cleanly first, but it is a consequence rather than the definition.
explain: the major decides the on-disk catalogue, and the minor is a different build of the same code
```

```quiz
id: ug-q2
question: show server_version_num returns 180006. Which major and minor is that?
options:
  - text: Major 18, minor 6, from the value divided by ten thousand and the remainder over a hundred.
    correct: true
  - text: Major 18, minor 0, with 6 as a patch level below the minor.
    why: There is no third part. Since version 10 the number has two parts and the second one is the whole of the minor.
  - text: Major 1, minor 80006, because the first digit is the major.
    why: The number is packed, not printed. The major occupies everything above the last four digits.
  - text: Major 180, minor 6, which is 18.0 scaled by ten.
    why: Dividing by ten thousand gives 18. There is no version 180.
explain: the number packs the two parts so that it sorts correctly and has no distribution text in it
```

```quiz
id: ug-q3
question: pg_upgrade exits 1 with the line saying the old cluster does not use data checksums but the new one does. Which two things fix it?
options:
  - text: Enable checksums on the stopped old cluster with pg_checksums, or create the new cluster with the no-checksum flag.
    correct: true
  - text: Enable checksums on the new cluster, or turn them off on the old one while it is running.
    why: The new cluster already has them. Neither direction can be changed while the cluster is running.
  - text: Pass a flag to pg_upgrade telling it to ignore the difference.
    why: There is no such flag. The two clusters have to agree, because the pages are moved rather than rewritten.
  - text: Run the upgrade in link mode, which does not read the pages.
    why: No mode avoids the check. The new cluster promises a checksum on every page it owns, whatever got them there.
explain: the pages are moved as they are, so the promise the new cluster makes about them has to match what they contain
```

```quiz
id: ug-q4
question: On this 18 cluster, what happened to the optimizer statistics during the upgrade?
options:
  - text: They came across, and the advice at the end names the few kinds that did not.
    correct: true
  - text: Nothing came across, which is why the output tells you to run the analyze program.
    why: That was true until 18. The output still mentions the analyze program, but now for what is missing rather than for everything.
  - text: They came across only because the old cluster had been analyzed immediately before.
    why: What matters is that the statistics existed, not how recently. They are carried whenever they are there.
  - text: They were recomputed during the upgrade, which is why the run takes as long as it does.
    why: Nothing is recomputed. The rows are carried across with the rest of the catalogue.
explain: carrying statistics is new in 18 and it removes the slow first hour that upgrades used to have
```

```quiz
id: ug-q5
question: After a link mode upgrade, why will the old cluster not start?
options:
  - text: pg_upgrade deleted its control file on purpose, because the two clusters share the same files and two servers writing them would destroy both.
    correct: true
  - text: Its files were moved into the new cluster, so there is nothing left to start.
    why: That is swap mode. In link mode every file is still in both places, under one inode with two names.
  - text: Its version file now says 18, so the old binaries refuse it.
    why: The version file is untouched. The missing piece is the control file in the global directory.
  - text: The new cluster holds a lock on the data directory.
    why: Nothing is locked. The refusal happens with the new cluster shut down.
explain: deleting the control file is how the program makes an unsafe start impossible rather than merely unwise
```

```quiz
id: ug-q6
question: pg_upgrade cannot connect to the source postmaster of a cluster the distribution created. What is wrong?
options:
  - text: The configuration file is in /etc rather than in the data directory, so the server it started could not find one.
    correct: true
  - text: The old cluster is still running on its port.
    why: That gives a different and clearer failure. Here the server it tried to start never got as far as listening.
  - text: The postgres account cannot read the data directory.
    why: The account owns it. The file it could not read was the configuration file, which is not there at all.
  - text: The socket directory differs between the two majors.
    why: pg_upgrade chooses the socket directory itself for both servers it starts.
explain: give the Debian build the configuration directory with -d and it resolves the real data directory from the file
```

```quiz
id: ug-q7
question: What does pg_upgradecluster do that you would otherwise have to remember by hand?
options:
  - text: It restarts the old cluster with restricted connections before stopping it, copies the encoding and locale into the new one, swaps the ports and disables the old cluster's automatic start.
    correct: true
  - text: It deletes the old cluster once the new one answers.
    why: It deliberately leaves that to you, which is the whole safety net of the procedure.
  - text: It upgrades the extensions to the versions the new major ships.
    why: No tool does that for you. Extension versions are a separate decision after the upgrade.
  - text: It takes a backup first.
    why: It does not, and neither does pg_upgrade. The backup is yours to take.
explain: the port swap and the restricted-connection stop are the two steps most hand-written procedures forget
```

```quiz
id: ug-q8
question: A database is moved to a new major with logical replication. What has to be done by hand around the switchover?
options:
  - text: Create the tables on the new server beforehand and move every sequence after the last write to the old one.
    correct: true
  - text: Nothing, because the subscription copies the schema with the rows.
    why: It copies rows only. A table that does not exist on the subscriber is never replicated.
  - text: Only the sequences, because the tables are created by the subscription.
    why: Both. The usual answer is a schema-only dump restored into the new cluster before the subscription is made.
  - text: Only the tables, because sequence values are replicated like any other change.
    why: They are not. The subscriber's sequence sits at its initial value and the first insert collides with an existing key.
explain: rows arrive on their own, and definitions and sequence values do not
```

```quiz
id: ug-q9
question: How does a MySQL major upgrade differ from pg_upgrade in what it leaves behind?
options:
  - text: There is no second data directory, because the new server upgrades the old one in place on its first start.
    correct: true
  - text: It writes a new data directory beside the old one, like copy mode.
    why: It does not. The data directory it starts on is the one it upgrades.
  - text: It keeps the old data directory readable by the old server, like link mode would.
    why: Once the new server has touched the directory, the old one will not open it, and the way back is the backup.
  - text: It requires the old server to be running during the upgrade.
    why: The old server is stopped, the packages are replaced and the new server does the work when it starts.
explain: in place costs no disk and no port juggling, and gives up the fallback that a second directory would have been
```

## Tasks

```task
id: ug-upgrade
title: "An upgrade end to end"
goal: |
  Build two clusters in the task folder with `initdb`, put a table in the first one, and move it into the second with `pg_upgrade` in its default mode. Both clusters are version 18 here, because the point is the mechanics and the command is identical across majors. Write four files.

  1. `compat.txt` -- one line, the verdict the check mode printed, with the asterisks removed.
  2. `rows.txt` -- one number, the rows in `orders` read from the new cluster.
  3. `stats.txt` -- one number, the rows in `pg_stats` for `orders` read from the new cluster.
  4. `old.txt` -- the line `the old cluster is intact`, written only if the old cluster still has its control file.

  Call the data directories `old` and `new`, use port 5561 for the old cluster and 5562 for the new one, and give `orders` the three columns and 30000 rows the lesson used, with an `analyze` before the shutdown.
folder: /home/learner/lab/ug-lab/task1
setup: |
  mkdir -p /home/learner/lab/ug-lab/task1
  rm -f /home/learner/lab/ug-lab/task1/compat.txt /home/learner/lab/ug-lab/task1/rows.txt /home/learner/lab/ug-lab/task1/stats.txt /home/learner/lab/ug-lab/task1/old.txt
hints:
  - 'Both servers need a socket directory you can write to, so pass -k with the task folder to pg_ctl and -h with the same path to psql.'
  - 'The old cluster has to be shut down before pg_upgrade will look at it, and the new one must be freshly initialised and never started.'
  - 'grep -o pulls the verdict out of the check log without the asterisks around it.'
  - 'pg_stats has one row per column with statistics, so the answer is the number of columns in the table.'
checks:
  - name: the clusters were compatible
    run: cd /home/learner/lab/ug-lab/task1 && test -s compat.txt && cat compat.txt
    expect: |
      Clusters are compatible
  - name: every row arrived
    run: cd /home/learner/lab/ug-lab/task1 && test -s rows.txt && cat rows.txt
    expect: |
      30000
  - name: the statistics came with them
    run: cd /home/learner/lab/ug-lab/task1 && test -s stats.txt && cat stats.txt
    expect: |
      3
  - name: the old cluster is still there
    run: cd /home/learner/lab/ug-lab/task1 && test -s old.txt && cat old.txt
    expect: |
      the old cluster is intact
timeout: 300
solution: |
  cd /home/learner/lab/ug-lab/task1
  rm -f compat.txt rows.txt stats.txt old.txt
  rm -rf old new
  B=/usr/lib/postgresql/18/bin
  T=/home/learner/lab/ug-lab/task1
  $B/initdb -D old -U learner --locale=C --encoding=UTF8 > /dev/null
  $B/initdb -D new -U learner --locale=C --encoding=UTF8 > /dev/null
  $B/pg_ctl -D old -o "-p 5561 -k $T" -l old.log start > /dev/null
  psql -h $T -p 5561 -d postgres -q -c "create table orders (id bigserial primary key, customer text, amount numeric(10,2))" -c "insert into orders (customer, amount) select 'cust' || (g % 300), (g % 7000) / 100.0 from generate_series(1, 30000) g" -c "analyze"
  $B/pg_ctl -D old stop > /dev/null
  $B/pg_upgrade --check -b $B -B $B -d old -D new > chk.log 2>&1
  grep -o "Clusters are compatible" chk.log > compat.txt
  $B/pg_upgrade -b $B -B $B -d old -D new > up.log 2>&1
  $B/pg_ctl -D new -o "-p 5562 -k $T" -l new.log start > /dev/null
  psql -h $T -p 5562 -d postgres -tAc "select count(*) from orders" > rows.txt
  psql -h $T -p 5562 -d postgres -tAc "select count(*) from pg_stats where tablename = 'orders'" > stats.txt
  $B/pg_ctl -D new stop > /dev/null
  test -s old/global/pg_control && echo "the old cluster is intact" > old.txt
```

```task
id: ug-link
title: "The refusal, and what link mode costs"
goal: |
  Build an old cluster without checksums and a new one with them, so that `pg_upgrade` refuses the pair, then fix the mismatch and run the upgrade in link mode. Write four files.

  1. `refusal.txt` -- one line, the sentence the check printed about checksums, on its own.
  2. `enabled.txt` -- one number, the data page checksum version `pg_controldata` reports for the old cluster after you have fixed it.
  3. `link.txt` -- one number, the link count of the file holding table `t` inside the new cluster.
  4. `dead.txt` -- the line `the old control file is gone`, written only if the old cluster's control file is no longer there.

  Call the data directories `old` and `new`, use port 5563 for the old cluster and 5564 for the new one, and make `t` with 1000 rows.
folder: /home/learner/lab/ug-lab/task2
setup: |
  mkdir -p /home/learner/lab/ug-lab/task2
  rm -f /home/learner/lab/ug-lab/task2/refusal.txt /home/learner/lab/ug-lab/task2/enabled.txt /home/learner/lab/ug-lab/task2/link.txt /home/learner/lab/ug-lab/task2/dead.txt
hints:
  - 'initdb takes a flag that turns checksums off, and the default in 18 turns them on.'
  - 'pg_checksums only works on a cluster that is shut down, and the enable form rewrites every page.'
  - 'pg_relation_filepath asked on the new cluster gives the path of the file under its data directory, and stat prints a link count.'
  - 'A file that is not there cannot be tested for, so write the line with the or form of the test rather than the and form.'
checks:
  - name: the reason it refused
    run: cd /home/learner/lab/ug-lab/task2 && test -s refusal.txt && cat refusal.txt
    expect: |
      old cluster does not use data checksums but the new one does
  - name: checksums on in the old cluster
    run: cd /home/learner/lab/ug-lab/task2 && test -s enabled.txt && cat enabled.txt
    expect: |
      1
  - name: one file under two names
    run: cd /home/learner/lab/ug-lab/task2 && test -s link.txt && cat link.txt
    expect: |
      2
  - name: the old cluster cannot be started
    run: cd /home/learner/lab/ug-lab/task2 && test -s dead.txt && cat dead.txt
    expect: |
      the old control file is gone
timeout: 300
solution: |
  cd /home/learner/lab/ug-lab/task2
  rm -f refusal.txt enabled.txt link.txt dead.txt
  rm -rf old new
  B=/usr/lib/postgresql/18/bin
  T=/home/learner/lab/ug-lab/task2
  $B/initdb -D old -U learner --locale=C --encoding=UTF8 --no-data-checksums > /dev/null
  $B/initdb -D new -U learner --locale=C --encoding=UTF8 > /dev/null
  $B/pg_ctl -D old -o "-p 5563 -k $T" -l old.log start > /dev/null
  psql -h $T -p 5563 -d postgres -q -c "create table t as select g id, 'row ' || g v from generate_series(1, 1000) g"
  $B/pg_ctl -D old stop > /dev/null
  $B/pg_upgrade --check -b $B -B $B -d old -D new > chk1.log 2>&1
  grep -o "old cluster does not use data checksums but the new one does" chk1.log > refusal.txt
  $B/pg_checksums --enable -D old > /dev/null
  $B/pg_controldata -D old | awk '/checksum version/ {print $NF}' > enabled.txt
  $B/pg_upgrade --link -b $B -B $B -d old -D new > up.log 2>&1
  $B/pg_ctl -D new -o "-p 5564 -k $T" -l new.log start > /dev/null
  P=$(psql -h $T -p 5564 -d postgres -tAc "select pg_relation_filepath('t')")
  $B/pg_ctl -D new stop > /dev/null
  stat -c %h new/$P > link.txt
  test -f old/global/pg_control || echo "the old control file is gone" > dead.txt
```

```task
id: ug-logical
title: "Rows arrive, sequences do not"
goal: |
  Move a table from one cluster to another with logical replication rather than with `pg_upgrade`, and measure the gap the row copy leaves. Write four files.

  1. `copied.txt` -- one number, the rows in `orders` on the subscriber once the copy has finished.
  2. `seq.txt` -- one number, the last value of the subscriber's `orders_id_seq` before you touch it.
  3. `fixed.txt` -- one number, the same reading after you have set it from the data.
  4. `slots.txt` -- one number, the replication slots left on the publisher after the subscription is dropped.

  Call the data directories `pub` and `sub`, use port 5565 for the publisher and 5566 for the subscriber, give `orders` an identity column and a text column with 5000 rows, and name the publication `shop_pub` and the subscription `shop_sub`.
folder: /home/learner/lab/ug-lab/task3
setup: |
  mkdir -p /home/learner/lab/ug-lab/task3
  rm -f /home/learner/lab/ug-lab/task3/copied.txt /home/learner/lab/ug-lab/task3/seq.txt /home/learner/lab/ug-lab/task3/fixed.txt /home/learner/lab/ug-lab/task3/slots.txt
hints:
  - 'The publisher needs wal_level set to logical, which pg_ctl can pass with -c on the command line.'
  - 'The table has to exist on the subscriber before the subscription is created, because only rows are replicated.'
  - 'The copy runs in the background, so wait for the count to reach 5000 with an until loop rather than guessing at a sleep.'
  - 'setval takes the sequence name and a value, and the value you want is the largest identifier in the table.'
checks:
  - name: the rows were copied
    run: cd /home/learner/lab/ug-lab/task3 && test -s copied.txt && cat copied.txt
    expect: |
      5000
  - name: the sequence was not
    run: cd /home/learner/lab/ug-lab/task3 && test -s seq.txt && cat seq.txt
    expect: |
      1
  - name: the sequence after it is moved by hand
    run: cd /home/learner/lab/ug-lab/task3 && test -s fixed.txt && cat fixed.txt
    expect: |
      5000
  - name: no slot left behind
    run: cd /home/learner/lab/ug-lab/task3 && test -s slots.txt && cat slots.txt
    expect: |
      0
timeout: 300
solution: |
  cd /home/learner/lab/ug-lab/task3
  rm -f copied.txt seq.txt fixed.txt slots.txt
  rm -rf pub sub
  B=/usr/lib/postgresql/18/bin
  T=/home/learner/lab/ug-lab/task3
  $B/initdb -D pub -U learner --locale=C --encoding=UTF8 > /dev/null
  $B/initdb -D sub -U learner --locale=C --encoding=UTF8 > /dev/null
  $B/pg_ctl -D pub -o "-p 5565 -k $T -c wal_level=logical" -l pub.log start > /dev/null
  $B/pg_ctl -D sub -o "-p 5566 -k $T" -l sub.log start > /dev/null
  psql -h $T -p 5565 -d postgres -q -c "create table orders (id bigserial primary key, v text)" -c "insert into orders (v) select 'row ' || g from generate_series(1, 5000) g" -c "create publication shop_pub for all tables"
  psql -h $T -p 5566 -d postgres -q -c "create table orders (id bigserial primary key, v text)"
  psql -h $T -p 5566 -d postgres -q -c "create subscription shop_sub connection 'host=$T port=5565 dbname=postgres user=learner' publication shop_pub"
  until [ "$(psql -h $T -p 5566 -d postgres -tAc 'select count(*) from orders')" = "5000" ]; do sleep 0.2; done
  psql -h $T -p 5566 -d postgres -tAc "select count(*) from orders" > copied.txt
  psql -h $T -p 5566 -d postgres -tAc "select last_value from orders_id_seq" > seq.txt
  psql -h $T -p 5566 -d postgres -q -c "select setval('orders_id_seq', (select max(id) from orders))" > /dev/null
  psql -h $T -p 5566 -d postgres -tAc "select last_value from orders_id_seq" > fixed.txt
  psql -h $T -p 5566 -d postgres -q -c "drop subscription shop_sub"
  psql -h $T -p 5565 -d postgres -tAc "select count(*) from pg_replication_slots" > slots.txt
  $B/pg_ctl -D pub stop > /dev/null
  $B/pg_ctl -D sub stop > /dev/null
```
