---
id: windows-dockerfiles
title: Windows Dockerfiles
summary: "A Windows Dockerfile uses the same instructions as a Linux one, with Windows' rules on top: backslashes that collide with the escape character, a default shell of cmd, drive letters, forward slashes in COPY destinations, JSON that must double every backslash, PowerShell habits for downloads and installers, and no chmod or chown. Watch the three versions of the reference's escape example build on a Linux node, see why RUN cannot work there, then build a Nano Server image with PowerShell 7 in it using a Linux stage that downloads and checks it, and read the security descriptor BuildKit gives each copied file."
minutes: 26
objectives:
  - Use the escape directive and write Windows paths in shell form, exec form, COPY and WORKDIR correctly
  - Change the shell with SHELL, and write PowerShell RUN steps that fail on errors and wait for installers
  - Build a Windows image on Linux with a Linux stage that does the work and a Windows stage that only copies
  - Read what BuildKit records for a Windows image, from WORKDIR to the ACLs of copied files
sources:
  - title: Dockerfile reference
    url: https://docs.docker.com/reference/dockerfile/
  - title: Dockerfile on Windows
    url: https://learn.microsoft.com/en-us/virtualization/windowscontainers/manage-docker/manage-windows-dockerfile
  - title: Optimize Windows Dockerfiles
    url: https://learn.microsoft.com/en-us/virtualization/windowscontainers/manage-docker/optimize-windows-dockerfile
resources:
  - title: PowerShell releases
    url: https://github.com/PowerShell/PowerShell/releases
    kind: tool
    note: "The zip packages for Windows, with a hashes.sha256 file for each release."
  - title: .NET images for Windows
    url: https://github.com/dotnet/dotnet-docker
    kind: tool
    note: "The SDK images for Nano Server include PowerShell; their Dockerfiles show multi-stage Windows builds."
  - title: Security descriptor structure
    url: https://learn.microsoft.com/en-us/windows/win32/secauthz/security-descriptors
    kind: docs
    note: "The binary layout behind MSWINDOWS.rawsd: owner, group and the access control lists."
---

## Same instructions, Windows rules

A Windows Dockerfile has `FROM`, `RUN`, `COPY`, `CMD` and the rest, and `docker build` reads it the same way. What changes is Windows itself: `\` separates paths, the default shell is `cmd`, paths have drive letters, and files carry ACLs rather than modes. Microsoft's page on Dockerfiles for Windows and the Dockerfile reference each have notes for these, gathered in this lesson.

This lesson's node is Linux, and BuildKit there can build a Windows image as long as no step has to run inside it. A `RUN` in a Windows stage cannot:

```console runnable
$ cat Dockerfile
# escape=`
FROM mcr.microsoft.com/windows/nanoserver:ltsc2022
COPY testfile.txt c:\
RUN dir c:\
$ docker buildx build --progress=plain --platform windows/amd64 -t win-esc .
…
#7 [3/3] RUN dir c:\
#7 ERROR: process "cmd /S /C dir c:\\" did not complete successfully: unable to find user ContainerUser: no matching entries in passwd file
…
ERROR: failed to build: failed to solve: process "cmd /S /C dir c:\\" did not complete successfully: unable to find user ContainerUser: no matching entries in passwd file
```

The `…` stand for the loading steps and for the Dockerfile excerpt BuildKit prints with the error; the full output of this build is further down. BuildKit on Linux runs a `RUN` step as a Linux container, which fails the way `docker run` did in the first lesson, at the user lookup. The error shows the command as `cmd /S /C dir c:\\`: the Windows default shell was applied, and the quoting of the message doubles the backslash. On a Windows host, the same Dockerfile builds and the `RUN` lists `C:`.

## The escape character

The Dockerfile reference introduces the `escape` directive: "The `escape` directive sets the character used to escape characters in a Dockerfile. If not specified, the default escape character is `\`." It escapes both characters within a line and the end of a line, which is how an instruction spans lines. But (from the docs) "escaping is not performed in a `RUN` command, except at the end of a line."

On Windows, a path that ends in `\` collides with that. The reference's example has three lines, built here three ways on the node, with a `testfile.txt` containing `hi`.

**Without the directive, single backslashes.**

```console runnable
$ cat Dockerfile
FROM mcr.microsoft.com/windows/nanoserver:ltsc2022
COPY testfile.txt c:\
RUN dir c:\
$ docker buildx build --progress=plain --platform windows/amd64 -t win-esc .
#0 building with "default" instance using docker driver

#1 [internal] load build definition from Dockerfile
#1 transferring dockerfile: 122B done
#1 DONE 0.0s

#2 [internal] load metadata for mcr.microsoft.com/windows/nanoserver:ltsc2022
#2 DONE 0.1s

#3 [internal] load .dockerignore
#3 transferring context: 2B done
#3 DONE 0.0s
Dockerfile:2
--------------------
   1 |     FROM mcr.microsoft.com/windows/nanoserver:ltsc2022
   2 | >>> COPY testfile.txt c:\
   3 | >>> RUN dir c:\
   4 |     
--------------------
ERROR: failed to build: failed to solve: removing drive letter: No relative path specified in "c:"
```

The `\` at the end of line 2 continues the line, so lines 2 and 3 are one instruction, marked `>>>` on both: `COPY testfile.txt c:RUN dir c:`. Its last word, `c:`, is the destination, a drive with no path, and BuildKit stops before building anything.

**Without the directive, the reference's version.** The reference doubles the first backslash:

```console runnable
$ cat Dockerfile
FROM mcr.microsoft.com/windows/nanoserver:ltsc2022
COPY testfile.txt c:\\
RUN dir c:\
$ docker buildx build --progress=plain --platform windows/amd64 -t win-esc .
…
#6 [2/3] COPY testfile.txt c:\
#6 CACHED

#7 [3/3] RUN dir c:
#7 ERROR: process "cmd /S /C dir c:" did not complete successfully: unable to find user ContainerUser: no matching entries in passwd file
…
```

`c:\\` is an escaped backslash, so the `COPY` works, to `c:\`. The `\` at the end of line 3 still continues the line, into the empty line 4, and is removed: the command became `dir c:`, which in `cmd` lists the current directory of drive C, not its root. The reference describes the same trap on the legacy builder, whose output it shows (from the docs):

```text
Step 2/2 : COPY testfile.txt c:\RUN dir c:
GetFileAttributesEx c:RUN: The system cannot find the file specified.
```

**With the directive.** The directive must be the first line, as `` # escape=` ``:

```console runnable
$ cat Dockerfile
# escape=`
FROM mcr.microsoft.com/windows/nanoserver:ltsc2022
COPY testfile.txt c:\
RUN dir c:\
$ docker buildx build --progress=plain --platform windows/amd64 -t win-esc .
#0 building with "default" instance using docker driver

#1 [internal] load build definition from Dockerfile
#1 transferring dockerfile: 133B done
#1 DONE 0.0s

#2 [internal] load metadata for mcr.microsoft.com/windows/nanoserver:ltsc2022
#2 DONE 0.0s

#3 [internal] load .dockerignore
#3 transferring context: 2B done
#3 DONE 0.0s

#4 [1/3] FROM mcr.microsoft.com/windows/nanoserver:ltsc2022@sha256:8e17c72fbf586d21e7e5a4edf51d97d05ce2c095cbbd345246c69d151fb3ddb3
#4 resolve mcr.microsoft.com/windows/nanoserver:ltsc2022@sha256:8e17c72fbf586d21e7e5a4edf51d97d05ce2c095cbbd345246c69d151fb3ddb3 done
#4 DONE 0.0s

#5 [internal] load build context
#5 transferring context: 33B done
#5 DONE 0.0s

#6 [2/3] COPY testfile.txt c:\
#6 CACHED

#7 [3/3] RUN dir c:\
#7 ERROR: process "cmd /S /C dir c:\\" did not complete successfully: unable to find user ContainerUser: no matching entries in passwd file
------
 > [3/3] RUN dir c:\:
------
Dockerfile:4
--------------------
   2 |     FROM mcr.microsoft.com/windows/nanoserver:ltsc2022
   3 |     COPY testfile.txt c:\
   4 | >>> RUN dir c:\
   5 |     
--------------------
ERROR: failed to build: failed to solve: process "cmd /S /C dir c:\\" did not complete successfully: unable to find user ContainerUser: no matching entries in passwd file
```

Now `\` is an ordinary character, both lines mean what they say, and only the Linux node stops the `RUN`. Microsoft's page notes that "Only two values can be used as escape characters: `\` and `` ` ``." The backtick is PowerShell's own escape character, so it reads naturally in PowerShell steps, which continue lines with it:

```dockerfile
# escape=`
FROM mcr.microsoft.com/windows/servercore:ltsc2019
RUN powershell.exe -Command `
    $ErrorActionPreference = 'Stop'; `
    wget https://www.python.org/ftp/python/3.5.1/python-3.5.1.exe -OutFile c:\python-3.5.1.exe ; `
    Start-Process c:\python-3.5.1.exe -ArgumentList '/quiet InstallAllUsers=1 PrependPath=1' -Wait ; `
    Remove-Item c:\python-3.5.1.exe -Force
```

That example is Microsoft's (from Microsoft's docs), and its habits are worth copying:

- **`$ErrorActionPreference = 'Stop'`** makes PowerShell stop at the first failing command, so the `RUN` fails, the way `set -e` does for `sh`.
- **`Start-Process … -Wait`** waits for the installer. Microsoft's page: "You must also wait for the command to exit before you do anything else. Otherwise, the process will end prematurely without installing anything."
- **`Remove-Item` in the same `RUN`** deletes the installer before the layer is saved, so it never takes space in the image. Microsoft's optimization page makes the same point about grouping related actions into one `RUN`.
- **`$ProgressPreference = 'SilentlyContinue'`**, in another of Microsoft's examples, turns off `Invoke-WebRequest`'s progress bar for faster downloads.

## Paths in each instruction

Each instruction has its own rule for Windows paths:

- **Exec form is JSON, so every backslash is doubled.** The Dockerfile reference: "In exec form, you must escape backslashes." Its example, `RUN ["c:\windows\system32\tasklist.exe"]`, is not valid JSON, so it would be "treated as shell form" and "fail in an unexpected way". The correct line is `RUN ["c:\\windows\\system32\\tasklist.exe"]`. This holds whatever the escape directive says.
- **`COPY` and `ADD` destinations use forward slashes.** Microsoft's page: "On Windows, the destination format must use forward slashes", as in `COPY test1.txt c:/temp/`, and "the following format with backslashes won't work: `COPY test1.txt c:\temp\`". That example assumes the default escape character, which eats the last `\`; with `` # escape=` `` a backslash destination worked in the builds above. Forward slashes work in both.
- **`ADD` does not unpack archives on Windows.** From Microsoft's docs: "on Linux the `ADD` instruction will expand compressed packages on copy. This functionality is not available in Windows."
- **`WORKDIR` with the default escape doubles backslashes**: Microsoft's example is `WORKDIR c:\\windows`.
- **`CMD` in shell form**, per Microsoft, needs "forward slashes or have escaped backslashes", as in `CMD c:\\Apache24\\bin\\httpd.exe -w`, again with the default escape.
- **`--chmod` and `--chown` are not supported.** The Dockerfile reference says so for both flags: "The `--chmod` flag is not supported when building Windows containers." A build with `COPY --chmod=755` for `windows/amd64` still finished without error on this node; it does not give Windows file permissions.
- **`VOLUME` destinations** must be, per the reference, "a non-existing or empty directory" or "a drive other than `C:`".

## SHELL

The Dockerfile reference: "The default shell on Linux is `["/bin/sh", "-c"]`, and on Windows is `["cmd", "/S", "/C"]`." `SHELL` changes it for the shell form of `RUN`, `CMD` and `ENTRYPOINT`, and "The `SHELL` instruction must be written in JSON form". Its example of how each `RUN` is executed (from the docs):

```dockerfile
FROM microsoft/windowsservercore

# Executed as cmd /S /C echo default
RUN echo default

# Executed as cmd /S /C powershell -command Write-Host default
RUN powershell -command Write-Host default

# Executed as powershell -command Write-Host hello
SHELL ["powershell", "-command"]
RUN Write-Host hello

# Executed as cmd /S /C echo hello
SHELL ["cmd", "/S", "/C"]
RUN echo hello
```

Without `SHELL`, every PowerShell step starts `cmd.exe` first, which then starts PowerShell. The reference calls that "inefficient for two reasons": an extra command processor, and a `powershell -command` prefix on every `RUN`. `SHELL ["powershell", "-command"]` removes both.

`powershell` is Windows PowerShell 5.1, which Server Core has. Nano Server has no PowerShell at all, as the base images lesson showed, so a Nano Server image that wants PowerShell must add PowerShell 7, whose command is `pwsh`.

## Where to get PowerShell 7 for Nano Server

Microsoft publishes two families of Nano Server images with `pwsh` in them. Compare their dates:

```console runnable
$ for r in mcr.microsoft.com/powershell:lts-nanoserver-ltsc2022 mcr.microsoft.com/dotnet/sdk:10.0-nanoserver-ltsc2022; do
>   echo "$r $(docker buildx imagetools inspect $r --format '{{.Image.Created}} {{.Image.OSVersion}}')"
> done
mcr.microsoft.com/powershell:lts-nanoserver-ltsc2022 2024-04-10 17:43:18.3403614 +0000 UTC 10.0.20348.2402
mcr.microsoft.com/dotnet/sdk:10.0-nanoserver-ltsc2022 2026-09-09 00:19:31.8563733 +0000 UTC 10.0.20348.5622
```

The PowerShell image was last built in April 2024, on revision 2402 of Windows Server 2022, and has missed every monthly fix since. The .NET SDK image was built this month on revision 5622, and carries PowerShell because the SDK uses it, but it is a 521 MB download meant for building .NET apps.

The third way is to put PowerShell in yourself: it ships as a zip for Windows. Unpacking a zip is work that needs a `RUN`, and a `RUN` in a Windows stage cannot run on Linux, but it can run in a Linux stage. A multi-stage build lets a Linux stage download and unpack, and a Windows stage copy the result.

## Building it on Linux

The lab directory has a script:

```console runnable
$ cd /home/learner/lab/win/ps
$ cat hello.ps1
Write-Host "$env:GREETING from PowerShell $($PSVersionTable.PSVersion)"
```

`$env:GREETING` reads an environment variable, and `$($PSVersionTable.PSVersion)` inserts PowerShell's version. The Dockerfile:

```dockerfile
# escape=`
FROM --platform=$BUILDPLATFORM alpine:3.22 AS pwsh
ADD --checksum=sha256:02fe458be20493fbdf43f61ea20610b811ee6c738ab1676c61b9cfcd1a33c860 `
    https://github.com/PowerShell/PowerShell/releases/download/v7.6.6/PowerShell-7.6.6-win-x64.zip /pwsh.zip
RUN mkdir /pwsh && unzip -q /pwsh.zip -d /pwsh

FROM mcr.microsoft.com/windows/nanoserver:ltsc2022
COPY --from=pwsh /pwsh C:/pwsh/
SHELL ["C:\\pwsh\\pwsh.exe", "-NoLogo", "-Command"]
WORKDIR C:\app
COPY hello.ps1 .
ENV GREETING=hi
CMD .\hello.ps1
```

Line by line:

- **`` # escape=` ``** makes the backtick the escape character, so `C:\app` and `.\hello.ps1` keep their backslashes. The `ADD` continues onto the next line with a backtick.
- **`FROM --platform=$BUILDPLATFORM alpine:3.22 AS pwsh`** starts a Linux stage on the builder's own platform, `linux/arm64` here, whatever the target is. Its `RUN` runs natively.
- **`ADD --checksum=sha256:… <url> /pwsh.zip`** downloads PowerShell 7.6.6 for Windows x64 and fails the build unless the file's SHA-256 matches. The hash comes from the release's `hashes.sha256` file, shown below.
- **`RUN mkdir /pwsh && unzip -q /pwsh.zip -d /pwsh`** unpacks it with BusyBox's `unzip`, quietly (`-q`), into `/pwsh` (`-d`).

The release's hash file is UTF-16 text, with a zero byte after each character, so strip those before `grep`:

```console runnable
$ curl -sL https://github.com/PowerShell/PowerShell/releases/download/v7.6.6/hashes.sha256 | tr -d '\000\r' | grep win-x64.zip
02fe458be20493fbdf43f61ea20610b811ee6c738ab1676c61b9cfcd1a33c860 *PowerShell-7.6.6-win-x64.zip
```

`tr -d '\000\r'` deletes the zero bytes and carriage returns. The `*` before the name means the hash was computed in binary mode, as `sha256sum` writes it.

The rest of the Dockerfile:

- **`FROM mcr.microsoft.com/windows/nanoserver:ltsc2022`** starts the Windows stage.
- **`COPY --from=pwsh /pwsh C:/pwsh/`** copies the unpacked folder from the Linux stage to `C:\pwsh`, with a forward-slash destination.
- **`SHELL ["C:\\pwsh\\pwsh.exe", "-NoLogo", "-Command"]`** makes `pwsh` the shell by its full path, since `C:\pwsh` is not on Nano Server's `PATH`. It is JSON, so the backslashes are doubled, directive or not. `-NoLogo` hides the banner and `-Command` runs the rest of the line.
- **`WORKDIR C:\app`**, **`COPY hello.ps1 .`** and **`ENV GREETING=hi`** set the directory, copy the script into it and set the variable it prints.
- **`CMD .\hello.ps1`** is shell form, so it runs through the `SHELL`.

```console runnable
$ docker buildx build --progress=plain --platform windows/amd64 -t win-ps .
…
#5 [pwsh 2/3] ADD --checksum=sha256:02fe458be20493fbdf43f61ea20610b811ee6c738ab1676c61b9cfcd1a33c860     https://github.com/PowerShell/PowerShell/releases/download/v7.6.6/PowerShell-7.6.6-win-x64.zip /pwsh.zip
#5 DONE 30.2s
…
#10 [pwsh 3/3] RUN mkdir /pwsh && unzip -q /pwsh.zip -d /pwsh
#10 DONE 2.3s

#11 [stage-1 2/4] COPY --from=pwsh /pwsh C:/pwsh/
#11 DONE 0.3s

#12 [stage-1 3/4] WORKDIR C:\app
#12 DONE 0.0s

#13 [stage-1 4/4] COPY hello.ps1 .
#13 DONE 0.0s

#14 exporting to image
#14 exporting layers
#14 exporting layers 28.1s done
#14 exporting manifest sha256:fc7db6b7e79426c183d34f30e32efd43f1d14a7e06203854e156184c988de9af done
#14 exporting config sha256:b2bff1270acf47100cf981e47290abd1f0f994023beff9a03c23152b3938c09c done
#14 exporting attestation manifest sha256:86e84ca81883c5a742b2ed6f8437706ebd48350a5227fd24a6ff7e16e8268583 done
#14 exporting manifest list sha256:36ed1dc00530d88d5a51a0393f173c10fbba8fb3124bf0878e61ca7d1d0cf021 done
#14 naming to docker.io/library/win-ps:latest done
#14 DONE 28.1s
```

The `…` stand for the loading steps, the cached `FROM` steps of both stages and a second, 0.2-second entry for the `ADD`. The whole build took 62 seconds with Nano Server already in the store:

- **`#5`**: the download, 106 MB in 30 seconds, checked against the hash.
- **`#10`**: the `RUN` in the Linux stage, which works because that stage is Linux.
- **`#11` to `#13`**: the Windows stage, labelled `stage-1` because it has no name; only copies and metadata.
- **`#14`**: the export spends 28 seconds compressing the new layers.

### What was built

```console runnable
$ docker image inspect win-ps --format '{{json .Config}}'
{"User":"ContainerUser","Env":["GREETING=hi"],"Cmd":["C:\\pwsh\\pwsh.exe","-NoLogo","-Command",".\\hello.ps1"],"WorkingDir":"\\app","ArgsEscaped":true,"Shell":["C:\\pwsh\\pwsh.exe","-NoLogo","-Command"]}
```

- **`User`** is still `ContainerUser`, inherited from Nano Server.
- **`Cmd`** is the shell-form `CMD` turned into exec form through `Shell`: pwsh with `.\hello.ps1` as its last argument.
- **`WorkingDir`** is `\app`: BuildKit dropped the drive letter, and Windows reads the path on the system drive.
- **`ArgsEscaped`** is `true`, a Windows-only field that tells the Engine the command line is already quoted as Windows expects.
- **`Shell`** keeps the `SHELL` for images built on top of this one.

The history records each instruction:

```console runnable
$ docker history win-ps --no-trunc --format '{{.CreatedBy}}'
CMD ["C:\\pwsh\\pwsh.exe" "-NoLogo" "-Command" ".\\hello.ps1"]
ENV GREETING=hi
COPY hello.ps1 . # buildkit
WORKDIR /app
SHELL [C:\pwsh\pwsh.exe -NoLogo -Command]
COPY /pwsh C:/pwsh/ # buildkit
Apply image 10.0.20348.5622
```

`WORKDIR /app` shows the stored form with forward slashes. The layers, from the saved image's manifest:

```console runnable
$ docker image save win-ps -o win-ps.tar && mkdir -p img && tar -xf win-ps.tar -C img
$ idx=$(jq -r '.manifests[0].digest' img/index.json | cut -d: -f2)
$ man=$(jq -r '.manifests[] | select(.platform.os=="windows") | .digest' img/blobs/sha256/$idx | cut -d: -f2)
$ jq -r '.layers[] | "\(.digest[7:19])  \(.size)"' img/blobs/sha256/$man
5ccf192ddcd0  120770243
7fd918f4bc1a  108314577
1fb6da996c9c  433
1226522177e1  590
```

`index.json` points to the tag's manifest list, the list's `windows` entry to the manifest, and the manifest lists the layers with their compressed sizes: Nano Server's 121 MB, PowerShell's 108 MB, and two tiny layers for `WORKDIR`, which creates a directory, and the script.

### The ACLs BuildKit wrote

Windows files carry ACLs, and `COPY` on Linux has no Windows ACLs to copy, so BuildKit writes one. List the start of the PowerShell layer:

```console runnable
$ tar -tzf img/blobs/sha256/7fd918f4bc1a* | head -4
Hives
Files
Files/pwsh/
Files/pwsh/Accessibility.dll
```

A Windows layer has two roots: `Files`, the `C:` drive's changes, and `Hives`, the registry's, empty here. Each file's security descriptor is in the `MSWINDOWS.rawsd` header you met in the first lesson. A short Python script decodes it:

```python
import base64, struct, sys, tarfile

def sid(b, o):
    n = b[o + 1]
    auth = int.from_bytes(b[o + 2:o + 8], "big")
    subs = struct.unpack_from("<%dI" % n, b, o + 8)
    return "S-1-%d-" % auth + "-".join(map(str, subs))

names = {"S-1-5-32-544": "Administrators", "S-1-5-18": "SYSTEM", "S-1-5-32-545": "Users"}
layer, path = sys.argv[1], sys.argv[2]
for m in tarfile.open(layer, "r:gz"):
    if m.name == path:
        b = base64.b64decode(m.pax_headers["MSWINDOWS.rawsd"])
        owner, group, sacl, dacl = struct.unpack_from("<4I", b, 4)
        print("owner", names[sid(b, owner)], "group", names[sid(b, group)])
        count = struct.unpack_from("<H", b, dacl + 4)[0]
        o = dacl + 8
        for _ in range(count):
            kind, flags, size, mask = struct.unpack_from("<BBHI", b, o)
            print("allow" if kind == 0 else kind, hex(mask), names[sid(b, o + 8)])
            o += size
        break
```

A security descriptor in binary starts with a header whose four 32-bit numbers, from byte 4, are the offsets of the owner, the group, the audit list and the access list. `sid` turns a security identifier into its `S-1-…` text form, and `names` maps the three well-known ones. The access list has a count of entries at offset 4 and the entries from offset 8, each with a type, flags, size, access mask and SID:

```console runnable
$ python3 sd.py img/blobs/sha256/7fd918f4bc1a* Files/pwsh/pwsh.exe
owner Administrators group SYSTEM
allow 0x1f01ff Administrators
allow 0x1f01ff SYSTEM
allow 0x1200a9 Users
```

- **Owner Administrators, group SYSTEM.**
- **`0x1f01ff`** is full control, for Administrators and SYSTEM.
- **`0x1200a9`** is read and execute, for `Users`, which `ContainerUser` belongs to. So Nano Server's default user can run `C:\pwsh\pwsh.exe`, and nobody but administrators can change it.

On a Windows host, `docker run --rm win-ps` runs the script through `pwsh`. Here it stops at the user lookup, like every Windows image. Clean up the saved files:

```console runnable
$ rm -rf img win-ps.tar
```

## Users and secrets

`USER` names a Windows account. The Dockerfile reference: "On Windows, the user must be created first if it's not a built-in account. This can be done with the `net user` command called as part of a Dockerfile." Its example:

```dockerfile
FROM microsoft/windowsservercore
# Create Windows user in the container
RUN net user /add patrick
# Set it for subsequent commands
USER patrick
```

For most images, the built-in `ContainerUser` is the right choice, as the isolation lesson explained.

Build secrets work differently too. The reference's note on `RUN --mount=type=secret` for Windows (from the docs): "the secret is delivered as a single-file, read-only bind mount (there is no `tmpfs`). An explicit `target` is required because there is no default `/run/secrets/` location, e.g. `--mount=type=secret,id=mysecret,target=C:/path/to/secret`. Use forward slashes in the target". The file is readable only by SYSTEM, Administrators and BuildKit, so "the `RUN` step must execute as an administrator (e.g. `USER ContainerAdministrator`) to read the secret."

```quiz
id: escape-trap
question: "Without an escape directive, a Dockerfile has `COPY app.zip c:\\` on one line and `RUN dir c:\\` on the next, each ending with one backslash. What does the builder see?"
options:
  - text: "One instruction: the first backslash continues the COPY line into the RUN line"
    correct: true
  - text: "Two instructions, with both paths ending in a backslash"
    why: "A backslash at the end of a line is a line continuation by default."
  - text: "A syntax error pointing at the backslash"
    why: "The parser accepts it; the result is just not what was meant."
  - text: "Two instructions, with the RUN step skipped"
    why: "The lines are joined; nothing is skipped."
explain: "With the default escape character, a backslash at the end of a line joins the next line. An escape directive that sets a backtick, on the first line, makes backslashes ordinary."
```

```quiz
id: exec-json
question: "Which exec form line runs `c:\\tools\\app.exe` correctly on Windows?"
options:
  - text: "CMD [\"c:\\\\tools\\\\app.exe\"]"
    correct: true
  - text: "CMD [\"c:\\tools\\app.exe\"]"
    why: "`\\a` is not a valid JSON escape, so the line is not JSON and falls back to shell form."
  - text: "CMD ['c:\\\\tools\\\\app.exe']"
    why: "JSON needs double quotes."
  - text: "CMD [c:/tools/app.exe]"
    why: "Without quotes it is not JSON either."
explain: "Exec form is JSON: double quotes and doubled backslashes, whatever the escape directive says."
```

```quiz
id: linux-build
question: "A CI runner has only Linux. Which Windows image can it build with BuildKit?"
options:
  - text: "One whose Windows stages only use FROM, COPY, ADD and metadata instructions, with any RUN in Linux stages"
    correct: true
  - text: "Any Windows image, since BuildKit emulates Windows"
    why: "There is no Windows emulation; RUN in a Windows stage fails."
  - text: "None: Windows images can only be built on Windows"
    why: "COPY-only Windows stages build fine on Linux."
  - text: "Only images based on Server Core"
    why: "The base does not matter; what matters is whether a Windows stage must run a command."
explain: "BuildKit runs RUN as a container of the stage's OS. Linux stages can prepare files that Windows stages copy."
```

```command
id: shell-pwsh
question: "Write the SHELL instruction that makes `pwsh` the shell with the arguments `-NoLogo` and `-Command`, assuming pwsh.exe is on the PATH."
accept:
  - 'SHELL ["pwsh", "-NoLogo", "-Command"]'
  - 'SHELL ["pwsh","-NoLogo","-Command"]'
  - 'SHELL ["pwsh.exe", "-NoLogo", "-Command"]'
pattern: '^SHELL \["pwsh(\.exe)?", ?"-NoLogo", ?"-Command"\]$'
placeholder: SHELL …
```

```mistakes Common mistakes
- **Ending a Windows path with `\` under the default escape.** It joins the next line; put `` # escape=` `` on the first line.
- **Single backslashes in exec form.** JSON needs `\\`, with any escape directive.
- **Backslash destinations in `COPY` without the directive.** Use forward slashes, as Microsoft recommends.
- **Relying on `ADD` to unpack an archive for Windows.** It does not; unpack in a stage that can run commands.
- **Expecting `--chmod` or `--chown` to set Windows permissions.** They are not supported for Windows containers.
- **Running installers without `-Wait`.** The step ends before the installer does, and nothing is installed.
- **Basing new images on stale PowerShell images.** Check `Created`; copy PowerShell from its release zip or use a current image.
```

## Practice

```task
id: pwsh-on-nano
title: PowerShell 7 on Nano Server, built on Linux
goal: |
  `~/lab/win/ps` has a script, `hello.ps1`. Write a `Dockerfile` there and build an image tagged `win-ps` for `windows/amd64`:

  - the first line sets the escape character to a backtick
  - a Linux stage based on `alpine:3.22`, running on the builder's own platform, downloads `https://github.com/PowerShell/PowerShell/releases/download/v7.6.6/PowerShell-7.6.6-win-x64.zip` with `ADD --checksum=sha256:02fe458be20493fbdf43f61ea20610b811ee6c738ab1676c61b9cfcd1a33c860` and unzips it into `/pwsh`
  - the final stage, based on `mcr.microsoft.com/windows/nanoserver:ltsc2022`, copies `/pwsh` to `C:/pwsh/`
  - `SHELL` makes `C:\pwsh\pwsh.exe` the shell with `-NoLogo` and `-Command`
  - the working directory is `C:\app`, `hello.ps1` is copied into it, `GREETING` is `hi`, and the shell-form `CMD` runs `.\hello.ps1`
hints:
  - "Start the Linux stage with `FROM --platform=$BUILDPLATFORM alpine:3.22 AS pwsh`."
  - "In the JSON of `SHELL`, write each backslash twice."
  - "The download is 106 MB and the export compresses it: the build takes about a minute."
setup: |
  docker rmi -f win-ps >/dev/null 2>&1 || true
  rm -rf /home/learner/lab/win/ps && mkdir -p /home/learner/lab/win/ps
  printf '%s\n' 'Write-Host "$env:GREETING from PowerShell $($PSVersionTable.PSVersion)"' > /home/learner/lab/win/ps/hello.ps1
checks:
  - name: The Dockerfile starts with the escape directive
    run: head -1 /home/learner/lab/win/ps/Dockerfile
    expect: "# escape=`"
  - name: The download is checked against its hash
    run: grep -c 'checksum=sha256:02fe458be20493fbdf43f61ea20610b811ee6c738ab1676c61b9cfcd1a33c860' /home/learner/lab/win/ps/Dockerfile
    expect: "1"
  - name: win-ps is a Windows image
    run: docker image inspect win-ps --format '{{.Os}}/{{.Architecture}}'
    expect: windows/amd64
  - name: The shell is pwsh by its full path
    run: docker image inspect win-ps --format '{{json .Config.Shell}}'
    expect: '["C:\\pwsh\\pwsh.exe","-NoLogo","-Command"]'
  - name: CMD runs the script through the shell
    run: docker image inspect win-ps --format '{{json .Config.Cmd}}'
    expect: '["C:\\pwsh\\pwsh.exe","-NoLogo","-Command",".\\hello.ps1"]'
  - name: The working directory and user are right
    run: docker image inspect win-ps --format '{{.Config.WorkingDir}} {{.Config.User}} {{json .Config.Env}}'
    expect: '\app ContainerUser ["GREETING=hi"]'
  - name: pwsh.exe is in the image at C:\pwsh
    run: docker rm -f -v ps-check >/dev/null 2>&1; docker create --name ps-check win-ps >/dev/null 2>&1; docker export ps-check | tar -t | grep -c '^Files/pwsh/pwsh.exe$'; docker rm -f -v ps-check >/dev/null 2>&1
    expect: "1"
solution: |
  cd /home/learner/lab/win/ps
  cat > Dockerfile <<'EOF'
  # escape=`
  FROM --platform=$BUILDPLATFORM alpine:3.22 AS pwsh
  ADD --checksum=sha256:02fe458be20493fbdf43f61ea20610b811ee6c738ab1676c61b9cfcd1a33c860 `
      https://github.com/PowerShell/PowerShell/releases/download/v7.6.6/PowerShell-7.6.6-win-x64.zip /pwsh.zip
  RUN mkdir /pwsh && unzip -q /pwsh.zip -d /pwsh

  FROM mcr.microsoft.com/windows/nanoserver:ltsc2022
  COPY --from=pwsh /pwsh C:/pwsh/
  SHELL ["C:\\pwsh\\pwsh.exe", "-NoLogo", "-Command"]
  WORKDIR C:\app
  COPY hello.ps1 .
  ENV GREETING=hi
  CMD .\hello.ps1
  EOF
  docker buildx build --platform windows/amd64 -t win-ps .
```
