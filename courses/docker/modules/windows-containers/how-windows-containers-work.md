---
id: how-windows-containers-work
title: How Windows containers work
summary: "A Windows container is a group of Windows processes that share a Windows kernel, the way a Linux container shares a Linux kernel. The docker command, the API, the registries and the image format are the same, but everything under dockerd is different: the Host Compute Service instead of runc, the Host Network Service and a Hyper-V switch instead of a bridge and iptables, windowsfilter instead of overlay2. Pull a real Nano Server image onto this lesson's Linux node, read its index, config and layers, see exactly why a Linux Engine cannot start it, and take its file system apart."
minutes: 24
objectives:
  - Explain what a Windows container shares with its host and what its image carries
  - Name the components under dockerd on Windows and their Linux counterparts
  - Pull and inspect a Windows image from a Linux Engine, and explain why it cannot run there
  - Read the layout of a Windows layer, its Files and UtilityVM folders and its Windows file metadata
sources:
  - title: Windows and containers
    url: https://learn.microsoft.com/en-us/virtualization/windowscontainers/about/
  - title: Containers vs. virtual machines
    url: https://learn.microsoft.com/en-us/virtualization/windowscontainers/about/containers-vs-vm
  - title: Container platform tools on Windows
    url: https://learn.microsoft.com/en-us/virtualization/windowscontainers/deploy-containers/containerd
  - title: Windows container networking
    url: https://learn.microsoft.com/en-us/virtualization/windowscontainers/container-networking/architecture
  - title: Container storage overview
    url: https://learn.microsoft.com/en-us/virtualization/windowscontainers/manage-containers/container-storage
  - title: dockerd
    url: https://docs.docker.com/reference/cli/dockerd/
resources:
  - title: hcsshim
    url: https://github.com/microsoft/hcsshim
    kind: tool
    note: "The Go wrapper around the Host Compute Service, the base of runhcs and of containerd's Windows shim."
  - title: go-winio backuptar
    url: https://github.com/microsoft/go-winio/tree/main/backuptar
    kind: tool
    note: "The code that writes and reads Windows file metadata, such as MSWINDOWS.rawsd, in a layer's tar headers."
  - title: Windows-Containers on GitHub
    url: https://github.com/microsoft/Windows-Containers
    kind: docs
    note: "The Windows containers product team's repository: issues, roadmap and helper scripts."
---

## A container on a Windows kernel

A Linux container is a group of Linux processes that share the host's Linux kernel. A Windows container is the same idea on Windows: Windows processes that share a Windows kernel, each group with its own view of the file system, the registry, the network and the process list.

Microsoft's overview puts it this way (from Microsoft's docs): the kernel "doesn't provide all of the APIs and services an app needs to run. Most of these APIs and services come from system files (libraries) that run above the kernel in user mode. Because a container is isolated from the host's user mode environment, the container needs its own copy of these user mode system files. These files are packaged into something known as a base image."

So a Windows image carries Windows' user mode, from `cmd.exe` to the registry, and borrows the kernel from whatever runs it. That has two consequences you will meet in this module:

- **A Windows container needs a Windows kernel.** Docker Desktop on a Mac, a Linux server or the Linux VM Docker Desktop runs on Windows cannot start one. Only Windows can, either on its own kernel (process isolation) or in a small Hyper-V VM with a Windows kernel of the right version (Hyper-V isolation), the subject of the isolation lesson.
- **The kernel and the user mode must fit together.** Windows ships its kernel and user mode as a matched pair, so a container's Windows version must match its host's far more strictly than a Linux distribution must match a Linux kernel. The base images lesson covers the rules.

Everything above the kernel stays the same: the `docker` command, the Engine API, image names, registries, tags, digests and the OCI image format. That is why this lesson can do a surprising amount on a Linux node.

## The stack under dockerd

```diagram windows-stack
```

On Linux, `dockerd` asks containerd to start a container, and containerd runs `runc`, which asks the Linux kernel for namespaces and cgroups. On Windows, Microsoft's docs describe a different path (from Microsoft's docs): "When we started working with Docker to support Windows containers, we built directly on the HCS (Host Compute Service)."

| Job | Linux | Windows |
| --- | --- | --- |
| Create and run containers | `runc`, called by containerd | the Host Compute Service (HCS), called through `hcsshim` or containerd's `runhcs` shim |
| Isolate a group of processes | namespaces | namespaces for the file system, registry, network ports, process IDs and the Object Manager |
| Limit resources | cgroups | job objects, and the utility VM's size under Hyper-V isolation |
| Networking | a Linux bridge, veth pairs and iptables | the Host Network Service (HNS), a Hyper-V virtual switch per network and WinNAT |
| Layers | overlay2 or a containerd snapshotter | `windowsfilter`, on NTFS only |
| Data root | `/var/lib/docker` | `C:\ProgramData\docker` |
| Daemon config | `/etc/docker/daemon.json` | `C:\ProgramData\docker\config\daemon.json` |
| Engine logs | journald or a log file | the Windows Application event log |
| Default shell for `RUN` | `/bin/sh -c` | `cmd /S /C` |
| Default stop timeout | 10 seconds | 30 seconds |

A few of these need a word more:

- **HCS and hcsshim.** The Host Compute Service is a Windows service with a C API. `hcsshim` is Microsoft's Go wrapper around it. `runhcs`, in Microsoft's words, "is a fork of `runc`" that "communicates with the HCS to create and manage containers". The `dockerd` reference lists the two runtimes a Windows Engine can use: `com.docker.hcsshim.v1`, "the built-in runtime that Docker has used since Windows supported was first added", and `io.containerd.runhcs.v1`, which "uses the containerd `runhcs` shim". With `default-runtime` unset, dockerd picks one by whether its `containerd` option is set.
- **HNS.** The Host Network Service creates a Hyper-V virtual switch for each network, the NAT and IP pools, a network namespace per endpoint, and the WinNAT port forwarding rules and firewall rules for published ports. The networking lesson covers it.
- **windowsfilter.** The `dockerd` reference is short about it: "On Windows, the Docker daemon only supports the `windowsfilter` storage driver." Microsoft's storage page adds that layers live in `C:\ProgramData\docker` under the `image` and `windowsfilter` folders and that "Only NTFS is supported for layer storage."
- **The stop timeout.** The `docker run` reference: the default "is 10 seconds for Linux containers, and 30 seconds for Windows containers."

## What this lesson's node is

This lesson's sandbox is a Linux node. `docker info` says so:

```console runnable
$ docker info --format '{{.OSType}}/{{.Architecture}}'
linux/aarch64
```

`.OSType` is the Engine's operating system, `linux` or `windows`, and `.Architecture` is the machine's, here 64-bit Arm. On a Windows Server host the first half would read `windows`. The node on your machine may read `x86_64` instead: it has the architecture of the computer running the sandbox.

Everything that follows only needs a registry, the image format and the Engine's image store, none of which care about the kernel. The last step, starting a process, is where Linux stops.

## Pulling a Windows image on Linux

Microsoft publishes its base images on the Microsoft Artifact Registry, `mcr.microsoft.com`. Try the smallest one, Nano Server from Windows Server 2022, the plain way:

```console runnable
$ docker pull mcr.microsoft.com/windows/nanoserver:ltsc2022
Error response from daemon: no matching manifest for linux/arm64/v8 in the manifest list entries: no match for platform in manifest: not found
```

`docker pull` asks for the Engine's own platform, here `linux/arm64/v8`. The tag points to a manifest list with no entry for it. Look at the list itself:

```console runnable
$ docker buildx imagetools inspect mcr.microsoft.com/windows/nanoserver:ltsc2022
Name:      mcr.microsoft.com/windows/nanoserver:ltsc2022
MediaType: application/vnd.docker.distribution.manifest.list.v2+json
Digest:    sha256:8e17c72fbf586d21e7e5a4edf51d97d05ce2c095cbbd345246c69d151fb3ddb3

Manifests:
  Name:      mcr.microsoft.com/windows/nanoserver:ltsc2022@sha256:87af42244113104b3ce4b5646f9ec1ab6690e6753dd68924e698bdc2132546b3
  MediaType: application/vnd.docker.distribution.manifest.v2+json
  Platform:  windows/amd64
  OSVersion: 10.0.20348.5622
```

`imagetools inspect` reads the registry without pulling anything. Line by line:

- **`MediaType`** is a Docker manifest list, the older twin of an OCI image index. Microsoft still publishes the Docker v2 types.
- **`Digest`** is the list's own digest, the one `docker pull` prints.
- **`Manifests`** has a single entry: this tag is published for one platform only.
- **`Platform: windows/amd64`**. This list has x86-64 only. Windows Server 2025 images also come for 64-bit Arm, but under tags of their own, such as `ltsc2025-arm64`, outside the `ltsc2025` list, as the next lesson shows.
- **`OSVersion: 10.0.20348.5622`** is a field Linux images do not have. It is the `os.version` of the OCI platform: major 10, minor 0, build 20348, which is Windows Server 2022, and revision 5622, the monthly update this image was built from. A Windows host reads it to pick the entry that fits its own build, as the next lesson shows.

Ask for that platform with `--platform`, which `docker pull` accepts as `os/arch`:

```console runnable
$ docker pull --platform windows/amd64 mcr.microsoft.com/windows/nanoserver:ltsc2022
ltsc2022: Pulling from windows/nanoserver
5ccf192ddcd0: Pulling fs layer
5ccf192ddcd0: Download complete
5ccf192ddcd0: Pull complete
Digest: sha256:8e17c72fbf586d21e7e5a4edf51d97d05ce2c095cbbd345246c69d151fb3ddb3
Status: Downloaded newer image for mcr.microsoft.com/windows/nanoserver:ltsc2022
mcr.microsoft.com/windows/nanoserver:ltsc2022
```

The whole image is one layer, `5ccf192ddcd0`, and the pull took 54 seconds on the machine this lesson was written on. The Linux Engine stored it without complaint: an image is files and JSON, and the image store does not run anything.

```console runnable
$ docker image ls mcr.microsoft.com/windows/nanoserver
IMAGE                                           ID             DISK USAGE   CONTENT SIZE   EXTRA
mcr.microsoft.com/windows/nanoserver:ltsc2022   8e17c72fbf58        428MB          121MB
```

With the containerd image store, `CONTENT SIZE` is the compressed blobs from the registry, 121 MB, and `DISK USAGE` adds the layer unpacked into a snapshot, 428 MB in total. The ID is the start of the list's digest.

`EXTRA` is empty here and easy to miss. It carries one-letter flags, and the one you will meet is `U`, **in use**: create a container from this image and the same row grows a `U`, remove the container and it goes again. A container that only exists, never started, is enough. That flag is what `docker image rm` refuses to act on:

```console runnable
$ docker image rm mcr.microsoft.com/windows/nanoserver:ltsc2022
Error response from daemon: conflict: unable to delete mcr.microsoft.com/windows/nanoserver:ltsc2022 (must be forced) - container 9f554592d1f9 is using its referenced image 8e17c72fbf58
```

The message names the container, which is how you find what is holding an image you thought was unused.

The config says what kind of image this is:

```console runnable
$ docker image inspect mcr.microsoft.com/windows/nanoserver:ltsc2022 --format '{{.Os}} {{.OsVersion}} {{.Architecture}} {{.Config.User}} {{json .Config.Cmd}}'
windows 10.0.20348.5622 amd64 ContainerUser ["c:\\windows\\system32\\cmd.exe"]
```

- **`.Os`** is `windows`.
- **`.OsVersion`** is the same `10.0.20348.5622` as in the list, now read from the image config.
- **`.Architecture`** is `amd64`.
- **`.Config.User`** is `ContainerUser`, a Windows account with no administrator rights that Nano Server runs as by default. Server Core has no `User` set, so it runs as `ContainerAdministrator`. The security part of the isolation lesson explains both accounts.
- **`.Config.Cmd`** starts `cmd.exe` from `c:\windows\system32`. `json` prints the backslashes escaped, as JSON must.

## Why it cannot run here

```console runnable
$ docker run --rm mcr.microsoft.com/windows/nanoserver:ltsc2022
WARNING: The requested image's platform (windows/amd64) does not match the detected host platform (linux/arm64/v8) and no specific platform was requested
docker: Error response from daemon: unable to find user ContainerUser: no matching entries in passwd file

Run 'docker run --help' for more information
```

The `WARNING` comes first: the CLI noticed the image's platform is not the Engine's. The Engine then got as far as resolving the user. A Linux Engine resolves a user name through `/etc/passwd` inside the image, and a Windows image has no `/etc/passwd`, so it fails with exit code 125, an error of the Engine before any process started.

Skip the user lookup with a numeric user, `-u 0`, and it goes one step further:

```console runnable
$ docker run --rm -u 0 mcr.microsoft.com/windows/nanoserver:ltsc2022
WARNING: The requested image's platform (windows/amd64) does not match the detected host platform (linux/arm64/v8) and no specific platform was requested
docker: Error response from daemon: failed to create task for container: failed to create shim task: OCI runtime create failed: runc create failed: unable to start container process: error during container init: exec: "c:\\windows\\system32\\cmd.exe": executable file not found in $PATH

Run 'docker run --help' for more information
```

Now containerd, its shim and `runc` all ran, and `runc` tried to execute the command. The path `c:\windows\system32\cmd.exe` means nothing to Linux: there are no drive letters, and `\` is not a separator. Even if the file were found, it is a Windows executable that no Linux kernel can load. This one exits with 127, "command not found". Nothing short of a Windows kernel gets past this point.

## Inside the image

A container can be created, though, and `docker export` writes a container's file system as a tar, which lets you read the image on Linux:

```console runnable
$ mkdir -p /home/learner/lab/win && cd /home/learner/lab/win
$ docker create --name nano mcr.microsoft.com/windows/nanoserver:ltsc2022
d5fa9ea1a99731eab986c0f8dda37374173962052ae2f946772162f6d6842676
WARNING: The requested image's platform (windows/amd64) does not match the detected host platform (linux/arm64/v8) and no specific platform was requested
$ docker export nano -o nano.tar
$ ls -l nano.tar
-rw------- 1 learner learner 303129088 Sep 28 23:35 nano.tar
```

`docker create` made the container, printed its ID and warned about the platform, but started nothing. The tar is 303 MB, the one layer unpacked. Count its top-level entries:

```console runnable
$ tar -tf nano.tar | cut -d/ -f1 | sort | uniq -c
      1 .dockerenv
   2074 Files
   2016 UtilityVM
      4 dev
      5 etc
      1 proc
      1 sys
```

`tar -tf` lists every entry, `cut -d/ -f1` keeps the first path component, and `uniq -c` counts each. Two folders hold nearly everything:

- **`Files`** is the container's `C:` drive.
- **`UtilityVM`** holds the files to boot the small VM that runs this container under Hyper-V isolation.

`.dockerenv`, `dev`, `etc`, `proc` and `sys` were added by the Linux Engine when it created the container: the mount points and files, such as `etc/resolv.conf`, that it prepares for every Linux container. They are not part of the image.

One level deeper:

```console runnable
$ tar -tf nano.tar | cut -d/ -f1-2 | sort | uniq -c | sort -rn | head -8
   2029 Files/Windows
   2015 UtilityVM/Files
     32 Files/Users
     11 Files/ProgramData
      1 sys/
      1 proc/
      1 etc/resolv.conf
      1 etc/mtab
```

The `C:` drive has `Windows`, `Users` and `ProgramData`, as on any Windows machine, and not much else: this is the smallest Windows there is. The two copies of Windows share their files:

```console runnable
$ tar -tvf nano.tar Files/Windows/System32/cmd.exe UtilityVM/Files/Windows/System32/cmd.exe
-rw-r--r-- 0/0    331776 2026-09-05 23:32:51 Files/Windows/System32/cmd.exe
-rw-r--r-- 0/0         0 2026-09-05 23:32:51 UtilityVM/Files/Windows/System32/cmd.exe -> Files/Windows/System32/cmd.exe
```

`cmd.exe` is 331,776 bytes. The utility VM's copy has size 0 and points to the first: it is a hard link, stored once. The node's busybox `tar` prints hard links with `->` like symbolic links, but the line starts with `-`, a regular file, where a symbolic link would start with `l`. Python's `tarfile` confirms the entry's type is a hard link.

The rest of Windows is there too:

```console runnable
$ tar -tf nano.tar | grep -E "^Files/Windows/System32/config/(DEFAULT|SAM|SECURITY|SOFTWARE|SYSTEM)$"
Files/Windows/System32/config/DEFAULT
Files/Windows/System32/config/SAM
Files/Windows/System32/config/SECURITY
Files/Windows/System32/config/SOFTWARE
Files/Windows/System32/config/SYSTEM
$ tar -tf nano.tar | grep -E "^Files/Users/[^/]+/$"
Files/Users/ContainerAdministrator/
Files/Users/ContainerUser/
Files/Users/Default/
Files/Users/Public/
```

- **The registry hives** in `System32\config`: `SOFTWARE` and `SYSTEM` hold the machine's settings, `SAM` and `SECURITY` its accounts. Each container gets its own view of the registry, built from these.
- **The profiles** of the two built-in container accounts, `ContainerAdministrator` and `ContainerUser`, next to `Default` and `Public`.

And the pieces that only a VM needs:

```console runnable
$ tar -tf nano.tar | grep -iE "^(Files/Windows/System32/ntoskrnl.exe|UtilityVM/Files/EFI/.*\.efi|UtilityVM/Files/EFI/Microsoft/Boot/BCD)$"
Files/Windows/System32/ntoskrnl.exe
UtilityVM/Files/EFI/Boot/bootx64.efi
UtilityVM/Files/EFI/Microsoft/Boot/BCD
UtilityVM/Files/EFI/Microsoft/Boot/SecureBootRecovery.efi
UtilityVM/Files/EFI/Microsoft/Boot/bootmgfw.efi
UtilityVM/Files/EFI/Microsoft/Boot/bootmgr.efi
```

`ntoskrnl.exe` is the Windows kernel, and `bootx64.efi`, `bootmgfw.efi` and the `BCD` store are a UEFI boot loader and its configuration. A process-isolated container never uses them: it runs on the host's kernel. They are what a Hyper-V isolated container's utility VM boots.

Remove the container:

```console runnable
$ docker rm -f -v nano
nano
```

## The layer itself

`docker export` shows the result of unpacking. The layer as it travels from the registry is a gzipped tar with more in its headers. `docker image save` writes the image in the OCI layout, blobs and all:

```console runnable
$ docker image save mcr.microsoft.com/windows/nanoserver:ltsc2022 -o nano-image.tar
$ mkdir -p img && tar -xf nano-image.tar -C img
$ tar -tzf img/blobs/sha256/5ccf192ddcd06a1087b3afc5eb6c9d641d765360a4e9e0f1ec1c4b50a0bbfa44 | cut -d/ -f1 | sort | uniq -c
   2074 Files
   2016 UtilityVM
```

The blob named by the layer's digest has only `Files` and `UtilityVM`. Windows keeps file metadata that a tar header has no fields for, so it goes into PAX extended headers, key and value pairs a tar entry can carry. Python's `tarfile` reads them:

```console runnable
$ python3 - <<'EOF'
import tarfile
t = tarfile.open("img/blobs/sha256/5ccf192ddcd06a1087b3afc5eb6c9d641d765360a4e9e0f1ec1c4b50a0bbfa44", "r:gz")
seen = 0
for m in t:
    if m.name in ("Files/Windows/System32/cmd.exe", "Files/Windows", "UtilityVM/Files/Windows/System32/cmd.exe", "Files/Users/ContainerUser"):
        print(m.name, m.type, {k: (v if len(v) < 60 else v[:56] + "...") for k, v in m.pax_headers.items()})
        seen += 1
    if seen == 4: break
EOF
Files/Users/ContainerUser b'5' {'mtime': '1788651037.0173380', 'atime': '1788651037.0173380', 'LIBARCHIVE.creationtime': '1788651028.1949697', 'MSWINDOWS.fileattr': '16', 'MSWINDOWS.rawsd': 'AQAEkBQAAAAkAAAAAAAAAEAAAAABAgAAAAAABSAAAAAgAgAAAQUAAAAA...'}
Files/Windows b'5' {'mtime': '1788651036.8054140', 'atime': '1788651036.8054140', 'LIBARCHIVE.creationtime': '1620456152.9093510', 'MSWINDOWS.fileattr': '16', 'MSWINDOWS.rawsd': 'AQAElBQAAAA0AAAAAAAAAFQAAAABBgAAAAAABVAAAAC1ifs4GYTCy1xs...'}
Files/Windows/System32/cmd.exe b'0' {'mtime': '1788650832.6641193', 'atime': '1788650832.6641193', 'LIBARCHIVE.creationtime': '1788650832.6545572', 'MSWINDOWS.fileattr': '32', 'MSWINDOWS.rawsd': 'AQAUnBQAAAA0AAAA+AAAAFQAAAABBgAAAAAABVAAAAC1ifs4GYTCy1xs...', 'MSWINDOWS.xattr.$CI.CATALOGHINT': 'AQBaAFByb2R1Y3Qtb25lY29yZV9fTWljcm9zb2Z0LU9uZUNvcmUtQ21k...'}
UtilityVM/Files/Windows/System32/cmd.exe b'1' {'mtime': '1788651171.8884372', 'atime': '1788651171.8884372', 'LIBARCHIVE.creationtime': '1788651171.8806404', 'MSWINDOWS.fileattr': '32'}
```

The script opens the gzipped layer, walks its entries, and prints four of them with their PAX headers, each value cut to 56 characters. Reading the output:

- **The type** is `b'5'` for a directory, `b'0'` for a regular file and `b'1'` for a hard link, the one-byte type field of a tar header.
- **`mtime` and `atime`** are the modification and access times in seconds, with fractions a plain tar header cannot hold.
- **`LIBARCHIVE.creationtime`** is the file's creation time, which Windows keeps and Linux file systems mostly do not.
- **`MSWINDOWS.fileattr`** holds the Windows file attributes as a number: `16` is the directory attribute and `32` the archive attribute.
- **`MSWINDOWS.rawsd`** is the file's security descriptor, its owner, group and access control list, base64-encoded. Windows permissions are ACLs, not the owner and mode bits of Linux, and they travel with each file in the layer.
- **`MSWINDOWS.xattr.$CI.CATALOGHINT`** is an extended attribute of `cmd.exe`, prefixed `MSWINDOWS.xattr.`, used by Windows' code integrity checks.

When a Windows Engine unpacks this layer onto NTFS, it restores these attributes, times and ACLs. A Linux Engine ignores them. Clean up the files:

```console runnable
$ rm -rf img nano-image.tar nano.tar
```

```quiz
id: kernel-source
question: "A Nano Server container runs with process isolation on a Windows Server 2022 host. Where does the kernel it runs on come from?"
options:
  - text: "The host: the container's processes run on the host's own Windows kernel"
    correct: true
  - text: "The image: ntoskrnl.exe in the base layer is loaded for each container"
    why: "The kernel in the image is only used by a utility VM under Hyper-V isolation."
  - text: "A Linux VM that Docker starts to translate Windows calls"
    why: "Windows containers need a Windows kernel; no Linux kernel runs them."
  - text: "A kernel inside dockerd.exe"
    why: "dockerd is an ordinary program; containers run on an operating system kernel."
explain: "Process isolation shares the host's kernel, as Linux containers do. The image carries user mode, plus the files a Hyper-V utility VM boots."
```

```quiz
id: linux-run
question: "On a Linux Engine, `docker run -u 0 mcr.microsoft.com/windows/nanoserver:ltsc2022` fails. At which step does it stop?"
options:
  - text: "When runc tries to execute c:\\windows\\system32\\cmd.exe, which Linux cannot find or load"
    correct: true
  - text: "At the pull, because Linux Engines refuse Windows images"
    why: "With --platform windows/amd64, the pull succeeds and the image is stored."
  - text: "At container creation, because Windows images cannot be created on Linux"
    why: "docker create succeeds; only starting a process fails."
  - text: "At the user lookup, because ContainerUser is missing from /etc/passwd"
    why: "That is the failure without -u 0. A numeric user skips the lookup."
explain: "The Engine, containerd and runc all run; the last step, executing a Windows program, needs a Windows kernel."
```

```quiz
id: layer-metadata
question: "Where does a Windows image keep the access control list of each file?"
options:
  - text: "In the layer tar, as a base64 security descriptor in the MSWINDOWS.rawsd PAX header"
    correct: true
  - text: "In the image config, in a list of ACLs per path"
    why: "The config has no per-file data."
  - text: "Nowhere: Windows containers ignore file permissions"
    why: "Microsoft's storage page says ACLs are checked inside the container."
  - text: "In the mode bits of the tar header, like Linux"
    why: "Mode bits cannot express a Windows ACL."
explain: "Windows file metadata that tar has no field for travels in PAX extended headers: attributes, creation time, security descriptor and extended attributes."
```

```mistakes Common mistakes
- **Expecting Docker on Linux or a Mac to run Windows containers.** They need a Windows kernel: Windows Server, or Windows 10 or 11 with Docker Desktop switched to Windows containers.
- **Pulling a Windows image without `--platform` on a Linux Engine.** The pull fails with "no matching manifest"; ask for `windows/amd64` explicitly.
- **Expecting the `ltsc` lists to hold Arm images.** They list `windows/amd64` only; the Windows Server 2025 Arm images are separate tags ending in `-arm64`.
- **Reading Windows paths as Linux paths.** `c:\windows\system32\cmd.exe` in a config is a Windows path; the backslashes are doubled only because the output is JSON.
- **Looking for the Engine's logs in a file on Windows.** A Windows Engine logs to the Application event log.
```

## Practice

```task
id: nano-on-linux
title: A Windows image on a Linux node
goal: |
  Get Nano Server from Windows Server 2022, `mcr.microsoft.com/windows/nanoserver:ltsc2022`, into this node's image store. Then:

  - write the image's OS version, and nothing else, into `~/lab/win/os-version.txt`
  - create a container from it named `nano`, without starting it
hints:
  - "A plain `docker pull` asks for the node's own platform. Ask for `windows/amd64` with `--platform`."
  - "`docker image inspect … --format '{{.OsVersion}}'` prints the OS version."
  - "`docker create --name nano …` creates without starting. `docker run` would fail."
setup: |
  docker rm -f -v nano >/dev/null 2>&1 || true
  docker rmi -f mcr.microsoft.com/windows/nanoserver:ltsc2022 >/dev/null 2>&1 || true
  rm -rf /home/learner/lab/win && mkdir -p /home/learner/lab/win
checks:
  - name: The Windows image is in the image store
    run: docker image inspect mcr.microsoft.com/windows/nanoserver:ltsc2022 --format '{{.Os}}/{{.Architecture}}'
    expect: windows/amd64
  - name: os-version.txt holds the image's OS version
    run: 'v=$(docker image inspect mcr.microsoft.com/windows/nanoserver:ltsc2022 --format "{{.OsVersion}}") && f=$(cat /home/learner/lab/win/os-version.txt) && case "$v" in 10.0.*.*) [ "$f" = "$v" ] && echo same || echo "different: file=$f image=$v" ;; *) echo "no OS version on the image: $v" ;; esac'
    expect: same
  - name: A container named nano was created from it and never started
    run: docker inspect nano --format '{{.State.Status}} {{.Config.Image}}'
    expect: created mcr.microsoft.com/windows/nanoserver:ltsc2022
solution: |
  docker pull --platform windows/amd64 mcr.microsoft.com/windows/nanoserver:ltsc2022
  docker image inspect mcr.microsoft.com/windows/nanoserver:ltsc2022 --format '{{.OsVersion}}' > /home/learner/lab/win/os-version.txt
  docker create --name nano mcr.microsoft.com/windows/nanoserver:ltsc2022
```
