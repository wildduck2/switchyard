---
id: userns-remap
title: User namespace remapping
summary: "With `userns-remap`, the daemon stays root but every container runs in a user namespace whose IDs come from one subordinate range, so root in a container is an unprivileged UID on the host. Learn to turn it on with the default user or your own, read the mapping, give containers the files they need, and know what it turns off: the host's PID and network namespaces, `--privileged`, and the containerd image store."
minutes: 13
objectives:
  - Turn on `userns-remap` with the default user or your own, and read it in `docker info`
  - Work out which host UID a container UID becomes, and why host files show up as nobody
  - Prepare bind-mounted folders for a remapped container, and know that volumes are ready already
  - Opt a container out with `--userns=host`, and know what remapping refuses
sources:
  - title: Isolate containers with a user namespace
    url: https://docs.docker.com/engine/security/userns-remap/
  - title: dockerd reference
    url: https://docs.docker.com/reference/cli/dockerd/
resources:
  - title: "user_namespaces(7)"
    url: https://man7.org/linux/man-pages/man7/user_namespaces.7.html
    kind: reference
    note: "How the kernel maps IDs in a user namespace, including uid_map's three columns."
  - title: "subuid(5)"
    url: https://man7.org/linux/man-pages/man5/subuid.5.html
    kind: reference
    note: "The format of /etc/subuid and /etc/subgid."
---

## Remapping against rootless

The last lesson moved the whole daemon out of root. `userns-remap` keeps `dockerd` as root and moves only the containers: each one runs in a user namespace whose IDs come from a subordinate range that root gives a user. Root in a container is then an unprivileged UID on the host, for every container of that daemon, without anyone changing how they run Docker.

| | Default | `userns-remap` | Rootless |
| --- | --- | --- | --- |
| `dockerd` runs as | root | root | the user |
| Container root on the host | root | the range's first UID | the user |
| Set up by | nothing | root, once, in `daemon.json` | each user, for their own daemon |
| `--memory`, `--cpus` | work | work | need systemd |
| Image store | containerd | the classic `overlay2` | containerd |

## Turning it on

`"userns-remap": "default"` uses a user called `dockremap`. On most distributions the daemon creates it; the sandbox's image already has it, with a range:

```console
$ grep dockremap /etc/subuid /etc/subgid
/etc/subuid:dockremap:165536:65536
/etc/subgid:dockremap:165536:65536
```

Add the key to `/etc/docker/daemon.json`, keeping what is there, and restart the daemon. In the sandbox that is `sandbox-dockerd restart`; on a host with systemd, `sudo systemctl restart docker`:

```sh
jq '. + {"userns-remap": "default"}' /etc/docker/daemon.json > /tmp/daemon.json && cp /tmp/daemon.json /etc/docker/daemon.json
sandbox-dockerd restart
docker info -f '{{json .SecurityOptions}} {{.DockerRootDir}} {{.Driver}}'
```

```console
$ docker info -f '{{json .SecurityOptions}} {{.DockerRootDir}} {{.Driver}}'
["name=seccomp,profile=builtin","name=userns","name=cgroupns"] /var/lib/docker/165536.165536 overlay2
$ docker image ls -q | wc -l
0
```

Three things changed:

- **`name=userns`** under Security Options says the daemon remaps.
- **The data root moved** to `/var/lib/docker/165536.165536`, named after the range. Images, containers and volumes from before are still in `/var/lib/docker`, hidden until remapping is off again. Each range has its own, so images are pulled again.
- **The storage driver is `overlay2`.** The daemon logs `userns remapping enabled, disabling containerd snapshotter`: with remapping on, it uses the classic image store.

## The mapping

Every container gets the same map: container UID *n* is host UID 165536 + *n*, for 65,536 IDs.

```console
$ docker run --rm alpine:3.22 cat /proc/self/uid_map
         0     165536      65536
```

That differs from rootless mode, where container root was the user and the range started at UID 1. Here the whole range is used, from container UID 0:

```diagram userns-remap
```

```console
$ docker run -d --name as-root alpine:3.22 sleep 300
$ docker run -d --name as-1000 --user 1000 alpine:3.22 sleep 300
$ ps -eo user,comm | grep -w sleep
165536   sleep
166536   sleep
```

Host IDs outside the range have no name inside, so the container sees them as `nobody`, 65534. The daemon still runs the container's cgroups as root, so `--memory 64m` sets `memory.max` to 67108864, unlike rootless mode without systemd.

```quiz
id: remap-uid
question: "A daemon has `\"userns-remap\": \"default\"` and `dockremap:165536:65536`. A container runs as `--user 1000`. Which UID does the host see?"
options:
  - "1000"
  - "165536"
  - text: "166536"
    correct: true
  - "166535"
explain: "With userns-remap the range covers container UIDs from 0 up, so UID *n* is 165536 + *n*: 165536 + 1000 = 166536. The − 1 belongs to rootless mode, where UID 0 is the user."
```

## Files and volumes

A bind-mounted host folder keeps its host owner, which is outside the range. Container root is not root there:

```console
$ mkdir -p /root/lab/u && docker run --rm -v /root/lab/u:/u alpine:3.22 touch /u/f
touch: /u/f: Permission denied
$ docker run --rm -v /etc/hostname:/h alpine:3.22 sh -c 'ls -ln /h; echo x >> /h'
-rw-r--r--    1 65534    65534            6 Sep 28 10:57 /h
sh: can't create /h: Permission denied
```

That is the protection working: a container that mounts a host file cannot change it. For a folder the container should write, give it to the range, and the container sees it as its own root's:

```console
$ chown 165536:165536 /root/lab/u
$ docker run --rm -v /root/lab/u:/u alpine:3.22 sh -c 'touch /u/f; ls -ln /u'
total 0
-rw-r--r--    1 0        0                0 Sep 28 10:59 f
$ ls -ln /root/lab/u
total 0
-rw-r--r--    1 165536   165536           0 Sep 28 10:59 f
```

Volumes need nothing: the daemon creates them in the remapped data root, owned by the range, so container root can write them.

## What remapping refuses

Sharing one of the host's namespaces would hand a container the host's IDs, so the daemon refuses it:

| Flag | Result |
| --- | --- |
| `--pid=host` | `cannot share the host PID namespace when user namespaces are enabled` |
| `--network=host` | `cannot share the host's network namespace when user namespaces are enabled` |
| `--privileged` | `privileged mode is incompatible with user namespaces.  You must run the container in the host namespace when running privileged mode` |
| `--ipc=host` | fails as the container starts, mounting `mqueue`: `operation not permitted` |
| `--uts=host` | works: a hostname grants nothing |

A container that really needs one of these opts out of remapping with **`--userns=host`**, and runs with the host's IDs, as on a daemon without remapping:

```console
$ docker run --rm --userns=host --network=host alpine:3.22 cat /proc/self/uid_map
         0          0 4294967295
```

In Compose, the same is `userns_mode: host`. Plugins and volume or storage drivers that do not know about the mapping can also break, since they see files owned by the range. And inside a remapped container, root cannot create device files with `mknod`.

```quiz
id: refused
question: "On a daemon with `userns-remap`, which of these starts without `--userns=host`?"
options:
  - "`docker run --pid=host alpine:3.22 ps`"
  - "`docker run --privileged alpine:3.22 true`"
  - text: "`docker run --uts=host alpine:3.22 hostname`"
    correct: true
  - "`docker run --network=host alpine:3.22 ip addr`"
explain: "The host's PID and network namespaces and privileged mode would give the container the host's IDs, so the daemon refuses them. Sharing the hostname grants nothing."
```

## Your own user

`userns-remap` also takes a user, `user:group`, or numeric IDs. The user needs ranges in both files, and ranges must not overlap other users':

```sh
adduser -D -H remap
echo remap:300000:65536 >> /etc/subuid
echo remap:300000:65536 >> /etc/subgid
```

Each missing piece stops the daemon as it starts, with the reason in its log (`sandbox-dockerd logs`):

| Missing | Log |
| --- | --- |
| the user | `Error during uid lookup for "remap": getent unable to find entry "remap" in passwd database` |
| its group, for `"remap"` without `:group` | `Error during gid lookup for "remap": getent unable to find entry "remap" in group database` |
| its range | `error creating ID mappings: no subuid ranges found for user "remap"` |

With all three, the data root becomes `/var/lib/docker/300000.300000`. Removing the key and restarting turns remapping off: the daemon goes back to `/var/lib/docker` and its images, and leaves the remapped data root on disk until you delete it.

```command
id: userns-host
question: "On a daemon with `userns-remap`, run `alpine:3.22` in the host's user namespace, and remove the container when it exits."
accept:
  - docker run --rm --userns=host alpine:3.22
  - docker run --userns=host --rm alpine:3.22
  - docker container run --rm --userns=host alpine:3.22
pattern: '^docker (container )?run (--rm --userns[= ]host|--userns[= ]host --rm) alpine:3\.22$'
```

```mistakes
- **Expecting the old images after turning remapping on.** They are in `/var/lib/docker`, and the remapped daemon uses `/var/lib/docker/<uid>.<gid>`.
- **Making a bind-mounted folder world-writable so a remapped container can write it.** Give it to the range with `chown 165536:165536` instead.
- **Using the rootless formula.** With `userns-remap`, container UID *n* is the range's start plus *n*.
- **Reaching for `--privileged` or `--network=host` on a remapped daemon.** Add `--userns=host`, and know that the container then runs as the host's root.
- **Replacing `daemon.json` with only the new key.** Keep the settings that are there, such as the sandbox's mirror.
- **A range that overlaps another user's.** Two users' containers would then share host UIDs.
```

## Practice

```task
id: remap-to-user
title: Containers as a range of your own
goal: |
  On node 1:

  - create a user `remap`, with its own group, and give it the subordinate UID and GID range `300000:65536`
  - make the daemon remap containers to `remap`, keeping everything else in `daemon.json`, and restart it
  - run a container `writer` from `alpine:3.22` with `/root/lab/userns/data` mounted at `/data`, running `sh -c 'echo hi > /data/hello; sleep infinity'`

  The container must be able to write the folder without the folder being writable by everyone.
hints:
  - "`adduser -D -H remap` creates the user and a group of the same name."
  - "`jq '. + {\"userns-remap\": \"remap\"}'` on `/etc/docker/daemon.json`, then `sandbox-dockerd restart`."
  - "Container root is host UID 300000: `chown 300000:300000 /root/lab/userns/data`."
checks:
  - name: The daemon remaps to remap's range
    run: docker info -f '{{json .SecurityOptions}}' | grep -o name=userns && docker info -f '{{.DockerRootDir}}'
    expect: |-
      name=userns
      /var/lib/docker/300000.300000
  - name: daemon.json still has the mirror
    run: docker info -f '{{.RegistryConfig.Mirrors}}'
    expect: "[http://mirror:5000/]"
  - name: writer runs with container UID 0 as host UID 300000
    run: docker exec writer cat /proc/self/uid_map | tr -s ' ' | sed 's/^ //'
    expect: 0 300000 65536
  - name: hello belongs to 300000 on the host, and the folder is not world-writable
    run: stat -c '%u %g' /root/lab/userns/data/hello && cat /root/lab/userns/data/hello && stat -c '%A' /root/lab/userns/data | cut -c9
    expect: |-
      300000 300000
      hi
      -
solution: |
  adduser -D -H remap
  echo remap:300000:65536 >> /etc/subuid
  echo remap:300000:65536 >> /etc/subgid
  jq '. + {"userns-remap": "remap"}' /etc/docker/daemon.json > /tmp/daemon.json && cp /tmp/daemon.json /etc/docker/daemon.json
  sandbox-dockerd restart
  mkdir -p /root/lab/userns/data && chown 300000:300000 /root/lab/userns/data
  docker run -d --name writer -v /root/lab/userns/data:/data alpine:3.22 sh -c 'echo hi > /data/hello; sleep infinity'
```

```exercise
id: host-agent
title: An agent that needs the host
prompt: |
  A monitoring agent must see the host's processes and network, and the daemon remaps containers. Write a Compose file with one service, `agent`, from `alpine:3.22`, running `sleep infinity` in the host's PID and network namespaces.

  The checker turns on `userns-remap` if it is off, then runs `docker compose up -d` in the file's folder.
file: /root/lab/userns/agent/compose.yaml
lang: yaml
starter: |
  services:
    agent:
      image: alpine:3.22
      command: sleep infinity
lint:
  - name: Shares the host's PID namespace
    match: 'pid:\s*"?host'
  - name: Shares the host's network
    match: 'network_mode:\s*"?host'
before: |
  if ! docker info -f '{{json .SecurityOptions}}' 2>/dev/null | grep -q name=userns; then
    jq '. + {"userns-remap": "default"}' /etc/docker/daemon.json > /tmp/daemon.json && cp /tmp/daemon.json /etc/docker/daemon.json && sandbox-dockerd restart >/dev/null
  fi
  cd /root/lab/userns/agent && docker compose down >/dev/null 2>&1; true
checks:
  - name: agent runs in the host's PID and network namespaces
    run: cd /root/lab/userns/agent && docker compose up -d >/dev/null 2>&1; docker inspect -f '{{.HostConfig.PidMode}} {{.HostConfig.NetworkMode}} {{.State.Running}}' $(docker compose ps -q agent)
    expect: host host true
  - name: It runs with the host's user IDs
    run: cd /root/lab/userns/agent && cat /proc/$(docker inspect -f '{{.State.Pid}}' $(docker compose ps -q agent))/uid_map | tr -s ' ' | sed 's/^ //'
    expect: 0 0 4294967295
solution: |
  services:
    agent:
      image: alpine:3.22
      command: sleep infinity
      pid: host
      network_mode: host
      userns_mode: host
```
