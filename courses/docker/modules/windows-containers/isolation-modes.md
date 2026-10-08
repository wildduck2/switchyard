---
id: isolation-modes
title: Process and Hyper-V isolation
summary: "A Windows container runs in one of two ways. Process isolation shares the host's kernel, as Linux containers do: fast, dense, and bound to the host's Windows build. Hyper-V isolation gives each container a small VM with its own kernel: slower to start, but a real security boundary that also runs older images. Learn what each isolates, how the host sees a container's processes, the defaults, the flag and the daemon option, how memory, CPU and disk limits map to job objects and the VM, the Windows-only flags a Linux CLI refuses, and the two container accounts."
minutes: 18
sandbox: none
objectives:
  - Explain what process isolation shares and isolates, and what Hyper-V isolation adds
  - Set the isolation per container and per daemon, and know the defaults on Windows Server and Windows 11
  - Map memory, CPU and disk limits to job objects and the utility VM, and read their Windows-only flags
  - Choose the isolation and the user account for a workload by its trust and version needs
sources:
  - title: Isolation modes
    url: https://learn.microsoft.com/en-us/virtualization/windowscontainers/manage-containers/hyperv-container
  - title: Secure Windows containers
    url: https://learn.microsoft.com/en-us/virtualization/windowscontainers/manage-containers/container-security
  - title: Implementing resource controls for Windows containers
    url: https://learn.microsoft.com/en-us/virtualization/windowscontainers/manage-containers/resource-controls
  - title: Windows container requirements
    url: https://learn.microsoft.com/en-us/virtualization/windowscontainers/deploy-containers/system-requirements
  - title: docker container run
    url: https://docs.docker.com/reference/cli/docker/container/run/
  - title: dockerd
    url: https://docs.docker.com/reference/cli/dockerd/
resources:
  - title: Job objects
    url: https://learn.microsoft.com/en-us/windows/win32/procthread/job-objects
    kind: docs
    note: "The Windows mechanism that groups a container's processes and applies its limits."
  - title: IIS ServiceMonitor
    url: https://github.com/microsoft/IIS.ServiceMonitor
    kind: tool
    note: "The entrypoint that keeps a container alive while a Windows service runs, used by the IIS and ASP.NET images."
  - title: Hardware devices in containers
    url: https://learn.microsoft.com/en-us/virtualization/windowscontainers/deploy-containers/hardware-devices-in-containers
    kind: docs
    note: "Which device classes a process-isolated container can use with --device class/GUID."
---

## Two ways to run the same image

Microsoft's isolation page starts with what the two modes have in common (from Microsoft's docs): "Containers running under both isolation modes are created, managed, and function identically. They also produce and consume the same container images. The difference between the isolation modes is to what degree of isolation is created between the container, the host operating system, and all of the other containers running on that host."

```diagram windows-isolation
```

## Process isolation

The same page (from Microsoft's docs): "With process isolation, multiple container instances run concurrently on a given host with isolation provided through namespace, resource control, and other process isolation technologies. When running in this mode, containers share the same kernel with the host as well as each other. This is approximately the same as how Linux containers run."

The namespaces Windows gives each container:

- the file system,
- the registry,
- network ports,
- the process and thread ID space,
- the Object Manager namespace, where Windows names its kernel objects such as events, mutexes and named pipes.

Some openings through that boundary are allowed, when you ask for them: mapping files or volumes from the host, a named pipe, a port, a shared network namespace (as in a Kubernetes pod), and host devices. Some are not supported at all (from Microsoft's docs): "shared memory", "sharing synchronization objects (semaphores, mutexes, etc)" and "shared process namespaces". So there is no Windows equivalent of `--ipc=host` or `--pid=host`.

Because the kernel is shared, the image's Windows build must fit the host's, by the tables of the previous lesson.

## Hyper-V isolation

From Microsoft's docs: "With Hyper-V isolation, multiple container instances run concurrently on a host; however, each container runs inside of a highly optimized virtual machine and effectively gets its own kernel. The presence of the virtual machine provides hardware-level isolation between each container as well as the container host."

That VM is the utility VM, and it boots from the `UtilityVM` folder you found in the Nano Server layer in the first lesson, with its own `ntoskrnl.exe` and UEFI boot loader. Because the kernel comes with the image, an older image runs on a newer host. The cost is a VM per container: more memory, slower starts, and the Hyper-V role must be installed on the host. If the host is itself a Hyper-V VM, it needs nested virtualization, which Microsoft's requirements page lists as "At least 4 GB RAM available for the virtualized Hyper-V host" and "at least two virtual processors".

### What the host sees

Microsoft's isolation page demonstrates the difference with a `ping` (from Microsoft's docs). A process-isolated container:

```text
docker run -d mcr.microsoft.com/windows/servercore:ltsc2019 ping localhost -t
```

`docker top` shows the process inside it:

```text
docker top 1f8bf89026c8f66921a55e773bac1c60174bb6bab52ef427c6c8dbc8698f9d7a
3964 ping
```

And PowerShell's `get-process` on the host finds the same process, with the same ID:

```text
get-process -Name ping

Handles  NPM(K)    PM(K)      WS(K) VM(M)   CPU(s)     Id  SI ProcessName
-------  ------    -----      ----- -----   ------     --  -- -----------
     67       5      820       3836 ...71     0.03   3964   3 PING
```

It is one process, visible from both sides, like a Linux container's processes in `ps` on its host. Now with Hyper-V isolation:

```text
docker run -d --isolation=hyperv mcr.microsoft.com/windows/servercore:ltsc2019 ping localhost -t
```

`docker top` reports ping as process 1732, but the host cannot find it:

```text
get-process -Name ping
get-process : Cannot find a process with the name "ping". Verify the process name and call the cmdlet again.
```

The error's PowerShell details, four more lines, are cut. What the host does see is the VM's worker process:

```text
get-process -Name vmwp

Handles  NPM(K)    PM(K)      WS(K) VM(M)   CPU(s)     Id  SI ProcessName
-------  ------    -----      ----- -----   ------     --  -- -----------
   1737      15    39452      19620 ...61     5.55   2376   0 vmwp
```

`vmwp` is the Hyper-V virtual machine worker process. The ping runs on the utility VM's kernel, which the host's process list does not reach.

## Choosing the isolation

`docker run` and `docker create` take `--isolation`. The `docker run` reference lists its Windows values:

| Value | Description |
| --- | --- |
| `default` | "Use the value specified by the Docker daemon's `--exec-opt` or system default" |
| `process` | "Shared-kernel namespace isolation." |
| `hyperv` | "Hyper-V hypervisor partition-based isolation." |

And the defaults: "The default isolation on Windows server operating systems is `process`, and `hyperv` on Windows client operating systems, such as Windows 10. Process isolation has better performance, but requires that the image and host use the same kernel version."

On Windows 10 and 11, process isolation must be asked for, and Microsoft's page warns that it "is meant for development/testing" and needs "Windows 10 build 17763+" and "Engine 18.09 or newer". Production belongs on Windows Server.

To change a daemon's default, use the `dockerd` option the reference shows:

```console
> dockerd --exec-opt isolation=hyperv
```

or the same in the Windows daemon's configuration file, `C:\ProgramData\docker\config\daemon.json`, as Microsoft's compatibility page does:

```json
{
    "exec-opts":["isolation=hyperv"]
}
```

A container's isolation is recorded in its host config, which `docker inspect --format '{{json .HostConfig.Isolation}}'` prints as `"process"` or `"hyperv"` on Windows.

### On a Linux Engine

`--isolation` exists on Linux too, with one value. The `docker run` reference: "On Linux, the only supported is the `default` option which uses Linux namespaces." On this course's Linux nodes:

```console
$ docker run --rm --isolation=hyperv alpine:3.22 true
docker: Error response from daemon: invalid isolation (hyperv): linux only supports 'default'

Run 'docker run --help' for more information
$ docker run --rm --isolation=process alpine:3.22 true
docker: Error response from daemon: invalid isolation (process): linux only supports 'default'

Run 'docker run --help' for more information
$ docker run --rm --isolation=default alpine:3.22 true
$ docker info --format '{{json .Isolation}} {{.OSType}}'
"" linux
```

The Engine rejects `hyperv` and `process` with exit code 125, and accepts `default`. `docker info` reports the daemon's default isolation in `.Isolation`, empty on Linux; a Windows Server Engine reports `process` there.

## Resource limits

Microsoft's resource controls page describes how limits are applied (from Microsoft's docs): "Windows containers utilize job objects to group and track processes associated with each container. Resource controls are implemented on the parent job object associated with the container." A job object is the Windows way to group processes and cap their CPU, memory and I/O, the role cgroups play on Linux. Under Hyper-V isolation, the limits apply twice (from Microsoft's docs): "resource controls are applied both to the virtual machine as well as to the job object of the container running inside the virtual machine automatically".

The page maps each `docker run` flag to the HCS field that receives it and to how each mode enforces it:

| Flag | HCS field | Process isolation | Hyper-V isolation |
| --- | --- | --- | --- |
| `--memory` | `MemoryMaximumInMB` | `JOB_OBJECT_LIMIT_JOB_MEMORY` | the VM's memory |
| `--cpus` | `ProcessorCount` | simulated with a hard CPU rate cap | the number of virtual processors |
| `--cpu-percent` | `ProcessorMaximum` | `JOB_OBJECT_CPU_RATE_CONTROL_HARD_CAP` | hypervisor limits on virtual processors |
| `--cpu-shares` | `ProcessorWeight` | `JOB_OBJECT_CPU_RATE_CONTROL_WEIGHT_BASED` | hypervisor processor weights |
| `--io-maxbandwidth`, `--io-maxiops` | `StorageBandwidthMaximum`, `StorageIOPSMaximum` | I/O rate control on the job object | the same |
| `--storage-opt size=` | `StorageSandboxSize` | the size of the container's scratch space | the same |

For both storage rows, the page's table lists the job object's I/O rate control in the last two columns. `StorageSandboxSize` itself is the size of the container's writable scratch space, 20 GB unless you set it, as the networking and storage lesson shows.

Four of these flags exist only for Windows. The `docker run` reference lists `--cpu-count` as "CPU count (Windows only)", `--cpu-percent` as "CPU percent (Windows only)", `--io-maxbandwidth` as "Maximum IO bandwidth limit for the system drive (Windows only)" and `--io-maxiops` as "Maximum IOps limit for the system drive (Windows only)". A CLI talking to a Linux Engine hides them from the help:

```console
$ docker run --help | grep -E "cpu-count|cpu-percent|io-max|isolation"
      --isolation string                 Container isolation technology
```

and refuses them before calling the Engine:

```console
$ docker run --rm --cpu-count 2 alpine:3.22 true
"--cpu-count" is only supported on a Docker daemon running on windows, but the Docker daemon is running on linux
$ docker run --rm --io-maxiops 100 alpine:3.22 true
"--io-maxiops" is only supported on a Docker daemon running on windows, but the Docker daemon is running on linux
```

There is no `Error response from daemon` here: the CLI knows which OS each flag is for and asked the Engine its OS when it connected. `--cpu-percent` and `--io-maxbandwidth` give the same message with their own names, all with exit code 1.

### Memory looks different inside

The `docker run` reference shows how a 2 GB limit looks from inside each mode. With process isolation, "Windows reports the full memory of the host system, not the limit to applications running inside the container" (from the docs, cut to the first line):

```console
PS C:\> docker run -it -m 2GB --isolation=process microsoft/nanoserver powershell Get-ComputerInfo *memory*

CsTotalPhysicalMemory      : 17064509440
…
```

With Hyper-V isolation, "Windows creates a utility VM that is big enough to hold the memory limit, plus the minimal OS needed to host the container. That size is reported as "Total Physical Memory."":

```console
PS C:\> docker run -it -m 2GB --isolation=hyperv microsoft/nanoserver powershell Get-ComputerInfo *memory*

CsTotalPhysicalMemory      : 2683355136
…
```

About 17 GB, the host's memory, against about 2.7 GB, the VM's. An app that sizes its caches from the total memory needs to be told its limit under process isolation. Each container also runs a few Windows system processes of its own, so, as Microsoft's page puts it, "the memory cap must be high enough to allow for them."

### Devices

`--device` takes a device interface class on Windows, `class/` and a GUID. The reference's example makes all COM ports visible:

```console
PS C:\> docker run --device=class/86E0D1E0-8089-11D0-9CE4-08003E301F73 mcr.microsoft.com/windows/servercore:ltsc2019
```

and notes "The `--device` option is only supported on process-isolated Windows containers, and produces an error if the container isolation is `hyperv`." A Linux Engine reads the same flag as a path:

```console
$ docker run --rm --device class/86E0D1E0-8089-11D0-9CE4-08003E301F73 alpine:3.22 true
docker: class/86E0D1E0-8089-11D0-9CE4-08003E301F73 is not an absolute path

Run 'docker run --help' for more information
```

## Isolation and security

Microsoft's security page is blunt about which mode is a boundary (from Microsoft's docs): "**Only hypervisor-isolated containers provide a security boundary, and process-isolated containers do not.**" Its reasoning matches Linux: "Process-isolated Windows Server containers and Linux containers share similar degrees of isolation. For both container types, the developer must assume any attack that can be performed via an elevated process on the host can also be performed via an elevated process in the container." And for untrusted neighbours: "it is highly recommended that in hostile multi-tenant scenarios, hypervisor-isolated containers should be the container of choice."

This shapes how Microsoft handles escapes. An escape through Hyper-V isolation goes through the Microsoft Security Response Center. An escape from process isolation counts as a security bug only if "a non-admin process can gain access to the host"; one that uses an admin process is fixed "per the normal servicing process".

### ContainerAdministrator and ContainerUser

Every Windows base image has two accounts. From Microsoft's docs: "The ContainerAdministrator account enables you to use the container for administrative purposes: installing services and software (such as enabling IIS within a container), making configuration changes, and creating new accounts." And "The ContainerUser account exists for all other scenarios where administrator privileges in Windows are not needed."

Server Core runs as `ContainerAdministrator` because its config sets no `User`, and Nano Server as `ContainerUser`, as you read in the configs earlier. Microsoft's advice: "We strongly recommended that when deploying a Windows server container to any multi-tenant environment that your application runs via the ContainerUser account." In a Dockerfile:

```dockerfile
USER ContainerUser
```

A Windows service is the exception. The service manager runs it under the account the service is configured with, not the Dockerfile's `USER`, and the container's `ENTRYPOINT` is a tool that watches the service, such as `ServiceMonitor.exe`. The ASP.NET image's entrypoint, per Microsoft's page, is `"C:\\ServiceMonitor.exe", "w3svc"`: it needs administrator rights to configure and watch IIS, while IIS itself runs its sites under a low-privilege account.

```quiz
id: host-sees
question: "A container runs `ping -t localhost` with Hyper-V isolation. What does `Get-Process` on the host show?"
options:
  - text: "No ping process, but a vmwp process for the container's utility VM"
    correct: true
  - text: "The ping process, with the same ID as inside the container"
    why: "That is process isolation, where the kernel is shared."
  - text: "The ping process, with a different ID"
    why: "The ping runs on the utility VM's kernel, which the host's process list does not see."
  - text: "Nothing at all related to the container"
    why: "The VM worker process, vmwp, is visible."
explain: "Under Hyper-V isolation the container's processes live in the utility VM; the host sees only the VM's worker process."
```

```quiz
id: defaults
question: "Without `--isolation` or a daemon option, which isolation does a Windows container get on Windows Server and on Windows 11?"
options:
  - text: "Process on Windows Server, Hyper-V on Windows 11"
    correct: true
  - text: "Hyper-V on both"
    why: "Windows Server defaults to process isolation."
  - text: "Process on both"
    why: "Client Windows defaults to Hyper-V isolation; process must be requested."
  - text: "Hyper-V on Windows Server, process on Windows 11"
    why: "It is the other way round."
explain: "The dockerd reference: on Windows client the default is hyperv, and on Windows server the default is process. `--exec-opt isolation=` changes it."
```

```quiz
id: boundary
question: "A platform will run untrusted customers' Windows containers side by side. What does Microsoft recommend?"
options:
  - text: "Hyper-V isolation, the only mode Microsoft treats as a security boundary"
    correct: true
  - text: "Process isolation with ContainerUser"
    why: "ContainerUser helps, but process isolation is not a security boundary."
  - text: "Process isolation with --cpu-percent limits"
    why: "Limits share resources fairly; they do not isolate."
  - text: "Nano Server images, since they lack PowerShell"
    why: "A smaller image has less to attack but shares the same kernel."
explain: "Microsoft: only hypervisor-isolated containers provide a security boundary, and they are the choice for hostile multi-tenant workloads."
```

```command
id: daemon-hyperv
question: "Start dockerd on Windows so that containers default to Hyper-V isolation, with the command-line option."
accept:
  - dockerd --exec-opt isolation=hyperv
  - dockerd.exe --exec-opt isolation=hyperv
pattern: '^dockerd(\.exe)? --exec-opt[ =]isolation=hyperv$'
placeholder: dockerd …
```

```checklist
id: try-isolation
title: Isolation on a Windows machine
intro: "On Windows Server 2022 or 2025 with the Hyper-V role, or on Windows 11 Pro or Enterprise with Docker Desktop switched to Windows containers."
items:
  - id: info
    text: "Run `docker info --format '{{.OSType}} {{.Isolation}}'`, and read the Engine's OS and default isolation."
  - id: process
    text: "Run `docker run -d --name p --isolation=process mcr.microsoft.com/windows/nanoserver:ltsc2022 ping -t localhost` on a host with a matching build, then `docker top p`."
  - id: host-process
    text: "Run `Get-Process -Name ping` in PowerShell on the host, and compare the ID with `docker top`."
  - id: hyperv
    text: "Run the same with `--isolation=hyperv` and the name `h`, and find `vmwp` instead of ping with `Get-Process -Name vmwp`."
  - id: inspect
    text: "Run `docker inspect p h --format '{{.Name}} {{json .HostConfig.Isolation}}'`."
  - id: memory
    text: "Run `docker run --rm -m 2GB --isolation=hyperv mcr.microsoft.com/windows/servercore:ltsc2022 powershell Get-ComputerInfo *memory*` and the same with `process`, and compare CsTotalPhysicalMemory."
  - id: cleanup
    text: "Remove both containers with `docker rm -f -v p h`."
```

```mistakes Common mistakes
- **Treating process isolation as a security boundary.** Microsoft does not; use Hyper-V isolation for untrusted code.
- **Expecting process isolation by default on Windows 10 or 11.** Client Windows defaults to Hyper-V; process isolation there is for development and testing.
- **Sizing an app by the memory it sees under process isolation.** It sees the host's total, not the container's limit.
- **Using `--device class/…` with Hyper-V isolation.** Device classes work only with process isolation.
- **Running app workloads as ContainerAdministrator.** Set `USER ContainerUser` unless the container needs administrator rights.
```
