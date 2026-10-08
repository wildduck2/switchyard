---
id: systemd-and-upgrades
title: systemd and upgrades
summary: "On a Linux server, systemd starts Docker, restarts it when it dies, and hands it its socket. Learn the units an installation brings, how to change them without editing files a package upgrade overwrites, and how to upgrade Docker Engine on purpose instead of by surprise."
minutes: 18
sandbox: none
objectives:
  - Manage dockerd with systemctl, and explain what socket activation changes
  - Override the service with a drop-in instead of editing the packaged unit
  - Pin, hold and upgrade Docker Engine's packages, and plan the restart an upgrade causes
  - Read every directive in the packaged unit, from Delegate and OOMScoreAdjust to the socket's own mode and group
sources:
  - title: Start the daemon
    url: https://docs.docker.com/engine/daemon/start/
  - title: "Configure remote access: systemd unit file"
    url: https://docs.docker.com/engine/daemon/remote-access/
  - title: "Install Docker Engine on Ubuntu: upgrade and specific versions"
    url: https://docs.docker.com/engine/install/ubuntu/
resources:
  - title: docker.service in moby
    url: https://github.com/moby/moby/blob/master/contrib/init/systemd/docker.service
    kind: reference
    note: "The unit the packages are built from."
  - title: Docker Engine release notes
    url: https://docs.docker.com/engine/release-notes/
    kind: docs
    note: "Read the deprecations and breaking changes before every minor upgrade."
  - title: "systemd.unit(5): drop-in files"
    url: https://man7.org/linux/man-pages/man5/systemd.unit.5.html
    kind: reference
    note: "How override.conf files combine with a unit."
---

## Three units

An installation from packages brings three systemd units:

| Unit | Does |
| --- | --- |
| `containerd.service` | runs containerd, which runs the containers |
| `docker.socket` | holds `/run/docker.sock`, owned by root and the `docker` group, mode 0660 |
| `docker.service` | runs dockerd, which takes the socket from systemd |

`docker.service` in full, as the packages build it from moby's own copy, comments included:

```ini
[Unit]
Description=Docker Application Container Engine
Documentation=https://docs.docker.com
After=network-online.target nss-lookup.target docker.socket firewalld.service containerd.service time-set.target
Wants=network-online.target containerd.service
Requires=docker.socket
StartLimitBurst=3
StartLimitIntervalSec=60

[Service]
Type=notify
# the default is not to use systemd for cgroups because the delegate issues still
# exists and systemd currently does not support the cgroup feature set required
# for containers run by docker
ExecStart=/usr/bin/dockerd -H fd:// --containerd=/run/containerd/containerd.sock
ExecReload=/bin/kill -s HUP $MAINPID
TimeoutStartSec=0
RestartSec=2
Restart=always

# Having non-zero Limit*s causes performance problems due to accounting overhead
# in the kernel. We recommend using cgroups to do container-local accounting.
LimitNPROC=infinity
LimitCORE=infinity

# Comment TasksMax if your systemd version does not support it.
# Only systemd 226 and above support this option.
TasksMax=infinity

# set delegate yes so that systemd does not reset the cgroups of docker containers
Delegate=yes

# kill only the docker process, not all processes in the cgroup
KillMode=process
OOMScoreAdjust=-500

[Install]
WantedBy=multi-user.target
```

Every line of that file is a decision worth knowing, because each one is a thing that goes wrong
when it is missing.

**Starting and stopping:**

- `-H fd://` means: take the listening socket systemd passes in, from `docker.socket`.
- `Type=notify` means systemd does not consider the service started when the process appears, but
  when dockerd *says* it is ready over its notify socket. Anything ordered `After=docker.service`
  therefore starts after the API answers, not merely after the binary launched.
- `TimeoutStartSec=0` removes systemd's start timeout entirely. A daemon with a large
  `/var/lib/docker` can take minutes to come up - it reads every image and container record - and
  the default 90 seconds would kill it mid-scan. Worth following that through, because the start
  limit two lines above does **not** rescue you from it: three failures stop the retries only if
  they fall inside the same 60 seconds, and each of these failures takes 90. The timeouts would
  therefore repeat for as long as the machine is up, with the daemon never finishing its scan and
  systemd never giving up.
- `ExecReload` is why `systemctl reload docker` sends SIGHUP.
- `Restart=always` restarts a crashed dockerd, but three failures within 60 seconds stop the
  retries: the start limit you met in this module's daemon.json lesson. `RestartSec=2` is the pause
  between tries, so the three tries take about four seconds, not three minutes.

**What it refuses to limit:**

- `LimitNPROC=infinity` and `LimitCORE=infinity` lift the process and core-dump ulimits, with the
  reason in moby's own comment: non-zero `Limit*`s cost kernel accounting overhead, and the right
  place to cap a *container* is its cgroup, not the daemon's inherited rlimits.
- `TasksMax=infinity` lifts the cgroup `pids.max` on the service's own slice. Without it, every
  thread in every container counts against one systemd default, and a busy host stops being able
  to start processes at all. The comment dates it: systemd 226 and later.
- `OOMScoreAdjust=-500` makes the kernel's OOM killer prefer almost anything else to dockerd.
  Under memory pressure you want the container that asked for too much to die, not the daemon that
  would have reported its death.

**Who owns the cgroups:**

- `Delegate=yes` hands dockerd its own cgroup subtree to manage, and moby's comment says exactly
  why: "set delegate yes so that systemd does not reset the cgroups of docker containers".
  Without it, systemd considers every cgroup under the service its property and rewrites it on a
  `daemon-reload`, erasing the limits `--memory` and `--cpus` just set.
- `KillMode=process` stops only dockerd itself when the service stops, never the containers'
  processes; what happens to them is dockerd's decision.

**Ordering:** the three dependency directives are often read as one thing, and are not.
`After=` is ordering only - it says *when*, never *whether*. `Wants=containerd.service` pulls
containerd in but tolerates its failure. `Requires=docker.socket` is the hard one: if the socket
unit fails, docker.service does not start, which is the point, since `-H fd://` has nothing to
listen on without it.

The paragraph commented out above `ExecStart` is a fossil, and reading it as current advice is a
mistake. It says systemd "does not support the cgroup feature set required for containers", which
was true of cgroup **v1**, when the comment was written. On a cgroup v2 host Docker does use the
systemd driver - *Rootless mode* in [[engine-hardening]] shows `docker info` reporting
`Cgroup Driver: systemd` there. The
comment survives because nobody deletes a line in a unit file that still parses. Two things to take
from it: the cgroup driver is a daemon.json decision (`exec-opts`), never a unit one, and a comment
in a packaged file carries no promise of being true today.

```sh
sudo systemctl status docker          # running? since when? the last log lines
sudo systemctl enable --now docker    # start now and at every boot
sudo systemctl restart docker
sudo systemctl reload docker
sudo systemctl cat docker             # the unit and every override
```

## Socket activation

The socket unit is four lines of configuration, and they are where the socket's permissions come
from:

```ini
[Unit]
Description=Docker Socket for the API

[Socket]
# If /var/run is not implemented as a symlink to /run, you may need to
# specify ListenStream=/var/run/docker.sock instead.
ListenStream=/run/docker.sock
SocketMode=0660
SocketUser=root
SocketGroup=docker

[Install]
WantedBy=sockets.target
```

`SocketMode=0660` with `SocketUser=root` and `SocketGroup=docker` is the whole of "add yourself to
the `docker` group to use Docker" - the group is not special to dockerd, it is the group systemd
chowns this socket to. Changing `SocketGroup` here, not in daemon.json, is how you hand the API to
a different group. The commented note matters on older distributions where `/var/run` is a real
directory rather than a symlink to `/run`.

systemd owns the socket, and starts `docker.service` when the first client connects. So stopping
the service alone does not keep Docker down:

```console
$ sudo systemctl stop docker
Warning: Stopping docker.service, but it can still be activated by:
  docker.socket
$ docker ps
CONTAINER ID   IMAGE     COMMAND   CREATED   STATUS    PORTS     NAMES
```

That `docker ps` started the daemon again. For maintenance that needs Docker stopped, such as moving the data root, stop both: `sudo systemctl stop docker.socket docker.service`. To keep it down across a reboot, or against anything that
might start it, `sudo systemctl mask docker.socket docker.service` points both units at
`/dev/null` so even an explicit `start` refuses; `unmask` puts them back. `disable` is the weaker
form: it only removes the boot-time symlink, and a socket connection still activates the service.

```quiz
id: stays-down
question: "You ran `systemctl stop docker` to copy /var/lib/docker, and a monitoring agent that calls the Docker API runs every minute. What happens?"
options:
  - text: "The agent's next call starts dockerd again through docker.socket, possibly in the middle of your copy"
    correct: true
  - text: "The agent's calls fail until you start Docker"
    why: "docker.socket still listens, and a connection to it starts docker.service."
  - text: "Nothing, because stop also disables the service"
    why: "stop and disable are separate, and neither touches docker.socket."
explain: "Stop docker.socket as well when Docker must stay down."
```

## Overriding the unit

Never edit `/usr/lib/systemd/system/docker.service`: the next package upgrade replaces it. Put changes in a **drop-in**:

```sh
sudo systemctl edit docker.service
```

That opens an editor on `/etc/systemd/system/docker.service.d/override.conf`, whose settings are applied on top of the unit, and reloads systemd when you save. Some uses:

```ini
[Service]
# the daemon's proxy, as environment variables
Environment="HTTP_PROXY=http://proxy.lab:3128"
Environment="NO_PROXY=localhost,127.0.0.1,mirror"
# containers with long stop timeouts need longer than systemd's default 90 s
TimeoutStopSec=180
```

To change the command line, clear `ExecStart` first with an empty assignment, since the lines add up and a service like this may have only one, then give the new one:

```ini
[Service]
ExecStart=
ExecStart=/usr/bin/dockerd -H fd:// -H tcp://127.0.0.1:2375 --containerd=/run/containerd/containerd.sock
```

After editing a drop-in by hand instead of through `systemctl edit`, run `sudo systemctl daemon-reload`, then restart Docker. To set `hosts` in daemon.json instead, the drop-in must remove `-H fd://` from `ExecStart`, or the two conflict and the daemon does not start.

```command
id: edit-unit
question: "Create or edit the drop-in override for Docker's systemd service."
accept:
  - sudo systemctl edit docker.service
  - sudo systemctl edit docker
  - systemctl edit docker.service
  - systemctl edit docker
pattern: '^(sudo )?systemctl edit docker(\.service)?$'
placeholder: sudo systemctl …
```

```quiz
id: execstart
question: "A drop-in has only `ExecStart=/usr/bin/dockerd -H fd:// -H tcp://127.0.0.1:2375`. docker.service no longer starts, and systemd says it has more than one ExecStart. What is missing?"
options:
  - text: "An empty `ExecStart=` line before it, to clear the unit's own"
    correct: true
  - text: "`systemctl daemon-reload`"
    why: "systemd did read the drop-in; that is why it sees two ExecStart lines."
  - text: "The same line in daemon.json"
    why: "Repeating options in daemon.json would add a conflict, not fix one."
explain: "ExecStart lines from the unit and its drop-ins add up, and only a oneshot service may have several. An empty assignment resets the list."
```

## Upgrades

Docker Engine's versions are major, minor and patch, such as 29.8.1. Patch releases fix bugs; minor and major releases add features and can deprecate or remove old ones, so read their release notes first.

```diagram engine-upgrade-path
Pin the version, test it, then roll it out host by host; the package restarts the daemon when it installs.
```

**Choose the version** instead of taking whatever is newest:

```sh
apt-cache madison docker-ce | head -3
VERSION=5:29.8.1-1~ubuntu.24.04~noble
sudo apt install docker-ce=$VERSION docker-ce-cli=$VERSION containerd.io docker-buildx-plugin docker-compose-plugin
sudo apt-mark hold docker-ce docker-ce-cli containerd.io
```

`apt-mark hold` stops `apt upgrade` and unattended upgrades from moving Docker, and with it restarting the daemon, whenever the system updates. `apt-mark unhold` releases it for your planned upgrade. On Fedora and RHEL, `dnf list docker-ce --showduplicates` lists versions and the versionlock plugin holds one.

**Installing restarts the daemon.** The package stops and starts `docker.service`, so containers stop unless live restore is on, and live restore only covers patch releases. For a minor or major upgrade:

- on a single host, pick a maintenance window; containers with restart policies come back afterwards;
- in a swarm, drain one node at a time, upgrade it and make it active again, as [[swarm-operations]] shows;
- afterwards, check `docker version` on client and server and read `docker info` for warnings.

Going back a patch release is usually safe. Going back a minor or major one is not supported, because the newer version may have migrated its data. Try an upgrade on a test host first.

**Removing Docker** does not remove its data: `apt purge` the packages, then delete `/var/lib/docker` and `/var/lib/containerd` yourself if you mean to.

```quiz
id: hold
question: "Your servers install security updates automatically every night, and Docker Engine comes from Docker's apt repository. Why hold its packages?"
options:
  - text: "So a nightly update cannot upgrade Docker and restart the daemon, stopping containers, at a time nobody chose"
    correct: true
  - text: "So that Docker's security fixes are never installed"
    why: "You still install them, in your own window, after unholding."
  - text: "Because Docker's repository breaks unattended upgrades"
    why: "It works with them; that is exactly why a restart can arrive unplanned."
explain: "An upgrade is a daemon restart. Hold the packages and upgrade on purpose."
```

```checklist
id: upgrade-plan
title: Plan an Engine upgrade
intro: "For the next Docker upgrade on a server you look after, or on a VM of your own."
items:
  - id: notes
    text: Read the release notes between your version and the target, including deprecations.
  - id: pinned
    text: "Know the exact package version you will install, and hold the packages in between."
  - id: restart
    text: "Know whether the upgrade stops containers: live restore on, and a patch release, or not."
  - id: test
    text: Upgrade a test host first and run your workloads on it.
  - id: rollout
    text: "Upgrade production hosts one at a time, draining swarm nodes first."
  - id: verify
    text: "Afterwards check `docker version`, `docker info` warnings and that every container you expect is running."
```

```mistakes Common mistakes
- **Editing the packaged unit file.** The next upgrade overwrites it; use `systemctl edit docker.service`.
- **A new `ExecStart=` without clearing the old one.** Put an empty `ExecStart=` first.
- **`systemctl stop docker` for maintenance.** docker.socket starts it again on the next API call; stop both.
- **Unheld packages on servers with automatic updates.** Docker upgrades, and restarts, when the update runs.
- **Expecting a downgrade to undo a minor upgrade.** Data may have been migrated; test upgrades on a copy.
```
