---
id: container-from-scratch
title: A container from scratch
summary: "Put the last four lessons together: an exported root filesystem, new namespaces, pivot_root and a cgroup make a container with no Docker in sight. Then hand the same job to runc with a bundle of your own."
minutes: 20
objectives:
  - Export a root filesystem from an image
  - Explain why pivot_root isolates a filesystem where chroot does not
  - Start a process in new namespaces, with its own root and hostname, inside a cgroup
  - Write an OCI bundle with runc spec and run it with runc
sources:
  - title: pivot_root(2)
    url: https://man7.org/linux/man-pages/man2/pivot_root.2.html
  - title: unshare(1)
    url: https://man7.org/linux/man-pages/man1/unshare.1.html
  - title: runc
    url: https://github.com/opencontainers/runc
  - title: OCI runtime bundle
    url: https://github.com/opencontainers/runtime-spec/blob/main/bundle.md
resources:
  - title: "Containers from scratch (Liz Rice)"
    url: https://github.com/lizrice/containers-from-scratch
    kind: lab
    note: "The same exercise in about 70 lines of Go, from the well-known conference talk."
  - title: "OCI runtime config.json"
    url: https://github.com/opencontainers/runtime-spec/blob/main/config.md
    kind: spec
    note: "Everything a config.json can say, including what runc spec leaves at its defaults."
---

## The recipe

After the last four lessons, a container is no longer mysterious. It is:

1. **A root filesystem**, unpacked from an image.
2. **New namespaces**, so the process sees its own PIDs, hostname, network and mounts.
3. **A new root**, switched to with `pivot_root`, so the node's files are out of reach.
4. **A cgroup**, so its resource use is limited.

Docker adds much more on top: dropped capabilities, seccomp and AppArmor profiles, masked `/proc` paths, a network, logging. [[security]] covers those. The four above are enough to make something recognizably a container, so build one.

## A root filesystem

`docker export` writes a container's whole filesystem as one tar file, all layers merged. `docker create` makes a container to export without running anything:

```sh
mkdir -p /root/lab/scratch/rootfs
c=$(docker create alpine)
docker export $c | tar -xC /root/lab/scratch/rootfs
docker rm $c
ls /root/lab/scratch/rootfs
```

```console
bin  dev  etc  home  lib  media  mnt  opt  proc  root  run  sbin  srv  sys  tmp  usr  var
```

### Why not chroot

`chroot` changes where a process's `/` points, and for decades that was the whole isolation story. It is not enough:

```sh
chroot /root/lab/scratch/rootfs /bin/hostname
```

```console
node1
```

Only the view of files changed. The hostname is the node's, and the process tree, the network and the mounts are all still shared. Worse, a root process can leave a chroot: the old root is still mounted and reachable with a few system calls. `pivot_root` works on the mount table instead. Inside a new mount namespace it makes the new directory the root mount and moves the old root to a subdirectory, which can then be unmounted, so nothing of the node's filesystem is left to reach.

`pivot_root` has conditions:

- The new root must be a **mount point**. A plain directory is not, so bind-mount it onto itself first.
- It must run in a **new mount namespace**, or it would swap the root of the whole node.
- The place for the old root must be a directory under the new one.

```quiz
id: pivot-vs-chroot
question: Why do container runtimes use pivot_root rather than chroot?
options:
  - text: pivot_root changes the root mount itself, so the old root can be unmounted and is gone from the process's view
    correct: true
  - text: chroot does not work on overlay filesystems
  - text: pivot_root also creates a new PID namespace
    why: pivot_root only changes the root. Namespaces come from clone or unshare.
  - text: chroot needs a network namespace
explain: After a chroot, the old root is still mounted and a privileged process can climb back out. After pivot_root and an unmount, there is nothing left to climb to.
```

## The script that becomes PID 1

`unshare` can create the namespaces, but something must run inside them before the real command: mount the new root, pivot into it, mount `/proc`, drop the old root and set the hostname. Runtimes run the same steps in a short-lived init; here it is a shell script.

```exercise
id: start-script
title: Write the container's init
prompt: |
  Write `start.sh`. `unshare` will run it as PID 1 of new mount, UTS, IPC, network and PID namespaces, still on the node's filesystem. It must:

  1. make `/root/lab/scratch/rootfs` a mount point by bind-mounting it onto itself, and change into it;
  2. `pivot_root` into it, keeping the old root in `.oldroot`;
  3. mount a fresh `/proc`;
  4. unmount the old root (lazily, with `umount -l`) and remove its directory;
  5. set the hostname to **scratch**;
  6. replace itself with the command it was given, with `exec "$@"`.

  The checks run it like this: `unshare --mount --uts --ipc --net --pid --fork /root/lab/scratch/start.sh <command>`
file: /root/lab/scratch/start.sh
lang: shell
starter: |
  #!/bin/sh
  # PID 1 of the new namespaces, still on the node's filesystem
  set -e
lint:
  - name: Switches root with pivot_root
    match: 'pivot_root'
  - name: Mounts a new /proc
    match: 'mount -t proc'
  - name: Hands over to the command with exec "$@"
    match: 'exec "\$@"'
setup: |
  docker pull -q alpine >/dev/null
  if [ ! -e /root/lab/scratch/rootfs/bin/busybox ]; then
    mkdir -p /root/lab/scratch/rootfs
    c=$(docker create alpine); docker export $c | tar -xC /root/lab/scratch/rootfs; docker rm $c >/dev/null
  fi
  echo inside > /root/lab/scratch/rootfs/etc/scratch-marker
checks:
  - name: The command runs as PID 1 on host scratch
    run: unshare --mount --uts --ipc --net --pid --fork /root/lab/scratch/start.sh sh -c 'echo $$ $(hostname)'
    expect: 1 scratch
  - name: Its root is the alpine rootfs
    run: unshare --mount --uts --ipc --net --pid --fork /root/lab/scratch/start.sh cat /etc/scratch-marker
    expect: inside
  - name: Only the new root and /proc are mounted, so the old root is gone
    run: unshare --mount --uts --ipc --net --pid --fork /root/lab/scratch/start.sh cat /proc/mounts | wc -l
    expect: "2"
  - name: ps sees nothing but itself
    run: unshare --mount --uts --ipc --net --pid --fork /root/lab/scratch/start.sh ps | wc -l
    expect: "2"
  - name: The node's mounts and hostname are untouched
    run: echo "$(grep -c /root/lab/scratch/rootfs /proc/mounts) $([ "$(hostname)" = "$(cat /etc/hostname)" ] && echo same)"
    expect: 0 same
solution: |
  #!/bin/sh
  # PID 1 of the new namespaces, still on the node's filesystem
  set -e
  mount --bind /root/lab/scratch/rootfs /root/lab/scratch/rootfs
  cd /root/lab/scratch/rootfs
  mkdir -p .oldroot
  pivot_root . .oldroot
  cd /
  mount -t proc proc /proc
  umount -l /.oldroot
  rmdir /.oldroot
  hostname scratch
  exec "$@"
```

The `cd` after the bind mount matters, as it did in the overlay lesson: the shell has to be inside the new mount, not the directory beneath it, or `pivot_root` fails with `Resource busy`.

Try it by hand. You get a shell that is PID 1, on host `scratch`, seeing only Alpine's files and two mounts:

```sh
unshare --mount --uts --ipc --net --pid --fork /root/lab/scratch/start.sh /bin/sh
```

```console
/ # ps
PID   USER     TIME  COMMAND
    1 root      0:00 /bin/sh
    9 root      0:00 ps
/ # hostname
scratch
/ # ip route
/ # exit
```

PIDs 2 to 8 went to the `mount`, `hostname` and other commands the script ran before its `exec`. The route table is empty: the new network namespace has no interface that is up. Wiring it to the node is the veth-pair work from the namespaces lesson, which Docker does for every container.

## Add a cgroup

The process should be limited too. Create a cgroup and move a shell into it before `unshare` runs; everything it starts is born inside:

```sh
mkdir -p /sys/fs/cgroup/scratch
echo 32M > /sys/fs/cgroup/scratch/memory.max
```

```task
id: scratch-container
title: Run it as a container
goal: "Start `sleep 4001` in the background as a container of your own: new mount, UTS, IPC, network and PID namespaces, the root filesystem `/root/lab/scratch/rootfs`, hostname **scratch**, inside the cgroup `/sys/fs/cgroup/scratch` with a memory limit of **32M**. Use your start.sh."
hints:
  - "`sh -c 'echo $$ > /sys/fs/cgroup/scratch/cgroup.procs; exec unshare … /root/lab/scratch/start.sh sleep 4001' &`"
setup: |
  docker pull -q alpine >/dev/null
  if [ ! -e /root/lab/scratch/rootfs/bin/busybox ]; then
    mkdir -p /root/lab/scratch/rootfs
    c=$(docker create alpine); docker export $c | tar -xC /root/lab/scratch/rootfs; docker rm $c >/dev/null
  fi
  if [ ! -x /root/lab/scratch/start.sh ]; then
    printf '%s\n' '#!/bin/sh' 'set -e' 'mount --bind /root/lab/scratch/rootfs /root/lab/scratch/rootfs' 'cd /root/lab/scratch/rootfs' \
      'mkdir -p .oldroot' 'pivot_root . .oldroot' 'cd /' 'mount -t proc proc /proc' 'umount -l /.oldroot' 'rmdir /.oldroot' \
      'hostname scratch' 'exec "$@"' > /root/lab/scratch/start.sh
    chmod +x /root/lab/scratch/start.sh
  fi
checks:
  - name: sleep 4001 is PID 1 of its own PID namespace
    run: |
      P=$(for p in $(pgrep -x sleep); do [ "$(tr '\0' ' ' < /proc/$p/cmdline)" = "sleep 4001 " ] && echo $p; done | head -1)
      awk '/^NSpid/ {print $NF}' /proc/$P/status
    expect: "1"
  - name: Its hostname is scratch
    run: |
      P=$(for p in $(pgrep -x sleep); do [ "$(tr '\0' ' ' < /proc/$p/cmdline)" = "sleep 4001 " ] && echo $p; done | head -1)
      nsenter -t $P -u hostname
    expect: scratch
  - name: Its root is /root/lab/scratch/rootfs
    run: |
      P=$(for p in $(pgrep -x sleep); do [ "$(tr '\0' ' ' < /proc/$p/cmdline)" = "sleep 4001 " ] && echo $p; done | head -1)
      [ -n "$P" ] && [ "$(stat -Lc %d:%i /proc/$P/root)" = "$(stat -c %d:%i /root/lab/scratch/rootfs)" ] && echo same
    expect: same
  - name: It is in the cgroup scratch, limited to 32M
    run: |
      P=$(for p in $(pgrep -x sleep); do [ "$(tr '\0' ' ' < /proc/$p/cmdline)" = "sleep 4001 " ] && echo $p; done | head -1)
      echo "$(cat /proc/$P/cgroup) $(cat /sys/fs/cgroup/scratch/memory.max)"
    expect: 0::/scratch 33554432
solution: |
  mkdir -p /sys/fs/cgroup/scratch
  echo 32M > /sys/fs/cgroup/scratch/memory.max
  sh -c 'echo $$ > /sys/fs/cgroup/scratch/cgroup.procs; exec unshare --mount --uts --ipc --net --pid --fork /root/lab/scratch/start.sh sleep 4001' &
```

From the node, it looks like any container: a process in its own namespaces and cgroup.

```sh
lsns -p $(pgrep -xf 'sleep 4001')
```

```console
        NS TYPE   NPROCS   PID USER COMMAND
4026531837 user       29     1 root /bin/sh /usr/local/bin/sandbox-dockerd supervise
4026533914 cgroup     23     1 root /bin/sh /usr/local/bin/sandbox-dockerd supervise
4026534043 time       24     1 root /bin/sh /usr/local/bin/sandbox-dockerd supervise
4026535796 mnt         2  1151 root unshare --mount --uts --ipc --net --pid --fork /root/lab/scratch/start.sh sleep 4001
4026535797 uts         2  1151 root unshare --mount --uts --ipc --net --pid --fork /root/lab/scratch/start.sh sleep 4001
4026535798 ipc         2  1151 root unshare --mount --uts --ipc --net --pid --fork /root/lab/scratch/start.sh sleep 4001
4026535799 pid         1  1158 root └─sleep 4001
4026535800 net         2  1151 root unshare --mount --uts --ipc --net --pid --fork /root/lab/scratch/start.sh sleep 4001
```

The mount, UTS, IPC and network namespaces are shared by two processes: `unshare` joined them itself before forking. The PID namespace holds `sleep` alone, as its PID 1. The user, cgroup and time namespaces are the node's, since nothing asked for new ones; Docker adds a cgroup namespace too.

## The same, with runc

runc does this job for Docker, driven by a bundle's `config.json` instead of a script. `runc spec` writes a default one:

```sh
mkdir -p /root/lab/tiny/rootfs && cd /root/lab/tiny
c=$(docker create alpine); docker export $c | tar -xC rootfs; docker rm $c
runc spec
jq -c '{terminal: .process.terminal, args: .process.args, root, namespaces: [.linux.namespaces[].type]}' config.json
```

```console
{"terminal":true,"args":["sh"],"root":{"path":"rootfs","readonly":true},"namespaces":["pid","network","ipc","uts","mount","cgroup"]}
```

The default runs an interactive `sh` on a terminal. For a detached container, turn the terminal off and give it a command:

```sh
jq '.process.terminal = false | .process.args = ["sleep", "3600"] | .hostname = "tiny"' config.json > config.tmp && mv config.tmp config.json
runc run -d tiny > /dev/null 2>&1 < /dev/null
runc list
runc exec tiny ps
cd /root/lab
```

```console
ID          PID         STATUS      BUNDLE           CREATED                          OWNER
tiny        987         running     /root/lab/tiny   2026-09-28T01:41:44.224706092Z   root
PID   USER     TIME  COMMAND
    1 root      0:00 sleep 3600
   13 root      0:00 ps
```

runc exited once `tiny` was running, which is why its parent is PID 1: in Docker, the shim would be the parent instead. Its cgroup is `/sys/fs/cgroup/tiny`, named after the container. `runc kill tiny KILL` stops it and `runc delete tiny` removes it.

```tip Docker's containers are in runc's list too
Docker's runc keeps its state in its own root directory. `runc --root /var/run/docker/runtime-runc/moby list` shows every Docker container, by full ID, with the bundle path from the OCI specs lesson.
```

```task
id: runc-bundle
title: Your own bundle
goal: "Make an OCI bundle at `/root/lab/tiny` from an exported `alpine` root filesystem, and run it with runc as container **tiny**, running `sleep 3600` in the background with the hostname **tiny**."
hints:
  - "`runc spec` in the bundle directory writes config.json."
  - "`runc run -d` needs `process.terminal` set to false."
setup: |
  docker pull -q alpine >/dev/null
  runc delete -f tiny >/dev/null 2>&1
  rm -rf /root/lab/tiny
  true
checks:
  - name: tiny is running from /root/lab/tiny
    run: runc state tiny | jq -r '"\(.status) \(.bundle)"'
    expect: running /root/lab/tiny
  - name: It runs sleep 3600 as its PID 1
    run: runc exec tiny cat /proc/1/cmdline | tr '\0' ' '
    expect: sleep 3600
  - name: Its hostname is tiny
    run: runc exec tiny hostname
    expect: tiny
solution: |
  mkdir -p /root/lab/tiny/rootfs && cd /root/lab/tiny
  c=$(docker create alpine); docker export $c | tar -xC rootfs; docker rm $c
  runc spec
  jq '.process.terminal = false | .process.args = ["sleep", "3600"] | .hostname = "tiny"' config.json > config.tmp && mv config.tmp config.json
  runc run -d tiny > /dev/null 2>&1 < /dev/null
  cd /root/lab
```

```mistakes Common mistakes
- **pivot_root: Resource busy.** Either the new root is not a mount point, or the shell is still in the directory beneath the bind mount. Bind-mount, then `cd` again.
- **Running the script without unshare.** Without a new mount namespace, the bind mount and pivot happen on the node itself. Always start it through `unshare --mount`.
- **runc run -d with terminal true.** A detached container cannot have runc's terminal. Set `process.terminal` to false, or run it in the foreground.
```
