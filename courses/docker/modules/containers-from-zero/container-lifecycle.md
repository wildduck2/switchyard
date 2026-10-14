---
id: container-lifecycle
title: Listing, stopping, starting, and removing
summary: "Containers move through seven states. Make five of them on purpose, list and filter them, time docker stop against nginx, sleep, --init and a trap, read the signals in docker events, send SIGHUP, restart, wait for an exit code, meet the one lifecycle operation this daemon refuses, and clean up with rm and prune."
minutes: 37
objectives:
  - List running containers and all containers, and filter the list
  - Stop a container gracefully, explain why some take 10 seconds and end with 137, and fix it with --init, --stop-signal or a handler
  - Start, restart, pause, kill and signal containers, and wait for an exit code
  - Explain what checkpointing a container is, and the two things a daemon needs before it can
  - Remove one container, a running one, or every stopped one
sources:
  - title: docker container ls
    url: https://docs.docker.com/reference/cli/docker/container/ls/
  - title: docker container stop
    url: https://docs.docker.com/reference/cli/docker/container/stop/
  - title: docker container rm
    url: https://docs.docker.com/reference/cli/docker/container/rm/
  - title: docker container kill
    url: https://docs.docker.com/reference/cli/docker/container/kill/
  - title: docker container pause
    url: https://docs.docker.com/reference/cli/docker/container/pause/
  - title: docker container wait
    url: https://docs.docker.com/reference/cli/docker/container/wait/
resources:
  - title: "Why Your Dockerized Application Isn't Receiving Signals"
    url: https://hynek.me/articles/docker-signals/
    kind: article
    note: "Hynek Schlawack on why docker stop sometimes waits the full 10 seconds, and how to fix it."
  - title: "signal(7)"
    url: https://man7.org/linux/man-pages/man7/signal.7.html
    kind: reference
    note: "What SIGTERM, SIGKILL and friends mean, and which ones a process can catch."
  - title: "Format command and log output"
    url: https://docs.docker.com/engine/cli/formatting/
    kind: docs
    note: "Go templates for --format, so docker ps and inspect print exactly the fields you want."
  - title: "docker container prune"
    url: https://docs.docker.com/reference/cli/docker/container/prune/
    kind: reference
    note: "Remove stopped containers in bulk, with filters such as until= and label=."
---

## A container to work with

```console runnable
$ docker run -d --name web nginx:alpine
4bb6bcaec9e103155a2a1309fce0ab68360aa9ef597ed886a77e2c57f28262e2
```

`-d` runs the container in the background and prints its ID (lesson 6 covers it).

```console runnable
$ docker ps
CONTAINER ID   IMAGE          COMMAND                  CREATED                  STATUS                  PORTS     NAMES
4bb6bcaec9e1   nginx:alpine   "/docker-entrypoint.…"   Less than a second ago   Up Less than a second   80/tcp    web
```

`docker ps`, short for `docker container ls`, lists **running** containers:

- **`COMMAND`**: `"/docker-entrypoint.…"`, cut short. nginx's image starts a script, which then starts nginx.
- **`STATUS`**: `Up` and for how long. `Up` means running.
- **`PORTS`**: `80/tcp`, a port the image declares. It isn't published: nothing outside can reach it yet (lesson 7, *Publishing a port*).

```console runnable
$ docker ps --no-trunc --format '{{.ID}} {{.Command}}'
4bb6bcaec9e103155a2a1309fce0ab68360aa9ef597ed886a77e2c57f28262e2 "/docker-entrypoint.sh nginx -g 'daemon off;'"
```

`--no-trunc` prints everything in full: the 64-digit ID and the whole command, `/docker-entrypoint.sh nginx -g 'daemon off;'`. `--format` with `{{.ID}}` and `{{.Command}}` keeps only those two columns.

## Pointing at a container

Every container command takes a container as its full ID, its short ID, its name, or any start of the ID that is unique ("You can reference a container by its ID, ID-prefix, or name", from the docs, *docker container kill*):

```console runnable
$ ID=$(docker ps -q --filter name=web); echo $ID; docker inspect -f '{{.Name}} {{.State.Status}}' ${ID:0:3}
4bb6bcaec9e1
/web running
```

`${ID:0:3}` is the first three characters, `4bb`: enough for Docker to find `/web`. An image name is **not** a container name:

```console runnable
$ docker stop nginx:alpine; echo "exit $?"
Error response from daemon: No such container: nginx:alpine
exit 1
```

`No such container: nginx:alpine`, exit 1.

## States

A container is always in one of seven states. The `status` filter lists them (from the docs, *docker container ls*): "One of `created`, `restarting`, `running`, `removing`, `paused`, `exited`, or `dead`."

```diagram container-lifecycle
The commands that move a container between states.
```

Five of them, made on purpose:

```console runnable
$ docker create --name made alpine sleep 300 >/dev/null; docker run -d --name paused alpine sleep 300 >/dev/null; docker pause paused; docker run --name done alpine true; docker run -d --name crashy --restart always alpine sh -c 'sleep 1; exit 1' >/dev/null
paused
```

- **`made`**: `docker create`, never started.
- **`paused`**: running, then `docker pause` (it prints the name). "The `docker pause` command suspends all processes in the specified containers. On Linux, this uses the freezer cgroup ... With the freezer cgroup the process is unaware, and unable to capture, that it is being suspended" (from the docs).
- **`done`**: ran `true` and ended.
- **`crashy`**: `--restart always`, and a command that fails after a second.

`--restart` sets a **restart policy**: the daemon starts the container again when it ends ([[configuring-containers]] covers the four policies). Watch `crashy` once a second:

```console runnable
$ for i in 1 2 3 4 5 6; do docker inspect -f '{{.Name}} {{.State.Status}} restarts={{.RestartCount}}' crashy; sleep 1; done
/crashy running restarts=0
/crashy restarting restarts=1
/crashy running restarts=1
/crashy running restarts=2
/crashy running restarts=3
/crashy restarting restarts=4
```

`running`, `restarting`, `running`, and `RestartCount` climbing. Between a crash and the next start the container is `restarting`. "An increasing delay (double the previous delay, starting at 100 milliseconds) is added before each restart to prevent flooding the server" (from the docs), up to a minute between tries.

The two states you rarely see: **`removing`**, for the moment a container is being deleted, and **`dead`**. Removal marks a container dead before it deletes its files ("Mark container dead. We don't want anybody to be restarting it.", from the source, `daemon/delete.go`); if deleting the files then fails, the container is left `dead`.

### Listing them

```console runnable
$ docker ps
CONTAINER ID   IMAGE          COMMAND                  CREATED         STATUS                  PORTS     NAMES
5687cd6f48da   alpine         "sh -c 'sleep 1; exi…"   6 seconds ago   Up Less than a second             crashy
fb5aab2c65c2   alpine         "sleep 300"              6 seconds ago   Up 6 seconds (Paused)             paused
4bb6bcaec9e1   nginx:alpine   "/docker-entrypoint.…"   6 seconds ago   Up 6 seconds            80/tcp    web
```

Plain `docker ps` shows three: `crashy` (`Up Less than a second`, it just started again), `paused` (`Up 6 seconds (Paused)`) and `web`. Paused and restarting containers count as running.

```console runnable
$ docker ps -a
CONTAINER ID   IMAGE          COMMAND                  CREATED         STATUS                     PORTS     NAMES
5687cd6f48da   alpine         "sh -c 'sleep 1; exi…"   6 seconds ago   Up Less than a second                crashy
93ebb4df2c78   alpine         "true"                   6 seconds ago   Exited (0) 6 seconds ago             done
fb5aab2c65c2   alpine         "sleep 300"              6 seconds ago   Up 6 seconds (Paused)                paused
8ad44df2b09b   alpine         "sleep 300"              6 seconds ago   Created                              made
4bb6bcaec9e1   nginx:alpine   "/docker-entrypoint.…"   6 seconds ago   Up 6 seconds               80/tcp    web
```

`-a` (`--all`) shows every state: `done` with `Exited (0) 6 seconds ago`, and `made` with `Created`.

```console runnable
$ docker ps -a --format 'table {{.Names}}\t{{.State}}\t{{.Status}}'
NAMES     STATE     STATUS
crashy    running   Up Less than a second
done      exited    Exited (0) 6 seconds ago
paused    paused    Up 6 seconds (Paused)
made      created   Created
web       running   Up 6 seconds
```

`{{.State}}` is the state as one word; `{{.Status}}` is the human text the `STATUS` column shows. `table` at the start of a `--format` keeps the column headers.

```console runnable
$ docker ps -a --filter status=created --filter status=paused --format '{{.Names}} {{.State}}'; docker ps -q; docker ps -l --format '{{.Names}}'; docker ps -n 2 --format '{{.Names}}'
paused paused
made created
5687cd6f48da
fb5aab2c65c2
4bb6bcaec9e1
crashy
crashy
```

Four more ways to list:

- **`--filter status=created --filter status=paused`**: two values for the same filter means either one: `paused` and `made`.
- **`-q`** (`--quiet`): only IDs, one per line, the running containers. Scripts feed these to other commands.
- **`-l`** (`--latest`): "Show the latest created container (includes all states)" (from the docs): `crashy`.
- **`-n 2`** (`--last`): the last two created, any state: `crashy` and `done`.

The filters `docker ps` accepts (from the docs):

| Filter | What it matches |
| --- | --- |
| `id`, `name` | The container's ID or name |
| `label` | A label, `<key>` or `<key>=<value>` |
| `exited` | An exit code. Only useful with `--all` |
| `status` | One of the seven states |
| `ancestor` | Containers "which share a given image as an ancestor": created from that image, or from one built on it |
| `before`, `since` | Created before or after a given container |
| `volume`, `network` | Running containers using a volume or a network |
| `publish`, `expose` | Containers that publish or expose a port |
| `health` | `starting`, `healthy`, `unhealthy` or `none` |
| `is-task` | Containers that are a task of a swarm service |

```console runnable
$ docker rm -f crashy; docker unpause paused; docker ps -s --format 'table {{.Names}}\t{{.Size}}'
crashy
paused
NAMES     SIZE
paused    4.1kB (virtual 9.34MB)
web       81.9kB (virtual 66.8MB)
```

`docker rm -f crashy` removes the restarting container and `docker unpause` resumes `paused`. `-s` (`--size`) adds **`SIZE`**: "the amount of data (on disk) that is used for the _writable_ layer of each container", and in brackets the **virtual** size, "the total amount of disk-space used for the read-only _image_ data used by the container and the writable layer" (from the docs). nginx has written 81.9kB of its own; the sleeping `alpine` only 4.1kB.

```quiz
id: ps-all
question: Which command lists stopped containers as well as running ones?
options:
  - "`docker ps`"
  - text: "`docker ps -a`"
    correct: true
  - "`docker images -a`"
  - "`docker ps -q`"
explain: Plain `docker ps` shows running containers only (paused and restarting ones count as running). `-a`, or `--all`, adds every other state.
```

```quiz
id: restarting-state
question: "A container with `--restart always` keeps crashing. Which states does `docker inspect` show it in, over a few seconds?"
options:
  - Only `exited`
  - text: "`running` and `restarting`, with `RestartCount` going up"
    correct: true
  - Only `dead`
  - "`paused`"
explain: The daemon starts it again after each exit, with a growing delay in between. During that delay it is `restarting`.
```

## Stopping gracefully

"The main process inside the container will receive `SIGTERM`, and after a grace period, `SIGKILL`. The first signal can be changed with the `STOPSIGNAL` instruction in the container's Dockerfile, or the `--stop-signal` option to `docker run` and `docker create`" (from the docs, *docker container stop*). The grace period: "If no default is configured for the container, the Daemon determines the default, and is 10 seconds for Linux containers, and 30 seconds for Windows containers."

### A program that handles its stop signal

```console runnable
$ docker image inspect -f '{{.Config.StopSignal}}' nginx:alpine; time docker stop web; docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' web
SIGQUIT
web

real	0m0.131s
user	0m0.003s
sys	0m0.003s
exited 0
```

nginx's image sets `STOPSIGNAL SIGQUIT`, nginx's signal for a graceful shutdown. `time` measures the command: **0.131 seconds** (`real`), and `exited 0`. nginx caught the signal, finished, and exited cleanly.

### A program that doesn't

```console runnable
$ docker run -d --name sleeper alpine sleep 300 >/dev/null; T=$(date +%s); time docker stop sleeper; docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' sleeper
sleeper

real	0m10.122s
user	0m0.011s
sys	0m0.006s
exited 137
```

`sleep 300` takes **10.122 seconds**, the whole grace period, and ends with **137**. The kernel treats a container's PID 1 specially: a signal PID 1 has no handler for is ignored, not acted on. `sleep` installs no handler for `SIGTERM`, so the `SIGTERM` did nothing, and after 10 seconds Docker sent `SIGKILL`, which can't be ignored. 137 is 128 + 9, the number of `SIGKILL`.

The events tell the same story:

```console runnable
$ docker events --since $(($(date +%s) - 12)) --until $(($(date +%s) + 1)) --filter container=sleeper --format '{{.Action}} signal={{.Actor.Attributes.signal}} exitCode={{.Actor.Attributes.exitCode}}'
create signal=<no value> exitCode=<no value>
start signal=<no value> exitCode=<no value>
kill signal=15 exitCode=<no value>
kill signal=9 exitCode=<no value>
stop signal=<no value> exitCode=<no value>
die signal=<no value> exitCode=137
```

`kill signal=15` (SIGTERM), then, 10 seconds later, `kill signal=9` (SIGKILL), then `stop`, and `die` with `exitCode=137`. The `<no value>` fields are attributes this event doesn't have.

### Changing the grace period

```console runnable
$ docker run -d --name s2 alpine sleep 300 >/dev/null; time docker stop -t 2 s2
s2

real	0m2.112s
user	0m0.006s
sys	0m0.002s
```

`-t 2` (`--timeout`) for this one stop: **2.112 seconds**.

```console runnable
$ docker run -d --name s3 --stop-timeout 1 alpine sleep 300 >/dev/null; docker inspect -f '{{.Config.StopTimeout}}' s3; time docker stop s3
1
s3

real	0m1.131s
user	0m0.003s
sys	0m0.003s
```

`--stop-timeout 1` when the container is created stores the period in its configuration (`Config.StopTimeout`, `1`), and every stop uses it: **1.131 seconds**. "If you set `--stop-timeout` to `-1`, no timeout is applied, and the daemon waits indefinitely for the container to exit" (from the docs). `docker stop -t -1` does the same for one stop.

### Fixing it: an init process

```console runnable
$ docker run -d --name s4 --init alpine sleep 300 >/dev/null; docker exec s4 ps -o pid,args; time docker stop s4; docker inspect -f '{{.State.ExitCode}}' s4
PID   COMMAND
    1 /sbin/docker-init -- sleep 300
    7 sleep 300
    8 ps -o pid,args
s4

real	0m0.077s
user	0m0.004s
sys	0m0.002s
143
```

`--init` puts `docker-init` in the container as PID 1 (from the docs, *docker container run*: "Specifying an init process ensures the usual responsibilities of an init system, such as reaping zombie processes, are performed inside the created container"). `sleep` is now PID 7, an ordinary process. `docker-init` passes `SIGTERM` on to it, and `sleep`, no longer PID 1, dies from it at once: **0.077 seconds**, exit code **143**, 128 + 15, the number of `SIGTERM`.

### Fixing it: the right signal, and a handler

```console runnable
$ docker run -d --name s5 --stop-signal SIGINT alpine sh -c 'trap "echo got INT; exit 0" INT; while true; do sleep 1; done' >/dev/null; sleep 1; time docker stop s5; docker logs s5; docker inspect -f '{{.State.ExitCode}}' s5
s5

real	0m1.092s
user	0m0.012s
sys	0m0.009s
got INT
0
```

`--stop-signal SIGINT` makes `SIGINT` the first signal, and the script sets a handler for it with `trap`. The handler prints `got INT` and exits with 0. Stopped in **1.092 seconds**: the time the running `sleep 1` needed to finish before the shell ran the handler.

```quiz
id: stop-default
question: What does `docker stop` do by default on Linux?
options:
  - Sends SIGKILL immediately
  - text: Sends SIGTERM, waits up to 10 seconds, then sends SIGKILL
    correct: true
  - Sends SIGINT and waits forever
  - text: Pauses the container
    why: That is `docker pause`.
explain: The first signal is SIGTERM unless the image sets STOPSIGNAL or the container was created with `--stop-signal`, and the default grace period for Linux containers is 10 seconds.
```

```quiz
id: why-137
question: A container running `sleep 300` takes 10 seconds to stop and ends with exit code 137. Why?
options:
  - The image is corrupted
  - text: "`sleep` as PID 1 ignored SIGTERM, so Docker sent SIGKILL after the grace period"
    correct: true
  - The container ran out of memory
  - "`docker stop` always takes 10 seconds"
explain: PID 1 ignores signals it has no handler for. 137 is 128 plus signal 9, SIGKILL.
```

```quiz
id: init-143
question: "The same `sleep 300`, run with `--init`, stops at once with exit code 143. What changed?"
options:
  - "`--init` makes `docker stop` send SIGKILL first"
  - text: "`docker-init` is PID 1 and passes SIGTERM to `sleep`, which isn't PID 1 any more and dies from it"
    correct: true
  - "`--init` sets the grace period to 0"
  - "`sleep` installs a handler under `--init`"
explain: 143 is 128 + 15, death by SIGTERM. Only PID 1 is protected from signals it doesn't handle.
```

## Killing, signalling, restarting, waiting

"The main process inside the container is sent `SIGKILL` signal (default), or the signal that is specified with the `--signal` option" (from the docs, *docker container kill*). "While the default (`SIGKILL`) signal will terminate the container, the signal set through `--signal` may be non-terminal, depending on the container's main process. For example, the `SIGHUP` signal in most cases will be non-terminal, and the container will continue running after receiving the signal."

```console runnable
$ docker start web; docker kill -s SIGHUP web; sleep 1; docker logs web 2>&1 | grep -E 'SIGHUP|reconfiguring'; docker inspect -f '{{.State.Status}}' web
web
web
2026/10/05 03:04:58 [notice] 1#1: signal 1 (SIGHUP) received, reconfiguring
2026/10/05 03:04:58 [notice] 1#1: reconfiguring
running
```

`docker start web` runs the stopped container again. `docker kill -s SIGHUP` sends nginx the signal it uses to reload its configuration: its log says `signal 1 (SIGHUP) received, reconfiguring`, and the container is still `running`. `-s` takes a name like `SIGHUP` or a number like `1`.

```console runnable
$ docker kill web; docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' web; docker kill web; echo "exit $?"
web
exited 137
Error response from daemon: cannot kill container: web: container 4bb6bcaec9e103155a2a1309fce0ab68360aa9ef597ed886a77e2c57f28262e2 is not running
exit 1
```

Plain `docker kill`: `SIGKILL`, no grace period, `exited 137`. Killing it again fails: `cannot kill container: web: container 4bb6… is not running`, exit 1.

```console runnable
$ docker start sleeper; docker inspect -f '{{.State.StartedAt}} restarts={{.RestartCount}}' sleeper; docker restart -t 0 sleeper; docker inspect -f '{{.State.StartedAt}} restarts={{.RestartCount}}' sleeper
sleeper
2026-10-05T03:05:00.065506003Z restarts=0
sleeper
2026-10-05T03:05:00.21378767Z restarts=0
```

`docker restart` is a stop followed by a start; `-t 0` gives the stop no grace period. `StartedAt` moves on (03:05:00.065 to 03:05:00.213), but **`RestartCount` stays 0**: it counts only restarts made by a restart policy, as `crashy`'s did.

```console runnable
$ docker run -d --name waiter alpine sh -c 'sleep 2; exit 5' >/dev/null; docker wait waiter
5
```

`docker wait` does what its help says: "Block until one or more containers stop, then print their exit codes". The container ran for 2 seconds and exited with 5, and `docker wait` printed `5`. Scripts use it to wait for a background job and read its result.

```quiz
id: kill-sighup
question: "`docker kill -s SIGHUP web` on an nginx container. What happens?"
options:
  - The container exits with 129
  - text: nginx reloads its configuration and the container keeps running
    correct: true
  - Docker refuses, because only SIGKILL is allowed
  - The container restarts
explain: "`docker kill` only delivers a signal. What happens next is up to the program: nginx treats SIGHUP as reload."
```

## Checkpoint and restore, which this daemon will not do

There is a fourth thing you can do to a running container besides stopping, killing and pausing it:
write its memory to disk, and start it again later from exactly that moment. It is called
checkpointing, and it is the one lifecycle operation this lab cannot perform - which is worth seeing,
because the refusal tells you what it needs:

```console runnable
$ docker checkpoint
docker checkpoint is only supported on a Docker daemon with experimental features enabled
$ docker info 2>/dev/null | grep -i '^ Experimental'
 Experimental: false
$ command -v criu || echo absent
absent
```

Two separate requirements, and the node has neither. **`experimental`** must be true in the
daemon's configuration ([[engine-administration]]); until it is, the CLI does not register the
command family at all, which is why `docker start --help` on this node lists only `-a`, `-i` and
`--detach-keys`, with no `--checkpoint`. And the daemon needs **CRIU** - Checkpoint/Restore In
Userspace - which the docs require at "version 2.0 or later", installed separately from Docker.

What it would do, from the CLI reference:

| Command | Does |
| --- | --- |
| `docker checkpoint create [OPTIONS] CONTAINER CHECKPOINT` | "Create a checkpoint from a running container" |
| `docker checkpoint ls CONTAINER` | "List checkpoints for a container" |
| `docker checkpoint rm CONTAINER CHECKPOINT` | "Remove a checkpoint" |

`create` takes two options: **`--leave-running`**, which keeps the container running after the
checkpoint is written - without it, checkpointing stops the container, because the default
assumption is that you are moving it rather than copying it - and **`--checkpoint-dir`**, "use a
custom checkpoint storage directory", for putting the memory image somewhere other than under the
container's own directory.

Restoring is not its own command. It is an option on the `start` you already know:

```sh
docker start --checkpoint CHECKPOINT_ID CONTAINER
```

So a checkpoint is a *named saved state belonging to a container*, not a free-standing object: `ls`
and `rm` both take the container first, and the container has to still exist to be restored into.
That is the difference between this and `docker commit` ([[images-and-registries]]), which gives you
an image and forgets the process entirely. A checkpoint keeps the running process - its memory,
its open files, its place in the code - and keeps nothing you could push to a registry.

Two limitations the docs name, both from CRIU rather than Docker: "seccomp is only supported by
CRIU in very up-to-date kernels", and a container given a terminal with `-t` cannot be
checkpointed at all - the attempt fails. Between those, the experimental flag, and the separate
CRIU install, this is a feature to know the shape of rather than one to plan around. It has been
experimental for its entire life, and the docs' standard warning applies: "Experimental features
are intended for testing and feedback as their functionality or design may change between releases
without warning or can be removed entirely in a future release."

## Removing containers

```console runnable
$ docker rm sleeper; echo "exit $?"
Error response from daemon: cannot remove container "sleeper": container is running: stop the container before removing or force remove
exit 1
```

`docker rm` removes a container that isn't running. On a running one it refuses: `cannot remove container "sleeper": container is running: stop the container before removing or force remove`, exit 1.

```console runnable
$ docker rm -f sleeper; docker rm nothing-here; echo "exit $?"
sleeper
Error response from daemon: No such container: nothing-here
exit 1
```

`-f` (`--force`): "Force the removal of a running container (uses SIGKILL)" (from the docs). No grace period. A name that doesn't exist: `No such container: nothing-here`, exit 1.

```console runnable
$ docker ps -a --format '{{.Names}} {{.Status}}'
waiter Exited (5) Less than a second ago
s5 Exited (0) 3 seconds ago
s4 Exited (143) 6 seconds ago
s3 Exited (137) 6 seconds ago
s2 Exited (137) 7 seconds ago
done Exited (0) 27 seconds ago
paused Up 27 seconds
made Created
web Exited (137) 2 seconds ago
```

What is left: six stopped containers, `made` in `Created`, `web` killed, and `paused`, running again.

```console runnable
$ docker container prune -f
Deleted Containers:
50ca7afe78424bab02273247b9d2f53566081886c4ef1f495bee9e07632584c2
fb8492c65d1a6ee98a0119d6d089e3fce9d90091d8202538db6bd903e1a5a716
b981396e1cf83204653021eb62b0d13c18b7de03f4ffc1fcf2858779a2fc398a
a752258bc034983f07f333f5e03752804dc707e1794f8aec667df7a4221dd937
cec478f90baab1a910ad8fa50c4142ec4e6836f29e7f871fa856b34586f1aa3f
93ebb4df2c7873da572f3122b41e4f339137744ff860fb0168691ebba4324520
8ad44df2b09bda5dd56daab63deecd86428257c942f8013762cf70865733cce7
4bb6bcaec9e103155a2a1309fce0ab68360aa9ef597ed886a77e2c57f28262e2

Total reclaimed space: 114.7kB
```

`docker container prune` "Removes all stopped containers" (from the docs); `-f` skips the `Are you sure?` question. It printed eight full IDs, the seven `Exited` containers and `made`: a container that never started counts as stopped too. `Total reclaimed space` adds up their writable layers.

```console runnable
$ docker ps -a --format '{{.Names}} {{.Status}}'
paused Up 27 seconds
```

Only the running `paused` is left (`done` is the end-of-capture marker, not a container). `docker rm` has one more flag worth knowing now: `-v` (`--volumes`) "Remove anonymous volumes associated with the container" ([[storage]]).

```quiz
id: rm-running
question: "`docker rm web` fails because `web` is running. Which command removes it in one step?"
options:
  - text: "`docker rmi web`"
    why: rmi removes images.
  - text: "`docker rm -f web`"
    correct: true
  - "`docker kill -a web`"
  - "`docker prune web`"
explain: "`-f`, or `--force`, kills the running container with SIGKILL and then removes it."
```

```quiz
id: prune-created
question: "`docker container prune -f` runs while you have a running container, an exited one and one in `Created`. Which are removed?"
options:
  - Only the exited one
  - text: The exited one and the created one
    correct: true
  - All three
  - None, prune only removes images
explain: Prune removes every container that isn't running. A container that was created and never started counts.
```

```command
id: stop-timeout
question: Stop the container `db`, waiting at most 3 seconds before it is killed.
accept:
  - docker stop -t 3 db
  - docker stop --timeout 3 db
  - docker stop --timeout=3 db
  - docker container stop -t 3 db
  - docker container stop --timeout 3 db
pattern: '^docker (container )?stop (-t|--timeout)[ =]3 db$'
explain: "`-t` sets the grace period, in seconds, for this one stop."
```

```mistakes
- **Seeing nothing in `docker ps` and thinking the container is gone.** Stopped containers only show with `docker ps -a`.
- **Expecting `docker stop` to delete the container.** Stopping keeps it. `docker rm` deletes it.
- **Living with 10-second stops.** A process that ignores SIGTERM as PID 1 is the cause: use `--init`, a signal it handles (`--stop-signal`), or a handler of its own.
- **Using `docker rm -f` or `docker kill` by habit.** Both skip the graceful shutdown, which can lose work in databases or queues.
- **Reading `RestartCount` after `docker restart`.** It counts only restarts made by a restart policy.
- **Running `docker container prune -f` without looking first.** It removes created and exited containers you may still want to inspect.
```

## Practice

```task
id: sleeper
title: Feel the grace period
goal: Run `alpine` with the command `sleep 300` in the background, named `sleeper`. Then stop it with `time docker stop sleeper` and watch how long it takes.
hints:
  - "`docker run -d --name sleeper alpine sleep 300`"
checks:
  - name: sleeper was stopped by SIGKILL after the grace period
    run: docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' sleeper
    expect: exited 137
solution: |
  docker run -d --name sleeper alpine sleep 300
  time docker stop sleeper
```

```task
id: polite
title: Stop it in under a second
goal: |
  Run `alpine` with `sleep 300` in the background again, this time named `polite`, so that `docker stop polite` takes well under a second. Then stop it.
hints:
  - "One flag of `docker run` puts a small init process in the container as PID 1."
  - "A process that is not PID 1 dies from SIGTERM; expect exit code 143."
checks:
  - name: polite runs with an init process
    run: docker inspect -f '{{.HostConfig.Init}}' polite
    expect: "true"
  - name: polite was stopped by SIGTERM, not SIGKILL
    run: docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' polite
    expect: exited 143
solution: |
  docker run -d --init --name polite alpine sleep 300
  time docker stop polite
```

```task
id: wait-code
title: Wait for a result
goal: |
  Run a container named `job` in the background, from `alpine`, whose command is `sh -c 'sleep 2; exit 7'`. Use `docker wait` to wait for it and save the exit code it prints to `~/lab/m01/job.txt`.
hints:
  - "`docker wait NAME` blocks until the container stops, then prints its exit code."
  - "Create the folder first with `mkdir -p ~/lab/m01`."
checks:
  - name: job exited with 7
    run: docker inspect -f '{{.State.ExitCode}}' job
    expect: "7"
  - name: job.txt holds the exit code
    run: cat /home/learner/lab/m01/job.txt
    expect: "7"
solution: |
  mkdir -p /home/learner/lab/m01
  docker run -d --name job alpine sh -c 'sleep 2; exit 7'
  docker wait job > /home/learner/lab/m01/job.txt
```

```task
id: doomed
title: Remove a running container
goal: Run `nginx:alpine` in the background as `doomed`. Try `docker rm doomed` and read the error. Then remove it anyway, in one command.
hints:
  - Force removal has a short flag.
checks:
  - name: doomed existed and was destroyed
    run: docker events --since 30m --until "$(( $(date +%s) + 1 ))" --filter container=doomed --filter event=destroy --format '{{.Action}}' | head -1
    expect: destroy
  - name: It is gone
    run: docker container inspect doomed >/dev/null 2>&1 || echo removed
    expect: removed
solution: |
  docker run -d --name doomed nginx:alpine
  docker rm -f doomed
```

```exercise
id: cleanup-script
title: Clean up by image
prompt: |
  After a morning of experiments you have many containers made from `alpine`, some running and some stopped, plus a few from other images you want to keep.

  Write a script that removes **every container created from `alpine`**, running or not, and leaves all other containers alone. Use `docker ps` with `-a`, `-q` and `--filter ancestor=alpine` to find them.

  Press **Save to sandbox and check**: the checker first creates a running `alpine` container, a stopped one and a `busybox` one called `keep-me`, then runs your script and looks at what is left.
file: /home/learner/lab/m01/cleanup.sh
lang: shell
starter: |
  #!/bin/sh
  # remove every container created from the alpine image
lint:
  - name: Uses docker ps with a filter
    match: 'docker (ps|container ls).*--filter'
  - name: Force-removes
    match: 'docker (rm|container rm) (-f|--force)'
before: |
  docker rm -f keep-me alp-run alp-stop >/dev/null 2>&1
  docker run -d --name keep-me busybox sleep 600 >/dev/null
  docker run -d --name alp-run alpine sleep 600 >/dev/null
  docker create --name alp-stop alpine true >/dev/null
checks:
  - name: Your script runs
    run: sh /home/learner/lab/m01/cleanup.sh >/dev/null 2>&1; echo done
    expect: done
  - name: No alpine containers are left
    run: docker ps -aq --filter ancestor=alpine | wc -l
    expect: "0"
  - name: The busybox container was left alone
    run: docker inspect -f '{{.State.Running}}' keep-me
    expect: "true"
solution: |
  #!/bin/sh
  # remove every container created from the alpine image
  ids=$(docker ps -aq --filter ancestor=alpine)
  [ -n "$ids" ] && docker rm -f $ids
  true
```
