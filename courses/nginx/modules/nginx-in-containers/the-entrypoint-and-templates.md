---
id: the-entrypoint-and-templates
title: "The entrypoint and its templates"
summary: "Every container of the official image starts with a shell script that runs the files in /docker-entrypoint.d and then hands over to nginx with exec. This lesson reads it line by line, runs it, watches the IPv6 listen script edit default.conf and skip a file it does not know, renders templates with the NGINX_ENVSUBST_* variables and the local resolvers, tunes worker_processes to a CPU quota, quiets the entrypoint, adds a script of its own, and keeps environment variables for njs with the env directive."
minutes: 40
objectives:
  - "Read the entrypoint: which commands it acts on, the order of /docker-entrypoint.d, .sh against .envsh, and exec"
  - "Say what the IPv6 listen script changes, and the five cases in which it changes nothing"
  - "Render templates into conf.d with NGINX_ENVSUBST_* and NGINX_LOCAL_RESOLVERS, and know what an unwritable output directory does"
  - "Tune worker_processes to a container's CPU quota with NGINX_ENTRYPOINT_WORKER_PROCESSES_AUTOTUNE"
  - "Add a script of your own, and quiet the entrypoint with NGINX_ENTRYPOINT_QUIET_LOGS"
  - "Keep environment variables for nginx's workers and njs with the env directive"
sources:
  - title: "docker-nginx: docker-entrypoint.sh"
    url: https://github.com/nginx/docker-nginx/blob/master/entrypoint/docker-entrypoint.sh
  - title: "docker-nginx: 10-listen-on-ipv6-by-default.sh"
    url: https://github.com/nginx/docker-nginx/blob/master/entrypoint/10-listen-on-ipv6-by-default.sh
  - title: "docker-nginx: 15-local-resolvers.envsh"
    url: https://github.com/nginx/docker-nginx/blob/master/entrypoint/15-local-resolvers.envsh
  - title: "docker-nginx: 20-envsubst-on-templates.sh"
    url: https://github.com/nginx/docker-nginx/blob/master/entrypoint/20-envsubst-on-templates.sh
  - title: "docker-nginx: 30-tune-worker-processes.sh"
    url: https://github.com/nginx/docker-nginx/blob/master/entrypoint/30-tune-worker-processes.sh
  - title: "Docker Hub: nginx (templates, quiet logs)"
    url: https://hub.docker.com/_/nginx
  - title: "nginx: the env directive"
    url: https://nginx.org/en/docs/ngx_core_module.html#env
  - title: "njs: process.env"
    url: https://nginx.org/en/docs/njs/reference.html#process
resources:
  - title: "Docker docs: Networking overview (DNS services)"
    url: https://docs.docker.com/engine/network/
    kind: docs
    note: "Why containers on a network you create resolve each other through 127.0.0.11, and those on the default bridge do not."
---

## The script every container starts with

[[config-management-and-testing]] read one part of the official image's start-up, the template step. Here is the whole of it. The image's `ENTRYPOINT` is `/docker-entrypoint.sh`, and the command (`nginx -g 'daemon off;'` unless you give another) arrives as its arguments. The script, from [docker-nginx](https://github.com/nginx/docker-nginx/blob/master/entrypoint/docker-entrypoint.sh), with its comments shortened:

```sh
set -e

entrypoint_log() {
    if [ -z "${NGINX_ENTRYPOINT_QUIET_LOGS:-}" ]; then
        echo "$@"
    fi
}

if [ "$1" = "nginx" ] || [ "$1" = "nginx-debug" ]; then
    if /usr/bin/find "/docker-entrypoint.d/" -mindepth 1 -maxdepth 1 -type f -print -quit 2>/dev/null | read v; then
        entrypoint_log "$0: /docker-entrypoint.d/ is not empty, will attempt to perform configuration"
        entrypoint_log "$0: Looking for shell scripts in /docker-entrypoint.d/"
        find "/docker-entrypoint.d/" -follow -type f -print | sort -V | while read -r f; do
            case "$f" in
                *.envsh)
                    if [ -x "$f" ]; then
                        entrypoint_log "$0: Sourcing $f";
                        . "$f"
                    else
                        entrypoint_log "$0: Ignoring $f, not executable";
                    fi
                    ;;
                *.sh)
                    if [ -x "$f" ]; then
                        entrypoint_log "$0: Launching $f";
                        "$f"
                    else
                        entrypoint_log "$0: Ignoring $f, not executable";
                    fi
                    ;;
                *) entrypoint_log "$0: Ignoring $f";;
            esac
        done
        entrypoint_log "$0: Configuration complete; ready for start up"
    else
        entrypoint_log "$0: No files found in /docker-entrypoint.d/, skipping configuration"
    fi
fi

exec "$@"
```

- **`[ "$1" = "nginx" ] || [ "$1" = "nginx-debug" ]`**: the configuration step runs only when the command starts with `nginx` or `nginx-debug`. `docker run nginx:1.31.8 cat ...` skips it and runs `cat` on the image as built.
- **`find ... | sort -V`**: every file in `/docker-entrypoint.d`, in version order, so the number in front of a name orders it: `10-` before `15-` before `20-` before `30-`. `-follow` follows links, so a linked or mounted file counts.
- **`*.sh`** files are run as programs, **`*.envsh`** files are sourced: read into the shell that runs the loop, so the variables they `export` reach every script after them. Either kind runs only if it is executable; anything else is ignored with a line saying so.
- **`set -e`**: a script that fails stops the entrypoint, and the container exits before nginx starts.
- **`exec "$@"`**: the shell replaces itself with the command. nginx takes the shell's process, PID 1 of the container, and gets the signals Docker sends (the fourth lesson of this module is about that).
- **`while` after a pipe** runs in a subshell, so what an `.envsh` exports reaches the later scripts but not nginx: the subshell ends before `exec`.

The image ships four files in `/docker-entrypoint.d`:

| File | Runs when | Does |
| --- | --- | --- |
| `10-listen-on-ipv6-by-default.sh` | Always | Adds `listen [::]:80;` to the packaged `default.conf` |
| `15-local-resolvers.envsh` | `NGINX_ENTRYPOINT_LOCAL_RESOLVERS` is set | Exports `NGINX_LOCAL_RESOLVERS`, the name servers of `/etc/resolv.conf` |
| `20-envsubst-on-templates.sh` | `/etc/nginx/templates` exists | Renders templates into `conf.d` |
| `30-tune-worker-processes.sh` | `NGINX_ENTRYPOINT_WORKER_PROCESSES_AUTOTUNE` is set | Sets `worker_processes` to the CPUs the container may use |

## Watch it run

Every container in this module joins a network named `lab` with the documentation range `192.0.2.0/24`, so the addresses in the output read the same on every machine (Docker would otherwise pick a private range of its own). Create it, and start a container:

```console runnable
$ docker network inspect lab > /dev/null 2>&1 || docker network create --subnet 192.0.2.0/24 lab
4b1e0d6a3c2f8e7d9a5b0c1d2e3f4a5b6c7d8e9f0a1b2c3d4e5f6a7b8c9d0e1f

$ docker image inspect nginx:1.31.8 > /dev/null 2>&1 || docker pull -q nginx:1.31.8

$ docker run -d --name web --network lab -p 127.0.0.1:8092:80 nginx:1.31.8
9c3f7a1e5b2d8c4f6a0e1b3d5c7e9f2a4b6c8d0e2f4a6b8c0d2e4f6a8b0c2d4e
```
<!-- capture: the network's id (only when it was created), nothing from the pull when the image is present, and the container id -->

- **`--network lab`** puts the container on that network; it gets an address from `192.0.2.0/24`, and Docker's DNS answers the names of the containers on it.
- **`-p 127.0.0.1:8092:80`** publishes the container's port 80 on the node's `127.0.0.1:8092`, and only there.
- **`-d`** runs it in the background and prints its id.

Wait until it answers, then read what it printed:

```console runnable
$ i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8092/ || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; docker logs web
/docker-entrypoint.sh: /docker-entrypoint.d/ is not empty, will attempt to perform configuration
/docker-entrypoint.sh: Looking for shell scripts in /docker-entrypoint.d/
/docker-entrypoint.sh: Launching /docker-entrypoint.d/10-listen-on-ipv6-by-default.sh
10-listen-on-ipv6-by-default.sh: info: Getting the checksum of /etc/nginx/conf.d/default.conf
10-listen-on-ipv6-by-default.sh: info: Enabled listen on IPv6 in /etc/nginx/conf.d/default.conf
/docker-entrypoint.sh: Sourcing /docker-entrypoint.d/15-local-resolvers.envsh
/docker-entrypoint.sh: Launching /docker-entrypoint.d/20-envsubst-on-templates.sh
/docker-entrypoint.sh: Launching /docker-entrypoint.d/30-tune-worker-processes.sh
/docker-entrypoint.sh: Configuration complete; ready for start up
2026/11/18 10:02:11 [notice] 1#1: using the "epoll" event method
2026/11/18 10:02:11 [notice] 1#1: nginx/1.31.8
2026/11/18 10:02:11 [notice] 1#1: built by gcc 14.2.0 (Debian 14.2.0-19)
2026/11/18 10:02:11 [notice] 1#1: OS: Linux 6.12.76-linuxkit
2026/11/18 10:02:11 [notice] 1#1: getrlimit(RLIMIT_NOFILE): 1048576:1048576
2026/11/18 10:02:11 [notice] 1#1: start worker processes
2026/11/18 10:02:11 [notice] 1#1: start worker process 29
2026/11/18 10:02:11 [notice] 1#1: start worker process 30
192.0.2.1 - - [18/Nov/2026:10:02:11 +0000] "GET / HTTP/1.1" 200 896 "-" "curl/8.18.0" "-"
```
<!-- capture: the entrypoint lines in order, nginx's notices (compiler, kernel, limit and worker count vary by machine), and the access line from 192.0.2.1 -->

- **The first nine lines** are the entrypoint's: the loop found the four files and ran three of them (`Launching`) and sourced one (`Sourcing`). 15, 20 and 30 printed nothing: none of them had anything to do.
- **`Getting the checksum` and `Enabled listen on IPv6`**: the 10 script changed `default.conf`, below.
- **The `[notice]` lines** are nginx's error log, at the `notice` level the image's `nginx.conf` sets, arriving on the container's standard error through the `error.log -> /dev/stderr` link. **`1#1`** is the master's PID, 1, as `exec` promised. One `start worker process` line per worker: `worker_processes auto` counts the CPUs the node has, not a limit the container was given.
- **The last line** is the access log, through `access.log -> /dev/stdout`: the readiness `curl`, from **`192.0.2.1`**, the `lab` network's gateway, through which Docker relays connections to published ports. 896 bytes is the welcome page.

## The IPv6 listen script

What it changed:

```console runnable
$ docker exec web head -n 4 /etc/nginx/conf.d/default.conf
server {
    listen       80;
    listen  [::]:80;
    server_name  localhost;
```

The second `listen` is new; the image's file has only the first. The script's own words ([10-listen-on-ipv6-by-default.sh](https://github.com/nginx/docker-nginx/blob/master/entrypoint/10-listen-on-ipv6-by-default.sh)) add it with `sed -i -E 's,listen       80;,listen       80;\n    listen  [::]:80;,'`, but only after five tests, each of which ends the script without a change:

| Test | Message when it stops |
| --- | --- |
| `/proc/net/if_inet6` exists: the kernel has IPv6 | `ipv6 not available` |
| `/etc/nginx/conf.d/default.conf` is a file | `... is not a file or does not exist` |
| `touch` can write it | `can not modify ... (read-only file system?)` |
| No `listen  [::]:80;` yet | `IPv6 listen already enabled` |
| Its checksum is the package's (`dpkg-query` on Debian, `apk manifest` on Alpine) | `... differs from the packaged version` |

The last test is the polite one: a `default.conf` you wrote, mounted or copied into the image, is never edited behind your back. A restarted container shows the fourth:

```console runnable
$ docker restart web > /dev/null; i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8092/ || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; docker logs web 2>/dev/null | grep 10-listen
/docker-entrypoint.sh: Launching /docker-entrypoint.d/10-listen-on-ipv6-by-default.sh
10-listen-on-ipv6-by-default.sh: info: Getting the checksum of /etc/nginx/conf.d/default.conf
10-listen-on-ipv6-by-default.sh: info: Enabled listen on IPv6 in /etc/nginx/conf.d/default.conf
/docker-entrypoint.sh: Launching /docker-entrypoint.d/10-listen-on-ipv6-by-default.sh
10-listen-on-ipv6-by-default.sh: info: IPv6 listen already enabled
```
<!-- capture: the first start's two lines, then the restart's "already enabled" -->

- **`docker restart`** stops and starts the same container: its files, including the edited `default.conf`, are kept.
- **`docker logs web 2>/dev/null`** keeps only what the container wrote to standard output, where the entrypoint's `echo` lines go; nginx's notices were on standard error.

Which commands go through all this:

```console runnable
$ docker run --rm --network lab nginx:1.31.8 nginx -t
/docker-entrypoint.sh: /docker-entrypoint.d/ is not empty, will attempt to perform configuration
/docker-entrypoint.sh: Looking for shell scripts in /docker-entrypoint.d/
/docker-entrypoint.sh: Launching /docker-entrypoint.d/10-listen-on-ipv6-by-default.sh
10-listen-on-ipv6-by-default.sh: info: Getting the checksum of /etc/nginx/conf.d/default.conf
10-listen-on-ipv6-by-default.sh: info: Enabled listen on IPv6 in /etc/nginx/conf.d/default.conf
/docker-entrypoint.sh: Sourcing /docker-entrypoint.d/15-local-resolvers.envsh
/docker-entrypoint.sh: Launching /docker-entrypoint.d/20-envsubst-on-templates.sh
/docker-entrypoint.sh: Launching /docker-entrypoint.d/30-tune-worker-processes.sh
/docker-entrypoint.sh: Configuration complete; ready for start up
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ docker run --rm --network lab -e NGINX_ENTRYPOINT_QUIET_LOGS=1 nginx:1.31.8 nginx -t
nginx: the configuration file /etc/nginx/nginx.conf syntax is ok
nginx: configuration file /etc/nginx/nginx.conf test is successful

$ docker run --rm --network lab nginx:1.31.8 cat /etc/nginx/conf.d/default.conf | head -n 3
server {
    listen       80;
    server_name  localhost;
```
<!-- capture: the full entrypoint run before nginx -t, the quiet run, and the unchanged file under cat -->

- **`nginx -t`** starts with `nginx`, so the scripts run first, and then `exec` runs the test in their place. The test sees the configuration a real start would see.
- **`NGINX_ENTRYPOINT_QUIET_LOGS=1`** silences every `entrypoint_log` line; nginx's own output stays. Any value works: the script tests only that it is not empty. The image has had this verbose entrypoint, and the switch, since its 1.19.0 release.
- **`cat`** is not `nginx`: no script ran, so the file is the image's, without the IPv6 line.

## A script of your own

Any executable `.sh` or `.envsh` file in `/docker-entrypoint.d` runs in its turn. A pair that writes a version page, with a default set by the first for the second:

```sh runnable
mkdir -p ~/lab/entry
tee ~/lab/entry/25-defaults.envsh > /dev/null <<'EOF'
# sourced: a default for the scripts that run after this one
: "${SITE_ENV:=dev}"
export SITE_ENV
EOF
tee ~/lab/entry/40-version.sh > /dev/null <<'EOF'
#!/bin/sh
set -eu
echo "40-version.sh: writing version.txt for $SITE_ENV"
echo "built for $SITE_ENV" > /usr/share/nginx/html/version.txt
EOF
chmod +x ~/lab/entry/25-defaults.envsh ~/lab/entry/40-version.sh
```

- **`: "${SITE_ENV:=dev}"`** gives `SITE_ENV` the value `dev` when it is unset or empty; `:` is the shell's do-nothing command, there only so the expansion happens.
- **`export`** in a sourced file puts the variable into the environment of the scripts launched after it. A `.sh` file could not do this: it runs as a child, and a child cannot change its parent's variables.
- **`chmod +x`**: both must be executable, the sourced one too, or the entrypoint ignores them.

Mount the two files into the image's folder, one by one:

```console runnable
$ docker run -d --name entry --network lab -p 127.0.0.1:8093:80 -v ~/lab/entry/25-defaults.envsh:/docker-entrypoint.d/25-defaults.envsh:ro -v ~/lab/entry/40-version.sh:/docker-entrypoint.d/40-version.sh:ro nginx:1.31.8 > /dev/null; i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8093/ || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; docker logs entry 2>/dev/null | grep -E '25-|40-'; curl -sS -m 10 http://127.0.0.1:8093/version.txt
/docker-entrypoint.sh: Sourcing /docker-entrypoint.d/25-defaults.envsh
/docker-entrypoint.sh: Launching /docker-entrypoint.d/40-version.sh
40-version.sh: writing version.txt for dev
built for dev

$ docker rm -f entry > /dev/null; docker run -d --name entry --network lab -p 127.0.0.1:8093:80 -e SITE_ENV=prod -v ~/lab/entry/25-defaults.envsh:/docker-entrypoint.d/25-defaults.envsh:ro -v ~/lab/entry/40-version.sh:/docker-entrypoint.d/40-version.sh:ro nginx:1.31.8 > /dev/null; i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8093/ || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://127.0.0.1:8093/version.txt
built for prod
```
<!-- capture: the two scripts run between 20 and 30 in sort order, and version.txt says dev, then prod -->

- **`-v FILE:/docker-entrypoint.d/NAME:ro`** mounts each file beside the image's four. Mounting a folder on `/docker-entrypoint.d` itself would hide the four, the IPv6 and template steps with them.
- **`25-` and `40-`** sort between the image's files, so the default exists before 30 and 40 run.
- **`-e SITE_ENV=prod`** sets the variable for the container, and `:=` keeps a value that is already there.

In an image of your own, `COPY` the scripts into `/docker-entrypoint.d` instead; the last lesson builds images.

```console runnable
$ docker rm -f entry web > /dev/null
```

## Templates

The template step, which [[config-management-and-testing]] read, does this: every file under `/etc/nginx/templates` (`NGINX_ENVSUBST_TEMPLATE_DIR`) ending in `.template` (`NGINX_ENVSUBST_TEMPLATE_SUFFIX`) is rendered by `envsubst` into `/etc/nginx/conf.d` (`NGINX_ENVSUBST_OUTPUT_DIR`) with the suffix removed, and only variables defined in the container's environment are replaced, so `$host` survives. Two templates, a site and a resolver line:

```sh runnable
mkdir -p ~/lab/tpl/templates
tee ~/lab/tpl/templates/default.conf.template > /dev/null <<'EOF'
server {
    listen       80;
    server_name  ${SITE_NAME};

    location / {
        default_type text/plain;
        return 200 "site ${SITE_NAME}, color ${SITE_COLOR}, host $host\n";
    }
}
EOF
tee ~/lab/tpl/templates/resolver.conf.template > /dev/null <<'EOF'
resolver ${NGINX_LOCAL_RESOLVERS} valid=5s ipv6=off;
EOF
```

- **`default.conf.template`** renders to `conf.d/default.conf`, so it replaces the image's server.
- **`${NGINX_LOCAL_RESOLVERS}`** comes from `15-local-resolvers.envsh` when `NGINX_ENTRYPOINT_LOCAL_RESOLVERS` is set: the `nameserver` lines of the container's `/etc/resolv.conf`, separated by spaces, IPv6 ones in brackets. It is an `.envsh` precisely so that its export reaches the template step after it.

```console runnable
$ docker run -d --name tpl --network lab -p 127.0.0.1:8093:80 -e SITE_NAME=shop.example.test -e SITE_COLOR=green -e NGINX_ENTRYPOINT_LOCAL_RESOLVERS=1 -v ~/lab/tpl/templates:/etc/nginx/templates:ro nginx:1.31.8 > /dev/null; i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8093/ || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; docker logs tpl 2>/dev/null | grep -E 'envsubst on|IPv6'
10-listen-on-ipv6-by-default.sh: info: Enabled listen on IPv6 in /etc/nginx/conf.d/default.conf
20-envsubst-on-templates.sh: Running envsubst on /etc/nginx/templates/default.conf.template to /etc/nginx/conf.d/default.conf
20-envsubst-on-templates.sh: Running envsubst on /etc/nginx/templates/resolver.conf.template to /etc/nginx/conf.d/resolver.conf

$ curl -sS -m 10 http://127.0.0.1:8093/; docker exec tpl cat /etc/nginx/conf.d/resolver.conf; docker exec tpl grep -c 'listen  \[::\]' /etc/nginx/conf.d/default.conf
site shop.example.test, color green, host 127.0.0.1
resolver 127.0.0.11 valid=5s ipv6=off;
0
```
<!-- capture: the two render lines, the answer, the resolver line with 127.0.0.11, and no IPv6 listen in the rendered default.conf -->

- **`Running envsubst on ... to ...`**, one line per template.
- **The answer** has both values from the environment, and `$host` as nginx's variable: `127.0.0.1`, from the request's `Host` header without its port.
- **`resolver 127.0.0.11`**: on a network you create, Docker writes its embedded DNS server, `127.0.0.11`, into every container's `resolv.conf`. The last lesson uses that address for names that change.
- **No IPv6 listen**: the 10 script ran first and edited the image's `default.conf`, then the template step overwrote it with the rendered file. A template that replaces `default.conf` carries its own `listen [::]:80;` if it wants one.

A variable the template uses but the environment does not set stays as `${NAME}`, and nginx reads that as one of its own variables:

```console runnable
$ docker run --rm --network lab -e SITE_NAME=shop.example.test -e NGINX_ENTRYPOINT_LOCAL_RESOLVERS=1 -v ~/lab/tpl/templates:/etc/nginx/templates:ro nginx:1.31.8 2>&1 | grep emerg
2026/11/18 10:06:40 [emerg] 1#1: unknown "SITE_COLOR" variable
nginx: [emerg] unknown "SITE_COLOR" variable
```
<!-- capture: the unknown variable error, once in the error log and once on standard error; the container exits -->

The container exits at once, which is the better failure: a server that starts with an empty value is harder to notice. Twice the same error: once through the error log file, which is standard error here, and once as nginx's own `nginx: [emerg]` line to standard error, which it writes for errors at `warn` and above when the log is not that very descriptor.

And when the output directory cannot be written, a `:ro` mount on `conf.d` for example:

```console runnable
$ mkdir -p ~/lab/tpl/conf; docker run --rm --network lab -e SITE_NAME=shop.example.test -e SITE_COLOR=green -e NGINX_ENTRYPOINT_LOCAL_RESOLVERS=1 -v ~/lab/tpl/templates:/etc/nginx/templates:ro -v ~/lab/tpl/conf:/etc/nginx/conf.d:ro nginx:1.31.8 nginx -t 2>&1 | grep -E 'ERROR|successful'
20-envsubst-on-templates.sh: ERROR: /etc/nginx/templates exists, but /etc/nginx/conf.d is not writable
nginx: configuration file /etc/nginx/nginx.conf test is successful
```
<!-- capture: the ERROR line from the template step, and the test that still passes -->

The script logs `ERROR` and returns 0, so the start goes on, with whatever `conf.d` held: here nothing, a server with no site at all. Give the output a writable place, or set `NGINX_ENVSUBST_OUTPUT_DIR` to a folder that is writable and included.

The other settings of the step:

- **`NGINX_ENVSUBST_FILTER`**, a regular expression for `awk`: only variables whose names match are replaced. `^SITE_` leaves even `${PATH}` in a template alone.
- **Stream templates**: files ending in `.stream-template` (`NGINX_ENVSUBST_STREAM_TEMPLATE_SUFFIX`) go to `/etc/nginx/stream-conf.d` (`NGINX_ENVSUBST_STREAM_OUTPUT_DIR`), and the script appends `stream { include /etc/nginx/stream-conf.d/*.conf; }` to `nginx.conf`. If `nginx.conf` already has a `stream` block, it logs that you should add that `include` yourself, and leaves the file alone.
- **Subfolders** of the template folder are kept: `templates/sites/a.conf.template` becomes `conf.d/sites/a.conf`, which the stock `include conf.d/*.conf` does not read.

```console runnable
$ docker rm -f tpl > /dev/null
```

## Workers and a CPU quota

[[performance-tuning]] showed that `worker_processes auto` counts the host's CPUs even when a quota allows fewer, and that the count should then be the quota rounded up. The 30 script does that when asked:

```console runnable
$ docker run -d --name tuned --network lab --cpus 1.5 -e NGINX_ENTRYPOINT_WORKER_PROCESSES_AUTOTUNE=1 nginx:1.31.8 > /dev/null; i=0; until docker logs tuned 2>&1 | grep -q 'start worker process' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; docker exec tuned grep -A 2 '^# Commented out' /etc/nginx/nginx.conf; docker top tuned -o pid,args | grep -c 'worker process'
# Commented out by 30-tune-worker-processes.sh on Tue Nov 18 10:08:02 UTC 2026
#worker_processes  auto;
worker_processes 2;
2
```
<!-- capture: the commented-out line, worker_processes 2 for a quota of 1.5 CPUs, and two workers -->

- **`--cpus 1.5`** gives the container a CFS quota of 150 ms of CPU time per 100 ms period, in the cgroup's `cpu.max`.
- **The script** takes the smallest of five counts: the CPUs online, the cgroup v1 cpuset and quota, and the cgroup v2 `cpuset.cpus.effective` and `cpu.max` quota, rounding a quota up: 1.5 becomes **2**.
- **It edits `nginx.conf`** with `sed -i.bak`, keeping the old line as a comment and a backup, `nginx.conf.bak`. So `nginx.conf` must be writable: a read-only one gets `error: can not modify /etc/nginx/nginx.conf (read-only file system?)` on standard error, and `auto` stays.
- **`docker top tuned -o pid,args`** lists the container's processes as the node's `ps` sees them; two lines are workers.

```console runnable
$ docker rm -f tuned > /dev/null
```

## Environment variables: env

A container is configured through its environment, so it is tempting to read variables from nginx itself. nginx removes them. [`env`](https://nginx.org/en/docs/ngx_core_module.html#env), in ngx_core_module:

| Syntax | Default | Context |
| --- | --- | --- |
| `env variable[=value];` | `env TZ;` | `main` |

"By default, nginx removes all environment variables inherited from its parent process except the TZ variable. This directive allows preserving some of the inherited variables, changing their values, or creating new environment variables." The variables kept are then inherited during a live upgrade of the program, used by the perl module, and used by worker processes. The docs add that libraries often read their variables only when they start, before `env` can set them, and that the `NGINX` variable is nginx's own, for upgrades, and not to be set.

Where it shows: njs's [`process.env`](https://nginx.org/en/docs/njs/reference.html#process) "Returns an object containing the user environment", the environment of the worker running the script. A configuration that loads njs, keeps one variable and not the other:

```sh runnable
mkdir -p ~/lab/env
tee ~/lab/env/nginx.conf > /dev/null <<'EOF'
load_module modules/ngx_http_js_module.so;

env APP_COLOR;

events {}

http {
    js_engine qjs;
    js_path /etc/nginx/njs/;
    js_import main.js;
    js_set $app_color main.color;
    js_set $app_region main.region;

    server {
        listen 80;
        default_type text/plain;
        return 200 "color=$app_color region=$app_region\n";
    }
}
EOF
tee ~/lab/env/main.js > /dev/null <<'EOF'
function color(r) {
    return process.env.APP_COLOR || 'unset';
}

function region(r) {
    return process.env.APP_REGION || 'unset';
}

export default { color, region };
EOF
```

- **`load_module modules/ngx_http_js_module.so;`**: njs is installed in the image but not loaded, as on the node; [[njs-scripting]] loads it the same way. Here the whole `nginx.conf` is ours, mounted over the image's.
- **`env APP_COLOR;`** keeps `APP_COLOR` for the workers; `APP_REGION` gets no such line.
- **`js_engine qjs;`** picks the QuickJS engine, as every njs lesson in this course does; `process` is available on it.
- **`js_set $app_color main.color;`** makes a variable whose value is what `color()` returns, read when the `return` line needs it.
- **No `error_log`, `pid` or `user`**: the compiled-in defaults are the package's, `/var/log/nginx/error.log` (standard error here), `/run/nginx.pid` and the user `nginx`.

```console runnable
$ docker run -d --name envtest --network lab -p 127.0.0.1:8094:80 -e APP_COLOR=green -e APP_REGION=eu -v ~/lab/env/nginx.conf:/etc/nginx/nginx.conf:ro -v ~/lab/env/main.js:/etc/nginx/njs/main.js:ro nginx:1.31.8 > /dev/null; i=0; until curl -s -m 2 -o /dev/null http://127.0.0.1:8094/ || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done; curl -sS -m 10 http://127.0.0.1:8094/
color=green region=unset
```
<!-- capture: APP_COLOR reaches njs, APP_REGION does not -->

Both variables were in the container's environment and in the master's; only the one named by `env` reached the worker. The fix is one line, `env APP_REGION;`, or `env APP_REGION=eu;` to set a value from the configuration itself. A template is often the better tool: it puts the value into the configuration before nginx starts, where every directive can use it, and `env` is for code that reads the environment at run time, njs and perl.

```console runnable
$ docker rm -f envtest > /dev/null
```

```mistakes
- **Running `docker run nginx:1.31.8 sh` to look at the configuration a container will have.** The scripts run only for `nginx` and `nginx-debug`; use `docker exec` on a running container, or run `nginx -T` as the command.
- **Mounting a folder on `/docker-entrypoint.d`.** It hides the image's scripts; mount files, or `COPY` them.
- **A script without the executable bit.** The entrypoint ignores it with one line in the log.
- **A template that replaces `default.conf` and expects IPv6.** The 10 script edited the file before the template replaced it; write the `listen [::]:80;` yourself.
- **`conf.d` mounted read-only with templates.** The step logs `ERROR` and nginx starts without your server.
- **Reading `${NAME}` with njs's `process.env` and no `env NAME;`.** nginx clears the environment; only `TZ` and what `env` names remain.
```

## Practice

```quiz
id: et-cat
question: "`docker run --rm nginx:1.31.8 cat /etc/nginx/conf.d/default.conf` shows no `listen [::]:80;`, but the running container's file has it. Why?"
options:
  - "The running container uses a different image"
  - text: "The entrypoint runs the /docker-entrypoint.d scripts only when the command is nginx or nginx-debug"
    correct: true
  - "cat cannot read the line"
  - "The IPv6 script runs after nginx starts"
explain: "With any other command the script goes straight to `exec`."
```

```quiz
id: et-envsh
question: "Why is the local resolvers file an `.envsh` and not an `.sh`?"
options:
  - text: "It is sourced into the entrypoint's loop, so the NGINX_LOCAL_RESOLVERS it exports reaches the template step after it"
    correct: true
  - "Only .envsh files may read /etc/resolv.conf"
  - "So that nginx itself sees the variable"
  - "Because .sh files run after nginx starts"
explain: "A `.sh` file runs as a child and cannot change its parent's environment. nginx does not see it either: the loop runs in a subshell."
```

```quiz
id: et-ipv6
question: "You mount your own `default.conf` into `conf.d` read-write. What does the IPv6 script do?"
options:
  - "Adds `listen [::]:80;` to it"
  - text: "Nothing: its checksum differs from the packaged file's, and the script says so"
    correct: true
  - "Replaces it with the packaged file"
  - "Stops the container"
explain: "It edits only the file the package installed, unchanged."
```

```quiz
id: et-ro
question: "Templates are mounted at /etc/nginx/templates, and conf.d is mounted read-only. What happens?"
options:
  - "The container refuses to start"
  - "The templates are rendered into /tmp"
  - text: "The template step logs ERROR and returns 0; nginx starts with what conf.d already held"
    correct: true
  - "envsubst writes into the read-only mount anyway"
explain: "Set NGINX_ENVSUBST_OUTPUT_DIR to a writable folder that nginx.conf includes, or leave conf.d writable."
```

```quiz
id: et-tune
question: "A container runs with `--cpus 2.5` and `NGINX_ENTRYPOINT_WORKER_PROCESSES_AUTOTUNE=1` on a 16-CPU host. How many workers?"
options:
  - "16"
  - "2"
  - text: "3"
    correct: true
  - "1"
explain: "The script takes the smallest count and rounds a quota up."
```

```quiz
id: et-env
question: "A container has `-e API_URL=...`, and njs's `process.env.API_URL` is undefined in a request handler. What is missing?"
options:
  - "`js_engine qjs;`"
  - text: "`env API_URL;` in the main context of nginx.conf"
    correct: true
  - "An `.envsh` that exports it"
  - "`--init`"
explain: "nginx removes every inherited variable except TZ from its workers; `env` keeps one."
```

```task
id: et-site
title: A site from a template
goal: |
  Start a container named `site` from `nginx:1.31.8`, published on `127.0.0.1:8095`, whose `/` answers exactly `site shop, host 127.0.0.1` for `curl http://127.0.0.1:8095/`. The word `shop` must come from the container's environment variable `SITE_NAME`, rendered by the image's own template step from a template you keep under `~/lab/site/`; the host part must be nginx's `$host`.
setup: |
  @include shared/nginx-image.sh
  @include shared/network.sh
  docker rm -f site > /dev/null 2>&1
  mkdir -p /home/learner/lab/site
  true
hints:
  - "A file `~/lab/site/templates/default.conf.template` mounted with `-v ~/lab/site/templates:/etc/nginx/templates:ro` becomes `conf.d/default.conf`."
  - "In the template, `return 200 \"site ${SITE_NAME}, host $host\\n\";` inside `location /`, with `default_type text/plain;`."
  - "`docker run -d --name site -p 127.0.0.1:8095:80 -e SITE_NAME=shop -v ... nginx:1.31.8`; `docker logs site` shows the render line or an error."
checks:
  - name: 127.0.0.1:8095 answers site shop, host 127.0.0.1
    run: curl -sS -m 5 http://127.0.0.1:8095/ 2>&1
    expect: site shop, host 127.0.0.1
    within: 30
  - name: The container's environment has SITE_NAME=shop
    run: docker inspect -f '{{range .Config.Env}}{{println .}}{{end}}' site 2>&1 | grep -x 'SITE_NAME=shop' || echo "SITE_NAME=shop is not in site's environment"
    expect: SITE_NAME=shop
  - name: The image's template step rendered a file from /etc/nginx/templates
    run: docker logs site 2>/dev/null | grep -q 'Running envsubst on /etc/nginx/templates/' && echo rendered || echo "no 'Running envsubst' line in docker logs site"
    expect: rendered
  - name: No placeholder is left in the configuration nginx loaded
    run: |
      out=$(docker exec site nginx -T 2>/dev/null) || { echo "nginx -T failed in site"; exit 0; }
      printf '%s\n' "$out" | grep -c 'SITE_NAME'
    expect: "0"
solution: |
  mkdir -p ~/lab/site/templates
  tee ~/lab/site/templates/default.conf.template > /dev/null <<'EOF'
  server {
      listen 80;
      location / {
          default_type text/plain;
          return 200 "site ${SITE_NAME}, host $host\n";
      }
  }
  EOF
  docker run -d --name site -p 127.0.0.1:8095:80 -e SITE_NAME=shop -v ~/lab/site/templates:/etc/nginx/templates:ro nginx:1.31.8
```
