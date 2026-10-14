---
id: user-workdir-hostname-labels
title: User, working directory, hostname, and labels
summary: A container also has an identity. Choose which user its process runs as (and see why a bare `-u 1000` lands in root's group) and the umask its new files are created with, where it starts and who owns a directory Docker creates, what it calls itself and what Docker checks, and attach labels to find, filter and prune containers by what they are rather than by name.
minutes: 33
objectives:
  - Run a container's process as another user with every form of `-u`, read the resulting UID, GID and groups, and add groups with `--group-add`
  - Explain how the daemon resolves users from the image's own `/etc/passwd` and `/etc/group`, and the errors for missing names and out-of-range IDs
  - Set the umask a container creates files and directories with, and convert the decimal value `inspect` reports back to the octal that was typed
  - Set the working directory with `-w`, and know who owns a directory Docker creates and what `docker exec -w` does differently
  - Set the hostname and domain name, see where they live, and know what `--network host` and `--uts host` change
  - Attach labels on the command line and from a file, inherit and override image labels, and filter, format and prune by label
sources:
  - title: "Running containers: user"
    url: https://docs.docker.com/engine/containers/run/#user
  - title: "Running containers: working directory"
    url: https://docs.docker.com/engine/containers/run/#working-directory
  - title: "docker container run: --label"
    url: https://docs.docker.com/reference/cli/docker/container/run/#label
  - title: Docker object labels
    url: https://docs.docker.com/engine/manage-resources/labels/
  - title: Filter commands
    url: https://docs.docker.com/engine/cli/filter/
resources:
  - title: "moby/sys: user/user.go"
    url: https://github.com/moby/sys/blob/user/v0.4.1/user/user.go
    kind: reference
    note: "The parser behind -u, --group-add and docker exec -u: names, numbers, groups and the ID range."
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

"The default user within a container is root (uid = 0). You can set a default user to run the first process with the Dockerfile USER instruction. When starting a container, you can override the USER instruction by passing the -u option" (from the docs, *Running containers*).

```console runnable
$ docker run --rm alpine:3.22 id; docker image inspect -f '{{.RepoTags}} User={{json .Config.User}} WorkingDir={{json .Config.WorkingDir}}' alpine:3.22 nginx:alpine busybox
uid=0(root) gid=0(root) groups=0(root),0(root),1(bin),2(daemon),3(sys),4(adm),6(disk),10(wheel),11(floppy),20(dialout),26(tape),27(video)
[alpine:3.22] User="" WorkingDir="/"
[nginx:alpine] User="" WorkingDir="/"
[busybox:latest] User="" WorkingDir=""
```

- **`uid=0(root) gid=0(root)`**: none of the three images sets a user, so the process is root inside the container.
- **`groups=0(root),0(root),1(bin),…`**: root's supplementary groups, read from the image's `/etc/group`. Group 0 appears twice; the source below shows why.
- **`User=""`**: the image's `USER`, empty for all three. `WorkingDir` is `"/"` for alpine and nginx, and empty for busybox, which means the same: the process starts in `/`.

The names come from the image's own files, not the node's:

```console runnable
$ docker run --rm alpine:3.22 grep -E '^(root|daemon|nobody):' /etc/passwd; docker run --rm alpine:3.22 grep -E '^(root|bin|daemon|wheel|audio|nogroup|nobody):' /etc/group
root:x:0:0:root:/root:/bin/sh
daemon:x:2:2:daemon:/sbin:/sbin/nologin
nobody:x:65534:65534:nobody:/:/sbin/nologin
root:x:0:root
bin:x:1:root,bin,daemon
daemon:x:2:root,bin,daemon
wheel:x:10:root
audio:x:18:
nogroup:x:65533:
nobody:x:65534:
```

- **`root:x:0:0:root:/root:/bin/sh`**: name, password placeholder, UID, GID, comment, home, shell.
- **`daemon:x:2:2:…:/sbin:…`**: a home of `/sbin`, which turns up again below.
- **`bin:x:1:root,bin,daemon`**: the last field lists the members. `root` is listed in `root`, `bin`, `daemon` and `wheel`, so those become its supplementary groups.

### The forms of -u

"`--user=[ user | user:group | uid | uid:gid | user:gid | uid:group ]`" (from the docs). Each one, on the same image:

```console runnable
$ for u in root 0 root:root nobody 1000 1000:1000 nobody:1000 1000:audio; do printf '%-12s ' $u; docker run --rm -u $u alpine:3.22 id; done
root         uid=0(root) gid=0(root) groups=0(root),0(root),1(bin),2(daemon),3(sys),4(adm),6(disk),10(wheel),11(floppy),20(dialout),26(tape),27(video)
0            uid=0(root) gid=0(root) groups=0(root),0(root),1(bin),2(daemon),3(sys),4(adm),6(disk),10(wheel),11(floppy),20(dialout),26(tape),27(video)
root:root    uid=0(root) gid=0(root) groups=0(root)
nobody       uid=65534(nobody) gid=65534(nobody) groups=65534(nobody)
1000         uid=1000 gid=0(root) groups=0(root)
1000:1000    uid=1000 gid=1000 groups=1000
nobody:1000  uid=65534(nobody) gid=1000 groups=1000
1000:audio   uid=1000 gid=18(audio) groups=18(audio)
```

- **`root`** and **`0`**: the same. A number is looked up in `/etc/passwd` too, and here it matches `root`, so the groups come along.
- **`root:root`**: no supplementary groups. Giving a group explicitly turns off the lookup of the user's other groups.
- **`nobody`**: UID and GID both come from `nobody`'s passwd line.
- **`1000`**: no such user in the image, and the process gets **`gid=0(root)`**. A numeric UID without a group keeps the default GID, which is root's group.
- **`1000:1000`**: give the group too, and the process has no tie to root's group.
- **`nobody:1000`**, **`1000:audio`**: names and numbers mix freely; a group name must exist in `/etc/group`.

The daemon resolves this itself, before the runtime starts anything (from the source, moby `daemon/oci_linux.go`):

```go
func getUser(c *container.Container, username string) (specs.User, error) {
	var usr specs.User
	passwdPath, err := resourcePath(c, user.GetPasswdPath)
	if err != nil {
		return usr, err
	}
	groupPath, err := resourcePath(c, user.GetGroupPath)
	if err != nil {
		return usr, err
	}
	execUser, err := user.GetExecUserPath(username, nil, passwdPath, groupPath)
	if err != nil {
		return usr, err
	}
	usr.UID = uint32(execUser.Uid)
	usr.GID = uint32(execUser.Gid)
	usr.AdditionalGids = []uint32{usr.GID}

	var addGroups []int
	if len(c.HostConfig.GroupAdd) > 0 {
		addGroups, err = user.GetAdditionalGroupsPath(c.HostConfig.GroupAdd, groupPath)
		if err != nil {
			return usr, err
		}
	}
	for _, g := range append(execUser.Sgids, addGroups...) {
		usr.AdditionalGids = append(usr.AdditionalGids, uint32(g))
	}
	return usr, nil
```

- `user.GetExecUserPath` reads the container's own `/etc/passwd` and `/etc/group`, inside its root filesystem.
- `AdditionalGids` starts with the primary GID, then appends the supplementary groups, which for root already include 0. That is the doubled `0(root)`.
- `GroupAdd` is `--group-add`, below.

In the parser (from the source, moby/sys `user/user.go`), a UID with no passwd entry keeps only the UID:

```go
	var matchedUserName string
	if len(users) > 0 {
		// First match wins, even if there's more than one matching entry.
		matchedUserName = users[0].Name
		user.Uid = users[0].Uid
		user.Gid = users[0].Gid
		user.Home = users[0].Home
	} else if userArg != "" {
		// If we can't find a user with the given username, the only other valid
		// option is if it's a numeric username with no associated entry in passwd.

		if !isUID {
			// Not numeric.
			return nil, fmt.Errorf("unable to find user %s: %w", userArg, ErrNoPasswdEntries)
		}
		user.Uid = uidArg
	}
```

and the group lookup only runs for an explicit group or a matched name:

```go
		// Only start modifying user.Gid if it is in explicit form.
		if groupArg != "" {
			if len(groups) > 0 {
				// First match wins, even if there's more than one matching entry.
				user.Gid = groups[0].Gid
			} else {
				// If we can't find a group with the given name, the only other valid
				// option is if it's a numeric group name with no associated entry in group.

				if !isGID {
					// Not numeric.
					return nil, fmt.Errorf("unable to find group %s: %w", groupArg, ErrNoGroupEntries)
				}
				user.Gid = gidArg
			}
		} else if len(groups) > 0 {
			// Supplementary group ids only make sense if in the implicit form.
			user.Sgids = make([]int, len(groups))
			for i, group := range groups {
				user.Sgids[i] = group.Gid
			}
		}
	}

	return user, nil
```

### When the user does not exist

```console runnable
$ docker run --name nouser -u appuser alpine:3.22 id; echo "exit $?"; docker ps -a --filter name=nouser --format '{{.Names}}: {{.Status}}'; docker run --rm -u 1000:appgroup alpine:3.22 id; docker run --rm -u 2147483648 alpine:3.22 id; docker run --rm -u 2147483647 alpine:3.22 id
docker: Error response from daemon: unable to find user appuser: no matching entries in passwd file

Run 'docker run --help' for more information
exit 125
nouser: Created
docker: Error response from daemon: unable to find group appgroup: no matching entries in group file

Run 'docker run --help' for more information
docker: Error response from daemon: uids and gids must be in range 0-2147483647

Run 'docker run --help' for more information
uid=2147483647 gid=0(root) groups=0(root)
```

- **`unable to find user appuser: no matching entries in passwd file`**, exit 125: a name must exist in the image. Note **`nouser: Created`**: the container was created, and failed at start.
- **`unable to find group appgroup: no matching entries in group file`**: the same for a group name.
- **`uids and gids must be in range 0-2147483647`**: "If you pass a numeric user ID, it must be in the range of 0-2147483647" (from the docs). The parser enforces it:

```go
// parseNumeric parses the given UID or GID value to an integer and within
// the minID - maxID range.
//
// While the Linux kernel allows the max UID to be MaxUint32 - 2,
// and the OCI Runtime Spec has no definition about the max UID, we require
// the UID to be <= MaxInt32.
//
// See https://github.com/containerd/containerd/commit/de1341c201ffb0effebbf51d00376181968c8779
func parseNumeric(val string) (int, bool, error) {
	if val == "" {
		return 0, false, nil
	}
	id, err := strconv.Atoi(val)
	if err != nil {
		if errors.Is(err, strconv.ErrSyntax) {
			// Discard the error, because non-numeric values are expected
			// when passing a username or group-name.
			return 0, false, nil
		}
		if errors.Is(err, strconv.ErrRange) {
			return 0, true, ErrRange
		}
		// Other errors ("invalid base", "invalid bit size"); should never
		// happen with strconv.Atoi.
		return 0, false, err
	}
	if id < minID || id > maxID {
		return 0, true, ErrRange
	}
	return id, true, nil
}
```

- **`uid=2147483647`**: the largest allowed works.

### HOME follows the user

```console runnable
$ for u in root daemon nobody 1000; do docker run --rm -u $u alpine:3.22 sh -c 'echo "$(id -u) HOME=$HOME"'; done
0 HOME=/root
2 HOME=/sbin
65534 HOME=/
1000 HOME=/
```

- **`0 HOME=/root`**, **`2 HOME=/sbin`**, **`65534 HOME=/`**: the home field of each passwd line.
- **`1000 HOME=/`**: no passwd line, so no home. The runtime sets `HOME` when the environment has none (see *Environment variables*).

### Extra groups

`--group-add` adds supplementary groups, by name or number:

```console runnable
$ docker run --rm -u 1000 --group-add 10 --group-add audio alpine:3.22 id; docker run --rm --group-add nosuch alpine:3.22 id
uid=1000 gid=0(root) groups=0(root),10(wheel),18(audio)
docker: Error response from daemon: unable to find group nosuch: no matching entries in group file

Run 'docker run --help' for more information
```

- **`groups=0(root),10(wheel),18(audio)`**: group 0 from the bare `1000`, then the two added.
- **`unable to find group nosuch`**: names must exist in the image's `/etc/group`. A number needs no entry.

### What a non-root process can write

```console runnable
$ docker run --rm -u 1000 alpine:3.22 sh -c 'ls -ld / /tmp; touch /x; touch /tmp/x && ls -ln /tmp/x'
drwxr-xr-x    1 root     root          4096 Oct  5 18:06 /
drwxrwxrwt    2 root     root          4096 Sep 17 17:35 /tmp
touch: /x: Permission denied
-rw-r--r--    1 1000     0                0 Oct  5 18:06 /tmp/x
```

- **`drwxr-xr-x … root root … /`**: only root can create files in `/`, so **`touch: /x: Permission denied`**.
- **`drwxrwxrwt … /tmp`**: everyone can write to `/tmp` (the `t` is the sticky bit: only a file's owner may delete it).
- **`-rw-r--r-- 1 1000 0 … /tmp/x`**: the file belongs to UID 1000 and GID **0**, the group a bare `-u 1000` runs with.

A non-root container usually needs its data directories prepared for its user. [[security]] builds images that run as non-root properly; this lesson overrides the user at run time.

```quiz
id: user-by-name
question: "`docker run -u appuser myimage` fails with `unable to find user appuser`. Which fix works without rebuilding the image, and leaves the process outside root's group?"
options:
  - text: "`-u appuser:appuser`"
    why: "Both names are still looked up in the image's files, and neither exists."
  - text: "`-u 1000:1000`"
    correct: true
  - text: "`-u 1000`"
    why: "It starts, but as `gid=0(root)`, the default group."
  - text: "`-e USER=appuser`"
    why: "An environment variable does not change the process's user."
explain: "Numbers need no passwd or group entry. Without the `:1000`, the process keeps GID 0."
```

### The umask those permissions come from

The file created in `/tmp` above came out `-rw-r--r--`, and that is not the image's choice. A new
file starts from mode `666` and a new directory from `777`; the **umask** is the set of bits taken
away from that. The default is `0022`, which clears write for group and other, so `666` becomes
`644` and `777` becomes `755`. A file never gains the execute bit this way, which is why the file
is `644` while the directory beside it is `755`.

`--umask` sets it for the container:

```console runnable
$ docker run --rm -u 1000 alpine:3.22 sh -c 'echo "umask=$(umask)"; touch /tmp/x; ls -ln /tmp/x'
umask=0022
-rw-r--r--    1 1000     0                0 Oct  8 02:17 /tmp/x
$ docker run --rm -u 1000 --umask 0077 alpine:3.22 sh -c 'echo "umask=$(umask)"; touch /tmp/x; ls -ln /tmp/x'
umask=0077
-rw-------    1 1000     0                0 Oct  8 02:17 /tmp/x
```

Directories follow the same subtraction, from `777`, and a `0000` umask takes nothing away:

```console runnable
$ docker run --rm --umask 0077 alpine:3.22 sh -c 'touch /tmp/f; mkdir /tmp/d; ls -ld /tmp/f /tmp/d'
drwx------    2 root     root          4096 Oct  8 02:13 /tmp/d
-rw-------    1 root     root             0 Oct  8 02:13 /tmp/f
$ docker run --rm --umask 0000 alpine:3.22 sh -c 'touch /tmp/f; ls -l /tmp/f'
-rw-rw-rw-    1 root     root             0 Oct  8 02:13 /tmp/f
```

`0077` is the value to reach for when a container writes into a volume that other containers also
mount: nothing it creates is readable outside its own user. `0000` makes every new file
world-writable, which is not something to ship.

It belongs to the container, not to its first process, so `docker exec` runs with it too:

```console runnable
$ docker run -d --name umd --umask 0077 alpine:3.22 sleep 60
$ docker exec umd sh -c 'echo "exec umask=$(umask)"; touch /tmp/e; ls -l /tmp/e'
exec umask=0077
-rw-------    1 root     root             0 Oct  8 02:17 /tmp/e
```

The value is read as octal and only as octal, and `inspect` reports the parsed number in decimal -
`0027` octal is 23, so the field reads nothing like what was typed:

```console runnable
$ docker run --rm --umask 0o77 alpine:3.22 true
invalid argument "0o77" for "--umask" flag: strconv.ParseUint: parsing "0o77": invalid syntax
$ docker create --name um --umask 0027 alpine:3.22 true >/dev/null && docker inspect um | grep -i umask
            "Umask": 23,
```

Convert before comparing: a `644` file came from `0022`, which `inspect` stores as 18.

## Where the process starts

"The default working directory for running binaries within a container is the root directory (/). The default working directory of an image is set using the Dockerfile WORKDIR command. You can override the default working directory for an image using the -w (or --workdir) flag" (from the docs).

```console runnable
$ docker run --rm -w /work alpine:3.22 pwd; docker run --rm -u 1000 -w /work alpine:3.22 sh -c 'pwd; ls -ld /work; touch x'
/work
/work
drwxr-xr-x    2 root     root          4096 Oct  5 18:06 /work
touch: x: Permission denied
```

- **`/work`**: the directory did not exist in alpine, and Docker created it. "If the directory doesn't already exist in the container, it's created" (from the docs).
- **`drwxr-xr-x … root root … /work`**: created for root, mode 755, even though the process runs as 1000.
- **`touch: x: Permission denied`**: so user 1000 cannot write in its own working directory.

The daemon creates it just before the start, with the owner of the container's root (from the source, `daemon/oci_linux.go` and `daemon/container/container.go`):

```go
		if err := c.SetupWorkingDirectory(daemon.idMapping.RootPair()); err != nil {
			return err
		}
		cwd := c.Config.WorkingDir
		if cwd == "" {
			cwd = "/"
		}
```

```go
// SetupWorkingDirectory sets up the container's working directory as set in container.Config.WorkingDir
func (container *Container) SetupWorkingDirectory(uid int, gid int) error {
	if container.Config.WorkingDir == "" {
		return nil
	}

	workdir := filepath.Clean(container.Config.WorkingDir)
	pth, err := container.GetResourcePath(workdir)
	if err != nil {
		return err
	}

	if err := user.MkdirAllAndChown(pth, 0o755, uid, gid, user.WithOnlyNew); err != nil {
		pthInfo, err2 := os.Stat(pth)
		if err2 == nil && pthInfo != nil && !pthInfo.IsDir() {
			return errors.Errorf("Cannot mkdir: %s is not a directory", container.Config.WorkingDir)
		}

		return err
	}

	return nil
}
```

`RootPair()` is root, or the remapped root with user namespaces (*User namespace remapping*, [[engine-hardening]]). `WithOnlyNew` changes the owner only of directories it creates.

```console runnable
$ docker run --rm -w work alpine:3.22 pwd; docker run --rm -w /etc/passwd alpine:3.22 pwd; docker run --rm -w /srv/../tmp/ alpine:3.22 pwd
docker: Error response from daemon: the working directory 'work' is invalid, it needs to be an absolute path

Run 'docker run --help' for more information
docker: Error response from daemon: Cannot mkdir: /etc/passwd is not a directory

Run 'docker run --help' for more information
/tmp
```

- **`the working directory 'work' is invalid, it needs to be an absolute path`**: refused at create time:

```go
// translateWorkingDir translates the working-dir for the target platform,
// and returns an error if the given path is not an absolute path.
func translateWorkingDir(config *containertypes.Config) error {
	if config.WorkingDir == "" {
		return nil
	}
	wd := filepath.FromSlash(config.WorkingDir) // Ensure in platform semantics
	if !filepath.IsAbs(wd) && !strings.HasPrefix(wd, string(os.PathSeparator)) {
		return fmt.Errorf("the working directory '%s' is invalid, it needs to be an absolute path", config.WorkingDir)
	}
	config.WorkingDir = filepath.Clean(wd)
	return nil
}
```

- **`Cannot mkdir: /etc/passwd is not a directory`**: the path exists as a file; the error from `SetupWorkingDirectory` above.
- **`/tmp`**: `/srv/../tmp/` is cleaned by `filepath.Clean` to `/tmp`.

```console runnable
$ docker run -d --name wd -w /srv/app alpine:3.22 sleep 1d > /dev/null; docker inspect -f '{{.Config.WorkingDir}}' wd; docker diff wd; docker exec wd pwd; docker exec -w /tmp wd pwd; docker exec -w /nowhere wd pwd; echo "exit $?"
/srv/app
C /srv
A /srv/app
/srv/app
/tmp
OCI runtime exec failed: exec failed: unable to start container process: chdir to cwd ("/nowhere") set in config.json failed: no such file or directory
exit 127
```

- **`/srv/app`**: `.Config.WorkingDir`.
- **`C /srv`**, **`A /srv/app`**: `docker diff` shows the directory Docker added to the container's layer, and the changed parent.
- **`docker exec wd pwd`** starts in `/srv/app` too: an exec inherits the container's working directory. `-w /tmp` overrides it for one exec.
- **`chdir to cwd ("/nowhere") set in config.json failed`**, exit 127: `docker exec -w` does **not** create a missing directory. Only the container's working directory is created, at start.

```console runnable
$ docker exec -u 1000 wd id; docker exec -u appuser wd id; echo "exit $?"; docker exec -u nobody wd sh -c 'touch /srv/app/f'
uid=1000 gid=0(root) groups=0(root)
Error response from daemon: unable to find user appuser: no matching entries in passwd file
exit 1
touch: /srv/app/f: Permission denied
```

- **`uid=1000 gid=0(root)`**: `docker exec -u` resolves users the same way.
- **`unable to find user appuser`**, exit 1 for exec (125 for run).
- **`touch: /srv/app/f: Permission denied`**: the working directory belongs to root.

`docker exec -u 0` is the usual way into a container that runs as someone else, for debugging.

```quiz
id: workdir-owner
question: "You run `docker run -u 1000 -w /app/data myimage`, and `/app/data` does not exist in the image. What happens when the process writes a file in its working directory?"
options:
  - text: It works, Docker creates the directory for user 1000
    why: "`SetupWorkingDirectory` receives the root pair, not the container's user."
  - text: It fails, Docker created the directory owned by root
    correct: true
  - text: Docker refuses to start the container
    why: "A missing working directory is created; only a relative path or an existing file is refused."
  - text: The file is written to `/` instead
    why: "The process starts in `/app/data`, as `pwd` would show."
explain: "Docker creates a missing working directory as root, mode 755. A non-root process cannot write there."
```

## What it calls itself

The hostname belongs to the container's UTS namespace ([[under-the-hood]], *Namespaces by hand*). By default it is the short ID:

```console runnable
$ docker run -d --name named alpine:3.22 sleep 1d > /dev/null; docker inspect -f '{{.Id}}' named | cut -c1-12; docker exec named sh -c 'hostname; cat /etc/hostname; echo $HOSTNAME; uname -n'
f09a599e9cb4
f09a599e9cb4
f09a599e9cb4
f09a599e9cb4
f09a599e9cb4
```

- **`f09a599e9cb4`**, five times: the first 12 characters of the ID, then `hostname`, `/etc/hostname`, `$HOSTNAME` and `uname -n` all agree.

```go
	if config.Hostname == "" {
		if hostConfig.NetworkMode.IsHost() {
			config.Hostname, err = os.Hostname()
			if err != nil {
				return nil, errdefs.System(err)
			}
		} else {
			// default hostname is the container's short-ID
			config.Hostname = id[:12]
		}
	}
```

(from the source, `daemon/container.go`). With `--network host`, the default is the host's hostname instead.

```console runnable
$ docker exec named sh -c 'grep -E " /etc/(hostname|hosts|resolv.conf) " /proc/1/mountinfo' | cut -d' ' -f5; docker inspect -f '{{.HostnamePath}}' named | sed 's/[0-9a-f]\{64\}/<id>/'; docker exec named hostname other
/etc/hostname
/etc/hosts
/etc/resolv.conf
/var/lib/docker/containers/<id>/hostname
hostname: sethostname: Operation not permitted
```

- **`/etc/hostname`**, **`/etc/hosts`**, **`/etc/resolv.conf`**: all three are separate mounts in the container, files Docker writes per container.
- **`/var/lib/docker/containers/<id>/hostname`**: `HostnamePath`, the file on the node behind `/etc/hostname`.
- **`hostname: sethostname: Operation not permitted`**: changing it from inside needs `CAP_SYS_ADMIN`, which a container does not have by default.

`--hostname` (`-h`) and `--domainname` set them at creation:

```console runnable
$ docker run --rm --hostname api-1 --domainname example.test alpine:3.22 sh -c 'hostname; cat /proc/sys/kernel/domainname; echo $HOSTNAME; grep api-1 /etc/hosts'
api-1
example.test
api-1
172.17.0.4	api-1.example.test api-1
```

- **`api-1`**: the hostname, and `$HOSTNAME`.
- **`example.test`**: the NIS domain name, in `/proc/sys/kernel/domainname`.
- **`172.17.0.4	api-1.example.test api-1`**: Docker adds the container's own address to its `/etc/hosts`, with both names.

The hostname is the container's view of itself. How **other** containers find it is a question of container names and network aliases, in [[networking]].

### Sharing the host's

```console runnable
$ docker run --rm --network host alpine:3.22 hostname; docker run --rm --network host --hostname box alpine:3.22 hostname; docker run --rm --uts host --hostname box alpine:3.22 hostname
node1
box
docker: Error response from daemon: conflicting options: hostname and the UTS mode

Run 'docker run --help' for more information
```

- **`node1`**: `--network host` without `--hostname` takes the host's name.
- **`box`**: with `--network host`, the container still has its own UTS namespace: "By default, all containers, including those with --network=host, have their own UTS namespace" (from the docs).
- **`conflicting options: hostname and the UTS mode`**: `--uts host` shares the host's namespace, and "Docker disallows combining the --hostname and --domainname flags with --uts=host" (from the docs):

```go
func validateNetMode(c *container.Config, hc *container.HostConfig) error {
	err := validateNetContainerMode(c, hc)
	if err != nil {
		return err
	}
	if hc.UTSMode.IsHost() && c.Hostname != "" {
		return validationError("conflicting options: hostname and the UTS mode")
	}
	if hc.NetworkMode.IsHost() && len(hc.Links) > 0 {
		return validationError("conflicting options: host type networking can't be used with links. This would result in undefined behavior")
	}
	return nil
}
```

### What Docker checks

```console runnable
$ docker run --rm --hostname 'bad_name!' alpine:3.22 hostname; for n in 64 65; do docker run --rm --hostname $(printf 'h%.0s' $(seq 1 $n)) alpine:3.22 sh -c 'hostname | wc -c'; done
bad_name!
65
docker: Error response from daemon: hostname "hhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhhh" is too long (maximum 64 bytes)

Run 'docker run --help' for more information
```

- **`bad_name!`**: accepted. Docker does not check that the name is a valid DNS name.
- **`65`**: 64 characters, plus the newline `wc -c` counts.
- **`is too long (maximum 64 bytes)`**: the only check:

```go
// maxHostnameLen is the maximum length (in bytes) of a container hostname on
// Linux, as defined by HOST_NAME_MAX (include/uapi/linux/limits.h).
const maxHostnameLen = 64

// verifyPlatformContainerSettings performs platform-specific validation of the
// hostconfig and config structures.
func verifyPlatformContainerSettings(daemon *Daemon, daemonCfg *configStore, hostConfig *containertypes.HostConfig, config *containertypes.Config, update bool) (warnings []string, _ error) {
	if runtime.GOOS == "linux" && config != nil && len(config.Hostname) > maxHostnameLen {
		return warnings, errors.Errorf("hostname %q is too long (maximum %d bytes)", config.Hostname, maxHostnameLen)
	}
```

```quiz
id: hostname-reach
question: "A container runs with `--hostname db`. Another container on the same user-defined network runs `ping db`. What decides whether it resolves?"
options:
  - text: The hostname; Docker registers it in DNS
    why: "The hostname only lives in the container's UTS namespace and its own `/etc/hosts`."
  - text: The container's name or a network alias
    correct: true
  - text: "`/etc/hostname` on the node"
    why: "That file is just what the container sees as `/etc/hostname`."
  - text: "`--domainname`"
    why: "It sets the NIS domain name inside the container, nothing more."
explain: "Docker's embedded DNS answers container names and aliases, covered in [[networking]]."
```

## Labels

"Labels are a mechanism for applying metadata to Docker objects", on images, containers, local daemons, volumes, networks, Swarm nodes and services (from the docs, *Docker object labels*). Docker itself does nothing with them; they let you and your tools find and group things.

```console runnable
$ docker run -d --name meta-demo -l my-label --label tier=backend --label tier=frontend --label owner=learner alpine:3.22 sleep 1d > /dev/null; docker inspect -f '{{json .Config.Labels}}' meta-demo; docker exec meta-demo env | grep -c -i tier
{"my-label":"","owner":"learner","tier":"frontend"}
0
```

- **`"my-label":""`**: `-l my-label` with no value. "The my-label key doesn't specify a value so the label defaults to an empty string" (from the docs).
- **`"tier":"frontend"`**: `tier` was given twice. "If you specify labels with identical keys but different values, each subsequent value overwrites the previous" (from the docs).
- **`0`**: "Unlike environment variables, labels are not visible to processes running inside a container" (from the docs).

### From a file

The docs' own example of a label file:

```console runnable
$ printf '%s\n' 'com.example.label1="a label"' '' '# this is a comment' 'com.example.label2=another\ label' 'com.example.label3' > /home/learner/lab/labels; cat /home/learner/lab/labels; docker run --name lf --label-file /home/learner/lab/labels alpine:3.22 true; docker inspect -f '{{json .Config.Labels}}' lf
com.example.label1="a label"

# this is a comment
com.example.label2=another\ label
com.example.label3
{"com.example.label1":"\"a label\"","com.example.label2":"another\\ label"}
```

- **`"com.example.label1":"\"a label\""`**: the quotes stay part of the value.
- **`"com.example.label2":"another\\ label"`**: so does the backslash (escaped once more in JSON).
- **`com.example.label3`** is **missing**. On the command line, `-l my-label` gave an empty value; in a file, a bare name is dropped.

The CLI reads label files with the same parser as `--env-file` (see *Environment variables*), but without a lookup function (from the source, docker/cli `opts/parse.go`):

```go
// ReadKVStrings reads a file of line terminated key=value pairs, and overrides any keys
// present in the file with additional pairs specified in the override parameter
func ReadKVStrings(files []string, override []string) ([]string, error) {
	return readKVStrings(files, override, nil)
}

// ReadKVEnvStrings reads a file of line terminated key=value pairs, and overrides any keys
// present in the file with additional pairs specified in the override parameter.
// If a key has no value, it will get the value from the environment.
func ReadKVEnvStrings(files []string, override []string) ([]string, error) {
	return readKVStrings(files, override, os.LookupEnv)
}

func readKVStrings(files []string, override []string, emptyFn func(string) (string, bool)) ([]string, error) {
	var variables []string
	for _, ef := range files {
		parsedVars, err := kvfile.Parse(ef, emptyFn)
		if err != nil {
			return nil, err
		}
		variables = append(variables, parsedVars...)
	}
	// parse the '-e' and '--env' after, to allow override
	variables = append(variables, override...)

	return variables, nil
}
```

and with no lookup, a line without `=` adds nothing (from the source, `pkg/kvfile/kvfile.go`):

```go
		if hasValue {
			// key/value pair is valid and has a value; add the line as-is.
			lines = append(lines, line)
			continue
		}

		if lookupFn != nil {
			// No value given; try to look up the value. The value may be
			// empty but if no value is found, the key is omitted.
			if value, found := lookupFn(line); found {
				lines = append(lines, key+"="+value)
			}
		}
	}
	return lines, scanner.Err()
```

### Inherited from the image

```console runnable
$ docker image inspect -f '{{json .Config.Labels}}' nginx:alpine; docker run -d --name web -l maintainer=me -l role=web nginx:alpine > /dev/null; docker inspect -f '{{json .Config.Labels}}' web
{"maintainer":"NGINX Docker Maintainers <docker-maint@nginx.com>"}
{"maintainer":"me","role":"web"}
```

- **`"maintainer":"NGINX Docker Maintainers …"`**: the image's label.
- **`"maintainer":"me","role":"web"`**: a container label with the same key replaces it; the others would be inherited. "Override or add labels when starting a container" (from the docs).

### Filters and formats

```console runnable
$ docker ps --filter label=tier --format '{{.Names}}'; docker ps --filter label=tier=frontend --format '{{.Names}}'; docker ps --filter label=tier=backend --format '{{.Names}}' | wc -l; docker ps --filter label=my-label= --format '{{.Names}}'; docker ps --filter label=role --filter label=tier --format '{{.Names}}' | wc -l
meta-demo
meta-demo
0
meta-demo
0
```

- **`label=tier`**: any value. **`label=tier=frontend`**: an exact value.
- **`0`** for `label=tier=backend`: the overwritten value is gone.
- **`label=my-label=`**: matches the empty value.
- **`0`** for `label=role` with `label=tier`: two label filters must **both** match, and no running container has both.

```console runnable
$ docker ps -a --format '{{.Names}}|{{.Label "owner"}}|{{.Labels}}'; docker ps --filter 'label!=tier'
web||maintainer=me,role=web
lf||com.example.label1="a label",com.example.label2=another\ label
meta-demo|learner|my-label=,owner=learner,tier=frontend
named||
wd||
nouser||
Error response from daemon: invalid filter 'label!'
```

- **`{{.Label "owner"}}`**: one label's value, empty when missing. **`{{.Labels}}`**: all of them, comma-separated.
- **`invalid filter 'label!'`**: `docker ps` has no negative label filter.

### What cannot be done with labels

```console runnable
$ docker update --label x=y meta-demo; docker run --rm -l '=x' alpine:3.22 true; docker run --rm -l 'Bad Key!=x' alpine:3.22 true; docker run -d --name oddkey -l 'BadKey!=x' -l 'com.docker.mine=y' alpine:3.22 true > /dev/null; docker inspect -f '{{json .Config.Labels}}' oddkey
unknown flag: --label

Usage:  docker update [OPTIONS] CONTAINER [CONTAINER...]

Run 'docker update --help' for more information
invalid argument "=x" for "-l, --label" flag: invalid label '=x': empty name

Usage:  docker run [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker run --help' for more information
invalid argument "Bad Key!=x" for "-l, --label" flag: label 'Bad Key!' contains whitespaces

Usage:  docker run [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker run --help' for more information
{"BadKey!":"x","com.docker.mine":"y"}
```

- **`unknown flag: --label`**: "Labels on images, containers, local daemons, volumes, and networks are static for the lifetime of the object. To change these labels you must recreate the object" (from the docs).
- **`invalid label '=x': empty name`** and **`label 'Bad Key!' contains whitespaces`**: the CLI's only checks:

```go
func ValidateLabel(value string) (string, error) {
	key, _, _ := strings.Cut(value, "=")
	key = strings.TrimLeft(key, whiteSpaces)
	if key == "" {
		return "", fmt.Errorf("invalid label '%s': empty name", value)
	}
	if strings.ContainsAny(key, whiteSpaces) {
		return "", fmt.Errorf("label '%s' contains whitespaces", key)
	}
	return value, nil
}
```

- **`{"BadKey!":"x","com.docker.mine":"y"}`**: everything else is accepted, even in the namespace "reserved by Docker for internal use" (`com.docker.*`, `io.docker.*`, `org.dockerproject.*`). The key guidelines "aren't currently enforced" (from the docs). For keys others will read, use reverse DNS, like `com.example.team`, and on images the standard `org.opencontainers.image.*` keys.

### Removing by label

Prune does have negative filters:

```console runnable
$ docker run --name job1 -l env=staging alpine:3.22 true; docker run --name job2 -l env=prod alpine:3.22 true; docker ps -a --format '{{.Names}}' | sort | tr '\n' ' '; echo; docker container prune -f --filter 'label!=env=prod' > /dev/null; docker ps -a --format '{{.Names}}' | sort | tr '\n' ' '; echo
job1 job2 lf meta-demo named nouser oddkey wd web
job2 meta-demo named wd web
```

- Before: nine containers, four of them running (`meta-demo`, `named` and `wd` run `sleep 1d`, `web` runs nginx).
- After: **`job2`** survives because of `label!=env=prod`, and the running ones because prune only removes stopped containers. `job1`, `lf`, `nouser` and `oddkey` are gone.

### Other objects

```console runnable
$ docker volume create --label com.example.purpose=database labvol > /dev/null; docker volume ls --filter label=com.example.purpose --format '{{.Name}} {{.Labels}}'; docker network create --label com.example.purpose=frontend labnet > /dev/null; docker network ls --filter label=com.example.purpose --format '{{.Name}} {{.Labels}}'; docker info -f '{{json .Labels}}'
labvol com.example.purpose=database
labnet com.example.purpose=frontend
[]
```

- **`labvol com.example.purpose=database`**, **`labnet com.example.purpose=frontend`**: volumes and networks take `--label` at creation and the same `label=` filter.
- **`[]`**: no labels on this daemon. They come from `dockerd --label` or `"labels"` in `daemon.json`, and `docker info` shows them.

Clean up:

```console runnable
$ docker rm -f -v $(docker ps -aq) > /dev/null; docker volume rm labvol; docker network rm labnet
labvol
labnet
```

```quiz
id: label-filter
question: Which command lists the names of all containers, including stopped ones, labelled `env=staging`?
options:
  - text: "`docker ps --label env=staging`"
    why: "`docker ps` has no `--label` flag; labels go through `--filter`."
  - text: "`docker ps -a --filter label=env=staging --format '{{.Names}}'`"
    correct: true
  - text: "`docker ps -a --filter env=staging`"
    why: "The filter key is `label`, not the label's key."
  - text: "`docker ps -a --filter 'label!=env=prod'`"
    why: "`docker ps` refuses negative label filters, as `invalid filter 'label!'` showed."
explain: "The filter key is `label`, and its value is `env=staging`. `-a` includes stopped containers."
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

```mistakes Common mistakes
- **Using a user name the image does not have.** Names are looked up in the image's `/etc/passwd`; use a number, or one of the image's users.
- **Running as a bare `-u 1000`.** The process keeps GID 0, root's group, and its files belong to group 0. Give `-u 1000:1000`.
- **Letting `-w` create a directory for a non-root user.** It belongs to root, mode 755.
- **Expecting `docker exec -w` to create a directory.** Only the container's working directory is created, at start.
- **Expecting `--hostname` to make a container reachable by that name.** Other containers find it by name or alias, in [[networking]].
- **Trusting a label file's bare names and quotes.** Bare names are dropped, quotes and backslashes are kept.
- **Trying to change labels later.** `docker update` has no `--label`; recreate the container.
```

## Practice

```task
id: meta
title: Give a container an identity
goal: |
  Run `alpine:3.22` in the background as `meta`, running `sleep 1d`, with all of these:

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
solution: docker run -d --name meta -u 1000:1000 -w /tmp/work --hostname meta-host --label tier=backend --label owner=learner alpine:3.22 sleep 1d
```

```task
id: writer
title: Write as a non-root user
goal: |
  Run `alpine:3.22` as `writer`, in the foreground, as **user ID 1000**, with working directory `/tmp`, so that its command writes `hello` into `out.txt` in its working directory. Keep the container when it exits.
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
solution: docker run --name writer -u 1000 -w /tmp alpine:3.22 sh -c 'echo hello > out.txt'
```

```task
id: guest
title: A user the image does not know
goal: "Run `alpine:3.22` in the background as `guest`, running `sleep 1d`, as **UID 1500 and GID 1500** (neither exists in the image), with the image's `audio` group as a supplementary group, and the hostname `guest-box`."
hints:
  - "Numbers need no passwd or group entry: `-u 1500:1500`."
  - "`--group-add audio` looks the name up in the image's `/etc/group`."
checks:
  - name: It runs as 1500:1500 on guest-box
    run: docker exec guest sh -c 'echo $(id -u):$(id -g) $(hostname)'
    expect: 1500:1500 guest-box
  - name: audio (GID 18) is one of its groups
    run: docker exec guest sh -c 'id -G | tr " " "\n" | grep -c "^18$"'
    expect: "1"
solution: docker run -d --name guest -u 1500:1500 --group-add audio --hostname guest-box alpine:3.22 sleep 1d
```

```exercise
id: cleanup-staging
title: Clean up by label
prompt: |
  Write a script that removes **every container labelled `env=staging`**, whether running or stopped, and nothing else. It must not fail when there is nothing to remove.

  The checker creates two staging containers (one running, one stopped), one labelled `env=prod`, and one without labels, then runs your script twice.
file: /home/learner/lab/m02/cleanup-staging.sh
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
  docker rm -f -v stg-1 stg-2 prod-1 plain-1 >/dev/null 2>&1
  docker run -d --name stg-1 --label env=staging alpine:3.22 sleep 1d >/dev/null
  docker run --name stg-2 --label env=staging alpine:3.22 true >/dev/null
  docker run -d --name prod-1 --label env=prod alpine:3.22 sleep 1d >/dev/null
  docker run -d --name plain-1 alpine:3.22 sleep 1d >/dev/null
  sh /home/learner/lab/m02/cleanup-staging.sh >/dev/null 2>&1
checks:
  - name: No staging containers are left
    run: docker ps -aq --filter label=env=staging | wc -l
    expect: "0"
  - name: The others are untouched
    run: docker ps -a --filter name=prod-1 --filter name=plain-1 --format '{{.Names}}' | sort | tr '\n' ' '
    expect: plain-1 prod-1
  - name: A second run with nothing to remove still succeeds
    run: sh /home/learner/lab/m02/cleanup-staging.sh >/dev/null 2>&1 && echo ok
    expect: ok
solution: |
  #!/bin/sh
  # remove every container labelled env=staging
  ids=$(docker ps -aq --filter label=env=staging)
  if [ -n "$ids" ]; then
    docker rm -f -v $ids
  fi
```
