---
id: desktop-features
title: Built-in features
summary: "Docker Desktop is more than an Engine in a VM. It stores images with containerd, runs a Kubernetes cluster with kubeadm or kind at the press of a button, gives Windows containers NVIDIA GPUs, opens a debug shell in any container or image with Docker Debug, attaches USB devices over USB/IP, and shows containers, images, volumes, builds and logs in its dashboard. See each one with the commands that drive it, and what it costs or leaves out."
minutes: 20
objectives:
  - Explain what the containerd image store adds, and what switching stores does to your images
  - Turn on Kubernetes with kubeadm or kind, and read its status and images from the Desktop CLI
  - Run GPU containers on Windows, and open a debug shell with Docker Debug
  - Attach a USB device with USB/IP, and know which Desktop features are deprecated
  - Find your containers, images, volumes, builds and logs in the dashboard
sources:
  - title: containerd image store
    url: https://docs.docker.com/desktop/features/containerd/
  - title: Explore the Kubernetes view
    url: https://docs.docker.com/desktop/use-desktop/kubernetes/
  - title: GPU support in Docker Desktop for Windows
    url: https://docs.docker.com/desktop/features/gpu/
  - title: docker debug
    url: https://docs.docker.com/reference/cli/docker/debug/
  - title: Using USB/IP with Docker Desktop
    url: https://docs.docker.com/desktop/features/usbip/
  - title: Wasm workloads
    url: https://docs.docker.com/desktop/features/wasm/
  - title: Use the Docker Desktop CLI
    url: https://docs.docker.com/desktop/features/desktop-cli/
  - title: Explore the Containers view
    url: https://docs.docker.com/desktop/use-desktop/container/
  - title: Explore the Builds view
    url: https://docs.docker.com/desktop/use-desktop/builds/
  - title: Explore the Logs view
    url: https://docs.docker.com/desktop/use-desktop/logs/
resources:
  - title: Docker Desktop CLI reference
    url: https://docs.docker.com/reference/cli/docker/desktop/
    kind: reference
    note: "Every docker desktop subcommand with its flags."
  - title: jiegec/usbip
    url: https://github.com/jiegec/usbip
    kind: tool
    note: "The USB/IP server the docs use to share an emulated keyboard with Docker Desktop's VM."
  - title: NVIDIA CUDA on WSL
    url: https://developer.nvidia.com/cuda/wsl
    kind: guide
    note: "The NVIDIA drivers that GPU paravirtualization on WSL 2 needs."
---

## The containerd image store

The image store is the part of the Engine that pulls, pushes and keeps images. Docker Desktop 4.34 and later use containerd's image store by default, and `docker info` says so:

```console
$ docker info
…
 Storage Driver: overlayfs
  driver-type: io.containerd.snapshotter.v1
…
```

`driver-type: io.containerd.snapshotter.v1` means images are kept by a containerd snapshotter, here `overlayfs`. With the older, classic store, the line would read `Storage Driver: overlay2`, with no driver type. The containerd store adds what the classic one cannot do:

- **Image indexes.** Multi-platform images and images with attestations, such as SBOMs and provenance, can be built, loaded and kept locally, as [[multi-platform-and-cache]] and [[supply-chain-security]] did.
- **Other snapshotters**, such as stargz for lazy pulling, where a container starts before the whole image has downloaded, or nydus and dragonfly for peer-to-peer distribution.

With the classic store, a multi-platform build with the default builder fails, and the docs show the error:

```console
$ docker build --platform=linux/amd64,linux/arm64 .
[+] Building 0.0s (0/0)
ERROR: Multi-platform build is not supported for the docker driver.
Switch to a different driver, or turn on the containerd image store, and try again.
Learn more at https://docs.docker.com/go/build-multi-platform/
```

The store is switched in **Settings > General > Use containerd for pulling and storing images**. The two stores are separate: after a switch, images and containers of the other store stay on disk but disappear from `docker image ls` and `docker ps -a` until you switch back. [[under-the-hood]] explains how the containerd store keeps images.

## Kubernetes

Docker Desktop can run a Kubernetes cluster in containers in its VM, for testing deployments locally. In the dashboard, the **Kubernetes** view has **Create cluster**, which asks for a provisioner:

| | kubeadm | kind |
| --- | --- | --- |
| Nodes | one | one or more |
| Kubernetes version | set by Docker Desktop | you choose |
| Time to start | about 1 minute | about 30 seconds |
| Covered by Enhanced Container Isolation | no: it runs, unprotected | yes: nodes run as unprivileged containers |
| Works with the containerd image store | yes | yes |
| Works with the classic image store | yes | no |

kind is the newer provisioner; [[docker-to-kubernetes]] used kind directly, and this is the same tool managed by Docker Desktop. **Show system containers (advanced)** makes the cluster's containers visible to `docker ps`.

Creating the cluster generates certificates and the cluster's configuration, downloads its images, boots it, and installs controllers for networking and storage. It also installs `kubectl`: at `/usr/local/bin/kubectl` on Mac, and on Windows at `C:\Program Files\Docker\Docker\resources\bin\kubectl.exe` for an all-users install or `%LOCALAPPDATA%\Programs\DockerDesktop\resources\bin\kubectl.exe` for a per-user install. If a `kubectl` from Homebrew conflicts with it, the docs say to remove `/usr/local/bin/kubectl`. Docker Desktop for Linux does not include `kubectl`; install it yourself at `/usr/local/bin/kubectl`. The kubeconfig context is named `docker-desktop`:

```console
$ kubectl config use-context docker-desktop
$ kubectl get nodes
```

The Desktop CLI reports on the cluster, in Docker Desktop 4.44 and later:

```console
$ docker desktop kubernetes --help
Usage:  docker desktop kubernetes COMMAND

Manage Kubernetes

Commands:
  images        List Kubernetes images used by Docker Desktop
  reset-cluster Reset the Kubernetes cluster managed by Docker Desktop
  status        Get the status of the Kubernetes cluster managed by Docker Desktop

Run 'docker desktop kubernetes COMMAND --help' for more information on a command.
$ docker desktop kubernetes status
Field               Value
ID:                 ab77bd9d
State:              disabled
Mode:               kind
Node Count:         1
Version:            1.36.1
Progress Message:   Kubernetes is stopped
Error:              None
```

On this Mac the cluster is configured but stopped: `State: disabled`, `Progress Message: Kubernetes is stopped`. `Mode: kind` is the provisioner, `Node Count: 1` the number of nodes, and `Version: 1.36.1` the Kubernetes version it would run. `Error: None` is where a failed start explains itself.

The images a cluster needs come from Docker Hub, and the Desktop CLI lists them for the installed version:

```console
$ docker desktop kubernetes images
Mode                Repo                Name                                    Tag
kind                docker              desktop-containerd-registry-mirror      v0.0.4
kind                docker              desktop-cloud-provider-kind             v0.6.0
kind                envoyproxy          envoy                                   v1.36.7
kind                kindest             node                                    
kubeadm             docker              desktop-kubernetes                      kubernetes-v1.36.1-cni-v1.9.1-critools-v1.35.0-cri-dockerd-v0.3.25-1-debian
kubeadm             docker              desktop-storage-provisioner             v4.0
kubeadm             docker              desktop-vpnkit-controller               v4.0
kubeadm             docker              desktop-kubernetes-etcd                 3.6.8-0
kubeadm             docker              desktop-kubernetes-coredns              v1.14.2
kubeadm             docker              desktop-kubernetes-pause                3.10.2
kubeadm             docker              desktop-kubernetes-apiserver            v1.36.1
kubeadm             docker              desktop-kubernetes-controller-manager   v1.36.1
kubeadm             docker              desktop-kubernetes-scheduler            v1.36.1
kubeadm             docker              desktop-kubernetes-proxy                v1.36.1
```

- **kind** needs `kindest/node`, one container per node, whose tag is empty here because it depends on the Kubernetes version you choose; `envoyproxy/envoy`; `docker/desktop-cloud-provider-kind`, which gives `LoadBalancer` Services an address; and `docker/desktop-containerd-registry-mirror`.
- **kubeadm** runs each control-plane component from its own `docker/desktop-kubernetes-*` image, all at `v1.36.1`, plus etcd, CoreDNS and the pause image. `desktop-kubernetes`'s tag lists the versions of Kubernetes, the CNI plugins, the CRI tools and `cri-dockerd` inside it.
- `--format json` prints the same list as JSON, grouped by provisioner: a `kind` array and a `kubeadm` array of objects with `name`, `repo` and `tag`.

Where Docker Hub is blocked, an administrator mirrors these images, with the same tags, to another registry, and sets `KubernetesImagesRepository` in Settings Management to its `registry/namespace`: with `my-registry:5000/kind-images`, kind's node image is pulled as `my-registry:5000/kind-images/node:<tag>`.

Clusters are not upgraded with Docker Desktop. To move to a newer Kubernetes, and to clear a cluster that misbehaves, reset it: **Reset cluster** in **Settings > Kubernetes**, or `docker desktop kubernetes reset-cluster`. Resetting deletes every workload in it. **Stop** in the Kubernetes view removes the cluster's containers and `/usr/local/bin/kubectl`. If Kubernetes does not start, check that the VM has enough CPU and memory in **Settings > Resources**. If `kubectl` returns errors, check that its context is `docker-desktop`.

```quiz
id: kind-or-kubeadm
question: "You need a three-node cluster at a specific Kubernetes version, and your organization enforces Enhanced Container Isolation. Which provisioner?"
options:
  - text: "kind"
    correct: true
  - "kubeadm"
  - "Either; they only differ in speed"
  - "Neither; Docker Desktop's Kubernetes is single-node"
explain: "Only kind supports several nodes, a version choice and ECI. kubeadm is single-node, its version is fixed by Docker Desktop, and ECI does not cover it."
```

```quiz
id: switch-store
question: "You clear Use containerd for pulling and storing images and apply. What happens to the images you pulled?"
options:
  - text: "They stay on disk but are hidden until you switch back"
    correct: true
  - "They are converted to the classic store"
  - "They are deleted"
  - "They are pushed to Docker Hub first"
explain: "The two stores are separate. Each keeps its images and containers, and only the active one is shown."
```

## GPUs

On Windows with the WSL 2 backend, containers can use an NVIDIA GPU through GPU paravirtualization. It needs an NVIDIA GPU, an up-to-date Windows 10 or 11, NVIDIA's drivers for WSL 2, and the latest WSL kernel from `wsl --update`. The docs check it with a CUDA sample:

```console
$ docker run --rm -it --gpus=all nvcr.io/nvidia/k8s/cuda-sample:nbody nbody -gpu -benchmark
```

`--gpus=all` gives the container every GPU, as on Linux with the NVIDIA toolkit in [[configuring-containers]]. `nbody -gpu -benchmark` runs an n-body simulation on the GPU and prints the GPU's name and the interactions per second it reached. GPU support in Docker Desktop is available only on Windows with WSL 2. On the Mac in this lesson, `docker info` lists a CDI device instead, `cdi: docker.com/gpu=webgpu`, which Docker Desktop's AI features use.

## Docker Debug

Slim images have no shell, so `docker exec -it app sh` fails on them. `docker debug` opens a shell in any container or image anyway, with its own toolbox:

```console
$ docker debug --help
Usage:  docker debug [OPTIONS] COMMAND

Get an enhanced shell with additional tools into any container or image

Options:
  -c, --command string   Evaluate the specified commands instead, passing
                         additional positional arguments through $argv.
      --host string      Daemon docker socket to connect to. E.g.:
                         'ssh://root@example.org',
                         'unix:///some/path/docker.sock'
      --preserve-user    Running containers only: Use same user as the
                         running container. Default is root.
      --privileged       Running containers only: Give privileges to the
                         shell (all capabilities).
      --shell shell      Select a shell. Supported: "bash", "fish",
                         "zsh", "auto". (default auto)
      --version          Display version of the docker-debug plugin

Commands:
  docker-cli-plugin-hooks 

Run 'docker debug COMMAND --help' for more information on a command.
```

- **The target** is a container, running or stopped, or an image, which `docker debug` pulls like `docker run` would.
- **`-c`** runs commands and exits, for scripts, instead of an interactive shell.
- **`--shell`** picks bash, fish or zsh; `auto` detects one.
- **`--host`** debugs on another Engine, for example over `ssh://`.
- **`--preserve-user`** and **`--privileged`**, for running containers only, run the shell as the container's user instead of root, or with every capability.

The toolbox lives in `/nix`, which the container and image never see. It has `vim`, `nano`, `htop`, `curl` and more, and four built-in commands: `install` and `uninstall` add or remove any Nix package from search.nixos.org, and the addition stays in your toolbox for every later session; `entrypoint` prints, lints or runs the image's entrypoint and command; and `builtins` lists them. What happens to changes depends on the target:

- **An image or a stopped container**: every change is discarded when you leave the shell.
- **A running or paused container**: file changes are made in the container, so `vim /usr/share/nginx/html/index.html` in an nginx container changes the page it serves.

The docs' first example is `hello-world`, an image with a single binary and no shell: `docker debug hello-world` gives a prompt, `docker >`, where `ls` shows `dev etc hello nix proc sys` and `/hello` runs the binary. In the dashboard, **Debug mode** on a container's page, or **Settings > General > Enable Docker Debug by default**, replaces the **Exec** tab with a **Debug** tab that does the same. [[debugging]] compares it with `docker exec` and the other ways into a container.

## USB devices with USB/IP

A container on Docker Desktop cannot see the host's USB devices directly, since they belong to the host, not the VM. USB/IP carries a USB device over the network, and Docker Desktop's VM includes its tools and drivers for many common devices:

```console
$ docker run --rm --privileged --pid=host --entrypoint nsenter switchyard-sandbox-docker:e97e7db6e0bb -t 1 -m -- sh -c 'which usbip; usbip version; usbip list -r host.docker.internal; echo "exit $?"'
/usr/sbin/usbip
usbip (usbip-utils 2.0)
usbip: error: could not connect to host.docker.internal:3240: System error
exit 1
```

The container is privileged and shares the VM's PID namespace, and `nsenter -t 1 -m` runs the rest in the mount namespace of the VM's init, where `usbip` lives. `usbip list -r host.docker.internal` asks a USB/IP server on the host, on port 3240, for its devices; with no server running on this Mac, it cannot connect. The docs' procedure:

1. Run a USB/IP server on the host. The docs use `jiegec/usbip` and its emulated keyboard: `env RUST_LOG=info cargo run --example hid_keyboard`.
2. Start `docker run --rm -it --privileged --pid=host alpine`, and inside it run `nsenter -t 1 -m`.
3. `usbip list -r host.docker.internal` lists the host's exportable devices, such as `0-0-0`.
4. `usbip attach -r host.docker.internal -d 0-0-0` attaches it; the keyboard then appears in the VM, as `event0` in `/dev/input/`.
5. Give it to another container with `--device`, for example `--device=/dev/input/event0`.

The first container stays privileged, so use it only for this, and exit it when the device is attached.

## Other features

- **Rosetta** runs `linux/amd64` containers on Apple silicon through Apple's translator, shared into the VM as the `ROSETTA` share in the file-sharing lesson's VM mounts showed. It is turned on in **Settings > General** and needs the Apple Virtualization framework.
- **Wasm workloads** ran WebAssembly modules as containers with runtimes such as `io.containerd.wasmedge.v1`, `io.containerd.wasmtime.v1` and `io.containerd.spin.v2`, chosen with `docker run --runtime`, after turning on the containerd store and **Enable Wasm** in **Settings > Features in development**. They are **deprecated** and will be removed; do not start new work on them.
- **Docker Model Runner** runs AI models locally for `docker model`. `docker desktop enable model-runner` turns it on and sets its options:

```console
$ docker desktop enable model-runner --help
Usage:  docker desktop enable model-runner [OPTIONS]

Enable and manage Docker Model Runner settings used by 'docker model'

Options:
      --cors strings       CORS configuration: 'all', 'none', or a
                           comma-separated list of allowed origins.
                           Applies to Docker Model Runner HTTP connections.
      --tcp port[=12434]   Set TCP port for HTTP connection (1-65535).
                           (default 12434)
```

`--tcp` exposes its HTTP API on a host port, 12434 by default, and `--cors` sets which web origins may call it from a browser. `docker desktop disable model-runner` turns it off again.

## The dashboard

The dashboard shows the same objects as the CLI, with some actions the CLI does not have:

| View | What you find there |
| --- | --- |
| **Containers** | Every container, with CPU and memory use. A container's page has **Logs**, **Inspect**, **Bind mounts**, **Exec** or **Debug**, **Files** to browse and edit its file system, and **Stats**. |
| **Images** | Local images, with run, pull, push and remove, and a Docker Scout analysis. |
| **Volumes** | Volumes with the containers using them and their files. **Clone**, **Empty**, **Import**, and **Export** to a file, an image, Docker Hub, or cloud storage with Docker Business; the backup lesson uses them. |
| **Builds** | The build history of every builder, with timing (real time, accumulated time, cache use, parallel execution), dependencies, arguments, secrets used, outputs, the Dockerfile with errors, logs, and traces for Jaeger. **Import builds** loads build records made elsewhere, such as in CI. |
| **Logs** | One live stream of every container's and recent build's logs, with search, filters you can save as presets, **Export** (4.77 and later) and **Clear logs** (4.79 and later). |
| **Kubernetes** | The cluster, with a namespace selector and live Pods, Services and Deployments. |

**Settings > Builders** lists your builders. Expanding an active one shows its BuildKit version, status, driver type, capabilities and platforms, disk use and endpoint address. The tab selects the default builder, removes builders, and starts and stops `docker-container` builders; creating one is done with `docker buildx create`, as in [[multi-platform-and-cache]].

```command
id: k8s-status
question: "Print the status of Docker Desktop's Kubernetes cluster from a terminal."
accept:
  - docker desktop kubernetes status
pattern: '^docker desktop kubernetes status$'
placeholder: docker desktop …
```

```command
id: debug-cmd
question: "Without an interactive shell, list the root folder of the stopped container `api` with Docker Debug."
accept:
  - docker debug -c ls api
  - docker debug -c "ls /" api
  - docker debug -c 'ls /' api
  - docker debug --command ls api
  - docker debug -c "ls" api
pattern: '^docker debug (-c|--command)[ =]("ls( /)?"|''ls( /)?''|ls) api$'
placeholder: docker debug …
```

## Practice

```checklist
id: features-on-your-machine
title: Features on your machine
intro: "On the machine that runs Docker Desktop, not in the sandbox."
items:
  - id: store
    text: "Check `driver-type` in `docker info`, and find the containerd setting in Settings > General."
  - id: k8s
    text: "Run `docker desktop kubernetes status` and `docker desktop kubernetes images`, and match the images to the provisioner."
  - id: cluster
    text: "If you have the memory, create a kind cluster from the Kubernetes view, run `kubectl get nodes` in the `docker-desktop` context, then stop it."
  - id: debug
    text: "Run `docker debug hello-world`, list `/`, and leave; then start it again and check that nothing you did stayed."
  - id: builds
    text: "Build any image and open it in the Builds view: find its real time, cache use and Dockerfile."
  - id: logs
    text: "Open the Logs view, filter to one container, and save the filter as a preset."
```

```mistakes Common mistakes
- **Switching image stores and thinking images are gone.** They are hidden in the inactive store; switch back to see them.
- **Expecting Docker Desktop to upgrade Kubernetes.** Reset the cluster to get the new version.
- **Choosing kubeadm under ECI.** It runs unprotected; use kind.
- **Running `docker exec` into a distroless container.** Use `docker debug`.
- **Editing files with Docker Debug in a running container by accident.** Changes there are real; only images and stopped containers are thrown away.
- **Expecting GPU containers on a Mac.** Docker Desktop's GPU support is for NVIDIA GPUs on Windows with WSL 2.
- **Starting new work on Wasm workloads.** They are deprecated.
```
