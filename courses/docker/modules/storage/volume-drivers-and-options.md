---
id: volume-drivers-and-options
title: Volume drivers and options
summary: "A volume is not always a directory on the host. Give the local driver a type, a device and mount options, and it becomes an NFS export, a piece of memory shared by several containers, or a host directory under a volume's name. See what create checks and what it doesn't, when the daemon mounts and unmounts, what a hard NFS mount does when the server goes away, how passwords and addresses are handled, why changing options means recreating the volume, and where volume plugins take over."
minutes: 32
objectives:
  - Create volumes with the local driver's type, device and o options, from the CLI, --mount and Compose, and know what create checks
  - Predict when the daemon mounts and unmounts a volume with options, and what that means for a tmpfs volume and the copy rule
  - Mount an NFS export as a volume, read the errors a wrong option gives, and choose between hard and soft
  - Change a volume's options by recreating it, and know when a volume plugin is the better tool
sources:
  - title: Volumes
    url: https://docs.docker.com/engine/storage/volumes/
  - title: docker volume create
    url: https://docs.docker.com/reference/cli/docker/volume/create/
  - title: "Compose file reference: volumes"
    url: https://docs.docker.com/reference/compose-file/volumes/
resources:
  - title: "nfs(5)"
    url: https://man7.org/linux/man-pages/man5/nfs.5.html
    kind: reference
    note: "Every NFS mount option the o= option can carry: nfsvers, soft, timeo and the rest."
  - title: "mount(8)"
    url: https://man7.org/linux/man-pages/man8/mount.8.html
    kind: reference
    note: "The type, device and options that the local driver hands to the kernel."
  - title: "Docker volume plugins"
    url: https://docs.docker.com/engine/extend/plugins_volume/
    kind: docs
    note: "The protocol a volume driver other than local speaks with the daemon."
---
## A driver, and its options

Every volume has a **driver**. `local` is the default, and the only one a fresh daemon has:

```console runnable
$ docker info -f '{{json .Plugins.Volume}}'; docker volume create -d nosuch x
["local"]
Error response from daemon: create x: error looking up volume plugin nosuch: plugin "nosuch" not found
```

- **`Plugins.Volume`** in `docker info`: `["local"]`.
- **`-d nosuch`**: the daemon looks for a volume plugin of that name, and there is none.

Without options, `local` makes a directory, `/var/lib/docker/volumes/<name>/_data`. Given options, it mounts something on that directory instead. "Under the hood, the `--mount` flag using the `local` storage driver invokes the Linux `mount` syscall and forwards the options you pass to it unaltered" (from the docs, *Volumes*):

```bash
mount -t <type> <device> <mountpoint> -o <o>
```

| `-o` | Means | Example |
| --- | --- | --- |
| `type` | the filesystem type | `nfs`, `cifs`, `tmpfs`, `ext4`, or `none` for a bind |
| `device` | what to mount | `:/media` on an NFS server, `tmpfs`, `/dev/sdb1`, a host path |
| `o` | the mount options, comma-separated | `addr=127.0.0.1,nfsvers=4.2`, `size=64m`, `bind` |
| `size` | a disk quota, not a mount option | `10m` |

```diagram volume-options
```

When you create the volume, the daemon checks the option names, and nothing else:

```console runnable
$ docker volume create -o foo=bar bad; docker volume create -o type=tmpfs half; docker volume create -o o=size=1m half2; docker volume create -o size=10m sized
Error response from daemon: create bad: invalid option: "foo"
Error response from daemon: create half: missing required option: "device"
Error response from daemon: create half2: missing required option: "device"
Error response from daemon: create sized: quota size requested but no quota support
```

- **`invalid option: "foo"`**: only `type`, `o`, `device` and `size` exist.
- **`missing required option: "device"`**: `type` needs `device`, and `o` needs both.
- **`quota size requested but no quota support`**: `size` needs Docker's data root on XFS mounted with project quotas. node1's is ext4.

```console runnable
$ docker volume ls -q | wc -l
0
```

Not one volume was created. The rules, from the source (`daemon/volume/local/local_unix.go`):

```go
var (
	validOpts = map[string]struct{}{
		"type":   {}, // specify the filesystem type for mount, e.g. nfs
		"o":      {}, // generic mount options
		"device": {}, // device to mount from
		"size":   {}, // quota size limit
	}
	mandatoryOpts = map[string][]string{
		"device": {"type"},
		"type":   {"device"},
		"o":      {"device", "type"},
	}
)
```

```quiz
id: local-opts-checked
question: "`docker volume create -o size=10m sized` fails with `quota size requested but no quota support`, and `docker volume ls -q` is empty. What is the daemon checking at create time?"
options:
  - text: "Only that the option names are among `type`, `o`, `device` and `size`, and that each one's companions are present - plus, for `size`, that the data root can enforce a quota"
    correct: true
  - text: "Everything: the device exists, the server answers and the quota fits"
    why: "The next sections show a nonexistent directory and an unreachable NFS server both accepted at create time and failing at first use."
  - text: "Nothing. Volume options are passed through and only the kernel validates them"
    why: "`-o foo=bar` is refused with `invalid option: \"foo\"`, so names are checked."
  - text: "That the filesystem type in `type` is one the kernel has, which is why `size` failed"
    why: "`size` is not a mount option at all - it is a quota - and the failure names quota support, not a filesystem type."
explain: "The source lists four valid options and the companions each requires: `device` needs `type`, `type` needs `device`, and `o` needs both. A quota needs Docker's data root on XFS mounted with project quotas, and node1's is ext4. The useful consequence is that a successful `docker volume create` tells you almost nothing about whether the volume will mount."
```

## When the mount happens

A tmpfs volume, 64 MB, owned by uid 1000, mode `0700`:

```console runnable
$ docker volume create -o type=tmpfs -o device=tmpfs -o o=size=64m,uid=1000,mode=0700 scratch; docker volume inspect scratch
scratch
[
    {
        "CreatedAt": "2026-10-05T14:10:31Z",
        "Driver": "local",
        "Labels": null,
        "Mountpoint": "/var/lib/docker/volumes/scratch/_data",
        "Name": "scratch",
        "Options": {
            "device": "tmpfs",
            "o": "size=64m,uid=1000,mode=0700",
            "type": "tmpfs"
        },
        "Scope": "local"
    }
]
```

**`Options`** holds the three options as given. Nothing is mounted yet:

```console runnable
$ grep -c volumes/scratch /proc/mounts; docker run -d --name t1 -v scratch:/s alpine:3.22 sleep 1d >/dev/null; docker run -d --name t2 -v scratch:/s alpine:3.22 sleep 1d >/dev/null; grep volumes/scratch /proc/mounts
0
tmpfs /var/lib/docker/volumes/scratch/_data tmpfs rw,relatime,size=65536k,mode=700,uid=1000 0 0
```

- **`0`** before any container: creating mounts nothing.
- **One** mount for two containers: `tmpfs` at `_data`, with `size=65536k,mode=700,uid=1000`, the options as the kernel reports them.

```console runnable
$ docker exec t1 sh -c 'echo kept > /s/f'; docker exec t2 cat /s/f; docker exec t1 stat -c '%u %a' /s; docker exec t1 df -h /s
kept
1000 700
Filesystem                Size      Used Available Use% Mounted on
tmpfs                    64.0M      4.0K     64.0M   0% /s
```

- **`kept`**: one tmpfs, shared by `t1` and `t2`. `--tmpfs` would have given each container its own (*tmpfs mounts*).
- **`1000 700`**, **`64.0M`**: the options took effect.

```console runnable
$ docker rm -f t2 >/dev/null; grep -c volumes/scratch /proc/mounts; docker stop -t 0 t1 >/dev/null; grep -c volumes/scratch /proc/mounts; docker start t1 >/dev/null; docker exec t1 ls -A /s | wc -l
1
0
0
```

- **`1`** after `t2` is removed: `t1` still uses it.
- **`0`** after `t1` stops: the last user is gone, so the daemon unmounted it, and a tmpfs that is unmounted is gone.
- **`0`** files after `t1` starts again: a new, empty tmpfs.

The daemon counts the users (from the source, `daemon/volume/local/local.go`):

```go
func (v *localVolume) Mount(id string) (string, error) {
	v.m.Lock()
	defer v.m.Unlock()
	logger := log.G(context.TODO()).WithField("volume", v.name)
	if v.needsMount() {
		if !v.active.mounted {
			logger.Debug("Mounting volume")
			if err := v.mount(); err != nil {
				return "", errdefs.System(err)
			}
			v.active.mounted = true
		}
		v.active.count++
		logger.WithField("active mounts", v.active).Debug("Incremented active mount count")
	}
	if err := v.postMount(); err != nil {
		return "", err
	}
	return v.path, nil
}

// Unmount dereferences the id, and if it is the last reference will unmount any resources
// that were previously mounted.
func (v *localVolume) Unmount(id string) error {
	v.m.Lock()
	defer v.m.Unlock()
	logger := log.G(context.TODO()).WithField("volume", v.name)

	// Always decrement the count, even if the unmount fails
	// Essentially docker doesn't care if this fails, it will send an error, but
	// ultimately there's nothing that can be done. If we don't decrement the count
	// this volume can never be removed until a daemon restart occurs.
	if v.needsMount() {
		// TODO: Remove once the fix is confirmed: https://github.com/moby/moby/issues/46508
		if v.active.count > 0 {
			v.active.count--
			logger.WithField("active mounts", v.active).Debug("Decremented active mount count")
		} else {
			logger.Error("An attempt to decrement a zero mount count")
			logger.Error(string(debug.Stack()))
			return nil
		}
	}

	if v.active.count > 0 {
		return nil
	}

	if !v.active.mounted {
		return nil
	}

	logger.Debug("Unmounting volume")
	return v.unmount()
}
```

`Mount` mounts on the first reference and counts; `Unmount` counts down and unmounts at zero.

```console runnable
$ docker run --rm -v scratch:/usr/share/nginx/html nginx:alpine ls -A /usr/share/nginx/html | wc -l; docker run --rm -v plain:/usr/share/nginx/html nginx:alpine ls -A /usr/share/nginx/html
0
50x.html
index.html
```

The copy rule never fills a tmpfs volume: the daemon copies the image's files when it **creates** the container, into the volume as it is mounted then, and unmounts it before the container starts, which throws them away. The plain volume `plain` got nginx's two files.

## Host directories, as volumes

`type=none` with `o=bind` makes a volume of a host directory:

```console runnable
$ docker volume create -o type=none -o o=bind -o device=/home/learner/lab/d/site site; docker run --rm -v site:/usr/share/nginx/html nginx:alpine true
site
docker: Error response from daemon: failed to populate volume: error while mounting volume '/var/lib/docker/volumes/site/_data': failed to mount local volume: mount /home/learner/lab/d/site:/var/lib/docker/volumes/site/_data, flags: 0x1000: no such file or directory

Run 'docker run --help' for more information
```

- **Created without a check**: `device` names a directory that doesn't exist.
- **At `docker run`**: **`failed to populate volume`**, from the copy rule, which mounted it first: `mount ~/lab/d/site:…/_data, flags: 0x1000: no such file or directory`. `0x1000` is `MS_BIND`.

```console runnable
$ mkdir -p /home/learner/lab/d/site; docker run --rm -v site:/usr/share/nginx/html nginx:alpine true; ls /home/learner/lab/d/site; docker volume inspect -f '{{.Mountpoint}} {{json .Options}}' site
50x.html
index.html
/var/lib/docker/volumes/site/_data {"device":"/home/learner/lab/d/site","o":"bind","type":"none"}
```

With the directory there, it works, and it is still a **volume**: it has a name, and the copy rule filled it with nginx's files, which a bind mount never does.

```console runnable
$ docker volume rm site; ls /home/learner/lab/d/site
site
50x.html
index.html
```

Removing the volume removes the name. The files stay in the host directory.

```quiz
id: bind-as-volume
question: "A volume created with `type=none`, `o=bind` and `device=/home/learner/lab/d/site` is mounted into `nginx:alpine`, and the host directory afterwards contains nginx's `index.html` and `50x.html`. Why, when a bind mount of the same directory would have left it empty?"
options:
  - text: "Because it is a volume: the copy rule fills an empty volume from the image at first use, and a bind mount is never populated that way"
    correct: true
  - text: "Because `o=bind` copies the image's files into the device before mounting it"
    why: "The option is passed to the `mount` syscall; it copies nothing. The population is the daemon's copy rule, after the mount."
  - text: "Because nginx writes those files itself at startup"
    why: "They are in the image, which is what the copy rule copies from."
  - text: "Because the directory existed; an existing device would not be populated"
    why: "The opposite - the directory had to exist for the mount to succeed at all, and it was empty, which is the condition the copy rule looks for."
explain: "So this form gives a named, inspectable, `docker volume ls`-able handle on a host directory, with volume semantics. `docker volume rm` then removes the name and leaves the files, because the data was never in `/var/lib/docker/volumes` - the first failed run showed the mount being attempted onto that path with `flags: 0x1000`, which is `MS_BIND`."
```

## Passwords in options

SMB shares use `type=cifs`, with the user name and password in `o`:

```console runnable
$ docker volume create -o type=cifs -o device=//127.0.0.1/share -o o=addr=127.0.0.1,username=lab,password=labpass smb; docker volume inspect -f '{{json .Options}}' smb; docker run --rm -v smb:/data alpine:3.22 true
smb
{"device":"//127.0.0.1/share","o":"addr=127.0.0.1,username=lab,password=labpass","type":"cifs"}
docker: Error response from daemon: error while mounting volume '/var/lib/docker/volumes/smb/_data': failed to mount local volume: mount //127.0.0.1/share:/var/lib/docker/volumes/smb/_data, data: addr=127.0.0.1,username=lab,password=********: connection refused

Run 'docker run --help' for more information
```

- **`docker volume inspect`** shows the password to anyone who can run it.
- **At `docker run`**, the mount failed (nothing listens on port 445 here): **`password=********`**. The daemon masks it in the error, from the `mount` function:

```go
func (v *localVolume) mount() error {
	mountDevice, mountOpts, err := getMountOptions(v.opts, net.ResolveIPAddr)
	if err != nil {
		return err
	}

	if err := mount.Mount(mountDevice, v.path, v.opts.MountType, mountOpts); err != nil {
		if password := getPassword(v.opts.MountOpts); password != "" {
			err = errors.New(strings.Replace(err.Error(), "password="+password, "password=********", 1))
		}
		return errors.Wrap(err, "failed to mount local volume")
	}
	return nil
}
```

Anyone who can run `docker` commands can read it, and access to the daemon is root access on the host anyway (*The security model*, in [[security]]).

```quiz
id: cifs-password-masking
question: "A `type=cifs` volume holds `password=labpass` in its options. The failed mount's error reads `password=********`. Is the password protected?"
options:
  - text: "No. The masking is only in that error string; `docker volume inspect` prints the option as stored, to anyone who can run docker"
    correct: true
  - text: "Yes: the daemon stores it encrypted and only decrypts it to call mount"
    why: "`docker volume inspect -f '{{json .Options}}'` shows it in clear. Nothing is encrypted."
  - text: "Yes, since only root can read the daemon's volume metadata"
    why: "The CLI reads it through the API, so anyone who can reach the socket can read it."
  - text: "No, but only because this mount failed; a successful mount discards the option"
    why: "The options are the volume's definition and are kept for every later mount."
explain: "The daemon masks the password in the error specifically - a string replacement in its `mount` function - so a failure does not paste a credential into logs. The stored value is a different matter, and access to the daemon is root access on the host anyway, so a share whose credentials matter wants a secret store rather than volume options."
```

## NFS through the local driver

An NFS server in a container, with the kernel's `nfsd`, serving its `/export` as `/`:

```console runnable
$ cat Dockerfile; docker run -d --name nfs --privileged -p 2049:2049 nfs-server >/dev/null; sleep 2; docker logs nfs; docker exec nfs mkdir -p /export/media
FROM alpine:3.22
RUN apk add --no-cache nfs-utils
COPY start.sh /
VOLUME /export
CMD ["/start.sh"]
serving /export over NFSv4 on port 2049
```

- **`--privileged`**: mounting `nfsd` and starting the kernel's server need it.
- **`-p 2049:2049`**: NFSv4 needs one port.

The volume names the export in `device`, and the server in `o`:

```console runnable
$ docker volume create -o type=nfs -o o=addr=127.0.0.1,nfsvers=4.2 -o device=:/media media; docker volume inspect media -f '{{.Driver}} {{json .Options}}'; grep -c volumes/media /proc/mounts
media
local {"device":":/media","o":"addr=127.0.0.1,nfsvers=4.2","type":"nfs"}
0
```

`device=:/media`: no host before the colon, because `addr` gives the address. No mount yet.

```bash runnable
docker run -d --name gallery -v media:/usr/share/nginx/html nginx:alpine
```

```console runnable
$ docker run -d --name gallery -v media:/usr/share/nginx/html nginx:alpine >/dev/null; grep volumes/media /proc/mounts | cut -d' ' -f1-3; grep volumes/media /proc/mounts | cut -d' ' -f4 | tr , '\n' | grep -E '^(vers|hard|soft|proto|timeo|retrans|addr|clientaddr)='
:/media /var/lib/docker/volumes/media/_data nfs4
vers=4.2
proto=tcp
timeo=600
retrans=2
clientaddr=127.0.0.1
addr=127.0.0.1
```

- **`:/media`** mounted at the volume's `_data`, type **`nfs4`**.
- **`vers=4.2`**, **`proto=tcp`**: from `nfsvers=4.2`.
- **`timeo=600`**, **`retrans=2`**: the kernel's defaults for TCP, 60 seconds and 2 retries. No `soft` in the list: the mount is **hard**, the default.

```console runnable
$ docker exec nfs ls -l /export/media
total 8
-rw-r--r--    1 root     root           497 Sep 15 14:18 50x.html
-rw-r--r--    1 root     root           896 Sep 15 14:18 index.html
```

The copy rule held: the volume was empty, so nginx's files were copied into it, onto the server. The mount is the daemon's, made on node1, so `addr` must be reachable from the host, not from the container.

```console runnable
$ docker volume create -o type=nfs -o o=addr=localhost,nfsvers=4.2 -o device=:/media byname >/dev/null; docker run --rm -v byname:/data alpine:3.22 sh -c 'grep " /data " /proc/mounts | cut -d" " -f4 | tr , "\n" | grep ^addr='
addr=127.0.0.1
```

**`addr=localhost`** became **`addr=127.0.0.1`**: for `nfs` and `cifs`, Docker resolves a name in `addr` before it calls the kernel, which only takes addresses (from the source):

```go
func getMountOptions(opts *optsConfig, resolveIP func(string, string) (*net.IPAddr, error)) (mountDevice string, mountOpts string, _ error) {
	if opts.MountDevice == "" {
		return "", "", errors.New("missing device in volume options")
	}

	mountOpts = opts.MountOpts
	mountDevice = opts.MountDevice

	switch opts.MountType {
	case "nfs", "cifs":
		if addrValue := getAddress(opts.MountOpts); addrValue != "" && net.ParseIP(addrValue).To4() == nil {
			ipAddr, err := resolveIP("ip", addrValue)
			if err != nil {
				return "", "", errors.Wrap(err, "error resolving passed in network volume address")
			}
			mountOpts = strings.Replace(mountOpts, "addr="+addrValue, "addr="+ipAddr.String(), 1)
			break
		}

```

A wrong option shows up when a container starts, as the kernel's answer:

```console runnable
$ docker volume create -o type=nfs -o o=addr=127.0.0.1,nfsvers=4.2 -o device=:/nope wrong; docker run --rm -v wrong:/data alpine:3.22 true
wrong
docker: Error response from daemon: error while mounting volume '/var/lib/docker/volumes/wrong/_data': failed to mount local volume: mount :/nope:/var/lib/docker/volumes/wrong/_data, data: addr=127.0.0.1,nfsvers=4.2: no such file or directory

Run 'docker run --help' for more information
```

Created without complaint, and **`no such file or directory`** from the mount at `docker run`: the server has no `/nope`.

```console runnable
$ docker run --rm --mount 'type=volume,src=media2,dst=/data,volume-opt=type=nfs,volume-opt=device=:/media,"volume-opt=o=addr=127.0.0.1,nfsvers=4.2"' alpine:3.22 ls /data
50x.html
index.html
```

`--mount` creates a volume with options on first use, with `volume-opt` for each option. The `o` value holds commas, so it goes in double quotes, inside single quotes that keep the shell away. The same with a tmpfs volume, quoted:

```console runnable
$ docker run --rm --mount 'type=volume,src=viamount,dst=/data,volume-opt=type=tmpfs,volume-opt=device=tmpfs,"volume-opt=o=size=16m,mode=0750"' alpine:3.22 sh -c 'df -h /data | tail -1; stat -c %a /data'; docker volume inspect -f '{{json .Options}}' viamount
tmpfs                    16.0M         0     16.0M   0% /data
750
{"device":"tmpfs","o":"size=16m,mode=0750","type":"tmpfs"}
```

16 MB, mode `750`, and the options recorded on the new volume `viamount`. Unquoted:

```console runnable
$ docker run --rm --mount type=volume,src=viamount2,dst=/data,volume-opt=type=tmpfs,volume-opt=device=tmpfs,volume-opt=o=size=16m,mode=0750 alpine:3.22 true
invalid argument "type=volume,src=viamount2,dst=/data,volume-opt=type=tmpfs,volume-opt=device=tmpfs,volume-opt=o=size=16m,mode=0750" for "--mount" flag: unknown option 'mode' in 'mode=0750'

Usage:  docker run [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker run --help' for more information
```

**`unknown option 'mode' in 'mode=0750'`**: the CLI split the value at the comma and read `mode=0750` as a key of `--mount`. "If your volume driver accepts a comma-separated list as an option, you must escape the value from the outer CSV parser. To escape a `volume-opt`, surround it with double quotes (`"`) and surround the entire mount parameter with single quotes (`'`)" (from the docs).

```console runnable
$ docker rm -f gallery >/dev/null; docker volume rm media; docker exec nfs ls /export/media
media
50x.html
index.html
```

Removing an NFS volume forgets it. The files stay on the server.

### When the server is gone

Two volumes on the same export: `hardvol` with the defaults, and `softvol` with `soft,timeo=20,retrans=2`. First, the server is stopped when a container starts:

```console runnable
$ docker stop nfs >/dev/null; s=$(date +%s); docker run --rm -v hardvol:/data alpine:3.22 true; echo "exit $? after $(($(date +%s)-s)) s"; docker start nfs >/dev/null
docker: Error response from daemon: error while mounting volume '/var/lib/docker/volumes/hardvol/_data': failed to mount local volume: mount :/media:/var/lib/docker/volumes/hardvol/_data, data: addr=127.0.0.1,nfsvers=4.2: connection refused

Run 'docker run --help' for more information
exit 125 after 0 s
```

**`connection refused`**, exit **125**, after **0 s**. Nothing listens on port 2049, the kernel's mount call fails at once, and so does the start. `hard` doesn't make a mount wait for a server that isn't there; a `soft` volume gives the same error. `hard` and `soft` decide something else: what happens to a request on a mount that is already up.

The server is started again, and two containers mount the volumes:

```console runnable
$ docker run -d --name hard -v hardvol:/data alpine:3.22 sleep 1d >/dev/null; docker run -d --name soft -v softvol:/data alpine:3.22 sleep 1d >/dev/null; docker exec hard cat /data/note.txt; docker exec soft cat /data/note.txt; grep -E 'hardvol|softvol' /proc/mounts | cut -d' ' -f2,4 | tr , '\n' | grep -E '^/|^(hard|soft|timeo|retrans)'
hello
hello
/var/lib/docker/volumes/hardvol/_data rw
hard
timeo=600
retrans=2
/var/lib/docker/volumes/softvol/_data rw
soft
timeo=20
retrans=2
```

Both read `note.txt`. The options, from `/proc/mounts`:

- **`hard`**, **`timeo=600`**, **`retrans=2`**: the defaults. "For NFS over TCP the default timeo value is 600 (60 seconds). The NFS client performs linear backoff: After each retransmission the timeout is increased by timeo up to the maximum of 600 seconds" (from the docs, `nfs(5)`). And `retrans` is "The number of times the NFS client retries a request before it attempts further recovery action. If the retrans option is not specified, the NFS client tries each UDP request three times and each TCP request twice."
- **`soft`**, **`timeo=20`**, **`retrans=2`**: two seconds, as given.

What the recovery is, from the same page (from the docs, `nfs(5)`):

> If no option is specified (or if the hard option is specified), NFS requests are retried indefinitely. If either the soft or softerr option is specified, then the NFS client fails an NFS request after retrans retransmissions have been sent, causing the NFS client to return either the error EIO (for the soft option) or ETIMEDOUT (for the softerr option) to the calling application.

The server is stopped, and the `soft` container writes a file, then reads the one it read before:

```console runnable
$ docker stop nfs >/dev/null; s=$(date +%s); docker exec soft sh -c 'echo x > /data/soft.txt'; echo "exit $? after $(($(date +%s)-s)) s"; s=$(date +%s); docker exec soft cat /data/note.txt; echo "exit $? after $(($(date +%s)-s)) s"
sh: can't create /data/soft.txt: I/O error
exit 1 after 6 s
cat: can't open '/data/note.txt': I/O error
exit 1 after 6 s
```

**`I/O error`**, which is `EIO`, after **6 s** each time, and exit 1. The program gets an error it can handle, and the container keeps running. The same, in the `hard` container, in the background:

```console runnable
$ s=$(date +%s); (docker exec hard sh -c 'echo x > /data/hard.txt && echo written' > /home/learner/lab/hard.out 2>&1 &); sleep 30; echo "after $(($(date +%s)-s)) s: [$(cat /home/learner/lab/hard.out)]"; ps -eo stat,wchan:24,args | grep '[h]ard.txt'; docker ps --format '{{.Names}} {{.Status}}'
after 30 s: []
S    do_wait                  bash -c s=$(date +%s); (docker exec hard sh -c 'echo x > /data/hard.txt && echo written' > /home/learner/lab/hard.out 2>&1 &); sleep 30; echo "after $(($(date +%s)-s)) s: [$(cat /home/learner/lab/hard.out)]"; ps -eo stat,wchan:24,args | grep '[h]ard.txt'; docker ps --format '{{.Names}} {{.Status}}'
Sl   futex_wait_queue         docker exec hard sh -c echo x > /data/hard.txt && echo written
Ds   rpc_wait_bit_killable    sh -c echo x > /data/hard.txt && echo written
soft Up 2 minutes
hard Up 2 minutes
```

After 30 s, **`[]`**: nothing written, no error. Of the three processes `ps` found, the first is the command line above, which has `hard.txt` in it too. The shell inside the container is in state **`D`**, uninterruptible sleep, in **`rpc_wait_bit_killable`**: the kernel is waiting for the server's answer, and only a signal that kills the process can end the wait. `docker exec` waits with it. Both containers are still **`Up`**, and `docker ps` answers: the daemon isn't involved yet.

The server comes back:

```console runnable
$ docker start nfs >/dev/null; s=$(date +%s); for i in $(seq 300); do grep -q written /home/learner/lab/hard.out && break; sleep 1; done; echo "after $(($(date +%s)-s)) s: [$(cat /home/learner/lab/hard.out)]"; docker exec nfs ls /export/media
after 104 s: [written]
hard.txt
note.txt
```

The write finishes, **`after 104 s`**, and `hard.txt` is on the server: no error, no lost write, just a long wait. Why 104 seconds and not one: an NFSv4 server that starts again gives its clients a **grace period** to reclaim the files and locks they held before it accepts new opens. The server's settings, and a read right after a restart:

```console runnable
$ docker exec nfs sh -c 'cd /proc/fs/nfsd; head nfsv4gracetime nfsv4leasetime'
==> nfsv4gracetime <==
90

==> nfsv4leasetime <==
90
```

```console runnable
$ docker restart -t 1 nfs >/dev/null; s=$(date +%s); docker exec hard cat /data/note.txt; echo "after $(($(date +%s)-s)) s"; s=$(date +%s); docker exec hard cat /data/note.txt; echo "after $(($(date +%s)-s)) s"
hello
after 105 s
hello
after 0 s
```

The grace time is **`90`** seconds; the first read after the restart waited **105 s**, and the next one **0 s**. Once the grace period is over, `soft` works again too:

```console runnable
$ s=$(date +%s); docker exec soft sh -c 'echo y > /data/soft.txt && echo written'; echo "exit $? after $(($(date +%s)-s)) s"
written
exit 0 after 0 s
```

### Removing a container while the server is gone

A third run, with only the `hard` container, a write stuck as before, and then `docker rm -f`:

```console runnable
$ docker stop nfs >/dev/null; (docker exec hard sh -c 'echo z > /data/stuck.txt' >/dev/null 2>&1 &); sleep 5; ps -eo pid,stat,wchan:24,args | grep '[s]tuck.txt'
12048 S    do_wait                  bash -c docker stop nfs >/dev/null; (docker exec hard sh -c 'echo z > /data/stuck.txt' >/dev/null 2>&1 &); sleep 5; ps -eo pid,stat,wchan:24,args | grep '[s]tuck.txt'
12098 Sl   futex_wait_queue         docker exec hard sh -c echo z > /data/stuck.txt
12120 Ds   rpc_wait_bit_killable    sh -c echo z > /data/stuck.txt
```

Below the command line itself: the `docker exec` client, and the stuck shell, **`Ds`** in **`rpc_wait_bit_killable`**. `docker rm -f hard` didn't return. Four minutes later, the container is still listed, and one thread of `dockerd` is stuck in the kernel:

```console runnable
$ docker ps -a --format '{{.Names}} {{.Status}}'; ps -eo etime,args | grep -E '^ *[0-9:]+ docker rm'; grep -c hardvol /proc/mounts; for t in /proc/$(pidof dockerd)/task/*; do grep -q rpc_wait $t/wchan && sudo cat $t/syscall $t/stack; done | cut -d' ' -f1-3 | head -12
hard Up 4 minutes
nfs Exited (0) 4 minutes ago
      04:01 docker rm -f hard
0
39 0x3f429d4ac870 0x2
[<0>] rpc_wait_bit_killable+0x1c/0x78
[<0>] __rpc_execute+0x120/0x5a0
[<0>] rpc_execute+0x12c/0x1c0
[<0>] rpc_run_task+0x150/0x238
[<0>] rpc_call_sync+0x6c/0xd8
[<0>] nfs4_destroy_clientid+0x98/0x1d0
[<0>] nfs41_shutdown_client+0x100/0x138
[<0>] nfs4_free_client+0xa8/0xf8
[<0>] nfs_put_client.part.0+0xcc/0x110
[<0>] nfs_free_server+0x5c/0xf8
[<0>] nfs_kill_super+0x40/0x58
```

- **`hard Up 4 minutes`**: the removal hasn't finished.
- **`04:01 docker rm -f hard`**: the client, still waiting.
- **`0`**: the volume is no longer in `/proc/mounts`.
- **`39 0x3f429d4ac870 0x2`**: the thread's system call. 39 is `umount2` on arm64, and `0x2` is `MNT_DETACH`, a lazy unmount. Docker unmounts a local volume with it, through the `moby/sys/mount` package (from the source, `mount/mount_unix.go`):

```go
// Unmount lazily unmounts a filesystem on supported platforms, otherwise does
// a normal unmount. If target is not a mount point, no error is returned.
func Unmount(target string) error {
	err := unix.Unmount(target, mntDetach)
```

- **The stack**, read from the bottom up: the mount is gone from the tree, and since it was the last one to this server, the kernel tears down its NFS client: **`nfs_kill_super`**, then **`nfs4_destroy_clientid`**, which asks the server to forget this client. On a hard mount, that request waits for the server like any other.

The container's processes were killed, and the daemon is waiting for a server that isn't there. Starting the server ends it:

```console runnable
$ s=$(date +%s); docker start nfs >/dev/null; p=$(ps -eo pid,args | awk '/^ *[0-9]+ docker rm -f hard$/ {print $1}'); while kill -0 $p 2>/dev/null; do sleep 1; done; echo "docker rm returned $(($(date +%s)-s)) s after the server came back"; docker ps -a --format '{{.Names}} {{.Status}}'
docker rm returned 3 s after the server came back
nfs Up 3 seconds
```

**`3 s`** after the server came back, `docker rm` returned and `hard` is gone.

That is the trade. `hard` never hands a program an error because the server blinked, and nothing is lost; while the server is gone, everything that touches the mount waits, the daemon included. `soft` keeps the host responsive and hands the error to the program, with a warning on the same page (from the docs, `nfs(5)`):

> NB: A so-called "soft" timeout can cause silent data corruption in certain cases. As such, use the soft or softerr option only when client responsiveness is more important than data integrity.

For data that matters, keep `hard` and make the server reliable. For a mount whose server may go away for good, such as a cache or a lab, `soft` with a short `timeo` keeps containers and the daemon from waiting on it.

```quiz
id: nfs-when
question: "You create an NFS volume whose `device` names an export path the server does not have. When do you find out?"
options:
  - text: "When the first container that uses it starts: the mount fails, and so does the start"
    correct: true
  - text: "At once: docker volume create fails"
    why: "Creating checks only the option names; nothing is mounted yet."
  - text: "When the container first writes to the volume"
    why: "The daemon mounts the volume before the container starts."
  - text: "Never: the container writes to a local directory instead"
    why: "A failed mount stops the container from starting."
explain: "The error is the kernel's answer to the mount, here `no such file or directory`. A server that is down fails the start at once too, with `connection refused`; `hard` only makes requests on a mount that is already up wait."
```

### In Compose

The options are `driver_opts`:

```console runnable
$ cat compose.yaml; docker compose --progress quiet up -d; docker volume inspect app_site -f '{{json .Options}}'
services:
  web:
    image: nginx:alpine
    volumes:
      - site:/usr/share/nginx/html
volumes:
  site:
    driver_opts:
      type: nfs
      o: addr=127.0.0.1,nfsvers=4.2
      device: ":/media"
{"device":":/media","o":"addr=127.0.0.1,nfsvers=4.2","type":"nfs"}
```

The volume `app_site`, with the three options.

## Changing the options

Options are fixed when the volume is created. Creating it again under the same name doesn't change them, and doesn't complain:

```console runnable
$ docker volume create -o type=tmpfs -o device=tmpfs -o o=size=8m same; docker volume create -o type=tmpfs -o device=tmpfs -o o=size=99m same; docker volume inspect -f '{{.Options.o}}' same
same
same
size=8m
```

`size=8m`, still. To change them, remove the containers that use the volume, remove the volume, and create both again. Compose notices the difference:

```console runnable
$ grep 'o:' compose.yaml; docker compose --progress quiet up -d; echo "exit $?"; docker volume inspect app_site -f '{{.Options.o}}'
      o: addr=127.0.0.1,nfsvers=4.2,soft
Volume "app_site" exists but doesn't match configuration in compose file. Recreate (data will be lost)?exit 0
addr=127.0.0.1,nfsvers=4.2
```

- **`Volume "app_site" exists but doesn't match configuration in compose file. Recreate (data will be lost)?`**: the question, with no newline, so `exit 0` lands right after it.
- With no terminal to answer, the answer is **no**: exit 0, and the options are unchanged.

```console runnable
$ docker compose --progress quiet up -d -y; echo "exit $?"; docker volume inspect app_site -f '{{.Options.o}}'; docker exec app-web-1 ls /usr/share/nginx/html
exit 0
addr=127.0.0.1,nfsvers=4.2,soft
50x.html
index.html
```

**`-y`** answers yes: the volume was recreated with `soft`, and the files are still there, because they live on the NFS server. For a local volume, "data will be lost" means what it says.

## Beyond the local driver

The local driver mounts what the host's kernel can mount: NFS, CIFS, tmpfs, a block device with a filesystem on it, or a host directory. "Volume drivers let you abstract the underlying storage system from the application logic. For example, if your services use a volume with an NFS driver, you can update the services to use a different driver. For example, to store data in the cloud, without changing the application logic" (from the docs). For anything else, a **volume plugin** is a driver of its own, installed into the daemon with `docker plugin install`, such as the sshfs plugin in [[contexts-api-and-plugins]]; its options mean whatever the plugin says. Either way, the container sees a directory, and the image and the command don't change.

"If the volume driver requires you to pass any options, you must use the `--mount` flag to mount the volume, and not `-v`" (from the docs): `-v` has no field for options, and only names an existing volume or a new one without them.

```command
id: tmpfs-volume
question: Create a volume named cache, held in memory and limited to 64 MB.
accept:
  - docker volume create -o type=tmpfs -o device=tmpfs -o o=size=64m cache
  - docker volume create --opt type=tmpfs --opt device=tmpfs --opt o=size=64m cache
pattern: '^(?=.*type=tmpfs)(?=.*device=tmpfs)(?=.*o=size=64[mM]\b)docker volume create( (-d|--driver)[ =]local)?( (-o|--opt)[ =]\S+){3} cache$'
placeholder: docker volume create …
```

## Practice

```task
id: nfs-gallery
title: A site on NFS
goal: |
  The container **nfs** serves NFSv4 on port 2049 of this node, exporting its `/export` as `/`. Create a volume **media** with the local driver that mounts the export's `/media`, soft, with `timeo=10` and `retrans=1`, and run **gallery** from `nginx:alpine`, detached, serving that volume at `/usr/share/nginx/html` and published on port 8080. The default nginx page must end up on the NFS server.
hints:
  - "`-o type=nfs -o o=addr=127.0.0.1,nfsvers=4.2,soft,timeo=10,retrans=1 -o device=:/media`"
  - "An empty volume is filled from the image the first time a container mounts it."
setup: |
  docker rm -f gallery nfs >/dev/null 2>&1; docker volume rm -f media >/dev/null 2>&1
  mkdir -p /home/learner/lab/m06/nfs && cd /home/learner/lab/m06/nfs
  cat > start.sh <<'EOF'
  #!/bin/sh
  # An NFSv4 server: the kernel's nfsd, serving /export as / from this container's network namespace
  set -e
  mount -t nfsd nfsd /proc/fs/nfsd
  echo '/export *(rw,fsid=0,no_subtree_check,no_root_squash,insecure)' > /etc/exports
  exportfs -r
  rpc.nfsd -N 3 --no-udp 8
  rpc.mountd -N 2 -N 3 --no-udp
  trap 'rpc.nfsd 0; exit 0' TERM INT
  echo "serving /export over NFSv4 on port 2049"
  while :; do sleep 1; done
  EOF
  chmod +x start.sh
  printf 'FROM alpine:3.22\nRUN apk add --no-cache nfs-utils\nCOPY start.sh /\nVOLUME /export\nCMD ["/start.sh"]\n' > Dockerfile
  docker build -q -t nfs-server . >/dev/null
  docker run -d --name nfs --privileged -p 2049:2049 nfs-server >/dev/null
  docker exec nfs mkdir -p /export/media
checks:
  - name: media is an NFS volume of /media
    run: docker volume inspect media -f '{{.Driver}} {{.Options.type}} {{.Options.device}}'
    expect: local nfs :/media
  - name: media mounts soft, with short timeouts
    run: docker volume inspect media -f '{{.Options.o}}' | tr , '\n' | grep -xE 'soft|timeo=10|retrans=1' | sort | paste -sd' '
    expect: retrans=1 soft timeo=10
  - name: gallery serves the volume
    run: docker inspect gallery -f '{{.State.Running}} {{.Config.Image}} {{range .Mounts}}{{.Name}}:{{.Destination}}{{end}}'
    expect: true nginx:alpine media:/usr/share/nginx/html
  - name: The page is stored on the NFS server
    run: docker exec nfs cat /export/media/index.html | grep -o 'Welcome to nginx!' | head -1
    expect: Welcome to nginx!
  - name: Port 8080 serves it
    run: curl -s localhost:8080 | grep -o 'Welcome to nginx!' | head -1
    expect: Welcome to nginx!
    wait: 5
solution: |
  docker volume create -o type=nfs -o o=addr=127.0.0.1,nfsvers=4.2,soft,timeo=10,retrans=1 -o device=:/media media
  docker run -d --name gallery -v media:/usr/share/nginx/html -p 8080:80 nginx:alpine
```

```task
id: shared-scratch
title: Scratch space in memory
goal: |
  Run **producer** and **consumer** from `alpine:3.22`, detached, with `sleep 1d`, sharing `/shared` through a volume **scratch** that lives in memory and holds at most 32 MB. What one writes there, the other must read.
hints:
  - "`--tmpfs` gives each container its own; a volume with `type=tmpfs` is shared."
  - "`-o type=tmpfs -o device=tmpfs -o o=size=32m`"
setup: |
  docker rm -f producer consumer >/dev/null 2>&1; docker volume rm -f scratch >/dev/null 2>&1
checks:
  - name: scratch is a 32 MB tmpfs volume
    run: docker volume inspect scratch -f '{{.Options.type}} {{.Options.o}}'
    match: 'tmpfs (.*,)?size=(32m|32M|33554432)(,.*)?'
  - name: Both containers mount it at /shared
    run: for c in producer consumer; do docker inspect $c -f '{{.State.Running}} {{range .Mounts}}{{.Name}}:{{.Destination}}{{end}}'; done
    expect: |-
      true scratch:/shared
      true scratch:/shared
  - name: consumer reads what producer writes
    run: p=$(cat /proc/sys/kernel/random/uuid); docker exec producer sh -c "echo $p > /shared/probe" && test "$(docker exec consumer cat /shared/probe)" = "$p" && echo shared
    expect: shared
  - name: It is 32 MB of memory
    run: docker exec consumer df -h /shared | awk 'NR==2 {print $1, $2}'
    expect: tmpfs 32.0M
solution: |
  docker volume create -o type=tmpfs -o device=tmpfs -o o=size=32m scratch
  docker run -d --name producer -v scratch:/shared alpine:3.22 sleep 1d
  docker run -d --name consumer -v scratch:/shared alpine:3.22 sleep 1d
```

```task
id: stale-options
title: Options that never arrived
goal: |
  **app**, from `alpine:3.22` with `sleep 1d`, should keep its uploads in `~/lab/m06/opts/uploads` on the node, through the volume **uploads** at `/uploads`. Someone created the volume with the local driver's bind options, yet what app writes to `/uploads` never shows up in that directory. Fix it, and keep app running.
hints:
  - "`docker volume inspect uploads` shows the options the volume really has."
  - "Creating a volume that exists changes nothing. Remove app, then the volume."
setup: |
  docker rm -f app >/dev/null 2>&1; docker volume rm -f uploads >/dev/null 2>&1
  mkdir -p /home/learner/lab/m06/opts/uploads && rm -rf /home/learner/lab/m06/opts/uploads/*
  docker run -d --name app -v uploads:/uploads alpine:3.22 sleep 1d >/dev/null
  docker volume create -o type=none -o o=bind -o device=/home/learner/lab/m06/opts/uploads uploads >/dev/null
checks:
  - name: uploads binds the directory
    run: docker volume inspect uploads -f '{{.Options.type}} {{.Options.o}} {{.Options.device}}'
    expect: none bind /home/learner/lab/m06/opts/uploads
  - name: app runs alpine:3.22 with uploads at /uploads
    run: docker inspect app -f '{{.State.Running}} {{.Config.Image}} {{range .Mounts}}{{.Name}}:{{.Destination}}{{end}}'
    expect: true alpine:3.22 uploads:/uploads
  - name: What app writes reaches the directory
    run: f=probe-$$; docker exec app touch /uploads/$f && test -e /home/learner/lab/m06/opts/uploads/$f && rm /home/learner/lab/m06/opts/uploads/$f && echo visible
    expect: visible
solution: |
  docker rm -f app
  docker volume rm uploads
  docker volume create -o type=none -o o=bind -o device=/home/learner/lab/m06/opts/uploads uploads
  docker run -d --name app -v uploads:/uploads alpine:3.22 sleep 1d
```

```mistakes Common mistakes
- **Expecting `docker volume create` to test the options.** It checks their names; the mount, and its errors, come when a container starts.
- **Creating a volume again to change its options.** The old ones stay, silently. Remove it and create it anew.
- **An `addr` only containers can reach.** The daemon mounts the volume from the host's network.
- **Forgetting that NFS mounts are `hard`.** When a mounted server stops answering, every read and write waits, and so can `docker rm -f` of the last container that used it; `soft` with `timeo` and `retrans` returns an error instead, at some risk to the data.
- **Expecting a restarted NFSv4 server to answer at once.** Opens wait out its grace period, 90 seconds here.
- **A tmpfs volume for data that must survive, or that should come from the image.** It is emptied when the last container using it stops, and the copy rule never reaches it.
- **Passing a comma-separated `o` to `--mount` without quotes.** The CLI splits it; quote the whole `volume-opt=o=…` in double quotes, inside single quotes.
- **Passwords in `o`.** `docker volume inspect` shows them to anyone with access to the daemon.
- **Expecting `docker volume prune` to clean up NFS, CIFS or tmpfs volumes.** It skips volumes with options; remove them by name.
```
