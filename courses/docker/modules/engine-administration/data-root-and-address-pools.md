---
id: data-root-and-address-pools
title: The data root and address pools
summary: "Two host-wide settings are best chosen before a server fills up: where Docker keeps its data, and which subnets it takes for its networks. Learn what lives in the data root and how to move it to another disk without losing anything, and how to keep Docker's networks away from the addresses of your office, VPN or cloud."
minutes: 15
objectives:
  - Say what the data root holds, and what it does not hold with the containerd image store
  - Move the data root to another disk, keeping images, containers and volumes
  - Set `default-address-pools` so networks avoid subnets in use, and know what happens to existing networks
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

```console
$ docker info -f '{{.DockerRootDir}}'
/var/lib/docker
$ ls /var/lib/docker
buildkit    containers  image    network  runtimes  tmp
containerd  engine-id   plugins  swarm    volumes
```

| Directory | Holds |
| --- | --- |
| `containers/` | each container's configuration, and its logs with the `json-file` and `local` drivers |
| `volumes/` | named volumes |
| `network/` | the networks and their subnets |
| `buildkit/` | the build cache |
| `swarm/` | swarm state, on a swarm node |

Image layers and container filesystems are where the image store keeps them. Since Docker Engine 29 that is **containerd**, and on an installation from packages containerd runs as its own service with its own root, **`/var/lib/containerd`**. Moving Docker's data root leaves that directory where it is; to move it too, set `root` in `/etc/containerd/config.toml` and restart containerd. Your sandbox node is the exception: its dockerd starts a containerd of its own, whose root is the `containerd/` directory above, so there the data root holds everything.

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

```console
$ docker info -f '{{.DockerRootDir}} {{.Images}} images'
/mnt/docker-data 0 images
```

Nothing is lost. It is all still in `/var/lib/docker`, which this daemon no longer reads, so stop it and copy after all.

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

```console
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

- **The default bridge** moves to the pool's first subnet. `"bip": "10.200.0.1/24"` sets its address and subnet explicitly instead.
- **New networks**, including Compose's, take the next free blocks.
- **Existing networks keep their subnets.** Remove and recreate them to move them, which means disconnecting their containers first.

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
  - "Stop the daemon first: `sandbox-dockerd stop`."
  - "`rsync -aHAX /var/lib/docker/ /mnt/docker-data/`: the trailing slashes copy the contents, not the directory."
  - "Then `data-root` in daemon.json, and `sandbox-dockerd start`."
setup: |
  sandbox-dockerd config-reset >/dev/null 2>&1
  sandbox-dockerd start >/dev/null
  mkdir -p /root/lab/eng
  docker rm -f ledger >/dev/null 2>&1
  docker volume rm -f notes >/dev/null 2>&1
  docker image prune -af >/dev/null 2>&1
  docker builder prune -af >/dev/null 2>&1
  docker pull -q alpine >/dev/null
  docker run --rm -v notes:/n alpine sh -c 'echo remember > /n/note.txt'
  docker create --name ledger alpine echo balanced >/dev/null
  # a disk with room for what the daemon holds now, and some to spare
  umount -l /mnt/docker-data 2>/dev/null
  mkdir -p /mnt/docker-data && mount -t tmpfs -o size=$(( $(du -sm /var/lib/docker | cut -f1) + 512 ))m tmpfs /mnt/docker-data
checks:
  - name: The daemon uses /mnt/docker-data
    run: docker info -f '{{.DockerRootDir}}'
    expect: /mnt/docker-data
  - name: The alpine image and container ledger came along
    run: docker image inspect alpine -f 'image ok' && docker inspect ledger -f '{{.Name}}'
    expect: |-
      image ok
      /ledger
  - name: The volume notes kept its file
    run: docker run --rm -v notes:/n alpine cat /n/note.txt
    expect: remember
solution: |
  sandbox-dockerd stop
  rsync -aHAX /var/lib/docker/ /mnt/docker-data/
  jq '. + {"data-root": "/mnt/docker-data"}' /etc/docker/daemon.json > /tmp/d.json && mv /tmp/d.json /etc/docker/daemon.json
  sandbox-dockerd start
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
  sandbox-dockerd config-reset >/dev/null 2>&1
  sandbox-dockerd start >/dev/null
  mkdir -p /root/lab/eng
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
  jq '. + {"default-address-pools": [{"base": "10.201.0.0/16", "size": 24}]}' /etc/docker/daemon.json > /tmp/d.json && mv /tmp/d.json /etc/docker/daemon.json
  sandbox-dockerd restart
  docker network rm backend
  docker network create backend
```

```mistakes Common mistakes
- **Setting `data-root` without copying.** The daemon starts empty; the old data is still in the old directory.
- **Copying while the daemon runs.** Files change under the copy; stop it first.
- **`cp -r` instead of `rsync -aHAX`.** It drops owners, hard links and the extended attributes overlayfs needs.
- **Forgetting `/var/lib/containerd`.** With the containerd image store on a normal installation, images live there, not in the data root.
- **Expecting existing networks to follow new pools.** Only the default bridge and new networks do; recreate the rest.
```
