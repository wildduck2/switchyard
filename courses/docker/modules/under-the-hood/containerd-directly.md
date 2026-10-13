---
id: containerd-directly
title: containerd without Docker
summary: "Below dockerd sits containerd, which manages images, content, snapshots, containers and tasks for anyone who asks. Read Docker's containers through ctr (the record, the runtime options, the snapshots, the lease), watch the events dockerd causes, stop and pause a container from below, and run containers of your own that Docker never sees, with containerd's defaults instead of Docker's."
minutes: 35
objectives:
  - "Point ctr at Docker's containerd and find Docker's containers, tasks, images, snapshots and leases in the moby namespace"
  - "Read a Docker container's containerd record: labels, runtime options, and why it has no snapshot"
  - "Follow the containerd events of a docker run and docker stop, and explain why stopped containers have no containerd container"
  - "Kill and pause a Docker container's task through containerd and see Docker react, including its restart policy"
  - "Import an image into a namespace of your own and run, exec into and log a container there with ctr"
  - "Compare containerd's default spec with Docker's: namespaces, seccomp, hostname, DNS files, swap"
  - "Empty and remove a containerd namespace"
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
  - title: "containerd: runc shim options"
    url: https://github.com/containerd/containerd/blob/v2.3.5/api/types/runc/options/oci.proto
    kind: reference
    note: "The Options message decoded above: binary_name, root, systemd_cgroup and the rest."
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

*The Engine's moving parts* found containerd running beside dockerd. It is a daemon in its own right, used directly by Kubernetes, by BuildKit and by tools like nerdctl, and it keeps its own records of four things:

| Object | What it is | Docker's equivalent |
| --- | --- | --- |
| **Image** | A name pointing at a manifest or index in the content store | `docker image ls` |
| **Snapshot** | One filesystem layer, unpacked, stacked by parent | Image layers and a container's writable layer |
| **Container** | Metadata: which image, which snapshot, which OCI spec, which runtime | The configuration half of a container |
| **Task** | A container's running process, started through a shim | The running half: `docker ps` |

A container is only a definition until a task runs it. `ctr` is containerd's debugging client: it speaks containerd's API directly and adds nothing, which makes it good for seeing what is there and bad for daily use.

### Which containerd

```console runnable
$ cat /usr/local/sbin/ctr; sudo ls -l /var/run/docker/containerd/containerd.sock; sudo ls /run/containerd 2>&1
#!/bin/sh
# dockerd runs its own containerd, with its socket under /var/run/docker. ctr looks in
# /run/containerd, where a host's containerd service listens, but a socket there would make
# dockerd use it instead of starting its own; so point ctr at dockerd's, unless told otherwise.
export CONTAINERD_ADDRESS="${CONTAINERD_ADDRESS:-/var/run/docker/containerd/containerd.sock}"
exec /usr/bin/ctr "$@"
srw-rw---- 1 root root 0 Oct  5 16:39 /var/run/docker/containerd/containerd.sock
s
```

- **`/usr/local/sbin/ctr`** is a wrapper in the sandbox. A host's containerd service listens on `/run/containerd/containerd.sock`, where `ctr` looks by default; dockerd's own containerd listens on **`/var/run/docker/containerd/containerd.sock`**, so the wrapper sets **`CONTAINERD_ADDRESS`** to it. `ctr --address` does the same for one command.
- **`srw-rw----`**: a Unix socket, for root only. The folders it sits in are root's too, so `ls` here and every `ctr` in this lesson run with `sudo`. `sudo` finds the wrapper first, because `/usr/local/sbin` leads its `PATH`.
- **`s`** in `/run/containerd`: only a directory for shim sockets, no `containerd.sock`. Its comment gives the reason: a socket there would make dockerd use that containerd instead of starting its own.

```console runnable
$ sudo ctr version | grep -v UUID; sudo ctr namespaces ls
Client:
  Version:  v2.3.5
  Revision: 1294c24a7da8e5a793ed378161673abe94118892
  Go version: go1.26.8

Server:
  Version:  v2.3.5
  Revision: 1294c24a7da8e5a793ed378161673abe94118892
NAME         LABELS
moby
moby_history
```

- **`v2.3.5`** for both **Client** and **Server**: `ctr` and the daemon it reached, with the same commit.
- **`moby`**, **`moby_history`**: the namespaces that exist.

## Namespaces

Everything in containerd lives in a **namespace**: "containerd offers a fully namespaced API so multiple consumers can all use a single containerd instance without conflicting with one another" (from the docs, containerd's `namespaces.md`). They are not kernel namespaces, only a key on every record: "It is important to note that namespaces, as implemented, is an administrative construct that is not meant to be used as a security feature. It is trivial for clients to switch namespaces." Docker uses **`moby`**. **`moby_history`** is BuildKit's, the builder inside dockerd: it serves build-history content with a fallback to its own namespace plus `_history` (from the source, BuildKit's `control/control.go`):

```go
	store := &roContentStore{c.opt.ContentStore.WithFallbackNS(c.opt.ContentStore.Namespace() + "_history")}
```

It is empty now (below).

With `web` running `nginx:alpine`:

```console runnable
$ id=$(docker inspect -f '{{.Id}}' web); sudo ctr containers ls; sudo ctr -n moby containers ls | sed "s/$id/<id>/"; sudo ctr -n moby tasks ls | sed "s/$id/<id>/"; docker inspect -f '{{.State.Pid}}' web
CONTAINER    IMAGE    RUNTIME
CONTAINER                                                           IMAGE                             RUNTIME
<id>    docker.io/library/nginx:alpine    io.containerd.runc.v2
TASK                                                                PID      STATUS
<id>    36155    RUNNING
36155
```

- **`CONTAINER IMAGE RUNTIME`** and nothing else: `ctr containers ls` without `-n` reads the namespace `default`. "If you do not provide a namespace, `ctr` client commands will all use the default namespace, which is simply named "`default`"" (from the docs). `CONTAINERD_NAMESPACE` changes that default.
- **`<id>  docker.io/library/nginx:alpine  io.containerd.runc.v2`** in `moby`: containerd knows `web` by its full ID only. The name, the network, the published ports and the restart policy are dockerd's. **`io.containerd.runc.v2`** is the runtime: the runc shim.
- **`<id>  36155  RUNNING`**: the task, with the same PID as **`36155`** from `docker inspect -f '{{.State.Pid}}'`.

### What containerd stores for a Docker container

```console runnable
$ id=$(docker inspect -f '{{.Id}}' web); sudo ctr -n moby containers info $id | jq -c 'del(.Spec)' | sed "s/$id/<id>/g"; sudo ctr -n moby containers info $id | jq -c '.Spec | {args: .process.args, hostname, root, namespaces: [.linux.namespaces[].type], cgroupsPath: .linux.cgroupsPath}' | sed "s/$id/<id>/g"
{"ID":"<id>","Labels":{"com.docker/engine.bundle.path":"/var/run/docker/containerd/<id>"},"Image":"docker.io/library/nginx:alpine","Runtime":{"Name":"io.containerd.runc.v2","Options":{"type_url":"containerd.runc.v1.Options","value":"MgRydW5jOhwvdmFyL3J1bi9kb2NrZXIvcnVudGltZS1ydW5j"}},"SnapshotKey":"","Snapshotter":"","CreatedAt":"2026-10-05T17:32:41.98833255Z","UpdatedAt":"2026-10-05T17:32:41.98833255Z","Extensions":{},"SandboxID":""}
{"args":["/docker-entrypoint.sh","nginx","-g","daemon off;"],"hostname":"e06744f86f40","root":{"path":"/var/lib/docker/rootfs/overlayfs/<id>"},"namespaces":["mount","network","time","uts","pid","ipc","cgroup"],"cgroupsPath":"/docker/<id>"}
```

- **`"Labels":{"com.docker/engine.bundle.path":"/var/run/docker/containerd/<id>"}`**: one label, dockerd's own directory for the container (*The OCI specs, by hand*).
- **`"Image":"docker.io/library/nginx:alpine"`**: set "for metadata purposes only", as dockerd's start code says (from the source, `daemon/start.go`).
- **`"Runtime":{"Name":"io.containerd.runc.v2","Options":{…}}`**: the shim to use, with options for it encoded as protobuf (next).
- **`"SnapshotKey":""`**, **`"Snapshotter":""`**: no snapshot. dockerd mounts the root filesystem itself and hands containerd a path: **`"root":{"path":"/var/lib/docker/rootfs/overlayfs/<id>"}`**, the mount point from *Overlay filesystems by hand*.
- The spec: **`args`** from the image, **`hostname`** the short ID, seven **`namespaces`** including **`time`** and **`cgroup`**, and **`cgroupsPath`** **`/docker/<id>`**.

```console runnable
$ id=$(docker inspect -f '{{.Id}}' web); sudo ctr -n moby containers info $id | jq -r '.Runtime.Options.value' | python3 -c 'import sys, base64; print(base64.b64decode(sys.stdin.read()))'
b'2\x04runc:\x1c/var/run/docker/runtime-runc'
```

The options are a `containerd.runc.v1.Options` message. Decoded, **`2\x04runc`** is field 6, `binary_name`, 4 bytes, `runc`; **`:\x1c/var/run/docker/runtime-runc`** is field 7, `root`, 28 bytes ("runc root directory", from the source, containerd's `api/types/runc/options/oci.proto`). That is why `runc --root /var/run/docker/runtime-runc/moby list` finds Docker's containers (*A container from scratch*): runc's root, plus the namespace.

```console runnable
$ id=$(docker inspect -f '{{.Id}}' web); sudo ctr -n moby tasks ps $id; ps -o pid,ppid,args -p $(sudo ctr -n moby tasks ps $id | awk 'NR>1 {print $1}' | tr '\n' ',' | sed 's/,$//') | cut -c1-60
PID      INFO
36155    -
36212    -
36213    -
36214    -
36215    -
    PID    PPID COMMAND
  36155   36131 nginx: master process nginx -g daemon off;
  36212   36155 nginx: worker process
  36213   36155 nginx: worker process
  36214   36155 nginx: worker process
  36215   36155 nginx: worker process
```

- **`ctr tasks ps`**: the task's processes by node PID; **`INFO`** is empty (**`-`**) for each.
- **`36155 36131 nginx: master process`**: PID 1 of the container, whose parent **36131** is the shim; the four **`worker process`** lines are its children.

### Images, content and snapshots

With the containerd image store, Docker's images are containerd images, in `moby`:

```console runnable
$ sudo ctr -n moby images ls | tr -s ' ' | cut -d' ' -f1-5; sudo ctr -n moby images ls -q
REF TYPE DIGEST SIZE PLATFORMS
docker.io/library/alpine:3.22 application/vnd.oci.image.index.v1+json sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 3.9 MiB
docker.io/library/busybox:latest application/vnd.oci.image.index.v1+json sha256:fd7dc98638c8e305f4dc34e979f1c0fdfdcaeb0fbf8fcff77ae834b6da3d7e6e 1.8 MiB
docker.io/library/nginx:alpine application/vnd.oci.image.index.v1+json sha256:df221db836e1754089190208cee7eeda94f233197056426eda74a43ab1abeac2 25.0 MiB
docker.io/library/alpine:3.22
docker.io/library/busybox:latest
docker.io/library/nginx:alpine
```

- **`REF`**: the full reference, **`docker.io/library/nginx:alpine`**. `docker image ls` shortens it to `nginx:alpine`.
- **`TYPE application/vnd.oci.image.index.v1+json`**: each name points at an index.
- **`DIGEST`**: the index digest, which `docker image ls` shows as the image ID.
- **`SIZE`**: **`25.0 MiB`** for nginx, as containerd computes it from the content it holds.
- **`images ls -q`**: only the names.

```console runnable
$ sudo ctr -n moby content ls | wc -l; for i in alpine:3.22 nginx:alpine; do docker run --rm $i cat /etc/alpine-release; done
32
3.22.6
3.24.2
```

- **`32`** lines: a header and **31** blobs in `moby`'s content store, indexes, manifests, configs, layers and attestations. [[storage]] reads them blob by blob in *Storage drivers and snapshotters*.
- **`3.22.6`** and **`3.24.2`**: `alpine:3.22` and `nginx:alpine` are built on different Alpine releases.

```console runnable
$ id=$(docker inspect -f '{{.Id}}' web); sudo ctr -n moby snapshots tree | sed "s/$id/<id>/g"; sudo ctr -n moby snapshots ls | wc -l
 sha256:1b349a3334531b575b01d409540dd8aca14ef29abddacd50f36643d7c949db4b
  \_ sha256:987888117df6d1331c8d6fc1f83878533473f1f79684e32d6cf660dd880ded7c
    \_ sha256:1159e80dfbf9d2ec7273b29741112b7993fdf717051744bc80b43d000a1545cb
      \_ sha256:91bad4cded60bd47a61a976b1fd2b4ee543dd8a805f0addbcf41b5eb27e98ff0
        \_ sha256:50d04599fe88aa872b4af43951acaf828cec068822e54acb823762d0e917c2d1
          \_ sha256:e246697050540ac287e29c59fd0a081e3bba196b0e90eb20913abcd9e09d4d03
            \_ sha256:169d5ed7601baf3c6d1e5972fa7ea05e0f35d27e4d1702408320065fb27f66cc
              \_ sha256:c40ab59c6378f4b45d55fe3e8b57070244f8fe1a0ff7e7be2edc826ccbdf4c6a
                \_ <id>-init
                  \_ <id>
 sha256:5fd52269c992625c2e74dfe65906f9f32e7a75cc2f93bd21a154038ea095ed5e
 sha256:9fd9b3248f2fb670edfab1393d1d1e8cd828eb9c65de376b2fcc23268a45d500
13
```

- The first tree, eight **`sha256:`** levels deep: nginx's layers, each snapshot named by its **chain ID**, a hash of its layer and every layer below it.
- **`<id>-init`** and **`<id>`** at the bottom: the container's `-init` layer and writable layer.
- **`sha256:5fd52269…`** and **`sha256:9fd9b324…`** alone: `busybox` and `alpine:3.22`, one layer each. Since nginx's base is a different Alpine (3.24.2), no snapshot is shared; two images on the same base layer would share its snapshot.
- **`13`**: a header and 12 snapshots, 8 + 1 + 1 + 2.

```console runnable
$ id=$(docker inspect -f '{{.Id}}' web); sudo ctr -n moby snapshots usage | grep -E "KEY|$id" | sed "s/$id/<id>/g"; sudo ctr -n moby snapshots mounts /tmp/x $id | sed "s/$id/<id>/g; s|/var/lib/docker/containerd/daemon/io.containerd.snapshotter.v1.overlayfs/snapshots|\$S|g"
KEY                                                                     SIZE     INODES
<id>        80.0 KiB 15
<id>-init   20.0 KiB 11
mount -t overlay overlay /tmp/x -o workdir=$S/4833/work,upperdir=$S/4833/fs,lowerdir=$S/4832/fs:$S/1877/fs:$S/1876/fs:$S/1875/fs:$S/1874/fs:$S/1873/fs:$S/1872/fs:$S/1871/fs:$S/1870/fs,index=off
```

- **`snapshots usage`**: **`80.0 KiB`** and **15** inodes in the container's writable layer, what nginx wrote since it started; **`20.0 KiB`** and **11** in `-init`.
- **`snapshots mounts`** prints the mount command for a snapshot without running it: **`upperdir=$S/4833/fs`** and **`workdir`** from the container's snapshot, then **`lowerdir`** with **nine** directories, `-init` (**4832**) first and nginx's base layer (**1870**) last, plus **`index=off`**.

```console runnable
$ id=$(docker inspect -f '{{.Id}}' web); sudo ctr -n moby leases ls | sed "s/$id/<id>/" | tr -s ' '; sudo ctr -n moby_history content ls | wc -l
ID CREATED AT LABELS
<id> 2026-10-05T17:32:41Z -
1
```

- **`<id>`**: a **lease** named after the container. A lease protects content and snapshots from containerd's garbage collector while a client works with them; dockerd holds one per container.
- **`1`**: `moby_history` has a header line and no blobs: no build records are stored.

```quiz
id: containerd-objects
question: In containerd, what is the difference between a container and a task?
options:
  - text: A container is the stored definition, and a task is a running process created from it
    correct: true
  - text: A task is a container that belongs to a Kubernetes pod
    why: "Tasks exist in every namespace; Docker's running containers are tasks in `moby`."
  - text: A container runs in the moby namespace, a task in any other
    why: Both exist in every namespace. ctr lists them with containers ls and tasks ls.
  - text: They are the same object under two names
    why: "`ctr tasks rm` and `ctr containers rm` are separate steps, and each refuses while the task runs."
explain: "A container can exist without a task. `ctr run` creates both; `ctr containers create` and `ctr tasks start` do it in two steps."
```

## What dockerd asks containerd for

`ctr events` prints every event containerd publishes. During `docker run` and `docker stop` of `web`:

```console runnable
$ timeout 15 sudo ctr events > /home/learner/lab/ev.txt & sleep 1; docker run -d --name web nginx:alpine > /dev/null; sleep 2; docker stop web > /dev/null; wait; id=$(docker inspect -f '{{.Id}}' web); awk '{print $5, $6}' /home/learner/lab/ev.txt | sed "s/$id/<id>/g"
moby /snapshot/prepare
moby /snapshot/commit
moby /snapshot/prepare
moby /containers/create
moby /tasks/create
moby /tasks/start
moby /tasks/exit
moby /tasks/delete
moby /containers/delete
```

In order:

1. **`/snapshot/prepare`**, **`/snapshot/commit`**: the `-init` layer, prepared as a writable snapshot, filled, then committed read-only.
2. **`/snapshot/prepare`**: the container's writable layer, on top of `-init`.
3. **`/containers/create`**: the record from above.
4. **`/tasks/create`** and **`/tasks/start`**: dockerd's network setup happens between them (*The OCI specs, by hand*).
5. **`/tasks/exit`**, **`/tasks/delete`**, **`/containers/delete`**: after `docker stop`, the process exited, then dockerd deleted the task and the container record.

```console runnable
$ id=$(docker inspect -f '{{.Id}}' web); grep /tasks/exit /home/learner/lab/ev.txt | cut -d' ' -f6- | sed "s/$id/<id>/g"; sudo ctr -n moby containers ls | wc -l; sudo ctr -n moby leases ls | grep -c $id
/tasks/exit {"container_id":"<id>","id":"<id>","pid":34741,"exited_at":{"seconds":1791221510,"nanos":655931471}}
1
1
```

- **`/tasks/exit {"container_id":"<id>","id":"<id>","pid":34741,"exited_at":{…}}`**: no `exit_status` field. Protobuf leaves zero values out, so this is exit status 0: nginx stopped cleanly on its `SIGQUIT`.
- **`1`**: `ctr -n moby containers ls` prints only its header. A stopped Docker container has **no** containerd container: dockerd deletes it at every exit (`Cleanup` in `daemon/start.go`) and creates it again at the next start.
- **`1`**: the lease is still there, keeping the snapshots, and with them the writable layer, until `docker rm`.

### Pulling the rug from under Docker

dockerd follows containers through these events. Kill a task through containerd, so that Docker never sends a signal:

```console runnable
$ id=$(docker inspect -f '{{.Id}}' web); sleep 1; since=$(date +%s); sudo ctr -n moby tasks kill -s KILL $id; sleep 1; docker ps -a --format '{{.Names}} {{.Status}}'; docker inspect -f '{{.State.ExitCode}} {{.State.OOMKilled}}' web; docker events --since $since --until $(date +%s) --filter container=$id --format '{{.Action}}'
web Exited (137) Less than a second ago
137 false
die
```

- **`web Exited (137)`** and **`137 false`**: Docker saw the exit, SIGKILL (128 + 9), not an OOM kill.
- **`die`** alone in `docker events`: no `kill` event, because Docker sent no signal.

Pausing works the same way:

```console runnable
$ id=$(docker inspect -f '{{.Id}}' web); docker start web > /dev/null; sudo ctr -n moby tasks pause $id; sleep 1; docker ps --format '{{.Names}} {{.Status}}'; docker inspect -f '{{.State.Status}} {{.State.Paused}}' web; docker unpause web; sudo ctr -n moby tasks ls | sed "s/$id/<id>/" | tr -s ' '
web Up 1 second (Paused)
paused true
web
TASK PID STATUS
<id> 35065 RUNNING
```

- **`Up 1 second (Paused)`**, **`paused true`**: `ctr tasks pause` froze the cgroup, and dockerd picked up the `paused` state.
- **`docker unpause web`** then works on it, and the task is **`RUNNING`** again.

Deleting under a running container is refused at both levels:

```console runnable
$ id=$(docker inspect -f '{{.Id}}' web); sudo ctr -n moby tasks rm $id 2>&1 | sed "s/$id/<id>/g"; sudo ctr -n moby containers rm $id 2>&1 | sed "s/$id/<id>/g"; docker ps --format '{{.Names}} {{.Status}}'
time="2026-10-05T17:32:05Z" level=error msg="unable to delete <id>" error="task must be stopped before deletion: running: failed precondition"
ctr: task must be stopped before deletion: running: failed precondition
time="2026-10-05T17:32:05Z" level=error msg="failed to delete container \"<id>\"" error="cannot delete a non stopped container: {running 0 0001-01-01 00:00:00 +0000 UTC}"
ctr: cannot delete a non stopped container: {running 0 0001-01-01 00:00:00 +0000 UTC}
web Up 1 second
```

- **`task must be stopped before deletion: running: failed precondition`**: `ctr tasks rm` without `-f`.
- **`cannot delete a non stopped container: {running 0 0001-01-01 00:00:00 +0000 UTC}`**: `ctr containers rm` while a task exists; the braces print the task's status (running, exit status 0, no exit time yet).
- **`web Up 1 second`**: Docker's container is untouched.

A restart policy reacts to a kill from below as to any other exit:

```console runnable
$ docker run -d --name keeper --restart always alpine:3.22 sleep 3000 > /dev/null; sleep 1; id=$(docker inspect -f '{{.Id}}' keeper); since=$(date +%s); sudo ctr -n moby tasks kill -s KILL $id; sleep 2; docker inspect -f '{{.State.Status}} {{.RestartCount}}' keeper; docker events --since $since --until $(date +%s) --filter container=$id --format '{{.Action}}'; docker rm -f -v keeper > /dev/null
running 1
die
start
```

- **`running 1`**: `keeper`, with `--restart always`, is running again, **`RestartCount`** 1.
- **`die`**, **`start`**: Docker saw the exit and started a new task.

```quiz
id: stopped-in-containerd
question: "A Docker container is stopped. What does containerd still hold for it?"
options:
  - text: "Its snapshots, kept by a lease named after the container, but no container record and no task"
    correct: true
  - text: "A container record and a stopped task"
    why: "dockerd deletes both at every exit: `/tasks/delete` and `/containers/delete` in the events, and an empty `ctr -n moby containers ls`."
  - text: "Nothing; containerd forgets it entirely"
    why: "The writable layer has to survive until `docker rm`. The lease keeps it."
  - text: "Only the image"
    why: "The `-init` and writable snapshots stay too."
explain: "dockerd keeps its own record of every container and recreates the containerd container at each start. The lease, deleted at `docker rm`, keeps the snapshots out of reach of the garbage collector."
```

```task
id: kill-from-below
title: Stop a Docker container from below
goal: "Container **web** is Docker's and running. Stop it by killing its task through containerd with `sudo ctr`, so that Docker never sends it a signal."
hints:
  - "containerd knows it by its full ID, in the `moby` namespace."
setup: |
  mkdir -p /home/learner/lab/ctr
  docker rm -f -v web >/dev/null 2>&1
  docker run -d --name web nginx:alpine >/dev/null
  sleep 1
  date +%s > /home/learner/lab/ctr/since
checks:
  - name: web has exited, killed by SIGKILL
    run: docker inspect -f '{{.State.Status}} {{.State.ExitCode}}' web
    expect: exited 137
    within: 10
  - name: Docker sent it no signal
    run: docker events --since "$(cat /home/learner/lab/ctr/since)" --until "$(date +%s)" --filter container="$(docker inspect -f '{{.Id}}' web)" --filter event=kill --format x | wc -l
    expect: "0"
solution: sudo ctr -n moby tasks kill -s KILL $(docker inspect -f '{{.Id}}' web)
```

## A container Docker never sees

A namespace of your own is invisible to Docker. It starts empty, and rather than pulling, `docker save` hands over what Docker already has:

```console runnable
$ sudo ctr -n lab images ls; docker save alpine:3.22 | sudo ctr -n lab images import -; sudo ctr -n lab images ls | tr -s ' ' | cut -d' ' -f1,2,4,5; sudo ctr namespaces ls
REF TYPE DIGEST SIZE PLATFORMS LABELS
docker.io/library/alpine:3.22           	saved
application/vnd.oci.image.index.v1+json sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
Importing	elapsed: 0.1 s	total:   0.0 B	(0.0 B/s)
REF TYPE SIZE PLATFORMS
docker.io/library/alpine:3.22 application/vnd.oci.image.index.v1+json 3.9 MiB
NAME         LABELS
lab
moby
moby_history
```

- The empty list: `lab` has no images.
- **`docker.io/library/alpine:3.22 saved`**, then the index digest **`sha256:5291449c…`**: the image is recorded in `lab`, under the same digest as in `moby`.
- **`total: 0.0 B`**: nothing was written. The blobs are already in the content store, and "Underlying image content is still shared via content addresses but image names and metadata are separate per namespace" (from the docs).
- **`lab`** in `ctr namespaces ls`: created on first use.

```console runnable
$ sudo ctr -n lab run -d --null-io docker.io/library/alpine:3.22 hello sleep 3000; sudo ctr -n lab tasks ls; sudo ctr -n lab containers ls; docker ps -a --format '{{.Names}}' | wc -l
TASK     PID      STATUS
hello    35500    RUNNING
CONTAINER    IMAGE                            RUNTIME
hello        docker.io/library/alpine:3.22    io.containerd.runc.v2
0
```

- `ctr run` takes the image's full reference, **`docker.io/library/alpine:3.22`**: Docker's shorthand `alpine:3.22` is Docker's convention, not containerd's.
- **`-d`** returns at once; **`--null-io`** gives the task no input or output at all.
- **`hello 35500 RUNNING`**: a task and a container named **`hello`**: in `ctr`, the ID is whatever you choose.
- **`0`**: `docker ps -a` lists nothing.

```console runnable
$ P=$(sudo ctr -n lab tasks ls | awk '$1=="hello"{print $2}'); ps -o pid,ppid,args -p $P,$(ps -o ppid= -p $P | tr -d ' '); cat /proc/$P/cgroup; sudo ctr -n lab containers info hello | jq -c '{Image, Snapshotter, SnapshotKey, Runtime: .Runtime.Name, Labels}'; grep lab/hello /proc/mounts | cut -d' ' -f1-3
    PID    PPID COMMAND
  35476       1 /usr/bin/containerd-shim-runc-v2 -namespace lab -id hello -address /var/run/docker/containerd/containerd.sock
  35500   35476 sleep 3000
0::/lab/hello
{"Image":"docker.io/library/alpine:3.22","Snapshotter":"overlayfs","SnapshotKey":"hello","Runtime":"io.containerd.runc.v2","Labels":{"io.containerd.image.config.stop-signal":"SIGTERM"}}
overlay /run/docker/containerd/daemon/io.containerd.runtime.v2.task/lab/hello/rootfs overlay
```

- **`containerd-shim-runc-v2 -namespace lab -id hello`**: a shim of its own, child of PID 1 like Docker's.
- **`0::/lab/hello`**: the cgroup is `/<namespace>/<id>`.
- **`"Snapshotter":"overlayfs","SnapshotKey":"hello"`**: here containerd manages the root filesystem, unlike for Docker.
- **`"io.containerd.image.config.stop-signal":"SIGTERM"`**: the image's stop signal, kept as a label on the container.
- **`overlay /run/docker/containerd/daemon/io.containerd.runtime.v2.task/lab/hello/rootfs`**: containerd mounted it inside the task's bundle directory.

```console runnable
$ sudo ctr -n lab containers info hello | jq -c '.Spec | {args: .process.args, hostname, root, namespaces: [.linux.namespaces[].type], cgroupsPath: .linux.cgroupsPath, caps: .process.capabilities.bounding | length, seccomp: (.linux.seccomp != null)}'; sudo ctr -n lab containers info hello | jq -r '.Spec.mounts[].destination' | tr '\n' ' '; echo
{"args":["sleep","3000"],"hostname":null,"root":{"path":"rootfs"},"namespaces":["pid","ipc","uts","mount","network"],"cgroupsPath":"/lab/hello","caps":14,"seccomp":false}
/proc /dev /dev/pts /dev/shm /dev/mqueue /sys /run
```

containerd's own defaults, against Docker's above:

- **`"hostname":null`**: none set.
- **`"root":{"path":"rootfs"}`**: relative to the bundle.
- **`["pid","ipc","uts","mount","network"]`**: five namespaces, no `cgroup` and no `time`.
- **`"caps":14`**: fourteen capabilities in the bounding set.
- **`"seccomp":false`**: no seccomp profile. `ctr run --seccomp` adds containerd's default.
- Mounts **`/proc /dev /dev/pts /dev/shm /dev/mqueue /sys /run`**: the runtime's basics, and no `/etc/hosts`, `/etc/hostname` or `/etc/resolv.conf` mounts.

```console runnable
$ sudo ctr -n lab tasks exec --exec-id look hello sh -c 'ip route | wc -l; ip -o link | cut -d" " -f2 | head -3; hostname; ls -l /etc/hosts /etc/resolv.conf /etc/hostname'
0
lo:
tunl0@NONE:
gre0@NONE:
node1
ls: /etc/resolv.conf: No such file or directory
-rw-r--r--    1 root     root            10 Mar 25  2025 /etc/hostname
-rw-r--r--    1 root     root            79 Mar 25  2025 /etc/hosts
```

`ctr tasks exec` runs another process in the task; **`--exec-id`** names it.

- **`0`** routes, **`lo:`** and the fallback tunnels: a new, empty network namespace. containerd does not do networking: dockerd's libnetwork, or CNI plugins under Kubernetes and nerdctl, wire containers up.
- **`node1`**: no hostname was set, so the new UTS namespace kept the node's.
- **`ls: /etc/resolv.conf: No such file or directory`**, and **`/etc/hostname`** and **`/etc/hosts`** from the image (dated **Mar 25 2025**): nothing writes them. Docker's `-init` layer and bind mounts do that for its containers.

```console runnable
$ sudo ctr -n lab tasks exec --exec-id look hello true; sudo ctr -n lab tasks exec --exec-id look hello sleep 30 & sleep 1; sudo ctr -n lab tasks exec --exec-id look hello true; echo "exit $?"; sudo ctr -n lab tasks ps hello; kill %1
ctr: id look: already exists
exit 1
PID      INFO
35500    -
35655    exec_id:"look"
```

- The first `exec` with ID `look` ran and exited, so the ID was free again.
- **`ctr: id look: already exists`**, exit **1**: while `look` runs `sleep 30`, the same ID is refused.
- **`exec_id:"look"`** in `ctr tasks ps`: exec processes are listed with their ID.

```console runnable
$ sudo ctr -n lab run -d --log-uri file:///home/learner/lab/talker.log --memory-limit 67108864 docker.io/library/alpine:3.22 talker sh -c 'echo hello from ctr; echo to stderr >&2; sleep 3000'; sleep 1; cat /home/learner/lab/talker.log; cat /sys/fs/cgroup/lab/talker/memory.max /sys/fs/cgroup/lab/talker/memory.swap.max
hello from ctr
to stderr
67108864
max
```

- **`--log-uri file:///home/learner/lab/talker.log`**: the task's output, both streams, into a file. There is no `docker logs` here; with `ctr` you choose where output goes.
- **`hello from ctr`**, **`to stderr`**: both lines in one file.
- **`67108864`**: `--memory-limit` set `memory.max` to 64 MiB. **`max`**: and nothing else. `docker run -m` also limits swap (*Cgroups by hand*); `ctr` does not.

```console runnable
$ sudo ctr -n lab run -d docker.io/library/alpine:3.22 chatty sh -c 'echo first; sleep 2; echo second; sleep 3000'; echo "ctr exit $?"; sleep 3; sudo ctr -n lab tasks ls
first
ctr exit 0
TASK      PID      STATUS
hello     35500    RUNNING
talker    35722    RUNNING
chatty    35776    RUNNING
```

Without `--null-io` or `--log-uri`, a detached task's output goes to the `ctr` process that started it:

- **`first`**: written while `ctr` was still attached.
- **`ctr exit 0`**, and no `second`: written two seconds later, after `ctr` left. It went nowhere.
- **`chatty … RUNNING`**: the task carried on regardless.

```task
id: lab-hello
title: Run it with ctr
goal: "Start a container **hello** in the containerd namespace **lab**, from Docker's `alpine:3.22` image, running `sleep 3000` in the background with a memory limit of **64 MiB**. Docker should know nothing about it."
hints:
  - "`docker save alpine:3.22 | sudo ctr -n lab images import -` brings the image across."
  - "`sudo ctr run --help` lists the limits; `--memory-limit` takes bytes."
  - "`--null-io` keeps a detached task off your terminal."
setup: |
  sudo ctr -n lab tasks rm -f hello >/dev/null 2>&1
  sudo ctr -n lab containers rm hello >/dev/null 2>&1
  true
checks:
  - name: The task hello is running in lab
    run: sudo ctr -n lab tasks ls | awk '$1 == "hello" {print $3}'
    expect: RUNNING
  - name: It runs sleep 3000 from alpine:3.22
    run: sudo ctr -n lab containers info hello | jq -r '"\(.Image) \(.Spec.process.args | join(" "))"'
    expect: docker.io/library/alpine:3.22 sleep 3000
  - name: Its cgroup allows 64 MiB
    run: cat /sys/fs/cgroup/lab/hello/memory.max
    expect: "67108864"
  - name: Docker does not list it
    run: docker ps -a --format '{{.Names}}' | grep -cx hello
    expect: "0"
solution: |
  docker save alpine:3.22 | sudo ctr -n lab images import -
  sudo ctr -n lab run -d --null-io --memory-limit 67108864 docker.io/library/alpine:3.22 hello sleep 3000
```

### Cleaning up a namespace

```console runnable
$ sudo ctr namespaces rm lab; echo "exit $?"
time="2026-10-05T17:32:14Z" level=error msg="unable to delete lab" error="namespace \"lab\" must be empty, but it still has images, blobs, containers, snapshots on \"overlayfs\" snapshotter: failed precondition"
ctr: unable to delete lab: namespace "lab" must be empty, but it still has images, blobs, containers, snapshots on "overlayfs" snapshotter: failed precondition
exit 1
```

**`namespace "lab" must be empty, but it still has images, blobs, containers, snapshots on "overlayfs" snapshotter`**: a namespace goes only when nothing is left in it. **`blobs`** is listed though the content is shared: each namespace keeps its own record of the blobs it uses.

```console runnable
$ sudo ctr -n lab tasks rm -f hello talker chatty; sudo ctr -n lab containers rm hello talker chatty; sudo ctr -n lab images rm --sync docker.io/library/alpine:3.22; sudo ctr -n lab content ls | wc -l; sudo ctr -n lab snapshots ls | wc -l; sudo ctr namespaces rm lab; sudo ctr namespaces ls
time="2026-10-05T17:32:14Z" level=warning msg="task hello exit with non-zero exit code 137"
time="2026-10-05T17:32:14Z" level=warning msg="task talker exit with non-zero exit code 137"
time="2026-10-05T17:32:14Z" level=warning msg="task chatty exit with non-zero exit code 137"
docker.io/library/alpine:3.22
1
1
lab
NAME         LABELS
moby
moby_history
```

- **`tasks rm -f`**: kills and deletes the three tasks; the warnings report exit code **137** for each.
- **`containers rm`**: deletes the records, and with them each container's snapshot.
- **`images rm --sync`**: deletes the name and waits for the garbage collector; it prints the name.
- **`1`** and **`1`**: `content ls` and `snapshots ls` now print only their headers.
- **`lab`**: removed, and `ctr namespaces ls` is back to `moby` and `moby_history`. The blobs themselves stay, still used by `moby`.

```quiz
id: ctr-network
question: "A container started with `ctr run` cannot reach the internet, and `ip route` inside it is empty. Why?"
options:
  - text: containerd does not set up networking; dockerd or a CNI plugin does that for their containers
    correct: true
  - text: ctr containers are always rootless
    why: "The task ran as root, with 14 capabilities."
  - text: The image has no network tools
    why: The route table is empty whatever the image holds.
  - text: containerd blocks outbound traffic by default
    why: "Nothing is blocked; there is simply no interface besides loopback."
explain: "`ctr run` makes an empty network namespace, or shares the node's with `--net-host`. Wiring it up is left to the layer above: libnetwork in Docker, CNI plugins in Kubernetes and nerdctl."
```

## Where else containerd runs

containerd is the runtime under most container platforms, each in its own namespace and through its own client:

| Client | Namespace | Used for |
| --- | --- | --- |
| dockerd | `moby` | Docker Engine, with BuildKit's history in `moby_history` |
| kubelet, through the CRI | `k8s.io` | Kubernetes nodes; `crictl` inspects them |
| nerdctl | `default` | A Docker-like CLI straight on containerd |
| BuildKit (standalone, containerd worker) | `buildkit` | Builds, when buildkitd runs on containerd |

What you learned with `ctr` carries over: on a Kubernetes node, `ctr -n k8s.io tasks ls` lists the processes that `crictl ps` shows with pod names added. [[docker-to-kubernetes]] goes there.

```mistakes Common mistakes
- **Looking in the wrong namespace.** `ctr containers ls` without `-n` lists `default`, which is empty on a Docker host. Docker's are in `moby`.
- **Pointing ctr at the wrong socket.** A host's containerd listens on `/run/containerd/containerd.sock`; Docker's own on `/var/run/docker/containerd/containerd.sock`. Use `--address` or `CONTAINERD_ADDRESS`.
- **Using Docker's short image names.** `ctr` wants `docker.io/library/alpine:3.22`, not `alpine:3.22`.
- **Expecting stopped Docker containers in ctr.** dockerd deletes the containerd container at every exit; only the lease and snapshots stay.
- **Treating containerd namespaces as isolation.** They are labels; any client can switch.
- **Expecting ctr's limits to match Docker's.** `--memory-limit` leaves swap unlimited, and `ctr run` adds no seccomp profile, hostname or DNS files.
- **Changing Docker's containers with ctr.** Look with `ctr`; change with `docker`, which keeps its own records.
```
