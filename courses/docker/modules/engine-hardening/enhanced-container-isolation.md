---
id: enhanced-container-isolation
title: Enhanced Container Isolation
summary: "Docker Desktop runs the Engine in a Linux VM, and without help every container is root in that VM: a privileged one can rewrite the Engine's settings and the policies an administrator locked. Enhanced Container Isolation, a Docker Business feature, runs every container under Sysbox with a user namespace of its own. Learn what it refuses, how to turn it on and check it, how it lets trusted tools reach the Docker socket, and what it leaves unprotected."
minutes: 10
sandbox: none
objectives:
  - Explain what a container can do to Docker Desktop's VM without ECI, and what ECI changes
  - Turn ECI on for yourself or an organization, and check that it is active
  - Allow trusted images to mount the Docker socket, and limit the commands they may send
  - Know which containers and setups ECI does not protect
sources:
  - title: Enhanced Container Isolation
    url: https://docs.docker.com/enterprise/security/hardened-desktop/enhanced-container-isolation/
  - title: Enable Enhanced Container Isolation
    url: https://docs.docker.com/enterprise/security/hardened-desktop/enhanced-container-isolation/enable-eci/
  - title: Configure Docker socket exceptions and advanced settings
    url: https://docs.docker.com/enterprise/security/hardened-desktop/enhanced-container-isolation/config/
  - title: Enhanced Container Isolation limitations
    url: https://docs.docker.com/enterprise/security/hardened-desktop/enhanced-container-isolation/limitations/
resources:
  - title: Sysbox
    url: https://github.com/nestybox/sysbox
    kind: tool
    note: "The runtime behind ECI, open source, and installable on a Linux server as a runtime of its own."
  - title: Settings Management
    url: https://docs.docker.com/enterprise/security/hardened-desktop/settings-management/
    kind: docs
    note: "How an organization locks Docker Desktop settings, ECI among them, with admin-settings.json or the Admin Console."
---

## Root in a VM that holds the rules

Docker Desktop runs the Engine in a Linux VM of its own. The VM keeps the Mac or Windows host out of reach, but it also holds everything Docker Desktop enforces: `daemon.json`, the Docker socket, the proxy settings, and the policies an organization locks with Settings Management and Registry Access Management. Without Enhanced Container Isolation (ECI), a container's root is the VM's root. The sandbox's nodes are containers in that VM, and show it:

```console
$ docker exec switchyard-docker-1 cat /proc/self/uid_map
         0          0 4294967295
```

So a container that is privileged, that mounts the socket, or that shares the VM's PID or network namespace can turn those policies off from inside. ECI is for organizations that set such policies and run images they did not write. It needs a Docker Business subscription.

## What ECI changes

With ECI on, Docker Desktop starts every container created by `docker run` or `docker create` with the **Sysbox** runtime, `sysbox-runc`, instead of `runc`, and ignores `--runtime`. Sysbox does for each container what this module's user namespace lessons did by hand, and adds a filter on the few system calls that could cross the boundary:

```diagram eci-boundary
```

| Without ECI | With ECI |
| --- | --- |
| Root in a container is the VM's root: `0 0 4294967295` | Each container gets a range of 65,536 IDs of its own: `0 100000 65536`, the next one `0 165536 65536` |
| `--privileged` gives every capability, no seccomp or AppArmor, and the VM's devices and kernel settings | A privileged container still works, Docker-in-Docker included, but loading kernel modules or changing BPF settings gets `permission denied` |
| `--pid=host` and `--network=host` share the VM's namespaces | Both are refused: `sysbox containers can't share namespaces [pid] with the host`; `--userns=host` is ignored |
| `-v /etc/docker/daemon.json:...` or `-v /var/run/docker.sock:...` works | Both are refused as restricted mounts; the socket can be allowed for chosen images |
| With `CAP_SYS_ADMIN`, `mount -o remount,rw` turns a read-only bind mount writable | The remount is refused; mounts inside the container still work |
| `/proc/uptime` and parts of `/proc/sys` show the VM | They are emulated for each container |

Shared volumes and bind mounts keep working across the different ID ranges: Sysbox maps file ownership back to the usual IDs with ID-mapped mounts.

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

## Turning it on and checking it

A developer turns it on in **Settings > General > Use Enhanced Container Isolation**, after removing every existing container: containers created before ECI stay unprotected. An organization turns it on for everyone in Settings Management, in the Admin Console or in an `admin-settings.json`, and locks it:

```json
{
  "configurationFileVersion": 2,
  "enhancedContainerIsolation": {
    "value": true,
    "locked": true
  }
}
```

A locked setting shows greyed out in each developer's settings. It applies once Docker Desktop has fully quit and started again; restarting from its menu is not enough. Three checks show it is on:

```sh
docker run --rm alpine cat /proc/self/uid_map                # 0 100000 65536, not 0 0 4294967295
docker inspect --format '{{.HostConfig.Runtime}}' CONTAINER  # sysbox-runc, not runc
docker run --rm --pid=host alpine true                        # refused
```

## The Docker socket

Some tools need the socket: Testcontainers starts the containers of a test, Paketo builds with helper containers, CI tools manage containers. ECI refuses the mount by default, and `dockerSocketMount` allows it for chosen images and limits what they may ask:

```json
"enhancedContainerIsolation": {
  "value": true,
  "locked": true,
  "dockerSocketMount": {
    "imageList": {
      "images": ["docker.io/testcontainers/ryuk:*", "docker:cli"],
      "allowDerivedImages": true
    },
    "commandList": { "type": "deny", "commands": ["push", "build"] }
  }
}
```

- **`images`** names images with a tag, `*` for any tag, or a digest. Docker Desktop fetches their digests from the registry and compares them when a container starts, so tagging another image `docker:cli` does not get it the socket.
- **`allowDerivedImages`** also allows local images built `FROM` an allowed one, at a cost of up to a second per container start.
- **`commandList`** denies or allows `docker` commands for every allowed image; a denied command fails with `enhanced container isolation: docker command "..." is blocked`.

`"images": ["*"]` allows every image and gives up most of the protection. Updating an allowed image upstream can block the local copy until you pull it again.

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

## What ECI does not protect

- **The WSL 2 backend.** `wsl -d docker-desktop` opens a root shell in the VM, and every WSL distribution shares its kernel, so a developer can change the Engine and the settings directly. The Hyper-V backend keeps the VM out of reach. ECI on WSL 2 also needs WSL 2.6 or later, for a kernel of at least 6.3.
- **Some builds.** The default `docker` driver is protected from Docker Desktop 4.30, except on WSL 2; the `docker-container` driver always is. `docker build --network=host` and the `network.host` and `security.insecure` entitlements are refused; run them in a `docker-container` builder.
- **Other containers.** Docker Extensions, Docker Debug containers, and Kubernetes with the `kubeadm` provisioner run unprotected; the `kind` provisioner runs each node in a protected container.
- **Windows containers**, which ECI does not support, and **containers created before ECI was turned on**.
- **Servers.** ECI is a Docker Desktop feature. On a Linux server the same ideas are rootless mode, `userns-remap`, or Sysbox installed as a runtime.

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
  - id: enable
    text: "With Docker Business: remove your containers, tick **Use Enhanced Container Isolation**, apply and restart, then run the same command and expect `0 100000 65536`."
  - id: runtime
    text: "Start any container and check `docker inspect --format '{{.HostConfig.Runtime}}'` shows `sysbox-runc`."
  - id: refused
    text: "Try `--pid=host`, `--network=host` and `-v /var/run/docker.sock:/var/run/docker.sock`, and read the errors."
  - id: socket
    text: "If a tool of yours needs the socket, write the `dockerSocketMount` entry that allows its image and denies `push`."
```

```mistakes Common mistakes
- **Turning ECI on with containers still around.** Containers created before it stay unprotected; remove them first.
- **Restarting Docker Desktop from its menu after an admin change.** Quit it fully and start it again.
- **Allowing `"*"` to mount the socket.** Every image then controls the Engine; list the images that need it.
- **Counting on ECI with the WSL 2 backend.** Users can enter the VM with `wsl -d docker-desktop`; use Hyper-V where it matters.
- **Expecting ECI on a server.** It exists only in Docker Desktop; use rootless mode, `userns-remap` or Sysbox on Linux hosts.
```
