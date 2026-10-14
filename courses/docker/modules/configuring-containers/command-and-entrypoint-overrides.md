---
id: command-and-entrypoint-overrides
title: Override the command and entrypoint
summary: Every image ships with a default command. Read where it lives, watch how Docker joins ENTRYPOINT and CMD into the process it starts, replace either one at run time, and read the exit code when the process never ran.
minutes: 25
objectives:
  - Read an image's default `Entrypoint` and `Cmd`, and a container's final `.Path` and `.Args`, with `docker inspect`
  - Replace the default command with arguments after the image name, and say what an entrypoint script does with them
  - Replace or remove the entrypoint with `--entrypoint`, knowing it takes one literal program name and clears `Cmd`
  - Tell exit codes 125, 126 and 127 apart from the process's own code, and find them later with `.State.ExitCode` and `.State.Error`
  - Explain why a shell running as PID 1 ignores SIGTERM and why `docker run -d` always exits 0
sources:
  - title: "Running containers: default command and options"
    url: https://docs.docker.com/engine/containers/run/#default-command-and-options
  - title: "Running containers: default entrypoint"
    url: https://docs.docker.com/engine/containers/run/#default-entrypoint
  - title: "Running containers: exit status"
    url: https://docs.docker.com/engine/containers/run/#exit-status
  - title: Overriding container defaults
    url: https://docs.docker.com/get-started/docker-concepts/running-containers/overriding-container-defaults/
resources:
  - title: "Understand how CMD and ENTRYPOINT interact"
    url: https://docs.docker.com/reference/dockerfile/#understand-how-cmd-and-entrypoint-interact
    kind: reference
    note: "The full table of shell form and exec form combinations. [[writing-dockerfiles]] writes these instructions yourself."
  - title: "pid_namespaces(7)"
    url: https://man7.org/linux/man-pages/man7/pid_namespaces.7.html
    kind: reference
    note: "The init process and its signals: why PID 1 ignores a SIGTERM it has no handler for."
  - title: "Exit Status (Bash manual)"
    url: https://www.gnu.org/software/bash/manual/html_node/Exit-Status.html
    kind: reference
    note: "Where the 126 and 127 conventions come from, and why a signal shows up as 128 plus its number."
  - title: "nginx image entrypoint script"
    url: https://github.com/nginx/docker-nginx/blob/master/entrypoint/docker-entrypoint.sh
    kind: tool
    note: "The script read in this lesson: setup only for nginx, then exec \"$@\"."
---

## Every image has a default command

`docker run nginx:alpine` never says "start nginx". The image does. Whoever built it stored two defaults in the image's configuration ([[writing-dockerfiles]] writes them with `ENTRYPOINT` and `CMD`):

- **`Entrypoint`**: the program that always runs.
- **`Cmd`**: the default arguments, or the whole command when there is no entrypoint.

```console runnable
$ for i in nginx:alpine alpine:3.22 busybox; do docker image inspect -f "$i {{json .Config.Entrypoint}} {{json .Config.Cmd}}" $i; done
nginx:alpine ["/docker-entrypoint.sh"] ["nginx","-g","daemon off;"]
alpine:3.22 null ["/bin/sh"]
busybox null ["sh"]
```

- **`nginx:alpine ["/docker-entrypoint.sh"] ["nginx","-g","daemon off;"]`**: an entrypoint script, and nginx's command line as its arguments. Docker joins them into one argument list, `/docker-entrypoint.sh nginx -g 'daemon off;'`, and starts it as PID 1.
- **`alpine:3.22 null ["/bin/sh"]`** and **`busybox null ["sh"]`**: no entrypoint, so `Cmd` is the whole command, a shell.

"If the image also specifies an ENTRYPOINT then the CMD or COMMAND get appended as arguments to the ENTRYPOINT" (from the docs, *Running containers*).

```diagram entrypoint-and-cmd
What you type decides which part of the argument list you replace.
```

### What the entrypoint script does with its arguments

```console runnable
$ docker run --rm --entrypoint grep nginx:alpine -n -E '^if \[|^exec|QUIET_LOGS' /docker-entrypoint.sh
7:    if [ -z "${NGINX_ENTRYPOINT_QUIET_LOGS:-}" ]; then
12:if [ "$1" = "nginx" ] || [ "$1" = "nginx-debug" ]; then
47:exec "$@"
```

- **Line 7**: every message is skipped when `NGINX_ENTRYPOINT_QUIET_LOGS` is set.
- **Line 12**: the setup runs only when the first argument is `nginx` or `nginx-debug`.
- **Line 47**: **`exec "$@"`** replaces the script with its arguments, whatever they are. Most entrypoint scripts end this way.

## Replace the command

Anything after the image name replaces `Cmd`. The entrypoint stays: "When you run a container, you can override that CMD instruction just by specifying a new COMMAND" (from the docs).

```console runnable
$ docker run --name d1 nginx:alpine nginx -v; echo "exit $?"; docker inspect -f '{{json .Config.Entrypoint}} {{json .Config.Cmd}}' d1; docker inspect -f '{{.Path}} {{json .Args}}' d1
/docker-entrypoint.sh: /docker-entrypoint.d/ is not empty, will attempt to perform configuration
/docker-entrypoint.sh: Looking for shell scripts in /docker-entrypoint.d/
/docker-entrypoint.sh: Launching /docker-entrypoint.d/10-listen-on-ipv6-by-default.sh
10-listen-on-ipv6-by-default.sh: info: Getting the checksum of /etc/nginx/conf.d/default.conf
10-listen-on-ipv6-by-default.sh: info: Enabled listen on IPv6 in /etc/nginx/conf.d/default.conf
/docker-entrypoint.sh: Sourcing /docker-entrypoint.d/15-local-resolvers.envsh
/docker-entrypoint.sh: Launching /docker-entrypoint.d/20-envsubst-on-templates.sh
/docker-entrypoint.sh: Launching /docker-entrypoint.d/30-tune-worker-processes.sh
/docker-entrypoint.sh: Configuration complete; ready for start up
nginx version: nginx/1.31.6
exit 0
["/docker-entrypoint.sh"] ["nginx","-v"]
/docker-entrypoint.sh ["nginx","-v"]
```

- The **`/docker-entrypoint.sh: …`** lines: the first argument is `nginx`, so the script ran its setup (the scripts in `/docker-entrypoint.d/`), then **`Configuration complete`**.
- **`nginx version: nginx/1.31.6`**: then `exec "$@"` ran `nginx -v`. **`exit 0`**: its exit code is `docker run`'s.
- **`["/docker-entrypoint.sh"] ["nginx","-v"]`**: the container's `Config` keeps the image's entrypoint, with the new `Cmd`.
- **`/docker-entrypoint.sh ["nginx","-v"]`**: `.Path` and `.Args` are the final argument list, as Docker started it.

```console runnable
$ docker run --rm -e NGINX_ENTRYPOINT_QUIET_LOGS=1 nginx:alpine nginx -v; docker run --rm nginx:alpine cat /etc/alpine-release; docker run --rm nginx:alpine ps
nginx version: nginx/1.31.6
3.24.2
PID   USER     TIME  COMMAND
    1 root      0:00 ps
```

- **`nginx version`** alone: with `NGINX_ENTRYPOINT_QUIET_LOGS=1`, the setup ran silently.
- **`3.24.2`**: `cat` is not `nginx`, so the script skipped the setup and went straight to `exec cat /etc/alpine-release`.
- **`1 root … ps`**: `ps` is PID 1. `exec` replaced the script, so no shell stays in between.

```console runnable
$ docker run --rm nginx:alpine sh -c 'echo "PID $$: $0"'
PID 1: sh
```

**`PID 1: sh`**: what `docker run -it --rm nginx:alpine sh` starts, the image's script exec'ing into a shell.

```tip Options go before the image
`docker run [OPTIONS] IMAGE [COMMAND] [ARG...]`: everything after the image name belongs to the container. `docker run nginx:alpine --rm sh` would pass `--rm` to the entrypoint as an argument ([[containers-from-zero]]).
```

```quiz
id: args-replace
question: "`nginx:alpine` has `Entrypoint` `[\"/docker-entrypoint.sh\"]` and `Cmd` `[\"nginx\",\"-g\",\"daemon off;\"]`. What does `docker run nginx:alpine nginx -T` start?"
options:
  - text: "`nginx -T`, skipping the entrypoint"
    why: "Arguments replace `Cmd` only; the entrypoint stays."
  - text: "`/docker-entrypoint.sh nginx -T`"
    correct: true
  - text: "`/docker-entrypoint.sh nginx -g 'daemon off;' nginx -T`"
    why: "The new arguments replace `Cmd`; they are not appended to it."
  - text: "`nginx -g 'daemon off;' -T`"
    why: "Neither part is merged with the other."
explain: "Arguments after the image name replace `Cmd` completely and are passed to the entrypoint, which runs its setup (the first argument is `nginx`) and then `exec`s `nginx -T`."
```

## Replace the entrypoint

"The --entrypoint flag expects a string value, representing the name or path of the binary that you want to invoke when the container starts" (from the docs). The arguments still go after the image name:

```console runnable
$ docker run --name d2 --entrypoint nginx nginx:alpine -v; docker inspect -f '{{json .Config.Entrypoint}} {{json .Config.Cmd}} {{.Path}} {{json .Args}}' d2
nginx version: nginx/1.31.6
["nginx"] ["-v"] nginx ["-v"]
```

- **`nginx version: nginx/1.31.6`** and none of the script's messages: the script never ran.
- **`["nginx"] ["-v"]`**: the new entrypoint, and the arguments as `Cmd`. **`nginx ["-v"]`**: the final argument list.

### It clears the image's Cmd

"Passing --entrypoint clears out any default command set on the image. That is, any CMD instruction in the Dockerfile used to build it" (from the docs):

```console runnable
$ docker run --name d3 --entrypoint echo nginx:alpine; docker inspect -f '{{json .Config.Entrypoint}} {{json .Config.Cmd}}' d3; docker run --rm --entrypoint echo nginx:alpine one two

["echo"] null
one two
```

- The empty line: `echo` ran with no arguments, not with `nginx -g 'daemon off;'`.
- **`["echo"] null`**: `Cmd` is empty.
- **`one two`**: only the arguments you type follow the new entrypoint.

### It is one program, not a command line

```console runnable
$ docker run --rm --entrypoint 'sh -c' nginx:alpine 'echo hi'; echo "exit $?"
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: "sh -c": executable file not found in $PATH

Run 'docker run --help' for more information
exit 127
```

**`exec: "sh -c": executable file not found in $PATH`**, exit **127**: runc looked for a program whose name is `sh -c`, space included.

```console runnable
$ docker run --rm --entrypoint '["sh","-c"]' nginx:alpine 'echo hi'; echo "exit $?"
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: "[\"sh\",\"-c\"]": executable file not found in $PATH

Run 'docker run --help' for more information
exit 127
```

The same for JSON: **`exec: "[\"sh\",\"-c\"]"`**. The CLI flag is one string, taken literally, unlike the Dockerfile's exec form.

```console runnable
$ docker run --rm --entrypoint sh nginx:alpine -c 'echo hi from $0, PID $$'
hi from sh, PID 1
```

**`hi from sh, PID 1`**: the executable in `--entrypoint`, its options after the image name.

### An empty entrypoint

```console runnable
$ docker run --rm --entrypoint '' nginx:alpine id; docker run --rm --entrypoint '' nginx:alpine; echo "exit $?"; docker run --rm --entrypoint '' alpine:3.22; echo "exit $?"
uid=0(root) gid=0(root) groups=0(root),0(root),1(bin),2(daemon),3(sys),4(adm),6(disk),10(wheel),11(floppy),20(dialout),26(tape),27(video)
docker: Error response from daemon: no command specified

Run 'docker run --help' for more information
exit 125
docker: Error response from daemon: no command specified

Run 'docker run --help' for more information
exit 125
```

- **`uid=0(root) …`**: `--entrypoint ''` removes the entrypoint, and `id` is the whole command.
- **`no command specified`**, exit **125**: with no arguments, there is nothing left to run. The daemon refuses at create, and no container is left behind, unlike 126 and 127 below.
- The same for **`alpine:3.22`**, which has no entrypoint at all: the empty `--entrypoint` still cleared its `Cmd`.

### Programs are found through the container's PATH

```console runnable
$ docker run --rm -e PATH=/nowhere alpine:3.22 ls; echo "exit $?"; docker run --rm -e PATH=/nowhere --entrypoint /bin/ls alpine:3.22 -d /; echo "exit $?"
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: "ls": executable file not found in $PATH

Run 'docker run --help' for more information
exit 127
/
exit 0
```

- **`exec: "ls": executable file not found in $PATH`**, exit **127**: with `PATH=/nowhere` in the container's environment, runc cannot find `ls`. The lookup uses the container's `PATH`, not the host's.
- **`/`** and **`exit 0`**: an absolute path needs no lookup.

```quiz
id: ep-clears-cmd
question: What does `docker run --entrypoint cat nginx:alpine` run?
options:
  - text: "`cat nginx -g 'daemon off;'`"
    why: "`--entrypoint` clears the image's `Cmd`; it is not passed along."
  - text: "`cat` with no arguments"
    correct: true
  - text: "`/docker-entrypoint.sh cat`"
    why: "The script is the entrypoint being replaced."
  - text: Nothing, it is an error
    why: "There is a command, `cat`; only an empty entrypoint with no arguments is refused."
explain: "Passing `--entrypoint` clears the image's default `Cmd`, as `[\"echo\"] null` showed. `cat` with no arguments reads standard input, gets nothing, and exits."
```

```quiz
id: ep-one-word
question: Which command runs `echo hi` through a shell in `nginx:alpine`, without the image's entrypoint script?
options:
  - text: "`docker run --rm --entrypoint \"sh -c\" nginx:alpine 'echo hi'`"
    why: "runc looks for a program named `sh -c` and exits 127."
  - text: "`docker run --rm --entrypoint sh nginx:alpine -c 'echo hi'`"
    correct: true
  - text: "`docker run --rm nginx:alpine --entrypoint sh -c 'echo hi'`"
    why: "After the image name, `--entrypoint` is just an argument to the image's script."
  - text: "`docker run --rm --entrypoint=sh -c 'echo hi' nginx:alpine`"
    why: "`-c` before the image is read as a `docker run` option (`--cpu-shares`)."
explain: "`--entrypoint` names a single executable. Its arguments, `-c 'echo hi'`, go after the image name."
```

## docker exec uses neither

```console runnable
$ docker run -d --name web nginx:alpine > /dev/null; sleep 1; docker exec web nginx -v; docker exec web ps -o pid,args; docker inspect -f '{{.Path}} {{json .Args}}' web
nginx version: nginx/1.31.6
PID   COMMAND
    1 nginx: master process nginx -g daemon off;
   30 nginx: worker process
   31 nginx: worker process
   32 nginx: worker process
   33 nginx: worker process
   40 ps -o pid,args
/docker-entrypoint.sh ["nginx","-g","daemon off;"]
```

- **`nginx version`**: `docker exec web nginx -v` runs `nginx` directly. The entrypoint and `Cmd` apply only to the container's main process.
- **`1 nginx: master process nginx -g daemon off;`**: PID 1 is nginx; the script `exec`'d into it.
- **`/docker-entrypoint.sh ["nginx","-g","daemon off;"]`**: `.Path` still records what Docker started, not what it became.

## Reading exit codes

`docker run` in the foreground exits with the container's exit code. Three values mean the process never ran (from the docs):

- 125: "Exit code 125 indicates that the error is with Docker daemon itself."
- 126: "Exit code 126 indicates that the specified contained command can't be invoked."
- 127: "Exit code 127 indicates that the contained command can't be found."
- "Any exit code other than 125, 126, and 127 represent the exit code of the provided container command."

The docs' example messages (`Container command '/etc' could not be invoked`) are older than what Docker 29 prints:

```console runnable
$ docker run busybox sh -c 'exit 3'; echo "exit $?"; docker run --name c126 busybox /etc; echo "exit $?"; docker run --name c127 busybox sleepp 1; echo "exit $?"; docker run --name c126b busybox /etc/passwd; echo "exit $?"
exit 3
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: "/etc": is a directory: permission denied

Run 'docker run --help' for more information
exit 126
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: "sleepp": executable file not found in $PATH

Run 'docker run --help' for more information
exit 127
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: "/etc/passwd": permission denied

Run 'docker run --help' for more information
exit 126
```

- **`exit 3`**: the shell's own code.
- **`exec: "/etc": is a directory: permission denied`**, **126**: found, but not runnable.
- **`exec: "sleepp": executable file not found in $PATH`**, **127**: a typo.
- **`exec: "/etc/passwd": permission denied`**, **126**: a file without the execute bit.

The errors come from runc's container init, through containerd's shim (*The Engine's moving parts*), which is why each starts with `failed to create task for container`.

```console runnable
$ docker ps -a --filter name=c12 --format '{{.Names}}: {{.Status}}'; for c in c126 c126b c127; do docker inspect -f "$c {{.State.Status}} {{.State.ExitCode}} {{.State.Error}}" $c | sed 's/runc create failed: //'; done
c126b: Created
c127: Created
c126: Created
c126 created 126 failed to create task for container: failed to create shim task: OCI runtime create failed: unable to start container process: error during container init: exec: "/etc": is a directory: permission denied
c126b created 126 failed to create task for container: failed to create shim task: OCI runtime create failed: unable to start container process: error during container init: exec: "/etc/passwd": permission denied
c127 created 127 failed to create task for container: failed to create shim task: OCI runtime create failed: unable to start container process: error during container init: exec: "sleepp": executable file not found in $PATH
```

- **`Created`** for all three: the container exists, but its process never started.
- **`created 126 …`**, **`created 127 …`**: `.State.ExitCode` and `.State.Error` keep the code and the message.

```console runnable
$ docker run --rm busybox nosuch; echo "exit $?"; docker ps -aq --filter ancestor=busybox --filter status=created | wc -l
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: "nosuch": executable file not found in $PATH

Run 'docker run --help' for more information
exit 127
3
```

**`exit 127`**, and **`3`** created containers: the three named ones above. With `--rm`, the failed container was removed too.

```console runnable
$ docker run -d --name three busybox sh -c 'exit 3'; echo "exit $?"; docker wait three; docker start -a three; echo "exit $?"
7045e4130ace87f054627ca331bc80f9762be5ec02d633804ea9806a74b70a3c
exit 0
3
exit 3
```

- **`<id64>`** and **`exit 0`**: `docker run -d` exits 0 once the container starts; the process's code comes later.
- **`3`**: `docker wait` prints it.
- **`exit 3`**: `docker start -a` runs it again, attached, and returns the code.

```console runnable
$ docker run --rm busybox sh -c 'kill -TERM $$; echo still here'; echo "exit $?"; docker run --rm busybox sh -c 'sleep 30 & kill -TERM $!; wait $!; echo "sleep ended with $?"'; docker run --rm busybox sh -c 'exit 300'; echo "exit $?"
still here
exit 0
sleep ended with 143
Terminated
exit 44
```

- **`still here`**, **`exit 0`**: a shell running as PID 1 sent itself SIGTERM, and nothing happened. "Only signals for which the "init" process has established a signal handler can be sent to the "init" process by other members of the PID namespace" (from the man page, `pid_namespaces(7)`). That is why `--init` exists ([[containers-from-zero]]).
- **`sleep ended with 143`**: a child that is not PID 1 dies on SIGTERM, 128 + 15. **`Terminated`** is the shell reporting its background job.
- **`exit 44`**: exit codes are one byte, so `exit 300` is 300 − 256.

```quiz
id: code-127
question: "`docker run -d --name api myapp:1.0 server.py` fails and `docker ps -a` shows `api` as `Created`. Its exit code is 127. What is the most likely cause?"
options:
  - text: The daemon is not running
    why: "That fails before any container exists, with 125 or a connection error."
  - text: "`server.py` is not an executable on the container's `PATH`"
    correct: true
  - text: The container ran out of memory
    why: "An OOM kill is 137, and the container would be `Exited`, not `Created`."
  - text: Port 80 is already in use
    why: "Port conflicts fail the start with 125."
explain: "127 means the command could not be found. The arguments replaced the image's command, so runc tried to execute `server.py` through `PATH`. It probably needed `python server.py`, or a path such as `./server.py`."
```

```command
id: shell-instead
question: Start an interactive shell in `nginx:alpine` instead of the web server, and remove the container when you exit. Keep the image's entrypoint.
accept:
  - docker run -it --rm nginx:alpine sh
  - docker run --rm -it nginx:alpine sh
  - docker run -ti --rm nginx:alpine sh
  - docker run --rm -ti nginx:alpine sh
  - docker container run -it --rm nginx:alpine sh
pattern: '^docker (container )?run(?=.* (-it|-ti|-i -t|-t -i)( |$))(?=.* --rm( |$))( --rm| -it| -ti| -i| -t)+ nginx:alpine (sh|/bin/sh)$'
explain: "The entrypoint script sees `sh` as its first argument, skips the setup and runs `exec \"$@\"`, so `sh` becomes PID 1."
```

```mistakes Common mistakes
- **Putting arguments into `--entrypoint`.** It takes one executable, literally; `"sh -c"` and JSON arrays end in 127. Arguments go after the image name.
- **Forgetting that `--entrypoint` drops the image's `Cmd`.** Even `--entrypoint ''` does. Add the arguments you still need yourself.
- **Losing the setup an entrypoint script does.** Replacing `Cmd` keeps the script; replacing the entrypoint skips it. Prefer the first when you only want different arguments.
- **Reading 126 or 127 as a crash.** Nothing ran: check the spelling, the execute bit, and the container's `PATH`.
- **Trusting `docker run -d`'s exit code.** It is 0 once the container starts. Use `docker wait` or `.State.ExitCode`.
- **Expecting SIGTERM to stop a shell or program running as PID 1.** Without a handler, PID 1 ignores it.
```

## Practice

```task
id: ep-override
title: Borrow a tool from an image
goal: "The `nginx:alpine` image contains the `nginx` binary. Run a container named `ep-override` from `nginx:alpine` whose entrypoint is `nginx`, with `-v` as its only argument, so that the image's entrypoint script never runs. Leave the container in place when it exits."
hints:
  - "`--entrypoint` takes the program name. Arguments go after the image."
  - Do not use `--rm`, so the container is still there to inspect.
checks:
  - name: The container ran nginx with -v
    run: docker inspect -f '{{json .Config.Entrypoint}} {{json .Config.Cmd}}' ep-override
    expect: '["nginx"] ["-v"]'
  - name: It printed only the nginx version
    run: docker logs ep-override 2>&1
    match: 'nginx version: nginx/\d+\.\d+\.\d+'
solution: docker run --name ep-override --entrypoint nginx nginx:alpine -v
```

```task
id: exit-lab
title: Make each exit code happen
goal: |
  Create three containers from `busybox`, without `--rm`, so that each one records a different exit code:

  1. `code-3` exits with **3**, from its own shell command.
  2. `code-126` tries to run `/etc`, which is a directory.
  3. `code-127` tries to run a command that does not exist.

  Then look at them with `docker ps -a` and notice which ones never started.
hints:
  - "`sh -c 'exit 3'` makes a shell exit with code 3."
  - The failing runs print an error and leave the container in the `Created` state. That is what you want here.
checks:
  - name: code-3 exited with 3
    run: docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' code-3
    expect: exited 3
  - name: code-126 could not invoke its command
    run: docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' code-126
    expect: created 126
  - name: code-127 could not find its command
    run: docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' code-127
    expect: created 127
solution: |
  docker run --name code-3 busybox sh -c 'exit 3'
  docker run --name code-126 busybox /etc
  docker run --name code-127 busybox nosuchcommand
  docker ps -a --filter name=code-
```

```exercise
id: peek-script
title: A script that shows an image's defaults
prompt: |
  Write a shell script that takes an image name as its first argument and prints **one line** in this exact format:

  `ENTRYPOINT=<json> CMD=<json>`

  For example, `sh ~/lab/m02/peek.sh alpine:3.22` must print `ENTRYPOINT=null CMD=["/bin/sh"]`. The images are already on the node, so inspect them locally.
file: /home/learner/lab/m02/peek.sh
lang: shell
starter: |
  #!/bin/sh
  # usage: peek.sh IMAGE
  image="$1"
lint:
  - name: Uses docker image inspect
    match: 'docker (image )?inspect'
  - name: Reads the first argument
    match: '\$(1|\{1\})'
checks:
  - name: "alpine:3.22: ENTRYPOINT=null CMD=[\"/bin/sh\"]"
    run: sh /home/learner/lab/m02/peek.sh alpine:3.22
    expect: 'ENTRYPOINT=null CMD=["/bin/sh"]'
  - name: "nginx:alpine shows its entrypoint script and nginx command"
    run: sh /home/learner/lab/m02/peek.sh nginx:alpine
    expect: 'ENTRYPOINT=["/docker-entrypoint.sh"] CMD=["nginx","-g","daemon off;"]'
solution: |
  #!/bin/sh
  # usage: peek.sh IMAGE
  image="$1"
  docker image inspect -f 'ENTRYPOINT={{json .Config.Entrypoint}} CMD={{json .Config.Cmd}}' "$image"
```
