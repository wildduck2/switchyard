---
id: troubleshoot-and-backup
title: Troubleshoot and back up
summary: "When Docker Desktop misbehaves, read its logs, find the Engine's log inside them, and gather a diagnostics bundle to send to support. Fix the common failures, from a port already in use to a script with Windows line endings, know what each reset destroys, and back up images, containers and volumes before you reset, reinstall or move to a new machine."
minutes: 20
objectives:
  - Read Docker Desktop's logs with docker desktop logs and in the log folders, and find the Engine's entries
  - Gather a diagnostics bundle, and know what it contains before you upload it
  - Fix port conflicts, line-ending and path errors, and know what Clean up data and Reset to factory defaults destroy
  - Back up and restore images, containers and volumes, or the whole disk image
sources:
  - title: Troubleshoot Docker Desktop
    url: https://docs.docker.com/desktop/troubleshoot-and-support/troubleshoot/
  - title: Troubleshoot topics for Docker Desktop
    url: https://docs.docker.com/desktop/troubleshoot-and-support/troubleshoot/topics/
  - title: Use the Docker Desktop CLI
    url: https://docs.docker.com/desktop/features/desktop-cli/
  - title: How to back up and restore your Docker Desktop data
    url: https://docs.docker.com/desktop/settings-and-maintenance/backup-and-restore/
resources:
  - title: docker desktop logs
    url: https://docs.docker.com/reference/cli/docker/desktop/logs/
    kind: reference
    note: "Every flag of the log reader."
  - title: Back up, restore, or migrate data volumes
    url: https://docs.docker.com/engine/storage/volumes/#back-up-restore-or-migrate-data-volumes
    kind: docs
    note: "The volume backup pattern this lesson runs."
  - title: docker/desktop-feedback
    url: https://github.com/docker/desktop-feedback
    kind: reference
    note: "Where users without a subscription report Docker Desktop bugs, with a diagnostics ID."
---

## The Troubleshoot menu

The **Troubleshoot** menu is in the Docker menu in the menu bar or taskbar, and behind the question-mark icon at the top right of the dashboard. From least to most destructive:

| Option | What it does |
| --- | --- |
| **Restart Docker Desktop** | Stops and starts the VM and the Engine. Containers stop; those with a restart policy start again. |
| **Support** | Opens the support page and starts gathering diagnostics. |
| **Reset Kubernetes cluster** | Deletes every workload and resource in the cluster. |
| **Clean up data** | Resets the disk image: every container, image, volume and build cache is deleted. Settings are kept. |
| **Reset to factory defaults** | Returns every setting to its state at install time, as if Docker Desktop was just installed. |
| **Uninstall** (Mac only) | Removes Docker Desktop with its containers, images and other data on the machine. |

Back up first, as the end of this lesson shows, before the last three.

## Docker Desktop's logs

Docker Desktop writes one log per component. On a Mac they are under `~/Library/Containers/com.docker.docker/Data/log/`, with `host` for the programs on the Mac and `vm` for the VM:

```console
$ ls ~/Library/Containers/com.docker.docker/Data/log
host
vm
$ ls ~/Library/Containers/com.docker.docker/Data/log/host
com.docker.backend.log
com.docker.backend.log.20260928-203521.041
…
com.docker.build.log
…
com.docker.virtualization.log
Docker Desktop.stderr.log
Docker Desktop.stdout.log
docker-desktop.log
…
docker-sandbox.log
Docker.log
electron-2026-09-19.log
…
httpproxy.log
…
inference.log
install.log
monitor.log
…
supervisor.log
$ ls ~/Library/Containers/com.docker.docker/Data/log/vm
console.log
console.log.20260927-233153.646
…
init.log
…
```

Files with a date or a number after `.log` are rotated copies; 69 files were in `host` here. The ones you will read:

| File | Holds |
| --- | --- |
| `host/com.docker.backend.log` | The backend: port forwarding, file sharing, the API proxy, idle detection for Resource Saver. |
| `host/com.docker.virtualization.log` | The VM's boot, as in the architecture lesson. |
| `host/httpproxy.log` | The proxy settings and every connection through the proxy, as in the networking lesson. |
| `host/com.docker.build.log` | The build integration behind the Builds view. |
| `host/electron-*.log` | The dashboard app. |
| `host/install.log`, `host/monitor.log`, `host/supervisor.log` | The installer, the watchdog and the process supervisor. |
| `vm/init.log` | The VM's init and the programs it runs, including the Engine and containerd, as JSON lines. |
| `vm/console.log` | The VM's console: its init's requests and services. |

`docker desktop logs` reads them on every platform, without knowing the paths:

```console
$ docker desktop logs --help
Usage:  docker desktop logs

Print log entries

Options:
  -b, --boot int            Show logs from a specified boot. Zero means
                            the current or boot, one the second last
                            boot, and so on.
  -c, --color               Always enable colored output.
  -m, --color-mode string   Color mode to use. Can be 'default' or
                            'priority' (default "default")
  -D, --directory string    Specifies a custom directory to search for
                            log entries.
      --no-color            Disable colored output.
  -p, --priority int        Filter output by log priorities. -1 (default)
                            is all, 0 is info or above, 1 warnings or
                            above, 2 errors. (default -1)
  -S, --since string        Start showing entries on or newer than the
                            specified date and time. Uses the
                            systemd.time(7) format.
  -u, --unit strings        Filter by one or more categories (e.g.
                            --unit=com.docker.backend.ipc,com.docker.backend.apiproxy)
  -U, --until string        Start showing entries on or before than the
                            specified date and time. Uses the
                            systemd.time(7) format.
```

- **`-u`** picks categories, the name in the second brackets of each entry, such as `com.docker.backend.ports`.
- **`-S`** and **`-U`** take relative times such as `-10m` or `-1d`. An absolute date in the form `2026-09-29 00:00:00` failed here with `invalid systemd.time(7) "2026-09-29 00:00:00": ToDuration: incorrect format for raw input 2026-09-29 00:00:00`.
- **`-b`** picks a boot: `0` the current one, `1` the one before.
- **`-p`** filters by priority. Here, `-p 0` over two hours printed nothing, while the same two hours without `-p` had 1,305 entries, so do not rely on it to find problems; use `-u` and `grep`.

Which categories are busy in the last half hour, counted from the entries' second brackets:

```console
$ docker desktop logs -S "-30m" | sed -n 's/^\[[^]]*\]\[\([^]]*\)\].*/\1/p' | sort | uniq -c | sort -rn
 342 com.docker.backend.cmdline
 318 com.docker.backend.idle
 268 com.docker.backend.ipc
  87 com.docker.backend.volumesharer
  85 com.docker.backend.ports
  78 com.docker.backend.analytics.tracker
  75 com.docker.backend.apiproxy
  36 com.docker.backend.cmdlineconfiguration
   8 com.docker.backend.vpnkitcontrol
   4 com.docker.backend.analytics.marlin
   1 com.docker.backend.extensions
```

To watch the backend publish a port, start a container with one and remove it at once:

```console
$ docker run -d --name logdemo -p 127.0.0.1:9096:8000 --entrypoint sh switchyard-sandbox-docker:e97e7db6e0bb -c 'sleep 300'
e4432a7c424c…
$ docker rm -f -v logdemo
$ docker desktop logs -u com.docker.backend.ports,com.docker.backend.apiproxy -S "-1m"
…
[2026-09-28T21:27:10.951290000Z][com.docker.backend.apiproxy] usage ContainerCreateCliLinux + 1
[2026-09-28T21:27:11.004782000Z][com.docker.backend.apiproxy] usage ContainerStartCliLinux + 1
[2026-09-28T21:27:11.006735000Z][com.docker.backend.apiproxy] usage ExposePortCountCliLinux + 3
[2026-09-28T21:27:11.006833000Z][com.docker.backend.ports] exposer.Approve(e4432a7c424c3f3a3ba7542e3b8b6a67fc7b2e0ced3c720ab0a0e68a0bcf260f, /logdemo, [TCP 127.0.0.1:9096])
[2026-09-28T21:27:11.006947000Z][com.docker.backend.ports] exposer.Add(e4432a7c424c3f3a3ba7542e3b8b6a67fc7b2e0ced3c720ab0a0e68a0bcf260f, /logdemo, [TCP 127.0.0.1:9096 -> 127.0.0.1:0])
[2026-09-28T21:27:11.008452000Z][com.docker.backend.ports] exposer.Remove(e4432a7c424c3f3a3ba7542e3b8b6a67fc7b2e0ced3c720ab0a0e68a0bcf260f)
[2026-09-28T21:27:11.077507000Z][com.docker.backend.ports] exposer.Add(e4432a7c424c3f3a3ba7542e3b8b6a67fc7b2e0ced3c720ab0a0e68a0bcf260f, /logdemo, [TCP 127.0.0.1:9096 -> 172.17.0.2:8000])
[2026-09-28T21:27:11.093629000Z][com.docker.backend.apiproxy] usage ContainerDeleteCliLinux + 1
[2026-09-28T21:27:11.251265000Z][com.docker.backend.ports] exposer.Remove(e4432a7c424c3f3a3ba7542e3b8b6a67fc7b2e0ced3c720ab0a0e68a0bcf260f)
```

The first `…` stands for entries of earlier containers in the same minute; the container ID is shortened on the `docker run` line. The API proxy counts each API call by type. The backend then **approves** the port, **adds** a listener on `127.0.0.1:9096` before the container has an address (`-> 127.0.0.1:0`), replaces it once the container has one (`-> 172.17.0.2:8000`), and **removes** it when the container goes. This is the listener that `lsof` showed as `com.docker.backend` in the networking lesson.

### The Engine's log

The Engine runs in the VM, so its log is in `vm/init.log`, as JSON lines with a `component` field. On this Mac, over the current and rotated files:

```console
$ cat ~/Library/Containers/com.docker.docker/Data/log/vm/init.log* | grep -o '"component":"[a-z-]*"' | sort | uniq -c | sort -rn
50599 "component":"apiproxy"
 976 "component":"kmsg"
  93 "component":"containerd"
  76 "component":"trim"
  52 "component":"command"
   2 "component":"mutagen-conduit"
   1 "component":"desktop"
```

`apiproxy` logs every API request that reaches the Engine, `kmsg` the VM's kernel messages, `containerd` the containerd daemon, `trim` the disk trimming that returns space to the Mac, and `command` the Engine itself, `dockerd`. A failed `docker run` leaves its reason there, as the port conflict below shows. On Linux, [[engine-administration]] reads the same messages with `journalctl -u docker`.

## Diagnostics

For a bug report, Docker Desktop gathers everything into one bundle. From the app, **Troubleshoot > Support** or **Gather diagnostics** on an error message gathers it and **Upload to get a Diagnostic ID** uploads it. From a terminal, even when the dashboard does not open:

```console
$ docker desktop diagnose --help
Usage:  docker desktop diagnose

Diagnose Docker Desktop

Options:
  -u, --upload   Upload diagnostics
```

`docker desktop diagnose` needs Docker Desktop 4.60 or later. The tool behind it is `com.docker.diagnose`: in `/Applications/Docker.app/Contents/MacOS/` on Mac, in `resources\` of the install folder on Windows, and in `/opt/docker-desktop/bin/` on Linux. It can gather without uploading, into a file you choose:

```console
$ /Applications/Docker.app/Contents/MacOS/com.docker.diagnose gather help
USAGE: com.docker.diagnose gather [options] [file]

Create and optionally upload a diagnostics bundle.

Options:
  -id string
    	Diagnostics ID to use.
  -upload
    	Directly upload diagnostics bundle after gathering.

If -id is not provided a Diagnostics ID is generated.
If <file> is not specified a default location is chosen based on the Diagnostics ID.
$ /Applications/Docker.app/Contents/MacOS/com.docker.diagnose gather "$PWD/diag/bundle"
Gathering diagnostics for ID <ID> into <scratch>/diag/bundle.zip.
This may take up to 15 minutes.
…
[2026-09-28T21:28:22.039199000Z][com.docker.diagnose] All 104 gatherers finished in 42.521938042s


Diagnostics Bundle: <scratch>/diag/bundle.zip
```

The diagnostics ID and the folder are replaced with `<ID>` and `<scratch>`: the ID is made from your user ID and a timestamp, and identifies you to Docker. 104 gatherers ran in 42 seconds and wrote a 5.1 MB zip. What is in it:

```console
$ unzip -l diag/bundle.zip | tail -1
 62856500                     256 files
$ unzip -Z1 diag/bundle.zip | awk -F/ '{print $1}' | sort | uniq -c
  22 app
  10 backend
   1 diagnostics.log
  26 docker
   1 info.json
   8 kube
  38 log
   1 log-asl.txt.cmd.txt
   1 log-asl.txt.err.txt
   1 log.txt
   1 log.txt.cmd.txt
   1 meta
   1 mutagen
  18 network
   6 profile
  38 system
   1 system.json
   1 virtualization
  80 vm
```

- **`log/`** holds the logs above.
- **`vm/`** holds the VM's side, such as `vm/docker/info.json`, `ps.json`, `networks.json` and `ls-var-docker.txt`, the output of `ls -l /var/lib/docker`, plus `dmesg`, `lsof` and the network configuration.
- **`system/`** and **`network/`** hold the Mac's side: `ps`, `df -h`, `mount`, `sysctl`, `ifconfig`, `netstat -lna`, `/etc/hosts` and the DNS configuration.
- **`backend/`** holds the backend's state, such as `port-forward.json` and `tcp-connections.json`.

Each output has a `.cmd.txt` beside it with the command that made it; `system/df.cmd.txt` holds `df -h`. The bundle is 63 MB, unzipped, of your machine's processes, network and container details: read it before you upload it, and share the ID only with Docker support or in an issue on [docker/desktop-feedback](https://github.com/docker/desktop-feedback). `upload -id <ID>` uploads a bundle gathered earlier.

## Common failures

### A port already in use

Two containers cannot publish the same host port:

```console
$ docker run -d --name pa1 -p 127.0.0.1:9097:8000 --entrypoint sleep switchyard-sandbox-docker:e97e7db6e0bb 300
60287887bcf0…
$ docker run -d --name pa2 -p 127.0.0.1:9097:8000 --entrypoint sleep switchyard-sandbox-docker:e97e7db6e0bb 300
8c05b901095c0ff473e3e884184ce4935bbd8ad85b6f379b53b5e5e03a999383
docker: Error response from daemon: failed to set up container networking: driver failed programming external connectivity on endpoint pa2 (72966520672b31a116c4be22a286da01ac29a4bb1586d9e1c16fe61948de18f8): Bind for 127.0.0.1:9097 failed: port is already allocated

Run 'docker run --help' for more information
$ echo $?
125
$ docker ps -a --filter name=pa2 --format '{{.Names}} {{.Status}}'
pa2 Created
$ docker ps --filter publish=9097 --format '{{.Names}} {{.Ports}}'
pa1 127.0.0.1:9097->8000/tcp
$ lsof -nP -iTCP:9097 -sTCP:LISTEN
COMMAND    PID     USER   FD   TYPE             DEVICE SIZE/OFF NODE NAME
com.docke 5829 <user>  223u  IPv4 0xbed1fa983086dd6e      0t0  TCP 127.0.0.1:9097 (LISTEN)
```

`docker run -d` created `pa2`, printed its ID, and failed to start it, so it stays in `Created`. **`Bind for … failed: port is already allocated`** comes from the Engine, which knows another container holds the port; `docker ps --filter publish=9097` names it. `lsof` only shows `com.docker.backend`, which listens for every published port; `<user>` replaces the account name. The Engine logged it too:

```console
$ grep -h "9097" ~/Library/Containers/com.docker.docker/Data/log/vm/init.log | grep -v apiproxy
{"component":"command","error":"Bind for 127.0.0.1:9097 failed: port is already allocated","level":"warning","msg":"Failed to allocate port","time":"2026-09-28T21:27:46.719370512Z"}
{"component":"command","error-response":"failed to set up container networking: …
```

The second line, cut here, is the API's error response. When a program on the Mac holds the port instead, the error is different:

```console
$ (python3 -m http.server 9098 --bind 127.0.0.1 >/dev/null 2>&1 &)
$ docker run -d --name pa3 -p 127.0.0.1:9098:8000 --entrypoint sleep switchyard-sandbox-docker:e97e7db6e0bb 300
102edc6a81518a971f732c8fab308d98b84eae2c6024244d920468a03fde5c73
docker: Error response from daemon: ports are not available: exposing port TCP 127.0.0.1:9098 -> 127.0.0.1:0: listen tcp4 127.0.0.1:9098: bind: address already in use

Run 'docker run --help' for more information
$ lsof -nP -iTCP:9098 -sTCP:LISTEN
COMMAND  PID     USER   FD   TYPE             DEVICE SIZE/OFF NODE NAME
Python  8057 <user>    3u  IPv4 0x723d78de9772471f      0t0  TCP 127.0.0.1:9098 (LISTEN)
```

**`ports are not available: exposing port … bind: address already in use`** comes from the backend, whose own `listen` on the Mac failed; `lsof` names the program. Stop it or publish another port. On Windows, find the program with `netstat -aon | find /i "listening "`, whose last column is the PID, or in Resource Monitor under **Network > Listening Ports**. All three containers were removed with `docker rm -f -v`, and the Python server stopped.

### Scripts with Windows line endings

Files written on Windows often end their lines with `\r\n`. A script like that fails in a Linux container with a misleading message:

```console
$ printf "#!/bin/sh\r\necho hello\r\n" > s.sh; chmod +x s.sh
$ ./s.sh
sh: ./s.sh: not found
$ echo $?
127
$ head -1 s.sh | od -c
0000000   #   !   /   b   i   n   /   s   h  \r  \n
0000013
$ sh s.sh | od -c
0000000   h   e   l   l   o  \r  \n
0000007
$ tr -d "\r" < s.sh > u.sh && chmod +x u.sh && ./u.sh
hello
```

The file exists, but its first line asks for an interpreter named `/bin/sh\r`, which does not, so the kernel's error is "not found". Run through `sh`, it works, but every line keeps its `\r`: `hello\r`. Removing the `\r` fixes it. This ran in a container of the sandbox image, in `/work`. Convert with `dos2unix`, save as `LF` in your editor, and keep scripts `LF` in Git with a `.gitattributes` line such as `*.sh text eol=lf`.

### Paths on Windows

In `cmd.exe` and PowerShell, `-v C:\Users\user\work:/work` works, and Docker Desktop also accepts `-v /c/Users/user/work:/work`. Git Bash rewrites paths before Docker sees them, so the same commands fail with errors like `mkdir C:UsersUserwork: Access is denied.` Run them with `MSYS_NO_PATHCONV=1`, or double the first slash, such as `-v /$(pwd):/work`. Files in a bind mount from Windows get mode `0777`, which cannot be changed; use a volume for programs that check permissions.

### More, by platform

- **Mounts fail or files are missing**: the folder is not shared; see the file-sharing lesson.
- **`Incompatible CPU detected` on a Mac**: check that you installed the build for your chip, and that `sysctl kern.hv_support` prints `kern.hv_support: 1`, as it does on this Mac.
- **`Docker.app is damaged and can't be opened`**: the drag-and-drop copy was interrupted, often because an IDE ran `docker` during it. Quit such programs, delete `/Applications/Docker.app`, remount the DMG and copy again, or use the PKG installer on managed Macs.
- **A notification that an application changed your configuration**: the configuration integrity check found that another program changed Docker Desktop's configuration, usually its symlinks. Repair from the notification, or clear **Automatically check configuration** in **Settings > General**.
- **`com.docker.vmnetd` still runs after quitting**: it is started by `launchd` and uses nothing until Docker Desktop connects; ignore it.
- **The dashboard is green or distorted**: add `"disableHardwareAcceleration": "always"` to `settings-store.json` and restart.
- **Docker Desktop fails to start on Windows after installing antivirus software**: exclude Docker, or turn off the antivirus's own hardware-assisted virtualization, which takes Hyper-V for itself; the error then mentions `HCS/ERROR_NOT_SUPPORTED`.
- **Virtualization errors on Windows**: turn virtualization on in the BIOS or UEFI, install the WSL 2 or Hyper-V features, and make sure the hypervisor starts with Windows; in a VM, turn on nested virtualization.
- **`malformed HTTP response` from a registry**: Docker Desktop ignores the certificates of registries listed as insecure and sends them no client certificate, so the TLS handshake fails. Remove the registry from `insecure-registries`, give it a valid certificate and trust its CA, as in [[registries-and-distribution]].
- **Kubernetes will not start**: give the VM more resources, check the `docker-desktop` context, and reset the cluster.

## Back up and restore

**Clean up data**, a reinstall and a move to a new machine all start from an empty disk image. Back up first. While Docker Desktop works, save what you need with the Engine. This ran in node1 of the sandbox, with an app whose container changed its file system and whose data is in a volume:

```console
$ docker run -d --name notes -v notes-data:/data alpine:3.22 sh -c ...
dda442594381
$ docker container commit notes notes-backup:1
sha256:ceca519127676b262dd241286491d94f94154f371f43231f5a3a9b66447329cb
$ docker run --rm notes-backup:1 sh -c "cat /etc/motd; ls /data"
installed
```

The container wrote `first note` to `/data/notes.txt`, in the volume, and `installed` to `/etc/motd`, in its own layer; the `...` stands for that command. **`docker container commit`** turns the container's file system into an image, so `/etc/motd` survived, but `ls /data` printed nothing: a commit never includes volumes. It keeps configuration such as environment variables and labels too, so check them for secrets before you push the image anywhere. Save images, the committed one and the ones you pulled or built, to one file:

```console
$ docker image save -o images.tar notes-backup:1 alpine:3.22
$ ls -lh images.tar
-rw------- 4.0M images.tar
$ tar -tf images.tar | grep -v "^blobs/sha256/."
blobs/
blobs/sha256/
index.json
manifest.json
oci-layout
$ tar -tf images.tar | grep -c "^blobs/sha256/."
11
$ tar -xOf images.tar manifest.json
[{"Config":"blobs/sha256/7ea800faa7ceb1d03fe9c4c9308a7b128fb9efa20ba64b2f02c7d7992da8871f","RepoTags":["notes-backup:1"],"Layers":["blobs/sha256/16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306","blobs/sha256/960083e76550c5b412e4db6926b37732f5ad5a27a90f5fcf39abd7522fb6aa2e"]},{"Config":"blobs/sha256/e09dd31eab4f4aeaade69891673134f31880ef51c6ee514b0cea072df06d7547","RepoTags":["alpine:3.22"],"Layers":["blobs/sha256/16fc4f52163f03cd2189c3d6a4b3f28a605cfb7919af64b3da4562cca69d2306"]}]
```

`ls -lh` was cut to mode, size and name. The archive is an OCI layout, with `index.json` and `oci-layout`, plus Docker's `manifest.json`, and 11 blobs. `notes-backup:1` has two layers: Alpine's `16fc4f52…`, stored once for both images, and the commit's own. The file is readable only by its owner, `-rw-------`. Back up the volume with a throwaway container that mounts it read-only and your folder:

```console
$ docker run --rm -v notes-data:/data:ro -v "$PWD":/backup alpine:3.22 tar czf /backup/notes-data.tgz -C /data .
$ tar -tzvf notes-data.tgz
drwxr-xr-x root/root         0 2026-09-28 21:28:17 ./
-rw-r--r-- root/root        11 2026-09-28 21:28:17 ./notes.txt
```

Then everything was deleted, as a reset would, and restored:

```console
$ docker image load -i images.tar
Loaded image: notes-backup:1
Loaded image: alpine:3.22
$ docker volume create notes-data
notes-data
$ docker run --rm -v notes-data:/data -v "$PWD":/backup:ro alpine:3.22 tar xzf /backup/notes-data.tgz -C /data
$ docker image ls notes-backup
IMAGE            ID             DISK USAGE   CONTENT SIZE   EXTRA
notes-backup:1   ceca51912767       13.3MB         4.12MB        
$ docker run --rm -v notes-data:/data alpine:3.22 cat /data/notes.txt
first note
```

The image came back with the same ID, `ceca51912767`, and the volume with its note. Re-create the containers from the image, with the options you used, which is why a Compose file is the best backup of a container's configuration; [[storage]] covers volume backups in depth. Pushing images to a registry, private if they hold anything sensitive, works as well as `save`. In the dashboard, a volume's **Export** writes it to a file, an image or a registry, and **Import** reads it back.

When Docker Desktop cannot start, back up its disk image file instead, with Docker Desktop fully stopped:

| Platform | File |
| --- | --- |
| Mac | `~/Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw` |
| Linux | `~/.docker/desktop/vms/0/data/Docker.raw` |
| Windows, WSL 2 | `%LOCALAPPDATA%\Docker\wsl\disk\docker_data.vhdx` |
| Windows, Hyper-V | `%ProgramData%\DockerDesktop\vm-data\DockerDesktop.vhdx` |
| Windows, Docker VMM | `%LOCALAPPDATA%\Docker\vm-data\DockerDesktop.vhdx` |

If you moved the disk image in **Settings > Resources > Advanced**, back up the file there. Restore it to the same place after reinstalling. On Windows, back up your WSL distributions separately with `wsl --export`. `Docker.raw` is a sparse file, 228 GB in size on this Mac but using far less, as the settings lesson showed. On APFS, `cp`, `ditto` and `rsync -S` all kept a 2 GB sparse test file at 16 KB; a destination whose file system has no sparse files needs the full size. On a Mac, Time Machine backs it up unless `~/Library/Containers/com.docker.docker` is excluded.

```quiz
id: commit-volume
question: "You commit a database container whose data is in a named volume, save the image, reset Docker Desktop and load the image. Where is the data?"
options:
  - text: "Gone: commit does not include volumes, so the volume needed its own backup"
    correct: true
  - "In the image, under the volume's path"
  - "In the loaded image's first layer"
  - "Restored automatically when you run the image"
explain: "The committed image has only the container's own layers. The volume's contents need a separate backup, such as a tar made by a container that mounts it."
```

```quiz
id: port-error-source
question: "`docker run -p 127.0.0.1:8080:80` fails with `ports are not available: exposing port TCP 127.0.0.1:8080 -> 127.0.0.1:0: listen tcp4 127.0.0.1:8080: bind: address already in use`. What holds the port?"
options:
  - text: "A program on the host; find it with lsof or netstat"
    correct: true
  - "Another container; find it with docker ps --filter publish=8080"
  - "The VM's kernel"
  - "A stopped container"
explain: "When another container holds the port, the Engine says `Bind for … failed: port is already allocated`. This message comes from Docker Desktop's backend failing to listen on the host."
```

```quiz
id: crlf
question: "A script copied from Windows fails in a container with `sh: ./start.sh: not found`, although `ls` shows it. What is the likely cause?"
options:
  - text: "Its first line ends in \\r\\n, so the interpreter it asks for does not exist"
    correct: true
  - "It is not executable"
  - "The container has no /bin/sh"
  - "The file is in a volume"
explain: "The shebang asks for `/bin/sh\\r`. Convert the file to LF line endings."
```

```quiz
id: clean-up-data
question: "Which Troubleshoot option deletes your images and volumes but keeps your settings?"
options:
  - text: "Clean up data"
    correct: true
  - "Restart Docker Desktop"
  - "Reset Kubernetes cluster"
  - "Support"
explain: "Clean up data resets the disk image. Reset to factory defaults also resets settings."
```

```command
id: logs-unit
question: "Print Docker Desktop's port-forwarding log entries from the last 10 minutes."
accept:
  - docker desktop logs -u com.docker.backend.ports -S -10m
  - docker desktop logs -u com.docker.backend.ports -S "-10m"
  - docker desktop logs --unit com.docker.backend.ports --since -10m
  - docker desktop logs -S -10m -u com.docker.backend.ports
pattern: '^docker desktop logs(?=.*(-u|--unit)[ =]com\.docker\.backend\.ports)(?=.*(-S|--since)[ =])( ((-u|--unit)[ =]com\.docker\.backend\.ports|(-S|--since)[ =]("-10m"|''-10m''|-10m))){2}$'
placeholder: docker desktop logs …
```

```command
id: save-images
question: "Save the images api:1 and postgres:17 to one file named images.tar."
accept:
  - docker image save -o images.tar api:1 postgres:17
  - docker save -o images.tar api:1 postgres:17
  - docker image save --output images.tar api:1 postgres:17
  - docker save --output images.tar api:1 postgres:17
  - docker save api:1 postgres:17 > images.tar
pattern: '^docker (image )?save ((-o|--output)[ =]images\.tar api:1 postgres:17|api:1 postgres:17 (-o|--output)[ =]images\.tar|api:1 postgres:17 > ?images\.tar)$'
placeholder: docker image save …
```

## Practice

```checklist
id: troubleshoot-on-your-machine
title: Troubleshoot on your machine
intro: "On the machine that runs Docker Desktop. Never choose Clean up data or Reset to factory defaults to try them."
items:
  - id: log-folders
    text: "List your log folders and open com.docker.backend.log and vm/init.log."
  - id: logs-cli
    text: "Publish a port on a throwaway container, remove it, and find its Approve, Add and Remove entries with `docker desktop logs -u com.docker.backend.ports -S -5m`."
  - id: port-conflict
    text: "Cause both port errors, one with two containers and one with a program on the host, and find the holder of each."
  - id: crlf
    text: "Reproduce the CRLF failure in a container, and fix the script."
  - id: bundle
    text: "Gather a diagnostics bundle into a folder with `com.docker.diagnose gather <file>`, list it with unzip, and delete it without uploading."
  - id: backup
    text: "Back up one image with `docker image save` and one volume with a tar container, delete both, and restore them."
```

```mistakes Common mistakes
- **Choosing Clean up data without a backup.** Every image, container and volume is deleted.
- **Committing a container to back up its volume.** A commit never includes volumes.
- **Pushing a committed image without checking it.** It keeps the container's environment variables, which may hold secrets.
- **Uploading a diagnostics bundle without reading it.** It holds your processes, network settings and container details.
- **Looking for the Engine's log on a Mac with journalctl.** On Docker Desktop it is in `vm/init.log`, as JSON lines with `"component":"command"`.
- **Killing com.docker.backend to free a port.** Find the container or program that asked for the port instead.
- **Copying Docker.raw while Docker Desktop runs.** Stop it fully first, or the copy may be inconsistent.
```
