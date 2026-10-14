---
id: file-sharing
title: File sharing
summary: "A bind mount on Docker Desktop is not a plain mount: the folder lives on your Mac or PC, the container lives in a VM, and something has to carry every read and write between them. Follow a real bind mount from /proc/mounts in the container down to the virtiofs devices of the VM, see which folders are shared and what happens outside them, test what case-insensitive file names and chown do to a shared file, and choose between VirtioFS, gRPC FUSE, synchronized file shares and the WSL 2 file system."
minutes: 20
objectives:
  - Trace a bind mount from a container to the host folder through virtiofs and the fakeowner layer
  - Know which folders are shared by default, and fix a mounts denied error
  - Predict what case-insensitive names and chown do to files on a shared folder
  - Choose between VirtioFS, gRPC FUSE, synchronized file shares and the Linux file system on WSL 2
sources:
  - title: Change your Docker Desktop settings, File sharing
    url: https://docs.docker.com/desktop/settings-and-maintenance/settings/#file-sharing
  - title: Synchronized file shares
    url: https://docs.docker.com/desktop/features/synchronized-file-sharing/
  - title: Explore networking features, backend components
    url: https://docs.docker.com/desktop/features/networking/
  - title: Virtual Machine Manager
    url: https://docs.docker.com/desktop/features/vmm/
  - title: WSL 2 best practices
    url: https://docs.docker.com/desktop/features/wsl/best-practices/
  - title: Troubleshoot topics for Docker Desktop
    url: https://docs.docker.com/desktop/troubleshoot-and-support/troubleshoot/topics/
resources:
  - title: virtio-fs
    url: https://virtio-fs.gitlab.io/
    kind: reference
    note: "The shared file system for VMs that Docker Desktop uses by default on Mac and Linux."
  - title: Bind mounts
    url: https://docs.docker.com/engine/storage/bind-mounts/
    kind: docs
    note: "The Engine's side of bind mounts, the same on every platform, covered in the storage module."
---

## A bind mount crosses a VM

On a Linux server, `-v "$PWD":/src` mounts a folder of the host's file system into the container: the kernel does it, and nothing is copied. On Docker Desktop, the folder is on your Mac or PC and the container is in a Linux VM, which has its own disk. The VM can only see a host folder that Docker Desktop shares into it, and every access to a shared file travels between the VM and the host.

The runs below are on the Mac from the architecture lesson, in a test folder under `/private/tmp`, whose full path is shortened here. They use the course's earlier sandbox image, `switchyard-sandbox-docker`, because it was already on the Mac and has a shell; `--entrypoint sh` replaces its usual entrypoint. Any image with `sh`, such as `alpine`, behaves the same.

```diagram desktop-file-share
```

## Follow the mount down

Inside the container, `/proc/mounts` shows what `/src` really is:

```console
$ cd /private/tmp/share-test
$ docker run --rm --entrypoint sh -v "$PWD":/src -w /src switchyard-sandbox-docker:e97e7db6e0bb -c 'grep " /src " /proc/mounts'
/run/host_mark/private /src fakeowner rw,nosuid,nodev,relatime,fakeowner 0 0
```

The fields of a `/proc/mounts` line are the source, the mount point, the file system type, the options, and two unused numbers:

- **`/run/host_mark/private`**: the first field names the file system `/src` comes from, and it is not the Mac path. It is the name of a layer Docker Desktop mounts in the VM for the Mac's `/private`, where `/tmp` really lives. The VM's own mounts, below, show where.
- **`fakeowner`**: a file system type Docker Desktop adds on top of the share. It is why `chown` works on shared files, as shown below.

To see the layers under it, look at the VM's own mounts. A privileged container that joins the VM's PID namespace can enter the mount namespace of PID 1, the VM's init, with `nsenter`, and read them. This only reads a file:

```console
$ docker run --rm --privileged --pid=host --entrypoint nsenter switchyard-sandbox-docker:e97e7db6e0bb -t 1 -m -- sh -c 'grep -E "virtiofs|fakeowner|rosetta|rawBridge" /proc/mounts'
virtiofs0 /run/host_virtiofs/Users virtiofs.virtiofs0 rw,nosuid,nodev,relatime,entry_timeout=3600,attr_timeout=3600,ignore_atime,no_xattr 0 0
/run/host_virtiofs/Users /run/host_mark/Users fakeowner rw,nosuid,nodev,relatime,mark,fakeowner 0 0
/run/host_mark/Users /host_mnt/Users fakeowner rw,nosuid,nodev,relatime,fakeowner 0 0
virtiofs1 /run/host_virtiofs/Volumes virtiofs.virtiofs1 rw,nosuid,nodev,relatime,entry_timeout=3600,attr_timeout=3600,ignore_atime,no_xattr 0 0
/run/host_virtiofs/Volumes /run/host_mark/Volumes fakeowner rw,nosuid,nodev,relatime,mark,fakeowner 0 0
/run/host_mark/Volumes /host_mnt/Volumes fakeowner rw,nosuid,nodev,relatime,fakeowner 0 0
virtiofs2 /run/host_virtiofs/private virtiofs.virtiofs2 rw,nosuid,nodev,relatime,entry_timeout=3600,attr_timeout=3600,ignore_atime,no_xattr 0 0
/run/host_virtiofs/private /run/host_mark/private fakeowner rw,nosuid,nodev,relatime,mark,fakeowner 0 0
/run/host_mark/private /host_mnt/private fakeowner rw,nosuid,nodev,relatime,fakeowner 0 0
virtiofs3 /run/host_virtiofs/tmp virtiofs.virtiofs3 rw,nosuid,nodev,relatime,entry_timeout=3600,attr_timeout=3600,ignore_atime,no_xattr 0 0
/run/host_virtiofs/tmp /run/host_mark/tmp fakeowner rw,nosuid,nodev,relatime,mark,fakeowner 0 0
/run/host_mark/tmp /host_mnt/tmp fakeowner rw,nosuid,nodev,relatime,fakeowner 0 0
virtiofs4 /run/host_virtiofs/var/folders virtiofs.virtiofs4 rw,nosuid,nodev,relatime,entry_timeout=3600,attr_timeout=3600,ignore_atime,no_xattr 0 0
/run/host_virtiofs/var/folders /run/host_mark/var/folders fakeowner rw,nosuid,nodev,relatime,mark,fakeowner 0 0
/run/host_mark/var/folders /host_mnt/var/folders fakeowner rw,nosuid,nodev,relatime,fakeowner 0 0
ROSETTA /run/rosetta.orig virtiofs rw,relatime,negative_dentry_timeout=3600,entry_timeout=3600,attr_timeout=3600,ignore_atime,no_flush,keep_cache 0 0
rosetta-mount /run/rosetta fuse.rosetta-mount rw,nosuid,nodev,relatime,user_id=0,group_id=0,allow_other 0 0
rawBridge /run/jfs fuse.rawBridge rw,nosuid,nodev,relatime,user_id=0,group_id=0,allow_other,max_read=131072 0 0
```

Each shared folder is three mounts stacked on each other:

1. **`virtiofs0 /run/host_virtiofs/Users virtiofs…`**: a virtio-fs device named `virtiofs0`, which Apple's Virtualization framework serves from the Mac's `/Users`. `entry_timeout=3600` and `attr_timeout=3600` let the VM's kernel keep file names and attributes it has looked up for 3600 seconds instead of asking again each time.
2. **`/run/host_virtiofs/Users /run/host_mark/Users fakeowner … mark,fakeowner`**: a `fakeowner` layer on top of it, at `/run/host_mark/Users`, with the extra option `mark`.
3. **`/run/host_mark/Users /host_mnt/Users fakeowner`**: a second `fakeowner` layer, mounted at `/host_mnt/Users`, whose source is named `/run/host_mark/Users`. That is the kind of name the container's `/src` showed: `/src` is a folder of `/host_mnt/private`. The Engine finds host paths under `/host_mnt`, so a `-v /Users/<user>/project:/src` becomes a bind mount of `/host_mnt/Users/<user>/project`.

There are five shares, `virtiofs0` to `virtiofs4`: `/Users`, `/Volumes`, `/private`, `/tmp` and `/var/folders`. They are the five default **virtual file shares** in **Settings > Resources > File sharing**. The last three mounts are not file shares: `ROSETTA` shares Apple's Rosetta translator, and `rosetta-mount` and `rawBridge` are FUSE file systems Docker Desktop runs for itself.

## Mounts denied

A folder outside the five shares is not visible in the VM, and the Engine refuses to mount it:

```console
$ docker run --rm --entrypoint sh -v /opt:/x:ro switchyard-sandbox-docker:e97e7db6e0bb -c true
docker: Error response from daemon: mounts denied: 
The path /opt is not shared from the host and is not known to Docker.
You can configure shared paths from Docker -> Preferences... -> Resources -> File Sharing.
See https://docs.docker.com/go/mac-file-sharing/ for more info.

Run 'docker run --help' for more information
$ echo $?
125
```

Exit code `125` means the Engine refused to create the container, so nothing ran. Compose reports the same problem as `cannot start service`. The fix is to add the folder, or a parent of it, in **Settings > Resources > File sharing** with **+**, then **Apply & restart**; on Windows with Hyper-V, the list is **Shared Folders**. With Docker VMM, the error reads `file is not shared from the host`, and the fix is the same.

Share only what you need. Each shared folder costs the VM work, since changes on the host have to be announced to it, and sharing too many files makes file access slower and the CPU busier. Sharing your whole home folder can also make macOS ask whether Docker may read personal folders, such as Downloads or Reminders.

## Case in file names

Linux file names are case-sensitive: `test` and `Test` are two files. The Mac's file system is case-insensitive by default: they are the same file. A shared folder follows the Mac:

```console
$ docker run --rm --entrypoint sh -v "$PWD":/src -w /src switchyard-sandbox-docker:e97e7db6e0bb -c 'echo hi > test; cat Test; echo "exit $?"; echo two > Test; echo "exit $?"; ls; cat test; mkdir Dir; ls -d dir'
hi
exit 0
exit 0
test
two
dir
$ ls
Dir	test
$ cat test
two
```

Line by line:

- **`cat Test`** printed `hi`: opening `Test` opened `test`.
- **`echo two > Test`** succeeded and replaced the contents of `test`. There is still one file, named `test`, and it now holds `two`.
- **`ls -d dir`** found the folder created as `Dir`.
- On the Mac, the names keep the case they were created with.

The settings page describes something stricter: that a file created as `test` must be opened as `test`, that opening `Test` fails with `No such file or directory`, and that creating `Test` next to `test` fails. On this Mac, with Docker Desktop 4.83.0, VirtioFS and the Apple Virtualization framework, neither happened. Either way, the lesson is the same: code that uses two names differing only in case, or opens a file with the wrong case, works on a Mac and breaks in production on Linux, where the names are different files. Test on Linux, in CI or in a volume, before you ship.

## Ownership and chown

Files on the Mac belong to Mac users, and containers use their own user IDs. The `fakeowner` layer bridges the two:

```console
$ docker run --rm --entrypoint sh -v "$PWD":/src -w /src switchyard-sandbox-docker:e97e7db6e0bb -c 'id -u; touch owned; ls -ln owned; chown 1000:1000 owned; ls -ln owned'
0
-rw-r--r--    1 0        0                0 Sep 28 21:12 owned
-rw-r--r--    1 1000     1000             0 Sep 28 21:12 owned
$ id -u
501
$ ls -ln owned
-rw-r--r--@ 1 501  0  0 Sep 29 00:12 owned
$ xattr -l owned
com.docker.grpcfuse.ownership: {"UID":1000,"GID":1000,"mode":10000}
```

Here is what each side saw:

- **In the container**, root (`0`) created `owned`, and it belonged to `0 0`. After `chown 1000:1000`, it belonged to `1000 1000`, as on Linux.
- **On the Mac**, the file belongs to UID `501`, the Mac user running Docker Desktop, and never changed owner. Docker Desktop writes files as you, whatever user the container runs as. `ls -ln` prints numeric IDs, and the times differ only because the container uses UTC.
- **`xattr -l`** lists the file's extended attributes. `com.docker.grpcfuse.ownership` is where the owner the container asked for is kept, and the VM shows that owner. The `@` after the permissions on the Mac means the file has extended attributes.

So `chown` in a container succeeds without changing anything on the Mac. That is why the permission errors familiar from bind mounts on Linux servers, a container user that cannot write to a folder owned by another UID, rarely happen on Docker Desktop, and why a project that works there can still fail on a Linux server. As the architecture lesson said, root in the container does not make you root on the Mac: files keep their Mac permissions.

```quiz
id: where-src
question: "In a container, `/proc/mounts` shows `/run/host_mark/private /src fakeowner …`. What is `/src`?"
options:
  - text: "A folder under the Mac's /private, shared into the VM over virtiofs, with a fakeowner layer on top"
    correct: true
  - "A copy of the folder, made when the container started"
  - "A named volume called private"
  - "A folder in the VM's disk image"
explain: "The share of /private is virtiofs2 at /run/host_virtiofs/private, layered by fakeowner at /run/host_mark/private. Every read and write goes to the Mac."
```

```quiz
id: denied
question: "`docker run -v /opt/data:/data …` fails with `mounts denied: The path /opt/data is not shared from the host`. What fixes it?"
options:
  - text: "Add /opt/data, or a folder above it, in Settings > Resources > File sharing, and apply"
    correct: true
  - "Run the container with --privileged"
  - "Use --mount instead of -v"
  - "Run `chmod 777 /opt/data` on the Mac"
explain: "Only /Users, /Volumes, /private, /tmp and /var/folders are shared by default. The VM cannot see any other host folder until it is added."
```

```quiz
id: chown-mac
question: "A container running as root runs `chown 1000:1000 /src/app.log` on a bind-mounted file. Who owns app.log on the Mac afterwards?"
options:
  - text: "Still the Mac user who runs Docker Desktop; the new owner is kept in an extended attribute that the VM shows"
    correct: true
  - "UID 1000 on the Mac"
  - "root on the Mac"
  - "Nobody; chown fails on shared files"
explain: "The fakeowner layer stores the requested owner in com.docker.grpcfuse.ownership. The file on the Mac keeps its owner and permissions."
```

## VirtioFS or gRPC FUSE

On a Mac with the Apple Virtualization framework, **Settings > General > Choose file sharing implementation for your containers** picks who serves the files:

| | VirtioFS (default) | gRPC FUSE |
| --- | --- | --- |
| Who serves the files | Apple's Virtualization framework | `com.docker.backend` |
| Speed | Faster: Docker measured file operations up to 98% quicker | Slower |
| Can endpoint security tools see file access? | No: it happens inside Apple's framework | Yes: it is done by a Docker process on the Mac |

The attribute name `com.docker.grpcfuse.ownership` comes from gRPC FUSE, but as the capture shows, VirtioFS uses it too. Docker VMM supports only VirtioFS. On other platforms, the file server is fixed:

| Platform and setup | Files are served by |
| --- | --- |
| Mac, Apple Virtualization framework and VirtioFS | Apple's Virtualization framework |
| Mac, Apple Virtualization framework and gRPC FUSE | `com.docker.backend` |
| Mac, Docker VMM | `krun`, Docker VMM's process |
| Windows, Hyper-V | `com.docker.backend.exe` |
| Windows, WSL 2 | the WSL 2 kernel, invisible to the host |
| Linux | `virtiofsd`, the virtio-fs daemon, with QEMU |

## Synchronized file shares

Every access to a virtual file share crosses to the host. With a large repository, a monorepo with 100,000 files or more, the crossing dominates: installs, builds and test runs slow down. **Synchronized file shares**, for Pro, Team and Business subscriptions on Mac, Linux and Windows with Hyper-V, keep a copy of the folder inside the VM instead:

- A sync engine copies the folder into a cache on an ext4 file system in the VM, and keeps the two the same in both directions: an edit on the host reaches the cache, and a file a container writes reaches the host.
- Containers read and write the cache at the speed of a Linux file system.
- You no longer resolve conflicting file ownership when several containers change the same files.

To create one, sign in, open **Settings > Resources > File sharing**, select **Create share** under **Synchronized file shares**, and choose a host folder. The status shows **Preparing** while the files are copied, then **Watching for filesystem changes**. From then on, any bind mount of that folder or a folder inside it uses the cache, with `-v`, `--mount` or a Compose file; other bind mounts keep using the virtual share. The share's details show its size, how many files and symbolic links it holds, and which containers use it.

A `.syncignore` file at the root of the share, with the syntax of `.dockerignore`, keeps paths out of the sync:

```text
node_modules
.git
```

Excluding large dependency folders and `.git`, unless containers need them through the bind mount, keeps the sync quick and the cache small. `.syncignore` files anywhere but the root of the share are ignored.

The known issues shape how you use it:

- Changes to `.syncignore` do not delete files that were already synced. They stay, and stop being updated, until you recreate the share.
- A share holds about 2 million files at most; split a larger tree into several shares, one per bind-mounted folder.
- Case conflicts between Linux and the host show as **File exists** in the dashboard, and brief **Conflict** and **Problem** indicators can appear during a sync. Both can be ignored unless they persist.
- It is not used by Kubernetes `hostPath` volumes, nor for Windows containers, and switching from WSL 2 to Hyper-V needs a full restart of Docker Desktop.
- The bind mount option `consistency=consistent` of `docker service create` bypasses it.

## Windows and WSL 2

With the WSL 2 backend, a project on the Windows side, `C:\Users\…`, reached from WSL as `/mnt/c/…`, crosses from Linux to Windows on every access. Keep projects in the Linux file system of a WSL distribution instead and bind mount them from a WSL shell:

```console
$ docker run -v ~/my-project:/sources <my-image>
```

The shell expands `~` to the distribution's home. That is much faster than `docker run -v /mnt/c/users:/users`, and only files stored on the Linux side send inotify events to containers, which live reload tools depend on.

On any platform, keep what is not source code, such as databases, caches and dependency folders, in named volumes. Volumes live on the VM's own disk and never cross to the host. [[storage]] covers them, and [[compose-in-depth]]'s Compose Watch syncs source into a container without a bind mount.

```command
id: syncignore
question: "Write the one line of `.syncignore` at the root of a synchronized file share that keeps the `node_modules` folder out of the sync."
accept:
  - node_modules
  - node_modules/
  - /node_modules
  - "**/node_modules"
pattern: '^(/|\*\*/)?node_modules/?$'
placeholder: node_modules
```

## Practice

```checklist
id: share-on-your-machine
title: File sharing on your machine
intro: "On the machine that runs Docker Desktop, in an empty test folder you can delete afterwards."
items:
  - id: proc-mounts
    text: "Bind mount the folder with `-v \"$PWD\":/src` into any image with a shell, and read `/src` in `/proc/mounts`."
  - id: shares
    text: "Open Settings > Resources > File sharing and compare the list with the folders your projects live in."
  - id: denied
    text: "Bind mount a folder outside the list, read the mounts denied error, and check `echo $?`."
  - id: case
    text: "Create `test` in the container and `cat Test`, and note whether your version opens it or refuses."
  - id: chown
    text: "Run `chown 1000:1000` on a file in the container, then compare `ls -ln` in the container and on the host."
  - id: implementation
    text: "On a Mac, check which file sharing implementation is selected in Settings > General, and on Windows whether your projects live on the Linux side of WSL."
```

```mistakes Common mistakes
- **Keeping a project outside the shared folders.** The Engine answers `mounts denied`; add the folder in File sharing.
- **Sharing the whole disk.** Every shared file costs the VM work; share only project folders.
- **Trusting case-insensitive names.** Code that works on a Mac with `Config.json` and `config.json` fails on Linux.
- **Expecting chown to change the host file.** It only changes what containers see.
- **Bind mounting databases and dependency folders.** Keep them in named volumes on the VM's disk.
- **Editing `.syncignore` to delete synced files.** Already synced files stay until the share is recreated.
- **Working from `/mnt/c` on WSL 2.** It is slow and gets no file change events; use the Linux file system.
```
