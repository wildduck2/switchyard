---
id: managed-plugins
title: Managed plugins
summary: "CLI plugins extend the docker command; engine plugins extend the daemon, with new volume drivers, network drivers, log drivers and authorization. Learn how the daemon installs and runs them from a registry, the privileges they ask for, their settings, and how to change or remove one that volumes still use."
minutes: 14
objectives:
  - Install a managed plugin, reading and granting the privileges it asks for
  - Create a volume with a plugin's driver and use it from containers
  - Change a plugin's settings, disable, enable and remove it
sources:
  - title: Docker Engine managed plugin system
    url: https://docs.docker.com/engine/extend/
  - title: Docker Plugin API
    url: https://docs.docker.com/engine/extend/plugin_api/
resources:
  - title: docker plugin
    url: https://docs.docker.com/reference/cli/docker/plugin/
    kind: reference
    note: "Every plugin subcommand and its options."
  - title: Docker volume plugins
    url: https://docs.docker.com/engine/extend/plugins_volume/
    kind: reference
    note: "The VolumeDriver calls a volume plugin answers."
  - title: vieux/docker-volume-sshfs
    url: https://github.com/vieux/docker-volume-sshfs
    kind: reference
    note: "The source of the plugin this lesson uses."
---

## Extending the daemon

A few of the daemon's parts can be swapped for someone else's code, through **engine plugins**:

| Kind | Adds | Used with |
| --- | --- | --- |
| Volume | a volume driver: SSH, NFS, cloud storage | `docker volume create -d <plugin>` |
| Network, IPAM | a network driver, or a way to hand out addresses | `docker network create -d <plugin>` |
| Log | a log driver that ships logs somewhere | `--log-driver <plugin>` |
| Authorization | a check on every API request | `authorization-plugins` in daemon.json |
| Metrics | a collector for the daemon's metrics | nothing: it is called once enabled |

A **managed plugin** comes from a registry like an image and runs as a container the daemon looks after: `docker plugin install` pulls it, and the daemon starts it, restarts it with the daemon, and routes calls to it. Older **legacy plugins** are processes you run yourself; the daemon finds them by a socket in `/run/docker/plugins`, or a `.spec` or `.json` file in `/etc/docker/plugins` or `/usr/lib/docker/plugins`. Both speak the same API, so everything below the install works the same.

## Installing one

`vieux/sshfs` is a volume plugin that mounts a directory from another machine over SSH. The daemon runs a plugin with more power than an ordinary container, so installing asks you to agree to what it needs:

```console
$ docker plugin install vieux/sshfs
Plugin "vieux/sshfs" is requesting the following privileges:
 - network: [host]
 - mount: [/var/lib/docker/plugins/]
 - mount: []
 - device: [/dev/fuse]
 - capabilities: [CAP_SYS_ADMIN]
Do you grant the above permissions? [y/N] y
latest: Pulling from vieux/sshfs
Installed plugin vieux/sshfs
```

Host networking, a host directory, the FUSE device and `CAP_SYS_ADMIN`: this plugin can do most of what root can. Read the list the way you would read a `--privileged` in a compose file, and install plugins only from publishers you trust. `--grant-all-permissions` answers yes in scripts. Refusing stops the install with `permission denied while installing plugin docker.io/vieux/sshfs`.

Two more install options come up often:

- `--alias sshfs` gives the plugin a short local name to use as the driver, instead of `vieux/sshfs`.
- Settings go after the name, such as `sshkey.source=/root/.ssh/` to give the plugin a host directory of SSH keys, or `DEBUG=1`.

```console
$ docker plugin install --grant-all-permissions --alias sshfs vieux/sshfs sshkey.source=/root/.ssh/
$ docker plugin ls
ID             NAME           DESCRIPTION               ENABLED
af37907db1b5   sshfs:latest   sshFS plugin for Docker   true
```

```command
id: install-alias
question: "Install vieux/sshfs under the name sshfs, granting its privileges without a prompt."
accept:
  - docker plugin install --grant-all-permissions --alias sshfs vieux/sshfs
  - docker plugin install --alias sshfs --grant-all-permissions vieux/sshfs
pattern: '^docker plugin install (--grant-all-permissions --alias sshfs|--alias sshfs --grant-all-permissions) vieux/sshfs(:latest)?$'
placeholder: docker plugin install …
```

## Using it

A volume plugin is a volume driver. Options go to the plugin, which decides what they mean; sshfs wants `sshcmd`, the remote directory:

```console
$ docker volume create -d sshfs -o sshcmd=root@node2:/root/lab/share shared
shared
$ docker volume ls
DRIVER         VOLUME NAME
sshfs:latest   shared
$ docker run --rm -v shared:/data alpine cat /data/token.txt
tok-123
```

The container sees an ordinary directory. Behind it, the daemon asked the plugin to mount the volume, and the plugin ran `sshfs` inside its own container, whose mounts are shared with the host. The daemon talks to the plugin over HTTP on a socket in `/run/docker/plugins/<plugin id>/`, with calls named for what they do: `Plugin.Activate`, then `VolumeDriver.Create`, `VolumeDriver.Mount`, `VolumeDriver.Unmount` and so on. The names show up in errors:

```console
$ docker run --rm -v broken:/data alpine ls /data
docker: Error response from daemon: error while mounting volume '': VolumeDriver.Mount: sshfs command execute failed: exit status 1 (read: Connection reset by peer
)
```

`VolumeDriver.Mount:` says the plugin failed, not the daemon; the rest is the plugin's own message. With curl you can make the same calls:

```console
$ id=$(docker plugin inspect sshfs -f '{{.Id}}')
$ curl -s --unix-socket /run/docker/plugins/$id/sshfs.sock -X POST http://localhost/Plugin.Activate
{"Implements": ["VolumeDriver"]}
$ curl -s --unix-socket /run/docker/plugins/$id/sshfs.sock -X POST -d '{}' http://localhost/VolumeDriver.List
{"Volumes":[{"Name":"shared","Mountpoint":"/mnt/volumes/08fad5da583ef09a7b0d733095f87d44","Status":null}]}
```

```diagram managed-plugin-anatomy
The daemon runs the plugin as a container with the privileges it was granted, and calls it over its socket; the plugin mounts the remote directory, and the mount reaches the container that uses the volume.
```

A driver name the daemon does not know fails at once: `error looking up volume plugin nothere: plugin "nothere" not found`.

## Settings and the plugin's lifecycle

`docker plugin inspect` shows what a plugin lets you change: environment variables, the sources of its mounts, devices and arguments, each with the part that is `Settable`.

```console
$ docker plugin inspect sshfs -f '{{json .Settings.Env}}'
["DEBUG=0"]
$ docker plugin set sshfs DEBUG=1
Error response from daemon: cannot set on an active plugin, disable plugin before setting
$ docker plugin disable sshfs
Error response from daemon: plugin sshfs:latest is in use
```

A plugin runs with the settings it started with, so a change needs it disabled, and the daemon will not disable a plugin that volumes still use. Remove what uses it first, the containers and then the volumes, and create them again afterwards; for sshfs, removing a volume only forgets it, and the files stay on the other host. `docker plugin disable -f` stops a plugin in use anyway, and is a last resort: containers keep mounts that no longer work, and the plugin may still count the volume as mounted. With sshfs, the volume can then be neither mounted nor removed (`VolumeDriver.Remove: volume shared is currently used by a container`) until the plugin is reinstalled.

| Command | Does |
| --- | --- |
| `docker plugin disable sshfs` | stop the plugin; refused while in use |
| `docker plugin set sshfs DEBUG=1 sshkey.source=/srv/keys/` | change settings, while disabled |
| `docker plugin enable sshfs` | start it again |
| `docker plugin upgrade sshfs vieux/sshfs:next` | pull a new version, keeping the settings; while disabled |
| `docker plugin rm [-f] sshfs` | remove it; refused while in use, unless `-f` |
| `docker plugin create`, `docker plugin push` | build a plugin from a root filesystem and a config.json, and publish it |

Only settings marked settable change: `docker plugin set sshfs sshkey.destination=/x` gives `"sshkey.destination" is not settable`, and a name the plugin does not have gives `setting "NOPE" not found in the plugin configuration`. With `DEBUG=1`, the plugin's output goes to the daemon's log, one line per call, which is the place to look when a mount fails.

```quiz
id: change-setting
question: "Volume `shared` uses the sshfs plugin, and a container has it mounted. You need `DEBUG=1` on the plugin. Which way works?"
options:
  - text: "Remove the container and the volume, disable the plugin, set DEBUG=1, enable it, then create the volume and the container again"
    correct: true
  - text: "`docker plugin set sshfs DEBUG=1`, then `docker plugin enable sshfs`"
    why: "A plugin that is enabled refuses set, and one in use refuses disable."
  - text: "`docker plugin disable -f sshfs`, `docker plugin set sshfs DEBUG=1`, `docker plugin enable sshfs`"
    why: "The setting changes, but the container's mount is dead, and sshfs still counts the volume as in use: it can be neither mounted nor removed."
explain: "Settings change only while the plugin is disabled, and it disables cleanly only when nothing uses it."
```

## The rest of the family

Log driver plugins work like the built-in drivers once installed: `docker run --log-driver <plugin>` or `log-driver` in daemon.json. Authorization plugins, listed in daemon.json under `authorization-plugins`, see every API request and can refuse it, so someone can reach the socket without getting all of its power; while such a plugin fails to answer, requests fail too, so test it before rolling it out. Network plugins, such as Weave Net and Calico, once connected containers across hosts; Swarm's overlay driver and Kubernetes have mostly replaced them.

Plugins belong to one daemon. Each engine, whether node2 through a context or every node of a Swarm, needs its own install with the same name and settings.

## Practice

```task
id: sshfs-volume
title: A volume on another machine
goal: |
  node2 keeps shared files in `/root/lab/share`. On node1, install the **vieux/sshfs** plugin under the alias **sshfs**, giving it node1's SSH keys in `/root/.ssh/`, and create a volume **shared** that mounts `root@node2:/root/lab/share`. Then, through the volume and a container, write `hello from node1` to `from-node1.txt` in it.
hints:
  - "`docker plugin install --grant-all-permissions --alias sshfs vieux/sshfs sshkey.source=/root/.ssh/`"
  - "`docker volume create -d sshfs -o sshcmd=root@node2:/root/lab/share shared`"
setup: |
  docker plugin rm -f sshfs >/dev/null 2>&1
  docker volume rm -f shared >/dev/null 2>&1
  rm -f /var/lib/docker/plugins/sshfs-state.json
  ssh node2 'rm -rf /root/lab/share && mkdir -p /root/lab/share && head -c 6 /dev/urandom | od -An -tx1 | tr -d " \n" > /root/lab/share/token.txt'
checks:
  - name: The sshfs plugin is installed and enabled
    run: docker plugin inspect sshfs -f '{{.PluginReference}} {{.Enabled}}'
    expect: docker.io/vieux/sshfs:latest true
  - name: Volume shared uses it
    run: docker volume inspect shared -f '{{.Driver}} {{.Options.sshcmd}}'
    expect: sshfs:latest root@node2:/root/lab/share
  - name: A container reads node2's token through the volume
    run: a=$(docker run --rm -v shared:/data alpine cat /data/token.txt); b=$(ssh node2 cat /root/lab/share/token.txt); [ -n "$a" ] && [ "$a" = "$b" ] && echo same
    expect: same
  - name: node2 has from-node1.txt
    run: ssh node2 cat /root/lab/share/from-node1.txt
    expect: hello from node1
solution: |
  docker plugin install --grant-all-permissions --alias sshfs vieux/sshfs sshkey.source=/root/.ssh/
  docker volume create -d sshfs -o sshcmd=root@node2:/root/lab/share shared
  docker run --rm -v shared:/data alpine sh -c 'echo hello from node1 > /data/from-node1.txt'
```

```task
id: plugin-debug
title: Debug a plugin that is in use
goal: |
  Mounts through the **sshfs** plugin fail now and then, and you need its debug output. Turn on its `DEBUG` setting. Afterwards the container **reader** must again read node2's files at `/data`, through the sshfs volume **shared**. The files live on node2, so you may recreate the volume and the container.
hints:
  - "`docker plugin set` works only on a disabled plugin, and `disable` is refused while a volume uses it."
  - "Remove reader, then the volume; recreate both once the plugin is enabled again. Avoid `disable -f`."
setup: |
  docker rm -f reader >/dev/null 2>&1
  docker plugin rm -f sshfs >/dev/null 2>&1
  docker volume rm -f shared >/dev/null 2>&1
  rm -f /var/lib/docker/plugins/sshfs-state.json
  ssh node2 'mkdir -p /root/lab/share && echo "debug me" > /root/lab/share/notes.txt'
  docker plugin install --grant-all-permissions --alias sshfs vieux/sshfs sshkey.source=/root/.ssh/ >/dev/null
  docker volume create -d sshfs -o sshcmd=root@node2:/root/lab/share shared >/dev/null
  docker run -d --name reader -v shared:/data alpine sleep 1d >/dev/null
checks:
  - name: The plugin is enabled with DEBUG=1
    run: docker plugin inspect sshfs -f '{{.Enabled}} {{json .Settings.Env}}'
    expect: 'true ["DEBUG=1"]'
  - name: Volume shared still uses sshfs
    run: docker volume inspect shared -f '{{.Driver}}'
    expect: sshfs:latest
  - name: reader reads node2's files through the volume
    run: docker exec reader cat /data/notes.txt
    expect: debug me
solution: |
  docker rm -f reader
  docker volume rm shared
  docker plugin disable sshfs
  docker plugin set sshfs DEBUG=1
  docker plugin enable sshfs
  docker volume create -d sshfs -o sshcmd=root@node2:/root/lab/share shared
  docker run -d --name reader -v shared:/data alpine sleep 1d
```

```mistakes Common mistakes
- **Granting privileges without reading them.** A plugin with `CAP_SYS_ADMIN` and host mounts is as powerful as root on the host.
- **Forcing a plugin in use off with `disable -f`.** Mounts through it die, and its volumes can get stuck; remove the containers and volumes first.
- **Installing a plugin on one engine and deploying to another.** Every engine needs the plugin, under the same name.
- **Expecting a removed sshfs volume to delete files.** Removing the volume only forgets it; the data stays on the other host.
```
