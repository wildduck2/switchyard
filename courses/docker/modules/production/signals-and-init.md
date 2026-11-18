---
id: signals-and-init
title: PID 1, init, and graceful shutdown
summary: "`docker stop` asks first and kills later: it sends a signal, waits ten seconds, then sends SIGKILL. Whether the program hears the first signal depends on which process is PID 1 and whether it has a handler. This lesson reads signal masks in /proc to show why a plain `sleep` ignores SIGTERM, finds out which shells hand PID 1 to the command and which keep it, fixes an nginx wrapper with `exec`, a shell script with `trap`, and any program with `--init`, watches a zombie appear and get reaped, tunes stops with STOPSIGNAL, `--stop-timeout`, `docker stop -s/-t`, `docker kill`, Compose and the daemon's `default-stop-timeout`, and runs several processes in one container three ways."
minutes: 40
objectives:
  - Explain what `docker stop` sends and waits for, read its events and the daemon's log line, and decode exit codes 130, 137, 138 and 143
  - Read `SigBlk`, `SigIgn` and `SigCgt` in `/proc/<pid>/status` and explain why PID 1 ignores signals it has no handler for
  - Tell which process is PID 1 for exec form, shell form, BusyBox sh, dash and bash, and hand PID 1 to the program with `exec`
  - Handle SIGTERM in a shell script with `trap`, and explain why a foreground command delays the trap
  - Use `--init`, and explain how tini forwards signals and reaps zombie processes
  - Tune stops with STOPSIGNAL, `--stop-signal`, `--stop-timeout`, `docker stop -s/-t`, `docker kill`, Compose `init`, `stop_signal` and `stop_grace_period`, and `default-stop-timeout` in daemon.json
  - Run several processes in one container with a wrapper script, bash job control or supervisord, and know how each one stops
sources:
  - title: docker container stop
    url: https://docs.docker.com/reference/cli/docker/container/stop/
  - title: docker container kill
    url: https://docs.docker.com/reference/cli/docker/container/kill/
  - title: "docker container run: --init, --stop-signal, --stop-timeout"
    url: https://docs.docker.com/reference/cli/docker/container/run/#init
  - title: "Dockerfile reference: STOPSIGNAL"
    url: https://docs.docker.com/reference/dockerfile/#stopsignal
  - title: "dockerd: default container stop timeout"
    url: https://docs.docker.com/reference/cli/dockerd/
  - title: "Compose file reference: init, stop_grace_period, stop_signal"
    url: https://docs.docker.com/reference/compose-file/services/#stop_grace_period
  - title: Run multiple processes in a container
    url: https://docs.docker.com/engine/containers/multi-service_container/
resources:
  - title: "tini"
    url: https://github.com/krallin/tini
    kind: tool
    note: "The tiny init behind --init. tini.c is short enough to read: configure_signals, wait_and_forward_signal and reap_zombies."
  - title: "pid_namespaces(7)"
    url: https://man7.org/linux/man-pages/man7/pid_namespaces.7.html
    kind: reference
    note: "The namespace init process, which signals it receives, and who adopts orphans."
  - title: "signal(7)"
    url: https://man7.org/linux/man-pages/man7/signal.7.html
    kind: reference
    note: "Every standard signal, its number and its default action."
  - title: "POSIX Shell Command Language: Signals and Error Handling"
    url: https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html
    kind: reference
    note: "When a shell runs a trap: after a foreground command, or at once during wait."
  - title: "nginx: Controlling nginx"
    url: https://nginx.org/en/docs/control.html
    kind: docs
    note: "What the nginx master does with TERM, INT, QUIT, HUP, USR1, USR2 and WINCH."
  - title: "Supervisor configuration"
    url: https://supervisord.org/configuration.html
    kind: docs
    note: "Every [supervisord] and [program:x] option used in the multi-process example."
---

## What docker stop does

The reference describes it in one sentence (from the reference):

> The main process inside the container will receive `SIGTERM`, and after a grace period, `SIGKILL`.

The daemon's `containerStop` function does exactly that, in this order (from the source, `daemon/stop.go`):

```go
	stopSignal := ctr.StopSignal()
	stopTimeout := daemon.config().DefaultStopTimeout
	if ctr.Config.StopTimeout != nil {
		stopTimeout = *ctr.Config.StopTimeout
	}
	if options.Signal != "" {
		sig, err := signal.ParseSignal(options.Signal)
		if err != nil {
			return errdefs.InvalidParameter(err)
		}
		stopSignal = sig
	}
	if options.Timeout != nil {
		stopTimeout = *options.Timeout
	}
```

Read it top to bottom and you have both precedence rules of this lesson:

- **The signal**: `docker stop -s` wins; otherwise the container's own stop signal (`ctr.StopSignal()`, set by `--stop-signal` or inherited from the image's `STOPSIGNAL`); otherwise `SIGTERM`.
- **The wait**: `docker stop -t` wins; otherwise the container's `--stop-timeout` (`Config.StopTimeout`); otherwise the daemon's `DefaultStopTimeout`, which is 10 seconds unless `default-stop-timeout` in daemon.json says otherwise.

Then it sends the signal (`// 1. Send a stop signal`), waits for the container to leave the running state, and if it is still running when the wait is over, logs a line and kills it:

```go
	log.G(ctx).WithField("container", ctr.ID).Infof("Container failed to exit within %s of signal %d - using the force", wait, stopSignal)
```

```figure stop-signals
```

## Ten seconds to stop sleep

A container whose only process is `sleep 300`, with no options:

```console runnable
$ docker run -d --name no-init alpine:3.22 sleep 300
847662db0b73fc79ea1fa2f0b6f61b60c4efb804e853685d6d6f887193197d15
$ docker exec no-init ps -o pid,args
PID   COMMAND
    1 sleep 300
    7 ps -o pid,args
```

`sleep` is PID 1: the first process in the container's PID namespace. `ps` itself is PID 7, started by `docker exec` inside the same namespace. Now stop it, and time it with the shell's `time` keyword:

```console runnable
$ time docker stop no-init
no-init

real	0m10.285s
user	0m0.012s
sys	0m0.007s
```

- `no-init` is what `docker stop` prints for each container it stopped.
- `real` is wall-clock time: **10.285 seconds**. `user` and `sys` are the CPU time of the `docker` client itself, almost nothing, because the client only waited for the daemon's answer.

```console runnable
$ docker inspect -f '{{.State.ExitCode}} {{.State.OOMKilled}}' no-init
137 false
```

Exit code **137**, and `OOMKilled` is `false`, so the memory limit had nothing to do with it. The daemon's events show what happened in those ten seconds. `--since` and `--until` are Unix times taken with `date +%s` just before and after the stop, and the template prints each event's action plus its `signal` or `exitCode` attribute:

```console runnable
$ docker events --since 1790760820 --until 1790760831 --filter container=no-init --format '{{.Action}} {{range $k, $v := .Actor.Attributes}}{{if or (eq $k "signal") (eq $k "exitCode")}}{{$k}}={{$v}} {{end}}{{end}}'
exec_create: sh -c sleep 100 & p=$!; kill -TERM $p; wait $p; echo "exit $?"
exec_start: sh -c sleep 100 & p=$!; kill -TERM $p; wait $p; echo "exit $?"
exec_die exitCode=0
kill signal=15
kill signal=9
stop
die exitCode=137
```

- The three `exec_` lines are the earlier `docker exec` of a test command in the same window (shown in the next section); an exec is an event of its container too. `exec_die exitCode=0` is that command's exit code, not the container's.
- `kill signal=15`: the daemon sends the stop signal, SIGTERM, to PID 1. `docker stop` records its signals as `kill` events.
- `kill signal=9`: ten seconds later, SIGKILL.
- `stop`: the stop request has finished.
- `die exitCode=137`: the container's main process has exited.

The daemon also writes the line from the source above to its log. In this lab node, the daemon logs to `/var/log/dockerd.log` (on a systemd host it is `journalctl -u docker`). A second container stopped the same way, with the container ID cut off by `sed`:

```console runnable
$ docker run -d --name dst alpine:3.22 sleep 300 >/dev/null && docker stop dst && grep 'failed to exit' /var/log/dockerd.log | tail -1 | sed 's/container=.*/container=.../'
dst
time="2026-09-30T09:43:12.425199094Z" level=info msg="Container failed to exit within 10s of signal 15 - using the force" container=...
```

`within 10s of signal 15 - using the force`: the default wait, the signal number, and the kill.

### Exit codes from signals

When a process dies from signal *n*, Docker reports exit code **128 + n**. The numbers come from the kernel; BusyBox's `kill -l` lists them:

```console runnable
$ docker run --rm alpine:3.22 kill -l
 1) HUP
 2) INT
 3) QUIT
 4) ILL
 5) TRAP
 6) ABRT
 7) BUS
 8) FPE
 9) KILL
10) USR1
11) SEGV
12) USR2
13) PIPE
14) ALRM
15) TERM
16) STKFLT
17) CHLD
18) CONT
19) STOP
20) TSTP
21) TTIN
22) TTOU
23) URG
24) XCPU
25) XFSZ
26) VTALRM
27) PROF
28) WINCH
29) POLL
30) PWR
31) SYS
35) RTMIN
64) RTMAX
```

(BusyBox spells signal 29 `POLL`; glibc and signal(7) call it `SIGIO`, with `SIGPOLL` as a synonym.) The ones this lesson meets:

| Exit code | Signal | Where you will see it |
| --- | --- | --- |
| 130 | 2 SIGINT | a stop signal of `SIGINT`, or Ctrl+C |
| 137 | 9 SIGKILL | the timeout ran out, or `docker kill` |
| 138 | 10 SIGUSR1 | `docker stop -s SIGUSR1` below |
| 143 | 15 SIGTERM | the process died from the stop signal promptly |

Any other code, including 0, means the program exited by itself, usually from a handler that cleaned up and called `exit`.

## Why PID 1 ignored SIGTERM

Every process's signal state is in `/proc/<pid>/status`, as three hexadecimal bit masks:

- `SigBlk`: signals the process has **blocked** (held pending until it unblocks them),
- `SigIgn`: signals it has set to **ignored**,
- `SigCgt`: signals it has **caught**, meaning it installed a handler.

Bit *n − 1* stands for signal *n*: `0000000000004000` is bit 14, signal 15, SIGTERM. For the `sleep` above:

```console runnable
$ docker exec no-init grep -E '^Sig(Cgt|Ign)' /proc/1/status
SigIgn:	0000000000000000
SigCgt:	0000000000000000
```

All zero: `sleep` neither ignores nor catches anything, so every signal has its default action, and SIGTERM's default action is to terminate. Yet sending SIGTERM to PID 1 from inside the container does nothing:

```console runnable
$ docker exec no-init kill -TERM 1; sleep 1; docker inspect -f '{{.State.Status}}' no-init
running
```

The same signal to a `sleep` that is *not* PID 1, started in the background by a shell in the same container, kills it at once:

```console runnable
$ docker exec no-init sh -c 'sleep 100 & p=$!; kill -TERM $p; wait $p; echo "exit $?"'
exit 143
Terminated
```

`wait` returned 143 (128 + 15), and the shell reported the job as `Terminated`. Same program, same signal; the only difference is the PID. The rule is in pid_namespaces(7) (from the man page):

> Only signals for which the "init" process has established a signal handler can be sent to the "init" process by other members of the PID namespace. This restriction applies even to privileged processes, and prevents other members of the PID namespace from accidentally killing the "init" process. Likewise, a process in an ancestor namespace can, subject to the usual permission checks described in kill(2), send signals to the "init" process of a child PID namespace only if the "init" process has established a handler for that signal.

The daemon is in an ancestor namespace, so its SIGTERM is dropped too. The kernel's check is in `sig_task_ignored` (from the source, `kernel/signal.c`); `SIGNAL_UNKILLABLE` is the flag a namespace's init carries:

```c
	if (unlikely(t->signal->flags & SIGNAL_UNKILLABLE) &&
	    handler == SIG_DFL && !(force && sig_kernel_only(sig)))
		return true;
```

A signal left at its default action (`SIG_DFL`) is ignored, unless it is forced and is one of the two kernel-only signals. The man page continues:

> SIGKILL or SIGSTOP are treated exceptionally: these signals are forcibly delivered when sent from an ancestor PID namespace.

That is why the daemon's second signal, SIGKILL, works where SIGTERM did not.

## Which process is PID 1

What becomes PID 1 is the first program the container runs: the entrypoint, or the command when there is no entrypoint. In **exec form** (`["sleep", "300"]`, or arguments after the image on `docker run`) that is the program itself. In **shell form** it is `/bin/sh -c "<the string>"`, and then it depends on the shell.

BusyBox `sh`, the shell of Alpine, replaces itself with the last command of the string when nothing is left to do after it:

```console runnable
$ docker run -d --name sh-list alpine:3.22 sh -c 'echo starting; sleep 300'
6700cfcc257deac47b3df5dec1b853fd624e36d72562924fe0b4b4bea9526fc3
$ docker run -d --name sh-after alpine:3.22 sh -c 'sleep 300; echo done'
a0b63679be4137773f46c42639884693c327435b0a9b28713af2d3046a0aa460
$ docker exec sh-list ps -o pid,args
PID   COMMAND
    1 sleep 300
    7 ps -o pid,args
$ docker exec sh-after ps -o pid,args
PID   COMMAND
    1 sh -c sleep 300; echo done
    7 sleep 300
    8 ps -o pid,args
```

- `sh-list`: the shell ran `echo`, then `exec`ed `sleep`, which is now PID 1 with the shell gone.
- `sh-after`: `echo done` still has to run after `sleep`, so the shell stays PID 1 and `sleep` is its child, PID 7.

The shell as PID 1 has its own masks:

```console runnable
$ docker exec sh-after grep -E '^Sig(Ign|Cgt)' /proc/1/status
SigIgn:	0000000000000004
SigCgt:	0000000000010002
```

- `SigIgn 0000000000000004`: bit 2, signal 3, SIGQUIT is ignored.
- `SigCgt 0000000000010002`: bits 1 and 16, signals 2 (SIGINT) and 17 (SIGCHLD) have handlers.

SIGTERM is in neither, so as PID 1 it is dropped, and `sleep` never hears of it:

```console runnable
$ time docker stop sh-after
sh-after

real	0m10.416s
user	0m0.021s
sys	0m0.009s
$ docker inspect -f '{{.State.ExitCode}}' sh-after
137
```

A shell-form `CMD` in a Dockerfile is the same `sh -c`, stored in the image as three strings:

```console runnable
$ cat Dockerfile.cmd
FROM alpine:3.22
CMD echo starting; sleep 300
$ docker build -q -t sg-cmdshell -f Dockerfile.cmd . >/dev/null && docker image inspect -f '{{json .Config.Cmd}}' sg-cmdshell
["/bin/sh","-c","echo starting; sleep 300"]
$ docker run -d --name cmdshell sg-cmdshell
b0f4ad22d3722a9b0eec39e64e60f467878671b37e0fbebd68e3ffbaf9ccc4dc
$ docker exec cmdshell ps -o pid,args
PID   COMMAND
    1 sleep 300
    7 ps -o pid,args
```

On Alpine, `sleep` again ended up as PID 1. Debian is different, because its `/bin/sh` is dash. Debian slim images have no `ps`, so these commands read PID 1's command line from `/proc/1/cmdline`, where the arguments are separated by NUL bytes that `tr` turns into spaces:

```console runnable
$ docker run -d --name deb-one debian:bookworm-slim sh -c 'sleep 300'
4a5993ae8da66e78076d843c9c286c3ee3305e249111999b81b0547823934d3f
$ docker run -d --name deb-list debian:bookworm-slim sh -c 'echo starting; sleep 300'
08781d3b2744e4db3efae8b1073ac394c80eb5df59e5a00efa17f47598e2ce1a
$ docker run -d --name bash-list debian:bookworm-slim bash -c 'echo starting; sleep 300'
f9383f626965b58b6b36c7520b5f2b68ff498cf4c35adb6bd300276a34494b2e
$ docker exec deb-one readlink /bin/sh
dash
$ docker exec deb-one cat /proc/1/cmdline | tr '\0' ' '; echo
sh -c sleep 300
$ docker exec deb-list cat /proc/1/cmdline | tr '\0' ' '; echo
sh -c echo starting; sleep 300
$ docker exec bash-list cat /proc/1/cmdline | tr '\0' ' '; echo
sleep 300
```

- dash kept itself as PID 1 **even for a single command** (`deb-one`).
- bash, like BusyBox, `exec`ed the last command of the list (`bash-list`).

`docker top` shows the tree from the host's side. It runs `ps` on the Docker host, so the PIDs are the host's, not the container's:

```console runnable
$ docker top deb-list
UID                 PID                 PPID                C                   STIME               TTY                 TIME                CMD
root                3695                3668                0                   09:38               ?                   00:00:00            sh -c echo starting; sleep 300
root                3710                3695                0                   09:38               ?                   00:00:00            sleep 300
```

The `sleep` (host PID 3710) is a child of `sh` (3695). In a second run of the same container, `docker top` takes `ps` options to pick the columns, and the parent of `sh` can be looked up on the host:

```console runnable
$ docker top deb-list -o pid,ppid,args
PID                 PPID                COMMAND
238039              238016              sh -c echo starting; sleep 300
238061              238039              sleep 300
$ ps -e -o pid,ppid,args | awk '$1 == 238016' | cut -c1-80
 238016       1 /usr/bin/containerd-shim-runc-v2 -namespace moby -id aa594bcafd4
```

The parent of the container's first process is `containerd-shim-runc-v2`, the shim containerd starts for each container (`-namespace moby` is the containerd namespace Docker uses). The kill reference warns about this case (from the reference):

> `ENTRYPOINT` and `CMD` in the *shell* form run as a child process of `/bin/sh -c`, which does not pass signals. This means that the executable is not the container's PID 1 and does not receive Unix signals.

That is exactly what dash does. BusyBox and bash happen to skip the extra shell when the command is last, but that is an optimisation of those shells, not something to rely on: use the exec form for `CMD` and `ENTRYPOINT`, and `exec` in scripts.

## Fix 1: exec in the entrypoint script

The nginx image says how it wants to be stopped:

```console runnable
$ docker image inspect -f '{{.Config.StopSignal}} {{json .Config.Entrypoint}} {{json .Config.Cmd}}' nginx:alpine
SIGQUIT ["/docker-entrypoint.sh"] ["nginx","-g","daemon off;"]
```

`SIGQUIT`, from `STOPSIGNAL SIGQUIT` in its Dockerfile. The nginx master process treats signals like this (from the nginx docs): `TERM, INT` fast shutdown; `QUIT` graceful shutdown; `HUP` "changing configuration, … starting new worker processes with a new configuration, graceful shutdown of old worker processes".

A common wrapper writes a page from an environment variable and then starts nginx. This one forgets `exec`:

```console runnable
$ cat start.sh
#!/bin/sh
echo "rendering config for $SITE_NAME"
echo "<h1>$SITE_NAME</h1>" > /usr/share/nginx/html/index.html
nginx -g 'daemon off;'
$ cat Dockerfile
FROM nginx:alpine
COPY --chmod=755 start.sh /start.sh
ENTRYPOINT ["/start.sh"]
$ docker build -q -t sg-wrapped:bad . >/dev/null && docker run -d --name wrapped-bad -e SITE_NAME=demo sg-wrapped:bad
8979a61cb45771a1aa38af587ea57891245dc9b004dcc34c0635028c909d82ba
$ docker exec wrapped-bad ps -o pid,ppid,args | head -4
PID   PPID  COMMAND
    1     0 {start.sh} /bin/sh /start.sh
    7     1 nginx: master process nginx -g daemon off;
    8     7 nginx: worker process
```

- PID 1 is the shell running the script. BusyBox `ps` shows the kernel's name for a process in braces when it differs from the command line: the kernel names the process after the file it executed, `start.sh`, while the command line starts with the interpreter from its `#!` line, `/bin/sh /start.sh`.
- The nginx master is PID 7, a child of the shell; `head -4` cuts the list after the first worker.

```console runnable
$ docker exec wrapped-bad grep -E '^Sig(Ign|Cgt)' /proc/1/status
SigIgn:	0000000000000004
SigCgt:	0000000000010002
$ docker inspect -f '{{.Config.StopSignal}}' wrapped-bad
SIGQUIT
```

The shell's masks are the ones from the previous section: SIGQUIT is even *ignored* (bit 2). The container still inherited `SIGQUIT` as its stop signal from the base image, so `docker stop` sends SIGQUIT to a shell that ignores it:

```console runnable
$ time docker stop wrapped-bad
wrapped-bad

real	0m10.142s
user	0m0.013s
sys	0m0.009s
$ docker inspect -f '{{.State.ExitCode}}' wrapped-bad
137
$ docker events --since 1790761239 --until 1790761250 --filter container=wrapped-bad --filter event=kill --filter event=stop --filter event=die --format '{{.Action}} {{range $k, $v := .Actor.Attributes}}{{if or (eq $k "signal") (eq $k "exitCode")}}{{$k}}={{$v}}{{end}}{{end}}'
kill signal=3
kill signal=9
stop
die exitCode=137
$ docker logs wrapped-bad 2>&1 | grep -c 'shutting down'
0
```

`kill signal=3`, ten seconds of nothing, `kill signal=9`, exit 137. nginx never logged a single `shutting down` line: it was killed in the middle of whatever it was doing. The fix is one word:

```console runnable
$ tail -1 start.sh
exec nginx -g 'daemon off;'
$ docker build -q -t sg-wrapped:good . >/dev/null && docker run -d --name wrapped-good -e SITE_NAME=demo sg-wrapped:good
319b103d6a4cf4402dcd56a8df590b5b868cf7cde360c30cac49b7bccf946d06
$ docker exec wrapped-good ps -o pid,ppid,args | head -4
PID   PPID  COMMAND
    1     0 nginx: master process nginx -g daemon off;
    7     1 nginx: worker process
    8     1 nginx: worker process
```

`exec` replaced the shell with nginx: the master is PID 1 and its workers are its children. nginx installs handlers for the signals it uses:

```console runnable
$ docker exec wrapped-good grep -E '^Sig(Ign|Cgt)' /proc/1/status
SigIgn:	0000000040001000
SigCgt:	0000000018016a07
```

- `SigIgn 0000000040001000`: signals 13 (SIGPIPE) and 31 (SIGSYS) are ignored.
- `SigCgt 0000000018016a07`: handlers for 1 HUP, 2 INT, 3 QUIT, 10 USR1, 12 USR2, 14 ALRM, 15 TERM, 17 CHLD, 28 WINCH and 29 IO.

Because HUP is caught, `docker kill` can send it to reload the configuration without stopping anything. The kill reference says (from the reference) "the `SIGHUP` signal in most cases will be non-terminal, and the container will continue running after receiving the signal":

```console runnable
$ docker kill -s HUP wrapped-good && sleep 1 && docker inspect -f '{{.State.Status}}' wrapped-good
wrapped-good
running
$ docker logs wrapped-good 2>&1 | grep -E 'SIGHUP|reconfiguring'
2026/09/30 09:40:52 [notice] 1#1: signal 1 (SIGHUP) received, reconfiguring
2026/09/30 09:40:52 [notice] 1#1: reconfiguring
```

`1#1` is nginx's `pid#thread` prefix: the master, PID 1, received signal 1. And the stop:

```console runnable
$ time docker stop wrapped-good
wrapped-good

real	0m0.109s
user	0m0.010s
sys	0m0.006s
$ docker inspect -f '{{.State.ExitCode}}' wrapped-good
0
$ docker events --since 1790761253 --until 1790761255 --filter container=wrapped-good --filter event=kill --filter event=stop --filter event=die --format '{{.Action}} {{range $k, $v := .Actor.Attributes}}{{if or (eq $k "signal") (eq $k "exitCode")}}{{$k}}={{$v}}{{end}}{{end}}'
kill signal=3
stop
die exitCode=0
$ docker logs wrapped-good 2>&1 | grep -E 'SIGQUIT|gracefully|exiting|exit$'
2026/09/30 09:40:52 [notice] 8#8: gracefully shutting down
2026/09/30 09:40:52 [notice] 7#7: gracefully shutting down
2026/09/30 09:40:52 [notice] 8#8: exiting
2026/09/30 09:40:52 [notice] 7#7: exiting
2026/09/30 09:40:52 [notice] 8#8: exit
2026/09/30 09:40:52 [notice] 7#7: exit
2026/09/30 09:40:52 [notice] 10#10: gracefully shutting down
2026/09/30 09:40:52 [notice] 10#10: exiting
2026/09/30 09:40:52 [notice] 10#10: exit
2026/09/30 09:40:52 [notice] 9#9: gracefully shutting down
2026/09/30 09:40:52 [notice] 9#9: exiting
2026/09/30 09:40:52 [notice] 9#9: exit
2026/09/30 09:40:53 [notice] 1#1: signal 3 (SIGQUIT) received, shutting down
2026/09/30 09:40:53 [notice] 24#24: gracefully shutting down
2026/09/30 09:40:53 [notice] 24#24: exiting
2026/09/30 09:40:53 [notice] 24#24: exit
2026/09/30 09:40:53 [notice] 23#23: gracefully shutting down
2026/09/30 09:40:53 [notice] 23#23: exiting
2026/09/30 09:40:53 [notice] 23#23: exit
2026/09/30 09:40:53 [notice] 25#25: gracefully shutting down
2026/09/30 09:40:53 [notice] 25#25: exiting
2026/09/30 09:40:53 [notice] 25#25: exit
2026/09/30 09:40:53 [notice] 26#26: gracefully shutting down
2026/09/30 09:40:53 [notice] 26#26: exiting
2026/09/30 09:40:53 [notice] 26#26: exit
2026/09/30 09:40:53 [notice] 1#1: exit
```

0.109 seconds, exit code 0, and only one `kill` event. The log has two groups:

- At 09:40:52, workers 7, 8, 9 and 10 (the original four) shut down gracefully. That was the HUP: the master started new workers with the reloaded configuration and retired the old ones.
- At 09:40:53, the master logged `signal 3 (SIGQUIT) received, shutting down`, the new workers 23 to 26 finished and exited, and finally the master itself (`1#1: exit`).

## Fix 2: handle the signal in a script

When PID 1 has to be your own shell script, give it a handler with `trap`:

```console runnable
$ cat entrypoint.sh
#!/bin/sh
trap 'echo "got TERM, cleaning up"; exit 0' TERM
echo "started"
while true; do sleep 1 & wait $!; done
```

- `trap '…' TERM` installs a handler for SIGTERM that prints a line and exits with 0.
- The loop runs `sleep 1` in the background (`&`) and waits for it with `wait $!` (`$!` is the PID of the last background job).

A second version, `slow.sh`, differs in one line: `sleep 5` in the foreground.

```console runnable
$ diff entrypoint.sh slow.sh
--- entrypoint.sh
+++ slow.sh
@@ -1,4 +1,4 @@
 #!/bin/sh
 trap 'echo "got TERM, cleaning up"; exit 0' TERM
 echo "started"
-while true; do sleep 1 & wait $!; done
+while true; do sleep 5; done
$ docker build -q -t graceful:1.0 . >/dev/null && docker build -q -t graceful:slow -f Dockerfile.slow . >/dev/null && docker run -d --name graceful-app graceful:1.0 && docker run -d --name graceful-slow graceful:slow
e3261d88222be815d8221e07623085adafbadf7be32869f6d4ecd9c0dfe4aff6
0f726ee317aaaa08f15d06f71aaf5fe54ca8a2bb5c35e95505a778f1717347a0
$ docker exec graceful-app ps -o pid,ppid,args
PID   PPID  COMMAND
    1     0 {entrypoint.sh} /bin/sh /entrypoint.sh
    8     1 sleep 1
    9     0 ps -o pid,ppid,args
$ docker exec graceful-app grep -E '^Sig(Ign|Cgt)' /proc/1/status
SigIgn:	0000000000000004
SigCgt:	0000000000014002
```

`SigCgt` is now `0000000000014002`: the same INT and CHLD as a plain shell, plus bit 14, signal 15. That handler is what the pid_namespaces rule asks for, so SIGTERM reaches PID 1:

```console runnable
$ time docker stop graceful-app
graceful-app

real	0m0.108s
user	0m0.010s
sys	0m0.006s
$ docker inspect -f '{{.State.ExitCode}}' graceful-app; docker logs graceful-app
0
started
got TERM, cleaning up
$ time docker stop graceful-slow
graceful-slow

real	0m2.902s
user	0m0.008s
sys	0m0.005s
$ docker inspect -f '{{.State.ExitCode}}' graceful-slow; docker logs graceful-slow
0
started
got TERM, cleaning up
```

Both exited with 0 after `got TERM, cleaning up`, but the slow one took 2.9 seconds. POSIX explains the difference (from the spec):

> When a signal for which a trap has been set is received while the shell is waiting for the completion of a utility executing a foreground command, the trap associated with that signal shall not be executed until after the foreground command has completed. When the shell is waiting, by means of the wait utility, for asynchronous commands to complete, the reception of a signal for which a trap has been set shall cause the wait utility to return immediately with an exit status >128, immediately after which the trap associated with that signal shall be taken.

The slow script was inside a `sleep 5` when SIGTERM arrived, so its trap ran only when that `sleep` finished. With `sleep 1 & wait $!`, `wait` returns at once. A foreground command that takes longer than the stop timeout means the trap never runs at all: SIGKILL comes first.

## Fix 3: --init

`--init` puts a small init program in front of your command (from the reference):

> The default init process used is the first `docker-init` executable found in the system path of the Docker daemon process. This `docker-init` binary, included in the default installation, is backed by [tini](https://github.com/krallin/tini).

```console runnable
$ docker run -d --name with-init --init alpine:3.22 sleep 300
a33b0899780713672feef68018dbe2c5896c31e7dc424509c9ce04ddf4ece289
$ docker exec with-init ps -o pid,args
PID   COMMAND
    1 /sbin/docker-init -- sleep 300
    7 sleep 300
    8 ps -o pid,args
$ docker exec with-init grep -E '^Sig(Cgt|Ign)' /proc/1/status
SigIgn:	0000000000300000
SigCgt:	0000000000000000
$ time docker stop with-init
with-init

real	0m0.106s
user	0m0.017s
sys	0m0.006s
$ docker inspect -f '{{.State.ExitCode}}' with-init
143
$ docker events --since 1790760831 --until 1790760832 --filter container=with-init --format '{{.Action}} {{range $k, $v := .Actor.Attributes}}{{if or (eq $k "signal") (eq $k "exitCode")}}{{$k}}={{$v}} {{end}}{{end}}'
create
start
exec_create: ps -o pid,args
exec_start: ps -o pid,args
exec_die exitCode=0
exec_create: grep -E ^Sig(Cgt|Ign) /proc/1/status
exec_start: grep -E ^Sig(Cgt|Ign) /proc/1/status
exec_die exitCode=0
kill signal=15
stop
die exitCode=143
```

- PID 1 is `/sbin/docker-init -- sleep 300`: tini, with your command after `--`. `sleep` is PID 7, an ordinary process.
- The stop took 0.106 seconds and the events show one `kill signal=15`, no SIGKILL, and `die exitCode=143`.

The image has no `/sbin/docker-init`; the daemon mounts its own binary there. Fields 4 to 6 of the container's mount table are the source path, the mount point and the options:

```console runnable
$ docker exec with-init grep docker-init /proc/1/mountinfo | cut -d' ' -f4-6
/usr/libexec/docker/docker-init /sbin/docker-init ro,relatime
$ ls -l /usr/libexec/docker/docker-init
-rwxr-xr-x 1 root root 670456 Sep 15 16:25 /usr/libexec/docker/docker-init
```

The node's `/usr/libexec/docker/docker-init`, from the `docker-ce` package, is mounted read-only at `/sbin/docker-init`: the daemon looks in its `libexec` folders before its `PATH`.

tini catches nothing (`SigCgt` is zero), so how did SIGTERM get through? It **blocks** the signals instead (from the source, `tini.c`):

```c
	/* Block all signals that are meant to be collected by the main loop */
	if (sigfillset(parent_sigset_ptr)) {
```

```c
	int signals_for_tini[] = {SIGFPE, SIGILL, SIGSEGV, SIGBUS, SIGABRT, SIGTRAP, SIGSYS, SIGTTIN, SIGTTOU};
```

It blocks every signal except those nine, and sets SIGTTIN and SIGTTOU to ignored, which is the `SigIgn 0000000000300000` above (bits 20 and 21, signals 21 and 22). The kernel never ignores a blocked signal, whoever is PID 1 (from the source, `kernel/signal.c`):

```c
	/*
	 * Blocked signals are never ignored, since the
	 * signal handler may change by the time it is
	 * unblocked.
	 */
	if (sigismember(&t->blocked, sig) || sigismember(&t->real_blocked, sig))
		return false;
```

So the signal is queued, and tini's main loop collects it with `sigtimedwait` and sends it on to its child (from the source):

```c
				/* Forward anything else */
				if (kill(kill_process_group ? -child_pid : child_pid, sig.si_signo)) {
```

`sleep` is not PID 1, so the default action applies and it dies. tini then exits with the child's status, turning a death by signal into a number the way a shell would (from the source):

```c
						/* Our process was terminated. Emulate what sh / bash
						 * would do, which is to return 128 + signal number.
						 */
```

Hence 143. The masks of both processes, read with `SigBlk` too:

```console runnable
$ docker run -d --name with-init --init alpine:3.22 sleep 300
a95a9943d572153039a6f0c91665793ce286458a4204788dc70db189be9ec235
$ docker exec with-init ps -o pid,ppid,args
PID   PPID  COMMAND
    1     0 /sbin/docker-init -- sleep 300
    7     1 sleep 300
    8     0 ps -o pid,ppid,args
$ docker exec with-init grep -E '^Sig(Blk|Ign|Cgt)' /proc/1/status
SigBlk:	0000000000000000
SigIgn:	0000000000300000
SigCgt:	0000000000000000
$ docker exec with-init grep -E '^Sig(Blk|Ign|Cgt)' /proc/7/status
SigBlk:	0000000000000000
SigIgn:	0000000000000000
SigCgt:	0000000000000000
```

tini's `SigBlk` reads zero because `/proc` caught it sleeping inside `sigtimedwait`, which unblocks the awaited signals for the duration and keeps the real mask aside (from the source, `do_sigtimedwait`):

```c
		/*
		 * None ready, temporarily unblock those we're interested
		 * while we are sleeping in so that we'll be awakened when
		 * they arrive. Unblocking is always fine, we can avoid
		 * set_current_blocked().
		 */
		tsk->real_blocked = tsk->blocked;
```

The `real_blocked` check in `sig_ignored` above covers exactly this moment. The child `sleep` (PID 7) has all three masks at zero because tini restores the original mask in the child before `execvp` (its `restore_signals` function). And since the signal is blocked rather than ignored, the pid_namespaces rule no longer drops it even when it comes from *inside* the container:

```console runnable
$ docker exec with-init kill -TERM 1; sleep 1; docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' with-init
exited 143
```

Compare `running` for the container without init. To give every container an init, daemon.json has `"init": true`, and `"init-path"` points at a different binary; both appear in the daemon reference's example configuration (`"init": false,` and `"init-path": "/usr/libexec/docker-init",`), matching the dockerd flags `--init` and `--init-path`.

### Zombies, and who reaps them

A process that exits stays in the process table as a **zombie** until its parent collects its exit status with `wait`. If the parent has already gone, the orphan is adopted (from pid_namespaces(7)):

> When a child process becomes orphaned, it is reparented to the "init" process in the PID namespace of its parent

In the container, that is PID 1. This command starts `sleep 1` from a subshell that exits at once, so the `sleep` is orphaned, then `exec`s `sleep 300` as PID 1:

```console runnable
$ docker run -d --name zombie alpine:3.22 sh -c '(sleep 1 &); exec sleep 300'
41c240b781b8882ecfda8d0ecdd9ebca74ef86b11e6862f5ecba5696addae3d8
$ docker exec zombie ps -o pid,ppid,stat,args
PID   PPID  STAT COMMAND
    1     0 S    sleep 300
    8     1 Z    [sleep]
    9     0 R    ps -o pid,ppid,stat,args
```

PID 8, parent 1, state `Z`, shown in brackets because a zombie has no command line left. `sleep 300` never calls `wait`, so the zombie stays until the container ends. One is harmless; a program that keeps forking helpers can fill the PID limit with them. The same command with `--init`:

```console runnable
$ docker run -d --name zi --init alpine:3.22 sh -c '(sleep 1 &); exec sleep 300'
d2e2e08a17c6c9c479166a05e5ef66eadba9516b2ac93a7bac3b272adfe4b066
$ docker exec zi ps -o pid,ppid,stat,args
PID   PPID  STAT COMMAND
    1     0 S    /sbin/docker-init -- sh -c (sleep 1 &); exec sleep 300
    7     1 S    sleep 300
   10     0 R    ps -o pid,ppid,stat,args
```

No zombie: the orphan was adopted by tini, which reaps every child whenever SIGCHLD arrives (from the source, `reap_zombies`):

```c
		current_pid = waitpid(-1, &current_status, WNOHANG);
```

`waitpid(-1, …)` collects *any* exited child, not just the one tini started. This is what the docs mean (from the docs, "Run multiple processes in a container"): "The `--init` flag inserts a tiny init-process into the container as the main process, and handles reaping of all processes when the container exits."

## Tuning the stop

### The stop signal

For an image, `STOPSIGNAL` in the Dockerfile (from the reference):

> The `STOPSIGNAL` instruction sets the system call signal that will be sent to the container to exit. This signal can be a signal name in the format `SIG<NAME>`, for instance `SIGKILL`, or an unsigned number that matches a position in the kernel's syscall table, for instance `9`. The default is `SIGTERM` if not defined.
>
> `STOPSIGNAL` applies to the signal sent by `docker stop` (and by the Docker daemon when stopping a container). It does not affect signals sent by keyboard shortcuts such as Ctrl+C, which sends `SIGINT` directly to the process regardless of the `STOPSIGNAL` setting.

For a container, `--stop-signal`, which overrides the image. For one stop, `docker stop -s`, which overrides both:

```console runnable
$ docker run -d --name sigs --init --stop-signal SIGINT alpine:3.22 sleep 300
ecca7e548008956b6f3a824db6c076473f0ab6f05a545b8b320fcd94369d5d24
$ docker inspect -f '{{.Config.StopSignal}}' sigs
SIGINT
$ docker stop sigs && docker inspect -f '{{.State.ExitCode}}' sigs
sigs
130
$ docker start sigs && docker stop -s SIGUSR1 sigs && docker inspect -f '{{.State.ExitCode}}' sigs
sigs
sigs
138
```

With `--init`, tini forwarded whichever signal arrived: SIGINT gave 130 (128 + 2), SIGUSR1 gave 138 (128 + 10). An empty `Config.StopSignal` (as in the Compose section below) means none was set and SIGTERM is used.

### The timeout

`--stop-timeout` stores a timeout in the container, `Config.StopTimeout`:

```console runnable
$ docker run -d --name st --stop-timeout 2 alpine:3.22 sleep 300
8aabffd12ef6279c431483879f7e6112f654f933ec046a45dfbe61af564a66b3
$ docker inspect -f '{{.Config.StopTimeout}} {{.Config.StopSignal}}' st
2
$ time docker stop st
st

real	0m2.322s
user	0m0.008s
sys	0m0.006s
$ docker inspect -f '{{.State.ExitCode}}' st
137
```

2 seconds and SIGKILL, instead of 10. `docker stop -t` overrides it for one stop, and `-t 0` means no wait at all:

```console runnable
$ docker run -d --name st alpine:3.22 sleep 300
d63bf0ca7a9f1522af55418861f575bff664fa3a8203f64640db977470ce1e4e
$ time docker stop -t 0 st
st

real	0m0.112s
user	0m0.015s
sys	0m0.005s
$ docker events --since 1790761234 --until 1790761236 --filter container=st --filter event=kill --filter event=stop --filter event=die --format '{{.Action}} {{range $k, $v := .Actor.Attributes}}{{if or (eq $k "signal") (eq $k "exitCode")}}{{$k}}={{$v}}{{end}}{{end}}'
kill signal=15
kill signal=9
stop
die exitCode=137
```

The stop signal is still sent first; SIGKILL follows immediately. At the other end, `-1` (from the reference): "If you set `--timeout` to `-1`, no timeout is applied, and the daemon waits indefinitely for the container to exit." Here a `docker stop -t -1` was started in the background, writing its output to `forever.log`, and checked 15 seconds later:

```console runnable
$ docker run -d --name forever alpine:3.22 sleep 300
a55d55193cc67498a18c954f0c89324275c3a601db703d64cfb4ce1da673f5b1
$ docker inspect -f '{{.State.Status}}' forever; cat /home/learner/lab/sg/forever.log
running
$ docker kill forever
forever
$ cat /home/learner/lab/sg/forever.log
forever
stop returned after 16 s
```

After 15 seconds the container was still running and the stop had printed nothing. It returned only when `docker kill` ended the container: it printed `forever`, and the background job appended its own line, `stop returned after 16 s`. The source comment says it plainly: "A negative timeout value can be specified, meaning no timeout, i.e. no forceful termination is performed."

Stopping a container that is not running is not an error:

```console runnable
$ docker run -d --name stopped alpine:3.22 true && sleep 1 && docker stop stopped; echo "exit $?"
7c930b6cd9a4dadc94b1e1bd33790ad3ac9b4686138898cf6bf1b6a6b9dadcff
stopped
exit 0
```

`true` had already exited; `docker stop` printed the name and exited 0. In the source, the daemon answers with HTTP 304 "not modified" ("This is not an actual error, but produces a 304 "not modified" when returned through the API").

The reference tables for both commands:

| Command | Option | Meaning |
| --- | --- | --- |
| `docker stop` | `-s`, `--signal` | Signal to send to the container |
| `docker stop` | `-t`, `--timeout` | Seconds to wait before killing the container |
| `docker run` | `--stop-signal` | Signal to stop the container |
| `docker run` | `--stop-timeout` | Timeout (in seconds) to stop a container |

The reference gives the daemon's default as "10 seconds for Linux containers, and 30 seconds for Windows containers".

### docker kill

`docker kill` sends one signal and does not wait. Without `-s` it is SIGKILL:

```console runnable
$ docker run -d --name k1 alpine:3.22 sleep 300
88b06d96b76a67fb29e9def784773e0a6cdc866543d24b0da7ccb3128ae0ec70
$ time docker kill k1
k1

real	0m0.152s
user	0m0.022s
sys	0m0.009s
$ docker inspect -f '{{.State.ExitCode}}' k1
137
$ docker kill k1
Error response from daemon: cannot kill container: k1: container 88b06d96b76a67fb29e9def784773e0a6cdc866543d24b0da7ccb3128ae0ec70 is not running
$ docker start k1 && docker kill -s 15 k1 && sleep 1 && docker inspect -f '{{.State.Status}}' k1
k1
k1
running
$ docker kill -s SIGKILL k1 && docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' k1
k1
exited 137
```

- 0.152 seconds, exit code 137.
- Unlike `docker stop`, killing a container that is not running *is* an error: `is not running`.
- `-s 15` sent SIGTERM by number. `docker kill` reports success once the signal is delivered, but PID 1 `sleep` has no handler, so the container kept running.
- The reference: "The `SIG` prefix is optional", so `SIGHUP`, `HUP` and `1` are the same signal.

### A default for the whole daemon

From the dockerd reference:

> The `--default-stop-timeout` flag sets the number of seconds to wait for a container to stop when the container doesn't have a `--stop-timeout` configured. The default is `10` seconds on Linux and `30` seconds on Windows. A value of `0` doesn't wait before forcefully terminating the container. Negative values are invalid.
>
> You can also configure the timeout with the `default-stop-timeout` option in the daemon configuration file. You can reload this option without restarting the daemon.

The daemon reloads its configuration file on SIGHUP. In the lab node:

```console runnable
$ cat /etc/docker/daemon.json
{
  "hosts": [
    "unix:///var/run/docker.sock"
  ],
  "registry-mirrors": [
    "http://mirror:5000"
  ],
  "default-stop-timeout": 3
}
$ sudo kill -HUP $(pidof dockerd)
$ docker events --since 1790761392 --until $(( $(date +%s) + 1 )) --filter type=daemon --format '{{.Action}} default-stop-timeout={{index .Actor.Attributes "default-stop-timeout"}} shutdown-timeout={{index .Actor.Attributes "shutdown-timeout"}}'
reload default-stop-timeout=3 shutdown-timeout=15
$ docker start dst >/dev/null && time docker stop dst
dst

real	0m3.286s
user	0m0.016s
sys	0m0.006s
```

- The reload produced a daemon event, `reload`, whose attributes list the reloadable settings, here `default-stop-timeout=3` and `shutdown-timeout=15` (how long the daemon itself waits for containers when it shuts down).
- The same container now stopped in 3.3 seconds. It has no timeout of its own, and the daemon reads its default at the moment of the stop, so it applies to existing containers too:

```console runnable
$ docker inspect -f '{{.Config.StopTimeout}}' dst
<nil>
$ docker start dst && time docker stop -t 1 dst
dst
dst

real	0m1.105s
user	0m0.008s
sys	0m0.004s
```

`<nil>`: no container timeout. `-t 1` still overrides the daemon default. Now remove the key and reload again:

```console runnable
$ cat /etc/docker/daemon.json
{
  "hosts": ["unix:///var/run/docker.sock"],
  "registry-mirrors": ["http://mirror:5000"]
}
$ sudo kill -HUP $(pidof dockerd)
$ docker events --since 1790761398 --until $(( $(date +%s) + 1 )) --filter type=daemon --format '{{.Action}} default-stop-timeout={{index .Actor.Attributes "default-stop-timeout"}}'
reload default-stop-timeout=3
$ docker start dst >/dev/null && time docker stop dst
dst

real	0m3.507s
user	0m0.015s
sys	0m0.008s
```

Still 3. A reload changes only the keys that are present in the file (from the source, `daemon/reload.go`):

```go
func (daemon *Daemon) reloadDefaultStopTimeout(_ *reloadTxn, newCfg *configStore, conf *config.Config, attributes map[string]string) error {
	if conf.IsValueSet("default-stop-timeout") {
		newCfg.DefaultStopTimeout = conf.DefaultStopTimeout
		log.G(context.TODO()).Debugf("Reset Default Stop Timeout: %d", newCfg.DefaultStopTimeout)
	}
```

Deleting a key keeps the last value until the daemon restarts. To go back without a restart, write the default explicitly and reload with `kill -HUP` as before:

```console runnable
$ cat /etc/docker/daemon.json
{
  "hosts": ["unix:///var/run/docker.sock"],
  "registry-mirrors": ["http://mirror:5000"]
}
$ docker start dst && time docker stop dst
dst
dst

real	0m10.129s
user	0m0.015s
sys	0m0.005s
```

### In Compose

Three service keys (from the Compose reference):

- `init`: "runs an init process (PID 1) inside the container that forwards signals and reaps processes."
- `stop_signal`: "defines the signal that Compose uses to stop the service containers. If unset containers are stopped by Compose by sending `SIGTERM`."
- `stop_grace_period`: "specifies how long Compose must wait when attempting to stop a container if it doesn't handle SIGTERM (or whichever stop signal has been specified with `stop_signal`), before sending SIGKILL. It's specified as a duration." And: "Default value is 10 seconds".

```console runnable
$ cat compose.yaml
name: sgdemo
services:
  plain:
    image: alpine:3.22
    command: sleep 300
  withinit:
    image: alpine:3.22
    command: sleep 300
    init: true
  quick:
    image: alpine:3.22
    command: sleep 300
    stop_grace_period: 2s
  web:
    image: nginx:alpine
    stop_signal: SIGTERM
$ docker compose config
name: sgdemo
services:
  plain:
    command:
      - sleep
      - "300"
    image: alpine:3.22
    networks:
      default: null
  quick:
    command:
      - sleep
      - "300"
    image: alpine:3.22
    networks:
      default: null
    stop_grace_period: 2s
  web:
    image: nginx:alpine
    networks:
      default: null
    stop_signal: SIGTERM
  withinit:
    command:
      - sleep
      - "300"
    image: alpine:3.22
    init: true
    networks:
      default: null
networks:
  default:
    name: sgdemo_default
$ docker compose up -d
 Network sgdemo_default Creating
 Network sgdemo_default Creating
 Network sgdemo_default Created
 Network sgdemo_default Created
 Container sgdemo-withinit-1 Creating
 Container sgdemo-quick-1 Creating
 Container sgdemo-plain-1 Creating
 Container sgdemo-web-1 Creating
 Container sgdemo-withinit-1 Created
 Container sgdemo-plain-1 Created
 Container sgdemo-quick-1 Created
 Container sgdemo-web-1 Created
 Container sgdemo-withinit-1 Starting
 Container sgdemo-quick-1 Starting
 Container sgdemo-web-1 Starting
 Container sgdemo-plain-1 Starting
 Container sgdemo-withinit-1 Started
 Container sgdemo-quick-1 Started
 Container sgdemo-web-1 Started
 Container sgdemo-plain-1 Started
```

`docker compose config` turned `command: sleep 300` into a list and kept the three keys as written. The network lines appear twice in this Compose version's plain output; there is one network. Each key becomes a container field:

```console runnable
$ docker inspect -f '{{.Name}} init={{.HostConfig.Init}} timeout={{.Config.StopTimeout}} signal={{.Config.StopSignal}}' sgdemo-plain-1 sgdemo-withinit-1 sgdemo-quick-1 sgdemo-web-1
/sgdemo-plain-1 init=<nil> timeout=<nil> signal=
/sgdemo-withinit-1 init=true timeout=<nil> signal=
/sgdemo-quick-1 init=<nil> timeout=2 signal=
/sgdemo-web-1 init=<nil> timeout=<nil> signal=SIGTERM
```

- `init: true` → `HostConfig.Init` true, the same field `--init` sets.
- `stop_grace_period: 2s` → `Config.StopTimeout` 2, the same as `--stop-timeout 2`.
- `stop_signal: SIGTERM` → `Config.StopSignal`, replacing nginx's `SIGQUIT`.

Stop them one at a time:

```console runnable
$ time docker compose stop quick
 Container sgdemo-quick-1 Stopping
 Container sgdemo-quick-1 Stopped

real	0m2.266s
user	0m0.048s
sys	0m0.011s
$ time docker compose stop withinit
 Container sgdemo-withinit-1 Stopping
 Container sgdemo-withinit-1 Stopped

real	0m0.222s
user	0m0.050s
sys	0m0.031s
$ time docker compose stop web
 Container sgdemo-web-1 Stopping
 Container sgdemo-web-1 Stopped

real	0m0.258s
user	0m0.042s
sys	0m0.020s
$ time docker compose stop plain
 Container sgdemo-plain-1 Stopping
 Container sgdemo-plain-1 Stopped

real	0m10.294s
user	0m0.048s
sys	0m0.014s
$ docker compose ps -a --format '{{.Service}} {{.State}} {{.ExitCode}}'
plain exited 137
quick exited 137
web exited 0
withinit exited 143
```

- `quick`: 2.3 seconds, killed (137) after its grace period.
- `withinit`: 0.2 seconds, SIGTERM through tini (143).
- `web`: 0.3 seconds, exit 0: nginx's fast shutdown on TERM.
- `plain`: 10.3 seconds and 137, like every `sleep` without init.

`-t` overrides the grace period for one command, and `docker compose kill -s` sends any signal:

```console runnable
$ docker compose start plain && time docker compose stop -t 1 plain
 Container sgdemo-plain-1 Starting
 Container sgdemo-plain-1 Started
 Container sgdemo-plain-1 Stopping
 Container sgdemo-plain-1 Stopped

real	0m1.177s
user	0m0.041s
sys	0m0.018s
$ docker compose up -d && docker compose kill -s SIGHUP web && docker compose logs web | grep SIGHUP
 Container sgdemo-withinit-1 Starting
 Container sgdemo-quick-1 Starting
 Container sgdemo-web-1 Starting
 Container sgdemo-plain-1 Starting
 Container sgdemo-withinit-1 Started
 Container sgdemo-quick-1 Started
 Container sgdemo-web-1 Started
 Container sgdemo-plain-1 Started
 Container sgdemo-web-1 Killing
 Container sgdemo-web-1 Killed
web-1  | 2026/09/30 09:43:55 [notice] 1#1: signal 1 (SIGHUP) received, reconfiguring
$ time docker compose down -t 1
 Container sgdemo-web-1 Stopping
 Container sgdemo-plain-1 Stopping
 Container sgdemo-withinit-1 Stopping
 Container sgdemo-quick-1 Stopping
 Container sgdemo-withinit-1 Stopped
 Container sgdemo-withinit-1 Removing
 Container sgdemo-withinit-1 Removed
 Container sgdemo-web-1 Stopped
 Container sgdemo-web-1 Removing
 Container sgdemo-web-1 Removed
 Container sgdemo-plain-1 Stopped
 Container sgdemo-plain-1 Removing
 Container sgdemo-plain-1 Removed
 Container sgdemo-quick-1 Stopped
 Container sgdemo-quick-1 Removing
 Container sgdemo-quick-1 Removed
 Network sgdemo_default Removing
 Network sgdemo_default Removed

real	0m1.412s
user	0m0.047s
sys	0m0.014s
```

`docker compose down -t 1` stopped all four in parallel, each within one second, then removed them and the network.

## Several processes in one container

The docs recommend one service per container, and say (from the docs): "The container's main process is responsible for managing all processes that it starts." When you do need more than one, they show three ways. The examples below follow them on `alpine:3.22` with `bash` and `supervisor` installed, instead of `ubuntu:latest`. Two stand-in processes: one works forever, the other gives up after `SECOND_SECONDS` seconds (default 3) with exit code 3:

```console runnable
$ cat my_first_process my_second_process
#!/bin/sh
while true; do echo "first: working"; sleep 2; done
#!/bin/sh
echo "second: started"
sleep "${SECOND_SECONDS:-3}"
echo "second: giving up"
exit 3
```

### A wrapper script

The docs' wrapper, unchanged:

```console runnable
$ cat my_wrapper_script.sh
#!/bin/bash

# Start the first process
./my_first_process &

# Start the second process
./my_second_process &

# Wait for any process to exit
wait -n

# Exit with status of process that exited first
exit $?
$ cat Dockerfile
FROM alpine:3.22
RUN apk add --no-cache bash supervisor
WORKDIR /app
COPY --chmod=755 my_first_process my_second_process my_helper_process my_wrapper_script.sh my_job_script.sh ./
COPY supervisord.conf ./
CMD ./my_wrapper_script.sh
$ docker build -q -t sg-multi . >/dev/null && docker run -d --name wrapper sg-multi
88b81775a1be91c10a1a67e5efa16fdfacd7cbf378986e212ca19886ba2667c5
$ docker exec wrapper ps -o pid,ppid,args
PID   PPID  COMMAND
    1     0 {my_wrapper_scri} /bin/bash ./my_wrapper_script.sh
    7     1 {my_first_proces} /bin/sh ./my_first_process
    8     1 {my_second_proce} /bin/sh ./my_second_process
    9     7 sleep 2
   10     8 sleep 3
   11     0 ps -o pid,ppid,args
```

- `CMD ./my_wrapper_script.sh` is shell form, but BusyBox `sh` `exec`ed the script, so bash running the wrapper is PID 1.
- Both processes are its children (7 and 8), each with its own `sleep`.

`wait -n` returns when the first background job ends, and `exit $?` passes on its status:

```console runnable
$ docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' wrapper; docker logs wrapper
exited 3
first: working
second: started
first: working
second: giving up
```

The second process gave up, so the whole container exited with its code, 3, and the first process died with it. That is the point of the pattern: a restart policy sees the failure. Stopping it is another matter, because bash as PID 1 has no SIGTERM handler:

```console runnable
$ docker run -d --name wrapper-long -e SECOND_SECONDS=300 sg-multi && sleep 1 && time docker stop wrapper-long
bb84aadcb35c03d72463e2c81bf2a207bfa9c5b6e2658ea4e666ea62b7d3deba
wrapper-long

real	0m10.245s
user	0m0.012s
sys	0m0.010s
$ docker inspect -f '{{.State.ExitCode}}' wrapper-long
137
$ docker run -d --name wrapper-init --init -e SECOND_SECONDS=300 sg-multi && sleep 1 && docker exec wrapper-init ps -o pid,ppid,args && time docker stop wrapper-init
1555040b9eb030f5875cda6ef920087cfbc3aaebe036993c2d4ddf25f09a7521
PID   PPID  COMMAND
    1     0 /sbin/docker-init -- /bin/sh -c ./my_wrapper_script.sh
    7     1 {my_wrapper_scri} /bin/bash ./my_wrapper_script.sh
    8     7 {my_first_proces} /bin/sh ./my_first_process
    9     7 {my_second_proce} /bin/sh ./my_second_process
   10     8 sleep 2
   11     9 sleep 300
   12     0 ps -o pid,ppid,args
wrapper-init

real	0m0.109s
user	0m0.013s
sys	0m0.001s
$ docker inspect -f '{{.State.ExitCode}}' wrapper-init
143
```

- Without init: 10.2 seconds and 137.
- With `--init`: tini runs `/bin/sh -c ./my_wrapper_script.sh`, which `exec`ed bash as PID 7. The stop took 0.1 seconds and exit code 143.

But tini forwards the signal only to its own child, bash. Bash died from it, tini exited, and then (from pid_namespaces(7)) "If the "init" process of a PID namespace terminates, the kernel terminates all of the processes in the namespace via a SIGKILL signal." The two worker processes were never asked to shut down. To stop them cleanly, the wrapper itself needs a `trap` that signals its children and waits for them.

### Bash job control

The docs' second pattern starts the main process in the background, runs a helper, then brings the main process back with `fg`:

```console runnable
$ cat my_helper_process my_job_script.sh
#!/bin/sh
echo "helper: priming"
sleep 1
echo "helper: done"
#!/bin/bash

# turn on bash's job control
set -m

# Start the primary process and put it in the background
./my_first_process &

# Start the helper process
./my_helper_process

# now we bring the primary process back into the foreground
# and leave it there
fg %1
$ docker run -d --name jobs sg-multi ./my_job_script.sh
6c37b6c06ed6bebcf4082d716cec777e539deef4fcb313ce1572cc3a5d7aa9bd
$ docker exec jobs ps -o pid,ppid,pgid,args
PID   PPID  PGID  COMMAND
    1     0     1 {my_job_script.s} /bin/bash ./my_job_script.sh
    7     1     7 {my_first_proces} /bin/sh ./my_first_process
   11     7     7 sleep 2
   12     0    12 ps -o pid,ppid,pgid,args
$ docker logs jobs
first: working
helper: priming
helper: done
./my_first_process
first: working
```

- `set -m` turns on job control, which puts each job in its own **process group**: the first process has `PGID` 7, its own PID, while bash stays in group 1.
- The log shows the helper's two lines between the first process's, then `./my_first_process`: that is `fg %1` printing the job it brings to the foreground.

```console runnable
$ time docker stop jobs
jobs

real	0m10.175s
user	0m0.008s
sys	0m0.008s
$ docker inspect -f '{{.State.ExitCode}}' jobs
137
```

Bash is still PID 1 without a SIGTERM handler: 10 seconds, 137.

### A process manager

The third pattern hands PID 1 to `supervisord`. The docs' configuration sends supervisord's own log file to `/dev/null` and each program's output to the container's stdout (`/dev/fd/1`), with `…_maxbytes=0`, which turns off log rotation for a stream that is not a file. Here it is with one `[program:x]` section per process, each with its `command`:

```console runnable
$ cat supervisord.conf
[supervisord]
nodaemon=true
logfile=/dev/null
logfile_maxbytes=0

[program:first]
command=/app/my_first_process
stdout_logfile=/dev/fd/1
stdout_logfile_maxbytes=0
redirect_stderr=true

[program:second]
command=/app/my_second_process
stdout_logfile=/dev/fd/1
stdout_logfile_maxbytes=0
redirect_stderr=true
$ docker run -d --name supervisor sg-multi supervisord -c /app/supervisord.conf
f6d9e78ae4f486cfe4acc8c932fbaf2a3fd71fd9518f9e8e9b99db79eedb1642
$ docker exec supervisor ps -o pid,ppid,args
PID   PPID  COMMAND
    1     0 {supervisord} /usr/bin/python3 /usr/bin/supervisord -c /app/supervisord.conf
    7     1 {my_first_proces} /bin/sh /app/my_first_process
   13     1 {my_second_proce} /bin/sh /app/my_second_process
   14    13 sleep 3
   15     7 sleep 2
   16     0 ps -o pid,ppid,args
$ docker logs supervisor
/usr/lib/python3.12/site-packages/supervisor/options.py:13: UserWarning: pkg_resources is deprecated as an API. See https://setuptools.pypa.io/en/latest/pkg_resources.html. The pkg_resources package is slated for removal as early as 2025-11-30. Refrain from using this package or pin to Setuptools<81.
  import pkg_resources
2026-09-30 09:45:00,177 CRIT Supervisor is running as root.  Privileges were not dropped because no user is specified in the config file.  If you intend to run as root, you can set user=root in the config file to avoid this message.
2026-09-30 09:45:00,180 INFO supervisord started with pid 1
2026-09-30 09:45:01,183 INFO spawned: 'first' with pid 7
2026-09-30 09:45:01,184 INFO spawned: 'second' with pid 8
first: working
second: started
2026-09-30 09:45:02,188 INFO success: first entered RUNNING state, process has stayed up for > than 1 seconds (startsecs)
2026-09-30 09:45:02,188 INFO success: second entered RUNNING state, process has stayed up for > than 1 seconds (startsecs)
first: working
second: giving up
2026-09-30 09:45:04,188 WARN exited: second (exit status 3; not expected)
first: working
2026-09-30 09:45:05,189 INFO spawned: 'second' with pid 13
second: started
2026-09-30 09:45:06,194 INFO success: second entered RUNNING state, process has stayed up for > than 1 seconds (startsecs)
first: working
```

Line by line:

- The `UserWarning` comes from line 13 of supervisor's `options.py`, `import pkg_resources`, a setuptools API that is now deprecated; it has nothing to do with the configuration.
- `CRIT Supervisor is running as root`: no `user=` in `[supervisord]`. Add `user=root` to silence it, or better, a non-root user.
- With `nodaemon=true`, supervisord prints its own log lines to stdout even though `logfile=/dev/null`, so they appear between the programs' output.
- `spawned: 'first' with pid 7` and `'second' with pid 8`, then `success: … entered RUNNING state` once each had stayed up for `startsecs` (1 second by default).
- `exited: second (exit status 3; not expected)`: only 0 is an expected exit code by default, so supervisord restarted it (`spawned: 'second' with pid 13`). The `ps` above, taken later, shows the new PID 13.

supervisord handles SIGTERM itself and passes it on to every program:

```console runnable
$ time docker stop supervisor
supervisor

real	0m1.253s
user	0m0.009s
sys	0m0.004s
$ docker inspect -f '{{.State.ExitCode}}' supervisor; docker logs supervisor 2>&1 | tail -6
0
2026-09-30 09:45:08,191 WARN received SIGTERM indicating exit request
2026-09-30 09:45:08,192 INFO waiting for first, second to die
2026-09-30 09:45:08,192 WARN stopped: second (terminated by SIGTERM)
2026-09-30 09:45:09,191 WARN stopped: first (terminated by SIGTERM)
2026-09-30 09:45:09,191 INFO reaped unknown pid 14 (exit status 0)
2026-09-30 09:45:09,191 INFO reaped unknown pid 15 (exit status 0)
```

1.3 seconds, exit 0. It sent SIGTERM to both programs, waited for them, and as PID 1 also reaped their orphaned `sleep` processes (`reaped unknown pid 14` and `15`). The docs' snippet is only the logging part of a configuration; used alone, supervisord refuses it:

```console runnable
$ cat docs.conf
[supervisord]
nodaemon=true
logfile=/dev/null
logfile_maxbytes=0

[program:app]
stdout_logfile=/dev/fd/1
stdout_logfile_maxbytes=0
redirect_stderr=true
$ docker run --rm -v $PWD/docs.conf:/app/docs.conf:ro sg-multi supervisord -c /app/docs.conf; echo "exit $?"
/usr/lib/python3.12/site-packages/supervisor/options.py:13: UserWarning: pkg_resources is deprecated as an API. See https://setuptools.pypa.io/en/latest/pkg_resources.html. The pkg_resources package is slated for removal as early as 2025-11-30. Refrain from using this package or pin to Setuptools<81.
  import pkg_resources
Error: program section program:app does not specify a command in section 'program:app' (file: '/app/docs.conf')
For help, use /usr/bin/supervisord -h
exit 2
```

```quiz
id: exit-143
question: A container stops with exit code 143 right after `docker stop`. What happened?
options:
  - It was killed after the timeout
  - text: Its main process died from SIGTERM, promptly
    correct: true
  - It ran out of memory
  - It exited normally with code 0
explain: 143 is 128 + 15. A kill after the timeout would be 137 (128 + 9), and a program that handled the signal and exited cleanly usually returns 0.
```

```quiz
id: pid1-kill
question: In a container started with `docker run -d alpine:3.22 sleep 300`, you run `docker exec <name> kill -TERM 1`. What happens?
options:
  - sleep dies with 143
  - text: Nothing; the container keeps running
    correct: true
  - The container restarts
  - kill fails with "permission denied"
explain: sleep has no SIGTERM handler, and PID 1 in a namespace only receives signals it has a handler for, even from root inside the container. kill itself succeeds; the kernel drops the signal. SIGKILL from the daemon in the parent namespace is the exception.
```

```quiz
id: script-pid1
question: An entrypoint script ends with `node server.js` (no exec). What receives `docker stop`'s SIGTERM?
options:
  - node
  - text: The shell running the script, which is PID 1; node never sees it
    correct: true
  - Both
  - docker-init
explain: Write `exec node server.js`, and make sure node handles SIGTERM, or use --init.
```

```quiz
id: dash-pid1
question: "On `debian:bookworm-slim`, which process is PID 1 after `docker run -d debian:bookworm-slim sh -c 'sleep 300'`?"
options:
  - sleep, because the shell execs a single command
  - text: sh (dash), with sleep as its child
    correct: true
  - docker-init
  - bash
explain: "Debian's /bin/sh is dash, which kept itself as PID 1 even for one command. BusyBox sh and bash exec the last command of the string, but none of that matters with the exec form or an explicit exec."
```

```quiz
id: trap-foreground
question: "A script traps TERM and loops `while true; do sleep 5; done`. docker stop takes about 3 seconds and ends with exit code 0. Why not at once?"
options:
  - The trap is slow to install
  - text: The shell runs a trap only after the foreground command finishes, so it waited for the current sleep 5
    correct: true
  - docker stop always waits a few seconds
  - The signal is sent twice
explain: "POSIX says so: a trap waits for the foreground command, but interrupts `wait` at once. Use `sleep 5 & wait $!`."
```

```quiz
id: reload-default
question: "You add `\"default-stop-timeout\": 3` to daemon.json and send the daemon SIGHUP. Later you delete the key and send SIGHUP again. What timeout do containers without their own get now?"
options:
  - 10 seconds, the default
  - text: Still 3 seconds, until you set the key explicitly or restart the daemon
    correct: true
  - 0 seconds
  - The daemon refuses the reload
explain: The reload only changes keys present in the file (`IsValueSet`). The reload event's default-stop-timeout attribute shows the value in use.
```

```command
id: init-cmd
question: Run `alpine:3.22` in the background as `worker` with Docker's init process as PID 1, running `sleep 1d`.
accept:
  - docker run -d --name worker --init alpine:3.22 sleep 1d
  - docker run -d --init --name worker alpine:3.22 sleep 1d
  - docker run --init -d --name worker alpine:3.22 sleep 1d
pattern: '^docker (container )?run (?=.*-d )(?=.*--init )(?=.*--name[ =]worker )(-d |--init |--name[ =]worker ){3}alpine:3\.22 sleep 1d$'
```

```command
id: stop-sig-cmd
question: Stop the container `web`, sending `SIGINT` instead of its configured stop signal, and wait at most 5 seconds before SIGKILL.
accept:
  - docker stop -s SIGINT -t 5 web
  - docker stop -t 5 -s SIGINT web
  - docker stop --signal SIGINT --timeout 5 web
pattern: '^docker (container )?stop (?=.*(-s|--signal)[ =](SIG)?INT )(?=.*(-t|--timeout)[ =]5 )((-s|--signal)[ =](SIG)?INT |(-t|--timeout)[ =]5 ){2}web$'
```

```mistakes
- **Entrypoint scripts without `exec`** before the final command. The shell stays PID 1, ignores the stop signal, and the program is killed after the timeout with no chance to clean up.
- **Relying on the shell to exec for you.** BusyBox sh and bash exec the last command of `sh -c`, dash does not, and any shell stays when something follows the command. Use the exec form, or `exec`.
- **A program without a SIGTERM handler as PID 1.** It costs the full timeout on every stop, deploy and restart. Add a handler, or use `--init`.
- **A trap with a long foreground command.** The trap waits for the command to finish; use `cmd & wait $!`.
- **Expecting `--init` to shut down every process gracefully.** tini forwards the signal to its one child; when that child exits, the kernel SIGKILLs everything else in the container.
- **Raising the stop timeout** to hide a program that never handles the signal. It still ends with SIGKILL, just later.
- **Expecting STOPSIGNAL to change Ctrl+C.** It changes what `docker stop` sends; Ctrl+C still sends SIGINT.
- **`docker kill -s TERM` to stop a PID 1 without a handler.** kill succeeds and the container keeps running.
- **Deleting `default-stop-timeout` and reloading** to get the default back. The old value stays until you write the key or restart the daemon.
```

## Practice

```task
id: init-compare
title: With and without init
goal: |
  Run `alpine:3.22` twice in the background, running `sleep 300`: as `no-init`, and as `with-init` with Docker's init. Stop both, and compare how long each takes.
checks:
  - name: no-init was killed, with-init died from SIGTERM
    run: docker inspect -f '{{.State.ExitCode}}' no-init with-init
    expect: |-
      137
      143
solution: |
  docker run -d --name no-init alpine:3.22 sleep 300
  docker run -d --name with-init --init alpine:3.22 sleep 300
  time docker stop no-init
  time docker stop with-init
```

```task
id: graceful
title: A script that shuts down cleanly
goal: |
  In `~/lab/m11/graceful`, write the trapping `entrypoint.sh` from this lesson and a Dockerfile `FROM alpine:3.22` that copies it as `/entrypoint.sh` (executable) and uses it as the exec-form entrypoint. Build `graceful:1.0`, run it in the background as `graceful-app`, and stop it.
checks:
  - name: It exited with 0 after cleaning up
    run: docker inspect -f '{{.State.ExitCode}}' graceful-app; docker logs graceful-app | tail -1
    expect: |-
      0
      got TERM, cleaning up
  - name: It stopped well before the 10 second timeout
    run: 'docker events --since 30m --until "$(( $(date +%s) + 1 ))" --filter container=graceful-app --format ''{{.Action}} {{.Time}}'' | awk ''$1 == "kill" {k = $2} $1 == "die" {d = $2} END {print (k != "" && d - k < 5) ? "quick" : "slow"}'''
    expect: quick
solution: |
  mkdir -p /home/learner/lab/m11/graceful && cd /home/learner/lab/m11/graceful
  cat > entrypoint.sh <<'EOF'
  #!/bin/sh
  trap 'echo "got TERM, cleaning up"; exit 0' TERM
  echo "started"
  while true; do sleep 1 & wait $!; done
  EOF
  printf 'FROM alpine:3.22\nCOPY --chmod=755 entrypoint.sh /entrypoint.sh\nENTRYPOINT ["/entrypoint.sh"]\n' > Dockerfile
  docker build -t graceful:1.0 .
  docker run -d --name graceful-app graceful:1.0
  sleep 1
  docker stop graceful-app
  cd /home/learner
```

```task
id: stop-settings
title: Stop settings in Compose
goal: |
  In `~/lab/m11/stopstack`, write a `compose.yaml` for project `stopstack` with two services running `alpine:3.22` with the command `sleep 300`: `worker`, with Docker's init process, and `flusher`, which is stopped with `SIGINT` and gets 3 seconds before SIGKILL. Start it in the background.
checks:
  - name: worker runs docker-init as PID 1
    run: "docker inspect -f '{{.HostConfig.Init}}' stopstack-worker-1; docker exec stopstack-worker-1 ps -o pid,args | awk '$1 == 1 {print $2}'"
    expect: |-
      true
      /sbin/docker-init
  - name: flusher has its own stop signal and grace period
    run: docker inspect -f '{{.Config.StopSignal}} {{.Config.StopTimeout}}' stopstack-flusher-1
    expect: SIGINT 3
solution: |
  mkdir -p /home/learner/lab/m11/stopstack && cd /home/learner/lab/m11/stopstack
  cat > compose.yaml <<'EOF'
  name: stopstack
  services:
    worker:
      image: alpine:3.22
      command: sleep 300
      init: true
    flusher:
      image: alpine:3.22
      command: sleep 300
      stop_signal: SIGINT
      stop_grace_period: 3s
  EOF
  docker compose up -d
  cd /home/learner
```

```exercise
id: exec-fix
title: Let the server receive the signal
prompt: |
  This entrypoint script prepares a page and then starts nginx, but `docker stop` takes 10 seconds and ends with exit code 137. Fix the script so nginx receives the stop signal directly and the container stops within a couple of seconds with exit code 0.

  The checker builds an image `FROM nginx:alpine` that runs your script, starts it with `SITE_NAME=demo`, checks the page, and stops it.
file: /home/learner/lab/m11/wrapped/start.sh
lang: shell
starter: |
  #!/bin/sh
  echo "rendering config for $SITE_NAME"
  echo "<h1>$SITE_NAME</h1>" > /usr/share/nginx/html/index.html
  nginx -g 'daemon off;'
lint:
  - name: Replaces the shell with nginx
    match: '^exec nginx'
before: |
  mkdir -p /home/learner/lab/m11/wrapped && cd /home/learner/lab/m11/wrapped
  printf 'FROM nginx:alpine\nCOPY --chmod=755 start.sh /start.sh\nENTRYPOINT ["/start.sh"]\n' > Dockerfile
  docker rm -f wrapped-check >/dev/null 2>&1; true
checks:
  - name: The page shows the site name
    run: cd /home/learner/lab/m11/wrapped && docker build -q -t wrapped:check . >/dev/null && docker run -d --name wrapped-check -p 8132:80 -e SITE_NAME=demo wrapped:check >/dev/null && sleep 2 && curl -s localhost:8132
    expect: <h1>demo</h1>
  - name: nginx is PID 1
    run: 'docker exec wrapped-check ps -o pid,args | awk ''$1 == 1'' | grep -c ''nginx: master process'''
    expect: "1"
  - name: docker stop is quick and clean
    run: s=$(date +%s); docker stop wrapped-check >/dev/null; e=$(date +%s); echo "$(docker inspect -f '{{.State.ExitCode}}' wrapped-check) $(( e - s < 5 ))"
    expect: 0 1
solution: |
  #!/bin/sh
  echo "rendering config for $SITE_NAME"
  echo "<h1>$SITE_NAME</h1>" > /usr/share/nginx/html/index.html
  exec nginx -g 'daemon off;'
```
