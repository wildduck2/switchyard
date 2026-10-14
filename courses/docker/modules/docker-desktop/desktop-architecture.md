---
id: desktop-architecture
title: How Docker Desktop works
summary: "Containers need a Linux kernel, and a Mac or a Windows PC has none, so Docker Desktop runs a small Linux VM and the Engine inside it. Your docker command stays on the host and talks to that Engine through a socket that Docker Desktop's backend forwards. Read a real Mac's docker version, docker info, process list and VM boot log line by line, find the socket and the contexts, and choose between the virtual machine managers on Mac, Windows and Linux, WSL 2 included."
minutes: 25
objectives:
  - Explain why Docker Desktop runs a Linux VM on Mac, Windows and Linux, and what runs on each side of it
  - Read docker version, docker info and the host's process list to tell the client, the backend and the Engine apart
  - Find the socket and the context the CLI uses, and point other tools at it
  - Choose a virtual machine manager on each platform, and know what the WSL 2 backend changes
sources:
  - title: Docker Desktop
    url: https://docs.docker.com/desktop/
  - title: Virtual Machine Manager
    url: https://docs.docker.com/desktop/features/vmm/
  - title: Docker Desktop WSL 2 backend on Windows
    url: https://docs.docker.com/desktop/features/wsl/
  - title: WSL 2 best practices
    url: https://docs.docker.com/desktop/features/wsl/best-practices/
  - title: Understand permission requirements for Docker Desktop on Mac
    url: https://docs.docker.com/desktop/setup/install/mac-permission-requirements/
  - title: Understand permission requirements for Windows
    url: https://docs.docker.com/desktop/setup/install/windows-permission-requirements/
  - title: FAQs for Docker Desktop for Linux
    url: https://docs.docker.com/desktop/troubleshoot-and-support/faqs/linuxfaqs/
  - title: Install Docker Desktop on Linux
    url: https://docs.docker.com/desktop/setup/install/linux/
resources:
  - title: LinuxKit
    url: https://github.com/linuxkit/linuxkit
    kind: tool
    note: "The toolkit Docker Desktop's VM is built with: a small, immutable Linux whose kernel reports itself as 6.12.76-linuxkit on the Mac in this lesson."
  - title: WSL configuration with .wslconfig
    url: https://learn.microsoft.com/en-us/windows/wsl/wsl-config
    kind: reference
    note: "Where the memory, CPU and swap limits of the WSL 2 VM are set, since Docker Desktop's own sliders do not apply to it."
  - title: Docker contexts
    url: https://docs.docker.com/engine/manage-resources/contexts/
    kind: docs
    note: "How the CLI picks an Engine, covered in depth in the contexts module."
---

## Why there is a VM

A container is a group of Linux processes that share the host's kernel. macOS and Windows have no Linux kernel to share, so Docker Desktop brings one: it starts a small Linux virtual machine and runs Docker Engine, containerd and every container inside it. The `docker` command you type stays on your host and sends its requests into the VM.

Docker Desktop for Linux runs a VM too, although the host already has a Linux kernel. The Linux FAQ gives the reasons:

- **The same experience everywhere.** The VM gives Linux users the same features as Mac and Windows users.
- **New kernel features.** Docker controls the kernel inside the VM, so it can ship new features to users who keep an older LTS release on the host.
- **Security.** Malware that gains root in a container is confined to the VM, without access to the host.

So Docker Desktop on Linux does not use the host's `/var/lib/docker`, and images and containers of a Docker Engine installed on the same machine do not show up in it.

This lesson reads a real Mac running Docker Desktop 4.83.0 on Apple silicon. The user name in paths is replaced with `<user>`, and the home folder with `~` or `<HOME>`.

```diagram desktop-arch
```

## The client on the host, the server in the VM

`docker version` shows both halves, and each half tells you where it runs:

```console
$ docker version
Client: Docker Engine - Community
 Version:           29.2.1
 API version:       1.53
 Go version:        go1.25.6
 Git commit:        a5c7197d72
 Built:             Mon Feb  2 16:33:58 2026
 OS/Arch:           darwin/arm64
 Context:           desktop-linux

Server: Docker Desktop 4.83.0 (234302)
 Engine:
  Version:          29.6.2
  API version:      1.55 (minimum version 1.40)
  Go version:       go1.26.5
  Git commit:       3d80467
  Built:            Thu Jul 16 16:13:03 2026
  OS/Arch:          linux/arm64
  Experimental:     false
 containerd:
  Version:          v2.2.5
  GitCommit:        e53c7c1516c3b2bff98eb76f1f4117477e6f4e66
 runc:
  Version:          1.3.6
  GitCommit:        v1.3.6-0-g491b69ba
 docker-init:
  Version:          0.19.0
  GitCommit:        de40ad0
```

Read the two halves separately:

- **`Client`** is the `docker` binary you ran. `OS/Arch: darwin/arm64` is macOS on Apple silicon. `Context: desktop-linux` is the context that picked the Engine, covered below.
- **`API version: 1.53`** on the client and **`1.55`** on the server are different, and that is fine. The client asks for 1.53, and the server serves any version from its `minimum version 1.40` up to 1.55.
- **`Server: Docker Desktop 4.83.0 (234302)`** names the product and its build number instead of `Docker Engine - Community`. That line is how you tell a Desktop Engine from one installed on a Linux server.
- **`Engine`**, `containerd`, `runc` and `docker-init` all say `linux/arm64`: they run in the Linux VM, built for the Mac's CPU architecture.

The client here is 29.2.1 and the Engine is 29.6.2 because this Mac has two `docker` binaries on its `PATH`:

```console
$ which -a docker
/opt/homebrew/bin/docker
/usr/local/bin/docker
$ readlink /usr/local/bin/docker
/Applications/Docker.app/Contents/Resources/bin/docker
```

The first one is Homebrew's CLI, so it wins. The second is the CLI that ships in `Docker.app`, the same version as the Engine. Both talk to the same Engine, but an older client lacks the newest commands and flags. If a command from the docs is missing, run `which -a docker` first.

Docker Desktop puts its binaries in `/Applications/Docker.app/Contents/Resources/bin` and links them from `$HOME/.docker/bin` by default, a folder it adds to your `PATH`. **Settings > Advanced** can link them from `/usr/local/bin` instead, which needs your password when that folder is not writable. The bundled folder holds more than `docker`:

```console
$ ls /Applications/Docker.app/Contents/Resources/bin
com.docker.webgpu-runtime
docker
docker-credential-desktop
docker-credential-ecr-login
docker-credential-osxkeychain
extension-admin
kubectl
```

The three `docker-credential-*` binaries are credential helpers: `docker login` stores passwords in the macOS keychain through them. `extension-admin` sets up a private extensions marketplace, and `kubectl` talks to Desktop's Kubernetes; both come up later in this module.

## What docker info says about the VM

`docker info` describes the Engine, and on Docker Desktop that means the VM:

```console
$ docker info
…
Server:
…
 Storage Driver: overlayfs
  driver-type: io.containerd.snapshotter.v1
 Cgroup Driver: cgroupfs
 Cgroup Version: 2
 CDI spec directories:
…
 Discovered Devices:
  cdi: docker.com/gpu=webgpu
 Runtimes: runc io.containerd.runc.v2
 Default Runtime: runc
…
 Kernel Version: 6.12.76-linuxkit
 Operating System: Docker Desktop
 OSType: linux
 Architecture: aarch64
 CPUs: 4
 Total Memory: 1.926GiB
 Name: docker-desktop
 Docker Root Dir: /var/lib/docker
…
 HTTP Proxy: http.docker.internal:3128
 HTTPS Proxy: http.docker.internal:3128
 No Proxy: hubproxy.docker.internal
…
 Insecure Registries:
  hubproxy.docker.internal:5555
  ::1/128
  127.0.0.0/8
…
 Firewall Backend: iptables
```

Each of these lines is a fact about the VM, not about the Mac:

- **`Kernel Version: 6.12.76-linuxkit`** and **`Operating System: Docker Desktop`**: the VM runs a LinuxKit kernel that Docker builds and updates with Docker Desktop.
- **`CPUs: 4`** and **`Total Memory: 1.926GiB`**: what the VM was given in **Settings > Resources**, not the Mac's 10 cores. The memory is a little under the 2048 MiB set, because the kernel keeps some for itself.
- **`Name: docker-desktop`**: the VM's host name.
- **`Storage Driver: overlayfs`** with **`driver-type: io.containerd.snapshotter.v1`**: the containerd image store, on by default since Docker Desktop 4.34 and covered in this module's features lesson.
- **`Docker Root Dir: /var/lib/docker`**: a path inside the VM, on its own disk. The disk is a single file on the Mac, `Docker.raw`, covered in the next lesson.
- **`HTTP Proxy: http.docker.internal:3128`**: the Engine pulls images through a proxy that Docker Desktop runs on the host, so pulls follow the Mac's proxy settings.
- **`Insecure Registries: hubproxy.docker.internal:5555`**: an internal mirror of Docker Hub that Docker Desktop serves, allowed over plain HTTP. `No Proxy: hubproxy.docker.internal` keeps it out of the proxy.
- **`cdi: docker.com/gpu=webgpu`**: a CDI device Docker Desktop offers containers on this Mac. GPUs are covered in the features lesson.
- **`Runtimes: runc io.containerd.runc.v2`**: the two names that `--runtime` accepts, both the same runc. The **order is not stable** — run `docker info` twice and the two names swap, because the Engine iterates a map to print them. Nothing here is sorted unless the output says so, so match on the name you want rather than taking the first field.

## The processes on the host

The VM needs processes on the Mac to start it and to connect it to the Mac. List them:

```console
$ ps -axo user=,comm= | grep -i docker | sort | uniq -c | sort -rn
   3 <user>         /Applications/Docker.app/Contents/MacOS/com.docker.backend
   2 <user>         /Applications/Docker.app/Contents/Resources/cli-plugins/docker-agent
   2 <user>         /Applications/Docker.app/Contents/MacOS/Docker Desktop.app/Contents/Frameworks/Docker Desktop Helper.app/Contents/MacOS/Docker Desktop Helper
   1 root             /Library/PrivilegedHelperTools/com.docker.vmnetd
   1 <user>         /Applications/Docker.app/Contents/MacOS/Docker Desktop.app/Contents/MacOS/Docker Desktop
   1 <user>         /Applications/Docker.app/Contents/MacOS/Docker Desktop.app/Contents/Frameworks/Electron Framework.framework/Helpers/chrome_crashpad_handler
   1 <user>         /Applications/Docker.app/Contents/MacOS/Docker Desktop.app/Contents/Frameworks/Docker Desktop Helper (Renderer).app/Contents/MacOS/Docker Desktop Helper (Renderer)
   1 <user>         /Applications/Docker.app/Contents/MacOS/com.docker.virtualization
   1 <user>         /Applications/Docker.app/Contents/MacOS/com.docker.build
```

The command prints each process's user and path, and `uniq -c` counts processes with the same path. Every process but one runs as you:

| Process | What it does |
| --- | --- |
| `com.docker.backend` | The heart of Docker Desktop on the host. It forwards the Docker API from the socket to the Engine, listens on published ports, makes the containers' outbound connections, and serves files when gRPC FUSE is chosen. It runs several processes. |
| `com.docker.virtualization` | Starts and runs the VM with Apple's Virtualization framework, and serves the shared folders over virtiofs. |
| `com.docker.build` | Follows the builders' BuildKit workers, so the dashboard's **Builds** view can list their builds. |
| `Docker Desktop`, its Helpers and `chrome_crashpad_handler` | The dashboard, an Electron app. Closing its window leaves everything else running. |
| `docker-agent` | The `docker agent` CLI plugin, which `docker info` lists as `Docker AI Agent Runner`. |
| `com.docker.vmnetd` | The privileged helper, the only process that runs as `root`. In version 4.88 and earlier it binds ports below 1024 and caches the Registry Access Management policy. `launchd` starts it, and the backend talks to it over `/var/run/com.docker.vmnetd.sock`. |

The backend starts helper processes through a socket of its own, `~/Library/Containers/com.docker.docker/Data/forkexecd.sock`, which only your user can reach and which grants no extra privileges. That folder, `~/Library/Containers/com.docker.docker/Data`, holds the VM's disk, its logs and the sockets the processes use to talk to each other.

## How the VM boots

`com.docker.virtualization` logs every start of the VM to `~/Library/Containers/com.docker.docker/Data/log/host/com.docker.virtualization.log`. The latest start on this Mac, with the home folder shown as `<HOME>` as Docker Desktop writes it:

```console
$ cat ~/Library/Containers/com.docker.docker/Data/log/host/com.docker.virtualization.log
…
[2026-09-28T13:22:23.711197000Z][com.docker.virtualization] starting with pid 5855
…
[2026-09-28T13:22:23.728437000Z][com.docker.virtualization] runtime.NumCPU = 10
[2026-09-28T13:22:23.728543000Z][com.docker.virtualization] console log = <HOME>/Library/Containers/com.docker.docker/Data/log/vm/console.log
…
[2026-09-28T13:22:23.737159000Z][com.docker.virtualization] running VM
[2026-09-28T13:22:23.740771000Z][com.docker.virtualization] will use 2048 MiB of memory (out of a maximum 16384 mib)
[2026-09-28T13:22:23.743398000Z][com.docker.virtualization] will use 4 (out of a maximum 64) CPUs
[2026-09-28T13:22:23.743642000Z][com.docker.virtualization] exposing Rosetta for Linux using virtiofs tag ROSETTA
…
[2026-09-28T13:22:23.859265000Z][com.docker.virtualization] Configuration is valid
[2026-09-28T13:22:23.859368000Z][com.docker.virtualization] Disk 0 (<HOME>/Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw) caching is enabled
[2026-09-28T13:22:23.859452000Z][com.docker.virtualization] Disk 1 (/Applications/Docker.app/Contents/Resources/linuxkit/desktop.img) caching is enabled
[2026-09-28T13:22:23.951805000Z][com.docker.virtualization] VM has started
[2026-09-28T13:22:23.962340000Z][com.docker.virtualization] sending file descriptor 19 to <HOME>/Library/Containers/com.docker.docker/Data/ethernet-fd.sock
[2026-09-28T13:22:23.969385000Z][com.docker.virtualization] file descriptor 19 sent successfully
[2026-09-28T13:22:26.142046000Z][com.docker.virtualization] accepted connection on AF_VSOCK, forwarding fd to <HOME>/Library/Containers/com.docker.docker/Data/vpnkit-bridge-fd.sock
…
```

The log tells the whole story of a start:

- **`runtime.NumCPU = 10`**: the Mac has 10 cores.
- **`will use 2048 MiB of memory (out of a maximum 16384 mib)`** and **`will use 4 (out of a maximum 64) CPUs`**: the VM gets what **Settings > Resources** says, 2 GiB and 4 CPUs here. The maximum is the Mac's 16 GiB of memory, and the most CPUs the framework allows.
- **`exposing Rosetta for Linux using virtiofs tag ROSETTA`**: Apple's Rosetta is shared into the VM, so `linux/amd64` containers run translated instead of emulated. It needs **Use Rosetta for x86_64/amd64 emulation on Apple Silicon** in **Settings > General**.
- **`Disk 0 (…/Docker.raw)`**: the VM's data disk, where `/var/lib/docker` lives. It is the one file to back up or move.
- **`Disk 1 (…/linuxkit/desktop.img)`**: the VM's operating system, read from the app bundle. Updating Docker Desktop replaces it; your data stays on Disk 0.
- **`VM has started`** about a fifth of a second after `running VM`.
- **`sending file descriptor 19 to …/ethernet-fd.sock`**: the VM's network card is handed to the backend, which carries all its traffic.
- **`accepted connection on AF_VSOCK`**: `AF_VSOCK` is a socket family for talking between a VM and its host without a network. The VM opened such a connection, and its file descriptor went to the backend's `vpnkit-bridge-fd.sock`: the VM and the backend talk over these connections, not over a network.

The VM's own console, the messages of its kernel and init, go to `log/vm/console.log` and `log/vm/init.log` in the same folder.

## The socket and the contexts

The CLI reaches the Engine through a Unix socket on the Mac. Docker Desktop creates it in your home folder and a context that points at it:

```console
$ docker context ls
NAME              DESCRIPTION                               DOCKER ENDPOINT                                  ERROR
default           Current DOCKER_HOST based configuration   unix:///var/run/docker.sock
desktop-linux *   Docker Desktop                            unix:///Users/<user>/.docker/run/docker.sock
```

- **`desktop-linux *`** is the current context, marked `*`. Its endpoint is `~/.docker/run/docker.sock`, a socket the backend listens on and forwards into the VM.
- **`default`** is the context every Docker CLI has: `DOCKER_HOST` if it is set, or `/var/run/docker.sock`.

On this Mac, `/var/run/docker.sock` is a link to Docker Desktop's socket:

```console
$ readlink /var/run/docker.sock
/Users/<user>/.docker/run/docker.sock
```

So tools that only know the default path, such as older SDKs, still reach Docker Desktop. The link is optional: **Settings > Advanced > Allow the default Docker socket to be used** creates it. `/var/run` is emptied on every restart of macOS, so Docker Desktop also installs a `launchd` task that runs `ln -s -f /Users/<user>/.docker/run/docker.sock /var/run/docker.sock` at startup. Without the link, set `DOCKER_HOST` for such tools:

```console
$ export DOCKER_HOST=unix://$HOME/.docker/run/docker.sock
```

Where the Engine listens differs per platform:

| Platform | Where clients connect |
| --- | --- |
| Mac | `~/.docker/run/docker.sock`, optionally linked from `/var/run/docker.sock` |
| Linux | `~/.docker/desktop/docker.sock`, never `/var/run/docker.sock`. The `desktop-linux` context is current while Docker Desktop runs, and the CLI switches back to `default` when it stops. |
| Windows | The named pipe `npipe:////./pipe/docker_engine`, or `tcp://localhost:2375` when **Expose daemon on tcp://localhost:2375 without TLS** is on in **Settings > General**. That setting lets anything on the machine control the Engine, so leave it off unless a legacy client needs it. |

On Linux, the CLI follows the context, but SDKs and tools that connect directly fail with `Cannot connect to the Docker daemon at unix:///var/run/docker.sock. Is the docker daemon running?`. Set `DOCKER_HOST` from the context:

```console
$ export DOCKER_HOST=$(docker context inspect desktop-linux --format '{{ .Endpoints.docker.Host }}')
```

The [[contexts-api-and-plugins]] module covers contexts and the API in depth.

```quiz
id: two-clis
question: "`docker version` shows `Client … Version: 29.2.1` and `Server: Docker Desktop 4.83.0 … Engine … Version: 29.6.2`. What explains it?"
options:
  - text: "The `docker` found first on the PATH is not the one bundled with Docker Desktop; both reach the same Engine"
    correct: true
  - "Docker Desktop runs two Engines, one per version"
  - "The Engine was downgraded when the VM started"
  - "The client and the Engine must have the same version, so the Engine is broken"
explain: "The client and the Engine are separate programs with separate versions. `which -a docker` lists every docker on the PATH; the bundled one is under /Applications/Docker.app/Contents/Resources/bin."
```

```quiz
id: info-memory
question: "The Mac has 16 GiB of memory, and `docker info` says `Total Memory: 1.926GiB`. Why?"
options:
  - text: "docker info describes the VM, which was given 2048 MiB in Settings > Resources"
    correct: true
  - "Docker Desktop cannot use more than 2 GiB on Apple silicon"
  - "The rest is used by the Docker Desktop dashboard"
  - "docker info only counts free memory"
explain: "Everything on the Server side of docker info is about the VM: its kernel, its CPUs and its memory. The kernel keeps a little of the 2048 MiB, so it reports 1.926GiB."
```

## Virtual machine managers

The program that runs the VM is the virtual machine manager (VMM). You pick it in **Settings > General > Virtual Machine Manager**, and the choice depends on the platform:

| Platform | VMM | Notes |
| --- | --- | --- |
| Mac, Apple silicon or Intel | **Apple Virtualization framework** | The stable, long-standing choice. It supports Rosetta and virtiofs. |
| Mac, Apple silicon | **Docker VMM** | Built for containers: it returns idle memory to the host, speeds up file access and starts faster. It needs at least 4 GB of VM memory. |
| Mac, Intel | HyperKit | Deprecated; switch to the Apple Virtualization framework. |
| Windows | **WSL 2** | The default. Works in per-user and all-users installs without administrator rights. |
| Windows | **Hyper-V** | A fully separate VM. Needs an all-users install and administrator rights. |
| Windows | **Docker VMM** | A real VM boundary like Hyper-V, as an alternative to WSL 2. |
| Linux | QEMU on KVM | The only choice. The CPU must support KVM and QEMU must be 5.2 or newer. |

Docker VMM changed engines over time. On Mac it was backed by the open-source `libkrun` from Docker Desktop 4.35 to 4.85, and from 4.86 it uses Docker's own implementation; the setting carries over. It has known issues:

- It does not share folders for bind mounts automatically. A `file is not shared from the host` error means you add the folder in **Settings > Resources > File sharing**.
- On Mac it does not support Rosetta, so `linux/amd64` containers run emulated and slowly.
- Some databases, MongoDB and Cassandra among them, can fail on its virtiofs.

To switch, raise the memory in **Settings > Resources** if needed, select the VMM in **Settings > General > Virtual Machine Manager**, and select **Apply & restart**.

## Windows: WSL 2 and Hyper-V

With the WSL 2 backend, Docker Desktop does not start a VM of its own. It runs inside WSL 2, the Linux kernel Microsoft ships with Windows, as a WSL distribution named `docker-desktop`. Other distributions, Ubuntu for example, share that kernel but stay isolated from it, until you turn on **Settings > Resources > WSL Integration** for them: then `docker` works from their shells too.

```console
$ wsl.exe -l -v
```

`wsl.exe -l -v` lists the distributions with their WSL version, and a distribution needs version 2 for the integration. `wsl.exe --set-version <distribution> 2` converts one, and `wsl.exe --set-default-version 2` makes 2 the default for new ones. Docker Desktop needs WSL 2.1.5 at least, and 2.6 or later for Enhanced Container Isolation, which needs the Linux 6.6 kernel it bundles.

WSL 2 changes how some things work:

- **Memory and CPUs** are allocated on demand. Docker Desktop's resource sliders do not apply: limits go in `%UserProfile%\.wslconfig`, Microsoft's WSL configuration file. WSL's `autoMemoryReclaim` setting lets Windows take back the page cache after a large build.
- **Data** lives in `C:\Users\[USERNAME]\AppData\Local\Docker\wsl`. **Settings > Resources > Advanced** moves it.
- **Files** are fastest in the Linux file system. `docker run -v ~/my-project:/sources` from a WSL shell is fast, `docker run -v /mnt/c/users:/users` crosses to Windows and is slow, and containers only get inotify events, which live reload depends on, for files stored on the Linux side.
- **Isolation**: WSL's file system is open to Windows at `\\wsl$`, and a user can open a shell in the `docker-desktop` distribution. For stricter isolation, use Hyper-V, or turn on Enhanced Container Isolation, as [[engine-hardening]] explains.

Before installing Docker Desktop, uninstall any Docker Engine or CLI installed inside a WSL distribution; both at once conflict.

Windows also has two install modes, and they decide which VMMs you get:

| | Per-user install | All-users install |
| --- | --- | --- |
| Where | `%LOCALAPPDATA%\Programs\DockerDesktop` | `C:\Program Files\Docker\Docker` |
| Settings stored in | `HKCU` | `HKLM` |
| Administrator rights | Never | For the install, and for Hyper-V |
| VMMs | WSL 2 or Docker VMM | WSL 2, Hyper-V or Docker VMM |
| Windows containers | No | Yes |

The all-users install adds a Windows service, `com.docker.service`, that runs as `SYSTEM` for the few actions that need privileges, such as creating the Hyper-V VM `DockerDesktopVM`. Only members of the `docker-users` group can talk to it, through the named pipe `//./pipe/dockerBackendV2`. Being in that group is as good as being an administrator, so add only users you would trust with that.

## Linux: Desktop beside the Engine

On Linux, Docker Desktop and Docker Engine can be installed side by side. They do not share images or containers: Desktop keeps its own in its VM, and its `desktop-linux` context points at `~/.docker/desktop/docker.sock`. Running both at once can make them fight over ports, since both try to bind the same published port, so the docs recommend stopping the Engine while you use Desktop:

```console
$ sudo systemctl stop docker docker.socket containerd
$ sudo systemctl disable docker docker.socket containerd
```

The first command stops the Engine, its socket unit and containerd now; the second keeps them from starting at boot. `docker context use default` switches the CLI back to the Engine, and `docker context use desktop-linux` back to Desktop.

## The security boundary

Containers run as `root` by default, and on Docker Desktop that root is root in the VM, not on your Mac or PC. The VM is the boundary: a container reaches only what Docker Desktop shares into it, and folders you bind mount keep their permissions on the host. Inside the VM, though, a privileged container, or one that mounts the Docker socket, controls the Engine, its settings and every other container. That is the gap Enhanced Container Isolation closes, as [[engine-hardening]] shows.

```quiz
id: wsl-memory
question: "On Windows with the WSL 2 backend, where do you cap the memory Docker Desktop's VM can use?"
options:
  - text: "In `.wslconfig`, WSL's own configuration file"
    correct: true
  - "With the Memory slider in Settings > Resources"
  - "In `daemon.json`, with a `memory` key"
  - "It cannot be capped"
explain: "WSL 2 allocates memory on demand, and Docker Desktop's resource sliders only apply to the VMs it starts itself. WSL's global configuration sets the memory, CPU and swap of the WSL 2 VM."
```

```quiz
id: docker-users
question: "Why add only trusted users to the `docker-users` group on Windows?"
options:
  - text: "Its members can talk to com.docker.service, which runs as SYSTEM, so membership is equivalent to administrator rights"
    correct: true
  - "Its members can uninstall Docker Desktop"
  - "Its members can see other users' containers"
  - "Its members are charged for a Docker subscription"
explain: "The all-users install's service performs privileged actions for anyone who can reach its named pipe, and the pipe is open to docker-users."
```

```quiz
id: vmm-choice
question: "On an Apple silicon Mac, you need `linux/amd64` images to run fast. Which VMM keeps that working?"
options:
  - text: "Apple Virtualization framework, with Rosetta turned on"
    correct: true
  - "Docker VMM"
  - "HyperKit"
  - "QEMU"
explain: "Docker VMM does not support Rosetta, so amd64 containers run emulated. HyperKit is for Intel Macs and deprecated, and QEMU is the VMM on Linux."
```

```command
id: sdk-host
question: "On Linux with Docker Desktop, an SDK fails with `Cannot connect to the Docker daemon at unix:///var/run/docker.sock`. Set `DOCKER_HOST` for this shell to the socket in the `desktop-linux` context, read with `docker context inspect`."
accept:
  - export DOCKER_HOST=$(docker context inspect desktop-linux --format '{{ .Endpoints.docker.Host }}')
  - export DOCKER_HOST=$(docker context inspect desktop-linux --format '{{.Endpoints.docker.Host}}')
  - export DOCKER_HOST="$(docker context inspect desktop-linux --format '{{ .Endpoints.docker.Host }}')"
  - export DOCKER_HOST=$(docker context inspect desktop-linux -f '{{ .Endpoints.docker.Host }}')
pattern: '^export DOCKER_HOST="?\$\(docker context inspect desktop-linux (--format|-f)[ =]["'']\{\{ ?\.Endpoints\.docker\.Host ?\}\}["'']\)"?$'
placeholder: export DOCKER_HOST=…
```

## Practice

```checklist
id: read-your-desktop
title: Read your own Docker Desktop
intro: "In a terminal on the machine that runs Docker Desktop, not in the sandbox."
items:
  - id: version
    text: "Run `docker version` and find the `Server: Docker Desktop …` line, the Engine's `OS/Arch`, and the client's `Context`."
  - id: which
    text: "Run `which -a docker` (or `where.exe docker` on Windows) and check whether the first `docker` is the one Docker Desktop ships."
  - id: info
    text: "Run `docker info` and compare `CPUs` and `Total Memory` with Settings > Resources, and with your machine's real cores and memory."
  - id: context
    text: "Run `docker context ls`, find the `*`, and read the socket or pipe the current context points at."
  - id: processes
    text: "On a Mac, list the `com.docker.*` processes with `ps`, and find the one that runs as root; on Windows, run `wsl.exe -l -v` and find `docker-desktop`."
  - id: log
    text: "On a Mac, read the last start in `com.docker.virtualization.log` and find the memory, the CPUs and the two disks."
```

```mistakes Common mistakes
- **Reading `docker info` as facts about your laptop.** Its CPUs, memory, kernel and paths are the VM's.
- **Mixing a package manager's CLI with Docker Desktop's.** The first `docker` on the PATH wins; an old one lacks new commands and flags.
- **Expecting images from a Linux host's Docker Engine in Docker Desktop.** Desktop has its own Engine in its own VM, and its own context.
- **Setting memory with the sliders on WSL 2.** WSL 2 ignores them; use `.wslconfig`.
- **Bind mounting `/mnt/c/...` from WSL.** Keep projects in the Linux file system for speed and file change events.
- **Adding users to `docker-users` casually.** It grants what an administrator has.
- **Assuming root in a container is harmless because of the VM.** It protects the host, not the Engine and the other containers inside the VM.
```
