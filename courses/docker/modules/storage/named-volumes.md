---
id: named-volumes
title: Named volumes
summary: "A volume is a directory that Docker manages and mounts into containers, and it outlives them. Create, list, filter, inspect and remove volumes, read where they sit on disk, mount them with -v and --mount and read every error the parser gives, predict the copy rule (done at create, with ownership, into empty volumes only, for read-only mounts too, skipped by nocopy), mount a subdirectory, see what propagation a volume really gets, and how Compose names, labels and removes volumes."
minutes: 35
objectives:
  - Create, list, filter, inspect and remove volumes, and read where the local driver keeps them
  - Mount a volume with -v and --mount, read what Docker records, and fix every parser error
  - Predict when Docker copies image files and their ownership into a volume, and when it hides them
  - Mount one subdirectory of a volume, and explain the propagation a volume mount really gets
  - Predict how Compose names, labels and removes the volumes of a project
sources:
  - title: Volumes
    url: https://docs.docker.com/engine/storage/volumes/
  - title: Persisting container data
    url: https://docs.docker.com/get-started/docker-concepts/running-containers/persisting-container-data/
  - title: docker volume create
    url: https://docs.docker.com/reference/cli/docker/volume/create/
resources:
  - title: "Volumes: options for --mount"
    url: https://docs.docker.com/engine/storage/volumes/#options-for---mount
    kind: reference
    note: "Every volume mount option in one table: src, dst, ro, volume-subpath, volume-nocopy and volume-opt."
  - title: "Use a volume driver"
    url: https://docs.docker.com/engine/storage/volumes/#use-a-volume-driver
    kind: docs
    note: "Volumes backed by NFS, CIFS or block devices through the local driver's options."
  - title: "Compose file reference: volumes"
    url: https://docs.docker.com/reference/compose-file/volumes/
    kind: reference
    note: "The same named volumes, declared in a Compose file. [[compose]] uses them."
  - title: "docker volume ls"
    url: https://docs.docker.com/reference/cli/docker/volume/ls/
    kind: reference
    note: "The dangling, driver, label and name filters, and the --format placeholders."
  - title: "docker volume inspect"
    url: https://docs.docker.com/reference/cli/docker/volume/inspect/
    kind: reference
    note: "Read a volume's driver, labels, options and mount point, with Go templates."
---
## Storage that outlives containers

"Volumes are persistent data stores for containers, created and managed by Docker" (from the docs, *Volumes*). A container's writable layer goes when the container goes, as *The container writable layer* showed. A volume is a directory on the daemon's host that Docker mounts into containers, and it stays until you remove it.

```console runnable
$ docker volume create appdata; docker volume ls
appdata
DRIVER    VOLUME NAME
local     appdata
```

- **`docker volume create appdata`** prints the name it created.
- **`docker volume ls`** lists volumes with their **`DRIVER`**: **`local`**, the built-in driver, which keeps volumes as directories on the daemon's host. *Volume drivers and options* covers its options and other drivers.

```console runnable
$ docker volume inspect appdata
[
    {
        "CreatedAt": "2026-10-05T05:07:56Z",
        "Driver": "local",
        "Labels": null,
        "Mountpoint": "/var/lib/docker/volumes/appdata/_data",
        "Name": "appdata",
        "Options": null,
        "Scope": "local"
    }
]
```

- **`CreatedAt`**: when the volume was created, in UTC.
- **`Driver`**: `local`.
- **`Labels`**: `null`, none were given. The docs' example shows `{}`.
- **`Mountpoint`**: where the data is on the daemon's host. This is the directory that is mounted into containers.
- **`Name`**: `appdata`.
- **`Options`**: `null`, no driver options.
- **`Scope`**: **`local`**: the volume exists on this daemon only. A driver for shared storage can report `global`.

### On disk

The daemon runs on node1, so the volume is in node1's filesystem. `/var/lib/docker` belongs to root, so the commands that read it run with `sudo`:

```console runnable
$ sudo ls -l /var/lib/docker/volumes; sudo stat -c '%a %U:%G %n' /var/lib/docker/volumes /var/lib/docker/volumes/appdata /var/lib/docker/volumes/appdata/_data
total 28
drwx-----x 3 root root   4096 Oct 13 09:11 appdata
brw------- 1 root root 254, 1 Oct 13 08:53 backingFsBlockDev
-rw------- 1 root root  32768 Oct 13 09:11 metadata.db
701 root:root /var/lib/docker/volumes
701 root:root /var/lib/docker/volumes/appdata
755 root:root /var/lib/docker/volumes/appdata/_data
```

- **`appdata/`**: one directory per volume, mode **701**: others may pass through it but not list it.
- **`appdata/_data`**: the data itself, mode **755**, owned by root. This is the `Mountpoint`.
- **`metadata.db`**: the volume store's database, where Docker records each volume's driver, labels and options.
- **`backingFsBlockDev`**: a device file for the disk under the volumes, which the local driver makes to check for size-quota support.

The two modes are set when the volume is created (from the source, `daemon/volume/local/local.go` in Docker 29.8.1):

```go
	// Root dir does not need to be accessed by the remapped root
	if err := user.MkdirAllAndChown(v.rootPath, 0o701, os.Getuid(), os.Getegid()); err != nil {
		return nil, errors.Wrapf(errdefs.System(err), "error while creating volume root path '%s'", v.rootPath)
	}

	// Remapped root does need access to the data path
	if err := user.MkdirAllAndChown(v.path, 0o755, r.rootUID, r.rootGID); err != nil {
		return nil, errors.Wrapf(errdefs.System(err), "error while creating volume data path '%s'", v.path)
	}
```

A container writes, and the same file is on the host:

```console runnable
$ docker run --rm -v appdata:/data alpine:3.22 sh -c 'echo persisted > /data/msg.txt; grep " /data " /proc/self/mountinfo | cut -d" " -f4-'
/docker/volumes/c9b58c5356084d3e769de822f224dcc0bd88236573ad508155abe09b6cac662c/_data/volumes/appdata/_data /data rw,relatime master:22 - ext4 /dev/vda1 rw,discard
```

The line from `/proc/self/mountinfo`, from its fourth field:

- **The root**, the directory of the disk that is mounted. It ends in `volumes/appdata/_data`. It starts with `/docker/volumes/c9b58c…/_data` because node1 is itself a container, and its `/var/lib/docker` is a volume of the Docker that runs the lab.
- **`/data`**: the mount point in the container.
- **`rw,relatime`**: the mount's options.
- **`master:22`**: its propagation, explained below.
- **`- ext4 /dev/vda1`**: the filesystem type and device: the host's disk. A volume is a directory on the host's filesystem, bind-mounted, not a filesystem of its own.

```console runnable
$ sudo ls -ln /var/lib/docker/volumes/appdata/_data; sudo cat /var/lib/docker/volumes/appdata/_data/msg.txt
total 4
-rw-r--r-- 1 0 0 10 Oct 13 09:11 msg.txt
persisted
```

The file is a plain file on node1, owned by uid 0, root in the container. You can read it there, but Docker manages the directory. "Volumes are not a good choice if you need to access the files from the host, as the volume is completely managed by Docker" (from the docs). Use a bind mount, the subject of *Bind mounts*, when the host needs the files.

Any container can mount the volume, from any image, at any path:

```console runnable
$ docker run --rm -v appdata:/data busybox:latest cat /data/msg.txt; docker run --rm -v appdata:/data alpine:3.22 sh -c 'echo second >> /data/msg.txt'; docker run --rm -v appdata:/srv busybox:latest cat /srv/msg.txt
persisted
persisted
second
```

## Mounting: -v and --mount

Two flags mount a volume (from the docs):

- **`--volume`**, **`-v`**: "three fields, separated by colon characters (`:`). The fields must be in the correct order": the volume's name, the path in the container, and optional comma-separated options.
- **`--mount`**: "multiple key-value pairs, separated by commas … The order of the keys isn't significant." `type=volume` is the default, and can be left out.

"In general, `--mount` is preferred. The main difference is that the `--mount` flag is more explicit and supports all the available options." Only `--mount` can pass driver options or mount a subdirectory, and only `--mount` works for a Swarm service.

The keys of `--mount` for a volume (from the docs):

- **`source`**, **`src`**: the volume's name. Left out for an anonymous volume.
- **`destination`**, **`dst`**, **`target`**: the path in the container.
- **`readonly`**, **`ro`**: mount it read-only.
- **`volume-subpath`**: mount one subdirectory of the volume.
- **`volume-nocopy`**: don't copy the image's files into an empty volume.
- **`volume-opt`**: a driver option, repeatable.

The docs' driver examples also use **`volume-driver`**, the driver for a volume that Docker creates on first use.

Read-only with `--mount`:

```console runnable
$ docker run --rm --mount type=volume,src=appdata,dst=/data,ro alpine:3.22 sh -c 'cat /data/msg.txt; echo again >> /data/msg.txt'; echo "exit $?"
persisted
sh: can't create /data/msg.txt: Read-only file system
exit 1
```

The read works. The write fails with **`Read-only file system`**, and the shell exits 1.

### What Docker records

Two containers on the same volume, one with `-v`, one with `--mount` and `ro`:

```console runnable
$ docker inspect -f '{{json .Mounts}}' withv | jq; docker inspect -f '{{json .Mounts}}' withmount | jq -c '.[]'
[
  {
    "Type": "volume",
    "Name": "appdata",
    "Source": "/var/lib/docker/volumes/appdata/_data",
    "Destination": "/data",
    "Driver": "local",
    "Mode": "z",
    "RW": true,
    "Propagation": ""
  }
]
{"Type":"volume","Name":"appdata","Source":"/var/lib/docker/volumes/appdata/_data","Destination":"/data","Driver":"local","Mode":"z","RW":false,"Propagation":""}
```

- **`Type`**: `volume`.
- **`Name`**: the volume's name.
- **`Source`**: its `Mountpoint` on the host.
- **`Destination`**: the path in the container.
- **`Driver`**: `local`.
- **`Mode`**: **`z`** in both, though neither asked for it. Docker sets it for every local volume (from the source, `daemon/volumes_unix.go`):

```go
// setBindModeIfNull is platform specific processing to ensure the
// shared mode is set to 'z' if it is null. This is called in the case
// of processing a named volume and not a typical bind.
func setBindModeIfNull(bind *volumemounts.MountPoint) {
	if bind.Mode == "" {
		bind.Mode = "z"
	}
}
```

`z` is the SELinux option "shared label". On a host without SELinux, like this one, it does nothing. The docs' examples show `"Mode": ""`.

- **`RW`**: `true`, and `false` for the read-only mount.
- **`Propagation`**: empty. The section on propagation below explains what that gives.

The container's configuration keeps the flags as given:

```console runnable
$ docker inspect -f 'Binds={{json .HostConfig.Binds}} Mounts={{json .HostConfig.Mounts}}' withv withmount
Binds=["appdata:/data"] Mounts=null
Binds=null Mounts=[{"Type":"volume","Source":"appdata","Target":"/data","ReadOnly":true}]
```

- **`Binds`** holds the `-v` strings as typed.
- **`Mounts`** holds `--mount` as structured fields: `Type`, `Source`, `Target`, `ReadOnly`.

### Created on first use

If the volume doesn't exist, `docker run` creates it. The volume events of one run, read back with `docker events`:

```console runnable
$ docker run --rm -v newvol:/data alpine:3.22 true; docker volume rm newvol; sleep 1; docker events --since $(cat /home/learner/lab/vol/t0) --until $(date +%s) --filter type=volume --format '{{.Action}} {{.Actor.ID}} {{json .Actor.Attributes}}'
newvol
create newvol {"driver":"local"}
mount newvol {"container":"3911aff942de2fe297da7d52e8eb0134d6d70df7de62d2f355030cd7576f605c","destination":"/data","driver":"local","propagation":"","read/write":"true"}
unmount newvol {"container":"3911aff942de2fe297da7d52e8eb0134d6d70df7de62d2f355030cd7576f605c","driver":"local"}
destroy newvol {"driver":"local"}
```

- **`create`**: the volume `newvol` was created, with the `local` driver.
- **`mount`**: mounted for the container, with its `destination`, `propagation` and `read/write`.
- **`unmount`**: when the container stopped.
- **`destroy`**: `docker volume rm newvol`, which printed the name.

Creating on first use has a cost. A typo:

```console runnable
$ docker run --rm -v apdata:/data alpine:3.22 cat /data/msg.txt; echo "exit $?"; docker volume ls
cat: can't open '/data/msg.txt': No such file or directory
exit 1
DRIVER    VOLUME NAME
local     apdata
local     appdata
```

`apdata` instead of `appdata`: Docker created a new, empty volume, and the file isn't there. No error says the name was new.

```quiz
id: v-type
question: What does `-v data:/var/lib/app` mount?
options:
  - text: A volume named `data`, created if it does not exist
    correct: true
  - The host folder `./data`
  - The host folder `/data`
  - A tmpfs
explain: "A first field that isn't an absolute path is a volume name. Write an absolute path, such as `$PWD/data`, for a host folder."
```

### What -v accepts

The parser reads the first field as a host path if it is absolute and as a volume name otherwise (from the source, `daemon/volume/mounts/linux_parser.go`):

```go
func (p *linuxParser) ParseMountRaw(raw, volumeDriver string) (*MountPoint, error) {
	arr := strings.SplitN(raw, ":", 4)
	if arr[0] == "" {
		return nil, errInvalidSpec(raw)
	}

	var spec mount.Mount
	var mode string
	switch len(arr) {
	case 1:
		// Just a destination path in the container
		spec.Target = arr[0]
	case 2:
		if linuxValidMountMode(arr[1]) {
			// Destination + Mode is not a valid volume - volumes
			// cannot include a mode. e.g. /foo:rw
			return nil, errInvalidSpec(raw)
		}
		// Host Source Path or Name + Destination
		spec.Source = arr[0]
		spec.Target = arr[1]
	case 3:
		// HostSourcePath+DestinationPath+Mode
		spec.Source = arr[0]
		spec.Target = arr[1]
		mode = arr[2]
	default:
		return nil, errInvalidSpec(raw)
	}

	if !linuxValidMountMode(mode) {
		return nil, errInvalidMode(mode)
	}

	if path.IsAbs(spec.Source) {
		spec.Type = mount.TypeBind
	} else {
		spec.Type = mount.TypeVolume
	}
```

- **One field** is a path in the container: an anonymous volume, the subject of *Anonymous volumes and cleanup*.
- **Two fields** are a source and a destination, unless the second is a mode.
- **Three fields** add the mode, which must be valid.
- **An absolute first field** is a bind mount. Anything else is a volume.

The modes it knows, at most one of each kind: **`rw`** or **`ro`**; **`z`** or **`Z`** (SELinux); a propagation, such as **`rshared`**; **`nocopy`**; and **`consistent`**, **`cached`** or **`delegated`**, kept for old Docker Desktop for Mac files and ignored. Mistakes:

```console runnable
$ docker run --rm -v appdata:data alpine:3.22 true; docker run --rm -v appdata:/data:volume-nocopy alpine:3.22 true; docker run --rm -v appdata:/data:ro,rw alpine:3.22 true; docker run --rm -v /data:ro alpine:3.22 true
docker: Error response from daemon: invalid volume specification: 'appdata:data': invalid mount config for type "volume": invalid mount path: 'data' mount path must be absolute

Run 'docker run --help' for more information
docker: Error response from daemon: invalid mode: volume-nocopy

Run 'docker run --help' for more information
docker: Error response from daemon: invalid mode: ro,rw

Run 'docker run --help' for more information
docker: Error response from daemon: invalid volume specification: '/data:ro'

Run 'docker run --help' for more information
```

- **`appdata:data`**: the path in the container **must be absolute**.
- **`appdata:/data:volume-nocopy`**: **`invalid mode`**. The docs list `volume-nocopy` as a `--volume` option, but the parser knows only **`nocopy`** (from the source, `daemon/volume/mounts/volume_copy.go`):

```go
// {<copy mode>=isEnabled}
var copyModes = map[string]bool{
	"nocopy": false,
}
```

- **`ro,rw`**: two read-write modes.
- **`/data:ro`**: two fields where the second is a mode, so there is no destination.

```console runnable
$ docker run --rm -v appdata:/data:nocopy,ro,z,cached alpine:3.22 cat /data/msg.txt; docker run --rm -v appdata:/data:rshared alpine:3.22 true
persisted
docker: Error response from daemon: invalid volume specification: 'appdata:/data:rshared': invalid mount config for type "volume": field BindOptions must not be specified

Run 'docker run --help' for more information
```

- **`nocopy,ro,z,cached`**: one of each kind, accepted.
- **`rshared`**: refused for a volume, **`field BindOptions must not be specified`**. The docs: "Volumes use `rprivate` (recursive private) bind propagation, and bind propagation isn't configurable for volumes."

Volume names:

```console runnable
$ docker volume create x; docker volume create 'my@vol'; docker run --rm -v 'my vol:/data' alpine:3.22 true
Error response from daemon: create x: volume name is too short, names should be at least two alphanumeric characters
Error response from daemon: create my@vol: "my@vol" includes invalid characters for a local volume name, only "[a-zA-Z0-9][a-zA-Z0-9_.-]" are allowed. If you intended to pass a host directory, use absolute path
docker: Error response from daemon: create my vol: "my vol" includes invalid characters for a local volume name, only "[a-zA-Z0-9][a-zA-Z0-9_.-]" are allowed. If you intended to pass a host directory, use absolute path

Run 'docker run --help' for more information
```

**At least two characters**, starting with a letter or digit, then letters, digits, `_`, `.` and `-` (from the source, `daemon/volume/local/local.go`):

```go
func (r *Root) validateName(name string) error {
	if len(name) == 1 {
		return errdefs.InvalidParameter(errors.New("volume name is too short, names should be at least two alphanumeric characters"))
	}
	if !volumeNameRegex.MatchString(name) {
		return errdefs.InvalidParameter(errors.Errorf("%q includes invalid characters for a local volume name, only %q are allowed. If you intended to pass a host directory, use absolute path", name, names.RestrictedNameChars))
	}
	return nil
}
```

The hint "If you intended to pass a host directory, use absolute path" is for `-v`, where a first field that is not a valid name may have been meant as a host directory.

`--mount` mistakes:

```console runnable
$ docker run --rm --mount src=appdata alpine:3.22 true; docker run --rm --mount src=appdata,dst=/data,colour=red alpine:3.22 true; docker run --rm --mount src=appdata,dst=/ alpine:3.22 true; docker run --rm -v appdata:/data --mount src=other,dst=/data alpine:3.22 true
docker: Error response from daemon: invalid mount config for type "volume": field Target must not be empty

Run 'docker run --help' for more information
invalid argument "src=appdata,dst=/data,colour=red" for "--mount" flag: unknown option 'colour' in 'colour=red'

Usage:  docker run [OPTIONS] IMAGE [COMMAND] [ARG...]

Run 'docker run --help' for more information
docker: Error response from daemon: invalid mount config for type "volume": invalid specification: destination can't be '/'

Run 'docker run --help' for more information
docker: Error response from daemon: Duplicate mount point: /data

Run 'docker run --help' for more information
```

- **`field Target must not be empty`**: no destination.
- **`unknown option 'colour'`**: the CLI checks the keys before anything reaches the daemon.
- **`destination can't be '/'`**: a volume can't replace the root filesystem.
- **`Duplicate mount point: /data`**: two mounts on one path, here one `-v` and one `--mount`.

## The copy rule

What happens when a volume is mounted on a directory the image has files in? From the docs:

- "If you mount a _non-empty volume_ into a directory in the container in which files or directories exist, the pre-existing files are obscured by the mount."
- "If you mount an _empty volume_ into a directory in the container in which files or directories exist, these files or directories are propagated (copied) into the volume by default."

An image with files in `/app`, owned by uid 1000, `/app` itself mode 750:

```console runnable
$ cat Dockerfile; docker run --rm lab/app:1 stat -c '%a %u:%g %n' /app /app/conf /app/conf/app.conf /app/VERSION
FROM alpine:3.22
RUN mkdir -p /app/conf && echo 'port=8080' > /app/conf/app.conf && echo v1 > /app/VERSION && chown -R 1000:1000 /app && chmod 750 /app && chmod 640 /app/conf/app.conf
750 1000:1000 /app
755 1000:1000 /app/conf
640 1000:1000 /app/conf/app.conf
644 1000:1000 /app/VERSION
```

`docker create` only, no start:

```console runnable
$ docker create --name c1 -v fresh:/app lab/app:1 >/dev/null; sudo ls -ln /var/lib/docker/volumes/fresh/_data; sudo stat -c '%a %u:%g' /var/lib/docker/volumes/fresh/_data; docker inspect -f '{{.State.Status}}' c1
total 8
-rw-r--r-- 1 1000 1000    3 Oct 13 09:16 VERSION
drwxr-xr-x 2 1000 1000 4096 Oct 13 09:16 conf
750 1000:1000
created
```

- The files are **already in the volume**, and the container's state is **`created`**. The copy is done when the container is created (from the source, `daemon/create_unix.go`):

```go
// populateVolumes copies data from the container's rootfs into the volume for non-binds.
// this is only called when the container is created.
func (daemon *Daemon) populateVolumes(ctx context.Context, c *container.Container) error {
	for _, mnt := range c.MountPoints {
		if mnt.Volume == nil {
			continue
		}

		if mnt.Type != mounttypes.TypeVolume || !mnt.CopyData {
			continue
		}

		if err := daemon.populateVolume(ctx, c, mnt); err != nil {
			return err
		}
	}
	return nil
}
```

- **Ownership and modes come along**: the files are owned by 1000, and **`_data` itself** took `/app`'s mode and owner, **750 1000:1000**, replacing the 755 root of an empty volume.

The copy only goes into an empty volume (from the source, `daemon/container/container_unix.go`):

```go
// copyExistingContents copies from the source to the destination and
// ensures the ownership is appropriately set.
func copyExistingContents(source, destination string) error {
	dstList, err := os.ReadDir(destination)
	if err != nil {
		return err
	}
	if len(dstList) != 0 {
		log.G(context.TODO()).WithFields(log.Fields{
			"source":      source,
			"destination": destination,
		}).Debug("destination is not empty, do not copy")
		return nil
	}

	return fs.CopyDir(destination, source, ignoreUnsupportedXAttrs())
```

The volume `fresh` now holds v1's files. A new version of the image:

```console runnable
$ docker run --rm -v fresh:/app lab/app:2 cat /app/VERSION; docker run --rm lab/app:2 cat /app/VERSION
v1
v2
```

The container with the volume sees **`v1`**: the volume hides the image's `/app`. The image alone has `v2`. A volume filled from one version of an image is not updated by the next: databases keep their data this way, and a web server's default page stays old the same way.

Any entry makes a volume non-empty, a hidden file too:

```console runnable
$ docker run --rm -v dotfile:/d alpine:3.22 touch /d/.keep; docker run --rm -v dotfile:/app lab/app:1 ls -A /app
.keep
```

Only `.keep`: `/app` from the image was not copied.

```quiz
id: copy-rule
question: A volume that already holds `index.html` from last week is mounted on `/usr/share/nginx/html` of a new nginx image. Which `index.html` does nginx serve?
options:
  - The new image's
  - text: The one in the volume; the volume hides the image's files
    correct: true
  - Both, merged
  - None; the mount fails
explain: Only empty volumes are filled from the image.
```

### nocopy

**`nocopy`** for `-v`, **`volume-nocopy`** for `--mount`:

```console runnable
$ docker run --rm -v blank:/app:nocopy lab/app:1 ls -la /app; docker run --rm --mount src=blank2,dst=/app,volume-nocopy lab/app:1 ls -A /app; echo "$(sudo ls -A /var/lib/docker/volumes/blank2/_data | wc -l) entries"
total 8
drwxr-xr-x    2 root     root          4096 Oct  5 05:09 .
drwxr-xr-x    1 root     root          4096 Oct  5 05:09 ..
0 entries
```

Both volumes stay empty, and the first shows its root: **755, owned by root**, as created. That root matters to a process that isn't root:

```console runnable
$ docker volume rm -f logs nocopyv >/dev/null; docker run --rm -u 1000 -v nocopyv:/app:nocopy lab/app:1 sh -c 'touch /app/x'; docker run --rm -u 1000 -v copied:/app lab/app:1 sh -c 'touch /app/x && ls /app'
touch: /app/x: Permission denied
VERSION
conf
x
```

- **With `nocopy`**, uid 1000 can't write into the root-owned volume: **`Permission denied`**.
- **With the copy**, the volume's root took `/app`'s owner, 1000, and the write works.

The ownership comes along even when the image's directory is empty:

```console runnable
$ docker run --rm lab/writer:1 ls -ldn /data; docker run --rm -v results:/data lab/writer:1 sh -c 'date > /data/out.txt && echo written'; sudo stat -c '%a %u:%g' /var/lib/docker/volumes/results/_data
drwxr-xr-x    2 1000     1000          4096 Oct  5 05:12 /data
written
755 1000:1000
```

`/data` in the image is empty and owned by 1000. The volume gets nothing to copy, but its root becomes **1000:1000**, and the image's user can write. Images built to run as a non-root user rely on this: create the directory and give it to the user in the Dockerfile.

### Read-only, and files

A read-only mount is filled too:

```console runnable
$ docker run --rm --mount src=rocopy,dst=/app,ro lab/app:1 cat /app/VERSION; sudo ls /var/lib/docker/volumes/rocopy/_data
v1
VERSION
conf
```

The daemon copies into the volume's directory on the host when it creates the container. `ro` applies to the container's view only.

A volume is a directory, and it can't be mounted on a file:

```console runnable
$ docker run --rm -v filevol:/app/VERSION lab/app:1 true
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: error mounting "/var/lib/docker/volumes/filevol/_data" to rootfs at "/app/VERSION": mount src=/var/lib/docker/volumes/filevol/_data, dst=/app/VERSION, dstFd=/proc/thread-self/fd/14, flags=MS_BIND|MS_REC: not a directory: Are you trying to mount a directory onto a file (or vice-versa)? Check if the specified host path exists and is the expected type

Run 'docker run --help' for more information
```

**`not a directory: Are you trying to mount a directory onto a file (or vice-versa)?`**: `/app/VERSION` is a file in the image. The daemon's copy skips anything that isn't a directory, and runc fails to mount the directory there.

```quiz
id: nocopy-owner
question: An image runs as uid 1000, and its Dockerfile gives `/data` to that user. You run it with `-v results:/data:nocopy` on a new volume, and every write fails. Why?
options:
  - text: "nocopy also skips the ownership: the volume's root stays root-owned, mode 755"
    correct: true
  - text: "nocopy mounts the volume read-only"
    why: "nocopy only skips the copy. The mount is read-write."
  - text: "uid 1000 can never write to a volume"
    why: "Without nocopy, the volume's root takes the directory's owner, 1000."
explain: "Drop nocopy, or chown the volume's root from a root container, such as `docker run --rm -v results:/data alpine chown 1000:1000 /data`."
```

## Propagation

The docs say volumes "use `rprivate` (recursive private) bind propagation". `Propagation` was empty in `docker inspect`. What the runtime is told, from the container's OCI configuration on node1:

```console runnable
$ id=$(docker inspect -f '{{.Id}}' prop); sudo jq -c '{rootfsPropagation: .linux.rootfsPropagation, mount: (.mounts[] | select(.destination == "/data"))}' /var/run/docker/containerd/daemon/io.containerd.runtime.v2.task/moby/$id/config.json
{"rootfsPropagation":null,"mount":{"destination":"/data","type":"bind","source":"/var/lib/docker/volumes/propvol/_data","options":["rbind"]}}
```

- **`rootfsPropagation`**: `null`.
- The volume's mount: **`bind`**, options **`rbind`** only, no propagation.

With nothing set, runc makes all the container's mounts slaves of the host's (from the source, runc v1.5.1, `libcontainer/rootfs_linux.go`):

```go
func prepareRoot(config *configs.Config) error {
	flag := unix.MS_SLAVE | unix.MS_REC
	if config.RootPropagation != 0 {
		flag = config.RootPropagation
	}
	if err := mount("", "/", "", uintptr(flag), ""); err != nil {
		return err
	}
```

So the volume is a slave mount, `master:22` in `mountinfo`. A mount made on the host inside the volume's directory, with a container running:

```console runnable
$ sudo mkdir /var/lib/docker/volumes/propvol/_data/sub && sudo mount -t tmpfs -o size=1m hostside /var/lib/docker/volumes/propvol/_data/sub && docker exec prop grep -E ' /data(/sub)? ' /proc/self/mountinfo | cut -d' ' -f5-; sudo umount /var/lib/docker/volumes/propvol/_data/sub
/data rw,relatime master:22 - ext4 /dev/vda1 rw,discard
/data/sub rw,relatime master:29 - tmpfs hostside rw,size=1024k
```

**`/data/sub`** appears in the container, a tmpfs with the source name `hostside`: mounts propagate from the host into the container. Nothing goes the other way: a slave never sends mounts back, and the container can't mount anything anyway, without `CAP_SYS_ADMIN`:

```console runnable
$ docker exec prop sh -c 'mkdir -p /data/inner && mount -t tmpfs t /data/inner'; echo "exit $?"
mount: permission denied (are you root?)
exit 1
```

In practice, the container sees host mounts made under a volume's directory, and the host sees nothing the container does, which is not quite `rprivate`. Propagation you choose is for bind mounts: *Bind mounts* covers it.

## One folder of a volume

`volume-subpath` mounts a subdirectory. "The subdirectory that you specify must exist in the volume before you attempt to mount it into a container; if it doesn't exist, the mount fails" (from the docs). The docs' example, one log directory per container:

```console runnable
$ docker run --rm --mount src=logs,dst=/logs alpine:3.22 mkdir -p /logs/app1 /logs/app2; docker run -d --name app1 --mount src=logs,dst=/var/log/app1,volume-subpath=app1 alpine:3.22 sh -c 'echo started > /var/log/app1/app.log; sleep 1d'; docker exec app1 ls -A /var/log/app1
dc644e39cebbfd485246d212eaf889e9668556608987b1788cebbaec14c5691c
app.log
```

`app1` sees only its own directory, with the log it wrote.

```console runnable
$ docker inspect -f '{{json .HostConfig.Mounts}}' app1; docker inspect -f '{{json .Mounts}}' app1; docker exec app1 grep ' /var/log/app1 ' /proc/self/mountinfo | cut -d' ' -f4,5
[{"Type":"volume","Source":"logs","Target":"/var/log/app1","VolumeOptions":{"Subpath":"app1"}}]
[{"Type":"volume","Name":"logs","Source":"/var/lib/docker/volumes/logs/_data","Destination":"/var/log/app1","Driver":"local","Mode":"z","RW":true,"Propagation":""}]
/docker/volumes/c9b58c5356084d3e769de822f224dcc0bd88236573ad508155abe09b6cac662c/_data/volumes/logs/_data/app1 /var/log/app1
```

- **`HostConfig.Mounts`** keeps **`"VolumeOptions":{"Subpath":"app1"}`**.
- **`.Mounts`** shows the volume's root as `Source`, **not** the subdirectory.
- **`mountinfo`** shows the truth: the root ends in **`logs/_data/app1`**.

The errors:

```console runnable
$ docker run --rm --mount src=logs,dst=/x,volume-subpath=app3 alpine:3.22 true; docker run --rm --mount src=logs,dst=/x,volume-subpath=../app1 alpine:3.22 true; docker run --rm --mount dst=/x,volume-subpath=app1 alpine:3.22 true
docker: Error response from daemon: cannot access path /var/lib/docker/volumes/logs/_data/app3: lstat /var/lib/docker/volumes/logs/_data/app3: no such file or directory

Run 'docker run --help' for more information
docker: Error response from daemon: invalid mount config for type "volume": subpath must be a relative path within the volume

Run 'docker run --help' for more information
docker: Error response from daemon: invalid mount config for type "volume": must not set Subpath when using anonymous volumes

Run 'docker run --help' for more information
```

- **A missing subdirectory**: **`cannot access path …/app3: … no such file or directory`**.
- **`../app1`**: **`subpath must be a relative path within the volume`**: no climbing out.
- **No `src`**: **`must not set Subpath when using anonymous volumes`**: a new anonymous volume has no subdirectories.

A subpath can name a file, mounted on a file:

```console runnable
$ docker run --rm --mount src=logs,dst=/etc/app.log,volume-subpath=app1/app.log alpine:3.22 cat /etc/app.log
started
```

The copy rule applies to a subdirectory too: an empty `app2`, mounted on the image's `/app`:

```console runnable
$ docker run --rm --mount src=logs,dst=/logs alpine:3.22 mkdir -p /logs/app1 /logs/app2; docker run --rm --mount src=logs,dst=/app,volume-subpath=app2 lab/app:1 ls /app; sudo ls -R /var/lib/docker/volumes/logs/_data
VERSION
conf
/var/lib/docker/volumes/logs/_data:
app1
app2

/var/lib/docker/volumes/logs/_data/app1:

/var/lib/docker/volumes/logs/_data/app2:
VERSION
conf

/var/lib/docker/volumes/logs/_data/app2/conf:
app.conf
```

`app2` was empty, so `/app` was copied into it, files, subdirectory and all. `app1` is empty: in this run, nothing wrote to it.

```command
id: subpath-cmd
question: Using `--mount`, run `alpine:3.22` in the background as `web-logs`, with the subdirectory `web` of the volume `logs` at `/var/log/web`, running `sleep 1d`.
accept:
  - docker run -d --name web-logs --mount src=logs,dst=/var/log/web,volume-subpath=web alpine:3.22 sleep 1d
  - docker run -d --name web-logs --mount type=volume,src=logs,dst=/var/log/web,volume-subpath=web alpine:3.22 sleep 1d
  - docker run -d --name web-logs --mount type=volume,source=logs,target=/var/log/web,volume-subpath=web alpine:3.22 sleep 1d
pattern: '^docker (container )?run (-d --name web-logs|--name web-logs -d) --mount (type=volume,)?(src|source)=logs,(dst|target|destination)=/var/log/web,volume-subpath=web alpine:3\.22 sleep 1d$'
```

## Labels, listing and inspecting

`docker volume create` with a name that exists returns the existing volume. "If you specify a volume name already in use on the current driver, Docker assumes you want to reuse the existing volume and doesn't return an error" (from the docs, *docker volume create*). Even when the labels and options differ:

```console runnable
$ docker volume create --label team=a shared; docker volume create --label team=b -o type=tmpfs -o device=tmpfs shared; docker volume inspect -f '{{json .Labels}} {{json .Options}}' shared
shared
shared
{"team":"a"} null
```

The second `create` printed `shared` and changed nothing: the label is still `team=a`, and the tmpfs options were dropped. The source knows (from the source, `daemon/volume/service/store.go`):

```go
	if v != nil {
		// there is an existing volume, if we already have this stored locally, return it.
		// TODO: there could be some inconsistent details such as labels here
		if vv, _ := s.getNamed(v.Name()); vv != nil {
			return vv, false, nil
		}
	}
```

To change a volume's options, remove it and create it again. Labels at creation, then the list:

```console runnable
$ docker volume create --label team=a --label tier=db pgdata; docker volume create --label team=b --label tier=db mydata; docker volume create --label team=b cache; docker volume ls
pgdata
mydata
cache
DRIVER    VOLUME NAME
local     blank2
local     cache
local     dotfile
local     filevol
local     fresh
local     logs
local     mydata
local     pgdata
local     propvol
local     rocopy
local     shared
```

The filters, `-f` or `--filter`:

```console runnable
$ docker volume ls -f label=team; docker volume ls -f label=team=b; docker volume ls -f label=team=b -f label=tier=db
DRIVER    VOLUME NAME
local     cache
local     mydata
local     pgdata
local     shared
DRIVER    VOLUME NAME
local     cache
local     mydata
DRIVER    VOLUME NAME
local     mydata
```

- **`label=team`**: the label exists, with any value.
- **`label=team=b`**: the label has that value.
- **Two `label` filters**: **both** must match, only `mydata`.

```console runnable
$ docker volume ls -f name=data; docker volume ls -f name=pgdata -f name=cache; docker volume ls -f dangling=true -q | wc -l; docker volume ls -f driver=local -q | wc -l
DRIVER    VOLUME NAME
local     mydata
local     pgdata
DRIVER    VOLUME NAME
local     cache
local     pgdata
11
11
```

- **`name=data`** matches **part** of a name: `mydata` and `pgdata`.
- **Two `name` filters**: **either** may match.
- **`dangling=true`**: volumes no container uses, here all eleven.
- **`driver=local`**: all eleven too.

With a container on `pgdata`, and the output formats:

```console runnable
$ docker volume ls -f dangling=false; docker volume ls --format 'table {{.Name}}\t{{.Label "team"}}\t{{.Labels}}' -f label=tier; docker volume ls --format json -f name=pgdata
DRIVER    VOLUME NAME
local     pgdata
VOLUME NAME   team      LABELS
mydata        b         team=b,tier=db
pgdata        a         team=a,tier=db
{"Availability":"N/A","Driver":"local","Group":"N/A","Labels":"team=a,tier=db","Links":"N/A","Mountpoint":"/var/lib/docker/volumes/pgdata/_data","Name":"pgdata","Scope":"local","Size":"N/A","Status":"N/A"}
```

- **`dangling=false`**: only `pgdata`, used by a container.
- **`{{.Label "team"}}`** prints one label's value, **`{{.Labels}}`** all of them, joined with commas.
- **`--format json`**: one object per volume. **`Availability`**, **`Group`** and **`Status`** are for cluster volumes: Swarm volumes provided by a CSI plugin, which `docker volume create`'s `--availability`, `--group`, `--scope`, `--sharing` and `--topology-*` options configure. **`Size`** and **`Links`** are `N/A`: computing them means walking every volume, which `docker system df -v` does, as *Anonymous volumes and cleanup* shows.

`docker volume inspect` takes several names and a template:

```console runnable
$ docker volume inspect -f '{{.Name}} {{.Mountpoint}} {{.Labels.team}}' pgdata cache; docker volume inspect nosuch; echo "exit $?"
pgdata /var/lib/docker/volumes/pgdata/_data a
cache /var/lib/docker/volumes/cache/_data b
[]
Error response from daemon: get nosuch: no such volume
exit 1
```

- **`{{.Labels.team}}`**: one label.
- **An unknown name**: **`[]`**, the error, and exit 1.

```console runnable
$ docker volume inspect --format json pgdata | jq -c '.'
[{"CreatedAt":"2026-10-05T05:09:29Z","Driver":"local","Labels":{"team":"a","tier":"db"},"Mountpoint":"/var/lib/docker/volumes/pgdata/_data","Name":"pgdata","Options":null,"Scope":"local"}]
```

`--format json` prints the array on one line.

## Removing volumes

`docker volume rm` removes a volume and its data. "You cannot remove a volume that is in use by a container" (from the docs), and stopped containers count:

```console runnable
$ docker stop -t 0 app1 >/dev/null; docker volume rm logs; echo "exit $?"; docker volume rm -f logs; echo "exit $?"
Error response from daemon: remove logs: volume is in use - [dc644e39cebbfd485246d212eaf889e9668556608987b1788cebbaec14c5691c]
exit 1
Error response from daemon: remove logs: volume is in use - [dc644e39cebbfd485246d212eaf889e9668556608987b1788cebbaec14c5691c]
exit 1
```

- **`volume is in use - [dc644e…]`**: the container `app1`, stopped, still has the volume.
- **`-f` doesn't help**: "Force the removal of one or more volumes" (from the docs) only means no error for a missing one:

```console runnable
$ docker volume rm nosuch; echo "exit $?"; docker volume rm -f nosuch; echo "exit $?"; docker volume rm blank nosuch logs; echo "exit $?"
Error response from daemon: get nosuch: no such volume
exit 1
nosuch
exit 0
blank
Error response from daemon: get nosuch: no such volume
Error response from daemon: remove logs: volume is in use - [dc644e39cebbfd485246d212eaf889e9668556608987b1788cebbaec14c5691c]
exit 1
```

- **`no such volume`**, exit 1.
- **`-f nosuch`** prints the name and exits 0.
- **Several names**: each is tried. `blank` was removed, the other two failed, and the exit code is 1.

Remove the container first, or with `docker rm -v` for its anonymous volumes only, as the next lesson shows.

## In Compose

A Compose file declares volumes under the top-level `volumes:` key, the subject of [[compose-in-depth]]. A service with three:

```console runnable
$ cat compose.yaml; docker compose up -d; echo "exit $?"
services:
  db:
    image: alpine:3.22
    command: sleep 1d
    volumes:
      - data:/data
      - logs:/logs
      - shared:/shared
volumes:
  data:
  logs:
    name: shop-logs
  shared:
    external: true
external volume "shared" not found
exit 1
```

- **`data:`**: a volume of this project.
- **`logs:`** with **`name: shop-logs`**: a fixed name.
- **`shared:`** with **`external: true`**: a volume made outside Compose, which must exist: **`external volume "shared" not found`**, exit 1.

With `shared` created:

```console runnable
$ docker compose --progress quiet up -d; docker volume ls; docker compose --progress quiet down; docker volume ls -q
DRIVER    VOLUME NAME
local     shared
local     shop-logs
local     shop_data
shared
shop-logs
shop_data
```

- **`shop_data`**: the project's name, `shop` from the directory, an underscore, then the volume's key.
- **`shop-logs`**: the `name` as given.
- **`docker compose down`** removes the containers and the network, and keeps the volumes.

```console runnable
$ docker volume inspect -f '{{.Name}} {{json .Labels}}' shop_data shop-logs shared
shop_data {"com.docker.compose.config-hash":"4e9994dd3f18d2005754ebe423d777f4baca4d40768dce9f0f672cc616414856","com.docker.compose.project":"shop","com.docker.compose.version":"5.5.1","com.docker.compose.volume":"data"}
shop-logs {"com.docker.compose.config-hash":"99a920397b1aac74bfce37eb7947b0fb3e6933c79076af66714030dda86b6932","com.docker.compose.project":"shop","com.docker.compose.version":"5.5.1","com.docker.compose.volume":"logs"}
shared null
```

Compose labels the volumes it creates: **`com.docker.compose.project`**, **`com.docker.compose.volume`**, the Compose **`version`**, and a **`config-hash`** of the volume's definition. The external volume has none.

```console runnable
$ docker compose --progress quiet down -v; docker volume ls -q
shared
```

**`down -v`** removes the project's volumes, `shop_data` and `shop-logs`, and leaves the external one.

A volume with the project's name that Compose didn't create:

```console runnable
$ docker compose --progress quiet up -d; echo "exit $?"; docker volume inspect -f '{{json .Labels}}' shop_data
time="2026-10-05T05:10:57Z" level=warning msg="volume \"shop_data\" already exists but was not created by Docker Compose. Use `external: true` to use an existing volume"
exit 0
null
```

**`already exists but was not created by Docker Compose. Use external: true to use an existing volume`**: a warning, exit 0, and the volume is used as it is, without labels.

```console runnable
$ docker compose --progress quiet down -v; docker volume ls -q
shared
```

`down -v` removed it anyway. Mark volumes made elsewhere as `external`, or `down -v` deletes them.

## Practice

```task
id: appdata
title: Data that outlives its container
goal: |
  Create a volume named `appdata`. From a throwaway (`--rm`) `alpine:3.22` container, write `persisted` into `/data/msg.txt` on that volume. The check reads it back from a new container with a read-only mount.
checks:
  - name: A new container reads persisted from the volume
    run: docker run --rm --mount type=volume,src=appdata,dst=/data,ro alpine:3.22 cat /data/msg.txt
    expect: persisted
  - name: No container was kept around
    run: docker ps -aq --filter volume=appdata | wc -l
    expect: "0"
solution: |
  docker volume create appdata
  docker run --rm -v appdata:/data alpine:3.22 sh -c 'echo persisted > /data/msg.txt'
```

```task
id: nginx-volume
title: A web root that survives redeploys
goal: |
  1. Run `nginx:alpine` in the background as `nginx-vol`, published on port **8088**, with a new volume `nginx-html` at `/usr/share/nginx/html`.
  2. From another container, replace `index.html` in that volume with `<h1>served from a volume</h1>`.
  3. Remove `nginx-vol`, and start `nginx-vol2` from the same image and volume on port **8089**.
hints:
  - "`docker run --rm -v nginx-html:/html alpine:3.22 sh -c 'echo \"<h1>served from a volume</h1>\" > /html/index.html'`"
checks:
  - name: The new container serves the page from the volume
    run: wget -qO- localhost:8089
    expect: <h1>served from a volume</h1>
    within: 20
  - name: nginx-vol2 uses the nginx-html volume
    run: docker inspect -f '{{range .Mounts}}{{.Type}} {{.Name}}{{end}}' nginx-vol2
    expect: volume nginx-html
  - name: nginx-vol is gone
    run: docker ps -aq --filter name='^nginx-vol$' | wc -l
    expect: "0"
solution: |
  docker run -d --name nginx-vol -p 8088:80 -v nginx-html:/usr/share/nginx/html nginx:alpine
  docker run --rm -v nginx-html:/html alpine:3.22 sh -c 'echo "<h1>served from a volume</h1>" > /html/index.html'
  docker rm -f nginx-vol
  docker run -d --name nginx-vol2 -p 8089:80 -v nginx-html:/usr/share/nginx/html nginx:alpine
```

```exercise
id: mount-rewrite
title: Rewrite with --mount and a subpath
prompt: |
  This script starts `app` with three `-v` flags. Rewrite it using **only `--mount`**, keeping the first two mounts as they are (`appconfig` stays read-only), and change the third so that only the subdirectory `app` of the `logs` volume appears at `/var/log/app`. Other folders in `logs` must stay invisible to `app`.

  The checker creates `logs` with the folders `app` and `other`, runs your script, and looks inside the container.
file: /home/learner/lab/m06/run-app.sh
lang: shell
starter: |
  #!/bin/sh
  docker rm -f app >/dev/null 2>&1
  docker run -d --name app \
    -v appstate:/var/lib/app \
    -v appconfig:/etc/app:ro \
    -v logs:/var/log/app \
    alpine:3.22 sleep 1d
lint:
  - name: No -v or --volume flags
    not: '(^|\s)(-v|--volume)(\s|=)'
  - name: Uses volume-subpath
    match: 'volume-subpath=/?app'
before: |
  docker rm -f app >/dev/null 2>&1
  docker volume rm -f logs appstate appconfig >/dev/null 2>&1
  docker volume create appconfig >/dev/null
  docker run --rm -v logs:/l alpine:3.22 sh -c 'mkdir -p /l/app /l/other && echo private > /l/other/x.log'
checks:
  - name: The script starts app
    run: sh /home/learner/lab/m06/run-app.sh >/dev/null 2>&1; docker inspect -f '{{.State.Running}}' app
    expect: "true"
  - name: The three mounts are there, config read-only
    run: docker inspect -f '{{range .Mounts}}{{.Name}}:{{.Destination}}:{{.RW}} {{end}}' app | tr ' ' '\n' | sort | tr '\n' ' '
    expect: appconfig:/etc/app:false appstate:/var/lib/app:true logs:/var/log/app:true
  - name: app writes into logs/app and cannot see logs/other
    run: docker exec app sh -c 'echo hi > /var/log/app/app.log; test ! -e /var/log/app/other && echo isolated'; docker run --rm -v logs:/l alpine:3.22 cat /l/app/app.log
    expect: |-
      isolated
      hi
solution: |
  #!/bin/sh
  docker rm -f app >/dev/null 2>&1
  docker run -d --name app \
    --mount type=volume,src=appstate,dst=/var/lib/app \
    --mount type=volume,src=appconfig,dst=/etc/app,ro \
    --mount type=volume,src=logs,dst=/var/log/app,volume-subpath=app \
    alpine:3.22 sleep 1d
```

```task
id: non-root-writer
title: A volume a non-root image can write to
goal: |
  The image **lab/writer:1** runs as uid 1000 and writes `/data/out.txt` when it starts; its Dockerfile gives `/data` to that user. The container **writer** was started with `-v results:/data:nocopy` on a new volume, and exited with an error. Run **writer** again, in the background, with the volume **results** at `/data`, so that it writes the file and keeps running. Don't run anything as root inside it.
hints:
  - "`docker logs writer` shows why it failed."
  - "`nocopy` skips the copy, and with it the ownership of the volume's root."
  - "The volume is still empty, so a container created without nocopy fills it, owner included."
setup: |
  docker rm -f writer >/dev/null 2>&1
  docker volume rm -f results >/dev/null 2>&1
  mkdir -p /home/learner/lab/m06/writer && cd /home/learner/lab/m06/writer
  printf 'FROM alpine:3.22\nRUN mkdir /data && chown 1000:1000 /data\nUSER 1000\nCMD ["sh", "-c", "date > /data/out.txt && exec sleep 1d"]\n' > Dockerfile
  docker build -q -t lab/writer:1 . >/dev/null
  docker run -d --name writer -v results:/data:nocopy lab/writer:1 >/dev/null
checks:
  - name: writer is running as uid 1000
    run: docker inspect -f '{{.State.Running}} {{.Config.User}}' writer
    expect: "true 1000"
    within: 10
  - name: It wrote /data/out.txt into the results volume
    run: docker run --rm -v results:/r alpine:3.22 sh -c 'test -s /r/out.txt && echo written'
    expect: written
  - name: The volume's root belongs to uid 1000
    run: sudo stat -c '%u' /var/lib/docker/volumes/results/_data
    expect: "1000"
solution: |
  docker rm -f writer
  docker run -d --name writer -v results:/data lab/writer:1
```

```mistakes Common mistakes
- **A typo in the volume name.** Docker quietly creates a new empty volume, and your data seems gone.
- **Expecting a new image version to update files in an existing volume.** The copy happens only into an empty volume, and any file, even a hidden one, makes it non-empty.
- **Writing `volume-nocopy` in `-v`.** The `-v` option is `nocopy`; `volume-nocopy` is for `--mount`.
- **Using nocopy with an image that runs as a non-root user.** The volume's root stays owned by root, and the user can't write.
- **Running `docker volume create` again to change a volume's labels or options.** It returns the existing volume unchanged. Remove it and create it again.
- **Expecting `docker volume rm -f` to remove a volume in use.** `-f` only ignores missing volumes; remove the container first, stopped ones too.
- **Mounting a subdirectory that doesn't exist.** Create it first, from a container with the whole volume.
- **Running `docker compose down -v` with volumes made outside Compose.** Unless they are marked `external`, they are deleted with the project's.
```
