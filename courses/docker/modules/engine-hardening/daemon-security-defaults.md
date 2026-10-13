---
id: daemon-security-defaults
title: Daemon security defaults
summary: "A flag on each `docker run` works only while everyone remembers it. Four `daemon.json` keys make the safe choice the default: `no-new-privileges` for every container, `\"icc\": false` and a default bind address for the default bridge, and a seccomp profile of your own. Learn what each one reaches, how one container opts out, and what goes wrong when the profile file does."
minutes: 14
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
- **Only a restart applies them.** On `SIGHUP` the daemon logs `Reloaded configuration`, but `docker info` keeps the old values until `sudo sandbox-dockerd restart`.

Other daemon settings with a security side have their own lessons: `userns-remap` in this module, `default-ulimits` in [[configuring-containers]], `userland-proxy` in [[advanced-networking]], TLS on `hosts` in [[contexts-api-and-plugins]], and `insecure-registries`, which production hosts leave empty, in [[registries-and-distribution]].

## no-new-privileges for every container

A setuid program runs with its owner's rights, not the caller's. An image that ships one — `sudo`, `su`, or a careless copy of a shell marked `chmod 4755` — hands any user inside the container a path to the file's owner, usually root:

```dockerfile
FROM alpine:3.22
RUN cp /bin/busybox /usr/local/bin/rootsh && chmod 4755 /usr/local/bin/rootsh
USER 1000
```

The kernel's `no_new_privs` flag is the brake. Once a process sets it, every child inherits it and nothing clears it, and from then on `execve` ignores setuid and setgid bits and file capabilities. The copied shell starts as UID 1000, never as its owner. `"no-new-privileges": true` sets that flag on the first process of every container the daemon starts. A fresh daemon does not:

```console runnable
$ docker info -f '{{json .SecurityOptions}}'; cat /etc/docker/daemon.json
["name=seccomp,profile=builtin","name=cgroupns"]
{
  "hosts": ["unix:///var/run/docker.sock"],
  "registry-mirrors": ["http://mirror:5000"]
}
```

Merge the key in with `jq` — keeping the sandbox's socket and mirror, never replacing the file — and restart:

```console runnable
$ jq '. + {"no-new-privileges": true, "icc": false}' /etc/docker/daemon.json > /tmp/daemon.json && sudo cp /tmp/daemon.json /etc/docker/daemon.json && cat /etc/docker/daemon.json
{
  "hosts": [
    "unix:///var/run/docker.sock"
  ],
  "registry-mirrors": [
    "http://mirror:5000"
  ],
  "no-new-privileges": true,
  "icc": false
}
$ sudo sandbox-dockerd restart && docker info -f '{{json .SecurityOptions}}'
["name=seccomp,profile=builtin","name=cgroupns","name=no-new-privileges"]
```

`no-new-privileges` now appears in the daemon's security options, and the kernel flag is set for every container's first process:

```console runnable
$ docker run --rm alpine:3.22 grep NoNewPrivs /proc/self/status
NoNewPrivs:	1
```

A container that really needs a setuid program turns it off for itself, with `--security-opt no-new-privileges=false`:

```console runnable
$ docker run --rm --security-opt no-new-privileges=false alpine:3.22 grep NoNewPrivs /proc/self/status
NoNewPrivs:	0
```

In Compose that is:

```yaml
services:
  admin:
    image: suid-demo
    security_opt:
      - no-new-privileges:false
```

The daemon's default is not part of a container's configuration. `docker inspect -f '{{.HostConfig.SecurityOpt}}'` shows `[]` for a container that asked for nothing and `[no-new-privileges=false]` only for one that opted out — in both the flag itself, never the daemon default. The real state is `NoNewPrivs` in the process's `/proc/<pid>/status`:

```console runnable
$ docker run -d --name plain alpine:3.22 sleep 600 >/dev/null && docker run -d --name optout --security-opt no-new-privileges=false alpine:3.22 sleep 600 >/dev/null && for c in plain optout; do echo "$c $(docker inspect -f '{{.HostConfig.SecurityOpt}}' $c) nnp=$(docker exec $c awk '/^NoNewPrivs/{print $2}' /proc/1/status)"; done
plain [] nnp=1
optout [no-new-privileges=false] nnp=0
```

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

With `icc` off, one container cannot reach another's own address:

```console runnable
$ docker run -d --name web1 nginx:alpine >/dev/null && docker run -d --name web2 -p 8081:80 nginx:alpine >/dev/null && ip2=$(docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' web2) && echo "web2 at $ip2" && docker run --rm alpine:3.22 wget -qO- -T 3 http://$ip2 2>&1 | head -1
web2 at 172.17.0.5
wget: download timed out
```

The setting lives on the default bridge, and shows there as a driver option. Under it, the node writes two rules into the `DOCKER-FORWARD` chain:

```console runnable
$ docker network inspect bridge -f '{{index .Options "com.docker.network.bridge.enable_icc"}}'
false
$ sudo iptables -S DOCKER-FORWARD | grep docker0
-A DOCKER-FORWARD -i docker0 -o docker0 -j DROP
-A DOCKER-FORWARD -i docker0 ! -o docker0 -j ACCEPT
```

The first drops what goes from `docker0` back into `docker0`; the second lets containers out. What still works:

- **Published ports**, from other hosts and from containers too. A container that asks for the node's address and web2's published port reaches it through the DNAT rule, because that traffic goes to the host address, not container-to-container across `docker0`, so `icc` is no firewall between published services:

```console runnable
$ docker run --rm alpine:3.22 wget -qO- -T 3 http://172.19.0.3:8081 2>&1 | grep -o '<title>.*</title>'
<title>Welcome to nginx!</title>
```

- **The node itself** reaches every container, and containers reach the internet.
- **`--link`**, deprecated, still opens the linked container's exposed ports.

`icc` is a setting of the default bridge. Networks you create, and so every Compose project, keep letting their containers talk, which is usually what they are for. A network that should not gets the same option when it is created:

```console runnable
$ docker network create -o com.docker.network.bridge.enable_icc=false locked >/dev/null && docker network inspect locked -f '{{index .Options "com.docker.network.bridge.enable_icc"}}'
false
```

In Compose that is `driver_opts` on the network:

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
  - "web1 fetches web2's container address directly"
  - "web1 pings web2"
  - text: "Another host, or a container, opens port 8081 on the node's address"
    correct: true
  - "Nothing: containers on the default bridge are cut off"
explain: "`icc` drops only traffic from one container on docker0 to another. Published ports reached through the host address, the node itself and traffic out to the internet are unaffected."
```

## A default address for published ports

`-p 8081:80` publishes on every address of the host, `0.0.0.0` and `[::]`. `"ip": "127.0.0.1"` changes that default for the default bridge, so forgetting the address fails safe. It shows up as the bridge's `host_binding_ipv4` option:

```console runnable
$ jq '. + {"ip": "127.0.0.1"}' /etc/docker/daemon.json > /tmp/daemon.json && sudo cp /tmp/daemon.json /etc/docker/daemon.json && sudo sandbox-dockerd restart && docker network inspect bridge -f '{{index .Options "com.docker.network.bridge.host_binding_ipv4"}}'
127.0.0.1
```

A port published with no address now binds to the loopback only:

```console runnable
$ docker run -d --name web -p 8081:80 nginx:alpine >/dev/null && docker port web
80/tcp -> 127.0.0.1:8081
```

The node reaches it on `127.0.0.1`, but nothing on the node's routable address does — so another container asking for the node's address is refused where, with the default `0.0.0.0`, it would have connected:

```console runnable
$ wget -qO- -T 3 http://127.0.0.1:8081 | grep -o '<title>.*</title>'
<title>Welcome to nginx!</title>
$ docker run --rm alpine:3.22 wget -qO- -T 3 http://172.19.0.3:8081 2>&1 | head -1
wget: can't connect to remote host (172.19.0.3): Connection refused
```

An address in the command still wins:

```console runnable
$ docker run -d --name public -p 0.0.0.0:8082:80 nginx:alpine >/dev/null && docker port public
80/tcp -> 0.0.0.0:8082
```

Like `icc`, the key does not reach networks you create or Compose's. A port on a user-defined network still publishes on every address:

```console runnable
$ docker network create pubnet >/dev/null && docker run -d --name web4 --network pubnet -p 8083:80 nginx:alpine >/dev/null && docker port web4
80/tcp -> 0.0.0.0:8083
80/tcp -> [::]:8083
```

Such a network takes `-o com.docker.network.bridge.host_binding_ipv4=127.0.0.1`, as [[networking]] showed, to do the same:

```console runnable
$ docker network create -o com.docker.network.bridge.host_binding_ipv4=127.0.0.1 locked >/dev/null && docker run -d --name web5 --network locked -p 8084:80 nginx:alpine >/dev/null && docker port web5
80/tcp -> 127.0.0.1:8084
```

In the sandbox, a port on `127.0.0.1` answers on the node but not in your browser, which reaches the node through its own address.

## A daemon-wide seccomp profile

`"seccomp-profile"` replaces the profile every container gets. Start from Docker's own, an allowlist that denies by default — `SCMP_ACT_ERRNO` — and allows the calls ordinary programs need, then take away what your workloads never use. Download it and count the names it allows:

```console runnable
$ sudo mkdir -p /etc/docker/seccomp && cd /etc/docker/seccomp && sudo curl -fsSLo default.json https://raw.githubusercontent.com/moby/profiles/main/seccomp/default.json && jq '.defaultAction' default.json && jq '[.syscalls[].names[]] | length' default.json
"SCMP_ACT_ERRNO"
469
```

Here `mkdir` goes, as in [[security]], only because the effect is easy to see — two names leave the allowlist:

```console runnable
$ cd /etc/docker/seccomp && jq '(.syscalls[].names) -= ["mkdir", "mkdirat"]' default.json | sudo tee strict.json >/dev/null && jq '[.syscalls[].names[]] | length' strict.json && grep -c '"mkdir"' default.json strict.json
467
default.json:1
strict.json:0
```

Point the daemon at the file and restart. The profile path, not `builtin`, now shows in the security options:

```console runnable
$ jq '. + {"seccomp-profile": "/etc/docker/seccomp/strict.json"}' /etc/docker/daemon.json > /tmp/daemon.json && sudo cp /tmp/daemon.json /etc/docker/daemon.json && sudo sandbox-dockerd restart && docker info -f '{{json .SecurityOptions}}'
["name=seccomp,profile=/etc/docker/seccomp/strict.json","name=cgroupns","name=no-new-privileges"]
```

Every container gets it. `mkdir` is refused; everything else the default allowed still works:

```console runnable
$ docker run --rm alpine:3.22 mkdir /tmp/x
mkdir: can't create directory '/tmp/x': Operation not permitted
$ docker run --rm alpine:3.22 sh -c 'touch /tmp/f && echo touch-ok'
touch-ok
```

A daemon-wide profile has to fit every workload on the host, and nginx creates folders when it starts, so it never comes up:

```console runnable
$ docker run -d --name web nginx:alpine >/dev/null; sleep 2; docker logs web 2>&1 | tail -1; docker rm -f -v web >/dev/null
nginx: [emerg] mkdir() "/var/cache/nginx/client_temp" failed (1: Operation not permitted)
```

`docker info` names the profile and warns about any that is not the builtin one:

```console runnable
$ docker info 2>&1 | grep -i 'seccomp'
  seccomp
   Profile: /etc/docker/seccomp/strict.json
WARNING: daemon is not using the default seccomp profile
```

A container the profile does not fit chooses another one:

| `--security-opt` | Profile |
| --- | --- |
| nothing | the daemon's |
| `seccomp=builtin` | Docker's default |
| `seccomp=/path/profile.json` | that file |
| `seccomp=unconfined` | none |

`seccomp=builtin` is the fix for a container the daemon's profile breaks — it gets Docker's default, with `mkdir` back and the rest of the default's protections intact:

```console runnable
$ docker run --rm --security-opt seccomp=builtin alpine:3.22 mkdir /tmp/x && echo builtin-made-dir
builtin-made-dir
```

`--privileged` also runs without a profile, and `seccomp=unconfined` takes Docker's protection away entirely.

A file of your own **replaces** the builtin profile; it does not add to it. That is why `docker info` warns about any non-builtin profile: a profile with `"defaultAction": "SCMP_ACT_ALLOW"` that blocks only a call or two hands back the forty-odd calls the default denies — `keyctl`, `add_key`, the kernel-module calls, and the rest. Derive yours from the default with `jq` so the allowlist stays intact.

The daemon reads the file once, when it starts, and parses those bytes into a filter each time a container starts. Two things can go wrong, at two different moments:

- **A missing file** stops the daemon from starting at all. Pointed at a path that does not exist, it logs the reason and exits:

```console runnable
$ sudo sandbox-dockerd stop && sudo dockerd
failed to start daemon: opening seccomp profile (/etc/docker/seccomp/nope.json) failed: open /etc/docker/seccomp/nope.json: no such file or directory
```

- **Broken JSON** is read as bytes at startup, so the daemon comes up — then every container fails when those bytes are parsed:

```console runnable
$ docker run --rm alpine:3.22 echo hi
docker: Error response from daemon: Decoding seccomp profile failed: invalid character 'o' in literal null (expecting 'u')
```

```quiz
id: weaker-profile
question: "A daemon's `seccomp-profile` has `\"defaultAction\": \"SCMP_ACT_ALLOW\"` and blocks only `ptrace`. Compared with running on the builtin profile, containers are…"
options:
  - "Safer: they lose ptrace and keep every other protection"
  - text: "Less protected: the file replaces the builtin profile, so the calls it blocked are allowed again"
    correct: true
  - "The same: the daemon merges the file into the builtin profile"
  - "Refused: the daemon accepts only profiles that deny by default"
explain: "The daemon uses exactly one profile per container. An allow-everything profile with one exception gives back keyctl, add_key and the rest of what the builtin profile blocks. Derive yours from the default with jq instead."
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
  - "The keys are `no-new-privileges`, `icc` and `ip`; merge them in with `jq '. + {...}'` and run `sudo sandbox-dockerd restart`."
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
  jq '. + {"no-new-privileges": true, "icc": false, "ip": "127.0.0.1"}' /etc/docker/daemon.json > /tmp/daemon.json && sudo cp /tmp/daemon.json /etc/docker/daemon.json
  sudo sandbox-dockerd restart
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
file: /home/learner/lab/defaults/compose.yaml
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
  sudo mkdir -p /etc/docker/seccomp
  printf '{"defaultAction":"SCMP_ACT_ALLOW","syscalls":[{"names":["mkdir","mkdirat"],"action":"SCMP_ACT_ERRNO"}]}' | sudo tee /etc/docker/seccomp/no-mkdir.json >/dev/null
  opts=$(docker info -f '{{json .SecurityOptions}}' 2>/dev/null)
  case $opts in
    *profile=/etc/docker/seccomp/no-mkdir.json*name=no-new-privileges*) ;;
    *) jq '. + {"no-new-privileges": true, "seccomp-profile": "/etc/docker/seccomp/no-mkdir.json"}' /etc/docker/daemon.json > /tmp/daemon.json && sudo cp /tmp/daemon.json /etc/docker/daemon.json && sudo sandbox-dockerd restart >/dev/null ;;
  esac
  cd /home/learner/lab/defaults && docker compose down >/dev/null 2>&1; true
checks:
  - name: Both services run
    run: cd /home/learner/lab/defaults && docker compose up -d >/dev/null 2>&1; sleep 2; docker compose ps -a --format '{{.Service}} {{.State}}' | sort
    expect: |-
      tools running
      web running
  - name: web keeps no-new-privileges and a seccomp filter
    run: cd /home/learner/lab/defaults && docker compose exec -T web awk '/^(NoNewPrivs|Seccomp):/{print $1, $2}' /proc/1/status
    expect: |-
      NoNewPrivs: 1
      Seccomp: 2
  - name: tools can gain privileges, and still cannot create folders
    run: cd /home/learner/lab/defaults && docker compose exec -T tools awk '/^NoNewPrivs/{print $2}' /proc/1/status && docker compose exec -T tools mkdir /tmp/x 2>/dev/null && echo made || echo refused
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
