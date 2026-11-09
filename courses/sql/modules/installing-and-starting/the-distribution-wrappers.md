---
id: the-distribution-wrappers
title: "The distribution wrappers"
summary: "Drive the packaged cluster with pg_ctlcluster, pg_lsclusters and pg_conftool, read the configuration tree the packaging invented, and see how a client decides which cluster you meant."
minutes: 45
objectives:
  - "Name the twelve programs postgresql-common adds and say which three you will use every day."
  - "Start, stop, reload and interrogate a packaged cluster, and read its exit codes."
  - "Walk the configuration tree in /etc and say which file the packaging owns and which the server reads."
  - "Create, disable and drop a second cluster with the packaging's own tools."
  - "Say how psql decides which cluster to connect to, and name the two engines that have no equivalent."
---

The last two lessons used `pg_ctl` and `initdb` directly, which is what you do on a server you built yourself. On a Debian or Ubuntu machine almost nobody does that, because the packaging puts a layer of its own on top, and that layer is not a thin one. It renames the concept, moves the configuration to another tree, invents a file format for whether a cluster should start at boot, and supplies a dozen programs to manage it. This lesson is that layer, because the machine the course has been connected to all along is managed by it, and because a command that works perfectly on a source build fails on a packaged machine for reasons that have nothing to do with Postgres.

Everything here happens on the packaged cluster you have been using since the first lesson, which the installation created and called `18/main`. The working directory is `/home/learner/lab/dw-lab`, and most of the commands need no privileges at all. The ones that change a cluster do, because the cluster belongs to the `postgres` user and not to you, and those are written with `sudo` in front.

## The twelve programs

```console runnable
$ dpkg -L postgresql-common | grep -E '^/usr/bin/' | sort
/usr/bin/pg_archivecleanup
/usr/bin/pg_backupcluster
/usr/bin/pg_config
/usr/bin/pg_conftool
/usr/bin/pg_createcluster
/usr/bin/pg_ctlcluster
/usr/bin/pg_dropcluster
/usr/bin/pg_lsclusters
/usr/bin/pg_renamecluster
/usr/bin/pg_restorecluster
/usr/bin/pg_upgradecluster
/usr/bin/pg_virtualenv
```

```console runnable
$ dpkg -S /usr/bin/pg_ctlcluster /usr/bin/pg_createcluster /usr/bin/pg_conftool
postgresql-common: /usr/bin/pg_ctlcluster
postgresql-common: /usr/bin/pg_createcluster
postgresql-common: /usr/bin/pg_conftool
```

```console runnable
$ for p in pg_ctlcluster pg_lsclusters pg_createcluster pg_conftool; do printf '%-17s %s\n' "$p" "$(head -1 /usr/bin/$p)"; done
pg_ctlcluster     #!/usr/bin/perl -wT
pg_lsclusters     #!/usr/bin/perl -wT
pg_createcluster  #!/usr/bin/perl -w
pg_conftool       #!/usr/bin/perl
```

```console runnable
$ wc -l /usr/bin/pg_ctlcluster /usr/bin/pg_lsclusters /usr/bin/pg_createcluster /usr/share/perl5/PgCommon.pm
   659 /usr/bin/pg_ctlcluster
   188 /usr/bin/pg_lsclusters
   954 /usr/bin/pg_createcluster
  1693 /usr/share/perl5/PgCommon.pm
  3494 total
```

```console runnable
$ man -P cat pg_ctlcluster | wc -l
119
```

Twelve programs, all from one package, and that package is `postgresql-common`, which is not the server and not the client. It is installed on any machine with a Postgres package on it, it knows nothing about any particular major version, and that is the point of it, since one copy of it manages every version you have installed. Three of the twelve are the ones you will type, `pg_lsclusters` to see what exists, `pg_ctlcluster` to start and stop, and `pg_conftool` to read and change settings. The rest are for the things you do once, creating, dropping, renaming, upgrading, backing up and restoring a cluster.

They are all Perl, which matters more than it sounds. Two of them run with the `-T` flag, which is Perl's taint mode, because they are meant to be reachable from a service manager and run as root with arguments somebody else chose. They total a little over three thousand lines with the shared module included, and that shared module, `PgCommon.pm`, is where the knowledge of the layout lives. Every one of these programs is a file you can read, which is worth remembering the first time one of them does something you did not expect, and every one of them carries its own manual page, which is where the sentence you need usually is.

## The inventory

```console runnable
$ pg_lsclusters
Ver Cluster Port Status Owner    Data directory              Log file
18  main    5432 online postgres /var/lib/postgresql/18/main /var/log/postgresql/postgresql-18-main.log
```

```console runnable
$ pg_lsclusters --help
Usage: /usr/bin/pg_lsclusters [-hjs]

Options:
  -h --no-header   Omit column headers in output
  -j --json        JSON output
  -s --start-conf  Include start.conf information in status column
     --help        Print help
```

```console runnable
$ pg_lsclusters -s
Ver Cluster Port Status      Owner    Data directory              Log file
18  main    5432 online,auto postgres /var/lib/postgresql/18/main /var/log/postgresql/postgresql-18-main.log
```

```console runnable
$ pg_lsclusters -h
18 main 5432 online postgres /var/lib/postgresql/18/main /var/log/postgresql/postgresql-18-main.log
```

```console runnable
$ pg_lsclusters -j | python3 -c "import json,sys; c = json.load(sys.stdin)[0]; print(c['version'], c['cluster'], c['port'], c['running'], c['start']); print(c['pgdata']); print(c['configdir']); print(c['logfile']); print(c['socketdir'])"
18 main 5432 1 auto
/var/lib/postgresql/18/main
/etc/postgresql/18/main
/var/log/postgresql/postgresql-18-main.log
/var/run/postgresql
```

This is the program that makes the whole arrangement visible, and on a machine you have just been handed it is the first thing to type. Seven columns, one row per cluster, and the row says more than a process listing would. The version is the major version, the cluster is a name the packaging gave it when it created it, and together they are the pair every other program in the family takes as its first two arguments. The port and the status are the two you came for. The owner is the Unix account the server runs as. The data directory and the log file are the two paths that would otherwise take a grep through a configuration file to find.

The three options are worth knowing. The start configuration option adds a second word to the status column, so `online,auto` says both that the server is up and that it is set to come up at boot, which are different questions and are often confused. The no header option is what you reach for in a script, since the output becomes one line of plain fields that `awk` can take apart. The JSON option gives you everything the program knows, including a copy of the settings it read out of the configuration file, and it is the honest way to get a path out of this program rather than cutting columns and hoping no path contains a space.

## Driving a cluster

```console runnable
$ pg_ctlcluster; echo "rc=$?"
Error: Usage: /usr/bin/pg_ctlcluster <version> <cluster> <action> [-- <pg_ctl options>]
rc=1
```

```console runnable
$ pg_ctlcluster 18 main status; echo "rc=$?"
Error: You must run this program as the cluster owner (postgres) or root
rc=1
```

```console runnable
$ sudo pg_ctlcluster 18 main status | sed 's/PID: [0-9]*/PID: NNN/' | fold -s -w 92
pg_ctl: server is running (PID: NNN)
/usr/lib/postgresql/18/bin/postgres "-D" "/var/lib/postgresql/18/main" "-c" 
"config_file=/etc/postgresql/18/main/postgresql.conf"
```

```console runnable
$ sudo pg_ctlcluster 18 main status > /dev/null; echo "rc=$?"
rc=0
```

The usage line is the shape of every command in this lesson, a version, a cluster name, an action, and optionally some options to hand down to `pg_ctl`. Running it as yourself gets a refusal, and the refusal is worth reading carefully, because it is not about `sudo`. The program wants to be the cluster's owner or root, and the cluster's owner is `postgres`. On a machine where you are in no position to become either, this is the end of the road, and the answer is that starting and stopping database servers is an administrator's job.

With the privilege, the status action is a pass through to `pg_ctl status` from the last lesson, and it prints the same two lines, the process id and the argument vector the server was started with. The exit code is the same too, zero while the server is running, and the same three and four for the other two cases. That is the first rule of this family, that anything it does not have an opinion about comes straight from the program underneath.

```console runnable
$ sudo pg_ctlcluster 18 main stop; echo "rc=$?"
rc=0
```

```console runnable
$ pg_lsclusters
Ver Cluster Port Status Owner    Data directory              Log file
18  main    5432 down   postgres /var/lib/postgresql/18/main /var/log/postgresql/postgresql-18-main.log
```

```console runnable
$ sudo tail -4 /var/log/postgresql/postgresql-18-main.log | grep -E 'shutting down|is shut down' | sed 's/^[0-9-]* [0-9:.]* [A-Z]* \[[0-9]*\] /<when> [NNN] /'
<when> [NNN] LOG:  shutting down
<when> [NNN] LOG:  database system is shut down
```

```console runnable
$ sudo pg_ctlcluster 18 main start; echo "rc=$?"
rc=0
```

```console runnable
$ sudo tail -6 /var/log/postgresql/postgresql-18-main.log | sed 's/^[0-9-]* [0-9:.]* [A-Z]* \[[0-9]*\] /<when> [NNN] /' | sed 's/ at [0-9].*/ at <when>/' | fold -s -w 92
<when> [NNN] LOG:  starting PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1) on 
aarch64-unknown-linux-gnu, compiled by gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0, 64-bit
<when> [NNN] LOG:  listening on IPv6 address "::1", port 5432
<when> [NNN] LOG:  listening on IPv4 address "127.0.0.1", port 5432
<when> [NNN] LOG:  listening on Unix socket "/var/run/postgresql/.s.PGSQL.5432"
<when> [NNN] LOG:  database system was shut down at <when>
<when> [NNN] LOG:  database system is ready to accept connections
```

```console runnable
$ pg_lsclusters
Ver Cluster Port Status Owner    Data directory              Log file
18  main    5432 online postgres /var/lib/postgresql/18/main /var/log/postgresql/postgresql-18-main.log
```

Stopping prints nothing at all and exits zero, which is the Unix convention and the opposite of `pg_ctl`, which prints dots and a sentence. The inventory now says `down`, and the log, which the packaging has already decided where to put, has the two lines you learned to look for in the last lesson. Starting is as quiet, and six more lines appear in the same file. Nothing here is new about Postgres. What is new is that you did not have to say where the data directory was, where the log should go, or which port to use, because all three came out of the configuration this cluster was created with.

```console runnable
$ sudo pg_ctlcluster 18 main start; echo "rc=$?"
Cluster is already running.
rc=2
```

```console runnable
$ sudo pg_ctlcluster 18 main stop; sudo pg_ctlcluster 18 main stop; echo "rc=$?"
Cluster is not running.
rc=2
```

```console runnable
$ sudo pg_ctlcluster 18 main start > /dev/null; pg_lsclusters -h
18 main 5432 online postgres /var/lib/postgresql/18/main /var/log/postgresql/postgresql-18-main.log
```

```console runnable
$ sudo pg_ctlcluster 18 nope start; echo "rc=$?"
Error: specified cluster '18 nope' does not exist
rc=1
```

```console runnable
$ sudo pg_ctlcluster 18 main reload; echo "rc=$?"
rc=0
```

Four refusals, and the exit codes are the part to take away, because they are not `pg_ctl`'s. Starting a cluster that is already running, and stopping one that is already stopped, both print one short sentence and exit `2`. This is deliberate and documented, and it is what lets a startup script say the cluster is up without having to parse anything. A cluster that does not exist is a different kind of error and exits `1`. Reloading is quiet and exits zero, and it is the same single signal it was in the last lesson.

## What it actually runs

```console runnable
$ sudo pg_ctlcluster --skip-systemctl-redirect 18 main status | sed 's/PID: [0-9]*/PID: NNN/' | fold -s -w 92
pg_ctl: server is running (PID: NNN)
/usr/lib/postgresql/18/bin/postgres "-D" "/var/lib/postgresql/18/main" "-c" 
"config_file=/etc/postgresql/18/main/postgresql.conf"
```

```console runnable
$ ps -eo user,args | grep 'bin/postgres -D' | grep -v grep | fold -s -w 92
postgres /usr/lib/postgresql/18/bin/postgres -D /var/lib/postgresql/18/main -c 
config_file=/etc/postgresql/18/main/postgresql.conf
```

```console runnable
$ grep -n -A4 'redirect the request through systemd' /usr/bin/pg_ctlcluster
381:# redirect the request through systemd
382-if (not $skip_systemctl_redirect and getppid() != 1 and # not run from init
383-    -d '/run/systemd/system' and not exists $ENV{_SYSTEMCTL_SKIP_REDIRECT} and # systemd is running
384-    not $foreground and # foreground operation not requested
385-    not exists $ENV{'PG_CLUSTER_CONF_ROOT'} and # not handling user clusters
```

```console runnable
$ ls -d /run/systemd/system; echo "rc=$?"
ls: cannot access '/run/systemd/system': No such file or directory
rc=2
```

```console runnable
$ sudo service postgresql status; echo "rc=$?"
18/main (port 5432): online
rc=0
```

```console runnable
$ wc -l /etc/init.d/postgresql
61 /etc/init.d/postgresql
```

```console runnable
$ grep -E '^(Type|ExecStart|ExecStop|ExecReload|PIDFile|OOMScoreAdjust)' /lib/systemd/system/postgresql@.service
Type=forking
ExecStart=-/usr/bin/pg_ctlcluster --skip-systemctl-redirect %i start
ExecStop=/usr/bin/pg_ctlcluster --skip-systemctl-redirect -m fast %i stop
ExecReload=/usr/bin/pg_ctlcluster --skip-systemctl-redirect %i reload
PIDFile=/run/postgresql/%i.pid
OOMScoreAdjust=-900
```

```console runnable
$ grep -E '^(Type|ExecStart|ExecReload|RemainAfterExit)' /lib/systemd/system/postgresql.service
Type=oneshot
ExecStart=/bin/true
ExecReload=/bin/true
RemainAfterExit=on
```

The flag with the long name is the one that explains the whole program. On a normal machine, where the init system is systemd, `pg_ctlcluster` does not start the server itself. It hands the request to `systemctl`, so that the server ends up as a child of the init system with its resource limits and its logging and its restart policy, rather than as a child of your shell that disappears when somebody closes a terminal. The condition is five lines of Perl and every clause earns its place, and the one that decides it here is the third, which asks whether a certain directory exists. In this container it does not, because there is no systemd running, so the redirect is skipped and the program does the work itself. That is also why a server started this way shows up in a process listing with no unit around it.

The ancestor of all of this still works. The `service` command finds the init script that the package still ships, sixty one lines of shell that loop over every version installed and call `pg_ctlcluster` for each, and the status it prints is a one line summary per cluster rather than anything from `pg_ctl`. On a systemd machine that same command is itself redirected into `systemctl`, which is three layers of indirection to start one program, and is the honest reason this lesson exists.

The unit file is worth reading once, because it is short and it answers questions people argue about. It is a template, instantiated per cluster, so the unit for this one would be named for the version and the cluster together. It is a forking service whose start, stop and reload commands are all the same `pg_ctlcluster` with the redirect flag set, which is how the loop is broken. The dash in front of the start command tells systemd to ignore a failure, because a cluster that is replaying a long recovery is not a failure. The stop command names the fast mode explicitly rather than taking the default. The pid file is the extra one the packaging asks the server to write. And the score adjustment is the line that keeps the kernel from choosing the postmaster when memory runs out, which is exactly the process you least want it to kill. Above it sits a second unit that does nothing at all, a target in all but name, so that one command can start or stop every cluster on the machine.

## The configuration tree

```console runnable
$ find /etc/postgresql | sort
/etc/postgresql
/etc/postgresql/18
/etc/postgresql/18/main
/etc/postgresql/18/main/conf.d
/etc/postgresql/18/main/environment
/etc/postgresql/18/main/pg_ctl.conf
/etc/postgresql/18/main/pg_hba.conf
/etc/postgresql/18/main/pg_ident.conf
/etc/postgresql/18/main/postgresql.conf
/etc/postgresql/18/main/start.conf
```

```console runnable
$ stat -c '%A %U:%G %n' /etc/postgresql/18/main/*
drwxr-xr-x postgres:postgres /etc/postgresql/18/main/conf.d
-rw-r--r-- postgres:postgres /etc/postgresql/18/main/environment
-rw-r--r-- postgres:postgres /etc/postgresql/18/main/pg_ctl.conf
-rw-r----- postgres:postgres /etc/postgresql/18/main/pg_hba.conf
-rw-r----- postgres:postgres /etc/postgresql/18/main/pg_ident.conf
-rw-r--r-- postgres:postgres /etc/postgresql/18/main/postgresql.conf
-rw-r--r-- postgres:postgres /etc/postgresql/18/main/start.conf
```

```console runnable
$ cat /etc/postgresql/18/main/start.conf
# Automatic startup configuration
#   auto: automatically start the cluster
#   manual: manual startup with pg_ctlcluster/postgresql@.service only
#   disabled: refuse to start cluster
# See pg_createcluster(1) for details. When running from systemd,
# invoke 'systemctl daemon-reload' after editing this file.

auto
```

```console runnable
$ cat /etc/postgresql/18/main/pg_ctl.conf
# Automatic pg_ctl configuration
# This configuration file contains cluster specific options to be passed to
# pg_ctl(1).

pg_ctl_options = ''
```

```console runnable
$ cat /etc/postgresql/18/main/environment
# environment variables for postgres processes
# This file has the same syntax as postgresql.conf:
#  VARIABLE = simple_value
#  VARIABLE2 = 'any value!'
# I. e. you need to enclose any value which does not only consist of letters,
# numbers, and '-', '_', '.' in single quotes. Shell commands are not
# evaluated.
```

```console runnable
$ ls -a /etc/postgresql/18/main/conf.d
.
..
```

```console runnable
$ grep -nE '^(data_directory|hba_file|ident_file|external_pid_file|cluster_name|include_dir|port) ' /etc/postgresql/18/main/postgresql.conf
42:data_directory = '/var/lib/postgresql/18/main'		# use data in another directory
44:hba_file = '/etc/postgresql/18/main/pg_hba.conf'	# host-based authentication file
46:ident_file = '/etc/postgresql/18/main/pg_ident.conf'	# ident configuration file
50:external_pid_file = '/var/run/postgresql/18-main.pid'			# write an extra PID file
64:port = 5432				# (change requires restart)
649:cluster_name = '18/main'			# added to process titles if nonempty
879:include_dir = 'conf.d'			# include files ending in '.conf' from
```

```console runnable
$ ls /run/postgresql
18-main.pid
```

```console runnable
$ wc -l < /run/postgresql/18-main.pid
1
```

Ten paths, one directory per major version, one directory per cluster inside it, and seven entries in each. Three of those entries are the files Postgres itself reads and that you would find inside the data directory on a source build, the main configuration and the two authentication files, which is the single biggest difference this layout makes, and the reason is the one setting at line forty two of the generated file. Because `data_directory` is set, the configuration can live anywhere, so the packaging moved it into a tree that a configuration management system can own, back up and put in version control without touching a byte of the database. The modes follow from what is in them, six forty on the two authentication files and six forty four on everything else, all of it owned by `postgres`, which is why editing them needs `sudo` too. The empty include directory at the bottom is the supported place to drop your own file, and it is read because of the line at the end of the main file.

The other three entries are the packaging's own inventions and have nothing to do with Postgres. The startup file holds one word that says whether this cluster starts at boot, with three values it documents in its own comments. The control file holds options for `pg_ctl` rather than for the server, which is where a timeout belongs if you want one, and it is empty by default. The environment file is the supported place for environment variables that the postmaster should inherit, and its comments are the whole specification, one assignment per line and anything that is not plain letters and digits in single quotes.

Two more paths come out of this. The runtime directory holds the extra pid file the unit points at, and the socket, which does not show up in a plain listing because its name begins with a dot. That extra pid file is not the lock file in the data directory from the last lesson, it is a second one written because `external_pid_file` asks for it, and it exists so that something outside the data directory, which only `postgres` can read, can still find the process.

## Reading and writing settings

```console runnable
$ pg_conftool --help
Usage:
  /usr/bin/pg_conftool [options] [<version> <cluster name>] [<configfile>] <command>

Options:
  -b --boolean  Format output as boolean
  -s --short    Print only value
  -v --verbose  Verbose output
  --help        This help

Commands:
  show <parameter>|all
  set <parameter> <value>
  remove <parameter>
  edit
```

```console runnable
$ pg_conftool 18 main show port
port = 5432
```

```console runnable
$ pg_conftool 18 main show data_directory
data_directory = '/var/lib/postgresql/18/main'
```

```console runnable
$ pg_conftool -s 18 main show data_directory
/var/lib/postgresql/18/main
```

```console runnable
$ pg_conftool 18 main show all | head -12
autovacuum_worker_slots = 16
cluster_name = '18/main'
data_directory = '/var/lib/postgresql/18/main'
datestyle = 'iso, mdy'
default_text_search_config = 'pg_catalog.english'
dynamic_shared_memory_type = posix
external_pid_file = '/var/run/postgresql/18-main.pid'
hba_file = '/etc/postgresql/18/main/pg_hba.conf'
ident_file = '/etc/postgresql/18/main/pg_ident.conf'
lc_messages = 'C.UTF-8'
lc_monetary = 'C.UTF-8'
lc_numeric = 'C.UTF-8'
```

A configuration file is a text file and you can edit it with anything, but there is a program for it, and in a script there is a good reason to use it. It takes the same version and cluster pair, finds the right file without you naming a path, and prints the setting as the file spells it. The short option strips the name and the quotes and gives you the value alone, which is the form to put in a shell variable. Asking for everything prints the live settings in alphabetical order, which for this cluster is the fourteen the generator wrote plus the twelve the packaging added, and that list is the quickest answer to the question of what has actually been changed on this machine, since every other line in the file is a comment.

## A cluster of your own, the packaged way

```console runnable
$ sudo pg_createcluster 18 spare
Creating new PostgreSQL cluster 18/spare ...
/usr/lib/postgresql/18/bin/initdb -D /var/lib/postgresql/18/spare --auth-local peer --auth-host scram-sha-256 --no-instructions
The files belonging to this database system will be owned by user "postgres".
This user must also own the server process.

The database cluster will be initialized with locale "C".
The default database encoding has accordingly been set to "SQL_ASCII".
The default text search configuration will be set to "english".

Data page checksums are enabled.

fixing permissions on existing directory /var/lib/postgresql/18/spare ... ok
creating subdirectories ... ok
selecting dynamic shared memory implementation ... posix
selecting default "max_connections" ... 100
selecting default "shared_buffers" ... 128MB
selecting default time zone ... Etc/UTC
creating configuration files ... ok
running bootstrap script ... ok
performing post-bootstrap initialization ... ok
syncing data to disk ... ok
Ver Cluster Port Status Owner    Data directory               Log file
18  spare   5433 down   postgres /var/lib/postgresql/18/spare /var/log/postgresql/postgresql-18-spare.log
```

```console runnable
$ pg_lsclusters
Ver Cluster Port Status Owner    Data directory               Log file
18  main    5432 online postgres /var/lib/postgresql/18/main  /var/log/postgresql/postgresql-18-main.log
18  spare   5433 down   postgres /var/lib/postgresql/18/spare /var/log/postgresql/postgresql-18-spare.log
```

```console runnable
$ ls /etc/postgresql/18/spare
conf.d
environment
pg_ctl.conf
pg_hba.conf
pg_ident.conf
postgresql.conf
start.conf
```

```console runnable
$ sudo stat -c '%A %U:%G %n' /var/lib/postgresql/18/spare
drwx------ postgres:postgres /var/lib/postgresql/18/spare
```

```console runnable
$ sudo ls /var/log/postgresql
postgresql-18-main.log
postgresql-18-spare.log
```

```console runnable
$ sudo pg_ctlcluster 18 spare start; echo "rc=$?"
rc=0
```

```console runnable
$ pg_lsclusters
Ver Cluster Port Status Owner    Data directory               Log file
18  main    5432 online postgres /var/lib/postgresql/18/main  /var/log/postgresql/postgresql-18-main.log
18  spare   5433 online postgres /var/lib/postgresql/18/spare /var/log/postgresql/postgresql-18-spare.log
```

The creation program is the one the installation ran for you on the day the server package went on, and running it by hand is the clearest way to see what it did. It prints the `initdb` command it is about to run, which is the whole trick of it, because this program is a wrapper and not a reimplementation. Three options go in that you would not have thought of, two authentication methods and the flag that suppresses the four lines of advice about starting the server, which the packaging suppresses because its own advice is different. Everything after that is `initdb`'s own output from the last lesson, down to the locale, which is `C` with an encoding of `SQL_ASCII` because this shell has no language variables set and a wrapper does not invent one for you.

What the wrapper adds is everything around the data directory. It picked the next free port, five four three three, since five four three two is taken. It made the configuration tree, with the same seven entries as the cluster that was already there, by copying the sample and editing the handful of lines that point at this cluster. It made the log file and told the cluster to use it. It registered nothing anywhere, because there is no registry, the existence of the directory under `/etc/postgresql` is what makes the cluster exist. And it printed the new inventory row, which says the cluster is down, because creating a cluster does not start it unless you ask.

```console runnable
$ psql -tAc "select current_setting('cluster_name')"
18/main
```

```console runnable
$ PGCLUSTER=18/spare psql -tAc "select 1" 2>&1 | fold -s -w 92; echo "rc=$?"
psql: error: connection to server on socket "/var/run/postgresql/.s.PGSQL.5433" failed: 
FATAL:  role "learner" does not exist
rc=0
```

```console runnable
$ sudo -u postgres psql --cluster 18/spare -tAc "select current_setting('port'), current_setting('cluster_name'), current_setting('server_encoding')"
5433|18/spare|SQL_ASCII
```

```console runnable
$ sudo -u postgres psql --cluster 18/spare -tAc "select datname, datcollate, pg_encoding_to_char(encoding) from pg_database order by datname"
postgres|C|SQL_ASCII
template0|C|SQL_ASCII
template1|C|SQL_ASCII
```

Here is the first trap of a second cluster, and it has nothing to do with the packaging. A plain `psql` still goes to the first cluster, because that is what the selection rules below say. Pointing at the new one by name gets you as far as its socket and then a flat refusal, because the new cluster has exactly the roles `initdb` created and you are not one of them. The cluster you have been using all course has a `learner` superuser because the sandbox made one. This one has `postgres` and nothing else, so the way in is to be `postgres`, and the client option that names a cluster does the rest. Once in, the readings are the ones the creation output promised, port five four three three, a cluster name the packaging set, and the encoding that an empty environment produced. Those are exactly the settings [[localization]] is about, and the reason to pass a locale to this program rather than take what it gives you.

## Changing settings on a cluster you can break

```console runnable
$ sudo pg_conftool 18 spare set work_mem 5MB; pg_conftool 18 spare show work_mem
work_mem = 5MB
```

```console runnable
$ grep -n 'work_mem' /etc/postgresql/18/spare/postgresql.conf
143:work_mem = 5MB				# min 64kB
144:#hash_mem_multiplier = 2.0		# 1-1000.0 multiplier on hash table work_mem
145:#maintenance_work_mem = 64MB		# min 64kB
146:#autovacuum_work_mem = -1		# min 64kB, or -1 to use maintenance_work_mem
147:#logical_decoding_work_mem = 64MB	# min 64kB
```

```console runnable
$ sudo pg_conftool 18 spare remove work_mem; pg_conftool 18 spare show work_mem; echo "rc=$?"
rc=1
```

```console runnable
$ sudo pg_conftool 18 spare pg_ctl.conf set pg_ctl_options -- "-t 5"; tail -1 /etc/postgresql/18/spare/pg_ctl.conf
pg_ctl_options = '-t 5'
```

Setting a value writes it into the file at the line the sample had reserved for it, with the sample's own comment still on the end, rather than appending it at the bottom. That is the behaviour worth knowing, because it means the file stays in the order the project wrote it and a diff against the sample shows only what you changed. Removing the setting takes the line out rather than commenting it back in, and asking for a setting that is not in the file prints nothing and exits one, which is a usable test in a script. The same program edits the other two files in the tree when you name one, which is how an option for `pg_ctl` gets set, and the double dash is there because a value that starts with a dash would otherwise be read as an option of the tool itself.

## When the server will not start

```console runnable
$ sudo pg_ctlcluster 18 spare stop; sudo pg_conftool 18 spare set port 99999; pg_conftool 18 spare show port
port = 99999
```

```console runnable
$ sudo pg_ctlcluster 18 spare start 2>&1 | sed 's/^[0-9-]* [0-9:.]* [A-Z]* \[[0-9]*\] /<when> [NNN] /' | fold -s -w 92
Error: /usr/lib/postgresql/18/bin/pg_ctl /usr/lib/postgresql/18/bin/pg_ctl start -D 
/var/lib/postgresql/18/spare -l /var/log/postgresql/postgresql-18-spare.log -t 5 -s -o  -c 
config_file="/etc/postgresql/18/spare/postgresql.conf"  exited with status 1: 
<when> [NNN] LOG:  99999 is outside the valid range for parameter "port" (1 .. 65535)
<when> [NNN] FATAL:  configuration file "/etc/postgresql/18/spare/postgresql.conf" contains 
errors
pg_ctl: could not start server
Examine the log output.
```

```console runnable
$ sudo pg_ctlcluster 18 spare start > /dev/null 2>&1; echo "rc=$?"
rc=1
```

```console runnable
$ sudo pg_conftool 18 spare set port 5433; sudo pg_ctlcluster 18 spare start; echo "rc=$?"
rc=0
```

Now the single best reason to use the wrapper. A value the server will not accept means the server exits before it has written anything useful to your terminal, and on a source build you would get four words and a suggestion to read the log. Here the wrapper prints the exact `pg_ctl` command it ran, which is worth reading on its own since it shows the log file and the configuration file and the timeout we set two commands ago arriving as a real option, and then it reaches into the log file, works out how much of it is new, and prints that. The two lines are the whole diagnosis, the setting that was wrong and the file it was in. The exit code is one, the cluster is still down, and nothing was damaged, because the server checks its configuration before it does anything else.

```console runnable
$ sudo pg_conftool 18 spare set work_mem nonsense; sudo pg_ctlcluster 18 spare reload; echo "rc=$?"
rc=0
```

```console runnable
$ sudo tail -2 /var/log/postgresql/postgresql-18-spare.log | sed 's/^[0-9-]* [0-9:.]* [A-Z]* \[[0-9]*\] /<when> [NNN] /' | fold -s -w 92
<when> [NNN] LOG:  invalid value for parameter "work_mem": "nonsense"
<when> [NNN] LOG:  configuration file "/etc/postgresql/18/spare/postgresql.conf" contains 
errors; unaffected changes were applied
```

```console runnable
$ sudo pg_conftool 18 spare remove work_mem; sudo pg_ctlcluster 18 spare reload; sudo -u postgres psql --cluster 18/spare -tAc "show work_mem"
4MB
```

A bad value in a running server is a quieter kind of wrong. The reload exits zero, because a reload is a signal and a signal cannot fail, and the server keeps running with the value it already had. The log is where it says so, and the second line is the sentence to remember, that the file contains errors and the changes that were not affected by them have been applied. So a reload is all or nothing per setting rather than per file, and the only way to know is to read the log or to ask the server what it is using, which is what the last command does. This is the same lesson as the pending restart column from the last lesson in a different shape, that configuration changes fail quietly and have to be checked. [[configuration]] takes that apart properly.

## The startup file

```console runnable
$ sudo pg_ctlcluster 18 spare restart -m smart; echo "rc=$?"
rc=0
```

```console runnable
$ cat /etc/postgresql/18/spare/start.conf
# Automatic startup configuration
#   auto: automatically start the cluster
#   manual: manual startup with pg_ctlcluster/postgresql@.service only
#   disabled: refuse to start cluster
# See pg_createcluster(1) for details. When running from systemd,
# invoke 'systemctl daemon-reload' after editing this file.

auto
```

```console runnable
$ sudo pg_ctlcluster 18 spare stop; echo "disabled" | sudo tee /etc/postgresql/18/spare/start.conf
disabled
```

```console runnable
$ sudo pg_ctlcluster 18 spare start; echo "rc=$?"
Error: Cluster is disabled
rc=1
```

```console runnable
$ pg_lsclusters -s
Ver Cluster Port Status        Owner    Data directory               Log file
18  main    5432 online,auto   postgres /var/lib/postgresql/18/main  /var/log/postgresql/postgresql-18-main.log
18  spare   5433 down,disabled postgres /var/lib/postgresql/18/spare /var/log/postgresql/postgresql-18-spare.log
```

```console runnable
$ echo "manual" | sudo tee /etc/postgresql/18/spare/start.conf; sudo pg_ctlcluster start 18-spare; echo "rc=$?"
manual
rc=0
```

```console runnable
$ pg_lsclusters -s
Ver Cluster Port Status        Owner    Data directory               Log file
18  main    5432 online,auto   postgres /var/lib/postgresql/18/main  /var/log/postgresql/postgresql-18-main.log
18  spare   5433 online,manual postgres /var/lib/postgresql/18/spare /var/log/postgresql/postgresql-18-spare.log
```

The shutdown mode from the last lesson is an option here too, and the default is the same fast. The file that is new is the one holding a single word. With `auto` the cluster comes up at boot, which is what the installation chose for the first cluster and what the creation program chooses unless told otherwise. With `disabled` the wrapper refuses to start it at all, and the refusal is a first class error with an exit code of one rather than a comment somewhere. That is the setting for a cluster you are keeping but do not want anybody to wake up, a replica you are rebuilding or a copy you took before an upgrade. With `manual` it will not start at boot but will start when you ask, which is what you want for the cluster in this lesson.

The status column carries that word next to the running state when you ask for it, and the two together are the only honest answer to the question of whether a cluster will be there after a reboot. A cluster that is online and disabled is a cluster somebody started by hand and that will quietly not come back. The last command also shows the other spelling the program accepts, with the action first and the version and cluster joined by a dash, which exists so that the muscle memory of typing a service manager command works here too.

## Which cluster a client picks

```console runnable
$ grep -c . /etc/postgresql-common/user_clusters; grep '^# USER' /etc/postgresql-common/user_clusters
21
# USER	GROUP	VERSION	CLUSTER	DATABASE
```

```console runnable
$ man -P cat pg_wrapper | sed -n '/explicit specification with the --host/,/user_clusters(5)/p' | fold -s -w 92
       o   explicit specification with the --host option

       o   explicit specification with the --cluster option

       o   if  the  PGHOST  environment  variable  is  set,  no further cluster
           selection is performed. The  default  PostgreSQL  version  and  port
           number  (from  the command line, the environment variable PGPORT, or
           default 5432) will be used.

       o   explicit specification with the PGCLUSTER environment variable

       o   if a port is given (either via -p, --port, or PGPORT), and  no  host
           is given, the local cluster matching that port number is used

       o   matching  entry  in  ~/.postgresqlrc  (see postgresqlrc(5)), if that
           file exists

       o   matching   entry   in   /etc/postgresql-common/user_clusters    (see
           user_clusters(5)), if that file exists
```

```console runnable
$ psql -tAc "select current_setting('cluster_name')"
18/main
```

```console runnable
$ printf '18 spare postgres\n' > /home/learner/.postgresqlrc; cat /home/learner/.postgresqlrc
18 spare postgres
```

```console runnable
$ psql -tAc "select 1" 2>&1 | head -2 | fold -s -w 92
psql: error: connection to server on socket "/var/run/postgresql/.s.PGSQL.5433" failed: 
FATAL:  role "learner" does not exist
```

```console runnable
$ rm -f /home/learner/.postgresqlrc; psql -tAc "select current_setting('cluster_name')"
18/main
```

```console runnable
$ psql --cluster 18/spare -tAc "select 1" 2>&1 | head -1 | fold -s -w 92
psql: error: connection to server on socket "/var/run/postgresql/.s.PGSQL.5433" failed: 
FATAL:  role "learner" does not exist
```

```console runnable
$ sudo -u postgres psql --cluster 18/spare -tAc "select current_setting('cluster_name')"
18/spare
```

Now the part that surprises people, and the reason an earlier lesson found a Perl script sitting where `psql` should have been. On a packaged machine the client programs in `/usr/bin` are not the client programs. They are one wrapper that works out which cluster you meant, sets the connection variables accordingly, and then runs the real binary out of the versioned directory. The rules it follows are in its manual page and they are in order, and the order is the whole specification. An explicit host wins. An explicit cluster option is next. A host in the environment stops the search, because if you named a host you are not talking about a local cluster at all. The cluster environment variable is next, then a port if you gave one, then your own file, then the system wide one, and if none of them matches, the cluster on five four three two.

Two of those are files. The system wide one maps Unix users and groups to a cluster and a default database, it ships with nothing but comments, and its last comment line is the column header for the format. Yours lives in your home directory with the same columns minus the user and group, and three fields is the shape it wants, a version, a cluster and a database. With that file in place, a bare `psql` goes somewhere else entirely, which the refusal proves by naming the other socket. Delete the file and you are back where you were. The option and the environment variable do the same job without a file, and all three end at the same place, which is that the cluster you reach is a property of your account and your environment rather than of the command you typed. On a machine with two clusters that is the first thing to check when a query you are sure about returns the wrong answer.

## A cluster that lasts one command

```console runnable
$ pg_virtualenv --help 2>&1 | head -14
/usr/bin/pg_virtualenv: illegal option -- -
pg_virtualenv: Create throw-away PostgreSQL environment for regression tests
Syntax: /usr/bin/pg_virtualenv [options] [command]
    -a                use all installed server versions
    -v 'version ...'  list of PostgreSQL versions to run [default: latest]
    -c 'options'      extra options to pass to pg_createcluster
    -i 'initdb opts'  extra initdb options to pass to pg_createcluster
    -o 'guc=value'    postgresql.conf options to pass to pg_createcluster
    -p 'package'      set options to find extension files in debian/package/
    -s                open a shell when command fails
    -t                use a temporary cluster directory even as root
```

```console runnable
$ pg_virtualenv psql -tAc "select current_setting('port'), current_setting('cluster_name')"
Creating new PostgreSQL cluster 18/regress ...
5434|18/regress
Dropping cluster 18/regress ...
```

The last of the twelve programs is the one nobody expects and the one worth stealing. It creates a cluster, starts it, runs the command you gave it against that cluster with the connection variables already set, stops the cluster and deletes it. The port is whatever was free, which with two clusters up is five four three four, and the cluster name says what it is for. It exists for extension authors who need a server to run a test suite against, and it is the right tool for any script that wants a real Postgres for a minute and no trace of it afterwards, which is a problem [[testing-and-ci]] spends a whole module on.

## The rest of the family

```console runnable
$ pg_upgradecluster 2>&1 | head -3
Usage: /usr/bin/pg_upgradecluster [OPTIONS] <old version> <cluster name> [<new data directory>]
```

```console runnable
$ pg_backupcluster 2>&1 | head -14
Syntax: /usr/bin/pg_backupcluster [options] <version> <cluster> <action>
Actions:
  createdirectory        Create /var/backups/postgresql/version-cluster
  basebackup             Backup using pg_basebackup
  dump                   Backup using pg_dump
  expiredumps <N>        Remove all but last N dumps
  expirebasebackups <N>  Remove all but last N basebackups
  deletebroken           Remove broken backups

  receivewal             Launch pg_receivewal
  compresswal            Compress WAL files in archive
  archivecleanup         Remove obsolete WAL files from archive

  list                   Show dumps, basebackups, and WAL
```

```console runnable
$ pg_renamecluster 2>&1 | head -1
Usage: /usr/bin/pg_renamecluster [OPTIONS] <version> <old cluster name> <new cluster name>
```

Three more usage lines, because the programs are worth knowing exist even though each of them belongs to a later module. The upgrade program is how a packaged machine moves a cluster from one major version to the next, by creating a cluster of the new version and moving the data across, and it is the reason the version is the first argument of everything in this family. The backup program is a wrapper around the two backup tools with a directory layout, a retention command and an archive cleaner, and it is one of the choices [[backup-and-restore]] weighs. The rename program exists because a cluster's name is the name of two directories and a log file and a line in a configuration file, and changing all of them by hand is how you end up with a cluster that half exists.

## Dropping it

```console runnable
$ sudo pg_ctlcluster --force 18 spare stop; echo "rc=$?"
rc=0
```

```console runnable
$ sudo pg_dropcluster 18 spare; echo "rc=$?"
rc=0
```

```console runnable
$ pg_lsclusters
Ver Cluster Port Status Owner    Data directory              Log file
18  main    5432 online postgres /var/lib/postgresql/18/main /var/log/postgresql/postgresql-18-main.log
```

```console runnable
$ sudo ls /var/log/postgresql
postgresql-18-main.log
```

```console runnable
$ ls /etc/postgresql/18
main
```

The force option is the one to know about before you need it. It stops the cluster fast, and if the server is still there afterwards it stops it immediately, and if it is still there after that it kills it. That is the sequence from the last lesson with the decisions made for you, and the manual says in so many words that it is for a machine that is going down anyway. Dropping takes the cluster apart in the order the creation built it, the data directory, the configuration tree and the log file, and leaves the version directory behind because another cluster might still want it. There is no undo and no confirmation prompt, which is the one place in this family where the tool is sharper than it looks.

## The same job in MySQL

```console runnable
$ dpkg -l | awk '/^ii  mysql/ {print $2, $3}'
mysql-client 8.4.11-0ubuntu0.26.04.1
mysql-client-core 8.4.11-0ubuntu0.26.04.1
mysql-common 5.8+1.1.1ubuntu2
mysql-server 8.4.11-0ubuntu0.26.04.1
mysql-server-core 8.4.11-0ubuntu0.26.04.1
```

```console runnable
$ dpkg-query -W -f='${Conffiles}\n' mysql-server | tr ' ' '\n' | grep '^/'
/etc/apparmor.d/usr.sbin.mysqld
/etc/logcheck/ignore.d.paranoid/mysql-server
/etc/logcheck/ignore.d.server/mysql-server
/etc/logcheck/ignore.d.workstation/mysql-server
/etc/logrotate.d/mysql-server
/etc/mysql/debian-start
/etc/mysql/mysql.cnf
/etc/mysql/mysql.conf.d/mysql.cnf
/etc/mysql/mysql.conf.d/mysqld.cnf
```

```console runnable
$ ls /etc/mysql; stat -c '%A %U:%G %n' /etc/mysql/debian.cnf /etc/mysql/mysql.cnf
conf.d
debian-start
debian.cnf
my.cnf
my.cnf.fallback
mysql.cnf
mysql.conf.d
-rw------- root:root /etc/mysql/debian.cnf
-rw-r--r-- root:root /etc/mysql/mysql.cnf
```

```console runnable
$ readlink -f /etc/mysql/my.cnf
/etc/mysql/mysql.cnf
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

```console runnable
$ grep -E '^(Type|User|ExecStartPre|ExecStart|Restart|RuntimeDirectory)' /lib/systemd/system/mysql.service
Type=notify
User=mysql
ExecStartPre=/usr/share/mysql/mysql-systemd-start pre
ExecStart=/usr/sbin/mysqld
Restart=on-failure
RuntimeDirectory=mysqld
RuntimeDirectoryMode=755
```

```console runnable
$ cat /etc/mysql/debian-start
#!/bin/bash

# Change to no-op as detailed in
# https://bugs.launchpad.net/ubuntu/+source/mysql-5.7/+bug/1577712
exit 0
```

```console runnable
$ mysqld_multi --example 2>/dev/null | sed -n '/^\[mysqld2\]/,+7p'
[mysqld2]
socket     = /tmp/mysql.sock2
port       = 3307
pid-file   = /var/lib/mysql2/hostname.pid2
datadir    = /var/lib/mysql2
language   = /usr/share/mysql/mysql/english
user       = unix_user1
```

```console runnable
$ mysqladmin ping
mysqld is alive
```

The mirror image, and the comparison is the most useful thing in this section. Five packages, and the configuration files are owned by the package manager rather than generated by a script, which is the fact everything else follows from. Nine of them, and only four under the server's own directory, the rest being integration with other software on the machine. There is one server, not a cluster among clusters, so the files are named for the daemon rather than for an instance, and there is no version in any path. The alternatives link at the top is there because two different servers answer to the same configuration file name on this distribution, and whichever is installed owns the link.

The one file not to read is the one with mode six hundred, which holds the account the maintenance scripts use, and the fact that it exists in a file at all rather than in a socket permission is a design decision you are stuck with. The script the packaging runs after startup is a shell file that now does nothing but exit zero, and the comment says which bug report retired it, which is a better monument than most. The unit is one service rather than a template, it names a user and a start command with no arguments, and a restart policy that the Postgres unit deliberately does not have.

The nearest thing to this lesson's subject is the multi instance tool, which is a different idea entirely. There is no per instance directory and no registry. You write a numbered group into a configuration file for each server you want, giving it a port, a socket, a pid file and a data directory, and the tool starts, stops and reports on them by number. It is the same job done with configuration file sections instead of a directory tree, and it carries the same warning the directory tree makes impossible, that two servers must not share a data directory. Alongside it the ordinary client still answers for the one server the package started, which is the one the rest of this course has been using.

## And in SQLite

```console runnable
$ dpkg -L sqlite3 | grep -c '^/etc'; echo "rc=$?"
0
rc=1
```

```console runnable
$ dpkg -L sqlite3 | grep '^/usr/bin'
/usr/bin
/usr/bin/sqlite3
```

```console runnable
$ ls /lib/systemd/system | grep -c sqlite; echo "rc=$?"
0
rc=1
```

Nothing to wrap. The package owns no file under `/etc`, so there is no configuration to manage, no cluster to create, no unit to enable and no tool to start anything, and the entire install is one binary and its library. A database is a file somewhere in your application's directory, and the only thing resembling the whole of this lesson is remembering where that file is and who is allowed to write to it.

## What to remember

`postgresql-common` is one package for every version installed, and the twelve programs in it all take a version and a cluster name as their first two arguments.

`pg_lsclusters` is the first command to type on a machine you did not set up, and the start configuration option is what turns its status column into an answer about boot as well as now.

`pg_ctlcluster` wants to be the cluster owner or root, and the refusal says so rather than mentioning privileges, which is the same message you get for a cluster that belongs to somebody else.

Exit code two means the cluster was already in the state you asked for, which is the wrapper's own convention and not `pg_ctl`'s three and four.

On a machine with systemd the wrapper hands the request to `systemctl` unless you pass the flag that stops it, which is why a cluster you started by hand can look wrong to the service manager.

The unit file is a template, one instance per cluster, and its start, stop and reload lines are the same wrapper with the redirect turned off.

Configuration lives in `/etc/postgresql/<version>/<cluster>` only because `data_directory` is set in the generated file, and that one line is what the whole layout rests on.

Three of the seven files in that directory are the packaging's own, the startup word, the options for `pg_ctl`, and the environment for the postmaster, and Postgres knows about none of them.

`pg_conftool` edits a setting at the line the sample reserved for it, removes it rather than commenting it out, and exits one when you ask for a setting that is not there.

A value written with a leading dash needs a double dash before it, or the tool reads it as one of its own options.

When a start fails the wrapper prints the exact `pg_ctl` command and the lines the server added to the log, which is the single best reason to use it rather than `pg_ctl` on a packaged machine.

A reload with a bad value still exits zero, and the log line that matters says the file contains errors and the unaffected changes were applied.

`pg_createcluster` is a wrapper around `initdb` that picks the next free port, builds the configuration tree and names the log file, and it prints the `initdb` command it ran so you can see what it chose.

The startup word is `auto`, `manual` or `disabled`, and a cluster that is online and disabled is one that will not come back after a reboot.

The client programs in `/usr/bin` are a wrapper that picks a cluster from seven rules in order, and your own file in your home directory beats the system wide one and loses to an explicit option.

A second cluster has only the roles `initdb` made, so connecting to it as yourself fails on the role rather than on the socket.

`pg_virtualenv` runs one command against a cluster it creates and then destroys, which is the cheapest throwaway server there is.

MySQL's configuration files belong to the package manager rather than to a generator, there is no version in any path, and its multi instance tool uses numbered sections in a file where Postgres uses a directory tree.

```quiz
id: dw-q1
question: pg_ctlcluster refuses to run as the learner account. What is it asking for?
options:
  - text: To be run as the account that owns the cluster, which is postgres, or as root.
    correct: true
  - text: To be run with sudo, since any action on a service needs elevated privileges.
    why: sudo is how you get there on this machine, but the test is on the account, and becoming postgres with su would satisfy it just as well.
  - text: Membership of the postgres Unix group, which the error names.
    why: The error names the postgres user, not the group. Group membership gets you into the socket directory and the log, not into this program.
  - text: A password for the postgres database role.
    why: Nothing here connects to the database. The program runs pg_ctl, which only needs file access to the data directory.
explain: The check is ownership of the data directory, which is why the same refusal appears for a cluster that belongs to somebody else on a machine where you administer your own.
```

```quiz
id: dw-q2
question: sudo pg_ctlcluster 18 main start on a cluster that is already up exits with 2. What does that code mean here?
options:
  - text: The cluster was already in the state you asked for, which is the wrapper's own convention for both a start of a running cluster and a stop of a stopped one.
    correct: true
  - text: The same thing pg_ctl means by it, since the wrapper passes exit codes through.
    why: pg_ctl has no 2. Its codes are 0 for running, 3 for not running and 4 for a directory that is not a cluster, and the wrapper only passes those through for the status action.
  - text: The cluster does not exist.
    why: That exits 1, with a message naming the version and cluster it could not find.
  - text: The request was redirected to systemctl and systemctl refused it.
    why: No redirect happens here, and in any case a redirect passes systemctl's own exit code back.
explain: It matters because a boot script wants to tell the difference between a cluster that is now running because of it and a cluster that was running already, without parsing English.
```

```quiz
id: dw-q3
question: Why can the packaged cluster keep its configuration in /etc and its data in /var/lib?
options:
  - text: Because the generated postgresql.conf sets data_directory, which lets the server be pointed at a configuration file anywhere and find its data elsewhere.
    correct: true
  - text: Because the packaging patched the server to look in /etc first.
    why: The server is the project's, unpatched in this respect. It is started with a config_file option and reads data_directory out of what it finds.
  - text: Because /etc/postgresql is a symbolic link into the data directory.
    why: Both are real directories with different owners and modes. You can see that in the listing of either one.
  - text: Because pg_ctlcluster copies the files into the data directory before every start.
    why: Nothing is copied. The process listing shows the server reading the file in /etc while it runs.
explain: One setting is the hinge the whole layout turns on, which is why a source build with no data_directory line has its configuration inside the data directory and no /etc tree at all.
```

```quiz
id: dw-q4
question: What does pg_ctlcluster do differently on a machine where systemd is running?
options:
  - text: It hands the action to systemctl for the cluster's unit instead of running pg_ctl itself, unless the flag that skips the redirect is passed.
    correct: true
  - text: It runs pg_ctl as usual and then tells systemd what it did.
    why: There is no way to tell systemd after the fact. A process it did not start is not in the unit's control group, which is exactly the problem the redirect avoids.
  - text: It refuses to run and tells you to use systemctl.
    why: It redirects silently. The warnings it does print are about stopping a cluster that systemd started, not about running it at all.
  - text: Nothing, since the unit file calls pg_ctlcluster anyway.
    why: The unit does call it, with the skip flag set, which is precisely what keeps the two from calling each other forever.
explain: The condition is five clauses of Perl you can read in the script, and the one that decides it is whether a certain directory exists, which is how a container with no init system ends up taking the direct path.
```

```quiz
id: dw-q5
question: A cluster's status column reads online,disabled. What does that tell you?
options:
  - text: It is running now because somebody started it by hand, and it will not come back after a reboot.
    correct: true
  - text: It is running but refusing connections.
    why: Nothing in start.conf affects connections. A server that refuses them is a different problem, in pg_hba.conf or in a shutdown in progress.
  - text: It is running from systemd but the unit is masked.
    why: The word comes from start.conf, a packaging file systemd knows nothing about. It is the wrapper that refuses.
  - text: The status is stale and needs the inventory to be refreshed.
    why: There is nothing to refresh. The running state is read from the process and the word is read from the file, both at the moment you ask.
explain: This is the one combination worth alerting on, because every other way a cluster disappears after a reboot leaves some trace, and this one leaves a cluster that looks perfectly healthy until the machine restarts.
```

```quiz
id: dw-q6
question: A start fails because of a bad setting. What does the wrapper give you that pg_ctl does not?
options:
  - text: The exact pg_ctl command it ran, and the lines the server appended to the log file while failing.
    correct: true
  - text: A rollback of the setting that caused the failure.
    why: Nothing is rolled back. The file still holds the bad value and the cluster is still down until you fix it.
  - text: The failure in a machine readable format.
    why: It is plain text for a human. What is machine readable is the exit code.
  - text: A second attempt with the setting ignored.
    why: It tries once. A configuration error is not something to work around silently.
explain: It knows the log file's size before the start and reads what was added after it, which is a trick worth copying in any script that starts a daemon whose output goes somewhere else.
```

```quiz
id: dw-q7
question: A reload after writing an invalid value exits 0. What happened?
options:
  - text: The signal was delivered, the server rejected the bad setting, kept its old value, applied every other change, and said so in the log.
    correct: true
  - text: The whole file was rejected, so no change in it took effect.
    why: The log line says the opposite, that unaffected changes were applied. Rejection is per setting.
  - text: The bad value was accepted and will take effect at the next restart.
    why: It was not accepted at all. A restart would fail outright on the same value, the way the earlier start did.
  - text: The reload is asynchronous, so the exit code was reported before the server read the file.
    why: It is asynchronous, which is why you have to look afterwards, but the exit code would be zero either way since all the wrapper did was send a signal.
explain: Two settings changed in one edit, one good and one bad, leave you with half the change applied and a zero exit code, which is why the check after a reload belongs in the procedure rather than in your memory.
```

```quiz
id: dw-q8
question: Two clusters are running and a bare psql connects to the wrong one. Which of these would NOT change its mind?
options:
  - text: Editing the cluster's own postgresql.conf to set cluster_name.
    correct: true
  - text: Setting the PGCLUSTER environment variable.
    why: That is one of the seven rules, and it beats both of the files.
  - text: Writing a line with a version, a cluster and a database into a file in your home directory.
    why: That is the per user file, which beats the system wide one and is read on every invocation.
  - text: Passing the option that names a cluster on the command line.
    why: That is the second rule and beats everything except an explicit host.
explain: The setting that names a cluster is a label the server puts in process titles and log lines, and no client reads it. The choice is made entirely on the client side, before the real program is even run.
```

```quiz
id: dw-q9
question: What is the clearest difference between how Debian packages PostgreSQL and how it packages MySQL?
options:
  - text: The Postgres configuration files are generated per cluster by a script and owned by nothing, while MySQL's are shipped by the package and tracked by dpkg.
    correct: true
  - text: MySQL has no configuration files under /etc at all.
    why: It has four under its own directory and five more elsewhere, all of them listed as package files.
  - text: Postgres ships one configuration file per major version and MySQL ships one per instance.
    why: Postgres ships none at all under /etc, and MySQL has no concept of an instance in its packaging.
  - text: Only MySQL puts the version in its paths.
    why: It is the other way round. Every Postgres binary path carries the major version, and no MySQL path does.
explain: It follows from the idea of a cluster, since files that are generated per cluster cannot be package files, which is also why upgrading the Postgres server package never asks you what to do about a file you edited.
```

```task
id: dw-read
title: "What the packaging made"
goal: |
  Read four facts about the packaged cluster without connecting to it and without looking at a configuration file by hand. Write four files.

  1. `ls.txt` -- one line with the first four fields of the inventory's headerless output, the version, the cluster name, the port and the status.
  2. `paths.txt` -- one line with three fields taken from the inventory's JSON output, the data directory, the configuration directory and the socket directory, in that order.
  3. `conf.txt` -- one line with two fields read with the configuration tool in its short form, the port and the data directory.
  4. `own.txt` -- one line with two fields, the name of the package that owns the cluster control program, and how many files under `/etc` belong to the server package.
folder: /home/learner/lab/dw-lab/read
setup: |
  mkdir -p /home/learner/lab/dw-lab/read
  sudo pg_ctlcluster 18 main start > /dev/null 2>&1 || true
  rm -f /home/learner/lab/dw-lab/read/ls.txt /home/learner/lab/dw-lab/read/paths.txt /home/learner/lab/dw-lab/read/conf.txt /home/learner/lab/dw-lab/read/own.txt
hints:
  - 'The inventory takes one option to drop the header and another to print JSON, and both are listed in its own help.'
  - 'Python can read the JSON on standard input and print three of the keys of the one object in the list.'
  - 'The short form of the configuration tool prints the value with no name and no quotes, which is what makes it usable in a shell.'
  - 'dpkg -S answers who owns a path, and dpkg -L lists what a package owns, which is the direction you need for the second field.'
checks:
  - name: the inventory row
    run: cd /home/learner/lab/dw-lab/read && test -s ls.txt && cat ls.txt
    expect: |
      18 main 5432 online
  - name: three paths in three trees
    run: cd /home/learner/lab/dw-lab/read && test -s paths.txt && cat paths.txt
    expect: |
      /var/lib/postgresql/18/main /etc/postgresql/18/main /var/run/postgresql
  - name: the same answers from the configuration tool
    run: cd /home/learner/lab/dw-lab/read && test -s conf.txt && cat conf.txt
    expect: |
      5432 /var/lib/postgresql/18/main
  - name: who owns the tools and the configuration
    run: cd /home/learner/lab/dw-lab/read && test -s own.txt && cat own.txt
    expect: |
      postgresql-common 0
solution: |
  cd /home/learner/lab/dw-lab/read
  rm -f ls.txt paths.txt conf.txt own.txt
  pg_lsclusters -h | awk '{print $1, $2, $3, $4}' > ls.txt
  pg_lsclusters -j | python3 -c "import json,sys; c = json.load(sys.stdin)[0]; print(c['pgdata'], c['configdir'], c['socketdir'])" > paths.txt
  echo "$(pg_conftool -s 18 main show port) $(pg_conftool -s 18 main show data_directory)" > conf.txt
  echo "$(dpkg -S /usr/bin/pg_ctlcluster | cut -d: -f1) $(dpkg -L postgresql-18 | grep -c '^/etc')" > own.txt
```

```task
id: dw-drive
title: "Stop it, start it, and read the exit codes"
goal: |
  Drive the packaged cluster through the wrapper and record what it says at each step. Write four files, and leave the cluster running at the end.

  1. `down.txt` -- one line with two fields, the status word from the inventory while the cluster is stopped, and the exit code of the wrapper's `status` action on a stopped cluster.
  2. `again.txt` -- one line with two fields, the exit code of a start against a cluster that is already running, and the exit code of a stop against one that is already stopped.
  3. `how.txt` -- one line with two fields taken from the second line of the `status` output with the quotes removed, the data directory the server was given and the configuration file argument that came with it.
  4. `pid.txt` -- one line with two fields, the value of the `external_pid_file` setting, and the word `there` or `gone` for whether that file exists while the server is up.
folder: /home/learner/lab/dw-lab/drive
setup: |
  mkdir -p /home/learner/lab/dw-lab/drive
  sudo pg_ctlcluster 18 main start > /dev/null 2>&1 || true
  rm -f /home/learner/lab/dw-lab/drive/down.txt /home/learner/lab/dw-lab/drive/again.txt /home/learner/lab/dw-lab/drive/how.txt /home/learner/lab/dw-lab/drive/pid.txt
hints:
  - 'Each exit code has to be captured into a variable in the same command as the program that produced it, before anything else runs.'
  - 'The status action prints two lines, and the second one is the argument vector with every field in quotes.'
  - 'tr can delete the quotes, and awk can then take the third and fifth fields.'
  - 'The flag that skips the redirect is harmless here and makes the status action behave the same on any machine.'
checks:
  - name: down, and the code that says so
    run: cd /home/learner/lab/dw-lab/drive && test -s down.txt && cat down.txt
    expect: |
      down 3
  - name: twice is not an error worth one
    run: cd /home/learner/lab/dw-lab/drive && test -s again.txt && cat again.txt
    expect: |
      2 2
  - name: data in one tree and configuration in another
    run: cd /home/learner/lab/dw-lab/drive && test -s how.txt && cat how.txt
    expect: |
      /var/lib/postgresql/18/main config_file=/etc/postgresql/18/main/postgresql.conf
  - name: the extra pid file the packaging asks for
    run: cd /home/learner/lab/dw-lab/drive && test -s pid.txt && cat pid.txt
    expect: |
      /var/run/postgresql/18-main.pid there
solution: |
  cd /home/learner/lab/dw-lab/drive
  rm -f down.txt again.txt how.txt pid.txt
  sudo pg_ctlcluster 18 main stop > /dev/null 2>&1
  sudo pg_ctlcluster 18 main status > /dev/null 2>&1; RC=$?
  echo "$(pg_lsclusters -h | awk '{print $4}') $RC" > down.txt
  sudo pg_ctlcluster 18 main start > /dev/null 2>&1
  sudo pg_ctlcluster 18 main start > /dev/null 2>&1; RC1=$?
  sudo pg_ctlcluster 18 main stop > /dev/null 2>&1
  sudo pg_ctlcluster 18 main stop > /dev/null 2>&1; RC2=$?
  echo "$RC1 $RC2" > again.txt
  sudo pg_ctlcluster 18 main start > /dev/null 2>&1
  sudo pg_ctlcluster --skip-systemctl-redirect 18 main status | tail -1 | tr -d '"' | awk '{print $3, $5}' > how.txt
  echo "$(pg_conftool -s 18 main show external_pid_file) $(test -f $(pg_conftool -s 18 main show external_pid_file) && echo there || echo gone)" > pid.txt
```

```task
id: dw-spare
title: "A second cluster, disabled and then dropped"
goal: |
  Make a cluster of your own with the packaging's tools, prove you can reach it, refuse to let it start, and take it away again. Call it `mine` and give it port 5455 so the answers do not depend on what else is running. Write four files.

  1. `made.txt` -- one line with three fields, the port and the status of the new cluster from the headerless inventory, and the one word of its startup file that is not a comment. Create it so that word is `manual`.
  2. `up.txt` -- one line with two fields read from the new cluster after starting it, the port and the cluster name as the server reports them. You will need to be the `postgres` user, because the new cluster has no role named after you.
  3. `off.txt` -- one line with two fields, the exit code of a start after the startup file has been set to `disabled`, and the status column of that cluster from the inventory with the startup word included.
  4. `gone.txt` -- one line with two fields once the cluster has been dropped, how many entries are left under `/etc/postgresql/18`, and the word `there` or `gone` for whether its log file still exists.
folder: /home/learner/lab/dw-lab/spare
setup: |
  mkdir -p /home/learner/lab/dw-lab/spare
  sudo pg_ctlcluster 18 mine stop > /dev/null 2>&1 || true
  sudo pg_dropcluster 18 mine > /dev/null 2>&1 || true
  sudo pg_ctlcluster 18 main start > /dev/null 2>&1 || true
  rm -f /home/learner/lab/dw-lab/spare/made.txt /home/learner/lab/dw-lab/spare/up.txt /home/learner/lab/dw-lab/spare/off.txt /home/learner/lab/dw-lab/spare/gone.txt
hints:
  - 'The creation program takes the port with -p and the startup word with --start-conf, both before the version and the cluster name.'
  - 'The startup file is mostly comments, so one grep removes them and another drops the blank line.'
  - 'The client option that names a cluster works for the postgres user through sudo -u, and the two settings are port and cluster_name.'
  - 'The inventory has an option that puts the startup word into the status column, and the headerless form makes awk easy.'
checks:
  - name: created, down, and not at boot
    run: cd /home/learner/lab/dw-lab/spare && test -s made.txt && cat made.txt
    expect: |
      5455 down manual
  - name: it answers on its own port
    run: cd /home/learner/lab/dw-lab/spare && test -s up.txt && cat up.txt
    expect: |
      5455 18/mine
  - name: disabled means refused
    run: cd /home/learner/lab/dw-lab/spare && test -s off.txt && cat off.txt
    expect: |
      1 down,disabled
  - name: dropped, including its log
    run: cd /home/learner/lab/dw-lab/spare && test -s gone.txt && cat gone.txt
    expect: |
      1 gone
solution: |
  cd /home/learner/lab/dw-lab/spare
  rm -f made.txt up.txt off.txt gone.txt
  sudo pg_ctlcluster 18 mine stop > /dev/null 2>&1
  sudo pg_dropcluster 18 mine > /dev/null 2>&1
  sudo pg_createcluster -p 5455 --start-conf manual 18 mine > /dev/null 2>&1
  echo "$(pg_lsclusters -h | awk '$2 == "mine" {print $3, $4}') $(grep -v '^#' /etc/postgresql/18/mine/start.conf | grep .)" > made.txt
  sudo pg_ctlcluster 18 mine start > /dev/null 2>&1
  sudo -u postgres psql --cluster 18/mine -tAc "select current_setting('port'), current_setting('cluster_name')" | tr '|' ' ' > up.txt
  sudo pg_ctlcluster 18 mine stop > /dev/null 2>&1
  echo "disabled" | sudo tee /etc/postgresql/18/mine/start.conf > /dev/null
  sudo pg_ctlcluster 18 mine start > /dev/null 2>&1; RC=$?
  echo "$RC $(pg_lsclusters -s -h | awk '$2 == "mine" {print $4}')" > off.txt
  sudo pg_dropcluster 18 mine > /dev/null 2>&1
  echo "$(ls /etc/postgresql/18 | wc -l) $(sudo test -f /var/log/postgresql/postgresql-18-mine.log && echo there || echo gone)" > gone.txt
```
