---
id: detached-logs-exec
title: Background containers, logs, and exec
summary: Run containers in the background, read their logs with every flag and the JSON file behind them, run extra processes inside with docker exec, and see what attach really does with Ctrl-C.
minutes: 30
objectives:
  - Run containers in the background and know what keeps them alive
  - Read, follow and trim container logs
  - Run extra commands inside a running container with `docker exec`
  - Tell stdout from stderr in `docker logs` and find the json-file log on disk
  - Use `exec` with `-it`, `-d`, `-u`, `-w` and `-e`, and read its exit codes and events
  - Explain how `docker attach` differs from `exec`, and why `Ctrl-C` there can stop a container
sources:
  - title: Foreground and background
    url: https://docs.docker.com/engine/containers/run/#foreground-and-background
  - title: docker container logs
    url: https://docs.docker.com/reference/cli/docker/container/logs/
  - title: Logging
    url: https://docs.docker.com/engine/logging/
  - title: docker container exec
    url: https://docs.docker.com/reference/cli/docker/container/exec/
  - title: docker container attach
    url: https://docs.docker.com/reference/cli/docker/container/attach/
  - title: docker container top
    url: https://docs.docker.com/reference/cli/docker/container/top/
resources:
  - title: "The Twelve-Factor App: Logs"
    url: https://12factor.net/logs
    kind: article
    note: "Why apps should write logs to stdout as an event stream, which is exactly what docker logs reads."
  - title: "JSON File logging driver"
    url: https://docs.docker.com/engine/logging/drivers/json-file/
    kind: docs
    note: "The default driver behind docker logs, and the options that cap log size."
  - title: "Configure logging drivers"
    url: https://docs.docker.com/engine/logging/configure/
    kind: docs
    note: "Pick a driver per container or for the whole daemon, and choose blocking or non-blocking delivery."
  - title: "nsenter(1)"
    url: https://man7.org/linux/man-pages/man1/nsenter.1.html
    kind: reference
    note: "Enter another process's namespaces. docker exec does the same thing for you."
---
## Foreground and background

"When you start a container, the container runs in the foreground by default. If you want to run the container in the background instead, you can use the `--detach` (or `-d`) flag. This starts the container without occupying your terminal window" (from the docs, *Running containers*).

```console runnable
$ docker run -d --name once busybox echo hi; sleep 1; docker ps --filter name=once -q | wc -l; docker ps -a --filter name=once --format '{{.Names}} {{.Status}}'; docker logs once
073439c266b14cebd0c62ecde070a93180fc77f533e598cb65041ad2d9954de9
0
once Exited (0) 1 second ago
hi
```

`-d` prints the new container's full ID and gives your prompt back. `hi` didn't appear: the container's output went to its log. A second later `docker ps` lists no running `once` (`0`): the container ran `echo`, `echo` finished, and the container stopped, `Exited (0)`. `docker logs` shows what it printed: `hi`.

`-d` doesn't keep anything alive. A container runs exactly as long as its main process:

```console runnable
$ docker run -d alpine; sleep 1; docker ps -a -l --format '{{.Command}} {{.Status}}'
3514eecf0a5ab87868e11e58516959aab7e1272a160365a3c61795512a926957
"/bin/sh" Exited (0) 1 second ago
```

`alpine`'s default command is `/bin/sh`. Detached, a shell has no input, reads end-of-file and exits: `Exited (0)` a second later. A background container needs a main process that keeps running, such as a server or a loop:

```console runnable
$ docker run -d --name ticker busybox sh -c 'i=0; while true; do i=$((i+1)); echo "tick $i"; sleep 1; done'
cd5d9991825454680e8a5e93fbbcd0276f3742ebed10cc1946936b393ac6a5b6
```

`ticker` prints a line every second, forever.

```quiz
id: detached-echo
question: You run `docker run -d busybox echo hi`. What is true afterwards?
options:
  - text: The container keeps running because of `-d`
    why: "-d only detaches your terminal."
  - text: The container printed `hi` into its logs and exited
    correct: true
  - Nothing was printed anywhere
  - text: The container was removed
    why: Only `--rm` removes containers on exit.
explain: The container exits when `echo` finishes. Its output is kept, and `docker logs` shows `hi`.
```

## Logs

Whatever the main process writes to its **standard output** and **standard error** is collected by a **logging driver**. "The `docker logs` command batch-retrieves logs present at the time of execution" (from the docs).

```diagram logs-and-exec
```

```console runnable
$ sleep 4; docker logs ticker
tick 1
tick 2
tick 3
tick 4
tick 5
```

Four seconds in: five ticks. `docker logs` prints the whole log, from the start.

### Trimming and time

```console runnable
$ docker logs -n 2 ticker; docker logs -t -n 2 ticker
tick 4
tick 5
2026-10-05T03:21:09.923289549Z tick 4
2026-10-05T03:21:10.926870967Z tick 5
```

- **`-n 2`** (`--tail`): "Number of lines to show from the end of the logs" (from the docs); the default is `all`.
- **`-t`** (`--timestamps`): each line with the time the daemon received it, in UTC, to the nanosecond: `tick 4` and `tick 5` arrived about one second apart.

```console runnable
$ docker logs --since 2s ticker; echo ---; docker logs --until 3s ticker | tail -1
tick 3
tick 4
tick 5
---
tick 1
```

- **`--since 2s`**: lines from the last 2 seconds, `tick 3` to `tick 5`. It takes a relative time, like `2s` or `42m`, or a timestamp, like `2013-01-02T13:23:37Z` (from the docs).
- **`--until 3s`**: lines from **before** 3 seconds ago; the last of them is `tick 1`.

### Following

```console runnable
$ timeout 3 docker logs -f -n 1 ticker; echo "exit $?"; docker inspect -f '{{.State.Status}}' ticker
tick 5
tick 6
tick 7
tick 8
exit 124
running
```

`-f` (`--follow`) keeps the stream open and prints new lines as they come: `tick 5` (from `-n 1`), then 6, 7 and 8 live. `timeout 3` ended it after 3 seconds (`124` is how `timeout` reports that time ran out and it sent `SIGTERM`). The container is still `running`: stopping `docker logs` never touches the container. At a terminal, `Ctrl-C` does the same.

### Two streams

```console runnable
$ docker run -d --name streams alpine sh -c 'echo to-stdout; echo to-stderr >&2'; sleep 1; docker logs streams 2>/dev/null; echo ---; docker logs streams 2>&1 >/dev/null
6b4e42681c527ceee3d4cda21394433e2295ace5c051eaae6e0e297d0162ac70
to-stdout
---
to-stderr
```

The container wrote one line to standard output and one to standard error, and `docker logs` keeps them apart: `2>/dev/null` hides stderr and leaves `to-stdout`; `2>&1 >/dev/null` sends stderr to the pipe and hides stdout, leaving `to-stderr`.

### Where the log lives

```console runnable
$ docker info -f '{{.LoggingDriver}}'; docker inspect -f '{{.HostConfig.LogConfig.Type}} {{.LogPath}}' streams
json-file
json-file /var/lib/docker/containers/6b4e42681c527ceee3d4cda21394433e2295ace5c051eaae6e0e297d0162ac70/6b4e42681c527ceee3d4cda21394433e2295ace5c051eaae6e0e297d0162ac70-json.log
```

The logging driver here is **`json-file`**, the default, and `LogPath` is its file on the host: `/var/lib/docker/containers/<id>/<id>-json.log`. Everything under `/var/lib/docker` belongs to `root`, so reading it takes `sudo`.

```console runnable
$ sudo cat $(docker inspect -f '{{.LogPath}}' streams)
{"log":"to-stdout\n","stream":"stdout","time":"2026-10-05T03:21:14.129637676Z"}
{"log":"to-stderr\n","stream":"stderr","time":"2026-10-05T03:21:14.129641218Z"}
```

One JSON object per line: **`log`**, the text with its newline; **`stream`**, `stdout` or `stderr`; and **`time`**, when it arrived. `docker logs` reads this file. The file belongs to the container: `docker rm` deletes it, and with `--rm`, the logs go the moment the container exits. Other drivers, and rotation so the file doesn't grow forever, are in *Logging drivers and rotation* in [[debugging]].

### Programs that write log files

nginx writes its access log and error log to files. Its official image makes them reach `docker logs` anyway:

```console runnable
$ docker run -d --name web nginx:alpine >/dev/null; docker exec web ls -l /var/log/nginx/
total 0
lrwxrwxrwx    1 root     root            11 Sep 22 21:18 access.log -> /dev/stdout
lrwxrwxrwx    1 root     root            11 Sep 22 21:18 error.log -> /dev/stderr
```

`access.log` is a symbolic link to `/dev/stdout`, and `error.log` to `/dev/stderr`. nginx writes to "files" that are the container's own output streams.

```console runnable
$ docker exec web wget -q -O /dev/null http://localhost/; docker logs -n 1 web
::1 - - [05/Oct/2026:03:21:15 +0000] "GET / HTTP/1.1" 200 896 "-" "Wget" "-"
```

A request from inside the container, with `wget`, and its access-log line arrives in `docker logs`: `::1` (the IPv6 loopback address), `GET / HTTP/1.1`, status `200`, `896` bytes, user agent `Wget`. If you build images for programs that write files, do the same, or configure them to write to stdout.

```quiz
id: logs-streams
question: Which streams does `docker logs` show by default?
options:
  - Only standard output
  - text: Standard output and standard error of the container's main process
    correct: true
  - Every file under `/var/log` in the container
  - The Docker daemon's own log
explain: The logging driver captures the main process's stdout and stderr, and `docker logs` reads them back. Files in the container only appear if they are links to those streams, as nginx's are.
```

```command
id: follow-logs
question: Follow the log output of the container `api`, showing new lines as they arrive.
accept:
  - docker logs -f api
  - docker logs --follow api
  - docker container logs -f api
  - docker container logs --follow api
pattern: '^docker (container )?logs (-f|--follow) api$'
```

```quiz
id: logs-tail
question: "Which command shows only the last 20 lines of `api`'s log, each with the time it arrived?"
options:
  - "`docker logs --since 20 api`"
  - text: "`docker logs -n 20 -t api`"
    correct: true
  - "`docker logs -f 20 api`"
  - "`docker logs api | head -20`"
explain: "`-n` (`--tail`) counts lines from the end, and `-t` adds timestamps. `head` would show the first 20."
```

## Exec: a second process in a running container

"The `docker exec` command runs a new command in a running container. The command you specify with `docker exec` only runs while the container's primary process (`PID 1`) is running, and it isn't restarted if the container is restarted" (from the docs).

```console runnable
$ docker exec ticker ps
PID   USER     TIME  COMMAND
    1 root      0:00 sh -c i=0; while true; do i=$((i+1)); echo "tick $i"; sleep 1; done
   15 root      0:00 sleep 1
   16 root      0:00 ps
```

`ps` runs **inside** `ticker`, in its namespaces: it sees PID 1, the loop, the `sleep 1` the loop is waiting on, and itself.

```console runnable
$ docker exec ticker sh -c 'echo my pid is $$; echo pid 1 is $(cat /proc/1/cmdline | tr "\\0" " ")'
my pid is 22
pid 1 is sh -c i=0; while true; do i=$((i+1)); echo "tick $i"; sleep 1; done
```

An exec'd process is a sibling of PID 1, not its child: here `sh`, PID 22. `/proc/1/cmdline` holds PID 1's command line with NUL bytes between the words; `tr` turns them into spaces.

### Options

```console runnable
$ docker exec -w /tmp ticker pwd; docker exec -e GREETING=hello ticker sh -c 'echo $GREETING'; docker exec -u nobody ticker id
/tmp
hello
uid=65534(nobody) gid=65534(nobody) groups=65534(nobody)
```

- **`-w /tmp`** (`--workdir`): the directory the command starts in. Without it, "The command runs in the default working directory of the container" (from the docs).
- **`-e GREETING=hello`** (`--env`): an extra environment variable, for this command only.
- **`-u nobody`** (`--user`): run as another user, by name or UID, with an optional group (`<name|uid>[:<group|gid>]`).

### Exit codes and errors

```console runnable
$ docker exec ticker sh -c 'exit 3'; echo "exit $?"; docker exec ticker nope; echo "exit $?"
exit 3
OCI runtime exec failed: exec failed: unable to start container process: exec: "nope": executable file not found in $PATH
exit 127
```

`docker exec` returns the command's exit code: `3`. A command that doesn't exist: `OCI runtime exec failed: exec failed: unable to start container process: exec: "nope": executable file not found in $PATH`, exit 127, as with `docker run`.

```console runnable
$ docker exec nginx:alpine sh; echo "exit $?"
Error response from daemon: No such container: nginx:alpine
exit 1
```

An image isn't a container: `No such container: nginx:alpine`. "You can't run `docker exec nginx:alpine sh` to open a shell in a container based on the `nginx:alpine` image, because `docker exec` expects a container identifier (name or ID), not an image" (from the docs, *Running containers*).

"The command must be an executable. A chained or a quoted command doesn't work" (from the docs): `docker exec web sh -c "echo a && echo b"` works, `docker exec web "echo a && echo b"` doesn't. Redirections like `>` and `|` are shell syntax too, so they need `sh -c` as well.

### A shell inside

```console runnable
$ docker exec -it ticker sh
/ # ps
PID   USER     TIME  COMMAND
    1 root      0:00 sh -c i=0; while true; do i=$((i+1)); echo "tick $i"; slee
   61 root      0:00 sh
   68 root      0:00 sleep 1
   69 root      0:00 ps
/ # exit
$ docker inspect -f '{{.State.Status}}' ticker
running
```

`-it` works as with `docker run`: a terminal and open input. Inside, `ps` shows the new `sh` next to PID 1 (the long command is cut at the terminal's width, 80 characters). `exit` ends the exec'd shell, and only it: `ticker` is still `running`.

### In the background, and in the events

```console runnable
$ docker exec -d ticker sleep 1000; docker top ticker -o pid,args
PID                 COMMAND
40109               sh -c i=0; while true; do i=$((i+1)); echo "tick $i"; sleep 1; done
40762               sleep 1
40795               sleep 1000
```

`exec -d` (`--detach`) starts `sleep 1000` and returns at once. `docker top` lists it with the container's other processes, by host PID: `-o pid,args` picks the columns, like `ps -o`.

```console runnable
$ T=$(date +%s); docker exec ticker true; docker events --since $T --until $(($(date +%s) + 1)) --filter container=ticker --format '{{.Action}}'
exec_die
exec_create: sleep 1000
exec_start: sleep 1000
top
exec_create: true
exec_start: true
exec_die
```

Every exec is an event: `exec_create` and `exec_start` with the command, then `exec_die`. `--since` takes whole seconds, so the window starts at the beginning of the second and also caught the `exec -d` and `docker top` from the command before. The `exec_die` before them is an exec that ended earlier in the same second: the shell of the `-it` session.

```quiz
id: exec-stopped
question: "`docker exec db psql` fails with `container … is not running`. What must you do first?"
options:
  - text: Use `docker run` instead of `exec`
    why: That would create a new, separate container.
  - text: Start the container
    correct: true
  - Add `-it`
  - Pull the image again
explain: "`exec` only works in a running container."
```

```quiz
id: exec-shell-syntax
question: Which command correctly runs two shell commands inside `web`?
options:
  - "`docker exec web \"cd /tmp && ls\"`"
  - text: "`docker exec web sh -c \"cd /tmp && ls\"`"
    correct: true
  - "`docker exec \"web cd /tmp && ls\"`"
  - "`docker exec -c web \"cd /tmp && ls\"`"
explain: The command has to be a program. A shell, `sh -c`, reads the chained string.
```

```quiz
id: exec-exit-container
question: "You open `docker exec -it web sh`, look around, and type `exit`. What happens to `web`?"
options:
  - It stops, like after `docker run -it`
  - text: Nothing; only the exec'd shell ends
    correct: true
  - It restarts
  - It is removed
explain: The container lives as long as its PID 1. An exec'd process is an extra one.
```

## Attach: back to the main process

`docker attach` connects your terminal to the **main** process's streams, not a new process. It shows only output from now on:

```console runnable
$ docker attach --sig-proxy=false ticker
tick 14
tick 15
tick 16
^Ctick 17
^Ctick 18
^C
got 3 SIGTERM/SIGINTs, forcefully exiting
$ docker inspect -f '{{.State.Status}}' ticker
running
```

The ticks start at 14: nothing from before. With `--sig-proxy=false` the client doesn't pass signals to the container. The first two `Ctrl-C`s change nothing, the ticks keep coming; the CLI counts them and gives up on the third (from the source, `cmd/docker/docker.go`):

```go
// forceExitAfter3TerminationSignals waits for the first termination signal
// to be caught and the context to be marked as done, then registers a new
// signal handler for subsequent signals. It forces the process to exit
// after 3 SIGTERM/SIGINT signals.
func forceExitAfter3TerminationSignals(ctx context.Context, streams command.Streams) {
	// wait for the first signal to be caught and the context to be marked as done
	<-ctx.Done()
	// register a new signal handler for subsequent signals
	sig := make(chan os.Signal, 2)
	signal.Notify(sig, platformsignals.TerminationSignals...)

	// once we have received a total of 3 signals we force exit the cli
	for range 2 {
		<-sig
	}
	_, _ = fmt.Fprint(streams.Err(), "\ngot 3 SIGTERM/SIGINTs, forcefully exiting\n")

	// Restore terminal in case it was in raw mode.
	restoreTerminal(streams)
	os.Exit(1)
}
```

`got 3 SIGTERM/SIGINTs, forcefully exiting`, and `ticker` is still `running`. With the default `--sig-proxy=true` and no terminal (`-t`), the client forwards every signal it receives to the container (from the source, `cli/command/container/attach.go`):

```go
	if opts.Proxy && !c.Config.Tty {
		sigc := notifyAllSignals()
		// since we're explicitly setting up signal handling here, and the daemon will
		// get notified independently of the clients ctx cancellation, we use this context
		// but without cancellation to avoid ForwardAllSignals from returning
		// before all signals are forwarded.
		bgCtx := context.WithoutCancel(ctx)
		go ForwardAllSignals(bgCtx, apiClient, containerID, sigc)
		defer signal.StopCatch(sigc)
	}
```

So `Ctrl-C` goes to the container's main process as `SIGINT`, which stops it only if that process acts on `SIGINT` (*Names, interactive shells, and --rm* showed a PID 1 `sleep` ignoring it). To watch a container, `docker logs -f` is the safe tool; `attach` is for interactive main processes, `exec` for looking around.

## When the main process stops

```console runnable
$ docker stop -t 1 ticker >/dev/null; docker logs -n 1 ticker; docker exec ticker true; echo "exit $?"
tick 19
Error response from daemon: container cd5d9991825454680e8a5e93fbbcd0276f3742ebed10cc1946936b393ac6a5b6 is not running
exit 1
```

`docker stop`: the container is stopped. Its log is still there (`tick 19`, the last line), but `docker exec` fails: `container … is not running`, exit 1. Its exec'd `sleep 1000` ended with it.

```mistakes
- **Running `docker run -d alpine` and wondering why `docker ps` is empty.** The default command finished at once. `docker ps -a` shows it exited.
- **Passing an image to `exec`**, as in `docker exec nginx:alpine sh`. `exec` needs a container name or ID.
- **Forgetting `-it` when opening a shell with `exec`.** No prompt, and it exits immediately.
- **Pressing `Ctrl-c` in `docker logs -f` and thinking the container stopped.** Only the log stream stopped.
- **Using `docker attach` to peek at a server.** `Ctrl-C` can stop the server. Use `docker logs -f`.
- **Looking for the logs of a `--rm` container after it exited.** They were removed with it.
```

## Practice

```task
id: ticker
title: A background container with logs
goal: |
  Run a container named `ticker` from `busybox` in the background, printing `tick 1`, `tick 2`, and so on, one line per second:

  `sh -c 'i=0; while true; do i=$((i+1)); echo "tick $i"; sleep 1; done'`

  Then read its last line with `docker logs`.
hints:
  - "The command goes after the image name, and `-d --name ticker` before it."
checks:
  - name: ticker is running
    run: docker inspect -f '{{.State.Running}}' ticker
    expect: "true"
  - name: Its latest log line is a tick
    run: docker logs -n 1 ticker
    match: 'tick \d+'
solution: |
  docker run -d --name ticker busybox sh -c 'i=0; while true; do i=$((i+1)); echo "tick $i"; sleep 1; done'
  docker logs -n 1 ticker
```

```task
id: exec-inside
title: Work inside a running container
goal: Use `docker exec` to write the word `inside` into the file `/tmp/exec.txt` inside `ticker`, without stopping it.
hints:
  - Redirection is shell syntax, so run a shell with `sh -c '…'`.
checks:
  - name: /tmp/exec.txt in ticker holds the word inside
    run: docker exec ticker cat /tmp/exec.txt
    expect: inside
  - name: ticker is still running
    run: docker inspect -f '{{.State.Running}}' ticker
    expect: "true"
solution: docker exec ticker sh -c 'echo inside > /tmp/exec.txt'
```

```task
id: errors-only
title: Keep only the errors
goal: |
  The button below starts a container named `noisy` that writes to both of its output streams. Save **only** what it wrote to standard error to `~/lab/m01/errors.txt`.
setup: docker rm -f noisy >/dev/null 2>&1; docker run -d --name noisy alpine sh -c 'for i in 1 2 3; do echo "ok $i"; echo "fail $i" >&2; done' >/dev/null; sleep 1
hints:
  - "`docker logs` writes the container's stderr to its own stderr."
  - "`2>&1 >/dev/null` swaps them: stderr into the pipe or file, stdout away."
checks:
  - name: errors.txt holds the three error lines and nothing else
    run: cat /home/learner/lab/m01/errors.txt
    match: 'fail 1\nfail 2\nfail 3'
solution: |
  mkdir -p /home/learner/lab/m01
  docker logs noisy 2>/home/learner/lab/m01/errors.txt >/dev/null
```

```task
id: exec-as-user
title: Run a command as another user
goal: |
  With `ticker` running, use `docker exec` to run `id -un` in it as the user `nobody`, and save what it prints to `~/lab/m01/whoami.txt`.
hints:
  - "`-u` (`--user`) sets the user for one exec."
checks:
  - name: whoami.txt says nobody
    run: cat /home/learner/lab/m01/whoami.txt
    expect: nobody
  - name: ticker is still running
    run: docker inspect -f '{{.State.Running}}' ticker
    expect: "true"
solution: |
  mkdir -p /home/learner/lab/m01
  docker exec -u nobody ticker id -un > /home/learner/lab/m01/whoami.txt
```
