---
id: managed-plugins
title: Managed plugins
summary: "CLI plugins extend the docker command; engine plugins extend the daemon, with new volume drivers, network drivers, log drivers and authorization. Learn how the daemon installs and runs them from a registry, the privileges they ask for, their settings, and how to change or remove one that volumes still use."
minutes: 30
objectives:
  - Install a managed plugin, reading and granting the privileges it asks for
  - "Build a plugin from a root filesystem and a config.json, with no registry involved"
  - "Read the calls a volume plugin answers, and what the daemon asks for most"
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

```console runnable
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
- Settings go after the name, such as `sshkey.source=/home/learner/.ssh/` to give the plugin a host directory of SSH keys, or `DEBUG=1`.

```console runnable
$ docker plugin install --grant-all-permissions --alias sshfs vieux/sshfs sshkey.source=/home/learner/.ssh/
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

```console runnable
$ docker volume create -d sshfs -o sshcmd=learner@node2:/home/learner/lab/share shared
shared
$ docker volume ls
DRIVER         VOLUME NAME
sshfs:latest   shared
$ docker run --rm -v shared:/data alpine cat /data/token.txt
tok-123
```

The container sees an ordinary directory. Behind it, the daemon asked the plugin to mount the volume, and the plugin ran `sshfs` inside its own container, whose mounts are shared with the host. The daemon talks to the plugin over HTTP on a socket in `/run/docker/plugins/<plugin id>/`, with calls named for what they do: `Plugin.Activate`, then `VolumeDriver.Create`, `VolumeDriver.Mount`, `VolumeDriver.Unmount` and so on. The names show up in errors:

```console runnable
$ docker run --rm -v broken:/data alpine ls /data
docker: Error response from daemon: error while mounting volume '': VolumeDriver.Mount: sshfs command execute failed: exit status 1 (read: Connection reset by peer
)
```

`VolumeDriver.Mount:` says the plugin failed, not the daemon; the rest is the plugin's own message. With curl you can make the same calls. `/run/docker/plugins` belongs to root with mode `700`, so they take `sudo`:

```console runnable
$ id=$(docker plugin inspect sshfs -f '{{.Id}}')
$ sudo curl -s --unix-socket /run/docker/plugins/$id/sshfs.sock -X POST http://localhost/Plugin.Activate
{"Implements": ["VolumeDriver"]}
$ sudo curl -s --unix-socket /run/docker/plugins/$id/sshfs.sock -X POST -d '{}' http://localhost/VolumeDriver.List
{"Volumes":[{"Name":"shared","Mountpoint":"/mnt/volumes/08fad5da583ef09a7b0d733095f87d44","Status":null}]}
```

```diagram managed-plugin-anatomy
The daemon runs the plugin as a container with the privileges it was granted, and calls it over its socket; the plugin mounts the remote directory, and the mount reaches the container that uses the volume.
```

A driver name the daemon does not know fails at once:

```console runnable
$ docker volume create -d nothere x
Error response from daemon: create x: error looking up volume plugin nothere: plugin "nothere" not found
```

## Building one, with no registry at all

`docker plugin create` makes a plugin from two things on disk: a **root filesystem** and a **config.json**. Nothing is pulled, nothing is pushed, and the result behaves exactly like an installed one - which makes it the clearest way to see what a plugin is.

The root filesystem is any image's filesystem, so `docker export` produces it:

```sh runnable
mkdir -p build/rootfs
printf 'FROM python:3.12-alpine\nCOPY plugin.py /plugin.py\n' > build/Dockerfile
docker build -t labvol-rootfs build
c=$(docker create labvol-rootfs)
docker export "$c" | tar -x -C build/rootfs
docker rm -f "$c"
```

`plugin.py` is an HTTP server on a Unix socket that answers the `VolumeDriver` calls by making one directory per volume under `/mnt/volumes`. The whole driver:

```python
import http.server, json, os, socket, socketserver

ROOT = "/mnt/volumes"
DEBUG = os.environ.get("DEBUG", "0") != "0"


class Server(socketserver.ThreadingMixIn, http.server.HTTPServer):
    address_family = socket.AF_UNIX          # the daemon speaks HTTP over a Unix socket

    def server_bind(self):
        os.makedirs(os.path.dirname(self.server_address), exist_ok=True)
        if os.path.exists(self.server_address):
            os.unlink(self.server_address)
        socketserver.TCPServer.server_bind(self)

    def get_request(self):
        return self.socket.accept()[0], ("local", 0)


class Handler(http.server.BaseHTTPRequestHandler):
    def reply(self, body):
        raw = json.dumps(body).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/vnd.docker.plugins.v1.2+json")
        self.send_header("Content-Length", str(len(raw)))
        self.end_headers()
        self.wfile.write(raw)

    def do_POST(self):
        req = json.loads(self.rfile.read(int(self.headers.get("Content-Length") or 0)) or b"{}")
        call, name = self.path.lstrip("/"), req.get("Name", "")
        path = os.path.join(ROOT, name)
        if DEBUG:
            print("%s %s" % (call, req), flush=True)

        if call == "Plugin.Activate":
            return self.reply({"Implements": ["VolumeDriver"]})
        if call == "VolumeDriver.Create":
            os.makedirs(path, exist_ok=True)
            return self.reply({"Err": ""})
        if call == "VolumeDriver.Remove":
            for f in os.listdir(path) if os.path.isdir(path) else []:
                os.unlink(os.path.join(path, f))
            if os.path.isdir(path):
                os.rmdir(path)
            return self.reply({"Err": ""})
        if call in ("VolumeDriver.Mount", "VolumeDriver.Path"):
            return self.reply({"Mountpoint": path, "Err": ""})
        if call == "VolumeDriver.Unmount":
            return self.reply({"Err": ""})
        if call == "VolumeDriver.Get":
            if not os.path.isdir(path):
                return self.reply({"Err": "no such volume: %s" % name})
            return self.reply({"Volume": {"Name": name, "Mountpoint": path}, "Err": ""})
        if call == "VolumeDriver.List":
            names = sorted(os.listdir(ROOT)) if os.path.isdir(ROOT) else []
            return self.reply({"Volumes": [{"Name": v, "Mountpoint": os.path.join(ROOT, v)}
                                           for v in names], "Err": ""})
        if call == "VolumeDriver.Capabilities":
            return self.reply({"Capabilities": {"Scope": "local"}})
        return self.reply({"Err": "unknown call: %s" % call})

    def log_message(self, *a):
        pass


os.makedirs(ROOT, exist_ok=True)
print("labvol listening", flush=True)
Server("/run/docker/plugins/labvol.sock", Handler).serve_forever()
```

Nine calls, each one a POST with a JSON body and a JSON reply, and `Err` carrying any refusal. `Mount` and `Path` return the same path because this driver has nothing to mount - a real one would mount the remote filesystem in `Mount` and tear it down in `Unmount`, which is why sshfs needs `CAP_SYS_ADMIN` and `/dev/fuse` and this does not.

The config declares what it is:

```json
{
  "description": "a directory-backed volume driver, for the lesson",
  "entrypoint": ["/usr/local/bin/python3", "/plugin.py"],
  "interface": {"types": ["docker.volumedriver/1.0"], "socket": "labvol.sock"},
  "env": [{"name": "DEBUG", "value": "0", "settable": ["value"]}],
  "propagatedMount": "/mnt/volumes",
  "linux": {"capabilities": []}
}
```

`interface.types` is what the daemon routes to it, `interface.socket` is the name it will listen on, `propagatedMount` is the directory whose mounts must escape the plugin's own mount namespace so containers can use them, and `settable` on an environment variable is what `docker plugin set` will later be allowed to change. The capabilities list is **empty** - this plugin needs none, unlike sshfs.

```console runnable
$ docker plugin create labvol ./build
labvol
$ docker plugin ls
ID             NAME            DESCRIPTION                                     ENABLED
05c8bf126ba3   labvol:latest   a directory-backed volume driver, for the le…   false
```

Created, and **not** enabled - a new plugin is not running, and the error says so precisely enough to be useful:

```console runnable
$ docker volume create -d labvol v1
Error response from daemon: create v1: error looking up volume plugin labvol: plugin labvol found but disabled
```

Enable it and it is a volume driver like any other:

```console runnable
$ docker plugin enable labvol
labvol
$ docker volume create -d labvol v1
v1
$ docker volume inspect v1 | jq -c '.[0] | {Driver, Mountpoint, Scope}'
{"Driver":"labvol:latest","Mountpoint":"/mnt/volumes/v1","Scope":"local"}
$ docker run --rm -v v1:/data alpine:3.22 sh -c 'echo written by a container > /data/f; cat /data/f'
written by a container
$ docker run --rm -v v1:/data alpine:3.22 ls -l /data
-rw-r--r--    1 root     root            23 Oct  8 14:16 f
```

The `Mountpoint` is a path inside the **plugin's** filesystem. On the node it lives under the plugin's propagated mount, which is how to find the bytes when something goes wrong:

```console runnable
$ sudo ls /var/lib/docker/plugins/$id/propagated-mount/
v1
$ sudo cat /var/lib/docker/plugins/$id/propagated-mount/v1/f
written by a container
```

### Three files, and only one of them is a socket

```console runnable
$ sudo ls -l /run/docker/plugins/$id/
prwx------ …-stderr
prwx------ …-stdout
srwxr-xr-x labvol.sock
```

`labvol.sock` is the socket the daemon posts to (`s`). The other two are **named pipes** (`p`): the plugin's standard output and error, which the daemon reads and folds into its own log. That is the whole of a plugin's logging - write to stdout, and it appears in `docker logs`' big sibling with a `plugin=<id>` field.

The socket answers the same calls by hand:

```console runnable
$ sudo curl -s --unix-socket /run/docker/plugins/$id/labvol.sock -X POST http://localhost/Plugin.Activate
{"Implements": ["VolumeDriver"]}
$ sudo curl -s --unix-socket /run/docker/plugins/$id/labvol.sock -X POST -d '{}' http://localhost/VolumeDriver.List
{"Volumes": [{"Name": "v1", "Mountpoint": "/mnt/volumes/v1"}], "Err": ""}
$ sudo curl -s --unix-socket /run/docker/plugins/$id/labvol.sock -X POST -d '{"Name":"nope"}' http://localhost/VolumeDriver.Get
{"Err": "no such volume: nope"}
```

An `Err` that is not empty is how a plugin refuses; the daemon puts that string into the error you saw earlier after `VolumeDriver.Mount:`.

### What the daemon actually asks

With `DEBUG=1`, the plugin logs every call. Creating a volume, using it from one container and removing it:

```text
"VolumeDriver.Capabilities {}"
"VolumeDriver.Get {'Name': 'v3'}"
"VolumeDriver.Capabilities {}"
"VolumeDriver.Unmount {'Name': 'v3', 'ID': '214f302916e9…'}"
"VolumeDriver.Capabilities {}"
"VolumeDriver.Get {'Name': 'v3'}"
"VolumeDriver.Capabilities {}"
"VolumeDriver.Remove {'Name': 'v3'}"
```

`Capabilities` is asked before almost everything, and `Get` several times for one volume - the daemon does not cache much. A plugin that does real work on `Get` or `Capabilities`, such as a network round trip, makes every volume command slow for reasons that look like the daemon's fault.

## Settings and the plugin's lifecycle

`docker plugin inspect` shows what a plugin lets you change: environment variables, the sources of its mounts, devices and arguments, each with the part that is `Settable`.

```console runnable
$ docker plugin inspect sshfs -f '{{json .Settings.Env}}'
["DEBUG=0"]
$ docker plugin set sshfs DEBUG=1
Error response from daemon: cannot set on an active plugin, disable plugin before setting
$ docker plugin disable sshfs
Error response from daemon: plugin sshfs:latest is in use
```

The order that works, on the plugin from the section above, where each step is the thing the previous error was asking for:

```console runnable
$ docker plugin disable labvol                       # a container has the volume mounted
Error response from daemon: plugin labvol:latest is in use
$ docker rm -f holder && docker plugin disable labvol # the volume still exists
Error response from daemon: plugin labvol:latest is in use
$ docker volume rm v1 && docker plugin disable labvol
labvol
$ docker plugin set labvol DEBUG=1
$ docker plugin inspect labvol -f '{{json .Settings.Env}}'
["DEBUG=1"]
$ docker plugin set labvol NOPE=1
Error response from daemon: setting "NOPE" not found in the plugin configuration
```

Removing the container was not enough: **the volume counts as a use even with nothing mounting it**, which is the step people miss. And `rm` distinguishes the two states, which is worth knowing because the messages are one word apart:

```console runnable
$ docker plugin rm labvol      # a volume uses it
Error response from daemon: plugin labvol:latest is in use
$ docker volume rm v2 && docker plugin rm labvol
Error response from daemon: plugin labvol:latest is enabled
$ docker plugin disable labvol && docker plugin rm labvol
labvol
```

`is in use` means something holds its volumes; `is enabled` means nothing does and it is merely still running.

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
  node2 keeps shared files in `~/lab/share`. On node1, install the **vieux/sshfs** plugin under the alias **sshfs**, giving it node1's SSH keys in `~/.ssh/`, and create a volume **shared** that mounts `learner@node2:/home/learner/lab/share`. Then, through the volume and a container, write `hello from node1` to `from-node1.txt` in it.
hints:
  - "`docker plugin install --grant-all-permissions --alias sshfs vieux/sshfs sshkey.source=/home/learner/.ssh/`"
  - "`docker volume create -d sshfs -o sshcmd=learner@node2:/home/learner/lab/share shared`"
setup: |
  docker plugin rm -f sshfs >/dev/null 2>&1
  docker volume rm -f shared >/dev/null 2>&1
  sudo rm -f /var/lib/docker/plugins/sshfs-state.json
  ssh node2 'rm -rf /home/learner/lab/share && mkdir -p /home/learner/lab/share && head -c 6 /dev/urandom | od -An -tx1 | tr -d " \n" > /home/learner/lab/share/token.txt'
checks:
  - name: The sshfs plugin is installed and enabled
    run: docker plugin inspect sshfs -f '{{.PluginReference}} {{.Enabled}}'
    expect: docker.io/vieux/sshfs:latest true
  - name: Volume shared uses it
    run: docker volume inspect shared -f '{{.Driver}} {{.Options.sshcmd}}'
    expect: sshfs:latest learner@node2:/home/learner/lab/share
  - name: A container reads node2's token through the volume
    run: a=$(docker run --rm -v shared:/data alpine cat /data/token.txt); b=$(ssh node2 cat /home/learner/lab/share/token.txt); [ -n "$a" ] && [ "$a" = "$b" ] && echo same
    expect: same
  - name: node2 has from-node1.txt
    run: ssh node2 cat /home/learner/lab/share/from-node1.txt
    expect: hello from node1
solution: |
  docker plugin install --grant-all-permissions --alias sshfs vieux/sshfs sshkey.source=/home/learner/.ssh/
  docker volume create -d sshfs -o sshcmd=learner@node2:/home/learner/lab/share shared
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
  sudo rm -f /var/lib/docker/plugins/sshfs-state.json
  ssh node2 'mkdir -p /home/learner/lab/share && echo "debug me" > /home/learner/lab/share/notes.txt'
  docker plugin install --grant-all-permissions --alias sshfs vieux/sshfs sshkey.source=/home/learner/.ssh/ >/dev/null
  docker volume create -d sshfs -o sshcmd=learner@node2:/home/learner/lab/share shared >/dev/null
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
  docker volume create -d sshfs -o sshcmd=learner@node2:/home/learner/lab/share shared
  docker run -d --name reader -v shared:/data alpine sleep 1d
```

```mistakes Common mistakes
- **Removing the containers and expecting `disable` to work.** The volumes count as a use on their own; remove them too.
- **Reading `is enabled` as `is in use`.** They are different refusals: the first means nothing holds its volumes and it only needs disabling.
- **Doing real work in `VolumeDriver.Capabilities` or `Get`.** The daemon calls them constantly, so every volume command inherits the cost.
- **Granting privileges without reading them.** A plugin with `CAP_SYS_ADMIN` and host mounts is as powerful as root on the host.
- **Forcing a plugin in use off with `disable -f`.** Mounts through it die, and its volumes can get stuck; remove the containers and volumes first.
- **Installing a plugin on one engine and deploying to another.** Every engine needs the plugin, under the same name.
- **Expecting a removed sshfs volume to delete files.** Removing the volume only forgets it; the data stays on the other host.
```
