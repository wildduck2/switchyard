---
id: exec-cp-and-namespaces
title: Exec, cp, and debug sidecars
summary: "Look inside a running container without changing its image. Learn exactly what a `docker exec` process inherits and what it doesn't, drive it from a real terminal and from the API, move files with `docker cp` and its real ownership rules, see what `cp` can't reach, and debug an image with no shell from a sidecar that joins its process and network namespaces, or from the host with nsenter."
minutes: 50
objectives:
  - Explain what a `docker exec` process shares with the container and what it gets of its own, including its umask
  - Run commands with `exec`, choosing the user, working directory, environment, streams and privileges, and read every error it gives
  - Detach from and interrupt exec sessions on a terminal, and drive exec through the Engine API
  - Copy files and folders with `docker cp`, predict where they land and who owns them, and stream tar archives both ways
  - Get files out of places `docker cp` can't see, such as `/proc`, tmpfs and mounts made inside the container
  - Debug a container with no shell from a sidecar sharing its PID and network namespaces, and know when `/proc/<pid>/root` is refused
  - Enter a container's namespaces from the host with nsenter and `--pid host`
sources:
  - title: docker container exec
    url: https://docs.docker.com/reference/cli/docker/container/exec/
  - title: docker container cp
    url: https://docs.docker.com/reference/cli/docker/container/cp/
  - title: "docker container run: --pid"
    url: https://docs.docker.com/reference/cli/docker/container/run/#pid
  - title: "Engine API: Exec"
    url: https://docs.docker.com/reference/api/engine/latest/#tag/Exec
  - title: "Engine API: Container archive"
    url: https://docs.docker.com/reference/api/engine/latest/#tag/Container/operation/ContainerArchive
resources:
  - title: "docker container top"
    url: https://docs.docker.com/reference/cli/docker/container/top/
    kind: reference
    note: "A container's processes as the host sees them, with ps options."
  - title: "docker debug"
    url: https://docs.docker.com/reference/cli/docker/debug/
    kind: reference
    note: "Docker Desktop's built-in toolbox shell for slim containers, the packaged version of this lesson's sidecar."
  - title: "Moby docker-v29.8.1: daemon/exec.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/exec.go
    kind: reference
    note: "ContainerExecCreate and ContainerExecStart: the user check, the environment, the process spec copied from the container, exit code 126 and the exec record cleanup."
  - title: "Moby docker-v29.8.1: daemon/exec_linux.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/exec_linux.go
    kind: reference
    note: "execSetPlatformOpt: the user, the umask, --privileged capabilities and AppArmor for an exec."
  - title: "Moby docker-v29.8.1: daemon/archive_unix.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/archive_unix.go
    kind: reference
    note: "The stat, archive and extract functions behind docker cp, and the read-only checks."
  - title: "Moby docker-v29.8.1: daemon/containerfs_linux.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/containerfs_linux.go
    kind: reference
    note: "The private view of a container's filesystem that docker cp works in, and why it doesn't see /proc, tmpfs or mounts made inside."
  - title: "Docker CLI v29.8.1: cli/command/container/cp.go"
    url: https://github.com/docker/cli/blob/v29.8.1/cli/command/container/cp.go
    kind: reference
    note: "How the CLI splits CONTAINER:PATH, which way it copies, progress output and the -a flag."
  - title: "ptrace(2) manual page: ptrace access mode checking"
    url: https://man7.org/linux/man-pages/man2/ptrace.2.html
    kind: reference
    note: "The check the kernel runs before letting one process look into another's /proc/<pid>/root, fd and environ."
  - title: "nsenter(1) manual page"
    url: https://man7.org/linux/man-pages/man1/nsenter.1.html
    kind: reference
    note: "Enter a container's namespaces from the host, the low-level tool behind all of this."
  - title: "netshoot"
    url: https://github.com/nicolaka/netshoot
    kind: tool
    note: "A popular debug image full of network tools, made to be attached with --network container:NAME."
---

Sometimes you have to look inside a running container. Docker gives you two tools for it and one technique:

- **`docker exec`** starts an extra process inside a running container.
- **`docker cp`** copies files and folders between the container and the machine running the CLI.
- **A debug sidecar** is a second container that joins the first one's namespaces and brings its own tools. It works even when the image has no shell at all.

Every output below was captured on Docker 29.8.1 (API 1.56), kernel 6.12, arm64, with BusyBox tools on the host.

## What docker exec starts

Start an nginx container with one variable of its own:

```console runnable
$ docker run -d --name ex-web -e MODE=test nginx:alpine
58df5ba08668ce8a192dedbd70e4cd1bacf9b1ce97511cbc869b88dd9c273398
```

`ps` inside it, run with `docker exec`:

```console runnable
$ docker exec ex-web ps -o pid,ppid,user,args
PID   PPID  USER     COMMAND
    1     0 root     nginx: master process nginx -g daemon off;
   30     1 nginx    nginx: worker process
   31     1 nginx    nginx: worker process
   32     1 nginx    nginx: worker process
   33     1 nginx    nginx: worker process
   34     0 root     ps -o pid,ppid,user,args
```

- PID 1 is the nginx master, the container's main process. PIDs 30 to 33 are its workers.
- PID 34 is `ps` itself. Its parent is **0**: from inside the container, an exec'd process has no parent. It was started from outside, and its real parent isn't in the container's PID namespace.

`docker top` shows the same processes with the host's PIDs. Start one more exec in the background first:

```console runnable
$ docker exec -d ex-web sleep 300
$ docker top ex-web -o pid,ppid,args
PID                 PPID                COMMAND
2904                2879                nginx: master process nginx -g daemon off;
2942                2904                nginx: worker process
2943                2904                nginx: worker process
2944                2904                nginx: worker process
2945                2904                nginx: worker process
2999                2879                sleep 300
```

The nginx master (2904) and `sleep 300` (2999) have the **same parent, 2879**. That parent is the container's shim. It is the shim, not nginx, that starts exec'd processes. Here is the shim of the same container in a later capture (its PIDs changed after a restart):

```console runnable
$ docker top ex-web -o pid,ppid,args | head -2
PID                 PPID                COMMAND
5711                5686                nginx: master process nginx -g daemon off;
$ PP=$(awk '/^PPid/ {print $2}' /proc/$(docker inspect -f '{{.State.Pid}}' ex-web)/status); echo $PP; tr '\0' ' ' < /proc/$PP/cmdline; echo
5686
/usr/bin/containerd-shim-runc-v2 -namespace moby -id 58df5ba08668ce8a192dedbd70e4cd1bacf9b1ce97511cbc869b88dd9c273398 -address /var/run/docker/containerd/containerd.sock
```

`containerd-shim-runc-v2` keeps one container's processes alive: `-namespace moby` is containerd's namespace for Docker, and `-id` is the container ID. Exec'd processes are started through the same shim, which is why `sleep 300` is its child. *Stats, processes, and disk usage* in this module covers `docker top` in full.

While `sleep 300` runs, the container lists it:

```console runnable
$ docker inspect -f '{{json .ExecIDs}}' ex-web
["999f0b759349a68ac98802eae7b038aa07ad3a67b9a467b7d026c396880e02df"]
```

`ExecIDs` holds the IDs of the exec processes that are running now. It is `null` when none are.

### Namespaces, capabilities, filter and cgroup

An exec'd process joins every namespace of the container's main process. Each namespace has an inode number, and `readlink` on `/proc/<pid>/ns/<name>` prints it. Here PID 1 and the exec'd shell (`self`) are compared, one namespace per line:

```console runnable
$ docker exec ex-web sh -c 'for f in pid net mnt uts ipc cgroup; do echo "$f $(readlink /proc/1/ns/$f) $(readlink /proc/self/ns/$f)"; done'
pid pid:[4026533513] pid:[4026533513]
net net:[4026533515] net:[4026533515]
mnt mnt:[4026533510] mnt:[4026533510]
uts uts:[4026533511] uts:[4026533511]
ipc ipc:[4026533512] ipc:[4026533512]
cgroup cgroup:[4026533514] cgroup:[4026533514]
```

All six numbers match. Security settings are the same too:

```console runnable
$ docker exec ex-web sh -c 'grep -E "^(CapEff|Seccomp|NoNewPrivs)" /proc/1/status /proc/self/status; cat /proc/1/cgroup /proc/self/cgroup'
/proc/1/status:CapEff:	00000000a80425fb
/proc/1/status:NoNewPrivs:	0
/proc/1/status:Seccomp:	2
/proc/1/status:Seccomp_filters:	1
/proc/self/status:CapEff:	00000000a80425fb
/proc/self/status:NoNewPrivs:	0
/proc/self/status:Seccomp:	2
/proc/self/status:Seccomp_filters:	1
0::/
0::/
```

- `CapEff: 00000000a80425fb` is Docker's default set of 14 capabilities, for both.
- `Seccomp: 2` with one filter: the exec'd process gets the container's seccomp filter. *Seccomp and security profiles* in [[security]] shows why that matters.
- `0::/` is the cgroup, seen through the container's cgroup namespace. Both are in the container's cgroup, so an exec counts against the container's memory and CPU limits.

The daemon builds the exec's process from the container's own process spec (from the source, `daemon/exec.go`):

```go
	p := &specs.Process{}
	if runtime.GOOS != "windows" {
		// TODO(thaJeztah): also enable on Windows;
		//  This was added in https://github.com/moby/moby/commit/7603c22c7365d7d7150597fe396e0707d6e561da,
		//  which mentions that it failed on Windows "Probably needs to wait for container to be in running state"
		ctr, err := daemon.containerdClient.LoadContainer(ctx, ec.Container.ID)
		if err != nil {
			return err
		}
		md, err := ctr.Info(ctx, containerd.WithoutRefreshedMetadata)
		if err != nil {
			return err
		}

		// Technically, this should be a [specs.Spec], but we're only
		// interested in the Process field.
		spec := struct{ Process *specs.Process }{p}
		if err := json.Unmarshal(md.Spec.GetValue(), &spec); err != nil {
			return err
		}
	}

	// merge/override properties of the container's process with the exec-config.
	p.Args = append([]string{ec.Entrypoint}, ec.Args...)
	p.Env = ec.Env
	p.Cwd = ec.WorkingDir
	p.Terminal = ec.Tty

	consoleSize := options.ConsoleSize
	// If size isn't specified for start, use the one provided for create
	if consoleSize == nil {
		consoleSize = ec.ConsoleSize
	}
	if p.Terminal && consoleSize != nil {
		p.ConsoleSize = &specs.Box{
			Height: consoleSize[0],
			Width:  consoleSize[1],
		}
	}

	if p.Cwd == "" {
		p.Cwd = "/"
	}
```

It reads the container's spec from containerd, keeps its `Process` part (capabilities, rlimits, the seccomp and AppArmor settings, the user), and replaces only the arguments, environment, working directory, terminal and console size.

### The umask trap

One thing the exec does **not** share is the umask, the mask that removes permission bits from new files:

```console runnable
$ docker exec ex-web sh -c 'umask; grep Umask /proc/self/status /proc/1/status'
0000
/proc/self/status:Umask:	0000
/proc/1/status:Umask:	0022
$ docker exec ex-web sh -c 'echo hi > /tmp/from-exec; ls -l /tmp/from-exec'
-rw-rw-rw-    1 root     root             3 Sep 30 16:56 /tmp/from-exec
$ docker exec ex-web sh -c 'umask; mkdir /tmp/d-exec; ls -ld /tmp/d-exec'
0000
drwxrwxrwx    2 root     root          4096 Sep 30 16:59 /tmp/d-exec
```

- nginx (PID 1) runs with umask `0022`. The exec'd shell got `0000`.
- A file written from an exec is `-rw-rw-rw-` (666), writable by every user in the container. A folder is `drwxrwxrwx` (777).

When you pick a user, the daemon copies the umask from the container's spec (from the source, `daemon/exec_linux.go`):

```go
func (daemon *Daemon) execSetPlatformOpt(ctx context.Context, daemonCfg *config.Config, ec *container.ExecConfig, p *specs.Process) error {
	if ec.User != "" {
		var user specs.User
		var err error
		if daemon.UsesSnapshotter() {
			user, err = getUserFromContainerd(ctx, daemon.containerdClient, ec)
		} else {
			user, err = getUser(ec.Container, ec.User)
		}
		if err != nil {
			return err
		}
		// Preserve the umask inherited from the container's process spec.
		user.Umask = p.User.Umask
		p.User = user
	}
```

But the container's spec has no umask to copy. This is the user part of the OCI bundle's `config.json`:

```console runnable
$ sudo jq -c '.process.user' /run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/$(docker inspect -f '{{.Id}}' ex-web)/config.json
{"uid":0,"gid":0,"additionalGids":[0,0,1,2,3,4,6,10,11,20,26,27]}
```

There is no `umask` field to copy. With a user or without one, as root or not, every exec in these captures ran with `0000`:

```console runnable
$ docker exec -u nobody ex-web sh -c 'umask'
0000
$ docker exec -u root ex-app sh -c 'umask'
0000
$ docker exec ex-app sh -c 'umask'
0000
```

When you create files with `docker exec`, set the modes yourself (`umask 022; ...`, or `chmod` afterwards). A config file written as 666 can be changed by any process in the container.

## The command

The command after the container name is run directly, without a shell. The reference puts it this way (from the reference):

> The command must be an executable. A chained or a quoted command doesn't work.

```console runnable
$ docker exec ex-web "echo a && echo b"; echo rc=$?
OCI runtime exec failed: exec failed: unable to start container process: exec: "echo a && echo b": executable file not found in $PATH
rc=127
$ docker exec ex-web sh -c "echo a && echo b"
a
b
```

The quoted string was taken as the name of one program, `echo a && echo b`, which doesn't exist: exit code **127**. With `sh -c`, a shell inside the container reads the string.

Your own shell expands variables **before** Docker sees them:

```console runnable
$ docker exec ex-web echo $HOSTNAME
node1
$ docker exec ex-web echo '$HOSTNAME'
$HOSTNAME
$ docker exec ex-web sh -c 'echo $HOSTNAME'
58df5ba08668
```

1. `$HOSTNAME` unquoted became `node1`, the name of the machine running the CLI.
2. In single quotes, `echo` received the literal text `$HOSTNAME`. `echo` doesn't expand variables; shells do.
3. `sh -c '...'` in the container expanded it there: `58df5ba08668`, the container's hostname (the start of its ID).

### Exit codes and errors

```console runnable
$ docker exec ex-web /etc/nginx/nginx.conf; echo rc=$?
OCI runtime exec failed: exec failed: unable to start container process: exec: "/etc/nginx/nginx.conf": permission denied
rc=126
$ docker exec ex-web sh -c 'exit 42'; echo rc=$?
rc=42
$ docker exec ex-web; echo rc=$?
docker: 'docker exec' requires at least 2 arguments

Usage:  docker exec [OPTIONS] CONTAINER COMMAND [ARG...]

See 'docker exec --help' for more information
rc=1
$ docker exec -e PATH=/nowhere ex-web ls /; echo rc=$?
OCI runtime exec failed: exec failed: unable to start container process: exec: "ls": executable file not found in $PATH
rc=127
$ docker exec ex-nope true; echo rc=$?
Error response from daemon: No such container: ex-nope
rc=1
```

| Exit code | Meaning |
| --- | --- |
| The command's own | The exec'd process ran and exited: `exit 42` gives 42. |
| 126 | The file exists but can't be executed (`permission denied`): `nginx.conf` isn't a program. |
| 127 | Not found. `-e PATH=/nowhere` replaced the container's `PATH`, so even `ls` wasn't found. |
| 1 | The CLI or the daemon refused: too few arguments, or no such container. |

The CLI checks the container before it creates anything (from the source, `cli/command/container/exec.go`):

```go
	// We need to check the tty _before_ we do the ContainerExecCreate, because
	// otherwise if we error out we will leak execIDs on the server (and
	// there's no easy way to clean those up). But also in order to make "not
	// exist" errors take precedence we do a dummy inspect first.
	if _, err := apiClient.ContainerInspect(ctx, containerIDorName, client.ContainerInspectOptions{}); err != nil {
		return err
	}
	if !options.Detach {
		if err := dockerCLI.In().CheckTty(execOptions.AttachStdin, execOptions.TTY); err != nil {
			return err
		}
	}
```

`ContainerInspect` first, so a missing container gives "No such container". Then `CheckTty`, which refuses `-t` with `-i` when stdin isn't a terminal. [Streams](#streams-i-t-and-d) shows that error.

## Environment

The exec'd process gets the container's environment:

```console runnable
$ docker exec ex-web env
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
HOSTNAME=58df5ba08668
MODE=test
NGINX_VERSION=1.31.6
PKG_RELEASE=1
DYNPKG_RELEASE=1
NJS_VERSION=1.0.1
NJS_RELEASE=1
ACME_VERSION=0.4.1
HOME=/root
```

- `PATH` and `HOSTNAME` come first.
- `MODE=test` is from `docker run -e`, and `NGINX_VERSION` to `ACME_VERSION` are the image's `ENV` lines.
- `HOME=/root` is the user's home folder from the container's `/etc/passwd`. A user that isn't listed there gets `HOME=/`, as the next section shows.

`-e` replaces a variable in place or adds one before `HOME`:

```console runnable
$ docker exec -e VAR_A=1 -e MODE=prod ex-web env
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
HOSTNAME=58df5ba08668
MODE=prod
NGINX_VERSION=1.31.6
PKG_RELEASE=1
DYNPKG_RELEASE=1
NJS_VERSION=1.0.1
NJS_RELEASE=1
ACME_VERSION=0.4.1
VAR_A=1
HOME=/root
```

`-e` changes only this exec's environment. The list is built again for every exec from the container's configuration (the source below), where `MODE` is still `test`.

`-e NAME` without `=` takes the value from the CLI's own environment. If the CLI's shell doesn't have it, the variable is removed from the exec:

```console runnable
$ export MODE=fromshell; docker exec -e MODE ex-web printenv MODE
fromshell
$ unset MODE; docker exec -e MODE ex-web printenv MODE; echo rc=$?
rc=1
$ docker exec -e MODE= ex-web sh -c 'echo "MODE=[$MODE]"'
MODE=[]
$ docker exec -e =x ex-web true; echo rc=$?
invalid argument "=x" for "-e, --env" flag: invalid environment variable: =x

Usage:  docker exec [OPTIONS] CONTAINER COMMAND [ARG...]

Run 'docker exec --help' for more information
rc=125
```

1. Set in the shell: the exec got `fromshell`.
2. Unset in the shell: `printenv MODE` failed with 1, because `MODE` was gone, not empty. The container's `MODE=test` was dropped too.
3. `-e MODE=` sets it to the empty string.
4. A name can't be empty: the CLI refuses with exit code 125, before contacting the daemon.

`--env-file` reads a file with one variable per line:

```console runnable
$ cat /home/learner/lab/ex/exec.env
# settings for the exec
LEVEL=debug
QUOTED="kept"

MODE
$ MODE=fromshell docker exec --env-file /home/learner/lab/ex/exec.env ex-web sh -c 'echo "$LEVEL $QUOTED $MODE"'
debug "kept" fromshell
$ docker exec --env-file /home/learner/lab/ex/exec.env -e LEVEL=info ex-web printenv LEVEL
info
```

- Lines starting with `#` and empty lines are skipped.
- Quotes are **kept**: `QUOTED` is `"kept"` with the quote characters.
- A bare name (`MODE`) is read from the CLI's environment, like `-e MODE`.
- `-e` wins over `--env-file`: `LEVEL` is `info`.

`TERM` exists only with a terminal:

```console runnable
$ docker exec -t ex-web printenv TERM
xterm
$ docker exec ex-web printenv TERM; echo rc=$?
rc=1
```

The daemon builds the list when the exec is created (from the source, `daemon/exec.go`):

```go
	linkedEnv, err := daemon.setupLinkedContainers(cntr)
	if err != nil {
		return "", err
	}
	execConfig.Env = container.ReplaceOrAppendEnvValues(cntr.CreateDaemonEnvironment(options.Tty, linkedEnv), options.Env)
	if execConfig.User == "" {
		execConfig.User = cntr.Config.User
	}
	if execConfig.WorkingDir == "" {
		execConfig.WorkingDir = cntr.Config.WorkingDir
	}

```

`CreateDaemonEnvironment` gives the container's environment, plus `TERM=xterm` when `Tty` is set. `ReplaceOrAppendEnvValues` then applies your `-e` values. The user and working directory default to the container's.

### Variables set by the entrypoint

The reference says exec "inherits the environment variables that are set at the time the container is created" (from the reference). A variable a start-up script exports at run time isn't one of them:

```console runnable
$ docker run -d --name ex-ep alpine:3.22 sh -c 'export TOKEN=abc; sleep 1d'
d51319992a44be940edcddfc05b5e35ef495bcf0ad612388f3d49cd1cdaed1c4
$ docker exec ex-ep sh -c 'echo "TOKEN=[$TOKEN]"'
TOKEN=[]
$ docker exec ex-ep sh -c 'tr "\\0" "\\n" < /proc/$(pidof sleep)/environ'
HOSTNAME=d51319992a44
SHLVL=1
HOME=/root
TOKEN=abc
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
PWD=/
```

`TOKEN` is empty for the exec, but `/proc/<pid>/environ` of `sleep` shows `TOKEN=abc`: the running process has it, the container's configuration doesn't. Read `environ` to see what an entrypoint really set.

## User and working directory

`-u` takes a name or number, with an optional group:

```console runnable
$ docker exec -u nobody ex-web id
uid=65534(nobody) gid=65534(nobody) groups=65534(nobody)
$ docker exec -u 1234 ex-web sh -c 'id; echo HOME=$HOME'
uid=1234 gid=0(root) groups=0(root)
HOME=/
$ docker exec -u 1234:5678 ex-web id
uid=1234 gid=5678 groups=5678
$ docker exec -u nginx:nogroup ex-web id
uid=101(nginx) gid=65533(nogroup) groups=65533(nogroup)
$ docker exec -u :101 ex-web id
uid=0(root) gid=101(nginx) groups=101(nginx)
```

| `-u` | Result |
| --- | --- |
| `nobody` | Looked up in the container's `/etc/passwd`: uid and gid 65534. |
| `1234` | A number not in `/etc/passwd`: group 0 (root), and `HOME=/`. |
| `1234:5678` | Both numbers used as given. |
| `nginx:nogroup` | Both names looked up: 101 and 65533. |
| `:101` | An empty user means root (uid 0), with group 101. |

Names that don't exist are refused when the exec is **created**, before anything runs:

```console runnable
$ docker exec -u ghost ex-web id; echo rc=$?
Error response from daemon: unable to find user ghost: no matching entries in passwd file
rc=1
$ docker exec -u nobody:ghosts ex-web id; echo rc=$?
Error response from daemon: unable to find group ghosts: no matching entries in group file
rc=1
```

```go
	if user := options.User; user != "" {
		// Lookup the user inside the container before starting the exec to
		// allow for an early exit.
		//
		// Note that "technically" this check may have some TOCTOU issues,
		// because '/etc/passwd' and '/etc/groups' may be mutated by the
		// container in between creating the exec and starting it.
		//
		// This is very likely a corner-case, but something we can consider
		// changing in future (either allow creating an invalid exec, and
		// checking before starting, or checking both before create and
		// before start).
		if _, err := getUser(cntr, user); err != nil {
			return "", errdefs.InvalidParameter(err)
		}
	}
```

A non-root user keeps the bounding set but loses the capabilities themselves:

```console runnable
$ docker exec -u nobody ex-web sh -c 'grep -E "^Cap(Prm|Eff|Bnd)" /proc/self/status'
CapPrm:	0000000000000000
CapEff:	0000000000000000
CapBnd:	00000000a80425fb
```

`CapPrm` and `CapEff` are 0, and `CapBnd` is still the default 14. That is how Linux treats a process that isn't uid 0. *Capabilities and privileges* in [[security]] explains the sets.

### Defaults from the container

Without `-u` and `-w`, exec uses the container's user and working directory, and keeps its extra groups:

```console runnable
$ docker run -d --name ex-app -u 1000:1000 --group-add 2000 -w /tmp alpine:3.22 sleep 1d
9606e2ef34e1a3875a7db6718c276d661b2d61bafc3563ab0c08b3b4f23607e8
$ docker exec ex-app sh -c 'id; pwd; echo HOME=$HOME'
uid=1000 gid=1000 groups=1000,2000
/tmp
HOME=/
$ docker exec -u 0 ex-app id
uid=0(root) gid=0(root) groups=0(root),1(bin),2(daemon),3(sys),4(adm),6(disk),10(wheel),11(floppy),20(dialout),26(tape),27(video),2000
$ docker exec -u root ex-app sh -c 'grep CapEff /proc/self/status'
CapEff:	00000000a80425fb
```

- The exec ran as 1000:1000 in `/tmp`, with group 2000 from `--group-add`.
- `-u 0` gave root with root's groups from `/etc/group`, **plus** 2000. `--group-add` applies to every exec too.
- As root the exec has the full default set again, even though the container's main process runs as 1000. `-u 0` is how you get root in a container started as a normal user.

`-w` picks the folder; without it, the container's working directory is used (`/` for nginx):

```console runnable
$ docker exec -w /etc/nginx ex-web pwd
/etc/nginx
$ docker exec ex-web pwd
/
$ docker exec -w /nope ex-web pwd; echo rc=$?
OCI runtime exec failed: exec failed: unable to start container process: chdir to cwd ("/nope") set in config.json failed: no such file or directory
rc=127
$ docker exec -w etc ex-web pwd; echo rc=$?
OCI runtime exec failed: exec failed: Cwd must be an absolute path
rc=128
```

A missing folder fails in runc with 127. A relative path is refused with 128. The reference doesn't mention either rule.

### --privileged

`docker exec --privileged` gives the exec'd process every capability:

```console runnable
$ docker exec ex-web grep CapEff /proc/self/status
CapEff:	00000000a80425fb
$ docker exec --privileged ex-web grep CapEff /proc/self/status
CapEff:	000001ffffffffff
$ docker exec ex-web ip link set lo mtu 65536; echo rc=$?
ip: ioctl 0x8922 failed: Operation not permitted
rc=2
$ docker exec --privileged ex-web ip link set lo mtu 65536; echo rc=$?
rc=0
```

`000001ffffffffff` is all 41 capabilities. Setting an interface's MTU needs `CAP_NET_ADMIN`: refused normally (`ioctl 0x8922` is `SIOCSIFMTU`), allowed with `--privileged`.

It is much less than `docker run --privileged`:

```console runnable
$ docker exec ex-web mount -t tmpfs none /mnt; echo rc=$?
mount: permission denied (are you root?)
rc=1
$ docker exec --privileged ex-web sh -c 'mount -t tmpfs none /mnt && grep " /mnt " /proc/mounts'
mount: permission denied (are you root?)
$ docker exec --privileged ex-web sh -c 'ls /dev | wc -l; grep -E "^(Seccomp|NoNewPrivs)" /proc/self/status'
15
NoNewPrivs:	0
Seccomp:	2
Seccomp_filters:	1
```

- `mount` is refused even with every capability. The container's seccomp filter was generated when the container started, for a container without `CAP_SYS_ADMIN`, and that filter refuses `mount`. The exec keeps that filter (`Seccomp: 2`).
- `/dev` still has 15 entries. The host's devices are added only by `docker run --privileged`.

```go
	if ec.Privileged {
		p.Capabilities = &specs.LinuxCapabilities{
			Bounding:  caps.GetAllCapabilities(),
			Permitted: caps.GetAllCapabilities(),
			Effective: caps.GetAllCapabilities(),
		}
	}

	if appArmorSupported() {
		var appArmorProfile string
		if ec.Container.AppArmorProfile != "" {
			appArmorProfile = ec.Container.AppArmorProfile
		} else if ec.Container.HostConfig.Privileged {
			// `docker exec --privileged` does not currently disable AppArmor
			// profiles. Privileged configuration of the container is inherited
			appArmorProfile = unconfinedAppArmorProfile
		} else {
			appArmorProfile = defaultAppArmorProfile
		}

```

On hosts with AppArmor, the exec also keeps the container's AppArmor profile, as the comment says. Only capabilities change.

## Streams: -i, -t and -d

Without `-i`, the exec'd process gets no input:

```console runnable
$ echo hello | docker exec ex-web cat; echo rc=$?
rc=0
$ echo hello | docker exec -i ex-web cat
hello
```

`-t` gives the process a terminal. A terminal turns each line ending into `\r\n`:

```console runnable
$ docker exec -t ex-web echo hi | od -c
0000000   h   i  \r  \n
0000004
```

`-it` needs a terminal on your side; `-d` skips that check:

```console runnable
$ docker exec -it ex-web sh < /dev/null; echo rc=$?
cannot attach stdin to a TTY-enabled container because stdin is not a terminal
rc=1
$ docker exec -dit ex-web sh < /dev/null; echo rc=$?
rc=0
```

The second one left a shell with a terminal running in the background of `ex-web`, with nobody attached.

With `-t`, there is only one stream, so errors arrive on your standard output:

```console runnable
$ docker exec ex-web sh -c 'echo out; echo err >&2' 2>/dev/null
out
$ docker exec -t ex-web sh -c 'echo out; echo err >&2' 2>/dev/null
out
err
```

Without `-t`, `2>/dev/null` hid `err`. With `-t` it didn't. Don't use `-t` in scripts that separate the two.

The CLI decides which streams to attach (from the source, `cli/command/container/exec.go`):

```go
	// If -d is not set, attach to everything by default
	if !execOpts.Detach {
		execOptions.AttachStdout = true
		execOptions.AttachStderr = true
		if execOpts.Interactive {
			execOptions.AttachStdin = true
		}
	}

	if execOpts.DetachKeys != "" {
		execOptions.DetachKeys = execOpts.DetachKeys
	} else {
		execOptions.DetachKeys = configFile.DetachKeys
	}
	if err := validateDetachKeys(execOpts.DetachKeys); err != nil {
		return nil, err
	}
```

Without `-d`, stdout and stderr are always attached, and stdin only with `-i`. The detach keys come from `--detach-keys` or from `config.json`.

### -d, detached

```console runnable
$ docker exec -d ex-web sh -c 'echo hidden; sleep 33'; echo rc=$?
rc=0
$ docker logs ex-web 2>&1 | grep -c hidden
0
$ docker exec -d ex-web no-such-command; echo rc=$?
Error response from daemon: OCI runtime exec failed: exec failed: unable to start container process: exec: "no-such-command": executable file not found in $PATH
rc=1
$ docker exec -d ex-web sh -c 'exit 9'; echo rc=$?
rc=0
```

- A detached exec's output goes nowhere. `docker logs` shows only the main process's output.
- A command that can't start is still reported (exit 1), because starting is part of the request.
- Its exit code isn't: `exit 9` returned 0 to the CLI.

### Killing the CLI

Stopping the CLI doesn't stop the exec'd process:

```console runnable
$ docker exec ex-web sleep 303 & sleep 1; kill $!; wait $! 2>/dev/null; echo cli=$?; docker top ex-web -o pid,args | grep 'sleep 303'
cli=0
4752                sleep 303
```

The CLI was killed after one second, and `sleep 303` kept running. The API handler runs every exec with a context that is never cancelled (from the source, `daemon/server/router/container/exec.go`):

```go
	// Now run the user process in container.
	//
	// TODO: Maybe we should we pass ctx here if we're not detaching?
	err := c.backend.ContainerExecStart(context.Background(), execName, backend.ExecStartConfig{
		Stdin:       stdin,
		Stdout:      stdout,
		Stderr:      stderr,
		ConsoleSize: options.ConsoleSize,
	})
	if err != nil {
		if options.Detach {
			return err
		}
		_, _ = fmt.Fprintf(stdout, "%v\r\n", err)
		log.G(ctx).Errorf("Error running exec %s in container: %v", execName, err)
	}
	return nil
```

The daemon has code that kills an exec when its request is cancelled (shown in [Who sees the detach](#who-sees-the-detach)), but `context.Background()` is never cancelled, so that code never runs. To stop an exec'd process, kill it inside the container (`docker exec ex-web pkill ...`).

## On a real terminal

Keys like Ctrl-C only mean something on a terminal. These captures used a small helper that runs a command on a pseudo-terminal, 24 rows by 100 columns, types keys at set times, and reports how the command ended:

```python
#!/usr/bin/env python3
# ptykeys.py '<command>' <limit> [<seconds>:<key> ...]
# Runs <command> under sh on a 24x100 pseudo-terminal, types each key at
# its time (^X is Ctrl-X, \n is Enter, anything else is typed as text),
# prints everything the command writes, and says what it typed and when
# the command ended.
import fcntl, os, pty, select, signal, struct, sys, termios, time
cmd, limit, keys = sys.argv[1], float(sys.argv[2]), sys.argv[3:]
plan = []
for k in keys:
    t, s = k.split(":", 1)
    plan.append((float(t), s))
pid, fd = pty.fork()
if pid == 0:
    os.execvp("sh", ["sh", "-c", cmd])
fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 24, 100, 0, 0))
start = time.time()
out = sys.stdout.buffer
status = None
def data(s):
    if s.startswith("^") and len(s) == 2:
        return bytes([ord(s[1].upper()) & 0x1f])
    return s.replace("\\n", "\n").encode()
while True:
    now = time.time() - start
    while plan and plan[0][0] <= now:
        t, s = plan.pop(0)
        try:
            os.write(fd, data(s))
        except OSError:
            pass
        out.write(("\n[ptykeys: typed %s at %.1f s]\n" % (s, now)).encode()); out.flush()
    if now > limit:
        os.kill(pid, signal.SIGKILL)
        os.waitpid(pid, 0)
        out.write(("\n[ptykeys: still running at %.0f s, killed]\n" % limit).encode())
        break
    r, _, _ = select.select([fd], [], [], 0.05)
    if r:
        try:
            b = os.read(fd, 65536)
        except OSError:
            b = b""
        if b:
            out.write(b); out.flush()
            continue
    w, st = os.waitpid(pid, os.WNOHANG)
    if w:
        try:
            while True:
                r, _, _ = select.select([fd], [], [], 0.1)
                if not r: break
                b = os.read(fd, 65536)
                if not b: break
                out.write(b)
        except OSError:
            pass
        code = os.waitstatus_to_exitcode(st)
        out.write(("\n[ptykeys: exited %d at %.1f s]\n" % (code, time.time() - start)).encode())
        break
out.flush()
```

It is called as `python3 ~/ptykeys.py '<command>' <limit> <seconds>:<key> ...`. Its `[ptykeys: ...]` lines are the helper's own notes.

### Ctrl-C

```console runnable
$ python3 ~/ptykeys.py 'docker exec ex-web sleep 34' 10 2:^C | tr -d '\r'

[ptykeys: typed ^C at 2.0 s]
^C
[ptykeys: exited 0 at 2.0 s]
$ docker top ex-web -o pid,args | grep 'sleep 34$'
4811                sleep 34
$ python3 ~/ptykeys.py 'docker exec -it ex-web sleep 35' 10 2:^C | tr -d '\r'

[ptykeys: typed ^C at 2.0 s]
^C
[ptykeys: exited 130 at 2.0 s]
$ docker top ex-web -o pid,args | grep -c 'sleep 35$'
0
```

- **Without `-t`**, Ctrl-C stopped the CLI (exit 0) and `sleep 34` kept running in the container.
- **With `-it`**, the key went through the exec's terminal and interrupted `sleep 35` itself. The CLI exited with 130 (128 + signal 2, SIGINT), `sleep`'s exit code.

The exec's terminal gets your terminal's size:

```console runnable
$ python3 ~/ptykeys.py 'docker exec -it ex-web sh -c "stty size; tty"' 10 | tr -d '\r'
24 100
/dev/pts/2

[ptykeys: exited 0 at 0.0 s]
```

`24 100` is the helper's terminal size, sent by the CLI when it created the exec.

### Detaching: Ctrl-P Ctrl-Q

```console runnable
$ python3 ~/ptykeys.py 'docker exec -it ex-web cat' 10 1:'typed line\n' 2:^P 2.3:^Q | tr -d '\r'

[ptykeys: typed typed line\n at 1.0 s]
typed line
typed line

[ptykeys: typed ^P at 2.0 s]

[ptykeys: typed ^Q at 2.4 s]
read escape sequence

[ptykeys: exited 1 at 2.4 s]
$ docker top ex-web -o pid,args | grep -E ' cat$'
4940                cat
```

1. `typed line` appears twice: once echoed by the terminal, once printed by `cat`.
2. Ctrl-P then Ctrl-Q detached. The CLI printed `read escape sequence` and exited with **1**.
3. `cat` is still running in the container, with no one attached. There is no command to attach to an exec again.

`--detach-keys` picks another sequence, and the old one passes through to the program:

```console runnable
$ python3 ~/ptykeys.py 'docker exec -it --detach-keys ctrl-x,x ex-web cat' 10 1:^P 1.3:^Q 2:'still attached\n' 3:^X 3.3:x | tr -d '\r'

[ptykeys: typed ^P at 1.1 s]
^P
[ptykeys: typed ^Q at 1.3 s]

[ptykeys: typed still attached\n at 2.0 s]
still attached
still attached

[ptykeys: typed ^X at 3.0 s]

[ptykeys: typed x at 3.3 s]
read escape sequence

[ptykeys: exited 1 at 3.3 s]
```

Ctrl-P went through to the exec's terminal, which echoed it as `^P`, and the session carried on: `still attached` was echoed and printed by `cat`. Ctrl-X then `x` detached.

The CLI's `config.json` has a `detachKeys` field for a default sequence. Here it is used through `DOCKER_CONFIG`, which points the CLI at another configuration folder:

```console runnable
$ cat /home/learner/lab/ex/cfg/config.json
{
  "detachKeys": "ctrl-x,x"
}
$ python3 ~/ptykeys.py 'DOCKER_CONFIG=/home/learner/lab/ex/cfg docker exec -it ex-web cat' 10 1:^X 1.3:x | tr -d '\r'

[ptykeys: typed ^X at 1.0 s]

[ptykeys: typed x at 1.3 s]
read escape sequence

[ptykeys: exited 1 at 1.3 s]
```

A key sequence is `ctrl-<letter>` or a single character, joined with commas. `~/lab/ex/cfg-bad/config.json` holds `"detachKeys": "ctrl-9"`, which isn't valid:

```console runnable
$ DOCKER_CONFIG=/home/learner/lab/ex/cfg-bad docker exec ex-web echo ran; echo rc=$?
Error response from daemon: Invalid escape keys (ctrl-9) provided
rc=1
```

The CLI doesn't check a value from `config.json` (the source above validates only `execOpts.DetachKeys`, the flag). It sends it, the daemon refuses it, and then **every** exec fails, even one without `-it`.

Flags must come before the container name. After it, they belong to the command:

```console runnable
$ docker exec ex-web true --detach-keys
```

`true` received `--detach-keys` as an argument and ignored it. Before the name, a wrong value is refused by the CLI itself:

```console runnable
$ docker exec --detach-keys ctrl-9 ex-web true; echo rc=$?
invalid detach keys (ctrl-9): Unknown character: 'ctrl-9'
rc=1
```

### Who sees the detach

The events of one detach from the CLI:

```console runnable
$ python3 ~/ptykeys.py 'docker exec -it ex-web cat' 10 1:'typed line\n' 2:^P 2.3:^Q | tr -d '\r'

[ptykeys: typed typed line\n at 1.0 s]
typed line
typed line

[ptykeys: typed ^P at 2.0 s]

[ptykeys: typed ^Q at 2.3 s]
read escape sequence

[ptykeys: exited 1 at 2.3 s]
$ docker events --since $(cat /home/learner/lab/ex/t1) --until $(date +%s) --filter container=ex-web --format '{{.Action}}'
exec_create: cat
exec_start: cat
```

Only `exec_create` and `exec_start`. There is no `exec_detach` and no `exec_die`: the CLI found the keys in your input and closed its connection, and the daemon never saw them.

The daemon also watches for detach keys, when a client sends them through the API. This script starts an exec on a raw API connection, types a line, then sends Ctrl-P Ctrl-Q (bytes `0x10 0x11`):

```python
#!/usr/bin/env python3
# rawdetach.py <exec-id>
# Starts an exec through the API on a hijacked connection, types a line,
# then sends Ctrl-P Ctrl-Q, and prints every byte the daemon sent back.
import socket, sys, time
eid = sys.argv[1]
body = b'{"Detach": false, "Tty": true}'
s = socket.socket(socket.AF_UNIX)
s.connect("/var/run/docker.sock")
s.sendall(b"POST /exec/" + eid.encode() + b"/start HTTP/1.1\r\nHost: docker\r\n"
          b"Content-Type: application/json\r\nConnection: Upgrade\r\nUpgrade: tcp\r\n"
          b"Content-Length: " + str(len(body)).encode() + b"\r\n\r\n" + body)
s.settimeout(1)
def drain():
    out = b""
    try:
        while True:
            b = s.recv(4096)
            if not b:
                out += b"<connection closed>"
                break
            out += b
    except socket.timeout:
        pass
    return out
print(repr(drain()))
s.sendall(b"hello\n")
print(repr(drain()))
s.sendall(b"\x10\x11")
print(repr(drain()))
```

`$S` is the daemon's socket, `/var/run/docker.sock`. Create an exec of `sleep 304` with a terminal and stdin:

```console runnable
$ curl -s --unix-socket $S -H 'Content-Type: application/json' -d '{"Cmd": ["sleep", "304"], "AttachStdin": true, "AttachStdout": true, "Tty": true}' http://localhost/containers/ex-web/exec | tee /home/learner/lab/ex/exec-raw2.json
{"Id":"c090a570b8eec96d84f9a3eebad773e0f9c7e56e78a109e5f3ee459bf543e838"}
```

```bash runnable
RID=$(jq -r .Id /home/learner/lab/ex/exec-raw2.json)
```

```console runnable
$ python3 ~/rawdetach.py $RID
b'HTTP/1.1 101 UPGRADED\r\nContent-Type: application/vnd.docker.raw-stream\r\nConnection: Upgrade\r\nUpgrade: tcp\r\nApi-Version: 1.56\r\nDocker-Experimental: false\r\nOstype: linux\r\nServer: Docker/29.8.1 (linux)\r\n\r\n'
b'hello\r\n'
b'exec attach failed: error on attach stdin: read escape sequence\r\n<connection closed>'
$ docker top ex-web -o pid,args | grep 'sleep 304'
10366               sleep 304
$ curl -s --unix-socket $S http://localhost/exec/$RID/json | jq -c '{Running, ExitCode, Pid}'
{"Running":false,"ExitCode":126,"Pid":10366}
$ docker inspect -f '{{json .ExecIDs}}' ex-web
null
$ grep -c 'exec attach failed' /var/log/dockerd.log; grep 'exec attach failed' /var/log/dockerd.log | tail -1 | cut -c1-200
2
time="2026-09-30T17:00:02.870473969Z" level=error msg="Error running exec c090a570b8eec96d84f9a3eebad773e0f9c7e56e78a109e5f3ee459bf543e838 in container: exec attach failed: error on attach stdin: read
```

1. The daemon answered `101 UPGRADED` with `Content-Type: application/vnd.docker.raw-stream`: from here the connection carries the terminal's bytes both ways, with no frame headers.
2. `hello` came back, echoed by the terminal.
3. The detach keys ended the session with `exec attach failed: error on attach stdin: read escape sequence`, and the daemon logged it as an error.
4. `sleep 304` still runs as PID 10366, but the exec record says `Running: false` and **`ExitCode: 126`**, and `ExecIDs` no longer lists it.

The daemon meant to treat this as a detach (from the source, `daemon/exec.go`):

```go
	select {
	case <-ctx.Done():
		logger := log.G(ctx).WithFields(log.Fields{
			"container": ec.Container.ID,
			"execID":    ec.ID,
		})
		logger.Debug("Sending KILL signal to container process")
		sigCtx, cancelFunc := context.WithTimeout(context.Background(), 30*time.Second)
		defer cancelFunc()
		if err := ec.Process.Kill(sigCtx, signal.SignalMap["KILL"]); err != nil {
			logger.WithError(err).Error("Could not send KILL signal to container process")
		}
		return ctx.Err()
	case err := <-attachErr:
		if err != nil {
			if _, ok := err.(term.EscapeError); !ok {
				return errdefs.System(errors.Wrap(err, "exec attach failed"))
			}
			daemon.LogContainerEventWithAttributes(ec.Container, events.ActionExecDetach, map[string]string{
				"execID": ec.ID,
			})
		}
	}
	return nil
```

`err.(term.EscapeError)` is true only for the bare escape error, but it arrives wrapped in `error on attach stdin: ...`. So the check fails, the daemon returns "exec attach failed", and the cleanup code sets the default exit code:

```go
	defer func() {
		if retErr != nil {
			ec.Lock()
			ec.Container.ExecCommands.Delete(ec.ID)
			ec.Running = false
			if ec.ExitCode == nil {
				// default to `126` (`EACCES`) if we fail to start
				// the exec without setting an exit code.
				exitCode := exitEaccess
				ec.ExitCode = &exitCode
			}
```

The result: after a detach through the API, the exec record reports a failed exit code 126 for a process that is still running. Check the process with `docker top`, not the exec record.

## Container state

```console runnable
$ docker pause ex-web
ex-web
$ docker exec ex-web true; echo rc=$?
Error response from daemon: Container ex-web is paused, unpause the container before exec
rc=1
$ docker unpause ex-web
ex-web
$ docker exec -d ex-web sleep 301
$ docker restart -t 1 ex-web
ex-web
$ docker top ex-web -o pid,args
PID                 COMMAND
5329                nginx: master process nginx -g daemon off;
5367                nginx: worker process
5368                nginx: worker process
5369                nginx: worker process
5370                nginx: worker process
$ docker inspect -f '{{json .ExecIDs}}' ex-web
null
$ docker stop -t 1 ex-web
ex-web
$ docker exec ex-web true; echo rc=$?
Error response from daemon: container 58df5ba08668ce8a192dedbd70e4cd1bacf9b1ce97511cbc869b88dd9c273398 is not running
rc=1
$ docker start ex-web
ex-web
```

- A **paused** container refuses new execs.
- A **restart** kills every exec'd process: only nginx is left, and `ExecIDs` is `null`. The reference says an exec "isn't restarted if the container is restarted" (from the reference).
- A **stopped** container can't run execs. `docker cp` still works on it ([Stopped containers](#stopped-containers-and-volumes)).

## The exec API

`docker exec` makes two API calls: **create**, which registers the command, and **start**, which runs it. Doing them by hand shows what the CLI hides. `$S` is the daemon's socket, and `$ID` is read from the create answer:

```bash runnable
S=/var/run/docker.sock
ID=$(jq -r .Id /home/learner/lab/ex/exec.json)
```

```console runnable
$ curl -s --unix-socket $S -H 'Content-Type: application/json' -d '{"Cmd": ["sh", "-c", "echo to-out; echo to-err >&2; exit 3"], "AttachStdout": true, "AttachStderr": true}' http://localhost/containers/ex-web/exec | tee /home/learner/lab/ex/exec.json
{"Id":"60008de7e24799a3804bd04de7d24c437581ef676de453dc903a158e1cd9a1cb"}
$ curl -s --unix-socket $S http://localhost/exec/$ID/json | jq '{ID, Running, ExitCode, Pid, ProcessConfig, OpenStdin, OpenStdout, OpenStderr, ContainerID}'
{
  "ID": "60008de7e24799a3804bd04de7d24c437581ef676de453dc903a158e1cd9a1cb",
  "Running": false,
  "ExitCode": null,
  "Pid": 0,
  "ProcessConfig": {
    "tty": false,
    "entrypoint": "sh",
    "arguments": [
      "-c",
      "echo to-out; echo to-err >&2; exit 3"
    ],
    "privileged": false
  },
  "OpenStdin": false,
  "OpenStdout": true,
  "OpenStderr": true,
  "ContainerID": "58df5ba08668ce8a192dedbd70e4cd1bacf9b1ce97511cbc869b88dd9c273398"
}
```

After create, nothing runs yet: `Running` false, `ExitCode` null, `Pid` 0. `ProcessConfig` splits the command into `entrypoint` and `arguments`. `OpenStdout` and `OpenStderr` are the streams asked for.

Start it and read the raw bytes:

```console runnable
$ curl -s --unix-socket $S -H 'Content-Type: application/json' -d '{"Detach": false, "Tty": false}' http://localhost/exec/$ID/start | od -c
0000000 001  \0  \0  \0  \0  \0  \0  \a   t   o   -   o   u   t  \n 002
0000020  \0  \0  \0  \0  \0  \0  \a   t   o   -   e   r   r  \n
0000036
$ curl -s --unix-socket $S http://localhost/exec/$ID/json | jq '{Running, ExitCode, Pid}'
{
  "Running": false,
  "ExitCode": 3,
  "Pid": 5540
}
```

Without a terminal, the two streams share one connection, each piece behind an 8-byte header:

| Bytes | Meaning |
| --- | --- |
| `001` | Stream 1, stdout (`002` is stderr) |
| `\0 \0 \0` | Unused |
| `\0 \0 \0 \a` | Length, big-endian: `\a` is 7, the length of `to-out\n` |

After it ends, the record keeps `ExitCode: 3` and the host PID it had.

Starting the same exec again gets HTTP 200 and one stdout frame with the text `exec command 60008de7e247...9a1cb has already run`. Once the connection is taken over for streaming, the daemon can only write errors into the stream (the `Fprintf(stdout, ...)` in the router source above).

With `Tty: true` there are no headers, because a terminal has only one stream:

```console runnable
$ curl -s --unix-socket $S -H 'Content-Type: application/json' -d '{"Cmd": ["sh", "-c", "echo with a tty"], "AttachStdout": true, "Tty": true}' http://localhost/containers/ex-web/exec | jq -r .Id > /home/learner/lab/ex/execid-tty; curl -s --unix-socket $S -H 'Content-Type: application/json' -d '{"Tty": true}' http://localhost/exec/$(cat /home/learner/lab/ex/execid-tty)/start | od -c
0000000   w   i   t   h       a       t   t   y  \r  \n
0000014
```

`Detach: true` returns at once, like `docker exec -d`:

```console runnable
$ curl -s --unix-socket $S -H 'Content-Type: application/json' -d '{"Cmd": ["sleep", "302"]}' http://localhost/containers/ex-web/exec | jq -r .Id > /home/learner/lab/ex/execid-d; curl -s --unix-socket $S -H 'Content-Type: application/json' -d '{"Detach": true}' http://localhost/exec/$(cat /home/learner/lab/ex/execid-d)/start -w 'HTTP %{http_code}\n'; curl -s --unix-socket $S http://localhost/exec/$(cat /home/learner/lab/ex/execid-d)/json | jq -c '{Running, Pid}'
HTTP 200
{"Running":true,"Pid":5593}
```

### API errors

```console runnable
$ curl -s --unix-socket $S -H 'Content-Type: application/json' -d '{"Cmd": ["no-such-command"]}' http://localhost/containers/ex-web/exec | jq -r .Id > /home/learner/lab/ex/execid-bad; curl -s --unix-socket $S -H 'Content-Type: application/json' -d '{"Detach": true}' http://localhost/exec/$(cat /home/learner/lab/ex/execid-bad)/start -w '\nHTTP %{http_code}\n'; curl -s --unix-socket $S http://localhost/exec/$(cat /home/learner/lab/ex/execid-bad)/json | jq -c '{Running, ExitCode, Pid}'
{"message":"OCI runtime exec failed: exec failed: unable to start container process: exec: \"no-such-command\": executable file not found in $PATH"}

HTTP 400
{"Running":false,"ExitCode":127,"Pid":0}
$ curl -s --unix-socket $S -H 'Content-Type: application/json' -d '{"Cmd": []}' http://localhost/containers/ex-web/exec -w '\nHTTP %{http_code}\n'
{"message":"No exec command specified"}

HTTP 400
$ curl -s --unix-socket $S -H 'Content-Type: application/json' -d '{"Cmd": ["id"], "User": "ghost"}' http://localhost/containers/ex-web/exec -w '\nHTTP %{http_code}\n'
{"message":"unable to find user ghost: no matching entries in passwd file"}

HTTP 400
$ curl -s --unix-socket $S -H 'Content-Type: application/json' -d '{"Cmd": ["id"], "DetachKeys": "ctrl-9"}' http://localhost/containers/ex-web/exec -w '\nHTTP %{http_code}\n'
{"message":"Invalid escape keys (ctrl-9) provided"}

HTTP 500
$ curl -s --unix-socket $S -H 'Content-Type: application/json' -d '{"Cmd": ["id"]}' http://localhost/containers/ex-nope/exec -w '\nHTTP %{http_code}\n'
{"message":"No such container: ex-nope"}

HTTP 404
$ curl -s --unix-socket $S http://localhost/exec/0123456789/json -w '\nHTTP %{http_code}\n'
{"message":"No such exec instance: 0123456789"}

HTTP 404
```

| Request | Answer |
| --- | --- |
| A command that can't start | 400 at start; the record keeps `ExitCode: 127` |
| An empty `Cmd` | 400 `No exec command specified` |
| An unknown user | 400 at create |
| Bad `DetachKeys` | **500**: the daemon builds this error without an error type, so the API reports a server error |
| No such container, no such exec | 404 |

### Every create field

```console runnable
$ curl -s --unix-socket $S -H 'Content-Type: application/json' -d '{"Cmd": ["true"], "Env": ["A=1"], "WorkingDir": "/tmp", "User": "nobody", "Privileged": true, "Tty": true, "DetachKeys": "ctrl-a", "ConsoleSize": [24, 80]}' http://localhost/containers/ex-web/exec | jq -r .Id > /home/learner/lab/ex/execid2; curl -s --unix-socket $S http://localhost/exec/$(cat /home/learner/lab/ex/execid2)/json | jq -c '{ProcessConfig, OpenStdin, CanRemove, DetachKeys}'
{"ProcessConfig":{"tty":true,"entrypoint":"true","arguments":[],"privileged":true,"user":"nobody"},"OpenStdin":false,"CanRemove":false,"DetachKeys":"AQ=="}
```

| Create field | CLI flag |
| --- | --- |
| `Cmd` | the command after the container name |
| `Env` | `-e`, `--env-file` |
| `WorkingDir` | `-w` |
| `User` | `-u` |
| `Privileged` | `--privileged` |
| `Tty` | `-t` |
| `AttachStdin`, `AttachStdout`, `AttachStderr` | `-i`, and always both outputs unless `-d` |
| `DetachKeys` | `--detach-keys` or `config.json` |
| `ConsoleSize` | the CLI's terminal size, `[height, width]` |

`DetachKeys` comes back as `AQ==`, base64 for the single byte 1, which is Ctrl-A.

### How long exec records live

A finished exec's record stays readable after it ends, even after the container restarted:

```console runnable
$ docker restart -t 1 ex-web >/dev/null; curl -s --unix-socket $S http://localhost/exec/$ID/json -w '\nHTTP %{http_code}\n'
{"ID":"60008de7e24799a3804bd04de7d24c437581ef676de453dc903a158e1cd9a1cb","Running":false,"ExitCode":3,"ProcessConfig":{"tty":false,"entrypoint":"sh","arguments":["-c","echo to-out; echo to-err >&2; exit 3"],"privileged":false},"OpenStdin":false,"OpenStderr":true,"OpenStdout":true,"CanRemove":false,"ContainerID":"58df5ba08668ce8a192dedbd70e4cd1bacf9b1ce97511cbc869b88dd9c273398","DetachKeys":"","Pid":5540}

HTTP 200
```

A timer in the daemon removes them (from the source, `daemon/exec.go`):

```go
// execCommandGC runs a ticker to clean up the daemon references
// of exec configs that are no longer part of the container.
func (daemon *Daemon) execCommandGC() {
	for range time.Tick(5 * time.Minute) {
		var (
			cleaned          int
			liveExecCommands = daemon.containerExecIds()
		)
		for id, config := range daemon.execCommands.Commands() {
			if config.CanRemove {
				cleaned++
				daemon.execCommands.Delete(id)
			} else {
				if _, exists := liveExecCommands[id]; !exists {
					config.CanRemove = true
				}
			}
		}
		if cleaned > 0 {
			log.G(context.TODO()).Debugf("clean %d unused exec commands", cleaned)
		}
	}
}
```

Every 5 minutes, a record whose process is no longer in its container's list is marked `CanRemove`, and a record already marked is deleted. So a record lives 5 to 10 minutes after its process ends. This script asks for a record every 15 seconds and prints a line each time the answer changes:

```bash
# gcwatch.sh <exec-id>: asks for the exec's record every 15 s and
# prints a line each time the answer changes, until the record is gone.
last=""
for i in $(seq 0 60); do
  now=$(curl -s --unix-socket /var/run/docker.sock http://localhost/exec/$1/json -w ' HTTP %{http_code}' | tr -d '\n' | sed -E 's/.*"CanRemove":(true|false).* (HTTP [0-9]+)$/CanRemove=\1 \2/')
  if [ "$now" != "$last" ]; then echo "$(date -u +%H:%M:%S) $now"; last=$now; fi
  case "$now" in *404*) break ;; esac
  sleep 15
done
```

```bash runnable
EXEC_ID=$(jq -r .Id /home/learner/lab/ex/exec-gc.json)
```

```console runnable
$ curl -s --unix-socket $S -H 'Content-Type: application/json' -d '{"Cmd": ["true"]}' http://localhost/containers/ex-web/exec | tee /home/learner/lab/ex/exec-gc.json
{"Id":"a5ba8f31ccf571f1b460845f46abbc4d6880c5c0a9bed38b7d44321e2028ffe7"}
$ curl -s --unix-socket $S -H 'Content-Type: application/json' -d '{"Detach": true}' http://localhost/exec/$EXEC_ID/start; date -u +%H:%M:%S
17:03:31
$ sh ~/gcwatch.sh $EXEC_ID
17:03:31 CanRemove=false HTTP 200
17:04:46 CanRemove=true HTTP 200
17:09:46 {"message":"No such exec instance: a5ba8f31ccf571f1b460845f46abbc4d6880c5c0a9bed38b7d44321e2028ffe7"} HTTP 404
```

1. The exec ran `true` and ended at once. Until the next tick of the timer, the record stayed with `CanRemove=false`.
2. At 17:04:46 a tick found the exec no longer running in the container and set `CanRemove=true`. The record was still readable.
3. Exactly 5 minutes later, the next tick deleted it: `No such exec instance`, HTTP 404.

This record lived 6 minutes 15 seconds. `docker exec` users never notice, but a tool that creates execs through the API and reads their exit codes later must do it within 5 minutes.

### Exec events

Each exec produces events. The window below starts at a whole second, so it also caught the few commands run just before `exit 5`:

```console runnable
$ docker exec ex-web sh -c 'exit 5'; echo rc=$?
rc=5
$ docker events --since $(cat /home/learner/lab/ex/t0) --until $(date +%s) --filter container=ex-web --format '{{.Action}} {{json .Actor.Attributes}}' | cut -c1-160
top {"image":"nginx:alpine","maintainer":"NGINX Docker Maintainers <docker-maint@nginx.com>","name":"ex-web"}
exec_create: sh -c umask; mkdir /tmp/d-exec; ls -ld /tmp/d-exec {"execID":"960aa03f6600216f19e2ecf606cb57b5ee91914f66c34701febb08937628d98e","image":"nginx:alpi
exec_start: sh -c umask; mkdir /tmp/d-exec; ls -ld /tmp/d-exec {"execID":"960aa03f6600216f19e2ecf606cb57b5ee91914f66c34701febb08937628d98e","image":"nginx:alpin
exec_die {"execID":"960aa03f6600216f19e2ecf606cb57b5ee91914f66c34701febb08937628d98e","exitCode":"0","image":"nginx:alpine","maintainer":"NGINX Docker Maintaine
exec_create: ip link set lo mtu 65536 {"execID":"56e3d3c9955a97a27a60b3c5f0775d6aff9ff5ad84324e4fc9661df44632be7f","image":"nginx:alpine","maintainer":"NGINX Do
exec_start: ip link set lo mtu 65536 {"execID":"56e3d3c9955a97a27a60b3c5f0775d6aff9ff5ad84324e4fc9661df44632be7f","image":"nginx:alpine","maintainer":"NGINX Doc
exec_die {"execID":"56e3d3c9955a97a27a60b3c5f0775d6aff9ff5ad84324e4fc9661df44632be7f","exitCode":"2","image":"nginx:alpine","maintainer":"NGINX Docker Maintaine
exec_create: ip link set lo mtu 65536 {"execID":"540e6195b80c35bfb82f41eddfaaa6d40b47d0899788deef04e99508a6845368","image":"nginx:alpine","maintainer":"NGINX Do
exec_start: ip link set lo mtu 65536 {"execID":"540e6195b80c35bfb82f41eddfaaa6d40b47d0899788deef04e99508a6845368","image":"nginx:alpine","maintainer":"NGINX Doc
exec_die {"execID":"540e6195b80c35bfb82f41eddfaaa6d40b47d0899788deef04e99508a6845368","exitCode":"0","image":"nginx:alpine","maintainer":"NGINX Docker Maintaine
exec_create: sh -c exit 5 {"execID":"0f407c978963316dbcff45bb3a11f28cba11f8101c78f5f9e12259603af2be4d","image":"nginx:alpine","maintainer":"NGINX Docker Maintai
exec_start: sh -c exit 5 {"execID":"0f407c978963316dbcff45bb3a11f28cba11f8101c78f5f9e12259603af2be4d","image":"nginx:alpine","maintainer":"NGINX Docker Maintain
exec_die {"execID":"0f407c978963316dbcff45bb3a11f28cba11f8101c78f5f9e12259603af2be4d","exitCode":"5","image":"nginx:alpine","maintainer":"NGINX Docker Maintaine
```

- The action of `exec_create` and `exec_start` includes the command, after a colon.
- Every exec event carries `execID`. `exec_die` also carries `exitCode`: 2 for the refused MTU change, 5 for `exit 5`.
- `top` is from the `docker top` run earlier.

*The events stream* in this module covers filtering these.

```quiz
id: exec-umask
question: A script runs `docker exec app sh -c 'echo secret > /etc/app/token'` in a container whose main process has umask 0022. What mode does the new file get, according to the captures?
options:
  - text: "`-rw-rw-rw-` (666): the exec'd process runs with umask 0000"
    correct: true
  - "`-rw-r--r--` (644), the container's umask"
  - "`-rw-------` (600), because exec runs as root"
  - The mode of the image's /etc folder
explain: "The exec'd shell printed `umask` 0000 and its file was `-rw-rw-rw-`, while nginx showed `Umask: 0022`. Set `umask 022` or `chmod` in the exec."
```

```quiz
id: exec-env-unset
question: "`MODE=test` was set with `docker run -e`. In a shell where `MODE` is not set, what does `docker exec -e MODE app printenv MODE` do?"
options:
  - text: It prints nothing and exits with 1, because `MODE` is removed from the exec
    correct: true
  - It prints `test`, the container's value
  - It prints an empty line
  - The CLI refuses the flag
explain: "`-e NAME` copies the value from the CLI's environment, and when there is none, the variable is dropped from the exec's environment, including the container's own value."
```

```quiz
id: exec-privileged-mount
question: "`docker exec --privileged web mount -t tmpfs none /mnt` in a container started with default options. What happens?"
options:
  - text: "It is refused: the process gets all 41 capabilities but keeps the container's seccomp filter, which refuses mount"
    correct: true
  - It works, because --privileged gives CAP_SYS_ADMIN
  - It works, and the host's devices appear in /dev too
  - The exec is refused because the container isn't privileged
explain: "The capture printed `CapEff: 000001ffffffffff` for the exec, but `mount: permission denied`. `Seccomp: 2` and 15 entries in /dev stayed the same."
```

```quiz
id: exec-detach-api
question: A client detaches from an exec through the API with Ctrl-P Ctrl-Q. What does the exec record say afterwards?
options:
  - text: "`Running: false` and `ExitCode: 126`, although the process is still running"
    correct: true
  - "`Running: true` and no exit code"
  - The record is deleted immediately
  - "`ExitCode: 0`, because detaching is not an error"
explain: "The escape error arrives wrapped, the daemon treats it as a failure, and the cleanup sets the default 126. `docker top` still listed `sleep 304`."
```

## docker cp: where files land

`docker cp` copies between a container and the machine running the CLI. One side is `CONTAINER:PATH`, the other a local path or `-`. The lab folder:

```console runnable
$ ls -ln site site/css
site:
total 8
drwxr-xr-x 2 1234 1234 4096 Sep 30 16:58 css
lrwxrwxrwx 1 1000 1000   10 Sep 30 16:58 home.html -> index.html
-rw-r----- 1 1234 1234   19 Sep 30 16:58 index.html

site/css:
total 4
-rw-r--r-- 1 1234 1234 21 Sep 30 16:58 app.css
```

`site` belongs to 1234:1234, `index.html` has mode 640, and `home.html` is a symbolic link, the learner's own (1000).

The reference lists the rules for each case. Every one was run:

| Source | Destination | Result |
| --- | --- | --- |
| a file | doesn't exist | saved as a file with that name |
| a file | doesn't exist, ends with `/` | error: `no such directory` |
| a file | an existing file | the file is overwritten |
| a file | an existing folder | copied into it with its own name |
| a folder | doesn't exist | created, with the source's **contents** |
| a folder | an existing file | error: `cannot copy directory` |
| a folder | an existing folder | copied **into** it as a subfolder |
| a folder ending in `/.` | an existing folder | its **contents** copied into it |

Files:

```console runnable
$ docker cp ex-web:/etc/nginx/conf.d/default.conf out/default.conf && ls -l out
total 4
-rw-r--r-- 1 learner learner 1093 Sep 30 16:57 default.conf
$ docker cp ex-web:/etc/nginx/conf.d/default.conf out/newdir/; echo rc=$?
no such directory
rc=1
$ docker cp ex-web:/etc/hostname out/default.conf && cat out/default.conf
58df5ba08668
$ docker cp ex-web:/etc/nginx/conf.d/default.conf out && ls out
default.conf
```

The third copy overwrote `default.conf` with the hostname. There was no warning.

Folders:

```console runnable
$ docker cp ex-web:/etc/nginx/conf.d out/confs && find out/confs
out/confs
out/confs/default.conf
$ docker cp ex-web:/etc/nginx/conf.d out/default.conf; echo rc=$?
cannot copy directory
rc=1
$ docker cp ex-web:/etc/nginx/conf.d out/confs && find out/confs
out/confs
out/confs/default.conf
out/confs/conf.d
out/confs/conf.d/default.conf
$ mkdir out/flat && docker cp ex-web:/etc/nginx/conf.d/. out/flat && find out/flat
out/flat
out/flat/default.conf
$ docker cp ex-web:/etc/nginx/conf.d/ out/slash && find out/slash
out/slash
out/slash/default.conf
```

1. `out/confs` didn't exist: it was created with `default.conf` directly in it.
2. The **same command again** gave a different result: `out/confs` existed, so `conf.d` went into it as a subfolder. Scripts that copy a folder twice get a nested copy the second time.
3. `conf.d/.` into an empty folder copied only the contents. This is the way to get the same result every time.
4. A trailing `/` alone doesn't mean "contents": `conf.d/` to a missing destination behaved like case 1.

Paths inside the container are relative to its `/`, so `etc/hostname` is `/etc/hostname`. A missing source is an error, and so is a missing local parent folder:

```console runnable
$ docker cp ex-web:etc/hostname out/h1 && docker cp ex-web:/etc/hostname out/h2 && cmp out/h1 out/h2 && echo same
same
$ docker cp ex-web:/nope out/; echo rc=$?
Error response from daemon: Could not find the file /nope in container ex-web
rc=1
$ docker cp ex-web:/etc/hostname /home/learner/lab/ex/nodir/h; echo rc=$?
invalid output path: directory "/home/learner/lab/ex/nodir" does not exist
rc=1
```

Into the container, the same rules apply. Before these copies, `/srv` in `ex-web` was prepared with `docker exec`: an empty folder `empty`, a file `note.txt` owned by `nginx` (101), and a link `conf-link` to `/etc/nginx/nginx.conf`.

```console runnable
$ docker cp site ex-web:/srv && docker exec ex-web ls -lnR /srv/site
/srv/site:
total 8
drwxr-xr-x    2 1234     1234          4096 Sep 30 16:58 css
lrwxrwxrwx    1 0        0               10 Sep 30 16:58 home.html -> index.html
-rw-r-----    1 1234     1234            19 Sep 30 16:58 index.html

/srv/site/css:
total 4
-rw-r--r--    1 1234     1234            21 Sep 30 16:58 app.css
$ docker cp site/. ex-web:/srv/empty && docker exec ex-web ls -ln /srv/empty
total 8
drwxr-xr-x    2 1234     1234          4096 Sep 30 16:58 css
lrwxrwxrwx    1 0        0               10 Sep 30 16:58 home.html -> index.html
-rw-r-----    1 1234     1234            19 Sep 30 16:58 index.html
$ docker cp site ex-web:/srv/fresh && docker exec ex-web ls -ln /srv/fresh
total 8
drwxr-xr-x    2 1234     1234          4096 Sep 30 16:58 css
lrwxrwxrwx    1 0        0               10 Sep 30 16:58 home.html -> index.html
-rw-r-----    1 1234     1234            19 Sep 30 16:58 index.html
```

1. `/srv` existed, so `site` went into it as `/srv/site`.
2. `site/.` put the contents into the existing `/srv/empty`.
3. `/srv/fresh` didn't exist, so it was created with the contents.

`home.html` stayed a link, and every file kept its local owner. [Who owns the copy](#who-owns-the-copy) comes back to that. The errors are the same too:

```console runnable
$ docker cp site/index.html ex-web:/srv/missing/dir/; echo rc=$?
time="2026-09-30T16:58:18Z" level=error msg="Can't add file /home/learner/lab/ex/cp/site/index.html to tar: io: read/write on closed pipe"
no such directory
rc=1
$ docker cp site/index.html ex-web:/srv/missing/index.html; echo rc=$?
Error response from daemon: Could not find the file /srv/missing in container ex-web
rc=1
$ docker cp site ex-web:/srv/note.txt; echo rc=$?
cannot copy directory
rc=1
```

`docker cp` never creates parent folders. The `level=error` line comes from the CLI: it was still writing `index.html` into its tar stream when the copy was abandoned and the stream closed. The error that matters is `no such directory`.

The CLI decides the direction from which argument names a container (from the source, `cli/command/container/cp.go`):

```go
	switch direction {
	case fromContainer:
		return copyFromContainer(ctx, dockerCli, copyConfig)
	case toContainer:
		return copyToContainer(ctx, dockerCli, copyConfig)
	case acrossContainers:
		return errors.New("copying between containers is not supported")
	default:
		return errors.New("must specify at least one container source")
	}
```

```console runnable
$ docker cp ex-web:/etc/hostname ex-app:/tmp/; echo rc=$?
copying between containers is not supported
rc=1
$ docker cp out/h1 out/h3; echo rc=$?
must specify at least one container source
rc=1
$ docker cp ex-web:/etc/hostname; echo rc=$?
docker: 'docker cp' requires 2 arguments

Usage:  docker cp [OPTIONS] CONTAINER:SRC_PATH DEST_PATH|-
	docker cp [OPTIONS] SRC_PATH|- CONTAINER:DEST_PATH

Run 'docker cp --help' for more information
rc=1
```

To copy between two containers, copy out to a local folder, then in, or pipe one tar stream into the other ([Tar streams](#tar-streams)).

## Who owns the copy

The reference describes ownership like this (from the reference):

> Ownership is set to the user and primary group at the destination. For example, files copied to a container are created with `UID:GID` of the root user. Files copied to the local machine are created with the `UID:GID` of the user which invoked the `docker cp` command. However, if you specify the `-a` option, `docker cp` sets the ownership to the user and primary group at the source.

Docker 29.8.1 does something different in both directions.

### Into a container

```console runnable
$ docker cp site/index.html ex-web:/usr/share/nginx/html/index.html && docker exec ex-web ls -ln /usr/share/nginx/html/index.html
-rw-r-----    1 1234     1234            19 Sep 30 16:58 /usr/share/nginx/html/index.html
$ docker exec ex-web wget -qO- localhost; echo rc=$?
wget: server returned error: HTTP/1.1 403 Forbidden
rc=1
$ docker exec ex-web chmod 644 /usr/share/nginx/html/index.html && docker exec ex-web wget -qO- localhost
<h1>copied in</h1>
```

- The file kept its **local** owner, 1234:1234, and mode 640. It was not created as root.
- nginx's workers run as user `nginx` (101), which can't read a 640 file owned by someone else: **403 Forbidden**. After `chmod 644` the page works.

`-a` doesn't copy the source's owner either. It sets the **container's configured user**:

```console runnable
$ docker cp -a site/index.html ex-web:/srv/a-index.html && docker exec ex-web ls -ln /srv/a-index.html
-rw-r-----    1 1234     1234            19 Sep 30 16:58 /srv/a-index.html
$ docker cp -a site/index.html ex-app:/tmp/a-index.html && docker exec ex-app ls -ln /tmp/a-index.html
-rw-r-----    1 1000     1000            19 Sep 30 16:58 /tmp/a-index.html
$ docker cp site/index.html ex-app:/tmp/plain-index.html && docker exec ex-app ls -ln /tmp/plain-index.html
-rw-r-----    1 1234     1234            19 Sep 30 16:58 /tmp/plain-index.html
$ docker run -d --name ex-named -u nginx nginx:alpine sleep 1d
d70a80ed5b61d7e307a6c21d4ec4982e694aa2e19ee29a26fd430c6a936d3b12
$ docker cp -a site/index.html ex-named:/tmp/ && docker exec ex-named ls -ln /tmp/index.html
-rw-r-----    1 101      101             19 Sep 30 16:58 /tmp/index.html
$ docker create --name ex-ghost -u ghostuser alpine:3.22
dcd203db3570a93b8e309fcc1b3bf844db5948e8d57ee16a0f12db77808322df
$ docker cp -a site/index.html ex-ghost:/tmp/; echo rc=$?
Error response from daemon: failed to look up user "ghostuser" in container: no matching entries in passwd file
rc=1
$ docker cp site/index.html ex-ghost:/tmp/ && docker cp ex-ghost:/tmp/index.html - | tar -tv
-rw-r----- 1234/1234        19 2026-09-30 16:58:18 index.html
```

| Container's user | `docker cp` | `docker cp -a` |
| --- | --- | --- |
| none (`ex-web`) | 1234:1234, the local owner | 1234:1234, the local owner |
| `1000:1000` (`ex-app`) | 1234:1234 | **1000:1000** |
| `nginx` (`ex-named`) | not run | **101:101**, looked up in the container's `/etc/passwd` |
| `ghostuser`, not in `/etc/passwd` | 1234:1234 | error |

The daemon's code (from the source, `daemon/archive_tarcopyoptions_unix.go`):

```go
func (daemon *Daemon) applyTarCopyUserOptions(ctr *container.Container, opts *archive.TarOptions) error {
	if ctr.Config.User == "" {
		return nil
	}

	uid, gid, err := getUIDGID(ctr.Config.User)
	if err != nil {
		return errdefs.InvalidParameter(err)
	}
	uid, gid, err = daemon.idMapping.ToHost(uid, gid)
	if err != nil {
		return errdefs.InvalidParameter(err)
	}

	// ChownOpts overrides archive ownership, so avoid remapping header IDs.
	opts.IDMap = user.IdentityMapping{}
	opts.ChownOpts = &archive.ChownOpts{UID: uid, GID: gid}
	return nil
}
```

With no `User` configured, `-a` changes nothing, and the owners stored in the tar are used. With a user, every file gets that user's uid and gid. The lookup runs inside the container's filesystem, so names come from the container's `/etc/passwd` and `/etc/group`, and a missing name is an error.

Without `-a`, the tar's owners are always used. The CLI puts the local owners in the tar, so files arrive with the numbers they had on your machine, whatever those mean inside the container.

### Out of the container

```console runnable
$ docker exec ex-web ls -ln /srv/note.txt
-rw-r--r--    1 101      101              5 Sep 30 16:58 /srv/note.txt
$ docker cp ex-web:/srv/note.txt out/note.txt && ls -ln out/note.txt
-rw-r--r-- 1 1000 1000 5 Sep 30 16:58 out/note.txt
$ docker cp -a ex-web:/srv/note.txt out/note-a.txt && ls -ln out/note-a.txt
-rw-r--r-- 1 1000 1000 5 Sep 30 16:58 out/note-a.txt
$ id cpuser
uid=1500(cpuser) gid=1500(cpuser) groups=1500(cpuser),999(docker)
$ sudo su cpuser -c 'docker cp ex-web:/srv/note.txt /home/cpuser/got/ && docker cp -a ex-web:/etc/nginx /home/cpuser/got/ && ls -ln /home/cpuser/got /home/cpuser/got/nginx | head -6'
/home/cpuser/got:
total 8
drwxr-xr-x 3 1500 1500 4096 Sep 22 21:18 nginx
-rw-r--r-- 1 1500 1500    5 Sep 30 16:58 note.txt

/home/cpuser/got/nginx:
```

- `note.txt` belongs to 101:101 in the container. Copied out by the learner, it became 1000:1000 with or without `-a`.
- Copied out by `cpuser` (1500, a member of the `docker` group), files and folders became 1500:1500, again with `-a` too.

Copying out, files belong to the user who ran `docker cp`, and **`-a` does nothing**: the CLI sends it only when copying into a container:

```go
	options := client.CopyToContainerOptions{
		DestinationPath: resolvedDstPath,
		Content:         content,
		CopyUIDGID:      copyConfig.copyUIDGID,
	}
```

The mode is kept both ways (640 stayed 640, 644 stayed 644).

The API parameter behind `-a` is `copyUIDGID` on `PUT /containers/{id}/archive`. On `ex-web`, which has no user, it changes nothing:

```console runnable
$ tar -c -C site index.html | curl -s --unix-socket /var/run/docker.sock -X PUT -T - 'http://localhost/containers/ex-web/archive?path=/srv&copyUIDGID=1' -w 'HTTP %{http_code}\n' && docker exec ex-web ls -ln /srv/index.html
HTTP 200
-rw-r-----    1 1234     1234            19 Sep 30 16:58 /srv/index.html
```

```quiz
id: cp-owner-in
question: "A file owned by 1234:1234 with mode 640 on your machine is copied with plain `docker cp` into an nginx container's html folder. What happens?"
options:
  - text: "It keeps 1234:1234 and 640, so nginx's workers can't read it and return 403"
    correct: true
  - It becomes root:root with mode 644, as the reference says
  - It becomes nginx:nginx because nginx owns the folder
  - The copy is refused because 1234 doesn't exist in the container
explain: "The capture showed `1234 1234` in the container and `403 Forbidden` until `chmod 644`. The reference's 'created with UID:GID of the root user' doesn't match Docker 29.8.1."
```

```quiz
id: cp-archive-user
question: "Container `app` was started with `-u 1000:1000`. What owner does `docker cp -a ./conf app:/etc/app/` give the files?"
options:
  - text: "1000:1000, the container's configured user"
    correct: true
  - The owner the files have on your machine
  - root:root
  - The owner of /etc/app in the container
explain: "`-a` sets `ChownOpts` to the container's `Config.User`. The source files' owners don't matter; without a configured user, -a changes nothing."
```

## Symbolic links and colons

A link is copied as a link. `-L` follows a link given as the source, in both directions:

```console runnable
$ docker cp ex-web:/srv/conf-link out/ && ls -l out/conf-link
lrwxrwxrwx    1 root     root            21 Sep 30 16:58 out/conf-link -> /etc/nginx/nginx.conf
$ docker cp -L ex-web:/srv/conf-link out/conf-real && ls -l out/conf-real
-rw-r--r--    1 root     root           644 Sep 15 14:18 out/conf-real
$ docker cp site/home.html ex-web:/srv/ && docker exec ex-web ls -l /srv/home.html
lrwxrwxrwx    1 root     root            10 Sep 30 16:58 /srv/home.html -> index.html
$ docker cp -L site/home.html ex-web:/srv/home-real.html && docker exec ex-web ls -l /srv/home-real.html
-rw-r-----    1 1234     1234            19 Sep 30 16:58 /srv/home-real.html
```

`conf-link` copied without `-L` points to `/etc/nginx/nginx.conf` on **your** machine now, which may not exist there.

A link as the **destination** is always followed:

```console runnable
$ docker exec ex-web ln -s /srv/empty /srv/empty-link && docker cp site/css/app.css ex-web:/srv/empty-link && docker exec ex-web ls -l /srv/empty/app.css /srv/empty-link
lrwxrwxrwx    1 root     root            10 Sep 30 16:58 /srv/empty-link -> /srv/empty
-rw-r--r--    1 1234     1234            21 Sep 30 16:58 /srv/empty/app.css
```

`app.css` landed in `/srv/empty`, the link's target.

The first `:` separates a container name from its path, so a local file name with a colon needs a path in front of it:

```console runnable
$ docker cp out/a:b.txt ex-web:/srv/; echo rc=$?
copying between containers is not supported
rc=1
$ docker cp ./out/a:b.txt ex-web:/srv/ && docker exec ex-web ls /srv
a-index.html
a:b.txt
conf-link
empty
empty-link
fresh
home-real.html
home.html
note.txt
site
```

`out/a:b.txt` was read as container `out/a`, path `b.txt`, plus container `ex-web`: two containers. `./out/a:b.txt` works because of this rule (from the source, `cli/command/container/cp.go`):

```go
func splitCpArg(arg string) (ctr, path string) {
	if isAbs(arg) {
		// Explicit local absolute path, e.g., `C:\foo` or `/foo`.
		return "", arg
	}

	ctr, path, ok := strings.Cut(arg, ":")
	if !ok || strings.HasPrefix(ctr, ".") {
		// Either there's no `:` in the arg
		// OR it's an explicit local relative path like `./file:name.txt`.
		return "", arg
	}

	return ctr, path
}
```

An absolute path, or a name before the colon that starts with `.`, is local.

## Tar streams

`-` as the destination writes a tar archive to standard output:

```console runnable
$ docker cp ex-web:/etc/nginx - | tar -tv | head -4
drwxr-xr-x 0/0         0 2026-09-22 21:18:20 nginx/
drwxr-xr-x 0/0         0 2026-09-30 16:56:46 nginx/conf.d/
-rw-r--r-- 0/0      1093 2026-09-30 16:57:06 nginx/conf.d/default.conf
-rw-r--r-- 0/0      1077 2026-09-15 14:18:52 nginx/fastcgi.conf
$ docker cp ex-web:/etc/nginx/nginx.conf - | tar -xO | grep -c worker
2
$ docker cp ex-web:/etc/nginx/nginx.conf - | od -c | sed -n 1,2p
0000000   n   g   i   n   x   .   c   o   n   f  \0  \0  \0  \0  \0  \0
0000020  \0  \0  \0  \0  \0  \0  \0  \0  \0  \0  \0  \0  \0  \0  \0  \0
$ docker cp ex-web:/etc/nginx/conf.d/default.conf - > out/default.tar; tar -tvf out/default.tar
-rw-r--r-- 0/0      1093 2026-09-30 16:57:06 default.conf
```

Even a single file comes as an archive: the stream starts with the tar header, whose first field is the name `nginx.conf`. `tar -xO` prints the contents; that is the reference's `tar x -O` example. The archive stores owners as numbers, here 0/0.

`-` as the source reads a tar archive from standard input. The destination must be an existing folder:

```console runnable
$ tar -C site -c index.html css | docker cp - ex-web:/srv/stream-in; echo rc=$?
destination "ex-web:/srv/stream-in" must be a directory
rc=1
$ docker exec ex-web mkdir /srv/stream-in && tar -C site -c index.html css | docker cp - ex-web:/srv/stream-in && docker exec ex-web ls -ln /srv/stream-in
total 8
drwxr-xr-x    2 1234     1234          4096 Sep 30 16:58 css
-rw-r-----    1 1234     1234            19 Sep 30 16:58 index.html
$ tar -c -C site index.html | docker cp - ex-web:/srv/note.txt; echo rc=$?
destination "ex-web:/srv/note.txt" must be a directory
rc=1
$ gzip -c < <(tar -c -C site index.html) | docker cp - ex-web:/tmp && docker exec ex-web ls -l /tmp/index.html
-rw-r-----    1 1234     1234            19 Sep 30 16:58 /tmp/index.html
$ echo 'not a tar' | docker cp - ex-web:/tmp; echo rc=$?
Error response from daemon: unexpected EOF
rc=1
```

```go
	if srcPath == "-" {
		content = os.Stdin
		resolvedDstPath = dstInfo.Path
		sizeErr = errors.New("content size not available for stdin")
		if !dstInfo.IsDir {
			return fmt.Errorf(`destination "%s:%s" must be a directory`, copyConfig.container, dstPath)
		}
```

The CLI checks only that the destination is a folder (`dstInfo.IsDir`), so a missing path and a file are refused alike. A **compressed** archive works: the daemon decompresses before extracting (from the source, `daemon/archive_unix.go`):

```go
	// Decompress the archive before switching into the container's
	// filesystem to avoid executing decompression binaries (xz, unpigz)
	// that may have been placed inside the container image.
	decompressed, err := compression.DecompressStream(content)
	if err != nil {
		return err
	}
	defer decompressed.Close()
```

Something that isn't a tar at all fails with `unexpected EOF`.

Two containers can be joined with a pipe, with nothing saved locally:

```console runnable
$ docker cp ex-web:/etc/nginx/conf.d - | docker cp - ex-app:/tmp && docker exec ex-app ls -ln /tmp/conf.d
total 4
-rw-r--r--    1 0        0             1093 Sep 30 16:57 default.conf
```

The owners in the archive (0:0) were kept, although `ex-app` runs as 1000.

## Overwriting folders

A file can't replace a folder with `docker cp`:

```console runnable
$ docker exec ex-web ls -ld /srv/empty
drwxrwxrwx    3 root     root          4096 Sep 30 16:58 /srv/empty
$ docker cp out/empty ex-web:/srv/; echo rc=$?
Error response from daemon: cannot overwrite directory "empty" with non-directory "/srv"
rc=1
```

(`/srv/empty` is `drwxrwxrwx` because it was made with `docker exec`, with umask 0000.)

That protection is an API parameter, `noOverwriteDirNonDir=true`, which the CLI sends: added by hand, it gives the same refusal (as an HTTP 500). Without it, the API **replaces** the folder:

```console runnable
$ tar -c -C out empty | curl -s --unix-socket /var/run/docker.sock -X PUT -T - 'http://localhost/containers/ex-web/archive?path=/srv&noOverwriteDirNonDir=true' -w '\nHTTP %{http_code}\n'
{"message":"cannot overwrite directory \"empty\" with non-directory \"/srv\""}

HTTP 500
$ tar -c -C out empty | curl -s --unix-socket /var/run/docker.sock -X PUT -T - 'http://localhost/containers/ex-web/archive?path=/srv' -w 'HTTP %{http_code}\n' && docker exec ex-web ls -ld /srv/empty
HTTP 200
-rw-r--r--    1 1000     1000            14 Sep 30 16:58 /srv/empty
```

The folder `/srv/empty` and everything in it were replaced by a 14-byte file. The router's code (from the source, `daemon/server/router/container/copy.go`):

```go
func (c *containerRouter) putContainersArchive(ctx context.Context, w http.ResponseWriter, r *http.Request, vars map[string]string) error {
	v, err := httputils.ArchiveFormValues(r, vars)
	if err != nil {
		return err
	}

	// TODO(thaJeztah): reverse the default: deprecate noOverwriteDirNonDir and add "allowOverwriteDirWithFile" (or similar) argument to opt-in.
	allowOverwriteDirWithFile := !r.Form.Has("noOverwriteDirNonDir") || !httputils.BoolValue(r, "noOverwriteDirNonDir")

	copyUIDGID := httputils.BoolValue(r, "copyUIDGID")

	return c.backend.ContainerExtractToDir(v.Name, v.Path, copyUIDGID, allowOverwriteDirWithFile, r.Body)
}
```

The TODO comment says the default may be reversed later. Tools that call the API directly get the dangerous default.

## Stopped containers and volumes

`docker cp` works on containers that aren't running, including ones that never started:

```console runnable
$ docker create --name ex-stopped -v ex-data:/data alpine:3.22 cat /data/in.txt /etc/motd
edc711a3263078b88a69aed17bdc7acd0abe6296f55db5ac423895c6bd39e879
$ docker cp site/index.html ex-stopped:/data/in.txt && docker cp ex-stopped:/etc/motd out/motd && head -1 out/motd
Welcome to Alpine!
$ docker start -a ex-stopped
<h1>copied in</h1>
Welcome to Alpine!

The Alpine Wiki contains a large amount of how-to guides and general
information about administrating Alpine systems.
See <https://wiki.alpinelinux.org/>.

You can setup the system with the command: setup-alpine

You may change this message by editing /etc/motd.
$ docker cp ex-stopped:/data/in.txt -  | tar -tv
-rw-r----- 1234/1234        19 2026-09-30 16:58:18 in.txt
$ docker run --rm -v ex-data:/data alpine:3.22 ls -ln /data
total 4
-rw-r-----    1 1234     1234            19 Sep 30 16:58 in.txt
```

- The file went into the **volume** `ex-data`, mounted at `/data`, before the container ever ran. When it started, `cat` found it.
- Copying out of the exited container worked too.
- Another container using the volume sees the file, with the local owner 1234.

So `docker cp` can put a configuration file into a container between `docker create` and `docker start`, or rescue files from one that crashed.

## Read-only containers

```console runnable
$ docker run -d --name ex-ro --read-only -v ex-data:/data:ro --tmpfs /run alpine:3.22 sleep 1d
35f54a87640e755a14c53184300a739a38fb96875f975d797b9dcab771357a1c
$ docker cp site/index.html ex-ro:/tmp/; echo rc=$?
Error response from daemon: container rootfs is marked read-only
rc=1
$ docker cp site/index.html ex-ro:/data/; echo rc=$?
Error response from daemon: mounted volume is marked read-only
rc=1
$ docker cp site/index.html ex-ro:/run/; echo rc=$?
Error response from daemon: container rootfs is marked read-only
rc=1
$ docker cp ex-ro:/data/in.txt out/from-ro.txt && cat out/from-ro.txt
<h1>copied in</h1>
```

Copying **in** checks where the path is (from the source, `daemon/archive_unix.go`):

```go
// checkWritablePath checks if the path is in a writable location inside the
// container. If the path is within a location mounted from a volume, it checks
// if the volume is mounted read-only. If it is not in a volume, it checks whether
// the container's rootfs is mounted read-only.
func checkWritablePath(ctr *container.Container, absPath string) error {
	parser := volumemounts.NewParser()
	for _, mnt := range ctr.MountPoints {
		if isVolumePath := parser.HasResource(mnt, absPath); isVolumePath {
			if mnt.RW {
				return nil
			}
			return errdefs.InvalidParameter(errors.New("mounted volume is marked read-only"))
		}
	}
	if ctr.HostConfig.ReadonlyRootfs {
		return errdefs.InvalidParameter(errors.New("container rootfs is marked read-only"))
	}
	return nil
}
```

- A path under a volume or bind mount is judged by that mount: `/data` is `:ro`.
- Everything else is judged by `--read-only`, **including the writable tmpfs at `/run`**. A tmpfs isn't in the container's list of mount points, so the check falls through to the root filesystem's setting.

Copying **out** always works.

## What docker cp can't see

The reference's corner cases (from the reference):

> It isn't possible to copy certain system files such as resources under `/proc`, `/sys`, `/dev`, tmpfs, and mounts created by the user in the container.

The reason is where `docker cp` looks (from the source, `daemon/containerfs_linux.go`):

```go
// containerFSView allows functions to be run in the context of a container's
// filesystem. Inside these functions, the root directory is the container root
// for all native OS filesystem APIs, including, but not limited to, the [os]
// and [golang.org/x/sys/unix] packages. The view of the container's filesystem
// is live and read-write. Each view has its own private set of tmpfs mounts.
// Any files written under a tmpfs mount are not visible to processes inside the
// container nor any other view of the container's filesystem, and vice versa.
```

```go
	// Setup in initial mount namespace complete. We're ready to unshare the
	// mount namespace and bind the volume mounts into that private view of
	// the container FS.
	todo := make(chan future)
	done := make(chan error)
	err = unshare.Go(unix.CLONE_NEWNS,
		func() error {
			if err := mount.MakeRSlave("/"); err != nil {
				return err
			}

			root, err := os.OpenRoot(ctr.BaseFS)
			if err != nil {
				return fmt.Errorf("open container root: %w", err)
			}
			defer root.Close()
```

The daemon opens a new mount namespace of its own (`CLONE_NEWNS`), opens the container's root filesystem (`ctr.BaseFS`: the image layers plus the writable layer), and binds in the mounts Docker knows about, its volumes and bind mounts. It never looks through the container's running processes, so anything the kernel or the container's processes mounted is missing:

```console runnable
$ docker cp ex-web:/proc/1/status out/; echo rc=$?
Error response from daemon: Could not find the file /proc/1/status in container ex-web
rc=1
$ docker cp ex-web:/proc out/proc && ls out/proc | wc -l
0
$ docker cp ex-web:/sys out/sys && find out/sys | wc -l
1
$ docker cp ex-web:/dev out/dev && ls out/dev
console
pts
shm
$ docker exec ex-web ls /dev | head -20 | tr '\n' ' '; echo
core fd full mqueue null ptmx pts random shm stderr stdin stdout tty urandom zero
```

- `/proc/1/status` doesn't exist in that view.
- `/proc` and `/sys` are empty folders in the container's filesystem, so they copy as empty folders (`find` counts only the folder itself).
- `/dev` copies with three entries. Inside the container it has 15.

`/proc` files are a trap for tar too:

```console runnable
$ docker exec ex-web tar -C /proc/1 -cf - status | tar -tvf -
-r--r--r-- root/root         0 2026-09-30 16:58:20 status
$ docker exec ex-web cat /proc/1/status > out/status && head -3 out/status
Name:	nginx
Umask:	0022
State:	S (sleeping)
```

Files in `/proc` report a size of 0, and tar trusts the size: the archived `status` is empty. `cat` reads until the end instead. Use `docker exec ... cat` for `/proc` and `/sys` files.

A mount made **inside** the container is invisible too:

```console runnable
$ docker run -d --name ex-mnt --cap-add SYS_ADMIN alpine:3.22 sh -c 'mkdir -p /mnt/inner && mount -t tmpfs none /mnt/inner && echo secret > /mnt/inner/f && sleep 1d'
c4e8ab95ff1927cfa87d97ba977eedb33415c1aff7cbdeb82237951943df7847
$ docker exec ex-mnt cat /mnt/inner/f
secret
$ docker cp ex-mnt:/mnt/inner/f -; echo rc=$?
Error response from daemon: Could not find the file /mnt/inner/f in container ex-mnt
rc=1
$ docker cp ex-mnt:/mnt/inner - | tar -tv
drwxr-xr-x 0/0         0 2026-09-30 16:58:20 inner/
```

`docker cp` sees the empty folder under the mount. *tmpfs mounts* in [[storage]] shows the same for `--tmpfs` mounts: `docker cp` reads and writes the folder underneath.

### Getting them anyway: tar or cat in the container

The reference suggests running tar inside the container (from the reference):

```bash
docker exec CONTAINER tar Ccf $(dirname SRC_PATH) - $(basename SRC_PATH) | tar Cxf DEST_PATH -
```

`Ccf` puts all the options in one word, without dashes. BusyBox tar, used by Alpine-based images and by this lab's host, doesn't accept that form and prints its usage instead (the first three lines):

```console runnable
$ docker exec ex-mnt tar Ccf /mnt - inner 2>&1 | head -3
BusyBox v1.37.0 (2025-11-21 22:40:56 UTC) multi-call binary.

Usage: tar c|x|t [-ZzJjahmvokO] [-f TARFILE] [-C DIR] [-T FILE] [-X FILE] [LONGOPT]... [FILE]...
```

With dashes, it works in both directions:

```console runnable
$ mkdir -p out/rescue && docker exec ex-mnt tar -C /mnt -cf - inner | tar -C out/rescue -xf - && find out/rescue
out/rescue
out/rescue/inner
out/rescue/inner/f
$ tar -C site -cf - index.html | docker exec -i ex-mnt tar -C /mnt/inner -xf - && docker exec ex-mnt ls -ln /mnt/inner
total 8
-rw-r--r--    1 0        0                7 Sep 30 16:58 f
-rw-r-----    1 1234     1234            19 Sep 30 16:58 index.html
```

The second command needs `-i`, or `tar` in the container gets no input. It extracted as root in the container, so the owner stored in the archive (1234) was kept.

## Progress output

On a terminal, `docker cp` prints a summary to standard error:

```console runnable
$ python3 ~/ptykeys.py 'docker cp ex-web:/etc/nginx /home/learner/lab/ex/cp/out/nginx-tty' 20 | cat -v | grep -a -o 'Successfully.*'
Successfully copied 18.9kB to /home/learner/lab/ex/cp/out/nginx-tty^M
$ python3 ~/ptykeys.py 'docker cp /home/learner/lab/ex/cp/site ex-web:/srv/tty-site' 20 | cat -v | grep -a -o 'Successfully.*'
Successfully copied 40B (transferred 4.61kB) to ex-web:/srv/tty-site^M
$ python3 ~/ptykeys.py 'docker cp -q /home/learner/lab/ex/cp/site ex-web:/srv/quiet-site; echo rc=$?' 20 | tr -d '\r'
rc=0

[ptykeys: exited 0 at 0.0 s]
$ docker cp site ex-web:/srv/pipe-site 2>&1 | wc -c
0
```

```go
// copySummary formats the "Successfully copied ..." message.
// When contentSize differs from transferredSize, both values are shown.
func copySummary(contentSize, transferredSize int64, dest string) string {
	if contentSize != transferredSize {
		return fmt.Sprintf("Successfully copied %s (transferred %s) to %s\n",
			progressHumanSize(contentSize), progressHumanSize(transferredSize), dest,
		)
	}
	return fmt.Sprintf("Successfully copied %s to %s\n",
		progressHumanSize(contentSize), dest,
	)
}
```

`^M` is how `cat -v` shows the carriage return the terminal adds before each line ending.

- Copying the `nginx` folder out gave one number. For a folder copied out, the size reported is the number of bytes received, so the two are equal and only one is printed.
- Copying the `site` folder in: `40B` is the content (19 + 21 bytes of files), `4.61kB` is what was sent, tar headers included.
- `-q` prints nothing. Without a terminal, nothing is printed either (`wc -c` counted 0 bytes):

```go
			if !cmd.Flag("quiet").Changed {
				// User did not specify "quiet" flag; suppress output if no terminal is attached
				opts.quiet = !dockerCLI.Out().IsTerminal()
			}
```

The source also has a live counter that redraws every 75 ms:

```go
const (
	copyToContainerHeader       = "Copying to container - "
	copyFromContainerHeader     = "Copying from container - "
	copyProgressUpdateThreshold = 75 * time.Millisecond
)
```

```go
func copyProgress(ctx context.Context, dst io.Writer, header string, total *int64) (func(), <-chan struct{}) {
	done := make(chan struct{})
	if !streams.NewOut(dst).IsTerminal() {
		close(done)
		return func() {}, done
	}

	fmt.Fprint(dst, aec.Save)
	fmt.Fprint(dst, "Preparing to copy...")

	restore := func() {
		fmt.Fprint(dst, aec.Restore)
		fmt.Fprint(dst, aec.EraseLine(aec.EraseModes.All))
	}

	go func() {
		defer close(done)
		fmt.Fprint(dst, aec.Hide)
		defer fmt.Fprint(dst, aec.Show)

		fmt.Fprint(dst, aec.Restore)
		fmt.Fprint(dst, aec.EraseLine(aec.EraseModes.All))
		fmt.Fprint(dst, header)

		var last int64
		fmt.Fprint(dst, progressHumanSize(last))

```

It starts only if `streams.NewOut(dst).IsTerminal()` says the CLI's standard error is a terminal. In this lab it never appeared, even on a terminal and with a 48 MiB file. These are all the bytes the command wrote, followed by the helper's own note:

```console runnable
$ python3 ~/ptykeys.py 'docker cp /home/learner/lab/ex/cp/big.bin ex-web:/tmp/' 20 | od -c | head -12
0000000   S   u   c   c   e   s   s   f   u   l   l   y       c   o   p
0000020   i   e   d       5   0   .   3   M   B       (   t   r   a   n
0000040   s   f   e   r   r   e   d       5   0   .   3   M   B   )
0000060   t   o       e   x   -   w   e   b   :   /   t   m   p   /  \r
0000100  \n  \n   [   p   t   y   k   e   y   s   :       e   x   i   t
0000120   e   d       0       a   t       0   .   1       s   ]  \n
0000137
```

Only the summary, ending with `\r\n` from the terminal. 48 MiB is 50,331,648 bytes, shown in decimal units as `50.3MB`. The "(transferred ...)" form appears because the file's size and the bytes sent (the file plus its tar header) differ, even though both round to the same number. The copy itself was complete:

```console runnable
$ cmp big.bin out/big-back.bin && echo identical
identical
```

(`out/big-back.bin` was copied back out of the container on a terminal, with the same one-line summary.)

## The archive API and events

`docker cp` uses three API calls on `/containers/{id}/archive?path=...`:

| Method | Does | Used by |
| --- | --- | --- |
| `HEAD` | stats the path, answer in the `X-Docker-Container-Path-Stat` header | the CLI, to decide where files land |
| `GET` | returns the path as a tar archive | copying out |
| `PUT` | extracts a tar archive into a folder | copying in |

```console runnable
$ curl -s --unix-socket /var/run/docker.sock -I 'http://localhost/containers/ex-web/archive?path=/etc/nginx/nginx.conf' | grep -i -E '^(HTTP|X-Docker|Content-Type)'
HTTP/1.1 200 OK
X-Docker-Container-Path-Stat: eyJuYW1lIjoibmdpbnguY29uZiIsInNpemUiOjY0NCwibW9kZSI6NDIwLCJtdGltZSI6IjIwMjYtMDktMTVUMTQ6MTg6NTJaIiwibGlua1RhcmdldCI6IiJ9
$ curl -s --unix-socket /var/run/docker.sock -I 'http://localhost/containers/ex-web/archive?path=/etc/nginx/nginx.conf' | awk -F': ' 'tolower($1) == "x-docker-container-path-stat" {print $2}' | tr -d '\r' | base64 -d; echo
{"name":"nginx.conf","size":644,"mode":420,"mtime":"2026-09-15T14:18:52Z","linkTarget":""}
$ curl -s --unix-socket /var/run/docker.sock -I 'http://localhost/containers/ex-web/archive?path=/srv/conf-link' | awk -F': ' 'tolower($1) == "x-docker-container-path-stat" {print $2}' | tr -d '\r' | base64 -d; echo
{"name":"conf-link","size":21,"mode":134218239,"mtime":"2026-09-30T16:58:18.366461003Z","linkTarget":"/etc/nginx/nginx.conf"}
$ curl -s --unix-socket /var/run/docker.sock -I 'http://localhost/containers/ex-web/archive?path=/etc/nginx' | awk -F': ' 'tolower($1) == "x-docker-container-path-stat" {print $2}' | tr -d '\r' | base64 -d; echo
{"name":"nginx","size":4096,"mode":2147484141,"mtime":"2026-09-22T21:18:20Z","linkTarget":""}
$ curl -s --unix-socket /var/run/docker.sock -I 'http://localhost/containers/ex-web/archive?path=/nope' -w 'HTTP %{http_code}\n' | head -1
HTTP/1.1 404 Not Found
```

The header is base64-encoded JSON:

| Field | Meaning |
| --- | --- |
| `name` | the last path element |
| `size` | in bytes; a link's size is the length of its target |
| `mode` | Go's file mode as a number |
| `mtime` | modification time |
| `linkTarget` | where a symbolic link points, or empty |

`mode` holds the type bits above the permission bits:

- `420` is octal 644, a plain file.
- `134218239` is 2^27 (Go's symlink bit, 134217728) plus 511 (octal 777).
- `2147484141` is 2^31 (Go's directory bit, 2147483648) plus 493 (octal 755).

```go
// setContainerPathStatHeader encodes the stat to JSON, base64 encode, and place in a header.
func setContainerPathStatHeader(stat *container.PathStat, header http.Header) error {
	statJSON, err := json.Marshal(stat)
	if err != nil {
		return err
	}

	header.Set(
		"X-Docker-Container-Path-Stat",
		base64.StdEncoding.EncodeToString(statJSON),
	)

	return nil
}
```

`GET` returns the tar, compressed if you ask for it:

```console runnable
$ curl -s --unix-socket /var/run/docker.sock 'http://localhost/containers/ex-web/archive?path=/etc/nginx/conf.d' | tar -tv
drwxr-xr-x 0/0         0 2026-09-30 16:56:46 conf.d/
-rw-r--r-- 0/0      1093 2026-09-30 16:57:06 conf.d/default.conf
$ curl -s --unix-socket /var/run/docker.sock -H 'Accept-Encoding: gzip' -D - -o out/confd.tgz 'http://localhost/containers/ex-web/archive?path=/etc/nginx/conf.d' | grep -i -E '^Content-(Type|Encoding)'; gzip -dc out/confd.tgz | tar -tv
Content-Encoding: gzip
Content-Type: application/x-tar
drwxr-xr-x 0/0         0 2026-09-30 16:56:46 conf.d/
-rw-r--r-- 0/0      1093 2026-09-30 16:57:06 conf.d/default.conf
$ curl -s --unix-socket /var/run/docker.sock 'http://localhost/containers/ex-web/archive' -w '\nHTTP %{http_code}\n'
{"message":"bad parameter: path cannot be empty"}

HTTP 400
```

`PUT` extracts into a folder that must exist:

```console runnable
$ tar -c -C out motd | curl -s --unix-socket /var/run/docker.sock -X PUT -T - 'http://localhost/containers/ex-web/archive?path=/srv' -w 'HTTP %{http_code}\n' && docker exec ex-web ls -l /srv/motd
HTTP 200
-rw-r--r--    1 1000     1000           284 Mar 25  2025 /srv/motd
$ tar -c -C out motd | curl -s --unix-socket /var/run/docker.sock -X PUT -T - 'http://localhost/containers/ex-web/archive?path=/srv/note.txt' -w '\nHTTP %{http_code}\n'
{"message":"extraction point is not a directory"}

HTTP 400
```

`motd` kept the owner (1000, the learner who copied it out) and date from the archive. The daemon's extract step (from the source, `daemon/archive_unix.go`):

```go
	err = cfs.RunInFS(context.TODO(), func() error {
		// The destination path needs to be resolved with all symbolic links
		// followed. Note that we need to also evaluate the last path element if
		// it is a symlink. This is so that you can extract an archive to a
		// symlink that points to a directory.
		absPath, err := filepath.EvalSymlinks(filepath.Join("/", path))
		if err != nil {
			return err
		}
		absPath = archive.PreserveTrailingDotOrSeparator(absPath, path)

		stat, err := os.Lstat(absPath)
		if err != nil {
			return err
		}
		if !stat.IsDir() {
			return errdefs.InvalidParameter(errors.New("extraction point is not a directory"))
		}

		// Check that the destination is not a read-only filesystem.
		if err := checkWritablePath(container, absPath); err != nil {
			return err
		}

		if copyUIDGID {
			// Resolve the container user and group from the container's filesystem,
			// then apply the corresponding host-mapped ownership options.
			if err := daemon.applyTarCopyUserOptions(container, options); err != nil {
				return err
			}
		}
		return archive.UntarUncompressed(decompressed, absPath, options)
```

The destination's symbolic links are resolved, it must be a folder, it must be writable, and `copyUIDGID` applies the container's user.

`GET` produces an `archive-path` event and `PUT` an `extract-to-dir` event. `HEAD` produces none:

```console runnable
$ docker events --since 10m --until 0s --filter container=ex-web --filter event=archive-path --filter event=extract-to-dir --format '{{.Action}}' | sort | uniq -c
     22 archive-path
     11 extract-to-dir
$ docker events --since 10m --until 0s --filter container=ex-web --filter event=extract-to-dir --format '{{json .Actor.Attributes}}' | tail -1 | jq -c .
{"image":"nginx:alpine","maintainer":"NGINX Docker Maintainers <docker-maint@nginx.com>","name":"ex-web"}
```

The attributes are the container's name, image and labels. The **path is not recorded**: events say that files were copied, not which ones.

```quiz
id: cp-dot
question: "`out/confs` already exists. What does `docker cp web:/etc/nginx/conf.d out/confs` create?"
options:
  - text: "`out/confs/conf.d/...`, a subfolder, because the destination exists"
    correct: true
  - "`out/confs/default.conf`, the contents of conf.d"
  - An error, because out/confs exists
  - It replaces out/confs with conf.d
explain: "Only a missing destination gets the contents directly. Use `conf.d/.` to copy the contents into an existing folder; the same command gives different results the second time."
```

```quiz
id: cp-proc
question: How do you save a container's `/proc/1/status` to your machine?
options:
  - text: "`docker exec web cat /proc/1/status > status`"
    correct: true
  - "`docker cp web:/proc/1/status .`"
  - "`docker exec web tar -C /proc/1 -cf - status | tar -xf -`"
  - "`docker cp -L web:/proc/1/status .`"
explain: "docker cp reads the container's filesystem without /proc (`Could not find the file`), and tar trusts /proc's size of 0 and archives an empty file. cat reads to the end."
```

```quiz
id: cp-stopped
question: A container crashed and is in the Exited state. Can you copy its `/app/crash.log` out?
options:
  - text: Yes, `docker cp` works on stopped containers
    correct: true
  - No, it must be running
  - Only with docker exec
  - Only if the file is in a volume
explain: Its writable layer still exists until the container is removed. The captures copied into and out of a container that was only created, and out of one that had exited.
```

## Images without a shell

Production images are often built `FROM scratch` or on distroless images: no shell, no `ps`, no `ls`. This one serves a page with BusyBox's `httpd`, copied in under the name `/httpd`, as user 65534:

```console runnable
$ cat /home/learner/lab/ex/noshell/Dockerfile
FROM busybox:1.37-musl AS tools
RUN mkdir -p /out/www && echo 'hello from a shell-less image' > /out/www/index.html

FROM scratch
COPY --from=tools /bin/busybox /httpd
COPY --from=tools /out/www /www
USER 65534
ENTRYPOINT ["/httpd", "-f", "-v", "-p", "8080", "-h", "/www"]
$ docker build -q -t lab/noshell /home/learner/lab/ex/noshell
sha256:68f0af6cc4857685e2b476c78ea14183d17e1bf81b3c29451e71bc956d665be1
$ docker run -d --name ex-noshell lab/noshell
65533686cfa96ec5a24080c2b1670ba3b32ceb245d5ff2b836b6dc5351b88c6f
$ docker exec ex-noshell sh; echo rc=$?
OCI runtime exec failed: exec failed: unable to start container process: exec: "sh": executable file not found in $PATH
rc=127
```

Nothing to exec into. The one binary there is a trap:

```console runnable
$ docker exec ex-noshell /httpd --help 2>&1 | head -3
BusyBox v1.37.0 (2024-09-26 21:31:42 UTC) multi-call binary.

Usage: httpd [-ifv[v]] [-c CONFFILE] [-p [IP:]PORT] [-u USER[:GRP]] [-r REALM] [-h HOME]
$ docker exec ex-noshell /httpd ls /www; echo rc=$?
rc=0
$ docker top ex-noshell -o pid,user,args
PID                 USER                COMMAND
8125                nobody              /httpd -f -v -p 8080 -h /www
8239                nobody              /httpd ls /www
```

BusyBox picks its tool from the name it was called by. Called as `httpd`, it is the web server whatever the arguments are, so `/httpd ls /www` did **not** list anything. It started a second web server, which went into the background on port 80, and exited 0. `docker top` shows it next to the first one. Poking at a production container with its own binaries can start things you didn't mean to.

`docker top` works on any container, because the host runs `ps`. Everything else needs a sidecar.

## A sidecar in the PID namespace

`--pid container:NAME` puts a new container in another container's PID namespace:

```console runnable
$ docker run --rm --pid container:ex-noshell busybox:1.37 ps -o pid,user,args
PID   USER     COMMAND
    1 nobody   /httpd -f -v -p 8080 -h /www
   25 nobody   /httpd ls /www
   26 root     ps -o pid,user,args
```

The sidecar's `ps` sees `ex-noshell`'s PID 1, the second httpd, and itself.

```diagram debug-sidecar
```

In theory, `/proc/1/root` is the target's whole filesystem. In practice:

```console runnable
$ docker run --rm --pid container:ex-noshell busybox:1.37 sh -c 'grep -E "^(Uid|Gid|CapPrm)" /proc/1/status'
Uid:	65534	65534	65534	65534
Gid:	0	0	0	0
CapPrm:	0000000000000000
$ docker run --rm --pid container:ex-noshell busybox:1.37 ls -l /proc/1/root/; echo rc=$?
ls: /proc/1/root/: Permission denied
rc=1
$ docker run --rm --pid container:ex-noshell -u 65534 busybox:1.37 sh -c 'id; ls /proc/1/root/'; echo rc=$?
uid=65534(nobody) gid=65534(nobody) groups=65534(nobody)
ls: /proc/1/root/: Permission denied
rc=1
$ docker run --rm --pid container:ex-noshell -u 65534:0 busybox:1.37 sh -c 'id; ls -l /proc/1/root/; cat /proc/1/root/www/index.html'
uid=65534(nobody) gid=0(root) groups=0(root)
total 1292
drwxr-xr-x    5 root     root           340 Sep 30 16:58 dev
drwxr-xr-x    2 root     root          4096 Sep 30 16:58 etc
-rwxr-xr-x    1 root     root       1313000 Sep 26  2024 httpd
dr-xr-xr-x  248 root     root             0 Sep 30 16:58 proc
dr-xr-xr-x   11 root     root             0 Sep 30 16:58 sys
drwxr-xr-x    2 root     root          4096 Sep 30 16:50 www
hello from a shell-less image
$ docker run --rm --pid container:ex-noshell --cap-add SYS_PTRACE busybox:1.37 ls -l /proc/1/root/www
total 4
-rw-r--r--    1 root     root            30 Sep 30 16:50 index.html
```

The kernel allows reading `/proc/<pid>/root` (and `cwd`, `exe`, `fd`, `environ`) only after a **ptrace access check**. The ptrace(2) manual page lists the steps; in short, the caller needs one of:

- the same user **and** group IDs as the target, and at least all of the target's capabilities, or
- `CAP_SYS_PTRACE`.

The four tries:

| Sidecar | Target: uid 65534, gid 0, no capabilities | Result |
| --- | --- | --- |
| root (uid 0) | different uid | refused |
| `-u 65534` | BusyBox's `nobody` has gid **65534**, the target has gid **0** | refused |
| `-u 65534:0` | same uid and gid | allowed |
| root with `--cap-add SYS_PTRACE` | the capability overrides the check | allowed |

The target's gid is 0 because the image has no `/etc/passwd`: `USER 65534` without a group gets group 0, like `docker exec -u 1234` did earlier.

Capabilities count too. Both containers below are root, but the target has `NET_ADMIN`, which the sidecar lacks:

```console runnable
$ docker run -d --name ex-netadm --cap-add NET_ADMIN alpine:3.22 sleep 1d
56e8742e7672d6a68b3c40f6397bac27435c4c74ef7e1ec5634dfb1d4da5ed13
$ docker run --rm --pid container:ex-netadm alpine:3.22 ls /proc/1/root/etc/alpine-release; echo rc=$?
ls: /proc/1/root/etc/alpine-release: Permission denied
rc=1
$ docker run --rm --pid container:ex-netadm --cap-add NET_ADMIN alpine:3.22 cat /proc/1/root/etc/alpine-release
3.22.6
```

With `CAP_SYS_PTRACE`, more of the target opens up:

```console runnable
$ docker run --rm --pid container:ex-noshell --cap-add SYS_PTRACE busybox:1.37 sh -c 'ls -l /proc/1/cwd /proc/1/exe; ls /proc/1/fd | wc -l'
lrwxrwxrwx    1 nobody   root             0 Sep 30 16:58 /proc/1/cwd -> /www
lrwxrwxrwx    1 nobody   root             0 Sep 30 16:58 /proc/1/exe -> /httpd
4
```

Its working folder, its program and its 4 open files. `SYS_PTRACE` also allows `strace` and debuggers on the target. Give it to debug sidecars that you start by hand and remove with `--rm`, not to long-running containers. *Capabilities and privileges* in [[security]] covers it.

The target must exist and run:

```console runnable
$ docker run --rm --pid container:ex-nope busybox:1.37 true; echo rc=$?
docker: Error response from daemon: No such container: ex-nope

Run 'docker run --help' for more information
rc=125
$ docker stop -t 1 ex-netadm >/dev/null; docker run --rm --pid container:ex-netadm busybox:1.37 true; echo rc=$?
docker: Error response from daemon: failed to join PID namespace: container 56e8742e7672d6a68b3c40f6397bac27435c4c74ef7e1ec5634dfb1d4da5ed13 is not running

Run 'docker run --help' for more information
rc=125
```

```quiz
id: ptrace-gid
question: "The target runs as `USER 65534` from a scratch image with no /etc/passwd. A busybox sidecar with `--pid container:app -u 65534` can't read `/proc/1/root`. Why?"
options:
  - text: "The target's group is 0 and the sidecar's is 65534; the ptrace check needs the same user and group IDs"
    correct: true
  - A sidecar can never read another container's root
  - "/proc/1/root is hidden by the image's USER line"
  - The sidecar needs --privileged
explain: "The target's `/proc/1/status` showed `Gid: 0`. With `-u 65534:0` the same read worked; `--cap-add SYS_PTRACE` works for any user."
```

## A sidecar in the network namespace

`--network container:NAME` shares the network: interfaces, ports and `localhost`:

```console runnable
$ docker run --rm --network container:ex-noshell busybox:1.37 wget -qO- localhost:8080
hello from a shell-less image
$ docker run --rm --network container:ex-noshell busybox:1.37 sh -c 'hostname; cat /etc/hostname; netstat -tln'
65533686cfa9
65533686cfa9
Active Internet connections (only servers)
Proto Recv-Q Send-Q Local Address           Foreign Address         State
tcp        0      0 :::8080                 :::*                    LISTEN
tcp        0      0 :::80                   :::*                    LISTEN
```

- `localhost:8080` is `ex-noshell`'s server, though nothing was published.
- The hostname is `ex-noshell`'s too.
- `netstat` shows both of its listening ports, including the accidental one on 80.

Which process owns a port needs both namespaces, and the ptrace check again:

```console runnable
$ docker run --rm --network container:ex-noshell --pid container:ex-noshell busybox:1.37 netstat -tlnp
Active Internet connections (only servers)
Proto Recv-Q Send-Q Local Address           Foreign Address         State       PID/Program name
tcp        0      0 :::8080                 :::*                    LISTEN      -
tcp        0      0 :::80                   :::*                    LISTEN      -
$ docker run --rm --network container:ex-noshell --pid container:ex-noshell --cap-add SYS_PTRACE busybox:1.37 netstat -tlnp
Active Internet connections (only servers)
Proto Recv-Q Send-Q Local Address           Foreign Address         State       PID/Program name
tcp        0      0 :::8080                 :::*                    LISTEN      1/httpd
tcp        0      0 :::80                   :::*                    LISTEN      25/httpd
```

Without `SYS_PTRACE` the program column is `-`: `netstat` finds owners by reading each process's `/proc/<pid>/fd`. With it: PID 1 has 8080, PID 25 (the second httpd) has 80.

A container in another's network namespace can't have network settings of its own:

```console runnable
$ docker run --rm --network container:ex-noshell -p 8099:8080 busybox:1.37 true; echo rc=$?
docker: Error response from daemon: conflicting options: port publishing and the container type network mode

Run 'docker run --help' for more information
rc=125
$ docker run --rm --network container:ex-noshell --hostname dbg busybox:1.37 true; echo rc=$?
docker: Error response from daemon: conflicting options: hostname and the network mode

Run 'docker run --help' for more information
rc=125
$ docker logs ex-noshell 2>&1 | tail -2
[::ffff:127.0.0.1]:41838: response:200
```

The target's log shows the sidecar's request from `127.0.0.1`, written `::ffff:127.0.0.1` because httpd listens on an IPv6 socket (`:::8080`) that also takes IPv4. *Host, none and container networking* in [[networking]] covers this mode in full.

```quiz
id: sidecar-localhost
question: A debug container runs with `--network container:api`. What does `wget http://localhost:8080` inside it reach?
options:
  - The debug container's own port 8080
  - The Docker host's port 8080
  - text: The api container's port 8080
    correct: true
  - Nothing; localhost is blocked
explain: The two containers share one network namespace, so one localhost.
```

## From the host: nsenter and /proc

On the machine running the daemon, you can skip the sidecar. The container's main process has a host PID, and nsenter runs a program in some of its namespaces:

```console runnable
$ P=$(docker inspect -f '{{.State.Pid}}' ex-noshell); echo $P; sudo nsenter -t $P -n ss -tln
8125
State  Recv-Q Send-Q Local Address:Port Peer Address:Port
LISTEN 0      9                  *:80              *:*   
LISTEN 0      9                  *:8080            *:*   
$ P=$(docker inspect -f '{{.State.Pid}}' ex-noshell); sudo nsenter -t $P -u hostname
65533686cfa9
$ P=$(docker inspect -f '{{.State.Pid}}' ex-noshell); sudo nsenter -t $P -m ls /www; echo rc=$?
nsenter: failed to execute ls: No such file or directory
rc=127
$ P=$(docker inspect -f '{{.State.Pid}}' ex-noshell); sudo ls -l /proc/$P/root/www
total 4
-rw-r--r-- 1 root root 30 Sep 30 16:50 index.html
```

| nsenter option | Namespace | Here |
| --- | --- | --- |
| `-n` | network | the host's `ss`, the container's ports |
| `-u` | UTS (hostname) | the container's hostname |
| `-m` | mount | the container's files, so `ls` must exist **in the container**: it doesn't |

Joining only the network namespace is the useful trick: your host's tools, the container's network. Reading `/proc/<pid>/root` as root on the host needs no namespace at all.

When you can't log in to the host, a privileged container with `--pid host` reaches the same place:

```console runnable
$ P=$(docker inspect -f '{{.State.Pid}}' ex-noshell); docker run --rm --privileged --pid host alpine:3.22 nsenter -t $P -n ip -4 -o addr
1: lo    inet 127.0.0.1/8 scope host lo\       valid_lft forever preferred_lft forever
11: eth0    inet 172.17.0.7/16 brd 172.17.255.255 scope global eth0\       valid_lft forever preferred_lft forever
```

`ex-noshell`'s addresses, from Alpine's `ip`. `--pid host` alone shows every process on the host, and lets a root container signal them:

```console runnable
$ docker run --rm --pid host alpine:3.22 ps -o pid,args | grep -E 'dockerd|containerd --config' | grep -v grep
    1 /sbin/docker-init -- /usr/local/bin/sandbox-dockerd supervise
    7 {sandbox-dockerd} /bin/sh /usr/local/bin/sandbox-dockerd supervise
193218 dockerd
193226 /usr/bin/containerd --config /var/run/docker/containerd/containerd.toml
$ docker run --rm --pid host alpine:3.22 kill -0 1; echo rc=$?
rc=0
```

(An excerpt of the list.) `kill -0` sends no signal; it only checks permission. Exit code 0 means the container could have killed the host's PID 1. `--pid host` and `--privileged` are for your own debugging on your own host, never for a container you leave running. *Namespaces by hand* in [[under-the-hood]] builds namespaces with `unshare` and enters them with `nsenter` step by step.

## docker debug

Docker Desktop has `docker debug`, which does the sidecar work for you: it attaches a toolbox shell to a container, even one without a shell. *Debugging apps in containers* in [[developer-workflows]] covers it. Everything in this lesson works on any Docker Engine, without it.

```command
id: exec-user-cmd
question: In the running container `db`, run `whoami` as the user `postgres`.
accept:
  - docker exec -u postgres db whoami
  - docker exec --user postgres db whoami
  - docker exec --user=postgres db whoami
  - docker container exec -u postgres db whoami
pattern: '^docker (container )?exec (-u|--user)[ =]postgres db whoami$'
```

```command
id: cp-tar-out
question: Write the folder `/etc/nginx` of the container `web` to standard output as a tar archive.
accept:
  - docker cp web:/etc/nginx -
  - docker container cp web:/etc/nginx -
pattern: '^docker (container )?cp web:/?etc/nginx -$'
```

```mistakes
- **Installing debug tools into a running container.** Use a sidecar; the container stays as built.
- **Fixing things with `exec` or `cp` and walking away.** The next recreate loses the change. Fix the image or the configuration.
- **Files written by `docker exec` with default modes.** The exec runs with umask 0000, so they are 666 and folders 777.
- **Quoting the whole command.** `docker exec app "a && b"` looks for a program named `a && b`. Use `sh -c`.
- **Expecting `docker exec --privileged` to act like `docker run --privileged`.** It adds capabilities only: the seccomp filter and devices stay.
- **Killing the CLI to stop an exec.** The process keeps running. Kill it inside the container.
- **Expecting `docker exec` to work on a stopped container.** Use `docker cp`, or `docker run` a copy of the image with another command.
- **Forgetting `-it` for an interactive shell.** Without `-i` the shell gets no input; without `-t` it has no prompt and keys like Ctrl-C stop only the CLI.
- **Trusting an exec's `ExitCode` after an API detach.** It says 126 while the process runs on.
- **Believing the reference on `docker cp` ownership.** Copied-in files keep their local owner, `-a` applies the container's user, and copying out ignores `-a`.
- **Running the same folder copy twice.** The second run nests it. Copy `src/.` into an existing folder instead.
- **`docker cp` for `/proc`, `/sys` or mounts made inside the container.** It reads only the container's filesystem: `/proc` and `/sys` are empty there, and a mount shows the folder underneath. Use `docker exec` with `cat` for `/proc` files (tar archives them empty) and with `tar` for mounted folders.
- **The reference's `tar Ccf` form with BusyBox.** Write `tar -C dir -cf - name`.
- **`--pid host` or `--privileged` on long-running containers.** They reach every process on the host.
- **Poking a scratch image with its own binary.** A multi-call binary under another name may start a service instead of listing files.
```

## Practice

```task
id: webdbg
title: Copy files out and in
goal: |
  Run `nginx:alpine` in the background as `webdbg`, published on port **8121**. Copy its `/etc/nginx/conf.d/default.conf` to `~/lab/m09/default.conf`. Then create a local file containing `copied in` and copy it into the container as `/usr/share/nginx/html/index.html`, so that nginx can read it.
checks:
  - name: nginx serves the copied page
    run: curl -s localhost:8121
    expect: copied in
    within: 20
  - name: default.conf was copied out
    run: grep -c 'listen' /home/learner/lab/m09/default.conf
    match: '[1-9]\d*'
solution: |
  mkdir -p /home/learner/lab/m09
  docker run -d --name webdbg -p 8121:80 nginx:alpine
  sleep 1
  docker cp webdbg:/etc/nginx/conf.d/default.conf /home/learner/lab/m09/default.conf
  echo 'copied in' > /home/learner/lab/m09/index.html
  chmod 644 /home/learner/lab/m09/index.html
  docker cp /home/learner/lab/m09/index.html webdbg:/usr/share/nginx/html/index.html
```

```task
id: sidecar-ps
title: Processes seen from a sidecar
goal: |
  List `webdbg`'s processes from a throwaway `busybox` container that shares its PID namespace, and save the output as `~/lab/m09/ps.txt`. The button below starts `webdbg` if it is not running.
setup: |
  mkdir -p /home/learner/lab/m09
  docker inspect webdbg >/dev/null 2>&1 || docker run -d --name webdbg -p 8121:80 nginx:alpine >/dev/null
  docker start webdbg >/dev/null
checks:
  - name: ps.txt shows the nginx master process as PID 1
    run: 'awk ''$1 == 1'' /home/learner/lab/m09/ps.txt | grep -c ''nginx: master process'''
    expect: "1"
solution: |
  docker run --rm --pid container:webdbg busybox ps > /home/learner/lab/m09/ps.txt
```

```task
id: noshell-page
title: Read a page from a container with no shell
goal: |
  The button below starts `quiet-web`, a web server built `FROM scratch`: no shell, no tools, and no published ports. It serves a page on port **8123** inside its own network namespace.

  Fetch that page from a throwaway `busybox:1.37` container that shares `quiet-web`'s network, and save it as `~/lab/m09/quiet.html`. Don't publish a port and don't recreate `quiet-web`.
setup: |
  mkdir -p /home/learner/lab/m09/quiet
  cat > /home/learner/lab/m09/quiet/Dockerfile <<'EOF'
  FROM busybox:1.37-musl AS tools
  RUN mkdir -p /out/www && echo 'served without a shell' > /out/www/index.html
  FROM scratch
  COPY --from=tools /bin/busybox /httpd
  COPY --from=tools /out/www /www
  USER 65534
  ENTRYPOINT ["/httpd", "-f", "-p", "8123", "-h", "/www"]
  EOF
  docker build -q -t lab/quiet /home/learner/lab/m09/quiet >/dev/null
  docker rm -f -v quiet-web >/dev/null 2>&1
  docker run -d --name quiet-web lab/quiet >/dev/null
checks:
  - name: quiet.html holds the page
    run: cat /home/learner/lab/m09/quiet.html
    expect: served without a shell
  - name: quiet-web still publishes no ports
    run: docker inspect -f '{{len .NetworkSettings.Ports}}' quiet-web
    expect: "0"
solution: |
  docker run --rm --network container:quiet-web busybox:1.37 wget -qO- localhost:8123 > /home/learner/lab/m09/quiet.html
```
