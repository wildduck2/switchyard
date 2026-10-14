---
id: data-root-and-address-pools
title: The data root and address pools
summary: "Two host-wide settings are best chosen before a server fills up: where Docker keeps its data, and which subnets it takes for its networks. Learn what lives in the data root and how to move it to another disk without losing anything, and how to keep Docker's networks away from the addresses of your office, VPN or cloud."
minutes: 32
objectives:
  - Say what the data root holds, and what it does not hold with the containerd image store
  - Move the data root to another disk, keeping images, containers and volumes
  - Set `default-address-pools` so networks avoid subnets in use, and know what happens to existing networks
  - Recognise a data-root copy that reported success and moved no layers
sources:
  - title: "Configure the daemon: daemon data directory"
    url: https://docs.docker.com/engine/daemon/#daemon-data-directory
  - title: "dockerd: default-address-pools"
    url: https://docs.docker.com/reference/cli/dockerd/#default-address-pools
  - title: "Bridge network driver: default bridge"
    url: https://docs.docker.com/engine/network/drivers/bridge/#configure-the-default-bridge-network
resources:
  - title: containerd image store
    url: https://docs.docker.com/engine/storage/containerd/
    kind: docs
    note: "Where images and snapshots live since Docker Engine 29."
---

## What the data root holds

```console runnable
$ docker info -f '{{.DockerRootDir}}'
/var/lib/docker
$ sudo ls /var/lib/docker
buildkit    engine-id  network  rootfs    swarm  volumes
containerd  image      plugins  runtimes  tmp
containers
```

| Directory | Holds |
| --- | --- |
| `containers/` | each container's configuration, and its logs with the `json-file` and `local` drivers |
| `volumes/` | named volumes |
| `network/` | the networks and their subnets |
| `buildkit/` | the build cache |
| `swarm/` | swarm state, on a swarm node |
| `rootfs/` | the layers themselves, under the snapshotter that unpacked them |
| `containerd/` | the containerd this dockerd started, when it starts its own |

Two of those are worth opening. A container's directory is named by its full ID, and holds the files the engine generates for it rather than anything from the image:

```console runnable
$ sudo ls /var/lib/docker/containers/63ae1486458914fc5baa3a26a21f5b464aec82bb67b6b4bf877cb6a0653b2056
63ae1486458914fc5baa3a26a21f5b464aec82bb67b6b4bf877cb6a0653b2056-json.log
checkpoints
config.v2.json
hostconfig.json
hostname
hosts
mounts
resolv.conf
resolv.conf.hash
```

`config.v2.json` and `hostconfig.json` are the two halves `docker inspect` prints as `Config` and `HostConfig`. `hostname`, `hosts` and `resolv.conf` are the three files bind-mounted into the container at those paths - which is why editing `/etc/hosts` inside a container survives a restart but not a recreate. The `-json.log` is the log itself, one JSON object per line, and it is why `docker logs` works on a stopped container and why a container with a noisy process can fill a disk through a directory nobody thinks to look in.

A named volume is just a directory, with the data one level down in `_data`:

```console runnable
$ sudo ls -a /var/lib/docker/volumes/probevol
.  ..  _data
$ sudo ls /var/lib/docker/volumes
backingFsBlockDev  metadata.db  myshop_data  probevol
```

So a volume's contents are readable from the host at `volumes/<name>/_data`, without the container running - handy for a backup, and worth knowing before you decide a volume is a security boundary. `metadata.db` holds the volumes' labels and options, and `backingFsBlockDev` is a device node the engine uses to detect the filesystem underneath.

Image layers and container filesystems are where the image store keeps them. Since Docker Engine 29 that is **containerd**, and on an installation from packages containerd runs as its own service with its own root, **`/var/lib/containerd`**. Moving Docker's data root leaves that directory where it is; to move it too, set `root` in `/etc/containerd/config.toml` and restart containerd. Your sandbox node is the exception: its dockerd starts a containerd of its own, whose root is the `containerd/` directory above, so there the data root holds everything. You can see both halves of that:

```console runnable
$ ps -o args= -C containerd
/usr/bin/containerd --config /var/run/docker/containerd/containerd.toml
$ sudo du -sh /var/lib/docker/containerd /var/lib/docker/rootfs
188.4M	/var/lib/docker/containerd
332.8M	/var/lib/docker/rootfs
```

A containerd started by dockerd with a generated configuration, and 333 MB of unpacked layers under the data root rather than under `/var/lib/containerd`. On a packaged installation those bytes would be outside the data root, and moving Docker's root would leave them behind.

## Moving it

The usual reason is a full root disk: `/var` sits on a small system disk, and images and logs fill it. Give Docker a disk of its own:

1. **Stop the daemon.** Containers stop with it. On a systemd host stop both `docker.service` and `docker.socket`, or the first `docker` command starts the daemon again.
2. **Copy the data**, keeping owners, permissions, hard links and the extended attributes overlayfs uses: `rsync -aHAX /var/lib/docker/ /mnt/docker-data/`.
3. **Point the daemon at it** with `"data-root": "/mnt/docker-data"` in daemon.json.
4. **Start the daemon** and check `docker info`, your images and your volumes.
5. **Remove the old directory** once you are sure, or keep it as a backup until then.

```diagram data-root-move
Stop, copy, point, start: the daemon reads only the directory data-root names.
```

Skip the copy and the daemon starts on an empty directory:

```console runnable
$ docker info -f '{{.DockerRootDir}} {{.Images}} images'
/mnt/docker-data 0 images
```

Nothing is lost. It is all still in `/var/lib/docker`, which this daemon no longer reads, so stop it and copy after all.

### The copy is the part that goes wrong

Run it with one image, one volume holding a file, and one running container, and watch each step:

```console runnable
$ docker info -f '{{.DockerRootDir}} / {{.Images}} images / {{.Containers}} containers'
/var/lib/docker / 1 images / 1 containers
$ docker run --rm -v notes:/n alpine:3.22 cat /n/f
kept
$ sudo du -sh /var/lib/docker
25.6M	/var/lib/docker
$ sudo sandbox-dockerd stop
$ docker inspect -f '{{.State.Status}}' ledger
failed to connect to the docker API at unix:///var/run/docker.sock; …
```

The daemon being down is the point: copying a data root while the daemon is writing to it gives you a copy of a half-written database. Now the copy, with its exit status read rather than piped into something:

```console runnable
$ sudo rsync -aHAX /var/lib/docker/ /mnt/docker-data/ > /tmp/r.log 2>&1; echo $?
23
$ head -1 /tmp/r.log
rsync: [generator] mknod "/mnt/docker-data/containerd/daemon/io.containerd.snapshotter.v1.overlayfs/snapshots/771/work/work/#74900" failed: Operation not permitted (1)
```

**23 is not success.** rsync's 23 is "some files or attributes were not transferred", and the file it could not transfer is a whiteout device node in one of overlayfs's `work/` directories - the markers overlayfs uses to record a deleted file in an upper layer. Creating a device node needs both the privilege and a filesystem that allows them, which is why this copy must run as root, to a real filesystem, with `-aHAX` to keep the hard links and the extended attributes. A copy that reports 23 is a copy you have to look at.

### Excluding the snapshots is not the fix

The failing path is under the snapshotter, and the snapshotter sounds like a cache, so the tempting move is to leave it out:

```console runnable
$ sudo rsync -aHAX --exclude 'containerd/daemon/io.containerd.snapshotter.v1.overlayfs/snapshots' /var/lib/docker/ /mnt/docker-data/; echo $?
0
```

Exit 0, the daemon starts, and everything looks right:

```console runnable
$ docker info -f '{{.DockerRootDir}} / {{.Images}} images'
/mnt/docker-data / 1 images
$ docker image ls --format '{{.Repository}}:{{.Tag}} {{.Size}}'
alpine:3.22 13.4MB
$ docker image inspect alpine:3.22 -f '{{.Size}} bytes, {{len .RootFS.Layers}} layer(s)'
13328448 bytes, 1 layer(s)
```

Then nothing runs:

```console runnable
$ docker run --rm alpine:3.22 echo ok
docker: Error response from daemon: failed to stat parent: stat /mnt/docker-data/containerd/daemon/io.containerd.snapshotter.v1.overlayfs/snapshots/778/fs: no such file or directory
$ sudo du -sh /var/lib/docker /mnt/docker-data
16.7M	/var/lib/docker
9.8M	/mnt/docker-data
```

The snapshots directory is not a cache. It is where the layers are. What survived the exclude is the metadata - the image's name, its digest, its size, its layer list - which is exactly enough to make `docker image ls` and `docker image inspect` answer as if the image were there. Seven megabytes missing, and the only command that notices is the one that tries to use it. Verify a moved root by running something from it, not by reading `docker info`.

```quiz
id: containerd-root
question: "On an Ubuntu server installed from Docker's repository, you set `data-root` to `/data/docker`, copied `/var/lib/docker` there and restarted. The root disk is still nearly full. Why?"
options:
  - text: "Images and container filesystems are in containerd's root, `/var/lib/containerd`, which data-root does not move"
    correct: true
  - text: "The daemon needs a reboot before it uses a new data root"
    why: "A restart is enough; docker info shows the new directory."
  - text: "rsync copies the files but leaves links pointing at the old directory"
    why: "The data root has no such links; the daemon reads whatever data-root names."
explain: "With the containerd image store, move containerd's root with `root` in /etc/containerd/config.toml as well."
```

## Address pools

Every network Docker creates takes a subnet from its **address pools**. By default those are `172.17.0.0/16` to `172.31.0.0/16`, a /16 per network, then `192.168.0.0/16` in /20 blocks. The default bridge takes the first, `172.17.0.0/16`.

Those ranges are private addresses that offices, VPNs and cloud networks use too. Docker skips a subnet that overlaps a route the host has when it creates the network, but not one that appears later: a laptop that joins a VPN on `172.18.0.0/16` after Docker made a network there sends the VPN's traffic into that network instead. Choose pools nothing else uses:

```json
{
  "default-address-pools": [
    { "base": "10.201.0.0/16", "size": 24 }
  ]
}
```

`base` is the range and `size` the prefix length of each network's subnet: here up to 256 networks of 254 addresses each, instead of fifteen /16s of 65,534. The option needs a restart, and then:

```console runnable
$ docker network inspect bridge -f '{{(index .IPAM.Config 0).Subnet}}'
10.201.0.0/24
$ docker network create api && docker network inspect api -f '{{(index .IPAM.Config 0).Subnet}}'
10.201.1.0/24
$ docker network inspect old -f '{{(index .IPAM.Config 0).Subnet}}'
172.18.0.0/16
```

```diagram address-pools
Each new network takes the next free block of the pool.
```

### A pool that runs out

Make one deliberately small - `{ "base": "10.201.0.0/24", "size": 26 }` is four /26 blocks - and count the networks it can carry:

```console runnable
$ docker network inspect bridge -f '{{(index .IPAM.Config 0).Subnet}}'
10.201.0.0/26
$ for n in n1 n2 n3 n4; do docker network create $n; done
10.201.0.64/26
10.201.0.128/26
10.201.0.192/26
Error response from daemon: all predefined address pools have been fully subnetted
```

Three, because the default bridge took the first. The error names the cause plainly, and it is the error a busy CI host throws after enough Compose projects, where the pool is not four blocks but the default fifteen /16s plus `192.168.0.0/16` in /20s.

Two pools are used in order, the second taking over when the first is gone:

```json
"default-address-pools": [
  { "base": "10.203.0.0/28", "size": 30 },
  { "base": "10.204.0.0/16", "size": 24 }
]
```

```console runnable
$ docker network inspect bridge -f '{{(index .IPAM.Config 0).Subnet}}'
10.203.0.0/30
$ for n in m1 m2 m3 m4 m5; do docker network create $n >/dev/null; docker network inspect $n -f '{{(index .IPAM.Config 0).Subnet}}'; done
10.203.0.4/30
10.203.0.8/30
10.203.0.12/30
10.204.0.0/24
10.204.1.0/24
```

A /30 is worth dwelling on, because `size` is easy to set too small. Four addresses: the network, the gateway, one container, and the broadcast.

```console runnable
$ docker network create --subnet 10.210.0.0/30 tiny
$ docker network inspect tiny -f '{{(index .IPAM.Config 0).Gateway}}'
10.210.0.1
$ docker run -d --name t1 --network tiny alpine:3.22 sleep 60   # gets 10.210.0.2
$ docker run -d --name t2 --network tiny alpine:3.22 sleep 60
docker: Error response from daemon: failed to set up container networking: no available IPv4 addresses on this network's address pools: tiny
```

One container per network. That error, with `bridge` in place of `tiny`, is what a host whose default bridge has been renumbered into a /30 says to everything.

### `--validate` does not catch a bad pool

`size` has to be at least as long as the base's prefix - you cannot cut /8 blocks out of a /16. Get it backwards and the configuration checker is happy:

```console runnable
$ dockerd --validate --config-file /etc/docker/daemon.json
configuration OK
$ sudo sandbox-dockerd restart; sandbox-dockerd status
failed: dockerd exited as it started. See: sandbox-dockerd logs
```

The reason is only in the log:

```text
failed to start daemon: Error initializing network controller: error obtaining controller instance:
could not construct local address space: network at index 0 (&{10.202.0.0/16 8}) has a smaller
prefix (/16) than the target size of that pool (/8)
```

`--validate` parses the file; it does not build the address space. Treat it as a syntax check, and keep a second terminal on the log when you restart a daemon after editing pools.

A subnet asked for by hand is not held to the pools at all, but it is held to not colliding:

```console runnable
$ docker network create --subnet 10.77.0.0/24 outside     # nowhere near the pool
$ docker network create --subnet 10.77.0.0/24 outside2
Error response from daemon: invalid pool request: Pool overlaps with other one on this address space
```

- **The default bridge** moves to the pool's first subnet. `"bip": "10.200.0.1/24"` sets its address and subnet explicitly instead.
- **New networks**, including Compose's, take the next free blocks.
- **Existing networks keep their subnets.** Remove and recreate them to move them, which means disconnecting their containers first.

That last rule has a sting in it that is easy to meet by accident: the default bridge is an existing network too, as soon as the pool has renumbered it once. Take the option back out of `daemon.json` and restart, and the bridge does **not** go back:

```console runnable
$ cat /etc/docker/daemon.json
{
  "hosts": ["unix:///var/run/docker.sock"],
  "registry-mirrors": ["http://mirror:5000"]
}
$ docker network inspect bridge -f '{{(index .IPAM.Config 0).Subnet}}'
10.201.0.0/24
```

No pool in the configuration, and the bridge still has a subnet from one. `default-address-pools` only decides what a network gets **when it is created**, and `bridge` is now an existing network like any other. Trying a pool out on a machine is therefore not a reversible experiment: anything that assumed `172.17.0.0/16` - a firewall rule, a route, an address hard-coded in a script - stays broken after the setting is gone.

Putting it back takes more than it looks. The network cannot be removed:

```console runnable
$ docker network rm bridge
Error response from daemon: bridge is a pre-defined network and cannot be removed
```

Deleting the interface is not enough either. Stop the daemon, `ip link del docker0`, start it again, and the bridge comes back on the pool's subnet - because the subnet is recorded in the daemon's own network store, and the daemon rebuilds `docker0` from it. Nor is clearing the store enough on its own: with `docker0` still present, a daemon starting on an empty store adopts the address it finds on the interface and writes it back. The two have to go together:

```console runnable
$ sudo sandbox-dockerd stop
$ sudo ip link del docker0
$ sudo mv /var/lib/docker/network/files/local-kv.db /home/learner/kv-pool.db
$ sudo sandbox-dockerd start
$ docker network inspect bridge -f '{{(index .IPAM.Config 0).Subnet}}'
172.17.0.0/16
$ ip -4 addr show docker0 | grep -o 'inet [0-9./]*'
inet 172.17.0.1/16
```

That store holds every network, so this takes the user-defined ones with it - `docker network ls` comes back with `bridge`, `host` and `none` and nothing else, and every Compose project has to be brought up again to recreate its network. Which is the honest summary of the setting: choose the pools when you install a host, not after it has been running for a year.

Swarm's overlay networks have separate pools, chosen when the swarm is created with `docker swarm init --default-addr-pool`.

```quiz
id: pool-existing
question: "You set `default-address-pools` to `10.201.0.0/16` with size 24 and restart Docker. Network `shop_default` was created last week with `172.18.0.0/16`. What is its subnet now?"
options:
  - text: "Still 172.18.0.0/16, until you remove and recreate it"
    correct: true
  - text: "10.201.1.0/24, since the restart renumbers every network"
    why: "Only the default bridge and new networks follow the pools. Existing networks keep what they were given."
  - text: "It has none; the restart removes networks outside the pools"
    why: "The daemon never removes networks by itself."
explain: "For a Compose project, `docker compose down` and `up` recreate its networks from the new pools."
```

## Practice

```task
id: move-data-root
title: Move the data root to a new disk
goal: |
  A new disk is mounted at `/mnt/docker-data`. Move Docker's data root there, keeping what the daemon has: the **alpine** image, the volume **notes** with its file, and the container **ledger**.
hints:
  - "Stop the daemon first: `sudo sandbox-dockerd stop`."
  - "`sudo rsync -aHAX /var/lib/docker/ /mnt/docker-data/`: the trailing slashes copy the contents, not the directory."
  - "Then `data-root` in daemon.json, and `sudo sandbox-dockerd start`."
setup: |
  sudo sandbox-dockerd config-reset >/dev/null 2>&1
  sudo sandbox-dockerd start >/dev/null
  mkdir -p /home/learner/lab/eng
  rm -f /home/learner/lab/eng/trace /home/learner/lab/eng/rsync.err
  docker rm -f ledger >/dev/null 2>&1
  docker volume rm -f notes >/dev/null 2>&1
  docker image prune -af >/dev/null 2>&1
  docker builder prune -af >/dev/null 2>&1
  docker pull -q alpine >/dev/null
  docker run --rm -v notes:/n alpine sh -c 'echo remember > /n/note.txt'
  docker create --name ledger alpine echo balanced >/dev/null
  # a disk with room for what the daemon holds now, and some to spare
  sudo umount -l /mnt/docker-data 2>/dev/null
  sudo mkdir -p /mnt/docker-data && sudo mount -t tmpfs -o size=$(( $(sudo du -sm /var/lib/docker | cut -f1) + 512 ))m tmpfs /mnt/docker-data
checks:
  - name: The daemon uses /mnt/docker-data
    run: docker info -f '{{.DockerRootDir}}'
    expect: /mnt/docker-data
  - name: The alpine image and container ledger came along
    run: |
      out=$(docker image inspect alpine -f 'image ok' 2>&1 && docker inspect ledger -f '{{.Name}}' 2>&1)
      printf '%s\n' "$out"
      # In a full run this has reported `No such image: alpine:latest` while the FIRST check
      # passed, i.e. the daemon moved but its data did not come along. The reason has to be
      # visible in the two directories and the mount, so print them instead of leaving the next
      # reader to guess: whether the new root is still a tmpfs and how full it is, what landed in
      # it (rsync without trailing slashes would nest everything one level down), and what the
      # old root still has.
      case "$out" in
        *"image ok"*) : ;;
        *)
          echo "--- the new data root, $(docker info -f '{{.DockerRootDir}}' 2>&1):"
          sudo ls /mnt/docker-data 2>&1 | head -12
          df -TPh /mnt/docker-data 2>&1 | tail -1
          sudo du -sm /mnt/docker-data 2>/dev/null | cut -f1 | sed 's/^/total MB: /'
          echo "--- and the old /var/lib/docker:"
          sudo ls /var/lib/docker 2>&1 | head -12
          sudo du -sm /var/lib/docker 2>/dev/null | cut -f1 | sed 's/^/total MB: /'
          # Run 5 showed check 1 PASSING (data-root moved) with a new root of 176K that lacks
          # `policy` and `rootfs`, i.e. a tree the daemon created from nothing: the rsync
          # contributed not even a directory entry, while the `jq` line two lines later clearly
          # ran. So the question is no longer "did rsync fail" but "which lines of the solution
          # ran at all" - verify.ts types them 250ms apart and warns in its own comment that a
          # command reading the terminal swallows a line typed ahead of it. The solution now
          # drops a breadcrumb after each step; this prints them. A MISSING trace file, or a
          # trace with "stopped" and no "rsync=" line, means the line was swallowed and the
          # defect is in the harness, not the lesson.
          echo "--- which lines of the solution actually ran:"
          cat /home/learner/lab/eng/trace 2>&1 || echo "(no trace file at all)"
          # and what rsync itself said, which a bare `rsync=3` does not tell anyone. Exit 3 is
          # "errors selecting input/output files, dirs", and one way to get it with two absolute
          # paths is a working directory that was deleted under the shell: rsync calls getcwd()
          # whatever paths it was given, and fails before copying anything.
          echo "--- and what rsync said, if anything:"
          cat /home/learner/lab/eng/rsync.err 2>/dev/null || echo "(nothing on rsync's stderr)"
          ;;
      esac
    expect: |-
      image ok
      /ledger
  - name: The volume notes kept its file
    run: |
      out=$(docker run --rm -v notes:/n alpine cat /n/note.txt 2>&1)
      printf '%s\n' "$out"
      case "$out" in
        remember) : ;;
        *) echo "--- the volumes the daemon can see now:"; docker volume ls --format '{{.Name}}' 2>&1 | head -10 ;;
      esac
    expect: remember
solution: |
  sudo sandbox-dockerd stop
  echo "stopped" >> /home/learner/lab/eng/trace
  sudo rsync -aHAX /var/lib/docker/ /mnt/docker-data/ 2>> /home/learner/lab/eng/rsync.err
  echo "rsync=$? newroot=$(sudo du -sm /mnt/docker-data 2>/dev/null | cut -f1)MB" >> /home/learner/lab/eng/trace
  jq '. + {"data-root": "/mnt/docker-data"}' /etc/docker/daemon.json > /tmp/d.json && sudo cp /tmp/d.json /etc/docker/daemon.json
  echo "daemon.json edited" >> /home/learner/lab/eng/trace
  sudo sandbox-dockerd start
```

```task
id: address-pool
title: Keep out of the VPN's range
goal: |
  The office VPN uses `172.16.0.0/12`. Make Docker take every network's subnet from **10.201.0.0/16**, a **/24** per network. The network **backend** must move out of the VPN's range too, and keep its name.
hints:
  - "`default-address-pools`, with a `base` and a `size`. It needs a restart."
  - "Existing networks keep their subnets: remove backend and create it again."
setup: |
  sudo sandbox-dockerd config-reset >/dev/null 2>&1
  sudo sandbox-dockerd start >/dev/null
  mkdir -p /home/learner/lab/eng
  docker network rm backend >/dev/null 2>&1
  docker network create backend >/dev/null
checks:
  - name: daemon.json sets one pool, 10.201.0.0/16 in /24s
    run: jq -c '."default-address-pools"' /etc/docker/daemon.json
    expect: '[{"base":"10.201.0.0/16","size":24}]'
  - name: The default bridge and backend are in the pool
    run: docker network inspect bridge backend -f '{{(index .IPAM.Config 0).Subnet}}'
    match: '10\.201\.[0-9]+\.0/24\s+10\.201\.[0-9]+\.0/24'
solution: |
  jq '. + {"default-address-pools": [{"base": "10.201.0.0/16", "size": 24}]}' /etc/docker/daemon.json > /tmp/d.json && sudo cp /tmp/d.json /etc/docker/daemon.json
  sudo sandbox-dockerd restart
  docker network rm backend
  docker network create backend
```

```mistakes Common mistakes
- **Setting `data-root` without copying.** The daemon starts empty; the old data is still in the old directory.
- **Copying while the daemon runs.** Files change under the copy; stop it first.
- **`cp -r` instead of `rsync -aHAX`.** It drops owners, hard links and the extended attributes overlayfs needs.
- **Forgetting `/var/lib/containerd`.** With the containerd image store on a normal installation, images live there, not in the data root.
- **Expecting existing networks to follow new pools.** Only the default bridge and new networks do; recreate the rest.
- **Trusting rsync's output over its exit status.** 23 means some files were not transferred, and it is the whiteout device nodes in overlayfs's `work/` directories that fail first. Piping the copy into `tail` hides it completely.
- **Excluding the snapshotter to make the copy succeed.** The snapshots are the layers. `docker image ls` and `docker image inspect` still answer from the metadata, and the first `docker run` says `failed to stat parent`.
- **Verifying a moved data root with `docker info`.** It reports counts from the metadata. Run something from it instead.
- **Treating `dockerd --validate` as a check on the values.** It accepted a pool whose `size` was shorter than its base's prefix, and the daemon then exited at startup.
- **Trying a pool out on a running host.** Undoing the setting does not move the default bridge back; that needs the daemon stopped, `docker0` deleted and the network store cleared, which removes every other network too.
```
