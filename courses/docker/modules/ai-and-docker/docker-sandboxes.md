---
id: docker-sandboxes
title: Docker Sandboxes
summary: "Docker Sandboxes run a coding agent in a microVM with its own kernel, its own Docker Engine and a network that goes out only through a policy proxy on your machine. Install the sbx CLI and read what its release holds, sign in, start its daemon and read its health, its logs and diagnose, choose a network policy, run each of the eleven agents, pick a direct, mountless or cloned workspace, manage the lifecycle, variables, files, ports, resources and templates, and learn what crosses the VM's boundary and how to recover when something breaks."
minutes: 40
sandbox: none
objectives:
  - Explain what a sandbox is, how it differs from a container with the Docker socket, and what crosses its boundary in each direction
  - Install sbx on each platform, read what the Linux release contains, sign in, and run and read sbx diagnose
  - Start and check the sandboxd daemon, find its socket, logs and state, and read its health endpoint
  - Run, name, stop, remove and prune sandboxes for each agent, and choose between direct, mountless and clone workspaces
  - Set variables, run commands, copy files, publish ports, size a sandbox, save templates, and recover with daemon restart and reset
sources:
  - title: Docker Sandboxes
    url: https://docs.docker.com/ai/sandboxes/
  - title: Install
    url: https://docs.docker.com/ai/sandboxes/install/
  - title: Get started
    url: https://docs.docker.com/ai/sandboxes/get-started/
  - title: Usage
    url: https://docs.docker.com/ai/sandboxes/usage/
  - title: Agents
    url: https://docs.docker.com/ai/sandboxes/agents/
  - title: Architecture
    url: https://docs.docker.com/ai/sandboxes/architecture/
  - title: Security
    url: https://docs.docker.com/ai/sandboxes/security/
  - title: Troubleshooting
    url: https://docs.docker.com/ai/sandboxes/troubleshooting/
  - title: FAQ
    url: https://docs.docker.com/ai/sandboxes/faq/
  - title: Release notes
    url: https://docs.docker.com/ai/sandboxes/release-notes/
resources:
  - title: "docker/sbx-releases"
    url: https://github.com/docker/sbx-releases
    kind: tool
    note: "The releases, the manual install steps for each archive and package, and the issue tracker."
  - title: "sbx CLI reference"
    url: https://docs.docker.com/reference/cli/sbx/
    kind: reference
    note: "Every sbx command and flag, generated from the CLI."
  - title: "Isolation layers"
    url: https://docs.docker.com/ai/sandboxes/security/isolation/
    kind: docs
    note: "The five layers in full, with the clone-mode diagram and the list of files that run code on your host."
  - title: "Default security posture"
    url: https://docs.docker.com/ai/sandboxes/security/defaults/
    kind: docs
    note: "What a sandbox created with no flags permits and blocks."
  - title: "Git workflows"
    url: https://docs.docker.com/ai/sandboxes/workflows/git/
    kind: guide
    note: "Branches, fetching an agent's work from a clone-mode sandbox, and several agents on one repository."
---

## What a sandbox is

The last lesson ran an agent in your shell, with your files, your network and your Docker socket. When the agent runs tools on its own, anything it does, you did. Docker Sandboxes move the agent somewhere it can do anything and still reach little:

> Docker Sandboxes run AI coding agents in isolated microVM sandboxes. Each sandbox gets its own Docker daemon, filesystem, and network — the agent can build containers, install packages, and modify files without accessing host resources beyond those you share. (from the docs)

A **microVM** is a small virtual machine that starts in seconds. It has its **own Linux kernel**, which is the difference from a container: a container is a group of processes on your kernel, and a kernel bug or a mounted Docker socket reaches your machine. Inside the VM the agent is a normal user with `sudo`, and it has its own Docker Engine, so `docker build` and `docker compose up` work without touching yours.

Everything goes through one CLI, **`sbx`**. It runs sandboxes on your machine, **local sandboxes**, or on Docker's infrastructure, **cloud sandboxes** (a later lesson). The docs on cost: "The `sbx` CLI and local sandbox compute are free to use, including for commercial work. Cloud compute uses a pay-as-you-go subscription. Model-provider charges are separate" (from the docs). Organization-wide policies and audit logs are a separate paid subscription, covered in the governance lesson.

```diagram docker-sandbox
```

### Why a VM and not a container

The docs compare four ways to give an agent Docker:

| Approach | Isolation | Docker access | Use case |
|---|---|---|---|
| Sandboxes (microVMs) | Full (hypervisor) | Isolated daemon | Autonomous agents |
| Container with socket mount | Partial (namespaces) | Shared host daemon | Trusted tools |
| Docker-in-Docker | Partial (privileged) | Nested daemon | CI/CD pipelines |
| Host execution | None | Host daemon | Manual development |

(from the docs). A container with `-v /var/run/docker.sock:/var/run/docker.sock` can start a privileged container that mounts `/` of the host, so the socket is the host. Docker-in-Docker needs `--privileged`, which gives the container nearly every capability and device of the host. "Sandboxes trade higher resource overhead (a VM plus its own daemon) for complete isolation" (from the docs).

### What crosses the boundary

The VM is the trust boundary. The docs list what goes in (from the docs, shortened):

- **The workspace**: the directory you pass, or the current one with `sbx run`. A direct mount is read-write; with `--clone` it is read-only and the agent works on a copy; a mountless sandbox has none.
- **Credentials**, but not their values: a proxy on your host adds the authentication headers to outbound requests.
- **Network access**: outbound TCP to destinations the policy allows, through the host.
- **Shared agent skills**: a store on the host, mounted read-only by default.
- **MCP gateway traffic**: agents talk to one gateway that runs on the host side.

And what comes back: changes to a directly mounted workspace, in real time; outbound connections through the proxy; and, for a sandbox with `readwrite` skills, changes to the shared skills store. Nothing else: "Outside the workspace and shared skills store, the agent cannot access your host filesystem. It also cannot access your host Docker daemon, your host network directly, or any destination not allowed by network policy. Sandboxes cannot communicate directly over the network" (from the docs). Outbound UDP is off unless an experimental feature is turned on, and ICMP is blocked, so `ping` fails in every sandbox.

## Installing sbx

The CLI does not need Docker Desktop or Docker Engine. What it needs depends on where sandboxes run: "Hypervisor and KVM setup is required only to run local sandboxes" (from the docs).

| Platform | Requirements | Install |
|---|---|---|
| macOS | Sonoma 14 or later, Apple silicon | `brew trust docker/tap` then `brew install docker/tap/sbx` |
| Windows | Windows 11, 64-bit Intel or AMD, and Windows Hypervisor Platform for local sandboxes | `winget install -h Docker.sbx` for your user, or `DockerSandboxesMachine.msi` for all users |
| Ubuntu | 24.04 or later, 64-bit Intel, AMD or Arm, KVM turned on, your user in the `kvm` group | `curl -fsSL https://get.docker.com \| sudo SBX=1 sh`, or the `docker-sbx` package alone |

On each platform, in detail (from the docs):

- **macOS.** `brew trust docker/tap` marks Docker's tap as trusted before installing from it.
- **Windows, per user.** WinGet installs `DockerSandboxes.msi` in `%LOCALAPPDATA%\DockerSandboxes` and adds its `bin` folder to your user `PATH`, without administrator rights. Local sandboxes need Windows Hypervisor Platform, turned on from an elevated PowerShell with `Enable-WindowsOptionalFeature -Online -FeatureName HypervisorPlatform -All`.
- **Windows, all users.** From an elevated prompt, `msiexec.exe /i DockerSandboxesMachine.msi /quiet` installs in `%ProgramFiles%\DockerSandboxes` and adds `bin` to the system `PATH`. "A machine-wide upgrade might require restarting Windows if an `sbx` daemon in another user's session is using the installed files."
- **Ubuntu.** The convenience script with `SBX=1` installs Docker Engine and `docker-sbx` together. Without the Engine: `curl -fsSL https://get.docker.com | sudo REPO_ONLY=1 sh` only adds Docker's apt repository, then `sudo apt install docker-sbx`. The docs warn that Docker does not test or support derivatives such as Linux Mint and Pop!_OS, where the script can set up the wrong repository.
- **KVM on Linux.** `lsmod | grep kvm` should show `kvm_intel`, `kvm_amd`, `kvm_arm64` or `kvm`; if it is empty, `kvm-ok` explains why. `sudo usermod -aG kvm $USER` adds you to the group, which takes effect at your next login or in a shell started with `newgrp kvm`. Inside a VM or a virtual desktop, local sandboxes need nested virtualization; cloud sandboxes do not.

### What the Linux release holds

The Switchyard node is a container, and it has no `/dev/kvm`:

```console
$ ls -l /dev/kvm
ls: cannot access '/dev/kvm': No such file or directory
```

So it cannot start a local sandbox. It can still download the release, check it and run every `sbx` command that does not start a VM, which is how this lesson captured its output. The release archive for Linux on Arm, checked against the SHA-256 on the release page:

```console
$ curl -fsSL -o sbx.tgz https://github.com/docker/sbx-releases/releases/download/v0.46.0/DockerSandboxes-linux-arm64.tar.gz
$ echo "b20da2e5e2ba7a67151a19821960c657c08d8fa8dcfdf5e9751f284d6e55ffa8  sbx.tgz" | sha256sum -c
sbx.tgz: OK
$ tar -tzvf sbx.tgz
drwxr-xr-x root/root         0 2026-09-28 15:59 docker-sbx/
-rwxr-xr-x root/root      3136 2026-09-28 15:59 docker-sbx/install.sh
-rwxr-xr-x root/root  13225920 2026-09-28 15:59 docker-sbx/containerd-shim-nerdbox-v1
-rwxr-xr-x root/root  11107512 2026-09-28 15:59 docker-sbx/libsailor.so
-rwxr-xr-x root/root   1048720 2026-09-28 15:59 docker-sbx/mkfs.erofs
-rw-r--r-- root/root       601 2026-09-28 15:59 docker-sbx/apparmor-profile
-rw-r--r-- root/root  19171840 2026-09-28 15:59 docker-sbx/nerdbox-kernel-arm64_4k
-rw-r--r-- root/root       405 2026-09-28 15:59 docker-sbx/LICENSE
-rw-r--r-- root/root  12966046 2026-09-28 15:59 docker-sbx/THIRD-PARTY-NOTICES
-rw-r--r-- root/root  12001280 2026-09-28 15:59 docker-sbx/nerdbox-rootfs-arm64.erofs
-rwxr-xr-x root/root 140797048 2026-09-28 15:59 docker-sbx/sbx
```

Each file, from its name and from `install.sh`:

- **`sbx`**, 134 MiB: the CLI, and the daemon too, as the next sections show.
- **`containerd-shim-nerdbox-v1`**: a containerd shim, the process containerd starts per container (the internals module met `containerd-shim-runc-v2`). This one runs the container in a microVM instead of with runc.
- **`nerdbox-kernel-arm64_4k`**: the guest kernel, for 4 KiB memory pages.
- **`nerdbox-rootfs-arm64.erofs`**: by its name, a root filesystem for the VM, in EROFS (Enhanced Read-Only File System) format.
- **`mkfs.erofs`**: the tool that makes EROFS images. The guest kernel must be able to read what it makes, which `sbx diagnose` checks.
- **`libsailor.so`**: a shared library, which `install.sh` puts in `libexec/lib`.
- **`apparmor-profile`**, **`install.sh`**, the license and the third-party notices.

`install.sh` puts them in place:

```console
$ cat install.sh
…
# Usage:
#   ./install.sh                     # installs to ~/.docker/sbx
#   PREFIX=/usr/local ./install.sh   # installs to /usr/local
#
# Prerequisites:
#   - e2fsprogs must be installed on the host (provides mkfs.ext4)
#
# Layout:
#   <prefix>/bin/sbx
#   <prefix>/libexec/containerd-shim-nerdbox-v1
#   <prefix>/libexec/containerd-shim-nerdbox-gpu-v1  (amd64 only; non-suid — run "sudo <shim> install" once to enable GPU passthrough)
#   <prefix>/libexec/mkfs.erofs
#   <prefix>/libexec/nerdbox-kernel-*
#   <prefix>/libexec/nerdbox-rootfs-*.erofs
#   <prefix>/libexec/lib/libsailor.so
…
if ! command -v mkfs.ext4 >/dev/null 2>&1; then
  echo >&2 "warning: mkfs.ext4 not found — install e2fsprogs (e.g. apt install e2fsprogs / dnf install e2fsprogs)"
  exit 2
fi
…
```

(The license header, the `install` commands and the `PATH` hint cut.) Without `PREFIX`, everything goes under `~/.docker/sbx`, and the script ends by telling you to add `~/.docker/sbx/bin` to your `PATH`. It stops with exit code 2 if `mkfs.ext4` is missing; the prerequisites line says the host needs e2fsprogs, the package that provides it. The GPU shim exists only in the amd64 archive.

The AppArmor profile explains itself:

```console
$ cat apparmor-profile
# AppArmor profile for the containerd-shim-nerdbox-v1 binary.
#
# On kernels with kernel.apparmor_restrict_unprivileged_userns=1 (default on
# Ubuntu 23.10+), unconfined processes cannot create user namespaces.  The
# nerdbox shim needs user namespaces to set up microVMs, so this profile
# explicitly allows it.
#
# Under ABI 3.0, the presence of a loaded profile is sufficient to permit
# user namespace creation for the associated binary.

abi <abi/3.0>,

include <tunables/global>

/usr/libexec/containerd-shim-nerdbox-v1 flags=(unconfined) {
  include if exists <local/docker-sbx-nerdbox-shim>
}
```

Ubuntu 23.10 and later stop unprivileged programs from creating user namespaces unless an AppArmor profile allows them, and the shim needs them. `install.sh` loads the profile into `/etc/apparmor.d/docker-sbx-nerdbox-shim` when AppArmor is active. The profile names `/usr/libexec/containerd-shim-nerdbox-v1`, and the script copies it unchanged, so it matches only a shim installed at that path.

The CLI is a single Linux executable. Run in a plain `debian:trixie-slim` container:

```console
$ sbx version
sbx version: v0.46.0 991967dc90ce0d9a440cd1df1bdf3e395c5a2693
$ sbx version --json
{
  "client": {
    "version": "v0.46.0",
    "revision": "991967dc90ce0d9a440cd1df1bdf3e395c5a2693",
    "build_tags": "cloud"
  },
  "server": {
    "state": "unavailable",
    "error": "daemon not running"
  }
}
```

The JSON form also asks the daemon for its version, which was not running yet. In that bare container, commands that go to the internet failed with `tls: failed to verify certificate: x509: certificate signed by unknown authority`, because `debian:trixie-slim` has no CA bundle. `sbx` uses the system's trusted certificates, so the rest of this lesson ran it in an image with `ca-certificates` added:

```dockerfile
FROM debian:trixie-slim
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates && rm -rf /var/lib/apt/lists/*
COPY docker-sbx/ /opt/sbx/
ENV PATH=/opt/sbx:$PATH
```

In a container with no `/etc/machine-id`, every command also printed `WARN: analytics: failed to get machine ID`; the outputs below leave it out.

## Signing in

```console
$ sbx login --help
Sign in to Docker

Usage:
  sbx login [flags]

Flags:
  -h, --help              help for login
      --password-stdin    Read password or access token from stdin
      --username string   Docker username for non-interactive login
…
```

(The global flags cut, here and in the rest of the help output below.) `sbx login` opens a browser for Docker's OAuth sign-in. `--username` with `--password-stdin` signs in without a browser, for CI, with a personal access token read from standard input. `sbx logout` does more than its name: "Stop running local sandboxes and sign out of Docker" (from the help), and `-y` skips its question.

Why a sign-in at all (from the docs, shortened): it ties each sandbox to a real person, which governance and audit logs need; it enables team features; and it authenticates the pulls and services sandboxes use. "Your Docker account email is only used for authentication, not marketing" (from the docs).

Most commands go to the daemon, and the daemon refuses them without a session. On the node, with no sign-in:

```console
$ sbx ls
error: list sandboxes: list local runtimes: list runtimes: request failed: 401 Unauthorized: user is not authenticated to Docker: no default account profile set: secret not found no valid user session found, please sign in to Docker to proceed
  try: sbx login
```

Exit code 1. The error chain reads from the outside in: `ls` asked the daemon, the daemon answered 401, because it found no account profile in its secret store. `sbx policy ls`, `policy allow`, `policy check`, `policy log`, `mcp ls`, `template ls`, `stop`, `rm`, `prune` and `daemon inspect` gave the same 401. Without a sign-in these worked: `version`, `--help` for every command, `daemon status` and `daemon start`, `diagnose`, `settings`, `secret ls` and `policy init`; the `kit` commands ran too, as the kits lesson shows.

If a firewall stands between you and the internet, the docs list the domains `sbx` needs for local sandboxes:

| Domain | For |
|---|---|
| `login.docker.com` | authentication |
| `hub.docker.com` | Docker Hub |
| `api.docker.com` | the Docker API |
| `marlin-2.docker.com`, `marlin-api.docker.com` | telemetry |
| `registry-1.docker.io` | pulls and pushes |
| `auth.docker.io` | registry authentication |
| `dhi.io` | Docker Hardened Images |
| `sbx-diagnostics.s3.us-east-1.amazonaws.com` | diagnostics uploads |

Cloud sandboxes also need `api.sandboxes-cloud.docker.com`. About telemetry: the CLI sends which command ran, whether it succeeded, how long it took and, when you are signed in, your Docker username; "CLI usage telemetry does not include your prompts or code" (from the docs). `export SBX_NO_TELEMETRY=1` turns it off.

## The commands

```console
$ sbx --help
Docker Sandboxes creates isolated sandbox environments for AI agents, powered by Docker.

Run without a command to launch interactive mode, or pass a command for CLI usage.

Usage:
  sbx COMMAND

Sandbox Commands:
  attach      Attach to a cloud sandbox, starting it first if it is stopped
  cp          Copy files or directories between a sandbox and the host
  create      Create a sandbox for an agent
  exec        Execute a command inside a sandbox
  ls          List sandboxes
  move        Move a sandbox between local and cloud
  ports       Manage sandbox port publishing
  prune       Remove all stopped sandboxes
  rm          Remove one or more sandboxes
  run         Run an agent in a sandbox
  stop        Stop one or more sandboxes without removing them
  ttl         Inspect or extend a cloud sandbox's TTL

Management Commands:
  daemon      Manage sandboxd daemon
  diagnose    Diagnose common issues with your sbx installation
  mcp         Manage MCP servers
  policy      Manage sandbox policies
  reset       Reset all sandboxes and clean up state
  secret      Manage stored secrets
  settings    Manage Docker Sandboxes settings
  template    Manage sandbox templates
  tui         Open the interactive TUI dashboard
  volume      Manage persistent volumes (cloud-only)

Experimental Commands:
  env         (Experimental) Manage sandboxes declaratively from an sbxenv.yaml file
  kit         (Experimental) Manage kit artifacts
  setup       (Experimental) Detect host configuration and prepare Docker Sandboxes
  skills      (Experimental) Manage skills available in sandboxes

Other Commands:
  completion  Generate the autocompletion script for the specified shell
  help        Help about any command
  login       Sign in to Docker
  logout      Stop running local sandboxes and sign out of Docker
  version     Show Docker Sandboxes version information

Flags:
      --cloud   Dispatch to Docker Cloud Sandboxes API instead of local sandboxd (supported by a growing set of verbs — run 'sbx --cloud --help' for the current list)
  -D, --debug   Enable debug logging
  -h, --help    help for sbx
…
```

Two global flags apply to every command: `-D` for debug logging and `--cloud`, which sends the command to the cloud API instead of the local daemon. `sbx --cloud --help` lists the same commands minus `daemon`, `prune`, `settings` and `skills`, which exist only locally. `attach`, `ttl` and `volume` appear in both lists but work only with `--cloud`. This lesson covers the local commands; `env`, `settings` and `secret` are in the next lesson, `mcp` and `skills` in the workflows lesson after it, `kit` in the kits lesson, and `policy` beyond `init` in the governance lesson. `sbx completion bash`, `zsh`, `fish` or `powershell` prints a completion script.

## The daemon

The CLI is a client. The work is done by **sandboxd**, a daemon that the same `sbx` binary runs:

```console
$ sbx daemon --help
Manage sandboxd daemon

Usage:
  sbx daemon COMMAND

Available Commands:
  log-level   Inspect or change sandboxd's per-category log levels
  restart     Restart the sandboxd daemon
  start       Start the sandboxd daemon
  status      Check sandboxd daemon status
  stop        Stop the sandboxd daemon
…
$ sbx daemon start --help
Start the sandboxd daemon

Usage:
  sbx daemon start [flags]

Flags:
  -d, --detach          Run daemon in background
  -h, --help            help for start
      --policy string   Initialize the global network policy: "allow-all", "balanced", or "deny-all"
…
```

You seldom start it yourself: commands that need it start it, and print `Starting sandboxd daemon...` the first time. On the node:

```console
$ sbx daemon status
Status: stopped
Socket: /home/learner/.local/state/sandboxes/sandboxes/sandboxd/sandboxd.sock (not connected)
$ sbx daemon start
Starting daemon at /home/learner/.local/state/sandboxes/sandboxes/sandboxd/sandboxd.sock (Ctrl+C to stop)...
```

Without `-d`, `daemon start` stays in the foreground until Ctrl+C. From another shell:

```console
$ sbx daemon status
Status: running
Socket: /home/learner/.local/state/sandboxes/sandboxes/sandboxd/sandboxd.sock
Logs: /home/learner/.local/state/sandboxes/sandboxes/sandboxd/daemon.log
```

The socket is a Unix socket with an HTTP API, like the Docker Engine's. Its health route answers without a sign-in:

```console
$ curl -s --unix-socket ~/.local/state/sandboxes/sandboxes/sandboxd/sandboxd.sock http://localhost/daemon/health | jq .
{
  "api_version": "0.37.0",
  "release": true,
  "revision": "991967dc90ce0d9a440cd1df1bdf3e395c5a2693",
  "status": "healthy",
  "version": "v0.46.0"
}
```

The daemon's API has its own version, `0.37.0`, apart from the release, `v0.46.0`. The docs' version-mismatch check compares the CLI with this daemon, which matters after an upgrade while an old daemon still runs. The log is one JSON object per request. One line from the 401 above, with the version and IDs cut:

```json
{"time":"2026-09-29T01:43:13.388305092Z","level":"INFO","msg":"http request","version":"v0.46.0 …","method":"GET","uri":"/policy/network/rules?type=all","route":"/policy/network/rules","status":401,"req_size":"0","res_size":166,"duration_ms":0,"user_agent":"sbx-cli/v0.46.0 (linux/arm64)","error":"code=401, message=user is not authenticated to Docker: …","error_category":"auth_required",…}
```

Every CLI command shows up in it as the HTTP calls it made: `sbx policy ls` was `GET /policy/network/rules?type=all`, and `sbx policy check` was `POST /policy/network/check`. The CLI also checks `GET /daemon/health` before most commands.

`sbx daemon inspect` "Dump[s] a read-only debug snapshot of the running daemon's internal state (sandboxes, OAuth wiring, injected and stored secrets, a Docker container/network scan, and a drift report) as pretty-printed JSON. Secret values are never included" (from the help). It needs a sign-in.

### Where the state lives

On Linux, `sbx` follows the XDG base directories. After a few commands on the node:

```console
$ find ~/.local/state/sandboxes ~/.config ~/.cache -maxdepth 4
/home/learner/.local/state/sandboxes/sandboxes/sandboxd/sandboxd.lock
/home/learner/.local/state/sandboxes/sandboxes/sandboxd/crashes
/home/learner/.local/state/sandboxes/sandboxes/sandboxd/sandboxd.sock
/home/learner/.local/state/sandboxes/sandboxes/sandboxd/daemon.log
/home/learner/.local/state/sandboxes/sandboxes/sandboxd/client.log
/home/learner/.local/state/sandboxes/sandboxes/sandboxd/mcp/gateways
/home/learner/.local/state/sandboxes/sandboxes/sandboxd/mcp/servers
/home/learner/.local/state/sandboxes/sandboxes/sandboxd/mcp/mcp.log
/home/learner/.local/state/sandboxes/sandboxes/sandboxd/docker.sock
/home/learner/.local/state/sandboxes/sandboxes/sandboxd/containerd/root
/home/learner/.local/state/sandboxes/sandboxes/sandboxd/containerd/containerd.sock.ttrpc
/home/learner/.local/state/sandboxes/sandboxes/sandboxd/containerd/state
/home/learner/.local/state/sandboxes/sandboxes/sandboxd/sandboxd.pid
/home/learner/.local/state/sandboxes/sandboxes/sandboxd/kit-registry
/home/learner/.local/state/sandboxes/sandboxes/sandboxd/runtimes
/home/learner/.local/state/sandboxes/sandboxes/auditkit/…
/home/learner/.config/com.docker.sandboxes/com.docker.sandboxes/sandboxes/.posixage.lock
/home/learner/.config/com.docker.sandboxes/com.docker.sandboxes-auth/sandboxes-auth/.posixage.lock
/home/learner/.config/sandboxes/sandboxes/locks/…
/home/learner/.config/sandboxes/sandboxes/settings.json.lock
…
/home/learner/.cache/sandboxes/sandboxes/policykit/governor.db
/home/learner/.cache/sandboxes/sandboxes/unleash-toggles-production.json
…
```

(The folder lines and a few lock and cooldown files cut.) Three places:

- **`~/.local/state/sandboxes`** holds the daemon: its socket, PID and lock, `daemon.log` and `client.log`, crash logs, the MCP gateway's state and log, an embedded **containerd** with its own `root` and `state` folders and a ttrpc socket, the local `kit-registry`, the sandbox `runtimes`, and the audit log in `auditkit`.
- **`~/.config`** holds settings and, on a host with no keyring such as this container, the secret store under `com.docker.sandboxes`; the FAQ says this file store sits in a `0700` directory, "protected by file permissions rather than a password" (from the docs).
- **`~/.cache/sandboxes`** holds the policy database, `governor.db`, and cached feature flags.

Sandboxes keep their own images, apart from your Engine's: "The Docker daemon used by Docker Sandboxes pulls templates from a registry directly; it doesn't share the image store of your local Docker daemon on the host" (from the docs). On macOS the state is under `~/Library/Application Support/com.docker.sandboxes/`, and on Windows under `%LOCALAPPDATA%\DockerSandboxes`.

## sbx diagnose

`sbx diagnose` checks the installation and prints a fix for each failure. On the node, before the daemon ran, in the bare container:

```console
$ sbx diagnose

sbx diagnose
─────────────────────────────────────────

  Installation
  ✓ CLI binary — found
      /opt/sbx/sbx
  ! Binary version — could not check for updates
      fetch latest release: Get "https://api.github.com/repos/docker/sbx-releases/releases/latest": tls: failed to verify certificate: x509: certificate signed by unknown authority
  ✗ Daemon — not reachable
      Get "http://localhost/daemon/health": dial unix /home/learner/.local/state/sandboxes/sandboxes/sandboxd/sandboxd.sock: connect: no such file or directory
      → Run: sbx daemon start
  ⊘ Daemon diagnostics (Daemon unavailable)

  Platform
  ✗ Virtualization — no hypervisor present
      /dev/kvm does not exist
      → No hypervisor is available to this machine. Either the platform's virtualization feature is not enabled, or the machine is itself a virtual machine or VDI desktop whose host does not expose virtualization extensions (nested virtualization).
  ✓ mkfs.erofs — found
      /opt/sbx/mkfs.erofs, default block size 4096 bytes, guest kernel page size 4096 bytes

  Storage
  ✓ Storage directories — all 1 paths present
  ✓ Directory permissions — all writable
  ✓ Disk space — 194.1GiB free
      194.1GiB free of 223.6GiB on the state directory's volume

  Connection
  ⊘ Version match (Daemon unavailable)
  ✓ Socket — not present (daemon not running)
  ✓ SSH client config — not configured
  ⊘ Authentication (Daemon unavailable)

─────────────────────────────────────────
  7 passed · 2 failed · 1 warnings · 3 skipped
```

It exited with code 1. Four symbols: `✓` passed, `!` warning, `✗` failed with a `→` fix, and `⊘` skipped because a check it depends on failed. Group by group:

- **Installation.** The binary was found. The update check needs GitHub, and failed here for the missing CA bundle, so it is only a warning. The daemon was not running; the fix is the command it prints.
- **Platform.** The one failure that matters on this node: no `/dev/kvm`. The explanation names both causes, virtualization turned off, or a VM whose host does not pass it through. `mkfs.erofs` must make blocks no larger than the guest kernel's memory page, and here both are 4096 bytes (0.43.0 added this check).
- **Storage.** The state folders exist, can be written, and have space.
- **Connection.** The CLI and daemon versions, the socket, the SSH client configuration that editor integrations use, and the sign-in.

`--json`, the same as `--output json`, is for scripts, and `--output github-issue` prints Markdown to paste into an issue. `--upload` sends a bundle of daemon logs, check results and basic system information to Docker support and prints a diagnostics ID to quote in the issue. With `sbx settings set diagnostics.autoUpload yes`, bundles go up on their own after some daemon errors; "Docker Sandboxes redacts recognized identity values and credential patterns, but collected logs can still contain user content" (from the docs).

## The network policy comes first

A sandbox cannot be created before you choose a global network policy:

```console
$ sbx create shell .
error: global network policy has not been initialized
  try: sbx policy init <allow-all|balanced|deny-all>
```

The first interactive `sbx run` asks instead (from the docs):

```plaintext
Initialize the global network policy for your sandboxes:
  Applies to all sandboxes, current and future — change it later with
  "sbx policy allow/deny/rm". Kits, including built-in agent kits, may
  also add per-sandbox rules.
     1. Open         — All network traffic allowed, no restrictions.
  ❯  2. Balanced     — Default deny, with common dev sites allowed.
     3. Locked Down  — All network traffic blocked unless you allow it.
  Use ↑/↓ or 1–3 to navigate, Enter to confirm, Esc to cancel.
```

The same three presets have other names on the command line:

```console
$ sbx policy init --help
Initialize the global network policy that applies to all sandboxes.

This sets the initial global network policy and must be run before adding
custom allow/deny rules or starting a sandbox for the first time. It is a
one-time setup: once initialized, use "sbx policy reset" to start over.

This is the initial global policy, not a per-sandbox default; you can change
it later. Per-sandbox rules, including those added by kits such as the
built-in agent kits, apply on top for individual sandboxes.

Available policies:
  allow-all   All outbound network traffic is allowed
  balanced    Typical development traffic is allowed, such as AI services and package registries
  deny-all    All outbound network traffic is blocked
…
$ sbx policy init balanced
Global network policy initialized to "balanced".
```

(The cloud part and the examples cut.) Open is `allow-all`, Balanced is `balanced` and Locked Down is `deny-all`. `policy init` worked without a sign-in; listing and changing rules did not. `sbx daemon start --policy balanced` does the same when the daemon starts, for a script that sets up a machine. Balanced means "Typical development traffic is allowed, such as AI services and package registries" (from the help); with Locked Down, "even your model provider API is blocked unless you explicitly allow it" (from the docs). The governance lesson reads the rules; for now:

```console
$ sbx policy ls
$ sbx policy allow network registry.npmjs.org
```

## The agents

`sbx run AGENT` starts one of these, each from its own template image:

| Agent | Name | Template | Starts as | Authentication |
|---|---|---|---|---|
| Claude Code | `claude` | `docker/sandbox-templates:claude-code` | `claude --dangerously-skip-permissions` | `sbx secret set anthropic`, or `/login` for a Claude subscription |
| Codex | `codex` | `docker/sandbox-templates:codex` | `codex --dangerously-bypass-approvals-and-sandbox` | `sbx secret set openai --oauth`, or an API key with `sbx secret set openai` |
| Copilot | `copilot` | `docker/sandbox-templates:copilot` | `copilot --yolo` | `sbx secret set github --command 'gh auth token'` |
| Cursor | `cursor` | `docker/sandbox-templates:cursor-agent-docker` | `cursor-agent --yolo` | `sbx secret set cursor`, or a sign-in when it starts |
| Devin | `devin` | `docker/sandbox-templates:devin-docker` | `devin --permission-mode dangerous --respect-workspace-trust=false` | a sign-in on first run, kept on the host after |
| Docker Agent | `docker-agent` | `docker/sandbox-templates:docker-agent` | `docker-agent run --yolo` | a secret for each provider it uses |
| Droid | `droid` | `docker/sandbox-templates:droid-docker` | `droid` | `sbx secret set droid`, or a sign-in on first run |
| Gemini | `gemini` | `docker/sandbox-templates:gemini` | `gemini --yolo` | `sbx secret set google`, or a Google sign-in |
| Kiro | `kiro` | `docker/sandbox-templates:kiro` | `kiro chat --trust-all-tools` | a device-flow sign-in in the browser |
| OpenCode | `opencode` | `docker/sandbox-templates:opencode` | `opencode` | a secret for each provider, or `sbx secret set-custom` for OpenCode Zen |
| Shell | `shell` | the shell base image | `bash -l` | none; install an agent yourself |

(from the agent pages). Most agents start in a mode that skips their approval prompts. The FAQ explains why: "The sandbox itself is the safety boundary" (from the docs). The prompts guard against destructive commands, network access and file changes, and the VM, the policy and the credential proxy now do that. You can turn prompts back on inside a session, with `/permissions` in Claude Code, or make them the default with a kit.

Arguments after `--` go to the agent, by one rule shared by all of them: "Arguments after `--` are added after the default flags when the first one is itself a flag (begins with `-`)" and a bare word replaces the defaults (from the docs). So:

| Command | Runs |
|---|---|
| `sbx run --name s -- -c` (a Claude sandbox) | `claude --dangerously-skip-permissions -c` |
| `sbx run claude -- agents` | `claude agents`, without the skip flag |
| `sbx run shell -- -c "echo hi"` | `bash -l -c "echo hi"` |
| `sbx run kiro -- login --use-device-flow` | `kiro login --use-device-flow` |
| `sbx run --name s -- run --yolo agent.yml` (Docker Agent) | `docker-agent run --yolo agent.yml` |

The second row is the trap: a prompt or subcommand first drops the defaults. The Codex page's fix is to lead with the flag: `sbx run --name s -- --dangerously-bypass-approvals-and-sandbox "fix the build"`. Droid and OpenCode start with no flags, so arguments are passed as they are.

Sandboxes do not read your user-level agent configuration: "Hooks, settings, and other files under directories such as `~/.claude` remain on the host. Project-level configuration in the working directory remains available inside the sandbox" (from the docs). Shared skills are the exception (the workflows lesson), and symlinks to host paths do not work, because the agent cannot follow them out of the sandbox.

`sbx create --help` shows that three of the eleven are not built in any more:

```console
$ sbx create --help
…
Available agents: claude, codex, copilot, cursor, devin, docker-agent, droid, gemini, kiro, opencode, shell
…
Available Commands:
  claude         Create a sandbox for claude
  codex          Create a sandbox for codex
  cursor         Create a sandbox for cursor
  devin          Create a sandbox for devin
  docker-agent   Create a sandbox for docker-agent
  gemini         Create a sandbox for gemini
  opencode       Create a sandbox for opencode
  shell          Create a sandbox for shell
…
```

Copilot, Droid and Kiro have no subcommand: they moved to public kits, and since 0.43.0 their names resolve to a pinned kit. In 0.42, `sbx run kiro` failed, and the docs' workaround was the full reference, `sbx run docker.io/sbx/kiro-kit:latest` (the same for `copilot-kit` and `droid-kit`).

## Workspaces

The **workspace** is the host directory the agent works on. There are three ways to give it one, fixed when the sandbox is created:

| Mode | How | What the agent gets |
|---|---|---|
| Direct | a path, or none with `sbx run` | your directory, read-write, at the same absolute path |
| Mountless | no path with `sbx create` | no host files; it works in the image's `WORKDIR`, `/home/agent/workspace` in Docker's templates |
| Clone | `--clone` and a Git repository | your repository read-only at `/run/sandbox/source`, and a private clone to edit |

**Direct** is the default for `sbx run`, which mounts the current directory when you give no path. The mount keeps the absolute path, "so error messages, configuration files, and build outputs all reference paths you can find on your host" (from the docs). It is a filesystem passthrough, not a sync: an edit on either side is there at once. Reads are cached on the host side by virtiofs caching, which speeds up `git status` in big repositories; "If you experience Git index corruption or unexpected file content", recreate the sandbox with `DOCKER_SANDBOXES_ENABLE_VIRTIOFS_CACHE=0` (from the docs). The docs advise against network drives, SMB or NFS shares and cloud-synced folders as workspaces, because every read and write then crosses the network.

**Mountless** sandboxes came in 0.42.0. The files in `/home/agent/workspace` persist across stops and are deleted with the sandbox, so name it and use `sbx cp`:

```console
$ sbx create --name scratch claude
$ sbx run --name scratch
```

**Clone** mode suits an agent you trust less, or several agents on one repository:

```console
$ sbx create --clone --name my-sandbox claude .
$ sbx run --name my-sandbox
```

The agent edits a clone with its own index, refs and working tree. The sandbox serves the clone over a Git daemon reachable on your host's localhost, and the CLI adds a remote named `sandbox-<name>` to your repository, so you review its work like anyone else's:

```console
$ git fetch sandbox-my-sandbox
$ git diff main..sandbox-my-sandbox/<branch>
```

Its rules (from the docs, shortened): it is fixed at creation, so switching means removing and recreating; it follows whatever your repository has checked out, and makes no branch; the workspace must be a Git repository; it is refused from a linked worktree, because the read-only mount cannot follow the worktree's `.git` file; and removing the sandbox deletes the clone, so fetch first. `sbx rm` also removes the `sandbox-<name>` remote. Clone mode "protects your host repository from modification, **not from inspection**" (from the docs): the whole directory is readable at `/run/sandbox/source`, including `.env` and other ignored files.

More directories go after the first one, which stays the **primary** workspace where the agent and `sbx exec` start. `:ro` makes one read-only, and "a read-only argument may name a single file, which holds that one path out of reach inside a workspace the sandbox can otherwise write" (from the help):

```console
$ sbx run claude ~/project-a ~/shared-libs:ro ~/docs:ro
```

## The lifecycle

```console
$ sbx run --help
Run an agent in a sandbox, creating the sandbox if it does not already exist.
…
Usage:
  sbx run [flags] [AGENT|SANDBOX_KIT] [PATH...] [-- AGENT_ARGS...]
…
```

`run` creates the sandbox if needed, then attaches your terminal to the agent. A sandbox is found again by its name, which defaults to `<agent>-<workdir>`, so running the same agent in the same directory reconnects instead of creating another. `--name` gives an explicit one; then `sbx run --name NAME` reattaches from any directory, and the agent can be left out because it is read from the sandbox. Two sandboxes on one directory need two names. Names, per the `create` help: "at least two characters, starting with a letter or number, containing only letters, numbers, hyphens and periods (periods are rejected with --cloud); 'default' is reserved". Since 0.43.0, names over 63 characters or ending in a hyphen or period are rejected.

`sbx create` makes the sandbox without attaching, and `sbx run -d` does both and prints the ID. "After `sbx create` finishes, the local sandbox stops automatically when no sessions keep it running" (from the docs); `sbx run --name` starts it again.

`sbx ls` lists them (from the docs):

```console
$ sbx ls
SANDBOX       AGENT    STATUS    PORTS   WORKSPACE
my-sandbox    claude   running           ~/my-project
```

`ls` is also `list`; `--json` adds `created_at`, a last-used time and, for local sandboxes, the CPU and memory limits; `-q` prints names only.

Stopping keeps everything:

```console
$ sbx stop --help
Stop one or more running sandboxes without removing them. …

Stopped sandboxes retain their state and can be restarted with "sbx run".
…
```

"While a sandbox exists, installed packages, Docker images, configuration changes, command history, and mountless workspace files all persist across stops and restarts" (from the docs). Removing deletes it all:

```console
$ sbx rm --help
Remove one or more sandboxes and all associated resources. …

For local sandboxes, stops them, removes their containers, cleans up any Git
worktrees, deletes sandbox state, and deletes secrets scoped to each removed
sandbox. This action cannot be undone. …

Removal requires confirmation; use --force to skip confirmation prompts
(for non-interactive scripts) and to delete a sandbox that is in use
(e.g. an open SSH connection). Use --all to remove every sandbox. …

Usage:
  sbx rm [SANDBOX...] [flags]

Aliases:
  rm, remove, delete

Flags:
      --all     Remove all sandboxes
  -f, --force   Skip confirmation prompts and delete even if in use (e.g. an open SSH connection)
…
```

(The cloud sentences cut.) Removing also deletes the secrets you scoped to that sandbox; global secrets stay. Since 0.45.0 every removal asks first, and saying no exits with a non-zero code, so scripts pass `--force`. Your workspace and the shared skills store are on the host and stay.

`sbx prune` removes stopped sandboxes only:

```console
$ sbx prune --help
Remove all stopped sandboxes and their associated resources.

Only stopped sandboxes are candidates — a running sandbox is never removed,
which makes this safe to run habitually. …

Use --filter until=TIMESTAMP to narrow the set to sandboxes that stopped before
TIMESTAMP. The value can be an RFC 3339 timestamp, Unix timestamp, or Go duration
relative to now (e.g. until=168h keeps anything stopped within the last week).
A sandbox whose stop time the daemon cannot report is left alone, since how long
it has been stopped cannot be established.

Use --dry-run to list what would be removed without removing anything, and
--json with it for machine-readable output.
…
Secrets scoped to each successfully pruned sandbox are also deleted.

Local-only: cloud sandboxes expire via their TTL.
…
```

`sbx prune --dry-run` first, then `sbx prune --filter until=168h`. The docs add that an older `since=<duration>` filter still works.

### Variables

`-e` and `--env-file` work as in `docker run` (0.39.0 and later):

```console
$ sbx run -e LOG_LEVEL=debug claude
$ export API_URL=https://api.example.com
$ sbx run -e API_URL claude
$ sbx create --name my-project --env-file .env.sandbox claude .
```

A bare name copies the value from your shell. `-e` wins over files, and a later file wins over an earlier one. When the command creates the sandbox, the variables are stored with it; when `sbx run` reattaches, they apply to that agent session only. For one command, `sbx exec -e`. To add a variable to an existing sandbox for good, append it to `/etc/sandbox-persistent.sh`, which Bash reads when it starts:

```console
$ sbx exec my-sandbox bash -c "echo 'export INTERNAL_API_URL=https://api.example.com' >> /etc/sandbox-persistent.sh"
```

The `bash -c` makes the `>>` run in the sandbox, not in your shell. A command given to `sbx exec` without a shell does not read the file, and a running agent keeps its old environment until it restarts. Variables are readable by every process in the sandbox, so API keys belong in `sbx secret`, which the proxy injects without the agent seeing the value.

### Commands, files and ports

```console
$ sbx exec --help
Execute a command in a sandbox. If the sandbox is stopped, it is started first. …

Flags match the behavior of "docker exec", except detached exec (-d/--detach)
is not supported. …
Flags:
  -d, --detach                 Detached mode (not supported)
      --detach-keys string     Override the key sequence for detaching a container
  -e, --env stringArray        Set environment variables
      --env-file stringArray   Read in a file of environment variables
  -i, --interactive            Keep STDIN open even if not attached
      --privileged             Give extended privileges to the command
  -t, --tty                    Allocate a pseudo-TTY
  -u, --user string            Username or UID (format: <name|uid>[:<group|gid>])
  -w, --workdir string         Working directory inside the container
…
```

`sbx exec -it my-sandbox bash` opens a shell in the primary workspace, `sbx exec -u root my-sandbox apt-get update` runs as root. Since 0.45.0, `-d` fails at once instead of running in the foreground.

`sbx cp` copies one way at a time, never between two sandboxes. The sandbox side is `SANDBOX:PATH`, and the path must be absolute: `.` is not resolved against the workspace.

```console
$ sbx cp ./config.json my-sandbox:/home/agent/workspace/
$ sbx cp my-sandbox:/home/agent/workspace/output.log ./
```

A directory is placed inside the destination when that is an existing directory, and becomes the destination when it does not exist; `-L` follows symbolic links in the source.

A sandbox's network is its own, so a server in it is not reachable from your browser until you publish a port:

```console
$ sbx ports --help
Manage sandbox port publishing.

List, publish, or unpublish sandbox ports. Publishing a local port starts a
stopped sandbox before creating the host binding. Without --publish or
--unpublish flags, lists all published ports.

Port spec format: [[HOST_IP:]HOST_PORT:]SANDBOX_PORT[/PROTOCOL]
If HOST_PORT is omitted, an ephemeral port is allocated automatically.
If HOST_IP is omitted, the port is bound on loopback, expanded based on
PROTOCOL and the sandbox's address families: tcp/udp binds both 127.0.0.1
and ::1 (or only 127.0.0.1 if the sandbox is IPv4-only); tcp4/udp4 binds
only 127.0.0.1; tcp6/udp6 binds only ::1.
Supported protocols: tcp, tcp4, tcp6, udp, udp4, udp6.

When publishing without a PROTOCOL, tcp4 is used — so a sandbox service
listening only on IPv4 is reachable without a host client having to avoid
::1 — or tcp6 when HOST_IP is an IPv6 address. Publish tcp explicitly to
bind both families.
…
```

Two differences from `docker run -p`: the default address is loopback, not every interface, and the default protocol is `tcp4`. `sbx ports my-sandbox --publish 8080:3000` maps host port 8080 to sandbox port 3000; `--publish 3000` lets the system pick the host port, which `sbx ports my-sandbox` then shows; `--unpublish 8080:3000` removes it. `-p` on `sbx run` or `sbx create` works only when the sandbox is created: "Applied when the sandbox is created; ignored when re-attaching (use "sbx ports")" (from the help). `sbx ls` shows the mapping as `127.0.0.1:8080->3000/tcp4`.

### The dashboard

`sbx` with no command, or `sbx tui`, opens a terminal dashboard with a card per sandbox, its status, CPU and memory. Its keys (from the docs):

| Key | Does |
|---|---|
| `c` | create a sandbox |
| `s` | start or stop it |
| `Enter` | attach to the agent, like `sbx run` |
| `x` | open a shell, like `sbx exec` |
| `r` | remove it |
| `tab` | switch between sandboxes and the network panel |
| `?` | all shortcuts |

The network panel shows each sandbox's outbound connections, and lets you allow or block hosts from them.

## Resources and disks

From `sbx create --help`:

- `--cpus`: "0 = auto: all host CPUs, at most 16 on Linux arm64".
- `-m, --memory`: "Minimum: 512 MiB. Default: 50% of host memory, clamped to 512 MiB–32 GiB. Maximum: max(75% of host memory, 512 MiB)". 512 MiB, allowed since 0.43.0, "is only suitable for shell use cases" (from the release notes).
- `--pull`: `always`, `missing` or `never`, default `always`. With `always`, `sbx` checks the registry for a newer template on every create; if the pull fails and the image is cached, it uses the cache.

A sandbox has three disks, sized when it is created:

| Disk | Default | Set with |
|---|---|---|
| the root filesystem, `/` | 20 GB | `DOCKER_SANDBOXES_ROOT_SIZE=40g sbx run claude` |
| the Engine's data, `/var/lib/docker` | 10 GB, at least 512 MiB | `DOCKER_SANDBOXES_DOCKER_SIZE=20g`, or the setting below |
| a clone-mode workspace | | `DOCKER_SANDBOXES_CLONED_WORKSPACE_SIZE=100g` |

The Engine's disk also has a setting:

```console
$ sbx settings get sandbox.disk.dockerVolume --json
{
  "default": "10g",
  "description": "Size of a sandbox's /var/lib/docker volume (minimum 512 MiB; e.g. \"10g\"). Applies to sandboxes created after the change; existing volumes are never resized. Set DOCKER_SANDBOXES_DOCKER_SIZE to override one sandbox.",
  "key": "sandbox.disk.dockerVolume",
  "source": "default",
  "type": "string",
  "value": "10g"
}
```

None of them resizes an existing sandbox. "Multiple sandboxes don't share images or layers" (from the docs): each has its own Engine and image cache, so ten sandboxes that pull `node:22` store it ten times. Remove the ones you do not need.

## Templates

A **template** is a sandbox's filesystem saved as an image, to start new sandboxes with the tools you installed by hand:

```console
$ sbx template save my-sandbox my-template:v1
$ sbx run -t my-template:v1 claude
$ sbx template ls
$ sbx template rm my-template:v1
```

`save` asks to stop the sandbox first. The image goes into the sandbox runtime's own image store. `--output my-template.tar` writes a tar instead, which `sbx template load my-template.tar` imports on another machine; `sbx template inspect` shows one template's metadata. What a template is not (from the docs, shortened):

- **Not a backup.** Mounts are left out: the workspace and `/var/lib/docker`, so images the agent pulled are not in it.
- **Not free of secrets.** Keys you typed into files are saved with it. Keep them in `sbx secret`.
- **Not the agent's settings.** Files such as `/home/agent/.claude/settings.json` are recreated for every new sandbox.
- **Tied to an agent.** Using it with another agent prints a warning: ``⚠ WARNING: template "my-template:v1" was built for the "claude" agent but you are using "codex".``

A template in a registry is given by its full reference, because "Unlike Docker commands, `sbx` doesn't automatically add the Docker Hub domain (`docker.io`) to image references" (from the docs):

```console
$ sbx run --template docker.io/my-org/my-template:v1 claude
```

Docker Hub pulls use your `sbx login`. Other registries need a stored credential, or their pulls are anonymous: `gh auth token | sbx secret set --registry ghcr.io --password-stdin`. An image you built with Docker goes through a tar, since the two image stores are separate:

```console
$ docker image save my-org/my-template:v1 -o my-template.tar
$ sbx template load my-template.tar
$ sbx run --template my-org/my-template:v1 claude
```

The agent inside a sandbox does not update with `sbx` or with a newer template. Update it with its own command in the sandbox, and restart its session; the kits lesson builds templates from a Dockerfile instead.

## The five isolation layers

The docs name five layers (from the docs, shortened):

1. **Hypervisor.** A kernel per sandbox; its processes are invisible to your host and to other sandboxes. "Symlinks pointing outside the workspace scope are not followed." The agent has `sudo`, because "The hypervisor boundary is the isolation control, not in-VM privilege separation."
2. **Network.** Each sandbox has its own network. All outbound TCP goes through a proxy on your host, either a **forward proxy**, which clients that honor `HTTP_PROXY` use, or a **transparent proxy** for everything else. Both enforce the policy; only the forward proxy injects credentials. DNS goes to the sandbox's resolver, which enforces the policy too.
3. **Docker Engine.** The sandbox's own Engine, with no path to yours.
4. **Workspace.** Mountless, direct or clone, as above.
5. **Credentials.** The proxy adds the header; the value never enters the VM.

What is blocked for every sandbox and cannot be allowed by any policy: the host filesystem outside the workspace and skills store, the host Docker daemon, network traffic between sandboxes, and ICMP.

### What the layers do not cover

A direct mount has no boundary. The agent can change any file in it, and some files run code on your host later (from the docs):

- Git hooks in `.git/hooks/`, which run on commit and push and "don't appear in `git diff` output — check them separately with `ls -la .git/hooks/`".
- CI configuration, `.github/workflows/` and `.gitlab-ci.yml`, which runs on push.
- Build files: `Makefile`, `package.json` scripts, `Cargo.toml`.
- IDE configuration, `.vscode/tasks.json` and `.idea/`, which can run tasks when the project opens.
- AI configuration, `.claude/settings.json`, `.codex/config.toml` and `.gemini/settings.json`, which can define hooks.

"Treat sandbox-modified workspace files the same way you would treat a pull request from an untrusted contributor" (from the docs). Hard links are a second gap: direct mounts check the path, so a workspace file that is a hard link to a file outside it lets the agent change that file. Clone mode closes both, because the host repository is mounted read-only.

Three more channels stay open by default:

- **SSH agent forwarding** is on: "Private keys stay on the host, but any process inside the sandbox can ask the forwarded agent to authenticate or sign data" (from the docs). `sbx settings set ssh.agentForwardingEnabled false` and a daemon restart turn it off.
- **The clipboard**: a sandbox can write text to your clipboard but not read it. "After running untrusted code, check clipboard contents before pasting them on the host" (from the docs). Pasting images needs `sbx settings set clipboard.imagePaste true`, which lets the sandbox read image data from your clipboard on a paste.
- **Local MCP servers** run on the host, with the host's permissions, not in the VM. The workflows lesson registers them.

The architecture page adds how traffic leaves. The host-side proxy uses your host's routing, and chains to an upstream proxy where your host needs one; "Only HTTP and HTTPS traffic can be forwarded to an upstream proxy. Other TCP traffic can't be redirected to a proxy" (from the docs). The next lesson sets it.

## When something breaks

The docs' first two steps: `sbx diagnose`, then `sbx daemon restart`, which "doesn't delete sandbox data". Then, by symptom (from the docs, shortened):

| Symptom | Cause and fix |
|---|---|
| The sandbox has none of your files | It was created mountless with `sbx create` and no path; copy out what you need, `sbx rm`, and create it again with a path |
| The agent cannot install packages or reach an API | The policy blocks the host: `sbx policy log`, then `sbx policy allow network "*.npmjs.org,*.pypi.org,files.pythonhosted.org"`; if that has no effect, your organization's policy takes precedence |
| SSH to a Git server fails | Allow it by host and port, `sbx policy allow network "myhost:22"`, or by address when no DNS lookup happens, `"10.1.2.3:22"`; or use HTTPS URLs |
| `connection refused` from `127.0.0.1` or a LAN address | Those addresses are not reachable from the VM; the workflows lesson reaches host services |
| `You are not authenticated to Docker` | The session expired: `sbx login` |
| API key errors with a key configured | Do not set the key to another value inside the sandbox; check the **PROXY** column of `sbx policy log`, since `transparent` requests get no credentials |
| `SSL certificate problem: self-signed certificate in certificate chain` | A TLS-inspecting proxy in your company: install its CA with `update-ca-certificates` in the sandbox, not by pointing `SSL_CERT_FILE` at it |
| Out of disk space | Create the sandbox again with larger `DOCKER_SANDBOXES_ROOT_SIZE` or `DOCKER_SANDBOXES_DOCKER_SIZE` |
| `--clone` says a WSL path is not a Git repository | Git's ownership check; add it to `safe.directory` |
| `SSH_AUTH_SOCK` is set but `ssh-add -L` says `No such file or directory` | A custom template without `socat`, which the forwarding needs |
| The daemon will not start after a downgrade, `database is at major version 6, but this binary only supports up to major version 1` | The newer version upgraded the state: `sbx reset --preserve-secrets` |

For the certificate case, the PROXY column tells you where the CA is needed: on `forward` the credential proxy terminates TLS with a certificate the sandbox already trusts, and on `forward-bypass` and `transparent` your company's certificate reaches the sandbox. Containers the sandbox's Engine runs have their own trust stores; the sandbox exposes its proxy CA as `PROXY_CA_CERT_B64` for a Dockerfile to install.

The last resort is a reset:

```console
$ sbx reset --help
Reset Docker Sandboxes to a freshly-installed state.

This command will:
- Stop all running sandboxes gracefully (30s timeout)
- Clear image cache
- Clear all internal registries
- Delete all sandbox state
- Remove all policies
- Remove the managed SSH configuration
- Clear the Gordon assistant's sessions and history
- Delete all stored secrets
- Sign out of Docker Sandboxes
- Stop the daemon
- Remove all state, cache, and config directories

WARNING: This is destructive and cannot be undone.
Running agents will be terminated and their work lost.
Cached images will be deleted and recreated on next use.
Stored secrets will need to be re-entered.

Use --preserve-secrets to keep stored secrets.
By default, you will be prompted to confirm (y/N).
Use --force to skip the confirmation prompt.
…
```

It also removes the network policy, so the next `sbx run` asks for a preset again. If even `reset` fails, the docs' final step deletes the state folders by hand: `~/.local/state/sandboxes/`, `~/.cache/sandboxes/` and `~/.config/sandboxes/` on Linux, `~/Library/Application Support/com.docker.sandboxes/` on macOS, and `%LOCALAPPDATA%\DockerSandboxes` on Windows. Bugs go to `github.com/docker/sbx-releases/issues`, with the diagnostics ID from `sbx diagnose --upload`.

## Releases move fast

`sbx` changes fast: 0.43.0, 0.45.0, 0.45.1 and 0.46.0 all came out in September 2026. The release notes page lists the stable releases; this lesson captured v0.46.0, newer than the last note. The notes are worth reading before an upgrade. From the last three (from the release notes, shortened):

- **0.43.0**: `--skills=off|readonly|readwrite` replaced `--no-share-skills`; MCP OAuth client secrets were renamed to `mcp:<server>:client_secret`, so old ones must be set again; `sbx create` sandboxes stop when idle; `prune --filter until=`; the 512 MiB memory minimum; name validation; kiro, copilot and droid by name again.
- **0.45.0**: v3 kits and kit sets; cloud sandboxes with `sbx --cloud`; `sbx mcp catalog` removed; confirmation before every removal; `--quiet` on the list commands; recovery from a guest kernel crash; outbound UDP under the network policy; a writable `/etc/hosts`.
- **0.45.1**: sandbox moves and private kit images in cloud sandboxes.

```quiz
id: sandbox-vs-socket
question: "An agent must build images and run Compose stacks. Why is a sandbox safer than a container with the Docker socket mounted?"
options:
  - text: "The sandbox's Engine runs in a VM with its own kernel, and has no path to the host's Engine"
    correct: true
  - text: "A sandbox runs the agent as a user without sudo"
    why: "The agent has sudo inside the VM; the docs call the hypervisor, not privilege separation, the control."
  - text: "A sandbox blocks the docker CLI"
    why: "The agent can run docker build and compose up; they go to the sandbox's own Engine."
  - text: "A sandbox copies the workspace instead of mounting it"
    why: "The default is a direct, read-write mount; only clone mode copies."
explain: "With the socket, the container controls the host's Engine and can mount the host's root. A sandbox has its own Engine inside a microVM, so the agent's containers live and die in the VM."
```

```quiz
id: args-after-dashes
question: "A Claude Code sandbox named `api` exists. Which command keeps `--dangerously-skip-permissions`?"
options:
  - text: "`sbx run --name api -- -c`"
    correct: true
  - text: "`sbx run --name api -- agents`"
    why: "A first argument that is a bare word replaces the defaults, so this runs `claude agents`."
  - text: "`sbx run --name api -- \"fix the tests\"`"
    why: "The prompt is a bare word too, and replaces the defaults."
  - text: "None: arguments after `--` always replace the defaults"
    why: "They are added after the defaults when the first one begins with `-`."
explain: "`-c` begins with a dash, so it is appended: `claude --dangerously-skip-permissions -c`. To keep the flag with a subcommand or a prompt, write it yourself first."
```

```quiz
id: clone-env
question: "You run an unfamiliar agent with `sbx run --clone claude .` in a repository whose `.env` holds a database password. What can the agent do with `.env`?"
options:
  - text: "Read it at /run/sandbox/source, but not change the host's copy"
    correct: true
  - text: "Nothing: clone mode copies only tracked files"
    why: "The whole directory is mounted read-only, including ignored files."
  - text: "Read and change it, as with a direct mount"
    why: "The host repository is mounted read-only in clone mode."
  - text: "Nothing: .env files are filtered out of every workspace"
    why: "No such filter exists; the docs warn that .env stays readable."
explain: "Clone mode protects the host repository from modification, not from inspection. Keep secrets outside the working directory, or in sbx secret, which the proxy injects without the value entering the VM."
```

```quiz
id: first-create
question: "On a new machine, `sbx create shell .` fails with \"global network policy has not been initialized\". What fixes it?"
options:
  - text: "`sbx policy init balanced`, or one of allow-all and deny-all"
    correct: true
  - text: "`sbx login`"
    why: "A missing sign-in gives a 401; this error asks for the policy preset."
  - text: "`sbx policy allow network \"**\"`"
    why: "Rules cannot be added before the global policy is initialized."
  - text: "`sbx daemon restart`"
    why: "The daemon is running; it needs a policy, not a restart."
explain: "The global policy is a one-time choice made before the first sandbox, either at the first interactive `sbx run` or with `sbx policy init`. `sbx policy reset` starts over."
```

## Practice

```checklist
id: first-sandbox
title: Your first sandboxes
intro: "On a Mac with Apple silicon, Windows 11 with Hypervisor Platform, or Ubuntu 24.04 with KVM. Use a throwaway Git repository with one commit."
items:
  - id: install
    text: "Install sbx for your platform, run `sbx version --json`, and read the client and server fields."
  - id: diagnose
    text: "Run `sbx diagnose` before signing in, and explain each `✗` and `⊘`. Sign in with `sbx login` and run it again."
  - id: daemon
    text: "Run `sbx daemon status`, find the socket and log it prints, and read the last lines of the log after running `sbx ls`."
  - id: policy
    text: "Run `sbx policy init balanced` (or answer the prompt of your first `sbx run`), then `sbx policy ls`, and find a rule that covers more than AI services."
  - id: shell
    text: "In the repository, run `sbx run shell`. Inside, run `pwd`, `uname -r`, `docker version` and `ping -c1 1.1.1.1`, and explain each result."
  - id: shared
    text: "Create a file in the repository from inside the sandbox, and see it at once on the host. Exit, run `sbx ls`, and read the columns."
  - id: mountless
    text: "Run `sbx create --name scratch shell`, then `sbx run --name scratch`, and find which directory you are in. Copy a file out with `sbx cp`."
  - id: clone
    text: "Run `sbx create --clone --name cl shell .`, commit a change inside it with `sbx exec -it cl bash`, then `git fetch sandbox-cl` on the host and diff it."
  - id: ports
    text: "In a sandbox, start `python3 -m http.server 3000`, publish it with `sbx ports NAME --publish 3000`, and open the host port `sbx ports NAME` shows."
  - id: env
    text: "Create a sandbox with `-e GREETING=hi`, check it with `sbx exec`, then add a variable to `/etc/sandbox-persistent.sh` and find which sessions see it."
  - id: args
    text: "With any agent you have a key for, start it once with a flag first after `--` and once with a bare word first, and compare the command each started with `sbx exec NAME ps -ef`."
  - id: cleanup
    text: "Stop one sandbox, run `sbx prune --dry-run`, then `sbx rm --force` the rest, and run `git remote -v` to see the clone remote gone."
```

```mistakes Common mistakes
- **Expecting a sandbox on a VM without nested virtualization.** Local sandboxes need a hypervisor; `sbx diagnose` says so, and cloud sandboxes do not.
- **Creating a sandbox with no path and looking for your files.** `sbx create` with no path makes a mountless sandbox; `sbx run` mounts the current directory.
- **Passing a prompt first after `--`.** A bare word replaces the agent's defaults, including its skip-approvals flag.
- **Trusting a direct-mount session without review.** Git hooks, CI files and agent settings in the workspace run code on your host later; review them, or use clone mode.
- **Treating clone mode as secret-proof.** The repository, `.env` included, is readable in the sandbox.
- **Publishing with `-p` on a reattach.** It is ignored; use `sbx ports`.
- **Saving a template with keys in its files.** Templates keep every file; use `sbx secret`.
- **Resetting to fix one sandbox.** `sbx reset` deletes every sandbox, the policy and the secrets; try `sbx daemon restart` first.
```
