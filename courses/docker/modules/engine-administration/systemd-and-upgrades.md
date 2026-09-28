---
id: systemd-and-upgrades
title: systemd and upgrades
summary: "On a Linux server, systemd starts Docker, restarts it when it dies, and hands it its socket. Learn the units an installation brings, how to change them without editing files a package upgrade overwrites, and how to upgrade Docker Engine on purpose instead of by surprise."
minutes: 12
sandbox: none
objectives:
  - Manage dockerd with systemctl, and explain what socket activation changes
  - Override the service with a drop-in instead of editing the packaged unit
  - Pin, hold and upgrade Docker Engine's packages, and plan the restart an upgrade causes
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

The heart of `docker.service`:

```ini
[Unit]
After=network-online.target docker.socket firewalld.service containerd.service
Wants=network-online.target containerd.service
Requires=docker.socket
StartLimitBurst=3
StartLimitIntervalSec=60

[Service]
Type=notify
ExecStart=/usr/bin/dockerd -H fd:// --containerd=/run/containerd/containerd.sock
ExecReload=/bin/kill -s HUP $MAINPID
Restart=always
RestartSec=2
KillMode=process
Delegate=yes
```

- `-H fd://` means: take the listening socket systemd passes in, from `docker.socket`.
- `ExecReload` is why `systemctl reload docker` sends SIGHUP.
- `Restart=always` restarts a crashed dockerd, but three failures within 60 seconds stop the retries: the start limit you met in this module's daemon.json lesson.
- `KillMode=process` stops only dockerd itself when the service stops, never the containers' processes; what happens to them is dockerd's decision.

```sh
sudo systemctl status docker          # running? since when? the last log lines
sudo systemctl enable --now docker    # start now and at every boot
sudo systemctl restart docker
sudo systemctl reload docker
sudo systemctl cat docker             # the unit and every override
```

## Socket activation

systemd owns the socket, and starts `docker.service` when the first client connects. So stopping the service alone does not keep Docker down:

```console
$ sudo systemctl stop docker
Warning: Stopping docker.service, but it can still be activated by:
  docker.socket
$ docker ps
CONTAINER ID   IMAGE     COMMAND   CREATED   STATUS    PORTS     NAMES
```

That `docker ps` started the daemon again. For maintenance that needs Docker stopped, such as moving the data root, stop both: `sudo systemctl stop docker.socket docker.service`.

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
