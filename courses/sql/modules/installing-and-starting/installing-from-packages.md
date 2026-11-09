---
id: installing-from-packages
title: "Installing from packages"
summary: "What the distribution's packages put where, which programs end up on your PATH, and how the cluster you are already connected to came to exist."
minutes: 50
objectives:
  - "Read which packages make up a Postgres installation and what each one ships."
  - "Find the server programs, the client programs and the wrapper that stands in front of them."
  - "Explain why there is a running cluster although the package ships no configuration file."
  - "Add the project's own repository, read what it offers, and decide which origin wins."
  - "Compare all of it with how MySQL and SQLite are packaged."
---

You have been using a Postgres server for thirty one modules without ever installing one. Somebody ran `apt-get install postgresql` and that single command made a dozen decisions for you: which programs exist, which of them are on your PATH, that a cluster was created, which port it listens on, where its configuration lives, who owns its files, and that it starts when the machine boots.

This lesson reads every one of those decisions off the machine you are on. None of it is Postgres behaviour. All of it is packaging, and the packaging differs between Debian and Ubuntu on one side, Red Hat on another, and the project's own repository in the middle. Knowing which of your problems are packaging problems is most of what this lesson is for, because an answer that works on one layout is wrong on the other.

The machine is Ubuntu 26.04, and its packages come from a mirror pinned to one moment in time, which is why the versions below do not move between runs of this lesson.

## What is installed

Twelve packages have `postgres` or `libpq` in their name.

```console runnable
$ dpkg -l | awk '/^ii/ && ($2 ~ /postgres|libpq/) {printf "%-26s %s\n", $2, $3}'
libpq-dev                  18.6-0ubuntu0.26.04.1
libpq5:arm64               18.6-0ubuntu0.26.04.1
postgresql                 18+290ubuntu1
postgresql-18              18.6-0ubuntu0.26.04.1
postgresql-18-jit          18.6-0ubuntu0.26.04.1
postgresql-client-18       18.6-0ubuntu0.26.04.1
postgresql-client-common   290ubuntu1
postgresql-common          290ubuntu1
postgresql-plperl-18       18.6-0ubuntu0.26.04.1
postgresql-plpython3-18    18.6-0ubuntu0.26.04.1
postgresql-pltcl-18        18.6-0ubuntu0.26.04.1
postgresql-server-dev-18   18.6-0ubuntu0.26.04.1
```

Read the version column first. `18.6-0ubuntu0.26.04.1` is two numbers glued together: `18.6` is what the Postgres project released, and everything after the hyphen is Ubuntu's own revision of its packaging of it. The two move independently, so a security fix in the packaging raises the second without touching the first.

Two packages have no `18` in their name and a completely different version, `290ubuntu1`. Those are `postgresql-common` and `postgresql-client-common`, which are version independent on purpose, because they are the layer that lets several Postgres majors live on one machine at once.

What `apt` thinks about the server package is worth reading in full.

```console runnable
$ apt-cache policy postgresql-18
postgresql-18:
  Installed: 18.6-0ubuntu0.26.04.1
  Candidate: 18.6-0ubuntu0.26.04.1
  Version table:
 *** 18.6-0ubuntu0.26.04.1 500
        500 https://snapshot.ubuntu.com/ubuntu/20261012T220000Z resolute-updates/main arm64 Packages
        500 https://snapshot.ubuntu.com/ubuntu/20261012T220000Z resolute-security/main arm64 Packages
        100 /var/lib/dpkg/status
     18.3-1 500
        500 https://snapshot.ubuntu.com/ubuntu/20261012T220000Z resolute/main arm64 Packages
```

`Installed` and `Candidate` are the same here, so there is nothing to upgrade. The version table below them lists every version `apt` can see and where each one comes from, with a priority in front. The `***` marks the installed one, `500` is the ordinary priority of a configured repository, and the `100` beside `/var/lib/dpkg/status` is the priority of what is already installed, which is how `apt` decides not to downgrade you by accident.

Two pockets carry the same `18.6`, the updates pocket and the security pocket, which is normal: a security update is published to both. The lower entry, `18.3-1`, is the version that was in the release when 26.04 came out and still sits in the `resolute` pocket, which never changes after release.

The package somebody actually typed is not any of those.

```console runnable
$ apt-cache show postgresql | sed -n '1,12p'
Package: postgresql
Source: postgresql-common (290ubuntu1)
Priority: optional
Section: database
Installed-Size: 35
Maintainer: Ubuntu Developers <ubuntu-devel-discuss@lists.ubuntu.com>
Architecture: all
Version: 18+290ubuntu1
Suggests: postgresql-doc
Provides: postgresql-contrib (= 18)
Depends: postgresql-18, debconf (>= 0.5) | debconf-2.0
Filename: pool/main/p/postgresql-common/postgresql_18+290ubuntu1_all.deb
```

`postgresql` is a metapackage. Its version, `18+290ubuntu1`, encodes the major it points at and the `postgresql-common` version that built it. `Depends: postgresql-18` is the whole content, and `Provides: postgresql-contrib (= 18)` is there so that an old recipe asking for `postgresql-contrib` still resolves, because the contrib modules stopped being a separate package years ago.

`Installed-Size: 35` is thirty five kilobytes, and even that is generous.

```console runnable
$ dpkg -L postgresql
/.
/usr
/usr/share
/usr/share/doc
/usr/share/doc/postgresql
/usr/share/doc/postgresql/changelog.gz
/usr/share/doc/postgresql/copyright
```

Seven paths, all of them documentation. The metapackage exists so that `apt-get install postgresql` means the current major without you having to know which that is, and so that next year's upgrade of the metapackage pulls in the next major.

The real sizes are spread across four packages.

```console runnable
$ for p in postgresql postgresql-18 postgresql-client-18 postgresql-common postgresql-client-common libpq5 postgresql-18-jit; do printf '%-26s %5s files\n' "$p" "$(dpkg -L $p | wc -l)"; done
postgresql                     7 files
postgresql-18                413 files
postgresql-client-18         272 files
postgresql-common             83 files
postgresql-client-common      51 files
libpq5                        11 files
postgresql-18-jit           1155 files
```

```console runnable
$ dpkg-query -W -f '${Package} ${Installed-Size}\n' postgresql-18 postgresql-client-18 postgresql-common postgresql-client-common libpq5 postgresql-18-jit | sort -k2 -n -r
postgresql-18 24292
postgresql-18-jit 23794
postgresql-client-18 5464
libpq5 476
postgresql-common 354
postgresql-client-common 154
```

The server is twenty four megabytes, the JIT package another twenty three, the client five, and the two common packages half a megabyte between them. The eleven files in `libpq5` are the client library every program in this course links against, including the `psql` you type.

## Where the programs are

There is one directory with every Postgres program in it.

```console runnable
$ ls /usr/lib/postgresql/18/bin | wc -l
38
```

```console runnable
$ ls /usr/lib/postgresql/18/bin | paste -sd' ' - | fold -s -w 92
clusterdb createdb createuser dropdb dropuser initdb oid2name pg_amcheck pg_archivecleanup 
pg_basebackup pg_bsd_indent pg_checksums pg_combinebackup pg_config pg_controldata 
pg_createsubscriber pg_ctl pg_dump pg_dumpall pg_isready pg_receivewal pg_recvlogical 
pg_resetwal pg_restore pg_rewind pg_test_fsync pg_test_timing pg_upgrade pg_verifybackup 
pg_waldump pg_walsummary pgbench pgindent postgres psql reindexdb vacuumdb vacuumlo
```

Thirty eight programs, and they are not in `/usr/bin`. That is the first and most important thing the Debian and Ubuntu packaging does differently from a source build: the binaries live under a versioned path, `/usr/lib/postgresql/18/bin`, so that installing Postgres 17 beside 18 is a second directory rather than a collision.

Which package each one came from splits them in two.

```console runnable
$ dpkg -S /usr/lib/postgresql/18/bin/postgres /usr/lib/postgresql/18/bin/initdb /usr/lib/postgresql/18/bin/psql
postgresql-18: /usr/lib/postgresql/18/bin/postgres
postgresql-18: /usr/lib/postgresql/18/bin/initdb
postgresql-client-18: /usr/lib/postgresql/18/bin/psql
```

```console runnable
$ dpkg -L postgresql-18 postgresql-client-18 | grep -c '^/usr/lib/postgresql/18/bin/'
36
```

Thirty six of the thirty eight come from the server and the client package. The other two are from a third one.

```console runnable
$ dpkg -S /usr/lib/postgresql/18/bin/pgindent /usr/lib/postgresql/18/bin/pg_bsd_indent
postgresql-server-dev-18: /usr/lib/postgresql/18/bin/pgindent
postgresql-server-dev-18: /usr/lib/postgresql/18/bin/pg_bsd_indent
```

`pgindent` and `pg_bsd_indent` format the Postgres source to the project's own style, and they arrive with `postgresql-server-dev-18`, which is installed here because [[extending-sql]] builds extensions with it.

Now ask the shell which of these you can type.

```console runnable
$ for c in postgres initdb pg_ctl pg_controldata psql pg_dump pgbench; do printf '%-16s %s\n' "$c" "$(command -v $c || echo 'not on PATH')"; done
postgres         /usr/local/bin/postgres
initdb           /usr/local/bin/initdb
pg_ctl           /usr/local/bin/pg_ctl
pg_controldata   /usr/local/bin/pg_controldata
psql             /usr/bin/psql
pg_dump          /usr/bin/pg_dump
pgbench          /usr/bin/pgbench
```

Read the two halves separately. The client programs, `psql`, `pg_dump` and `pgbench`, are in `/usr/bin`. The server programs, `postgres`, `initdb`, `pg_ctl` and `pg_controldata`, are in `/usr/local/bin`, and that is not the packaging.

```console runnable
$ ls -l /usr/local/bin/initdb /usr/local/bin/pg_ctl | sed -e 's/  */ /g'
lrwxrwxrwx 1 root root 33 Oct 25 09:39 /usr/local/bin/initdb -> /usr/lib/postgresql/18/bin/initdb
lrwxrwxrwx 1 root root 33 Oct 25 09:39 /usr/local/bin/pg_ctl -> /usr/lib/postgresql/18/bin/pg_ctl
```

```console runnable
$ dpkg -S /usr/local/bin/initdb
dpkg-query: no path found matching pattern /usr/local/bin/initdb
```

`dpkg` has never heard of those two paths, because this sandbox created them when it installed the SQL course's tools, so that the lessons ahead can type `initdb` and `pg_ctl` without a path in front. On a plain Ubuntu machine, `initdb` is not on your PATH at all, and the way to run it is either the full path or `pg_ctlcluster` and friends, which the lesson on the distribution wrappers is about.

The client programs are on your PATH, but not as themselves.

```console runnable
$ ls -l /usr/bin/psql /usr/bin/pg_dump /usr/bin/pgbench | sed -e 's/  */ /g'
lrwxrwxrwx 1 root root 37 Feb 27 2026 /usr/bin/pg_dump -> ../share/postgresql-common/pg_wrapper
lrwxrwxrwx 1 root root 37 Feb 27 2026 /usr/bin/pgbench -> ../share/postgresql-common/pg_wrapper
lrwxrwxrwx 1 root root 37 Feb 27 2026 /usr/bin/psql -> ../share/postgresql-common/pg_wrapper
```

```console runnable
$ dpkg -S /usr/bin/psql /usr/bin/pg_config /usr/bin/pg_ctlcluster
postgresql-client-common: /usr/bin/psql
diversion by postgresql-common from: /usr/bin/pg_config
diversion by postgresql-common to: /usr/bin/pg_config.libpq-dev
postgresql-common, libpq-dev: /usr/bin/pg_config
postgresql-common: /usr/bin/pg_ctlcluster
```

Every client program in `/usr/bin` is a symbolic link to the same Perl script, `pg_wrapper`, shipped by `postgresql-client-common`. The middle two lines of the second block are a diversion: `libpq-dev` also ships a `/usr/bin/pg_config`, so `postgresql-common` moved it aside to `pg_config.libpq-dev` and put its own there instead. A diversion is `dpkg`'s way of letting two packages claim one path without either of them breaking.

What the wrapper is for is in its own header.

```console runnable
$ sed -n '1,6p' /usr/share/postgresql-common/pg_wrapper
#!/usr/bin/perl
# Call a PostgreSQL client program with the version, cluster and default
# database specified in ~/.postgresqlrc or
# /etc/postgresql-common/user_clusters.
#
# (C) 2005-2009 Martin Pitt <mpitt@debian.org>
```

```console runnable
$ grep -n -E "user_clusters|postgresqlrc|PGCLUSTER" /usr/share/postgresql-common/pg_wrapper | head -6
3:# database specified in ~/.postgresqlrc or
4:# /etc/postgresql-common/user_clusters.
29:# Evaluate PGCLUSTER (unless PGHOST is set as well)
30:if (exists $ENV{'PGCLUSTER'} and not $explicit_host) {
31:    ($version, $cluster) = split ('/', $ENV{'PGCLUSTER'}, 2);
32:    error "Invalid version $version specified in PGCLUSTER" unless version_exists $version;
```

The wrapper has to answer one question before it can exec anything: which cluster did you mean? It looks at `PGCLUSTER` in the environment, then at `~/.postgresqlrc`, then at `/etc/postgresql-common/user_clusters`, and if none of them says anything it uses the only cluster there is.

```console runnable
$ printf 'lines in user_clusters that are not comments: %s\n' "$(grep -v '^#' /etc/postgresql-common/user_clusters | grep -c .)"
lines in user_clusters that are not comments: 0
```

No live lines, which is the usual state of that file on a machine with one cluster. The environment variable is the quick way to be explicit.

```console runnable
$ PGCLUSTER=18/main psql -tAc "show port"
5432
```

```console runnable
$ PGCLUSTER=17/main psql -tAc "show port"
Error: Invalid version 17 specified in PGCLUSTER
```

The error comes from the wrapper rather than from Postgres, which is the whole point of knowing it is there: a message that says `Invalid version 17 specified in PGCLUSTER` is a packaging message, and no amount of reading the Postgres documentation will explain it.

`pg_config` is a wrapper too, but a shell script rather than a Perl one.

```console runnable
$ head -12 /usr/bin/pg_config
#!/bin/sh

# If postgresql-server-dev-* is installed, call pg_config from the latest
# available one. Otherwise fall back to libpq-dev's version.
#
# (C) 2011 Martin Pitt <mpitt@debian.org>
# (C) 2014-2018 Christoph Berg <myon@debian.org>
#
#  This program is free software; you can redistribute it and/or modify
#  it under the terms of the GNU General Public License as published by
#  the Free Software Foundation; either version 2 of the License, or
#  (at your option) any later version.
```

```console runnable
$ pg_config --bindir --sharedir --libdir --sysconfdir --version
/usr/lib/postgresql/18/bin
/usr/share/postgresql/18
/usr/lib/aarch64-linux-gnu
/etc/postgresql-common
PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
```

Four of those five lines are the directories the rest of this module keeps referring to, and the fifth is the only place that prints the upstream version and the packaging version together.

## The configuration the package does not ship

Here is the thing that surprises people who come from the Postgres documentation. The server package contains no configuration file at all.

```console runnable
$ dpkg -L postgresql-18 | grep -c '^/etc'
0
```

```console runnable
$ cat /var/lib/dpkg/info/postgresql-18.conffiles
cat: /var/lib/dpkg/info/postgresql-18.conffiles: No such file or directory
```

Zero files under `/etc`, and not even a list of configuration files, because `dpkg` only writes that list for packages that have some. A `dpkg -L` of the server package will show you `/usr/share/postgresql/18/postgresql.conf.sample`, which is a sample and not a configuration.

So where did `/etc/postgresql/18/main/postgresql.conf` come from? From a program the package ran when it was configured.

```console runnable
$ ls /var/lib/dpkg/info/ | grep '^postgresql-18\.' | paste -sd' ' -
postgresql-18.list postgresql-18.md5sums postgresql-18.postinst postgresql-18.postrm postgresql-18.preinst postgresql-18.prerm postgresql-18.templates
```

```console runnable
$ sed -n '1,14p' /var/lib/dpkg/info/postgresql-18.postinst
#!/bin/sh

set -e

VERSION=${DPKG_MAINTSCRIPT_PACKAGE##*-}

if [ "$1" = configure ]; then
    . /usr/share/postgresql-common/maintscripts-functions

    configure_version $VERSION "$2"
fi
```

```console runnable
$ sed -n '92,104p' /usr/share/postgresql-common/maintscripts-functions
    [ "$(ls -v /usr/lib/postgresql/*/bin/postgres | tail -n1)" = "/usr/lib/postgresql/$VERSION/bin/postgres" ] || return 0

    # Skip when disabled explicitly
    create=$(pg_conftool /etc/postgresql-common/createcluster.conf show -bs create_main_cluster || :)
    [ "$create" = "off" ] && return 0

    set_system_locale
    pg_createcluster -u postgres --no-status $VERSION main ||
        echo "Error: could not create default cluster. Please create it manually with

  pg_createcluster $VERSION main --start

or a similar command (see 'man pg_createcluster')." >&2
```

That is the answer. The `postinst` sources a shared library of shell functions and calls `configure_version`, and inside it, if this is the newest major installed and nobody has turned the behaviour off, it runs `pg_createcluster`. The cluster you have been using for the whole course was made by a maintainer script during an `apt-get install`, and the configuration file in `/etc` was written by `pg_createcluster` from the sample.

The settings that script reads are in a file of their own, and almost all of it is commented out.

```console runnable
$ printf 'commented %s, live %s\n' "$(grep -c '^#' /etc/postgresql-common/createcluster.conf)" "$(grep -v '^#' /etc/postgresql-common/createcluster.conf | grep -c .)"
commented 24, live 6
```

```console runnable
$ grep -n -E "^#(create_main_cluster|start_conf|data_directory|waldir|initdb_options|ssl|port)" /etc/postgresql-common/createcluster.conf
7:#create_main_cluster = true
11:#start_conf = 'auto'
14:#data_directory = '/var/lib/postgresql/%v/%c'
18:#waldir = '/var/lib/postgresql/wal/%v/%c/pg_wal'
21:#initdb_options = ''
```

Every line that matters is a comment showing the default. `create_main_cluster = true` is why a cluster exists. `start_conf = 'auto'` is why it starts at boot. `data_directory = '/var/lib/postgresql/%v/%c'` is where the data went, with `%v` the major and `%c` the cluster name. `initdb_options` is empty, which is why nothing in the lesson on `initdb` surprised this cluster.

Edit that file before installing a server package and the cluster comes out different. Edit it after and nothing changes, because it is only read at creation time.

The result is one line.

```console runnable
$ pg_lsclusters
Ver Cluster Port Status Owner    Data directory              Log file
18  main    5432 online postgres /var/lib/postgresql/18/main /var/log/postgresql/postgresql-18-main.log
```

Version, cluster name, port, status, the Unix user that owns it, the data directory, and the log file. Two clusters would be two lines, which is the lesson on several clusters on one host. The name `main` is a packaging convention with no meaning to Postgres at all.

What the creation left in `/etc` is seven entries.

```console runnable
$ ls -l /etc/postgresql/18/main
total 64
drwxr-xr-x 2 postgres postgres  4096 Oct 25 09:38 conf.d
-rw-r--r-- 1 postgres postgres   315 Oct 25 09:38 environment
-rw-r--r-- 1 postgres postgres   143 Oct 25 09:38 pg_ctl.conf
-rw-r----- 1 postgres postgres  5934 Oct 25 09:38 pg_hba.conf
-rw-r----- 1 postgres postgres  2681 Oct 25 09:38 pg_ident.conf
-rw-r--r-- 1 postgres postgres 32830 Oct 25 09:38 postgresql.conf
-rw-r--r-- 1 postgres postgres   317 Oct 25 09:38 start.conf
```

Three of those are Postgres files, and the other four are the packaging's. `start.conf` decides whether the cluster starts automatically. `pg_ctl.conf` holds options to pass `pg_ctl`. `environment` sets environment variables for the server process. `conf.d` is an include directory that the generated `postgresql.conf` reads at the end.

Ownership is the part worth staring at.

```console runnable
$ stat -c '%U %G %a %n' /etc/postgresql/18/main/postgresql.conf /etc/postgresql/18/main/pg_hba.conf /var/lib/postgresql/18/main /var/log/postgresql
postgres postgres 644 /etc/postgresql/18/main/postgresql.conf
postgres postgres 640 /etc/postgresql/18/main/pg_hba.conf
postgres postgres 700 /var/lib/postgresql/18/main
root postgres 1775 /var/log/postgresql
```

The configuration is owned by `postgres` and world readable, except `pg_hba.conf`, which is `640` because who may connect is not everybody's business. The data directory is `700`, and the log directory is owned by `root` with the group `postgres` and the sticky bit set, so the server can write its log without being able to replace anybody else's.

```console runnable
$ grep -v '^#' /etc/postgresql/18/main/start.conf | grep .
auto
```

One live word in `start.conf`, and `auto` is it.

## The four trees

A packaged Postgres is spread across four directories, and knowing which is which saves an afternoon.

```console runnable
$ ls /usr/lib/postgresql/18
bin
lib
```

```console runnable
$ ls /usr/lib/postgresql/18/lib | wc -l
99
```

```console runnable
$ ls /usr/lib/postgresql/18/lib | head -8 | paste -sd' ' -
_int.so amcheck.so auth_delay.so auto_explain.so autoinc.so basebackup_to_shell.so basic_archive.so bitcode
```

`/usr/lib/postgresql/18` is code: the thirty eight programs in `bin` and ninety nine files in `lib`, which are the loadable modules, including every contrib extension's shared object.

```console runnable
$ ls /usr/share/postgresql/18
catalog_version
contrib
errcodes.txt
extension
information_schema.sql
man
pg_hba.conf.sample
pg_ident.conf.sample
pg_service.conf.sample
postgres.bki
postgresql.conf.sample
psqlrc.sample
snowball_create.sql
sql_features.txt
system_constraints.sql
system_functions.sql
system_views.sql
timezonesets
tsearch_data
typedefs.list
```

`/usr/share/postgresql/18` is architecture independent data the server reads at run time: the sample configuration files, the extension control files, the time zone abbreviation sets, the error code table, and `postgres.bki`, which is the script `initdb` replays to build a new cluster's catalogs.

The sample and the real configuration are the same size.

```console runnable
$ printf 'sample %s lines, cluster config %s lines\n' "$(grep -c . /usr/share/postgresql/18/postgresql.conf.sample)" "$(grep -c . /etc/postgresql/18/main/postgresql.conf)"
sample 741 lines, cluster config 741 lines
```

Seven hundred and forty one lines each, because `pg_createcluster` copies the sample and changes values in place rather than writing a short file of its own. That is why your `postgresql.conf` is thirty two kilobytes of mostly comments, and why the settings it did change are easy to miss.

These are the ones it changed to make the split work.

```console runnable
$ grep -n -E "^(data_directory|hba_file|ident_file|external_pid_file|include_dir|cluster_name)" /etc/postgresql/18/main/postgresql.conf
42:data_directory = '/var/lib/postgresql/18/main'		# use data in another directory
44:hba_file = '/etc/postgresql/18/main/pg_hba.conf'	# host-based authentication file
46:ident_file = '/etc/postgresql/18/main/pg_ident.conf'	# ident configuration file
50:external_pid_file = '/var/run/postgresql/18-main.pid'			# write an extra PID file
649:cluster_name = '18/main'			# added to process titles if nonempty
879:include_dir = 'conf.d'			# include files ending in '.conf' from
```

`data_directory` is the line that separates configuration from data, and it is the reason `/etc/postgresql/18/main` can hold the configuration while the data sits in `/var/lib`. On a source build all of this lives in one directory. `hba_file` and `ident_file` point back into `/etc`, `external_pid_file` writes a second pid file where the init system can find it, `cluster_name` is what put `18/main` in every process title you have seen, and `include_dir` is the `conf.d` from the previous section.

Two more lines were changed for a reason worth knowing.

```console runnable
$ grep -n -E "^ssl" /etc/postgresql/18/main/postgresql.conf | head -4
109:ssl = on
111:ssl_cert_file = '/etc/ssl/certs/ssl-cert-snakeoil.pem'
114:ssl_key_file = '/etc/ssl/private/ssl-cert-snakeoil.key'
```

```console runnable
$ ls -l /etc/ssl/certs/ssl-cert-snakeoil.pem
-rw-r--r-- 1 root root 1074 Oct 25 09:38 /etc/ssl/certs/ssl-cert-snakeoil.pem
```

SSL is on, with a certificate and a key that came from the `ssl-cert` package. It is a self signed certificate for the machine's own hostname, which is why it is called the snakeoil certificate, and it exists so that a client asking for TLS gets TLS rather than an error. It proves nothing about who the server is, which is a problem for [[client-authentication]] rather than for this lesson.

Sizes, for a sense of proportion.

```console runnable
$ du -sh /usr/lib/postgresql/18 /usr/share/postgresql/18
53M	/usr/lib/postgresql/18
4.0M	/usr/share/postgresql/18
```

```console runnable
$ ls /var/lib/postgresql/18/main | paste -sd' ' - | fold -s -w 92
ls: cannot open directory '/var/lib/postgresql/18/main': Permission denied
```

The data directory refuses to be read, which is correct: mode `700` and owned by `postgres`.

```console runnable
$ sudo ls /var/lib/postgresql/18/main | paste -sd' ' - | fold -s -w 92
PG_VERSION base global pg_commit_ts pg_dynshmem pg_logical pg_multixact pg_notify 
pg_replslot pg_serial pg_snapshots pg_stat pg_stat_tmp pg_subtrans pg_tblspc pg_twophase 
pg_wal pg_xact postgresql.auto.conf postmaster.opts postmaster.pid
```

That is the cluster `initdb` made, and the lesson on `initdb` goes through it directory by directory.

The fourth tree is the small one.

```console runnable
$ ls -ld /var/run/postgresql /var/log/postgresql
drwxrwxr-t 2 root     postgres 4096 Oct 25 09:38 /var/log/postgresql
drwxrwsr-x 2 postgres postgres 4096 Oct 28 13:05 /var/run/postgresql
```

```console runnable
$ ls /var/run/postgresql
18-main.pid
```

`/var/run/postgresql` is where the Unix socket and the pid file go, group writable by `postgres` with the setgid bit so that everything created in it stays in that group. It lives on a tmpfs and is recreated at every boot, which is why nothing about your cluster depends on what is in it.

## What else came in

The server package pulls in twenty five other things.

```console runnable
$ apt-cache depends postgresql-18 | sed -n '1,14p'
postgresql-18
 |Depends: locales
  Depends: locales-all
  Depends: postgresql-client-18
  Depends: postgresql-common
  Depends: ssl-cert
  Depends: tzdata
 |Depends: debconf
  Depends: <debconf-2.0>
    cdebconf
    debconf
  Depends: libc6
  Depends: libgssapi-krb5-2
  Depends: libicu78
```

```console runnable
$ apt-cache depends postgresql-18 | grep -c Depends
25
```

`locales` or `locales-all` is first because a cluster has a collation, and a server whose locale data went missing cannot compare text. `ssl-cert` is the snakeoil certificate. `tzdata` is the real time zone database, which Postgres reads from the system rather than shipping. `libicu78` is the ICU library behind every ICU collation in [[localization]], and its version number is in the name because an ICU upgrade changes collation behaviour and the packaging refuses to let that happen quietly.

Five optional packages are installed here as well.

```console runnable
$ dpkg -l | awk '/^ii/ && ($2 ~ /plperl|plpython|pltcl|server-dev|postgresql-18-jit/) {printf "%-28s %s\n", $2, $3}'
postgresql-18-jit            18.6-0ubuntu0.26.04.1
postgresql-plperl-18         18.6-0ubuntu0.26.04.1
postgresql-plpython3-18      18.6-0ubuntu0.26.04.1
postgresql-pltcl-18          18.6-0ubuntu0.26.04.1
postgresql-server-dev-18     18.6-0ubuntu0.26.04.1
```

```console runnable
$ ls /usr/lib/postgresql/18/lib | grep -E 'plperl|plpython|pltcl|llvmjit'
bool_plperl.so
hstore_plperl.so
hstore_plpython3.so
jsonb_plperl.so
jsonb_plpython3.so
llvmjit.so
llvmjit_types.bc
ltree_plpython3.so
plperl.so
plpython3.so
pltcl.so
```

Each procedural language is a package, and installing one puts a shared object into the lib directory of the tree above. The JIT package is separate because it drags in LLVM, which is twenty three megabytes you do not need unless you run the kind of query [[parallel-query-and-jit]] measures.

The contrib modules are not a separate package on this layout.

```console runnable
$ ls /usr/share/postgresql/18/extension | wc -l
244
```

```console runnable
$ ls /usr/share/postgresql/18/extension | grep -c '\.control$'
60
```

```console runnable
$ dpkg -S /usr/share/postgresql/18/extension/hstore.control /usr/lib/postgresql/18/lib/hstore.so
postgresql-18: /usr/share/postgresql/18/extension/hstore.control
postgresql-18: /usr/lib/postgresql/18/lib/hstore.so
```

```console runnable
$ psql -tAqc "select count(*) from pg_available_extensions"
60
```

Two hundred and forty four files in the extension directory, sixty of them control files, and the server offers exactly those sixty as available extensions. `hstore` comes from `postgresql-18` itself, both its control file and its shared object, which is why nothing needed installing before [[the-supplied-modules]].

## The project's own repository

Ubuntu ships one Postgres major per release, patched for the life of that release. The Postgres project runs its own apt repository with every supported major for every supported distribution, and the tools to use it are already here.

```console runnable
$ ls -l /usr/share/postgresql-common/pgdg/
total 24
-rw-r--r-- 1 root root  4812 Oct 19  2023 apt.postgresql.org.asc
-rw-r--r-- 1 root root  3494 Oct 19  2023 apt.postgresql.org.gpg
-rwxr-xr-x 1 root root 12269 Jan 26  2026 apt.postgresql.org.sh
```

```console runnable
$ dpkg -S /usr/share/postgresql-common/pgdg/apt.postgresql.org.asc
postgresql-client-common: /usr/share/postgresql-common/pgdg/apt.postgresql.org.asc
```

The repository's signing key arrives with `postgresql-client-common`, in both the armoured and the binary form, beside a script that configures the repository for you.

```console runnable
$ head -2 /usr/share/postgresql-common/pgdg/apt.postgresql.org.asc
-----BEGIN PGP PUBLIC KEY BLOCK-----
```

```console runnable
$ sed -n '15,19p;53,58p' /usr/share/postgresql-common/pgdg/apt.postgresql.org.sh
SOURCESLIST="/etc/apt/sources.list.d/pgdg.sources"
TYPES="deb"
COMPONENTS="main"
ARCHITECTURES="$(dpkg --print-architecture)" # default to the native architecture (excludes foreign ones)
PGDG="pgdg"
CODENAME="$1"
# parse os-release
if [ -z "$CODENAME" ] && [ -f /etc/os-release ]; then
    . /etc/os-release
    if [ "$VERSION_CODENAME" ]; then # added in buster/xenial
        CODENAME="$VERSION_CODENAME"
```

The script's defaults are worth reading because they are what you would otherwise have to get right by hand: the file it writes, the single component, the architecture from `dpkg`, and the suite name, which is the distribution's codename with `-pgdg` on the end. The codename comes from `/etc/os-release`.

```console runnable
$ (. /etc/os-release; echo "$ID $VERSION_ID $VERSION_CODENAME")
ubuntu 26.04 resolute
```

So the suite for this machine is `resolute-pgdg`. Writing the file by hand is five lines.

```console runnable
$ printf 'Types: deb\nURIs: https://apt.postgresql.org/pub/repos/apt\nSuites: resolute-pgdg\nComponents: main\nSigned-By: /usr/share/postgresql-common/pgdg/apt.postgresql.org.asc\n' | sudo tee /etc/apt/sources.list.d/pgdg.sources
Types: deb
URIs: https://apt.postgresql.org/pub/repos/apt
Suites: resolute-pgdg
Components: main
Signed-By: /usr/share/postgresql-common/pgdg/apt.postgresql.org.asc
```

```console runnable
$ sudo apt-get update -qq ; echo "update exit $?"
update exit 0
```

That is the modern `deb822` format, one stanza of fields rather than the old one line `deb http://... suite component` form. `Signed-By` naming the shipped key is what makes the repository trusted without copying anything into a keyring directory, and an `apt-get update` with nothing to say is an `apt-get update` that worked.

Now the same policy query from the top of the lesson has more to say.

```console runnable
$ apt-cache policy postgresql-18
postgresql-18:
  Installed: 18.6-0ubuntu0.26.04.1
  Candidate: 18.6-1.pgdg26.04+2
  Version table:
     18.6-1.pgdg26.04+2 500
        500 https://apt.postgresql.org/pub/repos/apt resolute-pgdg/main arm64 Packages
 *** 18.6-0ubuntu0.26.04.1 500
        500 https://snapshot.ubuntu.com/ubuntu/20261012T220000Z resolute-updates/main arm64 Packages
        500 https://snapshot.ubuntu.com/ubuntu/20261012T220000Z resolute-security/main arm64 Packages
        100 /var/lib/dpkg/status
     18.4-1.pgdg26.04+1 500
        500 https://apt.postgresql.org/pub/repos/apt resolute-pgdg/main arm64 Packages
     18.3-1.pgdg26.04+2 500
        500 https://apt.postgresql.org/pub/repos/apt resolute-pgdg/main arm64 Packages
     18.3-1 500
        500 https://snapshot.ubuntu.com/ubuntu/20261012T220000Z resolute/main arm64 Packages
```

The candidate has changed. The same `18.6` is available from two origins, and the project's build of it wins, because `18.6-1.pgdg26.04+2` sorts higher than `18.6-0ubuntu0.26.04.1` as a Debian version string. Adding this repository therefore schedules an upgrade of your working server, which is not what most people expect from adding a repository.

The whole version table reads more easily in one line per version.

```console runnable
$ apt-cache madison postgresql-18 | head -6
postgresql-18 | 18.6-1.pgdg26.04+2 | https://apt.postgresql.org/pub/repos/apt resolute-pgdg/main arm64 Packages
postgresql-18 | 18.6-0ubuntu0.26.04.1 | https://snapshot.ubuntu.com/ubuntu/20261012T220000Z resolute-updates/main arm64 Packages
postgresql-18 | 18.6-0ubuntu0.26.04.1 | https://snapshot.ubuntu.com/ubuntu/20261012T220000Z resolute-security/main arm64 Packages
postgresql-18 | 18.4-1.pgdg26.04+1 | https://apt.postgresql.org/pub/repos/apt resolute-pgdg/main arm64 Packages
postgresql-18 | 18.3-1.pgdg26.04+2 | https://apt.postgresql.org/pub/repos/apt resolute-pgdg/main arm64 Packages
postgresql-18 |     18.3-1 | https://snapshot.ubuntu.com/ubuntu/20261012T220000Z resolute/main arm64 Packages
```

The project keeps older point releases, so a specific one can be installed and pinned. The exact numbers here will have moved by the time you read this, because `18.6` becomes `18.7` every quarter; the shape is the lesson, not the digits.

What the repository really adds is the majors Ubuntu does not carry.

```console runnable
$ apt-cache policy postgresql-17 | sed -n '1,8p'
postgresql-17:
  Installed: (none)
  Candidate: 17.11-1.pgdg26.04+2
  Version table:
     17.11-1.pgdg26.04+2 500
        500 https://apt.postgresql.org/pub/repos/apt resolute-pgdg/main arm64 Packages
     17.10-1.pgdg26.04+1 500
        500 https://apt.postgresql.org/pub/repos/apt resolute-pgdg/main arm64 Packages
```

Postgres 17 does not exist in Ubuntu 26.04 at all, and now it does. Try it without doing it.

```console runnable
$ apt-get install -s postgresql-17 2>&1 | sed -n '1,8p'
NOTE: This is only a simulation!
      apt-get needs root privileges for real execution.
      Keep also in mind that locking is deactivated,
      so don't depend on the relevance to the real current situation!
Reading package lists...
Building dependency tree...
Reading state information...
Solving dependencies...
```

```console runnable
$ apt-get install -s postgresql-17 2>&1 | grep -E '^(Inst|Conf) postgresql'
Inst postgresql-client-17 (17.11-1.pgdg26.04+2 PostgreSQL for Debian/Ubuntu repository:resolute-pgdg [arm64])
Inst postgresql-17 (17.11-1.pgdg26.04+2 PostgreSQL for Debian/Ubuntu repository:resolute-pgdg [arm64])
Conf postgresql-client-17 (17.11-1.pgdg26.04+2 PostgreSQL for Debian/Ubuntu repository:resolute-pgdg [arm64])
Conf postgresql-17 (17.11-1.pgdg26.04+2 PostgreSQL for Debian/Ubuntu repository:resolute-pgdg [arm64])
```

The first four lines are `apt` telling you it is pretending, and the rest is what it would do: two packages from the PGDG repository, installed and then configured. Configuring `postgresql-17` would run the same `postinst` as before, and that `postinst` would create no cluster at all: `create_main_cluster` returns early if any cluster already exists and again if the version being configured is not the newest major installed, and both of those are true here. Installing an older major beside a working one gives you its programs in `/usr/lib/postgresql/17/bin` and nothing running, which is exactly what you want when the reason for installing it is an upgrade.

Upgrading, on the other hand, would replace what you have.

```console runnable
$ apt-get -s upgrade 2>&1 | grep -c '^Inst'
13
```

```console runnable
$ apt-get -s upgrade 2>&1 | grep '^Inst postgresql' | head -4
Inst postgresql-common [290ubuntu1] (293.pgdg26.04+1 PostgreSQL for Debian/Ubuntu repository:resolute-pgdg [all]) []
Inst postgresql-client-common [290ubuntu1] (293.pgdg26.04+1 PostgreSQL for Debian/Ubuntu repository:resolute-pgdg [all])
Inst postgresql-18-jit [18.6-0ubuntu0.26.04.1] (18.6-1.pgdg26.04+2 PostgreSQL for Debian/Ubuntu repository:resolute-pgdg [arm64]) []
Inst postgresql-pltcl-18 [18.6-0ubuntu0.26.04.1] (18.6-1.pgdg26.04+2 PostgreSQL for Debian/Ubuntu repository:resolute-pgdg [arm64]) []
```

Thirteen packages would change, and the Postgres ones would move from Ubuntu's builds to the project's. On a machine you care about that is a decision, not a side effect, which is what pinning is for.

```console runnable
$ printf 'Package: *\nPin: origin apt.postgresql.org\nPin-Priority: 100\n' | sudo tee /etc/apt/preferences.d/no-pgdg
Package: *
Pin: origin apt.postgresql.org
Pin-Priority: 100
```

```console runnable
$ apt-cache policy postgresql-18 | sed -n '1,8p'
postgresql-18:
  Installed: 18.6-0ubuntu0.26.04.1
  Candidate: 18.6-0ubuntu0.26.04.1
  Version table:
     18.6-1.pgdg26.04+2 100
        100 https://apt.postgresql.org/pub/repos/apt resolute-pgdg/main arm64 Packages
 *** 18.6-0ubuntu0.26.04.1 500
        500 https://snapshot.ubuntu.com/ubuntu/20261012T220000Z resolute-updates/main arm64 Packages
```

`Pin: origin apt.postgresql.org` matches every package from that host, and a priority of `100` is lower than the `500` an ordinary repository gets and lower than the `100` of what is installed in a way that matters: a priority at or below `100` means `apt` will never pick it over something already installed. The version is still there and still installable by name, but it is no longer the candidate, which is exactly the arrangement you want when you add the repository for one major and do not want it taking over the rest.

This lesson leaves the machine as it found it.

```console runnable
$ sudo rm /etc/apt/preferences.d/no-pgdg /etc/apt/sources.list.d/pgdg.sources
```

```console runnable
$ sudo apt-get update -qq ; apt-cache policy postgresql-18 | sed -n '1,4p'
postgresql-18:
  Installed: 18.6-0ubuntu0.26.04.1
  Candidate: 18.6-0ubuntu0.26.04.1
  Version table:
```

## MySQL

MySQL on the same machine is six packages.

```console runnable
$ dpkg -l | awk '/^ii/ && ($2 ~ /mysql/) {printf "%-24s %s\n", $2, $3}'
mysql-client             8.4.11-0ubuntu0.26.04.1
mysql-client-core        8.4.11-0ubuntu0.26.04.1
mysql-common             5.8+1.1.1ubuntu2
mysql-server             8.4.11-0ubuntu0.26.04.1
mysql-server-core        8.4.11-0ubuntu0.26.04.1
python3-pymysql          1.1.1-2ubuntu1
```

```console runnable
$ for p in mysql-server mysql-server-core mysql-client mysql-client-core mysql-common; do printf '%-20s %5s files\n' "$p" "$(dpkg -L $p | wc -l)"; done
mysql-server            52 files
mysql-server-core      149 files
mysql-client            21 files
mysql-client-core       29 files
mysql-common            21 files
```

The split is the same idea with different names: a server, a server core, a client, a client core, and a common package for the files both sides read. `mysql-common` at version `5.8+1.1.1ubuntu2` is the odd one out, because it is shared with MariaDB and versioned on its own timeline.

The programs are not in a versioned directory.

```console runnable
$ dpkg -L mysql-server-core | grep -E '^/usr/sbin|^/usr/bin' | paste -sd' ' -
/usr/bin /usr/bin/ibd2sdi /usr/bin/innochecksum /usr/bin/my_print_defaults /usr/bin/myisam_ftdump /usr/bin/myisamchk /usr/bin/myisamlog /usr/bin/myisampack /usr/bin/mysql_migrate_keyring /usr/bin/mysql_secure_installation /usr/bin/mysql_tzinfo_to_sql /usr/bin/mysqlbinlog /usr/bin/mysqld_multi /usr/bin/mysqld_safe /usr/bin/mysqldumpslow /usr/bin/perror /usr/sbin /usr/sbin/mysqld
```

`mysqld` is in `/usr/sbin` and the tools are in `/usr/bin`, with no version in any path, which is the straightforward layout until you want two majors on one machine, and then you are building from source or using containers.

The configuration is the real difference.

```console runnable
$ wc -l < /var/lib/dpkg/info/mysql-server.conffiles
9
```

```console runnable
$ head -8 /var/lib/dpkg/info/mysql-server.conffiles
/etc/apparmor.d/usr.sbin.mysqld
/etc/logcheck/ignore.d.paranoid/mysql-server
/etc/logcheck/ignore.d.server/mysql-server
/etc/logcheck/ignore.d.workstation/mysql-server
/etc/logrotate.d/mysql-server
/etc/mysql/debian-start
/etc/mysql/mysql.cnf
/etc/mysql/mysql.conf.d/mysql.cnf
```

Nine conffiles, which means MySQL's packaging ships configuration as configuration. `dpkg` tracks every one of them, so an upgrade that wants to change a file you edited will stop and ask. Postgres shipped none and generated them instead, so an upgrade never has that conversation, and the generated file is yours to keep.

```console runnable
$ ls /etc/mysql /etc/mysql/mysql.conf.d
/etc/mysql:
conf.d
debian-start
debian.cnf
my.cnf
my.cnf.fallback
mysql.cnf
mysql.conf.d

/etc/mysql/mysql.conf.d:
mysql.cnf
mysqld.cnf
```

```console runnable
$ grep -v '^#' /etc/mysql/mysql.conf.d/mysqld.cnf | grep . | head -8
[mysqld]
user		= mysql
bind-address		= 127.0.0.1
mysqlx-bind-address	= 127.0.0.1
key_buffer_size		= 16M
myisam-recover-options  = BACKUP
log_error = /var/log/mysql/error.log
max_binlog_size   = 100M
```

`/etc/mysql/my.cnf` is a symlink into `/etc/alternatives` so that MariaDB can take the same path, `mysql.conf.d` holds the server's own settings, and `conf.d` is where you are expected to put yours. The live lines in `mysqld.cnf` are the whole configuration this server runs with, which is a dozen lines rather than seven hundred.

```console runnable
$ ls -ld /var/lib/mysql
drwx------ 9 mysql mysql 4096 Oct 28 10:28 /var/lib/mysql
```

```console runnable
$ mysqld --version
/usr/sbin/mysqld  Ver 8.4.11-0ubuntu0.26.04.1 for Linux on aarch64 ((Ubuntu))
```

The data directory is `700` and owned by `mysql`, the same arrangement as Postgres, and the version string carries the Ubuntu revision in the same way.

## SQLite

SQLite is two packages.

```console runnable
$ dpkg -l | awk '/^ii/ && ($2 ~ /sqlite/) {printf "%-24s %s\n", $2, $3}'
libsqlite3-0:arm64       3.46.1-9ubuntu0.3
sqlite3                  3.46.1-9ubuntu0.3
```

```console runnable
$ dpkg -L sqlite3 | grep -v '^/usr/share'
/.
/usr
/usr/bin
/usr/bin/sqlite3
```

```console runnable
$ dpkg -L libsqlite3-0 | grep -v '^/usr/share'
/.
/usr
/usr/lib
/usr/lib/aarch64-linux-gnu
/usr/lib/aarch64-linux-gnu/libsqlite3.so.0.8.6
/usr/lib/aarch64-linux-gnu/libsqlite3.so.0
```

One binary and one shared library, plus the soname symlink that lets a program link against it. There is no server package because there is no server, no configuration package because there is no configuration, and no cluster was created when it was installed because there is nothing to create: a SQLite database is a file you make by opening it.

```console runnable
$ dpkg-query -W -f '${Package} ${Installed-Size} ${Depends}\n' sqlite3 libsqlite3-0
libsqlite3-0 1852 libc6 (>= 2.38)
sqlite3 637 libc6 (>= 2.38), libreadline8t64 (>= 6.0), libsqlite3-0 (= 3.46.1-9ubuntu0.3), zlib1g (>= 1:1.2.0)
```

```console runnable
$ readlink -f /usr/lib/aarch64-linux-gnu/libsqlite3.so.0
/usr/lib/aarch64-linux-gnu/libsqlite3.so.0.8.6
```

```console runnable
$ sqlite3 --version
3.46.1 2024-08-13 09:16:08 c9c2ab54ba1f5f46360f1b4f35d849cd3f080e6fc2b6c60e91b16c63f69aalt1 (64-bit)
```

Six hundred kilobytes for the shell and under two megabytes for the library, against forty eight megabytes of Postgres server and client. The shell depends on readline for its line editing and on the library for everything else, and the library depends on nothing but libc. That single file is the reason SQLite is inside your phone, your browser and most of the programs on this machine, and why the question of how it was installed almost never comes up.

## Two last readings

The client and the server report their versions separately, and on a packaged machine they usually agree.

```console runnable
$ psql --version
psql (PostgreSQL) 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1)
```

```console runnable
$ psql -tAqc "select version()"
PostgreSQL 18.6 (Ubuntu 18.6-0ubuntu0.26.04.1) on aarch64-unknown-linux-gnu, compiled by gcc (Ubuntu 15.2.0-16ubuntu1) 15.2.0, 64-bit
```

The server's version string carries the compiler that built it, which is the one thing in this lesson you cannot get from the packaging: it was recorded when the binary was made. A mismatch between `psql --version` and `select version()` is normal when you connect to a remote server, and worth noticing when you did not mean to.

Finally, the check that says whether the packaging is in a consistent state.

```console runnable
$ dpkg --audit ; echo "audit exit $?"
audit exit 0
```

No output and an exit code of zero means no package is half installed, half configured or missing files. It is the first thing to run when something about an installation makes no sense, and the last thing in this lesson.

## What to remember

The Debian and Ubuntu packaging puts the programs in `/usr/lib/postgresql/18/bin` so that several majors can live on one machine, which is why the server programs are not on your PATH.

Every client program in `/usr/bin` is a symlink to `pg_wrapper`, a Perl script that picks a cluster from `PGCLUSTER`, `~/.postgresqlrc` or `/etc/postgresql-common/user_clusters` before it execs the real one.

An error that names `PGCLUSTER` or a cluster is a message from the packaging, not from Postgres.

The server package ships no file under `/etc` and no conffiles at all; the configuration in `/etc/postgresql/18/main` was generated by `pg_createcluster`, which the `postinst` ran during installation.

`/etc/postgresql-common/createcluster.conf` is read only when a cluster is created, and its commented defaults are why a cluster exists, why it starts at boot and where its data went.

`pg_createcluster` copies `postgresql.conf.sample` and edits values in place, so your configuration file is the same seven hundred and forty one lines as the sample.

`data_directory` in that file is what lets configuration live in `/etc` and data live in `/var/lib`, and it is the line that does not exist in a source build.

The four trees are code in `/usr/lib/postgresql/18`, read only data in `/usr/share/postgresql/18`, the cluster in `/var/lib/postgresql/18/main` at mode 700, and the configuration in `/etc/postgresql/18/main`.

The contrib modules are inside the server package on this layout, which is why sixty extensions are available with nothing extra installed, while JIT and each procedural language are separate packages.

The project's own apt repository is one `deb822` stanza away, its signing key already ships with `postgresql-client-common`, and the suite name is the distribution codename with `-pgdg` appended.

Adding that repository changes the candidate for packages you already have, because its version strings sort higher, so pin it to a priority of 100 if you added it for one major only.

`apt-get install -s` and `apt-get -s upgrade` answer what would happen without doing it, and on a server that is the difference between a decision and an accident.

MySQL ships its configuration as nine conffiles, so `dpkg` asks before replacing a file you edited; Postgres generates its configuration instead, so nobody ever asks.

SQLite is one binary and one library with no server, no configuration and nothing created at install time.

`dpkg --audit` with no output is the proof that nothing is half installed, and it is the first thing to run when an installation makes no sense.

```quiz
id: ip-q1
question: Why is there no postgresql.conf anywhere in the postgresql-18 package?
options:
  - text: Because the configuration is generated per cluster by pg_createcluster, which the package's postinst runs at install time.
    correct: true
  - text: Because Postgres reads its settings from the catalogs and only writes a file when you use ALTER SYSTEM.
    why: The server needs a configuration file to start, and alter system writes postgresql.auto.conf beside the data, not the main file in /etc.
  - text: Because the file is in the postgresql-common package instead, which is shared between majors.
    why: Nothing in postgresql-common ships a cluster configuration either. The sample is in /usr/share/postgresql/18 and the real file is generated.
  - text: Because Ubuntu removed it to avoid a conffile prompt, and upstream does ship one.
    why: Upstream ships no configuration file either; initdb generates it. The difference is only that the packaging runs initdb for you through pg_createcluster.
explain: A cluster's configuration belongs to a cluster, not to a package, which is why the package ships a sample and a program that turns it into a real file for each cluster it creates.
```

```quiz
id: ip-q2
question: What is /usr/bin/psql on this machine?
options:
  - text: A symbolic link to pg_wrapper, a Perl script that chooses a cluster and then execs the versioned psql.
    correct: true
  - text: The real psql binary, installed there by postgresql-client-18.
    why: The real binary is /usr/lib/postgresql/18/bin/psql and belongs to postgresql-client-18. The path in /usr/bin belongs to postgresql-client-common.
  - text: A shell script that sets PGHOST and PGPORT and then runs the binary.
    why: It is a symlink, and the script it points at is Perl. It does read PGCLUSTER, but it does not set the connection variables for you.
  - text: A hard link to the versioned binary, so both paths are the same file.
    why: ls -l shows an arrow, so it is a symbolic link, and what it points at is not the psql binary at all.
explain: Knowing the wrapper is there explains both how one psql serves several majors and why some error messages mention clusters, which Postgres itself knows nothing about.
```

```quiz
id: ip-q3
question: A colleague on a plain Ubuntu server types initdb and gets command not found. What is wrong?
options:
  - text: Nothing is wrong. The server programs live in /usr/lib/postgresql/18/bin, which the packaging deliberately keeps off PATH.
    correct: true
  - text: The postgresql-18 package is not installed, only the client.
    why: Possible but not the usual answer. Even with the server installed, initdb is not on PATH on this layout, which is why this lesson is careful to say that the links in /usr/local/bin here were made by the sandbox.
  - text: initdb must be run as the postgres user, and the shell hides it from other users.
    why: It does need to run as the right user to create a cluster, but a missing program is a PATH question, not a permissions one.
  - text: initdb was replaced by pg_createcluster and no longer exists.
    why: pg_createcluster calls initdb. The program is still there, at its versioned path.
explain: Versioned binary directories are how several majors coexist, and the price is that the server programs need a full path, or a wrapper such as pg_ctlcluster that knows the paths for you.
```

```quiz
id: ip-q4
question: The postgresql metapackage says Provides postgresql-contrib (= 18). What does that accomplish?
options:
  - text: An old recipe that installs postgresql-contrib still resolves, because the contrib modules are now inside the server package.
    correct: true
  - text: It installs the contrib modules as a dependency when the metapackage is installed.
    why: Provides does not install anything. The contrib modules arrive because they are files inside postgresql-18.
  - text: It makes the contrib extensions available in the database without a create extension statement.
    why: Packaging cannot do that. Each extension still has to be created in each database that wants it.
  - text: It marks the package as conflicting with any separate postgresql-contrib package.
    why: That would be Conflicts. Provides declares that this package satisfies the name.
explain: Provides is how packaging keeps old instructions working after a reorganisation, and it is worth recognising before you conclude that a package you remember has disappeared.
```

```quiz
id: ip-q5
question: Adding apt.postgresql.org changed the candidate for postgresql-18 from Ubuntu's build to the project's. Why?
options:
  - text: Because both repositories have the same priority, so apt picks the higher version string, and 18.6-1.pgdg26.04+2 sorts above 18.6-0ubuntu0.26.04.1.
    correct: true
  - text: Because a repository added later takes precedence over the ones already configured.
    why: Order in sources.list.d decides nothing. Priority decides, and on a tie the version string does.
  - text: Because the project's repository is signed by a key that apt trusts more than the distribution's.
    why: A key decides whether a repository is usable at all, not which version wins.
  - text: Because the upstream version is newer, 18.6-1 against 18.6-0.
    why: Both are upstream 18.6. The part that differs is the packaging revision after the hyphen, which is what sorts higher.
explain: Adding a repository for one major silently schedules an upgrade of everything else it carries, which is why the pin in this lesson exists.
```

```quiz
id: ip-q6
question: What does a pin priority of 100 for an origin do?
options:
  - text: Its versions stay installable by name but are never chosen over something already installed, so they stop being the candidate.
    correct: true
  - text: It removes the repository from consideration entirely, like deleting the sources file.
    why: The versions are still listed and still installable by an explicit request. A pin of minus one would refuse them outright.
  - text: It makes those packages five times less likely to be chosen than the default 500.
    why: Priorities are thresholds, not weights. The boundary at 100 is what matters here.
  - text: It only affects new installs, not upgrades of packages already present.
    why: It is exactly upgrades of packages already present that it prevents, since the installed version also carries 100.
explain: Priority at or below 100 is the setting that lets you add a repository for one package without handing it the whole machine.
```

```quiz
id: ip-q7
question: Which of these actually created the cluster you have been connecting to all course?
options:
  - text: pg_createcluster, run by the postgresql-18 postinst through configure_version during apt-get install.
    correct: true
  - text: initdb, run by hand by whoever built the sandbox.
    why: initdb did run, but pg_createcluster ran it, chose its options and wrote the configuration into /etc afterwards.
  - text: The postgresql metapackage, whose postinst creates a cluster for the major it points at.
    why: The metapackage ships seven documentation files and has no logic. The server package's maintainer script does the work.
  - text: The first connection to the server, which created the cluster on demand.
    why: Nothing in Postgres creates a cluster on demand. A server will not start without one.
explain: Reading the maintainer script is how you find out that a running cluster is a packaging decision, and createcluster.conf is where you change that decision before the next install.
```

```quiz
id: ip-q8
question: Why is the cluster's postgresql.conf the same number of lines as postgresql.conf.sample?
options:
  - text: Because pg_createcluster copies the sample and edits values in place rather than writing only the settings it wants.
    correct: true
  - text: Because the sample is a symlink to the cluster's file, so they are one file.
    why: They are separate files in separate trees, one in /usr/share and one in /etc, and only one of them belongs to a package.
  - text: Because the server rewrites the file at startup from its own defaults.
    why: The server never writes postgresql.conf. It writes postgresql.auto.conf, and only when alter system is used.
  - text: Because both files are generated by initdb from postgres.bki.
    why: initdb does write a postgresql.conf into the data directory on a source build, but the packaged layout's file in /etc comes from pg_createcluster editing the sample.
explain: It explains both why your configuration file is thirty two kilobytes of comments and why the handful of lines that were changed are worth grepping for rather than reading past.
```

```quiz
id: ip-q9
question: MySQL ships nine conffiles and the Postgres server package ships none. What practical difference does that make?
options:
  - text: An upgrade that wants to change a MySQL file you edited stops and asks you what to do, while nothing ever asks about a Postgres cluster's configuration.
    correct: true
  - text: MySQL's configuration can be edited and Postgres's cannot, since it is generated.
    why: The generated file is an ordinary file and yours to edit. The difference is who takes responsibility for it at upgrade time.
  - text: Postgres configuration is lost on upgrade, which is why alter system exists.
    why: Nothing removes it. A generated file is not tracked by dpkg, so an upgrade leaves it entirely alone.
  - text: MySQL's conffiles are read only, so changes have to go in conf.d instead.
    why: They are writable. The conf.d directory is a convention for keeping your settings separate, not a consequence of the conffile mechanism.
explain: The conffile mechanism is a conversation between you and dpkg about files a package owns, and Postgres's packaging opted out of that conversation by generating its configuration instead of shipping it.
```

```task
id: ip-own
title: "Who owns what"
goal: |
  Read the installation off the machine. Write four files.

  1. `bins.txt` -- one line with three words, the package that owns `/usr/lib/postgresql/18/bin/postgres`, the package that owns `/usr/lib/postgresql/18/bin/psql`, and the number of programs in that directory.
  2. `path.txt` -- one line with two words, `yes` or `no` for whether `/usr/bin/psql` is a symbolic link, then the base name of whatever it points at.
  3. `etc.txt` -- one line with two numbers, how many paths `postgresql-18` ships under `/etc`, and how many lines its conffiles list has, counting a missing list as zero.
  4. `conf.txt` -- three lines, the values of `data_directory`, `hba_file` and `external_pid_file` from the cluster's configuration, each one bare with no setting name, no quotes and no comment.
folder: /home/learner/lab/ip-lab/own
setup: |
  mkdir -p /home/learner/lab/ip-lab/own
  rm -f /home/learner/lab/ip-lab/own/bins.txt /home/learner/lab/ip-lab/own/path.txt /home/learner/lab/ip-lab/own/etc.txt /home/learner/lab/ip-lab/own/conf.txt
hints:
  - 'dpkg -S takes a path and prints the package and the path, so cut on the colon.'
  - 'readlink prints what a link points at, and basename takes the last component.'
  - 'A package with no configuration files has no conffiles file at all, so test for it before counting lines.'
  - 'pg_conftool takes a version, a cluster and show, and its -s option prints the value alone.'
checks:
  - name: the server and the client package
    run: cd /home/learner/lab/ip-lab/own && test -s bins.txt && cat bins.txt
    expect: |
      postgresql-18 postgresql-client-18 38
  - name: and what you actually type
    run: cd /home/learner/lab/ip-lab/own && test -s path.txt && cat path.txt
    expect: |
      yes pg_wrapper
  - name: nothing under etc belongs to the package
    run: cd /home/learner/lab/ip-lab/own && test -s etc.txt && cat etc.txt
    expect: |
      0 0
  - name: the three paths that hold the layout together
    run: cd /home/learner/lab/ip-lab/own && test -s conf.txt && cat conf.txt
    expect: |
      /var/lib/postgresql/18/main
      /etc/postgresql/18/main/pg_hba.conf
      /var/run/postgresql/18-main.pid
solution: |
  cd /home/learner/lab/ip-lab/own
  rm -f bins.txt path.txt etc.txt conf.txt
  echo "$(dpkg -S /usr/lib/postgresql/18/bin/postgres | cut -d: -f1) $(dpkg -S /usr/lib/postgresql/18/bin/psql | cut -d: -f1) $(ls /usr/lib/postgresql/18/bin | wc -l)" > bins.txt
  echo "$(test -L /usr/bin/psql && echo yes || echo no) $(basename "$(readlink /usr/bin/psql)")" > path.txt
  echo "$(dpkg -L postgresql-18 | grep -c '^/etc') $(test -f /var/lib/dpkg/info/postgresql-18.conffiles && wc -l < /var/lib/dpkg/info/postgresql-18.conffiles || echo 0)" > etc.txt
  pg_conftool 18 main show -s data_directory > conf.txt
  pg_conftool 18 main show -s hba_file >> conf.txt
  pg_conftool 18 main show -s external_pid_file >> conf.txt
```

```task
id: ip-cluster
title: "The cluster the package made"
goal: |
  Describe the cluster that exists because somebody installed a package. Write four files.

  1. `cluster.txt` -- one line with four words from the cluster listing, the version, the cluster name, the port and the status.
  2. `modes.txt` -- three lines of two words each, the octal mode and the owning user of the data directory, then of `pg_hba.conf`, then of `postgresql.conf`.
  3. `defaults.txt` -- one line with two numbers, how many lines of `/etc/postgresql-common/createcluster.conf` are comments and how many are neither comments nor blank.
  4. `start.txt` -- one word, the only live line in the cluster's `start.conf`.
folder: /home/learner/lab/ip-lab/cluster
setup: |
  mkdir -p /home/learner/lab/ip-lab/cluster
  rm -f /home/learner/lab/ip-lab/cluster/cluster.txt /home/learner/lab/ip-lab/cluster/modes.txt /home/learner/lab/ip-lab/cluster/defaults.txt /home/learner/lab/ip-lab/cluster/start.txt
hints:
  - 'The cluster listing has a header line, so take the second one.'
  - 'stat with a format of two fields prints exactly what this asks for, in the order the files are given.'
  - 'A line that is neither a comment nor blank is what grep -v of the comments and grep -c of anything counts.'
checks:
  - name: one cluster, listening, running
    run: cd /home/learner/lab/ip-lab/cluster && test -s cluster.txt && cat cluster.txt
    expect: |
      18 main 5432 online
  - name: who owns the three that matter
    run: cd /home/learner/lab/ip-lab/cluster && test -s modes.txt && cat modes.txt
    expect: |
      700 postgres
      640 postgres
      644 postgres
  - name: the defaults are all comments
    run: cd /home/learner/lab/ip-lab/cluster && test -s defaults.txt && cat defaults.txt
    expect: |
      24 6
  - name: and it starts by itself
    run: cd /home/learner/lab/ip-lab/cluster && test -s start.txt && cat start.txt
    expect: |
      auto
solution: |
  cd /home/learner/lab/ip-lab/cluster
  rm -f cluster.txt modes.txt defaults.txt start.txt
  pg_lsclusters | awk 'NR == 2 {print $1, $2, $3, $4}' > cluster.txt
  stat -c '%a %U' /var/lib/postgresql/18/main /etc/postgresql/18/main/pg_hba.conf /etc/postgresql/18/main/postgresql.conf > modes.txt
  echo "$(grep -c '^#' /etc/postgresql-common/createcluster.conf) $(grep -v '^#' /etc/postgresql-common/createcluster.conf | grep -c .)" > defaults.txt
  grep -v '^#' /etc/postgresql/18/main/start.conf | grep . > start.txt
```

```task
id: ip-apt
title: "What apt would do"
goal: |
  Ask the package manager what it would do, without letting it do anything. The machine has only the distribution's repositories configured. Write four files.

  1. `policy.txt` -- one line with two fields, `yes` or `no` for whether the installed version of `postgresql-18` is also the candidate, then how many distinct versions of it are offered.
  2. `sim.txt` -- one line with two numbers, how many packages a simulated `install` of `postgresql-18` would fetch, then how many a simulated reinstall of it would fetch.
  3. `key.txt` -- one line with two words, the package that ships the signing key for the project's own apt repository, and the base name of the sources file the shipped helper script writes.
  4. `audit.txt` -- one line with two fields, `none` if `dpkg --audit` printed nothing and `some` if it printed anything, then its exit code.
folder: /home/learner/lab/ip-lab/apt
setup: |
  mkdir -p /home/learner/lab/ip-lab/apt
  rm -f /home/learner/lab/ip-lab/apt/policy.txt /home/learner/lab/ip-lab/apt/sim.txt /home/learner/lab/ip-lab/apt/key.txt /home/learner/lab/ip-lab/apt/audit.txt
  sudo rm -f /etc/apt/sources.list.d/pgdg.sources /etc/apt/preferences.d/no-pgdg
  sudo apt-get update -qq > /dev/null 2>&1
hints:
  - 'apt-cache policy prints Installed and Candidate on their own lines, and apt-cache madison prints one line per version with the version in the middle field.'
  - 'A simulated install counts the lines that begin with Inst, and the option that makes apt fetch something it already has is --reinstall.'
  - 'The key and the helper script are in one directory under /usr/share/postgresql-common, and the script sets the file name it writes in a variable near the top.'
  - 'An empty output has a byte count of zero, which is easier to test than a string, and the exit code wants a variable of its own so that the test does not overwrite it.'
checks:
  - name: nothing to upgrade, two versions offered
    run: cd /home/learner/lab/ip-lab/apt && test -s policy.txt && cat policy.txt
    expect: |
      yes 2
  - name: a simulation fetches nothing until you ask again
    run: cd /home/learner/lab/ip-lab/apt && test -s sim.txt && cat sim.txt
    expect: |
      0 1
  - name: the repository you have not added yet
    run: cd /home/learner/lab/ip-lab/apt && test -s key.txt && cat key.txt
    expect: |
      postgresql-client-common pgdg.sources
  - name: and the packaging is consistent
    run: cd /home/learner/lab/ip-lab/apt && test -s audit.txt && cat audit.txt
    expect: |
      none 0
solution: |
  cd /home/learner/lab/ip-lab/apt
  rm -f policy.txt sim.txt key.txt audit.txt audit.out
  echo "$(apt-cache policy postgresql-18 | awk '/Installed:/ {i = $2} /Candidate:/ {c = $2} END {print (i == c) ? "yes" : "no"}') $(apt-cache madison postgresql-18 | awk '{print $3}' | sort -u | wc -l)" > policy.txt
  echo "$(apt-get install -s postgresql-18 2>/dev/null | grep -c '^Inst') $(apt-get install -s --reinstall postgresql-18 2>/dev/null | grep -c '^Inst')" > sim.txt
  echo "$(dpkg -S /usr/share/postgresql-common/pgdg/apt.postgresql.org.asc | cut -d: -f1) $(basename "$(grep '^SOURCESLIST=' /usr/share/postgresql-common/pgdg/apt.postgresql.org.sh | cut -d'"' -f2)")" > key.txt
  dpkg --audit > audit.out 2>&1
  RC=$?
  echo "$(test -s audit.out && echo some || echo none) $RC" > audit.txt
```
