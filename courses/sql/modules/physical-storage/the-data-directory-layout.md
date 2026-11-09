---
id: the-data-directory-layout
title: "The data directory layout"
summary: "Map a database and a table to files under the data directory, read the control file, and say what each top level directory holds."
minutes: 45
objectives:
  - "Turn a table name into a path under the data directory, and back."
  - "Say what base, global, pg_wal, pg_xact and pg_tblspc hold."
  - "Read the control file and the configuration files of a cluster you started yourself."
  - "Say what a clean stop writes that a crash does not, and what the other two engines keep instead."
---

Every module so far has asked the server questions. This module opens the directory the answers are kept in.

A cluster is a directory. One `initdb` makes it, one `postgres` process opens it, and everything the server knows lives inside it: a file per table, a file per index, a file per TOAST table, a control file that says which build wrote it, the write ahead log, and the configuration the server read at startup. There is no hidden state anywhere else. Copy the directory while the server is stopped and you have copied the cluster.

This lesson walks the directory top down and keeps a running translation in both directions: from a table name to the file holding its rows, and from a path on disk back to the relation it belongs to. The next lessons in this module read inside those files, so the point of this one is to find the file at all. The sizes and the names you see here are also what [[backup-and-restore]] copies and what [[monitoring]] watches fill up.

## The lab

The course cluster's directory belongs to the `postgres` account and the learner may not read it, which is the usual arrangement on a packaged install.

```console runnable
$ mkdir -p /home/learner/lab/dd && cd /home/learner/lab/dd && echo "a folder of our own"
a folder of our own
```

```console runnable
$ ls -ld /var/lib/postgresql/18/main | awk '{print $1, $3, $4, $9}'
drwx------ postgres postgres /var/lib/postgresql/18/main
```

The mode is `drwx------`, which is what the server itself insists on: `postgres` refuses to start if the data directory is group or world readable. The owner and group are the `postgres` account, and the learner is not in it.

```console runnable
$ ls -1 /var/lib/postgresql/18/main 2>&1 | head -2
ls: cannot open directory '/var/lib/postgresql/18/main': Permission denied
```

So this lesson works in a cluster of our own, on a port of its own, where every file is ours to read.

```console runnable
$ W=/home/learner/lab/dd && D=$W/pgd && echo "so the cluster this lesson reads is one of our own, where every file is ours"
so the cluster this lesson reads is one of our own, where every file is ours
```

```console runnable
$ initdb -D $D -U learner --auth=trust -E UTF8 > initdb.log 2>&1 && echo "initdb exit $?"
initdb exit 0
```

`initdb` prints seventeen lines of progress and then the three commands you would use to start the server. It has created the whole directory in one go.

```console runnable
$ grep -c . initdb.log
17
```

```console runnable
$ pg_ctl -D $D -l $W/lab.log -o "-p 5495 -c log_line_prefix= -c autovacuum=off -c unix_socket_directories=$W" start
waiting for server to start.... done
server started
```

```console runnable
$ Q="psql -w -X -h $W -p 5495 -d postgres" && $Q -tAc "select current_setting('port'), version() like 'PostgreSQL 18%'"
5495|t
```

## What is at the top

Twenty four entries, seventeen of them directories.

```console runnable
$ ls -1 $D | wc -l
24
```

```console runnable
$ ls -1 $D
PG_VERSION
base
global
pg_commit_ts
pg_dynshmem
pg_hba.conf
pg_ident.conf
pg_logical
pg_multixact
pg_notify
pg_replslot
pg_serial
pg_snapshots
pg_stat
pg_stat_tmp
pg_subtrans
pg_tblspc
pg_twophase
pg_wal
pg_xact
postgresql.auto.conf
postgresql.conf
postmaster.opts
postmaster.pid
```

```console runnable
$ ls -1d $D/*/ | wc -l
17
```

Three of those names are files you can read as text, and the rest are directories or binary. The first is one line long.

```console runnable
$ cat $D/PG_VERSION
18
```

`PG_VERSION` holds the major version as text, and it is the coarsest of the two version checks a server does before opening the directory: if this file says anything other than the version of the binary, the server refuses before reading another byte. [[the-catalogs]] used that refusal to demonstrate the gate.

## The two files the postmaster writes

```console runnable
$ cat $D/postmaster.opts
/usr/lib/postgresql/18/bin/postgres "-D" "/home/learner/lab/dd/pgd" "-p" "5495" "-c" "log_line_prefix=" "-c" "autovacuum=off" "-c" "unix_socket_directories=/home/learner/lab/dd"
```

`postmaster.opts` is the command line the running server was started with, written so that `pg_ctl restart` can repeat it. Every `-c` we passed is in there.

```console runnable
$ sed -e '1s/.*/<postmaster pid>/' -e '3s/.*/<start time epoch>/' -e '7s/.*/<shared memory key and id>/' $D/postmaster.pid
<postmaster pid>
/home/learner/lab/dd/pgd
<start time epoch>
5495
/home/learner/lab/dd
localhost
<shared memory key and id>
ready   
```

`postmaster.pid` is eight lines, and in order they are the postmaster's process id, the data directory, the start time as a unix epoch, the port, the first socket directory, the listen address, the shared memory key and segment id, and a status word. Three of those lines differ on every start, so they are masked above.

```console runnable
$ wc -l < $D/postmaster.pid
8
```

The pid file is also a lock. A second `postgres` on the same directory reads it, finds a live process, and refuses. Its existence is how `pg_ctl status` answers, and it is the file that disappears on a clean shutdown.

## How big the whole thing is

```console runnable
$ du -sk $D | cut -f1
39884
```

About forty megabytes for a cluster with no data in it. Three directories account for nearly all of it.

```console runnable
$ du -sk $D/base $D/global $D/pg_wal | sed "s#$D/##"
22760	base
556	global
16396	pg_wal
```

`base` is the databases, `global` is the tables shared by all of them, and `pg_wal` is one sixteen megabyte write ahead log segment. Those three are the lesson's three sections.

## A database is a directory

```console runnable
$ $Q -tAc "select oid, datname from pg_database order by oid"
1|template1
4|template0
5|postgres
```

Three databases, with the oids a fresh cluster always has: `template1` is 1, `template0` is 4, and `postgres` is 5. Those numbers are assigned by hand in the source tree, which is why they are the same on every cluster of this version.

```console runnable
$ ls -1 $D/base
1
4
5
```

The directory names under `base` are those oids. A database is a directory whose name is its oid, and `createdb` copies a template directory into a new one.

```console runnable
$ du -sk $D/base/1 $D/base/4 $D/base/5 | sed "s#$D/base/#database #"
7532	database 1
7532	database 4
7692	database 5
```

The two templates are the same size because `template0` is a copy of `template1` with nothing added, and `postgres` is slightly larger than both because `initdb` ran the information schema script in it as well.

Inside one of them are three hundred and one files, which is more than there are relations.

```console runnable
$ ls -1 $D/base/5 | wc -l
301
```

```console runnable
$ $Q -tAc "select count(*) from pg_class where relfilenode <> 0"
207
```

```console runnable
$ ls -1 $D/base/5 | grep -c "_fsm$"
37
```

```console runnable
$ ls -1 $D/base/5 | grep -c "_vm$"
37
```

```console runnable
$ ls -1 $D/base/5 | grep -v "^[0-9]"
PG_VERSION
pg_filenode.map
pg_internal.init
```

The arithmetic closes like this.

```console runnable
$ $Q -tAc "select count(*) filter (where n ~ '^[0-9]+$') as named_by_a_number, count(*) filter (where n like '%_fsm') as free_space_maps, count(*) filter (where n like '%_vm') as visibility_maps, count(*) filter (where not n ~ '^[0-9]+(_fsm|_vm)?$') as named_files, count(*) as in_all from pg_ls_dir('base/5') as n"
224|37|37|3|301
```

Two hundred and twenty four of the names are plain numbers, each one a relation's main file. Thirty seven are free space maps and thirty seven are visibility maps, which the next section explains. The three remaining names are `PG_VERSION` again, per database, `pg_filenode.map` for the relations whose file number is not in the catalogue, and `pg_internal.init`, a cache of the catalogue rows the server needs before it can read the catalogue.

```console runnable
$ $Q -tAc "select (select count(*) from pg_class where not relisshared and relfilenode <> 0) as relations_with_a_file_number, (select count(*) from pg_class where not relisshared and relfilenode = 0 and relkind in ('r', 'i', 't')) as mapped_relations_in_this_database, (select count(*) from pg_ls_dir('base/5') as n where n ~ '^[0-9]+$') = (select count(*) from pg_class where not relisshared and (relfilenode <> 0 or relkind in ('r', 'i', 't'))) as the_two_together_are_every_numbered_file"
207|17|t
```

The two hundred and twenty four numbered files are the two hundred and seven relations whose `relfilenode` is a real number, plus the seventeen mapped ones. Mapped relations are the subject of the `global` section below.

## A table is a file

```console runnable
$ $Q -c "create table dd_t (id int primary key, note text, body text)" -c "insert into dd_t select g, 'row ' || g, repeat('x', 40) from generate_series(1, 2000) g"
CREATE TABLE
INSERT 0 2000
```

```console runnable
$ $Q -tAc "select pg_relation_filepath('dd_t')"
base/5/16384
```

That is the answer to the lesson's first question. The path is relative to the data directory, the first component is `base`, the second is the database oid, and the third is the relation's file number.

```console runnable
$ $Q -tAc "select pg_relation_filepath('dd_t') = 'base/5/' || relfilenode::text as the_path_is_the_database_then_the_file from pg_class where oid = 'dd_t'::regclass"
t
```

The file number is the `relfilenode` column of `pg_class`, which [[the-catalogs]] read from the other side. For a freshly created table it happens to equal the oid.

```console runnable
$ $Q -tAc "select relfilenode = oid as the_file_number_is_the_oid_for_a_fresh_table from pg_class where oid = 'dd_t'::regclass"
t
```

Those two numbers part company later, and the rest of this section is about when.

```console runnable
$ R=$($Q -tAc "select pg_relation_filepath('dd_t')") && ls -l $D/$R | awk '{print $5, "bytes"}'
172032 bytes
```

```console runnable
$ $Q -tAc "select pg_relation_size('dd_t') as the_server_says, pg_relation_size('dd_t') / 8192 as pages"
172032|21
```

Two thousand rows of about eighty bytes each come to twenty one pages of eight kilobytes, and the server's own `pg_relation_size` agrees with `ls` to the byte, because it is the same number read a different way.

A single file does not grow past one gigabyte. Past that the server opens another.

```console runnable
$ $Q -tAc "select 131072::bigint * 8192 / 1024 / 1024 / 1024 as a_segment_in_gigabytes, 'the second segment of this file would be called ' || basename || '.1' as and_so_on from (select basename from (select substring('$R' from '[0-9]+$') as basename) x) y"
1|the second segment of this file would be called 16384.1
```

The segments after the first carry a suffix, so a three gigabyte table is three files named `16384`, `16384.1` and `16384.2`. Nothing in this lesson gets that large, so there is one.

```console runnable
$ ls -1 $D/base/5 | grep "^$(basename $R)" | sed "s/^$(basename $R)/<the file number>/"
<the file number>
<the file number>_fsm
```

## The other forks

A relation is not one file. Beside the main fork there are up to three more, and a `vacuum` creates two of them.

```console runnable
$ $Q -c "vacuum dd_t"
VACUUM
```

```console runnable
$ ls -1 $D/base/5 | grep "^$(basename $R)" | sed "s/^$(basename $R)/<the file number>/"
<the file number>
<the file number>_fsm
<the file number>_vm
```

```console runnable
$ ls -l $D/${R}_fsm $D/${R}_vm | awk '{print $5}'
24576
8192
```

```console runnable
$ $Q -tAc "select pg_relation_size('dd_t', 'main') as main, pg_relation_size('dd_t', 'fsm') as fsm, pg_relation_size('dd_t', 'vm') as vm"
172032|24576|8192
```

`_fsm` is the free space map, three pages here, which records roughly how much room is left on each page so an insert can find somewhere to put a row without reading the table. `_vm` is the visibility map, one page, two bits per page of the table, saying whether every row on that page is visible to everyone and whether every row is frozen. The next lessons of this module read both of them bit by bit.

The fourth fork is the initialisation fork, named `_init`, and it exists only for unlogged relations: it is the empty version of the relation that recovery copies over the real one after a crash.

`pg_relation_size` takes the fork name as its second argument, which is how the sizes above were read from the server rather than from `ls`.

## The index, the TOAST table, and the total

```console runnable
$ $Q -tAc "select pg_relation_filepath('dd_t_pkey') = 'base/5/' || (select relfilenode from pg_class where oid = 'dd_t_pkey'::regclass)::text as an_index_is_a_file_of_its_own"
t
```

An index is a relation with a file of its own in the same directory, with its own file number and no relation in the name.

```console runnable
$ $Q -tAc "select reltoastrelid <> 0 as there_is_a_toast_table from pg_class where oid = 'dd_t'::regclass"
t
```

```console runnable
$ $Q -tAc "select pg_relation_filepath(reltoastrelid) = 'base/5/' || (select relfilenode from pg_class c2 where c2.oid = c.reltoastrelid)::text as and_it_is_a_file_of_its_own from pg_class c where c.oid = 'dd_t'::regclass"
t
```

So is the TOAST table, which the TOAST lesson of this module reads in detail. It is a relation in the `pg_toast` schema with a file of its own, and it has its own index, which means one ordinary table with a text column is already five files before any fork is counted.

```console runnable
$ $Q -tAc "select pg_total_relation_size('dd_t') = pg_relation_size('dd_t') + pg_relation_size('dd_t', 'fsm') + pg_relation_size('dd_t', 'vm') + pg_relation_size('dd_t_pkey') + pg_total_relation_size((select reltoastrelid from pg_class where oid = 'dd_t'::regclass)) as the_total_is_the_sum_of_the_parts"
t
```

`pg_total_relation_size` is the sum of all of it: the main fork, the maps, every index, and the TOAST table with its own index. Checking the sum by hand is worth doing once, because the difference between `pg_relation_size` and `pg_total_relation_size` is the usual reason two monitoring queries disagree about how big a table is.

## A truncate is a new file

```console runnable
$ $Q -c "truncate dd_t" -tAc "select pg_relation_size('dd_t')"
TRUNCATE TABLE
0
```

```console runnable
$ $Q -tAc "select pg_relation_filepath('dd_t') <> '$R' as the_truncate_gave_it_a_new_file"
t
```

`truncate` does not empty the file. It creates a new one, records the switch in the catalogue, and leaves the old file to be deleted when the transaction commits. That is why a truncate of a huge table is instant and a `delete` of every row is not, and it is why the file number is not a stable identifier for a relation: `truncate`, `cluster`, `vacuum full` and a rewriting `alter table` all change it, while the oid stays.

## global, and the relations with no file number

```console runnable
$ ls -1 $D/global | wc -l
59
```

```console runnable
$ ls -1 $D/global | head -12
1213
1213_fsm
1213_vm
1214
1232
1233
1260
1260_fsm
1260_vm
1261
1261_fsm
1261_vm
```

```console runnable
$ ls -1 $D/global | grep -v "^[0-9]"
pg_control
pg_filenode.map
pg_internal.init
```

The files in `global` belong to the relations that are shared by every database in the cluster: the roles, the databases themselves, the tablespaces, the shared dependency table. There is one directory for them because there is one copy of them.

```console runnable
$ $Q -tAc "select count(*) filter (where n ~ '^[0-9]+$') as named_by_a_number, count(*) filter (where n like '%_fsm') as free_space_maps, count(*) filter (where n like '%_vm') as visibility_maps, count(*) filter (where not n ~ '^[0-9]+(_fsm|_vm)?$') as named_files from pg_ls_dir('global') as n"
46|5|5|3
```

```console runnable
$ $Q -tAc "select (select count(*) from pg_ls_dir('global') as n where n ~ '^[0-9]+$') = (select count(*) from pg_class where relisshared) as every_shared_relation_has_one_file_here"
t
```

```console runnable
$ $Q -tAc "select count(*) from pg_class where relisshared"
46
```

Forty six shared relations, forty six numbered files. The three named files are `pg_control`, which the next section is about, and the same `pg_filenode.map` and `pg_internal.init` that `base/5` has.

```console runnable
$ $Q -tAc "select pg_relation_filepath('pg_database') as a_shared_catalogue, (select relfilenode from pg_class where oid = 'pg_database'::regclass) as its_file_number_column"
global/1262|0
```

A shared catalogue's path begins with `global`, and its `relfilenode` is zero. Zero means the file number is not in the catalogue at all.

```console runnable
$ $Q -tAc "select pg_relation_filepath('pg_class') as a_mapped_one_per_database, (select relfilenode from pg_class where oid = 'pg_class'::regclass) as its_file_number_column"
base/5/1259|0
```

The same is true of a handful of per database catalogues. The reason is circular: to read `pg_class` the server must already know which file `pg_class` is in, and it cannot ask `pg_class`. So those relations are mapped, and the mapping lives in a small binary file that the server can read before it has opened anything.

```console runnable
$ ls -l $D/global/pg_filenode.map $D/base/5/pg_filenode.map | awk '{print $5, $9}' | sed "s#$D/##"
524 base/5/pg_filenode.map
524 global/pg_filenode.map
```

Five hundred and twenty four bytes, one per directory that needs one. `pg_relation_filepath` knows about the map, which is why it answered for `pg_class` above while `relfilenode` said zero.

## The control file

```console runnable
$ ls -l $D/global/pg_control | awk '{print $5, "bytes"}'
8192 bytes
```

One page, never more, and the server writes it with a checksum so that a torn write is detectable. It is the first file a starting server reads, and `pg_controldata` is the program that prints it without starting anything.

```console runnable
$ pg_controldata -D $D | wc -l
51
```

```console runnable
$ pg_controldata -D $D | grep -E "^(pg_control version|Catalog version|Database cluster state|Database block size|Blocks per segment|WAL block size|Bytes per WAL segment|Maximum data alignment|Maximum columns in an index|Maximum size of a TOAST chunk|Size of a large-object chunk|Date/time type storage|Float8 argument passing|Data page checksum version)"
pg_control version number:            1800
Catalog version number:               202506291
Database cluster state:               in production
Maximum data alignment:               8
Database block size:                  8192
Blocks per segment of large relation: 131072
WAL block size:                       8192
Bytes per WAL segment:                16777216
Maximum columns in an index:          32
Maximum size of a TOAST chunk:        1996
Size of a large-object chunk:         2048
Date/time type storage:               64-bit integers
Float8 argument passing:              by value
Data page checksum version:           1
```

The first two lines are the two version numbers [[the-catalogs]] went through: `pg_control version number` is the layout of this file, and `Catalog version number` is the one that has to match the binary's. The cluster state is one of a short list of words, and `in production` means a server has it open. Then come the constants the whole on disk format depends on: the page size, the number of pages in a segment, which is the one gigabyte limit from earlier, the size of a WAL segment, the alignment, the largest TOAST chunk, and whether data pages carry checksums.

Those numbers are not settings. They are compiled in or chosen at `initdb` time, and a server will not open a directory whose numbers differ from its own, which is why a data directory is not portable between builds with different page sizes.

```console runnable
$ pg_controldata -D $D | grep -E "^(System identifier|Latest checkpoint location|Latest checkpoint's NextXID|Time of latest checkpoint)" | sed -E 's/: +.*/: <different on every cluster and every checkpoint>/'
Latest checkpoint location: <different on every cluster and every checkpoint>
Latest checkpoint's NextXID: <different on every cluster and every checkpoint>
Time of latest checkpoint: <different on every cluster and every checkpoint>
```

Four more lines are different on every cluster and every checkpoint, so they are masked here. The system identifier is a random number plus a timestamp, generated by `initdb`, and it is how a standby proves it is a copy of this cluster and not of a different one.

```console runnable
$ pg_controldata -D $D | grep -E "^(wal_level|max_connections|max_worker_processes|max_wal_senders|max_prepared_xacts|max_locks_per_xact)"
wal_level setting:                    replica
max_connections setting:              100
max_worker_processes setting:         8
max_wal_senders setting:              10
max_prepared_xacts setting:           0
max_locks_per_xact setting:           64
```

The last group is the settings that have to match on a standby, recorded here so that recovery can refuse early rather than run out of slots halfway through.

```console runnable
$ $Q -tAc "select count(*) from pg_control_system()"
1
```

```console runnable
$ $Q -tAc "select catalog_version_no, pg_control_version from pg_control_system()"
202506291|1800
```

The same numbers are available from SQL through `pg_control_system`, which is one of four functions that read the control file. The others are `pg_control_checkpoint`, `pg_control_recovery` and `pg_control_init`, and between them they return every line `pg_controldata` prints.

## The configuration files

```console runnable
$ grep -c . $D/postgresql.conf
741
```

```console runnable
$ grep -vE "^[[:space:]]*#|^$" $D/postgresql.conf | wc -l
14
```

```console runnable
$ grep -vE "^[[:space:]]*#|^$" $D/postgresql.conf | head -12
max_connections = 100			# (change requires restart)
shared_buffers = 128MB			# min 128kB
dynamic_shared_memory_type = posix	# the default is usually the first option
max_wal_size = 1GB
min_wal_size = 80MB
log_timezone = 'Etc/UTC'
autovacuum_worker_slots = 16		# autovacuum worker slots to allocate
datestyle = 'iso, mdy'
timezone = 'Etc/UTC'
lc_messages = 'C.UTF-8'			# locale for system error message
lc_monetary = 'C.UTF-8'			# locale for monetary formatting
lc_numeric = 'C.UTF-8'			# locale for number formatting
```

Seven hundred and forty one lines, of which fourteen do anything: `initdb` writes the whole annotated file and then sets a handful of values. The rest is documentation, and every commented line shows the default.

```console runnable
$ cat $D/postgresql.auto.conf
# Do not edit this file manually!
# It will be overwritten by the ALTER SYSTEM command.
```

`postgresql.auto.conf` is where `alter system` writes, and it is read after `postgresql.conf` so that it wins. On a fresh cluster it is two warning lines and nothing else.

```console runnable
$ grep -vE "^[[:space:]]*#|^$" $D/pg_hba.conf
local   all             all                                     trust
host    all             all             127.0.0.1/32            trust
host    all             all             ::1/128                 trust
local   replication     all                                     trust
host    replication     all             127.0.0.1/32            trust
host    replication     all             ::1/128                 trust
```

`pg_hba.conf` is six rules, because this cluster was made with `--auth=trust`. [[roles-and-security]] and [[client-authentication]] read this file properly; what matters here is that it is a file inside the data directory, read at startup and on reload.

```console runnable
$ grep -cvE "^[[:space:]]*#|^$" $D/pg_ident.conf
0
```

`pg_ident.conf` has no active lines at all. It is only consulted by the authentication methods that map an external user name to a database role.

```console runnable
$ $Q -tAc "select name, replace(setting, '$D', '<the data directory>') as where_it_is from pg_settings where name in ('config_file', 'hba_file', 'ident_file', 'data_directory') order by name"
config_file|<the data directory>/postgresql.conf
data_directory|<the data directory>
hba_file|<the data directory>/pg_hba.conf
ident_file|<the data directory>/pg_ident.conf
```

The server will tell you where it read them from. All four paths are inside the data directory, which is the default: if `data_directory` is set and `config_file` is not, they live together.

The course cluster, installed from the Debian packages, does it the other way.

```console runnable
$ psql -w -X -d learner -tAc "select name, setting from pg_settings where name in ('config_file', 'hba_file', 'ident_file', 'data_directory') order by name"
config_file|/etc/postgresql/18/main/postgresql.conf
data_directory|/var/lib/postgresql/18/main
hba_file|/etc/postgresql/18/main/pg_hba.conf
ident_file|/etc/postgresql/18/main/pg_ident.conf
```

```console runnable
$ psql -w -X -d learner -tAc "select setting like '/etc/%' as the_package_keeps_the_configuration_elsewhere from pg_settings where name = 'config_file'"
t
```

The configuration is under `/etc` where a system administrator expects it, the data is under `/var/lib`, and the packaged startup passes `config_file` on the command line. Both arrangements are normal, and the only way to know which one a cluster uses is to ask it.

One more path is worth knowing, because it is not a file in the directory at all.

```console runnable
$ $Q -tAc "select name, replace(setting, '$W', '<our folder>') as setting from pg_settings where name in ('external_pid_file', 'unix_socket_directories') order by name"
external_pid_file|
unix_socket_directories|<our folder>
```

```console runnable
$ ls -1a $W | grep "^\.s\."
.s.PGSQL.5495
.s.PGSQL.5495.lock
```

The socket and its lock file are in whatever `unix_socket_directories` names, which on this cluster is our own folder and on a packaged install is `/var/run/postgresql`. A client connecting locally with no host finds the server through that directory and never touches the data directory.

## pg_wal

```console runnable
$ ls -1 $D/pg_wal
000000010000000000000001
archive_status
summaries
```

```console runnable
$ ls -l $D/pg_wal/*0000000* | awk '{print $5}' | sort -u
16777216
```

```console runnable
$ $Q -tAc "select setting, setting::int / 1024 / 1024 as megabytes from pg_settings where name = 'wal_segment_size'"
16777216|16
```

One segment of exactly sixteen megabytes, a directory for archiving, and a directory for the incremental backup summaries. The segment size is fixed when `initdb` runs and recorded in the control file; everything that reads WAL assumes it.

```console runnable
$ $Q -tAc "select pg_walfile_name(pg_current_wal_lsn()) as the_file_this_cluster_is_writing_to"
000000010000000000000001
```

```console runnable
$ $Q -tAc "select length(pg_walfile_name(pg_current_wal_lsn())) as hex_characters, substr(pg_walfile_name(pg_current_wal_lsn()), 1, 8) as the_timeline"
24|00000001
```

A segment name is twenty four hexadecimal characters in three groups of eight. The first group is the timeline, which starts at one and goes up by one every time a cluster is restored to a point in time. The second and third together are the position: the high word of the log, and the segment within it.

```console runnable
$ $Q -tAc "select pg_current_wal_lsn()::text ~ '^[0-9A-F]+/[0-9A-F]+$' as an_lsn_is_two_hex_numbers_with_a_slash"
t
```

An LSN, the byte position in the log that the server reports everywhere, is printed as two hexadecimal numbers with a slash between them, and `pg_walfile_name` turns one into the name of the file it falls in. A later lesson of this module does the arithmetic in both directions.

```console runnable
$ $Q -tAc "select pg_switch_wal() is not null as switched"
t
```

```console runnable
$ $Q -tAc "select pg_walfile_name(pg_current_wal_lsn()) as and_now_it_is_writing_to"
000000010000000000000002
```

Switching the log closes the current segment and starts the next, which is what an archive command is given to copy. The name went up by one.

```console runnable
$ $Q -tAc "select count(*) >= 1 as there_is_at_least_one_segment from pg_ls_waldir() where name ~ '^[0-9A-F]{24}$'"
t
```

```console runnable
$ $Q -tAc "select count(distinct size) = 1 as every_segment_is_the_same_size from pg_ls_waldir() where name ~ '^[0-9A-F]{24}$'"
t
```

A segment is recycled rather than deleted: when the log moves past it and no slot or archive still needs it, the server renames the file to the next name it will need and writes over it, which is why a quiet cluster keeps a steady number of files.

```console runnable
$ ls -1 $D/pg_wal/archive_status | wc -l
0
```

```console runnable
$ $Q -tAc "select name, setting from pg_settings where name in ('archive_mode', 'archive_command') order by name"
archive_command|(disabled)
archive_mode|off
```

`archive_status` holds one small marker file per segment waiting to be archived, and with archiving off nothing is ever put there.

```console runnable
$ ls -1 $D/pg_wal/summaries | wc -l
0
```

```console runnable
$ $Q -tAc "select name, setting from pg_settings where name = 'summarize_wal'"
summarize_wal|off
```

`summaries` is the same idea for incremental backups: with `summarize_wal` on, a background worker reads each segment and writes a short record of which blocks changed, so that a later incremental backup does not have to read the whole log. Off by default, so the directory is empty.

## The small directories

```console runnable
$ ls -1 $D/pg_xact
0000
```

```console runnable
$ ls -l $D/pg_xact/0000 | awk '{print $5, "bytes"}'
8192 bytes
```

`pg_xact` is the commit log: two bits per transaction, saying committed, aborted, in progress or sub committed, in files of two hundred and sixty two thousand transactions each. One page here, because this cluster has run a few hundred transactions. [[transaction-internals]] reads it.

```console runnable
$ ls -1 $D/pg_multixact/members $D/pg_multixact/offsets
/home/learner/lab/dd/pgd/pg_multixact/members:
0000

/home/learner/lab/dd/pgd/pg_multixact/offsets:
0000
```

`pg_multixact` is the same shape for multixacts, which are the groups of transactions that share a row lock.

```console runnable
$ for X in pg_subtrans pg_commit_ts pg_notify pg_serial pg_snapshots pg_twophase pg_dynshmem pg_replslot pg_tblspc pg_stat pg_stat_tmp; do echo "$X $(ls -1 $D/$X | wc -l)"; done
pg_subtrans 1
pg_commit_ts 0
pg_notify 0
pg_serial 0
pg_snapshots 0
pg_twophase 0
pg_dynshmem 0
pg_replslot 0
pg_tblspc 0
pg_stat 0
pg_stat_tmp 0
```

Most of the rest are empty on a cluster that is not doing anything interesting. `pg_subtrans` holds the parents of subtransactions, `pg_commit_ts` the commit timestamps when that is on, `pg_notify` the queue behind `listen` and `notify`, `pg_serial` the summaries serialisable isolation needs, `pg_snapshots` exported snapshots, `pg_twophase` the state of prepared transactions, `pg_dynshmem` the dynamic shared memory segments when the type is not `posix`, `pg_replslot` a directory per replication slot, `pg_tblspc` the tablespace links, and the two statistics directories the next sections cover.

```console runnable
$ ls -1 $D/pg_logical
mappings
replorigin_checkpoint
snapshots
```

`pg_logical` is the state logical decoding keeps: the mappings a rewrite leaves behind, the replication origins, and the snapshots a decoding session can restart from. [[logical-decoding]] put files in all three.

```console runnable
$ ls -1 $D/base/5 | grep -c "^pg_internal.init$"
1
```

## A tablespace is a symbolic link

```console runnable
$ mkdir -p $W/space && $Q -c "create tablespace dd_s location '$W/space'"
CREATE TABLESPACE
```

```console runnable
$ $Q -tAc "select oid, spcname from pg_tablespace order by oid"
1663|pg_default
1664|pg_global
16396|dd_s
```

```console runnable
$ ls -1 $D/pg_tblspc
16396
```

```console runnable
$ ls -l $D/pg_tblspc | tail -1 | awk '{print $1, "<oid> ->", $NF}'
lrwxrwxrwx <oid> -> /home/learner/lab/dd/space
```

A tablespace is a directory somewhere else and a symbolic link under `pg_tblspc` whose name is the tablespace's oid. Nothing else: no file, no copy, no configuration.

```console runnable
$ ls -1 $W/space
PG_18_202506291
```

```console runnable
$ $Q -tAc "select 'PG_' || (current_setting('server_version_num')::int / 10000)::text || '_' || (select catalog_version_no from pg_control_system())::text as what_that_name_is_made_of"
PG_18_202506291
```

Inside the tablespace directory the server makes one directory whose name is the major version and the catalogue version glued together. That is deliberate: a `pg_upgrade` to the next major version writes a new directory beside the old one in the same tablespace, so both clusters can own files in the same place without colliding.

```console runnable
$ $Q -c "create table dd_s_t (id int) tablespace dd_s" -c "insert into dd_s_t values (1)"
CREATE TABLE
INSERT 0 1
```

```console runnable
$ $Q -tAc "select pg_relation_filepath('dd_s_t') ~ '^pg_tblspc/[0-9]+/PG_18_[0-9]+/5/[0-9]+$' as the_path_goes_through_the_link"
t
```

```console runnable
$ find $W/space -type f | sed -E "s#$W/space/##" | sed -E 's#^(PG_18_)[0-9]+#\1<catalogue version>#' | sed -E 's#/[0-9]+$#/<file number>#'
PG_18_<catalogue version>/5/<file number>
```

The path of a relation in a tablespace goes through the link: `pg_tblspc`, the tablespace oid, the version directory, the database oid, and the file number. Which means the directory name you see in the catalogue is enough to find the bytes, wherever the tablespace was actually put.

```console runnable
$ $Q -c "drop table dd_s_t" -c "drop tablespace dd_s" -tAc "select count(*) from pg_tablespace where spcname = 'dd_s'"
DROP TABLE
DROP TABLESPACE
0
```

```console runnable
$ ls -1 $D/pg_tblspc | wc -l
0
```

Dropping the tablespace removes the link and the version directory, and refuses if anything is still in it.

## Temporary files

```console runnable
$ ls -1 $D/base | grep -c pgsql_tmp
0
```

```console runnable
$ $Q -tAc "select name, setting from pg_settings where name in ('temp_file_limit', 'temp_tablespaces', 'work_mem') order by name"
temp_file_limit|-1
temp_tablespaces|
work_mem|4096
```

A sort or a hash that does not fit in `work_mem` spills to disk, into a directory called `pgsql_tmp` under the database directory, or under the tablespace in `temp_tablespaces` if that is set. The directory does not exist until something needs it.

```console runnable
$ $Q -c "set log_temp_files = 0" -c "set work_mem = '64kB'" -c "select count(*) from (select g from generate_series(1, 300000) g order by g) t" > /dev/null 2>&1 && grep -c "temporary file" $W/lab.log
2
```

```console runnable
$ grep "temporary file" $W/lab.log | head -1 | sed -E 's/pgsql_tmp[0-9]+\.[0-9]+/pgsql_tmp<pid>.<n>/; s/size [0-9]+/size <bytes>/'
LOG:  temporary file: path "base/pgsql_tmp/pgsql_tmp<pid>.<n>", size <bytes>
```

Setting `log_temp_files` to zero logs every spill file with its path and its size, which is the cheapest way to find out whether `work_mem` is too small for a query you care about. [[query-tuning]] and [[explain-and-the-planner]] read those numbers from the other end.

```console runnable
$ ls -1 $D/base | grep pgsql_tmp
pgsql_tmp
```

```console runnable
$ $Q -tAc "select count(*) from pg_ls_dir('base/pgsql_tmp') as name"
0
```

```console runnable
$ $Q -tAc "select count(*) from pg_ls_tmpdir()"
0
```

The directory stays and the files do not. A temporary file is deleted when the query ends, and the only ones you will ever catch in there are from queries running right now, which is what `pg_ls_tmpdir` is for. Files left behind after a crash are deleted at the next startup.

## What a size function counts

```console runnable
$ $Q -tAc "select datname, pg_database_size(oid) = (select sum((pg_stat_file('base/' || oid || '/' || name)).size) from pg_ls_dir('base/' || oid) as name) as the_size_is_the_sum_of_the_files from pg_database order by oid"
template1|t
template0|t
postgres|t
```

```console runnable
$ $Q -tAc "select pg_size_pretty(sum(size)) as what_the_files_of_this_database_come_to from (select (pg_stat_file('base/5/' || name)).size from pg_ls_dir('base/5') as name) t"
7702 kB
```

`pg_database_size` is exactly the sum of the sizes of the files in the database's directory, which is worth proving once: it is not an estimate, and it includes the free space maps, the visibility maps, the TOAST tables and the catalogue, which is why a database with no user tables is still seven megabytes.

## The log

```console runnable
$ $Q -tAc "select name, setting from pg_settings where name in ('logging_collector', 'log_directory', 'log_filename') order by name"
log_directory|log
log_filename|postgresql-%Y-%m-%d_%H%M%S.log
logging_collector|off
```

```console runnable
$ $Q -tAc "select count(*) from pg_ls_logdir()"
ERROR:  could not open directory "log": No such file or directory
```

```console runnable
$ ls -1 $D/log 2>&1 | head -1
ls: cannot access '/home/learner/lab/dd/pgd/log': No such file or directory
```

With `logging_collector` off, the server writes its messages to standard error and whoever started it decides where they go. Ours went to the file `pg_ctl` was given, which is why the temporary file line was there to read. The `log` directory under the data directory is only created when the collector is on, and `pg_ls_logdir` fails rather than returning nothing.

```console runnable
$ psql -w -X -d learner -tAc "select name, setting from pg_settings where name in ('logging_collector', 'log_directory') order by name"
log_directory|log
logging_collector|off
```

The course cluster has the collector off as well, and the packaged service sends standard error to the system journal.

## What a stop leaves behind

```console runnable
$ $Q -c "checkpoint" -tAc "select 'the checkpoint wrote every dirty buffer into the files we have been listing' as what_just_happened"
CHECKPOINT
the checkpoint wrote every dirty buffer into the files we have been listing
```

```console runnable
$ pg_ctl -D $D -m fast stop
waiting for server to shut down.... done
server stopped
```

```console runnable
$ ls -1 $D | wc -l
23
```

```console runnable
$ test -f $D/postmaster.pid && echo "the pid file is still there" || echo "the pid file is gone"
the pid file is gone
```

```console runnable
$ test -f $D/postmaster.opts && echo "the options file stays behind" || echo "the options file went too"
the options file stays behind
```

A clean shutdown runs a checkpoint, so every change is in the files, and then removes the pid file. The options file stays, so that a restart can repeat the command line.

```console runnable
$ ls -1 $D/pg_stat
pgstat.stat
```

It also writes the statistics out. [[the-catalogs]] followed this file from the other side: the counters live in shared memory, a clean stop writes them to `pg_stat/pgstat.stat`, startup reads it and deletes it, and an immediate stop writes nothing, which is why a crash puts every counter back to zero.

```console runnable
$ pg_controldata -D $D | grep "Database cluster state"
Database cluster state:               shut down
```

```console runnable
$ pg_ctl -D $D -l $W/lab.log -o "-p 5495 -c log_line_prefix= -c autovacuum=off -c unix_socket_directories=$W" start
waiting for server to start.... done
server started
```

```console runnable
$ pg_controldata -D $D | grep "Database cluster state"
Database cluster state:               in production
```

```console runnable
$ ls -1 $D/pg_stat | wc -l
0
```

The state in the control file is the flag recovery reads. `shut down` means the files are consistent and a start can go straight to accepting connections. Anything else means a start has to replay the log from the last checkpoint, and `in production` on a directory with no server running it is exactly what a crash leaves.

## MySQL

```console runnable
$ mysql learner -e "select @@datadir, @@innodb_data_file_path, @@innodb_redo_log_capacity"
@@datadir	@@innodb_data_file_path	@@innodb_redo_log_capacity
/var/lib/mysql/	ibdata1:12M:autoextend	33554432
```

```console runnable
$ mysql learner -e "select @@innodb_undo_directory, @@innodb_temp_data_file_path, @@log_bin_basename" --raw
@@innodb_undo_directory	@@innodb_temp_data_file_path	@@log_bin_basename
./	ibtmp1:12M:autoextend	/var/lib/mysql/binlog
```

The same idea with a different vocabulary. There is one data directory, and in it a system tablespace file called `ibdata1` that still holds the undo and some internal structures, a redo log of its own capacity rather than a directory of segments, a temporary tablespace, and the binary log, which is the closest thing to the WAL but is a replication and point in time recovery log rather than a crash recovery one.

```console runnable
$ sudo ls -1 /var/lib/mysql | wc -l
28
```

```console runnable
$ sudo ls -1 /var/lib/mysql | grep -v "pem$" | head -20
#ib_16384_0.dblwr
#ib_16384_1.dblwr
#innodb_redo
#innodb_temp
auto.cnf
binlog.000001
binlog.000002
binlog.index
debian-5.7.flag
ib_buffer_pool
ibdata1
ibtmp1
learner
mysql
mysql.ibd
mysql_upgrade_history
performance_schema
sys
undo_001
undo_002
```

A directory per schema, as in this server, but named after the schema rather than after an oid, so `learner` is the name of a real directory. `mysql.ibd` is the data dictionary, which [[the-catalogs]] found could not be read with SQL, and the `.pem` files are the server's TLS material, which is why they are not listed above.

```console runnable
$ mysql learner -e "select space, name, file_size > 0 as has_a_size from information_schema.innodb_tablespaces order by name"
space	name	has_a_size
4294967293	innodb_temporary	1
4294967279	innodb_undo_001	1
4294967278	innodb_undo_002	1
4294967294	mysql	1
1	sys/sys_config	1
```

```console runnable
$ mysql learner -e "select file_name, file_type from information_schema.files where file_name not like './learner/%' order by file_name limit 4"
FILE_NAME	FILE_TYPE
./ibdata1	TABLESPACE
./ibtmp1	TEMPORARY
./mysql.ibd	TABLESPACE
./sys/sys_config.ibd	TABLESPACE
```

```console runnable
$ mysql learner -e "create table dd_m (id int primary key, note varchar(40)) engine = innodb" && echo "a table of our own in the course server"
a table of our own in the course server
```

```console runnable
$ mysql learner -e "select t.name, t.file_size > 0 as has_a_size, d.path from information_schema.innodb_tablespaces t join information_schema.innodb_datafiles d using (space) where t.name = 'learner/dd_m'"
name	has_a_size	PATH
learner/dd_m	1	./learner/dd_m.ibd
```

```console runnable
$ mysql learner -e "select file_name, file_type, extent_size from information_schema.files where file_name like './learner/%'"
FILE_NAME	FILE_TYPE	EXTENT_SIZE
./learner/dd_m.ibd	TABLESPACE	1048576
```

A table is a file here too, called a file per table tablespace, named after the table inside the directory named after the schema. Which means the path is readable in a way this server's is not: `./learner/dd_m.ibd` says both halves out loud, while `base/5/16384` has to be looked up twice.

```console runnable
$ mysql learner -e "select count(*) from information_schema.innodb_tablespaces where name like 'learner/%'"
count(*)
1
```

```console runnable
$ mysql learner -e "drop table dd_m" && echo "and it is gone"
and it is gone
```

```console runnable
$ mysql learner -e "select count(*) from information_schema.innodb_tablespaces where name like 'learner/%'"
count(*)
0
```

Dropping the table removes the tablespace and the file with it.

## SQLite

```console runnable
$ cd $W && rm -f dd.db && sqlite3 dd.db "create table dd_q (id integer primary key, note text)" "insert into dd_q select value, 'row ' || value from generate_series(1, 2000)" && echo "one file, and nothing else"
one file, and nothing else
```

```console runnable
$ sqlite3 dd.db "pragma page_size" "pragma page_count" "pragma freelist_count"
4096
10
0
```

```console runnable
$ sqlite3 dd.db "select (select * from pragma_page_size) * (select * from pragma_page_count) as what_the_file_should_be"
40960
```

```console runnable
$ ls -l $W/dd.db | awk '{print $5, "bytes"}'
40960 bytes
```

One file, and the arithmetic is the whole story: the page size times the page count is the size of the file, exactly. Everything a cluster spreads over twenty four entries is inside those ten pages: the schema, the table, its index, and the free list.

```console runnable
$ ls -1 $W/dd.db*
/home/learner/lab/dd/dd.db
```

A second and third file appear only while a connection is open in write ahead log mode.

```console runnable
$ printf '%s\n' "pragma journal_mode = wal;" "begin;" "insert into dd_q values (9999, 'one more');" ".shell ls -1 $W/dd.db*" "commit;" | sqlite3 dd.db
wal
/home/learner/lab/dd/dd.db
/home/learner/lab/dd/dd.db-shm
/home/learner/lab/dd/dd.db-wal
```

```console runnable
$ ls -1 $W/dd.db*
/home/learner/lab/dd/dd.db
```

Inside one connection there is a `-wal` file holding the committed pages that have not been folded back yet, and a `-shm` file holding the shared memory index into it. Both are deleted when the last connection closes cleanly, which is why they are gone by the next command.

```console runnable
$ sqlite3 dd.db "pragma journal_mode = delete" "select count(*) from dd_q"
delete
2001
```

```console runnable
$ ls -1 $W/dd.db*
/home/learner/lab/dd/dd.db
```

```console runnable
$ sqlite3 dd.db "pragma integrity_check"
ok
```

Back in the default journal mode there is nothing beside the file at all: a transaction writes a rollback journal, deletes it on commit, and leaves one file behind. The comparison to carry away is that this server's recovery needs a directory it owns, while that engine's recovery needs a file it can create next to the database and delete again.

## Clearing up

```console runnable
$ cd $W && pg_ctl -D $D -m fast stop && rm -rf $D $W/space dd.db initdb.log lab.log && cd /home/learner/lab && rmdir $W && echo "the cluster and the folder are gone"
waiting for server to shut down.... done
server stopped
the cluster and the folder are gone
```

```console runnable
$ pgrep -c postgres
9
[exit 0]
```

```quiz
id: q-dd-where-a-table-lives
question: "Where are the rows of an ordinary table in the postgres database kept?"
options:
  - text: "In base/5/<relfilenode>, where 5 is the database oid and relfilenode is the relation's file number"
    correct: true
    explain: "A database is a directory under base named after its oid, and a relation's main fork is a file in it named after its relfilenode. pg_relation_filepath does both lookups for you."
  - text: "In base/5/<oid>, since a relation's file is named after its oid"
    why: "That is true only for a table that has never been rewritten. truncate, cluster, vacuum full and a rewriting alter table all give the relation a new relfilenode while its oid stays."
  - text: "In one file per database, with the tables inside it"
    why: "That is how MySQL's system tablespace and SQLite's single file work. Here every relation has a file of its own."
  - text: "In global, which holds every table in the cluster"
    why: "global holds only the relations shared by all databases, such as pg_database and pg_authid. An ordinary table is per database."
```

```quiz
id: q-dd-relfilenode-zero
question: "A catalog table's relfilenode is 0. What does that mean?"
options:
  - text: "Its file number is in pg_filenode.map instead of in the catalog, because the server has to find it before it can read any catalog"
    correct: true
    explain: "To read pg_class the server must already know which file pg_class is in, and it cannot ask pg_class. The mapped relations are listed in a 524 byte binary file in global and in each database directory, and pg_relation_filepath knows how to read it."
  - text: "The relation has no file, because it is a view or a partitioned table"
    why: "Those also have relfilenode 0, but they have no path either. pg_relation_filepath answers for a mapped catalog, which proves the file exists."
  - text: "The table is empty and the file has not been created yet"
    why: "An empty relation still has a file, zero bytes long. The file number does not depend on the contents."
  - text: "The relation lives in a tablespace, so the number is somewhere else"
    why: "A relation in a tablespace has an ordinary relfilenode. What changes is the first part of the path, which goes through pg_tblspc."
```

```quiz
id: q-dd-the-forks
question: "A vacuum has just run on a table and the directory now has three files whose names start with its file number. What are the extra two?"
options:
  - text: "The free space map and the visibility map, named with _fsm and _vm after the file number"
    correct: true
    explain: "The free space map records roughly how much room is left on each page so an insert can find somewhere without reading the table, and the visibility map holds two bits per page saying whether every row on it is visible to everyone and whether every row is frozen."
  - text: "The second and third segments of the table, because it grew past one gigabyte"
    why: "Those exist, but they are named with a dot and a number after the file number, and only past one gigabyte."
  - text: "The index and the TOAST table"
    why: "Both are relations of their own with file numbers of their own, unrelated to the table's number."
  - text: "The old file and the new one, because a vacuum rewrites the table"
    why: "An ordinary vacuum does not rewrite the table and does not change the file number. vacuum full does, and it leaves nothing behind once the transaction commits."
```

```quiz
id: q-dd-truncate
question: "What does truncate do to a table's file?"
options:
  - text: "It creates a new file, records the new number in the catalog, and leaves the old file to be deleted when the transaction commits"
    correct: true
    explain: "That is why a truncate of a huge table is instant while a delete of every row is not, and why the file number is not a stable identifier for a relation."
  - text: "It truncates the file to zero bytes in place"
    why: "The file number changes, which is visible in pg_relation_filepath before and after. A rollback has to be able to leave the old file in place."
  - text: "It deletes the file and leaves the relation with none until the next insert"
    why: "The relation always has a main fork. After the truncate it is a new file of zero bytes."
  - text: "It keeps the file and marks every page as free in the free space map"
    why: "That is roughly what a delete plus a vacuum does, and it is why those two leave the file as large as it was."
```

```quiz
id: q-dd-global
question: "What is in the global directory?"
options:
  - text: "The relations shared by every database in the cluster, plus pg_control and the file number map"
    correct: true
    explain: "There are forty six shared relations and forty six numbered files in global. They are shared because there is one copy of the roles, the databases, the tablespaces and the shared dependencies for the whole cluster."
  - text: "The catalog tables, since every database needs them"
    why: "Most catalog tables are per database and have a file in each database's directory. Only the ones marked shared live in global."
  - text: "Anything that is not in a database, such as the write ahead log and the configuration"
    why: "The log is in pg_wal and the configuration files are at the top of the data directory. global holds relations and three named files."
  - text: "The template databases, which every new database is copied from"
    why: "Those are ordinary databases, with directories under base named after their oids, 1 and 4."
```

```quiz
id: q-dd-wal-name
question: "What do the first eight characters of a write ahead log file name say?"
options:
  - text: "The timeline, which starts at one and goes up by one every time the cluster is recovered to a point in time"
    correct: true
    explain: "A segment name is twenty four hexadecimal characters in three groups of eight: the timeline, then the high word of the log position, then the segment within it. pg_walfile_name turns an LSN into the name of the file it falls in."
  - text: "The segment number, counting up from one as the log fills"
    why: "That is the last group. The whole name is read left to right from the coarsest part to the finest."
  - text: "The major version of the server that wrote it"
    why: "The version is in PG_VERSION and in the control file. Nothing in a segment name mentions it."
  - text: "The database oid the records belong to"
    why: "The log is per cluster, not per database. One segment holds records for every database in it."
```

```quiz
id: q-dd-tablespace
question: "What does creating a tablespace put in the data directory?"
options:
  - text: "One symbolic link under pg_tblspc, named after the tablespace's oid, pointing at the directory you gave"
    correct: true
    explain: "Nothing else. Inside the target directory the server makes one subdirectory named after the major version and the catalog version, so that a pg_upgrade can write a second cluster's files into the same tablespace without colliding."
  - text: "A copy of the data directory's structure, so that the tablespace can hold whole databases"
    why: "The tablespace directory holds one version named subdirectory and then one directory per database that has something in it. There is no second control file and no second log."
  - text: "A configuration line naming the directory, read at startup"
    why: "There is no configuration involved. The link is the record, which is why a tablespace cannot be moved without the server's help."
  - text: "Nothing, since the path is recorded in pg_tablespace"
    why: "pg_tablespace in this version does not store the path at all. The link under pg_tblspc is where the location is kept."
```

```quiz
id: q-dd-clean-stop
question: "What does a clean stop leave in the data directory that an immediate stop does not?"
options:
  - text: "The statistics file under pg_stat, and a control file whose state says shut down"
    correct: true
    explain: "A clean stop runs a checkpoint, writes the cumulative counters from shared memory to pg_stat/pgstat.stat, and removes the pid file. Startup reads that file and deletes it. An immediate stop writes no statistics and leaves the state as it was, so recovery replays from the last checkpoint and every counter comes back at zero."
  - text: "The options file, which is written at shutdown so a restart can repeat the command line"
    why: "postmaster.opts is written when the server starts, and it survives both kinds of stop."
  - text: "The pid file, which records that the shutdown was orderly"
    why: "The pid file is removed by a clean stop and left behind by a crash. Its presence with no process is one of the signs of a crash."
  - text: "The write ahead log, which an immediate stop deletes"
    why: "Nothing deletes the log at shutdown. An immediate stop is exactly the case where the log has to be replayed."
```

```quiz
id: q-dd-other-engines
question: "How do the other two engines lay out the same thing?"
options:
  - text: "MySQL keeps one data directory with a directory per schema and a file per table named after the table, and SQLite keeps one file whose size is the page size times the page count"
    correct: true
    explain: "MySQL's path is readable without a lookup, ./learner/dd_m.ibd, while this server's base/5/16384 needs two. SQLite's single file holds the schema, the tables and the indexes, with a -wal and a -shm file beside it only while a connection is open in that journal mode."
  - text: "Both keep one file per table, as this server does"
    why: "SQLite keeps everything in one file. Its page count and page size multiply out to the file size exactly."
  - text: "MySQL names each table's file after an internal number, as this server does"
    why: "The file is named after the table and sits in a directory named after the schema. That is one of the few places where its layout is easier to read than this server's."
  - text: "SQLite writes a directory of pages, one file per table, with a journal directory beside it"
    why: "There is no directory at all. One file, and at most two short lived companions named after it."
```

## What to remember

A cluster is a directory, and `initdb` makes all of it in one go.

A database is a directory under `base` whose name is the database's oid.

A table's rows are in `base/<database oid>/<relfilenode>`, and `pg_relation_filepath` does the translation for you.

The file number is not the oid, and `truncate`, `cluster`, `vacuum full` and a rewriting `alter table` all change it.

A relation is up to four files: the main fork, `_fsm`, `_vm` and `_init` for unlogged relations.

One file stops at one gigabyte, and the next segment is the same name with `.1` after it.

`pg_total_relation_size` counts the indexes and the TOAST table; `pg_relation_size` counts one fork of one relation.

`global` holds the relations shared by every database, and a `relfilenode` of zero means the file number is in `pg_filenode.map` instead of in the catalogue.

`pg_control` is one page that says which build wrote the cluster and what the on disk constants are, and `pg_controldata` prints it without starting a server.

The configuration files are in the data directory by default and under `/etc` on a packaged install, and the server will tell you which.

A WAL segment is sixteen megabytes and its name is twenty four hexadecimal characters: the timeline, then the position.

A tablespace is a symbolic link under `pg_tblspc` pointing at a directory with a version named subdirectory inside it.

A clean stop removes `postmaster.pid`, writes `pg_stat/pgstat.stat`, and leaves the control file saying `shut down`.

MySQL keeps one data directory with a file per table named after the table, and SQLite keeps one file whose size is the page size times the page count.

## Practical tasks

```task
id: p-dd-layout
title: "A data directory of your own, and a table in it"
folder: /home/learner/lab/dd-t1
timeout: 300
setup: |
  mkdir -p /home/learner/lab/dd-t1
  cd /home/learner/lab/dd-t1
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f layout.txt database.txt table.txt forks.txt initdb.log lab.log
goal: |
  1. Make a cluster of your own in pgd inside the task folder and start it on port 5491 with its socket in the task folder, autovacuum off and an empty log line prefix, with the log going to lab.log.
  2. In layout.txt, print the port the server answers with, then count the entries at the top of the data directory and how many of them are directories, and print PG_VERSION.
  3. Still in layout.txt, print postmaster.pid with the three lines that differ on every start masked and the status line reduced to one word, count its lines, and print the sizes in kilobytes of base, global and pg_wal with the data directory stripped off the names.
  4. In database.txt, print the oid and the name of every database, list the directories under base, and list the files in base/5 whose name does not begin with a digit.
  5. Still in database.txt, count the files in base/5 four ways in one row: named by a number, free space maps, visibility maps, the ones not named by a number at all, and the total. Then print the relations that have a file number, the mapped ones, and a boolean saying the two together account for every numbered file.
  6. In table.txt, create dd1_t with an integer primary key and two text columns, insert two thousand rows, and print two booleans: that the file path is base/5 and the file number, and that the file number is the oid for now. Then print the size of the file from ls, the size and the page count from the server, and the size of one segment in gigabytes.
  7. In forks.txt, vacuum the table and list the three files whose name begins with its file number, with the number masked. Print the sizes of the three forks, a boolean each for the index and the TOAST table, and a boolean that the total relation size is the sum of the parts.
  8. Finish forks.txt by truncating the table and printing its size with a boolean saying the file is a new one, then stop the cluster, note that the pid file is gone, and remove the data directory.
hints:
  - 'pg_relation_filepath does both lookups for you, so compare what it returns with base/5 and the relfilenode column of pg_class'
  - 'The second argument of pg_relation_size names the fork, so main, fsm and vm read the three files the vacuum left'
  - 'basename of the path gives the file number, which is the prefix the three files share'
  - 'The segment constant is in the control file as blocks per segment, so multiply it by the block size'
solution: |
  cd /home/learner/lab/dd-t1
  W=/home/learner/lab/dd-t1
  D=$W/pgd
  initdb -D "$D" -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  pg_ctl -D "$D" -l lab.log -o "-p 5491 -c log_line_prefix= -c autovacuum=off -c unix_socket_directories=$W" start > /dev/null 2>&1
  Q="psql -w -X -h $W -p 5491 -d postgres"
  $Q -tAc "select current_setting('port')" > layout.txt
  ls -1 "$D" | wc -l >> layout.txt
  ls -1d "$D"/*/ | wc -l >> layout.txt
  cat "$D"/PG_VERSION >> layout.txt
  sed -e '1s/.*/<postmaster pid>/' -e '3s/.*/<start time epoch>/' -e '7s/.*/<shared memory key and id>/' -e '8s/.*/ready/' "$D"/postmaster.pid >> layout.txt
  wc -l < "$D"/postmaster.pid >> layout.txt
  du -sk "$D"/base "$D"/global "$D"/pg_wal | sed "s#$D/##" >> layout.txt
  $Q -tAc "select oid, datname from pg_database order by oid" > database.txt
  ls -1 "$D"/base >> database.txt
  ls -1 "$D"/base/5 | grep -v "^[0-9]" >> database.txt
  $Q -tAc "select count(*) filter (where n ~ '^[0-9]+$') as named_by_a_number, count(*) filter (where n like '%_fsm') as free_space_maps, count(*) filter (where n like '%_vm') as visibility_maps, count(*) filter (where not n ~ '^[0-9]+(_fsm|_vm)?$') as named_files, count(*) as in_all from pg_ls_dir('base/5') as n" >> database.txt
  $Q -tAc "select (select count(*) from pg_class where not relisshared and relfilenode <> 0) as relations_with_a_file_number, (select count(*) from pg_class where not relisshared and relfilenode = 0 and relkind in ('r', 'i', 't')) as mapped_relations, (select count(*) from pg_ls_dir('base/5') as n where n ~ '^[0-9]+$') = (select count(*) from pg_class where not relisshared and (relfilenode <> 0 or relkind in ('r', 'i', 't'))) as the_two_together_are_every_numbered_file" >> database.txt
  $Q -c "create table dd1_t (id int primary key, note text, body text)" -c "insert into dd1_t select g, 'row ' || g, repeat('x', 40) from generate_series(1, 2000) g" > table.txt
  $Q -tAc "select pg_relation_filepath('dd1_t') = 'base/5/' || relfilenode::text as the_path_is_the_database_then_the_file, relfilenode = oid as and_the_number_is_the_oid_for_now from pg_class where oid = 'dd1_t'::regclass" >> table.txt
  R=$($Q -tAc "select pg_relation_filepath('dd1_t')")
  ls -l "$D/$R" | awk '{print $5, "bytes"}' >> table.txt
  $Q -tAc "select pg_relation_size('dd1_t') as the_server_says, pg_relation_size('dd1_t') / 8192 as pages" >> table.txt
  $Q -tAc "select 131072::bigint * 8192 / 1024 / 1024 / 1024 as a_segment_in_gigabytes" >> table.txt
  $Q -c "vacuum dd1_t" > forks.txt
  ls -1 "$D"/base/5 | grep "^$(basename $R)" | sed "s/^$(basename $R)/<the file number>/" >> forks.txt
  $Q -tAc "select pg_relation_size('dd1_t', 'main') as main, pg_relation_size('dd1_t', 'fsm') as fsm, pg_relation_size('dd1_t', 'vm') as vm" >> forks.txt
  $Q -tAc "select pg_relation_filepath('dd1_t_pkey') like 'base/5/%' as the_index_is_a_file_of_its_own, (select reltoastrelid <> 0 from pg_class where oid = 'dd1_t'::regclass) as there_is_a_toast_table" >> forks.txt
  $Q -tAc "select pg_total_relation_size('dd1_t') = pg_relation_size('dd1_t') + pg_relation_size('dd1_t', 'fsm') + pg_relation_size('dd1_t', 'vm') + pg_relation_size('dd1_t_pkey') + pg_total_relation_size((select reltoastrelid from pg_class where oid = 'dd1_t'::regclass)) as the_total_is_the_sum_of_the_parts" >> forks.txt
  $Q -c "truncate dd1_t" >> forks.txt
  $Q -tAc "select pg_relation_size('dd1_t') as bytes_after_the_truncate, pg_relation_filepath('dd1_t') <> '$R' as and_it_is_a_new_file" >> forks.txt
  pg_ctl -D "$D" -m fast stop > /dev/null 2>&1
  test -f "$D"/postmaster.pid || echo "the pid file is gone" >> forks.txt
  rm -rf "$D"
checks:
  - name: "what is at the top of a data directory"
    run: cd /home/learner/lab/dd-t1 && test -s layout.txt && cat layout.txt
    expect: |
      5491
      24
      17
      18
      <postmaster pid>
      /home/learner/lab/dd-t1/pgd
      <start time epoch>
      5491
      /home/learner/lab/dd-t1
      localhost
      <shared memory key and id>
      ready
      8
      22760	base
      556	global
      16396	pg_wal
  - name: "a database is a directory"
    run: cd /home/learner/lab/dd-t1 && test -s database.txt && cat database.txt
    expect: |
      1|template1
      4|template0
      5|postgres
      1
      4
      5
      PG_VERSION
      pg_filenode.map
      pg_internal.init
      224|37|37|3|301
      207|17|t
  - name: "a table is a file"
    run: cd /home/learner/lab/dd-t1 && test -s table.txt && cat table.txt
    expect: |
      CREATE TABLE
      INSERT 0 2000
      t|t
      172032 bytes
      172032|21
      1
  - name: "the other forks and a truncate"
    run: cd /home/learner/lab/dd-t1 && test -s forks.txt && cat forks.txt
    expect: |
      VACUUM
      <the file number>
      <the file number>_fsm
      <the file number>_vm
      172032|24576|8192
      t|t
      t
      TRUNCATE TABLE
      0|t
      the pid file is gone
```

```task
id: p-dd-control
title: "global, the control file, the configuration and the log"
folder: /home/learner/lab/dd-t2
timeout: 300
setup: |
  mkdir -p /home/learner/lab/dd-t2
  cd /home/learner/lab/dd-t2
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd
  rm -f shared.txt control.txt config.txt wal.txt initdb.log lab.log
goal: |
  1. Make a cluster of your own in pgd inside the task folder and start it on port 5492 with its socket in the task folder, autovacuum off and an empty log line prefix.
  2. In shared.txt, count the shared relations, then count the entries in global and list the ones whose name does not begin with a digit. Split the directory four ways as in the other task, and print a boolean saying every shared relation has one numbered file there.
  3. Still in shared.txt, print the path and the file number column of pg_database and of pg_class, and the sizes of the two file number maps with the data directory stripped off.
  4. In control.txt, print the size of pg_control, count the lines pg_controldata prints, and print the version numbers, the cluster state, the four on disk constants and the TOAST chunk size and the checksum version. Then print the four settings a standby has to match, count the three lines that differ on every cluster, and read the two version numbers from SQL.
  5. In config.txt, count the lines of postgresql.conf and then only the ones that do anything, print the first six of those, print postgresql.auto.conf whole, print the active lines of pg_hba.conf and count the active lines of pg_ident.conf.
  6. Finish config.txt with the four paths the server read its configuration from, with the data directory masked, then the two paths the course cluster reports and a boolean saying its configuration is under /etc.
  7. In wal.txt, list pg_wal, print the size of the segment from ls and the segment size setting in bytes and megabytes. Then print the current segment name with its length and its first eight characters, and a boolean saying an LSN is two hexadecimal numbers with a slash.
  8. Finish wal.txt by switching the log, printing the new segment name, a boolean pair saying there is at least one segment and they are all the same size, the entry counts of archive_status and summaries and the two settings that would fill them, then stop the cluster and say so.
hints:
  - 'pg_relation_filepath answers for a mapped catalogue even though its relfilenode is zero, which is the point of the comparison'
  - 'pg_controldata takes the data directory and needs no running server, so grep its output for the lines you want'
  - 'The server knows where it read its own configuration, so pg_settings has config_file, hba_file, ident_file and data_directory'
  - 'pg_walfile_name turns an LSN into the name of the segment it falls in, and pg_switch_wal moves to the next one'
solution: |
  cd /home/learner/lab/dd-t2
  W=/home/learner/lab/dd-t2
  D=$W/pgd
  initdb -D "$D" -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  pg_ctl -D "$D" -l lab.log -o "-p 5492 -c log_line_prefix= -c autovacuum=off -c unix_socket_directories=$W" start > /dev/null 2>&1
  Q="psql -w -X -h $W -p 5492 -d postgres"
  $Q -tAc "select count(*) as shared_relations from pg_class where relisshared" > shared.txt
  ls -1 "$D"/global | wc -l >> shared.txt
  ls -1 "$D"/global | grep -v "^[0-9]" >> shared.txt
  $Q -tAc "select count(*) filter (where n ~ '^[0-9]+$') as named_by_a_number, count(*) filter (where n like '%_fsm') as free_space_maps, count(*) filter (where n like '%_vm') as visibility_maps, count(*) filter (where not n ~ '^[0-9]+(_fsm|_vm)?$') as named_files from pg_ls_dir('global') as n" >> shared.txt
  $Q -tAc "select (select count(*) from pg_ls_dir('global') as n where n ~ '^[0-9]+$') = (select count(*) from pg_class where relisshared) as every_shared_relation_has_one_file_here" >> shared.txt
  $Q -tAc "select pg_relation_filepath('pg_database') as a_shared_catalogue, (select relfilenode from pg_class where oid = 'pg_database'::regclass) as its_file_number_column" >> shared.txt
  $Q -tAc "select pg_relation_filepath('pg_class') as a_mapped_one_per_database, (select relfilenode from pg_class where oid = 'pg_class'::regclass) as its_file_number_column" >> shared.txt
  ls -l "$D"/global/pg_filenode.map "$D"/base/5/pg_filenode.map | awk '{print $5, $9}' | sed "s#$D/##" >> shared.txt
  ls -l "$D"/global/pg_control | awk '{print $5, "bytes"}' > control.txt
  pg_controldata -D "$D" | wc -l >> control.txt
  pg_controldata -D "$D" | grep -E "^(pg_control version|Catalog version|Database cluster state|Database block size|Blocks per segment|WAL block size|Bytes per WAL segment|Maximum size of a TOAST chunk|Data page checksum version)" >> control.txt
  pg_controldata -D "$D" | grep -E "^(wal_level|max_connections|max_worker_processes|max_wal_senders)" >> control.txt
  pg_controldata -D "$D" | grep -cE "^(System identifier|Latest checkpoint location|Time of latest checkpoint)" >> control.txt
  $Q -tAc "select catalog_version_no, pg_control_version from pg_control_system()" >> control.txt
  grep -c . "$D"/postgresql.conf > config.txt
  grep -vE "^[[:space:]]*#|^$" "$D"/postgresql.conf | wc -l >> config.txt
  grep -vE "^[[:space:]]*#|^$" "$D"/postgresql.conf | head -6 >> config.txt
  cat "$D"/postgresql.auto.conf >> config.txt
  grep -vE "^[[:space:]]*#|^$" "$D"/pg_hba.conf >> config.txt
  grep -cvE "^[[:space:]]*#|^$" "$D"/pg_ident.conf >> config.txt
  $Q -tAc "select name, replace(setting, '$D', '<the data directory>') as where_it_is from pg_settings where name in ('config_file', 'hba_file', 'ident_file', 'data_directory') order by name" >> config.txt
  psql -w -X -d learner -tAc "select name, setting from pg_settings where name in ('config_file', 'data_directory') order by name" >> config.txt
  psql -w -X -d learner -tAc "select setting like '/etc/%' as the_package_keeps_the_configuration_elsewhere from pg_settings where name = 'config_file'" >> config.txt
  ls -1 "$D"/pg_wal > wal.txt
  ls -l "$D"/pg_wal/*0000000* | awk '{print $5}' | sort -u >> wal.txt
  $Q -tAc "select setting, setting::int / 1024 / 1024 as megabytes from pg_settings where name = 'wal_segment_size'" >> wal.txt
  $Q -tAc "select pg_walfile_name(pg_current_wal_lsn()) as the_file_it_is_writing_to, length(pg_walfile_name(pg_current_wal_lsn())) as hex_characters, substr(pg_walfile_name(pg_current_wal_lsn()), 1, 8) as the_timeline" >> wal.txt
  $Q -tAc "select pg_current_wal_lsn()::text ~ '^[0-9A-F]+/[0-9A-F]+$' as an_lsn_is_two_hex_numbers_with_a_slash" >> wal.txt
  $Q -tAc "select pg_switch_wal() is not null as switched" >> wal.txt
  $Q -tAc "select pg_walfile_name(pg_current_wal_lsn()) as and_now_it_is_writing_to" >> wal.txt
  $Q -tAc "select count(*) >= 1 as there_is_at_least_one_segment, count(distinct size) = 1 as and_they_are_all_the_same_size from pg_ls_waldir() where name ~ '^[0-9A-F]{24}$'" >> wal.txt
  ls -1 "$D"/pg_wal/archive_status | wc -l >> wal.txt
  ls -1 "$D"/pg_wal/summaries | wc -l >> wal.txt
  $Q -tAc "select name, setting from pg_settings where name in ('archive_mode', 'summarize_wal') order by name" >> wal.txt
  pg_ctl -D "$D" -m fast stop > /dev/null 2>&1
  test -f "$D"/postmaster.pid || echo "the cluster is stopped" >> wal.txt
  rm -rf "$D"
checks:
  - name: "global and the relations with no file number"
    run: cd /home/learner/lab/dd-t2 && test -s shared.txt && cat shared.txt
    expect: |
      46
      59
      pg_control
      pg_filenode.map
      pg_internal.init
      46|5|5|3
      t
      global/1262|0
      base/5/1259|0
      524 base/5/pg_filenode.map
      524 global/pg_filenode.map
  - name: "the control file"
    run: cd /home/learner/lab/dd-t2 && test -s control.txt && cat control.txt
    expect: |
      8192 bytes
      51
      pg_control version number:            1800
      Catalog version number:               202506291
      Database cluster state:               in production
      Database block size:                  8192
      Blocks per segment of large relation: 131072
      WAL block size:                       8192
      Bytes per WAL segment:                16777216
      Maximum size of a TOAST chunk:        1996
      Data page checksum version:           1
      wal_level setting:                    replica
      max_connections setting:              100
      max_worker_processes setting:         8
      max_wal_senders setting:              10
      2
      202506291|1800
  - name: "the configuration files"
    run: cd /home/learner/lab/dd-t2 && test -s config.txt && cat config.txt
    expect: |
      741
      14
      max_connections = 100			# (change requires restart)
      shared_buffers = 128MB			# min 128kB
      dynamic_shared_memory_type = posix	# the default is usually the first option
      max_wal_size = 1GB
      min_wal_size = 80MB
      log_timezone = 'Etc/UTC'
      # Do not edit this file manually!
      # It will be overwritten by the ALTER SYSTEM command.
      local   all             all                                     trust
      host    all             all             127.0.0.1/32            trust
      host    all             all             ::1/128                 trust
      local   replication     all                                     trust
      host    replication     all             127.0.0.1/32            trust
      host    replication     all             ::1/128                 trust
      0
      config_file|<the data directory>/postgresql.conf
      data_directory|<the data directory>
      hba_file|<the data directory>/pg_hba.conf
      ident_file|<the data directory>/pg_ident.conf
      config_file|/etc/postgresql/18/main/postgresql.conf
      data_directory|/var/lib/postgresql/18/main
      t
  - name: "the write ahead log"
    run: cd /home/learner/lab/dd-t2 && test -s wal.txt && cat wal.txt
    expect: |
      000000010000000000000001
      archive_status
      summaries
      16777216
      16777216|16
      000000010000000000000001|24|00000001
      t
      t
      000000010000000000000002
      t|t
      0
      0
      archive_mode|off
      summarize_wal|off
      the cluster is stopped
```

```task
id: p-dd-engines
title: "A tablespace, a spill, a clean stop and the other engines"
folder: /home/learner/lab/dd-t3
timeout: 300
setup: |
  mkdir -p /home/learner/lab/dd-t3
  cd /home/learner/lab/dd-t3
  if [ -d pgd ]; then pg_ctl -D pgd -m immediate stop > /dev/null 2>&1; fi
  rm -rf pgd space
  rm -f space.txt temp.txt stop.txt engines.txt initdb.log lab.log dd3.db
  mysql learner -e "drop table if exists dd3_m" > /dev/null 2>&1
goal: |
  1. Make a cluster of your own in pgd inside the task folder and start it on port 5493 with its socket in the task folder, autovacuum off and an empty log line prefix.
  2. In space.txt, make a directory called space and a tablespace in it, list the tablespace names, list pg_tblspc with the oid masked, print the link line with its mode and its target, and list what the server made inside the tablespace directory. Then print the same directory name built out of the server version and the catalog version.
  3. Still in space.txt, create a table in that tablespace, insert a row, print a boolean saying its path goes through the link, and print the one file under the tablespace with the catalog version and the file number masked. Then drop the table and the tablespace and count what is left in pg_tblspc.
  4. In temp.txt, count the pgsql_tmp entries under base before anything has spilled, and print the three settings that govern temporary files.
  5. Still in temp.txt, turn on logging of temporary files, set work_mem to 64kB and run a sort of three hundred thousand rows. Say that the spill was logged, print the first logged line with the file name and the size masked, show that the pgsql_tmp directory is there, and count the files left in it.
  6. Finish temp.txt with a boolean per database saying its size is the sum of the sizes of the files in its directory.
  7. In stop.txt, stop the cluster cleanly, count the entries left at the top, say that the pid file is gone and the options file stayed, list what is under pg_stat and print the cluster state from the control file. Then start it again, print the state again, count what is left under pg_stat, and stop it.
  8. In engines.txt, read the MySQL data directory, the system tablespace file and the redo capacity. Make an InnoDB table, print its tablespace name and file with the size flag, print the matching row of the files view, drop it and count the tablespaces of yours that are left. Then make an SQLite file with two thousand rows, print the page size, the page count and their product against the size of the file, list the files beside it, open a write ahead log transaction and list them again from inside it, list them once more after it closed, and finish with the integrity check.
hints:
  - 'A tablespace is a symbolic link named after its oid, so mask the oid with sed and the line reproduces'
  - 'log_temp_files set to zero logs every spill file with its path and its size, and the log is the file pg_ctl was given'
  - 'A dot command inside the sqlite shell can run a shell command, which is the only way to list the files while the connection is still open'
  - 'pg_ls_tmpdir counts the files in the temporary directory right now, which is not the same question as whether the directory exists'
solution: |
  cd /home/learner/lab/dd-t3
  W=/home/learner/lab/dd-t3
  D=$W/pgd
  initdb -D "$D" -U learner --auth=trust -E UTF8 > initdb.log 2>&1
  pg_ctl -D "$D" -l lab.log -o "-p 5493 -c log_line_prefix= -c autovacuum=off -c unix_socket_directories=$W" start > /dev/null 2>&1
  Q="psql -w -X -h $W -p 5493 -d postgres"
  mkdir -p "$W"/space
  $Q -c "create tablespace dd3_s location '$W/space'" > space.txt
  $Q -tAc "select spcname from pg_tablespace order by oid" >> space.txt
  ls -1 "$D"/pg_tblspc | sed -E 's/^[0-9]+$/<the tablespace oid>/' >> space.txt
  ls -l "$D"/pg_tblspc | tail -1 | awk '{print $1, "<oid> ->", $NF}' >> space.txt
  ls -1 "$W"/space >> space.txt
  $Q -tAc "select 'PG_' || (current_setting('server_version_num')::int / 10000)::text || '_' || (select catalog_version_no from pg_control_system())::text as what_that_name_is_made_of" >> space.txt
  $Q -c "create table dd3_t (id int) tablespace dd3_s" -c "insert into dd3_t values (1)" >> space.txt
  $Q -tAc "select pg_relation_filepath('dd3_t') ~ '^pg_tblspc/[0-9]+/PG_18_[0-9]+/5/[0-9]+$' as the_path_goes_through_the_link" >> space.txt
  find "$W"/space -type f | sed -E "s#$W/space/##" | sed -E 's#^(PG_18_)[0-9]+#\1<catalogue version>#' | sed -E 's#/[0-9]+$#/<file number>#' >> space.txt
  $Q -c "drop table dd3_t" -c "drop tablespace dd3_s" >> space.txt
  ls -1 "$D"/pg_tblspc | wc -l >> space.txt
  ls -1 "$D"/base | grep -c pgsql_tmp > temp.txt
  $Q -tAc "select name, setting from pg_settings where name in ('temp_file_limit', 'temp_tablespaces', 'work_mem') order by name" >> temp.txt
  $Q -c "set log_temp_files = 0" -c "set work_mem = '64kB'" -c "select count(*) from (select g from generate_series(1, 300000) g order by g) t" > /dev/null 2>&1
  N=$(grep -c "temporary file" lab.log)
  test "$N" -ge 1 && echo "the spill was logged" >> temp.txt
  grep "temporary file" lab.log | head -1 | sed -E 's/pgsql_tmp[0-9]+\.[0-9]+/pgsql_tmp<pid>.<n>/; s/size [0-9]+/size <bytes>/' >> temp.txt
  ls -1 "$D"/base | grep pgsql_tmp >> temp.txt
  $Q -tAc "select count(*) as files_left_in_there from pg_ls_tmpdir()" >> temp.txt
  $Q -tAc "select datname, pg_database_size(oid) = (select sum((pg_stat_file('base/' || oid || '/' || name)).size) from pg_ls_dir('base/' || oid) as name) as the_size_is_the_sum_of_the_files from pg_database order by oid" >> temp.txt
  pg_ctl -D "$D" -m fast stop > /dev/null 2>&1
  ls -1 "$D" | wc -l > stop.txt
  test -f "$D"/postmaster.pid || echo "the pid file is gone" >> stop.txt
  test -f "$D"/postmaster.opts && echo "the options file stays behind" >> stop.txt
  ls -1 "$D"/pg_stat >> stop.txt
  pg_controldata -D "$D" | grep "Database cluster state" >> stop.txt
  pg_ctl -D "$D" -l lab.log -o "-p 5493 -c log_line_prefix= -c autovacuum=off -c unix_socket_directories=$W" start > /dev/null 2>&1
  pg_controldata -D "$D" | grep "Database cluster state" >> stop.txt
  ls -1 "$D"/pg_stat | wc -l >> stop.txt
  pg_ctl -D "$D" -m fast stop > /dev/null 2>&1
  mysql learner -N -e "select @@datadir, @@innodb_data_file_path, @@innodb_redo_log_capacity" > engines.txt
  mysql learner -e "create table dd3_m (id int primary key, note varchar(40)) engine = innodb" > /dev/null 2>&1
  mysql learner -t -e "select t.name, t.file_size > 0 as has_a_size, d.path from information_schema.innodb_tablespaces t join information_schema.innodb_datafiles d using (space) where t.name = 'learner/dd3_m'" >> engines.txt
  mysql learner -t -e "select file_name, file_type, extent_size from information_schema.files where file_name like './learner/%'" >> engines.txt
  mysql learner -e "drop table dd3_m" > /dev/null 2>&1
  mysql learner -N -e "select count(*) as tablespaces_of_ours_left from information_schema.innodb_tablespaces where name like 'learner/%'" >> engines.txt
  sqlite3 dd3.db "create table dd3_q (id integer primary key, note text)" "insert into dd3_q select value, 'row ' || value from generate_series(1, 2000)"
  sqlite3 -table dd3.db "select (select * from pragma_page_size) as page_size, (select * from pragma_page_count) as page_count, (select * from pragma_page_size) * (select * from pragma_page_count) as what_the_file_should_be" >> engines.txt
  ls -l dd3.db | awk '{print $5, "bytes"}' >> engines.txt
  ls -1 dd3.db* >> engines.txt
  printf '%s\n' "pragma journal_mode = wal;" "begin;" "insert into dd3_q values (9999, 'one more');" ".shell ls -1 dd3.db*" "commit;" | sqlite3 dd3.db >> engines.txt
  ls -1 dd3.db* >> engines.txt
  sqlite3 dd3.db "pragma integrity_check" >> engines.txt
  rm -rf "$D" "$W"/space dd3.db
checks:
  - name: "a tablespace is a symbolic link"
    run: cd /home/learner/lab/dd-t3 && test -s space.txt && cat space.txt
    expect: |
      CREATE TABLESPACE
      pg_default
      pg_global
      dd3_s
      <the tablespace oid>
      lrwxrwxrwx <oid> -> /home/learner/lab/dd-t3/space
      PG_18_202506291
      PG_18_202506291
      CREATE TABLE
      INSERT 0 1
      t
      PG_18_<catalogue version>/5/<file number>
      DROP TABLE
      DROP TABLESPACE
      0
  - name: "temporary files and what a size counts"
    run: cd /home/learner/lab/dd-t3 && test -s temp.txt && cat temp.txt
    expect: |
      0
      temp_file_limit|-1
      temp_tablespaces|
      work_mem|4096
      the spill was logged
      LOG:  temporary file: path "base/pgsql_tmp/pgsql_tmp<pid>.<n>", size <bytes>
      pgsql_tmp
      0
      template1|t
      template0|t
      postgres|t
  - name: "what a clean stop leaves behind"
    run: cd /home/learner/lab/dd-t3 && test -s stop.txt && cat stop.txt
    expect: |
      23
      the pid file is gone
      the options file stays behind
      pgstat.stat
      Database cluster state:               shut down
      Database cluster state:               in production
      0
  - name: "the same questions in the other engines"
    run: cd /home/learner/lab/dd-t3 && test -s engines.txt && cat engines.txt
    expect: |
      /var/lib/mysql/	ibdata1:12M:autoextend	33554432
      +---------------+------------+---------------------+
      | name          | has_a_size | PATH                |
      +---------------+------------+---------------------+
      | learner/dd3_m |          1 | ./learner/dd3_m.ibd |
      +---------------+------------+---------------------+
      +---------------------+------------+-------------+
      | FILE_NAME           | FILE_TYPE  | EXTENT_SIZE |
      +---------------------+------------+-------------+
      | ./learner/dd3_m.ibd | TABLESPACE |     1048576 |
      +---------------------+------------+-------------+
      0
      +-----------+------------+-------------------------+
      | page_size | page_count | what_the_file_should_be |
      +-----------+------------+-------------------------+
      | 4096      | 10         | 40960                   |
      +-----------+------------+-------------------------+
      40960 bytes
      dd3.db
      wal
      dd3.db
      dd3.db-shm
      dd3.db-wal
      dd3.db
      ok
```
