---
id: cmd-vs-entrypoint
title: CMD vs ENTRYPOINT
summary: "ENTRYPOINT is the program an image is, CMD its default arguments. Combine them in all nine ways and read what the runtime would execute, override both from docker run, see a shell-form command keep the shell as PID 1 and a docker stop take 10 seconds, and write entrypoint scripts that end with exec."
minutes: 25
objectives:
  - Predict the process for every combination of `ENTRYPOINT` and `CMD`, in shell and exec form, and read it from `.Path` and `.Args`
  - Override `CMD` with arguments and `ENTRYPOINT` with `--entrypoint`, including clearing it
  - Explain why exec form keeps the program as PID 1 and lets `docker stop` work, and when a shell replaces itself
  - Write an entrypoint script that ends with `exec "$@"`, and know that setting `ENTRYPOINT` resets an inherited `CMD`
sources:
  - title: "Dockerfile reference: understand how CMD and ENTRYPOINT interact"
    url: https://docs.docker.com/reference/dockerfile/#understand-how-cmd-and-entrypoint-interact
  - title: "Dockerfile reference: ENTRYPOINT"
    url: https://docs.docker.com/reference/dockerfile/#entrypoint
  - title: "Dockerfile reference: CMD"
    url: https://docs.docker.com/reference/dockerfile/#cmd
  - title: JSONArgsRecommended
    url: https://docs.docker.com/reference/build-checks/json-args-recommended/
resources:
  - title: "Why Your Dockerized Application Isn't Receiving Signals"
    url: https://hynek.me/articles/docker-signals/
    kind: article
    note: "The shell-form signal problem in depth, with fixes for entrypoint scripts."
  - title: "tini"
    url: https://github.com/krallin/tini
    kind: tool
    note: "A tiny init for containers that forwards signals and reaps zombies. docker run --init uses it."
  - title: "Best practices: ENTRYPOINT"
    url: https://docs.docker.com/build/building/best-practices/#entrypoint
    kind: docs
    note: "Docker's guidance on using ENTRYPOINT for the main command and a helper script for setup."
---
## Two instructions, one command

A container starts one process. "The `CMD` instruction sets the command to be executed when running a container from an image", and "An `ENTRYPOINT` allows you to configure a container that will run as an executable" (from the docs). The process's argument list is the `ENTRYPOINT` followed by the `CMD`, as *Override the command and entrypoint* in [[configuring-containers]] showed from the outside:

- `ENTRYPOINT` is the part that stays: the program the image **is**.
- `CMD` is the part that is easy to replace: "If the user specifies arguments to `docker run` then they will override the default specified in `CMD`, but still use the default `ENTRYPOINT`" (from the docs).

```console runnable
$ cat Dockerfile; docker build -q -t greeter:1.0 . >/dev/null; docker image inspect greeter:1.0 -f '{{json .Config.Entrypoint}} {{json .Config.Cmd}}'
FROM alpine:3.22
ENTRYPOINT ["echo", "greeting:"]
CMD ["world"]
["echo","greeting:"] ["world"]
```

The image's config keeps both as JSON arrays: **`["echo","greeting:"]`** and **`["world"]`**.

```console runnable
$ docker run --rm greeter:1.0; docker run --rm greeter:1.0 docker; docker run --rm greeter:1.0 to you all; docker run --rm --entrypoint echo greeter:1.0 replaced
greeting: world
greeting: docker
greeting: to you all
replaced
```

- **`greeting: world`**: entrypoint, then `CMD`.
- **`greeting: docker`**, **`greeting: to you all`**: everything after the image name replaced `CMD`, word by word, and was appended to the entrypoint.
- **`replaced`**: `--entrypoint echo` replaced the entrypoint, and dropped the image's `CMD` with it; `replaced` became the arguments.

```diagram entrypoint-and-cmd
The same rules as in [[configuring-containers]], now set by your Dockerfile.
```

`--entrypoint` takes one program, with no shell:

```console runnable
$ docker run --rm --entrypoint 'echo hi' greeter:1.0; echo "exit $?"
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: "echo hi": executable file not found in $PATH

Run 'docker run --help' for more information
exit 127
```

**`exec: "echo hi": executable file not found in $PATH`**, **`exit 127`**: the whole string was taken as a program's name. "You can override the `ENTRYPOINT` setting using `--entrypoint`, but this can only set the binary to exec (no `sh -c` will be used)" (from the docs).

```console runnable
$ docker run --rm --entrypoint '' greeter:1.0 date -u +%Y; docker run --rm --entrypoint '' greeter:1.0; echo "exit $?"
2026
docker: Error response from daemon: no command specified

Run 'docker run --help' for more information
exit 125
```

- **`--entrypoint ''`** clears it: **`2026`**, from `date` alone.
- **`no command specified`**, **`exit 125`**: no entrypoint and no command left. The daemon refused the container.

## Every combination

The reference's table, built for real: nine images `FROM scratch`, so nothing is inherited, each with one of the combinations, and a container created from each. `.Path` and `.Args` are what the runtime would execute:

```console runnable
$ for i in 1 2 3 4 5 6 7 8 9; do printf '%s | ' "$(grep -E '^(ENTRYPOINT|CMD)' Dockerfile.$i | tr '\n' ';')"; docker build -q -f Dockerfile.$i -t table:$i . >/dev/null 2>&1; docker create --name t$i table:$i >/dev/null 2>/tmp/err && docker inspect t$i -f '{{.Path}} {{json .Args}}' || cat /tmp/err; done
 | Error response from daemon: no command specified
CMD ["exec_cmd", "p1_cmd"]; | exec_cmd ["p1_cmd"]
CMD exec_cmd p1_cmd; | /bin/sh ["-c","exec_cmd p1_cmd"]
ENTRYPOINT exec_entry p1_entry; | /bin/sh ["-c","exec_entry p1_entry"]
ENTRYPOINT exec_entry p1_entry;CMD ["exec_cmd", "p1_cmd"]; | /bin/sh ["-c","exec_entry p1_entry","exec_cmd","p1_cmd"]
ENTRYPOINT exec_entry p1_entry;CMD exec_cmd p1_cmd; | /bin/sh ["-c","exec_entry p1_entry","/bin/sh","-c","exec_cmd p1_cmd"]
ENTRYPOINT ["exec_entry", "p1_entry"]; | exec_entry ["p1_entry"]
ENTRYPOINT ["exec_entry", "p1_entry"];CMD ["exec_cmd", "p1_cmd"]; | exec_entry ["p1_entry","exec_cmd","p1_cmd"]
ENTRYPOINT ["exec_entry", "p1_entry"];CMD exec_cmd p1_cmd; | exec_entry ["p1_entry","/bin/sh","-c","exec_cmd p1_cmd"]
```

| | no `ENTRYPOINT` | `ENTRYPOINT exec_entry p1_entry` | `ENTRYPOINT ["exec_entry", "p1_entry"]` |
| --- | --- | --- | --- |
| **no `CMD`** | `no command specified` | `/bin/sh -c "exec_entry p1_entry"` | `exec_entry p1_entry` |
| **`CMD ["exec_cmd", "p1_cmd"]`** | `exec_cmd p1_cmd` | `/bin/sh -c "exec_entry p1_entry" exec_cmd p1_cmd` | `exec_entry p1_entry exec_cmd p1_cmd` |
| **`CMD exec_cmd p1_cmd`** | `/bin/sh -c "exec_cmd p1_cmd"` | `/bin/sh -c "exec_entry p1_entry" /bin/sh -c "exec_cmd p1_cmd"` | `exec_entry p1_entry /bin/sh -c "exec_cmd p1_cmd"` |

- **Shell form** is stored as `["/bin/sh", "-c", "<the whole line>"]`: one string for the shell.
- **A shell-form `ENTRYPOINT`** still gets the `CMD` appended, as **`"exec_cmd","p1_cmd"`** after the script. The reference's table leaves them out, because `sh -c` gives them to its script as `$0` and `$1`, and a script that doesn't use them ignores them: "The shell form of `ENTRYPOINT` ignores any `CMD` or `docker run` command line arguments" (from the docs).
- **An exec `ENTRYPOINT` with a shell `CMD`** gets `/bin/sh -c …` as its arguments: "the `ENTRYPOINT` receives a shell invocation as its argument rather than the bare command and parameters" (from the docs).
- **Both in exec form** is the only combination that always means "the program, then its arguments".

```console runnable
$ docker rm t2 t3 t4 t5 t6 t7 t8 t9 >/dev/null; docker image inspect table:9 -f '{{json .Config.Entrypoint}} {{json .Config.Cmd}}'
["exec_entry","p1_entry"] ["/bin/sh","-c","exec_cmd p1_cmd"]
```

**`["/bin/sh","-c","exec_cmd p1_cmd"]`**: the shell-form `CMD`, converted when the image was built. A build check warns about it:

```console runnable
$ docker build --progress=plain -f Dockerfile.9 -t table:9 . 2>&1 | grep -E 'WARN'
#1 WARN: JSONArgsRecommended: JSON arguments recommended for CMD to prevent unintended behavior related to OS signals (line 4)
```

**`JSONArgsRecommended`**: "JSON arguments recommended for CMD to prevent unintended behavior related to OS signals". The next section shows the behaviour.

Two more rules:

```console runnable
$ docker build --progress=plain -t two-cmds . 2>&1 | grep WARN; docker run --rm two-cmds
#1 WARN: MultipleInstructionsDisallowed: Multiple CMD instructions should not be used in the same stage because only the last one will be used (line 2)
second
```

**`MultipleInstructionsDisallowed`**, and **`second`**: "There can only be one `CMD` instruction in a Dockerfile. If you list more than one `CMD`, only the last one takes effect" (from the docs). The same holds for `ENTRYPOINT`.

```console runnable
$ docker build -q -t args-only . >/dev/null; docker run --rm args-only; echo "exit $?"
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: "-c": executable file not found in $PATH

Run 'docker run --help' for more information
exit 127
```

A `CMD` of arguments alone, `["-c", "echo hi"]`, with no `ENTRYPOINT`: **`exec: "-c": executable file not found`**. Its first word is the program.

## Exec form keeps your program as PID 1

### Variables

```console runnable
$ docker build -q -f Dockerfile.exec -t vars:exec . >/dev/null; docker build -q -f Dockerfile.sh -t vars:sh . >/dev/null; docker run --rm vars:exec; docker run --rm vars:sh
$GREETING from $HOME
hello from /root
```

- **`$GREETING from $HOME`**: the exec form ran `echo` with the text as written; no shell, no expansion.
- **`hello from /root`**: `["sh", "-c", "…"]` asks for a shell, which expands both.

### Signals

`docker stop` sends `SIGTERM` to the container's PID 1, waits 10 seconds, then sends `SIGKILL`. Whether your program gets the `SIGTERM` depends on whether it is PID 1. The reference's examples, on `ubuntu:22.04`. First, both in exec form, run with `-H` in place of `-c`:

```console runnable
$ cat Dockerfile.exec; docker build -q -f Dockerfile.exec -t top:exec . >/dev/null; docker run -d --name test top:exec -H >/dev/null; sleep 1; docker top test; docker exec test cat /proc/1/cmdline | tr '\0' ' '; echo
FROM ubuntu:22.04
ENTRYPOINT ["top", "-b"]
CMD ["-c"]
UID                 PID                 PPID                C                   STIME               TTY                 TIME                CMD
root                46230               46205               0                   15:13               ?                   00:00:00            top -b -H
top -b -H
```

- **`top -b -H`**: one process. `docker top` lists the container's processes from the host; **`46230`** is the host's PID for it.
- **`/proc/1/cmdline`** in the container: `top` itself is PID 1.

Anything after the container name is passed straight through to the host's `ps`, so `docker top web -o pid,args` picks the columns. One rule: **the list must include `pid`.** The daemon runs `ps`, then reads the PID column to keep only the processes in this container's cgroup, so a list without it fails before you see any output:

```console runnable
$ docker top web -o args
Error response from daemon: Couldn't find PID field in ps output
```

That is also why `docker top` cannot be trusted to put PID 1 first: it prints `ps`'s order, not the container's. To ask what PID 1 is, read `/proc/1/cmdline` as above.

```console runnable
$ time docker stop test
test

real	0m0.084s
user	0m0.006s
sys	0m0.001s
```

**`0.084s`**: `top` got `SIGTERM` and exited.

The shell form, as in the reference:

```console runnable
$ cat Dockerfile.shell; docker build -q -f Dockerfile.shell -t top:shell . >/dev/null; docker run -d --name test top:shell --ignored-param2 >/dev/null; sleep 1; docker top test; docker inspect test -f '{{.Path}} {{json .Args}}'
FROM ubuntu:22.04
ENTRYPOINT top -b
CMD -- --ignored-param1
UID                 PID                 PPID                C                   STIME               TTY                 TIME                CMD
root                46418               46394               0                   15:13               ?                   00:00:00            /bin/sh -c top -b --ignored-param2
root                46432               46418               0                   15:13               ?                   00:00:00            top -b
/bin/sh ["-c","top -b","--ignored-param2"]
```

- **`/bin/sh -c top -b --ignored-param2`**: PID 1 is the shell, and **`top -b`** is its child. `--ignored-param2` replaced `CMD`, and became the shell's `$0`: `top` never saw it.
- **`/bin/sh ["-c","top -b","--ignored-param2"]`**: the same, as Docker stored it.

```console runnable
$ time docker stop test
test

real	0m10.138s
user	0m0.013s
sys	0m0.005s
```

**`10.138s`**: the shell, as PID 1, has no handler for `SIGTERM`, so the kernel drops it; `top` never got one. After 10 seconds, `SIGKILL` ended both. "If you then run `docker stop test`, the container will not exit cleanly" (from the docs).

The reference's fix for the shell form, `exec`:

```console runnable
$ cat Dockerfile.shellexec; docker build -q -f Dockerfile.shellexec -t top:shellexec . >/dev/null; docker run -d --name test top:shellexec >/dev/null; sleep 1; docker top test
FROM ubuntu:22.04
ENTRYPOINT exec top -b
UID                 PID                 PPID                C                   STIME               TTY                 TIME                CMD
root                46595               46572               0                   15:13               ?                   00:00:00            top -b
```

```console runnable
$ time docker stop test
test

real	0m0.097s
user	0m0.010s
sys	0m0.005s
```

**`top -b`** alone, and **`0.097s`**: `exec` made the shell replace itself with `top`.

Whether a shell does that by itself depends on the shell. Ubuntu's `/bin/sh` is `dash`, which kept itself as PID 1 above. Alpine's is BusyBox:

```console runnable
$ docker run -d --name test alpine:3.22 sh -c 'sleep 300' >/dev/null; sleep 1; docker top test; docker rm -f test >/dev/null
UID                 PID                 PPID                C                   STIME               TTY                 TIME                CMD
root                46716               46691               0                   15:13               ?                   00:00:00            sleep 300
```

**`sleep 300`** is PID 1: BusyBox's `sh -c` replaced itself with a single simple command. Don't count on it: a second command, a pipe or a redirection keeps the shell. Exec form is the same everywhere.

```quiz
id: shell-entry
question: "A Dockerfile has `ENTRYPOINT python app.py` (shell form). What does `docker run myimg --debug` run?"
options:
  - "`python app.py --debug`"
  - text: "`/bin/sh -c \"python app.py\"`, with `--debug` as the shell's `$0`, unused"
    correct: true
  - "`--debug`"
  - "`python --debug`"
explain: A shell-form ENTRYPOINT ignores CMD and run arguments. Exec form, `ENTRYPOINT [\"python\", \"app.py\"]`, would pass `--debug` along.
```

```quiz
id: sigterm-shell
question: "Why can `docker stop` take the full 10 seconds for an image based on Ubuntu with `CMD node server.js`?"
options:
  - Node.js always ignores signals
  - text: The shell is PID 1 and does not forward SIGTERM to node
    correct: true
  - Docker waits 10 seconds for every container
  - Shell form disables `docker stop`
explain: Shell form wraps the command in `/bin/sh -c`. Use exec form so node itself is PID 1 and receives SIGTERM.
```

## Entrypoint scripts

Many images need setup before the main program: a config written from environment variables, a database initialized, permissions fixed. The usual answer is a script as the `ENTRYPOINT` that ends with `exec "$@"`. The reference's example, for PostgreSQL:

```bash
#!/usr/bin/env bash
set -e

if [ "$1" = 'postgres' ]; then
    chown -R postgres "$PGDATA"

    if [ -z "$(ls -A "$PGDATA")" ]; then
        gosu postgres initdb
    fi

    exec gosu postgres "$@"
fi

exec "$@"
```

`"$@"` is the script's arguments, the `CMD` or what you gave `docker run`; `exec` replaces the script with them. A small one of your own, and a copy without `exec`:

```console runnable
$ cat docker-entrypoint.sh; diff docker-entrypoint.sh no-exec.sh; cat Dockerfile
#!/bin/sh
set -e
echo "setup: APP_ENV=${APP_ENV:-dev}, starting $*"
exec "$@"
--- docker-entrypoint.sh
+++ no-exec.sh
@@ -1,4 +1,4 @@
 #!/bin/sh
 set -e
 echo "setup: APP_ENV=${APP_ENV:-dev}, starting $*"
-exec "$@"
+"$@"
FROM nginx:alpine
COPY --chmod=755 docker-entrypoint.sh no-exec.sh /usr/local/bin/
ENTRYPOINT ["docker-entrypoint.sh"]
CMD ["nginx", "-g", "daemon off;"]
```

```console runnable
$ docker build -q -t entry . >/dev/null; docker run -d --name web -e APP_ENV=prod entry >/dev/null; sleep 1; docker logs web 2>&1 | head -1; docker top web -o pid,args | head -3
setup: APP_ENV=prod, starting nginx -g daemon off;
PID                 COMMAND
46879               nginx: master process nginx -g daemon off;
46894               nginx: worker process
```

- **`setup: APP_ENV=prod, starting nginx -g daemon off;`**: the script ran first, with `CMD` as its arguments.
- **`nginx: master process`** is the first process: `exec` replaced the script with nginx.

```console runnable
$ time docker stop web
web

real	0m0.149s
user	0m0.008s
sys	0m0.005s
```

**`0.149s`**: nginx got `SIGTERM`.

```console runnable
$ docker run -d --name web2 --entrypoint no-exec.sh entry nginx -g 'daemon off;' >/dev/null; sleep 1; docker top web2 -o pid,args | head -4
PID                 COMMAND
47002               /bin/sh /usr/local/bin/no-exec.sh nginx -g daemon off;
47016               nginx: master process nginx -g daemon off;
47021               nginx: worker process
```

**`/bin/sh /usr/local/bin/no-exec.sh nginx -g daemon off;`** first, nginx below it: without `exec`, the script waits for its child.

```console runnable
$ time docker stop web2; docker inspect web2 -f '{{.State.ExitCode}}'
web2

real	0m10.150s
user	0m0.011s
sys	0m0.003s
137
```

**`10.150s`** and **`137`**: the script as PID 1 dropped `SIGTERM`, and `SIGKILL` ended the container, 128 + 9.

```console runnable
$ docker run --rm entry sh -c 'echo a shell, after the setup'
setup: APP_ENV=dev, starting sh -c echo a shell, after the setup
a shell, after the setup
```

`docker run IMAGE sh -c …` still runs the setup, then **`a shell, after the setup`**: the arguments replaced `CMD` and went through the script.

```console runnable
$ docker image inspect nginx:alpine -f '{{json .Config.Entrypoint}}'; docker run --rm --entrypoint tail nginx:alpine -n 3 /docker-entrypoint.sh
["/docker-entrypoint.sh"]
fi

exec "$@"
```

`nginx:alpine` is built this way: its entrypoint, `/docker-entrypoint.sh`, ends with **`exec "$@"`**.

### Setting ENTRYPOINT resets CMD

> If `CMD` is defined from the base image, setting `ENTRYPOINT` will reset `CMD` to an empty value. In this scenario, `CMD` must be defined in the current image to have a value.

(from the docs). An image `FROM nginx:alpine` that sets only the same `ENTRYPOINT` again:

```console runnable
$ docker image inspect nginx:alpine -f '{{json .Config.Entrypoint}} {{json .Config.Cmd}}'; docker build -q -t reset . >/dev/null; docker image inspect reset -f '{{json .Config.Entrypoint}} {{json .Config.Cmd}}'
["/docker-entrypoint.sh"] ["nginx","-g","daemon off;"]
["/docker-entrypoint.sh"] null
```

**`null`**: `nginx:alpine`'s `CMD` is gone.

```console runnable
$ docker run --rm reset; echo "exit $?"
exit 0
```

**`exit 0`** and no output: the entrypoint script ran with no arguments, and `exec` with nothing to run ended it. Set `CMD` again after your `ENTRYPOINT`.

```command
id: exec-args
question: Write the exec-form CMD that makes a container run `python -m http.server 8000`.
accept:
  - CMD ["python", "-m", "http.server", "8000"]
  - CMD ["python","-m","http.server","8000"]
pattern: '^CMD \[ ?"python", ?"-m", ?"http\.server", ?"8000" ?\]$'
```

## Practice

```task
id: greeter
title: A command with a default argument
goal: |
  In `/root/lab/m04/greeter`, write a Dockerfile based on `alpine:3.22` whose entrypoint is `echo greeting:` and whose default argument is `world`, both in exec form. Build it as `greeter:1.0`, then try `docker run --rm greeter:1.0`, `docker run --rm greeter:1.0 docker` and `docker run --rm --entrypoint echo greeter:1.0 replaced`.
checks:
  - name: Default, replaced argument and replaced entrypoint all behave
    run: docker run --rm greeter:1.0; docker run --rm greeter:1.0 docker; docker run --rm --entrypoint echo greeter:1.0 replaced
    match: 'greeting: world\ngreeting: docker\nreplaced'
  - name: Both are in exec form
    run: docker image inspect -f '{{json .Config.Entrypoint}} {{json .Config.Cmd}}' greeter:1.0
    expect: '["echo","greeting:"] ["world"]'
solution: |
  mkdir -p /root/lab/m04/greeter && cd /root/lab/m04/greeter
  printf 'FROM alpine:3.22\nENTRYPOINT ["echo", "greeting:"]\nCMD ["world"]\n' > Dockerfile
  docker build -t greeter:1.0 .
  cd /root
```

```exercise
id: counter-tool
title: Package a tool
prompt: |
  Write a Dockerfile based on `busybox` that turns `seq` into a tool: by default it prints the numbers 1 to 3, one per line. Arguments given to `docker run` must replace the default, so `docker run IMAGE 5` prints 1 to 5 and `docker run IMAGE 2 4` prints 2 to 4.
file: /root/lab/m04/counter/Dockerfile
lang: dockerfile
starter: |
  FROM busybox
lint:
  - name: ENTRYPOINT in exec form
    match: '^ENTRYPOINT \['
  - name: CMD in exec form
    match: '^CMD \['
checks:
  - name: The image builds
    run: cd /root/lab/m04/counter && docker build -q -t counter:check . >/dev/null && echo built
    expect: built
  - name: By default it counts to 3
    run: docker run --rm counter:check | tr '\n' ' '
    expect: 1 2 3
  - name: Arguments replace the default
    run: echo "$(docker run --rm counter:check 5 | tr '\n' ' ')| $(docker run --rm counter:check 2 4 | tr '\n' ' ')"
    expect: 1 2 3 4 5 | 2 3 4
solution: |
  FROM busybox
  ENTRYPOINT ["seq"]
  CMD ["3"]
```

```task
id: clean-stop
title: Stop in under a second
goal: |
  `/root/lab/m04/stopper` builds an image whose entrypoint script starts nginx without `exec`, so `docker stop` waits 10 seconds. Fix the script, build it as **stopper:1**, and run it detached as **stopper**.
hints:
  - "The script's last line should replace the shell with the command."
setup: |
  docker rm -f stopper >/dev/null 2>&1; docker image rm stopper:1 >/dev/null 2>&1
  mkdir -p /root/lab/m04/stopper && cd /root/lab/m04/stopper
  printf '#!/bin/sh\necho "starting $*"\n"$@"\n' > entrypoint.sh
  printf 'FROM nginx:alpine\nCOPY --chmod=755 entrypoint.sh /usr/local/bin/\nENTRYPOINT ["entrypoint.sh"]\nCMD ["nginx", "-g", "daemon off;"]\n' > Dockerfile
checks:
  - name: nginx is the container's first process
    run: docker top stopper -o pid,args | awk 'NR==2 {$1=""; sub(/^ +/, ""); print}'
    match: 'nginx: master process.*'
    within: 15
  - name: docker stop returns in under 3 seconds
    run: s=$(date +%s); docker stop stopper >/dev/null; echo $(( $(date +%s) - s < 3 ))
    expect: "1"
solution: |
  cd /root/lab/m04/stopper
  printf '#!/bin/sh\necho "starting $*"\nexec "$@"\n' > entrypoint.sh
  docker build -t stopper:1 .
  docker run -d --name stopper stopper:1
```

```mistakes Common mistakes
- **Shell form for `CMD` or `ENTRYPOINT`.** The shell may stay PID 1 and drop `SIGTERM`, and a shell-form `ENTRYPOINT` ignores arguments. Use exec form.
- **Single quotes in exec form.** It must be JSON, with double quotes.
- **Entrypoint scripts without `exec`.** The script stays PID 1, and `docker stop` waits 10 seconds.
- **Expecting `$VARS` to expand in exec form.** Use `["sh", "-c", "…"]` when you need a shell.
- **Setting `ENTRYPOINT` and losing the base image's `CMD`.** Set `CMD` again.
- **Passing a command line to `--entrypoint`.** It takes one program; put its arguments after the image.
- **Two `CMD` lines.** Only the last counts.
```
