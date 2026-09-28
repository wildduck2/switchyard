---
id: daemon-security-defaults
title: Daemon security defaults
summary: "A flag on each `docker run` works only while everyone remembers it. Four `daemon.json` keys make the safe choice the default: `no-new-privileges` for every container, `\"icc\": false` and a default bind address for the default bridge, and a seccomp profile of your own. Learn what each one reaches, how one container opts out, and what goes wrong when the profile file does."
minutes: 13
objectives:
  - Turn on `no-new-privileges` for every container, and opt one container out
  - 'Stop containers on the default bridge from reaching each other with `"icc": false`, and do the same for a network of your own'
  - Make `-p` publish on `127.0.0.1` unless a command says otherwise, and know which networks that covers
  - Set a daemon-wide seccomp profile derived from Docker's own, and send one container back to the builtin profile
sources:
  - title: dockerd reference
    url: https://docs.docker.com/reference/cli/dockerd/
  - title: Seccomp security profiles for Docker
    url: https://docs.docker.com/engine/security/seccomp/
  - title: Bridge network driver
    url: https://docs.docker.com/engine/network/drivers/bridge/
resources:
  - title: "Docker's default seccomp profile"
    url: https://github.com/moby/profiles/blob/main/seccomp/default.json
    kind: reference
    note: "The profile the daemon builds in, as a file to start your own from."
  - title: "No New Privileges Flag"
    url: https://docs.kernel.org/userspace-api/no_new_privs.html
    kind: reference
    note: "What the kernel's no_new_privs flag does to setuid programs and file capabilities."
---

## Defaults, not flags

[[security]] hardened containers one at a time: `--security-opt no-new-privileges`, a seccomp profile, `-p 127.0.0.1:...`. Each is one flag someone can forget. These `daemon.json` keys make the safer choice the default for everything the daemon runs:

| Key | Default | Safer value | Reaches |
| --- | --- | --- | --- |
| `no-new-privileges` | `false` | `true` | every container |
| `icc` | `true` | `false` | the default bridge only |
| `ip` | `0.0.0.0` | `127.0.0.1` | the default bridge only |
| `seccomp-profile` | `builtin` | a stricter file | every container |

Three things hold for all four:

- **A container can opt out** with a flag of its own, so they are defaults, not a policy; the next lesson, on authorization plugins, turns to enforcing one.
- **Builds do not get them.** BuildKit runs `RUN` steps itself: a build on a daemon with `no-new-privileges` and a profile that forbids `mkdir` still runs setuid programs and creates folders.
- **Only a restart applies them.** On `SIGHUP` the daemon logs `Reloaded configuration`, but `docker info` keeps the old values until `sandbox-dockerd restart`.

Other daemon settings with a security side have their own lessons: `userns-remap` in this module, `default-ulimits` in [[configuring-containers]], `userland-proxy` in [[advanced-networking]], TLS on `hosts` in [[contexts-api-and-plugins]], and `insecure-registries`, which production hosts leave empty, in [[registries-and-distribution]].

## no-new-privileges for every container

A setuid program runs with its owner's rights, whoever starts it. An image with one, such as `sudo`, `su` or a careless copy of a shell, lets a non-root user become root:

```dockerfile
FROM debian:bookworm-slim
RUN cp /bin/bash /usr/local/bin/rootbash && chmod 4755 /usr/local/bin/rootbash
USER 1000
```

Built with `docker build -t suid-demo .`, the image gives UID 1000 root:

```console
$ docker run --rm suid-demo rootbash -p -c id
uid=1000 gid=0(root) euid=0(root) groups=0(root)
```

`euid=0` is root. With `no-new-privileges`, the kernel ignores setuid bits and file capabilities when a program starts, for the container's first process and everything it runs:

```sh
jq '. + {"no-new-privileges": true}' /etc/docker/daemon.json > /tmp/daemon.json && cp /tmp/daemon.json /etc/docker/daemon.json
sandbox-dockerd restart
```

```console
$ docker info -f '{{json .SecurityOptions}}'
["name=seccomp,profile=builtin","name=cgroupns","name=no-new-privileges"]
$ docker run --rm suid-demo rootbash -p -c 'id; grep NoNewPrivs /proc/self/status'
uid=1000 gid=0(root) groups=0(root)
NoNewPrivs:	1
```

A container that really needs a setuid program turns it off for itself, with `--security-opt no-new-privileges=false`, or in Compose:

```yaml
services:
  admin:
    image: suid-demo
    security_opt:
      - no-new-privileges:false
```

The daemon's default is not part of a container's configuration: `docker inspect -f '{{.HostConfig.SecurityOpt}}'` shows `[]` for a container that did not ask for anything, and `[no-new-privileges=false]` for one that opted out with the flag. To see what a container really has, read `NoNewPrivs` in its `/proc/<pid>/status`.

```quiz
id: nnp-inspect
question: "The daemon has `\"no-new-privileges\": true`. `docker inspect -f '{{.HostConfig.SecurityOpt}}' web` prints `[]`. What does that tell you?"
options:
  - "web runs without no-new-privileges"
  - text: "web did not set anything of its own, so it has the daemon's default: no-new-privileges"
    correct: true
  - "The daemon was not restarted after the change"
  - "web is a build step, which the default does not reach"
explain: "HostConfig.SecurityOpt lists only what a container asked for. Daemon defaults are applied when the container starts, and show in `docker info` and in the process's `/proc/<pid>/status`."
```

## Containers that cannot reach each other

Containers on the same bridge can open any port on each other. `"icc": false`, for inter-container communication, makes the node drop traffic from one container on the default bridge to another:

```diagram icc-bridge
```

```console
$ docker run -d --name web1 nginx:alpine
$ docker run -d --name web2 -p 8081:80 nginx:alpine
$ docker run --rm alpine:3.22 wget -qO- -T 3 http://172.17.0.2
wget: download timed out
$ docker network inspect bridge -f '{{index .Options "com.docker.network.bridge.enable_icc"}}'
false
$ iptables -S DOCKER-FORWARD | grep docker0
-A DOCKER-FORWARD -i docker0 -o docker0 -j DROP
-A DOCKER-FORWARD -i docker0 ! -o docker0 -j ACCEPT
```

The first rule drops what goes from `docker0` back into `docker0`; the second lets containers out. What still works:

- **Published ports**, from other hosts and from containers too: a container that asks for the node's address and port 8081 reaches web2 through the DNAT rule, so `icc` is no firewall between published services.
- **The node itself** reaches every container, and containers reach the internet.
- **`--link`**, deprecated, still opens the linked container's exposed ports.

`icc` is a setting of the default bridge. Networks you create, and so every Compose project, keep letting their containers talk, which is usually what they are for. A network that should not gets the same option when it is created:

```sh
docker network create -o com.docker.network.bridge.enable_icc=false locked
```

```yaml
networks:
  default:
    driver_opts:
      com.docker.network.bridge.enable_icc: "false"
```

Names still resolve on such a network; the connections time out.

```quiz
id: icc-still-works
question: "The daemon has `\"icc\": false`. web1 and web2 run on the default bridge, and web2 publishes `-p 8081:80`. Which of these still works?"
options:
  - "web1 fetches `http://172.17.0.3` from web2"
  - "web1 pings web2"
  - text: "Another host opens port 8081 on the node"
    correct: true
  - "Nothing: containers on the default bridge are cut off"
explain: "`icc` drops only traffic from one container on docker0 to another. Published ports, the node itself and traffic out to the internet are unaffected."
```

## A default address for published ports

`-p 8081:80` publishes on every address of the host, `0.0.0.0` and `[::]`. `"ip": "127.0.0.1"` changes that default for the default bridge, so forgetting the address fails safe:

```console
$ docker run -d --name web -p 8081:80 nginx:alpine
$ docker port web
80/tcp -> 127.0.0.1:8081
$ docker run -d --name public -p 0.0.0.0:8082:80 nginx:alpine
$ docker port public
80/tcp -> 0.0.0.0:8082
```

An address in the command still wins. Like `icc`, the key does not reach networks you create or Compose's:

```console
$ docker network create pubnet
$ docker run -d --name web4 --network pubnet -p 8083:80 nginx:alpine
$ docker port web4
80/tcp -> 0.0.0.0:8083
80/tcp -> [::]:8083
```

Such a network takes `-o com.docker.network.bridge.host_binding_ipv4=127.0.0.1`, as [[networking]] showed. In the sandbox, a port on `127.0.0.1` answers on the node but not in your browser, which reaches the node through its own address.

## A daemon-wide seccomp profile

`"seccomp-profile"` replaces the profile every container gets. Start from Docker's own, an allowlist of the calls ordinary programs need, and take away what your workloads never use. Here `mkdir` goes, as in [[security]], only because the effect is easy to see:

```sh
mkdir -p /etc/docker/seccomp && cd /etc/docker/seccomp
curl -fsSLo default.json https://raw.githubusercontent.com/moby/profiles/main/seccomp/default.json
jq '.syscalls[].names -= ["mkdir", "mkdirat"]' default.json > strict.json
jq '. + {"seccomp-profile": "/etc/docker/seccomp/strict.json"}' /etc/docker/daemon.json > /tmp/daemon.json && cp /tmp/daemon.json /etc/docker/daemon.json
sandbox-dockerd restart
```

```console
$ docker info -f '{{json .SecurityOptions}}'
["name=seccomp,profile=/etc/docker/seccomp/strict.json","name=cgroupns"]
$ docker run --rm alpine:3.22 mkdir /tmp/x
mkdir: can't create directory '/tmp/x': Operation not permitted
$ docker run -d --name web nginx:alpine
$ docker logs web 2>&1 | tail -1
nginx: [emerg] mkdir() "/var/cache/nginx/client_temp" failed (1: Operation not permitted)
```

A daemon-wide profile has to fit every workload on the host, and nginx creates folders when it starts. A container the profile does not fit chooses another one:

| `--security-opt` | Profile |
| --- | --- |
| nothing | the daemon's |
| `seccomp=builtin` | Docker's default |
| `seccomp=/path/profile.json` | that file |
| `seccomp=unconfined` | none |

`--privileged` also runs without one. `builtin` is the fix for a container the daemon's profile breaks; `unconfined` takes away Docker's protection too.

A file of your own replaces the builtin profile rather than adding to it. `docker info` warns about any profile but the builtin one, `WARNING: daemon is not using the default seccomp profile`, and a profile that allows everything except a few calls deserves it: under one that blocks only `mkdir`, `unshare -U` works, which the builtin profile refuses.

The file is read when a container starts, not only when the daemon does:

- **A missing file** stops the daemon from starting: `opening seccomp profile (/etc/docker/seccomp/nope.json) failed: open /etc/docker/seccomp/nope.json: no such file or directory`.
- **Broken JSON** lets the daemon start and every container fail: `Decoding seccomp profile failed: invalid character 'b' looking for beginning of object key string`.

```quiz
id: weaker-profile
question: "A daemon's `seccomp-profile` has `\"defaultAction\": \"SCMP_ACT_ALLOW\"` and blocks only `ptrace`. Compared with running on the builtin profile, containers are…"
options:
  - "Safer: they lose ptrace and keep every other protection"
  - text: "Less protected: the file replaces the builtin profile, so the calls it blocked are allowed again"
    correct: true
  - "The same: the daemon merges the file into the builtin profile"
  - "Refused: the daemon accepts only profiles that deny by default"
explain: "The daemon uses exactly one profile per container. An allow-everything profile with one exception gives back `unshare`, `keyctl` and the rest of what the builtin profile blocks. Derive yours from the default with jq instead."
```

```command
id: nnp-opt-out
question: "The daemon sets `no-new-privileges`. Run `alpine:3.22` with it turned off for this container only, and remove the container when it exits."
accept:
  - docker run --rm --security-opt no-new-privileges=false alpine:3.22
  - docker run --security-opt no-new-privileges=false --rm alpine:3.22
  - docker run --rm --security-opt no-new-privileges:false alpine:3.22
  - docker container run --rm --security-opt no-new-privileges=false alpine:3.22
pattern: '^docker (container )?run (--rm --security-opt[= ]no-new-privileges[=:]false|--security-opt[= ]no-new-privileges[=:]false --rm) alpine:3\.22$'
```

```mistakes
- **Expecting `icc` or `ip` to cover every network.** Both change the default bridge only; networks you create, Compose's among them, need `enable_icc` and `host_binding_ipv4` options of their own.
- **Treating `"icc": false` as a firewall between services.** A container still reaches another one's published port through the node's address.
- **An allow-everything profile with a few exceptions as the daemon's default.** It replaces the builtin profile; start from Docker's default and remove calls.
- **`seccomp=unconfined` for a container the daemon's profile breaks.** `seccomp=builtin` gives it Docker's default instead of nothing.
- **Looking for the daemon's defaults in `docker inspect`.** It shows what a container asked for; `docker info` and `/proc/<pid>/status` show what it got.
- **Reloading after changing these keys.** None of them takes effect until the daemon restarts.
- **Replacing `daemon.json` with only the new keys.** Merge them in with jq, keeping the sandbox's mirror and socket.
```

## Practice

```task
id: safe-defaults
title: Safe defaults for a node
goal: |
  On node 1:

  - make these the daemon's defaults, keeping everything else in `daemon.json`, and restart it:
    - setuid programs cannot raise a container's privileges
    - containers on the default bridge cannot reach each other
    - `-p` without an address publishes on `127.0.0.1` only
  - run `web` from `nginx:alpine` on the default bridge, publishing container port 80 on host port 8081 without writing an address
  - run `admin` from `alpine:3.22` running `sleep infinity`, the one container allowed to gain privileges through setuid programs
hints:
  - "The keys are `no-new-privileges`, `icc` and `ip`; merge them in with `jq '. + {...}'` and run `sandbox-dockerd restart`."
  - "`--security-opt no-new-privileges=false` opts a single container out."
checks:
  - name: The daemon sets no-new-privileges
    run: docker info -f '{{json .SecurityOptions}}' | grep -o name=no-new-privileges
    expect: name=no-new-privileges
  - name: The default bridge drops traffic between containers and publishes on 127.0.0.1
    run: docker network inspect bridge -f '{{index .Options "com.docker.network.bridge.enable_icc"}} {{index .Options "com.docker.network.bridge.host_binding_ipv4"}}'
    expect: false 127.0.0.1
  - name: daemon.json still has the mirror
    run: docker info -f '{{.RegistryConfig.Mirrors}}'
    expect: "[http://mirror:5000/]"
  - name: web publishes port 8081 on 127.0.0.1 only
    run: docker port web 80
    expect: 127.0.0.1:8081
  - name: Another container on the default bridge cannot reach web
    run: ip=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' web) && docker run --rm alpine:3.22 sh -c "wget -qO- -T 3 http://$ip >/dev/null 2>&1 && echo reachable || echo blocked"
    expect: blocked
  - name: web cannot gain privileges, admin can
    run: echo $(docker exec web awk '/^NoNewPrivs/{print $2}' /proc/1/status) $(docker exec admin awk '/^NoNewPrivs/{print $2}' /proc/1/status)
    expect: 1 0
solution: |
  jq '. + {"no-new-privileges": true, "icc": false, "ip": "127.0.0.1"}' /etc/docker/daemon.json > /tmp/daemon.json && cp /tmp/daemon.json /etc/docker/daemon.json
  sandbox-dockerd restart
  docker run -d --name web -p 8081:80 nginx:alpine
  docker run -d --name admin --security-opt no-new-privileges=false alpine:3.22 sleep infinity
```

```exercise
id: opt-outs
title: Two services that need exceptions
prompt: |
  This node's daemon sets `no-new-privileges` and a seccomp profile of its own for every container, and that profile forbids creating folders. Write a Compose file with two services:

  - `web`, from `nginx:alpine`, which creates cache folders when it starts: it goes back to Docker's builtin seccomp profile, not to none, and keeps `no-new-privileges`
  - `tools`, from `alpine:3.22` running `sleep infinity`, which must be able to gain privileges through setuid programs, and keeps the daemon's seccomp profile

  The checker sets up the daemon, then runs `docker compose up -d` in the file's folder.
file: /root/lab/defaults/compose.yaml
lang: yaml
starter: |
  services:
    web:
      image: nginx:alpine
    tools:
      image: alpine:3.22
      command: sleep infinity
lint:
  - name: One service goes back to the builtin seccomp profile
    match: 'seccomp[:=]builtin'
  - name: One service turns off no-new-privileges
    match: 'no-new-privileges[:=]false'
before: |
  mkdir -p /etc/docker/seccomp
  printf '{"defaultAction":"SCMP_ACT_ALLOW","syscalls":[{"names":["mkdir","mkdirat"],"action":"SCMP_ACT_ERRNO"}]}' > /etc/docker/seccomp/no-mkdir.json
  opts=$(docker info -f '{{json .SecurityOptions}}' 2>/dev/null)
  case $opts in
    *profile=/etc/docker/seccomp/no-mkdir.json*name=no-new-privileges*) ;;
    *) jq '. + {"no-new-privileges": true, "seccomp-profile": "/etc/docker/seccomp/no-mkdir.json"}' /etc/docker/daemon.json > /tmp/daemon.json && cp /tmp/daemon.json /etc/docker/daemon.json && sandbox-dockerd restart >/dev/null ;;
  esac
  cd /root/lab/defaults && docker compose down >/dev/null 2>&1; true
checks:
  - name: Both services run
    run: cd /root/lab/defaults && docker compose up -d >/dev/null 2>&1; sleep 2; docker compose ps -a --format '{{.Service}} {{.State}}' | sort
    expect: |-
      tools running
      web running
  - name: web keeps no-new-privileges and a seccomp filter
    run: cd /root/lab/defaults && docker compose exec -T web awk '/^(NoNewPrivs|Seccomp):/{print $1, $2}' /proc/1/status
    expect: |-
      NoNewPrivs: 1
      Seccomp: 2
  - name: tools can gain privileges, and still cannot create folders
    run: cd /root/lab/defaults && docker compose exec -T tools awk '/^NoNewPrivs/{print $2}' /proc/1/status && docker compose exec -T tools mkdir /tmp/x 2>/dev/null && echo made || echo refused
    expect: |-
      0
      refused
solution: |
  services:
    web:
      image: nginx:alpine
      security_opt:
        - seccomp:builtin
    tools:
      image: alpine:3.22
      command: sleep infinity
      security_opt:
        - no-new-privileges:false
```
