---
id: anonymous-volumes-and-cleanup
title: Anonymous volumes and cleanup
summary: "Not every volume has a name you chose. Find where anonymous volumes come from (VOLUME in the image, -v with a path, --mount without a source, volume create without a name) and the label that marks them, see what VOLUME does under BuildKit and the legacy builder, which removals take anonymous volumes with them (--rm, rm -v, --volumes-from, Compose's recreate, -V and down), measure volumes with system df, and prune with -a and label filters, knowing what prune never touches."
minutes: 30
objectives:
  - Recognize anonymous volumes, where they come from, and the label that marks them
  - Predict what VOLUME in a Dockerfile does, including the steps after it and its JSON form
  - Know which removals take anonymous volumes with them, in docker and in Compose, and which never touch named ones
  - Measure volumes with docker system df, and prune them with -a and label filters, knowing what prune skips
sources:
  - title: "Volumes: named and anonymous volumes"
    url: https://docs.docker.com/engine/storage/volumes/#named-and-anonymous-volumes
  - title: docker volume prune
    url: https://docs.docker.com/reference/cli/docker/volume/prune/
  - title: "Prune unused Docker objects: volumes"
    url: https://docs.docker.com/engine/manage-resources/pruning/#prune-volumes
resources:
  - title: "Dockerfile reference: VOLUME"
    url: https://docs.docker.com/reference/dockerfile/#volume
    kind: reference
    note: "What declaring a volume in an image does, and the notes on host-independent mount points."
  - title: "docker system df"
    url: https://docs.docker.com/reference/cli/docker/system/df/
    kind: reference
    note: "With -v it lists every volume, how many containers link to it, and its size."
  - title: "docker volume rm"
    url: https://docs.docker.com/reference/cli/docker/volume/rm/
    kind: reference
    note: "Remove specific volumes, and what -f does and does not force."
  - title: "Object labels"
    url: https://docs.docker.com/engine/manage-resources/labels/
    kind: docs
    note: "Label volumes by project or owner so that filters can find and prune exactly them."
---
## Volumes without a name you chose

A volume needs no name. "Anonymous volumes are given a random name that's guaranteed to be unique within a given Docker host" (from the docs, *Volumes*). They come from three places: the image, `-v` with only a path, and `--mount` without a source.

### From the image: VOLUME

`registry:3` declares a volume in its image config, and a container from it gets one:

```console runnable
$ docker image inspect -f '{{json .Config.Volumes}}' registry:3; docker run -d --name reg registry:3 >/dev/null; docker inspect -f '{{json .Mounts}}' reg | jq
{"/var/lib/registry":{}}
[
  {
    "Type": "volume",
    "Name": "60e63b4e465bf72b2092d927e0c1c3c41e88c1607c0e02b15e1dcc2904db2773",
    "Source": "/var/lib/docker/volumes/60e63b4e465bf72b2092d927e0c1c3c41e88c1607c0e02b15e1dcc2904db2773/_data",
    "Destination": "/var/lib/registry",
    "Driver": "local",
    "Mode": "",
    "RW": true,
    "Propagation": ""
  }
]
```

- **`Config.Volumes`**: `{"/var/lib/registry":{}}`, from a `VOLUME /var/lib/registry` instruction in its Dockerfile.
- **`Name`**: 64 hex characters, generated.
- **`Source`**: a directory under `/var/lib/docker/volumes`, like any local volume.
- **`Mode`**: empty. A named volume gets `z`, as *Named volumes* showed; a volume from the image doesn't go through that code.

```console runnable
$ docker volume inspect $(docker inspect -f '{{range .Mounts}}{{.Name}}{{end}}' reg) | jq -c '.[] | {Name, Labels, Mountpoint}'
{"Name":"60e63b4e465bf72b2092d927e0c1c3c41e88c1607c0e02b15e1dcc2904db2773","Labels":{"com.docker.volume.anonymous":""},"Mountpoint":"/var/lib/docker/volumes/60e63b4e465bf72b2092d927e0c1c3c41e88c1607c0e02b15e1dcc2904db2773/_data"}
```

The label **`com.docker.volume.anonymous`**, with an empty value, marks it (from the source, `daemon/volume/service/service.go` in Docker 29.8.1):

```go
// AnonymousLabel is the label used to indicate that a volume is anonymous
// This is set automatically on a volume when a volume is created without a name specified, and as such an id is generated for it.
const AnonymousLabel = "com.docker.volume.anonymous"

// Create creates a volume
// If the caller is creating this volume to be consumed immediately, it is
// expected that the caller specifies a reference ID.
// This reference ID will protect this volume from removal.
//
// A good example for a reference ID is a container's ID.
// When whatever is going to reference this volume is removed the caller should dereference the volume by calling `Release`.
func (s *VolumesService) Create(ctx context.Context, name, driverName string, options ...opts.CreateOption) (*volumetypes.Volume, error) {
	if name == "" {
		name = stringid.GenerateRandomID()
		if driverName == "" {
			driverName = volume.DefaultDriverName
		}
		options = append(options, opts.WithCreateLabel(AnonymousLabel, ""))
		log.G(ctx).WithFields(log.Fields{"volume": name, "driver": driverName}).Debug("Creating anonymous volume")
	} else {
		log.G(ctx).WithField("volume", name).Debug("Creating named volume")
```

A volume created without a name gets a random ID and the label. Every container makes its own:

```console runnable
$ docker run -d --name reg2 registry:3 >/dev/null; docker volume ls
DRIVER    VOLUME NAME
local     60e63b4e465bf72b2092d927e0c1c3c41e88c1607c0e02b15e1dcc2904db2773
local     dce438df649aa5b323937eadb9b12f722e71b546fee3da0abcfa83f62aaad177
```

Two containers, two volumes. "Anonymous volumes aren't reused or shared between containers automatically. To share an anonymous volume between two or more containers, you must mount the anonymous volume using the random volume ID" (from the docs).

### From -v, --mount and volume create

```console runnable
$ docker run --rm -v /data alpine:3.22 true; docker run -d --name m1 --mount dst=/data alpine:3.22 sleep 1d >/dev/null; docker volume create; docker volume ls -f label=com.docker.volume.anonymous -q | wc -l
5fc490438575d1d1c581ccf195720757f458da2f0555fc487385b95a65df2941
4
```

- **`-v /data`**: only a path in the container. The `--rm` container's volume is already gone again, as the next section explains.
- **`--mount dst=/data`**: no `src`.
- **`docker volume create`** with no name prints the generated name.
- **Four** volumes carry the label: `reg`'s, `reg2`'s, `m1`'s and the created one. A volume made by `docker volume create` without a name counts as anonymous.

### A named volume instead

Name a volume at the image's path, and no anonymous one is created:

```console runnable
$ docker run -d --name regnamed -v regdata:/var/lib/registry registry:3 >/dev/null; docker inspect -f '{{range .Mounts}}{{.Type}} {{.Name}} {{.Destination}}{{end}}' regnamed; docker volume ls
volume regdata /var/lib/registry
DRIVER    VOLUME NAME
local     awesome
local     regdata
```

`regdata` at `/var/lib/registry`, and no generated name in the list. The daemon creates the image's volumes after the other mounts, and skips any path that already has one (from the source, `daemon/create_unix.go`):

```go

	for spec := range config.Volumes {
		destination := filepath.Clean(spec)

		// Skip volumes for which we already have something mounted on that
		// destination because of a --volume-from.
		if ctr.HasMountFor(destination) {
			log.G(ctx).WithField("container", ctr.ID).WithField("destination", spec).Debug("mountpoint already exists, skipping anonymous volume")
			// Not an error, this could easily have come from the image config.
			continue
		}
		path, err := ctr.GetResourcePath(destination)
		if err != nil {
			return err
		}

		stat, err := os.Stat(path)
		if err == nil && !stat.IsDir() {
			return fmt.Errorf("cannot mount volume over existing file, file exists %s", path)
		}

		v, err := daemon.volumes.Create(context.TODO(), "", ctr.HostConfig.VolumeDriver, volumeopts.WithCreateReference(ctr.ID))
		if err != nil {
			return err
		}

		if err := label.Relabel(v.Mountpoint, ctr.MountLabel, true); err != nil {
			return err
		}

		ctr.AddMountPointWithVolume(destination, &volumeWrapper{v: v, s: daemon.volumes}, true)
	}
```

## VOLUME in a Dockerfile

"The `VOLUME` instruction creates a mount point with the specified name and marks it as holding externally mounted volumes from native host or other containers" (from the docs, *Dockerfile reference*). The copy rule of *Named volumes* fills the new volume from the image. The docs' example, with one more step after `VOLUME`:

```console runnable
$ cat Dockerfile; docker build -q -t lab/vol:bk . >/dev/null && docker run --rm lab/vol:bk ls /myvol
FROM alpine:3.22
RUN mkdir /myvol && echo "hello world" > /myvol/greeting
VOLUME /myvol
RUN echo after > /myvol/after
after
greeting
```

`after` and `greeting` are both there. The docs: "If any build steps change the data within the volume after it has been declared, those changes will be discarded when using the legacy builder. When using Buildkit, the changes will instead be kept." The legacy builder, which still exists:

```console runnable
$ DOCKER_BUILDKIT=0 docker build -q -t lab/vol:legacy . 2>&1 | grep -v '^sha256'; docker run --rm lab/vol:legacy ls /myvol
DEPRECATED: The legacy builder is deprecated and will be removed in a future release.
            BuildKit is currently disabled; enable it by removing the DOCKER_BUILDKIT=0
            environment-variable.

greeting
```

- **`DEPRECATED: The legacy builder is deprecated`**: `DOCKER_BUILDKIT=0` selects it, with a warning.
- **Only `greeting`**: the step after `VOLUME` ran in a container where `/myvol` was a volume, and the volume wasn't part of the commit.

`VOLUME` on a file:

```console runnable
$ docker build -q -t lab/vol:file -f Dockerfile.file . >/dev/null; docker run --rm lab/vol:file true
docker: Error response from daemon: cannot mount volume over existing file, file exists /var/lib/docker/rootfs/overlayfs/cf97dd907ebd5432d4918a901cfce91bfdca40ecd0309a1443a95b14efb6ad81/cfg

Run 'docker run --help' for more information
```

**`cannot mount volume over existing file, file exists`**, at `docker run`: the image builds, and every container fails. The path in the message is the container's root filesystem on node1, under the containerd snapshotter's mounts.

### JSON or not

"The list is parsed as a JSON array. You must enclose words with double quotes (`"`) rather than single quotes (`'`)" (from the docs). With single quotes:

```console runnable
$ cat Dockerfile.quote; docker build -q -t lab/vol:quote -f Dockerfile.quote . >/dev/null; docker image inspect -f '{{json .Config.Volumes}}' lab/vol:quote; docker run --rm lab/vol:quote ls -d "/['"*
FROM alpine:3.22
VOLUME ['/data']
{"[/data]":{}}
ls: /['*: No such file or directory
```

`['/data']` isn't JSON, so it was read as a plain argument, with the shell-like quote removal of the Dockerfile parser: the volume's path is **`[/data]`**. The `ls` pattern found nothing, because the path isn't `/['…`:

```console runnable
$ docker run --rm lab/vol:quote sh -c 'ls -d /\[* /\[/*; grep data /proc/self/mountinfo | cut -d" " -f5'
/[
/[/data]
/[/data]
/etc/hostname
/etc/hosts
/etc/resolv.conf
```

The daemon made the path absolute, **`/[/data]`**: a directory `[` with a volume `data]` inside it, and the application's `/data` is not a volume.

```quiz
id: volume-instr
question: "A Dockerfile has `VOLUME /cache`, then `RUN touch /cache/ready`, built with BuildKit. A container is started from it with no options. Where is `ready`?"
options:
  - text: "In the container's new anonymous volume, copied from the image"
    correct: true
  - text: "Nowhere: changes after VOLUME are discarded"
    why: "Only the legacy builder discards them. BuildKit keeps them in the image, and the copy rule fills the volume."
  - text: "In the container's writable layer"
    why: "/cache is a volume in the container, so the file is in the volume."
explain: "VOLUME makes every container get a new anonymous volume at that path, filled from the image."
```

## What removes an anonymous volume

Anonymous volumes outlive their containers like named ones, "except if you use the `--rm` flag when creating the container, in which case the anonymous volume associated with the container is destroyed" (from the docs). The docs' example, in the background:

```console runnable
$ docker volume create awesome >/dev/null; docker run --rm -d --name rmtest -v /foo -v awesome:/bar busybox sleep 1d >/dev/null; docker volume ls; docker stop -t 0 rmtest >/dev/null; sleep 1; docker volume ls
DRIVER    VOLUME NAME
local     awesome
local     f5528f70f9db592eaa4885bf1805d092c1e5782f53ca24910d2647ae2d32b63b
DRIVER    VOLUME NAME
local     awesome
```

- While it runs: `awesome`, named, and the anonymous volume at `/foo`.
- After `docker stop`: **`--rm`** removed the container and its anonymous volume. **`awesome`** stays: `--rm` never removes a named volume.

### docker rm -v

`docker rm -v` removes the anonymous volumes with the container:

```console runnable
$ docker create -v awesome:/foo -v /bar --name hello alpine:3.22 >/dev/null; docker volume ls -q | wc -l; docker rm -v hello; docker volume ls
2
hello
DRIVER    VOLUME NAME
local     awesome
```

Two volumes before, `awesome` after. "The volume for `/foo` remains intact, but the volume for `/bar` is removed" (from the docs, *docker rm*). Without `-v`:

```console runnable
$ docker create -v /bar --name keepme alpine:3.22 >/dev/null; docker rm keepme; docker volume ls -f dangling=true
keepme
DRIVER    VOLUME NAME
local     207235ffd9d26a822fb04e1178106189fa13abe4a7581f5cc12b729fc1ab1c05
local     awesome
```

The container's volume stays, used by nothing: **`dangling=true`** lists it, with `awesome`, which is unused too.

### Shared with --volumes-from

`--volumes-from` mounts all the volumes of another container, at the same paths:

```console runnable
$ docker run -d --name va -v /shared alpine:3.22 sleep 1d >/dev/null; docker run -d --name vb --volumes-from va alpine:3.22 sleep 1d >/dev/null; docker inspect -f '{{range .Mounts}}{{.Name}} {{.Destination}}{{end}}' va vb
8c8ba084f474119fa62286b65ebff17639e7b45b5ab8575de6a7b78f9c31b111 /shared
8c8ba084f474119fa62286b65ebff17639e7b45b5ab8575de6a7b78f9c31b111 /shared
```

`va` and `vb` have the same volume at `/shared`.

```console runnable
$ docker rm -f -v va; docker volume ls -q | grep -c .; docker rm -f -v vb; docker volume ls -q | grep -vx awesome | wc -l
va
2
vb
0
```

- **`docker rm -f -v va`**: the volume stays, 2 volumes with `awesome`: `vb` still uses it.
- **`docker rm -f -v vb`**: now it is removed. The docs: "The same behavior holds for volumes inherited with `--volumes-from`." The `-v` of the last container to go removes it.

```console runnable
$ docker run -d --name vc -v /shared alpine:3.22 sleep 1d >/dev/null; docker run --rm --volumes-from vc alpine:3.22 true; docker volume ls -q | grep -vx awesome | wc -l; docker rm -f vc >/dev/null; docker volume ls -q | grep -vx awesome | wc -l
1
1
```

- **`docker run --rm --volumes-from vc`**: when that container exits, the volume stays, still used by `vc`.
- **`docker rm -f vc`** without `-v`: it stays, dangling.

```quiz
id: rm-v
question: "`docker create -v appdata:/data -v /cache --name app myimage`, then `docker rm -v app`. What is left?"
options:
  - text: "The volume appdata. The anonymous volume at /cache is removed"
    correct: true
  - text: "Nothing: -v removes all the container's volumes"
    why: "-v never removes a named volume."
  - text: "Both volumes: -v only applies to running containers"
    why: "It applies to any container being removed."
explain: "--rm and rm -v remove anonymous volumes only, and only when no other container uses them."
```

### In Compose

Compose keeps a service's anonymous volumes when it recreates its container:

```console runnable
$ cat compose.yaml; docker compose --progress quiet up -d; docker compose exec reg sh -c 'echo kept > /var/lib/registry/note'; docker volume ls -q | cut -c1-12
services:
  reg:
    image: registry:3
7abca677de3c
```

The note written into `registry:3`'s volume, `/var/lib/registry`.

```console runnable
$ docker compose --progress quiet up -d --force-recreate; docker compose exec reg cat /var/lib/registry/note; docker inspect -f '{{range .Mounts}}{{.Name}}{{end}}' shop-reg-1 | cut -c1-12
kept
7abca677de3c
```

**`--force-recreate`**: a new container, the same volume `7abca677de3c`, and the note is still there. Compose mounts the old container's anonymous volumes into the new one, so data survives a new image or a changed setting. `--renew-anon-volumes` (`-V`) gives new ones:

```console runnable
$ docker compose --progress quiet up -d --force-recreate --renew-anon-volumes; docker compose exec reg ls -A /var/lib/registry; docker inspect -f '{{range .Mounts}}{{.Name}}{{end}}' shop-reg-1 | cut -c1-12; docker volume ls -q -f dangling=true | cut -c1-12
703392692ec9
7abca677de3c
```

- **`/var/lib/registry`** is empty.
- **`703392692ec9`**: the new volume.
- **`7abca677de3c`**, the old one, is **dangling**: `-V` didn't remove it.

```console runnable
$ docker compose --progress quiet down; docker volume ls -q -f dangling=true | cut -c1-12
7abca677de3c
703392692ec9
```

`down` without `-v` leaves the current one too: two dangling volumes.

```console runnable
$ docker compose --progress quiet up -d; docker inspect -f '{{range .Mounts}}{{.Name}}{{end}}' shop-reg-1 | cut -c1-12; docker compose --progress quiet down -v; docker volume ls -q | cut -c1-12
e5cd0aabdec8
7abca677de3c
703392692ec9
```

The next `up` is a new container with a new volume, `e5cd0aabdec8`, and `down -v` removes it. The two left behind belonged to containers Compose no longer knows: they stay until a prune.

## Finding the space

`docker system df` sums up disk use. A setup with one used and several unused volumes:

```console runnable
$ docker volume ls --format '{{.Name}} {{.Labels}}' | cut -c1-90
5eaa7da753e426d04cde126edf314a90a68878f7147e9c3c4ea87be9cdac8466 com.docker.volume.anonymo
41b3606595ecd4c660ba51e83322c1e8b3222fec33635aceab8c44fe263ed866 com.docker.volume.anonymo
anon1-data
keepme
memvol
olddata team=a
precious keep=yes
```

- Two anonymous volumes, with the label: one used by the running container `inuse`, one left by a removed container.
- **`anon1-data`**, **`keepme`**: named, no labels.
- **`memvol`**: a tmpfs volume of the local driver, with mount options.
- **`olddata`** with `team=a`, **`precious`** with `keep=yes`.

```console runnable
$ docker system df; docker system df -v | sed -n '/Local Volumes space usage/,/Build cache/p' | cut -c1-90
TYPE            TOTAL     ACTIVE    SIZE      RECLAIMABLE
Images          3         1         19.66MB   6.227MB (31%)
Containers      1         1         8.192kB   0B (0%)
Local Volumes   6         1         4.5MB     4.5MB (100%)
Build Cache     3         0         4.135MB   12.29kB
Local Volumes space usage:

VOLUME NAME                                                        LINKS     SIZE
keepme                                                             0         3MB
precious                                                           0         0B
olddata                                                            0         1MB
anon1-data                                                         0         0B
41b3606595ecd4c660ba51e83322c1e8b3222fec33635aceab8c44fe263ed866   0         500kB
5eaa7da753e426d04cde126edf314a90a68878f7147e9c3c4ea87be9cdac8466   1         0B

Build cache usage: 4.135MB
```

- **`Local Volumes`**: **6** total, **1** active (used by a container), 4.5 MB, all reclaimable but the active one's 0 B.
- **`-v`** lists each volume with **`LINKS`**, the containers using it, and **`SIZE`**.
- **`memvol` is missing**: seven volumes exist, six are counted. Volumes with mount options are skipped (from the source, `daemon/volume/service/service.go`):

```go
// LocalVolumesSize gets all local volumes and fetches their size on disk
// Note that this intentionally skips volumes which have mount options. Typically
// volumes with mount options are not really local even if they are using the
// local driver.
func (s *VolumesService) LocalVolumesSize(ctx context.Context) ([]volumetypes.Volume, error) {
	ls, _, err := s.vs.Find(ctx, And(ByDriver(volume.DefaultDriverName), CustomFilter(func(v volume.Volume) bool {
		dv, ok := v.(volume.DetailedVolume)
		return ok && len(dv.Options()) == 0
	})))
	if err != nil {
		return nil, err
	}
```

The docs warn that `system df` "traverses the filesystem of every image, container, and volume in the system": sizes are computed by walking every file, which is why `docker volume ls` says `N/A`.

```console runnable
$ docker system df --format '{{.Type}}: {{.TotalCount}} total, {{.Active}} active, {{.Size}}, {{.Reclaimable}} reclaimable'
Images: 3 total, 1 active, 19.66MB, 6.227MB (31%) reclaimable
Containers: 1 total, 1 active, 8.192kB, 0B (0%) reclaimable
Local Volumes: 6 total, 1 active, 4.5MB, 4.5MB (100%) reclaimable
Build Cache: 3 total, 0 active, 4.135MB, 12.29kB reclaimable
```

The `--format` placeholders: **`.Type`**, **`.TotalCount`**, **`.Active`**, **`.Size`**, **`.Reclaimable`**.

## Pruning

"Volumes are never removed automatically, because to do so could destroy data" (from the docs, *Prune unused Docker objects*). `docker volume prune` asks first:

```console runnable
$ echo n | docker volume prune; r=$?; echo; echo "exit $r"; docker volume ls -q | wc -l
WARNING! This will remove anonymous local volumes not used by at least one container.
Are you sure you want to continue? [y/N]
exit 0
1
```

The question, **exit 0** when you answer no, and the volume is still there. With `-a`, the warning changes:

```console runnable
$ echo n | docker volume prune -a; echo
WARNING! This will remove all local volumes not used by at least one container.
Are you sure you want to continue? [y/N]
```

**`all local volumes`**, not only anonymous ones. `-f` skips the question:

```console runnable
$ docker volume prune -f; docker volume ls -q | cut -c1-20
Deleted Volumes:
41b3606595ecd4c660ba51e83322c1e8b3222fec33635aceab8c44fe263ed866

Total reclaimed space: 500kB
5eaa7da753e426d04cde
anon1-data
keepme
memvol
olddata
precious
```

- **Deleted**: the unused anonymous volume `41b360…`, 500 kB.
- **Kept**: the anonymous volume in use, every named volume, used or not, and `memvol`.

Without `-a`, prune adds the anonymous label as a filter (from the source, `daemon/volume/service/convert.go`):

```go
func withPrune(filter filters.Args) error {
	all := filter.Get("all")
	switch {
	case len(all) > 1:
		return errdefs.InvalidParameter(fmt.Errorf("invalid filter 'all=%s': only one value is expected", all))
	case len(all) == 1:
		ok, err := strconv.ParseBool(all[0])
		if err != nil {
			return errdefs.InvalidParameter(fmt.Errorf("invalid filter 'all': %w", err))
		}
		if ok {
			return nil
		}
	}

	filter.Add("label", AnonymousLabel)
	return nil
}
```

`--filter all=true` is the same as `-a`. The other filters: **`label`** and **`label!`**, each with a key or a key and a value:

```console runnable
$ docker volume prune -f --filter name=old; docker volume prune -af --filter 'label!=keep'; docker volume ls -q | cut -c1-20
Error response from daemon: invalid filter 'name'
Deleted Volumes:
anon1-data
keepme
olddata

Total reclaimed space: 4MB
5eaa7da753e426d04cde
memvol
precious
```

- **`name`**: **`invalid filter 'name'`**. Prune accepts only `label`, `label!` and `all`.
- **`-a --filter 'label!=keep'`**: every unused volume **without** a `keep` label: `anon1-data`, `keepme`, `olddata`. `precious` stays.

"Multiple filters with **different keys** are combined using AND logic … Multiple filters with the **same key** are combined using OR logic" (from the docs, *docker volume prune*): unlike `docker volume ls`, where two `label` filters must both match.

```console runnable
$ docker volume prune -af; docker volume ls -q | cut -c1-20
Deleted Volumes:
precious

Total reclaimed space: 0B
5eaa7da753e426d04cde
memvol
```

`-a` alone: **`precious`**. Still kept: the volume in use and **`memvol`**, even with `-a`. Prune skips volumes with mount options (from the source, `daemon/volume/service/service.go`):

```go
// Prune removes (local) volumes which match the past in filter arguments.
// Note that this intentionally skips volumes with mount options as there would
// be no space reclaimed in this case.
func (s *VolumesService) Prune(ctx context.Context, filter filters.Args) (*volumetypes.PruneReport, error) {
	if !s.pruneRunning.CompareAndSwap(false, true) {
		return nil, errdefs.Conflict(errors.New("a prune operation is already running"))
	}
	defer s.pruneRunning.Store(false)

	if err := withPrune(filter); err != nil {
		return nil, err
	}

	by, err := filtersToBy(filter, acceptedPruneFilters)
	if err != nil {
		return nil, err
	}
	ls, _, err := s.vs.Find(ctx, And(ByDriver(volume.DefaultDriverName), ByReferenced(false), by, CustomFilter(func(v volume.Volume) bool {
		dv, ok := v.(volume.DetailedVolume)
		return ok && len(dv.Options()) == 0
	})))
```

- **`ByDriver(volume.DefaultDriverName)`**: the local driver only. Volumes of plugins are never pruned.
- **`ByReferenced(false)`**: not used by any container, running or stopped.
- **`len(dv.Options()) == 0`**: no mount options. A tmpfs or NFS volume of the local driver is never pruned: there would be no space to reclaim on this host. Remove it with `docker volume rm`.

```console runnable
$ docker system df -v | sed -n '/Local Volumes space usage/,/Build cache/p' | cut -c1-90
Local Volumes space usage:

VOLUME NAME                                                        LINKS     SIZE
5eaa7da753e426d04cde126edf314a90a68878f7147e9c3c4ea87be9cdac8466   1         0B

Build cache usage: 4.135MB
```

One volume left, used, 0 B.

### docker system prune

`docker system prune` removes stopped containers, unused networks, dangling images and build cache, and volumes only with `--volumes`:

```console runnable
$ echo n | docker system prune --volumes | sed -n '1,8p'; docker system prune -f --volumes | grep -A2 'Deleted Volumes'; docker volume ls -q
WARNING! This will remove:
  - all stopped containers
  - all networks not used by at least one container
  - all anonymous volumes not used by at least one container
  - all dangling images
  - unused build cache

Are you sure you want to continue? [y/N]
Deleted Volumes:
94ee958b97271eb12fb55fbc31d06d0f89b11bcf2b967730c0d8eb0483b1ae7a

named2
```

- **`all anonymous volumes not used by at least one container`**: the warning names anonymous ones.
- **Deleted**: the anonymous volume of a removed container.
- **`named2`**, unused, stays. "Named unused volumes are left alone; use `docker volume prune --all` if you intend to delete those too" (from the docs).

```quiz
id: prune-a
question: "Which unused volumes does `docker volume prune -af` leave?"
options:
  - text: "Volumes with mount options, such as local tmpfs or NFS volumes, and volumes of other drivers"
    correct: true
  - text: "Named volumes"
    why: "-a includes named volumes."
  - text: "None: -a removes every unused volume"
    why: "Prune only looks at local volumes without mount options."
explain: "Used volumes are never pruned. Of the unused ones, prune takes only local volumes without options; -a adds the named ones to the anonymous ones."
```

```command
id: prune-label-cmd
question: Without being asked to confirm, remove every unused volume, named or anonymous, that has the label `project=demo`.
accept:
  - docker volume prune -af --filter label=project=demo
  - docker volume prune -a -f --filter label=project=demo
  - docker volume prune --all --force --filter label=project=demo
  - docker volume prune -f -a --filter label=project=demo
  - docker volume prune -af --filter "label=project=demo"
pattern: '^docker volume prune (-af|-fa|-a -f|-f -a|--all --force|--force --all|--all -f|-f --all|-a --force|--force -a) --filter "?label=project=demo"?$'
```

## Practice

```task
id: anon-volume
title: Remove a container with its anonymous volume
goal: |
  Run `registry:3` in the background as `reg-anon`. Save the name of its anonymous volume into `~/lab/m06/anon.txt`, then remove the container **together with** that volume in one command.
hints:
  - "`docker inspect -f '{{range .Mounts}}{{.Name}}{{end}}' reg-anon > ~/lab/m06/anon.txt`"
  - "`docker rm -fv reg-anon`"
setup: mkdir -p /home/learner/lab/m06
checks:
  - name: anon.txt holds a volume name
    run: grep -cxE '[0-9a-f]{64}' /home/learner/lab/m06/anon.txt
    expect: "1"
  - name: That volume is gone, and so is the container
    run: '! docker volume inspect "$(cat /home/learner/lab/m06/anon.txt)" >/dev/null 2>&1 && ! docker inspect reg-anon >/dev/null 2>&1 && echo removed'
    expect: removed
solution: |
  mkdir -p /home/learner/lab/m06
  docker run -d --name reg-anon registry:3
  docker inspect -f '{{range .Mounts}}{{.Name}}{{end}}' reg-anon > /home/learner/lab/m06/anon.txt
  docker rm -fv reg-anon
```

```task
id: prune-labeled
title: Prune by label
goal: |
  The button below creates the unused volumes `appdata` (no label), `scratch-vol` and `scratch-vol2` (both labeled `lab=m06`). With **one** prune command, remove every unused volume labeled `lab=m06`, and nothing else.
hints:
  - A plain `docker volume prune` ignores named volumes.
setup: |
  docker volume create appdata >/dev/null
  docker volume create --label lab=m06 scratch-vol >/dev/null
  docker volume create --label lab=m06 scratch-vol2 >/dev/null
checks:
  - name: No volume labeled lab=m06 is left
    run: docker volume ls -q --filter label=lab=m06 | wc -l
    expect: "0"
  - name: appdata is still there
    run: docker volume inspect -f '{{.Name}}' appdata
    expect: appdata
solution: |
  docker volume prune -af --filter label=lab=m06
```

```task
id: prune-everything
title: The volume prune leaves behind
goal: |
  The button below makes a mess: unused anonymous volumes, an unused named volume `old-cache`, an unused **tmpfs** volume `scratch-mem` made with the local driver's options, and a running container `keeper` with the volume `live-data`. Remove **every unused volume**, and keep `live-data` and its container.
hints:
  - "`docker volume prune -af` takes the anonymous and named ones."
  - "Run `docker volume ls` after the prune. Prune skips volumes with mount options."
setup: |
  docker rm -f keeper >/dev/null 2>&1
  docker volume rm -f old-cache scratch-mem live-data >/dev/null 2>&1
  docker volume create old-cache >/dev/null
  docker volume create -o type=tmpfs -o device=tmpfs -o o=size=8m scratch-mem >/dev/null
  for i in 1 2; do docker create -v /scratch alpine:3.22 >/dev/null; done
  docker container prune -f >/dev/null
  docker run -d --name keeper -v live-data:/data alpine:3.22 sleep 1d >/dev/null
checks:
  - name: No unused volume is left
    run: docker volume ls -q -f dangling=true | wc -l
    expect: "0"
  - name: keeper still runs with live-data
    run: docker inspect -f '{{.State.Running}} {{range .Mounts}}{{.Name}}{{end}}' keeper
    expect: "true live-data"
solution: |
  docker volume prune -af
  docker volume rm scratch-mem
```

```exercise
id: volume-cleanup
title: A careful cleanup script
prompt: |
  Write a script for a shared machine that removes

  - every unused **anonymous** volume, and
  - every unused volume labeled `project=demo`, named or not,

  and nothing else. It must not ask for confirmation. The checker creates an unused anonymous volume, an unused and a **used** `project=demo` volume, and an unused unlabeled volume `keep-data`, then runs your script.
file: /home/learner/lab/m06/cleanup-volumes.sh
lang: shell
starter: |
  #!/bin/sh
  # remove unused anonymous volumes, and unused volumes labeled project=demo
lint:
  - name: Uses docker volume prune
    match: 'docker volume prune'
before: |
  docker rm -f demo-user >/dev/null 2>&1
  docker volume rm -f keep-data demo-old demo-live >/dev/null 2>&1
  docker volume prune -f >/dev/null 2>&1
  docker volume create keep-data >/dev/null
  docker volume create --label project=demo demo-old >/dev/null
  docker volume create --label project=demo demo-live >/dev/null
  docker run -d --name demo-user -v demo-live:/d alpine:3.22 sleep 1d >/dev/null
  docker create --name anon-maker -v /tmpdata alpine:3.22 >/dev/null
  docker inspect -f '{{range .Mounts}}{{.Name}}{{end}}' anon-maker > /tmp/anon-name
  docker rm anon-maker >/dev/null
checks:
  - name: Your script runs
    run: sh /home/learner/lab/m06/cleanup-volumes.sh >/dev/null 2>&1; echo done
    expect: done
  - name: The unused anonymous volume is gone
    run: docker volume inspect "$(cat /tmp/anon-name)" >/dev/null 2>&1 && echo still-there || echo gone
    expect: gone
  - name: demo-old is gone, demo-live and keep-data remain
    run: docker volume ls -q | grep -xE 'demo-old|demo-live|keep-data' | sort | tr '\n' ' '
    expect: demo-live keep-data
solution: |
  #!/bin/sh
  # remove unused anonymous volumes, and unused volumes labeled project=demo
  docker volume prune -f
  docker volume prune -af --filter label=project=demo
```

```mistakes Common mistakes
- **Running `docker volume prune` and expecting named volumes to go.** Without `-a`, it removes unused anonymous volumes only.
- **Running `docker volume prune -a` on a shared host.** Every unused named volume goes, data included. Label volumes and filter on the labels.
- **Expecting prune to remove tmpfs, NFS or other volumes with mount options.** It skips them; remove them by name.
- **Removing containers without `-v` or `--rm`.** Their anonymous volumes stay behind, dangling, until a prune.
- **Expecting `--renew-anon-volumes` or `docker compose down` to clean up.** The old anonymous volumes stay; `down -v` removes only the current ones.
- **Writing `VOLUME ['/data']` with single quotes.** It isn't JSON, and the volume ends up at `/[/data]`.
- **Changing a volume's directory in the Dockerfile with the legacy builder.** Steps after `VOLUME` are discarded there; BuildKit keeps them.
- **Filtering prune by `name`.** Prune accepts only `label`, `label!` and `all`.
```
