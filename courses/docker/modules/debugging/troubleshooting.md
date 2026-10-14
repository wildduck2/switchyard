---
id: troubleshooting
title: Troubleshooting failing containers
summary: "A container that won't start, stops at once, or restarts forever is the most common Docker problem there is. Follow a routine from `docker ps -a` to the logs, the state and the events; read 125, 126 and 127 the way the CLI and the daemon pick them, and what a failed start leaves behind, including a container that loses its port; tell signals, OOM kills of PID 1 and of other processes, and restart loops apart; look inside an image that fails; recognize scripts that can't be executed; and check the daemon and the kernel when Docker itself is the problem."
minutes: 35
objectives:
  - "Follow a fixed routine from symptom to cause: `docker ps -a`, logs, `.State`, events, a shell in the image"
  - "Explain 125, 126 and 127 from the CLI's and the daemon's code, and clean up what a failed start leaves, including a container that lost its port"
  - "Read 137 and 143, `OOMKilled` for PID 1 and for other processes, `docker wait`, and the backoff of a restart loop"
  - "Investigate a failing image with `--entrypoint`, `docker cp`, `diff`, `export` and `commit`, and recognize Windows line endings and missing shebangs"
  - "Check the daemon side: the connection, `DOCKER_HOST`, `docker info`, and the kernel with `check-config.sh`"
sources:
  - title: "Running containers: exit status"
    url: https://docs.docker.com/engine/containers/run/#exit-status
  - title: Troubleshoot the Docker daemon
    url: https://docs.docker.com/engine/daemon/troubleshoot/
  - title: docker container wait
    url: https://docs.docker.com/reference/cli/docker/container/wait/
resources:
  - title: "Read the daemon logs"
    url: https://docs.docker.com/engine/daemon/logs/
    kind: docs
    note: "When the problem is Docker itself: where dockerd logs on each platform."
  - title: "Docker CLI v29.8.1: cli/command/container/run.go"
    url: https://github.com/docker/cli/blob/v29.8.1/cli/command/container/run.go
    kind: reference
    note: "toStatusError: how docker run turns an error message into 125, 126 or 127."
  - title: "Moby docker-v29.8.1: daemon/errors.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/errors.go
    kind: reference
    note: "setExitCodeFromError: the exit code the daemon records for a failed start."
  - title: "Moby docker-v29.8.1: contrib/check-config.sh"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/contrib/check-config.sh
    kind: reference
    note: "The kernel check from the docs, at the version of this course's engine."
  - title: "signal(7) manual page"
    url: https://man7.org/linux/man-pages/man7/signal.7.html
    kind: reference
    note: "Why 137 is 128 + 9 (SIGKILL) and 143 is 128 + 15 (SIGTERM)."
  - title: "Postgres image documentation"
    url: https://github.com/docker-library/docs/tree/master/postgres
    kind: docs
    note: "The environment variables this lesson's failing database needs, from the image's docs."
---

A container that won't start, stops at once, or restarts forever is the most common Docker problem there is. This lesson goes through each kind of failure on Docker 29.8.1, with the messages it really prints, the exit codes and where they come from, and the few causes behind most of them.

## A routine that works

1. **`docker ps -a`**: is the container `Up`, `Restarting`, `Exited (CODE)` or `Created`? `Created` means it never ran; `Exited` means it ran and stopped.
2. **`docker logs NAME`**: the program usually says what's wrong. It works on stopped containers.
3. **`docker inspect -f '{{json .State}}' NAME`**: the exit code, `OOMKilled`, and `Error`, the message of a failed start.
4. **`docker events --since CREATED --until 0s --filter container=NAME`**: everything that happened to it: starts, `die` with the exit code, `oom`, kills (*The events stream*).
5. **Reproduce it**: run the image with a shell instead of its command, and run the command by hand.
6. **Fix the cause** (the configuration, the image, the command), then **recreate** the container. A container that failed once can keep a broken state, as the port example below shows.

## Containers that never start: 125, 126 and 127

"The exit code from `docker run` gives information about why the container failed to run or why it exited" (from the docs). The docs' four examples:

```console runnable
$ docker run --foo busybox; echo "exit $?"
unknown flag: --foo

Usage:  docker run [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker run --help' for more information
exit 125
```

"Exit code `125` indicates that the error is with Docker daemon itself" (from the docs). Here the CLI refused `--foo` before asking the daemon anything: no container was created. The docs print `flag provided but not defined: --foo`; Docker 29.8.1 says `unknown flag: --foo`.

```console runnable
$ docker run busybox /etc; echo "exit $?"
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: "/etc": is a directory: permission denied

Run 'docker run --help' for more information
exit 126
```

"Exit code `126` indicates that the specified contained command can't be invoked" (from the docs): `/etc` is a directory.

```console runnable
$ docker run busybox foo; echo "exit $?"
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: "foo": executable file not found in $PATH

Run 'docker run --help' for more information
exit 127
```

"Exit code `127` indicates that the contained command can't be found" (from the docs). The docs show short messages, `Container command '/etc' could not be invoked.` and `Container command 'foo' not found or does not exist.`; the real ones are the whole chain of errors, from the daemon through containerd to runc: `failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: "foo": executable file not found in $PATH`. The end of it is the part that matters.

```console runnable
$ docker run busybox /bin/sh -c 'exit 3'; echo "exit $?"
exit 3
```

"Any exit code other than `125`, `126`, and `127` represent the exit code of the provided container command" (from the docs). And an exit code is one byte:

```console runnable
$ docker run busybox sh -c 'exit 300'; echo "exit $?"
exit 44
```

`exit 300` became 44: 300 − 256. A program can't return more than 255.

### Where 125, 126 and 127 come from

The CLI picks the code from the **text** of the daemon's error (from the source, `cli/command/container/run.go`):

```go
// toStatusError attempts to detect specific error-conditions to assign
// an appropriate exit-code for situations where the problem originates
// from the container. It returns [cli.StatusError] with the original
// error message and the Status field set as follows:
//
// - 125: for generic failures sent back from the daemon
// - 126: if container start fails with 'permission denied' error
// - 127: if container start fails with 'not found'/'no such' error
func toStatusError(err error) error {
	// TODO(thaJeztah): some of these errors originate from the container: should we actually suggest "--help" for those?

	errMsg := err.Error()

	if strings.Contains(errMsg, "executable file not found") || strings.Contains(errMsg, "no such file or directory") || strings.Contains(errMsg, "system cannot find the file specified") {
		return cli.StatusError{
			Cause:      err,
			Status:     withHelp(err, "run").Error(),
			StatusCode: 127,
		}
	}

	if strings.Contains(errMsg, syscall.EACCES.Error()) || strings.Contains(errMsg, syscall.EISDIR.Error()) {
		return cli.StatusError{
			Cause:      err,
			Status:     withHelp(err, "run").Error(),
			StatusCode: 126,
		}
	}

	return cli.StatusError{
		Cause:      err,
		Status:     withHelp(err, "run").Error(),
		StatusCode: 125,
	}
}
```

`executable file not found` or `no such file or directory` in the message: 127. `permission denied` or `is a directory`: 126. Any other error: 125. The daemon records its own code in the container's state (from the source, `daemon/errors.go`):

```go
// exitStatus is the exit-code as set by setExitCodeFromError
type exitStatus = int

const (
	exitEaccess     exitStatus = 126 // container cmd can't be invoked (permission denied)
	exitCmdNotFound exitStatus = 127 // container cmd not found/does not exist or invalid bind-mount
	exitUnknown     exitStatus = 128 // unknown error
)

// setExitCodeFromError converts the error returned by containerd
// when starting a container, and applies the corresponding exitStatus to the
// container. It returns an errdefs error (either errdefs.ErrInvalidParameter
// or errdefs.ErrUnknown).
func setExitCodeFromError(setExitCode func(exitStatus), err error) error {
	if err == nil {
		return nil
	}
	errDesc := status.Convert(err).Message()
	contains := func(s1, s2 string) bool {
		return strings.Contains(strings.ToLower(s1), s2)
	}

	// set to 126 for container cmd can't be invoked errors
	if contains(errDesc, syscall.EACCES.Error()) {
		setExitCode(exitEaccess)
		return startInvalidConfigError(errDesc)
	}

	// Go 1.20 changed the error for attempting to execute a directory from
	// syscall.EACCESS to syscall.EISDIR. Unfortunately docker/cli checks
	// whether the error message contains syscall.EACCESS.Error() to
	// determine whether to exit with code 126 or 125, so we have little
	// choice but to fudge the error string.
	if contains(errDesc, syscall.EISDIR.Error()) {
		errDesc += ": " + syscall.EACCES.Error()
		setExitCode(exitEaccess)
		return startInvalidConfigError(errDesc)
	}

	// attempted to mount a file onto a directory, or a directory onto a file, maybe from user-specified bind mounts
	if contains(errDesc, syscall.ENOTDIR.Error()) {
		errDesc += ": Are you trying to mount a directory onto a file (or vice-versa)? Check if the specified host path exists and is the expected type"
		setExitCode(exitCmdNotFound)
		return startInvalidConfigError(errDesc)
	}

	// if we receive an internal error from the initial start of a container then lets
	// return it instead of entering the restart loop
	// set to 127 for container cmd not found/does not exist.
	if isInvalidCommand(errDesc) {
		setExitCode(exitCmdNotFound)
		return startInvalidConfigError(errDesc)
	}

	// TODO: it would be nice to get some better errors from containerd so we can return better errors here
	setExitCode(exitUnknown)
	return errdefs.Unknown(errors.New(errDesc))
}

// isInvalidCommand tries to detect if the reason the container failed to start
// was due to an invalid command for the container (command not found, or not
// a valid executable).
func isInvalidCommand(errMessage string) bool {
	errMessage = strings.ToLower(errMessage)
	errMessages := []string{
		"executable file not found",
		"no such file or directory",
		"system cannot find the file specified",
		"failed to run runc create/exec call",
	}

	for _, msg := range errMessages {
		if strings.Contains(errMessage, msg) {
			return true
		}
	}
	return false
}
```

The two lists are close, not equal, as the bind mount below shows.

### What a failed start leaves behind

```console runnable
$ docker run --name failed busybox foo >/dev/null 2>&1; docker run --name failed busybox echo hi; echo "exit $?"
docker: Error response from daemon: Conflict. The container name "/failed" is already in use by container "e9cc19596c4da8a5a670c3acf1fab97fb54896e283bc0349ef3f8513cbb5581b". You have to remove (or rename) that container to be able to reuse that name.

Run 'docker run --help' for more information
exit 125
```

The first `docker run --name failed busybox foo` failed with 127, and the second, with a correct command, failed on the name: `The container name "/failed" is already in use`, status 125. The failed run had left a container:

```console runnable
$ docker ps -a --format 'table {{.Names}}\t{{.Status}}\t{{.State}}'
NAMES                     STATUS                               STATE
failed                    Created                              created
affectionate_goldwasser   Exited (44) Less than a second ago   exited
quirky_mirzakhani         Exited (3) Less than a second ago    exited
mystifying_nobel          Created                              created
naughty_mahavira          Created                              created
```

`failed` is there, and the containers of the docs' examples: the two that failed with 126 and 127 are `Created`, with generated names, and the two that ran are `Exited (3)` and `Exited (44)`. The `--foo` run created nothing. `Created` with no exit code in the status column is how a start failure looks in `docker ps -a`; the code is in the state:

```console runnable
$ docker inspect -f '{{json .State}}' failed | jq .
{
  "Status": "created",
  "Running": false,
  "Paused": false,
  "Restarting": false,
  "OOMKilled": false,
  "Dead": false,
  "Pid": 0,
  "ExitCode": 127,
  "Error": "failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: \"foo\": executable file not found in $PATH",
  "StartedAt": "0001-01-01T00:00:00Z",
  "FinishedAt": "0001-01-01T00:00:00Z"
}
```

| Field | Here |
|---|---|
| `Status` | `created`: the container exists and never ran |
| `Pid` | `0`: no process |
| `ExitCode` | `127`, set by the daemon |
| `Error` | the whole message of the failed start |
| `StartedAt`, `FinishedAt` | `0001-01-01T00:00:00Z`, Go's zero time: never started, never finished |

```console runnable
$ docker logs failed; echo "logs: $?"; docker start failed; echo "start: $?"; docker start -a failed; echo "start -a: $?"
logs: 0
Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: "foo": executable file not found in $PATH
failed to start containers: failed
start: 1
Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: "foo": executable file not found in $PATH
start -a: 1
```

`docker logs` printed nothing, status 0: nothing ran, so nothing was written. `docker start` tried again, failed the same way, and returned **1**, not 127: only `docker run` maps errors to 125, 126 and 127. `docker start -a` too.

```console runnable
$ docker run -d --name failed-d busybox foo; echo "exit $?"; docker ps -a --filter name=failed-d --format '{{.Names}} {{.Status}}'
addbcf065fe9f4ea324719375fa804f0d72f602888977d8b303c497878ea6c42
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: "foo": executable file not found in $PATH

Run 'docker run --help' for more information
exit 127
failed-d Created
```

With `-d`, `docker run` printed the new container's ID, then the error, and returned 127: in Docker 29.8.1 the start is part of `docker run` even in the background, so a start failure is reported at once. The container stayed `Created`.

```console runnable
$ docker run --rm --name gone busybox foo; echo "exit $?"; docker ps -a --filter name=gone --format '{{.Names}}' | wc -l
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: "foo": executable file not found in $PATH

Run 'docker run --help' for more information
exit 127
0
```

With `--rm`, the failed container was removed: `wc -l` counted 0. The daemon does it right after the failed start (from the source, `daemon/start.go`):

```go
	// if we encounter an error during start we need to ensure that any other
	// setup has been cleaned up properly
	defer func() {
		if retErr != nil {
			container.State.SetError(retErr)
			// if no one else has set it, make sure we don't leave it at zero
			if container.State.ExitCode == 0 {
				container.State.SetExitCode(exitUnknown)
			}
			if err := container.CheckpointTo(context.WithoutCancel(ctx), daemon.containersReplica); err != nil {
				log.G(ctx).Errorf("%s: failed saving state on start failure: %v", container.ID, err)
			}
			container.Reset()

			daemon.Cleanup(context.WithoutCancel(ctx), container)
			// if containers AutoRemove flag is set, remove it after clean up
			if container.HostConfig.AutoRemove {
				container.Unlock()
				if err := daemon.containerRm(&daemonCfg.Config, container.ID, &backend.ContainerRmConfig{ForceRemove: true, RemoveVolume: true}); err != nil {
					log.G(ctx).Errorf("can't remove container %s: %v", container.ID, err)
				}
				container.Lock()
			}
		}
	}()
```

`State.SetError`, an exit code of 128 when nobody set one, and the `--rm` removal: `container.HostConfig.AutoRemove`.

### 126: found but can't be run

```console runnable
$ printf 'echo hi\n' > /home/learner/lab/noexec.sh; docker run --rm -v /home/learner/lab/noexec.sh:/noexec.sh busybox /noexec.sh; echo "exit $?"
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: "/noexec.sh": permission denied

Run 'docker run --help' for more information
exit 126
```

`noexec.sh` has no execute permission: `permission denied`, 126.

```console runnable
$ docker run --rm busybox /etc/passwd; echo "exit $?"
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: "/etc/passwd": permission denied

Run 'docker run --help' for more information
exit 126
```

`/etc/passwd`, a file without the execute bit: the same.

### 127: a path that doesn't exist

```console runnable
$ docker run --rm busybox ./sh; echo "exit $?"
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: "./sh": stat ./sh: no such file or directory

Run 'docker run --help' for more information
exit 127
```

`./sh` is relative to the working directory, `/` by default, where there's no `sh`: `stat ./sh: no such file or directory`, 127.

```console runnable
$ docker run --rm -w /bin busybox ./sh -c 'echo found ./sh in /bin'; echo "exit $?"
found ./sh in /bin
exit 0
```

With `-w /bin`, `./sh` is `/bin/sh`. A command without `/` is looked up in `PATH`; one with `/` isn't.

### 125: everything else

```console runnable
$ docker run --rm nosuch/image:1; echo "exit $?"
Unable to find image 'nosuch/image:1' locally
docker: Error response from daemon: failed to resolve reference "docker.io/nosuch/image:1": docker.io/nosuch/image:1: not found

Run 'docker run --help' for more information
exit 125
```

An image that doesn't exist: `Unable to find image … locally`, then the registry's `not found`. No container is created.

```console runnable
$ docker run --rm -m 1k busybox true; echo "exit $?"
docker: Error response from daemon: Minimum memory limit allowed is 6MB

Run 'docker run --help' for more information
exit 125
```

A value the daemon refuses: `Minimum memory limit allowed is 6MB`. No container.

```console runnable
$ docker run --rm --mount type=bind,src=/nonexistent,dst=/data busybox true; echo "exit $?"
docker: Error response from daemon: invalid mount config for type "bind": bind source path does not exist: /nonexistent

Run 'docker run --help' for more information
exit 125
```

A bind mount whose source doesn't exist, with `--mount`: refused, `bind source path does not exist`.

```console runnable
$ docker run --rm -v /nonexistent2:/data busybox ls -ld /data; echo "exit $?"; ls -ld /nonexistent2; rmdir /nonexistent2
drwxr-xr-x    2 root     root          4096 Oct  5 00:59 /data
exit 0
drwxr-xr-x    2 root     root          4096 Oct  5 00:59 /nonexistent2
```

The same with `-v`: no error. `-v` **creates** the missing folder on the host, empty and owned by root, and mounts it. A typo in a `-v` path gives an empty folder in the container, not an error.

```console runnable
$ docker run --rm -v /etc/hostname:/etc busybox true; echo "exit $?"
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: error mounting "/etc/hostname" to rootfs at "/etc": mount src=/etc/hostname, dst=/etc, dstFd=/proc/thread-self/fd/14, flags=MS_BIND|MS_REC: not a directory: Are you trying to mount a directory onto a file (or vice-versa)? Check if the specified host path exists and is the expected type

Run 'docker run --help' for more information
exit 125
```

A file mounted onto a folder: `not a directory`, with the daemon's hint `Are you trying to mount a directory onto a file (or vice-versa)?`. The CLI returned 125, because its list has no `not a directory`; the daemon's has (`ENOTDIR`), and recorded 127:

```console runnable
$ docker run --name mnt -v /etc/hostname:/etc busybox true 2>/dev/null; echo "exit $?"; docker inspect -f '{{.State.Status}} exit={{.State.ExitCode}}' mnt
exit 125
created exit=127
```

### A port that's taken, and a container that loses its port

```console runnable
$ docker run -d --name holder -p 8131:80 busybox httpd -f -p 80 >/dev/null; docker run -d --name taker -p 8131:80 busybox httpd -f -p 80; echo "exit $?"
e587d41fc50e7792aa8ca203185ca644da612f04c251110afd5b3fd00d6874ad
docker: Error response from daemon: failed to set up container networking: driver failed programming external connectivity on endpoint taker (37fce5636137d6a5f29352ec2dbda95106f5eb90aaf3bf035a946a6a1891933c): Bind for 0.0.0.0:8131 failed: port is already allocated

Run 'docker run --help' for more information
exit 125
```

`holder` had port 8131, so `taker` failed: `Bind for 0.0.0.0:8131 failed: port is already allocated`, status 125. Its state:

```console runnable
$ docker inspect -f '{{.State.Status}} exit={{.State.ExitCode}} error={{.State.Error}}' taker
created exit=128 error=failed to set up container networking: driver failed programming external connectivity on endpoint taker (37fce5636137d6a5f29352ec2dbda95106f5eb90aaf3bf035a946a6a1891933c): Bind for 0.0.0.0:8131 failed: port is already allocated
```

`created`, exit code **128**: a start error that isn't about the command gets the daemon's `exitUnknown`. Free the port and start `taker`:

```console runnable
$ docker rm -f holder >/dev/null; docker start taker && docker ps --filter name=taker --format '{{.Names}} {{.Status}} {{.Ports}}'
taker
taker Up Less than a second
```

`taker` started, `Up`, and the `PORTS` column is **empty**. A closer look, with a `taker` that serves a file:

```console runnable
$ docker rm -f holder >/dev/null; docker start taker; sleep 1; curl -s -m 3 -o /dev/null -w '%{http_code}\n' http://127.0.0.1:8131/i.html; echo "curl $?"; docker port taker; echo "port $?"
taker
000
curl 7
port 0
```

```console runnable
$ sudo iptables -t nat -S DOCKER | grep 8131; echo "grep $?"; ss -ltn | grep 8131; echo "ss $?"
grep 1
ss 1
```

`curl` failed to connect (`000`, curl's exit 7), `docker port` printed nothing, there's no DNAT rule for 8131 and nothing listens on it. The port is still in the container's configuration, but not in its network settings:

```console runnable
$ docker inspect -f '{{json .NetworkSettings.Ports}} {{json .HostConfig.PortBindings}}' taker
{} {"80/tcp":[{"HostIp":"","HostPort":"8131"}]}
```

`HostConfig.PortBindings` still asks for 8131; `NetworkSettings.Ports` is empty. Restarting doesn't help:

```console runnable
$ docker restart taker >/dev/null; sleep 1; docker port taker; curl -s -m 3 http://127.0.0.1:8131/i.html
```

```console runnable
$ docker stop taker >/dev/null; docker start taker >/dev/null; sleep 1; docker port taker
```

After `docker restart`, and after a stop and a start, still no port. A new container gets it:

```console runnable
$ docker rm -f taker >/dev/null; docker run -d --name taker2 -p 8131:80 busybox httpd -f -p 80 >/dev/null; docker ps --filter name=taker2 --format '{{.Names}} [{{.Ports}}]'
taker2 [0.0.0.0:8131->80/tcp, [::]:8131->80/tcp]
```

Here, a container whose first start failed on a taken port never published it again, through a start, a restart, and a stop and start. Don't `docker start` it after fixing the cause: remove it and run it again.

## Containers that ran and stopped

When the command ran, the exit code is the program's:

```console runnable
$ docker run --rm busybox sh -c 'echo to stdout; echo to stderr >&2; exit 2'; echo "exit $?"
to stdout
to stderr
exit 2
```

In the foreground, `docker run` attached both streams, printed them, and returned the program's code, 2.

```console runnable
$ docker run -d --name bg busybox sh -c 'echo started; exit 2'; echo "run -d: $?"; sleep 1; docker ps -a --filter name=bg --format '{{.Names}} {{.Status}}'
c087e6559331618aab9c35761be0cfa1b2a01f9bb10aa911ed84f806a354e3a8
run -d: 0
bg Exited (2) 1 second ago
```

With `-d`, `docker run` returned 0 as soon as the container started: the program's failure came later. `docker ps -a` shows it in the status, `Exited (2)`, and the events in their `die` event:

```console runnable
$ c=$(docker inspect -f '{{.Created}}' bg); docker events --since "$c" --until 0s --filter container=bg --format '{{.Action}} {{index .Actor.Attributes "exitCode"}}'
create
start
die 2
```

### Killed by a signal: 128 + the signal's number

A process killed by a signal has no exit code of its own; the runtime reports 128 plus the signal's number, as shells do:

```console runnable
$ docker run -d --name killed busybox sleep 1d >/dev/null; docker kill killed >/dev/null; docker run -d --name stopped busybox sleep 1d >/dev/null; docker stop -t 1 stopped >/dev/null; docker run -d --init --name termed busybox sleep 1d >/dev/null; docker stop termed >/dev/null; docker inspect -f '{{.Name}} exit={{.State.ExitCode}} oom={{.State.OOMKilled}}' oom1 killed stopped termed
/oom1 exit=137 oom=true
/killed exit=137 oom=false
/stopped exit=137 oom=false
/termed exit=143 oom=false
```

| Container | What happened | Code |
|---|---|---|
| `oom1` | the kernel's OOM killer sent SIGKILL (9) | 137, `OOMKilled` true |
| `killed` | `docker kill`, SIGKILL by default | 137 |
| `stopped` | `docker stop -t 1`: `sleep` as PID 1 ignored SIGTERM, then SIGKILL after 1 second | 137 |
| `termed` | `docker stop` with `--init`: the init passed SIGTERM (15) to `sleep`, which died of it | 143 |

137 only means SIGKILL. `OOMKilled` tells whether memory was the reason (*PID 1, init, and graceful shutdown* explains the signals).

### docker wait

"Block until one or more containers stop, then print their exit codes" (from the docs):

```console runnable
$ docker run -d --name job busybox sh -c 'sleep 2; exit 5' >/dev/null; docker wait job; echo "wait: $?"
5
wait: 0
```

`docker wait job` blocked for two seconds, printed `job`'s exit code, 5, and returned 0 itself: the code is printed, not returned.

```console runnable
$ docker wait job oom1 killed; docker wait nosuch; echo "wait: $?"
5
137
137
Error response from daemon: No such container: nosuch
wait: 1
```

Several containers: one code each, in order; for stopped ones, at once. A name that doesn't exist: an error, status 1. The CLI waits for each container in turn (from the source, `cli/command/container/wait.go`):

```go
func runWait(ctx context.Context, dockerCLI command.Cli, opts *waitOptions) error {
	apiClient := dockerCLI.Client()

	var errs []error
	for _, ctr := range opts.containers {
		res := apiClient.ContainerWait(ctx, ctr, client.ContainerWaitOptions{})

		select {
		case result := <-res.Result:
			_, _ = fmt.Fprintln(dockerCLI.Out(), strconv.FormatInt(result.StatusCode, 10))
		case err := <-res.Error:
			errs = append(errs, err)
		}
	}
	return errors.Join(errs...)
}
```

```console runnable
$ docker run -d --name long busybox sleep 1d >/dev/null; (sleep 2; docker rm -f long >/dev/null) & docker wait long; echo "wait: $?"
137
wait: 0
```

A container removed with `rm -f` while waited for: `docker wait` printed 137, the SIGKILL of the removal.

The docs' example: "In another terminal, stop the first container. The `docker wait` command above returns the exit code" and "it now exits, returning `0`" (from the docs):

```console runnable
$ docker run -dit --name=my_container ubuntu bash >/dev/null 2>&1; (sleep 1; docker stop my_container >/dev/null) & s=$(date +%s); docker wait my_container; echo "waited $(($(date +%s)-s))s"
137
waited 11s
```

It returned **137**, after 11 seconds, not 0. `bash`, as PID 1 of the container, ignored `docker stop`'s SIGTERM; ten seconds later came SIGKILL. The docs' `0` would need a program that exits cleanly on SIGTERM.

## Out of memory

"If your containers attempt to use more memory than the system has available, you may experience an Out of Memory (OOM) exception, and a container, or the Docker daemon, might be stopped by the kernel OOM killer" (from the docs). With a memory limit, the limit is what "available" means:

```console runnable
$ docker run --name oom1 -m 32m --memory-swap 32m busybox tail /dev/zero; echo "exit $?"
exit 137
```

```console runnable
$ docker inspect -f 'exit={{.State.ExitCode}} oom={{.State.OOMKilled}} error={{.State.Error}}' oom1
exit=137 oom=true error=
```

`tail /dev/zero` reads a stream with no newline and keeps it all in memory. At 32 MB the kernel killed it: 137, `OOMKilled` true, and no `Error`, because the start went fine (*Memory, CPU, and PID limits*).

### When it isn't PID 1

```console runnable
$ docker run -d --name oom2 -m 32m --memory-swap 32m busybox sh -c 'tail /dev/zero; echo "tail ended: $?"; sleep 1d' >/dev/null; sleep 3; docker ps --filter name=oom2 --format '{{.Names}} {{.Status}}'; docker inspect -f 'running={{.State.Running}} oom={{.State.OOMKilled}} exit={{.State.ExitCode}}' oom2; docker logs oom2
oom2 Up 3 seconds
running=true oom=true exit=0
tail ended: 137
Killed
```

`oom2` runs `sh`, which runs `tail`. The kernel killed `tail`, the process that used the memory; `sh` printed `Killed` and `tail ended: 137`, and went on to `sleep`. The container is `Up`, its exit code 0, and `OOMKilled` is **true**. The daemon sets it on any OOM event from the container, whichever process was killed (from the source, `daemon/monitor.go`):

```go
	switch e {
	case libcontainerdtypes.EventOOM:
		// StateOOM is Linux specific and should never be hit on Windows
		if isWindows {
			return errors.New("received StateOOM from libcontainerd on Windows. This should never happen")
		}

		c.Lock()
		defer c.Unlock()
		c.State.OOMKilled = true
		daemon.updateHealthMonitor(c)
		if err := c.CheckpointTo(context.TODO(), daemon.containersReplica); err != nil {
			return err
		}

		daemon.LogContainerEvent(c, events.ActionOOM)
		return nil
```

```console runnable
$ c=$(docker inspect -f '{{.Created}}' oom2); docker events --since "$c" --until 0s --filter container=oom2 --format '{{.Action}}'
create
start
oom
```

The `oom` event. The kernel counts the kills in the container's cgroup:

```console runnable
$ docker exec oom2 cat /sys/fs/cgroup/memory.events
low 0
high 0
max 35
oom 1
oom_kill 1
oom_group_kill 0
```

| Line | Meaning |
|---|---|
| `max 35` | 35 times the memory use reached the limit |
| `oom 1` | once, the kernel couldn't reclaim enough memory |
| `oom_kill 1` | one process killed |
| `oom_group_kill 0` | the cgroup wasn't killed as a whole |

A running container with `OOMKilled` true lost a process to memory and lives on, maybe without the part that did the work.

```console runnable
$ docker stop -t 1 oom2 >/dev/null; docker inspect -f 'exit={{.State.ExitCode}} oom={{.State.OOMKilled}}' oom2; docker start oom2 >/dev/null; sleep 3; docker inspect -f 'running={{.State.Running}} oom={{.State.OOMKilled}}' oom2
exit=137 oom=true
running=true oom=true
```

`docker stop -t 1`: `sh` ignored SIGTERM, SIGKILL came one second later, 137, and `OOMKilled` was still **true**, from `tail`, long before. 137 with `OOMKilled` doesn't prove that the OOM killer stopped the container: check the events' order. The start resets it (from the source, `daemon/container/state.go`):

```go
// setRunning sets the state of the container to "running".
func (s *State) setRunning(ctr libcontainerdtypes.Container, tsk libcontainerdtypes.Task, start *time.Time) {
	s.ErrorMsg = ""
	s.Paused = false
	s.Running = true
	s.Restarting = false
	if start != nil {
		s.Paused = false
	}
	s.ExitCode = 0
	s.ctr = ctr
	s.task = tsk
	if tsk != nil {
		s.Pid = int(tsk.Pid())
	} else {
		s.Pid = 0
	}
	s.OOMKilled = false
	if start != nil {
		s.StartedAt = start.UTC()
	}
}
```

`s.OOMKilled = false` when the container runs again. It was true again after three seconds because the new `tail /dev/zero` hit the limit again.

## Restart loops

```console runnable
$ docker run -d --name flappy --restart on-failure:4 busybox sh -c 'echo "start $(date +%T)"; echo "config missing" >&2; exit 1' >/dev/null; sleep 6; docker ps -a --filter name=flappy --format '{{.Names}} {{.Status}}'; docker inspect -f 'restarts={{.RestartCount}} exit={{.State.ExitCode}}' flappy
flappy Exited (1) 4 seconds ago
restarts=4 exit=1
```

`--restart on-failure:4`: the container failed, and Docker started it again four times, then gave up: `Exited (1)`, `RestartCount` 4.

```console runnable
$ docker logs flappy 2>&1 | wc -l; docker logs -n 4 flappy
10
start 01:01:47
config missing
config missing
start 01:01:48
```

The logs keep every attempt: five runs, two lines each. `-n 4` shows the last ones. The order of `config missing` and `start …` between two runs comes from two streams written at the same moment.

```console runnable
$ c=$(docker inspect -f '{{.Created}}' flappy); docker events --since "$c" --until 0s --filter container=flappy --filter event=start --filter event=die --format '{{.TimeNano}} {{.Action}}' | awk '{ if ($2=="start" && d) printf "start after %4.0f ms\n", ($1-d)/1e6; else if ($2=="start") print "start"; if ($2=="die") { d=$1; print "die" } }'
start
die
start after   82 ms
die
start after  239 ms
die
start after  423 ms
die
start after  814 ms
die
```

Docker waited longer before each new start: about 100, 200, 400 and 800 ms, measured here from each `die` event to the next `start` (from the source, `daemon/internal/restartmanager/restartmanager.go`):

```go
const (
	backoffMultiplier = 2
	defaultTimeout    = 100 * time.Millisecond
	maxRestartTimeout = 1 * time.Minute
)
```

```go
// ShouldRestart returns whether the container should be restarted.
func (rm *RestartManager) ShouldRestart(exitCode uint32, hasBeenManuallyStopped bool, executionDuration time.Duration) (bool, chan error, error) {
	if rm.policy.IsNone() {
		return false, nil, nil
	}
	rm.Lock()
	unlockOnExit := true
	defer func() {
		if unlockOnExit {
			rm.Unlock()
		}
	}()

	if rm.canceled {
		return false, nil, ErrRestartCanceled
	}

	if rm.active {
		return false, nil, errors.New("invalid call on an active restart manager")
	}
	// if the container ran for more than 10s, regardless of status and policy reset
	// the timeout back to the default.
	if executionDuration.Seconds() >= 10 {
		rm.timeout = 0
	}
	switch {
	case rm.timeout == 0:
		rm.timeout = defaultTimeout
	case rm.timeout < maxRestartTimeout:
		rm.timeout *= backoffMultiplier
	}
	if rm.timeout > maxRestartTimeout {
		rm.timeout = maxRestartTimeout
	}
```

The wait starts at 100 ms, doubles each time up to one minute, and goes back to 100 ms when the container ran for 10 seconds or more (*Restart policies*).

```console runnable
$ docker run -d --name loop --restart always busybox sh -c 'echo failing; exit 1' >/dev/null; sleep 8; for i in 1 2 3 4 5; do docker ps -a --filter name=loop --format '{{.Status}}'; sleep 0.5; done
Restarting (1) 1 second ago
Restarting (1) 1 second ago
Restarting (1) 2 seconds ago
Restarting (1) 2 seconds ago
Restarting (1) 3 seconds ago
```

With `--restart always`, a container that always fails shows `Restarting (1) N seconds ago` while Docker waits: `(1)` is the last exit code.

```console runnable
$ docker exec loop true; echo "exec $?"
Error response from daemon: Container 76e113e01a24dac7b4f5aa5696ee45253b109a78671c6397a76e058ee6b80c93 is restarting, wait until the container is running
exec 1
```

`docker exec` refuses a restarting container. Its state:

```console runnable
$ docker inspect -f 'restarting={{.State.Restarting}} running={{.State.Running}} restarts={{.RestartCount}}' loop
restarting=true running=true restarts=7
```

`Restarting` **and** `Running` are both true during the wait, and 7 restarts in 8 seconds.

```console runnable
$ docker update --restart no loop; sleep 5; docker ps -a --filter name=loop --format '{{.Names}} {{.Status}}'
loop
loop Exited (1) 2 seconds ago
```

`docker update --restart no` stopped the loop and kept the container, its logs and its state to investigate.

```console runnable
$ docker run -d --name loop2 --restart always busybox sh -c 'exit 1' >/dev/null; sleep 3; docker stop loop2; docker ps -a --filter name=loop2 --format '{{.Names}} {{.Status}}'; docker inspect -f 'policy={{.HostConfig.RestartPolicy.Name}}' loop2
loop2
loop2 Exited (1) 1 second ago
policy=always
```

`docker stop` stops a restarting container too, and the policy stays `always`: it applies again when the daemon starts.

## Inside an image that fails

An image whose script needs a file nobody mounted:

```console runnable
$ cat /home/learner/lab/app/Dockerfile /home/learner/lab/app/start.sh
FROM busybox
COPY start.sh /app/start.sh
ENTRYPOINT ["/app/start.sh"]
CMD ["--port", "8080"]
#!/bin/sh
echo "starting on port $2"
date > /tmp/started
cat /app/config.yml || exit 1
exec httpd -f -p "$2"
```

```console runnable
$ docker run -d --name app app:1; sleep 1; docker ps -a --filter name=app --format '{{.Names}} {{.Status}}'; docker logs app
3734ab53cf2f697692627ffdb903d6aa84ec83417c7f649ee6d82bdbb635313e
app Exited (1) 1 second ago
starting on port 8080
cat: can't open '/app/config.yml': No such file or directory
```

The logs say it: `cat: can't open '/app/config.yml'`. Without such a clear line, look inside. `docker exec` needs a running container:

```console runnable
$ docker exec app sh; echo "exec $?"
Error response from daemon: container 3734ab53cf2f697692627ffdb903d6aa84ec83417c7f649ee6d82bdbb635313e is not running
exec 1
```

A stopped container still has its files: `docker diff`, `docker cp` and `docker export` work on it (*Exec, cp, and debug sidecars*):

```console runnable
$ docker diff app
C /tmp
A /tmp/started
```

```console runnable
$ docker cp app:/tmp/started - | tar -xO; docker cp app:/app/start.sh /home/learner/lab/app/from-container.sh && head -2 /home/learner/lab/app/from-container.sh
Mon Oct  5 01:02:22 UTC 2026
#!/bin/sh
echo "starting on port $2"
```

```console runnable
$ docker export app | tar -t | grep -E '^(app|tmp)/'
app/
app/start.sh
tmp/
tmp/started
```

`/tmp/started`, written by the script before it failed, is in the container's writable layer. `docker cp NAME:PATH -` writes a tar archive to stdout; `tar -xO` prints the file in it. `docker export` is the whole filesystem as a tar.

`docker commit` turns the stopped container into an image, to start a shell in it with those files:

```console runnable
$ docker commit app app-debug:1 >/dev/null; docker run --rm --entrypoint sh app-debug:1 -c 'cat /tmp/started; ls -l /app'
Mon Oct  5 01:02:40 UTC 2026
total 4
-rwxr-xr-x    1 root     root           109 Oct  5 01:02 start.sh
```

```console runnable
$ docker inspect -f '{{json .Config.Entrypoint}} {{json .Config.Cmd}}' app-debug:1
["/app/start.sh"] ["--port","8080"]
```

The new image keeps the entrypoint and the command, so `--entrypoint sh` is still needed to get a shell.

### --entrypoint and the command

```console runnable
$ docker create --name probe1 --entrypoint sh app:1 >/dev/null; docker create --name probe2 app:1 >/dev/null; docker inspect -f '{{.Name}} path={{.Path}} args={{json .Args}}' probe1 probe2
/probe1 path=sh args=[]
/probe2 path=/app/start.sh args=["--port","8080"]
```

`--entrypoint sh` replaced `/app/start.sh` **and** dropped the image's `CMD`: `args=[]`. The image's `CMD` is only used with the image's entrypoint (*Override the command and entrypoint*). Interactively that's `docker run --rm -it --entrypoint sh app:1`; here the commands come through stdin with `-i`:

```console runnable
$ printf 'ls /app\nsh -x /app/start.sh --port 8080\necho "exit $?"\n' | docker run --rm -i --entrypoint sh app:1
start.sh
starting on port 8080
+ echo 'starting on port 8080'
+ date
+ cat /app/config.yml
cat: can't open '/app/config.yml': No such file or directory
+ exit 1
exit 1
```

`sh -x` ran the script with each line printed before it runs, on stderr: the trace stops at `cat /app/config.yml` and `exit 1`. The fix is the missing file:

```console runnable
$ printf 'port: 8080\n' > /home/learner/lab/app/config.yml; docker run -d --name fixed -v /home/learner/lab/app/config.yml:/app/config.yml:ro app:1 >/dev/null; sleep 1; docker ps --filter name=fixed --format '{{.Names}} {{.Status}}'; docker logs fixed
fixed Up 1 second
starting on port 8080
port: 8080
```

## Scripts that can't be executed

```console runnable
$ od -c /home/learner/lab/app/crlf.sh | head -2
0000000   #   !   /   b   i   n   /   s   h  \r  \n   e   c   h   o
0000020   h   e   l   l   o  \r  \n
```

`od -c` shows `\r \n` at the end of each line: the script was saved with Windows line endings. Its first line asks for the interpreter `/bin/sh\r`.

```console runnable
$ docker run --rm scripts:1 /app/crlf.sh; echo "exit $?"
exec /app/crlf.sh: no such file or directory
exit 255
```

The container **started**, and the kernel couldn't find `/bin/sh\r`: `exec /app/crlf.sh: no such file or directory`. The file named in the message exists; the missing file is its interpreter. The code is **255**, not 127: the start succeeded, so neither the CLI nor the daemon mapped anything, and 255 is the exit code of the failed exec inside the container.

```console runnable
$ docker run --rm scripts:1 /app/noshebang.sh; echo "exit $?"
exec /app/noshebang.sh: exec format error
exit 255
```

A script without a `#!` line: `exec format error`, 255. The kernel doesn't know how to run the file.

```console runnable
$ docker run --rm scripts:1 sh /app/noshebang.sh; echo "exit $?"; docker run --rm scripts:1 sh -c "sed 's/\\r$//' /app/crlf.sh | sh"
no shebang
exit 0
hello
```

`sh noshebang.sh` names the interpreter, so the script runs. `sed 's/\r$//'` removes the `\r`s; in a Dockerfile, fix the file before `COPY`, or with `RUN sed -i 's/\r$//' FILE`.

### An image for another CPU

`exec format error` is also what a binary for another CPU gives on a machine that can't run it:

```console runnable
$ docker run --rm --platform linux/amd64 busybox echo hi; echo "exit $?"
Unable to find image 'busybox:latest' locally
latest: Pulling from library/busybox
37bb94b0940b: Pulling fs layer
46500c34ad0c: Download complete
37bb94b0940b: Download complete
37bb94b0940b: Pull complete
Digest: sha256:fd7dc98638c8e305f4dc34e979f1c0fdfdcaeb0fbf8fcff77ae834b6da3d7e6e
Status: Image is up to date for busybox:latest
hi
exit 0
```

```console runnable
$ docker run --rm --platform linux/amd64 busybox uname -m; docker run --rm busybox uname -m
Unable to find image 'busybox:latest' locally
latest: Pulling from library/busybox
37bb94b0940b: Pulling fs layer
Digest: sha256:fd7dc98638c8e305f4dc34e979f1c0fdfdcaeb0fbf8fcff77ae834b6da3d7e6e
Status: Image is up to date for busybox:latest
x86_64
aarch64
```

Here the amd64 `busybox` ran: `uname -m` printed `x86_64` from it and `aarch64` from the native one. This machine emulates amd64; a server without emulation fails the same command with `exec format error` (*Emulation and cross-compilation*). The amd64 variant took disk space next to the native one:

```console runnable
$ docker image ls --tree busybox
IMAGE                   ID             DISK USAGE   CONTENT SIZE   EXTRA
busybox:latest          fd7dc98638c8         13MB         4.15MB
├─ linux/amd64          f97baa533a26       6.81MB         2.23MB
├─ linux/arm/v5         993e2f3c4b45           0B             0B
├─ linux/arm/v6         75806fa44269           0B             0B
├─ linux/arm/v7         cf58051e4f96           0B             0B
├─ linux/arm64/v8       365a051f12e0       6.22MB         1.92MB
├─ linux/386            79b6957454b0           0B             0B
├─ linux/ppc64le        43b262ccc9bc           0B             0B
├─ linux/riscv64        a1a71fa40b94           0B             0B
└─ linux/s390x          2f72105a3224           0B             0B
```

```console runnable
$ docker image rm --platform linux/amd64 busybox; docker image ls --tree busybox
Error response from daemon: Content will be removed from all images referencing this variant. Use —-force to force delete.
IMAGE                   ID             DISK USAGE   CONTENT SIZE   EXTRA
busybox:latest          fd7dc98638c8         13MB         4.15MB
├─ linux/amd64          f97baa533a26       6.81MB         2.23MB
├─ linux/arm/v5         993e2f3c4b45           0B             0B
├─ linux/arm/v6         75806fa44269           0B             0B
├─ linux/arm/v7         cf58051e4f96           0B             0B
├─ linux/arm64/v8       365a051f12e0       6.22MB         1.92MB
├─ linux/386            79b6957454b0           0B             0B
├─ linux/ppc64le        43b262ccc9bc           0B             0B
├─ linux/riscv64        a1a71fa40b94           0B             0B
└─ linux/s390x          2f72105a3224           0B             0B
```

```console runnable
$ docker image rm --platform linux/amd64 --force busybox; docker image ls --tree busybox | head -4
Deleted: sha256:f97baa533a26513c453a362be331a43eb60214302f449c16571b23cea141dce4
IMAGE                   ID             DISK USAGE   CONTENT SIZE   EXTRA
busybox:latest          fd7dc98638c8       6.23MB         1.92MB
├─ linux/amd64          f97baa533a26           0B             0B
├─ linux/arm/v5         993e2f3c4b45           0B             0B
```

`docker image rm --platform` refused at first, because other images could reference the variant (and printed `—-force` with a dash that isn't a hyphen); `--force` removed it, and the tree shows `0B` for `linux/amd64` again.

## The usual suspects

### It exits at once with code 0

```console runnable
$ docker run -d --name quiet busybox sh >/dev/null; docker run -d -i --name kept busybox sh >/dev/null; sleep 1; docker ps -a --filter name=quiet --filter name=kept --format '{{.Names}} {{.Status}}'
kept Up 1 second
quiet Exited (0) 1 second ago
```

`busybox`'s command is `sh`. With `-d` and no `-i`, its stdin is empty: `sh` read the end of input and exited with 0. `-i` keeps stdin open, and `sh` waits on it.

```console runnable
$ docker run -d --name ngx nginx:alpine nginx >/dev/null; sleep 2; docker ps -a --filter name=ngx --format '{{.Names}} {{.Status}}'; docker logs ngx 2>&1 | tail -3; docker inspect -f '{{json .Config.Cmd}}' nginx:alpine
Unable to find image 'nginx:alpine' locally
alpine: Pulling from library/nginx
1efec2485f45: Pulling fs layer
a9986cd6f37d: Pulling fs layer
d766d06974fa: Pulling fs layer
858f76146c12: Pulling fs layer
ccea4a153c59: Pulling fs layer
766d3311d5df: Pulling fs layer
bc862a9910f5: Pulling fs layer
943c389642fa: Pulling fs layer
6c2852a60c45: Download complete
a9986cd6f37d: Download complete
dffc70821449: Download complete
a9986cd6f37d: Pull complete
d766d06974fa: Download complete
858f76146c12: Download complete
858f76146c12: Pull complete
ccea4a153c59: Download complete
766d3311d5df: Download complete
ccea4a153c59: Pull complete
766d3311d5df: Pull complete
943c389642fa: Download complete
bc862a9910f5: Download complete
d766d06974fa: Pull complete
943c389642fa: Pull complete
bc862a9910f5: Pull complete
1efec2485f45: Download complete
1efec2485f45: Pull complete
Digest: sha256:df221db836e1754089190208cee7eeda94f233197056426eda74a43ab1abeac2
Status: Downloaded newer image for nginx:alpine
ngx Exited (0) 2 seconds ago
2026/10/05 01:02:59 [notice] 1#1: built by gcc 15.2.0 (Alpine 15.2.0)
2026/10/05 01:02:59 [notice] 1#1: OS: Linux 6.12.76-linuxkit
2026/10/05 01:02:59 [notice] 1#1: getrlimit(RLIMIT_NOFILE): 1048576:1048576
["nginx","-g","daemon off;"]
```

`nginx` alone starts a master process that goes to the background and exits: the container's main process ended, so the container stopped, with 0. The image's own command, `nginx -g 'daemon off;'`, keeps it in the foreground. A container lives as long as its main process.

### Permission denied on a mounted folder

```console runnable
$ sudo mkdir -p /home/learner/lab/data; ls -ld /home/learner/lab/data; docker run --rm --user 1000 -v /home/learner/lab/data:/data busybox touch /data/x; echo "exit $?"
drwxr-xr-x 2 root root 4096 Oct  5 01:02 /home/learner/lab/data
touch: /data/x: Permission denied
exit 1
```

`sudo mkdir` makes the folder root's, as Docker does with a missing bind-mount source. User 1000 can't write to a folder owned by root with mode `755`: `Permission denied`, 1.

```console runnable
$ sudo chown 1000 /home/learner/lab/data; docker run --rm --user 1000 -v /home/learner/lab/data:/data busybox touch /data/x; echo "exit $?"; ls -ln /home/learner/lab/data
exit 0
total 0
-rw-r--r-- 1 1000 0 0 Oct  5 01:02 x
```

`sudo chown 1000` on the host folder fixed it; `x` belongs to UID 1000. The user's name doesn't matter, only the number (*Bind mounts*).

### A required variable is missing

```console runnable
$ docker run -d --name broken -e POSTGRES_USER=app postgres:16-alpine >/dev/null 2>&1; sleep 3; docker ps -a --filter name=broken --format '{{.Names}} {{.Status}}'; docker logs broken
broken Exited (1) 3 seconds ago
Error: Database is uninitialized and superuser password is not specified.
       You must specify POSTGRES_PASSWORD to a non-empty value for the
       superuser. For example, "-e POSTGRES_PASSWORD=password" on "docker run".

       You may also use "POSTGRES_HOST_AUTH_METHOD=trust" to allow all
       connections without a password. This is *not* recommended.

       See PostgreSQL documentation about "trust":
       https://www.postgresql.org/docs/current/auth-trust.html
```

The `postgres` image refuses to start without a password, and says so in the logs.

| Symptom | What to check |
|---|---|
| `Created`, 125 | a taken port, a bad mount, a refused option: `.State.Error` |
| `Created`, 126 or 127 | the command: spelling, path, execute permission |
| `Exited (0)` at once | the program went to the background, or had no input |
| `Exited (1)` with `permission denied` | the owner and mode of a mounted folder, and the container's user |
| `Exited (255)`, `exec …: no such file or directory` | Windows line endings in a script |
| `Exited (255)`, `exec format error` | a script without `#!`, or a binary for another CPU |
| `Exited (137)` | `OOMKilled`, then the events: OOM, `docker kill`, or a stop timeout |
| `Restarting (N)` | the logs of the attempts; `docker update --restart no` to stop the loop |
| `Up` but not reachable | `docker port`; a container that failed its first start may have lost its port |

## When Docker itself is the problem

### Unable to connect

"Cannot connect to the Docker daemon. Is 'docker daemon' running on this host?" (from the docs). "This error may indicate: The Docker daemon isn't running on your system. … Your Docker client is attempting to connect to a Docker daemon on a different host, and that host is unreachable" (from the docs).

```console runnable
$ DOCKER_HOST=unix:///nonexistent.sock docker ps; echo "exit $?"
failed to connect to the docker API at unix:///nonexistent.sock; check if the path is correct and if the daemon is running: dial unix /nonexistent.sock: connect: no such file or directory
exit 1
```

```console runnable
$ DOCKER_HOST=tcp://127.0.0.1:1 docker version --format '{{.Client.Version}} {{.Server.Version}}'; echo "exit $?"
29.8.1
Cannot connect to the Docker daemon at tcp://127.0.0.1:1. Is the docker daemon running?
exit 1
```

A socket that doesn't exist: `failed to connect to the docker API at unix:///nonexistent.sock; check if the path is correct and if the daemon is running`. A TCP address where nothing listens: `Cannot connect to the Docker daemon at tcp://127.0.0.1:1. Is the docker daemon running?`. Both return 1. `docker version` printed the client's version, `29.8.1`, and an empty server version before the error.

"To see which host your client is connecting to, check the value of the `DOCKER_HOST` variable in your environment" (from the docs):

```console runnable
$ env | grep DOCKER_HOST; echo "grep $?"; docker context ls
grep 1
NAME        DESCRIPTION                               DOCKER ENDPOINT               ERROR
default *   Current DOCKER_HOST based configuration   unix:///var/run/docker.sock
```

No `DOCKER_HOST`, and the `default` context points at `unix:///var/run/docker.sock` (*Contexts and remote engines*). "The operating-system independent way to check whether Docker is running is to ask Docker, using the `docker info` command" (from the docs), or to look for the process:

```console runnable
$ pgrep -l dockerd; docker info >/dev/null && echo running
7 sandbox-dockerd
65 dockerd
running
```

`dockerd` runs, and `docker info` answers. On a systemd host, `sudo systemctl is-active docker` is the docs' other way. When `dockerd` doesn't start, its log says why (*Daemon logs and debugging*), and a conflict between `daemon.json` and the daemon's flags is a common reason (*Configuring the daemon with daemon.json*).

### Kernel compatibility

"Docker can't run correctly if your kernel is older than version 3.10, or if it's missing kernel modules. To check kernel compatibility, you can download and run the `check-config.sh` script" (from the docs). This node's kernel, with the script from Moby's repository:

```console runnable
$ bash ~/cc.sh /proc/config.gz 2>&1 | sed 's/\x1b\[[0-9;]*m//g'
info: reading kernel config from /proc/config.gz ...

Generally Necessary:
- cgroup hierarchy: cgroupv2
  Controllers:
  - cpu: available
  - cpuset: available
  - io: available
  - memory: available
  - pids: available
- CONFIG_NAMESPACES: enabled
- CONFIG_NET_NS: enabled
- CONFIG_PID_NS: enabled
- CONFIG_IPC_NS: enabled
- CONFIG_UTS_NS: enabled
- CONFIG_CGROUPS: enabled
- CONFIG_CGROUP_CPUACCT: enabled
- CONFIG_CGROUP_DEVICE: enabled
- CONFIG_CGROUP_FREEZER: enabled
- CONFIG_CGROUP_SCHED: enabled
- CONFIG_CPUSETS: enabled
- CONFIG_MEMCG: enabled
- CONFIG_KEYS: enabled
- CONFIG_VETH: enabled
- CONFIG_BRIDGE: enabled
- CONFIG_BRIDGE_NETFILTER: enabled
- CONFIG_IP_NF_FILTER: enabled
- CONFIG_IP_NF_MANGLE: enabled
- CONFIG_IP_NF_TARGET_MASQUERADE: enabled
- CONFIG_IP6_NF_FILTER: enabled
- CONFIG_IP6_NF_MANGLE: enabled
- CONFIG_IP6_NF_TARGET_MASQUERADE: enabled
- CONFIG_NETFILTER_XT_MATCH_ADDRTYPE: enabled
- CONFIG_NETFILTER_XT_MATCH_CONNTRACK: enabled
- CONFIG_NETFILTER_XT_MATCH_IPVS: enabled
- CONFIG_NETFILTER_XT_MARK: enabled
- CONFIG_IP_NF_RAW: enabled
- CONFIG_IP_NF_NAT: enabled
- CONFIG_NF_NAT: enabled
- CONFIG_IP6_NF_RAW: enabled
- CONFIG_IP6_NF_NAT: enabled
- CONFIG_NF_NAT: enabled
- CONFIG_POSIX_MQUEUE: enabled
- CONFIG_CGROUP_BPF: enabled

Optional Features:
- CONFIG_USER_NS: enabled
- CONFIG_SECCOMP: enabled
- CONFIG_SECCOMP_FILTER: enabled
- CONFIG_CGROUP_PIDS: enabled
    (cgroup swap accounting is currently enabled)
- CONFIG_BLK_CGROUP: enabled
- CONFIG_BLK_DEV_THROTTLING: enabled
- CONFIG_CGROUP_PERF: enabled
- CONFIG_CGROUP_HUGETLB: enabled
- CONFIG_NET_CLS_CGROUP: enabled
- CONFIG_CGROUP_NET_PRIO: enabled
- CONFIG_CFS_BANDWIDTH: enabled
- CONFIG_FAIR_GROUP_SCHED: enabled
- CONFIG_IP_NF_TARGET_REDIRECT: enabled
- CONFIG_IP_SCTP: enabled
- CONFIG_IP_VS: enabled
- CONFIG_IP_VS_NFCT: enabled
- CONFIG_IP_VS_PROTO_TCP: enabled
- CONFIG_IP_VS_PROTO_UDP: enabled
- CONFIG_IP_VS_RR: enabled
- CONFIG_SECURITY_SELINUX: missing
- CONFIG_SECURITY_APPARMOR: missing
- CONFIG_NFT_CT: enabled
- CONFIG_NFT_FIB_IPV4: enabled
- CONFIG_NFT_FIB_IPV6: enabled
- CONFIG_NFT_FIB: enabled
- CONFIG_NFT_MASQ: enabled
- CONFIG_NFT_NAT: enabled
- CONFIG_NF_TABLES: enabled
- CONFIG_EXT4_FS: enabled
- CONFIG_EXT4_FS_POSIX_ACL: enabled
- CONFIG_EXT4_FS_SECURITY: enabled
- Network Drivers:
  - "bridge":
    - sysctl net.ipv4.ip_forward: enabled
    - sysctl net.ipv6.conf.all.forwarding: disabled
    - sysctl net.ipv6.conf.default.forwarding: disabled
  - "overlay":
    - CONFIG_VXLAN: enabled
    - CONFIG_BRIDGE_VLAN_FILTERING: enabled
      Optional (for encrypted networks):
      - CONFIG_CRYPTO: enabled
      - CONFIG_CRYPTO_AEAD: enabled
      - CONFIG_CRYPTO_GCM: enabled
      - CONFIG_CRYPTO_SEQIV: enabled
      - CONFIG_CRYPTO_GHASH: enabled
      - CONFIG_XFRM: enabled
      - CONFIG_XFRM_USER: enabled
      - CONFIG_XFRM_ALGO: enabled
      - CONFIG_INET_ESP: enabled
      - CONFIG_NETFILTER_XT_MATCH_BPF: enabled
  - "ipvlan":
    - CONFIG_IPVLAN: enabled
  - "macvlan":
    - CONFIG_MACVLAN: enabled
    - CONFIG_DUMMY: enabled
  - "ftp,tftp client in container":
    - CONFIG_NF_NAT_FTP: missing
    - CONFIG_NF_CONNTRACK_FTP: missing
    - CONFIG_NF_NAT_TFTP: missing
    - CONFIG_NF_CONNTRACK_TFTP: missing
- Storage Drivers:
  - "btrfs":
    - CONFIG_BTRFS_FS: enabled
    - CONFIG_BTRFS_FS_POSIX_ACL: missing
  - "overlay":
    - CONFIG_OVERLAY_FS: enabled
  - "zfs":
    - /dev/zfs: missing
    - zfs command: missing
    - zpool command: missing

Limits:
- /proc/sys/kernel/keys/root_maxkeys: 1000000
```

The script reads the kernel's configuration, here `/proc/config.gz`, and checks each option Docker uses: `enabled`, or `missing`.

| Section | Here |
|---|---|
| `Generally Necessary` | cgroup v2 with its controllers, namespaces, veth, bridge, netfilter, NAT: all enabled |
| `Optional Features` | user namespaces, seccomp, swap accounting (`cgroup swap accounting is currently enabled`); SELinux and AppArmor are `missing` |
| `Network Drivers` | `bridge` with `ip_forward` on, `overlay` with the encryption options, `ipvlan`, `macvlan`; FTP and TFTP NAT helpers missing |
| `Storage Drivers` | `overlay` and `btrfs` enabled, `zfs` missing |

"The script only works on Linux" (from the docs).

### Swap limits

"On Ubuntu or Debian hosts, you may see messages similar to the following when working with an image. `WARNING: Your kernel does not support swap limit capabilities. Limitation discarded.`" (from the docs). The docs' fix adds `cgroup_enable=memory swapaccount=1` to the kernel's command line in GRUB and reboots. `docker info` says whether it's needed:

```console runnable
$ docker info --format '{{.ServerVersion}} {{.KernelVersion}} {{.CgroupVersion}} swap={{.SwapLimit}} memory={{.MemoryLimit}} oomkill={{.OomKillDisable}}'; docker info 2>&1 | grep -i warning; echo "grep $?"
29.8.1 6.12.76-linuxkit 2 swap=true memory=true oomkill=false
grep 1
```

`SwapLimit` true, `MemoryLimit` true, and no `WARNING` line in `docker info`: nothing to fix here.

### Unable to remove filesystem

"Some container-based utilities, such as Google cAdvisor, mount Docker system directories, such as `/var/lib/docker/`, into a container" (from the docs), and removing other containers "may fail with an error like the following: `Error: Unable to remove filesystem for …: remove /var/lib/docker/containers/…/shm: Device or resource busy`" (from the docs). The docs' advice is `lsof` on the path in the error, to find the process that holds it. On this kernel:

```console runnable
$ docker run -d --name cadv -v /var/lib/docker:/var/lib/docker:ro busybox sleep 1d >/dev/null; docker run -d --name victim busybox sleep 1d >/dev/null; docker exec cadv sh -c 'ls /var/lib/docker/containers | wc -l'; docker rm -f victim; echo "rm $?"
3
victim
rm 0
```

`cadv` had `/var/lib/docker` mounted and saw the containers' folders; `victim` was removed without an error.

```quiz
id: created-state
question: "`docker run --name api myimage serve` failed with exit code 127. You fix the command and run it again with the same name. What happens?"
options:
  - It starts normally
  - text: "It fails with 125, a name conflict: the failed run left a container named `api` in the Created state"
    correct: true
  - Docker renames the old one
  - The old one restarts
explain: "Remove it with `docker rm api`, or use `--rm` while experimenting: a failed start with `--rm` removes the container."
```

```quiz
id: crlf-255
question: "A container whose command is `/app/start.sh` exits with **255** and logs `exec /app/start.sh: no such file or directory`, though `docker run --entrypoint ls IMAGE -l /app` shows the file. What's the most likely cause?"
options:
  - The file isn't executable
  - text: "The script has Windows line endings, so its interpreter is `/bin/sh\\r`, which doesn't exist"
    correct: true
  - The image is for another CPU
  - The script is in the wrong folder
explain: "A missing command gives 127 and leaves the container Created. Here the container started; the kernel couldn't find the script's interpreter. `od -c` shows the `\\r`."
```

```quiz
id: port-lost
question: "`web` failed to start because port 8080 was taken. You stop the other container and run `docker start web`. It's `Up`, but nothing answers on 8080. Why?"
options:
  - The port needs a few seconds
  - text: "In Docker 29.8.1, the container that failed its first start doesn't publish the port again; `docker port web` is empty. Remove and recreate it"
    correct: true
  - "`docker start` never publishes ports"
  - The other container still holds the port
explain: "`HostConfig.PortBindings` still lists 8080, but `NetworkSettings.Ports` is empty, and restarts don't change it."
```

```quiz
id: exit-zero
question: A container runs `nginx` (without `-g 'daemon off;'`) and exits at once with code 0. Why?
options:
  - nginx crashed
  - text: nginx went to the background, so the main process finished and the container stopped
    correct: true
  - The port was taken
  - The image is broken
explain: A container lives as long as its main process. Servers must stay in the foreground.
```

```command
id: entrypoint-shell-cmd
question: Get an interactive shell, removed on exit, in a new container from `myapp:1.4`, bypassing its entrypoint with `sh`.
accept:
  - docker run --rm -it --entrypoint sh myapp:1.4
  - docker run -it --rm --entrypoint sh myapp:1.4
  - docker run --rm -it --entrypoint=sh myapp:1.4
  - docker run --rm -ti --entrypoint sh myapp:1.4
pattern: '^docker (container )?run ((--rm (-it|-ti)|(-it|-ti) --rm) --entrypoint[ =]sh) myapp:1\.4$'
```

```command
id: stop-loop-cmd
question: Stop the restart loop of the container `worker` without removing it, by changing its restart policy.
accept:
  - docker update --restart no worker
  - docker update --restart=no worker
  - docker container update --restart no worker
pattern: '^docker (container )?update --restart[ =](no|"no"|''no'') worker$'
```

```mistakes
- **Guessing before reading `docker logs` and `.State.Error`.**
- **Reading 137 as "out of memory".** Check `OOMKilled`, and the events' order: a later `docker stop` also gives 137.
- **Reading `OOMKilled: true` as "the container died".** A process other than PID 1 may have been killed, and the container still runs.
- **Forgetting the Created leftovers** of failed runs, then fighting name conflicts.
- **`docker start` after fixing a taken port.** Recreate the container: the started one ran without its port.
- **A typo in a `-v` host path.** Docker creates an empty folder instead of failing; `--mount` fails.
- **Expecting 127 for a script with Windows line endings.** The container starts and exits with 255.
- **Fixing inside a running container.** Fix the image or the configuration and recreate.
```

## Practice

```task
id: broken
title: Fix a database that won't start
goal: |
  The button below starts `broken`, a PostgreSQL container that exits at once. Read its logs, remove it, and start `broken` again, correctly this time, with `POSTGRES_USER=app` and a password of your choice, so that it stays up.
setup: |
  docker rm -f broken >/dev/null 2>&1
  docker run -d --name broken -e POSTGRES_USER=app postgres:16-alpine >/dev/null
  sleep 2
checks:
  - name: broken is running and accepts connections for app
    run: docker inspect -f '{{.State.Status}}' broken; docker exec broken pg_isready -h 127.0.0.1 -U app
    match: 'running\n.*accepting connections'
    within: 20
solution: |
  docker logs broken
  docker rm broken
  docker run -d --name broken -e POSTGRES_USER=app -e POSTGRES_PASSWORD=example postgres:16-alpine
  sleep 5
```

```task
id: port-back
title: Get the port back
goal: |
  The button below starts `holder` on host port **8133** and tries to start `web`, a `busybox` web server, on the same port; `web` is left `Created`. Make `web` serve on port 8133: `curl http://127.0.0.1:8133/` must print `web ok`. Keep the name `web`, the image, the command and the port.
hints:
  - "`docker inspect -f '{{.State.Error}}' web` says why it failed."
  - "After freeing the port, `docker start web` starts it without the port: check `docker port web`."
  - "Remove `web` and run it again, with the command from `docker inspect -f '{{json .Config.Cmd}}' web`."
setup: |
  docker rm -f holder web >/dev/null 2>&1
  docker run -d --name holder -p 8133:80 busybox httpd -f -p 80 >/dev/null
  docker run -d --name web -p 8133:80 busybox sh -c 'mkdir -p /www && echo "web ok" > /www/index.html && exec httpd -f -p 80 -h /www' >/dev/null 2>&1
  true
checks:
  - name: web answers on port 8133
    run: curl -s -m 3 http://127.0.0.1:8133/
    expect: web ok
    within: 10
  - name: web is running, published on 8133
    run: docker port web 80/tcp | head -1
    expect: 0.0.0.0:8133
solution: |
  docker rm -f holder web
  docker run -d --name web -p 8133:80 busybox sh -c 'mkdir -p /www && echo "web ok" > /www/index.html && exec httpd -f -p 80 -h /www'
```

```task
id: crlf-fix
title: A script from Windows
goal: |
  The button below builds `tool:1` from `~/lab/m09/tool`, whose `start.sh` should print `tool ready`. `docker run --rm tool:1` fails. Find out why, fix `start.sh` in that folder, and rebuild `tool:1` so that `docker run --rm tool:1` prints `tool ready` and exits with 0.
hints:
  - "The exit code is 255 and the file exists: look at its bytes with `od -c`."
  - "`sed -i 's/\\r$//' start.sh` removes the carriage returns."
setup: |
  mkdir -p /home/learner/lab/m09/tool && cd /home/learner/lab/m09/tool
  printf '#!/bin/sh\r\necho "tool ready"\r\n' > start.sh
  chmod +x start.sh
  printf 'FROM busybox\nCOPY start.sh /start.sh\nENTRYPOINT ["/start.sh"]\n' > Dockerfile
  docker build -q -t tool:1 . >/dev/null 2>&1
  true
checks:
  - name: start.sh has no carriage returns
    run: tr -cd '\r' < /home/learner/lab/m09/tool/start.sh | wc -c
    expect: '0'
  - name: tool:1 prints tool ready and exits with 0
    run: docker run --rm tool:1; echo "exit $?"
    expect: |-
      tool ready
      exit 0
solution: |
  cd /home/learner/lab/m09/tool
  sed -i 's/\r$//' start.sh
  docker build -t tool:1 .
```

```task
id: oom-suspect
title: Which one ran out of memory?
goal: |
  The button below runs three containers that all end with exit code 137: `job-a`, `job-b` and `job-c`. Only one of them was killed for running out of memory. Write its name into `~/lab/m09/oom.txt`.
hints:
  - "`docker inspect -f '{{.Name}} {{.State.ExitCode}} {{.State.OOMKilled}}' job-a job-b job-c`"
setup: |
  mkdir -p /home/learner/lab/m09
  rm -f /home/learner/lab/m09/oom.txt
  docker rm -f job-a job-b job-c >/dev/null 2>&1
  docker run -d --name job-a busybox sleep 1d >/dev/null; docker kill job-a >/dev/null
  docker run --name job-b -m 32m --memory-swap 32m busybox tail /dev/zero >/dev/null 2>&1
  docker run -d --name job-c busybox sleep 1d >/dev/null; docker stop -t 1 job-c >/dev/null
  true
checks:
  - name: oom.txt names the container the OOM killer stopped
    run: cat /home/learner/lab/m09/oom.txt
    expect: job-b
solution: |
  docker inspect -f '{{.Name}} {{.State.ExitCode}} {{.State.OOMKilled}}' job-a job-b job-c
  echo job-b > /home/learner/lab/m09/oom.txt
```

```task
id: stop-loop
title: Stop a restart loop, keep the evidence
goal: |
  The button below starts `looper`, which fails and restarts forever. Stop the loop **without removing** `looper`, so that it stays stopped with its logs, and write its last exit code into `~/lab/m09/looper.txt`.
hints:
  - "`docker update` changes the restart policy of an existing container."
  - "`docker inspect -f '{{.State.ExitCode}}' looper`"
setup: |
  mkdir -p /home/learner/lab/m09
  rm -f /home/learner/lab/m09/looper.txt
  docker rm -f looper >/dev/null 2>&1
  docker run -d --name looper --restart always busybox sh -c 'echo "cannot reach db"; exit 4' >/dev/null
  true
checks:
  - name: looper's policy is no and it stays exited
    run: docker inspect -f '{{.HostConfig.RestartPolicy.Name}} {{.State.Status}}' looper
    expect: no exited
    within: 15
  - name: looper.txt holds the exit code
    run: cat /home/learner/lab/m09/looper.txt
    expect: '4'
solution: |
  docker update --restart no looper
  sleep 3
  docker inspect -f '{{.State.ExitCode}}' looper > /home/learner/lab/m09/looper.txt
```

```exercise
id: triage
title: A triage script
prompt: |
  Write `triage.sh NAME`, printing one line that classifies a stopped container by its exit code and state:

  - `NAME ok` for exit code 0
  - `NAME oom` when `OOMKilled` is true
  - `NAME killed` for 137 without OOM
  - `NAME not-found` for 127
  - `NAME app-error CODE` for any other code

  The checker prepares one container of each kind.
file: /home/learner/lab/m09/triage.sh
lang: shell
starter: |
  #!/bin/sh
  # usage: triage.sh NAME
before: |
  docker rm -f t-ok t-oom t-killed t-missing t-app >/dev/null 2>&1
  docker run --name t-ok busybox true
  docker run --name t-oom -m 32m --memory-swap 32m busybox tail /dev/zero >/dev/null 2>&1
  docker run -d --name t-killed busybox sleep 1d >/dev/null; docker kill t-killed >/dev/null
  docker run --name t-missing busybox nosuchcommand >/dev/null 2>&1
  docker run --name t-app busybox sh -c 'exit 3'
  true
checks:
  - name: Every container is classified
    run: for n in t-ok t-oom t-killed t-missing t-app; do sh /home/learner/lab/m09/triage.sh $n; done
    expect: |-
      t-ok ok
      t-oom oom
      t-killed killed
      t-missing not-found
      t-app app-error 3
solution: |
  #!/bin/sh
  # usage: triage.sh NAME
  set -- "$1" $(docker inspect -f '{{.State.ExitCode}} {{.State.OOMKilled}}' "$1")
  name=$1 code=$2 oom=$3
  if [ "$oom" = true ]; then echo "$name oom"
  elif [ "$code" = 0 ]; then echo "$name ok"
  elif [ "$code" = 137 ]; then echo "$name killed"
  elif [ "$code" = 127 ]; then echo "$name not-found"
  else echo "$name app-error $code"
  fi
```
