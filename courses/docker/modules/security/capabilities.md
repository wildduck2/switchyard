---
id: capabilities
title: Capabilities and privileges
summary: Linux splits root's power into about forty capabilities, and a container gets fourteen of them by default. Learn what they are, how to drop all of them and add back only what a process needs, why `--privileged` undoes nearly every protection, and how `no-new-privileges` stops a process from gaining more than it started with.
minutes: 15
objectives:
  - Explain capabilities, and list what containers get by default
  - Drop every capability with `--cap-drop ALL` and add back single ones with `--cap-add`
  - Read a process's effective capabilities from `/proc/1/status`
  - Explain the danger of `--privileged`, and what `--security-opt no-new-privileges` prevents
sources:
  - title: "Docker Engine security: Linux kernel capabilities"
    url: https://docs.docker.com/engine/security/#linux-kernel-capabilities
  - title: "Running containers: runtime privilege and Linux capabilities"
    url: https://docs.docker.com/engine/containers/run/#runtime-privilege-and-linux-capabilities
  - title: "docker container run: --security-opt"
    url: https://docs.docker.com/reference/cli/docker/container/run/#security-opt
resources:
  - title: "capabilities(7) manual page"
    url: https://man7.org/linux/man-pages/man7/capabilities.7.html
    kind: reference
    note: "Every capability and exactly what it allows."
  - title: "docker container run: --privileged"
    url: https://docs.docker.com/reference/cli/docker/container/run/#privileged
    kind: reference
    note: "What privileged mode turns off, in Docker's own words."
  - title: "Compose file reference: cap_drop"
    url: https://docs.docker.com/reference/compose-file/services/#cap_drop
    kind: reference
    note: "cap_drop, cap_add and security_opt in Compose files."
  - title: "Linux Capabilities in OpenShift (Red Hat)"
    url: https://www.redhat.com/en/blog/linux-capabilities-in-openshift
    kind: article
    note: "How a platform that runs every container without root thinks about capabilities."
---

## Root, in pieces

Traditionally, UID 0 could do anything. Linux **capabilities** split that power: `CHOWN` changes file owners, `NET_BIND_SERVICE` binds low ports, `NET_RAW` opens raw sockets (ping), `SYS_ADMIN` does dozens of administrative things, `SYS_MODULE` loads kernel modules, and so on.

A container's root keeps only a **default set of 14**: `AUDIT_WRITE`, `CHOWN`, `DAC_OVERRIDE`, `FOWNER`, `FSETID`, `KILL`, `MKNOD`, `NET_BIND_SERVICE`, `NET_RAW`, `SETFCAP`, `SETGID`, `SETPCAP`, `SETUID` and `SYS_CHROOT`. The dangerous ones, such as `SYS_ADMIN`, `NET_ADMIN`, `SYS_PTRACE` and `SYS_MODULE`, are not in it. That is why `mount` fails in a normal container even as root.

The effective set is a bitmask in `/proc/<pid>/status`:

```console
$ docker run --rm alpine:3.22 grep CapEff /proc/1/status
CapEff:	00000000a80425fb
$ docker run --rm --cap-drop ALL alpine:3.22 grep CapEff /proc/1/status
CapEff:	0000000000000000
```

`capsh --decode=00000000a80425fb` on a Linux host turns the mask into names.

## Drop all, add back what is needed

Most applications need **none** of the fourteen. Start from nothing and add single capabilities when something fails:

```sh
docker run -d --name chowner --cap-drop ALL --cap-add CHOWN alpine:3.22 sleep 1d
docker run --rm --cap-drop ALL --cap-add NET_RAW busybox ping -c1 127.0.0.1
```

```console
$ docker inspect -f '{{json .HostConfig.CapAdd}} {{json .HostConfig.CapDrop}}' chowner
["CAP_CHOWN"] ["ALL"]
$ docker run --rm --cap-drop ALL busybox ping -c1 127.0.0.1
ping: permission denied (are you root?)
```

Names work with or without the `CAP_` prefix; Docker stores them with it. Capabilities matter most for processes running as root; a non-root user (Lesson 2) has none in its effective set anyway, which is another reason to combine both.

In Compose:

```yaml
services:
  app:
    cap_drop: [ALL]
    cap_add: [NET_BIND_SERVICE]
    security_opt: ["no-new-privileges:true"]
```

```quiz
id: mount-fails
question: Why does `mount -t tmpfs none /mnt` fail inside a default container, even as root?
options:
  - Containers have no /mnt
  - text: Mounting needs `SYS_ADMIN`, which is not in the default capability set
    correct: true
  - tmpfs is not supported
  - seccomp blocks every mount
explain: Adding SYS_ADMIN would allow it, and much more. Use Docker's own --tmpfs instead.
```

## --privileged

`--privileged` gives the container **every** capability, all host devices, and turns off seccomp and AppArmor confinement:

```console
$ docker run --rm --privileged alpine:3.22 grep CapEff /proc/1/status
CapEff:	000001ffffffffff
$ docker run --rm --privileged alpine:3.22 ls /dev | wc -l
167
```

A privileged container can mount the host's disks and load kernel modules: it is root on the host. It exists for special cases such as running Docker inside Docker (which is exactly how your sandbox works), not for "it did not work otherwise". When something fails, find the one capability or device it needs.

## no-new-privileges

Programs with the setuid bit, such as `su` or `sudo`, run with their owner's rights. `--security-opt no-new-privileges` makes the kernel refuse such privilege gains for the container's processes, so a compromised non-root process cannot become root through a setuid binary:

```console
$ docker run --rm --security-opt no-new-privileges alpine:3.22 grep NoNewPrivs /proc/1/status
NoNewPrivs:	1
```

It has no effect on what the process already has, so it combines well with `--cap-drop ALL` and a non-root user.

```quiz
id: privileged-why
question: A tool's documentation says "run with --privileged". What should you do first?
options:
  - Run it; the documentation says so
  - text: Find out which capability or device it really needs, and grant only that
    correct: true
  - Run it as non-root with --privileged
  - Add every capability manually instead
explain: --privileged also disables seccomp and AppArmor and exposes all devices.
```

```command
id: cap-cmd
question: Run `nginx:alpine` in the background as `web` with every capability dropped except `NET_BIND_SERVICE`, `CHOWN`, `SETUID` and `SETGID`, in that order.
accept:
  - docker run -d --name web --cap-drop ALL --cap-add NET_BIND_SERVICE --cap-add CHOWN --cap-add SETUID --cap-add SETGID nginx:alpine
  - docker run -d --name web --cap-drop=ALL --cap-add=NET_BIND_SERVICE --cap-add=CHOWN --cap-add=SETUID --cap-add=SETGID nginx:alpine
pattern: '^docker (container )?run -d --name[ =]web --cap-drop[ =]ALL --cap-add[ =]NET_BIND_SERVICE --cap-add[ =]CHOWN --cap-add[ =]SETUID --cap-add[ =]SETGID nginx:alpine$'
```

```mistakes
- **`--privileged` as a fix for permission errors.** It removes almost every protection.
- **Keeping the default capabilities** when the app needs none of them.
- **Adding `SYS_ADMIN`**, which is nearly as broad as privileged mode.
- **Forgetting `no-new-privileges`** when setuid binaries are in the image.
```

## Practice

```task
id: locked
title: No capabilities, no escalation
goal: |
  Run `alpine:3.22` in the background as `locked` (`sleep 1d`) with **all** capabilities dropped and privilege escalation disabled.
checks:
  - name: No effective capabilities, and no new privileges
    run: docker exec locked grep -E '^(CapEff|NoNewPrivs):' /proc/1/status
    match: 'CapEff:\s+0000000000000000\nNoNewPrivs:\s+1'
solution: |
  docker run -d --name locked --cap-drop ALL --security-opt no-new-privileges alpine:3.22 sleep 1d
```

```task
id: chowner
title: Exactly one capability
goal: |
  Run `alpine:3.22` in the background as `chowner` (`sleep 1d`) with all capabilities dropped except `CHOWN`, and use it to change the owner of `/tmp` inside the container to `nobody`.
checks:
  - name: Only CHOWN was added, after dropping ALL
    run: docker inspect -f '{{json .HostConfig.CapAdd}} {{json .HostConfig.CapDrop}}' chowner
    match: '\["(CAP_)?CHOWN"\] \["ALL"\]'
  - name: /tmp belongs to nobody
    run: docker exec chowner stat -c %U /tmp
    expect: nobody
solution: |
  docker run -d --name chowner --cap-drop ALL --cap-add CHOWN alpine:3.22 sleep 1d
  docker exec chowner chown nobody /tmp
```

```exercise
id: pinger
title: The least privilege for ping
prompt: |
  Write `pinger.sh`, which replaces any container named `pinger` with a new one from `busybox` running `sleep 1d`, from which `ping` works, with **the smallest possible capability set** and privilege escalation disabled.

  The checker runs the script, reads the capabilities, and pings from inside.
file: /root/lab/m10/pinger.sh
lang: shell
starter: |
  #!/bin/sh
  docker rm -f pinger >/dev/null 2>&1
lint:
  - name: Drops every capability first
    match: '--cap-drop[ =]ALL'
checks:
  - name: The script starts pinger
    run: sh /root/lab/m10/pinger.sh >/dev/null 2>&1; docker inspect -f '{{.State.Running}}' pinger
    expect: "true"
  - name: Only NET_RAW is effective, and no new privileges
    run: docker exec pinger grep -E '^(CapEff|NoNewPrivs):' /proc/1/status
    match: 'CapEff:\s+0000000000002000\nNoNewPrivs:\s+1'
  - name: ping works
    run: docker exec pinger ping -c1 -W1 127.0.0.1 >/dev/null 2>&1 && echo pong
    expect: pong
solution: |
  #!/bin/sh
  docker rm -f pinger >/dev/null 2>&1
  docker run -d --name pinger --cap-drop ALL --cap-add NET_RAW --security-opt no-new-privileges busybox sleep 1d
```
