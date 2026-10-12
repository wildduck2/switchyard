---
id: installing-on-linux
title: Installing Docker Engine on Linux
summary: "A server has no Docker Desktop: you install Docker Engine from packages and then decide who may use it. Learn the four ways to install it, the one option that makes the convenience script fit a server after all, the steps after installing, and why putting someone in the docker group gives them root on the host."
minutes: 34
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

### The same procedure, run

Every step above is worth seeing once, because each one has a detail that only shows up when you run it. This is a `debian:12` container, which is a Debian with no init system - near enough to a fresh server for everything except the last step.

**The key.** The documentation says to download it; it does not say how to check it. `gpg --show-keys` reads an armoured key without importing it:

```console runnable
$ curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.asc
$ wc -c < /etc/apt/keyrings/docker.asc
3817
$ gpg --show-keys --with-fingerprint /etc/apt/keyrings/docker.asc
pub   rsa4096 2017-02-22 [SCEA]
      9DC8 5822 9FC7 DD38 854A  E2D8 8D81 803C 0EBF CD88
uid                      Docker Release (CE deb) <docker@docker.com>
sub   rsa4096 2017-02-22 [S]
```

`9DC8 5822 9FC7 DD38 854A E2D8 8D81 803C 0EBF CD88` is the fingerprint for the **deb** packages, separate from the RPM one above. Check it against Docker's documentation before trusting the repository, because a signing key fetched over HTTPS from a host you have not verified is a key, not a guarantee.

**The repository file**, with the two command substitutions resolved:

```text title="/etc/apt/sources.list.d/docker.sources"
Types: deb
URIs: https://download.docker.com/linux/debian
Suites: bookworm
Components: stable
Architectures: arm64
Signed-By: /etc/apt/keyrings/docker.asc
```

`Signed-By` on the entry is what limits that key to this repository: a key in `/etc/apt/keyrings` signs nothing else, where a key added to the old global keyring could sign a package claiming to be any package on the system.

```console runnable
$ apt-get update
Get:1 https://download.docker.com/linux/debian bookworm InRelease [46.6 kB]
Get:4 https://download.docker.com/linux/debian bookworm/stable arm64 Packages [82.3 kB]
```

**What the repository holds**, which is more than the newest release:

```console runnable
$ apt-cache policy docker-ce
docker-ce:
  Installed: (none)
  Candidate: 5:29.8.2-1~debian.12~bookworm
  Version table:
     5:29.8.2-1~debian.12~bookworm 500
        500 https://download.docker.com/linux/debian bookworm/stable arm64 Packages
     5:29.8.1-1~debian.12~bookworm 500
        500 https://download.docker.com/linux/debian bookworm/stable arm64 Packages
$ apt-cache madison docker-ce | head -4
 docker-ce | 5:29.8.2-1~debian.12~bookworm | …/debian bookworm/stable arm64 Packages
 docker-ce | 5:29.8.1-1~debian.12~bookworm | …/debian bookworm/stable arm64 Packages
 docker-ce | 5:29.8.0-1~debian.12~bookworm | …/debian bookworm/stable arm64 Packages
 docker-ce | 5:29.7.2-1~debian.12~bookworm | …/debian bookworm/stable arm64 Packages
```

Read a version string from the right: `bookworm` is the suite, `debian.12` the distribution it was built for, `-1` the Debian revision, `29.8.2` the Engine, and `5:` is the **epoch** - a number that makes any `5:` version newer than any version without one, which is how Docker made its packages take precedence over the distribution's `docker.io` once and for all. It also means you cannot compare these strings by eye with `docker version`'s output.

Every version in that list can be installed by name, which is how you pin a fleet to one release:

```console runnable
$ apt-get install -s docker-ce=5:29.8.1-1~debian.12~bookworm docker-ce-cli=5:29.8.1-1~debian.12~bookworm | grep ^Inst
Inst docker-ce-cli [5:29.8.2-1~debian.12~bookworm] (5:29.8.1-1~debian.12~bookworm Docker CE:bookworm [arm64])
Inst docker-ce [5:29.8.2-1~debian.12~bookworm] (5:29.8.1-1~debian.12~bookworm Docker CE:bookworm [arm64])
```

Pin both, since `docker-ce` depends on `docker-ce-cli` without a version and apt would otherwise keep the newer client.

**The install** is 118 MB, and most of it is not Docker:

```console runnable
$ apt-get install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
Need to get 118 MB of archives.
…
invoke-rc.d: could not determine current runlevel
invoke-rc.d: policy-rc.d denied execution of start.
Setting up docker-ce (5:29.8.2-1~debian.12~bookworm) ...
invoke-rc.d: could not determine current runlevel
invoke-rc.d: policy-rc.d denied execution of start.
```

Those two lines are the claim above being measured: the package's post-install script **does** try to start the daemon, through `invoke-rc.d`, and the only reason it did not here is the `policy-rc.d` that Debian container images ship to forbid exactly that. On a real Debian or Ubuntu server, that is where the daemon starts.

The 118 MB comes from the recommended packages:

```console runnable
$ apt-cache show docker-ce | grep -E '^(Depends|Recommends|Conflicts):'
Depends: containerd.io (>= 2.1.5), docker-ce-cli, iptables, nftables, libc6 (>= 2.34), libsystemd0
Recommends: apparmor, ca-certificates, docker-ce-rootless-extras, git, pigz, procps, xz-utils
Conflicts: docker.io
$ apt-cache show git | grep ^Recommends
Recommends: ca-certificates, patch, less, ssh-client
$ apt-cache show openssh-client | grep ^Recommends
Recommends: xauth
```

`docker-ce` recommends `git`, which recommends `ssh-client`, which recommends `xauth`, which needs the X11 client libraries - and so a server with no graphical anything acquires `libx11-6`, `libxcb1`, `libxext6` and `libxmuu1` because it installed a container engine. `--no-install-recommends` leaves all of it out, and leaves out `apparmor` and `pigz` too, which you may actually want. Decide deliberately rather than by default.

That `Recommends` line also **corrects something this lesson used to say**: `docker-ce-rootless-extras` is recommended, not separate, so a plain `apt install` of the five packages brings the rootless scripts (*Rootless mode* in [[engine-hardening]]) whether you asked or not. `docker-model-plugin` for `docker model` ([[ai-and-docker]]) genuinely is separate - it is in the same repository on its own version scheme, `1.2.6-1~debian.12~bookworm`, and nothing pulls it in.

**What landed**, which is the five-package table as files:

```console runnable
$ dpkg -L docker-ce | grep -E 'systemd|/usr/bin'
/lib/systemd/system/docker.service
/lib/systemd/system/docker.socket
/usr/bin/docker-proxy
/usr/bin/dockerd
$ dpkg -L containerd.io | grep /usr/bin
/usr/bin/containerd
/usr/bin/containerd-shim-runc-v2
/usr/bin/ctr
/usr/bin/runc
$ ls /usr/libexec/docker/cli-plugins/
docker-buildx
docker-compose
$ ls -a /etc/docker/
.  ..
$ dpkg -l docker-ce containerd.io docker-buildx-plugin docker-compose-plugin | tail -4
ii  containerd.io         2.3.6-1~debian.12~bookworm
ii  docker-buildx-plugin  0.38.0-1~debian.12~bookworm
ii  docker-ce             5:29.8.2-1~debian.12~bookworm
ii  docker-compose-plugin 5.6.0-1~debian.12~bookworm
```

Four separate version numbers for one installation, and `/etc/docker` is **empty**: there is no `daemon.json` until you write one, and every default in *Configuring the daemon* is a default in the binary, not in a file you can read.

**The client works before the daemon does**, which is the quiz above, measured:

```console runnable
$ docker version --format '{{.Client.Version}}'
29.8.2
$ docker version | tail -2
 Context:           default
failed to connect to the docker API at unix:///var/run/docker.sock; check if the path is correct and if the daemon is running: dial unix /var/run/docker.sock: connect: no such file or directory
$ docker buildx version
github.com/docker/buildx v0.38.0 0dbe87f36ed472fe36b6796c3f70b4210a731fc5
$ docker compose version
Docker Compose version v5.6.0
```

**The units**, which answer questions this lesson raises twice more:

```ini title="/lib/systemd/system/docker.service, the lines that matter"
After=network-online.target nss-lookup.target docker.socket firewalld.service containerd.service time-set.target
Requires=docker.socket
Type=notify
ExecStart=/usr/bin/dockerd -H fd:// --containerd=/run/containerd/containerd.sock
ExecReload=/bin/kill -s HUP $MAINPID
Restart=always
RestartSec=2
TimeoutStartSec=0
StartLimitBurst=3
StartLimitIntervalSec=60
Delegate=yes
OOMScoreAdjust=-500
```

- **`-H fd://`** is why the service `Requires=docker.socket` and why stopping only `docker.service` does not stop Docker: the socket unit holds the listening socket, and the next client connection starts the service again.
- **`ExecReload=/bin/kill -s HUP`** is `systemctl reload docker`, the reload of *Configuring the daemon* - and the reason `--containerd=` and `-H` cannot be changed that way is that they are on this line, which only a restart re-reads.
- **`Delegate=yes`** gives the daemon its own cgroup subtree to manage, and `OOMScoreAdjust=-500` makes the kernel kill almost anything else before it.
- **`StartLimitBurst=3` in 60 seconds** with `Restart=always`: a daemon that cannot start - a bad `daemon.json`, say - gives up after three attempts, and `systemctl status docker` then reads `start request repeated too quickly`.

```ini title="/lib/systemd/system/docker.socket"
ListenStream=/run/docker.sock
SocketMode=0660
SocketGroup=docker
```

```console runnable
$ getent group docker
docker:x:996:
```

The socket is `0660` owned by `root:docker`, and the group was created **empty** by the package. That is the whole of the permission model discussed below, in four lines of configuration.

**The conflict** the first command in this section was about:

```console runnable
$ apt-get install -s docker.io
The following packages will be REMOVED:
  containerd.io docker-ce docker-ce-cli docker-ce-rootless-extras
$ apt-cache show docker.io | grep ^Conflicts
Conflicts: docker-ce, docker-ce-cli, docker-ce-rootless-extras
```

apt will do it, without being asked twice, because `docker.io` declares the conflict and apt resolves conflicts by removing things. An unrelated package that happens to depend on `docker.io` - some distribution tool, a CI helper - can therefore uninstall your Engine as a side effect of being installed. That is the reason the documented first step removes the distribution's packages instead of leaving them to coexist.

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

```console runnable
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

```console runnable
$ sudo docker run --rm hello-world
Hello from Docker!
This message shows that your installation appears to be working correctly.
```

Then decide who may run `docker` without `sudo`. The socket belongs to root and to the group `docker`:

```console runnable
$ ls -l /var/run/docker.sock
srw-rw----    1 root     docker           0 Sep 28 04:31 /var/run/docker.sock
```

The package creates the group; adding a user to it lets them use the socket:

```sh
sudo usermod -aG docker alice
```

A group change applies to new logins: alice logs out and in again, or starts a shell with the new group through `newgrp docker`. Until then alice still sees:

```console runnable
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
- **Pinning only `docker-ce`.** It depends on `docker-ce-cli` without a version, so apt keeps upgrading the client. Pin both.
- **Comparing package versions with `docker version`.** The epoch and the suite suffix - `5:29.8.2-1~debian.12~bookworm` against `29.8.2` - are not comparable by eye.
- **Installing the five packages with recommends on a server.** 118 MB, because `docker-ce` recommends `git`, which pulls in `ssh-client`, `xauth` and the X11 client libraries. `--no-install-recommends` also drops `apparmor` and `pigz`, so choose rather than default.
- **Assuming `/etc/docker/daemon.json` exists after installing.** `/etc/docker` ships empty; every default is in the binary.
- **Letting a package that depends on `docker.io` be installed.** `docker.io` conflicts with `docker-ce`, `docker-ce-cli` and `docker-ce-rootless-extras`, and apt resolves the conflict by removing your Engine.
```
