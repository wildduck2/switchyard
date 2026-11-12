---
id: postgres-in-docker
title: "Postgres in a container"
summary: "The official image, the entrypoint that initialises a cluster on first start, volumes and where the data really lives, init scripts, settings on the command line and in a mounted file, signals, a compose file with a healthcheck, and the same job with the MySQL image."
minutes: 60
objectives:
  - "Read an image's entrypoint, command, volume and stop signal, and say what the container will do before you run it."
  - "Keep a cluster's data in a named volume, and explain what the second start skips and why."
  - "Initialise a database with scripts in /docker-entrypoint-initdb.d, and say when they do not run."
  - "Set server parameters three ways in a container, and read back where each value came from."
  - "Stop a container without losing a transaction, and say why the image asks for SIGINT."
---

Everything in this module so far has been a cluster on the machine in front of us, started by `pg_ctl` or by the packaging. A great deal of Postgres is not run that way any more. It is run from an image, started by a container runtime, with its data in a volume and its settings on a command line, and the person who starts it has never run `initdb` in their life.

That arrangement is not a different Postgres. It is the same binaries with a shell script in front of them, and the whole of the difference is in that script: what it does on an empty data directory, what it refuses to do, what it skips on the second start, and which of the things you know how to do by hand it has an environment variable for.

This lesson reads the script's behaviour off a running container rather than describing it. The cluster lives in `/home/learner/lab/pd-lab`, the images are the official `postgres:18` and `mysql:8.4`, and the engine is the one on this machine. Authentication rules get their own treatment in [[client-authentication]]; what to put in a configuration file belongs to [[configuration]]; getting the data out again is [[backup-and-restore]]. Here the question is what the image does with it.

```console runnable
$ cd /home/learner/lab/pd-lab
```

```console runnable
$ docker --version
Docker version 29.8.1, build 4a63305
```

## What is in the image before you run it

An image carries its own instructions. Four fields decide what `docker run` will do with no arguments at all, and all four are readable without starting anything.

```console runnable
$ docker pull -q postgres:18
docker.io/library/postgres:18
```

The pull prints the name it resolved rather than a wall of progress, because the image is already here. The three fields that matter most come next.

```console runnable
$ docker image inspect postgres:18 --format '{{len .RootFS.Layers}} layers, {{.Os}}/{{.Architecture}}, stop signal {{.Config.StopSignal}}'
13 layers, linux/arm64, stop signal SIGINT
```

Thirteen layers, built for this machine's architecture, and a stop signal that is not the default. `SIGTERM` is what a container gets when nobody says otherwise; this image asks for `SIGINT` instead, and the reason is the whole of a later section.

```console runnable
$ docker image inspect postgres:18 --format 'entrypoint {{json .Config.Entrypoint}} cmd {{json .Config.Cmd}}'
entrypoint ["docker-entrypoint.sh"] cmd ["postgres"]
```

The entrypoint is a script, and the command is the server. Together they are the container's `argv`: `docker-entrypoint.sh postgres`. Anything you put after the image name on the command line replaces `postgres` and is handed to the script, which is why `docker run ... postgres:18 -c work_mem=8MB` works and why `docker run ... postgres:18 psql` also works.

```console runnable
$ docker image inspect postgres:18 --format 'volumes {{json .Config.Volumes}} ports {{json .Config.ExposedPorts}} user "{{.Config.User}}"'
volumes {"/var/lib/postgresql":{}} ports {"5432/tcp":{}} user ""
```

One volume, one port, and no user. The empty user is worth noticing: the container starts as root, and the script drops to the `postgres` account itself. The volume is the line that decides where your data goes if you say nothing, and the path is the parent directory rather than the data directory.

```console runnable
$ docker image inspect postgres:18 --format '{{range .Config.Env}}{{println .}}{{end}}' | grep -E 'PG|LANG|GOSU'
GOSU_VERSION=1.19
LANG=en_US.utf8
PG_MAJOR=18
PG_VERSION=18.6-1.pgdg13+2
PGDATA=/var/lib/postgresql/18/docker
```

Five environment variables are baked in. `PG_VERSION` is the Debian package version, `LANG` is what `initdb` will pick a default locale from, and `PGDATA` is the one to read twice: the data directory is not `/var/lib/postgresql` but a subdirectory named for the major version, with `docker` as the cluster name. That is new in 18 and it is the cause of the most common upgrade failure with these images, which we will produce on purpose further down.

```console runnable
$ docker image ls postgres --format '{{.Repository}}:{{.Tag}} {{.Size}}'
postgres:18 672MB
```

```console runnable
$ docker run --rm postgres:18 ls /usr/local/bin
docker-enforce-initdb.sh
docker-ensure-initdb.sh
docker-entrypoint.sh
gosu
```

Four files in `/usr/local/bin` and the first three are shell. `gosu` is the small program that drops privileges without the baggage of `su`. The entrypoint is the one that does the work.

```console runnable
$ docker run --rm postgres:18 sh -c "grep -c . /usr/local/bin/docker-entrypoint.sh"
339
```

```console runnable
$ docker run --rm postgres:18 sh -c "grep -cE '^[a-z_]+\(\)' /usr/local/bin/docker-entrypoint.sh"
15
```

Three hundred and thirty nine lines, fifteen functions. That is the whole of what stands between a `docker run` and a running cluster, and reading it is an hour well spent. The sections below are what it does, in the order it does them.

## The first thing it does is refuse

```console runnable
$ docker run --rm --name pd1 postgres:18 2>&1 | head -3
Error: Database is uninitialized and superuser password is not specified.
       You must specify POSTGRES_PASSWORD to a non-empty value for the
       superuser. For example, "-e POSTGRES_PASSWORD=password" on "docker run".
```

```console runnable
$ docker run --rm --name pd1 postgres:18 > /dev/null 2>&1; echo "exit $?"
exit 1
```

An empty data directory and no password is the one combination the script will not accept. It exits 1 before `initdb` runs, which means an empty volume and no cluster, and the message says both of the ways out: a password, or an environment variable that says you want no password at all.

That refusal only applies to initialisation. A container pointed at a data directory that already exists never asks.

## The first run

```console runnable
$ docker run -d --name pd1 -e POSTGRES_PASSWORD=labpass postgres:18 > /dev/null && echo started
started
```

```console runnable
$ until docker exec pd1 pg_isready -U postgres -h 127.0.0.1 -q > /dev/null 2>&1; do sleep 0.3; done; echo ready
ready
```

The `-d` runs it in the background and prints an id, which we throw away. The wait loop is the honest way to know the server is up: `pg_isready` against the TCP address returns zero only once the real server is listening, and the two second pause people write instead is a bet on the machine being as fast as it was yesterday.

```console runnable
$ docker logs pd1 2>&1 | wc -l
54
```

Fifty four lines of log, and they are two different programs talking. The first part is `initdb`.

```console runnable
$ docker logs pd1 2>&1 | sed -n '1,6p'
The files belonging to this database system will be owned by user "postgres".
This user must also own the server process.

The database cluster will be initialized with locale "en_US.utf8".
The default database encoding has accordingly been set to "UTF8".
The default text search configuration will be set to "english".
```

That is the same output `initdb` prints when you run it yourself, because it is `initdb`. The locale comes from `LANG` in the image, the encoding follows the locale, and the text search configuration follows the encoding, all of which [[localization]] goes into.

```console runnable
$ docker logs pd1 2>&1 | grep -E 'initdb:|/docker-entrypoint-initdb.d|init process|ready to accept|listening on' | sed -E 's/[0-9]{4}-[0-9-]+ [0-9:.]+ UTC \[[0-9]+\] //'
initdb: warning: enabling "trust" authentication for local connections
initdb: hint: You can change this by editing pg_hba.conf or using the option -A, or --auth-local and --auth-host, the next time you run initdb.
LOG:  listening on Unix socket "/var/run/postgresql/.s.PGSQL.5432"
LOG:  database system is ready to accept connections
/usr/local/bin/docker-entrypoint.sh: ignoring /docker-entrypoint-initdb.d/*
PostgreSQL init process complete; ready for start up.
LOG:  listening on IPv4 address "0.0.0.0", port 5432
LOG:  listening on IPv6 address "::", port 5432
LOG:  listening on Unix socket "/var/run/postgresql/.s.PGSQL.5432"
LOG:  database system is ready to accept connections
```

Read that list in order. The first two lines are `initdb` finishing. The two after them are a server you will never connect to: the script starts a temporary one, on the socket only, to run anything left in `/docker-entrypoint-initdb.d`, which here is nothing, hence the line about ignoring the lot. The last four lines are the real server, listening on both addresses and the socket. A password set through `POSTGRES_PASSWORD` is applied by that temporary server rather than by `initdb`, which is why the `initdb` warning about trust authentication is not the last word on the subject.

```console runnable
$ docker exec pd1 psql -U postgres -tAc "select version()"
PostgreSQL 18.6 (Debian 18.6-1.pgdg13+2) on aarch64-unknown-linux-gnu, compiled by gcc (Debian 14.2.0-19) 14.2.0, 64-bit
```

```console runnable
$ docker exec pd1 psql -U postgres -tAc "select current_setting('data_directory'), count(*) from pg_settings"
/var/lib/postgresql/18/docker|399
```

A perfectly ordinary 18.6, the same count of settings as the cluster we have been using all module, and a data directory in the place `PGDATA` said it would be.

## Where the data actually is

```console runnable
$ docker inspect pd1 --format '{{range .Mounts}}{{.Type}} at {{.Destination}}{{end}}'
volume at /var/lib/postgresql
```

The image declared a volume at `/var/lib/postgresql`, and since nobody said otherwise the engine made one up: an anonymous volume with a hexadecimal name, mounted there. The data is not in the container's writable layer, which is the thing the volume declaration exists to guarantee.

```console runnable
$ docker exec pd1 sh -c "ls /var/lib/postgresql; ls /var/lib/postgresql/18; stat -c '%U %a %n' /var/lib/postgresql/18/docker"
18
docker
postgres 700 /var/lib/postgresql/18/docker
```

Inside the volume there is one directory per major version and one directory per cluster inside that. Mode 700 and owned by `postgres`, exactly as `initdb` would leave it anywhere else, because that is what it is.

```console runnable
$ docker exec pd1 ps -eo user,args | sort | head -6
USER     COMMAND
postgres postgres
postgres postgres: autovacuum launcher 
postgres postgres: background writer 
postgres postgres: checkpointer 
postgres postgres: io worker 0
```

The server runs as `postgres` even though the container started as root. The script did that with `gosu`, and the list is the same set of processes as on any other cluster. The script also replaces itself with the server rather than waiting for it, so the postmaster is the container's process 1, which is what makes the signals section below work the way it does.

```console runnable
$ docker exec pd1 grep -vE '^#|^$' /var/lib/postgresql/18/docker/pg_hba.conf
local   all             all                                     trust
host    all             all             127.0.0.1/32            trust
host    all             all             ::1/128                 trust
local   replication     all                                     trust
host    replication     all             127.0.0.1/32            trust
host    replication     all             ::1/128                 trust
host all all all scram-sha-256
```

Six lines of that file are what `initdb` wrote: local and loopback connections trusted. The seventh is the script's, appended after `initdb` finished, and it is what makes the container usable: any address, any database, any role, password required. If the container had been started with the trust variable instead, this line would read `trust` and we will see that too.

```console runnable
$ docker rm -f pd1 > /dev/null && echo removed
removed
```

```console runnable
$ docker volume ls --filter dangling=true --format '{{.Driver}} {{.Mountpoint}}' | sed -E 's#/[0-9a-f]{64}/#/<anonymous>/#'
local /var/lib/docker/volumes/<anonymous>/_data
```

```console runnable
$ docker volume prune -f > /dev/null; docker volume ls -q | wc -l
0
```

Removing the container did not remove the volume, which is the behaviour people discover by running out of disk. The anonymous volume is still there with a cluster in it that nothing will ever mount again. `docker volume prune` is the broom, and after it the machine has no volumes at all.

This is the lesson of the whole section: an anonymous volume is a data directory nobody named. Name it.
## A volume with a name on it

```console runnable
$ docker volume create pdv > /dev/null && docker volume inspect pdv --format '{{.Driver}} {{.Mountpoint}}'
local /var/lib/docker/volumes/pdv/_data
```

A named volume is a directory on this machine with a label the engine keeps track of. Its mount point is inside the engine's own tree, which is why reading it needs `sudo` even though the cluster inside belongs to a uid that exists in the image rather than here.

```console runnable
$ docker run -d --name pd1 -e POSTGRES_PASSWORD=labpass -e POSTGRES_DB=app -v pdv:/var/lib/postgresql postgres:18 > /dev/null && echo started
started
```

```console runnable
$ until docker exec pd1 pg_isready -U postgres -h 127.0.0.1 -q > /dev/null 2>&1; do sleep 0.3; done; echo ready
ready
```

```console runnable
$ docker exec pd1 psql -U postgres -d app -c "create table t (a int); insert into t values (1), (2)"
CREATE TABLE
INSERT 0 2
```

```console runnable
$ docker rm -f pd1 > /dev/null && echo removed
removed
```

```console runnable
$ sudo ls /var/lib/docker/volumes/pdv/_data /var/lib/docker/volumes/pdv/_data/18
/var/lib/docker/volumes/pdv/_data:
18

/var/lib/docker/volumes/pdv/_data/18:
docker
```

The container is gone and the cluster is not. One directory per major version, one per cluster, the same shape the volume had when it was anonymous, except that this one has a name we can type.

```console runnable
$ docker run -d --name pd1 -e POSTGRES_PASSWORD=labpass -e POSTGRES_DB=app -v pdv:/var/lib/postgresql postgres:18 > /dev/null && echo started
started
```

```console runnable
$ until docker exec pd1 pg_isready -U postgres -h 127.0.0.1 -q > /dev/null 2>&1; do sleep 0.3; done; echo ready
ready
```

```console runnable
$ docker logs pd1 2>&1 | head -2

PostgreSQL Database directory appears to contain a database; Skipping initialization
```

That blank first line and the sentence after it are the whole of the second start. The script looks at `PGDATA`, finds a `PG_VERSION` file in it, and skips initialisation: no `initdb`, no temporary server, no init scripts, no password being set.

```console runnable
$ docker logs pd1 2>&1 | wc -l
16
```

Sixteen lines against fifty four, and all sixteen are the server itself. The difference between the two numbers is the work the image does exactly once in the life of a volume.

```console runnable
$ docker exec pd1 psql -U postgres -d app -tAc "select count(*) from t"
2
```

The rows are there. This is the arrangement to use: a named volume, a container that can be deleted and recreated at will, and an upgrade that is a question about the volume rather than about the container.

```console runnable
$ docker rm -f pd1 > /dev/null; docker volume rm pdv > /dev/null && echo cleaned
cleaned
```

## The mount that looks right and is not

Before 18 these images kept the cluster in `/var/lib/postgresql/data`, and every guide and compose file written in the last ten years mounts a volume there. Eighteen moved it, and the script will not quietly do the wrong thing.

```console runnable
$ docker run -d --name pd2 -e POSTGRES_PASSWORD=labpass -v pdv2:/var/lib/postgresql/data postgres:18 > /dev/null && echo started
started
```

```console runnable
$ until [ "$(docker inspect pd2 --format '{{.State.Status}}')" = exited ]; do sleep 0.3; done; docker inspect pd2 --format '{{.State.Status}} with code {{.State.ExitCode}}'
exited with code 1
```

```console runnable
$ docker logs pd2 2>&1 | sed -n '1,8p'
Error: in 18+, these Docker images are configured to store database data in a
       format which is compatible with "pg_ctlcluster" (specifically, using
       major-version-specific directory names).  This better reflects how
       PostgreSQL itself works, and how upgrades are to be performed.

       See also https://github.com/docker-library/postgres/pull/1259

       Counter to that, there appears to be PostgreSQL data in:
```

```console runnable
$ docker logs pd2 2>&1 | sed -n '9,21p'
         /var/lib/postgresql/data (unused mount/volume)

       This is usually the result of upgrading the Docker image without
       upgrading the underlying database using "pg_upgrade" (which requires both
       versions).

       The suggested container configuration for 18+ is to place a single mount
       at /var/lib/postgresql which will then place PostgreSQL data in a
       subdirectory, allowing usage of "pg_upgrade --link" without mount point
       boundary issues.

       See https://github.com/docker-library/postgres/issues/37 for a (long)
       discussion around this process, and suggestions for how to do so.
```

```console runnable
$ docker rm -f pd2 > /dev/null; docker volume rm pdv2 > /dev/null && echo cleaned
cleaned
```

The container exits 1 without touching anything. The message is long because it is trying to stop two different people making two different mistakes: somebody mounting the old path on a new image, which is this, and somebody whose data really is in the old path because they upgraded the image under a 17 cluster, which is the dangerous one. The suggestion at the end is the shape we used above, a single mount at the parent, and the reason given is the one that matters for upgrades: `pg_upgrade --link` cannot hard link across a mount point, so the old cluster and the new one have to be in the same volume.

Note what the error did not do. It did not initialise a cluster at the new path and leave the old one orphaned, which is what the image did before this check existed, and which is how people lost databases.

## Scripts that run once

An empty cluster is rarely what anybody wants. The entrypoint runs anything left in `/docker-entrypoint-initdb.d`, in file name order, against the temporary server, before the real one starts.

```console runnable
$ mkdir -p init && printf "create table note (id serial primary key, body text);\ninsert into note (body) values ('one'), ('two');\n" > init/01-schema.sql
```

```console runnable
$ printf '#!/bin/sh\necho "seed: db=$POSTGRES_DB user=$POSTGRES_USER"\npsql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "insert into note (body) values (%s)"\n' "'three'" > init/02-seed.sh
```

```console runnable
$ chmod +x init/02-seed.sh; printf 'select count(*) from note;\n' > init/03-count.txt; ls init
01-schema.sql
02-seed.sh
03-count.txt
```

```console runnable
$ cat init/02-seed.sh
#!/bin/sh
echo "seed: db=$POSTGRES_DB user=$POSTGRES_USER"
psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "insert into note (body) values ('three')"
```

Three files, and the extensions are the interface: the script runs `.sql` files with `psql`, sources or executes `.sh` files, decompresses `.sql.gz` and `.sql.xz`, and ignores everything else. The shell script gets the environment the entrypoint built, so `POSTGRES_DB` and `POSTGRES_USER` are there to be used, and `psql` inside it needs no host or password because it connects over the socket as the superuser.

```console runnable
$ docker run -d --name pd1 -e POSTGRES_PASSWORD=labpass -e POSTGRES_DB=app -v pdv:/var/lib/postgresql -v "$PWD/init:/docker-entrypoint-initdb.d" postgres:18 > /dev/null && echo started
started
```

```console runnable
$ until docker exec pd1 pg_isready -U postgres -h 127.0.0.1 -q > /dev/null 2>&1; do sleep 0.3; done; echo ready
ready
```

```console runnable
$ docker logs pd1 2>&1 | grep -E 'running /docker|ignoring /docker|seed:|CREATE TABLE|INSERT 0'
/usr/local/bin/docker-entrypoint.sh: running /docker-entrypoint-initdb.d/01-schema.sql
CREATE TABLE
INSERT 0 2
/usr/local/bin/docker-entrypoint.sh: running /docker-entrypoint-initdb.d/02-seed.sh
seed: db=app user=postgres
INSERT 0 1
/usr/local/bin/docker-entrypoint.sh: ignoring /docker-entrypoint-initdb.d/03-count.txt
```

Every line of that is from the initialisation, and it reads in order: the `.sql` file ran and its two statements printed their tags, the `.sh` file ran and its echo and its insert are both there, and the `.txt` file was ignored by name. A failing statement in a `.sql` file is logged and the initialisation carries on, which is the reason for the `ON_ERROR_STOP` in the shell script: in a `.sh` file you decide what a failure means.

```console runnable
$ docker exec pd1 psql -U postgres -d app -tAc "select count(*) from note"
3
```

```console runnable
$ docker exec pd1 psql -U postgres -tAc "select datname from pg_database order by 1"
app
postgres
template0
template1
```

Three rows, and four databases, because `POSTGRES_DB` created `app` and the script ran our files against it rather than against `postgres`.

```console runnable
$ docker rm -f pd1 > /dev/null && echo removed
removed
```

```console runnable
$ docker run -d --name pd1 -e POSTGRES_PASSWORD=labpass -e POSTGRES_DB=app -v pdv:/var/lib/postgresql -v "$PWD/init:/docker-entrypoint-initdb.d" postgres:18 > /dev/null && echo started
started
```

```console runnable
$ until docker exec pd1 pg_isready -U postgres -h 127.0.0.1 -q > /dev/null 2>&1; do sleep 0.3; done; echo ready
ready
```

```console runnable
$ docker logs pd1 2>&1 | grep -cE 'running /docker|seed:'
0
```

```console runnable
$ docker exec pd1 psql -U postgres -d app -tAc "select count(*) from note"
3
```

Not one of them ran the second time, and the row count has not moved. This is the single most common surprise with these images: the init directory is not a migration directory. It is run when the data directory is empty and never again, so a file added to it next month changes nothing until somebody deletes the volume. Schema changes after the first start are a job for [[migrations]], and the container has nothing to do with it.

```console runnable
$ docker rm -f pd1 > /dev/null; docker volume rm pdv > /dev/null && echo cleaned
cleaned
```
## Settings on the command line

The image's command is `postgres`, and anything after the image name replaces it. Since the entrypoint passes its arguments straight through, and since the server accepts `-c name=value` for any parameter, that is a complete configuration mechanism with no file anywhere.

```console runnable
$ docker run -d --name pd1 -e POSTGRES_PASSWORD=labpass postgres:18 -c shared_buffers=192MB -c log_min_duration_statement=0 -c max_connections=50 > /dev/null && echo started
started
```

```console runnable
$ until docker exec pd1 pg_isready -U postgres -h 127.0.0.1 -q > /dev/null 2>&1; do sleep 0.3; done; echo ready
ready
```

```console runnable
$ docker inspect pd1 --format '{{.Config.Cmd}}'
[-c shared_buffers=192MB -c log_min_duration_statement=0 -c max_connections=50]
```

```console runnable
$ docker exec pd1 ps -eo args | head -2
COMMAND
postgres -c shared_buffers=192MB -c log_min_duration_statement=0 -c max_connections=50
```

The arguments are in the container's configuration, and they are on the postmaster's command line inside it. The script noticed the first argument begins with a dash and put `postgres` back in front of it, which is why `docker run postgres:18 -c work_mem=8MB` works and is not a command called `-c`.

```console runnable
$ docker exec pd1 psql -U postgres -tAc "select name, setting, source from pg_settings where name in ('shared_buffers','max_connections','log_min_duration_statement') order by 1"
log_min_duration_statement|0|command line
max_connections|50|command line
shared_buffers|24576|command line
```

The source column says `command line`, the strongest source there is: nothing in a file and no `ALTER SYSTEM` can override it, which [[configuration]] covers in detail. The numbers are in each parameter's own unit, so 24576 is 192MB in 8kB blocks.

```console runnable
$ docker exec pd1 psql -U postgres -tAc "select 1" > /dev/null; docker logs pd1 2>&1 | tail -1 | sed -E 's/^[^]]+\] //; s/duration: [0-9.]+ ms/duration: <n> ms/'
LOG:  duration: <n> ms  statement: select 1
```

Logging every statement was one of the three settings, and there is the proof of it. The timings vary from run to run, so this one is printed with the duration masked.

```console runnable
$ docker rm -f pd1 > /dev/null && echo removed
removed
```

Two things make this mechanism less pleasant than it looks. A long list of settings turns the command into something nobody can read, and a setting that needs a quoted value fights with the shell. For more than a handful, mount a file.

## A configuration file of your own

```console runnable
$ mkdir -p conf && printf "listen_addresses = '*'\nshared_buffers = 160MB\nwork_mem = 12MB\n" > conf/custom.conf && cat conf/custom.conf
listen_addresses = '*'
shared_buffers = 160MB
work_mem = 12MB
```

```console runnable
$ docker run -d --name pd1 -e POSTGRES_PASSWORD=labpass -v pdv:/var/lib/postgresql -v "$PWD/conf/custom.conf:/etc/postgresql/postgresql.conf" postgres:18 -c config_file=/etc/postgresql/postgresql.conf > /dev/null && echo started
started
```

```console runnable
$ until docker exec pd1 pg_isready -U postgres -h 127.0.0.1 -q > /dev/null 2>&1; do sleep 0.3; done; echo ready
ready
```

```console runnable
$ docker exec pd1 psql -U postgres -tAc "select name, setting, sourcefile, sourceline from pg_settings where name in ('shared_buffers','work_mem') order by 1"
shared_buffers|20480|/etc/postgresql/postgresql.conf|2
work_mem|12288|/etc/postgresql/postgresql.conf|3
```

The file is mounted read only by habit and the server never writes to it. `config_file` is a parameter like any other, passed on the command line, and once it is set the server reads that file instead of the one in the data directory. The catalogue reports the file and the line number for every setting that came from it, which is the thing to query when a value is not what the file says.

```console runnable
$ docker exec pd1 psql -U postgres -tAc "select current_setting('config_file'), current_setting('hba_file')"
/etc/postgresql/postgresql.conf|/var/lib/postgresql/18/docker/pg_hba.conf
```

Only `config_file` moved. The authentication file is still in the data directory, because `hba_file` defaults to the data directory and we did not set it. That is the arrangement to keep: the settings file is yours and lives with your source code, the rules file is the server's and lives with the data.

The first line of that file deserves a note. The image's own generated configuration sets `listen_addresses` to `*`, and a hand written file that leaves it out gets the compiled in default, which is localhost only. The container would then start, look healthy, and refuse every connection from outside it.

```console runnable
$ docker rm -f pd1 > /dev/null; docker volume rm pdv > /dev/null && echo cleaned
cleaned
```

## The variables the entrypoint understands

Three environment variables change what gets created rather than how the server runs, and they are only read on the first start.

```console runnable
$ docker run -d --name pd1 -e POSTGRES_PASSWORD=labpass -e POSTGRES_USER=app -e POSTGRES_INITDB_ARGS="--data-checksums --locale=C" postgres:18 > /dev/null && echo started
started
```

```console runnable
$ until docker exec pd1 pg_isready -U app -h 127.0.0.1 -q > /dev/null 2>&1; do sleep 0.3; done; echo ready
ready
```

```console runnable
$ docker exec pd1 psql -U app -d app -tAc "select current_user, current_database(), current_setting('data_checksums')"
app|app|on
```

```console runnable
$ docker exec pd1 psql -U app -d app -tAc "select datname, datcollate, datctype from pg_database where datname = 'app'"
app|C|C
```

`POSTGRES_USER` renames the superuser the cluster is initialised with, and `POSTGRES_DB` then defaults to the same name. `POSTGRES_INITDB_ARGS` is handed to `initdb` as it stands, so anything that program accepts can go in it: checksums on, as here, a different locale, a different encoding, a different WAL segment size. None of those can be changed later without rebuilding the cluster, which is the whole reason the variable exists.

```console runnable
$ docker rm -f pd1 > /dev/null && echo removed
removed
```

## Turning authentication off on purpose

```console runnable
$ docker run -d --name pd1 -e POSTGRES_HOST_AUTH_METHOD=trust postgres:18 > /dev/null && echo started
started
```

```console runnable
$ until docker exec pd1 pg_isready -U postgres -h 127.0.0.1 -q > /dev/null 2>&1; do sleep 0.3; done; echo ready
ready
```

```console runnable
$ docker logs pd1 2>&1 | sed -n '1,11p'
********************************************************************************
WARNING: POSTGRES_HOST_AUTH_METHOD has been set to "trust". This will allow
         anyone with access to the Postgres port to access your database without
         a password, even if POSTGRES_PASSWORD is set. See PostgreSQL
         documentation about "trust":
         https://www.postgresql.org/docs/current/auth-trust.html
         In Docker's default configuration, this is effectively any other
         container on the same system.

         It is not recommended to use POSTGRES_HOST_AUTH_METHOD=trust. Replace
         it with "-e POSTGRES_PASSWORD=password" instead to set a password in
```

The script prints eleven lines of warning for one variable, and the warning is correct. The sentence about other containers is the part people underestimate: a container with no published port is not private, it is reachable by every other container on the same network.

```console runnable
$ docker exec pd1 tail -3 /var/lib/postgresql/18/docker/pg_hba.conf
# warning trust is enabled for all connections
# see https://www.postgresql.org/docs/17/auth-trust.html
host all all all trust
```

That is the appended rule again, with `trust` in place of `scram-sha-256` and two comment lines above it. The variable belongs in exactly one place, a throwaway database in a test run, and [[testing-and-ci]] is where that case gets its own treatment.
## Why the image asks for SIGINT

The postmaster has three shutdown modes and each one has a signal. SIGTERM is smart: stop accepting connections, wait for every client to disconnect of its own accord, then shut down. SIGINT is fast: roll back open transactions, disconnect everybody, checkpoint, shut down. SIGQUIT is immediate, which is a crash on purpose.

A container's default stop signal is SIGTERM, and that is the wrong one. Here is what it does with one client connected.

```console runnable
$ docker exec pd1 psql -U postgres -c "select pg_sleep(20)" > /dev/null 2>&1 & sleep 1; echo "a client is connected"
a client is connected
```

```console runnable
$ docker kill -s TERM pd1 > /dev/null; sleep 2; docker inspect pd1 --format '{{.State.Status}} with code {{.State.ExitCode}}'
running with code 0
```

The container is still running two seconds after the signal, because the server is doing exactly what SIGTERM asks: waiting for a sleeping client that has nineteen seconds to go.

```console runnable
$ docker logs pd1 2>&1 | tail -1 | sed -E 's/^[^]]+\] //'
LOG:  received smart shutdown request
```

```console runnable
$ docker exec pd1 psql -U postgres -tAc "select 1" 2>&1 | head -2
psql: error: connection to server on socket "/var/run/postgresql/.s.PGSQL.5432" failed: FATAL:  the database system is shutting down
```

Nobody new can connect and the server will not finish stopping, which is the worst of both worlds and the same trap the control program sets with its default mode. Left alone, the engine waits ten seconds and then sends SIGKILL, and a SIGKILLed postmaster is a crash: the next start replays the write ahead log.

```console runnable
$ docker stop pd1 > /dev/null; docker inspect pd1 --format '{{.State.Status}} with code {{.State.ExitCode}}'
exited with code 0
```

```console runnable
$ docker logs pd1 2>&1 | grep -E 'shutdown request|is shut down' | sed -E 's/^[^]]+\] //'
LOG:  received fast shutdown request
LOG:  database system is shut down
LOG:  received smart shutdown request
LOG:  received fast shutdown request
LOG:  database system is shut down
```

The stop command sent SIGINT, because the image said to, and the server rolled the sleeping query back and shut down cleanly with an exit status of zero. The two lines above the smart shutdown are from the initialisation: that is the entrypoint stopping its temporary server with a fast shutdown, in the same log, which is why a log read with `grep` and no care about order will tell you a container shut down twice.

The practical form of all this is one sentence. Leave the stop signal alone, give `docker stop` a timeout longer than your longest transaction if that matters to you, and never reach for SIGKILL to hurry it.

```console runnable
$ docker rm -f pd1 > /dev/null && echo removed
removed
```

## Reaching it from outside the container

```console runnable
$ docker run -d --name pd1 -e POSTGRES_PASSWORD=labpass -p 5540:5432 postgres:18 > /dev/null && echo started
started
```

```console runnable
$ until docker exec pd1 pg_isready -U postgres -h 127.0.0.1 -q > /dev/null 2>&1; do sleep 0.3; done; echo ready
ready
```

```console runnable
$ docker port pd1
5432/tcp -> 0.0.0.0:5540
5432/tcp -> [::]:5540
```

Publishing maps a port on this machine to the port inside. The container's own 5432 is unchanged, and the server has no idea any of it happened.

```console runnable
$ psql -h 127.0.0.1 -p 5540 -U postgres -w -tAc "select 1" 2>&1 | head -2
psql: error: connection to server at "127.0.0.1", port 5540 failed: fe_sendauth: no password supplied
```

The rule the entrypoint appended is doing its job: a connection from outside needs a password, and `-w` says do not prompt for one, so the client gives up and says why.

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -p 5540 -U postgres -w -tAc "select version()" | cut -c1-40
PostgreSQL 18.6 (Debian 18.6-1.pgdg13+2)
```

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -p 5540 -U postgres -w -tAc "select inet_server_addr(), inet_client_addr(), inet_server_port()"
172.17.0.2|172.17.0.1|5432
```

The client sees the server's address inside its network and its own address as the gateway of that network, and the port the server reports is the one it is listening on rather than the one we dialled. The translation happened below the server entirely.

```console runnable
$ docker rm -f pd1 > /dev/null && echo removed
removed
```

## One container talking to another

Published ports are for clients outside. Containers on the same user defined network reach each other by name, with no publishing at all.

```console runnable
$ docker network create pdnet > /dev/null && docker network inspect pdnet --format '{{.Driver}} {{range .IPAM.Config}}{{.Subnet}}{{end}}'
bridge 172.18.0.0/16
```

```console runnable
$ docker run -d --name pd1 --network pdnet -e POSTGRES_PASSWORD=labpass -e POSTGRES_DB=app postgres:18 > /dev/null && echo started
started
```

```console runnable
$ until docker exec pd1 pg_isready -U postgres -h 127.0.0.1 -q > /dev/null 2>&1; do sleep 0.3; done; echo ready
ready
```

```console runnable
$ docker run --rm --network pdnet -e PGPASSWORD=labpass postgres:18 psql -h pd1 -U postgres -d app -tAc "select current_database(), inet_server_addr(), inet_client_addr()"
app|172.18.0.2|172.18.0.3
```

The name of the container is a host name on that network, and the client is a second container made from the same image, which is the cheapest `psql` you will ever have: no client installed anywhere, the exact version of the server, and nothing left behind once it exits.

```console runnable
$ docker run --rm --network pdnet -e PGPASSWORD=labpass postgres:18 pg_dump -h pd1 -U postgres -d app | grep -E '^-- |^SET |^SELECT ' | head -6
-- PostgreSQL database dump
-- Dumped from database version 18.6 (Debian 18.6-1.pgdg13+2)
-- Dumped by pg_dump version 18.6 (Debian 18.6-1.pgdg13+2)
SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
```

The same trick runs the rest of the tool box. A dump taken this way goes to the standard output of the container, so it can be redirected into a file on this machine, which is the whole of the recipe that [[backup-and-restore]] goes into properly.

```console runnable
$ docker rm -f pd1 > /dev/null; docker network rm pdnet > /dev/null && echo cleaned
cleaned
```

## A file that says all of it at once

Everything above is one line per idea. A compose file is the same information in a form that survives being forgotten.

```console runnable
$ printf '%s\n' 'services:' '  db:' '    image: postgres:18' '    environment:' '      POSTGRES_PASSWORD: labpass' '      POSTGRES_DB: app' '    ports:' '      - "5541:5432"' '    volumes:' '      - data:/var/lib/postgresql' '    command: ["-c", "shared_buffers=192MB"]' '    healthcheck:' '      test: ["CMD-SHELL", "pg_isready -U postgres -d app"]' '      interval: 2s' '      timeout: 3s' '      retries: 15' '      start_period: 5s' 'volumes:' '  data:' > compose.yaml
```

```console runnable
$ cat compose.yaml
services:
  db:
    image: postgres:18
    environment:
      POSTGRES_PASSWORD: labpass
      POSTGRES_DB: app
    ports:
      - "5541:5432"
    volumes:
      - data:/var/lib/postgresql
    command: ["-c", "shared_buffers=192MB"]
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U postgres -d app"]
      interval: 2s
      timeout: 3s
      retries: 15
      start_period: 5s
volumes:
  data:
```

```console runnable
$ docker compose config --quiet; echo "exit $?"
exit 0
```

The configuration check prints nothing and exits zero, which is what we want from it. The healthcheck is the part worth copying. It runs `pg_isready` inside the container every two seconds, gives the server five seconds of grace before failures count, and allows fifteen of them before the container is called unhealthy.

```console runnable
$ docker compose up -d --wait > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ docker compose ps --format '{{.Service}} {{.Image}} {{.State}} {{.Publishers}}'
db postgres:18 running [{0.0.0.0 5432 5541 tcp} {:: 5432 5541 tcp}]
```

The wait flag is why this is better than a script. The command does not return until every service with a healthcheck is healthy, so the next line in a pipeline can depend on the database being up, and a service without a healthcheck is considered ready the moment it starts, which is the mistake that makes people write sleep loops.

```console runnable
$ docker inspect pd-lab-db-1 --format 'health {{.State.Health.Status}} first probe {{(index .State.Health.Log 0).ExitCode}} {{(index .State.Health.Log 0).Output}}'
health healthy first probe 0 /var/run/postgresql:5432 - accepting connections
```

The health log holds the last few probes with their exit status and output, which is where to look when a container is marked unhealthy and the logs say nothing.

```console runnable
$ docker compose exec -T db psql -U postgres -d app -tAc "select current_database(), current_setting('shared_buffers')" < /dev/null
app|192MB
```

```console runnable
$ PGPASSWORD=labpass psql -h 127.0.0.1 -p 5541 -U postgres -d app -w -tAc "select current_database(), inet_client_addr()"
app|172.18.0.1
```

Both the inside and the outside work: the service name reaches it from within the project's network, and the published port reaches it from this machine.

```console runnable
$ docker compose down -v > /dev/null 2>&1; echo "exit $?"
exit 0
```

```console runnable
$ docker compose ps -a --format '{{.Service}}' | wc -l; docker volume ls --filter name=pd-lab -q | wc -l
0
0
```

The down command with its volume flag removes the containers, the network and the named volume the project created, which is the one command in this lesson that deletes data. Without the flag the volume stays and the next `up` finds the cluster where it left it.
## The same job with the MySQL image

The two images are built by the same kind of people to the same conventions, and the differences are informative.

```console runnable
$ docker pull -q mysql:8.4
docker.io/library/mysql:8.4
```

```console runnable
$ docker image inspect mysql:8.4 --format 'entrypoint {{json .Config.Entrypoint}} cmd {{json .Config.Cmd}} volumes {{json .Config.Volumes}} stop signal "{{.Config.StopSignal}}"'
entrypoint ["docker-entrypoint.sh"] cmd ["mysqld"] volumes {"/var/lib/mysql":{}} stop signal ""
```

Same shape: a shell script in front, the server as the command, one volume, and the data directory is the mount point itself rather than a subdirectory of it. The stop signal is empty, which means the default, which means SIGTERM, and that is correct here because `mysqld` treats SIGTERM as a shutdown request. Postgres is the one that needed the override.

```console runnable
$ docker image inspect mysql:8.4 --format '{{range .Config.Env}}{{println .}}{{end}}' | grep MYSQL
MYSQL_MAJOR=8.4
MYSQL_VERSION=8.4.13-1.el9
MYSQL_SHELL_VERSION=8.4.10-1.el9
```

Three variables and not one of them is a path. There is no `PGDATA` equivalent because the data directory is a server setting and the image leaves it at the compiled in default.

```console runnable
$ docker run --rm mysql:8.4 2>&1 | sed -E 's/^[0-9]{4}-[0-9-]+ [0-9:+]+ //' | head -8
[Note] [Entrypoint]: Entrypoint script for MySQL Server 8.4.13-1.el9 started.
[Note] [Entrypoint]: Switching to dedicated user 'mysql'
[Note] [Entrypoint]: Entrypoint script for MySQL Server 8.4.13-1.el9 started.
[ERROR] [Entrypoint]: Database is uninitialized and password option is not specified
    You need to specify one of the following as an environment variable:
    - MYSQL_ROOT_PASSWORD
    - MYSQL_ALLOW_EMPTY_PASSWORD
    - MYSQL_RANDOM_ROOT_PASSWORD
```

The same refusal as the Postgres image and one more way out of it: a random root password, printed to the log on first start, which Postgres has no equivalent of. The first two lines are the script re-executing itself after switching user, which is why the started line appears twice.

```console runnable
$ docker run -d --name md1 -e MYSQL_ROOT_PASSWORD=labpass -e MYSQL_DATABASE=app -v mdv:/var/lib/mysql mysql:8.4 > /dev/null && echo started
started
```

```console runnable
$ until docker exec md1 mysqladmin ping -h 127.0.0.1 -uroot -plabpass > /dev/null 2>&1; do sleep 0.5; done; echo ready
ready
```

```console runnable
$ docker logs md1 2>&1 | grep '\[Entrypoint\]' | sed -E 's/^[0-9]{4}-[0-9-]+ [0-9:+]+ \[Note\] \[Entrypoint\]: //'
Entrypoint script for MySQL Server 8.4.13-1.el9 started.
Switching to dedicated user 'mysql'
Entrypoint script for MySQL Server 8.4.13-1.el9 started.
Initializing database files
Database files initialized
Starting temporary server
Temporary server started.
Creating database app
Stopping temporary server
Temporary server stopped
MySQL init process done. Ready for start up.
```

That is the entrypoint narrating the whole initialisation, and it is the same four steps: initialise the data directory, start a temporary server, do the setup work against it, stop it and hand over to the real one. The temporary server is how `MYSQL_DATABASE` and `MYSQL_USER` are applied, exactly as `POSTGRES_DB` is, and the same `/docker-entrypoint-initdb.d` directory is read at the same point, with the same rule that it happens once.

```console runnable
$ docker exec md1 mysql -uroot -plabpass -NB -e "select version(), @@datadir, @@socket" 2>&1 | grep -v '^mysql:'
8.4.13	/var/lib/mysql/	/var/run/mysqld/mysqld.sock
```

```console runnable
$ docker exec md1 mysql -uroot -plabpass -NB -e "show databases" 2>&1 | grep -v '^mysql:'
app
information_schema
mysql
performance_schema
sys
```

```console runnable
$ mysql -NB -e "select version()"
8.4.11-0ubuntu0.26.04.1
```

The image is 8.4.13 and the server installed on this machine is 8.4.11. That is the ordinary state of affairs and the reason to pin a tag: `mysql:8.4` moves with every patch release, and so does `postgres:18`. A deployment that wants to know what it is running pins the patch version, and a laptop that wants the fixes does not.

```console runnable
$ docker stop md1 > /dev/null; docker inspect md1 --format '{{.State.Status}} with code {{.State.ExitCode}}'
exited with code 0
```

```console runnable
$ docker logs md1 2>&1 | tail -2 | sed -E 's/^[0-9TZ:.-]+ //'
0 [System] [MY-010910] [Server] /usr/sbin/mysqld: Shutdown complete (mysqld 8.4.13)  MySQL Community Server - GPL.
0 [System] [MY-015016] [Server] MySQL Server - end.
```

```console runnable
$ docker rm -f md1 > /dev/null; docker volume rm mdv > /dev/null && echo cleaned
cleaned
```

No stop signal needed and a clean shutdown anyway.

## SQLite has nothing to put in a container

There is no server, so there is no image, no entrypoint, no port and no healthcheck. There is a file, and a container that wants it needs the file.

```console runnable
$ mkdir -p sq && sqlite3 sq/app.db "create table t (a); insert into t values (1), (2); select count(*) from t"
2
```

```console runnable
$ stat -c '%u %g %a %s %n' sq/app.db
1000 1000 644 8192 sq/app.db
```

```console runnable
$ docker run --rm -v "$PWD/sq:/data" postgres:18 sh -c "head -c 15 /data/app.db; echo; id -u; command -v sqlite3 || echo 'no sqlite3 in this image'"
SQLite format 3
0
no sqlite3 in this image
```

The file is on this machine, the container sees it through the mount, and the first fifteen bytes are the header that makes it a SQLite database. The container is running as root, and the image happens to carry no `sqlite3` program at all, which is the honest summary of SQLite in containers: the library is linked into your application, and the only thing the container runtime contributes is the mount.

That mount is where the trouble is.

```console runnable
$ docker run --rm -v "$PWD/sq:/data" postgres:18 touch /data/made-by-root; stat -c '%u %g %n' sq/app.db sq/made-by-root
1000 1000 sq/app.db
0 0 sq/made-by-root
```

```console runnable
$ rm -f sq/made-by-root; ls sq
app.db
```

```console runnable
$ docker run --rm --user "$(id -u):$(id -g)" -v "$PWD/sq:/data" postgres:18 touch /data/made-by-me; stat -c '%u %g %n' sq/made-by-me
1000 1000 sq/made-by-me
```

A process running as root inside a container writes files owned by root outside it, because the uid is the same number on both sides of the mount and nothing translates it. Running the container as your own uid and gid fixes it, and it is the only fix that does not involve `sudo` afterwards.

Two more things are worth saying about a database file on a mount. A SQLite database is not one file while it is being written: there is a journal or a write ahead log beside it, and both have to be on the same mount or the locking is meaningless. And the locking depends on the kernel, so two containers on this machine sharing the file are as safe as two processes, while the same file on a network filesystem is not safe at all.

## The same problem, one size up

The uid question is not a SQLite question. It is what happens to any bind mounted data directory.

```console runnable
$ mkdir bind && docker run -d --name pd1 -e POSTGRES_PASSWORD=labpass -v "$PWD/bind:/var/lib/postgresql" postgres:18 > /dev/null && echo started
started
```

```console runnable
$ until docker exec pd1 pg_isready -U postgres -h 127.0.0.1 -q > /dev/null 2>&1; do sleep 0.3; done; echo ready
ready
```

```console runnable
$ stat -c '%u %g %a %n' bind bind/18 bind/18/docker
1000 1000 755 bind
0 0 755 bind/18
999 0 700 bind/18/docker
```

The directory this machine owns now has a root owned subdirectory in it, and the cluster inside that is owned by uid 999, which is what `postgres` means inside the image and means nothing at all out here.

```console runnable
$ docker rm -f pd1 > /dev/null; rm -rf bind 2>&1 | head -1
rm: cannot remove 'bind/18/docker': Permission denied
```

That is the state people get stuck in: a directory in their project they cannot delete, read or back up without `sudo`. A named volume never does this, because nobody ever looks at it with their own eyes.

```console runnable
$ sudo rm -rf bind; mkdir bind; stat -c '%u %g %a %n' bind
1000 1000 755 bind
```

```console runnable
$ docker run -d --name pd1 --user "$(id -u):$(id -g)" -e POSTGRES_PASSWORD=labpass -v "$PWD/bind:/var/lib/postgresql" postgres:18 > /dev/null && echo started
started
```

```console runnable
$ until docker exec pd1 pg_isready -U postgres -h 127.0.0.1 -q > /dev/null 2>&1; do sleep 0.3; done; echo ready
ready
```

```console runnable
$ docker logs pd1 2>&1 | head -1
chmod: changing permissions of '/var/run/postgresql': Operation not permitted
```

```console runnable
$ docker exec pd1 sh -c "id; psql -U postgres -tAc \"select current_user\""
uid=1000 gid=1000 groups=1000
postgres
```

```console runnable
$ stat -c '%u %g %a %n' bind bind/18 bind/18/docker
1000 1000 755 bind
1000 1000 755 bind/18
1000 1000 700 bind/18/docker
```

One warning on a directory it could not chmod, and then a working server. The files belong to the account that started the container, the server process runs as that uid, and the role it reports as is still `postgres`, because a SQL role and a unix account are different things that happen to share a name in the default install.

```console runnable
$ docker rm -f pd1 > /dev/null; rm -rf bind && echo "removed by the learner, no sudo needed"
removed by the learner, no sudo needed
```

A bind mounted data directory is for the case where you need to read the files with your own hands. For everything else, use a named volume and let the image keep its uid to itself.

One last sweep, because every container in this lesson that ran without a volume left one behind.

```console runnable
$ docker volume prune -f > /dev/null; docker ps -aq | wc -l; docker volume ls -q | wc -l
0
0
```

## What to remember

The image is a shell script in front of the server, and the script does its work exactly once, on an empty data directory.

Read the entrypoint, command, volume and stop signal out of the image before you run it, and most of what a container will do stops being a surprise.

In 18 the data directory moved to a subdirectory named for the major version, so the mount goes at the parent and the old path is an error rather than a second cluster.

A container without a named volume still has a volume, and deleting the container does not delete it.

The second start skips initialisation on the strength of what is in the data directory, which is why a password change, a new init script and a different locale all do nothing until the volume is deleted.

Files in the init directory run in name order against a temporary server, and the ignored ones say so in the log.

Settings go on the command line as `-c name=value`, or in a file you mount and point `config_file` at, and the catalogue will tell you which of the two a value came from.

Leave the stop signal alone: SIGTERM asks Postgres to wait for its clients, and waiting is not what a stopping container does.

A published port is for clients outside the engine, a user defined network and a container name is for clients inside it, and neither of them changes anything about the server.

A compose file with a healthcheck and the wait flag is the difference between a database that is running and a database that is ready.

A container writing to a bind mount writes as the uid inside it, so either run it as yourself or use a named volume and never look.
## Check yourself

```quiz
id: pd-q1
question: You run the postgres image with an empty volume and no POSTGRES_PASSWORD. What happens?
options:
  - text: The entrypoint prints an error and exits 1 before initdb runs, so the volume stays empty.
    correct: true
  - text: A cluster is created with no password, and anyone can connect from anywhere.
    why: That is what POSTGRES_HOST_AUTH_METHOD=trust asks for on purpose. Without it the script refuses rather than creating something unprotected.
  - text: A cluster is created and a random password is printed to the log.
    why: The MySQL image offers that as a third option. The Postgres image has no equivalent.
  - text: The server starts and prompts for a password on the first connection.
    why: Nothing in a container prompts. The refusal happens before any server exists.
explain: an empty data directory and no password is the one combination the entrypoint will not accept
```

```quiz
id: pd-q2
question: In the 18 image, where does a cluster end up when you mount a named volume at /var/lib/postgresql?
options:
  - text: In /var/lib/postgresql/18/docker, a subdirectory named for the major version and the cluster.
    correct: true
  - text: In /var/lib/postgresql itself, which is what PGDATA is set to.
    why: PGDATA is set to the subdirectory. The mount point is the parent of it, which is what makes a link upgrade possible.
  - text: In /var/lib/postgresql/data, as in every version before this one.
    why: That is the old path, and mounting a volume there now makes the container exit with an error.
  - text: Wherever the data_directory parameter in the mounted configuration file says.
    why: There is no configuration file until initdb has made one, and the entrypoint uses PGDATA to decide where to put it.
explain: the volume is the parent directory and the cluster lives one level down under the major version
```

```quiz
id: pd-q3
question: A volume already holds a cluster. What does the entrypoint do on the next start?
options:
  - text: It skips initialisation entirely, so no initdb, no password, no init scripts, and starts the server.
    correct: true
  - text: It reinitialises the cluster and the old data is lost.
    why: It never destroys an existing data directory. It looks for PG_VERSION and leaves everything alone if it is there.
  - text: It applies POSTGRES_PASSWORD again, so changing that variable changes the password.
    why: The password is set by the temporary server during initialisation only. On a second start the variable is read and does nothing.
  - text: It runs the init scripts again, because they are mounted on every start.
    why: They are mounted on every start and read on the first one. That is exactly the trap.
explain: the whole of the setup work happens once in the life of a volume
```

```quiz
id: pd-q4
question: Your project has a compose file with an init script that creates a table. A colleague adds a second script and runs the project. The table from the new script is missing. Why?
options:
  - text: Their volume already had a cluster in it, so the init directory was not read at all.
    correct: true
  - text: The new script has a name that sorts before the first one.
    why: Order within the directory would change which ran first, not whether any of them ran.
  - text: The script has the wrong extension and was ignored.
    why: That is possible and the log would say so by name. In this case the log says nothing, because initialisation did not happen.
  - text: Compose caches the init directory in the image layer.
    why: The directory is a mount read at run time. Nothing about it is cached.
explain: an init script only ever runs against an empty data directory
```

```quiz
id: pd-q5
question: Why does the postgres image set its stop signal to SIGINT?
options:
  - text: Because SIGTERM asks the postmaster for a smart shutdown, which waits for clients to disconnect on their own.
    correct: true
  - text: Because SIGTERM is caught by the entrypoint script rather than the server.
    why: The server replaces the script with exec, so signals reach the postmaster either way.
  - text: Because SIGINT skips the shutdown checkpoint and stops faster.
    why: That is the immediate mode, which is SIGQUIT, and it is a deliberate crash. SIGINT still checkpoints.
  - text: Because the engine sends SIGKILL after ten seconds and SIGINT is ignored by that timer.
    why: The timer applies whatever the stop signal is. The point is to be finished before it fires.
explain: a smart shutdown waits for the last client, which is the opposite of what stopping a container means
```

```quiz
id: pd-q6
question: A container is started with -c shared_buffers=192MB and the mounted configuration file also sets shared_buffers. Which wins, and what does pg_settings say about it?
options:
  - text: The command line wins, and the source column reads command line.
    correct: true
  - text: The file wins, because it is read after the command line is parsed.
    why: The command line is the strongest source there is. A file value that loses is still visible in pg_file_settings with its applied column false.
  - text: Whichever is larger wins, because shared_buffers is allocated once.
    why: Nothing in the server compares the two values. Precedence is by source.
  - text: The server refuses to start with a duplicate setting error.
    why: Setting the same parameter in two places is normal and never an error.
explain: command line beats every file, which is what makes -c useful and what makes it easy to forget
```

```quiz
id: pd-q7
question: On the 18 image you mount a volume at /var/lib/postgresql/data, the path an older guide gave you. What happens?
options:
  - text: The container exits 1 with an error explaining that 18 stores data under a version named directory.
    correct: true
  - text: It works, because the entrypoint follows the mount.
    why: The entrypoint uses PGDATA, which points somewhere else. The mount would simply be unused.
  - text: A second empty cluster is created at the new path and the mounted one is ignored silently.
    why: That is what the image did before this check was added, and it is why the check exists.
  - text: The server starts and reports data_directory as the mounted path.
    why: Nothing moves PGDATA to the mount. The check fires first and the container stops.
explain: the check exists because the silent version of this cost people their databases
```

```quiz
id: pd-q8
question: You run the image with no -v at all, put data in it, and then run docker rm -f on the container. What is left?
options:
  - text: An anonymous volume holding the whole cluster, which stays until something prunes it.
    correct: true
  - text: Nothing, because the data was in the container's writable layer.
    why: The image declares a volume, so the data was never in the writable layer.
  - text: Nothing, because removing a container removes the volumes it created.
    why: Only docker rm -v does that, and docker rm -f does not imply it.
  - text: A named volume called after the container.
    why: An anonymous volume gets a long hexadecimal name, which is exactly why nobody recognises it later.
explain: the volume that nobody named is still a volume, and a disk full of them is a common way to find out
```

```quiz
id: pd-q9
question: You bind mount a directory from your home as the data directory and run the image with no user option. Who owns the files afterwards?
options:
  - text: Root and uid 999, the uids the container wrote as, which is why you cannot delete the directory without sudo.
    correct: true
  - text: Your own account, because the mount translates uids.
    why: Nothing translates uids on a bind mount. The number inside is the number outside.
  - text: The postgres account on this machine, if one exists.
    why: The uid is 999 inside the image. Whether a local account happens to have that uid is luck, and here it does not.
  - text: Nobody, because the files live in the volume rather than on the host.
    why: A bind mount is a directory on the host. That is the whole point of it and the whole problem.
explain: the uid inside the container is the uid on the mount, so either run as yourself or use a named volume
```
## Tasks

```task
id: pd-volume
title: "A cluster that outlives its container"
goal: |
  Put a cluster in a named volume, delete the container it was made by, and prove the second container found the same cluster rather than making a new one. Write four files.

  1. `rows.txt` -- one number, the rows the second container can see in a table the first one made.
  2. `skip.txt` -- one line, the line from the second container's log that says initialisation was skipped.
  3. `dir.txt` -- one line, the data directory the second container reports.
  4. `volume.txt` -- one line, the driver of the volume after both containers are gone.
folder: /home/learner/lab/pd-lab/task1
setup: |
  mkdir -p /home/learner/lab/pd-lab/task1
  rm -f /home/learner/lab/pd-lab/task1/rows.txt /home/learner/lab/pd-lab/task1/skip.txt /home/learner/lab/pd-lab/task1/dir.txt /home/learner/lab/pd-lab/task1/volume.txt
hints:
  - 'Create the volume with docker volume create and mount it at /var/lib/postgresql, which is the parent of the data directory in this image.'
  - 'Wait for the server with a loop around pg_isready against 127.0.0.1 rather than a sleep.'
  - 'The skipped line is the second line of the log and contains the words Skipping initialization.'
  - 'docker volume inspect takes the same format flag as docker inspect.'
checks:
  - name: the rows survived the container
    run: cd /home/learner/lab/pd-lab/task1 && test -s rows.txt && cat rows.txt
    expect: |
      3
  - name: the second start skipped initialisation
    run: cd /home/learner/lab/pd-lab/task1 && test -s skip.txt && cat skip.txt
    expect: |
      PostgreSQL Database directory appears to contain a database; Skipping initialization
  - name: the data directory is under the major version
    run: cd /home/learner/lab/pd-lab/task1 && test -s dir.txt && cat dir.txt
    expect: |
      /var/lib/postgresql/18/docker
  - name: the volume is still there
    run: cd /home/learner/lab/pd-lab/task1 && test -s volume.txt && cat volume.txt
    expect: |
      local
solution: |
  cd /home/learner/lab/pd-lab/task1
  rm -f rows.txt skip.txt dir.txt volume.txt
  docker rm -f t1a t1b > /dev/null 2>&1
  docker volume rm t1v > /dev/null 2>&1
  docker volume create t1v > /dev/null
  docker run -d --name t1a -e POSTGRES_PASSWORD=labpass -e POSTGRES_DB=shop -v t1v:/var/lib/postgresql postgres:18 > /dev/null
  until docker exec t1a pg_isready -U postgres -h 127.0.0.1 -q > /dev/null 2>&1; do sleep 0.3; done
  docker exec t1a psql -U postgres -d shop -q -c "create table item (id int)" -c "insert into item values (1), (2), (3)"
  docker rm -f t1a > /dev/null
  docker run -d --name t1b -e POSTGRES_PASSWORD=labpass -e POSTGRES_DB=shop -v t1v:/var/lib/postgresql postgres:18 > /dev/null
  until docker exec t1b pg_isready -U postgres -h 127.0.0.1 -q > /dev/null 2>&1; do sleep 0.3; done
  docker exec t1b psql -U postgres -d shop -tAc "select count(*) from item" > rows.txt
  docker logs t1b 2>&1 | grep -F "Skipping initialization" > skip.txt
  docker exec t1b psql -U postgres -tAc "show data_directory" > dir.txt
  docker rm -f t1b > /dev/null
  docker volume inspect t1v --format '{{.Driver}}' > volume.txt
```

```task
id: pd-init
title: "Scripts that run once and settings that always apply"
goal: |
  Initialise a database from a directory of scripts, set a parameter on the command line, and show that the scripts do not run a second time while the setting still does. Write four files.

  1. `notes.txt` -- one number, the rows your scripts put in the table.
  2. `log.txt` -- two lines, how many files the entrypoint ran and how many it ignored, in that order.
  3. `source.txt` -- one line, the value of `work_mem` and the source it came from, separated by a vertical bar.
  4. `second.txt` -- one number, how many files the entrypoint ran on the second container.
folder: /home/learner/lab/pd-lab/task2
setup: |
  mkdir -p /home/learner/lab/pd-lab/task2
  rm -f /home/learner/lab/pd-lab/task2/notes.txt /home/learner/lab/pd-lab/task2/log.txt /home/learner/lab/pd-lab/task2/source.txt /home/learner/lab/pd-lab/task2/second.txt
hints:
  - 'Mount a directory of your own at /docker-entrypoint-initdb.d and put a .sql file, a .sh file and one file with another extension in it.'
  - 'Three rows means two from the sql file and one from the shell file, which gets POSTGRES_DB and POSTGRES_USER in its environment.'
  - 'The entrypoint logs one line per file it runs and one per file it ignores, both naming the path.'
  - 'Set work_mem with -c after the image name, and read it back with current_setting and the source column of pg_settings.'
checks:
  - name: the scripts seeded the table
    run: cd /home/learner/lab/pd-lab/task2 && test -s notes.txt && cat notes.txt
    expect: |
      3
  - name: two ran and one was ignored
    run: cd /home/learner/lab/pd-lab/task2 && test -s log.txt && cat log.txt
    expect: |
      2
      1
  - name: the setting came from the command line
    run: cd /home/learner/lab/pd-lab/task2 && test -s source.txt && cat source.txt
    expect: |
      11MB|command line
  - name: nothing ran the second time
    run: cd /home/learner/lab/pd-lab/task2 && test -s second.txt && cat second.txt
    expect: |
      0
solution: |
  cd /home/learner/lab/pd-lab/task2
  rm -f notes.txt log.txt source.txt second.txt
  docker rm -f t2a t2b > /dev/null 2>&1
  docker volume rm t2v > /dev/null 2>&1
  rm -rf init
  mkdir init
  printf "create table note (body text);\ninsert into note (body) values ('one'), ('two');\n" > init/01-schema.sql
  printf '#!/bin/sh\npsql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" -c "insert into note (body) values (%s)"\n' "'three'" > init/02-seed.sh
  chmod +x init/02-seed.sh
  printf 'select count(*) from note;\n' > init/03-count.txt
  docker run -d --name t2a -e POSTGRES_PASSWORD=labpass -e POSTGRES_DB=app -v t2v:/var/lib/postgresql -v "$PWD/init:/docker-entrypoint-initdb.d" postgres:18 -c work_mem=11MB > /dev/null
  until docker exec t2a pg_isready -U postgres -h 127.0.0.1 -q > /dev/null 2>&1; do sleep 0.3; done
  docker exec t2a psql -U postgres -d app -tAc "select count(*) from note" > notes.txt
  docker logs t2a 2>&1 | grep -c 'running /docker-entrypoint-initdb.d' > log.txt
  docker logs t2a 2>&1 | grep -c 'ignoring /docker-entrypoint-initdb.d' >> log.txt
  docker exec t2a psql -U postgres -tAc "select current_setting('work_mem'), source from pg_settings where name = 'work_mem'" > source.txt
  docker rm -f t2a > /dev/null
  docker run -d --name t2b -e POSTGRES_PASSWORD=labpass -e POSTGRES_DB=app -v t2v:/var/lib/postgresql -v "$PWD/init:/docker-entrypoint-initdb.d" postgres:18 -c work_mem=11MB > /dev/null
  until docker exec t2b pg_isready -U postgres -h 127.0.0.1 -q > /dev/null 2>&1; do sleep 0.3; done
  docker logs t2b 2>&1 | grep -c 'running /docker-entrypoint-initdb.d' > second.txt
  docker rm -f t2b > /dev/null
  docker volume rm t2v > /dev/null
```

```task
id: pd-compose
title: "A compose file that waits for the database"
goal: |
  Write a compose file for one service with a published port, a tuned setting and a healthcheck, bring it up with the wait flag, prove it from outside the container, and take it down again. Write four files.

  1. `up.txt` -- one number, the exit status of the command that brought the project up.
  2. `health.txt` -- one word, the health status of the container while it was running.
  3. `db.txt` -- one line, the current database and the value of `shared_buffers`, read over the published port from this machine, separated by a vertical bar.
  4. `after.txt` -- two lines, how many containers and how many of the project's volumes are left afterwards.
folder: /home/learner/lab/pd-lab/task3
setup: |
  mkdir -p /home/learner/lab/pd-lab/task3
  rm -f /home/learner/lab/pd-lab/task3/up.txt /home/learner/lab/pd-lab/task3/health.txt /home/learner/lab/pd-lab/task3/db.txt /home/learner/lab/pd-lab/task3/after.txt
hints:
  - 'The service needs an image, the two environment variables, a ports entry for 5542, a named volume at /var/lib/postgresql, a command list and a healthcheck.'
  - 'A healthcheck test of CMD-SHELL with pg_isready and a short interval is enough, and the wait flag on up makes the command return only when it is healthy.'
  - 'The compose project is named after the directory, so the container is task3-db-1 and docker inspect reads its health.'
  - 'Take it down with the volume flag, then count with docker compose ps -a and docker volume ls filtered by name.'
checks:
  - name: the project came up healthy
    run: cd /home/learner/lab/pd-lab/task3 && test -s up.txt && cat up.txt
    expect: |
      0
  - name: the healthcheck passed
    run: cd /home/learner/lab/pd-lab/task3 && test -s health.txt && cat health.txt
    expect: |
      healthy
  - name: reachable from this machine with the setting applied
    run: cd /home/learner/lab/pd-lab/task3 && test -s db.txt && cat db.txt
    expect: |
      shop|160MB
  - name: nothing left behind
    run: cd /home/learner/lab/pd-lab/task3 && test -s after.txt && cat after.txt
    expect: |
      0
      0
solution: |
  cd /home/learner/lab/pd-lab/task3
  rm -f up.txt health.txt db.txt after.txt
  docker compose down -v > /dev/null 2>&1
  printf '%s\n' 'services:' '  db:' '    image: postgres:18' '    environment:' '      POSTGRES_PASSWORD: labpass' '      POSTGRES_DB: shop' '    ports:' '      - "5542:5432"' '    volumes:' '      - data:/var/lib/postgresql' '    command: ["-c", "shared_buffers=160MB"]' '    healthcheck:' '      test: ["CMD-SHELL", "pg_isready -U postgres -d shop"]' '      interval: 2s' '      timeout: 3s' '      retries: 15' '      start_period: 5s' 'volumes:' '  data:' > compose.yaml
  docker compose up -d --wait > /dev/null 2>&1; echo "$?" > up.txt
  docker inspect task3-db-1 --format '{{.State.Health.Status}}' > health.txt
  PGPASSWORD=labpass psql -h 127.0.0.1 -p 5542 -U postgres -d shop -w -tAc "select current_database(), current_setting('shared_buffers')" > db.txt
  docker compose down -v > /dev/null 2>&1
  docker compose ps -a --format '{{.Service}}' | wc -l | tr -d ' ' > after.txt
  docker volume ls --filter name=task3 -q | wc -l | tr -d ' ' >> after.txt
```
