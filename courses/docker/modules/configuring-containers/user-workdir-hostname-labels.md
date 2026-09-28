---
id: user-workdir-hostname-labels
title: User, working directory, hostname, and labels
summary: A container also has an identity. Learn to choose which user its process runs as, where it starts, what it calls itself, and how to attach labels so you can find and clean up containers by what they are rather than by name.
minutes: 14
objectives:
  - Run a container's process as another user with `-u`, and get a root shell in it with `docker exec -u 0`
  - Set the working directory with `-w`, and know who owns a directory Docker creates
  - Set the hostname with `--hostname`
  - Attach labels with `--label`, and filter and format by label
sources:
  - title: "Running containers: user"
    url: https://docs.docker.com/engine/containers/run/#user
  - title: "Running containers: working directory"
    url: https://docs.docker.com/engine/containers/run/#working-directory
  - title: Docker object labels
    url: https://docs.docker.com/engine/manage-resources/labels/
  - title: Filter commands
    url: https://docs.docker.com/engine/cli/filter/
resources:
  - title: "OCI image annotations"
    url: https://github.com/opencontainers/image-spec/blob/main/annotations.md
    kind: spec
    note: "The standard org.opencontainers.image.* keys for source, version, licenses and more. Use them for image labels."
  - title: "Isolate containers with a user namespace"
    url: https://docs.docker.com/engine/security/userns-remap/
    kind: docs
    note: "Map root in a container to an unprivileged user on the host, one step beyond -u."
  - title: "Rootless mode"
    url: https://docs.docker.com/engine/security/rootless/
    kind: docs
    note: "Run the Docker daemon itself as a normal user."
  - title: "Format command and log output"
    url: https://docs.docker.com/engine/cli/formatting/
    kind: docs
    note: "The template functions behind --format, including .Label and json."
---

## Which user runs the process

Unless the image says otherwise, a container's process runs as **root** (UID 0) inside the container. Many official images keep that default. `-u` (`--user`) runs the main process as someone else:

```sh
docker run --rm -u 1000:1000 alpine id
docker run --rm -u nobody alpine id
```

```console
$ docker run --rm -u 1000:1000 alpine id
uid=1000 gid=1000 groups=1000
$ docker run --rm -u nobody alpine id
uid=65534(nobody) gid=65534(nobody) groups=65534(nobody)
```

`-u` accepts `user`, `user:group`, `uid`, `uid:gid` and mixes of them. The difference between names and numbers matters:

- A **name** must exist in the container's `/etc/passwd`, otherwise Docker refuses to start it: `unable to find user appuser: no matching entries in passwd file`.
- A **number** works even if no such user exists. The process then has no name and often no home directory: `HOME` becomes `/`.

A process that is not root cannot write where root owns the files, so a non-root container usually needs its data directories prepared for it. [[security]] builds images that run as non-root properly. Here you are overriding the user at run time.

`docker exec` has its own `-u`. It is the usual way to get a root shell for debugging in a container that runs as someone else:

```console
$ docker exec -u 0 meta id
uid=0(root) gid=0(root) groups=0(root),1(bin),2(daemon),3(sys),4(adm),6(disk),10(wheel),11(floppy),20(dialout),26(tape),27(video)
```

```quiz
id: user-by-name
question: "`docker run -u appuser myimage` fails with `unable to find user appuser`. Which fix works without rebuilding the image?"
options:
  - "`-u appuser:appuser`"
  - text: "`-u 1000`, a numeric UID"
    correct: true
  - "`--user-create appuser`"
  - "`-e USER=appuser`"
explain: Names are looked up in the container's `/etc/passwd`. A numeric UID needs no entry. Just remember the process then has no home directory and may lack permissions on the image's files.
```

## Where the process starts

`-w` (`--workdir`) sets the directory the process starts in, overriding the image's `WORKDIR`. If it does not exist, Docker **creates it, owned by root**:

```console
$ docker run --rm -u 1000 -w /work alpine sh -c 'pwd; ls -ld /work; touch x'
/work
drwxr-xr-x    2 root     root          4096 Sep 27 08:08 /work
touch: x: Permission denied
```

The process runs as 1000 in a directory only root can write to. Pick a directory the user can write to, such as `/tmp`, or use one the image already prepared for that user.

`docker exec -w DIR` works the same for a single exec, and `docker inspect -f '{{.Config.WorkingDir}}'` shows the container's value.

## What it calls itself

Each container has a hostname, by default the first 12 characters of its ID. `--hostname` sets another one. It appears in `/etc/hostname`, in the `HOSTNAME` variable and in shell prompts, which helps when you have several shells open:

```console
$ docker run --rm alpine hostname
edd3f7966cfb
$ docker run --rm --hostname api-1 alpine hostname
api-1
```

The hostname is the container's view of itself. How **other** containers find it is a networking question, answered by container names and aliases in [[networking]].

```quiz
id: workdir-owner
question: "You run `docker run -u 1000 -w /app/data myimage`, and `/app/data` does not exist in the image. What happens when the process writes a file in its working directory?"
options:
  - It works, Docker creates the directory for user 1000
  - text: It fails, Docker created the directory owned by root
    correct: true
  - Docker refuses to start the container
  - The file is written to `/` instead
explain: Docker creates a missing working directory as root. A non-root process cannot write there.
```

## Labels

Labels are **key-value metadata** you attach to containers, images, volumes and networks. Docker does nothing with them itself. They exist so that you, and your tools, can find and group things.

```sh
docker run -d --name meta-demo --label tier=backend --label owner=learner alpine sleep 1d
docker inspect -f '{{json .Config.Labels}}' meta-demo
```

```console
$ docker inspect -f '{{json .Config.Labels}}' meta-demo
{"owner":"learner","tier":"backend"}
```

- Repeat `--label` for more, or load a file of `key=value` lines with `--label-file`.
- A container also **inherits** its image's labels, so `.Config.Labels` may show more than you set.
- Labels are fixed at creation. `docker update` has no `--label` option.
- For keys you share with others, use a namespace such as `com.example.team`. Images often use the standard `org.opencontainers.image.*` keys.

Their real value is in filters and formats:

```console
$ docker ps --filter label=tier --format '{{.Names}}'
meta-demo
$ docker ps --filter label=tier=backend --format '{{.Names}} {{.Label "owner"}}'
meta-demo learner
$ docker rm -f $(docker ps -aq --filter label=owner=learner)
```

`label=KEY` matches any value, `label=KEY=VALUE` an exact one, and several `--filter` flags must all match. The last line removes every container you labelled, running or not, without knowing their names.

```quiz
id: label-filter
question: Which command lists the names of all containers, including stopped ones, labelled `env=staging`?
options:
  - "`docker ps --label env=staging`"
  - text: "`docker ps -a --filter label=env=staging --format '{{.Names}}'`"
    correct: true
  - "`docker ps -a --filter env=staging`"
  - "`docker inspect --label env=staging`"
explain: The filter key is `label`, and its value is `env=staging`. `-a` includes stopped containers.
```

```command
id: root-exec
question: Open an interactive shell as root in the running container `meta`, which runs as user 1000.
accept:
  - docker exec -it -u 0 meta sh
  - docker exec -u 0 -it meta sh
  - docker exec -it -u root meta sh
  - docker exec -u root -it meta sh
  - docker exec -it --user 0 meta sh
  - docker exec -it --user root meta sh
pattern: '^docker (container )?exec (-it|-ti) (-u|--user)[ =](0|root) meta (sh|/bin/sh)$|^docker (container )?exec (-u|--user)[ =](0|root) (-it|-ti) meta (sh|/bin/sh)$'
```

```mistakes
- **Using a user name the image does not have.** Use a numeric UID, or one of the image's users.
- **Letting `-w` create a directory for a non-root user.** It belongs to root.
- **Expecting `--hostname` to make a container reachable by that name.** Other containers find it through networks, in [[networking]].
- **Trying to change labels later.** They are set at creation. Recreate the container.
- **Inventing unscoped label keys** like `name` or `version`. Namespace them, or use the OCI keys.
```

## Practice

```task
id: meta
title: Give a container an identity
goal: |
  Run `alpine` in the background as `meta`, running `sleep 1d`, with all of these:

  - user and group ID 1000
  - working directory `/tmp/work`
  - hostname `meta-host`
  - labels `tier=backend` and `owner=learner`
hints:
  - "`-u 1000:1000 -w /tmp/work --hostname meta-host`"
  - Repeat `--label` for each label.
checks:
  - name: The process runs as 1000 in /tmp/work on meta-host
    run: docker exec meta sh -c 'id -u; id -g; pwd; hostname'
    match: '^1000\n1000\n/tmp/work\nmeta-host$'
  - name: A label filter finds it, with its owner label
    run: docker ps --filter label=tier=backend --format '{{.Names}} {{.Label "owner"}}'
    expect: meta learner
solution: docker run -d --name meta -u 1000:1000 -w /tmp/work --hostname meta-host --label tier=backend --label owner=learner alpine sleep 1d
```

```task
id: writer
title: Write as a non-root user
goal: |
  Run `alpine` as `writer`, in the foreground, as **user ID 1000**, with working directory `/tmp`, so that its command writes `hello` into `out.txt` in its working directory. Keep the container when it exits.
hints:
  - "`/tmp` is writable by everyone, unlike a directory `-w` creates."
  - "`sh -c 'echo hello > out.txt'`"
checks:
  - name: writer ran as user 1000 in /tmp and succeeded
    run: docker inspect -f '{{.Config.User}} {{.Config.WorkingDir}} {{.State.ExitCode}}' writer
    match: '1000(:\d+)? /tmp 0'
  - name: out.txt says hello and belongs to user 1000
    run: |
      echo "$(docker cp writer:/tmp/out.txt - | tar -xOf -) $(docker cp writer:/tmp/out.txt - | tar -tvf - | grep -o '1000/[0-9]*' | cut -d/ -f1)"
    expect: hello 1000
solution: docker run --name writer -u 1000 -w /tmp alpine sh -c 'echo hello > out.txt'
```

```exercise
id: cleanup-staging
title: Clean up by label
prompt: |
  Write a script that removes **every container labelled `env=staging`**, whether running or stopped, and nothing else. It must not fail when there is nothing to remove.

  The checker creates two staging containers (one running, one stopped), one labelled `env=prod`, and one without labels, then runs your script twice.
file: /root/lab/m02/cleanup-staging.sh
lang: shell
starter: |
  #!/bin/sh
  # remove every container labelled env=staging
lint:
  - name: Filters by label
    match: 'label=env=staging'
  - name: Includes stopped containers
    match: 'docker (ps|container ls)[^\n]*(-a|--all)'
before: |
  docker rm -f stg-1 stg-2 prod-1 plain-1 >/dev/null 2>&1
  docker run -d --name stg-1 --label env=staging alpine sleep 1d >/dev/null
  docker run --name stg-2 --label env=staging alpine true >/dev/null
  docker run -d --name prod-1 --label env=prod alpine sleep 1d >/dev/null
  docker run -d --name plain-1 alpine sleep 1d >/dev/null
  sh /root/lab/m02/cleanup-staging.sh >/dev/null 2>&1
checks:
  - name: No staging containers are left
    run: docker ps -aq --filter label=env=staging | wc -l
    expect: "0"
  - name: The others are untouched
    run: docker ps -a --filter name=prod-1 --filter name=plain-1 --format '{{.Names}}' | sort | tr '\n' ' '
    expect: plain-1 prod-1
  - name: A second run with nothing to remove still succeeds
    run: sh /root/lab/m02/cleanup-staging.sh >/dev/null 2>&1 && echo ok
    expect: ok
solution: |
  #!/bin/sh
  # remove every container labelled env=staging
  ids=$(docker ps -aq --filter label=env=staging)
  if [ -n "$ids" ]; then
    docker rm -f $ids
  fi
```
