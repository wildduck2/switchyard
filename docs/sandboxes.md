# Sandboxes

A sandbox is where a learner's commands run: one to nine containers ("nodes") on the learner's own machine, started by the runner (`apps/runner`) from a **profile** in `sandboxes/`. The web app never runs anything itself. It talks to the runner over a WebSocket on `127.0.0.1` and asks for a profile by name.

```
browser ──ws://127.0.0.1:4839──▶ runner (Bun) ──Docker API──▶ switchyard-linux-1  (node1)
   │                                                      ├──▶ switchyard-linux-2  (node2)
   │                                                      └──  network switchyard-linux
   └──http://127.0.0.1:8090/<token>/──▶ VS Code in node 1, behind its gate
```

Every node is a whole Linux machine. The `linux` profile is that machine: Ubuntu 26.04 with Git, the everyday tools and, in node 1, VS Code in the browser ([The base machine](#the-base-machine)). **Add-ons** put more on it: Docker, Rust and the Git tools today ([Add-ons](#add-ons)). A lesson names the add-ons it uses, and opening it installs them, into the running nodes or into the image of a sandbox that starts: the learner is never asked, and nothing is removed while they work. The Sandbox page lists the ones installed. The Docker course uses the Docker add-on and `docker-tools`, the tools its lessons need beside Docker; the Git course uses `git`, the pieces Git's own documentation assumes and Ubuntu packages separately.

Courses say which profile and add-ons they need (see [authoring.md](authoring.md#sandbox-requirements)). The runner only starts profiles and add-ons it finds in the repo, so a page can never name an image, a script, a command to build with or a mount.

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
| `--ports <list>` | the profile's | node 1 ports published on the address the runner listens on, for example `8080-8089,9090` |
| `--idle <minutes>` | `0` | remove the sandbox after this long with no app connected; `0`, the default, means never |
| `--new-token` | | forget the saved pairing code and make a new one |
| `-v`, `--version` | | print the version and exit |

The runner reads the profiles when it starts, so restart it after editing one.

Two optional environment variables, `SWITCHYARD_HUB_USERNAME` and `SWITCHYARD_HUB_TOKEN` (a Docker Hub [access token](https://docs.docker.com/security/access-tokens/personal-access-tokens/)), make the [Docker Hub cache](#docker-hub-cache) pull as that account, which has a higher pull limit than anonymous pulls.

## Profile format

`sandboxes/<name>/profile.yaml`. The base machine, `linux`, with every field but `stop`, its `prepare` cut short:

```yaml
name: linux                      # lowercase letters, digits and dashes; what courses ask for
title: Linux                     # shown in the app
description: >-                  # shown on the Sandbox page
  Ubuntu 26.04 with Git, VS Code and the everyday tools: the machine every course's sandbox is
  built on, with add-ons for Docker and Rust. Nothing you do here touches your machine.
# the image it is built from, pinned by its digest
base: ubuntu:26.04@sha256:f144425ff09be612d6d9ad965196e9cdc23dae1f42110a8a11a3e9a8198759f7
prepare:                         # shell run in a container from `base` to build the image:
  - name: system                 # one script, or stages as here (see Stages)
    files: [usr/local/lib/sandbox/minimized]
    run: |
      …
      apt-get install -y -q --no-install-recommends \
        ca-certificates curl wget git jq nano vim …
      …
  - name: editor
    files: [usr/local/lib/sandbox/get, usr/local/lib/sandbox/vsix]
    run: |
      …
  - name: tidy
    run: |
      install -d -o learner -g learner /home/learner/lab
      …
files: files/                    # optional: this folder's tree is copied to / as the image is built
entrypoint: [/usr/local/bin/sandbox-dockerd, supervise]   # what each node runs
privileged: true                 # default false
shell: [bash, -l]                # the terminal's command
user: learner                    # optional: the account the learner works as; default root
workdir: /home/learner/lab       # the learner's folder, made when a node is ready; default the user's home, or /root
resources: { memory: 2048, cpus: 2 }   # per node; defaults 2048 MiB and 2 CPUs
nodes: { default: 1, max: 3 }    # 1 to 9; defaults 1 and 1
ports: [3000, 5173, 8080-8089, 9090]   # node 1 ports published on the address the runner listens on
volumes: [/var/lib/docker]       # folders each node keeps on a volume of its own
mirror: true                     # run a Docker Hub cache beside the nodes; default false
editor: { port: 8090 }           # VS Code in node 1, behind a gate on this port
preview: { port: 3000 }          # optional: the one of `ports` a web project serves on
ready:
  run: sandbox-ready && . /etc/os-release && echo "Ubuntu $VERSION_ID"   # a node is ready when this exits 0
  timeout: 90                    # seconds; default 60, at most 600
reset: sandbox-reset             # soft reset, run on every node
```

The output of `ready.run` is what the app says a node runs: `Ubuntu 26.04` here. `services` is reserved and rejected for now, and so is any key the runner does not know.

A profile's add-ons are the folders in `sandboxes/<name>/addons/` (see [Add-ons](#add-ons)).

`user` names the account the learner works as, such as `learner` in the Linux profile: an account name other than `root`, whose home is `/home/<user>`. The terminal, a lesson's checks and setup steps, and the `workdir` are that user's; the profile's own scripts, its reset and readiness, and its add-ons run as root. In the terminal, root is `sudo` away, as on a real machine. A profile without `user`, such as Docker, runs everything as root.

`volumes` are folders each node keeps outside its own filesystem. Each is an anonymous volume, made with the node and removed with it, so a recreate starts them empty and nothing is left behind. The base keeps Docker's data root on one for the Docker add-on: dockerd cannot keep its overlay storage on the node's own overlay root. They become the image's volumes, as `VOLUME` would make them, so changing them rebuilds the image.

`editor.port` is where VS Code's gate listens in node 1 (see [The editor](#the-editor)). It must not also be in `ports` (`"editor.port" 8090 is also in "ports"`).

`stop` (optional) runs on every node just before the node is removed. It is for what would keep a node from being removed. Removing a node kills all its processes at once. A process that exits after the NFS server it hard-mounts is gone waits for that server forever, so its node cannot be removed. The Linux profile's `stop`, and the Docker add-on's `reset`, first remove the containers that use NFS volumes, while their servers still answer:

```yaml
stop: |
  docker ps -q --filter volume=media | xargs -r docker rm -f
```

Errors in `stop` are ignored, and it gets 10 seconds. Do not use `/sys/fs/nfs/*/shutdown` for this: on Docker Desktop's 6.12 kernel, writing it while a client was waiting crashed the whole VM.

## Add-ons

An add-on is something a profile's machine can have on or off: `sandboxes/<profile>/addons/<name>/addon.yaml`, plus a `files/` folder if it brings files. The Rust add-on, its scripts cut short:

```yaml
name: rust                       # lowercase letters, digits and dashes; matches its folder, and no
                                 # other profile's add-on has it
title: Rust                      # shown in the app
description: >-                  # shown in the Sandbox page's list
  Rust 1.99.0 with rustup and Cargo, the nightly with Miri, the tools and crates the course uses,
  and rust-analyzer, CodeLLDB and Even Better TOML for VS Code. About 3.7 GB on disk.
install: |                       # puts it on a node
  echo "Installing the compilers, debuggers and libraries the course uses"
  packages install gcc g++ make libc6-dev pkg-config libssl-dev gdb lldb …
  …
remove: |                        # takes it off again, leaving the node as it was before install
  …
files: files/                    # optional: copied to / before install runs
ready:
  run: runuser -u learner -- rustc --version | cut -d' ' -f2   # on when this exits 0; what it prints is its version
  timeout: 120                   # seconds; default 60
reset: |                         # optional: runs on every node at a soft reset
  …
memory: 2560                     # optional: MiB per node it needs
```

**The scripts** run on every node as root, under `sh -ec`, with:
- `SANDBOX_CACHE=/var/cache/switchyard/<name>`, the add-on's folder of its cache;
- `SANDBOX_ADDON_HASH`, a hash of `install` and the files, which changes when either does;
- `PATH` with `/usr/local/lib/sandbox` first, for the base's helpers;
- `DEBIAN_FRONTEND=noninteractive` and `HOME=/root`.

The learner is not root, so a script runs what is the learner's as them, with `runuser -u learner --`, as the Rust add-on's `ready` does.

The base's helpers, for an add-on's scripts:

| Helper | |
| --- | --- |
| `packages install PACKAGE...` | installs Ubuntu's packages, from the base's snapshot, with apt's package lists and downloads kept in the add-on's cache |
| `packages remove PACKAGE...` | purges them, held ones too, and then the packages that came only with them |
| `get URL SHA-256 [NAME]` | downloads a file once into the cache, checks it against the SHA-256 every time, and prints its path |
| `vsix URL SHA-256 [NAME]` | gets a VS Code extension the same way and installs it into `/opt/vscode-extensions` |
| `vsix FILE` | installs an extension made in the node, such as an add-on's own |
| `vsix remove ID` | removes an extension |
| `stash save PATH...` | keeps those paths, as they are now, in the cache under `SANDBOX_ADDON_HASH`, and deletes the add-on's other stashes |
| `stash restore PATH...` | puts them back; fails when there is no stash for this hash, or it is broken |
| `stash seed SED` | unpacks the newest stash of another version of the add-on, renamed by the tar transform `SED`, so the install after it downloads only what changed |
| `sandbox-editor restart` | starts VS Code again, which merges `/usr/local/share/sandbox/vscode/*.json` into its settings as it starts |

**Services.** An add-on that runs a daemon, as `docker-tools` runs sshd, puts a program in `/usr/local/lib/sandbox/start.d/`. Every node runs each executable there once as it starts, a node from a snapshot too, and `sandbox-reset` runs them again after its sweep, since a daemon's parent is PID 1 and the sweep ends it. Their output goes to `/var/log/sandbox-start.log`. Such a program starts only what is not running, and the add-on's `install` runs it itself for the nodes already up.

`remove` must leave the node as it was before `install`. `sandboxes/linux/manifest.sh` lists every file of a node outside the folders that change on their own, with its type, mode, owner and a hash of its content. The list taken before `install` and the one taken after `remove` must be the same.

**The set.** Each profile's set of add-ons that are on is kept in `~/.config/switchyard/settings.json` (or under `$XDG_CONFIG_HOME`), as `{ "addons": { "linux": ["rust"] } }`, so it outlives the runner. The file is written whole through a rename, and keys the runner does not know stay. A change to the set goes to every node of a running sandbox of that profile, one add-on and one node at a time. While it does:
- the status of each add-on, on the Sandbox page and in the sandbox state, is `waiting`, `installing` (on node `n`), `ready` (with what `ready.run` printed as its `version`), `removing` or `failed`;
- an add-on that needs more `memory` than the nodes have raises it on the running nodes first;
- a failed `install` takes the add-on off every node it reached, takes it out of the set, and leaves the sandbox up. Its status is `failed`, with the script's last lines, until a lesson asks for it again ("Try again" over the lesson);
- a node added later gets the add-ons that are on.

A lesson's request, `sandbox.ensure`, names its add-ons. They are added to the set, and none is taken away: a running sandbox gets them live, with a line over the lesson while they go in, and a stopped one starts from a snapshot that has them. A recreate puts the set back to the last request's add-ons, so it is the one way back to a sandbox with only what the lesson on screen uses. Only `bun run verify` sets the set exactly, with the `addons` message: each lesson's add-ons before it runs the lesson, and the learner's set back at the end.

### Snapshots

A new sandbox starts from an image that already has its add-ons: the profile's image, then one **level** per add-on that is on, in name order, each built on the one below. A level is built by a container from the image below. The container gets the add-on's files and runs its `install`, with the add-ons' cache mounted. The result is committed as `switchyard-sandbox-<profile>:<hash>`, labelled `dev.switchyard.addons=<names>`. The hash covers the image below, the add-on's name, its `install` and its files. A start that has to build a level shows it as a step, "Add Rust to the Linux image". An unchanged add-on reuses its level, and a changed one rebuilds its level and every level above it.

Turning an add-on on in a running sandbox installs it live and builds no image. The next start builds the level once.

### The add-ons' cache

The volume `switchyard-addons` is mounted at `/var/cache/switchyard` in every node and level build, and each add-on keeps its downloads and its stash in its folder there. It outlives the nodes and the runner, so an add-on downloads once per machine, and a second install restores the stash in place of building again. After a start, the runner removes the folders of add-ons the repo no longer has. `docker volume rm switchyard-addons` empties it.

## How images are prepared

The first time a profile starts, the runner:

1. pulls `base`, by its digest, if it is not there,
2. creates a container from it, copies the `files` tree into it with each file's mode, and runs `prepare` under `sh -c` with `set -e` (a profile in stages builds one stage at a time; see [Stages](#stages)),
3. commits the result as `switchyard-sandbox-<name>:<hash>`, with the profile's `entrypoint` and `volumes`, the base image's environment and volumes, and labels that name the profile,
4. builds the levels of the add-ons that are on (see [Snapshots](#snapshots)).

The tag is the first 12 hex characters of a SHA-256 over `base`, `prepare`, `entrypoint`, `volumes` (when there are any) and every file's path, mode and content. Editing any of them gives a new tag, so the next start rebuilds the image and its levels. An unchanged profile reuses the image it built before. Changing any other field, such as `ready`, `reset`, `shell` or `nodes`, rebuilds nothing.

When the runner starts, and after a start that built an image, it removes every sandbox image except each profile's current image and its stages, the levels of the add-ons that are on, and the image of the running sandbox. An image a container still uses stays until a later start.

A failing `prepare` or `install` stops the start and shows its last lines in the app. A build gets an hour. The app shows each step of a start with its time, and the build's output as it runs (see [Protocol](#protocol)).

### The build cache

Every rebuild would download each tool again, so the build container gets a volume, `switchyard-build-cache`, mounted at the path in `$SWITCHYARD_CACHE` (`/var/cache/switchyard`). A volume is never part of a committed image, so what `prepare` keeps there costs the image nothing.

The base keeps its downloads in `$SWITCHYARD_CACHE/linux`, which the runner names to its stages as `$SANDBOX_CACHE`:

- apt keeps its package lists in `$SANDBOX_CACHE/lists` and each package it downloads in `$SANDBOX_CACHE/apt`, through a file the first stage writes to `/etc/apt/apt.conf.d/` and removes at its end, so the image has no package index and a build fetches only the lists that changed;
- that stage ends with `apt-get autoclean`, which drops the packages Ubuntu no longer lists, so the cache does not grow with every version;
- `get` and `vsix` keep theirs in `$SANDBOX_CACHE/files`, and the last stage removes the ones no stage of the image used.

A build that stops halfway leaves what it fetched, and the next one starts from there. `docker volume rm switchyard-build-cache` empties the cache.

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

A staged profile's stages run as an add-on's install does: `$SANDBOX_CACHE` is the profile's folder of the build cache, `/usr/local/lib/sandbox` is on the `PATH`, and `DEBIAN_FRONTEND` is `noninteractive`. Each stage lists the downloads in `$SANDBOX_CACHE/files` that it touched. The last stage, which every build runs, removes the downloads no stage of the image touched, so the cache keeps what a reused stage downloaded. A stage whose `files` names a path the profile does not have stops the profile from loading.

## Nodes and networking

Each node is a container named `switchyard-<profile>-<n>` with the hostname `node<n>`, on a bridge network `switchyard-<profile>` where the others reach it by that name. So `curl node1:8080` and `docker swarm join … node1:2377` work between nodes.

- Only node 1 publishes ports: the profile's `ports`, on the address the runner listens on, and the editor's, which stays on `127.0.0.1` because the runner reaches it there for a browser on any machine. So with `--host 0.0.0.0` a `ports` entry is reachable from another machine, and on the default `127.0.0.1` it is not. A port in `ports` that is already in use on the machine is skipped with a log line; the editor's moves to a free one.
- **The preview.** A profile may name one of its `ports` as `preview`, the port a web project in node 1 serves its pages on (`3000` in the `linux` profile, where `Bun.serve` listens by default; not Vite's `5173`, which the app's own dev server holds on the machine the runner runs on). The app then offers that address as a link, in the dock's header and on the Sandbox page, and the lesson is one click from the page being built. The link opens a tab rather than a frame: what listens in the sandbox serves plain http, which a page served over https may open in a tab but never frame, and a dev server's own asset paths and hot-reload socket would not survive a path prefix anyway. The port has to be in `ports` or nothing would reach it, and the app offers the link only once that port was actually published.
- With the `docker-tools` add-on the nodes reach each other over ssh as the learner: `ssh node2 docker info`, `docker -H ssh://node2 ps` or a `docker context`. That is how a single task's `setup`, running on one node, can build a whole swarm (see `courses/docker/modules/swarm-fundamentals/shared/cluster.sh`). In scripts, use `ssh -n` in loops, or ssh reads the rest of the loop's input. In the terminal, `ssh node2 <command>` does that by itself: a login shell defines `ssh` to add `-n` when it is given a command, so lines pasted after it, or typed by a solution or a Run button, still run on this node.
- Every node gets the same memory and CPU limits, a PID limit of 4096 and an init process.
- Adding nodes to a running sandbox keeps the ones already there. A lesson that needs more nodes offers to add them.
- Switching to another profile, or needing more memory than the running nodes have, recreates the sandbox. The app asks the learner first.

Everything a learner creates lives inside the nodes and their volumes, which go with them, so resetting or removing them cleans up completely and nothing touches the containers and images already on the machine.

## Docker Hub cache

Docker Hub limits anonymous pulls per IP address, and every node is a separate engine behind the same address, so a three-node swarm lesson pulls each image three times. With `mirror: true` the runner starts a pull-through cache beside the nodes:

- a container `switchyard-<profile>-mirror` running the [distribution registry](https://distribution.github.io/distribution/recipes/mirror/) in proxy mode, reachable from the nodes as `http://mirror:5000`. Its image comes from `ghcr.io`, pinned by its digest, so starting it spends no Docker Hub pulls and never fetches a newer one;
- a volume `switchyard-mirror` holding what it has fetched. It outlives resets, recreates and the runner itself, so an image is downloaded once per machine. `docker volume rm switchyard-mirror` empties it.

The profile points its engines at the cache: the Docker add-on's `daemon.default.json` has `"registry-mirrors": ["http://mirror:5000"]`, and `docker-tools` gives Model Runner, which pulls models itself, the same cache through `MODEL_RUNNER_REGISTRY_MIRRORS`. Only images from Docker Hub go through it. An engine falls back to Docker Hub when the mirror does not answer, so if the cache fails to start the runner logs it and the sandbox works as before.

## The base machine

`sandboxes/linux` is Ubuntu 26.04 as a learner would find a server they log in to:

- The learner works as `learner`, UID 1000, the first user a fresh server's installer makes: the image's `ubuntu` user is removed. They are in the `sudo` group, and sudo asks them for no password in their own sandbox. Root is `sudo -i` away: the terminal is always the learner's.
- Git, curl, wget, jq, Vim, nano, tree, htop, rsync, Python 3 and the network tools (`ip`, `ping`, `dig`, `nc`). It has GNU coreutils in place of uutils, the Rust rewrite Ubuntu 26.04 ships, so `ls`, `cp` and the rest print what the lessons show. It is a full Ubuntu, not the minimized image it is built from: the manuals, documentation and translations are back, and `man` works.
- VS Code, in node 1 (see [The editor](#the-editor)).
- No Docker until the Docker add-on is on: `sandbox-dockerd` says `Docker is not installed. Turn on the Docker add-on on the sandbox page.` The `docker` group is there from the start, so a terminal opened before the add-on comes on can use Docker once it does.
- Fixed versions. apt installs from Ubuntu's snapshot of one moment, `https://snapshot.ubuntu.com/ubuntu/20261012T220000Z`, for every suite, at build time, in an add-on and in a lesson, so a rebuild or a reinstall gets the same packages and the lessons' outputs stay true. The CA certificates that https needs come first from the release, which never changes. Everything else is pinned too: the base image and the cache's registry image by digest, each download by its SHA-256, Docker's packages by version, and the Rust toolchains, crates and actions by version or commit.
- No services that start by themselves: `policy-rc.d` keeps apt from starting what a package sets up, at build time and when a lesson or an add-on installs one. The entrypoint starts what the machine runs.

The terminal is zsh, the learner's and root's login shell. The learner's is set up as Oh My Zsh's installer leaves it: all of Oh My Zsh, pinned, in `~/.oh-my-zsh`, and its template as `~/.zshrc`, with no update checks, the git, docker and rust plugins, and Switchyard's theme from `~/.oh-my-zsh/custom/themes`: robbyrussell's arrow, green or red for the last command, then the user who is logged in and the node, the folder, the git status, and `$`: `➜ learner@node1:~/lab$`. Root's, from `sudo -i`, is bare, with Ubuntu's colored prompt, `root@node1:~#`. Both `~/.zshrc` files end with options that make zsh run a lesson's bash commands as bash does: a word with `*` or `?` that matches no file stays as typed, `#` starts a comment, `$var` splits into words, `echo` leaves `\n` alone, `time` prints real, user and sys a line each, `${PIPESTATUS[0]}` is a pipe's first status, and `$EPOCHREALTIME` is the clock. Names zsh keeps for itself still work as zsh's, so a lesson never assigns one: `status` is `$?` and read-only, `path` is `$PATH` as an array, and `UID`, `GID` and `USERNAME` switch the shell's own user and group. Bash keeps Ubuntu's prompt, `learner@node1:~/lab$`, and its completion. The learner's first shell in each terminal prints `/etc/switchyard/motd`, one dimmed line: `Ubuntu 26.04 LTS`. Root's shells print nothing.

The base's commands:

| Command | |
| --- | --- |
| `sandbox-ready` | exits 0, printing nothing, once VS Code answers in node 1, and at once in the other nodes; an add-on's own `ready` runs after it |
| `sandbox-reset` | the base's soft reset (see [Reset](#reset)) |
| `sandbox-editor` | VS Code in node 1 (see [The editor](#the-editor)) |
| `sandbox-dockerd` | the node's entrypoint, and its Docker Engine once the Docker add-on is on (see [sandbox-dockerd](#sandbox-dockerd)) |
| `/usr/local/lib/sandbox/get`, `packages`, `stash`, `vsix` | the add-ons' helpers (see [Add-ons](#add-ons)) |

## sandbox-dockerd

Every node runs `sandbox-dockerd supervise` (from `sandboxes/linux/files/usr/local/bin/`). It keeps `dockerd` running and restarts it on request, so lessons can change `/etc/docker/daemon.json` without killing the node. It starts `dockerd` once the Docker add-on has installed it, runs the add-ons' `start.d` programs, such as the one that starts `docker-tools`' `sshd`, and in node 1 keeps VS Code running:

| Command | |
| --- | --- |
| `sandbox-dockerd restart` | restart `dockerd` and wait until it answers |
| `sandbox-dockerd stop` | stop `dockerd` and keep it stopped, as `systemctl stop docker` would, for lessons on outages and backups |
| `sandbox-dockerd start` | start it again after `stop`, and wait until it answers |
| `sandbox-dockerd reload` | send `SIGHUP` to `dockerd`, which reloads the options that allow it |
| `sandbox-dockerd status` | `running`, `starting`, `stopped` or `failed`, as `systemctl status docker` would say |
| `sandbox-dockerd config-reset` | restore the default `daemon.json`, restarting only if it changed |
| `sandbox-dockerd logs [n]` | the last `n` lines of the daemon log (default 50) |

The learner is not root, so `restart`, `stop`, `start`, `reload` and `config-reset` need `sudo`; without root they say so and change nothing.

Like systemd's start limit, a `dockerd` that exits within 5 seconds of starting three times in a row is left stopped and marked failed, and `start` or `restart` returns an error within seconds. A broken `daemon.json` does that, so a lesson can have the learner repair one.

With `docker-tools`, `sandbox-lan` describes the network the nodes share, for lessons that put containers straight on it with macvlan or ipvlan. It prints shell assignments, so `eval "$(sandbox-lan)"` sets `SUBNET` (eth0's network), `GATEWAY` (the default route) and `RANGE`, a block no node is given: the last /24 but one of a /23 or larger network, or the upper half of a smaller one. The runner lets Docker choose the network's subnet, so lessons must not hard-code these addresses.

The daemon listens on a plain Unix socket with no TLS, because a node is reachable only from its own network. dockerd starts its own containerd, whose socket is under `/var/run/docker/containerd/`. That socket must not be linked from `/run/containerd/containerd.sock`: dockerd takes a socket there for an external containerd and then never starts its own. With `docker-tools`, a wrapper at `/usr/local/sbin/ctr` points `ctr` at it through `CONTAINERD_ADDRESS`, so `ctr` works without `-a`. The Docker add-on's reset starts with `config-reset` and `start`, so a soft reset also brings back a stopped or failed daemon, undoes daemon configuration changes, and cleans the default data root even when a lesson moved it.

## The editor

A profile with `editor: { port: <n> }` runs VS Code (openvscode-server 1.109.5) in node 1, as the profile's user. The app shows it in the sandbox panel's **Editor** tab, in a browser tab of its own, and from **Open in the editor** on a task that names a `folder` (see [authoring.md](authoring.md#lessons)). The base has `editor: { port: 8090 }`.

```
browser ──http://127.0.0.1:<port>/<token>/──▶ node 1 :8090, the gate ──▶ 127.0.0.1:8091, VS Code
```

- **Address.** The runner publishes the gate's port on the learner's `127.0.0.1`, at the same number when it is free and at a free one otherwise. It sends the port and the token in the sandbox state. VS Code is at `http://127.0.0.1:<port>/<token>/`. `?folder=/home/learner/lab/<project>` opens a folder, and the app adds `payload=[["skipWelcome","true"]]` so the welcome page does not cover it. `/<token>/version` answers without starting the workbench, which is how `sandbox-editor status` tells that VS Code is up.
- **Token.** 24 random bytes, new each time node 1 is created. The runner writes it to `/etc/switchyard/editor-token` (mode 0600) before the node starts, never into the environment, the container's settings or the log. `sandbox-editor` gives the file to the learner, whose VS Code reads it.
- **Gate.** `/usr/local/lib/sandbox/sandbox-editor.cjs`, run by the Node.js inside openvscode-server, listens on the profile's port. It runs VS Code as the learner, with their groups, and passes on to it, on `127.0.0.1:8091`, only what is under `/<token>/`; anything else, page or WebSocket, gets 403. VS Code's own check takes the token from a cookie, which a browser does not send to a frame on another site. So the gate keeps the token in the path, hands VS Code the cookie itself, and never sets it in the browser. It writes the workbench page with the token VS Code needs to connect from the site's frame. It writes `<token>` in place of the token in VS Code's log, `/var/log/sandbox-editor.log`. The first page load after it starts clears what the browser kept for the last VS Code (`Clear-Site-Data: "storage"`), so a new node 1, or a reset, opens on a clean editor.
- **Font.** VS Code draws with the browser's fonts, so the editor and its terminal use the monospace font VS Code uses on the browser's system (Menlo on a Mac, Consolas on Windows), at 16 px. Where the system has none of them, the font is JetBrains Mono, which the gate serves from the node at `/<token>/switchyard/fonts/`. The explorer's files are 15 px, from a rule the gate adds to the workbench page, since VS Code in a browser has no setting for them.
- **Extensions.** Installed into `/opt/vscode-extensions`, each pinned by version and SHA-256, with `vsix`. VS Code has no extension gallery (`extensionsGallery` is removed from its `product.json`), so nothing installs or updates itself. The base has Red Hat's YAML and Cursor's themes, ported to VS Code. The Docker add-on adds Docker's extension. The Rust add-on adds rust-analyzer, CodeLLDB and Even Better TOML, and its own extension, which keeps rust-analyzer on every project and lone `.rs` file in the open folders as they come and go.
- **Settings.** `/usr/local/share/sandbox/vscode/linux.json` holds the base's settings, and an add-on brings its own as `<name>.json` beside it. Each time VS Code starts, `sandbox-editor` merges them in name order into `/home/learner/.openvscode-server/data/Machine/settings.json`, which is what every learner starts from. The base's include the Cursor Dark theme, the font, format on save, autosave when the focus leaves a file (which formats too, as a save does), and `zsh -l` in VS Code's terminals. What a learner changes in VS Code's settings stays in their browser until the next clean editor.

`sandbox-dockerd supervise` starts `sandbox-editor supervise` in node 1, the one node with a token, which keeps VS Code and the gate running. For lessons, add-ons and resets:

| Command | |
| --- | --- |
| `sandbox-editor status` | `running`, `starting`, `stopped`, or `none` in a node without an editor; exits 3 for `starting` and `stopped` |
| `sandbox-editor stop` | stop VS Code and keep it stopped |
| `sandbox-editor start` | start it again after `stop`, and wait until it answers |
| `sandbox-editor restart` | stop, then start, which merges the settings again; does nothing in a node without a token |

## Reset

- **Reset** (soft) runs, on every node, the `reset` of each add-on that is on, in name order, then the profile's. Pulled images stay, so nothing downloads again.
  - The base's, `sandbox-reset`, ends every process a lesson started. It leaves the node's own (dockerd, containerd, the editor's supervisor) and the shells of the open terminals. It unmounts what a lesson mounted under `/home/learner/lab` and `/tmp`, and empties both. It runs the add-ons' `start.d` programs again, and in node 1 it starts VS Code again, so the browser opens on a clean editor.
  - The Docker add-on's puts back Docker's default `daemon.json` and starts the engine if a lesson stopped it. Then it removes every container, volume, network, build cache and build record, and the images no tag names.
  - `docker-tools`' removes what the Docker course's lessons make beyond containers, images, volumes and networks, and leaves swarm mode. It removes what was made by hand below Docker: runc containers, containerd namespaces other than `moby`, network namespaces and veth pairs, mounts and cgroups. It ends the processes of users lessons added and of the ID ranges rootless and remapped containers run as. It deletes what the networking lessons made on the node itself: macvlan, ipvlan, VLAN and dummy links, bridges made by hand, routes to other nodes' container subnets, rules in `DOCKER-USER` and `INPUT`, and the forwarding settings lessons changed. It unmounts what was mounted in `/mnt` and in added users' homes, restores the users, groups and subordinate IDs the install found, and puts the learner's and root's client configuration back as it was: no `config.json`, contexts, builders or certificates.
  - The Rust add-on's empties the graders' copies of the learner's projects, and unsets the learner's `rustup override`s for folders the reset empties or that are gone. It removes what `cargo install` added, keeping the tools the add-on installed.
- **Recreate** (hard) throws every node away with its volumes, pulled images included, and starts the last requested sandbox again with that request's add-ons and no others, from their snapshot.

The app asks before either. `bun run verify` soft-resets before each lesson and exam. `--negative` also recreates the sandbox once at the start, and soft-resets before every item.

## Protocol

The app and the runner exchange JSON messages over one WebSocket. The types are in `packages/kit/src/protocol.ts`; the current version is **5**. Version 4 added add-ons: their message, their statuses, and the sets that are on. Version 5 added the profile's user: a terminal is the user's or root's. A runner refuses an app of another version with `denied`.

| From the app | |
| --- | --- |
| `hello {token, protocol}` | the first message: the pairing code and protocol version |
| `sandbox.ensure {id, req, replace?}` | start, grow or (with `replace`) recreate the sandbox for `req = {profile, nodes, memory?, addons?}`; `addons` are added to the profile's set |
| `addons {id, profile, addons}` | the profile's add-ons that are on, as a whole set; the answer comes once every running node has it. `bun run verify` sends it; no page does |
| `term.start {term, node, cols, rows}` | open a terminal on a node, as the profile's user (root where it names none); `term` is `node<n>` to match |
| `term.input`, `term.resize`, `term.close` | drive that terminal |
| `exec {id, cmd, node?, timeoutMs?}` | run `sh -c cmd` on a node as the profile's user, in their home, for setup and checks |
| `write {id, path, content, mode?, node?}` | write a file on a node as root, for exercises; under the user's home, the file and the folders it made become the user's |
| `reset {id, mode}` | `soft` or `hard` |

| From the runner | |
| --- | --- |
| `welcome {protocol, version, profiles, sandbox, wanted}` | after a good `hello`: the profiles it offers, with their add-ons (`{name, title, description}`); the sandbox state; and each profile's set |
| `denied {reason}` | bad pairing code or protocol version; the socket closes |
| `sandbox {sandbox}` | the sandbox state changed: phase, message, profile, memory, nodes, ports, `editor`, `setup` and `addons` |
| `wanted {wanted}` | a profile's set changed, from this page or another |
| `log {line}` | a runner log line, shown while a sandbox starts or an add-on goes on or off |
| `term.data`, `term.exit` | terminal output and exit |
| `result {id, ok, data \| error, code?}` | the answer to a request with an `id` |

The sandbox phase is one of `starting`, `building`, `ready`, `resetting`, `error` or `stopped`. Add-ons go on and off while it is `ready`.

An `ensure` the runner cannot do without losing work fails with `profile-mismatch` or `needs-recreate`. The app then asks the learner before sending it again with `replace: true`. `too-many-nodes` means the request exceeds the profile's `nodes.max`. `unknown-profile` and `unknown-addon` mean the runner is older than the app. `addon-failed` means an install failed: the add-on is off again, and its status says why.

`addons` lists each add-on's status, `{name, state, node?, version?, error?}`, with `state` one of `waiting`, `installing`, `ready`, `removing` or `failed`.

`setup` lists the steps of the start in progress, or of the last one, until the sandbox is removed. Each is `{id, label, state, startedAt?, endedAt?}`, with `state` one of `waiting`, `active`, `done` or `failed`:

| `id` | `label` | |
| --- | --- | --- |
| `pull` | `Download ubuntu:26.04` | the base image, when the start builds the profile's image and the base is not on the machine |
| `build:<profile>` | `Build the Linux image` | the profile's image, when the start builds it: every stage it builds |
| `addon:<name>` | `Add Rust to the Linux image` | one per level the start builds, in name order |
| `node:<n>` | `Start node 1` | one per node it adds; node 1's includes the network and the Docker Hub cache |

The phase is `building` while the start pulls or builds, and `starting` while it starts nodes, with the active step's label as `message`. A recreate goes from `resetting` straight to those, never through `stopped`. The app shows the steps with their times, and the `log` lines under them as they come.

`editor {port, token}` is there when the profile has an editor: VS Code's port on the learner's `127.0.0.1`, and the token its address needs (see [The editor](#the-editor)).

## Security

- The runner listens on `127.0.0.1` only.
- Before upgrading a connection it checks that the `Host` header names the runner itself, which blocks DNS rebinding, and that the `Origin` is localhost or one passed with `--origin`.
- The first message must carry the pairing code, compared in constant time. The code is stored in `~/.config/switchyard/runner.json` (or under `$XDG_CONFIG_HOME`), and `--new-token` replaces it.
- The browser sends profile and add-on names, node numbers and commands to run inside the nodes. It never picks an image, a script, a mount or a container option. An add-on's scripts come from the repo.
- VS Code is published on the learner's `127.0.0.1` only, and its gate answers only under the token's path. The token reaches only a paired page, in the sandbox state. It is never on `/health`, in the environment or in a log (see [The editor](#the-editor)).
- With `docker-tools`, the ssh keys between nodes are made when the add-on is first installed and kept in its cache, so each machine gets its own and none is in the repo. Only the learner may log in, by key alone, and the private key never leaves the sandbox.
- Every node is **privileged**, which a Docker Engine inside a container needs. A privileged container can reach the host kernel, so treat the sandbox as an isolated workspace, not a security boundary against hostile code.
- With no app connected for `--idle` minutes, the runner removes the sandbox. It defaults to `0`, so a sandbox outlives the browser tab and is removed only by Ctrl-C or a reset; a sandbox's disk does not survive that removal.

Chrome asks once before a public site may talk to `127.0.0.1`. Safari blocks `ws://` from `https://` pages, so Safari users should run the app locally.

## Windows

The runner talks to Docker over a Unix socket, so on Windows it runs inside **WSL 2**:

1. Install Docker Desktop with the WSL 2 backend and turn on integration for your distro, or install Docker Engine inside the distro.
2. In the WSL 2 shell, install Bun and run `bunx switchyard-runner` (or, from a checkout, `bun install` and `bun run runner`).
3. Open the app in a Windows browser. WSL 2 forwards `localhost` ports to Windows, so the pairing link and `127.0.0.1:4839` work as they do on macOS and Linux.

The runner also finds Docker Desktop's socket on macOS and Linux, a rootless Docker socket, and `DOCKER_HOST` when it is a `unix://` or `tcp://` address.

## Adding an add-on

1. Create `sandboxes/linux/addons/<name>/addon.yaml`, plus a `files/` folder if it brings files: its VS Code settings go in `files/usr/local/share/sandbox/vscode/<name>.json`. Install with the base's helpers, so downloads land in the add-on's cache and are checked. Keep what a first install builds with `stash save`, and start with `stash restore`, as the Rust add-on does.
2. Write `remove` to undo `install` exactly. Check it in node 1: copy `sandboxes/linux/manifest.sh` in, run it as root before switching the add-on on and again after switching it off, and `diff` the two lists. Every line that differs is something `remove` left behind or took away.
3. Restart the runner. The Sandbox page lists the add-on with a switch.
4. Name it in a course, module or lesson with `sandbox: { profile: linux, addons: [<name>] }`, then run `bun run check` and `bun run verify <course>`.

## Adding a profile

1. Create `sandboxes/<name>/profile.yaml` from an image of its own (`base`), plus a `files/` folder if the image needs files. A course that needs only more tools on the Linux machine needs an add-on instead.
2. Restart the runner. The first start builds the image, and the Sandbox page offers the profile to lessons that name it.
3. Point a course, module or lesson at it with `sandbox: { profile: <name> }`, then run `bun run check` and `bun run verify <course>`.
