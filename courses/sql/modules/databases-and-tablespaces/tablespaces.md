---
id: tablespaces
title: "Tablespaces"
summary: "A tablespace is a name for a directory. Give a relation that name and its files are written there instead of under the data directory, which is how a table ends up on a different disk from the cluster that owns it. The statements are four lines long; the cost is that the cluster is no longer one directory you can copy, and every backup, every restore and every replica has to be told about the extra paths."
minutes: 45
objectives:
  - Read the two tablespaces a cluster is born with and what each one holds
  - Work through the three refusals that stand between you and a new tablespace
  - Find the version directory the server creates and the symlink it leaves behind
  - Put a table and an index in a tablespace and read the file path back
  - Move a relation with ALTER and measure the lock that move takes
  - Set default_tablespace and temp_tablespaces and say what each one covers
  - Attach planner cost options to one tablespace
  - Grant CREATE on a tablespace and read the one privilege it has
  - Rename a tablespace, change its owner, and give a database a default
  - Read the refusal a non-empty tablespace gives and find what is inside it
  - Say what pg_dump records and what pg_basebackup has to be told
  - Compare MySQL general tablespaces and SQLite, which has no such thing
sources:
  - title: "PostgreSQL Tablespaces"
    url: https://www.postgresql.org/docs/18/manage-ag-tablespaces.html
  - title: "PostgreSQL CREATE TABLESPACE"
    url: https://www.postgresql.org/docs/18/sql-createtablespace.html
resources:
  - kind: reference
    title: "PostgreSQL ALTER TABLESPACE"
    url: https://www.postgresql.org/docs/18/sql-altertablespace.html
  - kind: reference
    title: "PostgreSQL Database File Layout"
    url: https://www.postgresql.org/docs/18/storage-file-layout.html
sandbox:
  profile: linux
  addons: [sql]
  nodes: 1
---

A PostgreSQL cluster is a directory. Every table, every index, every catalog row lives somewhere
under it, and that is the whole story until the day the directory is on a disk that is full, or slow,
or the wrong one. A tablespace is the answer to that day: a name registered in the catalog that
points at a directory somewhere else on the machine, and any relation can be told to use it.

The mechanism is small. `CREATE TABLESPACE` writes one row in `pg_tablespace` and one symlink in the
data directory. `CREATE TABLE ... TABLESPACE name` writes the table's files on the far side of that
symlink. There is no striping, no mirroring, no volume management - the server does not know or care
what is under the directory. If you want a table on an SSD, you mount the SSD somewhere, point a
tablespace at it, and name that tablespace when you create the table.

The cost is not in the statements, it is in everything that handled the data directory as a single
unit. A file copy of the data directory no longer contains the cluster. `pg_basebackup` has to be
told where to put each tablespace. A replica needs the same paths to exist, or a mapping. A dump
records the tablespace name and will not restore on a cluster that does not have one. Those are the
reasons to think twice, and this lesson walks through each of them with the error message it actually
produces.

## What a cluster starts with

Two tablespaces exist before you create anything, and both are built in.

```console runnable
$ psql -tA -F '|' -c "select spcname, pg_tablespace_location(oid), (select rolname from pg_roles where oid = spcowner) from pg_tablespace order by 1"
pg_default||postgres
pg_global||postgres
$ psql -c "\db"
       List of tablespaces
    Name    |  Owner   | Location
------------+----------+----------
 pg_default | postgres |
 pg_global  | postgres |
(2 rows)
```


`pg_default` is where relations go when nothing says otherwise - the `base` subdirectory of the data
directory. `pg_global` holds the handful of catalogs shared by every database in the cluster:
`pg_database`, `pg_authid`, `pg_tablespace` itself. Those live in the `global` subdirectory, and
nothing you write ever lands there.

Both are owned by `postgres`, the role that ran `initdb`, and `pg_tablespace_location` returns the
empty string for both. That empty string is not a missing value. It means this tablespace has no
location of its own: it is inside the data directory, so its path is whatever the data directory's
path is. Only a tablespace you create has a location to report.

`\db` is the psql shortcut for the same three columns, and it prints the location as a blank column
for the same reason.

Two settings decide where a relation goes when the statement does not say.

```console runnable
$ psql -tA -F '|' -c "select name, setting, boot_val from pg_settings where name in ('default_tablespace', 'temp_tablespaces') order by 1"
default_tablespace||
temp_tablespaces||
```


`setting` is the live value and `boot_val` is what the server compiles in. Both are the empty string
for both settings, and for these two the empty string means `pg_default`. Nothing is configured, so
everything lands under the data directory.

## Three refusals before a tablespace exists

A tablespace needs a directory, and the server is particular about it. Point `CREATE TABLESPACE` at
a path that is not there yet.

```console runnable
$ psql -c "CREATE TABLESPACE fast LOCATION '/var/lib/postgresql/spaces/fast'" 2>&1 | head -2
ERROR:  directory "/var/lib/postgresql/spaces/fast" does not exist
$ sudo mkdir -p /var/lib/postgresql/spaces/fast
```


The server does not create the directory. It will not call `mkdir` on a path a client handed it, so
the directory has to exist first and `sudo` is how it gets made here - `/var/lib/postgresql` belongs
to the operating system user the server runs as, and the `learner` account is not that user. Being a
PostgreSQL superuser and being the Unix user `postgres` are two different things, and this lesson
needs both.

With the directory in place, try again.

```console runnable
$ psql -c "CREATE TABLESPACE fast LOCATION '/var/lib/postgresql/spaces/fast'" 2>&1 | head -3
ERROR:  could not set permissions on directory "/var/lib/postgresql/spaces/fast": Operation not permitted
$ sudo chown postgres:postgres /var/lib/postgresql/spaces/fast
$ stat -c '%n %U %G %a' /var/lib/postgresql/spaces/fast
/var/lib/postgresql/spaces/fast postgres postgres 755
```


The second refusal is about ownership. The server intends to `chmod` the directory to 0700 so that
nothing but the server can read the files in it, and it cannot change the mode of a directory it does
not own. `Operation not permitted` is the system call failing, reported straight through. Handing the
directory to `postgres` fixes it, and `stat` shows the state the server is about to change: owned by
`postgres`, group `postgres`, mode 755 as `mkdir` left it.

Now the statement goes through.

```console runnable
$ psql -c "CREATE TABLESPACE fast LOCATION '/var/lib/postgresql/spaces/fast'"
CREATE TABLESPACE
$ psql -tA -F '|' -c "select spcname, pg_tablespace_location(oid), (select rolname from pg_roles where oid = spcowner), spcacl from pg_tablespace where spcname = 'fast'"
fast|/var/lib/postgresql/spaces/fast|learner|
```


`CREATE TABLESPACE` is the tag, and the catalog row has four fields worth reading. `spcname` is the
name you will use in SQL. `pg_tablespace_location` is the directory. The owner is `learner` - the
role that ran the statement, not `postgres`, because ownership in the catalog has nothing to do with
ownership on the filesystem. `spcacl` is empty, meaning no privileges have been granted explicitly;
the owner's rights are implicit and do not appear there.

## What the server put in the directory

The directory is not empty any more.

```console runnable
$ sudo ls -1 /var/lib/postgresql/spaces/fast
PG_18_202506291
$ sudo stat -c '%n %U %G %a' /var/lib/postgresql/spaces/fast/PG_18_202506291
/var/lib/postgresql/spaces/fast/PG_18_202506291 postgres postgres 700
$ sudo readlink /var/lib/postgresql/18/main/pg_tblspc/$(psql -tAc "select oid from pg_tablespace where spcname = 'fast'")
/var/lib/postgresql/spaces/fast
```


One subdirectory, named `PG_18_202506291`. The `18` is the major version and the number after it is
the catalog version, a value that changes whenever the system catalogs change shape. That naming is
deliberate: two clusters of different major versions can point tablespaces at the same directory and
never collide, which is what makes `pg_upgrade` able to leave tablespaces where they are. Its mode is
700 - the `chmod` the server was refused a moment ago, now that it owns the directory it made.

The last command is the other half of the mechanism. Inside the data directory there is a `pg_tblspc`
directory holding one symlink per tablespace, named after the tablespace's oid, pointing at the
location. The oid is read out of the catalog and substituted into the path, so the command works
whatever number this cluster assigned. That symlink is how the server finds the directory at startup,
and it is the reason a tablespace cannot be moved by moving its directory: the path is recorded in
two places, the symlink and `pg_tablespace`, and nothing updates either one for you.

## Only a superuser may create one

A role with `CREATEDB` can create databases all day and still cannot do this.

```console runnable
$ psql -q -c "CREATE ROLE tb_hand LOGIN PASSWORD 'labpass' CREATEDB" ; PGPASSWORD=labpass psql -h 127.0.0.1 -U tb_hand -d learner -c "CREATE TABLESPACE slow LOCATION '/var/lib/postgresql/spaces/slow'" 2>&1 | head -3
ERROR:  permission denied to create tablespace "slow"
HINT:  Must be superuser to create a tablespace.
```


`permission denied to create tablespace "slow"` with a `HINT` that says exactly which attribute is
missing. There is no `CREATETABLESPACE` attribute to grant - the requirement is superuser and nothing
less, because the statement makes the server write to a path the client chose. Everything after this
point can be delegated with grants; creating the tablespace cannot. See [[roles-and-security]] for the
attributes that can be handed out.

## Putting a table in it

The `TABLESPACE` clause goes at the end of `CREATE TABLE`.

```console runnable
$ psql -q -c "CREATE TABLE ts_demo (id int, pad text) TABLESPACE fast" -c "INSERT INTO ts_demo select i, repeat('x', 100) from generate_series(1, 5000) i"
$ psql -tA -F '|' -c "select relname, reltablespace <> 0, split_part(pg_relation_filepath(oid), '/', 1) from pg_class where relname = 'ts_demo'"
ts_demo|t|pg_tblspc
```


Five thousand rows of a hundred characters each, enough to make the file worth looking at.
`reltablespace` is the `pg_class` column that records the choice, and the test `reltablespace <> 0` is
true because the relation names a tablespace. `pg_relation_filepath` returns the path to the
relation's first file relative to the data directory, and the first component of that path is
`pg_tblspc` rather than `base`.

The whole path is worth reading once.

```console runnable
$ psql -tAc "select pg_relation_filepath('ts_demo')"
pg_tblspc/60444/PG_18_202506291/16385/60446
$ psql -tA -F '|' -c "select pg_size_pretty(pg_tablespace_size('fast')), pg_size_pretty(pg_relation_size('ts_demo'))"
732 kB|696 kB
```


Four components after `pg_tblspc`: the tablespace oid, which is the symlink to step through; the
version directory; the database oid; and the relfilenode, the number that names the file on disk.
Every one of those numbers is assigned by this cluster and will be different on yours. For a relation
in `pg_default` the same function returns something like `base/16385/60446` - same shape, two fewer
components, because there is no symlink and no version directory to cross.

The two sizes do not agree, and that is expected. `pg_relation_size` is the table's own heap:
696 kB. `pg_tablespace_size` is everything under the directory: 732 kB, because the table also has a
free space map and a visibility map, and the `pad` column is long enough that PostgreSQL built a
TOAST relation to hold any oversized values. [[physical-storage]] takes those files apart.

## An index goes separately

An index is its own relation with its own `reltablespace`, and `CREATE INDEX` takes the same clause.

```console runnable
$ psql -c "CREATE INDEX ts_demo_id_idx ON ts_demo (id) TABLESPACE fast"
CREATE INDEX
$ psql -tA -F '|' -c "select c.relname, coalesce((select spcname from pg_tablespace where oid = c.reltablespace), 'pg_default (the database default)') from pg_class c where c.relname like 'ts_demo%' order by 1"
ts_demo|fast
ts_demo_id_idx|fast
```


Both are in `fast` now. The readback uses `coalesce` with a subquery so that a zero `reltablespace`
prints a sentence instead of a blank: the lookup against `pg_tablespace` returns no row for zero, and
a scalar subquery with no rows is null.

That zero is the detail to hold on to. A relation in the default tablespace does not store
`pg_default`'s oid - it stores 0, meaning "whatever the database's default is". Watch what happens
when the table is moved back.

```console runnable
$ psql -c "ALTER TABLE ts_demo SET TABLESPACE pg_default"
ALTER TABLE
$ psql -tA -F '|' -c "select relname, reltablespace <> 0, split_part(pg_relation_filepath(oid), '/', 1) from pg_class where relname like 'ts_demo%' order by 1"
ts_demo|f|base
ts_demo_id_idx|t|pg_tblspc
```


`ALTER TABLE` is the tag, and the table's `reltablespace` is now false against the `<> 0` test: zero,
not `pg_default`'s oid. The path confirms it, back to `base`. The index did not move. `SET TABLESPACE`
on a table moves the table, and nothing else - indexes, the TOAST relation and any partitions each
need their own statement. Forgetting that is how a tablespace ends up half emptied.

## The lock that move takes

`SET TABLESPACE` is not a catalog update. The server copies every file to the new directory, writes
the new path, and deletes the old files, and it holds `ACCESS EXCLUSIVE` on the relation for the
whole copy. A single reader is enough to stop it.

```console runnable
$ (psql -c "BEGIN; select count(*) from ts_demo; select pg_sleep(30)" > /dev/null 2>&1 &) ; sleep 1
$ psql -c "SET lock_timeout = '2s'; ALTER TABLE ts_demo SET TABLESPACE fast" 2>&1 | tail -2
SET
ERROR:  canceling statement due to lock timeout
$ psql -tAc "select pg_terminate_backend(pid) from pg_stat_activity where query like '%pg_sleep%' and pid <> pg_backend_pid()"
t
$ psql -c "ALTER TABLE ts_demo SET TABLESPACE fast"
ALTER TABLE
```


The first command starts a background session that opens a transaction, reads the table - which takes
`ACCESS SHARE` - and then sleeps for thirty seconds without committing. The `sleep 1` gives it time to
get there.

`SET lock_timeout = '2s'` says do not wait longer than two seconds for a lock, and two seconds later
the statement is cancelled: `canceling statement due to lock timeout`. Without that setting the
`ALTER` would have waited the full thirty seconds, and so would every query that arrived behind it,
because a waiting `ACCESS EXCLUSIVE` request blocks the readers queueing up after it.

`pg_terminate_backend` ends the sleeping session - the `pid <> pg_backend_pid()` guard keeps the
statement from killing the session running it - and the move goes through first time. Plan this one
like a migration, not a configuration change: a large table is copied byte for byte and the table is
unreadable for the duration. [[locking]] has the lock table, and [[large-tables]] has the ways around
a copy this size.

## The two settings that choose for you

Naming the tablespace in every statement gets old. `default_tablespace` makes unqualified creates land
somewhere else.

```console runnable
$ psql -q -c "SET default_tablespace = fast" -c "CREATE TABLE ts_def (x int)" ; psql -tA -F '|' -c "select relname, (select spcname from pg_tablespace where oid = reltablespace) from pg_class where relname = 'ts_def'"
ts_def|fast
```


The table never mentioned a tablespace and ended up in `fast`. This is the setting to reach for when a
migration file is full of plain `CREATE TABLE` statements and you want all of them in one place: set
it once at the top. It applies to tables, indexes and anything else with files, and an explicit
`TABLESPACE` clause still wins.

`temp_tablespaces` is the other one, and it covers different ground.

```console runnable
$ psql -tA -F '|' -c "SET temp_tablespaces = fast; CREATE TEMP TABLE ts_tmp (x int); select split_part(pg_relation_filepath('ts_tmp'), '/', 1)"
SET
CREATE TABLE
pg_tblspc
$ psql -tA -F '|' -c "select current_setting('default_tablespace') = '', current_setting('temp_tablespaces') = ''"
t|t
```


The temporary table's files are under `pg_tblspc`. The name is plural because the setting is a list:
give it several and the server picks one at random per temporary object, which is how you spread sort
spills across disks. It covers temporary tables and the files a large sort or hash writes when it
runs out of `work_mem`, which is usually the bigger reason to set it.

Both are back to the empty string at the end, because `SET` lasts for the session and each `psql`
invocation here is a new one. To make either stick, write it into the configuration file or attach it
to a database or a role - see [[configuration]].

## Cost options

A tablespace can carry planner settings of its own.

```console runnable
$ psql -c "ALTER TABLESPACE fast SET (random_page_cost = 1.1, seq_page_cost = 0.7)"
ALTER TABLESPACE
$ psql -tA -F '|' -c "select spcname, spcoptions from pg_tablespace where spcname = 'fast'"
fast|{random_page_cost=1.1,seq_page_cost=0.7}
```


`random_page_cost` and `seq_page_cost` are the planner's estimates of what a page fetch costs, and
setting them per tablespace is how you tell the planner that this one is an SSD where random reads
are nearly as cheap as sequential ones. They are stored in `spcoptions` as an array of text, and the
only other options accepted are `effective_io_concurrency` and `maintenance_io_concurrency`. Anything
else is rejected. [[query-tuning]] covers what these numbers do to a plan.

## Who may put objects in it

A tablespace has exactly one privilege, and without it a role cannot use the tablespace at all.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U tb_hand -d learner -c "CREATE DATABASE tb_own TABLESPACE fast" 2>&1 | head -2
ERROR:  permission denied for tablespace fast
$ psql -c "GRANT CREATE ON TABLESPACE fast TO tb_hand"
GRANT
$ psql -tAc "select spcacl from pg_tablespace where spcname = 'fast'"
{learner=C/learner,tb_hand=C/learner}
```


`permission denied for tablespace fast` - the role has `CREATEDB`, so creating a database is allowed,
but putting it in this tablespace is not. After the grant, `spcacl` reads
`{learner=C/learner,tb_hand=C/learner}`: owner first, then the grantee, and the letter is `C` for
`CREATE` in both. There is no `USAGE` on a tablespace and nothing else to grant; `C` is the whole
vocabulary.

With the privilege in hand the role can go ahead.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -U tb_hand -d learner -c "CREATE DATABASE tb_own TABLESPACE fast"
CREATE DATABASE
$ psql -tA -F '|' -c "select datname, (select rolname from pg_roles where oid = datdba), (select spcname from pg_tablespace where oid = dattablespace) from pg_database where datname = 'tb_own'"
tb_own|tb_hand|fast
$ psql -q -c "DROP DATABASE tb_own" -c "REVOKE CREATE ON TABLESPACE fast FROM tb_hand"
```


`CREATE DATABASE` this time, and the readback shows all three facts at once: the database exists, it
is owned by `tb_hand`, and its default tablespace is `fast`, so every relation created in it without a
`TABLESPACE` clause will land there. The `REVOKE` at the end puts the privilege back, and the grant disappears from `spcacl` with
it.

## Rename and owner

The name is catalog metadata, and changing it touches nothing on disk.

```console runnable
$ psql -c "ALTER TABLESPACE fast RENAME TO archive"
ALTER TABLESPACE
$ psql -tA -F '|' -c "select (select count(*) from pg_tablespace where spcname = 'fast'), (select pg_tablespace_location(oid) from pg_tablespace where spcname = 'archive')"
0|/var/lib/postgresql/spaces/fast
$ psql -tA -F '|' -c "select relname, (select spcname from pg_tablespace where oid = reltablespace) from pg_class where relname = 'ts_demo'"
ts_demo|archive
```


There is no tablespace called `fast` any more, and the one called `archive` still reports
`/var/lib/postgresql/spaces/fast` as its location. A tablespace's name and its directory are
independent from the moment it is created, and after a rename they disagree. Anybody reading the
filesystem will draw the wrong conclusion, which is a good argument for naming the directory after
what it is - the disk, the mount - rather than after what you plan to put in it.

Relations follow the rename without being touched, because `reltablespace` holds the oid and the oid
did not change.

Ownership moves the same way.

```console runnable
$ psql -c "ALTER TABLESPACE archive OWNER TO tb_hand"
ALTER TABLESPACE
$ psql -tA -F '|' -c "select spcname, (select rolname from pg_roles where oid = spcowner) from pg_tablespace where spcname = 'archive'"
archive|tb_hand
```


The new owner can rename it, drop it and grant `CREATE` on it. What is already inside keeps its own
owners - a tablespace owner does not own the tables stored there, which is the same separation as a
schema owner and the tables in a schema.

## A database's default

A whole database can be pointed at a tablespace.

```console runnable
$ psql -q -c "CREATE DATABASE tb_shop TABLESPACE archive" ; psql -tA -F '|' -c "select datname, (select spcname from pg_tablespace where oid = dattablespace) from pg_database where datname = 'tb_shop'"
tb_shop|archive
```


`dattablespace` records it, and every relation created in `tb_shop` without a `TABLESPACE` clause will
be written under `archive`. This is the form that scales: one statement when the database is created,
and nothing to remember afterwards. [[backup-and-restore]] is where this choice costs something,
because the dump of such a database carries the tablespace name with it.

## The refusal when it is not empty

`DROP TABLESPACE` is all or nothing.

```console runnable
$ psql -c "DROP TABLESPACE archive" 2>&1 | head -3
ERROR:  tablespace "archive" is not empty
$ psql -q -c "DROP DATABASE tb_shop"
```


`tablespace "archive" is not empty` and that is the entire message. No `DETAIL` listing what is in
there, no `HINT`, and no `CASCADE` clause to force it - unlike a schema, a tablespace will not drop
its contents for you. The thing blocking the drop here was the database, and dropping that is the only
way forward.

That still is not enough, and finding out why takes a query.

```console runnable
$ psql -tAc "select count(*) from pg_class where reltablespace = (select oid from pg_tablespace where spcname = 'archive')"
5
$ psql -tA -F '|' -c "select n.nspname, regexp_replace(c.relname, '[0-9]+', 'OID', 'g'), c.relkind from pg_class c join pg_namespace n on n.oid = c.relnamespace where c.reltablespace = (select oid from pg_tablespace where spcname = 'archive') order by 2"
pg_toast|pg_toast_OID|t
pg_toast|pg_toast_OID_index|i
public|ts_def|r
public|ts_demo|r
public|ts_demo_id_idx|i
```


Five relations where you created three. The two tables and the index are the ones you asked for; the
other two are the TOAST relation for the `pad` column and the index on it, named after the oid of
their parent - the `regexp_replace` here is only standing in for a number that differs on every
cluster. TOAST relations follow their table's tablespace automatically and have to leave the same way.

The important limitation is the one this query cannot show you. `pg_class` is per database, so this
only finds relations in the database you are connected to. A tablespace holding a table in some other
database still refuses to drop and this query returns nothing, and the only way to be sure is to
check `pg_tablespace`'s oid against every database in turn. That is why the database was dropped
first.

Empty it and the drop goes through.

```console runnable
$ psql -q -c "DROP TABLE ts_def" -c "ALTER INDEX ts_demo_id_idx SET TABLESPACE pg_default" -c "ALTER TABLE ts_demo SET TABLESPACE pg_default"
$ psql -c "DROP TABLESPACE archive"
DROP TABLESPACE
```


Two `ALTER` statements for two relations, and the TOAST relations go with their table. Then
`DROP TABLESPACE` with no complaint.

The directory is a different matter.

```console runnable
$ sudo ls -1a /var/lib/postgresql/spaces/fast
.
..
$ psql -tA -F '|' -c "select count(*) from pg_tablespace"
2
```


`.` and `..` and nothing else. The server removed the version directory it created and the symlink in
`pg_tblspc`, and left your directory exactly where it was. That is correct behaviour - it did not
create the directory, so it does not remove it - and it means a dropped tablespace leaves an empty
directory behind that you have to clean up, and a recreated one will happily reuse it. The cluster is
back to the two tablespaces it started with.

## What a dump records and what a backup needs

Put the table back in a tablespace and dump its definition.

```console runnable
$ psql -q -c "CREATE TABLESPACE archive LOCATION '/var/lib/postgresql/spaces/fast'" -c "ALTER TABLE ts_demo SET TABLESPACE archive"
$ pg_dump --schema-only -t ts_demo | grep -i -e tablespace -e "^CREATE"
SET default_tablespace = archive;
-- Name: ts_demo; Type: TABLE; Schema: public; Owner: learner; Tablespace: archive
CREATE TABLE public.ts_demo (
SET default_tablespace = '';
CREATE INDEX ts_demo_id_idx ON public.ts_demo USING btree (id);
```


`pg_dump` does not write a `TABLESPACE` clause. It sets `default_tablespace` before the object and
clears it afterwards, which is the same trick you would use by hand, and it writes the tablespace name
into the comment header above the object. The effect is the same and the consequence is worth being
clear about: restoring this dump into a cluster that has no tablespace called `archive` fails on the
`SET`, before any table is created.

There is a switch for that.

```console runnable
$ pg_dump --schema-only --no-tablespaces -t ts_demo | grep -i -c tablespace
0
$ pg_basebackup --help | grep -i tablespace
  -T, --tablespace-mapping=OLDDIR=NEWDIR
                         relocate tablespace in OLDDIR to NEWDIR
$ sudo ls -1 /var/lib/postgresql/18/main/pg_tblspc | wc -l
1
```


`--no-tablespaces` leaves every mention out - the grep count is zero - and every object lands in the
target cluster's default. That is almost always what you want when restoring somewhere else, and it
is worth knowing before you need it rather than during a restore.

A physical backup has the harder version of the problem. `pg_basebackup` copies the data directory,
and the data directory only contains a symlink to an absolute path. If that path already exists -
because the backup is going to the same machine - the copy would write into the live tablespace, so
the tool requires `-T OLDDIR=NEWDIR` for each one. The last command counts the entries in
`pg_tblspc`: one symlink for the one tablespace, each of which is one mapping you have to supply.
Streaming replication has the same requirement and the same answer. [[replication]] and
[[backup-and-restore]] go through both.

Clean up: move the table home, drop it, drop the tablespace and the role, and remove the directories.

```console runnable
$ psql -q -c "ALTER TABLE ts_demo SET TABLESPACE pg_default" -c "DROP TABLE ts_demo" -c "DROP TABLESPACE archive" -c "DROP ROLE tb_hand"
$ sudo rmdir /var/lib/postgresql/spaces/fast /var/lib/postgresql/spaces
$ psql -tA -F '|' -c "select spcname from pg_tablespace order by 1"
pg_default
pg_global
```


Back to `pg_default` and `pg_global`, and `/var/lib/postgresql/spaces` is gone.

## Other engines

MySQL has tablespaces and they work differently. Every InnoDB table already lives in one - its own
file, by default - and a general tablespace is a shared file that several tables can be put in.

```console runnable
$ mysql -e "create tablespace sp_ts add datafile 'sp_ts.ibd'; create table learner.ts_m (x int) tablespace sp_ts;" 2>&1 | head -2
$ mysql -B -N -e "select name, space_type from information_schema.innodb_tablespaces where name = 'sp_ts'"
sp_ts	General
$ mysql -B -N -e "select t.name, s.name from information_schema.innodb_tables t join information_schema.innodb_tablespaces s on s.space = t.space where t.name = 'learner/ts_m'"
learner/ts_m	sp_ts
```


`CREATE TABLESPACE sp_ts ADD DATAFILE 'sp_ts.ibd'` names a file rather than a directory, which is the
first difference: a MySQL general tablespace is one file and a PostgreSQL tablespace is a directory
with one file per relation. `space_type` reads `General` to distinguish it from the per-table spaces
and the system tablespace. The second query joins `innodb_tables` to `innodb_tablespaces` to show the
table sitting inside it.

```console runnable
$ mysql -B -N -e "select file_name, file_type from information_schema.files where tablespace_name = 'sp_ts'" 2>&1 | head -2
./sp_ts.ibd	TABLESPACE
$ mysql -e "drop table learner.ts_m; drop tablespace sp_ts;" 2>&1 | head -2
```


`information_schema.files` gives the path, relative to the data directory. Nothing here moves a table
between general tablespaces in place the way `ALTER TABLE ... SET TABLESPACE` does; the documented
route is to recreate the table. The grants differ too - MySQL wants the `CREATE TABLESPACE` privilege,
which can be granted to a non-root user, where PostgreSQL requires superuser.

SQLite has nothing of the kind, and for a reason.

```console runnable
$ rm -f /home/learner/lab/tb.db /var/tmp/tb.db
$ sqlite3 /home/learner/lab/tb.db "create table t (x int); insert into t values (1); select count(*) from t;"
1
$ sqlite3 /home/learner/lab/tb.db "pragma temp_store_directory" ; echo "(empty)"
(empty)
$ sqlite3 /var/tmp/tb.db "create table t (x int); select count(*) from t;"
0
$ ls -1 /home/learner/lab/tb.db /var/tmp/tb.db
/home/learner/lab/tb.db
/var/tmp/tb.db
$ rm -f /home/learner/lab/tb.db /var/tmp/tb.db
```


The database is one file and the file is the only storage decision there is. If you want data on
another disk, you put the file on another disk. `pragma temp_store_directory` exists and is empty, and
it has been deprecated for years - the modern answers are the `SQLITE_TMPDIR` environment variable or
`pragma temp_store = memory`. The last pair of commands makes a second database under `/var/tmp` and
lists both files, which is the whole of SQLite storage management: two files in two places, and
`ATTACH` if you want to query across them. [[other-engines]] has the rest of the comparison.

```quiz
id: tb-location
question: "pg_tablespace_location returns the empty string for both pg_default and pg_global on a brand new cluster. What does that empty string mean?"
options:
  - text: The tablespace has no location of its own because it lives inside the data directory
    correct: true
  - text: The location has not been configured yet and the server will refuse to write there
    correct: false
  - text: Only a superuser may read the location, and a non-superuser gets an empty string
    correct: false
  - text: The function reports the symlink target, and built-in tablespaces have no symlink to read because they are managed by initdb
    correct: false
explain: "pg_default is the base subdirectory of the data directory and pg_global is the global subdirectory. Neither has a path recorded in the catalog, because neither needs one - the path follows wherever the data directory is. Only a tablespace you create has a location to report, and the empty string is how the two built-ins say they do not."
```
```quiz
id: tb-mkdir
question: "CREATE TABLESPACE fails with the message that the directory does not exist. Why does the server not simply create it?"
options:
  - text: It refuses to create a directory at a path the client chose, so the directory has to exist before the statement runs
    correct: true
  - text: The server has no permission to create directories anywhere outside its data directory
    correct: false
  - text: It would create the directory if the statement included the DIRECTORY clause
    correct: false
  - text: It creates the directory only when the location is under the data directory
    correct: false
explain: "The path in a CREATE TABLESPACE statement comes from a client, and the server will not call mkdir on it. Creating the directory is an operating system job done by whoever administers the machine, which is also why it is the only part of this lesson that needs sudo rather than a PostgreSQL privilege."
```
```quiz
id: tb-chown
question: "The directory exists, and CREATE TABLESPACE now fails with could not set permissions on directory and Operation not permitted. What is wrong?"
options:
  - text: The directory is not owned by the operating system user the server runs as, so the server cannot change its mode to 0700
    correct: true
  - text: The directory is not empty, and the server refuses to take over a directory with files in it
    correct: false
  - text: The role running the statement is not a superuser
    correct: false
  - text: The filesystem is mounted read only
    correct: false
explain: "The server intends to chmod the directory to 0700 so nothing but the server can read the files it will write there, and chmod on a directory you do not own fails with EPERM. Handing the directory to the postgres operating system user with chown fixes it. A missing superuser attribute gives a different message that names the privilege."
```
```quiz
id: tb-super
question: "A role has CREATEDB and CREATEROLE but no superuser attribute. What happens when it runs CREATE TABLESPACE?"
options:
  - text: It is refused, and the hint says the attribute required is superuser
    correct: true
  - text: It succeeds, because CREATEDB covers creating storage for databases
    correct: false
  - text: It is refused unless the owner of the target directory grants CREATE on it first
    correct: false
  - text: It succeeds but the tablespace is owned by the bootstrap superuser
    correct: false
explain: "The refusal reads permission denied to create tablespace, with a hint saying the role must be a superuser. There is no attribute and no grant that can stand in for it, because the statement makes the server write to a path the client picked. Everything after creation - who may put objects in it, who owns it - can be delegated with grants."
```
```quiz
id: tb-zero
question: "A table is moved with ALTER TABLE t SET TABLESPACE pg_default. What does its pg_class.reltablespace column hold afterwards?"
options:
  - text: Zero, which means whatever the database default is rather than naming pg_default
    correct: true
  - text: The oid of pg_default, which is always 1663
    correct: false
  - text: Null, because the relation no longer names a tablespace
    correct: false
  - text: The oid of the database, since the database default now applies
    correct: false
explain: "A relation sitting in the default tablespace stores zero, not pg_default's oid. That indirection is what lets a database default apply to everything created in it without each relation recording the answer, and it is why a query looking for relations in a tablespace has to compare against a real oid and treat zero as a separate case."
```
```quiz
id: tb-index
question: "A table with two indexes and a TOAST relation is moved with one ALTER TABLE ... SET TABLESPACE. What ends up in the new tablespace?"
options:
  - text: The table and its TOAST relation, while each index needs its own ALTER INDEX
    correct: true
  - text: Everything - the table, both indexes and the TOAST relation
    correct: false
  - text: Only the table, with the TOAST relation and both indexes left behind
    correct: false
  - text: The table and both indexes, with the TOAST relation left behind
    correct: false
explain: "SET TABLESPACE on a table moves the table, and the TOAST relation and its index follow their parent. Indexes you created are separate relations with their own reltablespace and need ALTER INDEX ... SET TABLESPACE each. Missing them is how a tablespace that looks emptied still refuses to drop."
```
```quiz
id: tb-lock
question: "What does ALTER TABLE ... SET TABLESPACE do to concurrent readers of the table?"
options:
  - text: It blocks them, because the statement holds ACCESS EXCLUSIVE while it copies every file
    correct: true
  - text: Nothing, because it only rewrites the catalog row and the files are moved in the background
    correct: false
  - text: Readers already in a transaction continue, and new readers see the relation at its new location
    correct: false
  - text: It blocks writers only, since readers can be served from the old files until the copy finishes
    correct: false
explain: "The statement copies the relation byte for byte to the new directory, writes the new path and removes the old files, holding ACCESS EXCLUSIVE for the whole copy. A single open reader holding ACCESS SHARE is enough to make it wait, and once it is waiting every query arriving behind it queues up too. Plan it like a migration and give it a lock_timeout."
```
```quiz
id: tb-acl
question: "What does spcacl record when CREATE is granted on a tablespace to a role?"
options:
  - text: A C for the grantee, since CREATE is the only privilege a tablespace has
    correct: true
  - text: A UC pair, as USAGE is needed to reach the tablespace and CREATE to write in it
    correct: false
  - text: An rwC entry, covering read, write and create on the directory
    correct: false
  - text: Nothing, because tablespace access is controlled by the directory permissions rather than the catalog
    correct: false
explain: "A tablespace has exactly one privilege, CREATE, and it shows as C. There is no USAGE to grant, so a role either may put objects there or may not. The owner's own rights are implicit and only appear in spcacl once something has been granted explicitly, at which point the owner's entry is written out too."
```
```quiz
id: tb-dump
question: "How does pg_dump record that a table lives in a tablespace?"
options:
  - text: It sets default_tablespace before the object and clears it afterwards, so a cluster without that tablespace fails on the SET
    correct: true
  - text: It writes a TABLESPACE clause on the CREATE TABLE statement
    correct: false
  - text: It writes a CREATE TABLESPACE statement first, so the restore recreates the directory
    correct: false
  - text: It records nothing, because a tablespace is physical and a dump is logical
    correct: false
explain: "The dump emits SET default_tablespace = name before the object and SET default_tablespace = the empty string after it, plus the tablespace name in the comment header. Restoring into a cluster that has no such tablespace fails on that SET before any table is created, and --no-tablespaces is the switch that leaves every mention out so objects land in the target's default."
```
```mistakes
- mistake: Expecting CREATE TABLESPACE to create the directory
  fix: Create it first with mkdir. The server refuses to create a directory at a path a client supplied, and the message says only that the directory does not exist.
- mistake: Creating the directory and leaving it owned by root
  fix: chown it to the operating system user the server runs as, usually postgres. The server needs to chmod the directory to 0700 and cannot change the mode of a directory it does not own.
- mistake: Moving a tablespace by moving its directory
  fix: Do not. The path is recorded twice, in pg_tablespace and in the pg_tblspc symlink, and nothing updates either for you. Create a second tablespace at the new path, move the relations with ALTER, and drop the first.
- mistake: Assuming a table's indexes move with the table
  fix: Run ALTER INDEX ... SET TABLESPACE for each one. SET TABLESPACE on a table takes the table and its TOAST relation, and leaves every index you created where it was.
- mistake: Running SET TABLESPACE on a large table during business hours
  fix: Set a lock_timeout first and schedule it like a migration. The statement copies every file while holding ACCESS EXCLUSIVE, so the table is unreadable for the duration and queries queue up behind the waiting lock request.
- mistake: Reading reltablespace as the oid of pg_default
  fix: A relation in the default tablespace stores zero. Compare reltablespace against a real oid when you are looking for a tablespace's contents, and treat zero as the default rather than as a missing value.
- mistake: Trusting the directory name after a rename
  fix: Read pg_tablespace_location. ALTER TABLESPACE ... RENAME TO changes the catalog name only, so a tablespace called archive can still be sitting in a directory called fast. Name the directory after the disk, not after the contents.
- mistake: Reaching for DROP TABLESPACE ... CASCADE
  fix: There is no CASCADE. Empty the tablespace yourself - move every relation out and drop every database that uses it as a default - and then drop it. The refusal is one line that says it is not empty and names nothing.
- mistake: Checking only the current database for what blocks a drop
  fix: pg_class is per database, so a query against it finds nothing when the blocker is a relation in another database. Check pg_database.dattablespace and connect to each database in turn.
- mistake: Treating a copy of the data directory as a complete backup once a tablespace exists
  fix: The data directory holds only a symlink. Use pg_basebackup with a -T mapping for each tablespace, and when restoring a logical dump somewhere else use --no-tablespaces so objects land in the target cluster's default.
```

## Practice

```task
id: xt-make
title: "A tablespace of your own"
goal: |
  Work in `/home/learner/lab/databases/space`. Make the directory
  `/var/lib/postgresql/spaces/task1`, hand it to the operating system user the server runs as, and
  create a tablespace called `t1_space` pointing at it.

  Put a table `t1_rows` in that tablespace with two integer columns, `id` and `n`, and two hundred
  rows in it, and an index on `n` called `t1_rows_n_idx` in the same tablespace.

  Report what the built-in tablespaces say about their location, who owns yours and where it is, what
  the server created inside the directory, and where the two relations' files are.

  Drop the index, the table and the tablespace when you are done, and remove the directory.

  Write four files:

  1. `builtin.txt`: one line, the number of tablespaces whose location is the empty string.
  2. `mine.txt`: one line, the owner of your tablespace and its location, pipe separated.
  3. `vdir.txt`: one line, the number of entries the server created inside your directory.
  4. `where.txt`: one line, the first component of the table's file path and the first component of
     the index's file path, pipe separated.
folder: /home/learner/lab/databases/space
setup: |
  mkdir -p /home/learner/lab/databases/space
  rm -f /home/learner/lab/databases/space/*.txt
  psql -q -c "DROP TABLE IF EXISTS t1_rows" 2>/dev/null
  psql -q -c "DROP TABLESPACE IF EXISTS t1_space" 2>/dev/null
  sudo rm -rf /var/lib/postgresql/spaces/task1
hints:
  - "sudo mkdir -p then sudo chown postgres:postgres, and only then CREATE TABLESPACE - each refusal tells you which step is missing."
  - "pg_tablespace_location takes the oid, and an empty location is the empty string rather than null."
  - "split_part of pg_relation_filepath on a slash gives you the first component, which is base or pg_tblspc."
checks:
  - name: Both built-in tablespaces report no location of their own
    run: cd /home/learner/lab/databases/space && test -s builtin.txt && cat builtin.txt
    expect: "2"
  - name: The tablespace belongs to the role that created it
    run: cd /home/learner/lab/databases/space && test -s mine.txt && cat mine.txt
    expect: "learner|/var/lib/postgresql/spaces/task1"
  - name: The server created exactly one directory in there
    run: cd /home/learner/lab/databases/space && test -s vdir.txt && cat vdir.txt
    expect: "1"
  - name: Both relations are on the far side of the symlink
    run: cd /home/learner/lab/databases/space && test -s where.txt && cat where.txt
    expect: "pg_tblspc|pg_tblspc"
solution: |
  cd /home/learner/lab/databases/space
  psql -q -tAc "select count(*) from pg_tablespace where pg_tablespace_location(oid) = ''" > builtin.txt
  sudo mkdir -p /var/lib/postgresql/spaces/task1
  sudo chown postgres:postgres /var/lib/postgresql/spaces/task1
  psql -q -c "CREATE TABLESPACE t1_space LOCATION '/var/lib/postgresql/spaces/task1'"
  psql -q -tA -F '|' -c "select (select rolname from pg_roles where oid = spcowner), pg_tablespace_location(oid) from pg_tablespace where spcname = 't1_space'" > mine.txt
  sudo ls -1A /var/lib/postgresql/spaces/task1 | wc -l > vdir.txt
  psql -q -c "CREATE TABLE t1_rows (id int, n int) TABLESPACE t1_space"
  psql -q -c "INSERT INTO t1_rows select i, i * 2 from generate_series(1, 200) i"
  psql -q -c "CREATE INDEX t1_rows_n_idx ON t1_rows (n) TABLESPACE t1_space"
  psql -q -tA -F '|' -c "select split_part(pg_relation_filepath('t1_rows'), '/', 1), split_part(pg_relation_filepath('t1_rows_n_idx'), '/', 1)" > where.txt
  psql -q -c "DROP INDEX t1_rows_n_idx" -c "DROP TABLE t1_rows" -c "DROP TABLESPACE t1_space"
  sudo rmdir /var/lib/postgresql/spaces/task1
  cat builtin.txt mine.txt vdir.txt where.txt
```
```task
id: xt-move
title: "What moves and what stays"
goal: |
  Work in `/home/learner/lab/databases/move2`. Create a tablespace `t2_space` at
  `/var/lib/postgresql/spaces/task2`, and in it a table `t2_rows` with two integer columns `id` and
  `n` and an index on `n` called `t2_rows_n_idx`.

  List what is in the tablespace. Then move the table alone back to the default with one statement,
  and list what is left. Read the table's reltablespace value and the first component of each
  relation's file path.

  Clean up afterwards - move the index home too, drop both relations, drop the tablespace and remove
  the directory.

  Write four files:

  1. `both.txt`: one line, the relation names in the tablespace before the move, comma separated and
     alphabetical.
  2. `after.txt`: one line, the relation names left in it after the move, comma separated.
  3. `zero.txt`: one line, the table's reltablespace value.
  4. `path.txt`: one line, the first component of the table's file path and of the index's file path,
     pipe separated.
folder: /home/learner/lab/databases/move2
setup: |
  mkdir -p /home/learner/lab/databases/move2
  rm -f /home/learner/lab/databases/move2/*.txt
  psql -q -c "DROP TABLE IF EXISTS t2_rows" 2>/dev/null
  psql -q -c "DROP TABLESPACE IF EXISTS t2_space" 2>/dev/null
  sudo rm -rf /var/lib/postgresql/spaces/task2
hints:
  - "pg_class.reltablespace compared against the oid in pg_tablespace finds everything in one tablespace, and string_agg with an order by puts the names on one line."
  - "ALTER TABLE moves the table. The index is a relation of its own and takes ALTER INDEX."
  - "Two integer columns means no TOAST relation, so the listing has nothing in it you did not create."
checks:
  - name: A table and its index are two relations in there
    run: cd /home/learner/lab/databases/move2 && test -s both.txt && cat both.txt
    expect: "t2_rows,t2_rows_n_idx"
  - name: Moving the table leaves the index behind
    run: cd /home/learner/lab/databases/move2 && test -s after.txt && cat after.txt
    expect: "t2_rows_n_idx"
  - name: The moved table records a zero, not an oid
    run: cd /home/learner/lab/databases/move2 && test -s zero.txt && cat zero.txt
    expect: "0"
  - name: One relation is under base and the other still is not
    run: cd /home/learner/lab/databases/move2 && test -s path.txt && cat path.txt
    expect: "base|pg_tblspc"
solution: |
  cd /home/learner/lab/databases/move2
  sudo mkdir -p /var/lib/postgresql/spaces/task2
  sudo chown postgres:postgres /var/lib/postgresql/spaces/task2
  psql -q -c "CREATE TABLESPACE t2_space LOCATION '/var/lib/postgresql/spaces/task2'"
  psql -q -c "CREATE TABLE t2_rows (id int, n int) TABLESPACE t2_space"
  psql -q -c "CREATE INDEX t2_rows_n_idx ON t2_rows (n) TABLESPACE t2_space"
  psql -q -tAc "select string_agg(relname, ',' order by relname) from pg_class where reltablespace = (select oid from pg_tablespace where spcname = 't2_space')" > both.txt
  psql -q -c "ALTER TABLE t2_rows SET TABLESPACE pg_default"
  psql -q -tAc "select string_agg(relname, ',' order by relname) from pg_class where reltablespace = (select oid from pg_tablespace where spcname = 't2_space')" > after.txt
  psql -q -tAc "select reltablespace from pg_class where relname = 't2_rows'" > zero.txt
  psql -q -tA -F '|' -c "select split_part(pg_relation_filepath('t2_rows'), '/', 1), split_part(pg_relation_filepath('t2_rows_n_idx'), '/', 1)" > path.txt
  psql -q -c "ALTER INDEX t2_rows_n_idx SET TABLESPACE pg_default"
  psql -q -c "DROP TABLE t2_rows" -c "DROP TABLESPACE t2_space"
  sudo rmdir /var/lib/postgresql/spaces/task2
  cat both.txt after.txt zero.txt path.txt
```
```task
id: xt-drop
title: "The refusal and the directory left behind"
goal: |
  Work in `/home/learner/lab/databases/drop2`. Create a tablespace `t3_space` at
  `/var/lib/postgresql/spaces/task3` with a table `t3_rows` in it - two integer columns, `id` and
  `n` - and an index on `n` called `t3_rows_n_idx`.

  Try to drop the tablespace with both relations still in it and keep the refusal, with the error
  prefix taken off. Count what is actually inside. Then move both relations to the default, drop the
  tablespace, and keep the tag it prints. Finally find out what the server left on the filesystem.

  Drop the table and remove the directory when you are done.

  Write four files:

  1. `refusal.txt`: one line, the refusal, prefix removed.
  2. `inside.txt`: one line, the number of relations in the tablespace.
  3. `dropped.txt`: one line, the tag the successful drop printed.
  4. `left.txt`: one line, the directory the server left behind and the number of entries in it, pipe
     separated.
folder: /home/learner/lab/databases/drop2
setup: |
  mkdir -p /home/learner/lab/databases/drop2
  rm -f /home/learner/lab/databases/drop2/*.txt
  psql -q -c "DROP TABLE IF EXISTS t3_rows" 2>/dev/null
  psql -q -c "DROP TABLESPACE IF EXISTS t3_space" 2>/dev/null
  sudo rm -rf /var/lib/postgresql/spaces/task3
hints:
  - "sed is the usual way to take ERROR and the two spaces after the colon off a message."
  - "There is no CASCADE. Move the table and the index out with their own statements and the drop stops complaining."
  - "sudo ls -1A on the directory counts what is in it, and an empty count is what you are looking for."
checks:
  - name: The refusal says it is not empty and nothing else
    run: cd /home/learner/lab/databases/drop2 && test -s refusal.txt && cat refusal.txt
    expect: 'tablespace "t3_space" is not empty'
  - name: Two relations were blocking it
    run: cd /home/learner/lab/databases/drop2 && test -s inside.txt && cat inside.txt
    expect: "2"
  - name: An empty tablespace drops without complaint
    run: cd /home/learner/lab/databases/drop2 && test -s dropped.txt && cat dropped.txt
    expect: "DROP TABLESPACE"
  - name: The directory is still there and empty
    run: cd /home/learner/lab/databases/drop2 && test -s left.txt && cat left.txt
    expect: "/var/lib/postgresql/spaces/task3|0"
solution: |
  cd /home/learner/lab/databases/drop2
  sudo mkdir -p /var/lib/postgresql/spaces/task3
  sudo chown postgres:postgres /var/lib/postgresql/spaces/task3
  psql -q -c "CREATE TABLESPACE t3_space LOCATION '/var/lib/postgresql/spaces/task3'"
  psql -q -c "CREATE TABLE t3_rows (id int, n int) TABLESPACE t3_space"
  psql -q -c "CREATE INDEX t3_rows_n_idx ON t3_rows (n) TABLESPACE t3_space"
  psql -c "DROP TABLESPACE t3_space" 2>&1 | head -1 | sed -e 's/^ERROR:  //' > refusal.txt
  psql -q -tAc "select count(*) from pg_class where reltablespace = (select oid from pg_tablespace where spcname = 't3_space')" > inside.txt
  psql -q -c "ALTER INDEX t3_rows_n_idx SET TABLESPACE pg_default" -c "ALTER TABLE t3_rows SET TABLESPACE pg_default"
  psql -c "DROP TABLESPACE t3_space" > dropped.txt
  printf '%s|%s\n' /var/lib/postgresql/spaces/task3 "$(sudo ls -1A /var/lib/postgresql/spaces/task3 | wc -l)" > left.txt
  psql -q -c "DROP TABLE t3_rows"
  sudo rmdir /var/lib/postgresql/spaces/task3
  cat refusal.txt inside.txt dropped.txt left.txt
```
