---
id: read-only-rootfs
title: Read-only root filesystem
summary: "If nothing in a container can change its own files, an attacker can't replace programs, edit configuration or leave anything behind that survives a restart. Measure what `--read-only` really covers: the root and the three network files, but not `/dev`, `/dev/shm`, volumes or an image's `VOLUME`; where new files can still run; what `docker cp` and `docker diff` do. Then find the paths a program writes and build a read-only nginx with three capabilities, from the CLI and in Compose."
minutes: 30
objectives:
  - Run a container with `--read-only` and list exactly which paths stay writable, and why
  - Explain where a dropped binary can still run, what `noexec` stops, and how a non-root user closes the gap
  - Find the paths a program writes with `docker diff`, and give each the right storage
  - Predict what `docker cp`, `-w` and an image's `VOLUME` do with a read-only root
  - Configure `read_only` and `tmpfs` in Compose, together with dropped capabilities
sources:
  - title: "docker container run: --read-only"
    url: https://docs.docker.com/reference/cli/docker/container/run/#read-only
  - title: tmpfs mounts
    url: https://docs.docker.com/engine/storage/tmpfs/
  - title: "Compose file reference: read_only"
    url: https://docs.docker.com/reference/compose-file/services/#read_only
resources:
  - title: "Moby docker-v29.8.1: daemon/oci_linux.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/oci_linux.go
    kind: reference
    note: "Root.Readonly in the spec, and the ro option added to the daemon's own mounts."
  - title: "Moby docker-v29.8.1: daemon/archive_unix.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/archive_unix.go
    kind: reference
    note: "checkWritablePath: why docker cp refuses a read-only root."
  - title: "Compose file reference: tmpfs"
    url: https://docs.docker.com/reference/compose-file/services/#tmpfs
    kind: reference
    note: "tmpfs paths for a service, short and with options."
  - title: "docker container diff"
    url: https://docs.docker.com/reference/cli/docker/container/diff/
    kind: reference
    note: "Run the program normally once and diff it: the list is exactly the paths it writes."
  - title: "OWASP Docker Security Cheat Sheet"
    url: https://cheatsheetseries.owasp.org/cheatsheets/Docker_Security_Cheat_Sheet.html
    kind: guide
    note: "Rule: set the filesystem and volumes to read-only."
---

If nothing in a container can change its own files, an attacker who gets in can't replace a program, edit the configuration, install tools with the package manager, or leave anything behind that survives a restart. `--read-only` does that for the container's root filesystem. This lesson measures exactly what it covers and what it doesn't, finds the paths a program writes, and builds a locked-down nginx, from the CLI and in Compose. *tmpfs mounts* in [[storage]] covers the tmpfs options themselves.

## What --read-only does

"The `--read-only` flag mounts the container's root filesystem as read only prohibiting writes to locations other than the specified volumes for the container" (from the docs).

```console runnable
$ docker run --rm --read-only alpine:3.22 sh -c 'touch /etc/x; echo "touch exit $?"; apk add --no-cache curl 2>&1 | head -2'
touch: /etc/x: Read-only file system
touch exit 1
ERROR: Unable to lock database: Read-only file system
ERROR: Failed to open apk database: Read-only file system
```

`touch /etc/x` fails with `Read-only file system` (exit status 1), even as root. `apk add` can't even lock its database. Every file of the image stays exactly as it was built.

```console runnable
$ docker run -d --name ro1 --read-only alpine:3.22 sleep 1d >/dev/null; docker inspect -f '{{.HostConfig.ReadonlyRootfs}}' ro1; docker exec ro1 awk '$2 == "/" {split($4, o, ","); print $1, $2, $3, o[1], o[2]}' /proc/mounts
true
overlay / overlay ro relatime
```

`HostConfig.ReadonlyRootfs` is `true`, and the container's `/` is the overlay mount with the `ro` option. The daemon puts the flag in the OCI spec it gives runc, `Root.Readonly`, then makes sure the working folder exists (from the source, `daemon/oci_linux.go`):

```go
		s.Root = &specs.Root{
			Path:     c.BaseFS,
			Readonly: c.HostConfig.ReadonlyRootfs,
		}
		if err := c.SetupWorkingDirectory(daemon.idMapping.RootPair()); err != nil {
			return err
		}
```

### What stays writable

```console runnable
$ docker exec ro1 sh -c 'for d in /tmp /var/tmp /run /root /dev /dev/shm /dev/mqueue; do touch $d/probe 2>/dev/null && echo "$d writable" || echo "$d read-only"; done; for f in /etc/hosts /etc/resolv.conf /etc/hostname; do (echo >> $f) 2>/dev/null && echo "$f writable" || echo "$f read-only"; done'
/tmp read-only
/var/tmp read-only
/run read-only
/root read-only
/dev writable
/dev/shm writable
/dev/mqueue writable
/etc/hosts read-only
/etc/resolv.conf read-only
/etc/hostname read-only
```

A probe in every usual place. `/tmp`, `/var/tmp`, `/run` and `/root` are part of the root filesystem, so read-only. `/etc/hosts`, `/etc/resolv.conf` and `/etc/hostname` are read-only too. `/dev`, `/dev/shm` and `/dev/mqueue` are writable:

```console runnable
$ docker exec ro1 awk '$2 ~ /^\/(etc|dev)/ {print $2, $3, $4}' /proc/mounts
/dev tmpfs rw,nosuid,size=65536k,mode=755
/dev/pts devpts rw,nosuid,noexec,relatime,gid=5,mode=620,ptmxmode=666
/dev/mqueue mqueue rw,nosuid,nodev,noexec,relatime
/dev/shm tmpfs rw,nosuid,nodev,noexec,relatime,size=65536k
/etc/hostname ext4 ro,relatime,discard
/etc/hosts ext4 ro,relatime,discard
/etc/resolv.conf ext4 ro,relatime,discard
```

They're separate mounts: `/dev` is a 64 MB tmpfs, `/dev/shm` another, `/dev/mqueue` the POSIX message queue file system. The three `/etc` files are bind mounts from the daemon's folder for the container, here mounted `ro`. Two pieces of source explain it. The daemon adds `ro` to every mount it made itself, except five (from the source, `daemon/oci_linux.go`):

```go
		if s.Root.Readonly {
			for i, m := range s.Mounts {
				switch m.Destination {
				case "/proc", "/dev/pts", "/dev/shm", "/dev/mqueue", "/dev":
					continue
				}
				if _, ok := userMounts[m.Destination]; !ok {
					if !slices.Contains(m.Options, "ro") {
						s.Mounts[i].Options = append(s.Mounts[i].Options, "ro")
					}
				}
			}
		}
```

`/proc`, `/dev/pts`, `/dev/shm`, `/dev/mqueue` and `/dev` keep their options. Mounts you asked for (`userMounts`: volumes, bind mounts, tmpfs) keep their own mode. And the three network files are made read-only on purpose (from the source, `daemon/container/container_unix.go`):

```go
	if container.ResolvConfPath != "" {
		if _, err := os.Stat(container.ResolvConfPath); err != nil {
			log.G(ctx).Warnf("ResolvConfPath set to %q, but can't stat this filename (err = %v); skipping", container.ResolvConfPath, err)
		} else {
			writable := !container.HostConfig.ReadonlyRootfs
			if m, exists := container.MountPoints["/etc/resolv.conf"]; exists {
				writable = m.RW
			} else {
				label.Relabel(container.ResolvConfPath, container.MountLabel, shared)
			}
			mounts = append(mounts, Mount{
				Source:      container.ResolvConfPath,
				Destination: "/etc/resolv.conf",
				Writable:    writable,
				Propagation: string(parser.DefaultPropagationMode()),
			})
		}
	}
```

`writable` is the opposite of `ReadonlyRootfs`, unless you mounted something of your own at `/etc/resolv.conf`; `/etc/hosts` and `/etc/hostname` follow the same code.

```console runnable
$ docker run --rm alpine:3.22 awk '$2 ~ /^\/etc/ {print $2, $4}' /proc/mounts
/etc/hostname rw,relatime,discard
/etc/hosts rw,relatime,discard
/etc/resolv.conf rw,relatime,discard
```

Without `--read-only`, the same three files are `rw`.

### Executing from the writable places

A read-only root stops an attacker from changing the image's programs, not from bringing new ones. Where can a new file be run?

```console runnable
$ docker exec ro1 sh -c 'cp /bin/busybox /dev/echo && /dev/echo ran from /dev; cp /bin/busybox /dev/shm/echo && /dev/shm/echo ran from /dev/shm'
ran from /dev
sh: /dev/shm/echo: Permission denied
```

As root, a copy of BusyBox in `/dev` runs: `/dev` is mounted `nosuid` but not `noexec`. In `/dev/shm` it's refused, `Permission denied`, because of `noexec`.

```console runnable
$ docker exec -u 1000 ro1 sh -c 'cp /bin/busybox /dev/bb2; cp /bin/busybox /dev/shm/bb2 && echo copied to /dev/shm; ls -ld /dev /dev/shm'
copied to /dev/shm
drwxr-xr-x    5 root     root           380 Oct  5 01:45 /dev
drwxrwxrwt    2 root     root           100 Oct  5 01:45 /dev/shm
cp: can't create '/dev/bb2': Permission denied
```

As user 1000, `/dev` can't be written at all (`drwxr-xr-x root`), while `/dev/shm` (`drwxrwxrwt`, like `/tmp`) can, but its files can't be executed. A non-root user closes the `/dev` gap. That's why `--read-only` belongs together with *Running as non-root*.

```console runnable
$ docker run --rm --read-only --tmpfs /tmp alpine:3.22 sh -c 'printf "#!/bin/sh\necho script ran\n" > /tmp/s.sh; chmod +x /tmp/s.sh; /tmp/s.sh; sh /tmp/s.sh; grep " /tmp " /proc/mounts'
sh: /tmp/s.sh: Permission denied
script ran
tmpfs /tmp tmpfs rw,nosuid,nodev,noexec,relatime 0 0
```

`noexec` stops one thing: running the file directly (`/tmp/s.sh`, `Permission denied`). It doesn't stop a program that reads the file: `sh /tmp/s.sh` runs it. A `--tmpfs` mount is `noexec` by default (*tmpfs mounts* in [[storage]]). Against an attacker with a shell and an interpreter, `noexec` is a speed bump, not a wall.

### docker cp, docker diff and the workdir

```console runnable
$ docker cp /home/learner/lab/ro/f.txt ro1:/etc/; echo "exit $?"
Error response from daemon: container rootfs is marked read-only
exit 1
```

`docker cp` refuses to write into the root filesystem: `container rootfs is marked read-only`, with exit status 1.

```console runnable
$ docker cp /home/learner/lab/ro/f.txt ro1:/dev/shm/; echo "exit $?"
Error response from daemon: container rootfs is marked read-only
exit 1
```

`/dev/shm` is writable from inside, but `docker cp` still refuses it. The daemon's check (from the source, `daemon/archive_unix.go`):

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

A path inside one of the container's own mounts (`MountPoints`: volumes, bind mounts) follows that mount's `RW`. Everything else, `/dev/shm` included, is "the rootfs", which is read-only.

```console runnable
$ docker run -d --name ro3 --read-only -v rodata:/data alpine:3.22 sleep 1d >/dev/null; docker cp /home/learner/lab/ro/f.txt ro3:/data/ && docker exec ro3 cat /data/f.txt
hello
```

Into a volume at `/data`, `docker cp` works.

```console runnable
$ docker cp ro1:/etc/alpine-release /home/learner/lab/ro/ && cat /home/learner/lab/ro/alpine-release
3.22.6
```

Copying **out** works as always.

```console runnable
$ docker diff ro1 | wc -l; docker run -d --name rw1 alpine:3.22 sleep 1d >/dev/null; docker exec rw1 touch /etc/x /tmp/y; docker diff rw1
0
C /tmp
A /tmp/y
C /etc
A /etc/x
```

`docker diff` on the read-only container prints nothing: its writable layer is empty. On a normal container, `touch /etc/x /tmp/y` shows up as `A` (added) under `C` (changed) folders. A read-only container is identical to its image at every start, which also makes `docker diff` on a normal one the tool for finding writes (below).

```console runnable
$ docker run -d --name wd --read-only -w /newdir alpine:3.22 sleep 1d >/dev/null; docker exec wd sh -c 'pwd; touch /newdir/x'; docker diff wd
/newdir
touch: /newdir/x: Read-only file system
A /newdir
```

One thing does reach the writable layer: a `-w` folder that the image doesn't have. `SetupWorkingDirectory`, in the source above, creates `/newdir` in the container's layer while the daemon builds the spec, before runc mounts the root read-only, so `docker diff` shows `A /newdir`. Writing in it fails like everywhere else.

### Volumes and :ro

```console runnable
$ docker run --rm --read-only -v rodata:/data alpine:3.22 sh -c 'touch /data/ok && echo volume writable'; docker run --rm --read-only -v rodata:/data:ro alpine:3.22 touch /data/ok2
volume writable
touch: /data/ok2: Read-only file system
```

A named volume keeps its own mode in a read-only container: writable. Add `:ro` to make it read-only too.

```console runnable
$ cat /home/learner/lab/ro/vimg/Dockerfile; docker run -d --name rv --read-only ro-vol sleep 1d >/dev/null; docker exec rv sh -c 'touch /data/ok && echo /data writable'; docker inspect -f '{{range .Mounts}}{{.Type}} {{.Destination}} RW={{.RW}}{{end}}' rv
FROM alpine:3.22
VOLUME /data
/data writable
volume /data RW=true
```

An image's `VOLUME` counts: `docker run` creates an anonymous volume for `/data`, mounted `RW=true`, and the container writes there despite `--read-only`. Check an image's volumes with `docker image inspect -f '{{json .Config.Volumes}}'` before relying on `--read-only`.

### After a restart

```console runnable
$ docker run -d --name ro2 --read-only --tmpfs /tmp alpine:3.22 sleep 1d >/dev/null; docker exec ro2 touch /tmp/before-restart; docker exec ro2 ls /tmp; docker restart ro2 >/dev/null; docker exec ro2 ls /tmp | wc -l
before-restart
0
```

A tmpfs is empty again after `docker restart`: whatever an attacker wrote there is gone. Together with the read-only root, a restart puts the container back to exactly the image.

## Finding what a program writes

Most programs write something: a PID file, temporary files, a cache. Read-only, they stop:

```console runnable
$ docker run -d --name ngx-ro --read-only nginx:alpine >/dev/null; sleep 2; docker logs ngx-ro 2>&1 | tail -1; docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' ngx-ro
nginx: [emerg] mkdir() "/var/cache/nginx/client_temp" failed (30: Read-only file system)
exited 1
```

nginx exits with status 1 at start: it can't create `/var/cache/nginx/client_temp`.

```console runnable
$ docker run -d --name probe nginx:alpine >/dev/null; sleep 2; docker diff probe
C /etc
C /etc/nginx
C /etc/nginx/conf.d
C /etc/nginx/conf.d/default.conf
C /run
A /run/nginx.pid
C /var
C /var/cache
C /var/cache/nginx
A /var/cache/nginx/client_temp
A /var/cache/nginx/fastcgi_temp
A /var/cache/nginx/proxy_temp
A /var/cache/nginx/scgi_temp
A /var/cache/nginx/uwsgi_temp
```

Run it normally once and ask `docker diff`. Its list is every path the program and its entrypoint wrote:

- `/run/nginx.pid`: the PID file. Temporary: a tmpfs.
- `/var/cache/nginx/*_temp`: five folders for request bodies and proxied responses. Temporary: a tmpfs.
- `C /etc/nginx/conf.d/default.conf`: changed, not added.

```console runnable
$ docker exec probe ls -la /etc/nginx/conf.d/; docker exec probe sh -c 'ls -la /var/cache/nginx'
total 20
drwxr-xr-x    1 root     root          4096 Oct  5 01:45 .
drwxr-xr-x    1 root     root          4096 Sep 22 21:18 ..
-rw-r--r--    1 root     root          1093 Oct  5 01:45 default.conf
total 32
drwxr-xr-x    1 root     root          4096 Oct  5 01:45 .
drwxr-xr-x    1 root     root          4096 Sep 22 22:09 ..
drwx------    2 nginx    root          4096 Oct  5 01:45 client_temp
drwx------    2 nginx    root          4096 Oct  5 01:45 fastcgi_temp
drwx------    2 nginx    root          4096 Oct  5 01:45 proxy_temp
drwx------    2 nginx    root          4096 Oct  5 01:45 scgi_temp
drwx------    2 nginx    root          4096 Oct  5 01:45 uwsgi_temp
```

`default.conf` was modified at start, by the image's entrypoint script: it adds an IPv6 `listen` line. Read-only, the script notices and moves on (below). The cache folders belong to `nginx` with mode `700`: the master process, running as root, created them and gave them to the workers' user.

Then give each path the storage it needs:

| Path holds | Use |
|---|---|
| Temporary files, PID files, sockets, caches | `--tmpfs`, gone on restart |
| Data that must survive | A named volume |
| Configuration | Baked into the image, or a bind mount with `:ro` |

```console runnable
$ docker run -d --name ngx-ok --read-only --tmpfs /var/cache/nginx --tmpfs /run -p 8131:80 nginx:alpine >/dev/null; sleep 2; curl -s -o /dev/null -w '%{http_code}\n' localhost:8131/; docker logs ngx-ok 2>&1 | grep -c emerg; docker diff ngx-ok | wc -l
200
0
0
```

`--tmpfs /var/cache/nginx --tmpfs /run`: status `200`, no `emerg` in the logs, and `docker diff` has 0 lines.

```console runnable
$ docker run --rm --read-only python:3.12-alpine python -c 'import tempfile; print(tempfile.mkstemp())' 2>&1 | tail -1
FileNotFoundError: [Errno 2] No usable temporary directory found in ['/tmp', '/var/tmp', '/usr/tmp', '/']
```

Python's `tempfile` tries `/tmp`, `/var/tmp`, `/usr/tmp` and the current folder, and fails with `No usable temporary directory found`. Many libraries use it without saying so.

```console runnable
$ docker run --rm --read-only --tmpfs /tmp python:3.12-alpine python -c 'import tempfile; print(tempfile.mkstemp())'
(3, '/tmp/tmpg6_dz3t1')
```

A tmpfs at `/tmp` fixes it.

## A locked-down nginx

Read-only, the default fourteen capabilities dropped to the three nginx uses, and no privilege escalation:

```console runnable
$ docker run -d --name ngx-lock --read-only --tmpfs /var/cache/nginx --tmpfs /run --cap-drop ALL --cap-add CHOWN --cap-add SETUID --cap-add SETGID --security-opt no-new-privileges=true -p 8132:80 nginx:alpine >/dev/null; sleep 2; curl -s -o /dev/null -w '%{http_code}\n' localhost:8132/; docker top ngx-lock -o user,pid,args
200
USER                PID                 COMMAND
root                35900               nginx: master process nginx -g daemon off;
101                 35954               nginx: worker process
101                 35955               nginx: worker process
101                 35956               nginx: worker process
101                 35957               nginx: worker process
```

It serves `200`. The master runs as root, with only `CHOWN`, `SETUID` and `SETGID`, and the workers as `101`.

```console runnable
$ docker run -d --name ngx-nocap --read-only --tmpfs /var/cache/nginx --tmpfs /run --cap-drop ALL nginx:alpine >/dev/null; sleep 2; docker logs ngx-nocap 2>&1 | grep -E 'emerg|alert' | head -2; docker inspect -f '{{.State.Status}}' ngx-nocap
2026/10/05 01:45:51 [emerg] 1#1: chown("/var/cache/nginx/client_temp", 101) failed (1: Operation not permitted)
nginx: [emerg] chown("/var/cache/nginx/client_temp", 101) failed (1: Operation not permitted)
exited
```

Why those three: without any, the master can't give its cache folders to user 101, `chown(...) failed (1: Operation not permitted)`, and exits. `SETUID` and `SETGID` are for starting the workers as `nginx`. Port 80 needs nothing, because the container's network namespace has no privileged ports (*Capabilities and privileges*).

```console runnable
$ docker logs ngx-lock 2>&1 | grep -i 'read-only'; docker exec ngx-lock touch /usr/share/nginx/html/x
10-listen-on-ipv6-by-default.sh: info: can not modify /etc/nginx/conf.d/default.conf (read-only file system?)
touch: /usr/share/nginx/html/x: Read-only file system
```

The entrypoint's notice, harmless, and the site's own files can't be changed: defacing the page needs more than a shell in this container.

## In Compose

```console runnable
$ cd /home/learner/lab/ro/cmp && cat compose.yaml && docker compose -p roc up -d 2>&1 | tail -1; sleep 2; curl -s -o /dev/null -w '%{http_code}\n' localhost:8133/
services:
  web:
    image: nginx:alpine
    read_only: true
    tmpfs:
      - /var/cache/nginx
      - /run:size=1m
    cap_drop: [ALL]
    cap_add: [CHOWN, SETUID, SETGID]
    security_opt:
      - no-new-privileges=true
    ports: ["8133:80"]
 Container roc-web-1 Started
200
```

`read_only: true` is `--read-only`. `tmpfs` takes a list of paths, with `--tmpfs` options after a colon. `cap_drop`, `cap_add` and `security_opt` are the other flags.

```console runnable
$ docker inspect -f '{{.HostConfig.ReadonlyRootfs}} {{json .HostConfig.Tmpfs}}' roc-web-1; docker exec roc-web-1 df -h /run | tail -1
true {"/run":"size=1m","/var/cache/nginx":""}
tmpfs                     1.0M      4.0K   1020.0K   0% /run
```

The container records the same `ReadonlyRootfs` and `Tmpfs` map as `docker run` would, and `/run` is 1 MB.

```console runnable
$ cd /home/learner/lab/ro/cmp && docker compose -p roc down 2>&1 | tail -1
 Network roc_default Removed
```

`down` removes the container and the network.

## When not to

- **A program that writes all over its own files**, such as some CMS or plugin systems that update themselves: read-only breaks it by design. Move the writable parts to volumes, or accept a writable container and rely on the other layers.
- **Development containers** that install packages as you work.
- **A temporary debugging session.** `docker exec` into a read-only container works, but its tools can't be installed; use a sidecar that shares its namespaces (*Exec, cp, and debug sidecars* in [[debugging]]).

```quiz
id: ro-volume
question: A container runs with `--read-only` and `-v uploads:/data`. Can the app write to `/data`?
options:
  - text: Yes, mounts you add keep their own read-write mode
    correct: true
  - No, --read-only covers every mount
  - Only if it runs as root
  - Only for tmpfs mounts
explain: --read-only applies to the root filesystem from the image. Add :ro to make a mount read-only too.
```

```quiz
id: image-volume
question: An image declares `VOLUME /data`. A container from it runs with `--read-only` and no `-v`. Can it write to `/data`?
options:
  - No, nothing is writable without a mount you add
  - text: Yes, Docker creates an anonymous volume for /data, mounted read-write
    correct: true
  - Only after docker volume create
  - Only as root
explain: "Check `Config.Volumes` of an image before relying on --read-only."
```

```quiz
id: dev-exec
question: In a `--read-only` container running as root with no other options, an attacker copies a binary to a writable place and runs it. Where does that work?
options:
  - Nowhere, the root filesystem is read-only
  - In /tmp
  - In /dev/shm
  - text: In /dev, a tmpfs mounted without noexec
    correct: true
explain: "/dev/shm is noexec and /tmp is read-only. /dev is writable only by root, so a non-root user closes the gap."
```

```quiz
id: diff-find
question: What's the quickest way to learn which paths a program writes, before making it read-only?
options:
  - Read its source code
  - text: Run it normally once and look at `docker diff`
    correct: true
  - Use --privileged and watch for errors
  - Check docker stats
explain: The writable layer records every added and changed path.
```

```quiz
id: cp-shm
question: "`docker cp file.txt ro:/dev/shm/` fails on a `--read-only` container, although processes inside can write to /dev/shm. Why?"
options:
  - /dev/shm is noexec
  - text: docker cp only allows paths inside the container's own volumes and bind mounts once the root is read-only
    correct: true
  - docker cp can't copy into tmpfs at all
  - The file is too big for /dev/shm
explain: "`checkWritablePath` looks at the container's mount points; /dev/shm isn't one, so it counts as the read-only rootfs."
```

```command
id: ro-cmd
question: Run `alpine:3.22` in the background as `worker` (`sleep 1d`) with a read-only root filesystem and a tmpfs at `/tmp`.
accept:
  - docker run -d --name worker --read-only --tmpfs /tmp alpine:3.22 sleep 1d
  - docker run -d --read-only --tmpfs /tmp --name worker alpine:3.22 sleep 1d
  - docker run -d --name worker --tmpfs /tmp --read-only alpine:3.22 sleep 1d
pattern: '^docker (container )?run -d (?=.*--name[ =]worker )(?=.*--read-only )(?=.*--tmpfs[ =]/tmp )(--name[ =]worker |--read-only |--tmpfs[ =]/tmp ){3}alpine:3\.22 sleep 1d$'
```

```command
id: ro-check-cmd
question: Print whether the container `web` has a read-only root filesystem (`true` or `false`).
accept:
  - docker inspect -f '{{.HostConfig.ReadonlyRootfs}}' web
  - docker inspect --format '{{.HostConfig.ReadonlyRootfs}}' web
  - docker container inspect -f '{{.HostConfig.ReadonlyRootfs}}' web
pattern: '^docker (container )?inspect (-f|--format)[ =](''|")\{\{ ?\.HostConfig\.ReadonlyRootfs ?\}\}(''|") web$'
```

```mistakes
- **Making everything read-only without testing**, then fighting startup errors. Run it once and `docker diff` first.
- **tmpfs for data that must survive.** Use a volume.
- **Assuming `--read-only` covers volumes**, including the anonymous ones from an image's `VOLUME`. Add `:ro` where needed.
- **Thinking `noexec` stops scripts.** `sh /tmp/x.sh` still runs.
- **Read-only, but root.** `/dev` is writable and executable for root; add a non-root user.
- **Writable configuration folders** in production. Bake configuration into the image or mount it `:ro`.
- **Forgetting `/tmp`** for programs that use temporary files without saying so, such as Python's `tempfile`.
```

## Practice

```task
id: ro-nginx
title: nginx on a read-only filesystem
goal: |
  Run `nginx:alpine` in the background as `ro-nginx` with a read-only root filesystem, published on host port **8125**, giving it the writable paths it needs as tmpfs mounts.
hints:
  - "Run it once without `--read-only` and look at `docker diff`."
checks:
  - name: The root filesystem is read-only and nginx is up
    run: docker inspect -f '{{.HostConfig.ReadonlyRootfs}} {{.State.Status}}' ro-nginx; curl -s localhost:8125 | grep -o 'Welcome to nginx!' | head -1
    expect: |-
      true running
      Welcome to nginx!
    within: 20
  - name: The image's files can't be changed
    run: docker exec ro-nginx sh -c 'touch /etc/x 2>&1; true'
    match: '.*Read-only file system.*'
  - name: Nothing was written to the container's layer
    run: docker diff ro-nginx | wc -l
    expect: "0"
solution: |
  docker run -d --name ro-nginx --read-only --tmpfs /var/cache/nginx --tmpfs /run -p 8125:80 nginx:alpine
```

```task
id: sealed
title: Read-only, non-root, no capabilities
goal: |
  Run `alpine:3.22` in the background as `sealed` (`sleep 1d`) with a read-only root filesystem, as user `1000:1000`, with every capability dropped, and with a writable tmpfs at `/tmp` that the user can write to.
checks:
  - name: Read-only, user 1000:1000, no capabilities
    run: docker inspect -f '{{.HostConfig.ReadonlyRootfs}} {{.Config.User}} {{json .HostConfig.CapDrop}}' sealed
    expect: true 1000:1000 ["ALL"]
  - name: /tmp is writable, the rest isn't
    run: docker exec sealed sh -c 'touch /tmp/ok && echo tmp-ok; touch /etc/x 2>&1; touch /dev/x 2>&1; true'
    match: 'tmp-ok\ntouch: /etc/x: Read-only file system\ntouch: /dev/x: Permission denied'
solution: |
  docker run -d --name sealed --read-only --user 1000:1000 --cap-drop ALL --tmpfs /tmp alpine:3.22 sleep 1d
```

```exercise
id: hardened
title: A read-only stack
prompt: |
  Write a Compose file for the project `hardened`:

  - `web`: `nginx:alpine`, read-only root filesystem with tmpfs mounts for the paths nginx writes, published on host port **8128**
  - `app`: `busybox`, read-only root filesystem, running `sh -c 'date > /data/started; sleep 1d'`, with a named volume `app-data` at `/data`

  The checker starts the project and tries to write where it shouldn't.
file: /home/learner/lab/m10/hardened/compose.yaml
lang: yaml
starter: |
  name: hardened
  services:
before: cd /home/learner/lab/m10/hardened 2>/dev/null && docker compose down -v >/dev/null 2>&1; true
checks:
  - name: Both services start with read-only root filesystems
    run: cd /home/learner/lab/m10/hardened && docker compose up -d >/dev/null 2>&1; sleep 2; docker inspect -f '{{.HostConfig.ReadonlyRootfs}} {{.State.Status}}' hardened-web-1 hardened-app-1
    expect: |-
      true running
      true running
  - name: web serves on 8128
    run: curl -s localhost:8128 | grep -o 'Welcome to nginx!' | head -1
    expect: Welcome to nginx!
  - name: app wrote to its volume but can't write elsewhere
    run: docker exec hardened-app-1 sh -c 'test -s /data/started && echo data-ok; touch /bin/x 2>/dev/null || echo image-protected'
    expect: |-
      data-ok
      image-protected
solution: |
  name: hardened
  services:
    web:
      image: nginx:alpine
      read_only: true
      tmpfs:
        - /var/cache/nginx
        - /run
      ports: ["8128:80"]
    app:
      image: busybox
      read_only: true
      command: ["sh", "-c", "date > /data/started; sleep 1d"]
      volumes:
        - app-data:/data
  volumes:
    app-data:
```
