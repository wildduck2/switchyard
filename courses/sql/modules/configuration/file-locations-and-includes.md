---
id: file-locations-and-includes
title: "File locations and includes"
summary: "The four parameters that say where everything else lives, the three include directives and the order they impose, what a relative path is relative to, and the same job in MySQL where the main file does nothing but include two directories."
minutes: 45
objectives:
  - "Name the four file location parameters and say why their source is always override."
  - "Split a configuration into an included file and a directory, and predict which line wins."
  - "Say what a relative include path is relative to, and fix the failure it causes."
  - "Tell a missing include from a missing optional include by the reload message alone."
  - "Run a server whose configuration lives outside the data directory, three different ways."
---

A cluster can be configured in one file, which is how `initdb` leaves it, or in a tree of files in another directory entirely, which is how every distribution ships it. The machinery for the second is three directives and four parameters, and it is small enough to learn in one sitting.

The reason to learn it is that almost every surprise in configuration is an ordering surprise. Two files set the same parameter, or a directory is read before a line that was meant to override it, or a relative path resolves somewhere nobody expected. One view answers all three, and it is the same view the last lesson used.

The work happens in `/home/learner/lab/fl`, on port 5443, with a cluster in `pc` and later a configuration directory in `cfg`.

## The four that say where everything is

```console runnable
$ initdb -D pc -U learner --locale=C --encoding=UTF8 > initdb.log 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ pg_ctl -D pc -l pc.log -o "-p 5443 -k /home/learner/lab/fl" start | tail -1
server started
```

```console runnable
$ export PGHOST=/home/learner/lab/fl PGPORT=5443 PGDATABASE=postgres
```

```console runnable
$ psql -c "select name, setting, context, source from pg_settings where category = 'File Locations' order by 1"
       name        |                 setting                 |  context   |  source  
-------------------+-----------------------------------------+------------+----------
 config_file       | /home/learner/lab/fl/pc/postgresql.conf | postmaster | override
 data_directory    | /home/learner/lab/fl/pc                 | postmaster | override
 external_pid_file |                                         | postmaster | default
 hba_file          | /home/learner/lab/fl/pc/pg_hba.conf     | postmaster | override
 ident_file        | /home/learner/lab/fl/pc/pg_ident.conf   | postmaster | override
(5 rows)
```

Five rows, four of which matter. `data_directory` is the cluster, `config_file` is the file being read right now, and `hba_file` and `ident_file` are the two authentication files covered in [[client-authentication]]. `external_pid_file` is empty because nothing asked for one.

Every one of them is `postmaster` context, so none can be changed without a restart, and every one of them reports a source of `override`. That source name means the postmaster worked the value out for itself rather than reading it from any of the rungs in the last lesson. It is the right answer even here, where three of them came from defaults relative to the data directory and will come from a file later in the lesson.

```console runnable
$ psql -tAq -c "select count(*) from pg_settings where context = 'postmaster'"
69
```

Sixty nine parameters need a restart on this build, and these four are the ones that make the other sixty five findable.

## One file into two

A file is included by name.

```console runnable
$ mkdir -p pc/conf.d; echo "work_mem = 31MB" > pc/conf.d/10-mem.conf; cat pc/conf.d/10-mem.conf
work_mem = 31MB
```

```console runnable
$ echo "include 'conf.d/10-mem.conf'" >> pc/postgresql.conf; tail -1 pc/postgresql.conf
include 'conf.d/10-mem.conf'
```

```console runnable
$ N=$(wc -l < pc.log); psql -tAq -c "select pg_reload_conf()" > /dev/null; until [ "$(wc -l < pc.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) pc.log | sed -E 's/^[^]]+\] //'
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "work_mem" changed to "31MB"
```

```console runnable
$ psql -tAq -c "select setting, sourcefile, sourceline from pg_settings where name = 'work_mem'"
31744|/home/learner/lab/fl/pc/conf.d/10-mem.conf|1
```

The reload names the parameter and the new value, and `pg_settings` points at the included file rather than at the file that included it. `sourceline` is one, because it is line one of that file.

```console runnable
$ psql -c "select regexp_replace(sourcefile, '^.*/', '') as file, sourceline, seqno, setting, applied from pg_file_settings where name = 'work_mem' order by seqno"
    file     | sourceline | seqno | setting | applied 
-------------+------------+-------+---------+---------
 10-mem.conf |          1 |    15 | 31MB    | t
(1 row)
```

The sequence number is the useful column here. Fifteen means this was the fifteenth setting the server read across all the files, and the fourteen before it are the lines `initdb` wrote into `postgresql.conf`. The include was processed where it appeared, so everything from the included file lands in the middle of the sequence, not at the end.

## Relative to what

The path in that directive was `conf.d/10-mem.conf` and the file is in the data directory, so it is tempting to read relative paths as relative to the data directory. They are not.

```console runnable
$ mkdir -p side; echo "work_mem = 71MB" > side/s.conf; ls side
s.conf
```

```console runnable
$ echo "include 'side/s.conf'" >> pc/postgresql.conf
```

```console runnable
$ N=$(wc -l < pc.log); psql -tAq -c "select pg_reload_conf()" > /dev/null; until [ "$(wc -l < pc.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) pc.log | sed -E 's/^[^]]+\] //'
LOG:  received SIGHUP, reloading configuration files
LOG:  could not open configuration file "/home/learner/lab/fl/pc/side/s.conf": No such file or directory
LOG:  configuration file "/home/learner/lab/fl/pc/postgresql.conf" contains errors; no changes were applied
```

```console runnable
$ psql -tAq -c "select setting from pg_settings where name = 'work_mem'"
31744
```

A directory called `side` exists one level above the data directory, and the server looked for it inside the data directory. A relative include is relative to the directory holding the file that contains the directive, which for `postgresql.conf` in its usual place happens to be the data directory and in the packaged layout is not.

The value did not change, because a missing include is a parse error for the whole file and the reload applied nothing. That is the same behaviour an unknown parameter name has, and it is worth remembering that both of them are all or nothing.

```console runnable
$ sed -i "/include 'side\/s.conf'/d" pc/postgresql.conf
```

```console runnable
$ echo "include '/home/learner/lab/fl/side/s.conf'" >> pc/postgresql.conf
```

```console runnable
$ N=$(wc -l < pc.log); psql -tAq -c "select pg_reload_conf()" > /dev/null; until [ "$(wc -l < pc.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) pc.log | sed -E 's/^[^]]+\] //'
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "work_mem" changed to "71MB"
```

```console runnable
$ psql -tAq -c "select setting, sourcefile from pg_settings where name = 'work_mem'"
72704|/home/learner/lab/fl/side/s.conf
```

An absolute path works from anywhere and is what to write when the file being included is not a sibling of the one including it.

```console runnable
$ sed -i "/include '\/home\/learner\/lab\/fl\/side\/s.conf'/d" pc/postgresql.conf
```

## The order is the order of the text

```console runnable
$ echo "work_mem = 32MB" >> pc/postgresql.conf
```

```console runnable
$ N=$(wc -l < pc.log); psql -tAq -c "select pg_reload_conf()" > /dev/null; until [ "$(wc -l < pc.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) pc.log | sed -E 's/^[^]]+\] //'
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "work_mem" changed to "32MB"
```

```console runnable
$ psql -c "select regexp_replace(sourcefile, '^.*/', '') as file, sourceline, seqno, setting, applied from pg_file_settings where name = 'work_mem' order by seqno"
      file       | sourceline | seqno | setting | applied 
-----------------+------------+-------+---------+---------
 10-mem.conf     |          1 |    15 | 31MB    | f
 postgresql.conf |        891 |    16 | 32MB    | t
(2 rows)
```

Two rows, and the plain line wins because it comes after the include in the text of the file. An include is not a special rung and it does not get priority in either direction: the server reads the files as one long stream of settings, and the last one it meets for a given name is the one in force.

That is the whole rule, and it means the position of the include directive inside the main file decides whether a dropped in file can override the main one or not. A distribution that wants the drop in directory to win puts the directive at the end, which is what the packaged file does.

## A directory instead of a file

Including one file at a time does not scale, which is why the second directive takes a directory.

```console runnable
$ sed -i '/work_mem = 32MB/d' pc/postgresql.conf
```

```console runnable
$ sed -i "/include 'conf.d\/10-mem.conf'/d" pc/postgresql.conf
```

```console runnable
$ echo "work_mem = 41MB" > pc/conf.d/20-b.conf
```

```console runnable
$ echo "work_mem = 42MB" > pc/conf.d/05-a.conf
```

```console runnable
$ echo "work_mem = 43MB" > pc/conf.d/zz.txt
```

```console runnable
$ echo "work_mem = 44MB" > pc/conf.d/.hidden.conf
```

```console runnable
$ ls -a pc/conf.d
.
..
.hidden.conf
05-a.conf
10-mem.conf
20-b.conf
zz.txt
```

Four files, deliberately awkward. Two of them end in `.conf` and sort either side of the file that is already there, one ends in `.txt`, and one is a dotfile whose name ends in `.conf` anyway.

```console runnable
$ echo "include_dir 'conf.d'" >> pc/postgresql.conf
```

```console runnable
$ N=$(wc -l < pc.log); psql -tAq -c "select pg_reload_conf()" > /dev/null; until [ "$(wc -l < pc.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) pc.log | sed -E 's/^[^]]+\] //'
LOG:  received SIGHUP, reloading configuration files
LOG:  parameter "work_mem" changed to "41MB"
```

```console runnable
$ psql -c "select regexp_replace(sourcefile, '^.*/', '') as file, seqno, setting, applied from pg_file_settings where name = 'work_mem' order by seqno"
    file     | seqno | setting | applied 
-------------+-------+---------+---------
 05-a.conf   |    15 | 42MB    | f
 10-mem.conf |    16 | 31MB    | f
 20-b.conf   |    17 | 41MB    | t
(3 rows)
```

Three rows, in name order: `05-a.conf`, then `10-mem.conf`, then `20-b.conf`. The directory was read in the order `ls` would show, which is also the order the shell sorts in, and the last file read wins.

That is why every distribution that ships a drop in directory tells you to name your files with a number in front. The number is not decoration; it is the whole ordering mechanism, and `20-b.conf` beats `05-a.conf` for no reason other than the two digits.

The two files that were skipped say what the rule is. A file is included if its name ends in `.conf` and does not begin with a dot, and nothing else is read. `zz.txt` would have won on name order if extension did not matter, and `.hidden.conf` would have won on both counts, and neither appears.

## A file read twice

Nothing stops a file from being included from two places.

```console runnable
$ echo "include '20-b.conf'" >> pc/conf.d/05-a.conf; cat pc/conf.d/05-a.conf
work_mem = 42MB
include '20-b.conf'
```

```console runnable
$ N=$(wc -l < pc.log); psql -tAq -c "select pg_reload_conf()" > /dev/null; until [ "$(wc -l < pc.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) pc.log | sed -E 's/^[^]]+\] //'
LOG:  received SIGHUP, reloading configuration files
```

```console runnable
$ psql -c "select regexp_replace(sourcefile, '^.*/', '') as file, seqno, setting, applied from pg_file_settings where name = 'work_mem' order by seqno"
    file     | seqno | setting | applied 
-------------+-------+---------+---------
 05-a.conf   |    15 | 42MB    | f
 20-b.conf   |    16 | 41MB    | f
 10-mem.conf |    17 | 31MB    | f
 20-b.conf   |    18 | 41MB    | t
(4 rows)
```

Four rows for three files, because `20-b.conf` appears twice: once at sequence number sixteen, included by `05-a.conf`, and once at eighteen, picked up by the directory scan in its own right. Both rows are real lines that were parsed, and the later one wins.

The reload logged nothing but the signal, because the value did not change. Forty one megabytes was already in force and forty one megabytes won again, so there is no line saying a parameter changed. A reload that logs only the signal line is a reload that changed nothing, which is a useful thing to notice when a change seems to have been ignored.

```console runnable
$ sed -i "/include '20-b.conf'/d" pc/conf.d/05-a.conf
```

```console runnable
$ psql -tAq -c "select pg_reload_conf()" > /dev/null; sleep 0.6; psql -tAq -c "select setting from pg_settings where name = 'work_mem'"
41984
```

## The two ways an include can be missing

```console runnable
$ echo "include 'nope.conf'" >> pc/postgresql.conf
```

```console runnable
$ N=$(wc -l < pc.log); psql -tAq -c "select pg_reload_conf()" > /dev/null; until [ "$(wc -l < pc.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) pc.log | sed -E 's/^[^]]+\] //'
LOG:  received SIGHUP, reloading configuration files
LOG:  could not open configuration file "/home/learner/lab/fl/pc/nope.conf": No such file or directory
LOG:  configuration file "/home/learner/lab/fl/pc/postgresql.conf" contains errors; no changes were applied
```

```console runnable
$ psql -tAq -c "select setting from pg_settings where name = 'work_mem'"
41984
```

A missing include is a parse failure, and a parse failure is for the whole file. Nothing in `postgresql.conf` was applied, including the fourteen lines that `initdb` wrote and that have nothing to do with the include, which is why the value is unchanged.

That matters more at startup than at reload. A reload that fails leaves a working server running with its old values and a complaint in the log. A startup that fails does not start.

```console runnable
$ sed -i "/include 'nope.conf'/d" pc/postgresql.conf
```

```console runnable
$ echo "include_if_exists 'nope.conf'" >> pc/postgresql.conf
```

```console runnable
$ N=$(wc -l < pc.log); psql -tAq -c "select pg_reload_conf()" > /dev/null; until [ "$(wc -l < pc.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) pc.log | sed -E 's/^[^]]+\] //' | sort -u
LOG:  received SIGHUP, reloading configuration files
LOG:  skipping missing configuration file "/home/learner/lab/fl/pc/nope.conf"
```

The third directive is the forgiving one. It says the same thing with permission to find nothing, the message is a log line rather than an error, and everything else in the file is applied.

The output went through `sort -u` for a reason.

```console runnable
$ N=$(wc -l < pc.log); psql -tAq -c "select pg_reload_conf()" > /dev/null; until [ "$(wc -l < pc.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.8; tail -n +$((N + 1)) pc.log | grep -c "skipping missing"
9
```

```console runnable
$ psql -c "select backend_type, count(*) from pg_stat_activity group by 1 order by 1"
         backend_type         | count 
------------------------------+-------
 autovacuum launcher          |     1
 background writer            |     1
 checkpointer                 |     1
 client backend               |     1
 io worker                    |     3
 logical replication launcher |     1
 walwriter                    |     1
(7 rows)
```

Nine copies of one line from one reload. A reload signals every process attached to the cluster and each of them rereads the files for itself, so each of them logs the skip separately. The count matches the nine rows of `pg_stat_activity` on this cluster, which the grouped listing shows as seven kinds: the launcher, the background writer, the checkpointer, three input and output workers, the logical replication launcher, the write ahead log writer and the one client backend doing the asking.

It is worth knowing because an `include_if_exists` pointing at a file that is never going to exist writes nine lines into the log on every reload, and on a busy cluster with fifty backends it writes fifty. The line is harmless and the noise is not.

```console runnable
$ psql -tAq -c "select setting from pg_settings where name = 'work_mem'"
41984
```

```console runnable
$ echo "include_dir 'gone.d'" >> pc/postgresql.conf
```

```console runnable
$ N=$(wc -l < pc.log); psql -tAq -c "select pg_reload_conf()" > /dev/null; until [ "$(wc -l < pc.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4; tail -n +$((N + 1)) pc.log | sed -E 's/^[^]]+\] //' | grep -v "skipping missing"
LOG:  received SIGHUP, reloading configuration files
LOG:  could not open configuration directory "/home/learner/lab/fl/pc/gone.d": No such file or directory
LOG:  configuration file "/home/learner/lab/fl/pc/postgresql.conf" contains errors; no changes were applied
```

A missing directory is treated like a missing file: the whole file fails. There is no forgiving spelling for a directory, so a drop in directory that might not exist has to be created by whatever creates the configuration, which is what every package does.

That listing was filtered, because the `include_if_exists` line is still in the file and still writing its nine copies.

```console runnable
$ sed -i "/include_dir 'gone.d'/d" pc/postgresql.conf
```

```console runnable
$ sed -i "/include_if_exists 'nope.conf'/d" pc/postgresql.conf
```

```console runnable
$ psql -tAq -c "select pg_reload_conf()" > /dev/null; sleep 0.6; psql -tAq -c "select setting from pg_settings where name = 'work_mem'"
41984
```

## Reading the whole read order

With the experiment over, one query describes the final arrangement.

```console runnable
$ psql -c "select regexp_replace(sourcefile, '^.*/', '') as file, count(*) as lines, min(seqno) as first, max(seqno) as last from pg_file_settings group by 1 order by 3"
      file       | lines | first | last 
-----------------+-------+-------+------
 postgresql.conf |    14 |     1 |   14
 05-a.conf       |     1 |    15 |   15
 10-mem.conf     |     1 |    16 |   16
 20-b.conf       |     1 |    17 |   17
(4 rows)
```

Four files, seventeen lines, and the sequence numbers say the order exactly. The main file supplied lines one to fourteen, and then the directory supplied three more at fifteen, sixteen and seventeen. A file's first and last sequence numbers bracket it, and two files whose ranges interleave would tell you that one includes the other partway through, which is the one thing a plain listing of the directory cannot show you.

## The configuration somewhere else entirely

Everything so far has had the configuration inside the data directory, which is where `initdb` puts it and where the upstream project expects it. Debian and its derivatives put it in `/etc` instead, and the mechanism that makes that possible is the four parameters this lesson opened with.

```console runnable
$ pg_ctl -D pc -m fast stop | tail -1
server stopped
```

```console runnable
$ mkdir -p cfg; cp pc/postgresql.conf pc/pg_hba.conf pc/pg_ident.conf cfg/; ls cfg
pg_hba.conf
pg_ident.conf
postgresql.conf
```

```console runnable
$ sed -i "s|^#data_directory = .*|data_directory = '/home/learner/lab/fl/pc'|" cfg/postgresql.conf
```

```console runnable
$ sed -i "s|^#hba_file = .*|hba_file = '/home/learner/lab/fl/cfg/pg_hba.conf'|" cfg/postgresql.conf
```

```console runnable
$ sed -i "s|^#ident_file = .*|ident_file = '/home/learner/lab/fl/cfg/pg_ident.conf'|" cfg/postgresql.conf
```

```console runnable
$ grep -n "^data_directory\|^hba_file\|^ident_file\|^include" cfg/postgresql.conf
42:data_directory = '/home/learner/lab/fl/pc'
44:hba_file = '/home/learner/lab/fl/cfg/pg_hba.conf'
46:ident_file = '/home/learner/lab/fl/cfg/pg_ident.conf'
890:include_dir 'conf.d'
```

Three parameters uncommented in a copy of the file, pointing at a data directory that is somewhere else and at two authentication files that are beside the copy. `data_directory` is the one that does the work: the server is handed a configuration file and reads the location of the cluster out of it, rather than the other way round.

```console runnable
$ pg_ctl -D cfg -l cfg.log -o "-p 5443 -k /home/learner/lab/fl" start > s.txt 2>&1; echo "exit $?"; sed -E 's/^.*\[[0-9]+\] //' s.txt | head -4
exit 1
LOG:  could not open configuration directory "/home/learner/lab/fl/cfg/conf.d": No such file or directory
FATAL:  configuration file "/home/learner/lab/fl/cfg/postgresql.conf" contains errors
pg_ctl: could not determine the data directory using command ""/usr/lib/postgresql/18/bin/postgres" -C data_directory -D "cfg" -p 5443 -k /home/learner/lab/fl"
```

That is the failure the last section warned about, arriving from an unexpected direction. The copy inherited the `include_dir` line, the directive is relative, relative now means the directory holding the copy, and there is no `conf.d` there. The file fails, the server refuses to start, and `pg_ctl` reports it in a way that is worth reading twice: it could not determine the data directory using a command, and the command it prints is `postgres -C data_directory -D cfg`.

That is `pg_ctl` doing exactly what the last lesson did by hand. It has been given a directory, it does not know whether that directory is a cluster or a pile of configuration, so it asks the server executable to parse the files and print `data_directory`. When the parse fails there is no answer, and `pg_ctl` has nowhere to send the start signal.

```console runnable
$ sed -i "/^include_dir 'conf.d'/d" cfg/postgresql.conf
```

```console runnable
$ pg_ctl -D cfg -l cfg.log -o "-p 5443 -k /home/learner/lab/fl" start | tail -1
server started
```

```console runnable
$ psql -c "select name, setting, source from pg_settings where category = 'File Locations' and setting <> '' order by 1"
      name      |                 setting                  |  source  
----------------+------------------------------------------+----------
 config_file    | /home/learner/lab/fl/cfg/postgresql.conf | override
 data_directory | /home/learner/lab/fl/pc                  | override
 hba_file       | /home/learner/lab/fl/cfg/pg_hba.conf     | override
 ident_file     | /home/learner/lab/fl/cfg/pg_ident.conf   | override
(4 rows)
```

Four rows and all of them say `override`, exactly as they did when everything was in one place. Three of these values now come from lines in a file, and the source is still `override`, because the postmaster resolved them before any file was read and the file merely supplied the raw text. This is the one place where `source` is genuinely unhelpful, and it is unhelpful consistently.

```console runnable
$ psql -tAq -c "select setting, sourcefile from pg_settings where name = 'work_mem'"
4096|
```

An empty `sourcefile` and the compiled in four megabytes, because the copy we are reading never had the `conf.d` line restored and the drop in files are back in the data directory where nothing now looks for them. That is the cost of the split layout: a file in the data directory is not configuration any more, it is a file in a directory.

```console runnable
$ postgres -C data_directory -D cfg
/home/learner/lab/fl/pc
```

```console runnable
$ postgres -C config_file -D cfg
/home/learner/lab/fl/cfg/postgresql.conf
```

The same two questions `pg_ctl` asks, asked by hand. These are the commands to reach for when a server will not start and the error mentions a configuration file, because they parse the files and print one answer without needing a running server, and they work on a cluster that is down.

## Two more ways to say the same thing

```console runnable
$ pg_ctl -D cfg -m fast stop | tail -1
server stopped
```

```console runnable
$ pg_ctl -D pc -l pc.log -o "-p 5443 -k /home/learner/lab/fl -c config_file=/home/learner/lab/fl/cfg/postgresql.conf" start | tail -1
server started
```

```console runnable
$ psql -c "select name, setting, source from pg_settings where name in ('config_file', 'data_directory', 'hba_file') order by 1"
      name      |                 setting                  |  source  
----------------+------------------------------------------+----------
 config_file    | /home/learner/lab/fl/cfg/postgresql.conf | override
 data_directory | /home/learner/lab/fl/pc                  | override
 hba_file       | /home/learner/lab/fl/cfg/pg_hba.conf     | override
(3 rows)
```

The first way is a parameter on the command line, which puts `config_file` on the rung above both files, as [[the-server]] covered. The data directory comes from the `-D` flag as usual and the configuration comes from somewhere else, which is the arrangement a container tends to use because the image is fixed and the configuration is mounted.

```console runnable
$ pg_ctl -D pc -m fast stop | tail -1
server stopped
```

```console runnable
$ PGDATA=/home/learner/lab/fl/pc pg_ctl -l pc.log -o "-p 5443 -k /home/learner/lab/fl" start | tail -1
server started
```

```console runnable
$ psql -tAq -c "select setting from pg_settings where name = 'data_directory'"
/home/learner/lab/fl/pc
```

The second way is the environment variable, which is the same thing as `-D` and is read by every program in the family rather than just by `pg_ctl`. Setting it once in a shell is how most people avoid typing the flag, and it is also how a service file points its programs at the right cluster.

```console runnable
$ pg_ctl -D pc -m fast stop | tail -1
server stopped
```

## What the package does

```console runnable
$ grep -n "^include_dir\|^#include" /etc/postgresql/18/main/postgresql.conf
879:include_dir = 'conf.d'			# include files ending in '.conf' from
881:#include_if_exists = '...'		# include file only if it exists
882:#include = '...'			# include file
```

```console runnable
$ ls /etc/postgresql/18/main
conf.d
environment
pg_ctl.conf
pg_hba.conf
pg_ident.conf
postgresql.conf
start.conf
```

```console runnable
$ ls -A /etc/postgresql/18/main/conf.d; echo "entries: $(ls -A /etc/postgresql/18/main/conf.d | wc -l)"
entries: 0
```

Line eight hundred and seventy nine of the packaged file, and it is uncommented. The upstream file has the same three directives at the same place in the comments and all three are commented out, so this one line is the Debian maintainer's whole contribution to the configuration mechanism.

The directory it names is empty, which is the point. A package cannot edit `postgresql.conf` on upgrade without destroying local changes, and a local change made in a file of your own in `conf.d` survives every upgrade untouched. The directive sits at the end of the file, after every setting, so a file dropped in there beats everything above it.

The listing of the configuration directory shows the two authentication files beside the main one, the `conf.d` directory, and three more that are the packaging rather than the server: `environment` holds variables for the service, `pg_ctl.conf` holds flags to pass to `pg_ctl`, and `start.conf` holds one word saying whether this cluster starts at boot. None of those three is read by the server.

## The same job in MySQL

MySQL has no `config_file` parameter, because it does not read one file. It reads a list of them, in a fixed order, and the server will tell you the list.

```console runnable
$ mysqld --verbose --help 2>/dev/null | sed -n '/^Default options are read/,+3p'
Default options are read from the following files in the given order:
/etc/my.cnf /etc/mysql/my.cnf ~/.my.cnf 
The following groups are read: mysql_cluster mysqld server mysqld-8.4
The following options may be given as the first argument:
```

Three files in order, and the later ones win. The last of them is in the home directory of whoever is starting the server, which has no equivalent in Postgres at all and is a real difference: a per user configuration file is read by the server as well as by the client programs, so a stray file in a home directory can change how a server starts.

The group names matter as much as the file names. A file is divided into sections, and the server reads four of them: a cluster group, the generic `mysqld`, the even more generic `server`, and a version specific one. A setting under any other heading is ignored silently, which is the most common reason a MySQL setting does nothing.

```console runnable
$ tail -3 /etc/mysql/my.cnf

!includedir /etc/mysql/conf.d/
!includedir /etc/mysql/mysql.conf.d/
```

```console runnable
$ ls /etc/mysql/conf.d /etc/mysql/mysql.conf.d
/etc/mysql/conf.d:
mysql.cnf
mysqldump.cnf
sandbox.cnf

/etc/mysql/mysql.conf.d:
mysql.cnf
mysqld.cnf
```

The include directive is a line beginning with a bang, and this installation uses the directory form twice. Five files between the two directories, one of which is the sandbox's own.

```console runnable
$ my_print_defaults mysqld
--innodb_buffer_pool_size=64M
--innodb_redo_log_capacity=32M
--performance_schema=OFF
--user=mysql
--bind-address=127.0.0.1
--mysqlx-bind-address=127.0.0.1
--key_buffer_size=16M
--myisam-recover-options=BACKUP
--log_error=/var/log/mysql/error.log
--max_binlog_size=100M
```

That is the merged list, in the order the server will apply it, which makes it the single most useful command in this lesson's MySQL half. There is no view to query and no running server needed; the program walks the same files the server would and prints what it found. Later lines win, exactly as in Postgres, so reading from the bottom tells you the effective value.

```console runnable
$ my_print_defaults --defaults-file=/etc/mysql/conf.d/sandbox.cnf mysqld
--innodb_buffer_pool_size=64M
--innodb_redo_log_capacity=32M
--performance_schema=OFF
```

One file on its own, which is how to see what a single drop in contributes without reading the whole merged list.

```console runnable
$ printf '[mysqld]\nsort_buffer_size = 3145728\n' > /home/learner/.my.cnf; cat /home/learner/.my.cnf
[mysqld]
sort_buffer_size = 3145728
```

```console runnable
$ my_print_defaults mysqld | tail -3
--log_error=/var/log/mysql/error.log
--max_binlog_size=100M
--sort_buffer_size=3145728
```

A file in the home directory, and it lands at the end of the merged list, below everything the packages set. That is the rung that surprises people.

```console runnable
$ mysqld --no-defaults --verbose --help 2>/dev/null | grep -E "^sort-buffer-size|^innodb-buffer-pool-size"
innodb-buffer-pool-size                                      134217728
sort-buffer-size                                             262144
```

Without any files at all there are the compiled in defaults, and the two values are the ones to compare anything against. This is the same idea as a boot value in Postgres and the same practical use: it answers whether a value you are looking at was chosen by somebody or simply never set.

```console runnable
$ rm -f /home/learner/.my.cnf; my_print_defaults mysqld | tail -2
--log_error=/var/log/mysql/error.log
--max_binlog_size=100M
```

```console runnable
$ printf '[mysqld]\nsort_buffer_size = 5242880\n' > inc.cnf; printf '[mysqld]\nkey_buffer_size = 8M\n!include /home/learner/lab/fl/inc.cnf\n' > my.cnf; cat my.cnf
[mysqld]
key_buffer_size = 8M
!include /home/learner/lab/fl/inc.cnf
```

```console runnable
$ my_print_defaults --defaults-file=/home/learner/lab/fl/my.cnf mysqld
--key_buffer_size=8M
--sort_buffer_size=5242880
```

```console runnable
$ mysqld --defaults-file=/home/learner/lab/fl/my.cnf --verbose --help 2>/dev/null | grep -E "^sort-buffer-size|^key-buffer-size"
key-buffer-size                                              8388608
sort-buffer-size                                             5242880
```

The single file form of the include directive works the same way, and a file that includes another is read in place, which is the Postgres behaviour exactly. The merged list shows both settings, and the server agrees with the merged list.

```console runnable
$ mysqld --defaults-file=/home/learner/lab/fl/gone.cnf --verbose --help > g.txt 2>&1; echo "exit $?"; head -2 g.txt
exit 1
mysqld: [ERROR] Failed to open required defaults file: /home/learner/lab/fl/gone.cnf
mysqld: [ERROR] Fatal error in defaults handling. Program aborted!
```

A missing `--defaults-file` is fatal, which is the same severity Postgres gives a missing `include`, and the message is one of the clearer ones in the program.

## SQLite has no configuration file

```console runnable
$ sqlite3 :memory: "select 1"
1
```

```console runnable
$ ls -a /home/learner/.sqliterc; echo "exit $?"
ls: cannot access '/home/learner/.sqliterc': No such file or directory
exit 2
```

A database engine that is a library has nowhere to put a configuration file, because there is no process to configure. Everything that would be a setting is either a compile time option of the library the program is linked against or a pragma issued on the connection, and [[the-server]] has no equivalent here because there is no server.

```console runnable
$ sqlite3 --help 2>&1 | grep -E "^   -init"
   -init FILENAME       read/process named file
```

```console runnable
$ printf '.mode line\n' > rc.sql; sqlite3 -init rc.sql fl.db "select 1 as one" 2>&1 | tail -2
  one = 1
```

```console runnable
$ sqlite3 fl.db "select 1 as one"
1
```

The one thing with a file is the command line shell, which is a program like any other and takes a startup script. The same database opened without the script prints the same row in the default format, so the file configured the shell rather than the database. That distinction is worth holding on to: in Postgres and MySQL the configuration belongs to the server and every client sees its effects, while in SQLite anything that looks like configuration belongs either to the connection or to the program holding it.

## What to remember

Four parameters say where everything is, they are all postmaster context, and all four report a source of `override` whether they came from a default or from a line in a file.

A relative path in an `include` or `include_dir` is relative to the directory holding the file that contains the directive, not to the data directory and not to the current directory.

The server reads the files as one stream of settings in text order, an include is processed where it appears, and the last setting of a name wins, which is why a drop in directory included at the end of the main file beats everything above it.

`include_dir` reads files whose names end in `.conf` and do not begin with a dot, in name order, which is why drop in files are named with a number in front.

A missing `include` or a missing `include_dir` is a parse error for the whole file, so a reload applies nothing and a startup fails; `include_if_exists` is the forgiving spelling and logs one line per attached process.

`pg_file_settings` grouped by file with the smallest and largest `seqno` is the quickest description of what was read in what order, and it parses the files when you ask rather than reporting what the server did.

`postgres -C data_directory -D <dir>` is the question `pg_ctl` asks when you hand it a directory, and running it by hand is how to diagnose a cluster that will not start.

A configuration file copied to another directory takes its relative includes with it and they now resolve somewhere else, which is the failure the split layout hits first.

MySQL reads three files in a fixed order, the last of them from a home directory, and `my_print_defaults mysqld` prints the merged result without a running server.

SQLite has no configuration file at all; the only file in sight belongs to the command line shell and is passed with a flag.

```quiz
id: fl-q1
question: A postgresql.conf in /etc/postgresql/18/main contains the line include 'extra.conf'. Where does the server look for that file?
options:
  - text: In /etc/postgresql/18/main, the directory holding the file with the directive.
    correct: true
  - text: In the data directory, because that is where configuration normally lives.
    why: The data directory has nothing to do with it. The including file's own directory is what a relative path resolves against.
  - text: In the current directory of whoever started the server.
    why: That would make a start depend on where you were standing. It does not.
  - text: In the directory named by data_directory, which is read first for exactly this reason.
    why: data_directory is read out of the file, not used to find files the file includes.
explain: a relative include is relative to the directory of the file containing the directive, which is the data directory only when the file happens to be there
```

```quiz
id: fl-q2
question: A conf.d directory holds 05-a.conf, 20-b.conf, zz.txt and .hidden.conf, all setting work_mem. After include_dir 'conf.d', how many rows does pg_file_settings have for work_mem?
options:
  - text: Two, from the two files whose names end in .conf and do not begin with a dot.
    correct: true
  - text: Four, because all four files were read and three of them lost.
    why: Only two were read at all. A row exists for every line parsed, and two files were never opened.
  - text: Three, because the dotfile is skipped but the text file is read.
    why: Both are skipped. The name has to end in .conf and not start with a dot.
  - text: One, because include_dir reads only the first matching file.
    why: It reads all of them, in name order.
explain: include_dir takes files ending in .conf that do not begin with a dot, in name order, which is why drop in files carry a numeric prefix
```

```quiz
id: fl-q3
question: A reload is issued and the log shows only the line about receiving the signal, with nothing about any parameter. What happened?
options:
  - text: The files were read and no value in force changed.
    correct: true
  - text: The reload was rejected, which is why nothing followed.
    why: A rejection logs a reason. Silence after the signal means the files parsed and agreed with what was already running.
  - text: The server has not finished reloading and the lines will appear later.
    why: The parameter lines are written as the files are read, before the function returns to its caller.
  - text: Logging of parameter changes is off by default and has to be switched on.
    why: There is no such setting. A changed value always logs.
explain: a reload that logs only the signal line is a reload that changed nothing, which is worth noticing when an edit appears to have been ignored
```

```quiz
id: fl-q4
question: postgresql.conf ends with include 'missing.conf' and the file does not exist. A reload is issued. What is the effect on the fourteen settings above that line?
options:
  - text: None of them is applied, because the whole file failed to parse.
    correct: true
  - text: All of them are applied and only the include is skipped.
    why: That is what include_if_exists does. A plain include that cannot be opened fails the file.
  - text: The ones above the include are applied and anything below it is not.
    why: It is not partial. The log says no changes were applied, and it means the file.
  - text: They are applied with a warning, since a reload cannot fail.
    why: A reload can certainly fail. It leaves the running values alone and logs the reason.
explain: a missing include is a parse error for the entire file, which is survivable at reload and fatal at startup
```

```quiz
id: fl-q5
question: A cluster with nine attached processes reloads a configuration containing include_if_exists pointing at a file that does not exist. How many times does the skip line appear in the log?
options:
  - text: Nine times, once per process that rereads the files.
    correct: true
  - text: Once, because the postmaster parses the files and hands the result to its children.
    why: Every attached process rereads the files for itself on a reload, and each one logs its own skip.
  - text: Twice, once for the postmaster and once for the backend that asked.
    why: Every background process reloads too, not just those two.
  - text: Never, because include_if_exists is silent when the file is absent.
    why: It is not an error, but it is logged.
explain: one harmless directive multiplies by the number of attached processes on every reload, which is noise worth removing on a busy cluster
```

```quiz
id: fl-q6
question: What does pg_ctl -D somedir do first when somedir might not be a data directory?
options:
  - text: It runs the server executable with -C data_directory to resolve where the cluster is.
    correct: true
  - text: It looks for PG_VERSION in the directory and gives up if there is none.
    why: That is the check for a data directory, not the way a configuration directory is resolved.
  - text: It reads postgresql.conf itself, since the format is simple enough to parse.
    why: It does not parse configuration. It asks the server executable, which already can.
  - text: It assumes the directory is the data directory and lets the server complain.
    why: Then the split layout could not work at all.
explain: the error about not being able to determine the data directory using a command is pg_ctl telling you that parse failed
```

```quiz
id: fl-q7
question: In the split layout, what source does pg_settings report for data_directory when its value came from a line in postgresql.conf?
options:
  - text: override, the same as when it came from a default.
    correct: true
  - text: configuration file, with sourcefile and sourceline filled in like any other setting.
    why: The file locations are resolved by the postmaster before the usual bookkeeping and never report a file.
  - text: command line, because pg_ctl passed it on the command line after reading it.
    why: pg_ctl reads it to know where to work, not to pass it back.
  - text: default, because the value is where the cluster actually is.
    why: default means the compiled in value. This one came from somewhere.
explain: the four file location parameters always say override, which is the one case where the source column tells you nothing useful
```

```quiz
id: fl-q8
question: Which MySQL command prints every option the server will apply, in order, without starting a server?
options:
  - text: my_print_defaults mysqld
    correct: true
  - text: show global variables, run against a cluster started with the same files.
    why: That needs a running server and reports what is in force rather than what the files say.
  - text: mysqld --print-defaults, which prints the merged list and exits.
    why: There is no such flag. The separate program is the one that does this.
  - text: cat of the three files in order, which is the same thing.
    why: It is not, because of the include directives and because only four groups out of all the headings are read.
explain: my_print_defaults walks the same files in the same order the server would and prints the merged list, later lines winning
```

```quiz
id: fl-q9
question: Where does a SQLite program keep its configuration file?
options:
  - text: Nowhere, because there is no server process to configure.
    correct: true
  - text: In a dot file in the home directory, which the library reads when a database is opened.
    why: The command line shell can be given a startup script with a flag, but the library reads no file of its own.
  - text: In a header page of the database file, which is why the page size cannot be changed.
    why: The header holds format fields, not settings, and nothing in it configures a connection.
  - text: In an environment variable naming a file of pragmas.
    why: There is no such variable. Pragmas are issued on the connection.
explain: configuration in SQLite is either a compile time option of the library or a pragma on one connection, and the only file in sight belongs to the shell
```

```task
id: fl-order
title: "The order a directory imposes"
goal: |
  On a cluster of your own on port 5444, build a drop in directory and prove what it reads and in what order. Write four files.

  1. `won.txt` -- one line, the base name of the file `pg_settings` reports as `sourcefile` for `work_mem`, after a `conf.d` holding `05-a.conf` at forty two megabytes, `10-mem.conf` at thirty one, `20-b.conf` at forty one, `zz.txt` at forty three and `.hidden.conf` at forty four, with `include_dir 'conf.d'` appended to the main file.
  2. `rows.txt` -- the base name of the file behind each `work_mem` row in `pg_file_settings`, in `seqno` order, one per line.
  3. `skipped.txt` -- one line, how many `work_mem` rows `pg_file_settings` has.
  4. `last.txt` -- one line, the `setting` for `work_mem` after a plain line setting it to thirty two megabytes is appended below the `include_dir` line and the files are reloaded.
folder: /home/learner/lab/fl-lab/order
setup: |
  mkdir -p /home/learner/lab/fl-lab/order
  rm -f /home/learner/lab/fl-lab/order/won.txt /home/learner/lab/fl-lab/order/rows.txt /home/learner/lab/fl-lab/order/skipped.txt /home/learner/lab/fl-lab/order/last.txt
hints:
  - 'regexp_replace with a pattern anchored at the start and ending in a slash turns a path into a base name.'
  - 'Two of the five files are never opened, so two of them have no row anywhere.'
  - 'An include_dir is processed where it appears, so a line below it is read after it.'
  - 'The setting column is in kilobytes.'
checks:
  - name: the file that won
    run: cd /home/learner/lab/fl-lab/order && test -s won.txt && cat won.txt
    expect: |
      20-b.conf
  - name: the order they were read in
    run: cd /home/learner/lab/fl-lab/order && test -s rows.txt && cat rows.txt
    expect: |
      05-a.conf
      10-mem.conf
      20-b.conf
  - name: how many were read at all
    run: cd /home/learner/lab/fl-lab/order && test -s skipped.txt && cat skipped.txt
    expect: |
      3
  - name: a line below the directory
    run: cd /home/learner/lab/fl-lab/order && test -s last.txt && cat last.txt
    expect: |
      32768
timeout: 300
solution: |
  cd /home/learner/lab/fl-lab/order
  rm -f won.txt rows.txt skipped.txt last.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log
  T=/home/learner/lab/fl-lab/order
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  pg_ctl -D pg -l pg.log -o "-p 5444 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5444 PGDATABASE=postgres
  mkdir -p pg/conf.d
  echo "work_mem = 42MB" > pg/conf.d/05-a.conf
  echo "work_mem = 31MB" > pg/conf.d/10-mem.conf
  echo "work_mem = 41MB" > pg/conf.d/20-b.conf
  echo "work_mem = 43MB" > pg/conf.d/zz.txt
  echo "work_mem = 44MB" > pg/conf.d/.hidden.conf
  echo "include_dir 'conf.d'" >> pg/postgresql.conf
  N=$(wc -l < pg.log); psql -tAq -c "select pg_reload_conf()" > /dev/null; until [ "$(wc -l < pg.log)" -gt "$N" ]; do sleep 0.1; done
  psql -tAq -c "select regexp_replace(sourcefile, '^.*/', '') from pg_settings where name = 'work_mem'" > won.txt
  psql -tAq -c "select regexp_replace(sourcefile, '^.*/', '') from pg_file_settings where name = 'work_mem' order by seqno" > rows.txt
  psql -tAq -c "select count(*) from pg_file_settings where name = 'work_mem'" > skipped.txt
  echo "work_mem = 32MB" >> pg/postgresql.conf
  N=$(wc -l < pg.log); psql -tAq -c "select pg_reload_conf()" > /dev/null; until [ "$(wc -l < pg.log)" -gt "$N" ]; do sleep 0.1; done
  psql -tAq -c "select setting from pg_settings where name = 'work_mem'" > last.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: fl-relative
title: "What a relative path is relative to"
goal: |
  On a cluster of your own on port 5444, make a relative include fail, fix it, and then show the forgiving spelling. Write four files.

  1. `tried.txt` -- one line, the path the server said it could not open, after `include 'side/s.conf'` is appended to the main file while `side/s.conf` sits beside the data directory rather than inside it.
  2. `unchanged.txt` -- one line, the `setting` for `work_mem` after that failed reload.
  3. `fixed.txt` -- one line, the `sourcefile` for `work_mem` once the directive names the file by its absolute path and the files are reloaded.
  4. `forgiving.txt` -- one line, the `setting` for `work_mem` after a line reading `include_if_exists 'nope.conf'` and a line setting it to thirty three megabytes are both appended and the files are reloaded.
folder: /home/learner/lab/fl-lab/relative
setup: |
  mkdir -p /home/learner/lab/fl-lab/relative
  rm -f /home/learner/lab/fl-lab/relative/tried.txt /home/learner/lab/fl-lab/relative/unchanged.txt /home/learner/lab/fl-lab/relative/fixed.txt /home/learner/lab/fl-lab/relative/forgiving.txt
hints:
  - 'The path is inside double quotes in the log line, so grep -o on the leading part of the path is enough.'
  - 'A failed reload applies nothing at all, so the second file holds the compiled in default.'
  - 'The fourth file proves the rest of the file was applied despite the missing optional include.'
  - 'Both setting values are in kilobytes.'
checks:
  - name: where it looked
    run: cd /home/learner/lab/fl-lab/relative && test -s tried.txt && cat tried.txt
    expect: |
      /home/learner/lab/fl-lab/relative/pg/side/s.conf
  - name: nothing was applied
    run: cd /home/learner/lab/fl-lab/relative && test -s unchanged.txt && cat unchanged.txt
    expect: |
      4096
  - name: the absolute path works
    run: cd /home/learner/lab/fl-lab/relative && test -s fixed.txt && cat fixed.txt
    expect: |
      /home/learner/lab/fl-lab/relative/side/s.conf
  - name: the forgiving spelling
    run: cd /home/learner/lab/fl-lab/relative && test -s forgiving.txt && cat forgiving.txt
    expect: |
      33792
timeout: 300
solution: |
  cd /home/learner/lab/fl-lab/relative
  rm -f tried.txt unchanged.txt fixed.txt forgiving.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  rm -rf pg pg.log side
  T=/home/learner/lab/fl-lab/relative
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  pg_ctl -D pg -l pg.log -o "-p 5444 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5444 PGDATABASE=postgres
  mkdir -p side
  echo "work_mem = 71MB" > side/s.conf
  echo "include 'side/s.conf'" >> pg/postgresql.conf
  N=$(wc -l < pg.log); psql -tAq -c "select pg_reload_conf()" > /dev/null; until [ "$(wc -l < pg.log)" -gt "$N" ]; do sleep 0.1; done; sleep 0.4
  grep -o "/home/learner[^\"]*s.conf" pg.log | head -1 > tried.txt
  psql -tAq -c "select setting from pg_settings where name = 'work_mem'" > unchanged.txt
  sed -i "/include 'side\/s.conf'/d" pg/postgresql.conf
  echo "include '$T/side/s.conf'" >> pg/postgresql.conf
  N=$(wc -l < pg.log); psql -tAq -c "select pg_reload_conf()" > /dev/null; until [ "$(wc -l < pg.log)" -gt "$N" ]; do sleep 0.1; done
  psql -tAq -c "select sourcefile from pg_settings where name = 'work_mem'" > fixed.txt
  printf "include_if_exists 'nope.conf'\nwork_mem = 33MB\n" >> pg/postgresql.conf
  N=$(wc -l < pg.log); psql -tAq -c "select pg_reload_conf()" > /dev/null; until [ "$(wc -l < pg.log)" -gt "$N" ]; do sleep 0.1; done
  psql -tAq -c "select setting from pg_settings where name = 'work_mem'" > forgiving.txt
  pg_ctl -D pg -m fast stop > /dev/null
```

```task
id: fl-split
title: "Configuration outside the data directory"
goal: |
  On a cluster of your own on port 5444, move the configuration out of the data directory and run the server from it. Write four files.

  1. `broke.txt` -- one line, the configuration directory the first start attempt complained about, after the three files are copied into a `cfg` directory beside the cluster, `data_directory`, `hba_file` and `ident_file` are pointed at their new homes, and a line reading `include_dir 'conf.d'` is appended to the copy.
  2. `loc.txt` -- two lines, the `setting` for `config_file` and for `data_directory` in name order, once that line is removed and the server starts from `cfg`.
  3. `src.txt` -- one line, the one distinct `source` of every File Locations row with a value.
  4. `nosrv.txt` -- one line, what the server executable prints for `data_directory` with the cluster stopped and `cfg` given as its directory.
folder: /home/learner/lab/fl-lab/split
setup: |
  mkdir -p /home/learner/lab/fl-lab/split
  rm -f /home/learner/lab/fl-lab/split/broke.txt /home/learner/lab/fl-lab/split/loc.txt /home/learner/lab/fl-lab/split/src.txt /home/learner/lab/fl-lab/split/nosrv.txt
hints:
  - 'The three parameters are commented out in the file initdb writes, so a substitution on the commented line is the easiest way in.'
  - 'Redirect the output of the failed start to a file, because pg_ctl writes its complaint there rather than into the server log.'
  - 'The File Locations category has five rows and one of them is empty.'
  - 'The -C flag takes a parameter name and the -D flag takes the configuration directory.'
checks:
  - name: the include the copy inherited
    run: cd /home/learner/lab/fl-lab/split && test -s broke.txt && cat broke.txt
    expect: |
      /home/learner/lab/fl-lab/split/cfg/conf.d
  - name: two directories, not one
    run: cd /home/learner/lab/fl-lab/split && test -s loc.txt && cat loc.txt
    expect: |
      /home/learner/lab/fl-lab/split/cfg/postgresql.conf
      /home/learner/lab/fl-lab/split/pg
  - name: the source says nothing
    run: cd /home/learner/lab/fl-lab/split && test -s src.txt && cat src.txt
    expect: |
      override
  - name: asking with the server down
    run: cd /home/learner/lab/fl-lab/split && test -s nosrv.txt && cat nosrv.txt
    expect: |
      /home/learner/lab/fl-lab/split/pg
timeout: 300
solution: |
  cd /home/learner/lab/fl-lab/split
  rm -f broke.txt loc.txt src.txt nosrv.txt
  if [ -f pg/postmaster.pid ]; then pg_ctl -D pg -m immediate stop > /dev/null; fi
  if [ -f cfg/postmaster.pid ]; then pg_ctl -D cfg -m immediate stop > /dev/null; fi
  rm -rf pg cfg pg.log cfg.log s.txt
  T=/home/learner/lab/fl-lab/split
  initdb -D pg -U learner --locale=C --encoding=UTF8 > /dev/null 2>&1
  mkdir -p cfg
  cp pg/postgresql.conf pg/pg_hba.conf pg/pg_ident.conf cfg/
  sed -i "s|^#data_directory = .*|data_directory = '$T/pg'|" cfg/postgresql.conf
  sed -i "s|^#hba_file = .*|hba_file = '$T/cfg/pg_hba.conf'|" cfg/postgresql.conf
  sed -i "s|^#ident_file = .*|ident_file = '$T/cfg/pg_ident.conf'|" cfg/postgresql.conf
  echo "include_dir 'conf.d'" >> cfg/postgresql.conf
  pg_ctl -D cfg -l cfg.log -o "-p 5444 -k $T" start > s.txt 2>&1
  grep -o "/home/learner[^\"]*conf.d" s.txt | head -1 > broke.txt
  sed -i "/^include_dir 'conf.d'/d" cfg/postgresql.conf
  pg_ctl -D cfg -l cfg.log -o "-p 5444 -k $T" start > /dev/null
  export PGHOST=$T PGPORT=5444 PGDATABASE=postgres
  psql -tAq -c "select setting from pg_settings where name in ('config_file', 'data_directory') order by name" > loc.txt
  psql -tAq -c "select distinct source from pg_settings where category = 'File Locations' and setting <> ''" > src.txt
  pg_ctl -D cfg -m fast stop > /dev/null
  postgres -C data_directory -D cfg > nosrv.txt
```
