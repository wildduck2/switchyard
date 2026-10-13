---
id: base-images-and-compatibility
title: Base images and version compatibility
summary: "Every Windows image starts from one of four Microsoft base images: Nano Server, Server Core, Windows Server or Windows. Pick one by the APIs your app needs, then match its Windows version to the hosts that will run it, because a process-isolated container must have the host's build number. Read the tags MCR publishes, the four tags that name one image, the Arm tags of Windows Server 2025, the host compatibility tables, the monthly B releases and the error a mismatch gives. Then build one tag for Linux and Windows, and one tag for two Windows versions, on this lesson's Linux node."
minutes: 26
objectives:
  - Choose between Nano Server, Server Core, Windows Server and Windows from what each contains and weighs
  - Read Windows version numbers and pick tags by release, KB number or full version
  - Apply the host compatibility rules for process and Hyper-V isolation, and recognize the mismatch error
  - Build one image tag with Linux and Windows entries, and one with entries for two Windows versions
sources:
  - title: Container base images
    url: https://learn.microsoft.com/en-us/virtualization/windowscontainers/manage-containers/container-base-images
  - title: Windows container version compatibility
    url: https://learn.microsoft.com/en-us/virtualization/windowscontainers/deploy-containers/version-compatibility
  - title: Update Windows Server containers
    url: https://learn.microsoft.com/en-us/virtualization/windowscontainers/deploy-containers/update-containers
  - title: Base image servicing lifecycles
    url: https://learn.microsoft.com/en-us/virtualization/windowscontainers/deploy-containers/base-image-lifecycle
  - title: Portability for containers
    url: https://learn.microsoft.com/en-us/virtualization/windowscontainers/deploy-containers/portability
  - title: docker buildx build
    url: https://docs.docker.com/reference/cli/docker/buildx/build/
resources:
  - title: Nano Server on Docker Hub
    url: https://hub.docker.com/r/microsoft/windows-nanoserver
    kind: docs
    note: "The catalog page for mcr.microsoft.com/windows/nanoserver, with its tags and their versions."
  - title: Server Core on Docker Hub
    url: https://hub.docker.com/r/microsoft/windows-servercore
    kind: docs
    note: "The catalog page for mcr.microsoft.com/windows/servercore."
  - title: .NET images for Windows
    url: https://github.com/dotnet/dotnet-docker
    kind: tool
    note: "Microsoft's .NET images, including Nano Server and Server Core variants, and the Dockerfiles that build them."
---

## Four base images

Microsoft's base images page opens with the choice (from Microsoft's docs): "Windows offers four container base images that you can build from. Each base image is a different type of the Windows or Windows Server operating system. Each base image has a different on-disk footprint and a different set of the Windows API set." Its one-line summaries:

- "`Nano Server` is an ultralight Windows offering for new application development."
- "`Server Core` is medium in size and a good option for "lifting and shifting" Windows Server apps."
- "`Windows` is the largest image and has full Windows API support for workloads."
- "`Windows Server` is slightly smaller than the Windows image, has full Windows API support, and allows you to use more server features."

The differences that matter most, from the same page:

- **Nano Server** lacks a lot: "PowerShell, WMI, and the Windows servicing stack are absent from the Nano Server image." It has "just enough API surface to run apps that depend on .NET core or other modern open source frameworks". The previous lesson's export of it had no file with `powershell` in its name.
- **Server Core** has the full .NET Framework, PowerShell and most of what a Windows Server app expects, without the desktop.
- **Windows Server** "inherits the performance and reliability improvements from the Server Core image, has GPU support, and has no limits for IIS connections." It needs a Windows Server 2025 host for its latest version.
- **Windows**, `mcr.microsoft.com/windows`, "isn't available for Windows Server 2025." Its tags stop at `ltsc2019` and the Semi-Annual Channel release `20H2`, build 19042; there is none for 2022.

The page's guidelines, in short: the full .NET Framework means Server Core; .NET (Core) means Nano Server; a dependency missing from Server Core means trying the larger images; GPU acceleration means Windows Server.

### What they weigh

The registry records each layer's compressed size, so a short script can compare the images without pulling any of them:

```sh runnable
for t in nanoserver:ltsc2022 nanoserver:ltsc2025 servercore:ltsc2022 servercore:ltsc2025 server:ltsc2022 server:ltsc2025; do
  ref=mcr.microsoft.com/windows/$t
  idx=$(docker buildx imagetools inspect --raw "$ref")
  ver=$(echo "$idx" | jq -r '.manifests[0].platform["os.version"]')
  man=$(echo "$idx" | jq -r '.manifests[0].digest')
  docker buildx imagetools inspect --raw "$ref@$man" |
    jq -r --arg t "$t" --arg v "$ver" '"\($t)  \($v)  \(.layers | length) layers  \([.layers[].size] | add / 1e6 | floor) MB"'
done
```

For each tag, `imagetools inspect --raw` prints the manifest list as the registry stores it. `jq` takes the first entry's `os.version` and digest, the script fetches that entry's manifest, and a second `jq` counts its layers and adds up their `size` fields, in megabytes:

```console runnable
$ sh sizes.sh
nanoserver:ltsc2022  10.0.20348.5622  1 layers  120 MB
nanoserver:ltsc2025  10.0.26100.33438  1 layers  191 MB
servercore:ltsc2022  10.0.20348.5622  2 layers  2162 MB
servercore:ltsc2025  10.0.26100.33438  2 layers  2396 MB
server:ltsc2022  10.0.20348.5622  2 layers  4339 MB
server:ltsc2025  10.0.26100.33438  2 layers  6654 MB
```

These are download sizes; unpacked they grow, as the previous lesson's 121 MB Nano Server took 428 MB of disk. Nano Server is one layer. Server Core and Windows Server are two:

```console runnable
$ docker buildx imagetools inspect mcr.microsoft.com/windows/servercore:ltsc2025 --format '{{json .Image}}' | jq -c '{user: .config.User, cmd: .config.Cmd}, (.history[] | {created, created_by})'
{"user":null,"cmd":["c:\\windows\\system32\\cmd.exe"]}
{"created":"2026-01-11T09:57:36.1927464Z","created_by":"Apply image 10.0.26100.32230"}
{"created":"2026-09-05T17:41:23.4357306Z","created_by":"Install update 10.0.26100.33438"}
```

With `--format '{{json .Image}}'`, `imagetools inspect` prints the image config of the entry. Server Core's first layer is a base from January, revision 32230, and the second is the September update on top of it, revision 33438. Each month only the update layer changes, so a host that already has the base layer downloads the smaller one. Server Core has no `User`, so it runs as `ContainerAdministrator`, unlike Nano Server's `ContainerUser`.

The same inspection without `--format` shows one more field:

```console runnable
$ docker buildx imagetools inspect mcr.microsoft.com/windows/servercore:ltsc2025
Name:      mcr.microsoft.com/windows/servercore:ltsc2025
MediaType: application/vnd.docker.distribution.manifest.list.v2+json
Digest:    sha256:e18a49cbc074dfaa8e106296d51cebd62bbf6effb999f134a5c48eed1c2334e1
           
Manifests: 
  Name:       mcr.microsoft.com/windows/servercore:ltsc2025@sha256:22505496dd4229dba63453ba0c6dc31c06fd3e11810e5b8e429aa6b16dab2457
  MediaType:  application/vnd.docker.distribution.manifest.v2+json
  Platform:   windows/amd64
  OSVersion:  10.0.26100.33438
  OSFeatures: win32k
```

`OSFeatures` is the `os.features` of the OCI platform. The image specification defines one value for it, `win32k`: the image needs `win32k.sys` on the host, the kernel part of Windows' graphics and window system. Server Core and Windows Server carry it; Nano Server does not.

## Version numbers and tags

Microsoft's compatibility page explains the numbers (from Microsoft's docs): "The Windows operating system has four levels of versioning: major, minor, build and revision. For example, version 10.0.14393.103 would have a major version of 10, a minor version of 0, a build number of 14393, and a revision number of 103. The build number only changes when new versions of the OS are published, and the revision number is updated as Windows updates are applied."

The builds you will meet, from Microsoft's lifecycle page:

| Base image release | OS build | Mainstream support ends | Extended support ends |
| --- | --- | --- | --- |
| Long-Term Servicing Channel 2025 | 26100 | 10/09/2029 | 10/10/2034 |
| Long-Term Servicing Channel 2022 | 20348 | 10/13/2026 | 10/14/2031 |
| Long-Term Servicing Channel 2019 | 17763 | 01/09/2024 | 01/09/2029 |
| Long-Term Servicing Channel 2016 (Server Core only) | 14393 | 01/11/2022 | 01/11/2027 |

Mainstream support for the 2022 images ends on October 13, 2026, two weeks after this lesson was written. Plan new images on `ltsc2025` unless your hosts are Windows Server 2022.

### One image, many tags

MCR publishes a lot of tags for each repository. The registry's tag list API returns them all:

```console runnable
$ curl -s https://mcr.microsoft.com/v2/windows/nanoserver/tags/list | jq '.tags | length'
1817
```

Several of them name the same image. Ask for each tag's digest:

```console runnable
$ for t in ltsc2022 ltsc2022-KB5122882 10.0.20348.5622 ltsc2022-amd64 10.0.20348.5622-amd64; do
>   echo "$t $(docker buildx imagetools inspect mcr.microsoft.com/windows/nanoserver:$t --format '{{.Manifest.Digest}}')"
> done
ltsc2022 sha256:8e17c72fbf586d21e7e5a4edf51d97d05ce2c095cbbd345246c69d151fb3ddb3
ltsc2022-KB5122882 sha256:8e17c72fbf586d21e7e5a4edf51d97d05ce2c095cbbd345246c69d151fb3ddb3
10.0.20348.5622 sha256:8e17c72fbf586d21e7e5a4edf51d97d05ce2c095cbbd345246c69d151fb3ddb3
ltsc2022-amd64 sha256:87af42244113104b3ce4b5646f9ec1ab6690e6753dd68924e698bdc2132546b3
10.0.20348.5622-amd64 sha256:87af42244113104b3ce4b5646f9ec1ab6690e6753dd68924e698bdc2132546b3
```

`{{.Manifest.Digest}}` prints the digest of whatever the tag points to. Three kinds of tag lead to the same manifest list, `8e17c72f…`:

- **`ltsc2022`** moves every month to the newest update of the 2022 release.
- **`ltsc2022-KB5122882`** names the update by its Knowledge Base number, the id Microsoft gives each monthly update.
- **`10.0.20348.5622`** names the full version.

The tags ending in `-amd64` skip the list and point straight at the one manifest inside it, `87af4224…`. Pin a full version or KB tag, or better a digest, when you need a build to be repeatable. And there is no `latest`, in Microsoft's words (from Microsoft's docs): "As of April 16, 2019, the "latest" tag is no longer published or maintained for the Windows Server, Windows Server Core, and Nano Server base OS container images. You must declare a specific tag when pulling or referencing images from these repos."

### Arm images of Windows Server 2025

Some tags end in `-arm64`:

```console runnable
$ curl -s https://mcr.microsoft.com/v2/windows/nanoserver/tags/list | jq -r '.tags[]' | grep -E '^ltsc2025-(KB5122871-)?arm64$'
ltsc2025-KB5122871-arm64
ltsc2025-arm64
$ docker buildx imagetools inspect mcr.microsoft.com/windows/nanoserver:ltsc2025-arm64 --format '{{.Image.OS}}/{{.Image.Architecture}} {{.Image.OSVersion}} {{.Manifest.MediaType}}'
windows/arm64 10.0.26100.33438 application/vnd.docker.distribution.manifest.v2+json
```

These are Windows Server 2025 images for 64-bit Arm, the same revision as the x86-64 ones. They are single manifests, and they are not entries of the `ltsc2025` list, whose only entry is `windows/amd64`. Name the `-arm64` tag to get one.

## Which host runs which image

A container started with process isolation uses the host's kernel, so its user mode must fit that kernel. Microsoft's compatibility page describes the rule (from Microsoft's docs): "With the exception of WS2022 + Windows 11, Windows Server containers are blocked from starting when the build number between the container host and the container image are different." Newer hosts have loosened this. The tables, from the same page:

| Image | On a Windows Server 2025 host | On a Windows Server 2022 host |
| --- | --- | --- |
| Windows Server 2025 | Hyper-V and process | neither |
| Windows Server 2022 | Hyper-V and process | Hyper-V and process |
| Windows Server 2019 | Hyper-V only | Hyper-V only |
| Windows Server 2016 | Hyper-V only | Hyper-V only |

| Image | On Windows 11 | On Windows 10 |
| --- | --- | --- |
| Windows Server 2025 | Hyper-V and process, from Windows 11 24H2 | neither |
| Windows Server 2022 | Hyper-V and process | neither |
| Windows Server 2019 | Hyper-V only | Hyper-V only |
| Windows Server 2016 | Hyper-V only | Hyper-V only |

Two patterns: **an image never runs on a host older than itself**, and **Hyper-V isolation runs older images** because it brings a matching kernel in a utility VM. Process isolation across builds is the exception, for the pairs the tables list.

Revisions are looser (from Microsoft's docs): "For hosts or images using Windows Server, version 1809 and later, this rule doesn't apply - the host and container image do not need matching revisions." Windows Server 2016 was the exception: its containers "will not run in a system where the revision numbers of the container host and the container image are different."

### The mismatch error

When the build does not fit, HCS refuses to create the container. Microsoft's page shows the error, cut here after the error code (from Microsoft's docs):

```text
docker: Error response from daemon: container b81ed896222eb87906ccab1c3dd2fc49324eafa798438f7979b87b210906f839 encountered an error during CreateContainer: failure in a Windows system call: The operating system of the container does not match the operating system of the host. (0xc0370101) …
```

The page lists three ways out:

- rebuild the image on the base image that matches the host,
- "If the host is newer, run **docker run --isolation=hyperv ...**",
- run the container on a host with the same Windows version.

To find a host's version, run `ver` in `cmd`, which prints something like `Microsoft Windows [Version 10.0.17763.1039]`, or read the `BuildLabEx` value of `HKEY_LOCAL_MACHINE\Software\Microsoft\Windows NT\CurrentVersion`. An image's version is its `OsVersion`, which you read on this node in the previous lesson.

### Monthly updates

Windows images have no servicing stack, so nothing inside a container installs updates. Microsoft rebuilds the images instead (from Microsoft's docs): "Updated container images are published the second Tuesday of each month, which we sometimes refer to as our "B" release, with a prefix number based on the release month. For example, we call our February update "2B" and our March update "3B." This monthly update event is the only regular release that include new security fixes." Your images get the fixes only when you rebuild them on the new base.

Revisions have mattered once. A security change in February 2020 altered an interface between user mode and kernel mode, and the fix set "a new baseline" (from Microsoft's docs): combinations of host and container on the same side of 2B work, and "Any combination of hosts and containers on different sides of the new baseline won't work. For example, a 3B host and a 1B container won't work."

### Annual Channel hosts

Windows Server also has an Annual Channel for Containers, a host edition made for Kubernetes nodes such as those of Azure Kubernetes Service. Its selling point is portability: a stable interface between user mode and kernel mode lets a newer host run older images with process isolation. The catch, from Microsoft's portability page: "A Windows Server, version 23H2 container host only supports the Windows Server 2022 Long Term Servicing Channel (LTSC) container image."

## How an Engine picks an entry

```diagram windows-image-match
```

On Linux, an Engine picks a list entry by operating system, architecture and variant. A Windows Engine also reads `os.version`, and prefers an entry whose build matches its own. `hello-world` shows a list built for that:

```console runnable
$ docker buildx imagetools inspect --raw hello-world:latest | jq -r '.manifests[] | select(.platform.os != "unknown") | [.platform.os, .platform.architecture, (.platform.variant // "-"), (.platform["os.version"] // "-")] | @tsv'
linux	amd64	-	-
linux	arm	v5	-
linux	arm	v6	-
linux	arm	v7	-
linux	arm64	v8	-
linux	386	-	-
linux	ppc64le	-	-
linux	riscv64	-	-
linux	s390x	-	-
windows	amd64	-	10.0.26100.33438
windows	amd64	-	10.0.20348.5622
```

The `jq` program skips the attestation entries, whose platform is `unknown/unknown`, and prints each entry's OS, architecture, variant and OS version separated by tabs, with `-` for a missing field. Nine Linux entries have no OS version. Two Windows entries differ only in theirs: a Windows Server 2025 host gets the first, a Windows Server 2022 host the second, and this node gets `linux/arm64/v8`. One tag serves them all.

## Building one tag for Linux and Windows

A Windows image cannot run `RUN` on Linux, as the Dockerfile lesson shows, but BuildKit can still build one that only copies files onto a base. That is enough to build a single tag that has both Linux and Windows entries. The Dockerfile picks its base by the target OS:

```console runnable
$ cd /home/learner/lab/win/multi
$ cat Dockerfile
FROM alpine:3.22 AS base-linux
FROM mcr.microsoft.com/windows/nanoserver:ltsc2022 AS base-windows
FROM base-${TARGETOS}
COPY hello.txt /hello.txt
$ cat hello.txt
hello from one tag
```

- **`FROM alpine:3.22 AS base-linux`** and **`FROM … AS base-windows`** name one stage for each OS.
- **`FROM base-${TARGETOS}`** uses the predefined build argument `TARGETOS`, `linux` or `windows` for each platform being built, so each platform gets its own base. BuildKit builds only the stages a platform reaches.
- **`COPY hello.txt /hello.txt`** works on both: for Windows, `/hello.txt` is `C:\hello.txt`.

Build it for the node's own platform and for Windows:

```console runnable
$ docker buildx build --progress=plain --platform local,windows/amd64 -t hello-multi .
#0 building with "default" instance using docker driver

#1 [internal] load build definition from Dockerfile
#1 transferring dockerfile: 185B done
#1 DONE 0.0s

#2 [linux/arm64 internal] load metadata for docker.io/library/alpine:3.22
#2 DONE 0.0s

#3 [windows/amd64 internal] load metadata for mcr.microsoft.com/windows/nanoserver:ltsc2022
#3 DONE 0.0s
…
#6 [windows/amd64 base-windows 1/1] FROM mcr.microsoft.com/windows/nanoserver:ltsc2022@sha256:8e17c72fbf586d21e7e5a4edf51d97d05ce2c095cbbd345246c69d151fb3ddb3
#6 resolve mcr.microsoft.com/windows/nanoserver:ltsc2022@sha256:8e17c72fbf586d21e7e5a4edf51d97d05ce2c095cbbd345246c69d151fb3ddb3 0.0s done
#6 DONE 0.0s

#7 [linux/arm64 base-linux 1/1] FROM docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8
#7 resolve docker.io/library/alpine:3.22@sha256:5291449c3df73caf6ed85e649dec1b9e818b39a5d8c871e97afc13e9cd5e8fa8 0.0s done
#7 DONE 0.0s

#8 [linux/arm64 stage-2 1/1] COPY hello.txt /hello.txt
#8 CACHED

#9 [windows/amd64 stage-2 1/1] COPY hello.txt /hello.txt
#9 CACHED

#10 exporting to image
#10 exporting layers done
#10 exporting manifest sha256:e878fc01fce3d79a5586232ad7aa6e6739db6aea45f2da16f560627a84ffad99 done
#10 exporting config sha256:7a3818def59e1f607d60873827e88e2f171b5fa1485c1f19536dee8395d12a01 done
#10 exporting attestation manifest sha256:8b0a1658c7fbba8bf59fa66eb3a246a368586d95fa1d8cead2452e638f8746c8 done
#10 exporting manifest sha256:6e9e633b4cb89cdef7258878afc3b2635844639f7d837a73784045ff59ad8725 done
#10 exporting config sha256:7d729d205ff1e0fa9dd8b860909d877794760594947db4e746a523635160b107 done
#10 exporting attestation manifest sha256:98015d21de93ad4901a2fd39d816b92e1e656e81e7a471aaee1467570c5cb49d done
#10 exporting manifest list sha256:4ee3e07526643dbc231d8d40892954639d0e3e59552f6487894027d49a93e74e done
#10 naming to docker.io/library/hello-multi:latest done
#10 unpacking to docker.io/library/hello-multi:latest done
#10 DONE 0.0s
```

The `…` stands for steps 4 and 5, which load `.dockerignore` and the build context. The two `COPY` steps show `CACHED` because this build had run before; a first build pulls both bases here.

- **`--platform local,windows/amd64`** lists two platforms. The `docker buildx build` reference describes "a special `local` value, which tells BuildKit to use the platform of the BuildKit client that invokes the build", here `linux/arm64`. A computer with an Intel or AMD processor builds `linux/amd64` for it instead.
- **Each step is labelled with its platform**: `[linux/arm64 …]` and `[windows/amd64 …]` run side by side.
- **The export** writes a manifest, a config and an attestation manifest for each platform, then a manifest list over them, and unpacks it into the image store. With two platforms, the image store must be containerd's, as on this node.

```console runnable
$ docker image ls --tree hello-multi
IMAGE                  ID             DISK USAGE   CONTENT SIZE   EXTRA
hello-multi:latest     4ee3e0752664        134MB          125MB
├─ linux/arm64         e878fc01fce3       13.3MB         4.12MB
└─ windows/amd64       6e9e633b4cb8        121MB          121MB
```

`--tree` lists the entries under the tag. The Windows entry is the Nano Server base plus the small `COPY` layer. Check each side:

```console runnable
$ docker image inspect --platform windows/amd64 hello-multi --format '{{len .RootFS.Layers}} {{.Os}}/{{.Architecture}} {{.OsVersion}}'
2 windows/amd64 10.0.20348.5622
$ docker image inspect hello-multi --format '{{.Os}}/{{.Architecture}}'
linux/arm64
$ docker run --rm hello-multi cat /hello.txt
hello from one tag
```

`--platform` makes `docker image inspect` read one entry. The Windows one has 2 layers and the base's OS version. Without the flag, inspect and run use the node's own entry, and the Linux container prints the file. Pushed to a registry, a Windows Server 2022 host would pull the other entry of the same tag.

## One tag for two Windows versions

The same trick with a different build argument builds for two Windows releases. `buildx` accepts an OS version inside the platform, as `os(version)/arch`:

```console runnable
$ cd /home/learner/lab/win/two
$ cat Dockerfile
FROM mcr.microsoft.com/windows/nanoserver:ltsc2022 AS base-10.0.20348
FROM mcr.microsoft.com/windows/nanoserver:ltsc2025 AS base-10.0.26100
FROM base-${TARGETOSVERSION}
COPY hello.txt C:/hello.txt
$ docker buildx build --progress=plain --platform "windows(10.0.20348)/amd64,windows(10.0.26100)/amd64" -t two .
…
#6 [windows(10.0.26100)/amd64 base-10.0.26100 1/1] FROM mcr.microsoft.com/windows/nanoserver:ltsc2025@sha256:15760261db306980fd96acf7e2c73779eaaeefdff289339b9526295c88957e56
#6 resolve mcr.microsoft.com/windows/nanoserver:ltsc2025@sha256:15760261db306980fd96acf7e2c73779eaaeefdff289339b9526295c88957e56 done
#6 DONE 0.0s

#7 [windows(10.0.26100)/amd64 stage-2 1/1] COPY hello.txt C:/hello.txt
#7 CACHED

#8 [windows(10.0.20348)/amd64 base-10.0.20348 1/1] FROM mcr.microsoft.com/windows/nanoserver:ltsc2022@sha256:8e17c72fbf586d21e7e5a4edf51d97d05ce2c095cbbd345246c69d151fb3ddb3
#8 resolve mcr.microsoft.com/windows/nanoserver:ltsc2022@sha256:8e17c72fbf586d21e7e5a4edf51d97d05ce2c095cbbd345246c69d151fb3ddb3 done
#8 DONE 0.0s

#9 [windows(10.0.20348)/amd64 stage-2 1/1] COPY hello.txt C:/hello.txt
#9 CACHED
…
#10 exporting manifest list sha256:385670fcebeab88813d600839a020447b93a07b4198467835904d91d05199678 done
#10 naming to docker.io/library/two:latest done
#10 DONE 0.0s
```

The first `…` stands for steps 0 to 5, the same loading steps as before; the second for the two manifests, configs and attestation manifests of step 10.

- **`TARGETOSVERSION`** is the OS version of the platform being built, `10.0.20348` or `10.0.26100`, which picks the stage. BuildKit sets it, though the Dockerfile reference's list of predefined arguments does not mention it.
- **There is no `unpacking` line.** Neither entry is for the node's platform, so nothing is unpacked into a snapshot, only stored.

The index records the versions:

```console runnable
$ docker image save two -o two.tar
$ tar -xOf two.tar blobs/sha256/385670fcebeab88813d600839a020447b93a07b4198467835904d91d05199678 | jq -c '.manifests[].platform'
{"architecture":"amd64","os":"windows","os.version":"10.0.20348"}
{"architecture":"amd64","os":"windows","os.version":"10.0.26100"}
{"architecture":"unknown","os":"unknown"}
{"architecture":"unknown","os":"unknown"}
```

`tar -xOf` extracts one file to standard output, here the tag's index blob. The OS versions are exactly what `--platform` said, without the revision. A Windows Server 2022 host picks the first entry and a 2025 host the second.

A Linux Engine does not use `os.version` at all:

```console runnable
$ docker image inspect --platform "windows(10.0.26100)/amd64" two --format '{{.OsVersion}}'
10.0.20348
```

Asked for the 26100 entry, it returned the first `windows/amd64` entry it found. Test version matching on Windows hosts, not here.

```quiz
id: pick-base
question: "An app targets the full .NET Framework 4.8 and needs PowerShell during its build. Which base image fits?"
options:
  - text: "Server Core"
    correct: true
  - text: "Nano Server"
    why: "Nano Server has neither the .NET Framework nor PowerShell."
  - text: "Windows"
    why: "It works but is the largest image; Microsoft points to it only when Server Core is missing a dependency."
  - text: "alpine with Mono"
    why: "That is a Linux image; the lesson is about Windows base images."
explain: "Microsoft's guideline: the full .NET Framework means Server Core."
```

```quiz
id: host-2022
question: "A Windows Server 2022 host must run an image built on Windows Server 2019. What can it do?"
options:
  - text: "Run it with Hyper-V isolation only"
    correct: true
  - text: "Run it with process isolation, since revisions no longer need to match"
    why: "Revisions are loose, but 2019 and 2022 are different builds, 17763 and 20348."
  - text: "Nothing: an older image never runs on a newer host"
    why: "Hyper-V isolation runs it with a kernel of its own version."
  - text: "Run it with process isolation after installing the 2019 KB on the host"
    why: "Updates change the revision, not the build."
explain: "On a 2022 host, 2019 and 2016 images run only with Hyper-V isolation, which brings a matching kernel in a utility VM."
```

```quiz
id: tag-kinds
question: "Which of these names the exact same image as `nanoserver:ltsc2022` did on the day this lesson was written, and keeps naming it next month?"
options:
  - text: "nanoserver:10.0.20348.5622"
    correct: true
  - text: "nanoserver:ltsc2022"
    why: "It moves to the new update every second Tuesday."
  - text: "nanoserver:latest"
    why: "There is no latest tag since April 16, 2019."
  - text: "nanoserver:ltsc2025"
    why: "That is a different build, 26100."
explain: "A full version tag or a KB tag stays on one update; the ltsc tags move each month. A digest is stricter still."
```

```command
id: arm-tag
question: "Write the image reference of the Arm build of Nano Server from Windows Server 2025, using the tag that follows the newest update."
accept:
  - "mcr.microsoft.com/windows/nanoserver:ltsc2025-arm64"
pattern: "^mcr\\.microsoft\\.com/windows/nanoserver:ltsc2025-arm64$"
placeholder: "mcr.microsoft.com/…"
```

```mistakes Common mistakes
- **Using `latest` for Windows images.** It is not published; choose `ltsc2025`, `ltsc2022`, a KB tag or a full version.
- **Building on a newer base than the hosts.** An image never runs on an older host, with either isolation.
- **Expecting monthly fixes without rebuilding.** Windows containers have no servicing stack; rebuild on the new base each B release.
- **Starting from Server Core for a .NET app.** Nano Server-based .NET images are a fraction of the size.
- **Testing `os.version` matching on a Linux Engine.** It ignores the field and takes the first matching `windows/amd64` entry.
```

## Practice

```task
id: one-tag-two-oses
title: One tag for Linux and Windows
goal: |
  In `~/lab/win/multi` there is a `hello.txt`. Write a `Dockerfile` there and build an image tagged `hello-multi` that has two entries:

  - one for this node's own platform, based on `alpine:3.22`
  - one for `windows/amd64`, based on `mcr.microsoft.com/windows/nanoserver:ltsc2022`

  Both must contain `hello.txt` at `/hello.txt`.
hints:
  - "Name one stage per OS, `base-linux` and `base-windows`, and start the last stage `FROM base-${TARGETOS}`."
  - "`local` in `--platform` means the platform of the builder."
  - "The first build pulls Nano Server, about 120 MB, which takes a minute."
setup: |
  docker rmi -f hello-multi >/dev/null 2>&1 || true
  rm -rf /home/learner/lab/win/multi && mkdir -p /home/learner/lab/win/multi
  echo 'hello from one tag' > /home/learner/lab/win/multi/hello.txt
checks:
  - name: The tag has a Windows entry on Windows Server 2022
    run: docker image inspect --platform windows/amd64 hello-multi --format '{{.Os}}/{{.Architecture}} {{.OsVersion}}'
    match: 'windows/amd64 10\.0\.20348\.[0-9]+'
  - name: The Windows entry is the Nano Server layer plus one more
    run: docker image inspect --platform windows/amd64 hello-multi --format '{{len .RootFS.Layers}}'
    expect: "2"
  - name: The node's own entry is Linux
    run: docker image inspect hello-multi --format '{{.Os}}'
    expect: linux
  - name: The Linux entry is based on Alpine 3.22
    run: docker run --rm hello-multi cat /etc/alpine-release
    match: '3\.22\.[0-9]+'
  - name: The Linux entry has the file
    run: docker run --rm hello-multi cat /hello.txt
    expect: hello from one tag
solution: |
  cd /home/learner/lab/win/multi
  cat > Dockerfile <<'EOF'
  FROM alpine:3.22 AS base-linux
  FROM mcr.microsoft.com/windows/nanoserver:ltsc2022 AS base-windows
  FROM base-${TARGETOS}
  COPY hello.txt /hello.txt
  EOF
  docker buildx build --platform local,windows/amd64 -t hello-multi .
```
