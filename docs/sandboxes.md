# Sandboxes

A sandbox is where a learner's commands run: one to nine containers ("nodes") on the learner's own machine, started by the runner (`apps/runner`) from a **profile** in `sandboxes/`. The web app never runs anything itself. It talks to the runner over a WebSocket on `127.0.0.1` and asks for a profile by name.

```
browser ──ws://127.0.0.1:4839──▶ runner (Bun) ──Docker API──▶ switchyard-docker-1  (node1)
                                                          ├──▶ switchyard-docker-2  (node2)
                                                          └──  network switchyard-docker
```

Courses say which profile they need (see [authoring.md](authoring.md#sandbox-requirements)). The runner only starts profiles it finds in the repo, so a page can never name an image, a command or a mount.

## Running the runner

The runner is published as [`switchyard-runner`](https://www.npmjs.com/package/switchyard-runner), which is how a learner runs it — the package carries `sandboxes/` with it, so no clone is involved:

```sh
bunx switchyard-runner                                       # the app on localhost
bunx switchyard-runner --origin https://your-app.vercel.app  # also accept a deployed app
```

From a checkout, `bun run runner` takes the same flags and reads the profiles in `sandboxes/` as they are, which is what you want while editing one.

It needs Docker running and Bun 1.3 or newer. On start it removes nodes, caches, builders and networks left behind by an earlier run, then prints a pairing link. Open it, or paste the pairing code on the Sandbox page. Stopping it with Ctrl-C removes the sandbox.

| Flag | Default | |
| --- | --- | --- |
| `--port <n>` | `4839` | port on `127.0.0.1` |
| `--origin <url>` | localhost only | also accept the app from this origin; repeatable |
| `--app-url <url>` | the `--origin`, if exactly one is given, else `http://localhost:5173` | the app address used in the pairing link |
| `--memory <MiB>` | the profile's | memory per node |
| `--cpus <n>` | the profile's | CPUs per node |
| `--ports <list>` | the profile's | node 1 ports published on `127.0.0.1`, for example `8080-8089,9090` |
| `--idle <minutes>` | `60` | remove the sandbox after this long with no app connected; `0` means never |
| `--new-token` | | forget the saved pairing code and make a new one |
| `-v`, `--version` | | print the version and exit |

The runner reads the profiles when it starts, so restart it after editing one.

Two optional environment variables, `SWITCHYARD_HUB_USERNAME` and `SWITCHYARD_HUB_TOKEN` (a Docker Hub [access token](https://docs.docker.com/security/access-tokens/personal-access-tokens/)), make the [Docker Hub cache](#docker-hub-cache) pull as that account, which has a higher pull limit than anonymous pulls.

## Profile format

`sandboxes/<name>/profile.yaml`. The Docker profile, with every field:

```yaml
name: docker                     # lowercase letters, digits and dashes; what courses ask for
title: Docker Engine             # shown in the app
description: >-                  # shown on the Sandbox page
  Docker-in-Docker. Each node runs its own Docker Engine in a privileged container.
base: docker:dind                # image the sandbox image is built from
prepare: |                       # shell run once, in a container from `base`, to build the image
  apk add --no-cache bash bash-completion curl jq tree nano less ncurses procps >/dev/null
  mkdir -p /root/lab
files: files/                    # optional: this folder's tree is copied to / before `prepare` runs
entrypoint: [/usr/local/bin/sandbox-dockerd, supervise]   # what each node runs
privileged: true                 # default false
shell: [bash, -l]                # the terminal's command
workdir: /root/lab               # the learner's folder, made when a node is ready; default the user's home, or /root
resources: { memory: 2048, cpus: 2 }   # per node; defaults 2048 MiB and 2 CPUs
nodes: { default: 1, max: 3 }    # 1 to 9; defaults 1 and 1
ports: [8080-8089, 9090]         # node 1 ports published on the learner's 127.0.0.1
mirror: true                     # run a Docker Hub cache beside the nodes; default false
ready:
  run: docker info --format '{{.ServerVersion}}'   # a node is ready when this exits 0
  timeout: 60                    # seconds; default 60, at most 600
reset: |                         # soft reset, run on every node
  docker ps -aq | xargs -r docker rm -f >/dev/null 2>&1
  find /root/lab -mindepth 1 -delete 2>/dev/null
stop: |                          # optional: run on every node just before it is removed
  docker ps -q --filter volume=media | xargs -r docker rm -f
```

The output of `ready.run` is shown as the node's engine version in the app. `services` is reserved and rejected for now.

`user` names the account the learner works as, such as `learner` in the Linux profile: an account name other than `root`, whose home is `/home/<user>`. The terminal, a lesson's checks and setup steps, and the `workdir` are that user's; the profile's own scripts, its reset and readiness, and its add-ons run as root. The terminal then has a User/Admin switch, Admin being a root shell. A profile without `user`, such as Docker, runs everything as root.

`stop` is for what would keep a node from being removed. Removing a node kills all its processes at once, and a process that exits after the NFS server it hard-mounts is gone waits for that server forever, so its node cannot be removed. The Docker profile's `stop`, and its `reset`, first remove the containers that use NFS volumes, while their servers still answer. Its errors are ignored, and it gets 10 seconds. Do not use `/sys/fs/nfs/*/shutdown` for this: on Docker Desktop's 6.12 kernel, writing it while a client was waiting crashed the whole VM.

## How images are prepared

The first time a profile starts, the runner:

1. pulls `base` if it is not there,
2. creates a container from it, copies the `files` tree into it with each file's mode, and runs `prepare` under `sh -c` with `set -e`,
3. commits the result as `switchyard-sandbox-<name>:<hash>`, with the profile's `entrypoint` and the base image's environment and volumes.

The tag is the first 12 hex characters of a SHA-256 over `base`, `prepare`, `entrypoint` and every file's path, mode and content. Editing any of them gives a new tag, so the next start rebuilds the image, and an unchanged profile reuses the image it built before. Once a new image is built, the runner removes the profile's older ones, except any a container still uses. Changing any other field, such as `ready`, `reset`, `shell` or `nodes`, does not rebuild anything.

A failing `prepare` stops the start and shows its last lines in the app. A build gets an hour.

### The build cache

Every rebuild would download each tool again, so the build container gets a volume, `switchyard-build-cache`, mounted at the path in `$SWITCHYARD_CACHE` (`/var/cache/switchyard`). A volume is never part of a committed image, so what `prepare` keeps there costs the image nothing. The Docker profile uses it three ways:

- `/etc/apk/cache` links to `$SWITCHYARD_CACHE/apk`, so `apk add` keeps each package it downloads (and is run without `--no-cache`);
- `fetch <url>` downloads a release archive once into `$SWITCHYARD_CACHE/files` and prints the cached copy's path, which is still checked against its published checksum on every build;
- each GitHub action is kept under `$SWITCHYARD_CACHE/actions/<commit>`.

The end of `prepare` runs `apk cache clean`, removes the files and actions this build did not use, and removes the `/etc/apk/cache` link, so the cache holds one build's downloads and the image has no package index. A build that stops halfway leaves what it fetched, and the next one starts from there. `docker volume rm switchyard-build-cache` empties it.

### Stages

`prepare` can also be a list of stages, each with a `name` and a `run` script, and optionally the `files` it copies in. The Linux profile has three:

```yaml
prepare:
  - name: system                 # lowercase letters, digits and dashes, each name once
    files: [usr/local/lib/sandbox/minimized]   # paths in the profile's files; a folder ends in /
    run: |
      apt-get update -q
  - name: editor
    files: [usr/local/lib/sandbox/get, usr/local/lib/sandbox/vsix]
    run: |
      f=$(get https://github.com/... <sha256>)
  - name: tidy                   # the last stage copies in every file no stage before it took
    run: |
      install -d -o learner -g learner /home/learner/lab
```

Each stage is committed as an image of its own, `switchyard-sandbox-<name>:<stage>-<hash>`, built on the one before it, and the last stage is the profile's image. A stage's hash covers the image below it, its name, its script and the files it copies in. A change therefore rebuilds from the stage it touches and reuses the ones before it, with what they installed, so the stage that changes least goes first. A failed stage is named in the error, and the next start builds from it. The runner removes the stages no profile has any more, as it does images.

A staged profile's stages run as an add-on's install does: `$SANDBOX_CACHE` is the profile's folder of the build cache, `/usr/local/lib/sandbox` is on the `PATH`, and `DEBIAN_FRONTEND` is `noninteractive`. Each stage lists the downloads in `$SANDBOX_CACHE/files` that it touched. The last stage, which every build runs, removes the downloads no stage of the image touched, so the cache keeps what a reused stage downloaded. A stage whose `files` names a path the profile does not have stops the profile from loading. The Linux profile's first stage also keeps apt's package lists and packages in `$SANDBOX_CACHE`, so a build fetches only the lists that changed.

## Nodes and networking

Each node is a container named `switchyard-<profile>-<n>` with the hostname `node<n>`, on a bridge network `switchyard-<profile>` where the others reach it by that name. So `curl node1:8080` and `docker swarm join … node1:2377` work between nodes.

- Only node 1 publishes ports, and only on `127.0.0.1`. A port already in use on the machine is skipped with a log line.
- In the Docker profile the nodes reach each other over ssh as root: `ssh node2 docker info`, `docker -H ssh://node2 ps` or a `docker context`. That is how a single task's `setup`, running on one node, can build a whole swarm (see `courses/docker/modules/swarm-fundamentals/shared/cluster.sh`). In scripts, use `ssh -n` in loops, or ssh reads the rest of the loop's input. In the terminal, `ssh node2 <command>` does that by itself: a login shell defines `ssh` to add `-n` when it is given a command, so lines pasted after it, or typed by a solution or a Run button, still run on this node.
- Every node gets the same memory and CPU limits, a PID limit of 4096 and an init process.
- Adding nodes to a running sandbox keeps the ones already there. A lesson that needs more nodes offers to add them.
- Switching to another profile, or needing more memory than the running nodes have, recreates the sandbox. The app asks the learner first.

Everything a learner creates lives inside the nodes, so resetting or removing them cleans up completely and nothing touches the containers and images already on the machine.

## Docker Hub cache

Docker Hub limits anonymous pulls per IP address, and every node is a separate engine behind the same address, so a three-node swarm lesson pulls each image three times. With `mirror: true` the runner starts a pull-through cache beside the nodes:

- a container `switchyard-<profile>-mirror` running the [distribution registry](https://distribution.github.io/distribution/recipes/mirror/) in proxy mode, reachable from the nodes as `http://mirror:5000`. Its image comes from `ghcr.io`, so starting it spends no Docker Hub pulls;
- a volume `switchyard-mirror` holding what it has fetched. It outlives resets, recreates and the runner itself, so an image is downloaded once per machine. `docker volume rm switchyard-mirror` empties it.

The profile points its engines at the cache; the Docker profile's `daemon.default.json` has `"registry-mirrors": ["http://mirror:5000"]`. Only images from Docker Hub go through it. An engine falls back to Docker Hub when the mirror does not answer, so if the cache fails to start the runner logs it and the sandbox works as before.

## sandbox-dockerd

The Docker profile's nodes run `sandbox-dockerd supervise` (from `sandboxes/docker/files/usr/local/bin/`) instead of the stock entrypoint. It starts `sshd`, keeps `dockerd` running and restarts it on request, so lessons can change `/etc/docker/daemon.json` without killing the node:

| Command | |
| --- | --- |
| `sandbox-dockerd restart` | restart `dockerd` and wait until it answers |
| `sandbox-dockerd stop` | stop `dockerd` and keep it stopped, as `systemctl stop docker` would, for lessons on outages and backups |
| `sandbox-dockerd start` | start it again after `stop`, and wait until it answers |
| `sandbox-dockerd reload` | send `SIGHUP` to `dockerd`, which reloads the options that allow it |
| `sandbox-dockerd status` | `running`, `starting`, `stopped` or `failed`, as `systemctl status docker` would say |
| `sandbox-dockerd config-reset` | restore the default `daemon.json`, restarting only if it changed |
| `sandbox-dockerd logs [n]` | the last `n` lines of the daemon log (default 50) |

In the Linux profile, where the learner is not root, `restart`, `stop`, `start`, `reload` and `config-reset` need `sudo`; without root they say so and change nothing.

Like systemd's start limit, a `dockerd` that exits within 5 seconds of starting three times in a row is left stopped and marked failed, and `start` or `restart` returns an error within seconds. A broken `daemon.json` does that, so a lesson can have the learner repair one.

`sandbox-lan` describes the network the nodes share, for lessons that put containers straight on it with macvlan or ipvlan. It prints shell assignments, so `eval "$(sandbox-lan)"` sets `SUBNET` (eth0's network), `GATEWAY` (the default route) and `RANGE`, a block no node is given: the last /24 but one of a /23 or larger network, or the upper half of a smaller one. The runner lets Docker choose the network's subnet, so lessons must not hard-code these addresses.

The daemon listens on a plain Unix socket with no TLS, because a node is reachable only from its own network. dockerd starts its own containerd, whose socket is under `/var/run/docker/containerd/`. A wrapper at `/usr/local/sbin/ctr` points `ctr` at it through `CONTAINERD_ADDRESS`, so `ctr` works without `-a`. It must not be linked from `/run/containerd/containerd.sock`: dockerd takes a socket there for an external containerd and then never starts its own. The profile's `reset` starts with `config-reset` and `start`, so a soft reset also brings back a stopped or failed daemon, undoes daemon configuration changes, and cleans the default data root even when a lesson moved it.

## Reset

- **Reset** (soft) runs the profile's `reset` on every node. For Docker that removes every container, network, volume and build cache, leaves swarm mode, removes what was made by hand below Docker (runc containers, containerd namespaces other than `moby`, processes in their own PID namespaces, network namespaces and veth pairs, mounts under `/root/lab` and `/mnt`, and cgroups), deletes what the networking lessons made on the node itself (macvlan, ipvlan, VLAN and dummy links, routes other than the kernel's and the default, `DOCKER-USER` rules and nftables tables Docker does not own), restores the image's users and groups, removes the client's `config.json` and contexts, empties `/root/lab`, restores `daemon.json` and gives the default bridge back its default subnet, while keeping pulled images so nothing downloads again.
- **Recreate** (hard) throws every node away and starts the last requested sandbox again, pulled images included.

The app asks before either. `bun run verify` soft-resets before each lesson and exam, and `--negative` also recreates the sandbox once at the start and soft-resets before every item.

## Protocol

The app and the runner exchange JSON messages over one WebSocket. The types are in `packages/kit/src/protocol.ts`; the current version is **5**.

| From the app | |
| --- | --- |
| `hello {token, protocol}` | the first message: the pairing code and protocol version |
| `sandbox.ensure {id, req, replace?}` | start, grow or (with `replace`) recreate the sandbox for `req = {profile, nodes, memory?}` |
| `term.start {term, node, as, cols, rows}` | open a terminal on a node, as `user` (the profile's user, root where it names none) or `root`; `term` is `node<n>` or `node<n>-root` to match |
| `term.input`, `term.resize`, `term.close` | drive that terminal |
| `exec {id, cmd, node?, timeoutMs?}` | run `sh -c cmd` on a node as the profile's user, in their home, for setup and checks |
| `write {id, path, content, mode?, node?}` | write a file on a node as root, for exercises; under the user's home, the file and the folders it made become the user's |
| `reset {id, mode}` | `soft` or `hard` |

| From the runner | |
| --- | --- |
| `welcome {protocol, version, profiles, sandbox}` | after a good `hello`: the profiles it offers, with the `user` of those that have one, and the sandbox state |
| `denied {reason}` | bad pairing code or protocol version; the socket closes |
| `sandbox {sandbox}` | the sandbox state changed: phase, profile, memory, nodes, ports |
| `log {line}` | a runner log line, shown while a sandbox starts |
| `term.data`, `term.exit` | terminal output and exit |
| `result {id, ok, data \| error, code?}` | the answer to a request with an `id` |

The sandbox phase is one of `starting`, `building`, `ready`, `resetting`, `error` or `stopped`. An `ensure` the runner cannot do without losing work fails with `profile-mismatch` or `needs-recreate`, and the app then asks the learner before sending it again with `replace: true`. `unknown-profile` means the runner is older than the app, and `too-many-nodes` means the request exceeds the profile's `nodes.max`.

## Security

- The runner listens on `127.0.0.1` only.
- Before upgrading a connection it checks that the `Host` header names the runner itself, which blocks DNS rebinding, and that the `Origin` is localhost or one passed with `--origin`.
- The first message must carry the pairing code, compared in constant time. The code is stored in `~/.config/switchyard/runner.json` (or under `$XDG_CONFIG_HOME`), and `--new-token` replaces it.
- The browser sends profile names, node numbers and commands to run inside the nodes. It never picks an image, a mount or a container option.
- The ssh keys between nodes are made when the image is built, so each machine gets its own and none is in the repo. Only key logins are accepted, and the private key never leaves the image.
- The Docker profile's nodes are **privileged**, which Docker-in-Docker needs. A privileged container can reach the host kernel, so treat the sandbox as an isolated workspace, not a security boundary against hostile code.
- With no app connected for `--idle` minutes (default 60), the runner removes the sandbox.

Chrome asks once before a public site may talk to `127.0.0.1`. Safari blocks `ws://` from `https://` pages, so Safari users should run the app locally.

## Windows

The runner talks to Docker over a Unix socket, so on Windows it runs inside **WSL 2**:

1. Install Docker Desktop with the WSL 2 backend and turn on integration for your distro, or install Docker Engine inside the distro.
2. In the WSL 2 shell, install Bun and run `bunx switchyard-runner` (or, from a checkout, `bun install` and `bun run runner`).
3. Open the app in a Windows browser. WSL 2 forwards `localhost` ports to Windows, so the pairing link and `127.0.0.1:4839` work as they do on macOS and Linux.

The runner also finds Docker Desktop's socket on macOS and Linux, a rootless Docker socket, and `DOCKER_HOST` when it is a `unix://` or `tcp://` address.

## Adding a profile

1. Create `sandboxes/<name>/profile.yaml`, plus a `files/` folder if the image needs files.
2. Restart the runner. The first start builds the image, and the Sandbox page lists the profile.
3. Point a course, module or lesson at it with `sandbox: { profile: <name> }`, then run `bun run check` and `bun run verify <course>`.
