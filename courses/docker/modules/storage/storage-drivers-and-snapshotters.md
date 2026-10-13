---
id: storage-drivers-and-snapshotters
title: Storage drivers and snapshotters
summary: "Every image layer and every container's writable layer lives somewhere on the host, put there by a storage driver. Docker has two ways of doing it: the containerd image store with its snapshotters, the default since Engine 29, and the classic store with graph drivers such as overlay2. Read both on disk, blob by blob and layer by layer, switch between them, try the experimental migration, and measure what copy-on-write saves and what a copy-up costs."
minutes: 35
objectives:
  - Tell the containerd image store and its snapshotters from the classic store and its graph drivers, and say which one the daemon picks at start and why
  - Read the content store's blobs and labels, snapshots by chain ID, and a container's overlay mount, in the containerd store
  - Read overlay2's layer directories, links and lower files, and the classic store's image and layer databases
  - Switch stores and snapshotters, know what a prior driver and the migration feature do, and leave no data behind
  - Measure copy-on-write with docker ps -s and docker system df -v, and explain why write-heavy data belongs in volumes
sources:
  - title: containerd image store
    url: https://docs.docker.com/engine/storage/containerd/
  - title: Storage drivers
    url: https://docs.docker.com/engine/storage/drivers/
  - title: Select a storage driver
    url: https://docs.docker.com/engine/storage/drivers/select-storage-driver/
  - title: OverlayFS storage driver
    url: https://docs.docker.com/engine/storage/drivers/overlayfs-driver/
resources:
  - title: containerd snapshotters
    url: https://github.com/containerd/containerd/tree/main/docs/snapshotters
    kind: reference
    note: "The snapshotters containerd ships, and the remote ones that pull layers lazily."
  - title: "Overlay filesystem"
    url: https://docs.kernel.org/filesystems/overlayfs.html
    kind: reference
    note: "The kernel's own description of lower, upper and work directories, whiteouts and copy-up."
  - title: "OCI image spec: Layer ChainID"
    url: https://github.com/opencontainers/image-spec/blob/v1.1.1/config.md#layer-chainid
    kind: reference
    note: "The definition that names every snapshot and every layer in the classic store's layer database."
---
## Two stores

A **storage driver** keeps image layers on disk and gives each container a root filesystem made of them, plus a writable layer of its own. Docker Engine 29 has two kinds of storage:

- The **containerd image store**: containerd keeps the images, and a **snapshotter** unpacks their layers. "The containerd image store is the default storage backend for Docker Engine 29.0 and later on fresh installations" (from the docs).
- The **classic store**, where the daemon keeps images itself and a **graph driver**, usually `overlay2`, unpacks them. "If you upgraded from an earlier version, your daemon continues using the legacy graph drivers (overlay2) until you enable the containerd image store" (from the docs).

> The containerd image store is not available when using user namespace remapping (`userns-remap`).

(from the docs). With `userns-remap` set, the daemon stays on the classic store.

All the output in this lesson comes from a node running Docker Engine 29.8.1 on Linux 6.12, with `/var/lib/docker` on ext4. `docker info` names the storage in use:

```console runnable
$ docker info | sed -n '/Storage Driver/,/Logging Driver/p'; docker info -f '{{json .DriverStatus}} {{json .Containerd}}'
 Storage Driver: overlayfs
  driver-type: io.containerd.snapshotter.v1
 Logging Driver: json-file
[["driver-type","io.containerd.snapshotter.v1"]] {"Address":"/var/run/docker/containerd/containerd.sock","Namespaces":{"Containers":"moby","Plugins":"plugins.moby"}}
```

- **`Storage Driver: overlayfs`**: the snapshotter's name. In the classic store this line says `overlay2`.
- **`driver-type: io.containerd.snapshotter.v1`**: the line that tells the two stores apart; `.DriverStatus` holds it.
- **`.Containerd`**: the containerd the daemon talks to, its socket, and the namespace `moby` where Docker's images and containers live in it.

How the daemon picks one, at every start (from the source, `daemon/image_store_choice.go` in Docker 29.8.1):

```go
	out := imageStoreChoiceContainerd
	if opts.runtimeOS == "windows" {
		out = imageStoreChoiceGraphdriver
	}

	driverName := os.Getenv("DOCKER_DRIVER")
	if driverName == "" {
		driverName = cfgStore.GraphDriver
	}

	if enabled, ok := cfgStore.Features["containerd-snapshotter"]; ok {
		if enabled {
			if out == imageStoreChoiceContainerd {
				log.G(context.TODO()).Warn(`"containerd-snapshotter" is now the default and no longer needed to be set`)
			}
			out = imageStoreChoiceContainerdExplicit
		} else {
			out = imageStoreChoiceGraphdriverExplicit
		}
	}

	if os.Getenv("TEST_INTEGRATION_USE_GRAPHDRIVER") != "" {
		out = imageStoreChoiceGraphdriverExplicit
	}

	if out == imageStoreChoiceContainerd {
		if opts.hasPriorDriver(cfgStore.Root) {
			return imageStoreChoiceGraphdriverPrior, nil
		}
	}

	if driverName != "" {
		if !out.IsExplicit() && opts.isRegisteredGraphdriver(driverName) {
			return imageStoreChoiceGraphdriverExplicit, nil
		}
		if out.IsGraphDriver() {
			if opts.isRegisteredGraphdriver(driverName) {
				return imageStoreChoiceGraphdriverExplicit, nil
			} else if out.IsExplicit() {
				return imageStoreChoiceGraphdriverExplicit, fmt.Errorf("graphdriver is explicitly enabled but %q is not registered, %v %v", driverName, cfgStore.Features, os.Getenv("TEST_INTEGRATION_USE_GRAPHDRIVER"))
			}
		}

		// Assume snapshotter is chosen
		return imageStoreChoiceContainerdExplicit, nil
	}

	return out, nil
}
```

- **`out := imageStoreChoiceContainerd`**: on Linux, the containerd store is the default.
- **`features."containerd-snapshotter"`** in `daemon.json`: `true` or `false` makes the choice explicit. `true` also logs a warning that it is no longer needed.
- **`hasPriorDriver`**: when nothing is explicit and a graph driver has data in `/var/lib/docker`, the classic store wins. That is how an upgraded host keeps its images.
- **`storage-driver`** in `daemon.json` (or `DOCKER_DRIVER`): if the name is a graph driver, such as `overlay2` or `vfs`, the classic store is chosen; any other name is taken as a snapshotter.

With no prior data, the classic store picks the first graph driver that works on the host, in this order (from the source, `daemon/graphdriver/driver_linux.go`):

```go
var priority = "overlay2,fuse-overlayfs,btrfs,zfs,vfs"
```

Both stores use the kernel's overlay filesystem by default, which [[under-the-hood]] mounted by hand, so containers behave the same on both. What differs is what is kept, and where.

## The containerd image store

containerd keeps its data under `/var/lib/docker/containerd/daemon`, one directory per plugin. Only root can read it, so `ls` and `du` run with `sudo`, and so does `ctr` below, whose socket is root's too:

```console runnable
$ sudo ls /var/lib/docker/containerd/daemon; sudo du -sh /var/lib/docker/containerd/daemon/io.containerd.content.v1.content /var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.overlayfs
io.containerd.content.v1.content
io.containerd.grpc.v1.introspection
io.containerd.metadata.v1.bolt
io.containerd.runtime.v2.task
io.containerd.sandbox.controller.v1.shim
io.containerd.snapshotter.v1.blockfile
io.containerd.snapshotter.v1.erofs
io.containerd.snapshotter.v1.native
io.containerd.snapshotter.v1.overlayfs
tmpmounts
39.1M	/var/lib/docker/containerd/daemon/io.containerd.content.v1.content
76.8M	/var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.overlayfs
```

- **`io.containerd.content.v1.content`**: the **content store**, every blob as it came from the registry: indexes, manifests, configs, and compressed layers. 39.1 MB.
- **`io.containerd.snapshotter.v1.overlayfs`**: the default snapshotter's unpacked layers and the containers' writable layers. 76.8 MB.
- **`io.containerd.metadata.v1.bolt`**: the database that ties them together: images, leases, labels.
- **`native`**, **`erofs`**, **`blockfile`**: other snapshotters, loaded and unused.
- **`io.containerd.runtime.v2.task`**: the running containers' bundles.

A pull stores each layer twice: compressed, as it came from the registry, in the content store, and unpacked, in a **snapshot**:

```diagram image-store
```

> The containerd image store uses more disk space than the legacy storage drivers for the same images. This is because containerd stores images in both compressed and uncompressed formats, while the legacy drivers stored only the uncompressed layers.

(from the docs). `docker image ls` shows both:

```console runnable
$ docker image ls; sudo ctr -n moby images ls -q
IMAGE            ID             DISK USAGE   CONTENT SIZE   EXTRA
alpine:3.22      5291449c3df7       13.4MB         4.21MB
busybox:latest   fd7dc98638c8       6.22MB         1.92MB
nginx:alpine     df221db836e1       93.9MB         27.1MB
docker.io/library/alpine:3.22
docker.io/library/busybox:latest
docker.io/library/nginx:alpine
```

- **`CONTENT SIZE`**: the compressed blobs in the content store. `alpine:3.22`: 4.21 MB.
- **`DISK USAGE`**: those blobs plus the unpacked snapshots: 13.4 MB.
- **`ctr -n moby images ls -q`**: the same three images, as containerd names them, in Docker's namespace.

The content store, blob by blob, with the labels containerd keeps on each (the age, then the labels):

```console runnable
$ sudo ctr -n moby content ls | awk 'NR>1 {print $3, $4, $NF}' | sort -k3 | head -20; sudo ctr -n moby content ls -q | wc -l
10 hours containerd.io/distribution.source.docker.io=library/alpine
10 hours containerd.io/distribution.source.docker.io=library/alpine
10 hours containerd.io/distribution.source.docker.io=library/alpine
10 hours containerd.io/distribution.source.docker.io=library/alpine,containerd.io/gc.ref.content.0=sha256:237cf59f8e6508840e1f12f7a1a63a882be39ae3f42f331eb817ebf4cfa95c67,containerd.io/gc.ref.content.1=sha256:37a98a5c0ed3c11ac490886c631585424f2f607e1f6ad6ed594b47d10da1d418,containerd.io/gc.ref.content.config=sha256:979cef6b79afd2052509ef97b11701588b0399ae2508954e2a9571168097d4ce
10 hours containerd.io/distribution.source.docker.io=library/alpine,containerd.io/gc.ref.content.config=sha256:e09dd31eab4f4aeaade69891673134f31880ef51c6ee514b0cea072df06d7547,containerd.io/gc.ref.content.l.0=sha256:16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306,containerd.io/gc.ref.content.referrer.sha256.5c31d5314188=sha256:5c31d531418888d654ec5f9fe128dc369ced192e8fb7bb86108ad6caad39aef7
10 hours containerd.io/distribution.source.docker.io=library/alpine,containerd.io/gc.ref.content.m.0=sha256:3e9b4b680bfc9fb5269227cffbd6d42be39fbf7c0b908123913864aa4447e764,containerd.io/gc.ref.content.m.10=sha256:d3f9354d41e5bc6cd8b4e7127860553fa3c3a76369c4bedca0b01d8922b29627,containerd.io/gc.ref.content.m.11=sha256:e6529a469f2e9a460771b121f69a64144b326d54291a19ccd832d819dea4f90c,containerd.io/gc.ref.content.m.12=sha256:ddd567990d0fe41158fd851e03e23f1a65c60cb9dd152afe318c9476ecb85e7f,containerd.io/gc.ref.content.m.13=sha256:d66f3df088e46ca480666689c2011bbf82726fd784997d4c0c31693d0e726105,containerd.io/gc.ref.content.m.14=sha256:5fd1c1a839a5c24fe563cb20862fca94368fa229800ad960bdc22fe166b06d6c,containerd.io/gc.ref.content.m.15=sha256:8b078795f726190f0ed39dfca3a05d70f376acf3c6e4275356fd69e85510e935,containerd.io/gc.ref.content.m.1=sha256:136a7e91b81ee0a601b537ae15392eca6a3c8f6e8496f1f256acf29160bc1fe1,containerd.io/gc.ref.content.m.2=sha256:450c744b1ef46c709ee72b733c54813f149999273fffb17f2097f79160aba27a,containerd.io/gc.ref.content.m.3=sha256:f46290174829fe15483524136b84210f8782c5162afc1af82d7a72a562c39a6c,containerd.io/gc.ref.content.m.4=sha256:947bab19f99aef448855af6d1886613d95d311a1b8bf9d32e7b329eb76ab4e44,containerd.io/gc.ref.content.m.5=sha256:139bbf958aa59c02fa4993f70c7d51e447dbf87fa73a037f4a1a204a0c4bbbf1,containerd.io/gc.ref.content.m.6=sha256:2e1a7aa4cbc4e9e5222bb4c24a839aa1a6170ea5492d644777ce7b178824e44f,containerd.io/gc.ref.content.m.7=sha256:5c31d531418888d654ec5f9fe128dc369ced192e8fb7bb86108ad6caad39aef7,containerd.io/gc.ref.content.m.8=sha256:1136d3a024321ad150667cedbb3828db613d57391e471fd87af096a88e2adce5,containerd.io/gc.ref.content.m.9=sha256:fac6ecbe38dfc1304bd1e4f0d95b2128a9826610431f52295a013347e04cf305
10 hours containerd.io/distribution.source.docker.io=library/alpine,containerd.io/gc.ref.snapshot.overlayfs=sha256:9fd9b3248f2fb670edfab1393d1d1e8cd828eb9c65de376b2fcc23268a45d500
10 hours containerd.io/distribution.source.docker.io=library/alpine,containerd.io/uncompressed=sha256:9fd9b3248f2fb670edfab1393d1d1e8cd828eb9c65de376b2fcc23268a45d500
10 hours containerd.io/distribution.source.docker.io=library/busybox
10 hours containerd.io/distribution.source.docker.io=library/busybox
10 hours containerd.io/distribution.source.docker.io=library/busybox,containerd.io/gc.ref.content.0=sha256:622159812b018935c555d7122de515714d41a4130a193cfe04c58435df663a64,containerd.io/gc.ref.content.config=sha256:d8f0270740f57d50831d5080404d2a48d769019d63df1e5823befd6e107530fb
10 hours containerd.io/distribution.source.docker.io=library/busybox,containerd.io/gc.ref.content.config=sha256:d2482869a6b838d3b4c9cad0c8085c06277909482771eb525d298fc3a7d07927,containerd.io/gc.ref.content.l.0=sha256:55d2dadd4bbc7132e31b89f47d8f7cc517cac013563328b707c933d42c4a2c07,containerd.io/gc.ref.content.referrer.sha256.72610e75d512=sha256:72610e75d51208e78594a821e5d7a54cbe5bbd40afd6ba94e7df266dfb0971a1
10 hours containerd.io/distribution.source.docker.io=library/busybox,containerd.io/gc.ref.content.m.0=sha256:f97baa533a26513c453a362be331a43eb60214302f449c16571b23cea141dce4,containerd.io/gc.ref.content.m.10=sha256:98e9d2b4f7a931ca506acf6eee0ea1ac84a23717bb7906561e2dddeaf2189613,containerd.io/gc.ref.content.m.11=sha256:43b262ccc9bc6d7f28ec55d50e5def087fe73c3bd51ff386da1c85b95eed0d5c,containerd.io/gc.ref.content.m.12=sha256:5b86dc957fdcfe2f90dcaa70f2090b6deacac38224876c0d2490f39e322c3073,containerd.io/gc.ref.content.m.13=sha256:a1a71fa40b941ed59e1e0a3ba90c711697807396fcb7e142688ecca792abe0a5,containerd.io/gc.ref.content.m.14=sha256:07f4697bd0a070fcf638c30b541bdbc9c880c862e7cc3bdf703530ea5cf16834,containerd.io/gc.ref.content.m.15=sha256:2f72105a3224aa4f27b0a2777317faa4544526091547fc6a4bba72a11cb33d77,containerd.io/gc.ref.content.m.16=sha256:08e4d488bd0a35b25e578b890927509faa0467e433785c2c1ad68e52ed0ca6f1,containerd.io/gc.ref.content.m.1=sha256:26358d6e59a3d8b7901991904c4f0ab3459f4e1228b9065fa3cfa0ae20957058,containerd.io/gc.ref.content.m.2=sha256:993e2f3c4b459e7854b9dab9d9cfb4e3c3d2ef16556e46b748f5ccb943af7119,containerd.io/gc.ref.content.m.3=sha256:a4c81a0208c3cc07601f5fcd89091752a7a9b7dfd664754fe82392a8c6ffa964,containerd.io/gc.ref.content.m.4=sha256:75806fa442691bd79ef5a20290a37cfa228706751bf34f11e645c436144563a0,containerd.io/gc.ref.content.m.5=sha256:cf58051e4f9646d800b99279fb32a220cec9946ff1b6db33822f678c35f33e1d,containerd.io/gc.ref.content.m.6=sha256:9aa95bee4eaf528557dd4e5fde5f0986ac25c3169b2e0d5792b11e4d8d254fdb,containerd.io/gc.ref.content.m.7=sha256:365a051f12e05767b598e643676f14a450fb678a75ccf2beb0052c95d5c73b83,containerd.io/gc.ref.content.m.8=sha256:72610e75d51208e78594a821e5d7a54cbe5bbd40afd6ba94e7df266dfb0971a1,containerd.io/gc.ref.content.m.9=sha256:79b6957454b0506796c042e9e2dfedd996c7efc93e701166d2dc9569bc9cc096
10 hours containerd.io/distribution.source.docker.io=library/busybox,containerd.io/gc.ref.snapshot.overlayfs=sha256:5fd52269c992625c2e74dfe65906f9f32e7a75cc2f93bd21a154038ea095ed5e
10 hours containerd.io/distribution.source.docker.io=library/busybox,containerd.io/uncompressed=sha256:5fd52269c992625c2e74dfe65906f9f32e7a75cc2f93bd21a154038ea095ed5e
30 minutes containerd.io/distribution.source.docker.io=library/nginx
30 minutes containerd.io/distribution.source.docker.io=library/nginx
30 minutes containerd.io/distribution.source.docker.io=library/nginx
30 minutes containerd.io/distribution.source.docker.io=library/nginx,containerd.io/gc.ref.content.0=sha256:6c2852a60c45cd779e803bd59fa7bb28d416bcdab319d8a382f3b41094e5a252,containerd.io/gc.ref.content.1=sha256:dffc70821449556b8ce5d8db5237bbfd627548003e6d2316387ea4bcd6a37a3e,containerd.io/gc.ref.content.config=sha256:f18a8703fbd43a1d79d3bac98372d9ec3bc59bfe1401476e5aad3b4f9a5ecdbf
30 minutes containerd.io/distribution.source.docker.io=library/nginx,containerd.io/gc.ref.content.config=sha256:a2b80c421aaa02ba1ef4ef2d3c991112674e676f9db05fd42d456f2529b83a86,containerd.io/gc.ref.content.l.0=sha256:a9986cd6f37dbddae7862a6d4be71683472e7c2ea708e87db14f8a6393c00f00,containerd.io/gc.ref.content.l.1=sha256:858f76146c129bf634d0fef4a2780c3a34b40ba9bf9ef45173e0553414be267f,containerd.io/gc.ref.content.l.2=sha256:766d3311d5dfcea79009b222ef4b3f88dfb0fa79944ccdd730ad164a01598605,containerd.io/gc.ref.content.l.3=sha256:ccea4a153c591cd6756c0a003489efb511a7d9692e5a8463b3152efce5f671e6,containerd.io/gc.ref.content.l.4=sha256:943c389642fab1a496f66d9b0ae09288798bb42bd6cd7fb0c06f5e48ad788474,containerd.io/gc.ref.content.l.5=sha256:bc862a9910f586c671851634646f9747fdad971ca2988bf1c36b333a26677daf,containerd.io/gc.ref.content.l.6=sha256:d766d06974faca2e3bc47f067832c4d6469e6db75cbb597baa943ab30b822e60,containerd.io/gc.ref.content.l.7=sha256:1efec2485f4576f8c9fd4f47113769b2de974cece2fec5ecc95e521254da869f,containerd.io/gc.ref.content.referrer.sha256.0e36d457adcd=sha256:0e36d457adcd786e10d1a92ea4bea15e1a3ed15a1e9ba1679c2a401c1b2ff99d
30
```

Thirty blobs; `head -20` shows the first twenty, sorted by label. The first eight are `alpine:3.22`'s, and the labels say what each one is:

- **`containerd.io/distribution.source.docker.io=library/alpine`**: on every blob, where it came from, so a push to the same registry can mount it instead of uploading it.
- **`gc.ref.content.m.0`** to **`m.15`**: the multi-platform index, `5291449c…`, the image's ID. It names 16 manifests: one for each of 8 platforms (386, amd64, arm/v6, arm/v7, arm64/v8, ppc64le, riscv64, s390x) and an attestation manifest for each. Only this node's platform was pulled; the other 15 manifests are named, not stored.
- **`gc.ref.content.config`** and **`gc.ref.content.l.0`**: the arm64 image manifest, pointing to its config, `e09dd31e…`, and its single layer. Its **`gc.ref.content.referrer.…`** label points to its attestation manifest, `5c31d531…`, which is `m.7` in the index.
- **`gc.ref.content.0`**, **`1`** and **`config`**: that attestation manifest, pointing to its config and its two layers: an SPDX SBOM and a SLSA v0.2 provenance statement.
- The three rows with only the source label: those three blobs. They point to nothing, so they carry no `gc.ref` label.
- **`gc.ref.snapshot.overlayfs=sha256:9fd9…`**: the config, holding on to the unpacked snapshot. As long as the config is kept, the garbage collector keeps the snapshot.
- **`containerd.io/uncompressed=sha256:9fd9…`**: the compressed layer, with the digest of its uncompressed content, its **diff ID**.

Every `gc.ref` label is a reference the garbage collector follows from the image: a blob that nothing reaches is deleted. *Images, containers and registries*, in [[containers-from-zero]], matches these blobs to a pull's output.

### Snapshots

The image config lists its layers by diff ID:

```console runnable
$ docker image inspect -f '{{json .RootFS.Layers}}' nginx:alpine | jq -r '.[]' | head -3
sha256:1b349a3334531b575b01d409540dd8aca14ef29abddacd50f36643d7c949db4b
sha256:f1c509e8c93b3f0f720ea882fa315edb1ec3afacc2151e0941838615925b11df
sha256:58bc6899720f3d658b37d64a4fdd8b4e55f468cdffdc039faaddd189da05e07a
```

A snapshot is named by its **chain ID**, which identifies a layer together with every layer below it. The definition (from the spec, OCI image spec, `config.md`):

> `ChainID(L₀) = DiffID(L₀)`
>
> `ChainID(L₀|...|Lₙ₋₁|Lₙ) = Digest(ChainID(L₀|...|Lₙ₋₁) + " " + DiffID(Lₙ))`

Computed by hand for `nginx:alpine`'s first two layers, and looked up:

```console runnable
$ L1=$(docker image inspect -f '{{index .RootFS.Layers 0}}' nginx:alpine); L2=$(docker image inspect -f '{{index .RootFS.Layers 1}}' nginx:alpine); C2=sha256:$(printf '%s %s' $L1 $L2 | sha256sum | cut -d' ' -f1); echo $C2; sudo ctr -n moby snapshots ls | grep -E "^($L1|$C2) " | tr -s ' '
sha256:987888117df6d1331c8d6fc1f83878533473f1f79684e32d6cf660dd880ded7c
sha256:1b349a3334531b575b01d409540dd8aca14ef29abddacd50f36643d7c949db4b Committed
sha256:987888117df6d1331c8d6fc1f83878533473f1f79684e32d6cf660dd880ded7c sha256:1b349a3334531b575b01d409540dd8aca14ef29abddacd50f36643d7c949db4b Committed
```

- **`sha256:9878…`**: the SHA-256 of the first diff ID, a space and the second diff ID.
- **The first snapshot**: named by the first diff ID, with no parent: for one layer, the chain ID is the diff ID.
- **The second**: named by the computed chain ID, with the first as its parent. Both are **`Committed`**: read-only, finished.

Two images that start with the same layers share those snapshots, because the names come out the same. Counting them all, by the third column, the kind of snapshots that have a parent:

```console runnable
$ sudo ctr -n moby snapshots ls | awk 'NR>1 {print $3}' | sort | uniq -c; sudo ctr -n moby snapshots ls | wc -l
      3
      7 Committed
11
```

Eleven lines: a header and ten snapshots. **3** have nothing in the third column: the bottom layers of the three images, which have no parent, so `Committed` is their second column. **7** are committed layers with a parent: `nginx:alpine` has eight layers, and `alpine` and `busybox` one each. `nginx:alpine` is built on Alpine 3.24, not 3.22, so no layer is shared.

### A container's snapshots

`st2` runs from `nginx:alpine`. It gets two snapshots of its own on top of the image's:

```console runnable
$ id=$(docker inspect -f '{{.Id}}' st2); sudo ctr -n moby snapshots ls | grep $id | tr -s ' ' | cut -c1-160; sudo ctr -n moby snapshots info $id | jq '{Kind, Parent, Labels}' | cut -c1-120
5444132d56feaab5ceb628590b7b4ed83725783f5590f8ed299f51d2f6852b5d 5444132d56feaab5ceb628590b7b4ed83725783f5590f8ed299f51d2f6852b5d-init Active
5444132d56feaab5ceb628590b7b4ed83725783f5590f8ed299f51d2f6852b5d-init sha256:c40ab59c6378f4b45d55fe3e8b57070244f8fe1a0ff7e7be2edc826ccbdf4c6a Committed
{
  "Kind": "Active",
  "Parent": "5444132d56feaab5ceb628590b7b4ed83725783f5590f8ed299f51d2f6852b5d-init",
  "Labels": null
}
```

- **`<id>-init`**: a committed layer between the image and the container, made from the image's top snapshot, `sha256:c40a…`. Docker writes the files every container needs there, such as `/etc/hosts`, `/etc/hostname` and `/etc/resolv.conf`.
- **`<id>`**: **`Active`**, the writable layer, with `-init` as its parent.
- **`Labels: null`**: nothing more is recorded on it.

The mount that makes the root filesystem:

```console runnable
$ id=$(docker inspect -f '{{.Id}}' st2); grep $id /proc/mounts | cut -d' ' -f1-3; grep $id /proc/mounts | cut -d' ' -f4 | tr , '\n' | sed 's|/var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.overlayfs/snapshots/|…/|g'
overlay /var/lib/docker/rootfs/overlayfs/5444132d56feaab5ceb628590b7b4ed83725783f5590f8ed299f51d2f6852b5d overlay
rw
relatime
lowerdir=…/1750/fs:…/1643/fs:…/1642/fs:…/1641/fs:…/1640/fs:…/1639/fs:…/1638/fs:…/1637/fs:…/1636/fs
upperdir=…/1751/fs
workdir=…/1751/work
```

- **`overlay`** at **`/var/lib/docker/rootfs/overlayfs/<id>`**: the container's root.
- **`lowerdir`**: nine read-only directories, separated by `:`, the highest first: the `-init` snapshot, `1750`, then the eight image layers. On disk, snapshots are numbered directories; the names live in the snapshotter's database.
- **`upperdir`**: `1751/fs`, the writable layer.
- **`workdir`**: `1751/work`, scratch space the kernel needs on the same filesystem as the upper directory.

`docker inspect` points at the store, not at the directories:

```console runnable
$ docker inspect -f '{{.Driver}} {{json .GraphDriver}} {{json .Storage}}' st2
overlayfs null {"RootFS":{"Snapshot":{"Name":"overlayfs"}}}
```

- **`.Driver`**: `overlayfs`.
- **`.GraphDriver`**: **`null`**. In the classic store, this holds the directories; here, there are none to show.
- **`.Storage`**: "Information about the storage used by the container" (from the spec, the Engine API). Here, `RootFS.Snapshot.Name`, the snapshotter that holds its root filesystem.

```console runnable
$ sudo ls /var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.overlayfs; sudo ls /var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.overlayfs/snapshots | wc -l
metadata.db
snapshots
12
```

The snapshotter's own directory: **`metadata.db`**, which maps names to numbers, and **`snapshots`**, with twelve numbered directories, the ten image layers and the container's two.

A change in the container, then its upper directory:

```console runnable
$ docker exec st2 sh -c 'echo changed > /etc/motd; rm /etc/issue'; id=$(docker inspect -f '{{.Id}}' st2); up=$(grep $id /proc/mounts | cut -d' ' -f4 | tr , '\n' | sed -n 's/^upperdir=//p'); sudo ls -l $up/etc
total 12
c--------- 2 root root 0, 0 Oct 13 09:16 issue
-rw-r--r-- 1 root root    8 Oct 13 09:16 motd
drwxr-xr-x 3 root root 4096 Sep 22 21:18 nginx
```

- **`issue`**: a character device, `0, 0`: a **whiteout**, the kernel's marker for a deleted file. `/etc/issue` is still in the image's layer, hidden.
- **`motd`**: the new content, 8 bytes, in the upper directory. The image's copy is untouched.
- **`nginx`**: copied up when the container started: nginx's entrypoint script `10-listen-on-ipv6-by-default.sh` edits `/etc/nginx/conf.d/default.conf`, and a file's folders come up with it. The folder keeps the image's date, `Sep 22`.

*The writable layer*, earlier in this module, takes copy-up and whiteouts apart file by file.

## The docs' example: what is shared, what is copied

The storage drivers page builds two images, one on top of the other, and runs five containers from the second. The same steps, on `alpine:3.22`:

```console runnable
$ cat Dockerfile.base Dockerfile; docker build -q -t acme/my-base-image:1.0 -f Dockerfile.base . | cut -c1-19; docker build -q -t acme/my-final-image:1.0 -f Dockerfile . | cut -c1-19
# syntax=docker/dockerfile:1
FROM alpine:3.22
RUN apk add --no-cache bash
# syntax=docker/dockerfile:1
FROM acme/my-base-image:1.0
COPY . /app
RUN chmod +x /app/hello.sh
CMD /app/hello.sh
sha256:5b8217ea0e35
sha256:09448d066d2a
```

- **`acme/my-base-image:1.0`**: Alpine and `bash`.
- **`acme/my-final-image:1.0`**: built `FROM` the first, adding the build context in `/app` and a `chmod`.

```console runnable
$ docker image ls acme/*; docker run --rm acme/my-final-image:1.0
IMAGE                     ID             DISK USAGE   CONTENT SIZE   EXTRA
acme/my-base-image:1.0    5b8217ea0e35       18.6MB         4.96MB
acme/my-final-image:1.0   09448d066d2a       18.7MB         4.97MB
Hello world
```

Each image's `DISK USAGE` counts every layer it uses, so the two rows overlap: the 18.6 MB of the base is inside the 18.7 MB of the final image. Adding them up counts the shared layers twice.

```console runnable
$ docker image history acme/my-final-image:1.0
IMAGE          CREATED                  CREATED BY                                      SIZE      COMMENT
09448d066d2a   Less than a second ago   CMD ["/bin/sh" "-c" "/app/hello.sh"]            0B        buildkit.dockerfile.v0
<missing>      Less than a second ago   RUN /bin/sh -c chmod +x /app/hello.sh # buil…   12.3kB    buildkit.dockerfile.v0
<missing>      Less than a second ago   COPY . /app # buildkit                          20.5kB    buildkit.dockerfile.v0
<missing>      3 seconds ago            RUN /bin/sh -c apk add --no-cache bash # bui…   4.45MB    buildkit.dockerfile.v0
<missing>      2 weeks ago              CMD ["/bin/sh"]                                 0B        buildkit.dockerfile.v0
<missing>      2 weeks ago              ADD alpine-minirootfs-3.22.6-aarch64.tar.gz …   9.2MB     buildkit.dockerfile.v0
```

The final image's layers, newest first: `chmod` (12.3 kB, because changing a file's mode copies the file into the new layer), `COPY` (20.5 kB), `apk add` (4.45 MB), and Alpine's 9.2 MB. The two `CMD` rows only change the config: `0B`.

```console runnable
$ docker image inspect --format "{{json .RootFS.Layers}}" acme/my-base-image:1.0 | jq; docker image inspect --format "{{json .RootFS.Layers}}" acme/my-final-image:1.0 | jq
[
  "sha256:9fd9b3248f2fb670edfab1393d1d1e8cd828eb9c65de376b2fcc23268a45d500",
  "sha256:378228112a8932b77662fe1273b1d3bdb2ea6071b55ba8447d2240eedc4cfb44"
]
[
  "sha256:9fd9b3248f2fb670edfab1393d1d1e8cd828eb9c65de376b2fcc23268a45d500",
  "sha256:378228112a8932b77662fe1273b1d3bdb2ea6071b55ba8447d2240eedc4cfb44",
  "sha256:97f114512f040a46a357e344c3631b14c4742efad09b8633c20f141194e0b186",
  "sha256:fdf72f659fb142e13955fdde0fc920147343b18ec4aa0b00deea3964e3880e4c"
]
```

- **The base image**: two layers, Alpine's `9fd9b324…` and `bash`'s `37822811…`.
- **The final image**: the same two, then `97f11451…` (`COPY`) and `fdf72f65…` (`chmod`). Same diff IDs, same chain IDs, the same two snapshots on disk.

`docker system df -v` does the sums per image:

```console runnable
$ docker system df -v | sed -n '/^Images space usage/,/^Containers space usage/p' | grep -E 'REPOSITORY|acme|alpine'
REPOSITORY            TAG       IMAGE ID       CREATED         SIZE      SHARED SIZE   UNIQUE SIZE   CONTAINERS
acme/my-final-image   1.0       09448d066d2a   1 second ago    18.7MB    18.62MB       37.87kB       0
acme/my-base-image    1.0       5b8217ea0e35   4 seconds ago   18.6MB    18.62MB       3.605kB       0
nginx                 alpine    df221db836e1   12 days ago     93.9MB    0B            93.85MB       0
alpine                3.22      5291449c3df7   2 weeks ago     13.4MB    13.33MB       88.23kB       0
```

- **`SIZE`**: the same as `DISK USAGE` in `image ls`.
- **`SHARED SIZE`**: 18.62 MB of each `acme` image is used by another image. For `alpine:3.22`, 13.33 MB is shared with both.
- **`UNIQUE SIZE`**: what removing only this image would free: 37.87 kB for the final image's two layers, 3.605 kB for the base image, which has nothing of its own but its manifest and config, 93.85 MB for `nginx:alpine`, which shares nothing.

Five containers from the final image:

```console runnable
$ docker run -dit --name my_container_1 acme/my-final-image:1.0 bash \
  && docker run -dit --name my_container_2 acme/my-final-image:1.0 bash \
  && docker run -dit --name my_container_3 acme/my-final-image:1.0 bash \
  && docker run -dit --name my_container_4 acme/my-final-image:1.0 bash \
  && docker run -dit --name my_container_5 acme/my-final-image:1.0 bash
80bf05beeb746a8c294ea5533c4d42cee214dd43686e1904646bb3bec3f562c8
30d7f1a3aec67f71afc20db3d68a3dc078a07f720e112605d00cb2e32cecb8d2
858a22d93e382a1572041b1cbb4a0d89b644db23257d7bee8462e86ee57c5501
e88e826e2e38cd7c16576b57839ac2551c6a147f66d809e3bce26de2e702d688
5f234f64d3c9b974024d5eb0352422498bbca80f6cde68e8b73b1e864a35a511
```

```console runnable
$ docker ps --size --format "table {{.ID}}\t{{.Image}}\t{{.Names}}\t{{.Size}}"; sudo sh -c 'du -sh /var/lib/docker/containers/*' | sed 's|/var/lib/docker/containers/\(............\).*|\1…|'
CONTAINER ID   IMAGE                     NAMES            SIZE
5f234f64d3c9   acme/my-final-image:1.0   my_container_5   4.1kB (virtual 13.7MB)
e88e826e2e38   acme/my-final-image:1.0   my_container_4   4.1kB (virtual 13.7MB)
858a22d93e38   acme/my-final-image:1.0   my_container_3   4.1kB (virtual 13.7MB)
30d7f1a3aec6   acme/my-final-image:1.0   my_container_2   4.1kB (virtual 13.7MB)
80bf05beeb74   acme/my-final-image:1.0   my_container_1   4.1kB (virtual 13.7MB)
36K	30d7f1a3aec6…
36K	5f234f64d3c9…
36K	80bf05beeb74…
36K	858a22d93e38…
36K	e88e826e2e38…
```

- **`SIZE`**: 4.1 kB, where the docs show `0B`. The containerd store counts disk blocks of 4096 bytes, as *Layers and history* in [[images-and-registries]] showed, and the writable layer's own top directory takes one.
- **`virtual 13.7MB`**: the image's unpacked layers, 9.2 + 4.45 + 0.02 + 0.01 MB, plus the writable layer. It leaves out the 4.97 MB of compressed blobs, which is why the image's `DISK USAGE` is 18.7 MB. The docs' 7.75 MB is their own image's.
- **`36K`** for each container's directory under `/var/lib/docker/containers`, as in the docs: its configuration files and its log. `docker ps -s` leaves this out.

What `docker ps -s` leaves out, in the docs' words: "Disk space used for log files stored by the logging-driver", "Volumes and bind mounts used by the container", "Disk space used for the container's configuration files", "Memory written to disk (if swapping is enabled)" and "Checkpoints". The total for containers from one image: "SUM (`size` of containers) plus one image size (`virtual size` - `size`)" (from the docs).

Now writes. Three containers write a 5-byte file, and the fourth only changes the mode of `/bin/bash`:

```console runnable
$ for i in {1..3}; do docker exec my_container_$i sh -c 'printf hello > /out.txt'; done; docker exec my_container_4 chmod 700 /bin/bash; docker ps --size --format "table {{.Names}}\t{{.Size}}"; docker diff my_container_4
NAMES            SIZE
my_container_5   4.1kB (virtual 13.7MB)
my_container_4   881kB (virtual 14.6MB)
my_container_3   8.19kB (virtual 13.7MB)
my_container_2   8.19kB (virtual 13.7MB)
my_container_1   8.19kB (virtual 13.7MB)
C /bin
C /bin/bash
```

- **`8.19kB`**: two blocks, the top directory and `out.txt`. The docs show `5B`: the classic store counts bytes, as you will see below.
- **`881kB`** for `my_container_4`: it wrote nothing, but `chmod` changed `/bin/bash`'s metadata, and overlay copied the whole file up to change it. "Note that changing the metadata of files, for example, changing file permissions or ownership of a file, can also result in a `copy_up` operation, therefore duplicating the file to the writable layer" (from the docs).
- **`docker diff`**: `C /bin` and `C /bin/bash`. The folder came up with the file.
- **`virtual 14.6MB`**: 13.7 MB plus the copy.

`my_container_5` wrote nothing and is still one block.

## Choosing a snapshotter

`overlayfs` is the default: "Docker Engine uses the `overlayfs` containerd snapshotter by default" (from the docs). `storage-driver` in `daemon.json` picks another. The `native` snapshotter makes each snapshot a full copy of its parent, with no overlay:

```console runnable
$ cat /etc/docker/daemon.json; sudo sandbox-dockerd restart >/dev/null; docker info | sed -n '/Storage Driver/,/Logging Driver/p'
{
  "hosts": [
    "unix:///var/run/docker.sock"
  ],
  "registry-mirrors": [
    "http://mirror:5000"
  ],
  "storage-driver": "native"
}
 Storage Driver: native
  driver-type: io.containerd.snapshotter.v1
 Logging Driver: json-file
```

- **`"storage-driver": "native"`**: not a graph driver's name, so the daemon stays on the containerd store and uses this snapshotter.
- **`driver-type: io.containerd.snapshotter.v1`**: still the containerd store. Only the name changed.

```console runnable
$ docker image ls; sudo du -sh /var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.native
IMAGE            ID             DISK USAGE   CONTENT SIZE   EXTRA
alpine:3.22      5291449c3df7       4.21MB         4.21MB
busybox:latest   fd7dc98638c8       1.92MB         1.92MB
nginx:alpine     df221db836e1       27.1MB         27.1MB
8.0K	/var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.native
```

- **`DISK USAGE` = `CONTENT SIZE`**: the images are still in the content store, which every snapshotter shares, but nothing is unpacked for `native` yet. 8.0 KB on disk.

```console runnable
$ docker run --rm alpine:3.22 true; sudo du -sh /var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.native; for i in 1 2 3; do docker run -d --name nat$i alpine:3.22 sleep 1d >/dev/null; done; sudo du -sh /var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.native
8.8M	/var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.native
61.5M	/var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.native
```

- **8.8M** after one container: the first run unpacked `alpine:3.22`'s layer into a `native` snapshot.
- **61.5M** after three more: each container's `-init` snapshot is a full copy of the image, and its writable snapshot a full copy of `-init`. 8.8 MB for the image, plus 3 × 2 × 8.8 MB, is 61.6 MB, the 61.5M that `du` rounds to.

```console runnable
$ id=$(docker inspect -f '{{.Id}}' nat1); grep $id /proc/mounts | cut -d' ' -f1-4; docker inspect -f '{{.Driver}} {{json .Storage}}' nat1; sudo ctr -n moby snapshots --snapshotter native ls | awk 'NR>1 {print $3}' | sort | uniq -c
/dev/vda1 /var/lib/docker/rootfs/native/bc20fd9b5ca4b63e0ff0bf14c8e250c9031a3931762c9cea51f8eeb661234553 ext4 rw,relatime,discard
native {"RootFS":{"Snapshot":{"Name":"native"}}}
      1
      3 Active
      3 Committed
```

- **`/dev/vda1 … ext4`**: no overlay. The root filesystem is a bind mount of the snapshot's directory, which is why `/proc/mounts` names the disk.
- **`native`** in `.Driver` and `.Storage`.
- **1 + 3 + 3 snapshots**: the image's layer (no parent, so the third column is empty), 3 `Active` writable snapshots, 3 committed `-init` snapshots.

```console runnable
$ docker ps -s --format 'table {{.Names}}\t{{.Size}}'; docker image ls alpine:3.22
NAMES     SIZE
nat3      9.2MB (virtual 27.6MB)
nat2      9.2MB (virtual 27.6MB)
nat1      9.2MB (virtual 27.6MB)
IMAGE         ID             DISK USAGE   CONTENT SIZE   EXTRA
alpine:3.22   5291449c3df7       13.4MB         4.21MB   U
```

- **`9.2MB`**: each container's writable layer is the whole filesystem, so every container looks as if it had written 9.2 MB.
- **`virtual 27.6MB`**: three full copies: the writable snapshot, `-init` and the image's.
- **`13.4MB`** for the image, `U` for in use: 4.21 MB of blobs and 9.2 MB unpacked, as with `overlayfs`.

Back on `overlayfs`, with the `native` snapshots removed, the same three containers:

```console runnable
$ cat /etc/docker/daemon.json; docker info -f '{{.Driver}}'; sudo ctr -n moby snapshots --snapshotter native ls | wc -l; sudo du -sh /var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.native; for i in 1 2 3; do docker run -d --name ov$i alpine:3.22 sleep 1d >/dev/null; done; sudo du -sh /var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.overlayfs; docker rm -f ov1 ov2 ov3 >/dev/null; sudo du -sh /var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.overlayfs
{
  "hosts": ["unix:///var/run/docker.sock"],
  "registry-mirrors": ["http://mirror:5000"]
}
overlayfs
1
48.0K	/var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.native
76.9M	/var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.overlayfs
76.8M	/var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.overlayfs
```

- **`1`**: only the header: no `native` snapshots left. 48 KB of empty directories.
- **76.9M** with three containers, **76.8M** after removing them: three containers cost 0.1 MB, against 52.8 MB with `native`. Overlay's writable layers start empty.

The docs say the same of the classic store's `vfs`: "When using this storage driver, a full copy of the image's data is created for each container" (from the docs). Use `native` and `vfs` for debugging, or where overlay can't run.

Other snapshotters are installed as containerd plugins, such as `stargz` and `nydus`, which pull layers lazily: "containerd supports pluggable snapshotters that provide features like lazy-pulling of images (stargz) or peer-to-peer image distribution (nydus, dragonfly)" (from the docs). The `blockfile`, `erofs` and `native` directories in the first listing belong to snapshotters built into containerd.

## The classic store

A `storage-driver` that names a graph driver switches stores. With `vfs`:

```console runnable
$ jq -c . /etc/docker/daemon.json; sudo sandbox-dockerd restart >/dev/null; docker info | sed -n '/Storage Driver/,/Logging Driver/p'; docker image ls -q | wc -l
{"hosts":["unix:///var/run/docker.sock"],"registry-mirrors":["http://mirror:5000"],"storage-driver":"vfs"}
 Storage Driver: vfs
 Logging Driver: json-file
0
```

- **`Storage Driver: vfs`**, with no `driver-type` line: the classic store.
- **`0`** images: `alpine`, `busybox` and `nginx` are in the containerd store, which this daemon no longer reads.

The classic store's `vfs` is the counterpart of `native`: no overlay, a full copy per layer. After `sudo sandbox-dockerd config-reset`, which puts the original `daemon.json` back and restarts:

```console runnable
$ docker info -f '{{.Driver}}'; docker image ls --format '{{.Repository}}:{{.Tag}}'; sudo ls /var/lib/docker; sudo ls /var/lib/docker/image
overlayfs
nginx:alpine
alpine:3.22
busybox:latest
buildkit
containerd
containers
engine-id
image
network
plugins
policy
rootfs
runtimes
swarm
tmp
vfs
volumes
identity-cache.db
vfs
```

- **`overlayfs`**, with the three images back.
- **`vfs`** in `/var/lib/docker`, and **`image/vfs`**: the classic store's data is still there, and the daemon chose the containerd store anyway. A prior `vfs` directory doesn't count (from the source, `daemon/graphdriver/driver.go`):

```go
// scanPriorDrivers returns an un-ordered scan of directories of prior storage
// drivers. The 'vfs' storage driver is not taken into account, and ignored.
func scanPriorDrivers(root string) map[string]bool {
	driversMap := make(map[string]bool)

	for driver := range drivers {
		p := filepath.Join(root, driver)
		if _, err := os.Stat(p); err == nil && driver != "vfs" {
			if !isEmptyDir(p) {
				driversMap[driver] = true
			}
		}
	}
	return driversMap
}
```

Any other graph driver with data, such as `overlay2`, keeps the daemon on the classic store, as you will see.

`features."containerd-snapshotter": false` is the explicit way back to the classic store, with the first graph driver from the priority list that works:

```console runnable
$ cat /etc/docker/daemon.json; sudo sandbox-dockerd restart >/dev/null; docker info | sed -n '/Storage Driver/,/Logging Driver/p'; docker info -f '{{json .DriverStatus}}'
{
  "hosts": [
    "unix:///var/run/docker.sock"
  ],
  "registry-mirrors": [
    "http://mirror:5000"
  ],
  "features": {
    "containerd-snapshotter": false
  }
}
 Storage Driver: overlay2
  Backing Filesystem: extfs
  Supports d_type: true
  Using metacopy: false
  Native Overlay Diff: true
  userxattr: false
 Logging Driver: json-file
[["Backing Filesystem","extfs"],["Supports d_type","true"],["Using metacopy","false"],["Native Overlay Diff","true"],["userxattr","false"]]
```

- **`Storage Driver: overlay2`**, and five status lines from the driver (from the source, `daemon/graphdriver/overlay2/overlay.go`):

```go
// Status returns current driver information in a two dimensional string array.
// Output contains "Backing Filesystem" used in this implementation.
func (d *Driver) Status() [][2]string {
	return [][2]string{
		{"Backing Filesystem", backingFs},
		{"Supports d_type", strconv.FormatBool(d.supportsDType)},
		{"Using metacopy", strconv.FormatBool(d.usingMetacopy)},
		{"Native Overlay Diff", strconv.FormatBool(!useNaiveDiff(d.home))},
		{"userxattr", strconv.FormatBool(userxattr != "")},
	}
}
```

- **`Backing Filesystem: extfs`**: the filesystem under `/var/lib/docker`. ext4 is reported as `extfs`.
- **`Supports d_type: true`**: the filesystem records each entry's file type in the directory, which overlay needs. "The `overlay2` driver is supported on `xfs` backing filesystems, but only with `d_type=true` enabled" (from the docs), which is `xfs` formatted with `-n ftype=1`.
- **`Using metacopy: false`**: the kernel's `metacopy` feature, which copies only metadata for a `chmod`, is off; a `chmod` copies the whole file.
- **`Native Overlay Diff: true`**: a layer's changes are read from its upper directory as they are, not found by comparing two trees file by file.
- **`userxattr: false`**: the `userxattr` mount option, needed when overlay is mounted without root privileges, as in rootless mode, is not used.

```console runnable
$ docker image ls -q | wc -l; sudo ls /var/lib/docker; sudo ls /var/lib/docker/image/overlay2
0
buildkit
containerd
containers
engine-id
image
network
overlay2
plugins
policy
rootfs
runtimes
swarm
tmp
volumes
distribution
imagedb
layerdb
repositories.json
```

- **`0`** images: the classic store has none of its own.
- **`overlay2`** in `/var/lib/docker`, and **`image/overlay2`** with the store's own databases.

```console runnable
$ docker pull -q alpine:3.22; docker image ls; docker image inspect -f '{{.Id}} {{json .RepoDigests}}' alpine:3.22
docker.io/library/alpine:3.22
IMAGE         ID             DISK USAGE   CONTENT SIZE   EXTRA
alpine:3.22   e09dd31eab4f       8.54MB             0B
sha256:e09dd31eab4f4aeaade69891673134f31880ef51c6ee514b0cea072df06d7547 ["alpine@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8"]
```

- **`CONTENT SIZE 0B`**: no compressed blobs are kept. The layer is unpacked into the graph driver, and the download is discarded.
- **`8.54MB`**: the layer's bytes, where the containerd store showed 9.2 MB in 4096-byte blocks.
- **`ID e09dd31eab4f`**: the classic store's image ID is the config's digest, where the containerd store uses the index's, `5291449c…`. The index digest survives only as the repo digest.

Image mounts work here too, read-only:

```console runnable
$ docker run --rm --mount type=image,source=alpine:3.22,target=/x alpine:3.22 sh -c 'cat /x/etc/alpine-release; grep " /x " /proc/self/mountinfo | cut -d" " -f5,6,9; touch /x/t'; echo "exit $?"
3.22.6
/x ro,relatime overlay
touch: /x/t: Read-only file system
exit 1
```

- **`3.22.6`**: the image's `/etc/alpine-release`, under `/x`.
- **`ro,relatime overlay`**: an overlay of the image's layers, mounted read-only.
- **`exit 1`**: `touch` fails with `Read-only file system`. *Image mounts*, later in this module, covers them.

### overlay2 on disk

```console runnable
$ sudo sh -c 'cd /var/lib/docker/overlay2; ls -l; ls -l l'
total 8
drwx--x---    3 root     root          4096 Oct  5 14:42 c13d538abed39694e4f8f0e8837795976e5982d7ea8ca7847bdf03eb081dcdb4
drwx------    2 root     root          4096 Oct  5 14:42 l
total 4
lrwxrwxrwx    1 root     root            72 Oct  5 14:42 H43KBLA24TLIEZ3NYM5FRY4AVJ -> ../c13d538abed39694e4f8f0e8837795976e5982d7ea8ca7847bdf03eb081dcdb4/diff
```

- **`c13d538a…`**: one directory per layer, named with a random ID, not a digest. `alpine` has one layer.
- **`l`**: short symbolic links, one per layer, to its `diff` directory.

```console runnable
$ sudo sh -c 'cd /var/lib/docker/overlay2; d=$(ls | grep -v "^l$"); ls $d; cat $d/link; echo; ls $d/diff'; docker image inspect -f '{{json .GraphDriver}}' alpine:3.22 | jq
committed
diff
link
H43KBLA24TLIEZ3NYM5FRY4AVJ
bin
dev
etc
home
lib
media
mnt
opt
proc
root
run
sbin
srv
sys
tmp
usr
var
{
  "Data": {
    "MergedDir": "/var/lib/docker/overlay2/c13d538abed39694e4f8f0e8837795976e5982d7ea8ca7847bdf03eb081dcdb4/merged",
    "UpperDir": "/var/lib/docker/overlay2/c13d538abed39694e4f8f0e8837795976e5982d7ea8ca7847bdf03eb081dcdb4/diff",
    "WorkDir": "/var/lib/docker/overlay2/c13d538abed39694e4f8f0e8837795976e5982d7ea8ca7847bdf03eb081dcdb4/work"
  },
  "Name": "overlay2"
}
```

- **`committed`**: an empty file that marks a layer as read-only.
- **`diff`**: the layer's files: Alpine's root filesystem.
- **`link`**: `H43KBLA2…`, the name of its link in `l`.
- **`.GraphDriver`** of the image: `MergedDir`, `UpperDir` and `WorkDir` of this one directory, and the driver's name.

Why the links exist (from the source, `overlay.go`):

```go
// The "link" file for each layer contains a unique string for the layer.
// Under the "l" directory at the root there will be a symbolic link
// with that unique string pointing the "diff" directory for the layer.
// The symbolic links are used to reference lower layers in the "lower"
// file and on mount. The links are used to shorten the total length
// of a layer reference without requiring changes to the layer identifier
// or root directory. Mounts are always done relative to root and
// referencing the symbolic links in order to ensure the number of
// lower directories can fit in a single page for making the mount
// syscall. A hard upper limit of 128 lower layers is enforced to ensure
// that mounts do not fail due to length.

const (
	driverName    = "overlay2"
	linkDir       = "l"
	diffDirName   = "diff"
	workDirName   = "work"
	mergedDirName = "merged"
	lowerFile     = "lower"
	maxDepth      = 128

	// idLength represents the number of random characters
	// which can be used to create the unique link identifier
	// for every layer. If this value is too long then the
	// page size limit for the mount command may be exceeded.
	// The idLength should be selected such that following equation
	// is true (512 is a buffer for label metadata).
	// ((idLength + len(linkDir) + 1) * maxDepth) <= (pageSize - 512)
	idLength = 26
)
```

A mount's options must fit in one page of memory, 4096 bytes. Each layer is named in the mount options by `l/` and 26 characters, not by its 64-character directory, so 128 layers fit, and 128 is the limit. "The `overlay2` driver natively supports up to 128 lower OverlayFS layers" (from the docs).

```console runnable
$ sudo sh -c 'cd /var/lib/docker/image/overlay2; ls; ls imagedb/content/sha256 layerdb/sha256; cat repositories.json | jq; ls layerdb/sha256/*; cat layerdb/sha256/*/cache-id; echo'
distribution
imagedb
layerdb
repositories.json
imagedb/content/sha256:
e09dd31eab4f4aeaade69891673134f31880ef51c6ee514b0cea072df06d7547

layerdb/sha256:
9fd9b3248f2fb670edfab1393d1d1e8cd828eb9c65de376b2fcc23268a45d500
{
  "Repositories": {
    "alpine": {
      "alpine:3.22": "sha256:e09dd31eab4f4aeaade69891673134f31880ef51c6ee514b0cea072df06d7547",
      "alpine@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8": "sha256:e09dd31eab4f4aeaade69891673134f31880ef51c6ee514b0cea072df06d7547"
    }
  }
}
cache-id
diff
size
tar-split.json.gz
c13d538abed39694e4f8f0e8837795976e5982d7ea8ca7847bdf03eb081dcdb4
```

The classic store's own records, in `/var/lib/docker/image/overlay2`:

- **`imagedb/content/sha256/e09dd31e…`**: the image config, named by its digest, the image ID.
- **`layerdb/sha256/9fd9b324…`**: the layer, by chain ID, the same `9fd9…` as in the containerd store, because the spec defines it.
- **`repositories.json`**: names and digests to image IDs: `alpine:3.22` and the repo digest, both to `e09dd31e…`.
- **`cache-id`**: the link from the chain ID to the directory under `overlay2`, `c13d538a…`.
- **`diff`**, **`size`** and **`tar-split.json.gz`**: the diff ID, the size, and what is needed to rebuild the exact tar stream for a push.
- **`distribution`**: which registry digests each layer came from, so a push can skip blobs the registry has.

A container, `cl`, from that image:

```console runnable
$ id=$(docker inspect -f '{{.GraphDriver.Data.UpperDir}}' cl | cut -d/ -f6); sudo sh -c "cd /var/lib/docker/overlay2; ls; ls $id; cat $id/lower; echo; ls $id-init; find $id-init/diff" | sed "s|$id|<id>|"
41c9a92270d12cb8dde713960c992aa6de8178e8dfaef0646752a9222bbbb082
41c9a92270d12cb8dde713960c992aa6de8178e8dfaef0646752a9222bbbb082-init
c13d538abed39694e4f8f0e8837795976e5982d7ea8ca7847bdf03eb081dcdb4
l
diff
link
lower
merged
work
l/IRU2VORKGLPYCRDPPQ77GKEJAF:l/H43KBLA24TLIEZ3NYM5FRY4AVJ
committed
diff
link
lower
work
<id>-init/diff
<id>-init/diff/etc
<id>-init/diff/etc/resolv.conf
<id>-init/diff/etc/hosts
<id>-init/diff/etc/mtab
<id>-init/diff/etc/hostname
<id>-init/diff/dev
<id>-init/diff/dev/pts
<id>-init/diff/dev/console
<id>-init/diff/dev/shm
<id>-init/diff/.dockerenv
```

- **`41c9a922…`** and **`41c9a922…-init`**: the container's two layers, beside the image's `c13d538a…`.
- **`lower`** in the container's directory: `l/IRU2VORK…:l/H43KBLA2…`, its lower layers by link: `-init`, then the image, whose link is `H43KBLA2…`.
- **`merged`**: where the root filesystem is mounted, while the container runs.
- **The `-init` layer**: `/etc/resolv.conf`, `hosts`, `mtab`, `hostname`, `/dev/pts`, `/dev/console`, `/dev/shm` and `/.dockerenv`: placeholders that the daemon mounts over, so they exist in every container.

```console runnable
$ docker inspect -f '{{.Driver}} {{json .Storage}}' cl; docker inspect -f '{{json .GraphDriver.Data}}' cl | jq -r 'to_entries[] | "\(.key)=\(.value)"'
overlay2 null
ID=6078fd2ad6647d88a85d7eacf55c3cff84a215441103c041264ab7e34cf29487
LowerDir=/var/lib/docker/overlay2/41c9a92270d12cb8dde713960c992aa6de8178e8dfaef0646752a9222bbbb082-init/diff:/var/lib/docker/overlay2/c13d538abed39694e4f8f0e8837795976e5982d7ea8ca7847bdf03eb081dcdb4/diff
MergedDir=/var/lib/docker/overlay2/41c9a92270d12cb8dde713960c992aa6de8178e8dfaef0646752a9222bbbb082/merged
UpperDir=/var/lib/docker/overlay2/41c9a92270d12cb8dde713960c992aa6de8178e8dfaef0646752a9222bbbb082/diff
WorkDir=/var/lib/docker/overlay2/41c9a92270d12cb8dde713960c992aa6de8178e8dfaef0646752a9222bbbb082/work
```

- **`overlay2 null`**: `.Storage` is `null` in the classic store; `.GraphDriver` is filled.
- **`LowerDir`**: the `-init` layer's `diff`, then the image's. Their full paths, where the mount uses links.
- **`UpperDir`**, **`WorkDir`**, **`MergedDir`**: the container's layer.
- **`ID`**: `6078fd2a…`, the name the layer store keeps the container's layer under, which is the container's ID; `m["ID"] = ml.name` (from the source, `daemon/internal/layer/mounted_layer.go`). The directory, `41c9a922…`, has a random ID of its own.

```console runnable
$ grep ' /var/lib/docker/overlay2' /proc/mounts | cut -d' ' -f2,4 | tr , '\n' | grep -E '^/|lowerdir|upperdir|workdir'
/var/lib/docker/overlay2/41c9a92270d12cb8dde713960c992aa6de8178e8dfaef0646752a9222bbbb082/merged rw
lowerdir=/var/lib/docker/overlay2/l/IRU2VORKGLPYCRDPPQ77GKEJAF:/var/lib/docker/overlay2/l/H43KBLA24TLIEZ3NYM5FRY4AVJ
upperdir=/var/lib/docker/overlay2/41c9a92270d12cb8dde713960c992aa6de8178e8dfaef0646752a9222bbbb082/diff
workdir=/var/lib/docker/overlay2/41c9a92270d12cb8dde713960c992aa6de8178e8dfaef0646752a9222bbbb082/work
```

The mount: **`lowerdir`** by `l/` links, `-init` first, **`upperdir`** and **`workdir`** in full.

```console runnable
$ docker exec cl sh -c 'echo hi > /root/new; rm /etc/motd'; id=$(docker inspect -f '{{.GraphDriver.Data.UpperDir}}' cl); ls -lR $id | sed "s|$id|<upper>|"; docker ps -s --format '{{.Names}} {{.Size}}'
<upper>:
total 8
drwxr-xr-x    2 root     root          4096 Oct  5 14:42 etc
drwx------    2 root     root          4096 Oct  5 14:42 root

<upper>/etc:
total 0
c---------    2 root     root        0,   0 Oct  5 14:42 motd

<upper>/root:
total 4
-rw-rw-rw-    1 root     root             3 Oct  5 14:42 new
cl 3B (virtual 8.54MB)
```

- **`motd`**: a whiteout, as in the containerd store: the kernel makes them.
- **`new`**: 3 bytes.
- **`3B`**: the classic store counts bytes: `hi` and a newline. The containerd store showed 8.19 kB for 5 bytes.

### A prior driver keeps the classic store

Removing `features` from `daemon.json` does not bring the containerd store back:

```console runnable
$ cat /etc/docker/daemon.json; docker info -f '{{.Driver}}'; docker image ls; sudo sandbox-dockerd logs 80 | grep -E 'prior storage|msg="Docker daemon"' | tail -2 | sed 's/^time="[^"]*" //'
{
  "hosts": ["unix:///var/run/docker.sock"],
  "registry-mirrors": ["http://mirror:5000"]
}
overlay2
IMAGE         ID             DISK USAGE   CONTENT SIZE   EXTRA
alpine:3.22   e09dd31eab4f       8.54MB             0B
level=info msg="[graphdriver] using prior storage driver: overlay2"
level=info msg="Docker daemon" commit=464cd50 containerd-snapshotter=false storage-driver=overlay2 version=29.8.1
```

- **`overlay2`**, and the classic store's `alpine`: `/var/lib/docker/overlay2` has data, so the daemon chose the prior driver.
- **`[graphdriver] using prior storage driver: overlay2`**: the log line that says so.
- **`containerd-snapshotter=false`** in the start line.

"Switching storage backends temporarily hides images and containers created with the other backend. Your data remains on disk. To access the old images again, switch back to your previous storage configuration" (from the docs).

```quiz
id: store-switch
question: "You switch a daemon to the containerd image store and restart it. `docker image ls` is empty, though the host had forty images. What happened?"
options:
  - text: "The images are in the classic store, which the daemon no longer reads; pull them again, or save and load them"
    correct: true
  - text: "The switch deleted them"
    why: "The classic store's data stays in /var/lib/docker until you remove it."
  - text: "The containerd store needs a docker image migrate"
    why: "There is no such command. The experimental containerd-migration feature copies images only at start, with no containers, under a size threshold, into an empty containerd store."
  - text: "The images are there but hidden until the next pull"
    why: "The daemon reads one store; the other's images do not appear."
explain: "Switching back shows them again."
```

```quiz
id: prior-driver
question: "A host upgraded to Engine 29 has images in `/var/lib/docker/overlay2`. Its `daemon.json` has no `features` and no `storage-driver`. Which store does the daemon use?"
options:
  - text: "The classic store with overlay2, because a prior graph driver has data"
    correct: true
  - text: "The containerd store, the default since 29.0"
    why: "The default applies only when no graph driver directory, other than vfs, has data."
  - text: "Whichever was used last, recorded in a state file"
    why: "The daemon decides at every start, from the configuration and the directories."
  - text: "It refuses to start until a store is chosen"
    why: "It starts, and logs \"using prior storage driver: overlay2\"."
explain: "Set features.containerd-snapshotter to true to use the containerd store anyway; the overlay2 data stays, hidden."
```

## Migrating

`features."containerd-migration": true` asks the daemon to switch on its own (from the source, `daemon/daemon.go`):

```go
	migrationThreshold := int64(-1)
	if config.Features["containerd-migration"] {
		migrationThreshold = 0
		if ts := os.Getenv("DOCKER_MIGRATE_SNAPSHOTTER_THRESHOLD"); ts != "" {
			v, err := units.FromHumanSize(ts)
			if err != nil {
				return nil, fmt.Errorf("invalid migration threshold value (DOCKER_MIGRATE_SNAPSHOTTER_THRESHOLD=%s): %w", ts, err)
			}
			if v < 0 {
				return nil, fmt.Errorf("invalid migration threshold value (DOCKER_MIGRATE_SNAPSHOTTER_THRESHOLD=%s): value must not be negative", ts)
			}
			migrationThreshold = v
		}
		if migrationThreshold > 0 {
			log.G(ctx).WithField("max_size", migrationThreshold).Info("(Experimental) Migration to containerd is enabled, driver will be switched to snapshotter after migration is complete")
		} else {
			log.G(ctx).Info("Migration to containerd is enabled, driver will be switched to snapshotter if there are no images or containers")
		}
	}
```

- **`migrationThreshold = 0`**: with the feature alone, the threshold is 0 bytes.
- **`DOCKER_MIGRATE_SNAPSHOTTER_THRESHOLD`**: an environment variable of the daemon's process, read by `units.FromHumanSize`, so `200M` is 200,000,000 bytes.

At start, with no containers in the graph driver, the daemon adds up its image layers:

```go
		// If no containers are present, check whether can migrate image service
		if drv := layerStore.DriverName(); len(containers[drv]) == 0 && migrationThreshold >= 0 {
			switch drv {
			case "overlay2":
				driverName = "overlayfs"
			case "windowsfilter":
				driverName = "windows"
			case "vfs":
				driverName = "native"
			default:
				migrationThreshold = -1
				log.G(ctx).Infof("Not migrating to containerd snapshotter, no migration defined for graph driver %q", drv)
			}

			var totalSize int64
			ic := imgSvcConfig.ImageStore.Len()
			if migrationThreshold >= 0 && ic > 0 {
				for _, img := range imgSvcConfig.ImageStore.Map() {
					if layerID := img.RootFS.ChainID(); layerID != "" {
						l, err := imgSvcConfig.LayerStore.Get(layerID)
						if err != nil {
							if errors.Is(err, layer.ErrLayerDoesNotExist) {
								continue
							}
							return nil, err
						}

						// Just look at layer size for considering maximum size
						totalSize += l.Size()
						layer.ReleaseAndLog(imgSvcConfig.LayerStore, l)
					}
				}
			}

			if totalSize <= migrationThreshold {
				log.G(ctx).WithField("total", totalSize).Infof("Enabling containerd snapshotter because migration set with no containers and %d images in graph driver", ic)
				migrationConfig = migration.Config{
					ImageCount:       ic,
					LayerStore:       imgSvcConfig.LayerStore,
					DockerImageStore: imgSvcConfig.ImageStore,
					ReferenceStore:   imgSvcConfig.ReferenceStore,
				}
			} else if migrationThreshold >= 0 {
				log.G(ctx).WithField("total", totalSize).Warnf("Not migrating to containerd snapshotter because still have %d images in graph driver", ic)
				d.imageService = images.NewImageService(ctx, imgSvcConfig)
			} else {
				d.imageService = images.NewImageService(ctx, imgSvcConfig)
			}
		} else {
			log.G(ctx).Debugf("Not attempting migration with %d containers and %d image threshold", len(containers[drv]), migrationThreshold)
			d.imageService = images.NewImageService(ctx, imgSvcConfig)
		}
```

- **The driver map**: `overlay2` to `overlayfs`, `vfs` to `native`, `windowsfilter` to `windows`. Any other driver is not migrated.
- **`totalSize`**: the layer sizes of all images.
- **`totalSize <= migrationThreshold`**: switch to the containerd store and migrate. Otherwise stay, with a warning.

With the feature and no threshold:

```console runnable
$ jq -c .features /etc/docker/daemon.json; sudo sandbox-dockerd restart >/dev/null; docker info -f '{{.Driver}}'; sudo sandbox-dockerd logs 80 | grep -iE 'migrat' | tail -3 | sed 's/^time="[^"]*" //'
{"containerd-migration":true}
overlay2
level=info msg="Migration to containerd is enabled, driver will be switched to snapshotter if there are no images or containers"
level=warning msg="Not migrating to containerd snapshotter because still have 1 images in graph driver" total=8539880
```

- **`overlay2`**: not switched.
- **`if there are no images or containers`**: with a threshold of 0, only an empty classic store switches.
- **`still have 1 images in graph driver`**, **`total=8539880`**: 8.54 MB of layers is over 0.

Then the daemon is started by hand, with `DOCKER_MIGRATE_SNAPSHOTTER_THRESHOLD=200M` in its environment, while the supervised one is stopped:

```console runnable
$ docker info -f '{{.Driver}}'; grep -E 'igrat|Enabling containerd|Starting daemon with|msg="Docker daemon' /home/learner/lab/f3/man.log | grep -v 'config migrate' | sed 's/^time="[^"]*" //'; docker image ls --format '{{.Repository}}:{{.Tag}}'
overlayfs
level=info msg="(Experimental) Migration to containerd is enabled, driver will be switched to snapshotter after migration is complete" max_size=200000000
level=info msg="Enabling containerd snapshotter because migration set with no containers and 1 images in graph driver" total=8539880
level=info msg="Starting daemon with containerd snapshotter integration enabled"
level=warning msg="Images not migrated because images already exist in containerd \"overlay2\"" image_count=1
level=info msg="Docker daemon" commit=464cd50 containerd-snapshotter=true storage-driver=overlayfs version=29.8.1
nginx:alpine
alpine:3.22
busybox:latest
```

- **`overlayfs`**: switched.
- **`max_size=200000000`**: the threshold, in bytes.
- **`Enabling containerd snapshotter because migration set with no containers and 1 images`**: 8.54 MB is under 200 MB.
- **`Images not migrated because images already exist in containerd`**: the containerd store still had `alpine`, `busybox` and `nginx` from before. Images are copied only into an empty containerd store (from the source, `daemon/daemon.go`):

```go
		if migrationConfig.ImageCount > 0 {
			if d.imageService.CountImages(ctx) > 0 {
				log.G(ctx).WithField("image_count", migrationConfig.ImageCount).Warnf("Images not migrated because images already exist in containerd %q", migrationConfig.LayerStore.DriverName())
			} else {
				migrationConfig.Leases = d.containerdClient.LeasesService()
				migrationConfig.Content = d.containerdClient.ContentStore()
				migrationConfig.ImageStore = d.containerdClient.ImageService()
				m := migration.NewLayerMigrator(migrationConfig)
				err := m.MigrateTocontainerd(ctx, driverName, d.containerdClient.SnapshotService(driverName))
				if err != nil {
					log.G(ctx).WithError(err).Errorf("Failed to migrate images to containerd, images in graph driver %q are no longer visible", migrationConfig.LayerStore.DriverName())
				} else {
					log.G(ctx).WithField("image_count", migrationConfig.ImageCount).Infof("Successfully migrated images from %q to containerd", migrationConfig.LayerStore.DriverName())
				}
			}
		}
```

So the containerd store's images are removed, and the daemon started by hand again:

```console runnable
$ docker image rm alpine:3.22 busybox:latest nginx:alpine >/dev/null; docker image ls -q | wc -l
0
```

```console runnable
$ docker info -f '{{.Driver}}'; grep -E 'igrat|Enabling containerd|Starting daemon with|msg="Docker daemon' /home/learner/lab/f3/man.log | grep -v 'config migrate' | sed 's/^time="[^"]*" //'
overlayfs
level=info msg="(Experimental) Migration to containerd is enabled, driver will be switched to snapshotter after migration is complete" max_size=200000000
level=info msg="Enabling containerd snapshotter because migration set with no containers and 1 images in graph driver" total=8539880
level=info msg="Starting daemon with containerd snapshotter integration enabled"
level=info msg="Migrated image docker.io/library/alpine:3.22 to sha256:80aa8e31f47d08c0ed86a21cf3dfad3d8b7f0c4dec073227f05d17fc91be824d"
level=info msg="Migrated image docker.io/library/alpine@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 to sha256:80aa8e31f47d08c0ed86a21cf3dfad3d8b7f0c4dec073227f05d17fc91be824d"
level=info msg="Successfully migrated images from \"overlay2\" to containerd" image_count=1
level=info msg="Docker daemon" commit=464cd50 containerd-snapshotter=true storage-driver=overlayfs version=29.8.1
```

- **`Migrated image docker.io/library/alpine:3.22 to sha256:80aa8e31…`**, and the repo digest to the same image.
- **`Successfully migrated images from "overlay2" to containerd`**, **`image_count=1`**.

```console runnable
$ docker image ls; docker image inspect -f '{{.Id}} {{json .RepoDigests}} {{json .Descriptor}}' alpine:3.22; docker run --rm alpine:3.22 cat /etc/alpine-release
IMAGE                                                                            ID             DISK USAGE   CONTENT SIZE   EXTRA
alpine:3.22                                                                      80aa8e31f47d       13.4MB         4.18MB
alpine@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8   80aa8e31f47d       13.4MB         4.18MB
sha256:80aa8e31f47d08c0ed86a21cf3dfad3d8b7f0c4dec073227f05d17fc91be824d ["alpine@sha256:80aa8e31f47d08c0ed86a21cf3dfad3d8b7f0c4dec073227f05d17fc91be824d","alpine@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8"] {"digest":"sha256:80aa8e31f47d08c0ed86a21cf3dfad3d8b7f0c4dec073227f05d17fc91be824d","mediaType":"application/vnd.oci.image.manifest.v1+json","size":505}
3.22.6
```

- **`80aa8e31f47d`**: a new ID. The migration writes a new manifest for the layers, and the containerd store names images by manifest or index digest.
- **Two rows**: `alpine:3.22`, and `alpine@sha256:5291…`, the old repo digest, kept as a name for the same image.
- **`RepoDigests`**: the new digest, and the old one, from the second name. The index it named was never in the classic store, which "does not preserve OCI image indexes" (from the spec, the Engine API).
- **`4.18MB`** content: the migration compressed the layer again from the unpacked files, where the registry's blobs came to 4.21 MB.
- **`3.22.6`**: the image runs.

The migration is not a switch that stays. Started again by its supervisor, without the threshold in its environment:

```console runnable
$ jq -c .features /etc/docker/daemon.json; docker info -f '{{.Driver}}'; sudo sandbox-dockerd logs 80 | grep -iE 'migrat' | tail -2 | sed 's/^time="[^"]*" //'; docker image ls --format '{{.Repository}}:{{.Tag}} {{.ID}}'
{"containerd-migration":true}
overlay2
level=info msg="Migration to containerd is enabled, driver will be switched to snapshotter if there are no images or containers"
level=warning msg="Not migrating to containerd snapshotter because still have 1 images in graph driver" total=8539880
alpine:3.22 e09dd31eab4f
```

- **`overlay2`**, and the classic store's `e09dd31eab4f`: the migration copied the image and left `/var/lib/docker/overlay2` as it was, so the prior driver wins again.

To stay on the containerd store, say so:

```console runnable
$ jq -c .features /etc/docker/daemon.json; sudo sandbox-dockerd restart >/dev/null; docker info -f '{{.Driver}}'; sudo sandbox-dockerd logs 80 | grep -E 'is now the default|prior storage' | tail -2 | sed 's/^time="[^"]*" //'; docker image ls --format '{{.Repository}}:{{.Tag}} {{.ID}}'
{"containerd-snapshotter":true}
overlayfs
level=warning msg="\"containerd-snapshotter\" is now the default and no longer needed to be set"
alpine:3.22 80aa8e31f47d
```

- **`overlayfs`**, and the migrated `80aa8e31f47d`.
- **`"containerd-snapshotter" is now the default and no longer needed to be set`**: the warning is printed before the daemon looks for a prior driver, and here the setting is what keeps the daemon on the containerd store. Remove it only after removing the classic store's data.

```console runnable
$ cat /etc/docker/daemon.json; docker info -f '{{.Driver}}'; sudo du -sh /var/lib/docker/overlay2 /var/lib/docker/image/overlay2
{
  "hosts": ["unix:///var/run/docker.sock"],
  "registry-mirrors": ["http://mirror:5000"]
}
overlay2
8.8M	/var/lib/docker/overlay2
116.0K	/var/lib/docker/image/overlay2
```

Without the setting, `overlay2` again: 8.8 MB of layers and 116 KB of records keep it. The node is cleaned up by stopping the daemon, removing `/var/lib/docker/overlay2` and `/var/lib/docker/image/overlay2`, and starting it:

```console runnable
$ docker info -f '{{.Driver}}'; docker image ls --format '{{.Repository}}:{{.Tag}}'; sudo ls /var/lib/docker; sudo ls /var/lib/docker/image
overlayfs
alpine:3.22
buildkit
containerd
containers
engine-id
image
network
plugins
policy
rootfs
runtimes
swarm
tmp
volumes
identity-cache.db
```

- **`overlayfs`**, and `alpine:3.22`, the migrated one. The other images are pulled again.
- **`image`** holds only `identity-cache.db`.

The way the docs recommend is to start fresh: "To use your existing images with the containerd image store, push them to a registry first, or use `docker save` to export them" (from the docs), then set `containerd-snapshotter` to `true`, restart, and pull or load them. "**This feature is experimental**" (from the docs), of the migration.

## What copy-up costs

Overlay copies whole files. An image with a 50 MB file and a small one, and two containers from it, `touchy` and `reader`:

```console runnable
$ cat Dockerfile; docker image ls bigfile
FROM alpine:3.22
RUN mkdir /data && head -c 50000000 /dev/urandom > /data/big.bin && echo small > /data/small.txt
IMAGE            ID             DISK USAGE   CONTENT SIZE   EXTRA
bigfile:latest   7ccda53dba99        113MB         54.1MB
```

- **`113MB`** disk usage: 54.1 MB of compressed blobs (random bytes don't compress) and the unpacked layers.

`touchy` appends a newline to the big file, twice:

```console runnable
$ docker exec touchy sh -c 'time sh -c "echo >> /data/big.bin"; time sh -c "echo >> /data/big.bin"'
real	0m 0.05s
user	0m 0.00s
sys	0m 0.02s
real	0m 0.00s
user	0m 0.00s
sys	0m 0.00s
```

- **`0m 0.05s`** for the first append: the kernel copied 50 MB into the writable layer before writing one byte.
- **`0m 0.00s`** for the second: the file is already in the upper directory. "Once the file has been copied up, all subsequent writes to that file occur in the upper layer, without the need for further copy-up operations" (from the docs).

`reader` reads the whole big file and appends to the small one:

```console runnable
$ docker exec reader sh -c 'md5sum /data/big.bin >/dev/null; echo more >> /data/small.txt'; docker ps -s --format 'table {{.Names}}\t{{.Size}}'
NAMES     SIZE
reader    16.4kB (virtual 59.3MB)
touchy    50MB (virtual 109MB)
```

- **`touchy 50MB`**: one byte written, 50 MB used.
- **`reader 16.4kB`**: reading copied nothing. Four blocks: the top directory, `small.txt`, and two for `/data`. A directory that is copied up gets overlay's extended attributes, `trusted.overlay.origin` and `trusted.overlay.impure`, and on this node's ext4 they don't fit in the inode and take a block of their own.

```console runnable
$ docker diff touchy; docker diff reader
C /data
C /data/big.bin
C /data
C /data/small.txt
```

`docker diff` can't tell the two apart: `C /data/big.bin` and `C /data/small.txt` look the same, and one cost 50 MB.

```console runnable
$ up=$(grep $(docker inspect -f '{{.Id}}' touchy) /proc/mounts | cut -d' ' -f4 | tr , '\n' | sed -n 's/^upperdir=//p'); sudo ls -l $up/data
total 48832
-rw-r--r-- 1 root root 50000002 Oct 13 09:16 big.bin
```

The upper directory of `touchy`: `big.bin`, 50,000,002 bytes, the whole file and two newlines.

The same image, with a volume on `/data`:

```console runnable
$ docker run -d --name vol -v bigdata:/data bigfile sleep 1d >/dev/null; docker exec vol sh -c 'time sh -c "echo >> /data/big.bin"'; docker ps -s --format 'table {{.Names}}\t{{.Size}}' -f name=vol; docker system df -v | grep -E 'VOLUME NAME|bigdata'
real	0m 0.00s
user	0m 0.00s
sys	0m 0.00s
NAMES     SIZE
vol       4.1kB (virtual 59.2MB)
VOLUME NAME   LINKS     SIZE
bigdata       1         50MB
```

- **`-v bigdata:/data`**: an empty named volume, filled from the image's `/data` when the container is created, as *Named volumes* showed.
- **`0m 0.00s`**: the append happens in place, in the volume.
- **`vol 4.1kB`**: the writable layer is untouched.
- **`bigdata 1 50MB`**: the data is in the volume, where `docker volume` commands can see it, back it up and keep it after the container is gone.

"Volumes provide the best and most predictable performance for write-heavy workloads. This is because they bypass the storage driver and don't incur any of the potential overheads introduced by thin provisioning and copy-on-write" (from the docs).

```command
id: ps-size
question: List the running containers with the size of each one's writable layer.
accept:
  - docker ps -s
  - docker ps --size
  - docker container ls -s
  - docker container ls --size
pattern: '^docker (ps|container ls|container ps) (-s|--size)$'
placeholder: docker ps …
```

```quiz
id: copy-up
question: "A container appends one line to a 2 GB file that came with its image. What happens in the writable layer?"
options:
  - text: "The whole 2 GB file is copied into it first, then the line is appended"
    correct: true
  - text: "Only the new line is stored"
    why: "Overlay copies whole files, not blocks, on the first write."
  - text: "Nothing: the image's layer is changed"
    why: "Image layers are read-only and shared by every container."
  - text: "The write fails, because image files are read-only"
    why: "The copy-up makes the file writable in the container."
explain: "Put the file on a volume, and the write happens in place."
```

```quiz
id: chmod-copy
question: "A container runs `chmod 700 /bin/bash` and writes nothing else. What does `docker ps -s` show for it?"
options:
  - text: "About the size of bash: the mode change copied the whole file up"
    correct: true
  - text: "0B: a mode change writes no data"
    why: "Overlay keeps the image's file read-only; to change its metadata, it copies the file up first, unless metacopy is on, and Docker doesn't use it."
  - text: "A few bytes for the new mode"
    why: "Overlay has no record of a mode change alone."
  - text: "The size of /bin"
    why: "Only bash and its folder come up, not the folder's other files."
explain: "docker diff shows C /bin and C /bin/bash, and the size grows by the file's size."
```

## Overlay's other limits

- **Page cache**: "OverlayFS supports page cache sharing. Multiple containers accessing the same file share a single page cache entry for that file" (from the docs). Until the file is copied up: then each container has its own copy, on disk and in memory.
- **`open(2)`**: "Suppose that your application calls `fd1=open("foo", O_RDONLY)` and then `fd2=open("foo", O_RDWR)`. … The `fd1` continues to reference the file in the image (`lowerdir`) and the `fd2` references the file in the container (`upperdir`)" (from the docs). The fix the docs give is to `touch` the files first, so the copy-up happens before anything opens them.
- **`rename(2)`**: "OverlayFS does not fully support the `rename(2)` system call. Your application needs to detect its failure and fall back to a "copy and unlink" strategy" (from the docs). Renaming a directory that came from the image fails with `EXDEV`.
- **128 layers**, from the link names above.

*The writable layer*, earlier in this module, runs the `open(2)` and `rename(2)` cases with real output.

Which classic driver for which host, from the docs:

- `overlay2` by default on Ubuntu, Debian, CentOS, Fedora, SLES 15 and RHEL, with `vfs` as the alternative everywhere and `zfs` on Ubuntu, CentOS and Fedora.
- Backing filesystems: `overlay2` on "`xfs` with ftype=1, `ext4`, `btrfs`, (and more)", `fuse-overlayfs` and `vfs` on any, `btrfs` and `zfs` on their own.
- "Modifying the storage driver by editing the daemon configuration file isn't supported on Docker Desktop" (from the docs). Desktop uses the containerd image store by default from version 4.34 on clean installs.
- "Block-level storage drivers such as `btrfs`, and `zfs` perform better for write-heavy workloads (though not as well as Docker volumes)", and "`btrfs` and `zfs` require a lot of memory" (from the docs).
## Practice

```task
id: classic-store
title: The classic store
goal: |
  Switch node1's daemon to the classic store and restart it with `sudo sandbox-dockerd restart`. Then run **classic** from `alpine:3.22`, detached, with `sleep 1d`, and write the path of its writable layer, its upper directory, to `~/lab/m06/drivers/upper.txt`.
hints:
  - "`\"features\": {\"containerd-snapshotter\": false}` in `/etc/docker/daemon.json`."
  - "`docker inspect -f '{{.GraphDriver.Data.UpperDir}}' classic`"
setup: |
  mkdir -p /home/learner/lab/m06/drivers && rm -f /home/learner/lab/m06/drivers/upper.txt
checks:
  - name: The daemon uses overlay2
    run: docker info -f '{{.Driver}}'
    expect: overlay2
  - name: classic runs alpine:3.22
    run: docker inspect -f '{{.State.Running}} {{.Config.Image}}' classic
    expect: true alpine:3.22
  - name: upper.txt names classic's upper directory
    run: test "$(cat /home/learner/lab/m06/drivers/upper.txt)" = "$(docker inspect -f '{{.GraphDriver.Data.UpperDir}}' classic)" && test -d "$(cat /home/learner/lab/m06/drivers/upper.txt)" && echo match
    expect: match
solution: |
  jq '. + {"features": {"containerd-snapshotter": false}}' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json
  sudo sandbox-dockerd restart
  docker run -d --name classic alpine:3.22 sleep 1d
  docker inspect -f '{{.GraphDriver.Data.UpperDir}}' classic > /home/learner/lab/m06/drivers/upper.txt
```

```task
id: store-back
title: The containerd store, back again
goal: |
  node1's daemon was switched to the classic store, and `nginx:alpine`, which it had pulled before, no longer shows up. Bring back the containerd image store, so that `nginx:alpine` is listed again, without pulling it.
hints:
  - "Deleting the setting is not enough: the daemon keeps a store it has data in."
  - "`\"features\": {\"containerd-snapshotter\": true}`, then `sudo sandbox-dockerd restart`."
setup: |
  jq '.features."containerd-snapshotter" = true' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json
  sudo sandbox-dockerd restart >/dev/null
  docker pull -q nginx:alpine >/dev/null
  jq '.features."containerd-snapshotter" = false' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json
  sudo sandbox-dockerd restart >/dev/null
  docker pull -q alpine:3.22 >/dev/null
checks:
  - name: The daemon uses the containerd image store
    run: docker info -f '{{.Driver}} {{json .DriverStatus}}'
    expect: 'overlayfs [["driver-type","io.containerd.snapshotter.v1"]]'
  - name: nginx:alpine is listed
    run: docker image ls --format '{{.Repository}}:{{.Tag}}' nginx:alpine
    expect: nginx:alpine
solution: |
  jq '.features."containerd-snapshotter" = true' /etc/docker/daemon.json > /tmp/d.json && sudo mv /tmp/d.json /etc/docker/daemon.json
  sudo sandbox-dockerd restart
```

```task
id: stop-the-copy-up
title: Stop the copy-up
goal: |
  **app** runs the image `bigfile`, whose command appends a line to the 50 MB `/data/big.bin` every two seconds, and its writable layer has grown to 50 MB. Run it again as **app**, from the same image and with its default command, with `/data` on a volume named **appdata**, so that its writable layer stays small and `/data/big.bin` keeps the image's content.
hints:
  - "A new, empty volume is filled from the image's `/data` the first time it is mounted."
setup: |
  docker rm -f app >/dev/null 2>&1; docker volume rm appdata >/dev/null 2>&1
  mkdir -p /home/learner/lab/m06/copyup && cd /home/learner/lab/m06/copyup
  printf 'FROM alpine:3.22\nRUN mkdir /data && head -c 50000000 /dev/urandom > /data/big.bin\nCMD ["sh", "-c", "while true; do date >> /data/big.bin; sleep 2; done"]\n' > Dockerfile
  docker build -q -t bigfile . >/dev/null
  docker run -d --name app bigfile >/dev/null
checks:
  - name: app runs bigfile with /data on the appdata volume
    run: docker inspect -f '{{.State.Running}} {{.Config.Image}} {{range .Mounts}}{{.Type}} {{.Name}} {{.Destination}}{{end}}' app
    expect: true bigfile volume appdata /data
  - name: /data/big.bin keeps the image's 50 MB
    run: docker exec app sh -c 'test $(stat -c %s /data/big.bin) -ge 50000000 && echo kept'
    expect: kept
  - name: app's writable layer is under a megabyte
    run: docker ps -s -f name=^app$ --format '{{.Size}}' | cut -d' ' -f1
    match: '[0-9.]+k?B'
    wait: 3
solution: |
  docker rm -f app
  docker run -d --name app -v appdata:/data bigfile
```

```mistakes Common mistakes
- **Expecting images to follow a switch of store.** Each store has its own. Push them or `docker save` them first, then pull or load them after the switch.
- **Deleting `containerd-snapshotter: false` to switch back.** The daemon keeps the classic store while `/var/lib/docker/overlay2` has data; set it to `true`.
- **Removing `containerd-snapshotter: true` because the log says it is the default.** The warning is printed before the daemon looks for a prior driver. With the classic store's data still on disk, removing it brings `overlay2` back.
- **Counting on `containerd-migration` alone.** Its threshold is 0 bytes without `DOCKER_MIGRATE_SNAPSHOTTER_THRESHOLD`, images go only into an empty containerd store, and the decision is made again at every start.
- **Reading `.GraphDriver` in the containerd store.** It is `null`; use `.Storage`, `/proc/mounts` or `ctr -n moby snapshots`.
- **Comparing sizes across stores.** The containerd store counts 4096-byte blocks, so an empty writable layer is 4.1 kB; the classic store counts bytes.
- **Adding up virtual sizes, or images' disk usage.** Shared layers are counted once for each image or container; `docker system df -v` shows what each one has of its own.
- **Writing, `chmod`-ing or `chown`-ing a large image file in place.** The first change copies the whole file into the writable layer; use a volume, or make the change in the Dockerfile.
- **`vfs` or `native` in production.** Every container gets a full copy of every layer.
```
