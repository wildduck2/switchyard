---
id: enhanced-container-isolation
title: Enhanced Container Isolation
summary: "Docker Desktop runs the Engine in a Linux VM, and without help every container is root in that VM: a privileged one can rewrite the Engine's settings and the policies an administrator locked. Enhanced Container Isolation, a Docker Business feature, runs every container under Sysbox with a user namespace of its own. Learn what the sandbox's own nodes prove about the problem, what Sysbox refuses and emulates, how to turn ECI on and check it, how to let trusted tools reach the Docker socket without handing them the Engine, and the backends, builders and container types it leaves unprotected."
minutes: 15
sandbox: none
objectives:
  - Explain what a container can do to Docker Desktop's VM without ECI, and name the four things Sysbox takes away
  - Turn ECI on for yourself or lock it for an organization, and check it four ways
  - Allow trusted images to mount the Docker socket, limit the commands they may send, and know why retagging does not work
  - Choose a backend, a build driver and a Kubernetes provisioner that ECI actually protects
  - Reach for rootless mode, `userns-remap` or Sysbox itself when the host is a server rather than a desktop
sources:
  - title: Enhanced Container Isolation
    url: https://docs.docker.com/desktop/enterprise/hardened-desktop/enhanced-container-isolation/
  - title: Enable Enhanced Container Isolation
    url: https://docs.docker.com/desktop/enterprise/hardened-desktop/enhanced-container-isolation/enable-eci/
  - title: Configure Docker socket exceptions and advanced settings
    url: https://docs.docker.com/desktop/enterprise/hardened-desktop/enhanced-container-isolation/config/
  - title: Enhanced Container Isolation limitations
    url: https://docs.docker.com/desktop/enterprise/hardened-desktop/enhanced-container-isolation/limitations/
  - title: Enhanced Container Isolation FAQs
    url: https://docs.docker.com/desktop/enterprise/hardened-desktop/enhanced-container-isolation/faq/
resources:
  - title: Sysbox
    url: https://github.com/nestybox/sysbox
    kind: tool
    note: "The runtime behind ECI, open source, and installable on a Linux server as a runtime of its own."
  - title: Settings Management
    url: https://docs.docker.com/desktop/enterprise/hardened-desktop/settings-management/
    kind: docs
    note: "How an organization locks Docker Desktop settings, ECI among them, with admin-settings.json or the Admin Console."
  - title: Settings reference
    url: https://docs.docker.com/desktop/enterprise/hardened-desktop/settings-management/settings-reference/
    kind: reference
    note: "Every admin-settings.json key, with the Admin Console name beside it."
---

## Root in a VM that holds the rules

Docker Desktop runs the Engine in a Linux VM of its own. That VM keeps the Mac or Windows host out of reach, which is why a container cannot touch your files unless you share a folder with it. But the VM also holds everything Docker Desktop enforces on the developer's behalf:

- `daemon.json`, and so the registry mirrors, the proxy and the log driver
- the Docker socket, and so the Engine's whole API
- the policies an organization locks with Settings Management, Registry Access Management and Image Access Management
- the firewall rules and BPF maps behind air-gapped containers

Without Enhanced Container Isolation (ECI), a container's root **is** the VM's root. The sandbox's nodes are containers in Docker Desktop's VM, and they show every part of the problem. An identity map that covers the whole 32-bit UID range means no user namespace at all:

```console
$ docker exec switchyard-docker-1 cat /proc/self/uid_map
         0          0 4294967295
```

A privileged container inside that VM is recorded as plain `runc`, and gets the same identity map:

```console
$ docker exec switchyard-docker-1 docker inspect -f '{{.HostConfig.Runtime}} {{.HostConfig.Privileged}}' eci
runc true
$ docker exec switchyard-docker-1 docker exec eci cat /proc/self/uid_map
         0          0 4294967295
```

And the Engine's own configuration file is an ordinary file that any container may mount:

```console
$ docker exec switchyard-docker-1 docker run --rm -v /etc/docker/daemon.json:/mnt/daemon.json:ro alpine:3.22 wc -l /mnt/daemon.json
4 /mnt/daemon.json
```

So a container that is privileged, that mounts the socket, or that shares the VM's PID or network namespace can read and rewrite the policies from inside. On a developer's own laptop that may not matter: they could change the settings in the UI anyway. It matters when an organization sets policies the developer is not meant to lift, and runs images nobody on the team wrote. That is who ECI is for, and it needs a **Docker Business** subscription; an administrator rolling it out for everyone also needs [enforced sign-in](https://docs.docker.com/enterprise/security/enforce-sign-in/), or there is nothing to tie a setting to.

## Sysbox, the runtime behind it

ECI is Docker Desktop's packaging of **Sysbox**, a security-enhanced fork of the OCI `runc` runtime. With ECI on, every container created by `docker run` or `docker create` starts under `sysbox-runc` instead of `runc`, with no change to any command a developer types. Docker's *default* runtime stays `runc` — `docker info` still says so — while user containers implicitly launch with Sysbox.

The `--runtime` flag is **ignored** with ECI on. That is deliberate: if it were honoured, asking for `runc` would be enough to opt out of the protection and be true root in the VM again. In the sandbox the runtime is simply not there, which is the other half of the same proof:

```console
$ docker exec switchyard-docker-1 docker info -f '{{.DefaultRuntime}}: {{range $k, $v := .Runtimes}}{{$k}} {{end}}'
runc: io.containerd.runc.v2 runc
$ docker exec switchyard-docker-1 docker run --rm --runtime=sysbox-runc alpine:3.22 true
docker: Error response from daemon: unknown or invalid runtime name: sysbox-runc
```

```diagram eci-boundary
```

Sysbox does for each container what this module's user namespace lessons did by hand, and adds a filter on the few system calls that could cross the boundary:

| Without ECI | With ECI |
| --- | --- |
| Root in a container is the VM's root: `0 0 4294967295` | Each container gets 65,536 IDs of its own: `0 100000 65536`, the next one `0 165536 65536` |
| `--privileged` gives every capability over the VM, its devices and its kernel settings | A privileged container still works, Docker-in-Docker included, but loading kernel modules or reading the VM's BPF maps gets `Operation not permitted` |
| `--pid=host` and `--network=host` share the VM's namespaces | Both are refused; `--userns=host` is ignored rather than refused |
| `-v /etc/docker/daemon.json:…` or `-v /var/run/docker.sock:…` works | Both are refused as restricted host mounts; the socket can be allowed for chosen images |
| With `CAP_SYS_ADMIN`, `mount -o remount,rw` turns a read-only bind mount writable | The remount is refused, while mounts the container makes inside itself still work |
| `/proc/uptime` and parts of `/proc/sys` show the VM | They are emulated per container |
| `--runtime` picks the runtime | `--runtime` is ignored |

### A user namespace for every container

Each container gets its own 64K range, and the next container gets the range after it:

```console
$ docker run -it --rm --name=first alpine
/ # cat /proc/self/uid_map
         0     100000      65536
$ docker run -it --rm --name=second alpine
/ # cat /proc/self/uid_map
         0     165536      65536
```

Container root is UID 100000 in the VM, which owns nothing there. Two containers never share a range, so breaking out of one does not put you inside another. This is `userns-remap` from earlier in this module, except per container rather than one range for the whole daemon, and arranged for you.

### A privileged container that reaches nothing

Docker's own example is the VM's BPF maps, the tables behind Docker Desktop's packet filtering. With ECI on, a privileged container asking for them is refused:

```console
$ docker run --privileged djs55/bpftool map show
Error: can't get next map: Operation not permitted
```

Without ECI the same command lists the maps by name, `blocked_packets` and `allowed_map` among them, with their sizes — the enforcement tables, readable and writable from a container. ECI does not refuse `--privileged`; it makes it harmless. Every capability still applies **inside** the container's own user namespace, which is why Docker-in-Docker and Kubernetes-in-Docker keep working, while the things that are global to a kernel — loading modules, changing BPF settings — come back `permission denied`.

### Namespaces it will not share

```console
$ docker run -it --rm --pid=host alpine
docker: Error response from daemon: failed to create shim task: OCI runtime create failed: error in the container spec: invalid or unsupported container spec: sysbox containers can't share namespaces [pid] with the host (because they use the linux user-namespace for isolation): unknown.
$ docker run -it --rm --network=host alpine
docker: Error response from daemon: failed to create shim task: OCI runtime create failed: error in the container spec: invalid or unsupported container spec: sysbox containers can't share a network namespace with the host (because they use the linux user-namespace for isolation): unknown.
```

The reason is in the message: the isolation **is** the user namespace, and a container that shares the VM's PID or network namespace is back in the VM. `--userns=host` asks for the same thing more directly and is quietly ignored, so the map is unchanged:

```console
$ docker run -it --rm --userns=host alpine
/ # cat /proc/self/uid_map
         0     100000      65536
```

### Restricted mounts

Folders you share from your Mac or Windows machine mount as they always did — that is the normal workflow and ECI leaves it alone. Paths that belong to the VM are refused:

```console
$ docker run -it --rm -v /etc/docker/daemon.json:/mnt/daemon.json alpine
docker: Error response from daemon: failed to create shim task: OCI runtime create failed: error in the container spec: can't mount /etc/docker/daemon.json because it's configured as a restricted host mount: unknown
```

`/var/run/docker.sock` is on that list too, since mounting it hands the container the Engine. The next section is how to let the tools that genuinely need it through.

### The system calls it inspects

A capability is only a licence to make a call, and some calls can be turned against the boundary. The classic one is remounting a read-only bind mount read-write, which `CAP_SYS_ADMIN` normally allows:

```console
$ docker run -it --rm --cap-add SYS_ADMIN -v $HOME:/mnt:ro alpine
/ # mount -o remount,rw /mnt /mnt
mount: permission denied (are you root?)
```

Sysbox intercepts `mount` and `umount2`, checks what is being asked, and refuses this one. Mounts the container makes inside its own filesystem are its own business and still work, remounts included — note the owner, the container's range rather than the VM's root:

```console
/ # mkdir /root/tmpfs
/ # mount -t tmpfs tmpfs /root/tmpfs
/ # mount -o remount,ro /root/tmpfs /root/tmpfs
/ # findmnt | grep tmpfs
├─/root/tmpfs    tmpfs      tmpfs    ro,relatime,uid=100000,gid=100000
```

### /proc and /sys, per container

Parts of `/proc` and `/sys` are not namespaced by the kernel, so a container reads the VM's values. The sandbox shows the leak plainly — the node has been up for three and a half days, and a container started a moment ago agrees:

```console
$ docker exec switchyard-docker-1 sh -c 'echo "node uptime: $(cut -d" " -f1 /proc/uptime)"; echo "in a container: $(docker run --rm alpine:3.22 cut -d" " -f1 /proc/uptime)"'
node uptime: 290535.04
in a container: 290535.18
```

Sysbox emulates these files per container, so the same read returns the container's own uptime:

```console
$ docker run -it --rm alpine
/ # cat /proc/uptime
5.86 5.86
```

The point is not the clock. Several `/proc/sys` settings that a workload wants to write are global to the kernel; Sysbox gives each container its own view and reconciles the values before programming anything, which is how workloads that normally demand real privilege run under it safely.

### Volumes across ID ranges

If every container has a different UID range, a shared volume ought to look wrongly owned to all but one of them. Sysbox avoids that with **ID-mapped mounts**, the kernel feature added in 2021 (or the `shiftfs` module where that is unavailable): file accesses are mapped from the container's real UIDs back to the usual ones. Volumes and bind mounts are shared between containers with different ranges, ownership reads the way it would without ECI, and nobody has to `chown` anything.

### What it costs

Sysbox filters only **control-path** calls — the rare ones, like `mount` — and leaves data-path calls such as `read` and `write` untouched, so throughput is unaffected. The one workload that notices is one that calls `mount` and `umount` constantly, since each of those is inspected. No special images, no changed commands, no Dockerfile edits.

```quiz
id: why-not-ban
question: "Why does ECI contain privileged containers instead of refusing `--privileged`?"
options:
  - "Because Docker Desktop cannot tell which containers are privileged"
  - text: "Because Docker-in-Docker, Kubernetes in Docker and other tools need it for real work, and ECI can let them run without reaching the VM"
    correct: true
  - "Because privileged containers are safe on a Mac, where the VM is the boundary"
  - "Because refusing it would need a Docker Business subscription"
explain: "A privileged container under Sysbox has every capability inside its own user namespace and none over the VM, so the tools that need it keep working."
```

```quiz
id: runtime-flag
question: "With ECI on, a developer runs `docker run --runtime=runc alpine echo test`. What runtime does the container get?"
options:
  - "`runc`, since the flag names it explicitly"
  - text: "`sysbox-runc`: with ECI on the `--runtime` flag is ignored"
    correct: true
  - "The container is refused, because `--runtime` is not allowed"
  - "`runc`, but with a user namespace added"
explain: "Honouring the flag would make opting out of ECI a matter of typing `--runtime=runc`, so ECI ignores it. Docker's default runtime is still reported as runc, while user containers launch with Sysbox."
```

## Turning it on and checking it

A developer turns it on for themselves. Remove every existing container first — **containers created before ECI stay unprotected**, because the runtime is chosen when a container is created:

```console
$ docker stop $(docker ps -q)
$ docker rm $(docker ps -aq)
```

Then **Settings > General > Use Enhanced Container Isolation**, and **Apply and restart**.

An organization turns it on for everyone through Settings Management — in the Admin Console, where ECI is set to **Always enabled**, or in an `admin-settings.json`:

```json
{
  "configurationFileVersion": 2,
  "enhancedContainerIsolation": {
    "value": true,
    "locked": true
  }
}
```

`"value": true` turns it on by default and is required; `"locked": true` stops developers turning it off and greys the checkbox out in their settings, while `"locked": false` sets the default and leaves them the switch. A new installation picks the setting up when the user launches Docker Desktop and signs in. An existing one needs Docker Desktop **fully quit and reopened** — restarting from its own menu is not enough, a step that swallows a lot of time when a rollout looks like it did nothing.

Four checks say whether it is really on:

```sh
docker run --rm alpine cat /proc/self/uid_map                 # 0 100000 65536, not 0 0 4294967295
docker inspect --format '{{.HostConfig.Runtime}}' CONTAINER   # sysbox-runc, not runc
docker run --rm --pid=host alpine true                        # refused
docker run --rm -v /var/run/docker.sock:/var/run/docker.sock alpine true   # refused, unless allowed
```

The first is the one to trust: it reads the kernel's own mapping for a container that is running right now, rather than a setting that claims to be applied.

```command
id: check-runtime
question: "Print the runtime of the container named `web`, using `docker inspect` with a `--format` string, to see whether ECI is in force."
accept:
  - docker inspect --format '{{.HostConfig.Runtime}}' web
  - docker inspect -f '{{.HostConfig.Runtime}}' web
  - docker container inspect --format '{{.HostConfig.Runtime}}' web
  - docker container inspect -f '{{.HostConfig.Runtime}}' web
pattern: "^docker (container )?inspect (--format|-f)[= ]'?\\{\\{\\.HostConfig\\.Runtime\\}\\}'? web$"
```

## The Docker socket

Some tools need the Engine's API to do their job: **Testcontainers** starts the containers a test needs and `ryuk` cleans them up, **Paketo** buildpacks build with helper containers, **LocalStack** runs its own, and CI tools manage containers as part of a pipeline. ECI refuses the socket mount by default, and `dockerSocketMount` makes exceptions for named images while limiting what those images may ask the Engine to do:

```json
{
  "configurationFileVersion": 2,
  "enhancedContainerIsolation": {
    "value": true,
    "locked": true,
    "dockerSocketMount": {
      "imageList": {
        "images": [
          "docker.io/localstack/localstack:*",
          "docker.io/testcontainers/ryuk:*",
          "docker:cli"
        ],
        "allowDerivedImages": true
      },
      "commandList": {
        "type": "deny",
        "commands": ["push", "build"]
      }
    }
  }
}
```

### Which images

| Form | Means |
| --- | --- |
| `name` | that image at `:latest` |
| `name:tag` | that image at that tag |
| `name:*` | that image at any tag |
| `name@sha256:…` | only the image with that digest, as `docker buildx imagetools inspect` reports it |
| `*` | every image — Docker Desktop 4.36 and later |

Docker Desktop does not trust the name alone. It downloads the digests of the allowed images from their registries, and compares the digest of the image a container was created from when that container starts. A container whose digest does not match is blocked. So the obvious way round the list does not work:

```console
$ docker tag malicious-image docker:cli
$ docker run -v /var/run/docker.sock:/var/run/docker.sock docker:cli
# refused: the local image's digest is not the digest of docker:cli in the registry
```

The same mechanism has a cost in practice. When an allowed image is updated upstream, the digest Docker Desktop fetched no longer matches your local copy, and the local copy is blocked until you refresh it:

```console
$ docker image rm docker:cli
$ docker pull docker:cli
```

Allowing `"*"` ends all of this and gives up most of the protection: every image may then drive the Engine. Use it when enumerating images truly is not feasible, and know what it costs.

### Images built from an allowed one

Tools like Paketo build ephemeral local images and then run them, so the image that needs the socket has no name in any registry. `"allowDerivedImages": true` allows a local image built `FROM` an allowed one:

```json
"imageList": {
  "images": ["paketobuildpacks/builder:base"],
  "allowDerivedImages": true
}
```

It comes with conditions: the derived image must be **local only**, absent from any remote registry; the base image must already be pulled; validation adds up to **a second** to each container start; and full wildcard support needs Docker Desktop 4.36 or later. Outside these two routes — derived from an allowed base, or the `"*"` wildcard — an arbitrary local-only image cannot be allowed at all.

### Which commands

`commandList` applies to every image that is allowed to mount the socket. A deny list blocks what it names and allows the rest, which is the shape to start from:

```json
"commandList": { "type": "deny", "commands": ["push", "build", "image*"] }
```

An allow list blocks everything it does not name, for tools whose needs you know exactly:

```json
"commandList": { "type": "allow", "commands": ["ps", "container*", "volume*"] }
```

A trailing `*` covers a whole command group: `container*` for every `docker container …`, and likewise `image*`, `volume*`, `network*`, `build*` and `system*`. A blocked command fails against the API path it tried to use, and says where to change the decision:

```console
/ # docker push myimage
Error response from daemon: enhanced container isolation: docker command "/v1.43/images/myimage/push?tag=latest" is blocked; if you wish to allow it, configure the docker socket command list in the Docker Desktop settings.
```

Two limits are worth knowing before you design around this. The list is **global**: one command list covers all the allowed images, and you cannot give Testcontainers one set of rights and a CI image another. And a number of commands cannot be named in it yet — `compose`, `dev`, `extension`, `feedback`, `init`, `manifest`, `plugin`, `sbom`, `scout` and `trust` — so a deny list does not stop them.

```quiz
id: retagged-image
question: "The allowlist has `docker:cli`. A developer runs `docker tag my-tools docker:cli` and starts it with `-v /var/run/docker.sock:/var/run/docker.sock`. What happens?"
options:
  - "It starts: the name matches the allowlist"
  - text: "It is refused: the image's digest does not match the digest of docker:cli in the registry"
    correct: true
  - "It starts, but every command it sends is refused"
  - "It starts only if `allowDerivedImages` is true"
explain: "ECI checks the image digest, not only its name, so retagging does not get an image past the allowlist."
```

```quiz
id: per-image-commands
question: "You allow both `testcontainers/ryuk:*` and `docker:cli` to mount the socket, and want ryuk to manage containers while `docker:cli` may only list them. What does ECI let you configure?"
options:
  - "A `commandList` inside each entry of `imageList`"
  - text: "One `commandList` for every allowed image: per-image command restrictions are not supported"
    correct: true
  - "Two `dockerSocketMount` blocks, one per image"
  - "An allow list for ryuk and a deny list for docker:cli, in the same block"
explain: "Command lists are global to all images allowed to mount the socket. If two tools need different rights, the list has to be the union of them, which is a reason to keep the allowlist short."
```

## What ECI does not protect

### The WSL 2 backend

On Windows, the backend decides how much ECI is worth:

| | ECI on WSL 2 | ECI on Hyper-V |
| --- | --- | --- |
| Containers strongly isolated | yes | yes |
| The VM protected from the user | **no** | yes |
| The VM has a kernel of its own | **no** | yes |

Two gaps cause this. A user can open a root shell in the VM with `wsl -d docker-desktop` and edit the Engine's settings directly, around whatever Settings Management says. And every WSL 2 distribution shares one kernel instance, so another distribution can change kernel settings that Docker Desktop's security depends on. Containers are still well isolated from each other; the VM is not isolated from the person at the keyboard. Use **Hyper-V where the policies matter**, and accept WSL 2's better performance only where they do not.

ECI on WSL 2 also has a floor: WSL **2.6 or later**, because ECI needs a Linux kernel of at least 6.3.0 and WSL 2.6 ships 6.6. Docker Desktop itself needs WSL 2.1.5 or later. Check with `wsl --version` and raise it with `wsl --update`.

### Builds

| Build driver | Protected |
| --- | --- |
| `docker`, the default, on Docker Desktop 4.30 and later | yes, except on WSL 2 |
| `docker`, before 4.30 | no |
| `docker-container` | always |

Two build features are refused under ECI whichever driver you use: `docker build --network=host`, and the Buildx entitlements `network.host` and `security.insecure`. When a build genuinely needs them, run it in a `docker-container` builder:

```console
$ docker buildx create --driver docker-container --use
$ docker buildx build --network=host .
```

### Kubernetes, extensions and the rest

- **Kubernetes with the `kubeadm` provisioner** runs unprotected, so a privileged pod can reach the VM. The **`kind` provisioner** runs each node in an ECI-protected container, and is faster and able to make multi-node clusters besides; prefer it. See [[docker-to-kubernetes]] for what moving these workloads on looks like.
- **Docker Extensions** and **Docker Debug** containers are not protected. Install extensions only from sources you trust on a machine where this matters — [[docker-desktop]] covers how extensions get their privileges.
- **Windows containers** are not supported at all: ECI is for Linux containers, Docker Desktop's default mode. [[windows-containers]] explains that separate world.
- **Containers created before ECI was turned on** keep the runtime they were created with. Remove them.
- **Servers** have no ECI: it is a Docker Desktop feature. On a Linux server the same three ideas are rootless mode, `userns-remap` and Sysbox installed as a runtime of its own — all earlier in this module, and all configured by hand.

Most workloads behave identically with ECI on. The ones to test before rolling it out across a team are those that load kernel modules, write global kernel settings such as BPF or `sysctl` values, expect a particular privilege-escalation behaviour, or want direct access to hardware devices. Those are also, not by accident, the ones [[security]] showed to be worth confining in the first place.

```quiz
id: wsl-gap
question: "An organization locks ECI on for Windows laptops that use the WSL 2 backend. What can a developer still do?"
options:
  - "Nothing; a locked ECI covers every backend the same way"
  - "Run `--network=host` containers, which ECI allows on WSL 2"
  - text: "Open a root shell in the VM with `wsl -d docker-desktop` and change the Engine or its settings directly"
    correct: true
  - "Turn ECI off in Settings, since locks do not apply on WSL 2"
explain: "On WSL 2 the VM is a WSL distribution that users can enter, sharing a kernel with their other distributions. The Hyper-V backend closes that gap."
```

## Practice

ECI needs Docker Desktop with a Docker Business subscription, so this lesson has no sandbox tasks. Check your own Docker Desktop, and if you have access, turn ECI on:

```checklist
id: check-eci
title: ECI on your machine
intro: "In a terminal on the machine that runs Docker Desktop, not in the sandbox."
items:
  - id: baseline
    text: "Run `docker run --rm alpine cat /proc/self/uid_map`. `0 0 4294967295` means containers are root in the VM."
  - id: runtimes
    text: "Run `docker info -f '{{.DefaultRuntime}}: {{range $k, $v := .Runtimes}}{{$k}} {{end}}'`. Note whether `sysbox-runc` is there at all."
  - id: leak
    text: "Compare `cat /proc/uptime` inside a fresh container with your machine's own uptime. Without ECI the container reports the VM's."
  - id: enable
    text: "With Docker Business: stop and remove your containers, tick **Use Enhanced Container Isolation**, apply and restart, then run the uid_map command again and expect `0 100000 65536`."
  - id: second
    text: "Start a second container and read its map too: it should get the next range, `0 165536 65536`."
  - id: runtime
    text: "Check `docker inspect --format '{{.HostConfig.Runtime}}'` on a running container shows `sysbox-runc`, and that `--runtime=runc` does not change it."
  - id: refused
    text: "Try `--pid=host`, `--network=host`, `-v /etc/docker/daemon.json:/mnt/d.json` and `-v /var/run/docker.sock:/var/run/docker.sock`, and read all four errors."
  - id: socket
    text: "If a tool of yours needs the socket, write the `dockerSocketMount` entry that allows its image and denies `push` and `build`."
  - id: backend
    text: "On Windows, check `wsl --version` against 2.6, and decide whether this machine should be on Hyper-V instead."
```

```mistakes Common mistakes
- **Turning ECI on with containers still around.** The runtime is fixed when a container is created, so anything that already exists stays on `runc`; remove them first.
- **Restarting Docker Desktop from its menu after an admin change.** Quit it fully and start it again, or the setting looks ignored.
- **Trusting the checkbox instead of the kernel.** Read `/proc/self/uid_map` in a running container; it is the only check that cannot be stale.
- **Allowing `"*"` to mount the socket.** Every image then controls the Engine. List the images that need it, and prefer digests.
- **Designing per-image socket rights.** One command list covers every allowed image; a short allowlist is the only real control you have.
- **Forgetting that an upstream image update blocks the local copy.** `docker image rm` then `docker pull` to resync the digest.
- **Counting on ECI with the WSL 2 backend.** Users can enter the VM with `wsl -d docker-desktop`, and all distributions share a kernel; use Hyper-V where the policies matter.
- **Expecting the default build driver to be covered everywhere.** It is protected from 4.30, except on WSL 2; `docker-container` always is.
- **Leaving Kubernetes on the `kubeadm` provisioner.** Its pods are unprotected; the `kind` provisioner runs each node in a protected container.
- **Expecting ECI on a server.** It exists only in Docker Desktop; use rootless mode, `userns-remap` or Sysbox on Linux hosts.
```
