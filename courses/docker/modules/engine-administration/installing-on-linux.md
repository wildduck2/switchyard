---
id: installing-on-linux
title: Installing Docker Engine on Linux
summary: "A server has no Docker Desktop: you install Docker Engine from packages and then decide who may use it. Learn the four ways to install it, the one option that makes the convenience script fit a server after all, the steps after installing, and why putting someone in the docker group gives them root on the host."
minutes: 20
objectives:
  - Install Docker Engine from Docker's apt or dnf repository, and know when the convenience script or static binaries fit
  - Name the packages an installation consists of and what each one provides
  - Do the post-install steps, and explain what membership in the `docker` group grants
  - Use the convenience script's options, including setting up only the repository, and install from static binaries
sources:
  - title: Install Docker Engine on Ubuntu
    url: https://docs.docker.com/engine/install/ubuntu/
  - title: Install Docker Engine on Fedora
    url: https://docs.docker.com/engine/install/fedora/
  - title: Linux post-installation steps for Docker Engine
    url: https://docs.docker.com/engine/install/linux-postinstall/
resources:
  - title: Install Docker Engine from binaries
    url: https://docs.docker.com/engine/install/binaries/
    kind: docs
    note: "The static binaries, for systems without packages."
  - title: Docker daemon attack surface
    url: https://docs.docker.com/engine/security/#docker-daemon-attack-surface
    kind: docs
    note: "Why access to the daemon is root access."
---

## Four ways to install

| Method | Fits | Updates |
| --- | --- | --- |
| **Docker's apt or dnf repository** | servers and workstations | with the system's other packages |
| **The convenience script**, `get.docker.com` | test machines you throw away | none: it is not made to upgrade an installation |
| **Static binaries** | systems without a supported package manager | by hand, file by file |
| **The distribution's own packages**, such as Debian's `docker.io` | when you want the distribution's version | on the distribution's schedule, often behind |

Use Docker's repository on anything you keep. The distribution's packages are a different build of the same code, usually older, and they conflict with Docker's: remove them first.

## From Docker's repository

On Ubuntu, remove what would conflict, add Docker's signing key and repository, then install:

```sh
sudo apt remove $(dpkg --get-selections docker.io docker-compose docker-compose-v2 docker-doc docker-buildx podman-docker containerd runc | cut -f1)

sudo apt update
sudo apt install ca-certificates curl
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc

sudo tee /etc/apt/sources.list.d/docker.sources <<EOF
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: $(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}")
Components: stable
Architectures: $(dpkg --print-architecture)
Signed-By: /etc/apt/keyrings/docker.asc
EOF

sudo apt update
sudo apt install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
```

On Fedora, and the same way on RHEL and its relatives with their own repository file:

```sh
sudo dnf config-manager addrepo --from-repofile https://download.docker.com/linux/fedora/docker-ce.repo
sudo dnf install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
sudo systemctl enable --now docker
```

dnf asks you to accept Docker's key the first time; accept it only if the fingerprint is `060A 61C5 1B55 8A7F 742B 77AA C52F EB6B 621E 9F35`.

Five packages make an installation:

| Package | Provides |
| --- | --- |
| `docker-ce` | `dockerd`, the daemon, and its systemd units |
| `docker-ce-cli` | `docker`, the client |
| `containerd.io` | containerd and runc, which run the containers ([[under-the-hood]]) |
| `docker-buildx-plugin` | `docker buildx` and BuildKit's client |
| `docker-compose-plugin` | `docker compose` |

On Debian and Ubuntu the daemon starts as soon as it is installed, and at every boot. On Fedora and RHEL nothing starts until you run `systemctl enable --now docker`, which is why that line is there.

Two more packages sit in the same repository and are not installed by that command:
**`docker-ce-rootless-extras`**, which brings the rootless setup scripts (*Rootless mode* in
[[engine-hardening]]), and **`docker-model-plugin`** for `docker model` ([[ai-and-docker]]). Add
them to the `apt install` line when you want them; nothing else changes.

```quiz
id: fedora-no-daemon
question: "On a fresh Fedora server you installed the five packages from Docker's repository. `docker version` shows the client, then `Cannot connect to the Docker daemon at unix:///var/run/docker.sock. Is the docker daemon running?` Why?"
options:
  - text: "On Fedora and RHEL the packages do not start the daemon; run `sudo systemctl enable --now docker`"
    correct: true
  - text: "Your user is not in the docker group"
    why: "That gives permission denied on the socket, not a daemon that is not running."
  - text: "containerd.io was not installed"
    why: "It was one of the five packages. And a missing containerd would show in the daemon's log, not as a missing socket."
explain: "Only Debian-based distributions start dockerd when the package is installed."
```

## The convenience script

```sh
curl -fsSL https://get.docker.com -o get-docker.sh
sh get-docker.sh --dry-run
sudo sh get-docker.sh
```

It detects the distribution, sets up the same repository and installs the latest release, all without asking. `--dry-run` prints what it would do. It is handy for a VM you will throw away and wrong for a server: it installs whatever is newest, pulls in packages without confirmation, and is not designed to upgrade an existing installation.

### Its seven options, and the one that changes the verdict

The script is not the blunt instrument its reputation suggests. `--help` prints the whole surface:

```console
$ sh get-docker.sh --help

USAGE:
    get-docker.sh [--channel <stable|test>] [--mirror <Aliyun|AzureChinaCloud>] [--version <VERSION>] [--setup-repo] [--no-autostart] [--dry-run] [--help]
```

- **`--channel test`** installs from the channel that "includes pre-releases (alpha, beta, rc)"
  (from the script's own comments). The script at `https://test.docker.com` uses that channel by
  default, which is the only difference between the two URLs.
- **`--version 23.0`** pins a version, and accepts an incomplete one. Note it does not combine with
  a dry run: the script prints `# WARNING: VERSION pinning is not supported in DRY_RUN` and carries
  on without it.
- **`--mirror Aliyun`** or **`--mirror AzureChinaCloud`** download from
  `https://mirrors.aliyun.com/docker-ce` and `https://mirror.azure.cn/docker-ce` instead of
  `download.docker.com`.
- **`--no-autostart`** leaves the service alone. By default, the script's comments say, it "starts
  the Docker daemon and enables the docker service after installation if systemd is used as init" -
  so on a systemd host the script decides that for you unless you say otherwise.
- **`--setup-repo`** is the one worth remembering. It "configure[s] Docker's package repositories
  without installing Docker packages", then exits 0. The keyring, the sources file and the
  `apt-get update` all happen; nothing is installed.

That last flag answers the objection to using the script on a server. The part of the manual
procedure that is tedious and easy to get wrong is the keyring and repository setup, and the part
you want control over is which versions get installed. `--setup-repo` splits exactly there:

```sh
curl -fsSL https://get.docker.com -o get-docker.sh
sudo sh get-docker.sh --setup-repo
sudo apt install docker-ce=$VERSION docker-ce-cli=$VERSION containerd.io docker-buildx-plugin docker-compose-plugin
```

One detail that bites if you use both methods on one host: the manual steps above write
`/etc/apt/sources.list.d/docker.sources` in deb822 format, while the script writes
`/etc/apt/sources.list.d/docker.list` in the older one-line format. Nothing removes the other, so
the repository ends up configured twice and `apt update` starts reporting it as a duplicate. Pick
one and delete the other file.

The script also reads one environment variable that has no flag: `SBX=1` installs the `docker-sbx`
package beside the engine, for `docker sandbox` ([[ai-and-docker]]).

## Static binaries

The row in the table with no commands yet. Docker publishes tarballs per architecture under
`https://download.docker.com/linux/static/stable/`, and installing them is copying files:

```sh
tar xzvf docker-<VERSION>.tgz
sudo cp docker/* /usr/bin/
sudo dockerd &
```

There is no package, so there is no unit, no group, no `/etc/docker`, and nothing that upgrades.
The docs are blunt about it - binaries are "mostly suitable for testing purposes" and "we do not
recommend installing Docker using binaries in production environments as they don't have automatic
security updates" - and they add the limitation that is easy to miss: "static binaries may not
include all functionalities provided by the dynamic packages".

The prerequisites are the ones a package would have declared for you: a 64-bit system, kernel 3.10
or later, `iptables` 1.4 or later, `git` 1.7 or later, `ps` from `procps`, XZ Utils 4.9 or later,
and a properly mounted `cgroupfs` hierarchy. On a host missing one of those, a package install
fails at install time with a dependency error; a tarball install fails later, at runtime, in
whichever feature needed it.

## After installing

```console
$ sudo docker run --rm hello-world
Hello from Docker!
This message shows that your installation appears to be working correctly.
```

Then decide who may run `docker` without `sudo`. The socket belongs to root and to the group `docker`:

```console
$ ls -l /var/run/docker.sock
srw-rw----    1 root     docker           0 Sep 28 04:31 /var/run/docker.sock
```

The package creates the group; adding a user to it lets them use the socket:

```sh
sudo usermod -aG docker alice
```

A group change applies to new logins: alice logs out and in again, or starts a shell with the new group through `newgrp docker`. Until then alice still sees:

```console
$ docker ps
permission denied while trying to connect to the docker API at unix:///var/run/docker.sock
```

## The docker group is root

Whoever can talk to the daemon can ask it to do anything root can, because the daemon runs as root. A member of the docker group needs no password to read the host's secrets:

```console
alice$ docker run --rm -v /:/host alpine head -1 /host/etc/shadow
root:*::0:::::
```

The same `-v /:/host` could write a key to `/root/.ssh/authorized_keys` or a line to `/etc/sudoers`. Put someone in the docker group only when you would give them `sudo` without a password. Where that is too much, run Docker in rootless mode, where the daemon runs as the user and cannot reach more than they can, or keep `docker` behind `sudo`.

```diagram daemon-socket
The group gives access to the socket, and the socket gives commands to a daemon that runs as root.
```

[[security]] covers the rest of Docker's security model, and [[engine-hardening]] runs the daemon itself in rootless mode.

```quiz
id: group-grants
question: "A developer asks to be added to the docker group on the build server so they no longer need sudo. What are you actually granting?"
options:
  - text: "Root on the build server, since they can start a container that mounts / and changes any file"
    correct: true
  - text: "Only the right to start and stop containers"
    why: "Starting a container with -v /:/host or --privileged is already enough to change the host."
  - text: "Nothing sudo would not also require a password for"
    why: "The docker group asks for no password, and the daemon does what it is asked as root."
explain: "The docker group is equivalent to passwordless root. Rootless mode or sudo avoids granting that."
```

```command
id: add-to-group
question: "On an Ubuntu server, add the existing user `ci` to the docker group, keeping the groups it already has."
accept:
  - sudo usermod -aG docker ci
  - sudo usermod -a -G docker ci
  - sudo gpasswd -a ci docker
pattern: '^sudo (usermod (-aG|-a -G|--append --groups) docker ci|gpasswd (-a|--add) ci docker)$'
placeholder: sudo …
```

## Practice

Your sandbox node runs Alpine Linux, whose tools have other names: `adduser -D alice` creates a user without a password, and `addgroup alice docker` adds alice to a group, as `usermod -aG docker alice` does elsewhere. `su alice -c '…'` runs a command as alice.

```task
id: docker-users
title: Who may use Docker
goal: |
  Create two users on the node, **alice** and **bob**. alice may run `docker` commands without sudo; bob may not.
hints:
  - "`adduser -D alice` and `adduser -D bob`."
  - "`addgroup alice docker`, then try `su alice -c 'docker ps'` and `su bob -c 'docker ps'`."
setup: |
  mkdir -p /root/lab/eng
  # deluser exits non-zero for a user that is not there, and this loop is the setup's last
  # command, so without the guard a first run reports a setup failure that means nothing
  for u in alice bob; do deluser --remove-home $u 2>/dev/null || true; done
checks:
  - name: alice and bob exist
    run: id -un alice && id -un bob
    expect: |-
      alice
      bob
  - name: alice reaches the daemon and bob is refused
    run: su alice -c 'docker info -f {{.ServerVersion}}' >/dev/null 2>&1 && echo alice ok; su bob -c 'docker info -f {{.ServerVersion}}' 2>&1 | grep -o 'permission denied'
    expect: |-
      alice ok
      permission denied
solution: |
  adduser -D alice
  adduser -D bob
  addgroup alice docker
```

```checklist
id: install-your-own
title: Install Docker Engine on a Linux machine of your own
intro: "On a server or VM where you can use `sudo`. Skip what does not apply to your distribution."
items:
  - id: conflicts
    text: Remove the distribution's Docker packages, if any are installed.
  - id: repository
    text: Add Docker's repository and its signing key, as shown above for your distribution.
  - id: packages
    text: "Install `docker-ce`, `docker-ce-cli`, `containerd.io`, `docker-buildx-plugin` and `docker-compose-plugin`."
  - id: running
    text: "`sudo systemctl status docker` shows it active, and enabled so it starts at boot."
  - id: hello
    text: "`sudo docker run --rm hello-world` prints its greeting."
  - id: access
    text: "Decide who, if anyone, joins the docker group, knowing it is root access."
```

```mistakes Common mistakes
- **Installing over the distribution's `docker.io`.** Remove the conflicting packages first, or the two sets of files fight.
- **The convenience script on a server.** It installs the newest release without asking and does not upgrade; use the repository.
- **Expecting the daemon to run on Fedora or RHEL after installing.** Enable and start it with `systemctl enable --now docker`.
- **Adding a user to the docker group and testing in the same shell.** The group applies to new logins; log in again or use `newgrp docker`.
- **Treating the docker group as a limited permission.** It is root on the host.
```
