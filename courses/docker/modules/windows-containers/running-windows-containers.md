---
id: running-windows-containers
title: Running a Windows Engine
summary: "Windows containers need a Windows Engine: Docker Desktop's Windows mode on Windows 10 or 11 Pro and Enterprise, or dockerd.exe as a service on Windows Server. Learn how Desktop switches engines and what the switch changes, its installer flags and the security cost of the docker-users group; what the Windows static zip holds and how to install, register and upgrade it by hand or with Microsoft's script; the daemon.json and service settings, named pipe access, proxies and remote TLS; where the Engine, HCS and apps write their logs; the time zone a container keeps; Windows nodes in a swarm, with the platform the scheduler matches on; and how to remove Docker from a Windows host."
minutes: 20
sandbox: none
objectives:
  - Switch Docker Desktop between its Linux and Windows engines, and know which settings follow each
  - Install, register, configure and upgrade the Engine on Windows Server from the static binaries
  - Find the Engine's, HCS's and an app's logs on a Windows host, and turn on debug logging
  - Place services on Windows nodes in a mixed swarm, and clean Docker off a Windows host
sources:
  - title: Install Docker Desktop on Windows
    url: https://docs.docker.com/desktop/setup/install/windows-install/
  - title: Understand permission requirements for Windows
    url: https://docs.docker.com/desktop/setup/install/windows-permission-requirements/
  - title: Docker Desktop CLI
    url: https://docs.docker.com/desktop/features/desktop-cli/
  - title: Install Docker Engine from binaries
    url: https://docs.docker.com/engine/install/binaries/
  - title: Get started, prep Windows for containers
    url: https://learn.microsoft.com/en-us/virtualization/windowscontainers/quick-start/set-up-environment
  - title: Docker Engine on Windows
    url: https://learn.microsoft.com/en-us/virtualization/windowscontainers/manage-docker/configure-docker-daemon
  - title: Remote management of a Windows Docker host
    url: https://learn.microsoft.com/en-us/virtualization/windowscontainers/manage-docker/manage-remote-host
  - title: Troubleshooting
    url: https://learn.microsoft.com/en-us/virtualization/windowscontainers/troubleshooting
  - title: Getting started with swarm mode
    url: https://learn.microsoft.com/en-us/virtualization/windowscontainers/manage-containers/swarm-mode
  - title: Virtualized time zone
    url: https://learn.microsoft.com/en-us/virtualization/windowscontainers/manage-containers/virtual-time-zone
resources:
  - title: install-docker-ce.ps1
    url: https://github.com/microsoft/Windows-Containers/tree/Main/helpful_tools/Install-DockerCE
    kind: tool
    note: "Microsoft's script that enables the Windows features, installs the static binaries, writes daemon.json and registers the service."
  - title: Log Monitor
    url: https://github.com/microsoft/windows-container-tools/tree/main/LogMonitor
    kind: tool
    note: "Copies a Windows app's Event Log, ETW and file logs to the container's stdout, so docker logs shows them."
  - title: Windows static binaries
    url: https://download.docker.com/win/static/stable/x86_64/
    kind: tool
    note: "Every docker.exe and dockerd.exe release as a zip."
---

## Where a Windows Engine comes from

A Windows container needs a Docker Engine running on Windows. There are three ways to get one, and Microsoft's setup page lists the runtimes it supports on Windows Server: "Moby, the Mirantis Container Runtime, and containerd" (from Microsoft's docs).

| Host | What runs the containers | Who supports it |
| --- | --- | --- |
| Windows 10 or 11, Pro or Enterprise | Docker Desktop's Windows engine, next to its Linux VM | Docker |
| Windows Server | `dockerd.exe` from Docker's static zip, the Moby Engine | the community, as Docker CE |
| Windows Server | Mirantis Container Runtime, formerly Docker EE | Mirantis |
| Windows Server | containerd, driven by `nerdctl` or Kubernetes | the containerd project |

Docker Desktop does not run on Windows Server. Its FAQ answers "Can I run Docker Desktop on Windows Server?" with "No, running Docker Desktop on Windows Server is not supported."

## Docker Desktop's Windows engine

On Windows 10 or 11, Docker Desktop runs two engines: the Linux Engine inside its VM, as the Docker Desktop module showed, and a Windows Engine directly on the host. The CLI talks to one at a time. Microsoft's setup page lists what the machine needs: Windows 10 Anniversary Update (version 1607) or later, or Windows 11, "Professional or Enterprise edition", and "Hyper-V enabled", because containers there use Hyper-V isolation by default (from Microsoft's docs).

Docker Desktop installs in one of two modes, and only one supports Windows containers. The install page's table, cut to three rows (from the docs):

| | Per-user (recommended) | All users |
| --- | --- | --- |
| Install location | `%LOCALAPPDATA%\Programs\DockerDesktop` | `C:\Program Files\Docker\Docker` |
| Admin rights to install | Not required | Required |
| Windows containers | Not supported | Supported |

"Windows containers are only supported in all-users installation mode. They are not available when Docker Desktop is installed per-user." (from the docs).

### Switching engines

"From the Docker Desktop menu, you can toggle which daemon (Linux or Windows) the Docker CLI talks to. Select **Switch to Windows containers** to use Windows containers, or select **Switch to Linux containers** to use Linux containers (the default)." (from the docs). Microsoft's page gives the same switch as a command for PowerShell (from Microsoft's docs):

```text
& $Env:ProgramFiles\Docker\Docker\DockerCli.exe -SwitchDaemon
```

`&` is PowerShell's call operator, which runs the program at that path, and `-SwitchDaemon` flips to the other engine each time it runs. The Docker Desktop CLI also has two commands for it, both marked "(Windows only)" in its reference:

| Command | Description (from the docs) |
| --- | --- |
| `docker desktop engine ls` | "List available engines", with `--format pretty` or `json` |
| `docker desktop engine use NAME` | "Switch to Windows or Linux containers" |

The macOS build of the plugin does not have them. On this course's Mac, `docker desktop engine ls` prints the plugin's usage, whose command list has no `engine` line, and exits 0:

```console
$ docker desktop engine ls
Usage:  docker desktop COMMAND

The Docker Desktop CLI lets you perform key operations such as starting, stopping,
restarting, and updating Docker Desktop directly from the command line.

Management Commands:
  disable      Disable a feature
  enable       Enable a feature
  kubernetes   Manage Kubernetes

Commands:
  diagnose     Diagnose Docker Desktop
  logs         Print log entries
  restart      Restart Docker Desktop
  start        Start Docker Desktop
  status       Show the status of the Docker Desktop engines
  stop         Stop Docker Desktop
  update       Manage Docker Desktop updates
  version      Show the Docker Desktop CLI plugin version information

Run 'docker desktop COMMAND --help' for more information on a command.
```

### What the switch changes

The two engines keep separate images, containers, volumes and settings. From the install page: "When you switch to Windows containers, **Settings** only shows those tabs that are active and apply to your Windows containers", and "If you set proxies or daemon configuration in Windows containers mode, these apply only on Windows containers. If you switch back to Linux containers, proxies and daemon configurations return to what you had set for Linux containers." (from the docs). The Settings reference adds that "the **Network** tab is not available in Windows container mode because Windows manages networking", and that "the **Kubernetes** tab is not available in Windows container mode."

Three more Windows-mode details from Desktop's docs:

- **Proxy.** "When you run Windows containers, enable **Use proxy for Windows Docker daemon** to let the Windows Docker daemon connect to Docker Desktop's internal proxy." It is required for Registry Access Management to apply to Windows image pulls.
- **Reaching containers.** Desktop "can't route traffic to Linux containers. However if you're a Windows user, you can ping the Windows containers", and "per-container IP addressing is possible with Windows containers", because those containers sit on the host's own nat network, not in a VM.
- **A policy that blocks it.** With the Group Policy FDVDenyWriteAccess on, which makes fixed drives not protected by BitLocker read-only, Windows containers fail with `FSCTL_EXTEND_VOLUME \\?\Volume{GUID}: The media is write protected`, and "Docker Desktop does not support running Windows Containers on systems where FDVDenyWriteAccess is enabled."

### The installer flags

Desktop's installer takes flags on the command line, as in `start /w "" "Docker Desktop Installer.exe" install <flags>`. Four concern Windows containers (from the docs):

- `--backend=<backend name>` "Selects the default backend to use for Docker Desktop, `hyper-v`, `windows` or `wsl-2` (default)". `windows` starts Desktop in Windows containers mode.
- `--no-windows-containers` "Disables the Windows containers integration. This can improve security."
- `--windows-containers-default-data-root=<path>` "Specifies the default location for the Windows containers", that is, the Windows Engine's data root, where its images and containers live.
- `--always-run-service` "starts `com.docker.service` and sets the service startup type to Automatic", because "`com.docker.service` is required by Windows containers and Hyper-V backend", and starting it otherwise needs administrator rights.

### The security cost

Desktop's permission page puts a warning on this feature: "Enabling Windows containers has important security implications." The reason (from the docs): "Unlike the Linux Docker Engine and containers which run in a VM, Windows containers are implemented using operating system features, and run directly on the Windows host. If you enable Windows containers during installation, the `ContainerAdministrator` user used for administration inside the container is a local administrator on the host machine. Enabling Windows containers during installation makes it so that members of the `docker-users` group are able to elevate to administrators on the host."

A user who is not the installing administrator is added to that group with:

```text
net localgroup docker-users <user> /add
```

and the install page warns: "Membership in `docker-users` grants access to the Docker daemon socket, which is equivalent to granting administrative privileges on the host." It is the same trade as the `docker` group on Linux. For teams that do not need Windows containers, install with `--no-windows-containers`.

## Docker Engine on Windows Server

Docker's binaries page describes the Windows Server install, with a note first (from the docs): "When you install the Docker daemon on Windows Server, the daemon doesn't contain Docker components such as `buildx` and `compose`." and "On Windows, these binaries only provide the ability to run native Windows containers (not Linux containers)."

### What is in the zip

Every release is a zip at `https://download.docker.com/win/static/stable/x86_64/`. On a Linux node, the index's newest entries:

```console
$ curl -fsSL https://download.docker.com/win/static/stable/x86_64/ | grep -o "docker-[0-9][^\"<]*\.zip" | sort -uV | tail -6
docker-29.6.2.zip
docker-29.7.0.zip
docker-29.7.1.zip
docker-29.7.2.zip
docker-29.8.0.zip
docker-29.8.1.zip
```

`grep -o` prints only the matching part of each line, a file name; `sort -uV` sorts by version and drops duplicates, since the index names each file twice, in the link and in its text; `tail -6` keeps the last six. The index lists 118 zips in all. Downloaded and listed:

```console
$ curl -fsSLO https://download.docker.com/win/static/stable/x86_64/docker-29.8.1.zip
$ ls -l docker-29.8.1.zip
-rw-r--r--    1 root     root      49417534 Sep 29 00:14 docker-29.8.1.zip
$ unzip -l docker-29.8.1.zip
Archive:  docker-29.8.1.zip
  Length      Date    Time    Name
---------  ---------- -----   ----
        0  09-15-2026 16:29   docker/
 94936064  09-15-2026 16:29   docker/dockerd.exe
 44818432  09-15-2026 16:29   docker/docker.exe
 --------                     -------
139754496                     3 files
```

Two programs, 47 MB zipped and 140 MB unpacked: the Engine, `dockerd.exe`, and the CLI, `docker.exe`. There is no `containerd.exe`, because dockerd on Windows calls the Host Compute Service directly by default, and no `cli-plugins` folder, so no `docker buildx` and no `docker compose` until you install those plugins yourself. Go programs carry their build settings, which `strings` can read on Linux; the lines that name the program and its target:

```console
$ strings -n 4 docker/dockerd.exe | grep -E "^(path|build)	" | grep -E "^path|GOOS|GOARCH|CGO_ENABLED|-buildmode|-tags" | head -8
path	
path	github.com/moby/moby/v2/cmd/dockerd
build	-buildmode=exe
build	-tags=osusergo,static_build,nri_no_wasm
build	CGO_ENABLED=1
build	GOARCH=amd64
build	GOOS=windows
path	github.com/moby/moby/v2/cmd/dockerd
```

- `path github.com/moby/moby/v2/cmd/dockerd` is the Go package that became the program: the Moby Engine. The empty `path` line is another string that happens to match.
- `GOOS=windows` and `GOARCH=amd64` are the target: a Windows program for x86-64. `docker.exe` shows the same pair with `path github.com/docker/cli/cmd/docker`.
- `-tags=...,static_build,...` are build tags that select code; `static_build` marks the static release build.

Searching the strings of `dockerd.exe` also finds the default pipe `//./pipe/docker_engine`, the two runtime names from the first lesson, `com.docker.hcsshim.v1` and `io.containerd.runhcs.v1`, and the service flags `--register-service` and `--unregister-service`.

### Installing it by hand

Docker's steps, in an elevated PowerShell (from the docs):

```console
PS C:\> Expand-Archive /path/to/<FILE>.zip -DestinationPath $Env:ProgramFiles
PS C:\> &$Env:ProgramFiles\Docker\dockerd --register-service
PS C:\> Start-Service docker
PS C:\> &$Env:ProgramFiles\Docker\docker run hello-world:nanoserver
```

- `Expand-Archive` unzips into `C:\Program Files`, and the zip's `docker\` folder becomes `C:\Program Files\Docker`.
- `dockerd --register-service` registers a Windows service named `docker` that runs dockerd; it does not start it. `dockerd --unregister-service` removes the registration.
- `Start-Service docker` starts the service.
- `hello-world:nanoserver` is the Nano Server variant of `hello-world`, which prints its message and exits.

The page does not add the folder to `PATH`, so the steps call the programs by their full path; add `C:\Program Files\Docker` to the machine's `PATH` to type `docker` alone. The machine also needs the Windows **Containers** feature, and the Hyper-V role for Hyper-V isolation, which Microsoft's script below enables.

To upgrade, "first stop any `dockerd` or `dockerd.exe` processes running locally, then follow the regular installation steps to install the new version on top of the existing version." (from the docs). On Windows, that is `Stop-Service docker`, the `Expand-Archive` again with `-Force` so it overwrites the old files, and `Start-Service docker`; the registration stays.

### The service

Microsoft's troubleshooting page shows the registered service (from Microsoft's docs):

```text
C:\> sc.exe qc docker
[SC] QueryServiceConfig SUCCESS

SERVICE_NAME: docker
        TYPE               : 10  WIN32_OWN_PROCESS
        START_TYPE         : 2   AUTO_START
        ERROR_CONTROL      : 1   NORMAL
        BINARY_PATH_NAME   : "C:\Program Files\Docker\dockerd.exe" --run-service
        LOAD_ORDER_GROUP   :
        TAG                : 0
        DISPLAY_NAME       : Docker Engine
        DEPENDENCIES       :
        SERVICE_START_NAME : LocalSystem
```

- `sc.exe qc docker` asks the Service Control Manager for the configuration of the service `docker`.
- `START_TYPE : 2 AUTO_START` starts it at boot, like `systemctl enable` on Linux.
- `BINARY_PATH_NAME` is the command line the service runs. `--run-service` tells dockerd it was started by the Service Control Manager and must report its state to it.
- `SERVICE_START_NAME : LocalSystem` is the account dockerd runs as, Windows' most privileged local account, as root runs dockerd on Linux.

### Microsoft's install script

Microsoft's setup page installs the same Engine with a script (from Microsoft's docs):

```text
Invoke-WebRequest -UseBasicParsing "https://raw.githubusercontent.com/microsoft/Windows-Containers/Main/helpful_tools/Install-DockerCE/install-docker-ce.ps1" -o install-docker-ce.ps1
.\install-docker-ce.ps1
```

Reading the script, 828 lines, shows what it does:

1. It enables the Windows feature `Containers`, and `Hyper-V` too when you pass `-HyperV` or when the machine is a client Windows, where "Hyper-V containers" are the default. If a reboot is needed, it registers itself to run again at the next logon and restarts the machine, unless you pass `-NoRestart`, which stops it with a warning instead.
2. It downloads `docker.exe` and `dockerd.exe` from `https://download.docker.com/win/static/stable/x86_64/`, the latest version unless `-DockerVersion` names one, into `$env:ProgramFiles\Docker`, which it adds to the system `PATH`.
3. It writes `daemon.json` with `"hosts": ["npipe://"]`, adds `fixed-cidr` if you pass `-NATSubnet`, or TLS on port 2376 if certificates already exist in `C:\ProgramData\docker\certs.d`.
4. It runs `dockerd --register-service --service-name docker` and `Start-Service`, then waits for the Engine.
5. With `-TransparentNetwork`, it creates a transparent network named `Transparent` on the host's adapter, for DHCP addresses; with `-ContainerBaseImage`, it pulls that image.

`--service-name` sets the Windows service's name, `docker` by default; a second Engine on the same host needs another name. Read a script like this before running it: it changes Windows features and may reboot the machine.

## Configuring the Windows Engine

The Engine reads `C:\ProgramData\Docker\config\daemon.json` (`%programdata%\docker\config\daemon.json` in the `dockerd` reference). Microsoft's page calls it "The preferred method for configuring the Docker Engine on Windows", and its first example turns on TLS over TCP. The first three of its five keys, with its trailing comma kept, checked by a Linux dockerd:

```console
$ cat daemon.json
{
    "hosts": ["tcp://0.0.0.0:2376", "npipe://"],
    "tlsverify": true,
    "tlscacert": "C:\\ProgramData\\docker\\certs.d\\ca.pem",
}
$ dockerd --validate --config-file daemon.json
unable to configure the Docker daemon with file daemon.json: invalid JSON: invalid character '}' looking for beginning of object key string
```

Exit code 1. JSON allows no comma after the last key, and the page's example has one, so an Engine given it as written refuses to start. `dockerd --validate --config-file <file>` checks a configuration and exits without starting the daemon, the same way on Windows. The Windows keys from this module's lessons, validated:

```console
$ cat daemon2.json
{
    "group": "docker",
    "bridge": "none",
    "fixed-cidr": "172.20.0.0/16"
}
$ dockerd --validate --config-file daemon2.json
configuration OK
```

- `hosts` lists the addresses dockerd listens on. `npipe://` is the default named pipe, `\\.\pipe\docker_engine`; `tcp://0.0.0.0:2376` adds TCP on every interface, which must come with `tlsverify` and the three certificate paths.
- `group` names a local group that may use the named pipe. Microsoft's page: "By default, only members of the Administrators group can access the Docker Engine through the named pipe." With `"group": "docker"`, members of `docker` may too, and gain what the `docker-users` warning above describes.
- `bridge` and `fixed-cidr` control the default nat network, as the previous lesson showed.
- `exec-opts` sets the default isolation, and `storage-opts` the size of C:, as earlier lessons showed.

After a change, restart the service with `Restart-Service docker`.

### Flags on the service instead

The other way is to put flags on the service's command line (from Microsoft's docs), "in a command prompt (cmd.exe not PowerShell)":

```text
sc config docker binpath= "\"C:\Program Files\docker\dockerd.exe\" --run-service -H tcp://0.0.0.0:2375"
```

- `binpath=` must be followed by a space, which is how `sc` separates an option from its value.
- The inner quotes are escaped with `\"` because the path has a space and the whole value is quoted.
- `-H tcp://0.0.0.0:2375` is plain TCP with no TLS; the page's example is for a test machine. Use port 2376 with TLS anywhere else.

Why cmd.exe: in Windows PowerShell, `sc` is an alias for `Set-Content`, which writes files. `sc.exe` with the extension works in both. A flag set here and the same key in `daemon.json` conflict, and dockerd refuses to start, as on Linux.

### A proxy for pulls

"To set proxy information for `docker search` and `docker pull`, create a Windows environment variable with the name `HTTP_PROXY` or `HTTPS_PROXY`" (from Microsoft's docs), for the whole machine:

```text
[Environment]::SetEnvironmentVariable("HTTP_PROXY", "http://username:password@proxy:port/", [EnvironmentVariableTarget]::Machine)
Restart-Service docker
```

`[EnvironmentVariableTarget]::Machine` stores it for the whole machine rather than for one user. The Engine reads its environment only when it starts, hence the restart.

### Remote access over TLS

Microsoft's remote management page lists the steps for a Windows Server VM: create server and client certificates, restart the service, allow port 2376 in the cloud's network rules, and open it in Windows Firewall (from Microsoft's docs):

```text
New-NetFirewallRule -DisplayName 'Docker SSL Inbound' -Profile @('Domain', 'Public', 'Private') -Direction Inbound -Action Allow -Protocol TCP -LocalPort 2376
```

- `-Profile @('Domain', 'Public', 'Private')` applies the rule on every network type Windows classifies a connection as.
- `-Direction Inbound -Action Allow -Protocol TCP -LocalPort 2376` allows new TCP connections to port 2376.

Then copy `ca.pem`, `cert.pem` and `key.pem` to the client and connect with `docker -H tcp://<host>:2376 --tlsverify --tlscacert=... --tlscert=... --tlskey=... ps`, or, better, save it as a context with `docker context create`, as the contexts module showed. A certificate made for another name fails with the page's error, `x509: certificate is valid for 127.0.0.1, a.b.c.d, not w.x.y.z`: the name you connect to must be in the certificate.

## Logs and troubleshooting

Microsoft's troubleshooting page starts with a script that checks a host for common problems (from Microsoft's docs):

```text
Invoke-WebRequest https://aka.ms/Debug-ContainerHost.ps1 -UseBasicParsing | Invoke-Expression
```

`Invoke-Expression` runs whatever the download contains, like `curl | sh`. Download it to a file and read it first on a machine you care about.

### The Engine's log

"The Docker Engine logs to the Windows 'Application' event log, rather than to a file." There is no `journalctl -u docker`; PowerShell reads the event log instead (from Microsoft's docs):

```text
Get-EventLog -LogName Application -Source Docker -After (Get-Date).AddMinutes(-5) | Sort-Object Time
```

- `-LogName Application -Source Docker` selects the Engine's entries in the Application log.
- `-After (Get-Date).AddMinutes(-5)` keeps the last five minutes.
- `Sort-Object Time` puts them oldest first. Adding `| Export-CSV ~/last30minutes.CSV`, with `-30` minutes, saves them for another tool.

For more detail, turn on debug logging. The page edits the service's command line: take `BINARY_PATH_NAME` from `sc.exe qc docker`, add `-D`, escape each `"` with `\`, and set it:

```text
sc.exe config docker binpath= "\"C:\Program Files\Docker\dockerd.exe\" --run-service -D"
sc.exe stop docker
sc.exe start docker
```

`"debug": true` in `daemon.json` does the same without touching the service. Either way, "This will log much more into the Application event log, so it's best to remove the `-D` option once you are done troubleshooting." Or stop the service and run the Engine in a console, with its output in a file: `sc.exe stop docker`, then `dockerd.exe -D > daemon.log 2>&1`.

For an Engine that hangs, the page's stack dump uses `docker-signal`, a small tool from the moby project:

```text
docker-signal --pid=$((Get-Process dockerd).Id)
```

It asks dockerd to write every goroutine's stack to `goroutine-stacks-<timestamp>.log` in the data root, `C:\ProgramData\Docker` unless changed, which `docker info -f "{{.DockerRootDir}}"` prints. On Linux the same dump comes from `kill -SIGUSR1` on dockerd's PID, as the engine administration module showed.

### The Host Compute Service's logs

The Engine depends on HCS, which "has separate logs" (from Microsoft's docs):

```text
Get-WinEvent -LogName Microsoft-Windows-Hyper-V-Compute-Admin
Get-WinEvent -LogName Microsoft-Windows-Hyper-V-Compute-Operational
```

These are where a container that fails to start or stop leaves its HCS error. For more, the page turns on the analytic log with `wevtutil.exe sl Microsoft-Windows-Hyper-V-Compute-Analytic /e:true /q:true`, reproduces the problem, exports it with `wevtutil.exe epl Microsoft-Windows-Hyper-V-Compute-Analytic hcslog.evtx`, and turns it off again with `/e:false`.

### An app's logs

`docker logs` shows a container's stdout and stderr, and many Windows apps write neither: "Windows applications typically do not log to STDOUT/STDERR; instead, they log to ETW, Event Logs, or log files" (from Microsoft's docs). Microsoft's Log Monitor bridges them. It reads a `LogMonitorConfig.json` next to `LogMonitor.exe` that names the sources to watch, starts the app as its child, and copies both the app's output and the chosen logs to stdout. The page's two patterns (from Microsoft's docs):

```dockerfile
SHELL ["C:\\LogMonitor\\LogMonitor.exe", "cmd", "/S", "/C"]
CMD c:\windows\system32\ping.exe -n 20 localhost
```

```dockerfile
ENTRYPOINT C:\LogMonitor\LogMonitor.exe c:\windows\system32\ping.exe -n 20 localhost
```

In the first, `SHELL` makes every shell-form instruction run through Log Monitor, and `cmd /S /C` then runs the command. The page's warning follows from how `SHELL` works: "in the SHELL usage pattern the CMD/ENTRYPOINT instruction should be specified in the SHELL form and not exec form. When exec form of the CMD/ENTRYPOINT instruction is used, SHELL is not launched, and the Log Monitor tool will not be launched inside the container." The page's third example nests ServiceMonitor, from the isolation lesson, under Log Monitor: Log Monitor starts ServiceMonitor, which watches IIS.

## The container's time zone

Windows containers keep their own time zone. From Microsoft's docs: "When starting the container, the time zone of the host is inherited and stays within the container", a change on the host does not reach a running container, and once you set the zone inside, "the configuration is virtualized and the container no longer refers to the host". The page recommends "the TZUtil.exe utility or PowerShell's Set-TimeZone cmdlet": `tzutil /g` prints the current zone and `tzutil /s "<zone name>"` sets it. Setting it needs `SeTimeZonePrivilege`, which `ContainerAdministrator` has, and Nano Server has neither tool. Linux containers, by contrast, take their zone from `TZ` or `/etc/localtime` in the image.

## Windows nodes in a swarm

A swarm can mix Linux and Windows nodes. Microsoft's swarm page lists the ports every node needs (from Microsoft's docs): "TCP port 2377 for cluster management communications", "TCP and UDP port 7946 for communication among nodes", and "UDP port 4789 for overlay network traffic", the same as on Linux. A Windows host joins with the usual `docker swarm join --token <JOINTOKEN> <MANAGERIPADDRESS>`.

Microsoft's page separates the OSes with node labels (from Microsoft's docs):

```text
C:\> docker node update --label-add os=windows Windows-SwarmMaster
C:\> docker service create --name=win_s1 --endpoint-mode dnsrr --network testoverlay --constraint 'node.labels.os==windows' microsoft/nanoserver:latest powershell -command { sleep 3600 }
```

Every node already reports its platform, so a label is not needed. On this course's Linux node, in a one-node swarm made with `docker swarm init`:

```console
$ docker node inspect self --format '{{.Description.Hostname}} {{.Description.Platform.OS}} {{.Description.Platform.Architecture}}'
node1 linux aarch64
```

A constraint can match it as `node.platform.os`. The scheduler also reads the image. A service made from a Windows image:

```console
$ docker service create -d --name nano mcr.microsoft.com/windows/nanoserver:ltsc2022 ping -t localhost
41ddk1anewjrpc8psli6ha5w2
$ docker service inspect nano --format '{{json .Spec.TaskTemplate.Placement}}'
{"Platforms":[{"Architecture":"amd64","OS":"windows"}]}
$ docker service inspect nano --format '{{.Spec.TaskTemplate.ContainerSpec.Image}}'
mcr.microsoft.com/windows/nanoserver:ltsc2022@sha256:8e17c72fbf586d21e7e5a4edf51d97d05ce2c095cbbd345246c69d151fb3ddb3
$ docker service ps nano --no-trunc --format '{{.Name}} {{.DesiredState}} {{.CurrentState}} | {{.Error}}'
nano.1 Running Pending 1 second ago | "no suitable node (unsupported platform on 1 node)"
```

- `docker service create` looked up the tag in the registry, pinned it to the digest, and copied the platforms of the image's index into `Placement.Platforms`: here only `windows/amd64`.
- The task stays `Pending`, waiting for a node whose OS and architecture match. `unsupported platform on 1 node` says the one node was ruled out by platform. On a mixed swarm, the task would go to a Windows node with no constraint at all.
- The match covers OS and architecture, not the Windows build: a platform here has no `os.version`. An `ltsc2025` task can land on a Windows Server 2022 node, which cannot run it in either isolation mode, by the compatibility rules of the base images lesson. Label nodes by build, for example `docker node update --label-add winbuild=26100 <node>`, and add `--constraint node.labels.winbuild==26100`.

An explicit constraint does the same for any image, including one with both Linux and Windows entries:

```console
$ docker service create -d --name winonly --constraint node.platform.os==windows alpine:3.22 sleep 300
c9tbd0wjb33c6h25r1jcmme0n
$ docker service ps winonly --no-trunc --format '{{.Name}} {{.DesiredState}} {{.CurrentState}} | {{.Error}}'
winonly.1 Running Pending 1 second ago | "no suitable node (scheduling constraints not satisfied on 1 node)"
$ docker service inspect winonly --format '{{json .Spec.TaskTemplate.Placement}}'
{"Constraints":["node.platform.os==windows"],"Platforms":[{"Architecture":"amd64","OS":"linux"},{"OS":"linux"},{"Architecture":"arm64","OS":"linux"},{"Architecture":"386","OS":"linux"},{"Architecture":"ppc64le","OS":"linux"},{"Architecture":"riscv64","OS":"linux"},{"Architecture":"s390x","OS":"linux"}]}
```

Alpine's platforms are all Linux, and the two 32-bit Arm entries of its index appear as one entry with only `OS` set. This task fails the constraint first. Such a constraint is needed for a multi-OS tag like `hello-world:latest`, whose index has both kinds: without it, the task could land on either OS. In a stack file it goes under `deploy.placement.constraints`, as `- node.platform.os == windows`. `docker service rm nano winonly` and `docker swarm leave -f` ended the demo.

Windows nodes have limits in a swarm (from Microsoft's docs): "Data-plane encryption not supported (i.e. container-container traffic using the `--opt encrypted` option)", and the routing mesh is supported only from Windows Server 2019. The page's alternative publishes each task on its own host port, `--publish mode=host,target=80`, with `--endpoint-mode dnsrr`, so that the service's name resolves to the tasks' addresses instead of a virtual IP, and an external load balancer spreads the traffic. One more tip: overlay and transparent networks each need an external vSwitch on a host adapter, and "any given network adapter can only be bound to one switch at a time", so an existing transparent network on a one-adapter host blocks `docker swarm init` and overlay networks.

## Removing Docker from a Windows host

Microsoft's page cleans a host in order (from Microsoft's docs), in an elevated PowerShell:

```text
docker swarm leave --force
docker ps --quiet | ForEach-Object {docker stop $_}
docker system prune --volumes --all
```

`docker swarm leave --force` also "will automatically stop and remove services and overlay networks"; the second line stops every running container; the third removes the stopped containers, unused networks, all unused images, the build cache and unused anonymous volumes. Named volumes stay, until the data root goes below. Then uninstall the Engine: Docker Desktop from **Settings** > **Apps**, or, for a static install, `Stop-Service docker`, `dockerd --unregister-service` and the program folder. Then the leftovers:

```text
Get-HNSNetwork | Remove-HNSNetwork
Remove-Item "C:\ProgramData\Docker" -Recurse
```

- `Get-HNSNetwork | Remove-HNSNetwork` removes the networks HNS keeps, such as `nat`, so "their configuration won't remain on your system after Docker is gone". The cmdlets come from the HNS module in the previous lesson's resources.
- `Remove-Item "C:\ProgramData\Docker" -Recurse` deletes the data root: every image layer, container and volume left.

The page also lists removing the Windows features, `Remove-WindowsFeature Containers` and optionally `Remove-WindowsFeature Hyper-V`, with a warning: "Before disabling the Hyper-V feature, make sure there are no other virtualized components on your system that require Hyper-V." Then `Restart-Computer -Force`. The page's uninstall step for Windows Server uses `Uninstall-Package -Name docker -ProviderName DockerMsftProvider`, a package provider for Windows Server 2016 installs.

```quiz
id: per-user
question: "A developer installed Docker Desktop per-user on Windows 11 Pro and cannot find Switch to Windows containers. Why?"
options:
  - text: "Windows containers need the all-users installation"
    correct: true
  - text: "Windows 11 Pro cannot run Windows containers"
    why: "Pro and Enterprise can; Home cannot."
  - text: "The WSL 2 backend must be replaced by Hyper-V first"
    why: "The backend is for Linux containers; the Windows engine is separate."
  - text: "The switch only exists in docker desktop engine use"
    why: "The menu item and the CLI command both exist, in an all-users install."
explain: "Desktop's install page: Windows containers are only supported in all-users installation mode, which installs com.docker.service, the privileged service they need."
```

```quiz
id: engine-log
question: "The Windows Server Engine will not start. Where are its messages?"
options:
  - text: "In the Application event log, source Docker, read with Get-EventLog"
    correct: true
  - text: "In journalctl -u docker"
    why: "Windows has no journal; the Engine writes to the event log."
  - text: "In C:\\ProgramData\\Docker\\dockerd.log"
    why: "Only if you run dockerd by hand with its output sent to a file."
  - text: "In docker logs"
    why: "That shows a container's output, and needs a running Engine."
explain: "Microsoft's troubleshooting page: the Engine logs to the Application event log; Get-EventLog -LogName Application -Source Docker reads it, and -D adds debug entries."
```

```quiz
id: mixed-swarm
question: "A mixed swarm has two Linux and two Windows nodes. A service is created from mcr.microsoft.com/windows/servercore:ltsc2022 with no constraints. Where do its tasks run?"
options:
  - text: "Only on the Windows nodes, because the service's placement gets the image's windows/amd64 platform"
    correct: true
  - text: "On any node, and fail on the Linux ones"
    why: "The scheduler matches the image's platforms before it assigns a task."
  - text: "Nowhere until a node.labels.os constraint is added"
    why: "Labels are one way to constrain, but the platform match already applies."
  - text: "Only on managers"
    why: "Workers run tasks too unless a constraint says otherwise."
explain: "docker service create copies the image index's platforms into Placement.Platforms. A multi-OS image lists both, and then only a constraint such as node.platform.os==windows keeps it on Windows."
```

```quiz
id: sc-powershell
question: "In Windows PowerShell, `sc config docker binpath= ...` does not change the service. What happened?"
options:
  - text: "In Windows PowerShell, sc is an alias for Set-Content; use sc.exe or cmd.exe"
    correct: true
  - text: "binpath= must not have a space after it"
    why: "sc requires the space after the equals sign."
  - text: "The service must be deleted and registered again"
    why: "sc config changes it in place."
  - text: "Only daemon.json can change the Engine's flags"
    why: "Flags on the service command line work too, as long as they do not conflict with daemon.json."
explain: "Microsoft's page says to run sc config in cmd.exe, not PowerShell. sc.exe with its extension works in both."
```

```command
id: platform-constraint
question: "Give the docker service create option that keeps a service on Windows nodes by the OS each node reports, with no node labels."
accept:
  - --constraint node.platform.os==windows
  - --constraint 'node.platform.os==windows'
  - --constraint "node.platform.os==windows"
  - --constraint 'node.platform.os == windows'
  - --constraint "node.platform.os == windows"
pattern: '^--constraint[ =](node\.platform\.os ?== ?windows|''node\.platform\.os ?== ?windows''|"node\.platform\.os ?== ?windows")$'
placeholder: --constraint …
```

```checklist
id: try-windows-engine
title: A Windows Engine of your own
intro: "On Windows 11 Pro or Enterprise with Docker Desktop installed for all users, or on a Windows Server 2022 or 2025 VM, in an elevated PowerShell."
items:
  - id: switch
    text: "On Desktop, run `& $Env:ProgramFiles\\Docker\\Docker\\DockerCli.exe -SwitchDaemon`, then `docker version --format '{{.Server.Os}}'` and see `windows`."
  - id: engines
    text: "On Desktop, run `docker desktop engine ls` and note the engine names."
  - id: server-install
    text: "On Server, install the Containers feature, expand the static zip into Program Files, run `dockerd --register-service` and `Start-Service docker`."
  - id: service
    text: "Run `sc.exe qc docker` and find `--run-service` and `LocalSystem`."
  - id: hello
    text: "Run `docker run --rm hello-world:nanoserver`."
  - id: events
    text: "Run `Get-EventLog -LogName Application -Source Docker -Newest 20` and match the entries to what you just did."
  - id: validate
    text: "Write a `daemon.json` with `\"group\": \"docker\"`, check it with `dockerd --validate --config-file C:\\ProgramData\\Docker\\config\\daemon.json`, then `Restart-Service docker`."
  - id: switch-back
    text: "On Desktop, switch back to Linux containers, and see that `docker images` shows the other engine's images."
```

```mistakes Common mistakes
- **Installing Docker Desktop per-user and expecting Windows containers.** They need the all-users install.
- **Adding people to docker-users casually.** With Windows containers enabled, they can become administrators on the host.
- **Looking for docker compose or buildx on Windows Server.** The static zip has only docker.exe and dockerd.exe; install the plugins yourself.
- **Copying a daemon.json example with a trailing comma.** The Engine will not start; check with `dockerd --validate`.
- **Running `sc config` in PowerShell.** `sc` is Set-Content there; use `sc.exe`.
- **Relying on `docker logs` for a Windows service.** It logs to ETW, the event log or files; wrap it with Log Monitor.
- **Expecting a multi-OS image's service to stay on Windows nodes.** Add `node.platform.os==windows`.
```
