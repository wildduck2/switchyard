---
id: the-data-directory
title: "The data directory"
summary: "Open a cluster's data directory, find the file one table lives in, and name every directory inside it, from base and pg_wal down to the ones that stay empty until something unusual happens."
minutes: 50
objectives:
  - "List a data directory and say what each of its twenty two entries is for."
  - "Go from a table name to the file on disk four ways, and back again."
  - "Name the four forks of a relation and the TOAST table beside it, and read each one's size."
  - "Say which directories fill up only under prepared transactions, replication slots, exported snapshots or spilled sorts."
  - "Read a data directory through the server with pg_ls_dir and pg_stat_file, and say what happens when a file is removed under a running one."
---

A PostgreSQL cluster is one directory. Everything the server owns is inside it, every table, every index, every transaction record, the write ahead log, the statistics and, on a source build, the configuration too. There is no registry, no system database kept somewhere else and no hidden state in the package manager. Point a server at that directory and the cluster exists; delete the directory and it does not.

That makes the data directory the single most useful thing to be able to read. A cluster that will not start, a disk that is filling up, a table whose size nobody can account for and a backup that restored into the wrong place are all questions about which file holds what. This lesson answers them by taking a directory apart, entry by entry, with a running server beside it so that every file can be named from both sides.

The cluster under the knife is one of our own in `/home/learner/lab/dd-lab`, made with `initdb` and started on port 5491, because the middle of the lesson removes a file from under a running server on purpose. The packaged cluster is read and never written. Storage formats below the file level, the page layout and the line pointers inside it, belong to [[physical-storage]]; tablespaces as a feature of their own belong to [[databases-and-tablespaces]].

## Where the files are

A server knows where its own directory is, and will say so.

```console runnable
$ psql -tAq -c "show data_directory"
/var/lib/postgresql/18/main
```

The mode is the first thing worth noticing. A data directory is 0700 and owned by the account the server runs as, which on a packaged install is `postgres`. The server refuses to start on anything wider unless it was created with group access, so these three facts are not a convention somebody chose on this machine.

```console runnable
$ stat -c 'mode %a owner %U group %G' /var/lib/postgresql/18/main
mode 700 owner postgres group postgres
```

Inside it, one file answers the question every tool asks first.

```console runnable
$ sudo cat /var/lib/postgresql/18/main/PG_VERSION
18
```

`PG_VERSION` is three bytes, the major version and a newline. It is what `pg_ctl` reads before it decides whether the binaries in its own installation can open this directory at all, and it is why a cluster made by version 17 cannot be started by version 18 by accident.

The whole top level is twenty one entries on this packaged cluster.

```console runnable
$ sudo ls -A /var/lib/postgresql/18/main | wc -l
21
```

```console runnable
$ sudo ls -A /var/lib/postgresql/18/main | paste -sd' ' - | fold -s -w 88
PG_VERSION base global pg_commit_ts pg_dynshmem pg_logical pg_multixact pg_notify 
pg_replslot pg_serial pg_snapshots pg_stat pg_stat_tmp pg_subtrans pg_tblspc 
pg_twophase pg_wal pg_xact postgresql.auto.conf postmaster.opts postmaster.pid
```

Four of those are files and the rest are directories.

```console runnable
$ sudo find /var/lib/postgresql/18/main -maxdepth 1 -type f -printf '%f\n' | sort
PG_VERSION
postgresql.auto.conf
postmaster.opts
postmaster.pid
```

A source build would have three more files at the top level, the configuration, the authentication rules and the user name map. On Debian and Ubuntu they live under `/etc` instead, and the server is told where to find them, which the catalogue reports along with the directory itself.

```console runnable
$ psql -c "select name, setting from pg_settings where name in ('config_file','hba_file','ident_file','data_directory') order by name"
      name      |                 setting                 
----------------+-----------------------------------------
 config_file    | /etc/postgresql/18/main/postgresql.conf
 data_directory | /var/lib/postgresql/18/main
 hba_file       | /etc/postgresql/18/main/pg_hba.conf
 ident_file     | /etc/postgresql/18/main/pg_ident.conf
(4 rows)
```

The server can list its own directory too, through a function rather than a shell, which matters when the files belong to an account you are not.

```console runnable
$ psql -tAq -c "select count(*) from pg_ls_dir('.')"
21
```

## A cluster to take apart

Everything from here happens in a directory of our own, so that files can be removed and put back without touching anything the rest of the course needs. The reset has already run `initdb` into `dd`, and nothing has started it yet.

```console runnable
$ pwd
/home/learner/lab/dd-lab
```

A freshly initialised cluster that has never run is twenty two entries.

```console runnable
$ ls -A dd | wc -l
22
```

```console runnable
$ ls -A dd | paste -sd' ' - | fold -s -w 88
PG_VERSION base global pg_commit_ts pg_dynshmem pg_hba.conf pg_ident.conf pg_logical 
pg_multixact pg_notify pg_replslot pg_serial pg_snapshots pg_stat pg_stat_tmp 
pg_subtrans pg_tblspc pg_twophase pg_wal pg_xact postgresql.auto.conf postgresql.conf
```

That is the canonical list, and it is worth reading slowly, because the rest of the lesson is a tour of it. The one file with a capital name is the version. `base` and `global` hold the tables. The three `postgresql` and `pg_hba` and `pg_ident` files are the configuration a source build keeps here. Everything else beginning with `pg_` is a kind of bookkeeping, and most of those directories are empty on a cluster that has not done anything yet.

The mode and the owner are the same two facts as before, with the owner being whoever ran `initdb`.

```console runnable
$ stat -c 'mode %a owner %U' dd
mode 700 owner learner
```

```console runnable
$ cat dd/PG_VERSION
18
```

```console runnable
$ wc -c dd/PG_VERSION
3 dd/PG_VERSION
```

The three configuration files are the difference between this listing and the packaged one.

```console runnable
$ ls -A dd | grep -E '^(postgresql.conf|pg_hba.conf|pg_ident.conf)$'
pg_hba.conf
pg_ident.conf
postgresql.conf
```

Starting the server adds two more entries and nothing else.

```console runnable
$ pg_ctl -D dd -l dd.log -o "-p 5491 -k /home/learner/lab/dd-lab" start
waiting for server to start.... done
server started
```

```console runnable
$ ls -A dd | wc -l
24
```

```console runnable
$ ls -A dd | grep '^postmaster'
postmaster.opts
postmaster.pid
```

One of them is the exact command line the server was started with, written by the postmaster so that a restart can replay it. This is why a cluster restarted by `pg_ctl restart` keeps options nobody typed the second time.

```console runnable
$ cat dd/postmaster.opts
/usr/lib/postgresql/18/bin/postgres "-D" "dd" "-p" "5491" "-k" "/home/learner/lab/dd-lab"
```

The count through the server agrees with the count from the shell, which is the cheapest confirmation that the socket really did land on the cluster you meant.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -tAq -c "select count(*) from pg_ls_dir('.')" postgres
24
```

One more file appears the first time anybody writes a setting with `alter system`. It is not the configuration file, it is read after it, and the comment at the top is the whole specification.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -q -c "alter system set work_mem = '8MB'" postgres
```

```console runnable
$ cat dd/postgresql.auto.conf
# Do not edit this file manually!
# It will be overwritten by the ALTER SYSTEM command.
work_mem = '8MB'
```

## base and one directory per database

`base` holds one directory per database, named by the database's oid. A fresh cluster has three databases.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -c "select oid, datname, dattablespace from pg_database order by oid" postgres
 oid |  datname  | dattablespace 
-----+-----------+---------------
   1 | template1 |          1663
   4 | template0 |          1663
   5 | postgres  |          1663
(3 rows)
```

```console runnable
$ ls dd/base
1
4
5
```

The two digit names are not a coincidence. `template1` is oid 1 because it is created first, `template0` is 4 and `postgres` is 5, and every database after them comes out of the ordinary oid counter.

```console runnable
$ createdb -h /home/learner/lab/dd-lab -p 5491 shop
```

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -tAq -c "select oid from pg_database where datname = 'shop'" postgres
16384
```

```console runnable
$ ls dd/base
1
16384
4
5
```

A database that has never held a single table of its own is already three hundred files, because `create database` is a file copy of a template and the template contains the whole system catalogue.

```console runnable
$ ls dd/base/16384 | wc -l
300
```

Two of those three hundred are worth naming now. Each database directory has its own `PG_VERSION`, so a directory moved between clusters can be identified, and a `pg_filenode.map` which is the one file that breaks the rule the next section is about.

```console runnable
$ ls -l dd/base/16384/PG_VERSION dd/base/16384/pg_filenode.map | awk '{print $9, $5}'
dd/base/16384/PG_VERSION 3
dd/base/16384/pg_filenode.map 524
```
## Finding the file a table lives in

Make a table in that database.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -q -c "create table item (id int primary key, name text, body text)" shop
```

The question people want answered is which file it is, and there is a function for exactly that.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -tAq -c "select pg_relation_filepath('item')" shop
base/16384/16385
```

The path is relative to the data directory, and it is three parts, the `base` directory, the database oid and the table's filenode. The filenode is a number of its own, printed next to the oid.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -c "select oid, relfilenode, relpages, relkind from pg_class where relname = 'item'" shop
  oid  | relfilenode | relpages | relkind 
-------+-------------+----------+---------
 16385 |       16385 |        0 | r
(1 row)
```

On a table that has just been created the two are equal, and the next section is about the day they are not. Two functions go in each direction between a name and a number, and the zero in the second one is the tablespace, meaning the default.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -tAq -c "select pg_relation_filenode('item'), pg_filenode_relation(0, pg_relation_filenode('item'))" shop
16385|item
```

The file exists and is empty, because an empty table is zero pages.

```console runnable
$ ls -l dd/base/16384/16385 | awk '{print $5, $9}'
0 dd/base/16384/16385
```

There is also a small program for this, which is older than the functions and still the quickest way to ask about a cluster from the shell. With no arguments it lists the databases.

```console runnable
$ oid2name -H /home/learner/lab/dd-lab -p 5491 -U learner
All databases:
    Oid  Database Name  Tablespace
----------------------------------
      5       postgres  pg_default
  16384           shop  pg_default
      4      template0  pg_default
      1      template1  pg_default
```

Given a database and a table it prints the filenode.

```console runnable
$ oid2name -H /home/learner/lab/dd-lab -p 5491 -U learner -d shop -t item
From database "shop":
  Filenode  Table Name
----------------------
     16385        item
```

Given a filenode it prints the table, which is the direction you need at two in the morning when `du` has named a file and nothing else.

```console runnable
$ oid2name -H /home/learner/lab/dd-lab -p 5491 -U learner -d shop -f 16385
From database "shop":
  Filenode  Table Name
----------------------
     16385        item
```

## Four files for one table

Put some rows in, with a text column long enough that it cannot stay in the row.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -q -c "insert into item select g, 'name ' || g, (select string_agg(md5(g::text || s::text), '') from generate_series(1, 100) s) from generate_series(1, 2000) g" shop
```

A relation is not one file. It is up to four, called forks, and the size function takes the name of the one you want.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -c "select pg_relation_size(oid) main, pg_relation_size(oid, 'fsm') fsm, pg_relation_size(oid, 'vm') vm, pg_relation_size(reltoastrelid) toast from pg_class where relname = 'item'" shop
  main  |  fsm  | vm |  toast  
--------+-------+----+---------
 122880 | 24576 |  0 | 8192000
(1 row)
```

The main fork is the rows. The free space map records how much room is left on each page, and the visibility map records which pages are known to be all visible. Neither of those two exists until something creates them, which is why the visibility map reads zero here and the free space map does not, and a vacuum is the thing that creates both.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -q -c "vacuum (analyze) item" shop
```

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -c "select pg_relation_size(oid) main, pg_relation_size(oid, 'fsm') fsm, pg_relation_size(oid, 'vm') vm, pg_relation_size(reltoastrelid) toast from pg_class where relname = 'item'" shop
  main  |  fsm  |  vm  |  toast  
--------+-------+------+---------
 122880 | 24576 | 8192 | 8192000
(1 row)
```

On disk the extra forks are the same file name with a suffix.

```console runnable
$ ls -l dd/base/16384 | awk '$9 ~ /^16385/ {print $5, $9}'
122880 16385
24576 16385_fsm
8192 16385_vm
```

The fourth number in that query was the TOAST table, which is a table of its own with a file of its own, created automatically because `item` has a column that can hold more than a page. Its name is `pg_toast_` and the oid of the table it belongs to.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -c "select reltoastrelid::regclass as toast, pg_relation_filepath(reltoastrelid) as path from pg_class where relname = 'item'" shop
          toast          |       path       
-------------------------+------------------
 pg_toast.pg_toast_16385 | base/16384/16389
(1 row)
```

It has an index too, so one ordinary table with one long text column is already four files for the table and two for its TOAST storage.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -c "select c.relname, c.relkind, pg_relation_filepath(c.oid) from pg_class c where c.relname in ('pg_toast_16385','pg_toast_16385_index') order by c.relname" shop
       relname        | relkind | pg_relation_filepath 
----------------------+---------+----------------------
 pg_toast_16385       | t       | base/16384/16389
 pg_toast_16385_index | i       | base/16384/16390
(2 rows)
```

The fourth fork is the init fork, and only unlogged relations have one. It is the empty copy the server puts back after a crash, since the point of an unlogged table is that its contents are not in the write ahead log and therefore cannot be recovered.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -q -c "create unlogged table scratch (i int primary key)" shop
```

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -tAq -c "select pg_relation_filepath('scratch'), pg_relation_size('scratch', 'init')" shop
base/16384/18393|0
```

```console runnable
$ ls dd/base/16384 | grep -E '^18393'
18393
18393_init
```

Note that the size function reports zero for a fork the shell can see. The init fork is a single empty page on disk and the function reports the length the server tracks, which for an init fork is nothing.

## The number that is not the oid

Some relations have a filenode of zero. Those are the mapped catalogues, the handful of tables the server has to be able to find before it can read any table, and their file names come out of `pg_filenode.map` instead of out of `pg_class`.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -c "select relname, relfilenode, pg_relation_filepath(oid) from pg_class where relname in ('pg_class','pg_attribute','pg_database','pg_authid') order by relname" shop
   relname    | relfilenode | pg_relation_filepath 
--------------+-------------+----------------------
 pg_attribute |           0 | base/16384/1249
 pg_authid    |           0 | global/1260
 pg_class     |           0 | base/16384/1259
 pg_database  |           0 | global/1262
(4 rows)
```

Two of them are in `base`, one per database, and two are in `global`, shared by the whole cluster. That is the only difference the path shows, and it is the reason `pg_authid` is one file for the cluster while `pg_class` is one file per database.

A good share of the catalogue is mapped this way.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -tAq -c "select count(*) || ' of ' || (select count(*) from pg_class) from pg_class where relfilenode = 0" shop
208 of 421
```

For an ordinary table the filenode changes whenever the table is rewritten, and the simplest rewrite is `truncate`.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -q -c "truncate item" shop
```

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -c "select oid, relfilenode, pg_relation_filepath(oid) from pg_class where relname = 'item'" shop
  oid  | relfilenode | pg_relation_filepath 
-------+-------------+----------------------
 16385 |       18399 | base/16384/18399
(1 row)
```

The oid did not move and the filenode did. Anything that remembers a path rather than a name is now wrong, which is why a monitoring script that caches file paths has to look them up again after a vacuum full, a reindex, a truncate or an `alter table` that rewrites.

The old file is still there for the moment, truncated to nothing.

```console runnable
$ ls -l dd/base/16384 | awk '$9 ~ /^16385/ {print $5, $9}'
0 16385
```

## A file that outlives its table

That leftover is worth a demonstration of its own, because it explains a kind of disk space that appears to belong to nothing.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -q -c "create table gone as select g i from generate_series(1, 100) g" shop
```

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -tAq -c "select pg_relation_filepath('gone')" shop
base/16384/18403
```

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -q -c "drop table gone" shop
```

The table is gone from the catalogue, the transaction has committed, and the file is still in the directory at zero bytes.

```console runnable
$ ls -l dd/base/16384/18403 | awk '{print $5, $9}'
0 dd/base/16384/18403
```

It goes at the next checkpoint, which is the server's own cleanup point and not something the drop waits for.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -q -c "checkpoint" shop
```

```console runnable
$ ls dd/base/16384 | grep -cE '^18403'
0
```

For a table of a hundred rows that is a curiosity. For a dropped table of two hundred gigabytes the same rule means the space comes back at the next checkpoint rather than at the moment of the drop, and a `checkpoint` command is how you stop waiting.

## global and the control file

`global` is the shared half of the catalogue, the tables that are properties of the cluster rather than of one database, roles and tablespaces and databases themselves.

```console runnable
$ ls dd/global | wc -l
59
```

Two of its files are not tables at all.

```console runnable
$ ls -l dd/global/pg_control dd/global/pg_filenode.map | awk '{print $9, $5}'
dd/global/pg_control 8192
dd/global/pg_filenode.map 524
```

`pg_control` is 8192 bytes, one page, and it is the first thing a starting server reads and the last thing a stopping one writes. It holds the decisions that cannot be changed after `initdb`, which is why a program can read the block size out of a cluster that has no server running.

```console runnable
$ pg_controldata dd | grep -E 'cluster state|block size|checksum version|Bytes per WAL segment'
Database cluster state:               in production
Database block size:                  8192
WAL block size:                       8192
Bytes per WAL segment:                16777216
Data page checksum version:           1
```

## pg_wal and the three directories beside it

Restart the cluster with a handful of settings turned on, because several of the directories below stay empty until something asks for them.

```console runnable
$ pg_ctl -D dd -l dd.log -o "-p 5491 -k /home/learner/lab/dd-lab -c archive_mode=on -c archive_command=/bin/true -c summarize_wal=on -c logging_collector=on -c log_directory=log -c max_prepared_transactions=10 -c track_commit_timestamp=on" -m fast restart
waiting for server to shut down.... done
server stopped
waiting for server to start.... done
server started
```

`pg_wal` is the write ahead log, and it is the one directory where the file names are worth learning. A segment is sixteen megabytes and is named by a twenty four character hexadecimal string of a timeline and two halves of a log position.

```console runnable
$ ls dd/pg_wal | paste -sd' ' - | fold -s -w 88
000000010000000000000002 000000010000000000000003 archive_status summaries
```

```console runnable
$ ls -l dd/pg_wal | awk 'NR > 1 && $9 ~ /^0000/ {print $5, $9}'
16777216 000000010000000000000002
16777216 000000010000000000000003
```

The server reports the same files through a function, which is how a monitoring query counts them without a shell.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -c "select name, size from pg_ls_waldir() order by name" postgres
           name           |   size   
--------------------------+----------
 000000010000000000000002 | 16777216
 000000010000000000000003 | 16777216
(2 rows)
```

Three sizes are compiled in rather than configured, and the catalogue reports all three as read only settings.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -tAq -c "select current_setting('block_size'), current_setting('wal_segment_size'), current_setting('segment_size')" postgres
8192|16MB|1GB
```

One function turns a log position into the file that holds it, which is the translation every backup tool does.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -tAq -c "select pg_walfile_name(pg_current_wal_lsn())" postgres
000000010000000000000002
```

Switch to a fresh segment and force a checkpoint, so that the archiver and the summariser have something finished to write about.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -tAq -c "select pg_switch_wal()" postgres > /dev/null
```

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -q -c "checkpoint" postgres
```

With archiving on, a second directory beside the segments records which ones have been handed to the archive command. One empty file per segment, named after it.

```console runnable
$ ls dd/pg_wal/archive_status
000000010000000000000002.done
```

With WAL summarising on, a third directory records the block ranges each stretch of log touched, which is what an incremental backup reads instead of the log itself.

```console runnable
$ ls dd/pg_wal/summaries
0000000100000000022C0D8000000000022C0E50.summary
0000000100000000022C0E5000000000022C0EC8.summary
0000000100000000022C0EC80000000003000028.summary
```

## The transaction directories

Five directories hold the bookkeeping that makes a transaction a transaction. Each one is a set of pages addressed by transaction id, stored in files of 256 kilobytes named in hexadecimal, and a fresh cluster has exactly one file in each.

```console runnable
$ ls dd/pg_xact dd/pg_subtrans dd/pg_multixact/offsets dd/pg_multixact/members dd/pg_commit_ts
dd/pg_commit_ts:
0000

dd/pg_multixact/members:
0000

dd/pg_multixact/offsets:
0000

dd/pg_subtrans:
0000

dd/pg_xact:
0000
```

`pg_xact` is the commit status of every transaction, two bits each. `pg_subtrans` maps subtransactions to their parents. `pg_multixact` holds the two halves of the multixact machinery, which is how a row can be locked by several transactions at once. `pg_commit_ts` holds commit timestamps and is empty unless the setting that records them is on, which the restart above turned on.

The other five of these directories are empty on a cluster doing ordinary work, and that is the point.

```console runnable
$ find dd/pg_serial dd/pg_notify dd/pg_snapshots dd/pg_replslot dd/pg_twophase dd/pg_dynshmem dd/pg_logical -mindepth 1 | sort
dd/pg_logical/mappings
dd/pg_logical/replorigin_checkpoint
dd/pg_logical/snapshots
```

Only `pg_logical` has anything in it, two empty directories and a checkpoint file for replication origins. The rest fill up only under conditions worth knowing by name. Start with the one that most often surprises people.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -q -c "begin" -c "insert into item values (1, 'one', 'body')" -c "prepare transaction 'dd1'" shop
```

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -c "select gid, database, owner from pg_prepared_xacts" postgres
 gid | database |  owner  
-----+----------+---------
 dd1 | shop     | learner
(1 row)
```

A prepared transaction is a transaction that has been written down and left waiting for a second command to commit or roll it back. The catalogue knows about it, and the directory does not.

```console runnable
$ ls -A dd/pg_twophase | wc -l
0
```

The state file is written at the next checkpoint, not at the prepare, because until then the record in the log is enough.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -q -c "checkpoint" postgres
```

```console runnable
$ ls -l dd/pg_twophase | awk 'NR > 1 {print $5, $9}' | sed -E 's/[0-9A-F]{16}/<the xid in hex>/'
220 <the xid in hex>
```

Two hundred and twenty bytes, named after the transaction id in hexadecimal. Roll the transaction back and it goes.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -q -c "rollback prepared 'dd1'" shop
```

```console runnable
$ ls -A dd/pg_twophase | wc -l
0
```

A prepared transaction nobody finishes holds back vacuum for the whole cluster and survives a restart, which is exactly what it is designed to do and exactly why `pg_prepared_xacts` is on every health check.
## Slots, snapshots and temporary files

`pg_replslot` is the second of the directories that fills up only when asked. A replication slot is a promise to keep the log a replica has not read yet, and the promise is a directory.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -tAq -c "select slot_name from pg_create_physical_replication_slot('dd_slot')" postgres
dd_slot
```

```console runnable
$ ls dd/pg_replslot
dd_slot
```

```console runnable
$ ls -l dd/pg_replslot/dd_slot | awk 'NR > 1 {print $5, $9}'
200 state
```

Two hundred bytes of state per slot, and the slot's name is the directory name, which is how a forgotten slot is found. A slot nobody reads keeps `pg_wal` growing until the disk is full, and it is the single most common cause of a Postgres disk filling up, so drop this one before going on.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -tAq -c "select pg_drop_replication_slot('dd_slot')" postgres > /dev/null
```

`pg_snapshots` is the third. It holds a file per snapshot exported with `pg_export_snapshot`, which is how `pg_dump` runs several worker connections against the same instant. The files exist only while the exporting transaction is open and are named after the transaction, so an empty directory is the normal state.

The fourth is the interesting one, because it is about queries rather than about replication. A sort or a hash that does not fit in `work_mem` spills to files under `base/pgsql_tmp`, and the server will report them while they exist. Holding a cursor open is the way to look, since everything in one `psql` invocation is one session.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -q -c "set work_mem = '64kB'" -c "begin" -c "declare c cursor for select g from generate_series(1, 2000000) g order by g desc" -c "fetch 1 from c" -c "select count(*) as files, pg_size_pretty(sum(size)) as total from pg_ls_tmpdir()" -c "commit" shop
    g    
---------
 2000000
(1 row)

 files | total 
-------+-------
     2 | 57 MB
(1 row)
```

Fifty seven megabytes of temporary files for one sort, in two files named `pgsql_tmp` and the backend's process id and a sequence number. They are deleted when the transaction ends.

```console runnable
$ ls -A dd/base/pgsql_tmp | wc -l
0
```

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -tAq -c "select count(*) from pg_ls_tmpdir()" shop
0
```

A directory full of `pgsql_tmp` files on a cluster with no queries running is the signature of a server that crashed in the middle of one, and the server deletes them at the next start.

## Statistics and the log

`pg_stat` and `pg_stat_tmp` are both empty on a running server, and that catches people out.

```console runnable
$ ls -A dd/pg_stat dd/pg_stat_tmp
dd/pg_stat:

dd/pg_stat_tmp:
```

Statistics live in shared memory while the server is up. They are written to `pg_stat/pgstat.stat` at a clean shutdown and read back at the next start, which is why an immediate shutdown loses them. `pg_stat_tmp` is a leftover of the older design, where the statistics collector wrote a temporary file and everybody read it, and the setting that pointed at it is gone.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -c "show stats_temp_directory" postgres
ERROR:  unrecognized configuration parameter "stats_temp_directory"
```

The log is not in the data directory by default, but it can be, and when the collector is on the server writes down where it is putting things.

```console runnable
$ cat dd/current_logfiles | sed -E 's/postgresql-[-0-9_]+\.log/postgresql-YYYY-MM-DD_HHMMSS.log/'
stderr log/postgresql-YYYY-MM-DD_HHMMSS.log
```

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -tAq -c "select pg_current_logfile()" postgres | sed -E 's/postgresql-[-0-9_]+\.log/postgresql-YYYY-MM-DD_HHMMSS.log/'
log/postgresql-YYYY-MM-DD_HHMMSS.log
```

One more function lists that directory, which is how a query finds today's log file without knowing the naming pattern.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -c "select name from pg_ls_logdir()" postgres | sed -E 's/postgresql-[-0-9_]+\.log/postgresql-YYYY-MM-DD_HHMMSS.log/'
               name               
----------------------------------
 postgresql-YYYY-MM-DD_HHMMSS.log
(1 row)
```

## A table in another filesystem

`pg_tblspc` is the directory that makes one cluster span several disks. A tablespace is a directory somewhere else, and `pg_tblspc` holds a symbolic link to it named by the tablespace's oid.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -q -c "create tablespace extra location '/home/learner/lab/dd-lab/ts'" shop
```

```console runnable
$ ls -l dd/pg_tblspc | awk 'NR > 1 {print $9, $10, $11}'
18406 -> /home/learner/lab/dd-lab/ts
```

Inside the target directory the server makes one level named after the catalogue version, so that two major versions can share a tablespace location during an upgrade.

```console runnable
$ ls ts
PG_18_202506291
```

A table created there has a path that starts with the link rather than with `base`.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -q -c "create table far (i int) tablespace extra" shop
```

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -tAq -c "select pg_relation_filepath('far')" shop
pg_tblspc/18406/PG_18_202506291/16384/18407
```

```console runnable
$ find ts -type f | sort
ts/PG_18_202506291/16384/18407
```

Moving it back rewrites it, which means a new filenode and a file in the old place that goes at the next checkpoint, exactly as a drop does.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -q -c "alter table far set tablespace pg_default" shop
```

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -tAq -c "select pg_relation_filepath('far')" shop
base/16384/18410
```

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -q -c "checkpoint" shop
```

```console runnable
$ find ts -type f | sort
```

The two built in tablespaces have no location, because they are `base` and `global` inside the data directory and asking where they are is asking where the cluster is.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -c "select spcname, pg_tablespace_location(oid) from pg_tablespace order by oid" shop
  spcname   |   pg_tablespace_location    
------------+-----------------------------
 pg_default | 
 pg_global  | 
 extra      | /home/learner/lab/dd-lab/ts
(3 rows)
```

Drop the table and the tablespace again, in that order, because a tablespace with anything in it cannot be dropped.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -q -c "drop table far" -c "drop tablespace extra" shop
```

## Reading the directory through the server

Four functions read the data directory as the server sees it, which is the only way when the files belong to an account you do not have. They are restricted to superusers and to the roles granted the read server files privilege.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -c "select size, isdir from pg_stat_file('PG_VERSION')" postgres
 size | isdir 
------+-------
    3 | f
(1 row)
```

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -tAq -c "select pg_read_file('PG_VERSION')" postgres
18
```

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -tAq -c "select count(*) from pg_ls_dir('base/16384')" shop
310
```

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -c "select * from pg_ls_dir('pg_xact') as name" postgres
 name 
------
 0000
(1 row)
```

That is the whole set worth remembering. `pg_ls_dir` lists, `pg_stat_file` gives a size and the four timestamps, `pg_read_file` returns text and `pg_read_binary_file` returns bytes. `pg_ls_waldir`, `pg_ls_logdir`, `pg_ls_tmpdir` and `pg_ls_archive_statusdir` are the convenience wrappers for the four directories people actually ask about, and those four are available to the monitoring role rather than only to superusers.

## Taking a file away from a running server

This is the demonstration the lesson needs its own cluster for. Make a small table, note its file, and make sure the file is really on disk.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -q -c "create table reading as select g i, md5(g::text) h from generate_series(1, 500) g" shop
```

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -tAq -c "select pg_relation_filepath('reading')" shop
base/16384/18411
```

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -q -c "checkpoint" shop
```

Now remove it, which no sane person does on purpose and several people have done by accident with a cleanup script.

```console runnable
$ rm dd/base/16384/18411
```

The server does not notice until something reads the table.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -c "select count(*) from reading" shop
ERROR:  could not open file "base/16384/18411": No such file or directory
```

The error names the path relative to the data directory, which is the whole diagnosis in one line. The file is gone and the catalogue row is not, so the table exists and has no storage.

Putting an empty file back is enough to make the server function again.

```console runnable
$ touch dd/base/16384/18411
```

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -tAq -c "select count(*) from reading" shop
0
```

The rows are gone, of course. What the empty file buys is a server that can check point, vacuum and drop the relation instead of failing on it, which is the difference between losing one table and having a cluster that cannot write.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -q -c "checkpoint" shop
```

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -q -c "drop table reading" shop
```

The lesson to carry is the asymmetry. A missing file is a read error on one table, and the server keeps serving everything else. A missing or damaged `pg_control`, `pg_filenode.map` or `pg_xact` file is a cluster that will not start, because those are the files the startup reads before it can read anything else.

## What it all weighs

The server will say how large a database is, counting the files under its directory.

```console runnable
$ psql -h /home/learner/lab/dd-lab -p 5491 -c "select datname, pg_size_pretty(pg_database_size(oid)) as size from pg_database order by oid" postgres
  datname  |  size   
-----------+---------
 template1 | 7521 kB
 template0 | 7521 kB
 postgres  | 7678 kB
 shop      | 7734 kB
(4 rows)
```

Seven and a half megabytes for a database with nothing in it, which is the catalogue. The shell agrees to within a few kilobytes, the difference being the directory entries themselves.

```console runnable
$ du -sk dd/base/16384 | awk '{print $1}'
7756
```

Across the whole cluster the write ahead log is comparable to the data on a cluster this small, because the log is sixteen megabytes a segment whatever the database holds.

```console runnable
$ du -sk dd/base dd/global dd/pg_wal | awk '{print $2, $1}'
dd/base 30520
dd/global 556
dd/pg_wal 32808
```

```console runnable
$ du -sk dd | awk '{print $1}'
64076
```

Stop the cluster cleanly and three things change in the top level.

```console runnable
$ pg_ctl -D dd -m fast stop
waiting for server to shut down.... done
server stopped
```

```console runnable
$ ls -A dd | wc -l
25
```

```console runnable
$ ls -A dd | paste -sd' ' - | fold -s -w 88
PG_VERSION base current_logfiles global log pg_commit_ts pg_dynshmem pg_hba.conf 
pg_ident.conf pg_logical pg_multixact pg_notify pg_replslot pg_serial pg_snapshots 
pg_stat pg_stat_tmp pg_subtrans pg_tblspc pg_twophase pg_wal pg_xact 
postgresql.auto.conf postgresql.conf postmaster.opts
```

The pid file is gone, `postmaster.opts` stayed, and the statistics were written out.

```console runnable
$ ls -A dd/pg_stat
pgstat.stat
```

A directory with `postmaster.pid` in it and no process behind it is the signature of a crash, and a directory without one is a cluster that is really stopped. That is the pair every startup script checks.

## The same questions in MySQL

MySQL's data directory is the same idea with a different inventory, and it does not have one directory per anything except databases.

```console runnable
$ mysql -NB -e "select @@datadir, @@innodb_page_size, @@innodb_file_per_table"
/var/lib/mysql/	16384	1
```

The system tablespaces are four files at the top level, and their sizes are set by configuration rather than by content.

```console runnable
$ sudo ls -l /var/lib/mysql/ibdata1 /var/lib/mysql/ibtmp1 /var/lib/mysql/undo_001 /var/lib/mysql/undo_002 | awk '{print $9, $5}'
/var/lib/mysql/ibdata1 12582912
/var/lib/mysql/ibtmp1 12582912
/var/lib/mysql/undo_001 33554432
/var/lib/mysql/undo_002 33554432
```

Beside them are two directories with a hash in the name, which is InnoDB's way of saying that these are not databases, and the usual three system databases, which are.

```console runnable
$ sudo ls -dA '/var/lib/mysql/#innodb_redo' '/var/lib/mysql/#innodb_temp' /var/lib/mysql/mysql /var/lib/mysql/sys /var/lib/mysql/performance_schema /var/lib/mysql/binlog.index /var/lib/mysql/auto.cnf
/var/lib/mysql/#innodb_redo
/var/lib/mysql/#innodb_temp
/var/lib/mysql/auto.cnf
/var/lib/mysql/binlog.index
/var/lib/mysql/mysql
/var/lib/mysql/performance_schema
/var/lib/mysql/sys
```

```console runnable
$ mysql -NB -e "select @@innodb_data_file_path, @@innodb_undo_tablespaces, @@innodb_redo_log_capacity, @@innodb_temp_tablespaces_dir"
ibdata1:12M:autoextend	2	33554432	./#innodb_temp/
```

The redo log is a directory of thirty two files rather than a sequence of segments with meaningful names, and the temporary tablespaces are ten files that are recreated at every start.

```console runnable
$ sudo ls -A '/var/lib/mysql/#innodb_redo' | wc -l
32
```

```console runnable
$ sudo ls -A '/var/lib/mysql/#innodb_temp' | paste -sd' ' -
temp_1.ibt temp_10.ibt temp_2.ibt temp_3.ibt temp_4.ibt temp_5.ibt temp_6.ibt temp_7.ibt temp_8.ibt temp_9.ibt
```

A database is a directory and nothing else.

```console runnable
$ mysql -NB -e "create database dd_db"
```

```console runnable
$ sudo ls -A /var/lib/mysql/dd_db | wc -l
0
```

The files appear per table, and which files depends on the engine.

```console runnable
$ mysql dd_db -NB -e "create table t (i int primary key, s varchar(40)) engine = innodb"
```

```console runnable
$ mysql dd_db -NB -e "create table m (i int) engine = myisam"
```

```console runnable
$ sudo ls -A /var/lib/mysql/dd_db | sed -E 's/^m_[0-9]+\.sdi/m_<the table id>.sdi/' | paste -sd' ' -
m.MYD m.MYI m_<the table id>.sdi t.ibd
```

InnoDB is one file per table with the data and the indexes and the dictionary entry all inside it, which the catalogue confirms.

```console runnable
$ mysql -NB -e "select name, space_type, file_size from information_schema.innodb_tablespaces where name like 'dd_db%'"
dd_db/t	Single	114688
```

MyISAM is three, the rows, the indexes and a serialised dictionary whose name carries the table id, and that split is most of why MyISAM is not the default any more.

The undo tablespaces are visible in the same catalogue as everything else, which is where to look when they have grown.

```console runnable
$ mysql -NB -e "select file_name, file_type, total_extents * extent_size as bytes from information_schema.files where file_name like '%undo%' order by file_name"
./undo_001	UNDO LOG	33554432
./undo_002	UNDO LOG	33554432
```

Dropping the database removes the directory, with no equivalent of the leftover file Postgres keeps until a checkpoint.

```console runnable
$ mysql -NB -e "drop database dd_db"
```

```console runnable
$ sudo ls -A /var/lib/mysql | grep -c dd_db
0
```

## And in SQLite

In SQLite the data directory question has the shortest possible answer. One file.

```console runnable
$ sqlite3 sq/dd.db "create table t (i integer primary key, s text)" "insert into t values (1, 'a')"
```

```console runnable
$ ls -l sq/dd.db | awk '{print $5, $9}'
8192 sq/dd.db
```

Two pages of four kilobytes, one for the schema and one for the table. The format has a command of its own to read the header, which is the equivalent of `pg_controldata` on a cluster.

```console runnable
$ sqlite3 sq/dd.db ".dbinfo" | head -12
database page size:  4096
write format:        1
read format:         1
reserved bytes:      0
file change counter: 2
database page count: 2
freelist page count: 0
schema cookie:       1
schema format:       4
default cache size:  0
autovacuum top root: 0
incremental vacuum:  0
```

The same facts are available as pragmas, which is how a program asks.

```console runnable
$ sqlite3 sq/dd.db "pragma page_size" "pragma page_count" "pragma freelist_count"
4096
2
0
```

Write ahead log mode is the one case where SQLite has more than one file. The log and a shared memory index appear beside the database while a connection is open.

```console runnable
$ sqlite3 sq/dd.db ".output /dev/null" "pragma journal_mode = wal" "begin" "insert into t values (3, 'c')" ".shell ls -A /home/learner/lab/dd-lab/sq"
dd.db
dd.db-shm
dd.db-wal
```

```console runnable
$ ls -A sq
dd.db
```

The mode is a property of the file and survives, and the two extra files come and go with the connections.

```console runnable
$ sqlite3 sq/dd.db "pragma journal_mode"
wal
```

```console runnable
$ sqlite3 sq/dd.db ".output /dev/null" "insert into t values (4, 'd')" ".shell find /home/learner/lab/dd-lab/sq -type f -printf '%f %s\\n' | sort"
dd.db 8192
dd.db-shm 32768
dd.db-wal 4152
```

```console runnable
$ ls -A sq
dd.db

[rc 0]
```

Thirty two kilobytes of index and a log that grows with the transaction, both deleted by the last connection to close. That deletion is why write ahead log mode does not work on a network filesystem, and the single file in every other mode is why a SQLite database is something you can email.
## What to remember

A cluster is one directory. There is no registry anywhere else, which is why deleting the directory deletes the cluster and why copying it copies the cluster.

A data directory is mode 0700 and owned by the account the server runs as, and the server refuses to start on anything wider unless it was created with group access.

`PG_VERSION` is three bytes holding the major version, and it is what decides whether a given set of binaries may open the directory at all.

A freshly initialised cluster is twenty two entries, twenty four with a server running, and twenty one on Debian or Ubuntu because the three configuration files live under `/etc` there.

`postmaster.opts` is the command line the server was started with, replayed by a restart, which is why a restarted server keeps options nobody typed again.

`postgresql.auto.conf` is where `alter system` writes, it is read after the configuration file, and it is not meant to be edited by hand.

`base` holds one directory per database named by the database oid, and a database with no tables of its own is already about three hundred files because `create database` copies a template.

`pg_relation_filepath` gives the path of a relation relative to the data directory, and `oid2name` answers the same question from the shell in both directions.

A relation has up to four forks, the main one, the free space map, the visibility map and the init fork of an unlogged relation, written on disk as the filenode with `_fsm`, `_vm` and `_init` suffixes.

A table with a column that can exceed a page gets a TOAST table and its index, so one ordinary table can be six files.

The filenode is not the oid. It changes on every rewrite, so `truncate`, `vacuum full`, `reindex` and a rewriting `alter table` all invalidate a remembered path.

The mapped catalogues have a filenode of zero and their file names come from `pg_filenode.map`, which is how the server finds the catalogue before it can read the catalogue.

A dropped or truncated relation leaves a zero byte file behind until the next checkpoint, which is when the space actually comes back.

`global/pg_control` is one 8192 byte page holding the decisions `initdb` made, and it is readable without a server.

`pg_wal` holds sixteen megabyte segments named by a timeline and a log position in hexadecimal, and the segment size, the block size and the one gigabyte file segment size are compiled in rather than configured.

`pg_wal/archive_status` holds one empty file per archived segment and `pg_wal/summaries` holds the block ranges an incremental backup reads.

The five transaction directories are `pg_xact`, `pg_subtrans`, `pg_multixact`, `pg_commit_ts` and the two that stay empty, and each one is pages addressed by transaction id in files of 256 kilobytes.

`pg_twophase` is empty while a transaction is prepared and gains a 220 byte state file named after the transaction id only at the next checkpoint.

A replication slot is a directory under `pg_replslot` holding 200 bytes of state, and a slot nobody reads is the most common reason a Postgres disk fills up.

A sort or hash that exceeds `work_mem` spills to `base/pgsql_tmp` as `pgsql_tmp` plus the backend pid, and `pg_ls_tmpdir` reports them while they exist.

Statistics live in shared memory and are written to `pg_stat/pgstat.stat` only at a clean shutdown, which is why an immediate stop loses them and why both `pg_stat` and `pg_stat_tmp` are empty on a running server.

`pg_tblspc` holds one symbolic link per tablespace named by its oid, pointing at a directory with a catalogue version level inside it.

`pg_ls_dir`, `pg_stat_file` and `pg_read_file` read the directory through the server, which is the way in when the files belong to an account you are not.

Removing one relation's file under a running server is a read error on that one table and nothing else, while a damaged `pg_control`, `pg_filenode.map` or `pg_xact` is a cluster that will not start.

```quiz
id: dd-q1
question: A freshly initialised cluster has twenty two entries at the top level, and the packaged cluster on this machine has twenty one with a server running. What accounts for the difference?
options:
  - text: The packaged cluster keeps postgresql.conf, pg_hba.conf and pg_ident.conf under /etc, and gains postmaster.pid and postmaster.opts from being up.
    correct: true
  - text: The packaged cluster has fewer transaction directories because the packaging creates them on demand.
    why: Every one of the pg_ directories is created by initdb and exists on both clusters. The packaging does not touch them.
  - text: The packaged cluster stores pg_wal as a symbolic link, which does not count as an entry.
    why: A symbolic link is still an entry in the listing, and in any case the packaged cluster on this machine has pg_wal inside the directory.
  - text: The source cluster has an extra copy of PG_VERSION for each database.
    why: Each database directory under base does have its own PG_VERSION, but those are one level down and do not appear in the top level listing.
explain: Three configuration files move to /etc on Debian and Ubuntu, which is what the data_directory line in the configuration file makes possible, and a running server adds two files of its own.
```

```quiz
id: dd-q2
question: pg_relation_filepath on a table returns base/16384/16385. What is each of those three parts?
options:
  - text: The default tablespace, the oid of the database and the filenode of the relation.
    correct: true
  - text: The default tablespace, the oid of the schema and the oid of the relation.
    why: Schemas have no presence on disk at all, and the number is the filenode rather than the oid, which matters as soon as the table is rewritten.
  - text: The data directory, the oid of the relation and the page number.
    why: Pages are inside the file, not part of its name. A file larger than one gigabyte is split into numbered segments, but the first one has no suffix.
  - text: The tablespace oid, the database oid and the oid of the relation.
    why: base is the name of a directory rather than an oid, and the last part is the filenode. The two numbers agree on a table that has never been rewritten, which is why this is easy to believe.
explain: A relation in a real tablespace has a longer path that starts with pg_tblspc and the tablespace oid, and a relation in global has a two part path, so base and global are the special cases rather than the rule.
```

```quiz
id: dd-q3
question: A monitoring script records the path of a large table once and uses it for a week. What makes it wrong?
options:
  - text: Any rewrite of the table changes its filenode, so truncate, vacuum full, reindex and a rewriting alter table all move it to a new file.
    correct: true
  - text: The oid of the table changes when it is vacuumed, so the middle part of the path moves.
    why: The oid never changes while the table exists, and the middle part of the path is the database oid, which does not change either.
  - text: The path is only valid while the server is running, because it is computed from shared memory.
    why: The path comes from pg_class and pg_filenode.map, both of which are on disk. A stopped cluster has the same paths as a running one.
  - text: Nothing. A relation's file name is fixed for the life of the relation.
    why: That is true of the oid and not of the filenode. A single truncate is enough to break the assumption.
explain: The filenode is the name of the current storage rather than the identity of the relation, which is precisely what lets a rewrite be atomic.
```

```quiz
id: dd-q4
question: pg_class says relfilenode is 0 for pg_class itself. Where does its file name come from?
options:
  - text: From pg_filenode.map, a small file in each database directory and in global, because the server has to find these tables before it can read any table.
    correct: true
  - text: From pg_control, which records the filenode of every catalogue table.
    why: pg_control holds the decisions initdb made about the cluster. It knows nothing about individual relations.
  - text: From a compiled in constant, because the mapped catalogues can never be rewritten.
    why: They can be rewritten, by vacuum full or by a reindex, and the map file is what records the new filenode. A constant would make that impossible.
  - text: It has no file. Mapped catalogues live entirely in shared memory.
    why: They are ordinary tables on disk. Only the lookup from relation to file name is different.
explain: A filenode of zero is the catalogue saying to look in the map instead, and the map is 524 bytes, which is why it is one of the files a damaged cluster cannot recover from.
```

```quiz
id: dd-q5
question: A table is dropped and the disk usage does not change. What is happening?
options:
  - text: The file is truncated to zero and unlinked at the next checkpoint, so the space comes back then rather than at the drop.
    correct: true
  - text: The file is kept until the transaction that dropped it is older than any open snapshot.
    why: That rule governs row versions inside a table, not the file of a dropped relation. The drop itself is already committed.
  - text: The space is held by the free space map, which is deleted separately.
    why: The forks go with the main file. A free space map of a dropped table is a few kilobytes in any case.
  - text: The drop only marks the row in pg_class, and a vacuum of pg_class releases the file.
    why: The catalogue row is really gone at commit. Vacuuming pg_class reclaims space inside pg_class and has nothing to do with the dropped relation's file.
explain: The same rule covers truncate and a tablespace move, and typing checkpoint is how to stop waiting for it.
```

```quiz
id: dd-q6
question: pg_twophase is empty while pg_prepared_xacts shows a prepared transaction. Is something broken?
options:
  - text: No. The state file is written at the next checkpoint, because until then the record in the write ahead log is enough to recover it.
    correct: true
  - text: Yes. The transaction was prepared without the setting that enables two phase commit, so no file was written.
    why: With max_prepared_transactions at zero the prepare itself is refused. A row in pg_prepared_xacts means the setting is on.
  - text: No. Prepared transactions are only kept in shared memory and never on disk, which is why they do not survive a restart.
    why: They do survive a restart, which is the whole point of preparing. The log record is what makes that work before the checkpoint.
  - text: Yes. The file is written at prepare time and this one was deleted by a cleanup script.
    why: Nothing writes it at prepare time, so an empty directory immediately after a prepare is the normal state.
explain: After a checkpoint the directory holds a 220 byte file named after the transaction id in hexadecimal, and it goes when the transaction is committed or rolled back.
```

```quiz
id: dd-q7
question: Which directory, left to itself, is the most likely single cause of a full Postgres disk?
options:
  - text: pg_wal, because a replication slot in pg_replslot that nobody reads stops the server recycling segments.
    correct: true
  - text: pg_stat, because statistics accumulate for every table and index in the cluster.
    why: Statistics are in shared memory while the server runs and are one file of a few hundred kilobytes when it stops.
  - text: pg_subtrans, because a long running transaction with many subtransactions is never truncated.
    why: It is truncated at every checkpoint along with pg_xact, and the pages are two bits per transaction.
  - text: base/pgsql_tmp, because temporary files from crashed queries are never removed.
    why: They are removed when the transaction ends and, for the ones a crash left behind, at the next server start.
explain: Archiving that is failing does the same thing through a different mechanism, and both are visible in pg_replication_slots and pg_stat_archiver before the disk is full.
```

```quiz
id: dd-q8
question: Someone removes one table's file from a running cluster's base directory. What happens?
options:
  - text: Reading that table fails with a message naming the missing path, and everything else in the cluster carries on working.
    correct: true
  - text: The server shuts down immediately, because a missing file means the cluster is inconsistent.
    why: The server has no reason to doubt the rest of the directory. Only the backend that touched the relation sees an error.
  - text: The table reads as empty, because a missing file and an empty file are the same thing to the storage manager.
    why: A missing file is an error. Creating the file empty is what makes the table read as empty, which is the repair rather than the behaviour.
  - text: The server recreates the file from the write ahead log at the next checkpoint.
    why: Recovery replays changes onto existing files. Nothing in the log says how to rebuild a relation from nothing.
explain: The repair is to put an empty file back, which turns a cluster that cannot check point into one that can drop the broken relation, and the serious cases are the files the startup reads first.
```

```quiz
id: dd-q9
question: pg_stat and pg_stat_tmp are both empty on a running server. Where are the statistics?
options:
  - text: In shared memory, written to pg_stat/pgstat.stat at a clean shutdown and read back at the next start.
    correct: true
  - text: In pg_stat_tmp, which the shell cannot list because the collector holds it open.
    why: An open file is still listed. pg_stat_tmp is a leftover of the older design and the setting that pointed at it no longer exists.
  - text: In the catalogue, in tables under the pg_catalog schema that the pg_stat views read.
    why: The pg_stat views read functions backed by shared memory, not tables. That is why their contents vanish on an immediate stop.
  - text: In the log, which is why the logging collector has to be on for statistics to work.
    why: The two are unrelated. Statistics are collected whether or not anything is written to a log file.
explain: This is also why an immediate shutdown loses every counter while a fast one keeps them, and why the file appears in the directory only after the server has gone.
```
```task
id: dd-tour
title: "A directory of your own, start to stop"
goal: |
  Make a cluster with `initdb`, look at its directory before it starts, while it is up and after a clean stop. Write four files.

  1. `made.txt` -- one line with three fields, the contents of the version file, the mode of the directory in octal, and the number of entries in it, read from the cluster before anything starts it.
  2. `up.txt` -- one line with two fields, the number of entries with the server running counted from the shell, and the same count asked of the server.
  3. `shop.txt` -- one line with two fields, the oid of a database called `tour` created on that cluster, and the number of files in its directory under `base`.
  4. `stop.txt` -- one line with two fields, the number of entries after a clean stop, and the name of the one file that is now in `pg_stat`.
folder: /home/learner/lab/dd-lab/tour
setup: |
  mkdir -p /home/learner/lab/dd-lab/tour
  rm -f /home/learner/lab/dd-lab/tour/made.txt /home/learner/lab/dd-lab/tour/up.txt /home/learner/lab/dd-lab/tour/shop.txt /home/learner/lab/dd-lab/tour/stop.txt /home/learner/lab/dd-lab/tour/a.log
hints:
  - 'Dot entries are not shown by a plain listing, and a data directory has none before it starts, so use the flag that shows them and the counts will still be right later.'
  - 'A cluster of your own needs a port and a socket directory nobody else is using, and the socket directory can be this folder.'
  - 'The server counts its own directory with pg_ls_dir and a dot, which is the same number the shell gives.'
  - 'A clean stop writes the statistics file and leaves the options file behind, so only the pid file goes.'
checks:
  - name: three facts before the first start
    run: cd /home/learner/lab/dd-lab/tour && test -s made.txt && cat made.txt
    expect: |
      18 700 22
  - name: the same count from both sides
    run: cd /home/learner/lab/dd-lab/tour && test -s up.txt && cat up.txt
    expect: |
      24 24
  - name: a new database on disk
    run: cd /home/learner/lab/dd-lab/tour && test -s shop.txt && cat shop.txt
    expect: |
      16384 300
  - name: what a clean stop leaves
    run: cd /home/learner/lab/dd-lab/tour && test -s stop.txt && cat stop.txt
    expect: |
      23 pgstat.stat
solution: |
  cd /home/learner/lab/dd-lab/tour
  rm -f made.txt up.txt shop.txt stop.txt a.log
  if [ -f a/postmaster.pid ]; then pg_ctl -D a -m immediate stop > /dev/null; fi
  rm -rf a
  initdb -D a -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  { cat a/PG_VERSION; stat -c '%a' a; ls -A a | wc -l; } | paste -sd' ' > made.txt
  pg_ctl -D a -l a.log -o "-p 5492 -k /home/learner/lab/dd-lab/tour" start > /dev/null
  { ls -A a | wc -l; psql -h /home/learner/lab/dd-lab/tour -p 5492 -tAq -c "select count(*) from pg_ls_dir('.')" postgres; } | paste -sd' ' > up.txt
  createdb -h /home/learner/lab/dd-lab/tour -p 5492 tour
  { psql -h /home/learner/lab/dd-lab/tour -p 5492 -tAq -c "select oid from pg_database where datname = 'tour'" postgres; ls a/base/16384 | wc -l; } | paste -sd' ' > shop.txt
  pg_ctl -D a -m fast stop > /dev/null
  { ls -A a | wc -l; ls -A a/pg_stat; } | paste -sd' ' > stop.txt
```

```task
id: dd-file
title: "From a table to a file and back"
goal: |
  On a cluster of your own, find the file one table lives in, measure its forks, go from the file name back to the table, and then rewrite the table and watch the old file go. Write four files.

  1. `path.txt` -- one line with two fields, the path the server reports for a table `t` holding five thousand rows, and the size of that file in bytes read from the shell.
  2. `forks.txt` -- one line with three fields, the sizes of the main fork, the free space map and the visibility map after a vacuum with analyze.
  3. `names.txt` -- one line with two fields, the filenode `oid2name` reports for the table, and the table name `oid2name` reports when given that filenode.
  4. `moved.txt` -- one line with two fields, the number of files still named after the old filenode immediately after a `truncate`, and the number after a `checkpoint`.
folder: /home/learner/lab/dd-lab/file
setup: |
  mkdir -p /home/learner/lab/dd-lab/file
  rm -f /home/learner/lab/dd-lab/file/path.txt /home/learner/lab/dd-lab/file/forks.txt /home/learner/lab/dd-lab/file/names.txt /home/learner/lab/dd-lab/file/moved.txt /home/learner/lab/dd-lab/file/b.log
hints:
  - 'The path pg_relation_filepath returns is relative to the data directory, so the shell needs the directory name in front of it.'
  - 'The size function takes a second argument naming the fork, and the two maps do not exist until a vacuum makes them.'
  - 'Both directions of oid2name print a two line header, so keep only the lines whose first field is a number.'
  - 'Count the old file with an exact line match on the filenode, before the checkpoint and after it.'
checks:
  - name: the path and the size agree
    run: cd /home/learner/lab/dd-lab/file && test -s path.txt && cat path.txt
    expect: |
      base/16384/16385 344064
  - name: three forks after a vacuum
    run: cd /home/learner/lab/dd-lab/file && test -s forks.txt && cat forks.txt
    expect: |
      344064 24576 8192
  - name: both directions through oid2name
    run: cd /home/learner/lab/dd-lab/file && test -s names.txt && cat names.txt
    expect: |
      16385 t
  - name: the old file before and after a checkpoint
    run: cd /home/learner/lab/dd-lab/file && test -s moved.txt && cat moved.txt
    expect: |
      1 0
solution: |
  cd /home/learner/lab/dd-lab/file
  rm -f path.txt forks.txt names.txt moved.txt b.log
  if [ -f b/postmaster.pid ]; then pg_ctl -D b -m immediate stop > /dev/null; fi
  rm -rf b
  initdb -D b -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  pg_ctl -D b -l b.log -o "-p 5493 -k /home/learner/lab/dd-lab/file" start > /dev/null
  createdb -h /home/learner/lab/dd-lab/file -p 5493 parts
  psql -h /home/learner/lab/dd-lab/file -p 5493 -q -c "create table t (i int primary key, h text)" parts
  psql -h /home/learner/lab/dd-lab/file -p 5493 -q -c "insert into t select g, md5(g::text) from generate_series(1, 5000) g" parts
  P=$(psql -h /home/learner/lab/dd-lab/file -p 5493 -tAq -c "select pg_relation_filepath('t')" parts)
  { echo $P; stat -c '%s' b/$P; } | paste -sd' ' > path.txt
  psql -h /home/learner/lab/dd-lab/file -p 5493 -q -c "vacuum (analyze) t" parts
  psql -h /home/learner/lab/dd-lab/file -p 5493 -tAq -c "select pg_relation_size(oid) || ' ' || pg_relation_size(oid, 'fsm') || ' ' || pg_relation_size(oid, 'vm') from pg_class where relname = 't'" parts > forks.txt
  N=$(oid2name -H /home/learner/lab/dd-lab/file -p 5493 -U learner -d parts -t t | awk '$1 ~ /^[0-9]+$/ { print $1 }')
  { echo $N; oid2name -H /home/learner/lab/dd-lab/file -p 5493 -U learner -d parts -f $N | awk '$1 ~ /^[0-9]+$/ { print $2 }'; } | paste -sd' ' > names.txt
  psql -h /home/learner/lab/dd-lab/file -p 5493 -q -c "truncate t" parts
  { ls b/base/16384 | grep -cx "$N"; psql -h /home/learner/lab/dd-lab/file -p 5493 -q -c "checkpoint" parts; ls b/base/16384 | grep -cx "$N"; } | paste -sd' ' > moved.txt
  pg_ctl -D b -m fast stop > /dev/null
```

```task
id: dd-dirs
title: "The directories that are empty until they are not"
goal: |
  Make three of the quiet directories fill up on a cluster of your own, then take a file away from the running server and put it back. Write four files.

  1. `slot.txt` -- one line with two fields, the number of entries in `pg_replslot` after creating a physical replication slot, and the size in bytes of the state file inside it.
  2. `twophase.txt` -- one line with three fields, the number of entries in `pg_twophase` immediately after preparing a transaction, after a `checkpoint`, and after rolling the prepared transaction back.
  3. `temp.txt` -- one line with two fields, the number of temporary files a sort reports while a cursor over it is still open, and the number once the transaction has committed.
  4. `broken.txt` -- one line with two fields, the exit status of a count over a table whose file has just been removed, and the count that same query returns once an empty file has been put back.
folder: /home/learner/lab/dd-lab/dirs
setup: |
  mkdir -p /home/learner/lab/dd-lab/dirs
  rm -f /home/learner/lab/dd-lab/dirs/slot.txt /home/learner/lab/dd-lab/dirs/twophase.txt /home/learner/lab/dd-lab/dirs/temp.txt /home/learner/lab/dd-lab/dirs/broken.txt /home/learner/lab/dd-lab/dirs/c.log /home/learner/lab/dd-lab/dirs/e1
hints:
  - 'Preparing a transaction needs the setting that allows them, which is zero by default, and options can be handed to the server at start time.'
  - 'The state file of a prepared transaction is written at a checkpoint rather than at the prepare, so the first of the three counts is the surprising one.'
  - 'Everything in one psql invocation is one session, so a begin, a cursor, a fetch and a query about temporary files can be four options on the same command line.'
  - 'A small work memory setting is what makes a sort of two million rows spill, and the files are gone the moment the transaction ends.'
checks:
  - name: one slot on disk
    run: cd /home/learner/lab/dd-lab/dirs && test -s slot.txt && cat slot.txt
    expect: |
      1 200
  - name: three counts around a prepared transaction
    run: cd /home/learner/lab/dd-lab/dirs && test -s twophase.txt && cat twophase.txt
    expect: |
      0 1 0
  - name: temporary files during and after
    run: cd /home/learner/lab/dd-lab/dirs && test -s temp.txt && cat temp.txt
    expect: |
      2 0
  - name: a missing file and an empty one
    run: cd /home/learner/lab/dd-lab/dirs && test -s broken.txt && cat broken.txt
    expect: |
      1 0
solution: |
  cd /home/learner/lab/dd-lab/dirs
  rm -f slot.txt twophase.txt temp.txt broken.txt c.log e1
  if [ -f c/postmaster.pid ]; then pg_ctl -D c -m immediate stop > /dev/null; fi
  rm -rf c
  initdb -D c -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  pg_ctl -D c -l c.log -o "-p 5494 -k /home/learner/lab/dd-lab/dirs -c max_prepared_transactions=10" start > /dev/null
  createdb -h /home/learner/lab/dd-lab/dirs -p 5494 bits
  psql -h /home/learner/lab/dd-lab/dirs -p 5494 -tAq -c "select slot_name from pg_create_physical_replication_slot('t_slot')" postgres > /dev/null
  { ls -A c/pg_replslot | wc -l; stat -c '%s' c/pg_replslot/t_slot/state; } | paste -sd' ' > slot.txt
  psql -h /home/learner/lab/dd-lab/dirs -p 5494 -q -c "create table k (i int)" bits
  psql -h /home/learner/lab/dd-lab/dirs -p 5494 -q -c "begin" -c "insert into k values (1)" -c "prepare transaction 'tx1'" bits
  { ls -A c/pg_twophase | wc -l; psql -h /home/learner/lab/dd-lab/dirs -p 5494 -q -c "checkpoint" postgres; ls -A c/pg_twophase | wc -l; psql -h /home/learner/lab/dd-lab/dirs -p 5494 -q -c "rollback prepared 'tx1'" bits; ls -A c/pg_twophase | wc -l; } | paste -sd' ' > twophase.txt
  { psql -h /home/learner/lab/dd-lab/dirs -p 5494 -tAq -c "set work_mem = '64kB'" -c "begin" -c "declare cc cursor for select g from generate_series(1, 2000000) g order by g desc" -c "fetch 1 from cc" -c "select count(*) from pg_ls_tmpdir()" -c "commit" bits | tail -1; psql -h /home/learner/lab/dd-lab/dirs -p 5494 -tAq -c "select count(*) from pg_ls_tmpdir()" bits; } | paste -sd' ' > temp.txt
  psql -h /home/learner/lab/dd-lab/dirs -p 5494 -q -c "create table bust as select g i from generate_series(1, 50) g" bits
  psql -h /home/learner/lab/dd-lab/dirs -p 5494 -q -c "checkpoint" bits
  PB=$(psql -h /home/learner/lab/dd-lab/dirs -p 5494 -tAq -c "select pg_relation_filepath('bust')" bits)
  rm c/$PB
  psql -h /home/learner/lab/dd-lab/dirs -p 5494 -tAq -c "select count(*) from bust" bits > /dev/null 2>&1; echo $? > e1
  touch c/$PB
  { cat e1; psql -h /home/learner/lab/dd-lab/dirs -p 5494 -tAq -c "select count(*) from bust" bits; } | paste -sd' ' > broken.txt
  rm -f e1
  pg_ctl -D c -m fast stop > /dev/null
```
