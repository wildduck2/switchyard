---
id: containerd-directly
title: containerd without Docker
summary: "Below dockerd sits containerd, which manages images, snapshots and running tasks for anyone who asks. Look at Docker's containers through containerd's own client, run one of your own that Docker never sees, and stop one of Docker's from below."
minutes: 14
objectives:
  - Find Docker's containers, tasks, images and snapshots in containerd's moby namespace
  - Import an image into a namespace of your own and run a container there with ctr
  - Explain what containerd leaves to dockerd, such as networking and names
  - Kill a Docker container's task through containerd and see Docker react
sources:
  - title: containerd
    url: https://containerd.io/docs/
  - title: containerd namespaces
    url: https://github.com/containerd/containerd/blob/main/docs/namespaces.md
  - title: containerd image store
    url: https://docs.docker.com/engine/storage/containerd/
resources:
  - title: "Getting started with containerd"
    url: https://github.com/containerd/containerd/blob/main/docs/getting-started.md
    kind: guide
    note: "Installing containerd on its own, with runc and CNI plugins, and a first ctr session."
  - title: "nerdctl"
    url: https://github.com/containerd/nerdctl
    kind: tool
    note: "A Docker-compatible CLI for containerd, with networking, Compose and rootless mode, and no dockerd."
  - title: "crictl"
    url: https://github.com/kubernetes-sigs/cri-tools
    kind: tool
    note: "The client Kubernetes nodes use to inspect containerd through the CRI, the interface the kubelet speaks."
---

## A daemon under the daemon

The engine lesson found containerd running as dockerd's child. It is a daemon in its own right, used directly by Kubernetes, by BuildKit and by tools like nerdctl, and it keeps its own records of four things:

| Object | What it is | Docker's equivalent |
| --- | --- | --- |
| **Image** | A name pointing at a manifest or index in the content store | `docker image ls` |
| **Snapshot** | One filesystem layer, unpacked, stacked by parent | Image layers and a container's writable layer |
| **Container** | Metadata: which image, which snapshot, which OCI spec | The configuration half of a container |
| **Task** | A container's running process, started through a shim | The running half: `docker ps` |

Splitting container from task is containerd's own idea: a container is only a definition until a task runs it.

`ctr` is containerd's debugging client. It speaks containerd's API directly and has no opinions, which makes it good for seeing what is there and bad for daily use.

## Namespaces

Everything in containerd lives in a **namespace**, so that clients sharing one daemon do not see each other's objects. These are not kernel namespaces, only labels in containerd's database. Docker uses `moby`; Kubernetes uses `k8s.io`.

```sh
ctr namespaces ls
docker run -d --name web nginx:alpine
ctr -n moby containers ls
ctr -n moby tasks ls
```

```console
NAME LABELS
moby
CONTAINER                                                           IMAGE                             RUNTIME
98d98687e23df06d52e62199b3e375ae16c5c77cbdeb82bd0a04baf9b0f606a7    docker.io/library/nginx:alpine    io.containerd.runc.v2
TASK                                                                PID     STATUS
98d98687e23df06d52e62199b3e375ae16c5c77cbdeb82bd0a04baf9b0f606a7    4248    RUNNING
```

containerd knows `web` only by its full ID. The name, the network, the published ports and the restart policy are all dockerd's; containerd holds the process and its filesystem.

```tip Why ctr finds this containerd
A host's containerd service listens on `/run/containerd/containerd.sock`, where `ctr` looks by default. Docker's own containerd listens under `/var/run/docker/containerd/` instead, and the sandbox's `ctr` is set up to use it. On a host where Docker uses the system's containerd, both are the same.
```

### Images and snapshots

With the containerd image store, Docker's images are containerd images, in `moby`:

```sh
ctr -n moby images ls
ctr -n moby snapshots tree
```

```console
REF                             TYPE                                    DIGEST            SIZE     PLATFORMS
docker.io/library/alpine:latest application/vnd.oci.image.index.v1+json sha256:294b683c… 4.0 MiB  linux/386,linux/amd64,…
docker.io/library/nginx:alpine  application/vnd.oci.image.index.v1+json sha256:df221db8… 25.0 MiB linux/386,linux/amd64,…
 sha256:1b349a3334531b575b01d409540dd8aca14ef29abddacd50f36643d7c949db4b
  \_ sha256:987888117df6d1331c8d6fc1f83878533473f1f79684e32d6cf660dd880ded7c
    \_ sha256:1159e80dfbf9d2ec7273b29741112b7993fdf717051744bc80b43d000a1545cb
      …
                \_ 98d98687e23df06d52e62199b3e375ae16c5c77cbdeb82bd0a04baf9b0f606a7-init
                  \_ 98d98687e23df06d52e62199b3e375ae16c5c77cbdeb82bd0a04baf9b0f606a7
```

The tree is the overlay stack from the overlayfs lesson, as containerd records it. Each image snapshot is named by its **chain ID**, a hash of its layer and every layer below it, so two images built on the same base share the base's snapshot: `alpine`'s single layer is the root that `nginx:alpine` grows from. At the tips are the container's `-init` layer and its writable layer, both named after its ID.

```quiz
id: containerd-objects
question: In containerd, what is the difference between a container and a task?
options:
  - text: A container is the stored definition, and a task is a running process created from it
    correct: true
  - text: A task is a container that belongs to a Kubernetes pod
  - text: A container runs in the moby namespace, a task in any other
    why: Both exist in every namespace. ctr lists them with containers ls and tasks ls.
  - text: They are the same object under two names
explain: A container can exist without a task. `ctr run` creates both; `ctr containers create` and `ctr tasks start` do it in two steps.
```

## A container Docker never sees

Namespaces keep clients apart, so a container in a namespace of your own is invisible to Docker. First the image: `lab` is empty, and rather than pulling, `docker save` can hand over what Docker already has. The layers are already in containerd's content store, so the import only records the name:

```sh
docker save alpine | ctr -n lab images import -
ctr -n lab run -d --null-io docker.io/library/alpine:latest hello sleep 3000
ctr -n lab tasks ls
docker ps --format '{{.Names}}'
```

```console
docker.io/library/alpine:latest    saved
Importing    elapsed: 0.4 s    total:   0.0 B    (0.0 B/s)
TASK     PID     STATUS
hello    4483    RUNNING
web
```

`ctr run` wants the image's full reference, `docker.io/library/alpine:latest`, because Docker's shorthand `alpine` is Docker's convention, not containerd's. `--null-io` gives the task no input or output at all: without it, a detached `ctr run` still ties the task to your terminal while ctr runs, and can swallow a line you type ahead.

The container is as real as Docker's, with its own shim and cgroup:

```sh
ps -o pid,ppid,args | grep 'namespace lab'
cat /proc/$(ctr -n lab tasks ls | awk '$1=="hello"{print $2}')/cgroup
```

```console
 4459     1 /usr/local/bin/containerd-shim-runc-v2 -namespace lab -id hello -address /var/run/docker/containerd/containerd.sock
0::/lab/hello
```

What it lacks is everything dockerd adds. There are no logs: `docker logs` is dockerd collecting a container's output, and with ctr you choose where it goes, as in `--log-uri file:///root/lab/ctr/hello.log`. And its network namespace has only loopback in it, since containerd does no networking: in Docker, dockerd's libnetwork creates the veth pair and the bridge, and in Kubernetes, CNI plugins do.

```sh
ctr -n lab tasks exec --exec-id look hello ip route
ctr -n lab tasks exec --exec-id look hello hostname
```

The route table is empty and the hostname is the node's, copied when its UTS namespace was made. `tasks exec` needs an `--exec-id` of your choosing to name the extra process.

```task
id: lab-hello
title: Run it with ctr
goal: "Start a container **hello** in the containerd namespace **lab**, from Docker's `alpine` image, running `sleep 3000` in the background with a memory limit of **64 MiB**. Docker should know nothing about it."
hints:
  - "`docker save alpine | ctr -n lab images import -` brings the image across."
  - "`ctr run --help` lists the limits; `--memory-limit` takes bytes."
  - "`--null-io` keeps a detached task off your terminal."
setup: |
  docker pull -q alpine >/dev/null
  ctr -n lab tasks rm -f hello >/dev/null 2>&1
  ctr -n lab containers rm hello >/dev/null 2>&1
  true
checks:
  - name: The task hello is running in lab
    run: ctr -n lab tasks ls | awk '$1 == "hello" {print $3}'
    expect: RUNNING
  - name: It runs sleep 3000 from alpine
    run: ctr -n lab containers info hello | jq -r '"\(.Image) \(.Spec.process.args | join(" "))"'
    expect: docker.io/library/alpine:latest sleep 3000
  - name: Its cgroup allows 64 MiB
    run: cat /sys/fs/cgroup/lab/hello/memory.max
    expect: "67108864"
  - name: Docker does not list it
    run: docker ps -a --format '{{.Names}}' | grep -cx hello
    expect: "0"
solution: |
  docker save alpine | ctr -n lab images import -
  ctr -n lab run -d --null-io --memory-limit 67108864 docker.io/library/alpine:latest hello sleep 3000
```

## Pulling the rug from under Docker

dockerd does not watch its containers' processes itself; it subscribes to containerd's events. So a task that containerd stops is a container Docker sees stop:

```sh
ctr -n moby tasks kill -s KILL $(docker inspect -f '{{.Id}}' web)
docker ps -a --format '{{.Names}} {{.Status}}'
```

```console
web Exited (137) Less than a second ago
```

`docker events` shows a `die` with no `kill` before it, because Docker never sent a signal. The same holds for the other direction: `docker stop` and `docker kill` go through containerd's API to the shim, which delivers the signal.

```quiz
id: ctr-network
question: "A container started with `ctr run` cannot reach the internet, and `ip route` inside it is empty. Why?"
options:
  - text: containerd does not set up networking; dockerd or a CNI plugin does that for their containers
    correct: true
  - text: ctr containers are always rootless
  - text: The image has no network tools
    why: The route table is empty whatever the image holds.
  - text: containerd blocks outbound traffic by default
explain: "`ctr run` makes an empty network namespace, or shares the node's with `--net-host`. Wiring it up is left to the layer above: libnetwork in Docker, CNI plugins in Kubernetes and nerdctl."
```

```task
id: kill-from-below
title: Stop a Docker container from below
goal: "Container **web** is Docker's and running. Stop it by killing its task through containerd with `ctr`, so that Docker never sends it a signal."
hints:
  - "containerd knows it by its full ID, in the `moby` namespace."
setup: |
  mkdir -p /root/lab/ctr
  docker rm -f web >/dev/null 2>&1
  docker run -d --name web nginx:alpine >/dev/null
  date +%s > /root/lab/ctr/since
checks:
  - name: web has exited, killed by SIGKILL
    run: docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' web
    expect: exited 137
    within: 10
  - name: Docker sent it no signal
    run: docker events --since "$(cat /root/lab/ctr/since)" --until "$(date +%s)" --filter container="$(docker inspect -f '{{.Id}}' web)" --filter event=kill --format x | wc -l
    expect: "0"
solution: ctr -n moby tasks kill -s KILL $(docker inspect -f '{{.Id}}' web)
```

## Where else containerd runs

containerd is the runtime under most container platforms, each in its own namespace and through its own client:

| Client | Namespace | Used for |
| --- | --- | --- |
| dockerd | `moby` | Docker Engine |
| kubelet, through the CRI | `k8s.io` | Kubernetes nodes; `crictl` inspects them |
| nerdctl | `default` | A Docker-like CLI straight on containerd |
| BuildKit | `buildkit` | Builds, when it runs on containerd |

What you learned with ctr carries over: on a Kubernetes node, `ctr -n k8s.io tasks ls` lists the same processes that `crictl ps` shows with pod names added.

```mistakes Common mistakes
- **Looking in the wrong namespace.** `ctr containers ls` without `-n` lists `default`, which is empty on a Docker host. Docker's are in `moby`.
- **Using Docker's short image names.** `ctr` wants `docker.io/library/alpine:latest`, not `alpine`.
- **Removing Docker's containers with ctr.** Docker keeps its own records of every container; deleting one under it leaves dockerd confused. Look with ctr, change with docker.
```
