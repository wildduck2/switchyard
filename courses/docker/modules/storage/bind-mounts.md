---
id: bind-mounts
title: Bind mounts
summary: "A bind mount puts a host file or directory into a container, live, in both directions. Read what Docker records and what the container sees, the -v and --mount syntaxes and relative paths, missing sources (created by -v, refused by --mount unless bind-create-src), read-only mounts and what a mount hides, single-file mounts and inodes, whose host a path belongs to, submounts with bind-recursive, propagation tested in all three directions, the daemon root's rslave rule, SELinux labels, and binds in Compose."
minutes: 35
objectives:
  - Bind-mount host files and directories with --mount and -v, and read what docker inspect and mountinfo record
  - Predict what happens to a missing source with -v, --mount, bind-create-src and Compose's create_host_path
  - Protect the host with read-only mounts, including submounts with bind-recursive
  - Choose a propagation mode, knowing what each one shows in which direction and the daemon root's rslave rule
  - Know that paths belong to the daemon's host, that a mount hides what was there, and that a mounted file is an inode
sources:
  - title: Bind mounts
    url: https://docs.docker.com/engine/storage/bind-mounts/
  - title: Sharing local files with containers
    url: https://docs.docker.com/get-started/docker-concepts/running-containers/sharing-local-files/
resources:
  - title: "Compose: service volumes"
    url: https://docs.docker.com/reference/compose-file/services/#volumes
    kind: reference
    note: "read_only, and the bind block: propagation, create_host_path and selinux."
  - title: "Shared subtrees (kernel documentation)"
    url: https://www.kernel.org/doc/Documentation/filesystems/sharedsubtree.txt
    kind: reference
    note: "Shared, slave and private mounts, as the kernel defines them."
  - title: "Bind mounts: options for --mount"
    url: https://docs.docker.com/engine/storage/bind-mounts/#options-for---mount
    kind: reference
    note: "src, dst, ro, bind-propagation and bind-create-src, with examples."
  - title: "Configure bind propagation"
    url: https://docs.docker.com/engine/storage/bind-mounts/#configure-bind-propagation
    kind: docs
    note: "Advanced: whether mounts created inside a bind mount show up on the other side."
  - title: "Compose Watch"
    url: https://docs.docker.com/compose/how-tos/file-watch/
    kind: docs
    note: "An alternative to bind-mounting source code: sync or rebuild automatically when files change."
  - title: "Docker Desktop: file sharing"
    url: https://docs.docker.com/desktop/settings-and-maintenance/settings/#file-sharing
    kind: docs
    note: "On macOS and Windows the daemon runs in a VM. This is how host folders reach it, and why they can be slower."
---
## The host's files, inside a container

"When you use a bind mount, a file or directory on the host machine is mounted from the host into a container. By contrast, when you use a volume, a new directory is created within Docker's storage directory on the host machine" (from the docs, *Bind mounts*). There is no copy: the container sees the host's directory itself. The docs' example, with `alpine` and a `sleep` instead of nginx, run from a folder `source` with a build output folder `target`:

```console runnable
$ docker run -d --name devtest --mount type=bind,source="$(pwd)"/target,target=/app alpine:3.22 sleep 1d >/dev/null; docker inspect -f '{{json .Mounts}}' devtest | jq
[
  {
    "Type": "bind",
    "Source": "/home/learner/lab/b/source/target",
    "Destination": "/app",
    "Mode": "",
    "RW": true,
    "Propagation": "rprivate"
  }
]
```

- **`Type`**: `bind`.
- **`Source`**: the host path, made absolute by the shell's `$(pwd)`.
- **`Destination`**: the path in the container.
- **`Mode`**: empty. `-v` puts its options here; `--mount` doesn't.
- **`RW`**: `true`, the default.
- **`Propagation`**: `rprivate`, the default for bind mounts, explained below.

There is no `Name` and no `Driver`: no volume is involved. Both sides see the same files, live:

```console runnable
$ echo 'from the host' > target/new.txt; docker exec devtest ls /app; docker exec devtest sh -c 'echo from the container > /app/back.txt'; ls -ln target
index.html
new.txt
total 12
-rw-rw-rw- 1    0    0 19 Oct 13 09:16 back.txt
-rw-r--r-- 1 1000 1000  3 Oct 13 09:16 index.html
-rw-r--r-- 1 1000 1000 14 Oct 13 09:16 new.txt
```

- **`new.txt`**, written on the host as you (uid 1000, like `index.html`), is in the container at once.
- **`back.txt`**, written in the container, is on the host, owned by **uid 0**: the container's root is the host's root here, and its files on the host belong to root. Mode `-rw-rw-rw-`: a process started by `docker exec` runs with umask `0000`; the main process of `docker run` gets `0022`.

From inside, the mount is one line of `/proc/self/mountinfo`:

```console runnable
$ docker exec devtest grep ' /app ' /proc/self/mountinfo | cut -d' ' -f4- | cut -c1-90
/home/learner/lab/b/source/target /app rw,relatime - overlay overlay rw,lowerdir=/var/lib/desktop-
```

- **`~/lab/b/source/target`**: the root of the mount, the host path.
- **`/app`**: where it is mounted.
- **`overlay`**: the filesystem the host directory lives on. On node1, `~/lab` is in the node's own overlay root filesystem; on a typical Linux host it would be `ext4` or `xfs`.

```diagram mount-types
```

The docs list three uses: "Sharing source code or build artifacts between a development environment on the Docker host and a container", files a container generates that should land "onto the host's filesystem", and "Sharing configuration files from the host machine to containers. This is how Docker provides DNS resolution to containers by default, by mounting `/etc/resolv.conf` from the host machine into each container." Docker's own bind mounts:

```console runnable
$ docker exec devtest grep -E ' /etc/(resolv.conf|hostname|hosts) ' /proc/self/mountinfo | cut -d' ' -f4,5 | sed 's|/docker/volumes/[^ ]*/_data/containers/|.../containers/|'
.../containers/9d1ffe6bfeedd66107df1c6ff743e47dc5fc79f3010d6e713e7f4dab8cef1b5b/hostname /etc/hostname
.../containers/9d1ffe6bfeedd66107df1c6ff743e47dc5fc79f3010d6e713e7f4dab8cef1b5b/hosts /etc/hosts
.../containers/9d1ffe6bfeedd66107df1c6ff743e47dc5fc79f3010d6e713e7f4dab8cef1b5b/resolv.conf /etc/resolv.conf
```

`/etc/hostname`, `/etc/hosts` and `/etc/resolv.conf` are files in the container's directory under `/var/lib/docker/containers`, bind-mounted, each written by the daemon. `--add-host`, `--dns` and `--hostname` change these files.

## Two syntaxes

"To create a bind mount, you can use either the `--mount` or `--volume` flag … In general, `--mount` is preferred. The main difference is that the `--mount` flag is more explicit and supports all the available options" (from the docs).

```bash
docker run --mount type=bind,src=<host-path>,dst=<container-path>
docker run --volume <host-path>:<container-path>
```

The keys of `--mount type=bind` (from the docs):

| Key | Meaning |
| --- | --- |
| `source`, `src` | The file or directory on the host. "This can be an absolute or relative path." |
| `destination`, `dst`, `target` | The path in the container. "Must be an absolute path." |
| `readonly`, `ro` | Read-only. |
| `bind-propagation` | `rprivate`, `private`, `rshared`, `shared`, `rslave` or `slave`. |
| `bind-recursive` | `enabled`, `disabled`, `writable` or `readonly`: what happens to mounts under the source. |
| `bind-create-src` | Create the source directory if it is missing. |

The options of `-v`, in its third field, separated by commas: `ro` or `readonly` (and `rw`), `z` or `Z`, and one propagation mode. `-v` decides between a volume and a bind mount by the first field:

```console runnable
$ docker run --rm -v ./target:/app alpine:3.22 ls /app; docker run --rm --mount type=bind,src=./target,dst=/app alpine:3.22 ls /app; docker run --rm --mount type=bind,src=target,dst=/app alpine:3.22 ls /app
back.txt
index.html
new.txt
back.txt
index.html
new.txt
docker: Error response from daemon: invalid mount config for type "bind": invalid mount path: 'target' mount path must be absolute

Run 'docker run --help' for more information
```

- **`-v ./target:/app`**: a relative path that starts with `.`, resolved by the CLI against the current directory.
- **`--mount src=./target`**: the same.
- **`--mount src=target`**: **`mount path must be absolute`**. The docs say the source "can be an absolute or relative path", and the CLI resolves it only when it starts with `.` or `/`.

```console runnable
$ docker run --rm -v target:/app alpine:3.22 ls -A /app; docker volume ls
DRIVER    VOLUME NAME
local     target
```

**`-v target:/app`**: no `/` and no `.`, so `target` is a **volume name**. The container got a new, empty volume called `target`, and `ls -A` printed nothing.

## When the host path is missing

"If you use `--volume` to bind-mount a file or directory that does not yet exist on the Docker host, Docker automatically creates the directory on the host for you. It's always created as a directory" (from the docs).

```console runnable
$ docker run --rm -v /home/learner/lab/b/nope:/x alpine:3.22 true; ls -ld /home/learner/lab/b/nope
drwxr-xr-x 2 root root 4096 Oct 13 09:16 /home/learner/lab/b/nope
```

`nope` didn't exist. The daemon created it, owned by root, mode `755`. `--mount` refuses, unless asked:

```console runnable
$ docker run --rm --mount type=bind,src=/home/learner/lab/b/nope2,dst=/x alpine:3.22 true; docker run --rm --mount type=bind,src=/home/learner/lab/b/nope2,dst=/x,bind-create-src alpine:3.22 true; ls -ld /home/learner/lab/b/nope2
docker: Error response from daemon: invalid mount config for type "bind": bind source path does not exist: /home/learner/lab/b/nope2

Run 'docker run --help' for more information
drwxr-xr-x 2 root root 4096 Oct 13 09:20 /home/learner/lab/b/nope2
```

- **`bind source path does not exist`**, exit 125, nothing created.
- **`bind-create-src`**: created, like `-v`.

The check, in the parser of `--mount` (from the source, `daemon/volume/mounts/linux_parser.go`):

```go
		if err := linuxValidateAbsolute(mnt.Source); err != nil {
			return &errMountConfig{mnt, err}
		}

		if validateBindSourceExists {
			exists, _, err := p.fi.fileInfo(mnt.Source)
			if err != nil {
				return &errMountConfig{mnt, err}
			}

			createMountpoint := mnt.BindOptions != nil && mnt.BindOptions.CreateMountpoint
			if !exists && !createMountpoint {
				return &errMountConfig{mnt, errBindSourceDoesNotExist(mnt.Source)}
			}
		}
```

`-v` takes the other path, at container start (from the source, `daemon/volume/mounts/mounts.go`):

```go
		// Auto-create directories on the host if they're missing. Note that
		// this is a best-effort; newly created directories are created with
		// the correct (remapped) rootUID/rootGID ownership, but existing
		// directories are not chown'ed.
		//
		// This also defaults to assuming the host-path was intended to be a
		// directory; user.MkdirAllAndChown produces an error if the
		// path exists but is a file (not a directory). We ignore this case,
		// but an error may occur if the destination path inside the container
		// is a directory (cannot bind-mount a file on a directory and vice-versa).
		if err := user.MkdirAllAndChown(m.Source, 0o755, rootIDs.UID, rootIDs.GID, user.WithOnlyNew); err != nil {
```

"It's always created as a directory." A missing **file**:

```console runnable
$ docker run --rm -v /home/learner/lab/b/app.conf:/etc/app.conf alpine:3.22 ls -ld /etc/app.conf; ls -ld /home/learner/lab/b/app.conf
drwxr-xr-x    2 root     root          4096 Oct 13 09:16 /etc/app.conf
drwxr-xr-x 2 root root 4096 Oct 13 09:16 /home/learner/lab/b/app.conf
```

The application wanted a config file at `/etc/app.conf` and found a directory, and the host has a new directory `app.conf` that stays after the container is gone. A typo in a `-v` source gives the same: an empty directory where data was expected, and no error.

```quiz
id: missing-src
question: "`docker run -v ./conf/app.yml:/etc/app.yml myapp` runs in a folder where `conf/app.yml` does not exist. What does the app find at `/etc/app.yml`?"
options:
  - text: "An empty directory, which Docker also created on the host"
    correct: true
  - text: "The default config from the image"
    why: "The mount hides the image's file."
  - text: "Nothing: the container does not start"
    why: "That is what --mount does without bind-create-src."
  - text: "An empty file"
    why: "Missing paths are always created as directories."
explain: "`-v` creates missing host paths as directories. `--mount` fails with a clear error."
```

## Read-only

"Bind mounts have write access to files on the host by default. One side effect of using bind mounts is that you can change the host filesystem via processes running in a container, including creating, modifying, or deleting important system files or directories" (from the docs).

```console runnable
$ docker create --name rotest -v "$(pwd)"/target:/app:ro alpine:3.22 >/dev/null; docker create --name rotest2 --mount type=bind,src="$(pwd)"/target,dst=/app,readonly alpine:3.22 >/dev/null; docker inspect -f '{{.Name}} {{range .Mounts}}Mode={{.Mode}} RW={{.RW}} Propagation={{.Propagation}}{{end}}' rotest rotest2
/rotest Mode=ro RW=false Propagation=rprivate
/rotest2 Mode= RW=false Propagation=rprivate
```

Both read-only: **`RW=false`**. `-v …:ro` also records **`Mode=ro`**; `--mount …,readonly` leaves `Mode` empty, so check `RW`, not `Mode`.

```console runnable
$ docker run --rm -v "$(pwd)"/target:/app:ro alpine:3.22 sh -c 'cat /app/index.html; rm /app/index.html'; echo "exit $?"
v1
rm: can't remove '/app/index.html': Read-only file system
exit 1
```

The container reads the file and can't remove it: **`Read-only file system`**, exit 1.

## What a mount hides

"If you bind mount file or directory into a directory in the container in which files or directories exist, the pre-existing files are obscured by the mount" (from the docs). The docs' extreme example mounts a host directory over `/usr`. Over `/bin` of `alpine`, where the shell lives:

```console runnable
$ docker run --name broken -v /home/learner/lab/b/empty:/bin alpine:3.22 sh; echo "exit $?"; docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' broken
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: "sh": executable file not found in $PATH

Run 'docker run --help' for more information
exit 127
created 127
```

- **`exec: "sh": executable file not found in $PATH`**: `/bin` is now an empty host directory.
- **exit 127**, and the container stays in **`created`**: "The container is created but does not start" (from the docs).

"With containers, there's no straightforward way of removing a mount to reveal the obscured files again. Your best option is to recreate the container without the mount." Unlike an empty volume, a bind mount is never filled from the image: the copy rule of *Named volumes* applies to volumes only.

```quiz
id: bind-hide
question: An empty host folder is bind-mounted at `/usr/share/nginx/html` of `nginx:alpine`. What does the container see there?
options:
  - text: "An empty folder: the image's files are hidden"
    correct: true
  - text: "nginx's default page, copied into the host folder"
    why: "Only empty volumes are filled from the image."
  - text: "The image's files, read-only"
    why: "The image's files are under the mount, out of reach."
  - text: "An error at start"
    why: "Mounting over a directory is allowed. The container fails only if the program it runs is hidden."
explain: Bind mounts always show the host's contents.
```

## One file

A single file can be bind-mounted too. A config file, read-only:

```bash runnable
echo 'port=1' > /home/learner/lab/b/cfg.conf
docker run -d --name cfg -v /home/learner/lab/b/cfg.conf:/etc/cfg.conf:ro alpine:3.22 sleep 1d
```

```console runnable
$ echo 'debug=0' >> /home/learner/lab/b/cfg.conf; docker exec cfg cat /etc/cfg.conf
port=1
debug=0
```

An append on the host shows up in the container. Now edit it the way `sed -i` and most editors do, by writing a new file and renaming it over the old one:

```console runnable
$ ls -i /home/learner/lab/b/cfg.conf; sed -i 's/port=1/port=3/' /home/learner/lab/b/cfg.conf; ls -i /home/learner/lab/b/cfg.conf; cat /home/learner/lab/b/cfg.conf; docker exec cfg cat /etc/cfg.conf
  13911 /home/learner/lab/b/cfg.conf
  13936 /home/learner/lab/b/cfg.conf
port=3
debug=0
port=1
debug=0
```

- **`13911`, then `13936`**: `ls -i` prints the inode number. After `sed -i`, the name points to a new inode.
- **The container still reads `port=1`**: the mount holds the **old inode**, which no longer has a name on the host.

```console runnable
$ docker restart -t 0 cfg >/dev/null; docker exec cfg cat /etc/cfg.conf
port=3
debug=0
```

A restart mounts the file again, and the container sees `port=3`. Bind-mount the directory instead of the file when a program on the host replaces it.

## Whose host?

"Bind mounts are created to the Docker daemon host, not the client. If you're using a remote Docker daemon, you can't create a bind mount to access files on the client machine in a container" (from the docs). A client in a container, with the daemon's socket:

```console runnable
$ docker run --rm -v /usr/local/bin/docker:/usr/local/bin/docker:ro -v /var/run/docker.sock:/var/run/docker.sock alpine:3.22 sh -c 'mkdir /clientdir && echo on the client > /clientdir/f && ls /clientdir && docker run --rm -v /clientdir:/x alpine:3.22 ls -la /x'; ls -ld /clientdir
f
total 8
drwxr-xr-x    2 root     root          4096 Oct  5 13:59 .
drwxr-xr-x    1 root     root          4096 Oct  5 13:59 ..
drwxr-xr-x    2 root     root          4096 Oct  5 13:59 /clientdir
```

- **`mkdir /clientdir`** ran in the client container's own filesystem, and `ls` there shows `f`.
- **`docker run -v /clientdir:/x`**: the daemon looked for `/clientdir` on **its** host, node1, didn't find it, and created it empty.
- **`ls -ld /clientdir`** on node1: the new, empty directory.

"For Docker Desktop, the daemon runs inside a Linux VM, not directly on the native host. Docker Desktop has built-in mechanisms that transparently handle bind mounts, allowing you to share native host filesystem paths with containers running in the virtual machine" (from the docs). The folders it shares are set under **Settings → Resources → File sharing**.

"Containers with bind mounts are strongly tied to the host": the same `docker run` on a host without that directory gets an empty one, or an error with `--mount`.

## Mounts under the source

"When you bind mount a path that itself contains mounts, those submounts are also included in the bind mount by default. This behavior is configurable, using the `bind-recursive` option for `--mount`" (from the docs). A host directory `tree` with a tmpfs mounted at `tree/inner`:

```console runnable
$ grep subtmp /proc/self/mountinfo | cut -d' ' -f5,6,9
/home/learner/lab/b/tree/inner rw,relatime tmpfs
```

Six containers mount `tree` at `/t`, five of them read-only:

```bash runnable
docker run -d --name r-v -v /home/learner/lab/b/tree:/t:ro alpine:3.22 sleep 1d
docker run -d --name r-enabled --mount type=bind,src=/home/learner/lab/b/tree,dst=/t,ro,bind-recursive=enabled alpine:3.22 sleep 1d
docker run -d --name r-disabled --mount type=bind,src=/home/learner/lab/b/tree,dst=/t,ro,bind-recursive=disabled alpine:3.22 sleep 1d
docker run -d --name r-writable --mount type=bind,src=/home/learner/lab/b/tree,dst=/t,ro,bind-recursive=writable alpine:3.22 sleep 1d
docker run -d --name r-readonly --mount type=bind,src=/home/learner/lab/b/tree,dst=/t,ro,bind-recursive=readonly,bind-propagation=rprivate alpine:3.22 sleep 1d
docker run -d --name r-rw --mount type=bind,src=/home/learner/lab/b/tree,dst=/t,bind-recursive=disabled alpine:3.22 sleep 1d
```

```console runnable
$ for c in r-v r-enabled r-disabled r-writable r-readonly r-rw; do printf '%-11s ' $c; docker exec $c sh -c 'touch /t/inner/w 2>/dev/null && echo -n "inner writable  " || echo -n "inner read-only "; grep -q " /t/inner " /proc/self/mountinfo && echo submount || echo "no submount"'; done
r-v         inner read-only submount
r-enabled   inner read-only submount
r-disabled  inner read-only no submount
r-writable  inner writable  submount
r-readonly  inner read-only submount
r-rw        inner writable  no submount
```

- **`r-v`**, **`r-enabled`**: the submount is there, and read-only too. "If the bind mount is read-only, the Docker Engine makes a best-effort attempt at making the submounts read-only as well. This is referred to as recursive read-only mounts. Recursive read-only mounts require Linux kernel version 5.12 or later" (from the docs). node1's kernel is 6.12.
- **`r-disabled`**: **no submount**: `/t/inner` is the empty directory under the tmpfs, read-only like the rest.
- **`r-writable`**: the submount, writable, under a read-only `/t`.
- **`r-readonly`**: the submount, read-only, and Docker refuses to start the container if it cannot make it so (below).
- **`r-rw`**: no submount, and the directory under it is writable.

The options Docker hands runc, read with `sudo` from the container's `config.json`, which only root can read:

```console runnable
$ for c in r-v r-enabled r-writable r-disabled; do C=$(docker inspect -f '{{.Id}}' $c); echo "$c $(sudo jq -c '.mounts[] | select(.destination=="/t") | .options' /var/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/$C/config.json)"; done
r-v ["rbind","rro","rprivate"]
r-enabled ["rbind","rro","rprivate"]
r-writable ["rbind","ro","rprivate"]
r-disabled ["bind","rro","rprivate"]
```

- **`rbind`**: a recursive bind, with the submounts. **`bind`** for `disabled`.
- **`rro`**: recursively read-only. **`ro`** for `writable`: only the top mount is read-only.
- **`rprivate`**: the propagation.

From the source, `daemon/oci_linux.go`:

```go
			bindMode := "rbind"
			if m.NonRecursive {
				bindMode = "bind"
			}
			opts := []string{bindMode}
			if !m.Writable {
				rro := true
				if m.ReadOnlyNonRecursive {
					rro = false
					if m.ReadOnlyForceRecursive {
						return errors.New("mount options conflict: ReadOnlyNonRecursive && ReadOnlyForceRecursive")
					}
				}
				if rroErr := supportsRecursivelyReadOnly(daemonCfg, c.HostConfig.Runtime); rroErr != nil {
					rro = false
					if m.ReadOnlyForceRecursive {
						return rroErr
					}
				}
				if rro {
					opts = append(opts, "rro")
				} else {
					opts = append(opts, "ro")
				}
			}
			if pFlag != 0 {
				opts = append(opts, mountPropagationReverseMap[pFlag])
			}
```

`supportsRecursivelyReadOnly` checks the kernel and the runtime. With `enabled`, an old kernel gives `ro`, silently; with `readonly`, it is an error. `docker inspect` records the choice in **`BindOptions`**:

```console runnable
$ docker inspect -f '{{json .HostConfig.Mounts}}' r-writable | jq -c '.[0].BindOptions'; docker inspect -f '{{json .HostConfig.Mounts}}' r-disabled | jq -c '.[0].BindOptions'
{"ReadOnlyNonRecursive":true}
{"NonRecursive":true}
```

`ReadOnlyNonRecursive` for `writable`, `NonRecursive` for `disabled`. And `readonly`:

```console runnable
$ docker exec r-readonly sh -c 'touch /t/inner/w'; C=$(docker inspect -f '{{.Id}}' r-readonly); sudo jq -c '.mounts[] | select(.destination=="/t") | .options' /var/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/$C/config.json; docker inspect -f '{{json .HostConfig.Mounts}}' r-readonly | jq -c '.[0].BindOptions'
touch: /t/inner/w: Read-only file system
["rbind","rro","rprivate"]
{"Propagation":"rprivate","ReadOnlyForceRecursive":true}
```

**`ReadOnlyForceRecursive`**, `rro`, and the write fails. The CLI checks the combination:

```console runnable
$ docker run --rm --mount type=bind,src=/home/learner/lab/b/tree,dst=/t,ro,bind-recursive=readonly alpine:3.22 true
invalid argument "type=bind,src=/home/learner/lab/b/tree,dst=/t,ro,bind-recursive=readonly" for "--mount" flag: option 'bind-recursive=readonly' requires 'bind-propagation=rprivate' to be specified in conjunction

Usage:  docker run [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker run --help' for more information
```

`bind-recursive=readonly` needs **`bind-propagation=rprivate`** as well, which the docs don't mention.

```console runnable
$ docker run --rm --mount type=bind,src=/home/learner/lab/b/tree,dst=/t,bind-recursive=readonly alpine:3.22 true; docker run --rm --mount type=bind,src=/home/learner/lab/b/tree,dst=/t,bind-nonrecursive alpine:3.22 sh -c 'grep -c " /t/inner " /proc/self/mountinfo'
invalid argument "type=bind,src=/home/learner/lab/b/tree,dst=/t,bind-recursive=readonly" for "--mount" flag: option 'bind-recursive=readonly' requires 'readonly' to be specified in conjunction

Usage:  docker run [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker run --help' for more information
invalid argument "type=bind,src=/home/learner/lab/b/tree,dst=/t,bind-nonrecursive" for "--mount" flag: bind-nonrecursive is deprecated, use bind-recursive=disabled instead

Usage:  docker run [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker run --help' for more information
```

- Without **`ro`**: `requires 'readonly' to be specified in conjunction`.
- **`bind-nonrecursive`**, the old option: **`deprecated, use bind-recursive=disabled instead`**, and refused.

What `r-rw` wrote went under the host's submount:

```console runnable
$ docker exec r-rw sh -c 'echo under the mount > /t/inner/hidden.txt'; ls /home/learner/lab/b/tree/inner; sudo umount /home/learner/lab/b/tree/inner; ls /home/learner/lab/b/tree/inner
hidden.txt
```

`ls` on the host shows nothing while the tmpfs is mounted. After `umount`, **`hidden.txt`**: the container wrote into the directory beneath the mount, where nothing on the host could see it.

## Propagation

"Bind propagation refers to whether or not mounts created within a given bind-mount can be propagated to replicas of that mount" (from the docs). "Bind propagation defaults to `rprivate` for both bind mounts and volumes. It is only configurable for bind mounts, and only on Linux host machines." The settings (from the docs):

- **`shared`**: "Sub-mounts of the original mount are exposed to replica mounts, and sub-mounts of replica mounts are also propagated to the original mount."
- **`slave`**: "similar to a shared mount, but only in one direction. If the original mount exposes a sub-mount, the replica mount can see it. However, if the replica mount exposes a sub-mount, the original mount cannot see it."
- **`private`**: "Sub-mounts within it are not exposed to replica mounts, and sub-mounts of replica mounts are not exposed to the original mount."
- **`rshared`**, **`rslave`**, **`rprivate`**: the same, extended "to and from mount points nested within any of the original or replica mount points". `rprivate` is the default.

> Mount propagation doesn't work with Docker Desktop.

(from the docs). On node1 it does. Three containers mount the same host directory:

```bash runnable
H=/home/learner/lab/b/host
docker run -d --name pdefault -v $H:/data alpine:3.22 sleep 1d
docker run -d --name pslave -v $H:/data:rslave alpine:3.22 sleep 1d
docker run -d --name pshared --privileged --mount type=bind,src=$H,dst=/data,bind-propagation=rshared alpine:3.22 sleep 1d
```

```console runnable
$ docker inspect -f '{{.Name}} Mode={{range .Mounts}}{{.Mode}} Propagation={{.Propagation}}{{end}}' pdefault pslave pshared
/pdefault Mode= Propagation=rprivate
/pslave Mode=rslave Propagation=rslave
/pshared Mode= Propagation=rshared
```

`-v …:rslave` puts the mode in **`Mode`** and **`Propagation`**; `--mount` only in `Propagation`.

```console runnable
$ C=$(docker inspect -f '{{.Id}}' pdefault); sudo jq -c '.mounts[] | select(.destination=="/data")' /var/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/$C/config.json; sudo jq -r .linux.rootfsPropagation /var/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/$C/config.json
{"destination":"/data","type":"bind","source":"/home/learner/lab/b/host","options":["rbind","rprivate"]}
null
```

**`["rbind","rprivate"]`** for the default, and `rootfsPropagation` unset.

```console runnable
$ C=$(docker inspect -f '{{.Id}}' pshared); sudo jq -c '.mounts[] | select(.destination=="/data")' /var/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/$C/config.json; sudo jq -r .linux.rootfsPropagation /var/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/$C/config.json
{"destination":"/data","type":"bind","source":"/home/learner/lab/b/host","options":["rbind","rshared"]}
shared
```

**`rshared`**, and Docker set the container's **`rootfsPropagation`** to **`shared`**: a shared mount inside a root that isn't shared wouldn't propagate. From the source, `daemon/oci_linux.go`:

```go
			pFlag := mountPropagationMap[m.Propagation]
			switch pFlag {
			case mount.SHARED, mount.RSHARED:
				if err := ensureShared(m.Source); err != nil {
					return err
				}
				rootpg := mountPropagationMap[s.Linux.RootfsPropagation]
				if rootpg != mount.SHARED && rootpg != mount.RSHARED {
					if s.Linux == nil {
						s.Linux = &specs.Linux{}
					}
					s.Linux.RootfsPropagation = mountPropagationReverseMap[mount.SHARED]
				}
```

`ensureShared` checks the source's mount on the host. node1's `/` is `shared:9` in its mountinfo, so `rshared` works under `~/lab`; on a host where it isn't, the container fails to start with **`is mounted on … but it is not a shared mount`**.

A mount made on the host, under the source:

```console runnable
$ sudo mount -t tmpfs -o size=1m labtmp /home/learner/lab/b/host/sub && echo 'on the host tmpfs' > /home/learner/lab/b/host/sub/note; for c in pdefault pslave pshared; do echo "$c: $(docker exec $c cat /data/sub/note 2>&1)"; done
pdefault: cat: can't open '/data/sub/note': No such file or directory
pslave: on the host tmpfs
pshared: on the host tmpfs
```

- **`pdefault`** (`rprivate`): **no**. It sees the empty directory under the new tmpfs.
- **`pslave`**, **`pshared`**: the host's new tmpfs.

A mount made in `pshared`, which has `CAP_SYS_ADMIN` from `--privileged`:

```console runnable
$ docker exec pshared sh -c 'mount -t tmpfs -o size=1m ctrtmp /data/fromctr && echo from the container > /data/fromctr/x'; grep ctrtmp /proc/self/mountinfo | cut -d' ' -f5,7-; cat /home/learner/lab/b/host/fromctr/x; for c in pdefault pslave; do echo "$c: $(docker exec $c cat /data/fromctr/x 2>&1)"; done
/home/learner/lab/b/host/fromctr shared:33 - tmpfs ctrtmp rw,size=1024k
from the container
pdefault: cat: can't open '/data/fromctr/x': No such file or directory
pslave: from the container
```

- On the host: the tmpfs **`ctrtmp`** is mounted at `~/lab/b/host/fromctr`, **`shared:33`**, and `x` is readable. It came back from the container.
- **`pslave`** sees it too: it went from the container to the host, then from the host to the slave.
- **`pdefault`**: no.

```console runnable
$ docker exec pslave sh -c 'mount -t tmpfs none /data/fromctr' ; echo "exit $?"
mount: permission denied (are you root?)
exit 1
```

`pslave` can't mount at all: **`permission denied`**. Mounting needs `CAP_SYS_ADMIN`, which a default container doesn't have (*Capabilities*, in [[security]]). Making a host mount visible to a container needs only `rslave`; making a container's mount visible to the host needs `rshared` and a privileged container.

The docs' examples:

```console runnable
$ docker run --rm --mount type=bind,src=.,dst=/project,ro,bind-propagation=rshared alpine:3.22 sh -c 'ls /project; grep " /project " /proc/self/mountinfo | cut -d" " -f5-7'
readme
/project ro,relatime shared:9
$ docker run --rm -v .:/project:ro,rshared alpine:3.22 ls /project
readme
```

Both work, on node1, with `.` as the source. The docs' other example mounts `target` at `/app` and again at `/app2` with `ro,rslave`, then says: "Now if you create `/app/foo/`, `/app2/foo/` also exists." That is true for any two mounts of the same directory, as the first section showed; propagation is about **mounts** created under them.

```console runnable
$ docker run --rm --mount type=bind,src=/home/learner/lab/b/proj,dst=/p,bind-propagation=rshared,ro alpine:3.22 true; docker run --rm -v /home/learner/lab/b/proj:/p:shared,rslave alpine:3.22 true
docker: Error response from daemon: invalid mode: shared,rslave

Run 'docker run --help' for more information
```

The first command, with one mode, runs and prints nothing. Two modes on one mount: **`invalid mode: shared,rslave`**.

```quiz
id: propagation
question: "A host agent mounts USB drives under `/media`. A container started with `-v /media:/media` should see each new drive. Which propagation does the mount need?"
options:
  - text: "rslave"
    correct: true
  - text: "The default"
    why: "The default rprivate shows only what was mounted when the container started."
  - text: "rshared, which also needs a privileged container"
    why: "rshared would work, but it also sends the container's mounts back to the host. One direction is enough."
explain: "rslave lets mounts made on the host appear in the container, and nothing goes back."
```

```command
id: rslave-cmd
question: Run `alpine:3.22` in the background, sleeping, with the host directory `/media` bind-mounted at `/media`, so that mounts made later under `/media` on the host appear in the container. Use `-v`.
accept:
  - docker run -d -v /media:/media:rslave alpine:3.22 sleep 1d
  - docker run -d -v /media:/media:slave alpine:3.22 sleep 1d
  - docker run -d -v /media:/media:rshared alpine:3.22 sleep 1d
pattern: '^docker (container )?run -d -v /media:/media:(rslave|slave|rshared) alpine:3\.22 sleep \S+$'
```

## Inside the daemon's root

A bind mount from Docker's own directory is treated apart:

```console runnable
$ docker run -d --name inroot -v /var/lib/docker/volumes:/vols:ro alpine:3.22 sleep 1d >/dev/null; docker inspect -f '{{range .Mounts}}{{.Source}} Propagation={{.Propagation}}{{end}}' inroot; docker run --rm --mount type=bind,src=/var/lib/docker/volumes,dst=/vols,bind-propagation=rprivate alpine:3.22 true
/var/lib/docker/volumes Propagation=rslave
docker: Error response from daemon: invalid mount config: must use either propagation mode "rslave" or "rshared" when mount source is within the daemon root, daemon root: "/var/lib/docker", bind mount source: "/var/lib/docker/volumes", propagation: "rprivate"

Run 'docker run --help' for more information
```

- **`/var/lib/docker/volumes`**, with no option: **`Propagation=rslave`**, not `rprivate`.
- **`bind-propagation=rprivate`**: refused, **`must use either propagation mode "rslave" or "rshared" when mount source is within the daemon root`**.

From the source, `daemon/volumes_linux.go`:

```go
// validateBindDaemonRoot ensures that if a given mountpoint's source is within
// the daemon root path, that the propagation is setup to prevent a container
// from holding private references to a mount within the daemon root, which
// can cause issues when the daemon attempts to remove the mountpoint.
func (daemon *Daemon) validateBindDaemonRoot(m mount.Mount) (bool, error) {
	if m.Type != mount.TypeBind {
		return false, nil
	}

	// check if the source is within the daemon root, or if the daemon root is within the source
	if !strings.HasPrefix(m.Source, daemon.root) && !strings.HasPrefix(daemon.root, m.Source) {
		return false, nil
	}

	if m.BindOptions == nil {
		return true, nil
	}

	switch m.BindOptions.Propagation {
	case mount.PropagationRSlave, mount.PropagationRShared, "":
		return m.BindOptions.Propagation == "", nil
	default:
	}

	return false, errdefs.InvalidParameter(errors.Errorf(`invalid mount config: must use either propagation mode "rslave" or "rshared" when mount source is within the daemon root, daemon root: %q, bind mount source: %q, propagation: %q`, daemon.root, m.Source, m.BindOptions.Propagation))
}
```

The comment says why: a private copy of a mount from the daemon's root would hold it in the container's mount namespace, and the daemon couldn't remove it later. `registerMountPoints` applies the answer (from the source, `daemon/volumes.go`):

```go
	// 3. Read bind mounts
	for _, b := range ctr.HostConfig.Binds {
		bind, err := parser.ParseMountRaw(b, ctr.HostConfig.VolumeDriver)
		if err != nil {
			return err
		}
		needsSlavePropagation, err := daemon.validateBindDaemonRoot(bind.Spec)
		if err != nil {
			return err
		}
		if needsSlavePropagation {
			bind.Propagation = mounttypes.PropagationRSlave
		}
```

## SELinux labels

"If you use SELinux, you can add the `z` or `Z` options to modify the SELinux label of the host file or directory being mounted into the container" (from the docs):

- **`z`**: "the bind mount content is shared among multiple containers."
- **`Z`**: "the bind mount content is private and unshared."

> Bind-mounting a system directory such as `/home` or `/usr` with the `Z` option renders your host machine inoperable and you may need to relabel the host machine files by hand.

(from the docs). node1 has no SELinux:

```console runnable
$ docker run --rm -v /home/learner/lab/b/proj:/p:z alpine:3.22 true && docker create --name zz -v /home/learner/lab/b/proj:/p:Z alpine:3.22 >/dev/null && docker inspect -f '{{range .Mounts}}Mode={{.Mode}}{{end}}' zz; docker run --rm --mount type=bind,src=/home/learner/lab/b/proj,dst=/p,z alpine:3.22 true
Mode=Z
invalid argument "type=bind,src=/home/learner/lab/b/proj,dst=/p,z" for "--mount" flag: invalid field 'z' must be a key=value pair

Usage:  docker run [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker run --help' for more information
```

- **`:z`**, **`:Z`**: accepted, and **`Mode=Z`** recorded. Without SELinux, nothing is relabeled.
- **`--mount …,z`**: **`invalid field 'z' must be a key=value pair`**. "It is not possible to modify the SELinux label using the `--mount` flag" (from the docs).

## In Compose

The short syntax is `-v`'s; the long syntax has `--mount`'s keys and a `bind` block:

```console runnable
$ cat compose.yaml; ls
services:
  frontend:
    image: alpine:3.22
    command: sleep 1d
    volumes:
      - ./static:/opt/app/static
      - type: bind
        source: ./app.conf
        target: /etc/app.conf
        read_only: true
      - type: bind
        source: ./src
        target: /src
        bind:
          create_host_path: true
          propagation: rslave
app.conf
compose.yaml
```

- **`./static:/opt/app/static`**: short syntax. "Relative paths should always begin with `.` or `..`" (from the Compose reference), resolved against the Compose file's directory.
- **`read_only: true`**.
- **`bind:`**: `propagation`, `create_host_path`, and `selinux` (`z` or `Z`).

Neither `static` nor `src` exists yet.

```console runnable
$ docker compose config | sed -n '/volumes:/,$p'
    volumes:
      - type: bind
        source: /home/learner/lab/b/app/static
        target: /opt/app/static
        bind: {}
      - type: bind
        source: /home/learner/lab/b/app/app.conf
        target: /etc/app.conf
        read_only: true
      - type: bind
        source: /home/learner/lab/b/app/src
        target: /src
        bind:
          propagation: rslave
networks:
  default:
    name: app_default
```

`docker compose config` turns every mount into the long syntax, with absolute paths. **`create_host_path: true`** is gone: it is the default.

```console runnable
$ docker compose --progress quiet up -d; ls; docker inspect -f '{{range .Mounts}}{{.Source}} -> {{.Destination}} RW={{.RW}} Propagation={{.Propagation}}{{println}}{{end}}' app-frontend-1
app.conf
compose.yaml
src
static
/home/learner/lab/b/app/src -> /src RW=true Propagation=rslave
/home/learner/lab/b/app/app.conf -> /etc/app.conf RW=false Propagation=rprivate
/home/learner/lab/b/app/static -> /opt/app/static RW=true Propagation=rprivate
```

- **`src`** and **`static`** were created on the host.
- **`app.conf`**: `RW=false`. **`src`**: `rslave`.

A long-syntax bind with a missing source, no `bind` block:

```console runnable
$ docker compose --progress quiet up -d; echo "exit $?"; ls
exit 0
app.conf
compose.yaml
missing
src
static
```

Exit 0, and **`missing`** was created. The Compose reference: "`create_host_path`: Creates a directory at the source path on host if there is nothing present. Defaults to `true`." Unlike `--mount`, a long-syntax bind in Compose creates the source unless told not to:

```console runnable
$ cat compose.yaml; docker compose config | sed -n '/volumes:/,/networks:/p'
services:
  frontend:
    image: alpine:3.22
    command: sleep 1d
    volumes:
      - type: bind
        source: ./absent
        target: /m
        bind:
          create_host_path: false
          selinux: z
    volumes:
      - type: bind
        source: /home/learner/lab/b/app/absent
        target: /m
        bind:
          selinux: z
          create_host_path: false
networks:
```

```console runnable
$ docker compose --progress quiet up -d; echo "exit $?"; ls
Error response from daemon: invalid mount config for type "bind": bind source path does not exist: /home/learner/lab/b/app/absent
exit 1
compose.yaml
```

**`bind source path does not exist`**, exit 1, and nothing created.

## In builds

"Bind mounts are also available for builds: you can bind mount source code from the host into the build container to test, lint, or compile a project" (from the docs). That is `RUN --mount=type=bind` in a Dockerfile, where the source is the build context, not the host: see [[buildkit-builds]].

## Practice

```task
id: bind-web
title: Serve host files, live
goal: |
  Create `~/lab/m06/site/index.html` containing `bind mount works`. Run `nginx:alpine` in the background as `bind-web`, published on port **8086**, with that folder bind-mounted **read-only** at `/usr/share/nginx/html` using `--mount`. Then change the file on the host to `edited on the host`, without touching the container.
checks:
  - name: nginx serves the edited file
    run: wget -qO- localhost:8086
    expect: edited on the host
    within: 20
  - name: The mount is a read-only bind mount
    run: docker inspect -f '{{range .Mounts}}{{.Type}}:{{.RW}}{{end}}' bind-web
    expect: bind:false
solution: |
  mkdir -p /home/learner/lab/m06/site
  echo 'bind mount works' > /home/learner/lab/m06/site/index.html
  docker run -d --name bind-web -p 8086:80 --mount type=bind,src=/home/learner/lab/m06/site,dst=/usr/share/nginx/html,ro nginx:alpine
  sleep 1
  echo 'edited on the host' > /home/learner/lab/m06/site/index.html
```

```task
id: mount-exit
title: A mount that fails loudly
goal: |
  Try to bind-mount the missing host folder `~/lab/m06/nope` at `/x` of a throwaway `alpine:3.22` container using `--mount`, and write the exit code of that `docker run` into `~/lab/m06/mount-exit.txt`.
hints:
  - "`docker run --rm --mount type=bind,src=/home/learner/lab/m06/nope,dst=/x alpine:3.22 true; echo $? > ~/lab/m06/mount-exit.txt`"
setup: mkdir -p /home/learner/lab/m06 && rm -rf /home/learner/lab/m06/nope
checks:
  - name: The exit code was 125
    run: cat /home/learner/lab/m06/mount-exit.txt
    expect: "125"
  - name: Docker did not create the folder
    run: test -e /home/learner/lab/m06/nope && echo exists || echo absent
    expect: absent
solution: |
  docker run --rm --mount type=bind,src=/home/learner/lab/m06/nope,dst=/x alpine:3.22 true; echo $? > /home/learner/lab/m06/mount-exit.txt
```

```task
id: fresh-config
title: The config the container never saw
goal: |
  The button below starts `cfgapp`, which prints `/etc/app.conf` every two seconds from a bind-mounted file, `~/lab/m06/cfg/app.conf`. Change the setting on the host to `mode=fast` with `sed -i`, then make sure the container sees **`mode=fast`**. Keep the container's name and its bind mount of that file.
hints:
  - "`sed -i` writes a new file and renames it: the container still holds the old inode."
  - "A restart mounts the file again."
setup: |
  docker rm -f cfgapp >/dev/null 2>&1
  mkdir -p /home/learner/lab/m06/cfg
  echo 'mode=slow' > /home/learner/lab/m06/cfg/app.conf
  docker run -d --name cfgapp -v /home/learner/lab/m06/cfg/app.conf:/etc/app.conf:ro alpine:3.22 sh -c 'while true; do cat /etc/app.conf; sleep 2; done' >/dev/null
checks:
  - name: The host file says mode=fast
    run: cat /home/learner/lab/m06/cfg/app.conf
    expect: mode=fast
  - name: cfgapp reads mode=fast
    run: docker exec cfgapp cat /etc/app.conf
    expect: mode=fast
    within: 10
  - name: It is still a bind mount of the file
    run: docker inspect -f '{{range .Mounts}}{{.Type}} {{.Source}}{{end}}' cfgapp
    expect: bind /home/learner/lab/m06/cfg/app.conf
solution: |
  sed -i 's/mode=slow/mode=fast/' /home/learner/lab/m06/cfg/app.conf
  docker restart cfgapp
```

```exercise
id: dev-script
title: A development server script
prompt: |
  Write `dev.sh`, a script you run from a project folder. It serves that folder's `public` subfolder with `nginx:alpine`, **read-only**, as a background container named `dev-web` on port **8090**, replacing any earlier `dev-web`. In a folder without `public`, the `docker run` must **fail** instead of creating an empty `public`.

  The checker runs it from `~/lab/m06/proj`, edits a file, then runs it from a folder with no `public`.
file: /home/learner/lab/m06/dev.sh
lang: shell
starter: |
  #!/bin/sh
  # serve ./public with nginx:alpine as dev-web on port 8090
lint:
  - name: Uses --mount for the bind mount
    match: '--mount[ =]type=bind'
  - name: Mounts it read-only
    match: 'type=bind,[^ ]*(,ro|,readonly)'
before: |
  docker rm -f dev-web >/dev/null 2>&1
  rm -rf /home/learner/lab/m06/proj /home/learner/lab/m06/empty-proj
  mkdir -p /home/learner/lab/m06/proj/public /home/learner/lab/m06/empty-proj
  echo '<h1>dev</h1>' > /home/learner/lab/m06/proj/public/index.html
checks:
  - name: From the project folder, it serves public/index.html
    run: cd /home/learner/lab/m06/proj && sh /home/learner/lab/m06/dev.sh >/dev/null 2>&1; sleep 1; wget -qO- localhost:8090
    expect: <h1>dev</h1>
  - name: Edits on the host show up without a restart
    run: echo '<h1>edited</h1>' > /home/learner/lab/m06/proj/public/index.html; wget -qO- localhost:8090
    expect: <h1>edited</h1>
  - name: The mount is a read-only bind mount
    run: docker inspect -f '{{range .Mounts}}{{.Type}}:{{.RW}}{{end}}' dev-web
    expect: bind:false
  - name: Without a public folder, nothing is created
    run: cd /home/learner/lab/m06/empty-proj && sh /home/learner/lab/m06/dev.sh >/dev/null 2>&1; test -e public && echo created || echo refused
    expect: refused
solution: |
  #!/bin/sh
  # serve ./public with nginx:alpine as dev-web on port 8090
  docker rm -f dev-web >/dev/null 2>&1
  docker run -d --name dev-web -p 8090:80 \
    --mount type=bind,src="$(pwd)/public",dst=/usr/share/nginx/html,ro \
    nginx:alpine
```

```mistakes Common mistakes
- **Writable bind mounts of important host folders.** The container's root can change your files. Use `ro`.
- **Typos in `-v` host paths.** They create empty directories, without an error. `--mount` fails.
- **Bind-mounting a file that doesn't exist yet with `-v`.** It becomes a directory, on the host and in the container.
- **Writing a relative path without `./`.** `-v data:/data` is a volume named `data`.
- **Mounting a single file that a program on the host replaces.** The container keeps the old inode; mount the directory, or restart.
- **Bind-mounting over a folder the image needs**, such as `/bin` or a config folder. The image's files are hidden, not copied.
- **Checking `Mode` for read-only.** `--mount` leaves it empty; `RW` is the field.
- **Expecting a host mount to appear in a running container.** The default `rprivate` never shows it; use `rslave`.
- **Using `Z` on a system directory on an SELinux host.** It relabels the host's files.
- **Using bind mounts for production data.** They tie the container to one host's folder layout. Use volumes.
```
