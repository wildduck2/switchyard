---
id: install-and-settings
title: Install and settings
summary: "Install Docker Desktop on Mac, Windows and Linux from the installer or the command line, with the flags an administrator uses. Start, stop and check it from the terminal with the docker desktop command, and find where its settings are stored. Size its VM's CPUs, memory, swap and disk, read the disk image's real size against its apparent size, reclaim space, and let Resource Saver stop the VM when it is idle. Then keep it updated, and know what signing in and uninstalling do."
minutes: 25
objectives:
  - Install Docker Desktop on Mac, Windows and Linux, interactively or from the command line
  - Start, stop, restart and check Docker Desktop with the docker desktop command
  - Find settings-store.json and the Engine's daemon.json, and know which settings live where
  - Size the VM's CPUs, memory, swap and disk, and reclaim disk space
  - Configure Resource Saver, and explain how it differs on WSL 2
sources:
  - title: Change your Docker Desktop settings
    url: https://docs.docker.com/desktop/settings-and-maintenance/settings/
  - title: Install Docker Desktop on Mac
    url: https://docs.docker.com/desktop/setup/install/mac-install/
  - title: Install Docker Desktop on Windows
    url: https://docs.docker.com/desktop/setup/install/windows-install/
  - title: Install Docker Desktop on Linux
    url: https://docs.docker.com/desktop/setup/install/linux/
  - title: Install Docker Desktop on Ubuntu
    url: https://docs.docker.com/desktop/setup/install/linux/ubuntu/
  - title: Docker Desktop CLI
    url: https://docs.docker.com/desktop/features/desktop-cli/
  - title: Resource Saver mode
    url: https://docs.docker.com/desktop/use-desktop/resource-saver/
  - title: FAQs for Docker Desktop for Mac
    url: https://docs.docker.com/desktop/troubleshoot-and-support/faqs/macfaqs/
  - title: Sign in to Docker Desktop
    url: https://docs.docker.com/desktop/setup/sign-in/
  - title: FAQs on Docker Desktop releases
    url: https://docs.docker.com/desktop/troubleshoot-and-support/faqs/releases/
  - title: Uninstall Docker Desktop
    url: https://docs.docker.com/desktop/uninstall/
resources:
  - title: Docker Desktop release notes
    url: https://docs.docker.com/desktop/release-notes/
    kind: reference
    note: "Every version with its changes, known issues, download links and checksums."
  - title: Settings Management
    url: https://docs.docker.com/enterprise/security/hardened-desktop/settings-management/
    kind: docs
    note: "How an organization sets and locks these settings for everyone with admin-settings.json or the Admin Console."
  - title: Docker Subscription Service Agreement
    url: https://www.docker.com/legal/docker-subscription-service-agreement
    kind: reference
    note: "The terms you accept on first start, including who needs a paid subscription."
---

## Who may use it for free

Docker Desktop asks you to accept the Docker Subscription Service Agreement on its first start, and does not run until you do. It is free for personal use, education, non-commercial open source projects and small businesses, meaning fewer than 250 employees **and** less than $10 million in annual revenue. Larger companies and government entities need a paid subscription, Pro, Team or Business. Docker Engine on its own, installed as in [[engine-administration]], has no such terms.

## Installing on a Mac

A Mac needs one of the three most recent major macOS releases and at least 4 GB of RAM. Apple silicon and Intel Macs have separate downloads, both named `Docker.dmg`. On Apple silicon, Rosetta 2 is recommended, since a few optional command-line tools still need it:

```console
$ softwareupdate --install-rosetta
```

To install interactively, open `Docker.dmg`, drag Docker to **Applications** and start it. After the agreement, the installer offers **Use recommended settings (Requires password)**, or **Use advanced settings**, where you choose where the CLI tools go and whether to create `/var/run/docker.sock`, as the architecture lesson described.

To install from a terminal, which is how scripts and administrators do it:

```console
$ sudo hdiutil attach Docker.dmg
$ sudo /Volumes/Docker/Docker.app/Contents/MacOS/install
$ sudo hdiutil detach /Volumes/Docker
```

`hdiutil attach` mounts the disk image at `/Volumes/Docker`, `install` copies the app to `/Applications/Docker.app`, and `hdiutil detach` unmounts the image. `install` can take several minutes, because macOS checks an app the first time it runs. It accepts flags:

| Flag | What it does |
| --- | --- |
| `--accept-license` | Accepts the agreement now, so the user is not asked on first start. |
| `--user=<username>` | Makes the privileged changes during the install: removes an old `com.docker.vmnetd`, creates the links and checks that `localhost` resolves to `127.0.0.1`. The user is then not asked for a password on first start, but only that user can run Docker Desktop on the machine. `ls /Users` lists the user names. |
| `--allowed-org=<org name>` | Requires signing in to an account in that Docker organization. |
| `--admin-settings='…'` | Writes an `admin-settings.json` that locks settings, for example `--admin-settings="{'configurationFileVersion': 2, 'enhancedContainerIsolation': {'value': true, 'locked': false}}"`. It needs `--allowed-org`. |
| `--proxy-http-mode=system\|manual` | Uses the Mac's proxy (`system`, the default) or the ones given next (`manual`). |
| `--override-proxy-http=<URL>`, `--override-proxy-https=<URL>`, `--override-proxy-exclude=<hosts>` | The proxies for HTTP and HTTPS, and a comma-separated list of hosts and domains that bypass them, in `manual` mode. |
| `--override-proxy-pac=<URL>`, `--override-proxy-embedded-pac=<script>` | A PAC file's URL, or a PAC script given inline, which wins over the URL, in `manual` mode. |

Fleets managed with MDM use the separate PKG installer. The docs also ask you to quit tools that call Docker in the background, such as editors, terminals and agents, before installing or updating.

## Installing on Windows

Windows 10 22H2 (build 19045) or Windows 11 23H2 (build 22631) or later, in the Enterprise, Pro or Education edition, with a 64-bit CPU that has Second Level Address Translation (SLAT), 8 GB of RAM, and hardware virtualization turned on in the BIOS or UEFI. The WSL 2 backend needs WSL 2.1.5 or later: `wsl --version` shows it, and `wsl --install` or `wsl --update` installs or updates it. If `wsl --version` prints no version details, you have the old inbox WSL, which must be updated.

The installer, `Docker Desktop Installer.exe`, installs per user by default. From a terminal:

```console
$ "Docker Desktop Installer.exe" install --user
$ "Docker Desktop Installer.exe" install
```

The first line installs for the current user into `%LOCALAPPDATA%\Programs\DockerDesktop`, without administrator rights. The second, run as an administrator, installs for all users into `C:\Program Files\Docker\Docker`. From PowerShell, flags go through `-ArgumentList`, and `-Wait` waits for the installer to finish:

```powershell
Start-Process 'Docker Desktop Installer.exe' -Wait -ArgumentList 'install', '--user'
```

The Windows installer takes the Mac's proxy flags, `--accept-license`, `--allowed-org` and `--admin-settings`, and more:

| Flag | What it does |
| --- | --- |
| `--quiet` | Prints nothing while installing. |
| `--installation-dir=<path>` | Installs somewhere other than `C:\Program Files\Docker\Docker`. |
| `--backend=wsl-2\|hyper-v\|windows` | The default backend: `wsl-2` (the default), `hyper-v`, or `windows` for Windows containers. |
| `--always-run-service` | Starts `com.docker.service` and sets it to start automatically, so users without administrator rights can use Hyper-V and Windows containers. |
| `--no-windows-containers` | Turns the Windows containers integration off, for security. |
| `--proxy-enable-kerberosntlm` | Turns on Kerberos and NTLM proxy authentication (Docker Desktop 4.32 and later, Business subscription). |
| `--hyper-v-default-data-root=<path>`, `--wsl-default-data-root=<path>`, `--windows-containers-default-data-root=<path>` | Where the Hyper-V disk, the WSL distribution's disk and Windows containers' data go. |

In an all-users install, a user who is not the administrator who installed it must be in the `docker-users` group to use Hyper-V or Windows containers. An administrator adds them:

```console
$ net localgroup docker-users <user> /add
```

As the architecture lesson explained, that membership is as powerful as administrator rights. Linux containers on WSL 2 do not need it.

## Installing on Linux

Docker Desktop for Linux supports Ubuntu, Debian, RHEL and Fedora on x86_64, the current and previous LTS releases and the latest one, with an experimental package for Arch. The machine needs a 64-bit kernel, KVM virtualization, QEMU 5.2 or later, systemd, at least 4 GB of RAM, and GNOME, KDE or MATE. Nested virtualization, a Linux VM running Docker Desktop, is not supported.

Check KVM before installing:

```console
$ lsmod | grep kvm
$ ls -al /dev/kvm
$ sudo usermod -aG kvm $USER
```

`lsmod | grep kvm` lists the loaded KVM modules: `kvm` and `kvm_intel` or `kvm_amd`. `ls -al /dev/kvm` shows who may use the device, and `usermod -aG kvm $USER` adds you to its group; sign out and in again for that to apply.

On Ubuntu, set up Docker's `apt` repository as for the Engine, download the `.deb` package, and install it:

```console
$ sudo apt-get update
$ sudo apt install ./docker-desktop-amd64.deb
```

At the end, `apt` prints a notice that starts `N: Download is performed unsandboxed as root`, because it installed a file it could not open as its `_apt` user. It is harmless. Docker Desktop runs as a systemd **user** service, so it is started, enabled at login and stopped without `sudo`:

```console
$ systemctl --user start docker-desktop
$ systemctl --user enable docker-desktop
$ systemctl --user stop docker-desktop
```

Credentials on Linux are kept by `pass`, which encrypts them with a GPG key. Create a key with `gpg --generate-key`, then give its ID to `pass init`, for example `pass init 3ABCD1234EF56G78`. Until then, `docker login` cannot store a password.

## Starting and stopping from the terminal

The `docker desktop` command, a CLI plugin, controls Docker Desktop itself rather than the Engine:

```console
$ docker desktop --help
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
$ docker desktop version
Docker Desktop CLI plugin version: v0.4.2
```

`version` prints the plugin's version, not Docker Desktop's; `docker version` shows that. `status` tells you whether the VM and the Engine are up, as a table or as JSON:

```console
$ docker desktop status
Name                Value
Status              running
SessionID           436441c2-8c8d-4ca0-93cd-2b19bec66f18
$ docker desktop status --format json
{
    "SessionID": "436441c2-8c8d-4ca0-93cd-2b19bec66f18",
    "Status": "running"
}
```

`Status` is `running` here. `SessionID` identifies this run of Docker Desktop and changes at every start. A script waits for Docker Desktop by reading `Status` from the JSON, rather than parsing the table.

`start`, `stop` and `restart` share their options:

```console
$ docker desktop stop --help
Usage:  docker desktop stop

Stop Docker Desktop

Options:
  -d, --detach            Do not synchronously wait for the requested
                          operation to complete.
      --force             Force Docker Desktop to stop
      --timeout seconds   Terminate the running command after the
                          specified timeout with a non-zero exit code. A
                          value of zero (the default) or -1 means no timeout.
```

- **Without `-d`**, the command waits until Docker Desktop has stopped, or started, which is what a script wants before its next step. **`-d`** returns at once.
- **`--timeout 60`** gives up after 60 seconds with a non-zero exit code, so a stuck start fails a CI job instead of hanging it. By default there is no timeout.
- **`--force`**, on `stop` only, stops Docker Desktop even when it does not stop cleanly.

The other commands, `diagnose`, `logs`, `kubernetes`, `enable` and `update`, come up in later lessons. Each needs a minimum Docker Desktop version: `diagnose` needs 4.60 and `kubernetes` 4.44.

## Where the settings are stored

**Settings**, the gear in the dashboard or **Settings** in the Docker menu, writes to a file named `settings-store.json`:

| Platform | Path |
| --- | --- |
| Mac | `~/Library/Group Containers/group.com.docker/settings-store.json` |
| Windows | `C:\Users\[USERNAME]\AppData\Roaming\Docker\settings-store.json` |
| Linux | `~/.docker/desktop/settings-store.json` |

On a Mac, macOS protects that folder, and a terminal that has not been given **Full Disk Access** cannot open it:

```console
$ ls ~/Library/Group\ Containers/group.com.docker/
ls: ~/Library/Group Containers/group.com.docker/: Operation not permitted
```

`Operation not permitted` rather than `Permission denied` is the giveaway: the folder's own permissions would allow it, and macOS's TCC is refusing the process. Grant the terminal **Full Disk Access** in **System Settings > Privacy & Security** and the same command works:

```console
$ ls ~/Library/Group\ Containers/group.com.docker/
analyticsmonitor.dat
features-overrides.json
Library
marlin.dat
reports.log
settings-store.json
unleash-v2-docker-desktop.json
userId
wc.dat
```

`settings-store.json` is the one to read. The rest is Docker Desktop's own bookkeeping — telemetry state, a feature-flag cache, an installation identifier — and none of it is meant to be edited by hand. Edit settings in the dashboard, or through Settings Management, and treat this folder as read-only when you are diagnosing.

The Engine's own settings are separate. **Settings > Docker Engine** edits `$HOME/.docker/daemon.json`, which Docker Desktop passes to `dockerd` in the VM. On this Mac it holds the defaults Docker Desktop writes:

```console
$ cat ~/.docker/daemon.json
{
  "builder": {
    "gc": {
      "defaultKeepStorage": "20GB",
      "enabled": true
    }
  },
  "experimental": false
}
```

- **`builder.gc.enabled: true`** turns on garbage collection of the build cache.
- **`defaultKeepStorage: "20GB"`** is how much build cache it keeps before removing the oldest.
- **`experimental: false`** leaves the Engine's experimental features off.

Any key from the `dockerd` reference works here, as [[engine-administration]] showed; **Apply & restart** restarts the Engine to load it. Settings that belong to the VM, such as memory, are not in `daemon.json`, and Engine settings such as `registry-mirrors` are not in `settings-store.json`. An organization can lock both through Settings Management.

## Resources: CPUs, memory, swap and disk

**Settings > Resources > Advanced** sizes the VM on Mac, Linux and Windows with Hyper-V:

| Setting | Default | What it sets |
| --- | --- | --- |
| **CPU limit** | | How many CPUs the VM gets. |
| **Memory limit** | half of the host's memory | The VM's RAM. |
| **Swap** | 1 GB | The VM's swap file. |
| **Disk usage limit** | | The most disk space the Engine may use. |
| **Disk image location** | | Where the disk image file lives. |
| **Resource Saver** | on | Stops the VM when idle, covered below. |

The first lesson's boot log shows these values in use: `will use 2048 MiB of memory` and `will use 4 (out of a maximum 64) CPUs`, and `docker info` reports the result as `CPUs: 4` and `Total Memory: 1.926GiB`. A container that is killed for memory, or a build that crawls, often only needs a bigger VM. On WSL 2 these settings are absent: limits go in `.wslconfig`.

## The disk image

Everything the Engine stores, images, containers, volumes and build cache, lives in one file on the host. On a Mac it is `~/Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw`. It is a sparse file: its size is the most it may grow to, and only the blocks that were written take space. Different tools show different sizes:

```console
$ cd ~/Library/Containers/com.docker.docker/Data/vms/0/data
$ ls -klsh Docker.raw
14584644 -rw-r--r--@ 1 <user>  staff   228G Sep 29 00:09 Docker.raw
$ du -h Docker.raw
 14G	Docker.raw
$ du -A -h Docker.raw
228G	Docker.raw
```

- **`ls -klsh`**: `-s` prints the blocks in use first, `-k` counts them in kilobytes, and `-h` makes the size column readable. The first number, `14584644` KB, about 14 GB, is the real use. The size column, `228G`, is the maximum.
- **`du -h`** counts the blocks in use, `14G`.
- **`du -A -h`** counts the apparent size, `228G`, like Finder and many backup tools do.

So the file does not use 228 GB. `docker system df` shows what the Engine keeps inside it:

```console
$ docker system df
TYPE            TOTAL     ACTIVE    SIZE      RECLAIMABLE
Images          16        14        6.69GB    1.116GB (16%)
Containers      18        10        1.488GB   37.6MB (2%)
Local Volumes   19        16        4.396GB   712.8MB (16%)
Build Cache     0         0         0B        0B
```

`RECLAIMABLE` is what pruning would free: images and volumes no container uses, and stopped containers. `docker system prune` removes stopped containers, unused networks, dangling images and the build cache, and a `Docker.raw` gives the space back to the Mac within seconds. Deleting files inside a running container does not shrink the file. To reclaim that space at any time, the docs give a privileged container that trims the disk:

```console
$ docker run --privileged --pid=host docker/desktop-reclaim-space
```

To make room on the host, you can also move the disk image or lower its maximum:

- **Move it** in **Settings > Resources > Advanced > Disk image location**, with **Browse**, then **Apply**. Never move it in Finder or Explorer: Docker Desktop loses track of it.
- **Lower the maximum** with the **Disk image size** slider. That **deletes** the current disk image, and with it every image, container and volume. Back up first, as the last lesson of this module shows.

On Linux the file is `~/.docker/desktop/vms/0/data/Docker.raw`. On Windows it is a `.vhdx` file: `docker_data.vhdx` under `%LOCALAPPDATA%\Docker\wsl\disk` for WSL 2, and `DockerDesktop.vhdx` for Hyper-V and Docker VMM. **Include VM in Time Machine backups**, a Mac setting that is off by default, decides whether Time Machine copies the file.

```quiz
id: sparse-size
question: "Finder shows Docker.raw as 228 GB, and `du -h Docker.raw` says 14G. How much space does it use on the Mac?"
options:
  - text: "About 14 GB; 228 GB is the most the sparse file may grow to"
    correct: true
  - "228 GB, because Finder reads the real size"
  - "242 GB, both added together"
  - "Nothing until Docker Desktop stops"
explain: "A sparse file only takes the blocks that were written. du counts those; Finder and `du -A` show the apparent size, which is the disk image's maximum."
```

```quiz
id: shrink-max
question: "You lower the Disk image size slider to free space. What happens to your images and volumes?"
options:
  - text: "They are deleted, because the current disk image is deleted"
    correct: true
  - "They are moved into a smaller disk image"
  - "Only unused ones are removed"
  - "Nothing; only the maximum changes"
explain: "The FAQ warns that reducing the maximum size deletes the disk image file and all containers and images in it. Prune, or back up and restore, instead."
```

## Resource Saver

An idle VM still holds its memory. Resource Saver, on by default, stops the VM when no containers have run for a while, 5 minutes by default, and saves 2 GB or more of the host's memory. The idle time is set in **Settings > Resources > Advanced**. Any other value longer than 30 seconds goes in `settings-store.json` as `autoPauseTimeoutSeconds`, and takes effect without a restart.

While it is active:

- A moon icon shows on the dashboard's status bar and on the Docker icon in the menu bar or system tray.
- Commands that do not run containers, such as `docker image ls` or `docker volume ls`, may be answered without waking the VM.
- A command that needs the VM, such as `docker run`, wakes it, and takes about 3 to 10 seconds longer: faster on Mac and Linux, slower on Windows with Hyper-V. Later commands run at normal speed.
- The older **Pause** in the Docker menu is not available: Resource Saver has already stopped the VM, which saves more than pausing it.

On Windows with WSL 2, Docker Desktop does not own the VM, which every WSL distribution shares. Resource Saver only pauses the Engine inside the `docker-desktop` distribution: it saves CPU but no memory, and waking is immediate. Any enabled WSL integration counts as activity, so with integration on, Resource Saver never starts. WSL's `autoMemoryReclaim` is the way to save memory there.

```quiz
id: saver-wsl
question: "On Windows with WSL 2 and WSL integration enabled for Ubuntu, Resource Saver never shows its moon icon. Why?"
options:
  - text: "Docker Desktop treats any enabled WSL integration as activity, so it never enters Resource Saver"
    correct: true
  - "Resource Saver is not available on Windows"
  - "The idle timer must be set above 30 minutes on WSL"
  - "Resource Saver only works with the Hyper-V backend"
explain: "The docs note that WSL integration counts as ongoing activity. And even when Resource Saver does start on WSL, it only pauses the Engine, so it saves CPU and not memory."
```

## Other General settings

**Settings > General** holds settings you will meet elsewhere in this module and the course:

| Setting | Default | What it does |
| --- | --- | --- |
| **Start Docker Desktop when you sign in to your computer** | off | Starts it at login. |
| **Use containerd for pulling and storing images** | on | The containerd image store, covered in the features lesson. |
| **Choose Virtual Machine Manager (VMM)** | | Apple Virtualization framework or Docker VMM on Mac; WSL 2, Hyper-V or Docker VMM on Windows. |
| **Choose file sharing implementation** | VirtioFS | VirtioFS or gRPC FUSE on Mac, covered in the next lesson. |
| **Use Rosetta for x86_64/amd64 emulation on Apple Silicon** | off | Speeds up `linux/amd64` containers with Rosetta; needs the Apple Virtualization framework. |
| **Include VM in Time Machine backups** | off | Lets Time Machine copy the disk image. |
| **Use Enhanced Container Isolation** | off | Needs sign-in and Docker Business; see [[engine-hardening]]. |
| **Send usage statistics** | on | Sends diagnostics, crash reports and usage data to Docker. |
| **Enable Docker Scout image analysis** | on | Adds a **Start analysis** button to images. |
| **Enable background SBOM indexing** | off | Analyzes every image you build or pull. |
| **Automatically check configuration** | | Warns when another app changed Docker Desktop's configuration, and offers to restore it. |

## Updates

A new Docker Desktop version comes out every week, sometimes rolled out over a few days. **Settings > Software updates** has **Automatically check for updates** (on) and **Always download updates** (off). From the terminal:

```console
$ docker desktop update --help
Usage:  docker desktop update

Manage Docker Desktop updates

Options:
  -k, --check-only   Check for updates without applying them
  -q, --quiet        Quietly check and apply updates
```

`docker desktop update -k` only reports whether an update exists; `docker desktop update -q` installs one without prompts. An update replaces the app and its VM image, `desktop.img`, but keeps `Docker.raw`, so your images and volumes stay. An organization that wants everyone on the same version manages it with its endpoint management software.

## Signing in and uninstalling

Signing in with a Docker account unlocks features tied to a subscription, such as Enhanced Container Isolation or synchronized file shares, and raises Docker Hub's pull limits. Docker Desktop signs you out automatically after 90 days, or after 30 days of inactivity.

Uninstalling **destroys** every container, image and volume on the machine. Back up first, as the last lesson shows. Then:

- **Mac**: **Troubleshoot > Uninstall** in the dashboard, or `/Applications/Docker.app/Contents/MacOS/uninstall`, then move the app to the Trash. An `operation not permitted` error on `.com.apple.containermanagerd.metadata.plist` can be ignored. Leftovers: `rm -rf ~/Library/Group\ Containers/group.com.docker` and `rm -rf ~/.docker`.
- **Windows**: **Settings > Apps > Apps & features**, or `Start-Process 'Docker Desktop Installer.exe' -Wait uninstall`. Leftovers are in `C:\ProgramData\Docker`, `C:\ProgramData\DockerDesktop`, `C:\Program Files\Docker`, the user's `AppData\Local\Docker`, `AppData\Roaming\Docker` and `AppData\Roaming\Docker Desktop`, and `.docker`.
- **Ubuntu**: `sudo apt remove docker-desktop`, then `rm -r $HOME/.docker/desktop` and `sudo rm /usr/local/bin/com.docker.cli`.

Removing `~/.docker` also removes the CLI's `config.json`. If you keep the CLI, check that it does not still name Docker Desktop's credential helper in `credsStore` or its context in `currentContext`.

```command
id: wait-start
question: "In a CI script on a Mac runner, start Docker Desktop, wait until it is up, and fail if that takes more than 120 seconds."
accept:
  - docker desktop start --timeout 120
  - docker desktop start --timeout=120
pattern: '^docker desktop start --timeout[ =]120$'
placeholder: docker desktop …
```

```command
id: check-update
question: "Check whether a Docker Desktop update is available, without installing it."
accept:
  - docker desktop update --check-only
  - docker desktop update -k
pattern: '^docker desktop update (--check-only|-k)$'
placeholder: docker desktop …
```

## Practice

```checklist
id: size-your-desktop
title: Size and tidy your Docker Desktop
intro: "On the machine that runs Docker Desktop, not in the sandbox."
items:
  - id: status
    text: "Run `docker desktop status --format json` and read `Status`."
  - id: resources
    text: "Open Settings > Resources and write down the CPUs, memory, swap and disk image location; compare them with `docker info`."
  - id: daemon
    text: "Open Settings > Docker Engine, and find the same keys in `~/.docker/daemon.json` (or `%USERPROFILE%\\.docker\\daemon.json`)."
  - id: disk
    text: "Find the disk image and compare its real size (`du -h` on Mac and Linux, the file's Properties on Windows) with its maximum."
  - id: df
    text: "Run `docker system df`, then prune what you no longer need and watch the disk image's real size drop."
  - id: saver
    text: "Check that Resource Saver is on, wait for the moon icon, and time the next `docker run --rm hello-world`."
```

```mistakes Common mistakes
- **Believing Finder about Docker.raw.** It shows the maximum of a sparse file; `du -h` shows the real use.
- **Moving the disk image by hand.** Use Disk image location in Settings, or Docker Desktop loses it.
- **Lowering the disk image size to free space.** It deletes every image, container and volume.
- **Putting VM settings in daemon.json.** Memory and CPUs are Docker Desktop settings; daemon.json only configures dockerd.
- **Expecting Resource Saver to save memory on WSL 2.** It only pauses the Engine there.
- **Using `--user` on a shared Mac.** Only that user can run Docker Desktop afterwards.
- **Uninstalling without a backup.** Uninstalling destroys every container, image and volume.
```
