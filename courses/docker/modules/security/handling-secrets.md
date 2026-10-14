---
id: handling-secrets
title: Handling secrets
summary: "Passwords and keys end up in the strangest places: the container's configuration, /proc, child processes, committed images, the host's process table, logs, the event stream, image layers and build history. Find a secret in each, then hand secrets over as files: read-only bind mounts, Compose secrets from files and environment variables (with their owner and mode traps), and the _FILE convention, traced through the PostgreSQL entrypoint and added to your own code."
minutes: 41
objectives:
  - Find a secret passed with -e in docker inspect, /proc, child processes, exec sessions, committed images and the host's process table
  - Find secrets leaked through logs, events, COPY, deleted files, build arguments and ENV, and keep them out with .dockerignore and secret mounts
  - Give running services secrets as files, with bind mounts and Compose secrets, and explain how file and environment sources differ
  - Make a secret readable by a non-root service, knowing when uid, gid and mode apply
  - Use the _FILE convention of official images, and add it to your own programs
  - Keep a secret in the OS keychain with `docker pass` and reference it as `se://`, and say precisely which exposures that removes and which it leaves
sources:
  - title: Secrets in Compose
    url: https://docs.docker.com/compose/how-tos/use-secrets/
  - title: "Compose file reference: secrets"
    url: https://docs.docker.com/reference/compose-file/secrets/
  - title: "Compose file reference: services, secrets"
    url: https://docs.docker.com/reference/compose-file/services/#secrets
  - title: Build secrets
    url: https://docs.docker.com/build/building/secrets/
  - title: SecretsUsedInArgOrEnv
    url: https://docs.docker.com/reference/build-checks/secrets-used-in-arg-or-env/
  - title: "docker container run: environment variables"
    url: https://docs.docker.com/reference/cli/docker/container/run/#env
resources:
  - title: "Postgres image: Docker secrets"
    url: https://github.com/docker-library/docs/tree/master/postgres#docker-secrets
    kind: docs
    note: "Which variables the official image accepts as _FILE."
  - title: "proc_pid_environ(5) and ptrace(2)"
    url: https://man7.org/linux/man-pages/man2/ptrace.2.html
    kind: reference
    note: "The access check that decides who can read another process's environment."
  - title: "OWASP Secrets Management Cheat Sheet"
    url: https://cheatsheetseries.owasp.org/cheatsheets/Secrets_Management_Cheat_Sheet.html
    kind: guide
    note: "Rotation, least privilege and secret stores beyond Docker."
  - title: "gitleaks"
    url: https://github.com/gitleaks/gitleaks
    kind: tool
    note: "Scan repositories for committed secrets before they reach an image."
---

"A secret is any piece of data, such as a password, certificate, or API key, that shouldn't be transmitted over a network or stored unencrypted in a Dockerfile or in your application's source code" (from the docs). Docker has a lot of places that keep a copy of whatever you hand it: the container's configuration, the image's layers and history, logs, the event stream, the process table. This lesson finds a secret in each of them, then hands secrets over the way that leaves no copies behind: as files, with Compose secrets and the `_FILE` convention. *Build secrets* in [[buildkit-builds]] goes through build time in depth; this lesson recaps it and spends its time on running containers.

```diagram secret-paths
```

## Environment variables

`-e` is the easiest way to hand a value to a container, and the leakiest.

```console runnable
$ docker run -d --name leaky -e DB_PASSWORD=hunter2 alpine:3.22 sleep 1d >/dev/null; docker inspect -f '{{json .Config.Env}}' leaky
["DB_PASSWORD=hunter2","PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"]
```

The value is in the container's configuration, `Config.Env`, in clear text. Anyone who can run `docker inspect` can read it, and anyone who can run `docker` can run `docker inspect`.

```console runnable
$ docker exec leaky sh -c 'tr "\\0" "\\n" < /proc/1/environ'
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
HOSTNAME=7fa359c7dd80
DB_PASSWORD=hunter2
HOME=/root
```

Inside, the kernel keeps every process's environment in `/proc/<pid>/environ`, the variables separated by NUL bytes (`tr` turns them into lines). Docker added `HOSTNAME` and `HOME`; `DB_PASSWORD` is there as given.

```console runnable
$ docker exec leaky sh -c 'sh -c "env | grep DB_"'
DB_PASSWORD=hunter2
```

Every child process inherits it: a shell, a script, a crash reporter, a library that spawns a helper. Any of them can print or send it.

```console runnable
$ docker exec -u 1000 leaky cat /proc/1/environ; echo "exit $?"; docker exec -u 1000 leaky sh -c 'echo $DB_PASSWORD'
cat: can't open '/proc/1/environ': Permission denied
exit 1
hunter2
```

Two different results. A process running as user 1000 can't read PID 1's `/proc/1/environ`: "Permission to access this file is governed by a ptrace access mode PTRACE_MODE_READ_FSCREDS check" (from the man page, *proc_pid_environ(5)*), and that check denies access unless "the real, effective, and saved-set user IDs of the target match the caller's user ID... [or] the caller has the CAP_SYS_PTRACE capability in the user namespace of the target" (from the man page, *ptrace(2)*). But `docker exec -u 1000` doesn't need PID 1: every exec process starts with the container's `Config.Env`, so the variable is in its own environment.

```console runnable
$ P=$(docker inspect -f '{{.State.Pid}}' leaky); echo "pid on the node: $P"; sudo cat /proc/$P/environ | tr '\0' '\n' | grep DB_
pid on the node: 40407
DB_PASSWORD=hunter2
```

From the node, where the daemon runs, the container's PID 1 is just another process, PID 40407 here, and root reads its environment directly. Nothing in a container is hidden from root on the host.

```console runnable
$ docker commit leaky leaky:img >/dev/null; docker image inspect -f '{{json .Config.Env}}' leaky:img; docker run --rm leaky:img sh -c 'echo $DB_PASSWORD'
["DB_PASSWORD=hunter2","PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"]
hunter2
```

`docker commit` copies `Config.Env` into the new image's configuration: the password now ships to everyone who pulls `leaky:img`, and every container from it gets it.

### On the command line

```console runnable
$ (docker run --rm -e DB_PASSWORD=hunter2 alpine:3.22 sleep 3 &) ; sleep 1; ps -o pid,args | grep -E '^ *[0-9]+ docker run'; sleep 3
  40664 docker run --rm -e DB_PASSWORD=hunter2 alpine:3.22 sleep 3
```

While `docker run` runs, its arguments are in the host's process table: anyone on the machine with `ps` sees `-e DB_PASSWORD=hunter2`. They're also in the shell's history file.

```console runnable
$ export DB_PASSWORD=hunter2; (docker run --rm -e DB_PASSWORD alpine:3.22 sleep 3 &) ; sleep 1; ps -o pid,args | grep -E '^ *[0-9]+ docker run'; sleep 3
  40746 docker run --rm -e DB_PASSWORD alpine:3.22 sleep 3
```

`-e NAME` without `=value` takes the value from the client's own environment, so the command line shows only the name. "The Docker CLI client checks the value the variable has in your local environment and passes it to the container. If no `=` is provided and that variable isn't exported in your local environment, the variable is unset in the container" (from the docs).

```console runnable
$ printf 'DB_PASSWORD=hunter2\n' > /home/learner/lab/db.env; chmod 600 /home/learner/lab/db.env; docker run -d --name envfile --env-file /home/learner/lab/db.env alpine:3.22 sleep 1d >/dev/null; docker inspect -f '{{json .Config.Env}}' envfile; docker rm -f envfile >/dev/null
["DB_PASSWORD=hunter2","PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"]
```

`--env-file` reads a file of "`<variable>=value` (which sets the variable to the given value) or `<variable>` (which takes the value from the local environment), and `#` for comments" (from the docs), here with mode `600`, readable by root only. Both keep the value out of `ps` and the shell history, but not out of the container: `Config.Env` is the same.

### In logs and events

```console runnable
$ docker run --name chatty -e API_KEY=key-42 alpine:3.22 sh -c 'echo starting with key $API_KEY'; docker logs chatty; ID=$(docker inspect -f '{{.Id}}' chatty); sudo grep -c key-42 /var/lib/docker/containers/$ID/$ID-json.log; sudo ls -l /var/lib/docker/containers/$ID/$ID-json.log | awk '{print $1, $3}'
starting with key key-42
starting with key key-42
1
-rw-r----- root
```

A program that prints its configuration at start (or in a stack trace, or a debug page) writes the secret into the container's log. `docker logs` shows it, and the `json-file` driver keeps it on the host in `/var/lib/docker/containers/<id>/<id>-json.log`, mode `640` owned by root, until the container is removed. A logging driver that ships logs elsewhere copies it there too (*Logging drivers and rotation* in [[debugging]]).

```console runnable
$ S=$(date +%s); docker exec leaky sh -c 'echo hunter2 > /dev/null'; docker events --since $S --until $(( S + 2 )) --filter event=exec_create --format '{{.Action}} {{.Actor.Attributes.execID | printf "%.12s"}}'
exec_create: sh -c echo hunter2 > /dev/null d22bbdc09269
```

`docker exec` with a secret on its command line puts it into the event stream: `exec_create` events carry the whole command, and any tool that watches `docker events` sees it (*The events stream* in [[debugging]]).

## In the image

Everything in an image goes everywhere the image goes: every registry, every machine that pulls it, every layer cache. *Build secrets* in [[buildkit-builds]] shows each case in depth; the four most common:

```console runnable
$ cd /home/learner/lab/hs/app && ls -A && cat Dockerfile
.env
Dockerfile
app.py
deploy.pem
FROM alpine:3.22
WORKDIR /app
COPY . .
RUN rm deploy.pem
```

A build context with an `.env` file and a key, and a Dockerfile that copies everything, then deletes the key.

```console runnable
$ cd /home/learner/lab/hs/app && docker build -q -t leaky-app . >/dev/null && docker run --rm leaky-app sh -c 'ls -A; cat .env'
.env
Dockerfile
app.py
API_TOKEN=tok-from-dotenv
```

`COPY . .` copied `.env`, values included, into the image.

```console runnable
$ cd /home/learner/lab/hs/app && rm -rf saved && mkdir saved && docker save leaky-app -o saved/img.tar && tar -xf saved/img.tar -C saved && for b in saved/blobs/sha256/*; do tar -tzf $b 2>/dev/null | grep -q '^app/deploy.pem$' && { echo "in layer ${b##*/}" | cut -c1-21; tar -xzOf $b app/deploy.pem; }; done
in layer 8d59dcc9a5b5
-----BEGIN LAB KEY-----
not-a-real-key
-----END LAB KEY-----
```

And the key is still in it. `docker save` writes the image as an OCI layout: `blobs/sha256/` holds the index, manifests, configuration and one gzipped tar per layer. One layer, `8d59dcc9a5b5`, the `COPY` step's, still contains `app/deploy.pem`: `RUN rm` only adds a newer layer that hides it.

```console runnable
$ cd /home/learner/lab/hs/app && docker history --format '{{.CreatedBy}}' leaky-app | head -3
RUN /bin/sh -c rm deploy.pem # buildkit
COPY . . # buildkit
WORKDIR /app
```

The history shows both steps, the `COPY` and the `rm`, so anyone curious knows where to look.

```console runnable
$ cd /home/learner/lab/hs/app && cat .dockerignore && sed -i '/rm deploy.pem/d' Dockerfile && docker build -q -t leaky-app . >/dev/null && docker run --rm leaky-app ls -A
.env
*.pem
saved
.dockerignore
Dockerfile
app.py
```

A `.dockerignore` keeps files out of the build context entirely, so no `COPY` can reach them (*Build context and .dockerignore* in [[writing-dockerfiles]]). Now the image has only the code.

```console runnable
$ cd /home/learner/lab/hs/args && cat Dockerfile && docker build --check . 2>&1 | grep -v '^#'
FROM alpine:3.22
ARG API_TOKEN
ENV DB_PASSWORD=hunter2
RUN echo "token has ${#API_TOKEN} characters"



Check complete, 2 warnings have been found!

WARNING: SecretsUsedInArgOrEnv - https://docs.docker.com/go/dockerfile/rule/secrets-used-in-arg-or-env/
Do not use ARG or ENV instructions for sensitive data (ARG "API_TOKEN")
Dockerfile:2
--------------------
   1 |     FROM alpine:3.22
   2 | >>> ARG API_TOKEN
   3 |     ENV DB_PASSWORD=hunter2
   4 |     RUN echo "token has ${#API_TOKEN} characters"
--------------------

WARNING: SecretsUsedInArgOrEnv - https://docs.docker.com/go/dockerfile/rule/secrets-used-in-arg-or-env/
Do not use ARG or ENV instructions for sensitive data (ENV "DB_PASSWORD")
Dockerfile:3
--------------------
   1 |     FROM alpine:3.22
   2 |     ARG API_TOKEN
   3 | >>> ENV DB_PASSWORD=hunter2
   4 |     RUN echo "token has ${#API_TOKEN} characters"
   5 |
--------------------
```

A build argument and an `ENV` with secret-looking names. `docker build --check` runs the build checks without building: `SecretsUsedInArgOrEnv` warns about both, with the line. It looks only at names: a variable called `CONFIG` holding a password passes.

```console runnable
$ cd /home/learner/lab/hs/args && docker build -q --build-arg API_TOKEN=tok-123 -t args-img . >/dev/null && docker history --no-trunc --format '{{.CreatedBy}}' args-img | head -2; docker image inspect -f '{{json .Config.Env}}' args-img
RUN |1 API_TOKEN=tok-123 /bin/sh -c echo "token has ${#API_TOKEN} characters" # buildkit
ENV DB_PASSWORD=hunter2
["PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin","DB_PASSWORD=hunter2"]
```

What they leak. The build argument used by a `RUN` step is recorded in the image's history: `RUN |1 API_TOKEN=tok-123`, one argument, with its value. `ENV` puts the value in the image's configuration, where every container inherits it as well.

```console runnable
$ cd /home/learner/lab/hs/mount && cat Dockerfile && export API_TOKEN=tok-123 && docker build -q --secret id=api_token,env=API_TOKEN -t mount-img . >/dev/null && docker run --rm mount-img cat /result.txt && docker history --no-trunc --format '{{.CreatedBy}}' mount-img | head -1 && docker save mount-img | grep -a -c tok-123
FROM alpine:3.22
RUN --mount=type=secret,id=api_token,env=API_TOKEN \
    echo "token has ${#API_TOKEN} characters" > /result.txt
token has 7 characters
RUN /bin/sh -c echo "token has ${#API_TOKEN} characters" > /result.txt # buildkit
0
```

The fix for build time: a **secret mount**. `--secret id=api_token,env=API_TOKEN` takes the value from the client's `API_TOKEN` variable; `RUN --mount=type=secret,id=api_token,env=API_TOKEN` makes it an environment variable of that one `RUN` step only (without `env=`, it's a file at `/run/secrets/api_token`). The step saw 7 characters, the history shows the command without the value, and the saved image contains `tok-123` on 0 lines.

## Secrets as files

A file is the safer way to hand a secret to a running process. It isn't in `docker inspect`, it isn't inherited by child processes, it has an owner and a mode, and the program reads it only when and where it needs to. "Environment variables are often available to all processes, and it can be difficult to track access. They can also be printed in logs when debugging errors without your knowledge. Using secrets mitigates these risks" (from the docs).

With plain `docker run`, a secret file is a read-only bind mount: `-v ./api_key.txt:/run/secrets/api_key:ro` (used in *The _FILE convention*, below). Compose makes it a first-class part of the project.

### Compose secrets

```console runnable
$ docker compose version; cd /home/learner/lab/hs/cs && ls -l db_password.txt | awk '{print $1, $3, $NF}' && cat compose.yaml
Docker Compose version v5.5.1
-rw------- root db_password.txt
name: cs
services:
  app:
    image: alpine:3.22
    command: sleep 1d
    secrets:
      - db_password
      - source: api_key
        target: api.key
        mode: 0440
secrets:
  db_password:
    file: ./db_password.txt
  api_key:
    environment: API_KEY
```

Two secrets, one from each kind of source. "`file`: The secret is created with the contents of the file at the specified path. `environment`: The secret is created with the value of an environment variable on the host" (from the docs). The service lists the secrets it gets: `db_password` with the short syntax, and `api_key` with the long syntax, as the file `api.key` with mode `0440`. "Defining a secret in the top-level `secrets` must not imply granting any service access to it. Such grant must be explicit" (from the docs). The host file is mode `600`, owned by root.

```console runnable
$ cd /home/learner/lab/hs/cs && export API_KEY=key-42 && docker compose up -d 2>&1 | tail -1 && docker exec cs-app-1 ls -ln /run/secrets && docker exec cs-app-1 sh -c 'cat /run/secrets/db_password; echo; cat /run/secrets/api.key; echo'
 Container cs-app-1 Started
total 8
-r--r-----    1 0        0                6 Oct  5 02:00 api.key
-rw-------    1 0        0               11 Oct  5 02:00 db_password
Sup3rS3cret
key-42
```

Both appear in `/run/secrets/` and the program reads them like any file. Note the two listings: `api.key` has the mode from the Compose file, `0440`; `db_password` has the host file's mode, `600`.

```console runnable
$ docker inspect -f '{{range .Mounts}}{{.Type}} {{.Source}} -> {{.Destination}} rw={{.RW}}{{println}}{{end}}' cs-app-1; docker exec cs-app-1 sh -c 'grep /run/secrets /proc/mounts' | awk '{print $2, substr($4, 1, 2)}'; docker diff cs-app-1
bind /home/learner/lab/hs/cs/db_password.txt -> /run/secrets/db_password rw=false

/run/secrets/db_password ro
C /run
A /run/secrets
A /run/secrets/db_password
A /run/secrets/api.key
```

Two mechanisms. The `file` secret is a **bind mount** of the host file, read-only (`rw=false`, `ro` in the container's mount table). The `environment` secret isn't a mount at all: Compose wrote the file into the container's writable layer, which `docker diff` shows as `A /run/secrets/api.key`. (`db_password` shows as `A` too: the empty file that the bind mount sits on, created by the daemon.) The docs say "Compose delivers each secret by bind-mounting a single file into the container"; that's true only for the `file` source.

```console runnable
$ docker inspect -f '{{json .Config.Env}}' cs-app-1; docker inspect cs-app-1 | grep -c -E 'Sup3rS3cret|key-42'
["PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"]
0
```

The values are nowhere in the container's configuration: `Config.Env` holds only `PATH`, and the whole `docker inspect` output contains neither value.

```console runnable
$ cd /home/learner/lab/hs/cs && API_KEY=key-42 docker compose config | sed -n '/^secrets:/,$p'
secrets:
  api_key:
    name: cs_api_key
    environment: API_KEY
  db_password:
    name: cs_db_password
    file: /home/learner/lab/hs/cs/db_password.txt
```

`docker compose config` shows the secrets' sources, never their values. Each gets a name with the project's prefix, `cs_api_key` and `cs_db_password`, and the file path is made absolute. The Compose file itself contains no secret, so it can go into Git; `db_password.txt` goes into `.gitignore`.

```console runnable
$ docker exec cs-app-1 sh -c 'echo x > /run/secrets/db_password; touch /run/secrets/new'
sh: can't create /run/secrets/db_password: Read-only file system
```

The bind mount is read-only. `/run/secrets` itself is an ordinary folder in the container's writable layer: `touch /run/secrets/new` worked, silently.

```console runnable
$ printf 'NewS3cret' | sudo tee /home/learner/lab/hs/cs/db_password.txt >/dev/null; docker exec cs-app-1 cat /run/secrets/db_password; echo; printf 'Sup3rS3cret' | sudo tee /home/learner/lab/hs/cs/db_password.txt >/dev/null
NewS3cret
```

A bind mount shows the host file as it is now: `sudo tee` (the file is root's) rewrote `db_password.txt` in place, and the running container reads the new value at once, no restart. A program that reads the file once at start keeps the old value, though.

### Owner and mode

The trap: a service that doesn't run as root.

```console runnable
$ cd /home/learner/lab/hs/cs && cat compose.user.yaml && API_KEY=key-42 docker compose -f compose.yaml -f compose.user.yaml up -d 2>&1 | tail -1 && docker exec cs-app-1 sh -c 'id; cat /run/secrets/db_password 2>&1; cat /run/secrets/api.key 2>&1'
services:
  app:
    user: "1000:1000"
 Container cs-app-1 Started
uid=1000 gid=1000 groups=1000
cat: can't open '/run/secrets/db_password': Permission denied
cat: can't open '/run/secrets/api.key': Permission denied
```

The same project, with an override file setting `user: "1000:1000"`. User 1000 can read neither file: `db_password` is the host's `600 root`, and `api.key` is `0440` root.

```console runnable
$ cd /home/learner/lab/hs/cs && cat compose.user.yaml && API_KEY=key-42 docker compose -f compose.yaml -f compose.user.yaml up -d 2>&1 | tail -1 && docker exec cs-app-1 sh -c 'ls -ln /run/secrets; cat /run/secrets/api.key; echo'
services:
  app:
    user: "1000:1000"
    secrets:
      - source: api_key
        target: api.key
        uid: "1000"
        gid: "1000"
        mode: 0400
 Container cs-app-1 Started
total 8
-r--------    1 1000     1000             6 Oct  5 02:00 api.key
-rw-------    1 0        0               11 Oct  5 02:00 db_password
key-42
```

For an `environment` secret, `uid`, `gid` and `mode` in the long syntax set the file's owner and mode: `api.key` is now `400`, owned by 1000:1000, and readable.

```console runnable
$ cd /home/learner/lab/hs/cs && cat compose.user.yaml && API_KEY=key-42 docker compose -f compose.yaml -f compose.user.yaml up -d 2>&1 | grep -i -E 'warn|ignor'; docker exec cs-app-1 ls -ln /run/secrets/db_password
services:
  app:
    user: "1000:1000"
    secrets:
      - source: db_password
        uid: "1000"
        mode: 0400
time="2026-10-05T02:00:55Z" level=warning msg="secrets `uid`, `gid` and `mode` are not supported, they will be ignored"
-rw-------    1 0        0               11 Oct  5 02:00 /run/secrets/db_password
```

For a `file` secret, they have no effect: `db_password` is still `600 root`. "Support for `uid`, `gid`, and `mode` attributes are only implemented in Docker Compose when the source of the secret is `environment`. When the source is a `file`, Compose uses a bind-mount under the hood which doesn't allow `uid` remapping, and these attributes are silently ignored" (from the docs). Not quite silently: Compose v5.5.1 prints a warning.

```console runnable
$ cd /home/learner/lab/hs/cs && sudo chown 1000:1000 db_password.txt && docker exec cs-app-1 sh -c 'cat /run/secrets/db_password; echo'; sudo chown 0:0 db_password.txt
Sup3rS3cret
```

A bind mount shows the host file's owner, so the fix for a `file` secret is on the host: `sudo chown 1000:1000 db_password.txt` (here undone right after). Or use an `environment` secret with `uid`, `gid` and `mode`.

### What files don't hide

```console runnable
$ P=$(docker inspect -f '{{.State.Pid}}' cs-app-1); sudo cat /proc/$P/root/run/secrets/api.key; echo
key-42
```

Root on the host reads a container's files through `/proc/<pid>/root`, the container's root as its PID 1 sees it.

```console runnable
$ docker commit cs-app-1 cs-app:img >/dev/null; docker run --rm -u 0 cs-app:img sh -c 'ls -l /run/secrets/api.key /run/secrets/db_password | awk "{print \$1, \$5, \$NF}"; cat /run/secrets/api.key'; echo; docker rmi cs-app:img >/dev/null
-r--r----- 6 /run/secrets/api.key
-rwxr-xr-x 0 /run/secrets/db_password
key-42
```

And because an `environment` secret is written into the writable layer, `docker commit` copies it into the image: `api.key`, mode `0440`, 6 bytes, `key-42`. The `file` secret was a mount, so the image only has the empty file it sat on, 0 bytes. Don't commit containers that hold secrets.

```console runnable
$ cd /home/learner/lab/hs/cs && docker compose -f compose.ext.yaml up -d 2>&1 | tail -1; echo "exit ${PIPESTATUS[0]}"; docker compose -f compose.ext.yaml down >/dev/null 2>&1
unsupported external secret vault_token
exit 1
```

`external: true` names a secret that exists already on the platform. Plain Compose has no platform store: `unsupported external secret vault_token`, exit status 1. External secrets are for Swarm, where `docker secret create` puts them in the cluster's encrypted store and services get them on an in-memory file system (*Secrets and configs* in [[swarm-fundamentals]]). The `environment` source is the other way round: "not supported when deploying with `docker stack deploy`" (from the docs).

## The _FILE convention

A secret file helps only if the program reads files. Many official images accept, for a variable `X`, a variable `X_FILE` holding the path of a file with the value. The PostgreSQL image's entrypoint does it with one function:

```console runnable
$ docker run --rm --entrypoint sed postgres:16-alpine -n '/^file_env() {/,/^}/p' /usr/local/bin/docker-entrypoint.sh
file_env() {
	local var="$1"
	local fileVar="${var}_FILE"
	local def="${2:-}"
	if [ "${!var:-}" ] && [ "${!fileVar:-}" ]; then
		printf >&2 'error: both %s and %s are set (but are exclusive)\n' "$var" "$fileVar"
		exit 1
	fi
	local val="$def"
	if [ "${!var:-}" ]; then
		val="${!var}"
	elif [ "${!fileVar:-}" ]; then
		val="$(< "${!fileVar}")"
	fi
	export "$var"="$val"
	unset "$fileVar"
}
```

`file_env` takes a variable name, `POSTGRES_PASSWORD`, and looks at it and at `POSTGRES_PASSWORD_FILE` (`${!var}` is bash's indirect expansion: the value of the variable whose name is in `var`). Both set is an error. Otherwise it takes the variable, or reads the file (`$(< file)`), exports the result as `POSTGRES_PASSWORD` and unsets `POSTGRES_PASSWORD_FILE`.

```console runnable
$ docker run --rm --entrypoint grep postgres:16-alpine -n -E 'file_env |unset ' /usr/local/bin/docker-entrypoint.sh
3:# TODO swap to -Eeuo pipefail above (after handling all potentially-unset variables)
5:# usage: file_env VAR [DEFAULT]
6:#    ie: file_env 'XYZ_DB_PASSWORD' 'example'
24:	unset "$fileVar"
97:		unset LD_PRELOAD NSS_WRAPPER_PASSWD NSS_WRAPPER_GROUP
235:	file_env 'POSTGRES_PASSWORD'
237:	file_env 'POSTGRES_USER' 'postgres'
238:	file_env 'POSTGRES_DB' "$POSTGRES_USER"
239:	file_env 'POSTGRES_INITDB_ARGS'
299:	# unset NOTIFY_SOCKET so the temporary server doesn't prematurely notify
366:			unset PGPASSWORD
381:		unset "${!POSTGRES_@}"
```

Four variables go through it: the password, the user, the database name and `initdb`'s arguments. Line 381 unsets all `POSTGRES_` variables again.

```console runnable
$ docker run --rm -e POSTGRES_PASSWORD=a -e POSTGRES_PASSWORD_FILE=/run/secrets/x postgres:16-alpine; echo "exit $?"
error: both POSTGRES_PASSWORD and POSTGRES_PASSWORD_FILE are set (but are exclusive)
exit 1
```

Both set: the error from `file_env`, exit status 1.

```console runnable
$ cd /home/learner/lab/hs/pg && docker compose up -d --wait 2>&1 | tail -1; docker inspect -f '{{json .Config.Env}}' pgsecret-db-1 | tr ',' '\n' | grep POSTGRES
 Container pgsecret-db-1 Healthy
["POSTGRES_PASSWORD_FILE=/run/secrets/db_password"
```

With `POSTGRES_PASSWORD_FILE` and a Compose secret, the container's configuration has only the path.

```console runnable
$ docker run --rm --entrypoint cat postgres:16-alpine -n /usr/local/bin/docker-entrypoint.sh | sed -n '359p;366p;381,385p'
   359				export PGPASSWORD="${PGPASSWORD:-$POSTGRES_PASSWORD}"
   366				unset PGPASSWORD
   381			unset "${!POSTGRES_@}"
   382		fi
   383
   384		exec "$@"
   385	}
```

The rest of the entrypoint: the password is exported as `PGPASSWORD` for `psql` during initialisation (line 359), unset after it (366), and every `POSTGRES_` variable is unset (381) right before `exec "$@"` starts the server.

```console runnable
$ docker exec pgsecret-db-1 ps -o pid,user,args | head -3
PID   USER     COMMAND
    1 postgres postgres
   53 postgres postgres: checkpointer
```

The server is PID 1 now, running as `postgres`.

```console runnable
$ docker exec pgsecret-db-1 cat /proc/1/environ; docker exec -u postgres pgsecret-db-1 sh -c 'tr "\\0" "\\n" < /proc/1/environ' | grep -E '^(POSTGRES|PG)'
cat: can't open '/proc/1/environ': Permission denied
PG_SHA256=c1575341fa7bd40f5274ea465b34390f4dc64cdd0770af327005caaeb9f6b7ed
PG_MAJOR=16
PG_VERSION=16.15
PGDATA=/var/lib/postgresql/data
```

Root in the container can't read the server's environment: the server runs as `postgres`, and the container's root lacks `CAP_SYS_PTRACE` (the ptrace rule above). As `postgres`, it can: only the image's own `PG` variables. No password.

```console runnable
$ docker exec pgsecret-db-1 env | grep -E '^(POSTGRES|PG)'
POSTGRES_PASSWORD_FILE=/run/secrets/db_password
PG_MAJOR=16
PG_VERSION=16.15
PG_SHA256=c1575341fa7bd40f5274ea465b34390f4dc64cdd0770af327005caaeb9f6b7ed
PGDATA=/var/lib/postgresql/data
```

`docker exec` still gets the container's configuration: the file's path, not its content.

```console runnable
$ docker run --rm --network pgsecret_default -e PGPASSWORD=Sup3rS3cret postgres:16-alpine psql -h db -U postgres -tAc 'select current_user'
postgres
```

And the password from the secret works.

### In your own programs

```console runnable
$ cd /home/learner/lab/hs/own && cat app.py
import os


def secret(name):
    path = os.environ.get(name + "_FILE")
    if path:
        with open(path) as f:
            return f.read().strip()
    return os.environ[name]


key = secret("API_KEY")
print(f"API key loaded, {len(key)} characters")
print("API_KEY in my environment:", "API_KEY" in os.environ)
```

Add the same logic to your own code: read `NAME_FILE` if it's set, else `NAME`. The key never needs to enter the process's environment.

```console runnable
$ cd /home/learner/lab/hs/own && docker run --rm -v $PWD/app.py:/app.py:ro -v $PWD/api_key.txt:/run/secrets/api_key:ro -e API_KEY_FILE=/run/secrets/api_key python:3.12-alpine python /app.py; docker run --rm -v $PWD/app.py:/app.py:ro -e API_KEY=key-42 python:3.12-alpine python /app.py
API key loaded, 6 characters
API_KEY in my environment: False
API key loaded, 6 characters
API_KEY in my environment: True
```

With the file: the key is loaded, and not in the environment. With `-e API_KEY=...`, the same code still works, for development, with the key in the environment. `api_key.txt` is mode `644` here because the image runs as root; a non-root program needs the file readable by its user (above).

## Keeping the value off the command line: `docker pass`

Everything above assumes the secret reaches Docker somehow - typed after `-e`, written in a file,
named in a Compose file. Docker ships a CLI plugin whose whole job is to be that somewhere:

```console runnable
$ docker pass --help
Docker Pass CLI - Manage your local secrets.

Usage: docker pass set|get|ls|rm|run

Available Commands:
  get         Get a secret from a keystore.
  ls          List all secrets from local keychain.
  plugins     Manage secrets engine plugins.
  rm          Remove secrets from local keychain.
  run         Run a command with `se://` environment references resolved.
  set         Set a secret
```

It stores secrets in the **local keychain** - the operating system's, not Docker's - and resolves
them at the moment a container starts. It is a Docker Desktop plugin on the machine you sit at,
not something installed in the lab nodes, and a secret it holds is the real contents of your own
keychain. So this section is read from the plugin's help rather than run, and the examples below
are its own.

Storing one, inline or from standard input so that it never reaches your shell history:

```console runnable
$ docker pass set GH_TOKEN=123456789
$ echo "my_val" | docker pass set GH_TOKEN
```

`set` takes `-f, --force` to overwrite an existing secret - without it, a second `set` of the same
name is refused rather than silently replacing something - and `--metadata key=value`, repeatable,
for **non-sensitive** labels kept beside the value. `get NAME` prints one, `ls` lists them, and
`rm name1 name2 ...` removes them, with `--all` to clear the keychain.

Then the part that matters here. An `-e` with **nothing after the equals sign** is resolved from
the keychain by name:

```console runnable
$ docker run -e GH_TOKEN= -dt --name demo busybox
$ docker exec demo sh -c 'echo $GH_TOKEN'
123456789
```

and an `se://` URL resolves a differently-named secret into whichever variable you want:

```console runnable
$ docker run -e GITHUB_TOKEN=se://GH_TOKEN -dt --name demo busybox
```

Compose reads the same references, which is where the namespaced names earn their keep:

```console runnable
$ docker pass set myapp/anthropic/api-key=sk-ant-...
$ docker pass set myapp/postgres/password=s3cr3t
```

```yaml
services:
  api:
    image: service1
    environment:
      - ANTHROPIC_API_KEY=se://myapp/anthropic/api-key
      - POSTGRES_PASSWORD=se://myapp/postgres/password

  worker:
    image: service2
    command: worker
    environment:
      - ANTHROPIC_API_KEY=se://myapp/anthropic/api-key

  db:
    image: postgres:17
    environment:
      - POSTGRES_PASSWORD=se://myapp/postgres/password
```

Two services share one secret by naming it twice, and the Compose file is safe to commit: it
carries references, not values. Compare that with the `environment:` blocks earlier in this lesson,
which carry the value itself.

`pass run` extends the same resolution to commands that are not Docker at all:

```console runnable
$ SE_TOKEN=se://gh-token docker pass run -- gh repo list
```

It takes `--env-file`, repeatable, where "later files override earlier files and the process
environment" - the opposite of the usual precedence, so the last file wins outright.

And the keychain is not the only possible store. `docker pass plugins` has `ls`, `enable`,
`disable` and a built-in `1password`, so a team's existing secret manager can be the source these
references resolve against instead of each person's own keychain.

### What it does and does not fix

Be exact about the boundary, because it is easy to over-read. `se://` keeps a secret out of:

- the command line, so out of `ps` on the host and out of your shell history
- the Compose file and therefore out of version control
- any `.env` file sitting beside the project

What it does **not** change is what the container gets. The reference resolves to an ordinary
environment variable before the process starts, which is exactly the shape *Environment variables*
at the top of this lesson took apart: `docker inspect` on the container, `/proc/1/environ`, a child
process's environment, an `exec` session, and a `docker commit` of the running container all still
see it. A secret that must survive none of those still belongs in a file, as *Secrets as files* and
*The _FILE convention* show.

So `docker pass` solves the half of the problem that lives on your machine, and leaves the half
that lives inside the container exactly as it was.

## Root and the docker group

Every protection in this lesson is against other containers and other users. Against root on the host, or anyone in the `docker` group (who can become root, *The Docker security model*), there is none: they read `/proc/<pid>/environ`, `/proc/<pid>/root`, the log files, and the bind-mounted files themselves. Keep the number of people with that access small.

A Docker-level secret is also not a secret manager: there's no rotation, no audit, no expiry. In production, a secret store (a cloud provider's, HashiCorp Vault, and so on) hands the program short-lived credentials, often through exactly the files and `_FILE` variables shown here.

```quiz
id: env-inspect
question: Who can read a password passed with `-e DB_PASSWORD=...`?
options:
  - Only the process that needs it
  - text: Anyone who can run `docker inspect`, every process in the container, and every `docker exec`
    correct: true
  - Nobody; Docker encrypts environment variables
  - Only root on the host
explain: It's in Config.Env in clear text, and every child and exec process inherits it.
```

```quiz
id: commit-env
question: You run `docker commit` on a container started with `-e API_KEY=key-42`. Where does the key end up?
options:
  - Nowhere, commit only copies files
  - text: In the new image's configuration, so every container from it gets the key
    correct: true
  - In a layer of the new image
  - Only in the old container
explain: The image's Config.Env is copied from the container's.
```

```quiz
id: env-file-flag
question: What does `--env-file` protect a secret from, compared with `-e NAME=value`?
options:
  - From `docker inspect`
  - From processes in the container
  - text: From the host's process table and the shell history
    correct: true
  - Nothing at all
explain: The value still ends up in Config.Env.
```

```quiz
id: secret-location
question: A Compose service lists the secret `api_key` with the short syntax. Where does the application find it?
options:
  - In the environment variable API_KEY
  - text: "In the file `/run/secrets/api_key`"
    correct: true
  - In the image
  - In docker inspect output
explain: "With the long syntax, `target` changes the file name."
```

```quiz
id: file-secret-uid
question: "A service runs as `1000:1000`. Its secret comes from `file: ./token.txt` (mode 600, owned by root) and sets `uid: \"1000\"` and `mode: 0400`. Can the service read it?"
options:
  - Yes, uid and mode make it readable
  - text: No; a file secret is a bind mount, which keeps the host file's owner and mode, and Compose ignores uid, gid and mode for it
    correct: true
  - Only after a restart
  - Yes, because secrets are always world-readable
explain: "Change the owner of the host file, or use an `environment` secret, for which uid, gid and mode work."
```

```quiz
id: env-secret-layer
question: Where does Compose put a secret whose source is `environment`?
options:
  - In the container's environment
  - In a bind mount from a temporary host file
  - text: In a file it writes into the container's writable layer
    correct: true
  - In a tmpfs
explain: "`docker diff` shows it as an added file, and `docker commit` would copy it into an image."
```

```quiz
id: pg-both
question: A PostgreSQL container gets both `POSTGRES_PASSWORD` and `POSTGRES_PASSWORD_FILE`. What happens?
options:
  - The file wins
  - The variable wins
  - text: The entrypoint stops with an error, because they're exclusive
    correct: true
  - The two values are combined
explain: "`file_env` checks for both and exits with status 1."
```

```command
id: env-pass-cmd
question: Pass the variable `DB_PASSWORD` from your shell to a throwaway `alpine:3.22` container that runs `env`, without writing its value on the command line.
accept:
  - docker run --rm -e DB_PASSWORD alpine:3.22 env
  - docker run --rm --env DB_PASSWORD alpine:3.22 env
  - docker run -e DB_PASSWORD --rm alpine:3.22 env
pattern: '^docker (container )?run ((-e|--env)[ =]DB_PASSWORD --rm|--rm (-e|--env)[ =]DB_PASSWORD) alpine:3\.22 env$'
```

```command
id: secret-file-cmd
question: Run a throwaway `alpine:3.22` container that prints `/run/secrets/token`, mounting the file `~/token.txt` there read-only.
accept:
  - docker run --rm -v /home/learner/token.txt:/run/secrets/token:ro alpine:3.22 cat /run/secrets/token
  - docker run --rm --mount type=bind,src=/home/learner/token.txt,dst=/run/secrets/token,readonly alpine:3.22 cat /run/secrets/token
pattern: '^docker (container )?run --rm ((-v|--volume)[ =](~|/home/learner)/token\.txt:/run/secrets/token:ro|--mount[ =]type=bind,(src|source)=/home/learner/token\.txt,(dst|destination|target)=/run/secrets/token,(readonly|ro)) alpine:3\.22 cat /run/secrets/token$'
```

```command
id: secret-build-cmd
question: Build the current folder as `app:1`, passing the file `npmrc.txt` as the build secret with the id `npmrc`.
accept:
  - docker build --secret id=npmrc,src=npmrc.txt -t app:1 .
  - docker build -t app:1 --secret id=npmrc,src=npmrc.txt .
  - docker build --secret id=npmrc,source=npmrc.txt -t app:1 .
  - docker buildx build --secret id=npmrc,src=npmrc.txt -t app:1 .
pattern: '^docker (buildx )?build (--secret[ =]id=npmrc,(src|source)=npmrc\.txt (-t|--tag)[ =]app:1|(-t|--tag)[ =]app:1 --secret[ =]id=npmrc,(src|source)=npmrc\.txt) \.$'
```

```mistakes
- **Secrets in `-e`, `environment:` or `ENV`.** Visible in `docker inspect`, inherited by every process, copied by `docker commit`.
- **Secrets on the command line**, in `ps` and the shell history. Use `-e NAME` or a file.
- **`COPY . .` without a `.dockerignore`**, copying `.env` files and keys into the image.
- **`RUN rm` to remove a secret.** The earlier layer keeps it.
- **Build arguments for tokens.** Their values are in the history; use secret mounts.
- **Printing configuration at start**, into logs that are kept and shipped.
- **Expecting `uid` and `mode` to work on a `file` secret.** Fix the host file's owner instead.
- **Committing `.env` or secret files to Git.** Commit an example file, ignore the real one.
- **`docker commit` on a container that holds secrets.**
```

## Practice

```task
id: secretdemo
title: A database password as a Compose secret
goal: |
  In `~/lab/m10/secret`, create `db_password.txt` containing `Sup3rS3cret` (without a trailing newline) and a Compose file for the project `secretdemo`: a service `db` from `postgres:16-alpine` that gets the password as the secret `db_password` through `POSTGRES_PASSWORD_FILE`. Start it.
checks:
  - name: The secret file is in the container
    run: docker exec secretdemo-db-1 cat /run/secrets/db_password
    expect: Sup3rS3cret
    within: 20
  - name: The password is not in the container's configuration
    run: docker inspect secretdemo-db-1 | grep -c Sup3rS3cret
    expect: "0"
  - name: The database accepts the password from the secret
    run: docker run --rm --network secretdemo_default -e PGPASSWORD=Sup3rS3cret postgres:16-alpine psql -h db -U postgres -tAc 'select 1'
    expect: "1"
    within: 30
solution: |
  mkdir -p /home/learner/lab/m10/secret && cd /home/learner/lab/m10/secret
  printf 'Sup3rS3cret' > db_password.txt
  cat > compose.yaml <<'EOF'
  name: secretdemo
  services:
    db:
      image: postgres:16-alpine
      environment:
        POSTGRES_PASSWORD_FILE: /run/secrets/db_password
      secrets:
        - db_password
  secrets:
    db_password:
      file: ./db_password.txt
  EOF
  docker compose up -d
  cd /home/learner
```

```task
id: reader
title: A secret for a non-root service
goal: |
  The button below creates the project `reader` in `~/lab/m10/reader`: a service `app` running as `1000:1000`, with the secret `token` from `token.txt` (mode 600, owned by root). The service can't read its secret.

  Make `/run/secrets/token` readable by the service, keeping it as user 1000 and keeping the file closed to other users.
setup: |
  mkdir -p /home/learner/lab/m10/reader && cd /home/learner/lab/m10/reader
  sudo rm -f token.txt
  printf 'tok-reader-1' > token.txt
  sudo chown 0:0 token.txt && sudo chmod 600 token.txt
  cat > compose.yaml <<'EOF'
  name: reader
  services:
    app:
      image: alpine:3.22
      command: sleep 1d
      user: "1000:1000"
      secrets:
        - token
  secrets:
    token:
      file: ./token.txt
  EOF
  docker compose up -d >/dev/null 2>&1
  cd /home/learner
hints:
  - "Compose ignores `uid`, `gid` and `mode` for a `file` secret: it's a bind mount of the host file."
  - "`token.txt` belongs to root, so changing its owner takes `sudo`."
checks:
  - name: The service runs as 1000:1000
    run: docker inspect -f '{{.Config.User}} {{.State.Status}}' reader-app-1
    expect: 1000:1000 running
  - name: It reads its secret
    run: docker exec reader-app-1 cat /run/secrets/token
    expect: tok-reader-1
  - name: Other users can't read it
    run: docker exec reader-app-1 stat -L -c '%a' /run/secrets/token
    match: '[4-7][0-7]0'
solution: |
  cd /home/learner/lab/m10/reader
  sudo chown 1000:1000 token.txt
  docker compose up -d
  docker exec reader-app-1 cat /run/secrets/token
  cd /home/learner
```

```task
id: find-leak
title: Find a leaked token, then rebuild without it
goal: |
  The button below builds `legacy:1` from a Dockerfile that passed a deploy token as a build argument, then deletes the Dockerfile.

  1. Find the token's value from the image alone, and write it to `~/lab/m10/leak/token.txt`.
  2. In `~/lab/m10/leak`, write a Dockerfile `FROM alpine:3.22` that writes `configured with N characters` to `/configured`, where N is the token's length, using the token as a **secret** with the id `deploy`, and build it as `legacy:2`.
setup: |
  mkdir -p /home/learner/lab/m10/leak && cd /home/learner/lab/m10/leak
  printf 'FROM alpine:3.22\nARG DEPLOY_TOKEN\nRUN echo "configured with ${#DEPLOY_TOKEN} characters" > /configured\n' > Dockerfile
  docker build -q --build-arg DEPLOY_TOKEN=tok-legacy-77 -t legacy:1 . >/dev/null 2>&1
  rm -f Dockerfile token.txt
  cd /home/learner
hints:
  - "`docker history --no-trunc` shows each step's command, with the build arguments it used."
  - "`RUN --mount=type=secret,id=deploy,env=DEPLOY_TOKEN` makes the secret a variable of that step; `docker build --secret id=deploy,env=DEPLOY_TOKEN` passes it."
checks:
  - name: token.txt holds the leaked token
    run: tr -d '\n' < /home/learner/lab/m10/leak/token.txt
    expect: tok-legacy-77
  - name: legacy:2 used the token
    run: docker run --rm legacy:2 cat /configured
    expect: configured with 13 characters
  - name: legacy:2 doesn't contain it
    run: docker history --no-trunc --format '{{.CreatedBy}}' legacy:2 | grep -c tok-legacy-77; docker save legacy:2 | grep -a -c tok-legacy-77
    expect: |-
      0
      0
solution: |
  cd /home/learner/lab/m10/leak
  docker history --no-trunc --format '{{.CreatedBy}}' legacy:1 | grep -o 'DEPLOY_TOKEN=[^ ]*' | head -1 | cut -d= -f2 > token.txt
  cat token.txt
  cat > Dockerfile <<'EOF'
  FROM alpine:3.22
  RUN --mount=type=secret,id=deploy,env=DEPLOY_TOKEN \
      echo "configured with ${#DEPLOY_TOKEN} characters" > /configured
  EOF
  DEPLOY_TOKEN=$(cat token.txt) docker build --secret id=deploy,env=DEPLOY_TOKEN -t legacy:2 .
  cd /home/learner
```

```exercise
id: vault
title: Move secrets out of the environment
prompt: |
  This Compose file passes a database password and an API key as plain environment variables. Rewrite it so that:

  - the password comes from the file `./db_password.txt` as a secret `db_password`, used by `db` through `POSTGRES_PASSWORD_FILE`
  - `worker` gets the same secret, and the API key from the shell variable `API_KEY` as a secret `api_key`
  - no password or key appears in either container's environment

  The checker creates `db_password.txt` with `vault-pass-1`, sets `API_KEY=key-42` and starts the project. `worker` prints the size of both secret files.
file: /home/learner/lab/m10/vault/compose.yaml
lang: yaml
starter: |
  name: vault
  services:
    db:
      image: postgres:16-alpine
      environment:
        POSTGRES_PASSWORD: vault-pass-1
    worker:
      image: busybox
      command: ["sh", "-c", "wc -c < /run/secrets/db_password; wc -c < /run/secrets/api_key; sleep 1d"]
      environment:
        DB_PASSWORD: vault-pass-1
        API_KEY: key-42
lint:
  - name: Declares top-level secrets
    match: '^secrets:'
before: |
  mkdir -p /home/learner/lab/m10/vault && printf 'vault-pass-1' > /home/learner/lab/m10/vault/db_password.txt
  cd /home/learner/lab/m10/vault && docker compose down -v >/dev/null 2>&1; true
checks:
  - name: The project starts
    run: cd /home/learner/lab/m10/vault && API_KEY=key-42 docker compose up -d >/dev/null 2>&1; sleep 4; docker inspect -f '{{.State.Status}}' vault-db-1 vault-worker-1
    expect: |-
      running
      running
  - name: worker reads both secrets from files
    run: docker logs vault-worker-1 | tr -d ' '
    expect: |-
      12
      6
  - name: No secret in any environment
    run: docker inspect -f '{{json .Config.Env}}' vault-db-1 vault-worker-1 | grep -cE 'vault-pass-1|key-42'
    expect: "0"
  - name: db accepts the password from the secret
    run: docker run --rm --network vault_default -e PGPASSWORD=vault-pass-1 postgres:16-alpine psql -h db -U postgres -tAc 'select 1'
    expect: "1"
    within: 30
solution: |
  name: vault
  services:
    db:
      image: postgres:16-alpine
      environment:
        POSTGRES_PASSWORD_FILE: /run/secrets/db_password
      secrets:
        - db_password
    worker:
      image: busybox
      command: ["sh", "-c", "wc -c < /run/secrets/db_password; wc -c < /run/secrets/api_key; sleep 1d"]
      secrets:
        - db_password
        - api_key
  secrets:
    db_password:
      file: ./db_password.txt
    api_key:
      environment: API_KEY
```
