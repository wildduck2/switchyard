---
id: the-packages
title: The packages and the files
summary: "Find out where this server came from and what it installed: Redis's own apt repository, the three packages, the binaries and the links between them, the module files, the configuration, the data and the log. Then see the other ways to install Redis and what each one gives you."
minutes: 30
objectives:
  - Name the ways to install Redis Open Source and what each gives you
  - Read where a package came from with `apt-cache policy`, and what it installed with `dpkg -L`
  - Tell the server, the client and the tools apart, and see that two of the tools are the server
  - Find the configuration, data, log and module files of a packaged server
  - Say what changes on ARM machines, which this sandbox is
sources:
  - title: "Redis Open Source: operate"
    url: https://redis.io/docs/latest/operate/oss_and_stack/
  - title: "Install Redis Open Source"
    url: https://redis.io/docs/latest/operate/oss_and_stack/install/
  - title: "Manage Redis"
    url: https://redis.io/docs/latest/operate/oss_and_stack/management/
  - title: "ARM support"
    url: https://redis.io/docs/latest/operate/oss_and_stack/reference/arm/
resources:
  - title: "Redis apt repository"
    url: https://packages.redis.io/deb
    kind: reference
    note: "The repository this sandbox installs from, with a build for each supported Ubuntu and Debian release."
---

## Ways to install Redis

The docs' [install pages](https://redis.io/docs/latest/operate/oss_and_stack/install/) list the ways to get Redis Open Source:

- **Redis's apt or rpm repository** for Ubuntu, Debian, Rocky and Alma Linux. The packages carry the server with every built-in module, and they follow Redis's own releases. This sandbox uses it.
- **Your distribution's own package**, such as Ubuntu's `redis-server`. It is often a release or two behind, and some distributions ship Valkey under the Redis name since the 2024 licence change.
- **The Docker image** `redis:8.10.3` on Docker Hub, which the System Design course uses.
- **Homebrew** on macOS, and **Snap**.
- **A source build**: `make` in a checkout, with `BUILD_WITH_MODULES=yes` to build the modules too, which needs a Rust and C++ toolchain.
- **Windows** has no native build: it runs Redis inside WSL or Docker.

Whichever you choose, the server is the same program and answers the same commands.

## Where this one came from

`apt-cache policy` says which version is installed and which repository it came from:

```console runnable
$ apt-cache policy redis-server | head -6
redis-server:
  Installed: 6:8.10.3-1rl1~resolute1
  Candidate: 6:8.10.3-1rl1~resolute1
  Version table:
 *** 6:8.10.3-1rl1~resolute1 100
        100 /var/lib/dpkg/status
```

The installed version is `6:8.10.3-1rl1~resolute1`: epoch 6, upstream version 8.10.3, Redis's first package build (`1rl1`) for `resolute`, Ubuntu 26.04. The version table shows only `/var/lib/dpkg/status`, the record of what is installed, because this sandbox keeps apt's package lists in a cache of its own. The repository itself is named in apt's sources:

```console runnable
$ cat /etc/apt/sources.list.d/redis.sources
Types: deb
URIs: https://packages.redis.io/deb
Suites: resolute
Components: main
Signed-By: /etc/apt/keyrings/redis.asc
```

`URIs` is Redis's repository, `Suites: resolute` picks the build for Ubuntu 26.04, and `Signed-By` is the key apt checks every package against.

Three packages make up the install:

```console runnable
$ dpkg -l 'redis*' | grep '^.i'
hi  redis-sentinel 6:8.10.3-1rl1~resolute1 arm64        Persistent key-value database with network interface (monitoring)
hi  redis-server   6:8.10.3-1rl1~resolute1 arm64        Persistent key-value database with network interface
hi  redis-tools    6:8.10.3-1rl1~resolute1 arm64        Persistent key-value database with network interface (client)
```

- **`redis-server`** is the server, its configuration, its module files and its service units.
- **`redis-tools`** is `redis-cli`, `redis-benchmark`, `redis-check-rdb` and `redis-check-aof`.
- **`redis-sentinel`** is the configuration and service for Sentinel, the high-availability monitor.

The first column is `hi`: **h**eld and **i**nstalled. The sandbox holds them, so an `apt upgrade` leaves them at the version the lessons were captured on. Redis's repository also has a package called just `redis`, empty, which depends on the server and the tools, so `apt install redis` gets everything; this sandbox names the three instead.

## What the server package installed

```console runnable
$ dpkg -L redis-server | grep -E '/bin/|/default/|logrotate.d/|\.(conf|so|service)$'
/etc/default/redis-server
/etc/logrotate.d/redis-server
/etc/redis/redis.conf
/usr/bin/redis-server
/usr/lib/redis/modules/redisbloom.so
/usr/lib/redis/modules/redisearch.so
/usr/lib/redis/modules/redistimeseries.so
/usr/lib/redis/modules/rejson.so
/usr/lib/systemd/system/redis-server.service
/usr/lib/systemd/system/redis-server@.service
```

- **`/usr/bin/redis-server`** is the server.
- **`/etc/redis/redis.conf`** is its configuration. The next lessons read it.
- **`/etc/default/redis-server`** holds options for the service script on systems that use it.
- **`/etc/logrotate.d/redis-server`** rotates the log.
- **`/usr/lib/redis/modules/*.so`** are the query engine, JSON, time series and the probabilistic types. The configuration loads them, so you never have to.
- **`redis-server.service`** and **`redis-server@.service`** are systemd units: the plain one runs `/etc/redis/redis.conf`, and the template runs `/etc/redis/redis-NAME.conf` for `redis-server@NAME`, which is how one machine runs several servers. This sandbox does not run systemd, so it starts the server itself.

The data and the log are not files the package lists, because the server makes them:

```console runnable
$ ls -l /var/lib/redis /var/log/redis
/var/lib/redis:
total 3888
-rw-r--r-- 1 redis redis 3981070 Nov 13 08:25 dump.rdb

/var/log/redis:
total 8
-rw-r--r-- 1 redis redis 6395 Nov 13 08:55 redis-server.log
```

`dump.rdb` in `/var/lib/redis` is the snapshot with the lab data in it, which the server loaded when it started. `redis-server.log` is the log. Both belong to the user `redis`, which the package created to run the server as. You are in the `redis` group in this sandbox, so you can read them without `sudo`.

## The tools are partly the server

```console runnable
$ ls -l /usr/bin/redis-*
-rwxr-xr-x 1 root root  855248 Oct 26 12:06 /usr/bin/redis-benchmark
lrwxrwxrwx 1 root root      12 Oct 26 12:06 /usr/bin/redis-check-aof -> redis-server
lrwxrwxrwx 1 root root      12 Oct 26 12:06 /usr/bin/redis-check-rdb -> redis-server
-rwxr-xr-x 1 root root 1254248 Oct 26 12:06 /usr/bin/redis-cli
lrwxrwxrwx 1 root root      12 Oct 26 12:06 /usr/bin/redis-sentinel -> redis-server
-rwxr-xr-x 1 root root 4407912 Oct 26 12:06 /usr/bin/redis-server
```

`redis-check-aof`, `redis-check-rdb` and `redis-sentinel` are not programs of their own: they are links to `redis-server`. The server looks at the name it was started as: as `redis-check-rdb` it reads and checks a snapshot file instead of serving, and as `redis-sentinel` it runs as a Sentinel. `redis-cli` and `redis-benchmark` are separate programs. Each has its own lesson.

```console runnable
$ redis-server --version
Redis server v=8.10.3 sha=00000000:1 malloc=jemalloc-5.3.0 bits=64 build=6d77dcbd14a06edb

$ redis-cli --version
redis-cli 8.10.3
```

`--version` prints the version, the git commit (`sha=00000000` for a release build from a tarball), the memory allocator and the build id. `malloc=jemalloc-5.3.0` matters later: jemalloc is the allocator Redis is built and tuned for, and the memory module reads its statistics.

## ARM

This sandbox runs on 64-bit ARM, `aarch64`. Redis supports ARM fully, and the docs' [ARM page](https://redis.io/docs/latest/operate/oss_and_stack/reference/arm/) notes the differences. On 64-bit ARM there are none that a user sees. The old caveats were for 32-bit ARM boards such as early Raspberry Pis, where memory was small and unaligned access was slow. The packages build the same server for `arm64` and `amd64`.

```console runnable
$ redis-cli INFO server | grep -E '^(os|arch_bits|gcc_version):'
os:Linux 6.12.76-linuxkit aarch64
arch_bits:64
gcc_version:15.2.0
```

## The management pages

The docs' [management section](https://redis.io/docs/latest/operate/oss_and_stack/management/) collects the pages for running Redis yourself: configuration, persistence, replication, Sentinel, scaling with Cluster, security, optimization, debugging and troubleshooting. Each part of this course from part 8 on follows one of them.

```mistakes
- **Installing Ubuntu's `redis-server` and expecting the modules.** A distribution's own package may lack the query engine and JSON, or be Valkey. `MODULE LIST` tells you.
- **Looking for `redis-check-rdb` or `redis-sentinel` as programs of their own.** They are links to `redis-server`, which changes what it does by the name it was started as.
- **Editing the data directory's files while the server runs.** `dump.rdb` is written by the server, and it writes it again on its next save. Stop the server, or use the server's commands.
- **Expecting `systemctl start redis-server` to work in every container.** A container without systemd starts the server some other way, as this one does.
```

## Practice

```quiz
id: pkg-check-rdb
question: What is /usr/bin/redis-check-rdb on this machine?
options:
  - A Python script that parses dump.rdb
  - text: A link to redis-server, which checks a snapshot when it runs under that name
    correct: true
  - A copy of redis-cli with an extra option
  - A systemd unit
explain: ls -l shows redis-check-aof and redis-check-rdb pointing at redis-server, which looks at the name it was run as.
```

```quiz
id: pkg-template-unit
question: What is redis-server@.service for?
options:
  - It restarts the server when it crashes
  - text: Running several servers on one machine, each from its own /etc/redis/redis-NAME.conf
    correct: true
  - Running the server as a different user
  - Running Sentinel
explain: A systemd template unit takes the text after @ as an instance name, so redis-server@cache runs the server with redis-cache.conf.
```

```task
id: pkg-files
title: Which package owns it?
goal: |
  Write the name of the package that installed `/usr/bin/redis-cli`, and then the one that installed `/usr/lib/redis/modules/rejson.so`, to `~/lab/owners.txt`: two lines, each just a package name.
setup: mkdir -p /home/learner/lab
hints:
  - '`dpkg -S path` prints `package: path` for the package that installed a file.'
  - '`cut -d: -f1` keeps the part before the colon.'
checks:
  - name: owners.txt names the two packages
    run: cat /home/learner/lab/owners.txt
    expect: |
      redis-tools
      redis-server
solution: |
  dpkg -S /usr/bin/redis-cli | cut -d: -f1 > ~/lab/owners.txt
  dpkg -S /usr/lib/redis/modules/rejson.so | cut -d: -f1 >> ~/lab/owners.txt
  cat ~/lab/owners.txt
```

```task
id: pkg-allocator
title: Name the allocator
goal: |
  Write the memory allocator the server was built with, as `redis-server --version` names it after `malloc=`, to `~/lab/malloc.txt`, such as `libc` or `jemalloc-1.2.3`.
setup: mkdir -p /home/learner/lab
hints:
  - '`redis-server --version` prints one line of `key=value` fields.'
  - '`grep -o "malloc=[^ ]*"` picks out one field, and `cut -d= -f2` keeps its value.'
checks:
  - name: malloc.txt names the allocator
    run: cat /home/learner/lab/malloc.txt
    expect: jemalloc-5.3.0
solution: |
  redis-server --version | grep -o 'malloc=[^ ]*' | cut -d= -f2 > ~/lab/malloc.txt
  cat ~/lab/malloc.txt
```
