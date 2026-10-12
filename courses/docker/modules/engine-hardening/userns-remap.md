---
id: userns-remap
title: User namespace remapping
summary: "With `userns-remap`, dockerd stays root but runs every container in a user namespace whose IDs come from one subordinate range, so root in a container is an unprivileged UID on the host. Turn it on with the default user and with a user of your own, read the mapping in every place it shows (the data root, the image layers, the processes, the files), give containers the folders they need, and know exactly what it refuses, what it breaks, and what each misconfiguration prints."
minutes: 40
objectives:
  - Turn on `userns-remap` with `dockremap` or a user of your own, read it in `docker info` and the daemon's log, and explain why the daemon switches to the `overlay2` graph driver
  - Work out the host UID and GID of any container ID, including with several subordinate ranges, and find them in `ps`, `/proc`, image layers and volumes
  - Give a remapped container the bind-mounted folders it must write, and know why host files show up as `nobody`
  - Know what remapping refuses or breaks, opt a container out with `--userns=host`, and know the side effect on its files
  - Read every startup error of a bad `userns-remap` value, and turn remapping off without losing track of its data
sources:
  - title: Isolate containers with a user namespace
    url: https://docs.docker.com/engine/security/userns-remap/
  - title: dockerd reference
    url: https://docs.docker.com/reference/cli/dockerd/
resources:
  - title: "user_namespaces(7)"
    url: https://man7.org/linux/man-pages/man7/user_namespaces.7.html
    kind: reference
    note: "How the kernel maps IDs in a user namespace, uid_map's three columns and its line limit."
  - title: "subuid(5)"
    url: https://man7.org/linux/man-pages/man5/subuid.5.html
    kind: reference
    note: "The format of /etc/subuid and /etc/subgid."
  - title: "moby/moby#47377"
    url: https://github.com/moby/moby/issues/47377
    kind: article
    note: "Why the daemon turns the containerd image store off when it remaps."
---

## Remapping against rootless

The docs: "The best way to prevent privilege-escalation attacks from within a container is to configure your container's applications to run as unprivileged users. For containers whose processes must run as the `root` user within the container, you can re-map this user to a less-privileged user on the Docker host."

The last lesson moved the whole daemon out of root. `userns-remap` keeps `dockerd` as root and moves only the containers: each one runs in a user namespace whose IDs come from a subordinate range that root gives a user. The docs: "With `userns-remap`, the Docker daemon still runs as root."

| | Default | `userns-remap` | Rootless |
| --- | --- | --- | --- |
| `dockerd` runs as | root | root | the user |
| Container root on the host | root | the range's first ID | the user |
| Container UID *n* on the host | *n* | the range's start + *n* | the range's start + *n* − 1 |
| Set up by | nothing | root, once, in `daemon.json` | each user, for their own daemon |
| `--memory`, `--cpus`, `docker top` | work | work | need systemd |
| Image store | containerd | the `overlay2` graph driver | containerd |
| `--privileged`, `--network=host` | work | refused without `--userns=host` | work, inside the user's namespace |

## The subordinate ranges

The docs: "The remapping itself is handled by two files: `/etc/subuid` and `/etc/subgid`." Each line gives a user a range: a name or UID, the first ID and the count. The docs' example, `testuser:231072:65536`: "UID `231072` is mapped within the namespace (within the container, in this case) as UID `0` (`root`). UID `231073` is mapped as UID `1`, and so forth."

`"userns-remap": "default"` uses a user called `dockremap`. The sandbox's image already has it, as root on node 1:

```console runnable
$ grep dockremap /etc/passwd /etc/group /etc/subuid /etc/subgid; id dockremap
/etc/passwd:dockremap:x:100:101::/home/dockremap:/sbin/nologin
/etc/group:dockremap:x:101:dockremap
/etc/subuid:dockremap:165536:65536
/etc/subgid:dockremap:165536:65536
uid=100(dockremap) gid=101(dockremap) groups=101(dockremap),101(dockremap)
```

- **`dockremap:x:100:101::/home/dockremap:/sbin/nologin`**: a system user, UID 100, primary group 101, no login shell. Its home does not exist; nothing uses it.
- **`dockremap:x:101:dockremap`**: a group of the same name, with the user listed as a member too, which is why `id` prints `101(dockremap)` twice.
- **`dockremap:165536:65536`** in both files: host IDs 165536 to 231071, for container IDs 0 to 65535.

`getsubids`, from the shadow tools, reads the same files the way the kernel's helpers do:

```console runnable
$ getsubids dockremap; getsubids -g dockremap
0: dockremap 165536 65536
0: dockremap 165536 65536
```

- **`0: dockremap 165536 65536`**: the first (index 0) and only range: owner, start, count. **`-g`** reads `/etc/subgid`.

The docs: "It is very important that the ranges do not overlap, so that a process cannot gain access in a different namespace." Docker does not check that; it reads the user's lines and nothing else, below.

## Turn it on

Before, the node's daemon uses the containerd image store, in `/var/lib/docker`, with no `userns` option:

```console runnable
$ docker image ls --format '{{.Repository}}:{{.Tag}}' | sort -u; docker info -f '{{.Driver}} {{.DockerRootDir}} {{json .SecurityOptions}}'
alpine:3.22
busybox:latest
nginx:alpine
registry:3
traefik/whoami:v1.11
overlayfs /var/lib/docker ["name=seccomp,profile=builtin","name=cgroupns"]
```

Add the key to `/etc/docker/daemon.json`, keeping what is there:

```console runnable
$ jq '. + {"userns-remap": "default"}' /etc/docker/daemon.json > /tmp/daemon.json && cp /tmp/daemon.json /etc/docker/daemon.json && cat /etc/docker/daemon.json
{
  "hosts": [
    "unix:///var/run/docker.sock"
  ],
  "registry-mirrors": [
    "http://mirror:5000"
  ],
  "userns-remap": "default"
}
```

- **`jq '. + {"userns-remap": "default"}'`**: the file's object, with one key added. `jq` cannot edit in place, so it writes a copy that `cp` puts back.
- **`"hosts"`**, **`"registry-mirrors"`**: the sandbox's settings, kept.

Restart the daemon. In the sandbox that is `sandbox-dockerd restart`; on a host with systemd, `sudo systemctl restart docker`. Its log, from the start (node 1's log was emptied just before):

```console runnable
$ sandbox-dockerd restart && sandbox-dockerd logs 300 | grep -E 'User namespaces|userns remapping|msg="Docker daemon"' | grep -o 'level=.*'
level=info msg="User namespaces: ID ranges will be mapped to subuid/subgid ranges of: dockremap"
level=warning msg="userns remapping enabled, disabling containerd snapshotter"
level=info msg="User namespaces: ID ranges will be mapped to subuid/subgid ranges of: dockremap"
level=info msg="User namespaces: ID ranges will be mapped to subuid/subgid ranges of: dockremap"
level=info msg="Docker daemon" commit=464cd50 containerd-snapshotter=false storage-driver=overlay2 version=29.8.1
```

- **`User namespaces: ID ranges will be mapped to subuid/subgid ranges of: dockremap`**, three times: the daemon resolves `userns-remap` three times as it starts, for containerd's namespace, for the data root and for the daemon itself (`setupRemappedRoot`, called from three places in the source).
- **`level=warning msg="userns remapping enabled, disabling containerd snapshotter"`**: the image store changes.
- **`containerd-snapshotter=false storage-driver=overlay2`**: the classic `overlay2` graph driver instead of containerd's.

Why (from the source, `daemon/command/daemon_linux.go`):

```go
	// Buildkit breaks when userns remapping is enabled and containerd snapshotter is used. As a temporary workaround,
	// if containerd snapshotter is explicitly enabled, and userns remapping is enabled too, return an error. If userns
	// remapping is enabled, but containerd-snapshotter is enabled by default, disable it. See https://github.com/moby/moby/issues/47377.
	enabled := conf.Features["containerd-snapshotter"]
	if enabled {
		return errors.New("containerd-snapshotter is explicitly enabled, but is not compatible with userns remapping. Please disable userns remapping or containerd-snapshotter")
	}

	log.G(context.TODO()).Warn("userns remapping enabled, disabling containerd snapshotter")
	if conf.Features == nil {
		conf.Features = make(map[string]bool)
	}
	conf.Features["containerd-snapshotter"] = false
```

- Remapping and the containerd image store break BuildKit together, so turning on remapping turns the containerd store off. If `daemon.json` asks for the containerd store explicitly, the daemon refuses to start, below.

What `docker info` says now:

```console runnable
$ docker info 2>/dev/null | sed -n -e '/Storage Driver/,/userxattr/p' -e '/Security Options/,/Kernel Version/p' -e '/Docker Root Dir/p'
 Storage Driver: overlay2
  Backing Filesystem: extfs
  Supports d_type: true
  Using metacopy: false
  Native Overlay Diff: true
  userxattr: false
 Security Options:
  seccomp
   Profile: builtin
  userns
  cgroupns
 Kernel Version: 6.12.76-linuxkit
 Docker Root Dir: /var/lib/docker/165536.165536
```

- **`Storage Driver: overlay2`**, with the graph driver's own fields: **`Backing Filesystem: extfs`** (the node's disk), **`Supports d_type: true`** (needed by overlay), **`Using metacopy: false`**, **`Native Overlay Diff: true`** (the kernel computes layer diffs), **`userxattr: false`**.
- **`Security Options:`** … **`userns`**: the daemon remaps.
- **`Docker Root Dir: /var/lib/docker/165536.165536`**: a data root of its own, named after the range's first UID and GID.


## The data root

```console runnable
$ docker image ls; ls -ld /var/lib/docker /var/lib/docker/165536.165536; ls -l /var/lib/docker/165536.165536
IMAGE   ID             DISK USAGE   CONTENT SIZE   EXTRA
drwx--x---   14 root     165536        4096 Oct  6 00:13 /var/lib/docker
drwx--x---   13 root     165536        4096 Oct  6 00:13 /var/lib/docker/165536.165536
total 48
drwx--x--x    4 root     root          4096 Oct  6 00:13 buildkit
drwx------    3 root     root          4096 Oct  6 00:13 containerd
drwx--x---    2 root     165536        4096 Oct  6 00:13 containers
-rw-------    1 root     root            36 Oct  6 00:13 engine-id
drwx------    3 root     root          4096 Oct  6 00:13 image
drwxr-x---    3 root     root          4096 Oct  6 00:13 network
drwx--x---    3 root     165536        4096 Oct  6 00:13 overlay2
drwx------    4 root     root          4096 Oct  6 00:13 plugins
drwx------    2 root     root          4096 Oct  6 00:13 runtimes
drwx------    2 root     root          4096 Oct  6 00:13 swarm
drwx------    2 root     root          4096 Oct  6 00:13 tmp
drwx-----x    2 root     root          4096 Oct  6 00:13 volumes
```

- **`docker image ls`**: only the header. The node's images are still in `/var/lib/docker`, but this daemon reads `/var/lib/docker/165536.165536`. The docs: "Enabling `userns-remap` effectively masks existing image and container layers, as well as other Docker objects within `/var/lib/docker/`." Containers, volumes and networks are masked the same way.
- **`drwx--x---  root 165536  /var/lib/docker/165536.165536`**: owned by root, group 165536, mode `0710`: the remapped root group may only pass through it.
- **`drwx--x---  root 165536  /var/lib/docker`**: the parent changed group too.
- Inside, **`containers`** and **`overlay2`** belong to group 165536 with `--x`: container processes run as 165536 and must reach their root filesystems. Everything else stays root's alone.

From the source (`daemon/daemon_unix.go`, `setupDaemonRoot`):

```go
	curuid := os.Getuid()
	// First make sure the current root dir has the correct perms.
	if err := user.MkdirAllAndChown(config.Root, 0o710, curuid, gid); err != nil {
		return errors.Wrapf(err, "could not create or set daemon root permissions: %s", config.Root)
	}
```

```go
	if config.RemappedRoot != "" {
		config.Root = filepath.Join(rootDir, fmt.Sprintf("%d.%d", uid, gid))
		log.G(context.TODO()).Debugf("Creating user namespaced daemon root: %s", config.Root)
		// Create the root directory if it doesn't exist
		if err := user.MkdirAllAndChown(config.Root, 0o710, curuid, gid); err != nil {
			return fmt.Errorf("Cannot create daemon root: %s: %v", config.Root, err)
		}
```

- **`MkdirAllAndChown(config.Root, 0o710, curuid, gid)`**, first with `/var/lib/docker`, then with its `<uid>.<gid>` subdirectory: owner `curuid`, the daemon's own UID (root), group `gid`, the range's first GID.

The docs' example listing shows the subdirectory owned by `231072 231072` with mode `drwx------`, and an `aufs` directory; Docker 29 makes it `root` and the range's group with `drwx--x---`, and uses `overlay2`.

containerd moves too. dockerd starts its own containerd with a configuration file in its exec root:

```console runnable
$ grep -E '^(root|state)' /var/run/docker/containerd/containerd.toml
root = '/var/lib/docker/165536.165536/containerd/daemon'
state = '/var/run/docker/containerd/daemon'
```

- **`root = '/var/lib/docker/165536.165536/containerd/daemon'`**: containerd's database and content, under the remapped root. The containerd store the node used before, with its images, stays in `/var/lib/docker/containerd/daemon`.

## Images under remapping

The node pulls through its mirror:

```console runnable
$ docker pull -q alpine:3.22 && docker pull -q nginx:alpine
docker.io/library/alpine:3.22
docker.io/library/nginx:alpine
```

The daemon changes the owner of every file as it unpacks a layer. The one layer of `alpine:3.22`, on the node:

```console runnable
$ d=$(docker image inspect -f '{{.GraphDriver.Data.UpperDir}}' alpine:3.22); echo $d; ls -ln $d/etc/passwd $d/etc/shadow $d/bin/busybox
/var/lib/docker/165536.165536/overlay2/509824d81566f172ae032de34f21839ba42da911aa9a07344f52ca02f0ccca01/diff
-rwxr-xr-x    1 165536   165536      919304 Nov 21  2025 /var/lib/docker/165536.165536/overlay2/509824d81566f172ae032de34f21839ba42da911aa9a07344f52ca02f0ccca01/diff/bin/busybox
-rw-r--r--    1 165536   165536         702 Mar 25  2025 /var/lib/docker/165536.165536/overlay2/509824d81566f172ae032de34f21839ba42da911aa9a07344f52ca02f0ccca01/diff/etc/passwd
-rw-r-----    1 165536   165578         260 Sep 17 17:35 /var/lib/docker/165536.165536/overlay2/509824d81566f172ae032de34f21839ba42da911aa9a07344f52ca02f0ccca01/diff/etc/shadow
```

- **`GraphDriver.Data.UpperDir`**: the directory of the image's top layer.
- **`165536 165536`** for `/bin/busybox` and `/etc/passwd`: root's files in the image, stored as the range's first IDs.
- **`165536 165578`** for `/etc/shadow`: group 42, `shadow` in Alpine, stored as 165536 + 42.

That is why each range has its own data root: the layers are stored already shifted, and a different range needs its own copy. The same file from inside a container:

```console runnable
$ docker run --rm alpine:3.22 sh -c 'id; ls -ln /etc/shadow; cat /proc/self/uid_map /proc/self/gid_map'
uid=0(root) gid=0(root) groups=0(root),0(root),1(bin),2(daemon),3(sys),4(adm),6(disk),10(wheel),11(floppy),20(dialout),26(tape),27(video)
-rw-r-----    1 0        42             260 Sep 17 17:35 /etc/shadow
         0     165536      65536
         0     165536      65536
```

- **`uid=0(root) gid=0(root)`**: root, as in any container.
- **`0  42`**: `/etc/shadow` as the image had it. The kernel shifts the IDs back at every system call.
- **`0  165536  65536`**, twice: `uid_map`, then `gid_map`. Container ID 0 is host ID 165536, for 65536 IDs: the whole range, starting at container ID 0.

```diagram userns-remap
```

## Processes on the host

Two containers, one as root and one as `--user 1000:1000`:

```console runnable
$ docker run -d --name as-root alpine:3.22 sleep 600 && docker run -d --name as-1000 --user 1000:1000 alpine:3.22 sleep 600 && ps -eo user,group,pid,comm | grep -w sleep
bc2427edd95b2e94f66847731dbed5d800287aa02eeeabbafd90da2715335e93
8cb7c9fb0e321649c997ee6e63d691ecf208d0b762ba2ddc77b12948fdebd2d4
165536   165536   20728 sleep
166536   166536   20788 sleep
```

- **`165536 165536 … sleep`**: root in a container.
- **`166536 166536 … sleep`**: 165536 + 1000. No user on the node has these UIDs, so `ps` prints numbers.

containerd, in the remapped root, keeps them in a namespace named after the range:

```console runnable
$ ctr namespaces ls; ctr -n moby-165536.165536 containers ls -q | cut -c1-12
NAME               LABELS
moby-165536.165536
8cb7c9fb0e32
bc2427edd95b
```

- **`moby-165536.165536`**: the only containerd namespace in this containerd. A daemon without remapping uses `moby`.
- **`8cb7c9fb0e32`**, **`bc2427edd95b`**: the two containers, by the start of their IDs.

From the source (`daemon/daemon.go`, `RemapContainerdNamespaces`):

```go
	if idMapping.Empty() {
		return config.ContainerdNamespace, config.ContainerdPluginNamespace, nil
	}
	uid, gid := idMapping.RootPair()

	ns = config.ContainerdNamespace
	if _, ok := config.ValuesSet["containerd-namespace"]; !ok {
		ns = fmt.Sprintf("%s-%d.%d", config.ContainerdNamespace, uid, gid)
	}

	pluginNs = config.ContainerdPluginNamespace
	if _, ok := config.ValuesSet["containerd-plugin-namespace"]; !ok {
		pluginNs = fmt.Sprintf("%s-%d.%d", config.ContainerdPluginNamespace, uid, gid)
	}
```

- Unless `daemon.json` sets `containerd-namespace` or `containerd-plugin-namespace`, both get `-<uid>.<gid>` appended.

Their user namespaces and credentials, from `/proc` on the node:

```console runnable
$ for c in as-root as-1000; do p=$(docker inspect -f '{{.State.Pid}}' $c); echo "$c $(readlink /proc/$p/ns/user)"; grep -E '^(Uid|Gid|CapEff)' /proc/$p/status; done; echo "node1 $(readlink /proc/1/ns/user)"
as-root user:[4026533785]
Uid:	165536	165536	165536	165536
Gid:	165536	165536	165536	165536
CapEff:	00000000a80425fb
as-1000 user:[4026533784]
Uid:	166536	166536	166536	166536
Gid:	166536	166536	166536	166536
CapEff:	0000000000000000
node1 user:[4026531837]
```

- **`user:[4026533785]`** and **`user:[4026533784]`**: each container has a user namespace of its own, with the same map. node 1's own processes are in **`user:[4026531837]`**, the initial one.
- **`Uid: 165536 165536 165536 165536`**: the real, effective, saved and filesystem UIDs, as the node sees them.
- **`CapEff: 00000000a80425fb`**: root in a container has Docker's default capabilities, but in its own user namespace. They count for what that namespace owns: its mount, network and other namespaces, and files whose owners are mapped in it. **`0000000000000000`**: UID 1000 has none.

```console runnable
$ lsns -t user
        NS TYPE NPROCS   PID USER   COMMAND
4026531837 user     12     1 root   /sbin/docker-init -- /usr/local/bin/sandbox-dockerd supervise
4026533784 user      1 20788 166536 sleep 600
4026533785 user      1 20728 165536 sleep 600
```

- **`NPROCS 12`**: the initial user namespace, with node 1's processes.
- One namespace per container, and **`USER`** is the host UID, 165536 or 166536.

```quiz
id: remap-uid
question: "A daemon has `\"userns-remap\": \"default\"` and `dockremap:165536:65536`. A container runs as `--user 1000`. Which UID does the host see?"
options:
  - text: "1000"
    why: "That is the UID inside. Every container ID is shifted by the range's start."
  - text: "165536"
    why: "That is container root, UID 0."
  - text: "166536"
    correct: true
  - text: "166535"
    why: "The − 1 belongs to rootless mode, where container UID 0 is the user and the range starts at UID 1."
explain: "With userns-remap the range covers container UIDs from 0 up, so UID *n* is 165536 + *n*: 165536 + 1000 = 166536."
```

## What container root can and cannot do

Container root's capabilities do not reach what belongs to the initial user namespace:

```console runnable
$ docker exec as-root sh -c 'mknod /tmp/null c 1 3'; docker run --rm --cap-add SYS_NICE alpine:3.22 nice -n -5 nice
mknod: /tmp/null: Operation not permitted
nice: setpriority(-5): Permission denied
```

- **`mknod: /tmp/null: Operation not permitted`**: `CAP_MKNOD` is in Docker's default set (bit 27 of `a80425fb`), and still not enough. user_namespaces(7): "creating a device (governed by CAP_MKNOD). Only a process with privileges in the initial user namespace can perform such operations." The docs: "One notable restriction is the inability to use the `mknod` command."
- **`nice: setpriority(-5): Permission denied`**, even with `--cap-add SYS_NICE`: a higher priority affects the whole node, and the kernel checks the capability in the initial user namespace.

The daemon is still root, so cgroups work as without remapping:

```console runnable
$ docker run --rm --memory 64m alpine:3.22 cat /sys/fs/cgroup/memory.max; docker top as-root
67108864
UID                 PID                 PPID                C                   STIME               TTY                 TIME                CMD
165536              20728               20706               0                   00:13               ?                   00:00:00            sleep 600
```

- **`67108864`**: `--memory 64m` set `memory.max`, unlike rootless mode without systemd.
- **`docker top`**: works, and its **`UID`** column shows the host's view, **`165536`**.

Builds run remapped too:

```console runnable
$ printf 'FROM alpine:3.22\nRUN id && cat /proc/self/uid_map && touch /built\n' | docker build --progress plain --no-cache -t remap-test - 2>&1 | grep -E '^#5 ' ; docker run --rm remap-test ls -ln /built
#5 [2/2] RUN id && cat /proc/self/uid_map && touch /built
#5 0.057 uid=0(root) gid=0(root) groups=0(root),1(bin),2(daemon),3(sys),4(adm),6(disk),10(wheel),11(floppy),20(dialout),26(tape),27(video)
#5 0.057          0     165536      65536
#5 DONE 0.1s
-rw-r--r--    1 0        0                0 Oct  6 00:13 /built
```

- **`#5 0.080  0  165536  65536`**: the `RUN` step's own `uid_map`. BuildKit runs it in the same kind of user namespace.
- **`0  0  /built`**: the file the step created, root's in the image.

## Files and volumes

A bind-mounted host folder keeps its host owner. The docs: "if volumes are mounted from the host, file ownership must be pre-arranged if you need read or write access to the volume contents."

```console runnable
$ mkdir -p /root/lab/u && ls -ldn /root/lab/u && docker run --rm -v /root/lab/u:/u alpine:3.22 sh -c 'ls -ldn /u; touch /u/f'
drwxr-xr-x    2 0        0             4096 Oct  6 00:13 /root/lab/u
drwxr-xr-x    2 65534    65534         4096 Oct  6 00:13 /u
touch: /u/f: Permission denied
```

- **`0 0`** on the node: root's folder, mode `755`.
- **`65534 65534`** in the container: host UID 0 is outside the range, so the container sees the overflow ID, `nobody`. user_namespaces(7): "an unmapped user ID is converted to the overflow user ID (group ID); the default value for the overflow user ID (group ID) is 65534."
- **`touch: /u/f: Permission denied`**: container root is 165536, and for this folder that is "others", with `r-x`. `CAP_DAC_OVERRIDE` does not help: it works only on files whose owner and group are mapped in the container's namespace.

The same for a single file:

```console runnable
$ docker run --rm -v /etc/hostname:/h alpine:3.22 sh -c 'ls -ln /h; echo x >> /h'
-rw-r--r--    1 65534    65534            6 Oct  5 18:22 /h
sh: can't create /h: Permission denied
```

- **`65534 65534`**, **`can't create /h: Permission denied`**: a remapped container cannot change a host file it mounts. That is the protection working.

For a folder a container should write, give it to the range. The container sees it as its own root's:

```console runnable
$ chown 165536:165536 /root/lab/u && docker run --rm -v /root/lab/u:/u alpine:3.22 sh -c 'touch /u/f; ls -ln /u' && ls -ln /root/lab/u
total 0
-rw-r--r--    1 0        0                0 Oct  6 00:13 f
total 0
-rw-r--r--    1 165536   165536           0 Oct  6 00:13 f
```

- **`0 0`** in the container, **`165536 165536`** on the node: the same file, through the map.

A container that runs as another user needs that user's host ID:

```console runnable
$ mkdir /root/lab/u/app && chown 166536:166536 /root/lab/u/app && docker run --rm --user 1000 -v /root/lab/u:/u alpine:3.22 sh -c 'touch /u/app/g && ls -ln /u/app; touch /u/g'
total 0
-rw-r--r--    1 1000     0                0 Oct  6 00:13 g
touch: /u/g: Permission denied
```

- **`chown 166536:166536 /root/lab/u/app`**: container UID 1000 is 166536 on the node.
- **`1000 0`**: `g`'s owner is UID 1000, group 0. `--user 1000` without a group runs with GID 0, which is 165536 on the node.
- **`touch: /u/g: Permission denied`**: `/u` is container root's, mode `755`, and UID 1000 is "others".

Volumes need nothing:

```console runnable
$ docker volume create data >/dev/null && docker run --rm -v data:/data alpine:3.22 sh -c 'ls -ldn /data; touch /data/f' && ls -ldn /var/lib/docker/165536.165536/volumes /var/lib/docker/165536.165536/volumes/data/_data /var/lib/docker/165536.165536/volumes/data/_data/f
drwxr-xr-x    2 0        0             4096 Oct  6 00:13 /data
drwx-----x    3 0        0             4096 Oct  6 00:13 /var/lib/docker/165536.165536/volumes
drwxr-xr-x    2 165536   165536        4096 Oct  6 00:13 /var/lib/docker/165536.165536/volumes/data/_data
-rw-r--r--    1 165536   165536           0 Oct  6 00:13 /var/lib/docker/165536.165536/volumes/data/_data/f
```

- **`0 0`** in the container: a new volume belongs to container root.
- **`drwx-----x  0 0  …/volumes`**: the volumes directory is root's on the node, others may only pass through.
- **`165536 165536`** for `_data` and the file: the daemon created `_data` for the range.

A new volume mounted over image content gets a copy of it, with the image's owners, shifted:

```console runnable
$ docker run --rm -v html:/usr/share/nginx/html nginx:alpine true && ls -ln /var/lib/docker/165536.165536/volumes/html/_data
total 8
-rw-r--r--    1 165536   165536         497 Sep 15 14:18 50x.html
-rw-r--r--    1 165536   165536         896 Sep 15 14:18 index.html
```

- **`165536 165536`** for `50x.html` and `index.html`: root's files in `nginx:alpine`.

One range serves every container of the daemon. Two containers that both run as root are the same host UID, 165536, and a volume or folder one of them owns, the other may write. Remapping separates containers from the host, not from each other.

## What remapping refuses

The docs: "The following standard Docker features are incompatible with running a Docker daemon with user namespaces enabled", sharing the host's PID or network namespace and `--privileged` "without also specifying `--userns=host`":

```console runnable
$ docker run --rm --privileged alpine:3.22 true; docker run --rm --network host alpine:3.22 true; docker run --rm --pid host alpine:3.22 true
docker: Error response from daemon: privileged mode is incompatible with user namespaces.  You must run the container in the host namespace when running privileged mode

Run 'docker run --help' for more information
docker: Error response from daemon: cannot share the host's network namespace when user namespaces are enabled

Run 'docker run --help' for more information
docker: Error response from daemon: cannot share the host PID namespace when user namespaces are enabled

Run 'docker run --help' for more information
```

- **`privileged mode is incompatible with user namespaces.  You must run the container in the host namespace when running privileged mode`**: the "host namespace" is the host's user namespace, `--userns=host`.
- **`cannot share the host's network namespace when user namespaces are enabled`**.
- **`cannot share the host PID namespace when user namespaces are enabled`**.

The checks, made when the container is created (from the source, `daemon/daemon_unix.go`):

```go
	// check for various conflicting options with user namespaces
	if daemonCfg.RemappedRoot != "" && hostConfig.UsernsMode.IsPrivate() {
		if hostConfig.Privileged {
			return warnings, errors.New("privileged mode is incompatible with user namespaces.  You must run the container in the host namespace when running privileged mode")
		}
		if hostConfig.NetworkMode.IsHost() && !hostConfig.UsernsMode.IsHost() {
			return warnings, errors.New("cannot share the host's network namespace when user namespaces are enabled")
		}
		if hostConfig.PidMode.IsHost() && !hostConfig.UsernsMode.IsHost() {
			return warnings, errors.New("cannot share the host PID namespace when user namespaces are enabled")
		}
	}
```

- **`hostConfig.UsernsMode.IsPrivate()`**: true unless the container asked for `--userns=host`. With it, none of the three checks runs.

Other host namespaces are not checked by the daemon:

```console runnable
$ docker run --rm --ipc host alpine:3.22 true; echo exit $?
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: error mounting "mqueue" to rootfs at "/dev/mqueue": mount src=mqueue, dst=/dev/mqueue, dstFd=/proc/thread-self/fd/11, flags=MS_NOSUID|MS_NODEV|MS_NOEXEC: operation not permitted

Run 'docker run --help' for more information
exit 125
```

- **`error mounting "mqueue" to rootfs at "/dev/mqueue"`** … **`operation not permitted`**, exit **`125`**: the daemon accepts `--ipc host`, and runc fails. Mounting `mqueue` needs `CAP_SYS_ADMIN` in the user namespace that owns the IPC namespace, and the host's belongs to the initial one.

```console runnable
$ docker run --rm --uts host alpine:3.22 hostname; docker run --rm --cgroupns host alpine:3.22 cat /proc/self/cgroup
node1
0::/docker/d990d17f34e4fe48c9e2426bb12a09c8acd7ba69164a1a799563519895cc1db1
```

- **`--uts host`**: **`node1`**, the node's hostname. It works; the container cannot change it.
- **`--cgroupns host`**: **`0::/docker/e9f645c1…`**, the container's cgroup by its full path from the node's root.

Sharing another container's namespaces works, both of them remapped:

```console runnable
$ docker run --rm --pid container:as-root alpine:3.22 ps; docker run --rm --network container:as-root alpine:3.22 ip -4 addr show eth0
PID   USER     TIME  COMMAND
    1 root      0:00 sleep 600
   13 root      0:00 ps
11: eth0@if1291: <BROADCAST,MULTICAST,UP,LOWER_UP,M-DOWN> mtu 1500 qdisc noqueue state UP
    inet 172.17.0.2/16 brd 172.17.255.255 scope global eth0
       valid_lft forever preferred_lft forever
```

- **`--pid container:as-root`**: `as-root`'s `sleep` is PID 1.
- **`--network container:as-root`**: `as-root`'s `eth0` and **`172.17.0.2`**.

```quiz
id: refused
question: "On a daemon with `userns-remap`, which of these starts without `--userns=host`?"
options:
  - text: "`docker run --pid=host alpine:3.22 ps`"
    why: "The daemon refuses it: `cannot share the host PID namespace when user namespaces are enabled`."
  - text: "`docker run --privileged alpine:3.22 true`"
    why: "The daemon refuses it: `privileged mode is incompatible with user namespaces`."
  - text: "`docker run --uts=host alpine:3.22 hostname`"
    correct: true
  - text: "`docker run --ipc=host alpine:3.22 true`"
    why: "The daemon accepts it, but runc cannot mount `mqueue` for the host's IPC namespace, and the run fails with exit code 125."
explain: "The daemon itself refuses the host's PID and network namespaces and privileged mode. Sharing the host's hostname grants nothing, so nothing stops it."
```

## Opting out: --userns=host

The docs: "To disable user namespaces for a specific container, add the `--userns=host` flag". The container then runs in the node's own user namespace:

```console runnable
$ docker run --rm --userns host alpine:3.22 cat /proc/self/uid_map; docker run --rm --userns host --privileged --network host --pid host alpine:3.22 sh -c 'id; hostname; mknod /tmp/null c 1 3 && echo mknod worked'
         0          0 4294967295
uid=0(root) gid=0(root) groups=0(root),0(root),1(bin),2(daemon),3(sys),4(adm),6(disk),10(wheel),11(floppy),20(dialout),26(tape),27(video)
node1
mknod worked
```

- **`0  0  4294967295`**: the identity map of the initial namespace, every ID as itself.
- **`--userns host --privileged --network host --pid host`**: accepted together. **`uid=0(root)`** is the node's root, **`node1`**, and **`mknod worked`**: a device node, which remapped root could not create.

```console runnable
$ docker run --rm --userns host --cap-add SYS_NICE alpine:3.22 nice -n -5 nice
-5
```

- **`-5`**: the priority remapped root could not set.

The docs warn about a side effect: "because the read-only (image) layers are shared between containers, ownership of the containers filesystem will still be remapped." The same files in a remapped container and in one with `--userns host`:

```console runnable
$ docker run --rm alpine:3.22 stat -c '%u:%g %A %n' /etc/passwd /etc/shadow; docker run --rm --userns host alpine:3.22 stat -c '%u:%g %A %n' /etc/passwd /etc/shadow
0:0 -rw-r--r-- /etc/passwd
0:42 -rw-r----- /etc/shadow
165536:165536 -rw-r--r-- /etc/passwd
165536:165578 -rw-r----- /etc/shadow
```

- **`0:0`** and **`0:42`** remapped, **`165536:165536`** and **`165536:165578`** with `--userns host`: the layers on disk are the remapped ones, and without the map nothing shifts them back. The docs: "This can lead to unexpected behavior of programs inside the container. For instance `sudo` (which checks that its binaries belong to user `0`) or binaries with a `setuid` flag." A `setuid` binary owned by 165536 runs as 165536, not as root.

The docs list `docker container exec` among the commands that take the flag:

```console runnable
$ docker exec --userns host as-root id; docker run --rm --userns private alpine:3.22 true; docker run --rm --userns dockremap alpine:3.22 true
unknown flag: --userns

Usage:  docker exec [OPTIONS] CONTAINER COMMAND [ARG...]

Run 'docker exec --help' for more information
docker: --userns: invalid USER mode

Run 'docker run --help' for more information
docker: --userns: invalid USER mode

Run 'docker run --help' for more information
```

- **`unknown flag: --userns`**: `docker exec` has no such flag. A process run with `docker exec` joins the container's own namespaces, its user namespace included.
- **`--userns: invalid USER mode`**: `--userns` takes `host`, or nothing. There is no way to pick a different range per container.

In Compose, the same is `userns_mode: host`.

## A user of your own

`userns-remap` also takes a user. The docs: "You can address the user and group by ID or name. You only need to specify the group name or ID if it is different from the user name or ID." Their list of forms, for a `testuser` with UID and GID 1001: `testuser`, `testuser:testuser`, `1001`, `1001:1001`, `testuser:1001` and `1001:testuser`.

The user needs to exist, with ranges in both files. On node 1, with `userns-remap` removed from `daemon.json` and the daemon stopped (`sandbox-dockerd stop`), a user `remap` with six ranges of UIDs and one of GIDs:

```console runnable
$ adduser -D -H remap && printf 'remap:300000:1000\nremap:310000:1000\nremap:320000:1000\nremap:330000:1000\nremap:340000:1000\nremap:350000:60536\n' >> /etc/subuid && echo remap:300000:65536 >> /etc/subgid && getsubids remap && getsubids -g remap
0: remap 300000 1000
1: remap 310000 1000
2: remap 320000 1000
3: remap 330000 1000
4: remap 340000 1000
5: remap 350000 60536
0: remap 300000 65536
```

- **`adduser -D -H remap`**: BusyBox's `adduser`: no password (`-D`), no home (`-H`). It makes a group `remap` too, and touches neither `/etc/subuid` nor `/etc/subgid`.
- **`0: remap 300000 1000`** … **`5: remap 350000 60536`**: six UID ranges, 65,536 IDs in all.
- **`0: remap 300000 65536`**: one GID range.

The docs: "Docker uses only the first five mappings, in accordance with the kernel's limitation of only five entries in `/proc/self/uid_map` and `/proc/self/gid_map`." Turn it on:

```console runnable
$ jq '. + {"userns-remap": "remap"}' /etc/docker/daemon.json > /tmp/daemon.json && cp /tmp/daemon.json /etc/docker/daemon.json && sandbox-dockerd start && docker info -f '{{.DockerRootDir}} {{.Driver}}' && docker pull -q alpine:3.22
/var/lib/docker/300000.300000 overlay2
docker.io/library/alpine:3.22
```

- **`sandbox-dockerd start`**: the daemon was stopped. **`/var/lib/docker/300000.300000`**: the first UID and GID of the ranges.
- **`docker pull`**: a new data root, so the image is pulled again.

```console runnable
$ docker run --rm alpine:3.22 cat /proc/self/uid_map /proc/self/gid_map
         0     300000       1000
      1000     310000       1000
      2000     320000       1000
      3000     330000       1000
      4000     340000       1000
      5000     350000      60536
         0     300000      65536
```

- Six lines in `uid_map`: all six ranges, one after another. Container UIDs 0 to 999 are 300000 to 300999, 1000 to 1999 are 310000 to 310999, and so on; container UIDs from 5000 are 350000 and up.
- One line in `gid_map`.

The five-line limit is an old kernel's. user_namespaces(7): "Up to Linux 4.14, this limit was (arbitrarily) set at 5 lines." and "Since Linux 4.16, the limit is 340 lines." node 1 runs 6.12. How Docker builds the map (from the source, `daemon/internal/usergroup/lookup_unix.go`):

```go
func lookupSubRangesFile(path string, usr user.User) ([]user.IDMap, error) {
	uidstr := strconv.Itoa(usr.Uid)
	rangeList, err := user.ParseSubIDFileFilter(path, func(sid user.SubID) bool {
		return sid.Name == usr.Name || sid.Name == uidstr
	})
	if err != nil {
		return nil, err
	}
	if len(rangeList) == 0 {
		return nil, fmt.Errorf("no subuid ranges found for user %q", usr.Name)
	}

	idMap := []user.IDMap{}

	containerID := int64(0)
	for _, idrange := range rangeList {
		idMap = append(idMap, user.IDMap{
			ID:       containerID,
			ParentID: idrange.SubID,
			Count:    idrange.Count,
		})
		containerID = containerID + idrange.Count
	}
	return idMap, nil
}
```

- **`sid.Name == usr.Name || sid.Name == uidstr`**: a line counts if it names the user or the user's UID.
- **`containerID = containerID + idrange.Count`**: each range continues where the last one ended, in the file's order. Nothing limits the count, and nothing checks for overlaps with other users.
- **`no subuid ranges found for user`**: the same message for `/etc/subuid` and `/etc/subgid`, below.

Which host UID is container UID 5500?

```console runnable
$ docker run -d --name hi --user 5500:5500 alpine:3.22 sleep 300 >/dev/null && ps -eo user,group,comm | grep -w sleep
350500   305500   sleep
```

- **`350500`**: 5500 is in the sixth range, which starts at container UID 5000: 350000 + 500.
- **`305500`**: GID 5500, in the single GID range: 300000 + 5500.

The group part of the value is checked and then not used for the map. `users` has no line in `/etc/subgid`:

```console runnable
$ grep -c '^users:' /etc/subgid; jq '.["userns-remap"] = "remap:users"' /etc/docker/daemon.json > /tmp/daemon.json && cp /tmp/daemon.json /etc/docker/daemon.json && sandbox-dockerd restart && docker info -f '{{.DockerRootDir}}' && docker run --rm alpine:3.22 cat /proc/self/gid_map
0
/var/lib/docker/300000.300000
         0     300000      65536
```

- **`0`**: no `users:` line.
- **`/var/lib/docker/300000.300000`** and **`0  300000  65536`**: the same data root and the same `gid_map` as with `remap` alone. `LoadIdentityMapping` reads both files for the user's name.

## When it does not start

Every bad value stops the daemon as it starts, before it does anything else. With node 1's daemon stopped (`sandbox-dockerd stop`), `dockerd` run by hand prints the error and exits. `daemon.json` must not have the key at the same time:

```console runnable
$ sandbox-dockerd stop; dockerd --userns-remap=dockremap
unable to configure the Docker daemon with file /etc/docker/daemon.json: the following directives are specified both as a flag and in the configuration file: userns-remap: (from flag: dockremap, from file: default)
```

- **`the following directives are specified both as a flag and in the configuration file: userns-remap: (from flag: dockremap, from file: default)`**. The dockerd reference: "You can't set options in `daemon.json` that have already been set on daemon startup as a flag."

With the key removed from the file:

```console runnable
$ jq 'del(.["userns-remap"])' /etc/docker/daemon.json > /tmp/daemon.json && cp /tmp/daemon.json /etc/docker/daemon.json; dockerd --userns-remap=nouser
Error during uid lookup for "nouser": getent unable to find entry "nouser" in passwd database
```

- **`getent unable to find entry "nouser" in passwd database`**: Docker reads `/etc/passwd`, then asks `getent`, which covers users from LDAP or other sources.

A user with no ranges:

```console runnable
$ adduser -D -H remap && id remap && dockerd --userns-remap=remap
uid=1000(remap) gid=1000(remap) groups=1000(remap)
time="2026-10-06T00:14:39.076276170Z" level=info msg="User namespaces: ID ranges will be mapped to subuid/subgid ranges of: remap"
error creating ID mappings: no subuid ranges found for user "remap"
```

- **`User namespaces: ID ranges will be mapped to subuid/subgid ranges of: remap`**: the user and group resolved.
- **`error creating ID mappings: no subuid ranges found for user "remap"`**.

A range in `/etc/subuid` and none in `/etc/subgid`:

```console runnable
$ echo remap:300000:65536 >> /etc/subuid && dockerd --userns-remap=remap
time="2026-10-06T00:14:39.091924295Z" level=info msg="User namespaces: ID ranges will be mapped to subuid/subgid ranges of: remap"
error creating ID mappings: no subuid ranges found for user "remap"
```

- The same message, **`no subuid ranges`**: it is `/etc/subgid` that has no line for `remap`. Check both files.

A user whose primary group has another name:

```console runnable
$ adduser -D -H -G users remap2 && id remap2 && dockerd --userns-remap=remap2
uid=1001(remap2) gid=100(users) groups=100(users),100(users)
Error during gid lookup for "remap2": getent unable to find entry "remap2" in group database
```

- **`adduser -D -H -G users remap2`**: BusyBox puts `remap2` in the existing group `users` (GID 100) and makes no group `remap2`.
- **`Error during gid lookup for "remap2"`**: without `:group`, Docker looks up a group with the user's name.

```console runnable
$ dockerd --userns-remap=remap:4242; dockerd --userns-remap=remap:nogroup; dockerd --userns-remap=remap:remap:remap
Gid 4242 has no entry in /etc/passwd: getent unable to find entry "4242" in group database
time="2026-10-06T00:14:39.144038337Z" level=info msg="User namespaces: ID ranges will be mapped to subuid/subgid ranges of: remap"
error creating ID mappings: no subuid ranges found for user "remap"
Invalid user/group specification in --userns-remap: "remap:remap:remap"
```

- **`Gid 4242 has no entry in /etc/passwd`**: a numeric group that does not exist. The message says `/etc/passwd`; the lookup was in the group database, as its second half says.
- **`remap:nogroup`**: no error about the group, because Alpine has one called `nogroup` (`nogroup:x:65533:` in `/etc/group`). The group resolved, and the ranges failed as before. A group that does not exist stops it earlier, with `Error during groupname lookup for` and its name (from the source, below).
- **`Invalid user/group specification in --userns-remap: "remap:remap:remap"`**: more than one colon.

The parser (from the source, `daemon/daemon_unix.go`):

```go
// Parse the remapped root (user namespace) option, which can be one of:
//
// - username            - valid username from /etc/passwd
// - username:groupname  - valid username; valid groupname from /etc/group
// - uid                 - 32-bit unsigned int valid Linux UID value
// - uid:gid             - uid value; 32-bit unsigned int Linux GID value
//
// If no groupname is specified, and a username is specified, an attempt
// will be made to lookup a gid for that username as a groupname
//
// If names are used, they are verified to exist in passwd/group
func parseRemappedRoot(usergrp string) (string, string, error) {
```

```go
	if len(idparts) == 2 {
		// groupname or gid is separately specified and must be resolved
		// to an unsigned 32-bit gid
		if gid, err := strconv.ParseInt(idparts[1], 10, 32); err == nil {
			// must be a gid, take it as valid
			groupID = int(gid)
			lgrp, err := usergroup.LookupGID(groupID)
			if err != nil {
				return "", "", fmt.Errorf("Gid %d has no entry in /etc/passwd: %v", groupID, err)
			}
			groupname = lgrp.Name
		} else {
			// not a number; attempt a lookup
			if _, err := usergroup.LookupGroup(idparts[1]); err != nil {
				return "", "", fmt.Errorf("Error during groupname lookup for %q: %v", idparts[1], err)
			}
			groupname = idparts[1]
		}
	}
```

- **`ParseInt(idparts[1], 10, 32)`**: a number is a GID, looked up in the group database, with the message that names `/etc/passwd`.
- **`LookupGroup(idparts[1])`**: a name must exist; it is kept only as text.

And the containerd image store asked for explicitly:

```console runnable
$ printf '{"features": {"containerd-snapshotter": true}}' > /root/snap.json && dockerd --config-file /root/snap.json --userns-remap=dockremap
time="2026-10-06T00:14:39.171537462Z" level=info msg="User namespaces: ID ranges will be mapped to subuid/subgid ranges of: dockremap"
containerd-snapshotter is explicitly enabled, but is not compatible with userns remapping. Please disable userns remapping or containerd-snapshotter
```

- **`containerd-snapshotter is explicitly enabled, but is not compatible with userns remapping`**: `"features": {"containerd-snapshotter": true}` and remapping exclude each other.

## "default" without dockremap

The docs: "If you specify `default`, a user and group `dockremap` is created and used for this purpose." On node 1, with `dockremap` removed from all five files (they were put back afterwards):

```console runnable
$ sed -i '/^dockremap:/d' /etc/passwd /etc/group /etc/shadow /etc/subuid /etc/subgid && dockerd --userns-remap=default 2>&1 | cut -c1-400
Error during "dockremap" user creation: error adding user "dockremap": cannot add user; no useradd/adduser binary found
```

- **`cannot add user; no useradd/adduser binary found`**: node 1 has an `adduser`.

```console runnable
$ id dockremap; command -v useradd usermod
id: unknown user dockremap
```

- **`id: unknown user dockremap`**: nothing was created. `command -v` prints nothing: no `useradd`, no `usermod`.

```console runnable
$ ls -l /usr/sbin/adduser /usr/bin/getent
-rwxr-xr-x    1 root     root         67528 Apr 11 09:33 /usr/bin/getent
lrwxrwxrwx    1 root     root            12 Sep 17 17:32 /usr/sbin/adduser -> /bin/busybox
```

- **`/usr/sbin/adduser -> /bin/busybox`**: Alpine's `adduser` is a BusyBox applet. `getent` is a real binary.

Docker refuses a command that resolves to a binary of another name (from the source, `daemon/internal/usergroup/utils_unix.go`):

```go
func resolveBinary(binname string) (string, error) {
	binaryPath, err := exec.LookPath(binname)
	if err != nil {
		return "", err
	}
	resolvedPath, err := filepath.EvalSymlinks(binaryPath)
	if err != nil {
		return "", err
	}
	// only return no error if the final resolved binary basename
	// matches what was searched for
	if filepath.Base(resolvedPath) == binname {
		return resolvedPath, nil
	}
	return "", fmt.Errorf("Binary %q does not resolve to a binary of that name in $PATH (%q)", binname, resolvedPath)
}
```

- **`filepath.Base(resolvedPath) == binname`**: `busybox` is not `adduser`. The flags Docker passes are Debian's `adduser`'s or shadow's `useradd`'s, which BusyBox would not accept anyway (from the source, `daemon/internal/usergroup/add_linux.go`):

```go
func addUser(name string) error {
	once.Do(func() {
		// set up which commands are used for adding users/groups dependent on distro
		if _, err := resolveBinary("adduser"); err == nil {
			userCommand = "adduser"
		} else if _, err := resolveBinary("useradd"); err == nil {
			userCommand = "useradd"
		}
	})
	var args []string
	switch userCommand {
	case "adduser":
		args = []string{"--system", "--shell", "/bin/false", "--no-create-home", "--disabled-login", "--disabled-password", "--group", name}
	case "useradd":
		args = []string{"-r", "-s", "/bin/false", name}
	default:
		return errors.New("cannot add user; no useradd/adduser binary found")
	}

	if out, err := exec.Command(userCommand, args...).CombinedOutput(); err != nil {
		return fmt.Errorf("failed to add user with error: %v; output: %q", err, string(out))
	}
	return nil
}
```

Once the user exists, Docker gives it ranges with `usermod`, also from shadow:

```go
	if len(ranges) == 0 {
		// no UID ranges; let's create one
		startID, err := findNextUIDRange()
		if err != nil {
			return fmt.Errorf("can't find available subuid range: %v", err)
		}
		idRange := fmt.Sprintf("%d-%d", startID, startID+defaultRangeLen-1)
		out, err := exec.Command("usermod", "-v", idRange, name).CombinedOutput()
		if err != nil {
			return fmt.Errorf("unable to add subuid range to user: %q; output: %s, err: %v", name, out, err)
		}
	}
```

- **`findNextUIDRange()`**: the first free block of 65,536 from 100000 up, avoiding the ranges in `/etc/subuid` of the user that runs the daemon, root, and no one else's (`CurrentUserSubUIDs` in `moby/sys/user`). Check the result against the other users' lines.

The docs' warning: "Some distributions do not automatically add the new group to the `/etc/subuid` and `/etc/subgid` files. If that's the case, you may have to manually edit these files and assign non-overlapping ranges." On Alpine, or any host without shadow's tools, create `dockremap` and its ranges by hand, as the sandbox's image did.

## "root"

A value that resolves to root does not remap, but it is not the same as no value:

```console runnable
$ ls -d /var/lib/docker/overlay2; jq '.["userns-remap"] = "root"' /etc/docker/daemon.json > /tmp/daemon.json && cp /tmp/daemon.json /etc/docker/daemon.json && sandbox-dockerd restart && sandbox-dockerd logs 300 | grep -E 'User namespaces|userns remapping|msg="Docker daemon"' | grep -o 'level=.*'
ls: /var/lib/docker/overlay2: No such file or directory
level=warning msg="User namespaces: root cannot be remapped with itself; user namespaces are OFF"
level=warning msg="userns remapping enabled, disabling containerd snapshotter"
level=warning msg="User namespaces: root cannot be remapped with itself; user namespaces are OFF"
level=warning msg="User namespaces: root cannot be remapped with itself; user namespaces are OFF"
level=info msg="Docker daemon" commit=464cd50 containerd-snapshotter=false storage-driver=overlay2 version=29.8.1
```

- **`ls: /var/lib/docker/overlay2: No such file or directory`**: before.
- **`User namespaces: root cannot be remapped with itself; user namespaces are OFF`**, three times.
- **`userns remapping enabled, disabling containerd snapshotter`**, and **`storage-driver=overlay2`**: the image store still changes.

```console runnable
$ docker info -f '{{.Driver}} {{.DockerRootDir}} {{json .SecurityOptions}}'; docker image ls -q | wc -l; ls /var/lib/docker/overlay2
overlay2 /var/lib/docker/0.0 ["name=seccomp,profile=builtin","name=cgroupns"]
0
ls: /var/lib/docker/overlay2: No such file or directory
```

- **`overlay2 /var/lib/docker/0.0`**: a data root named after UID and GID 0, with the graph driver, and no `userns` in the security options.
- **`0`** images. **`/var/lib/docker/overlay2`** still does not exist: the graph driver's directory is inside `0.0`.

From the source (`daemon/daemon_unix.go`, `setupRemappedRoot`):

```go
	if username == "root" {
		// Cannot set up user namespaces with a 1-to-1 mapping; "--root=0:0" is a no-op effectively
		log.G(context.TODO()).Warn("User namespaces: root cannot be remapped with itself; user namespaces are OFF")
		return user.IdentityMapping{}, nil
	}
```

- An empty mapping turns off the user namespaces. The checks for the snapshotter and the data root look only at whether `userns-remap` is set, so both still apply, with the empty mapping's 0 and 0.

## Turn it off

Remove the key and restart:

```console runnable
$ jq 'del(.["userns-remap"])' /etc/docker/daemon.json > /tmp/daemon.json && cp /tmp/daemon.json /etc/docker/daemon.json && sandbox-dockerd restart && docker info -f '{{.Driver}} {{.DockerRootDir}}'; docker image ls -q | wc -l
overlayfs /var/lib/docker
8
```

- **`overlayfs /var/lib/docker`**: the containerd image store and the original data root.
- **`8`**: the node's eight image references, five tags and three pinned by digest, are back. The docs: "if you disable `userns-remap` you can't access any of the resources created while it was enabled."

The data roots stay on disk:

```console runnable
$ ls -ld /var/lib/docker /var/lib/docker/*.*; du -sh /var/lib/docker/*.*
drwx--x---   16 root     root          4096 Oct  6 00:15 /var/lib/docker
drwx--x---   13 root     root          4096 Oct  6 00:15 /var/lib/docker/0.0
drwx--x---   13 root     165536        4096 Oct  6 00:13 /var/lib/docker/165536.165536
drwx--x---   13 root     300000        4096 Oct  6 00:15 /var/lib/docker/300000.300000
340.0K	/var/lib/docker/0.0
73.9M	/var/lib/docker/165536.165536
9.3M	/var/lib/docker/300000.300000
```

- **`drwx--x---  root root  /var/lib/docker`**: the group is root's again, set by the same `MkdirAllAndChown` with GID 0.
- **`165536.165536`**, **`300000.300000`**, **`0.0`**: one per value tried, with **`73.9M`** of images and containers in the first. They come back if remapping is turned on with the same range.

To free the space for good:

```console runnable
$ rm -rf /var/lib/docker/165536.165536 /var/lib/docker/300000.300000 && ls /var/lib/docker
0.0
buildkit
containerd
containers
engine-id
image
network
plugins
rootfs
runtimes
swarm
tmp
volumes
```

```console runnable
$ rm -rf /var/lib/docker/0.0 && ls /var/lib/docker
buildkit
containerd
containers
engine-id
image
network
plugins
rootfs
runtimes
swarm
tmp
volumes
```

```command
id: userns-host
question: "On a daemon with `userns-remap`, run `alpine:3.22` in the host's user namespace, and remove the container when it exits."
accept:
  - docker run --rm --userns=host alpine:3.22
  - docker run --userns=host --rm alpine:3.22
  - docker container run --rm --userns=host alpine:3.22
pattern: '^docker (container )?run (--rm --userns[= ]host|--userns[= ]host --rm) alpine:3\.22$'
```

```mistakes
- **Expecting the old images after turning remapping on.** They are in `/var/lib/docker`, and the remapped daemon uses `/var/lib/docker/<uid>.<gid>`.
- **Making a bind-mounted folder world-writable so a remapped container can write it.** Give it to the range with `chown 165536:165536` (container root) or the range's start plus the container user's UID.
- **Using the rootless formula.** With `userns-remap`, container UID *n* is the range's start plus *n*, across several ranges in the files' order.
- **Reaching for `--privileged` or `--network=host` on a remapped daemon.** Add `--userns=host`, and know that the container then runs as the host's root, with image files owned by the range.
- **Expecting `docker exec --userns=host`.** `docker exec` has no such flag; the process joins the container's namespaces.
- **Explicitly turning on the containerd image store with remapping.** The daemon refuses to start.
- **Relying on `"default"` on a host without shadow's `useradd` and `usermod`.** Create `dockremap` and its ranges yourself.
- **Reading "no subuid ranges" as a problem in `/etc/subuid` only.** The same message covers a missing line in `/etc/subgid`.
- **Replacing `daemon.json` with only the new key.** Keep the settings that are there, such as the sandbox's mirror.
- **A range that overlaps another user's.** Docker does not check, and two users' containers would then share host UIDs.
```

## Practice

```task
id: remap-to-user
title: Containers as a range of your own
goal: |
  On node 1:

  - create a user `remap`, with its own group, and give it the subordinate UID and GID range `300000:65536`
  - make the daemon remap containers to `remap`, keeping everything else in `daemon.json`, and restart it
  - run a container `writer` from `alpine:3.22` with `/root/lab/userns/data` mounted at `/data`, running `sh -c 'echo hi > /data/hello; sleep infinity'`

  The container must be able to write the folder without the folder being writable by everyone.
hints:
  - "`adduser -D -H remap` creates the user and a group of the same name. Append `remap:300000:65536` to `/etc/subuid` and to `/etc/subgid`."
  - "`jq '. + {\"userns-remap\": \"remap\"}'` on `/etc/docker/daemon.json`, then `sandbox-dockerd restart`."
  - "Container root is host UID 300000: `chown 300000:300000 /root/lab/userns/data`."
setup: |
  docker rm -f -v writer >/dev/null 2>&1
  deluser remap 2>/dev/null; delgroup remap 2>/dev/null
  sed -i '/^remap:/d' /etc/subuid /etc/subgid
  sandbox-dockerd config-reset >/dev/null 2>&1
  rm -rf /root/lab/userns /var/lib/docker/300000.300000
  true
checks:
  - name: The daemon remaps to remap's range
    run: docker info -f '{{json .SecurityOptions}}' | grep -o name=userns && docker info -f '{{.DockerRootDir}}'
    expect: |-
      name=userns
      /var/lib/docker/300000.300000
  - name: daemon.json still has the mirror
    run: docker info -f '{{.RegistryConfig.Mirrors}}'
    expect: "[http://mirror:5000/]"
  - name: writer runs with container UID 0 as host UID 300000
    run: docker exec writer cat /proc/self/uid_map | tr -s ' ' | sed 's/^ //'
    expect: 0 300000 65536
  - name: hello belongs to 300000 on the host, and the folder is not world-writable
    run: stat -c '%u %g' /root/lab/userns/data/hello && cat /root/lab/userns/data/hello && stat -c '%A' /root/lab/userns/data | cut -c9
    expect: |-
      300000 300000
      hi
      -
solution: |
  adduser -D -H remap
  echo remap:300000:65536 >> /etc/subuid
  echo remap:300000:65536 >> /etc/subgid
  jq '. + {"userns-remap": "remap"}' /etc/docker/daemon.json > /tmp/daemon.json && cp /tmp/daemon.json /etc/docker/daemon.json
  sandbox-dockerd restart
  mkdir -p /root/lab/userns/data && chown 300000:300000 /root/lab/userns/data
  docker run -d --name writer -v /root/lab/userns/data:/data alpine:3.22 sh -c 'echo hi > /data/hello; sleep infinity'
```

```exercise
id: host-agent
title: An agent that needs the host
prompt: |
  A monitoring agent must see the host's processes and network, and the daemon remaps containers. Write a Compose file with one service, `agent`, from `alpine:3.22`, running `sleep infinity` in the host's PID and network namespaces.

  The checker turns on `userns-remap` if it is off, then runs `docker compose up -d` in the file's folder.
file: /root/lab/userns/agent/compose.yaml
lang: yaml
starter: |
  services:
    agent:
      image: alpine:3.22
      command: sleep infinity
lint:
  - name: Shares the host's PID namespace
    match: 'pid:\s*"?host'
  - name: Shares the host's network
    match: 'network_mode:\s*"?host'
before: |
  if ! docker info -f '{{json .SecurityOptions}}' 2>/dev/null | grep -q name=userns; then
    jq '. + {"userns-remap": "default"}' /etc/docker/daemon.json > /tmp/daemon.json && cp /tmp/daemon.json /etc/docker/daemon.json && sandbox-dockerd restart >/dev/null
  fi
  cd /root/lab/userns/agent && docker compose down >/dev/null 2>&1; true
checks:
  - name: agent runs in the host's PID and network namespaces
    run: cd /root/lab/userns/agent && docker compose up -d >/dev/null 2>&1; docker inspect -f '{{.HostConfig.PidMode}} {{.HostConfig.NetworkMode}} {{.State.Running}}' $(docker compose ps -q agent)
    expect: host host true
  - name: It runs with the host's user IDs
    run: cd /root/lab/userns/agent && cat /proc/$(docker inspect -f '{{.State.Pid}}' $(docker compose ps -q agent))/uid_map | tr -s ' ' | sed 's/^ //'
    expect: 0 0 4294967295
solution: |
  services:
    agent:
      image: alpine:3.22
      command: sleep infinity
      pid: host
      network_mode: host
      userns_mode: host
```
