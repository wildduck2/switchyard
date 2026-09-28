---
id: security-model
title: The Docker security model
summary: A container is an ordinary process with walls around it, sharing the host's kernel. Learn which kernel features build those walls, why a container running as root is still root, and why anyone who can talk to the Docker daemon effectively owns the host. Everything else in this module builds on this picture.
minutes: 14
objectives:
  - Name the kernel features that isolate containers, and what each one limits
  - Explain why access to the Docker socket equals root access to the host
  - Know what rootless mode and user namespace remapping change
  - Read the daemon's security options and a container's user from the CLI
sources:
  - title: Docker Engine security
    url: https://docs.docker.com/engine/security/
  - title: Rootless mode
    url: https://docs.docker.com/engine/security/rootless/
  - title: Isolate containers with a user namespace
    url: https://docs.docker.com/engine/security/userns-remap/
resources:
  - title: "Protect the Docker daemon socket"
    url: https://docs.docker.com/engine/security/protect-access/
    kind: docs
    note: "If the daemon must be reachable remotely: SSH or TLS, never plain TCP."
  - title: "Docker security non-events"
    url: https://docs.docker.com/engine/security/non-events/
    kind: docs
    note: "Real kernel vulnerabilities that the default container protections already blocked."
  - title: "CIS Docker Benchmark"
    url: https://www.cisecurity.org/benchmark/docker
    kind: guide
    note: "The industry checklist for hardening Docker hosts and containers."
  - title: "Docker Bench for Security"
    url: https://github.com/docker/docker-bench-security
    kind: tool
    note: "A script that checks a host against the CIS benchmark."
  - title: "Container Security (Liz Rice)"
    url: https://www.oreilly.com/library/view/container-security/9781492056690/
    kind: book
    note: "The best single book on how namespaces, cgroups and capabilities protect containers."
---

## Walls around a process

From [[containers-from-zero]]: a container is a process on the host, started with **namespaces** (its own view of processes, network, mounts and hostname) and **cgroups** (limits on memory, CPU and processes). It shares the host's **kernel**. That makes containers light, and it means a kernel bug or a careless setting can let a process climb over the walls.

Docker adds more layers by default, which the next lessons tune:

```diagram security-layers
```

- **Capabilities**: root's powers split into pieces. Containers get a reduced set.
- **Seccomp**: a filter that blocks dangerous system calls.
- **AppArmor or SELinux**, on hosts that have them: rules about files and operations.

```console
$ docker info --format '{{json .SecurityOptions}}'
["name=seccomp,profile=builtin","name=cgroupns"]
```

`name=cgroupns` means each container gets a cgroup namespace of its own, the default on cgroup v2. On Ubuntu hosts you would also see `name=apparmor,profile=docker-default`, and on hosts configured for it, `name=userns` or `name=rootless`.

## Root in a container is root

Unless the image or the command says otherwise, the process runs as **user 0**:

```console
$ docker run --rm alpine:3.22 id -u
0
```

It is the host's UID 0, with fewer capabilities and a filter in front. If it escapes, through a kernel bug or a mounted host folder, it is root on the host. That is why Lesson 2 makes containers run as ordinary users.

```quiz
id: root-uid
question: A process runs as root inside a container on a normal Docker Engine. Which UID does the host's kernel see?
options:
  - A random high UID
  - text: 0, the same root, with fewer capabilities and filters around it
    correct: true
  - The UID of the user who ran docker
  - None; containers have no UIDs
explain: Only user namespace remapping or rootless mode map container root to an unprivileged host user.
```

## The daemon is the crown jewels

`dockerd` runs as root, and it does whatever its API is asked: start a container with the host's `/` mounted, with every capability, in the host's namespaces. So **whoever can talk to it is root on the host**:

```sh
docker run --rm -it -v /:/host alpine:3.22 chroot /host    # a root shell on the host
```

```diagram daemon-socket
```

Consequences:

- Membership in the `docker` group is equivalent to root. Grant it like root.
- Mounting `/var/run/docker.sock` into a container hands that container the host. Some tools (CI runners, reverse proxies that watch containers) ask for it; understand what you are giving away, and prefer read-only proxies to the API or rootless setups.
- Never expose the API on plain TCP. Use SSH (`DOCKER_HOST=ssh://...`) or TLS.

Two features reduce the blast radius:

- **Rootless mode** runs the daemon and containers as an ordinary user. A breakout lands in that user's account.
- **User namespace remapping** (`userns-remap`) maps root in containers to an unprivileged range of host UIDs.

Both have limitations (for example around some networking and storage features), so check them against your needs.

```quiz
id: socket-mount
question: A monitoring container asks for `-v /var/run/docker.sock:/var/run/docker.sock`. What does it get?
options:
  - Read-only access to container logs
  - text: Full control of the Docker daemon, and through it root on the host
    correct: true
  - Nothing unless it runs as root
  - Access only to its own container
explain: The API has no read-only mode on this socket. Treat such tools as fully trusted.
```

```command
id: secopts-cmd
question: Print the daemon's security options as JSON.
accept:
  - docker info --format '{{json .SecurityOptions}}'
  - docker info -f '{{json .SecurityOptions}}'
  - docker system info --format '{{json .SecurityOptions}}'
  - docker info --format "{{json .SecurityOptions}}"
pattern: '^docker (system )?info (-f|--format)[ =](''|")\{\{ ?json \.SecurityOptions ?\}\}(''|")$'
```

```mistakes
- **Adding people to the `docker` group casually.** It is root.
- **Mounting the Docker socket** into containers that do not absolutely need it.
- **Assuming "it is in a container" means "it is contained"** while it runs as root with host mounts.
- **Exposing the daemon on TCP without TLS.**
```

## Practice

```task
id: secopts
title: Look at the defaults
goal: |
  Save the daemon's security options, as JSON, into `/root/lab/m10/secopts.json`. Save the UID that a default `alpine:3.22` container runs as into `/root/lab/m10/default-uid.txt`.
checks:
  - name: secopts.json matches the daemon and lists seccomp
    run: test "$(cat /root/lab/m10/secopts.json)" = "$(docker info --format '{{json .SecurityOptions}}')" && echo match; grep -o 'name=seccomp' /root/lab/m10/secopts.json
    expect: |-
      match
      name=seccomp
  - name: The default UID is 0
    run: cat /root/lab/m10/default-uid.txt
    expect: "0"
solution: |
  mkdir -p /root/lab/m10
  docker info --format '{{json .SecurityOptions}}' > /root/lab/m10/secopts.json
  docker run --rm alpine:3.22 id -u > /root/lab/m10/default-uid.txt
```

```exercise
id: audit
title: A quick container audit
prompt: |
  Write `audit.sh NAME`, printing the risky settings of a container, one word per line, **sorted**, from this list:

  - `docker-socket` when `/var/run/docker.sock` is mounted into it
  - `no-memory-limit` when it has no memory limit
  - `privileged` when it runs with `--privileged`
  - `root-user` when it runs as root (no user set, or `root`, `0` or `0:0`)

  Print `ok` when none apply. The checker audits three containers.
file: /root/lab/m10/audit.sh
lang: shell
starter: |
  #!/bin/sh
  # usage: audit.sh NAME
before: |
  docker rm -f a-plain a-risky a-tight >/dev/null 2>&1
  docker run -d --name a-plain alpine:3.22 sleep 1d >/dev/null
  docker run -d --name a-risky --privileged -v /var/run/docker.sock:/var/run/docker.sock alpine:3.22 sleep 1d >/dev/null
  docker run -d --name a-tight --user 1000:1000 -m 64m alpine:3.22 sleep 1d >/dev/null
checks:
  - name: A default container
    run: sh /root/lab/m10/audit.sh a-plain | paste -sd ' '
    expect: no-memory-limit root-user
  - name: A risky container
    run: sh /root/lab/m10/audit.sh a-risky | paste -sd ' '
    expect: docker-socket no-memory-limit privileged root-user
  - name: A hardened container
    run: sh /root/lab/m10/audit.sh a-tight
    expect: ok
solution: |
  #!/bin/sh
  # usage: audit.sh NAME
  out=$(
    [ "$(docker inspect -f '{{range .Mounts}}{{.Destination}} {{end}}' "$1" | grep -c /var/run/docker.sock)" -gt 0 ] && echo docker-socket
    [ "$(docker inspect -f '{{.HostConfig.Memory}}' "$1")" = 0 ] && echo no-memory-limit
    [ "$(docker inspect -f '{{.HostConfig.Privileged}}' "$1")" = true ] && echo privileged
    case "$(docker inspect -f '{{.Config.User}}' "$1")" in ""|root|0|0:0) echo root-user ;; esac
  )
  if [ -n "$out" ]; then echo "$out" | sort; else echo ok; fi
```
