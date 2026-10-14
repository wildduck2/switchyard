---
id: inspect-and-templates
title: Inspect and Go templates
summary: "`docker inspect` prints the daemon's whole JSON document for a container, an image, a volume or a network. Read a container's document field by field, see which object a shared name means and which API calls decide it, and cut the document down with Go templates: Docker's functions, Go's actions, and the two passes that make `.ID` and `.Id` both work but never together. Then format `docker ps` and `docker images` with placeholders, tables and JSON, and filter lists the way the daemon really matches: regular expressions, prefixes, labels that must all match, and negated labels in prune."
minutes: 40
objectives:
  - "Inspect any object, read a container's JSON section by section, and predict which object a name shared by several types returns"
  - "Extract fields with `-f`, knowing when the template runs on the Go value and when on the JSON, and when an error returns 64 or 1"
  - "Use Docker's template functions (`json`, `join`, `split`, `lower`, `upper`, `title`, `pad`, `truncate`) and Go's actions: `if`, `with`, `range`, variables, `index`, `slice`, `printf`"
  - "Format `docker ps` and `docker images` with placeholders, `table` and JSON, and know when sizes are computed"
  - "Combine filters correctly: same key OR, different keys AND, every `label` value required, and negated labels in prune"
sources:
  - title: docker inspect
    url: https://docs.docker.com/reference/cli/docker/inspect/
  - title: Format command and log output
    url: https://docs.docker.com/engine/cli/formatting/
  - title: Filter commands
    url: https://docs.docker.com/engine/cli/filter/
resources:
  - title: "docker container ls: formatting"
    url: https://docs.docker.com/reference/cli/docker/container/ls/#format
    kind: reference
    note: "The placeholders of docker ps, such as .Names, .Status, .Ports and .Label."
  - title: "docker container ls: filtering"
    url: https://docs.docker.com/reference/cli/docker/container/ls/#filter
    kind: reference
    note: "status, label, ancestor, network, volume, health and the rest."
  - title: "Go text/template"
    url: https://pkg.go.dev/text/template
    kind: reference
    note: "The template language itself: actions, pipelines, variables, range, break and continue, and the built-in functions."
  - title: "Docker CLI v29.8.1: templates/templates.go"
    url: https://github.com/docker/cli/blob/v29.8.1/templates/templates.go
    kind: reference
    note: "Docker's template functions, and the header versions used by table."
  - title: "Docker CLI v29.8.1: cli/command/inspect/inspector.go"
    url: https://github.com/docker/cli/blob/v29.8.1/cli/command/inspect/inspector.go
    kind: reference
    note: "Indented and compact JSON, and the second pass on the raw JSON with missingkey=error."
  - title: "Moby docker-v29.8.1: daemon/list.go"
    url: https://github.com/moby/moby/blob/docker-v29.8.1/daemon/list.go
    kind: reference
    note: "Every docker ps filter key and how it matches."
  - title: "jq manual"
    url: https://jqlang.org/manual/
    kind: reference
    note: "When a template gets awkward, pipe the JSON into jq instead."
---

"Docker inspect provides detailed information on constructs controlled by Docker" (from the docs). Containers, images, volumes, networks, plugins, and on a swarm manager services, tasks, nodes, secrets and configs: each has a JSON document in the daemon, and `docker inspect` prints it. Every output below was captured on the lab node, Docker 29.8.1, with the containerd image store.

## Everything about an object

```console runnable
$ docker inspect --help
Usage:  docker inspect [OPTIONS] NAME|ID [NAME|ID...]

Return low-level information on Docker objects

Options:
  -f, --format string   Format output using a custom template:
                        'json':             Print in JSON format
                        'TEMPLATE':         Print output using the given
                        Go template.
                        Refer to https://docs.docker.com/go/formatting/
                        for more information about formatting output with
                        templates
  -s, --size            Display total file sizes if the type is container
      --type string     Only inspect objects of the given type
```

| Option | What it does |
|---|---|
| `-f`, `--format` | `json` prints compact JSON; anything else is a Go template, run once per object |
| `-s`, `--size` | Adds `SizeRw` and `SizeRootFs`; only containers have them |
| `--type` | Looks only for objects of one type |

`NAME|ID` can be repeated: one call inspects several objects. A container to inspect, with a published port, an environment variable, two labels and a volume:

```console runnable
$ docker run -d --name probe -p 8120:80 -e MODE=test -l tier=web -l com.example.team=shop -v probedata:/data busybox httpd -f -p 80
38d4e604b632ed9b3da001999038520dec6be4273e59a0a76e0b70194e5bfa5e
```

`busybox httpd -f -p 80` runs BusyBox's web server in the foreground (`-f`) on port 80 (`-p 80`). `-p 8120:80` publishes it on the node's port 8120. The whole document:

```console runnable
$ docker inspect probe
[
    {
        "Id": "38d4e604b632ed9b3da001999038520dec6be4273e59a0a76e0b70194e5bfa5e",
        "Created": "2026-10-05T00:47:20.722516625Z",
        "Path": "httpd",
        "Args": [
            "-f",
            "-p",
            "80"
        ],
        "State": {
            "Status": "running",
            "Running": true,
            "Paused": false,
            "Restarting": false,
            "OOMKilled": false,
            "Dead": false,
            "Pid": 3552,
            "ExitCode": 0,
            "Error": "",
            "StartedAt": "2026-10-05T00:47:20.740652Z",
            "FinishedAt": "0001-01-01T00:00:00Z"
        },
        "Image": "sha256:fd7dc98638c8e305f4dc34e979f1c0fdfdcaeb0fbf8fcff77ae834b6da3d7e6e",
        "ResolvConfPath": "/var/lib/docker/containers/38d4e604b632ed9b3da001999038520dec6be4273e59a0a76e0b70194e5bfa5e/resolv.conf",
        "HostnamePath": "/var/lib/docker/containers/38d4e604b632ed9b3da001999038520dec6be4273e59a0a76e0b70194e5bfa5e/hostname",
        "HostsPath": "/var/lib/docker/containers/38d4e604b632ed9b3da001999038520dec6be4273e59a0a76e0b70194e5bfa5e/hosts",
        "LogPath": "/var/lib/docker/containers/38d4e604b632ed9b3da001999038520dec6be4273e59a0a76e0b70194e5bfa5e/38d4e604b632ed9b3da001999038520dec6be4273e59a0a76e0b70194e5bfa5e-json.log",
        "Name": "/probe",
        "RestartCount": 0,
        "Driver": "overlayfs",
        "Platform": "linux",
        "MountLabel": "",
        "ProcessLabel": "",
        "AppArmorProfile": "",
        "ExecIDs": null,
        "HostConfig": {
            "Binds": [
                "probedata:/data"
            ],
            "ContainerIDFile": "",
            "LogConfig": {
                "Type": "json-file",
                "Config": {}
            },
            "NetworkMode": "bridge",
            "PortBindings": {
                "80/tcp": [
                    {
                        "HostIp": "",
                        "HostPort": "8120"
                    }
                ]
            },
            "RestartPolicy": {
                "Name": "no",
                "MaximumRetryCount": 0
            },
            "AutoRemove": false,
            "VolumeDriver": "",
            "VolumesFrom": null,
            "ConsoleSize": [
                0,
                0
            ],
            "CapAdd": null,
            "CapDrop": null,
            "CgroupnsMode": "private",
            "Dns": null,
            "DnsOptions": [],
            "DnsSearch": [],
            "ExtraHosts": null,
            "GroupAdd": null,
            "IpcMode": "private",
            "Cgroup": "",
            "Links": null,
            "OomScoreAdj": 0,
            "PidMode": "",
            "Privileged": false,
            "PublishAllPorts": false,
            "ReadonlyRootfs": false,
            "SecurityOpt": null,
            "UTSMode": "",
            "UsernsMode": "",
            "ShmSize": 67108864,
            "Runtime": "runc",
            "Isolation": "",
            "CpuShares": 0,
            "Memory": 0,
            "NanoCpus": 0,
            "CgroupParent": "",
            "BlkioWeight": 0,
            "BlkioWeightDevice": [],
            "BlkioDeviceReadBps": [],
            "BlkioDeviceWriteBps": [],
            "BlkioDeviceReadIOps": [],
            "BlkioDeviceWriteIOps": [],
            "CpuPeriod": 0,
            "CpuQuota": 0,
            "CpuRealtimePeriod": 0,
            "CpuRealtimeRuntime": 0,
            "CpusetCpus": "",
            "CpusetMems": "",
            "Devices": [],
            "DeviceCgroupRules": null,
            "DeviceRequests": null,
            "MemoryReservation": 0,
            "MemorySwap": 0,
            "MemorySwappiness": null,
            "OomKillDisable": null,
            "PidsLimit": null,
            "Ulimits": null,
            "CpuCount": 0,
            "CpuPercent": 0,
            "IOMaximumIOps": 0,
            "IOMaximumBandwidth": 0,
            "MaskedPaths": [
                "/proc/acpi",
                "/proc/asound",
                "/proc/interrupts",
                "/proc/kcore",
                "/proc/keys",
                "/proc/latency_stats",
                "/proc/sched_debug",
                "/proc/scsi",
                "/proc/timer_list",
                "/proc/timer_stats",
                "/sys/devices/virtual/powercap",
                "/sys/firmware"
            ],
            "ReadonlyPaths": [
                "/proc/bus",
                "/proc/fs",
                "/proc/irq",
                "/proc/sys",
                "/proc/sysrq-trigger"
            ]
        },
        "Storage": {
            "RootFS": {
                "Snapshot": {
                    "Name": "overlayfs"
                }
            }
        },
        "Mounts": [
            {
                "Type": "volume",
                "Name": "probedata",
                "Source": "/var/lib/docker/volumes/probedata/_data",
                "Destination": "/data",
                "Driver": "local",
                "Mode": "z",
                "RW": true,
                "Propagation": ""
            }
        ],
        "Config": {
            "Hostname": "38d4e604b632",
            "Domainname": "",
            "User": "",
            "AttachStdin": false,
            "AttachStdout": false,
            "AttachStderr": false,
            "ExposedPorts": {
                "80/tcp": {}
            },
            "Tty": false,
            "OpenStdin": false,
            "StdinOnce": false,
            "Env": [
                "MODE=test",
                "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
            ],
            "Cmd": [
                "httpd",
                "-f",
                "-p",
                "80"
            ],
            "Image": "busybox",
            "Volumes": null,
            "WorkingDir": "",
            "Entrypoint": null,
            "Labels": {
                "com.example.team": "shop",
                "tier": "web"
            }
        },
        "NetworkSettings": {
            "SandboxID": "cc251fd68425d46f0ad0d6b14bedb214ae8b828481119849caf23e6533e0cba1",
            "SandboxKey": "/var/run/docker/netns/cc251fd68425",
            "Ports": {
                "80/tcp": [
                    {
                        "HostIp": "0.0.0.0",
                        "HostPort": "8120"
                    },
                    {
                        "HostIp": "::",
                        "HostPort": "8120"
                    }
                ]
            },
            "Networks": {
                "bridge": {
                    "IPAMConfig": null,
                    "Links": null,
                    "Aliases": null,
                    "DriverOpts": null,
                    "GwPriority": 0,
                    "NetworkID": "9a8e04d0149659f3490e83c5d4a6801bdfd43b94bdadc44f82554dc9e40cce6e",
                    "EndpointID": "d9dd54e45ed0b5fa143f4c7fe2b26d2c87b7d17a02490f922a0813859c674388",
                    "Gateway": "172.17.0.1",
                    "IPAddress": "172.17.0.2",
                    "MacAddress": "ae:0a:43:40:80:d2",
                    "IPPrefixLen": 16,
                    "IPv6Gateway": "",
                    "GlobalIPv6Address": "",
                    "GlobalIPv6PrefixLen": 0,
                    "DNSNames": null
                }
            }
        },
        "ImageManifestDescriptor": {
            "mediaType": "application/vnd.oci.image.manifest.v1+json",
            "digest": "sha256:365a051f12e05767b598e643676f14a450fb678a75ccf2beb0052c95d5c73b83",
            "size": 610,
            "annotations": {
                "com.docker.official-images.bashbrew.arch": "arm64v8",
                "org.opencontainers.image.base.name": "scratch",
                "org.opencontainers.image.created": "2026-09-08T23:04:09Z",
                "org.opencontainers.image.revision": "b6edf7d5c5200d629d7c3f7758293a3675471dde",
                "org.opencontainers.image.source": "https://github.com/docker-library/busybox.git",
                "org.opencontainers.image.url": "https://hub.docker.com/_/busybox",
                "org.opencontainers.image.version": "1.38.0-glibc"
            },
            "platform": {
                "architecture": "arm64",
                "os": "linux",
                "variant": "v8"
            }
        }
    }
]
```

A JSON array, `[` to `]`, with one object per name you gave, indented by four spaces. The top level:

| Field | Here | What it is |
|---|---|---|
| `Id` | `38d4e604…` | The full container ID, 64 hex digits |
| `Created` | `2026-10-05T00:47:20.722516625Z` | When the container was created, in UTC, to the nanosecond |
| `Path`, `Args` | `httpd`, `["-f","-p","80"]` | The process the container runs: the first word of entrypoint plus command, then the rest |
| `State` | | Whether it runs, its PID, exit code and times (below) |
| `Image` | `sha256:fd7dc986…` | The ID of the image it was created from, not its name; the name you typed is `Config.Image` |
| `ResolvConfPath`, `HostnamePath`, `HostsPath` | `/var/lib/docker/containers/<id>/…` | The files the daemon writes and mounts into the container as `/etc/resolv.conf`, `/etc/hostname` and `/etc/hosts` |
| `LogPath` | `…/<id>-json.log` | The `json-file` log, what `docker logs` reads |
| `Name` | `/probe` | The name, with a leading `/` |
| `RestartCount` | `0` | How many times a restart policy restarted it |
| `Driver` | `overlayfs` | The snapshotter that holds its filesystem |
| `Platform` | `linux` | The operating system of the container |
| `MountLabel`, `ProcessLabel` | `""` | SELinux labels, empty without SELinux |
| `AppArmorProfile` | `""` | The AppArmor profile; empty: none was applied on this node |
| `ExecIDs` | `null` | IDs of `docker exec` sessions still known, `null` when there are none |
| `HostConfig` | | How the container runs on this host: mounts, ports, limits, restart policy (below) |
| `Storage` | `RootFS.Snapshot.Name: overlayfs` | Where the root filesystem lives, on the containerd image store |
| `Mounts` | one volume | Every mount in the container, as made |
| `Config` | | The container's own settings: command, environment, labels (below) |
| `NetworkSettings` | | Its network namespace, the bound ports and one entry per network (below) |
| `ImageManifestDescriptor` | | The manifest of the image for this platform: digest, size, annotations, `arm64` `v8` |

`State`:

| Field | Here | Meaning |
|---|---|---|
| `Status` | `running` | One of `created`, `running`, `paused`, `restarting`, `removing`, `exited`, `dead` |
| `Running`, `Paused`, `Restarting`, `OOMKilled`, `Dead` | `true`, then `false` | The same state as booleans; `OOMKilled` says the kernel killed it for memory |
| `Pid` | `3552` | The main process's PID on the node; `0` when it isn't running |
| `ExitCode` | `0` | The last exit status |
| `Error` | `""` | Why the last start failed, if it did |
| `StartedAt`, `FinishedAt` | `0001-01-01T00:00:00Z` | When it last started and stopped; `0001-01-01` is Go's zero time: it never stopped |
| `Health` | missing | Present only when the container has a healthcheck |

`Config`, the part that describes the container itself:

| Field | Here | From |
|---|---|---|
| `Hostname`, `Domainname` | `38d4e604b632`, `""` | `--hostname`, `--domainname`; by default the short ID |
| `User` | `""` | `--user`, or the image's `USER` |
| `AttachStdin`, `AttachStdout`, `AttachStderr` | `false` | `false` with `-d`: no terminal was attached |
| `ExposedPorts` | `80/tcp` | `-p` and `--expose`, and the image's `EXPOSE` |
| `Tty`, `OpenStdin`, `StdinOnce` | `false` | `-t` and `-i` |
| `Env` | `MODE=test`, `PATH=…` | `-e`, then the image's `ENV` |
| `Cmd`, `Entrypoint` | `["httpd","-f","-p","80"]`, `null` | The command after the image name, and `--entrypoint` or the image's |
| `Image` | `busybox` | The image name as you typed it |
| `Volumes` | `null` | Anonymous volumes and the image's `VOLUME`; the named volume went to `HostConfig.Binds` |
| `WorkingDir` | `""` | `-w`, or the image's `WORKDIR` |
| `Labels` | two | `-l`, and the image's labels |

`HostConfig` holds the `docker run` options that tie the container to this host. By group:

| Group | Fields | Options |
|---|---|---|
| Mounts | `Binds` (`probedata:/data`), `VolumeDriver`, `VolumesFrom`, `ReadonlyRootfs`, `MaskedPaths`, `ReadonlyPaths` | `-v`, `--volume-driver`, `--volumes-from`, `--read-only`; the two path lists hide and protect parts of `/proc` and `/sys` |
| Network | `NetworkMode` (`bridge`), `PortBindings` (`80/tcp` to `HostPort 8120`, `HostIp ""`), `PublishAllPorts`, `Dns`, `DnsOptions`, `DnsSearch`, `ExtraHosts`, `Links` | `--network`, `-p`, `-P`, `--dns*`, `--add-host`, `--link` |
| Life | `RestartPolicy` (`no`, `0`), `AutoRemove`, `ContainerIDFile`, `Runtime` (`runc`), `ConsoleSize` (`[0,0]`, set with `-t`) | `--restart`, `--rm`, `--cidfile`, `--runtime` |
| Logging | `LogConfig` (`json-file`, no options) | `--log-driver`, `--log-opt` |
| Namespaces | `CgroupnsMode` (`private`), `IpcMode` (`private`), `PidMode`, `UTSMode`, `UsernsMode`, `Cgroup` | `--cgroupns`, `--ipc`, `--pid`, `--uts`, `--userns` |
| Privileges | `Privileged`, `CapAdd`, `CapDrop`, `SecurityOpt`, `GroupAdd`, `OomScoreAdj`, `Devices`, `DeviceCgroupRules`, `DeviceRequests` | `--privileged`, `--cap-*`, `--security-opt`, `--group-add`, `--oom-score-adj`, `--device*`, `--gpus` |
| Resources | `Memory`, `MemorySwap`, `MemoryReservation`, `MemorySwappiness`, `OomKillDisable`, `NanoCpus`, `CpuShares`, `CpuPeriod`, `CpuQuota`, `CpuRealtimePeriod`, `CpuRealtimeRuntime`, `CpusetCpus`, `CpusetMems`, `PidsLimit`, `Ulimits`, `ShmSize` (`67108864`, 64 MiB), `CgroupParent`, `Blkio*` | `--memory*`, `--cpus`, `--cpu-*`, `--cpuset-*`, `--pids-limit`, `--ulimit`, `--shm-size`, `--cgroup-parent`, `--blkio-*`, `--device-*-bps`, `--device-*-iops` |
| Windows only | `Isolation`, `CpuCount`, `CpuPercent`, `IOMaximumIOps`, `IOMaximumBandwidth` | Ignored on Linux |

`0`, `""`, `null` and `[]` mean the option wasn't given. Each group has its lesson: *Memory, CPU, and PID limits*, *Port publishing in depth*, *Restart policies* and the others.

`NetworkSettings`: `SandboxID` and `SandboxKey` name the network namespace (`/var/run/docker/netns/cc251fd68425`). `Ports` is what was bound: `HostIp ""` in `PortBindings` became two bindings, `0.0.0.0` and `::`. `Networks` has one entry per network: `NetworkID`, `EndpointID`, `Gateway`, `IPAddress` with `IPPrefixLen`, `MacAddress`, the IPv6 fields, and `IPAMConfig`, `Aliases`, `DriverOpts`, `GwPriority`, `Links` and `DNSNames`, which `docker run --network`, `--ip`, `--network-alias` and `docker network connect` fill in (*User-defined bridge networks*).

### Other objects

An image:

```console runnable
$ docker inspect busybox | jq '.[0] | keys_unsorted'
[
  "Id",
  "RepoTags",
  "RepoDigests",
  "Created",
  "Config",
  "Architecture",
  "Variant",
  "Os",
  "Size",
  "RootFS",
  "Metadata",
  "Descriptor",
  "Identity"
]
```

```console runnable
$ docker inspect busybox | jq '.[0] | del(.RootFS.Layers) | .Config.Env |= .[0:1]'
{
  "Id": "sha256:fd7dc98638c8e305f4dc34e979f1c0fdfdcaeb0fbf8fcff77ae834b6da3d7e6e",
  "RepoTags": [
    "busybox:latest"
  ],
  "RepoDigests": [
    "busybox@sha256:fd7dc98638c8e305f4dc34e979f1c0fdfdcaeb0fbf8fcff77ae834b6da3d7e6e"
  ],
  "Created": "2026-05-13T02:21:49Z",
  "Config": {
    "Env": [
      "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
    ],
    "Cmd": [
      "sh"
    ]
  },
  "Architecture": "arm64",
  "Variant": "v8",
  "Os": "linux",
  "Size": 6221373,
  "RootFS": {
    "Type": "layers"
  },
  "Metadata": {
    "LastTagTime": "2026-10-05T00:42:33.305027214Z"
  },
  "Descriptor": {
    "mediaType": "application/vnd.oci.image.index.v1+json",
    "digest": "sha256:fd7dc98638c8e305f4dc34e979f1c0fdfdcaeb0fbf8fcff77ae834b6da3d7e6e",
    "size": 9535
  },
  "Identity": {
    "Pull": [
      {
        "Repository": "docker.io/library/busybox"
      }
    ]
  }
}
```

`del(.RootFS.Layers)` left out the list of layer digests, and `.Config.Env |= .[0:1]` kept one variable. On the containerd image store, `Id` is the digest of the image index, the same as in `RepoDigests`. `Config` has only what the image sets: `Env` and `Cmd` here. `Size` is in bytes. `Metadata.LastTagTime` is the last time a tag was put on it, `Descriptor` describes the index, and `Identity.Pull` records where it was pulled from. A volume:

```console runnable
$ docker volume inspect probedata
[
    {
        "CreatedAt": "2026-10-05T00:47:20Z",
        "Driver": "local",
        "Labels": null,
        "Mountpoint": "/var/lib/docker/volumes/probedata/_data",
        "Name": "probedata",
        "Options": null,
        "Scope": "local"
    }
]
```

`Mountpoint` is the folder on the node that holds the data; `Options` and `Labels` are `null` because `docker run -v` created the volume with none (*Named volumes*). A network, with each container's entry cut down to its name:

```console runnable
$ docker network inspect bridge | jq '.[0] | .Containers |= map_values(.Name)'
{
  "Name": "bridge",
  "Id": "9a8e04d0149659f3490e83c5d4a6801bdfd43b94bdadc44f82554dc9e40cce6e",
  "Created": "2026-10-05T00:42:30.048859879Z",
  "Scope": "local",
  "Driver": "bridge",
  "EnableIPv4": true,
  "EnableIPv6": false,
  "IPAM": {
    "Driver": "default",
    "Options": null,
    "Config": [
      {
        "Subnet": "172.17.0.0/16",
        "Gateway": "172.17.0.1"
      }
    ]
  },
  "Internal": false,
  "Attachable": false,
  "Ingress": false,
  "ConfigFrom": {
    "Network": ""
  },
  "ConfigOnly": false,
  "Options": {
    "com.docker.network.bridge.default_bridge": "true",
    "com.docker.network.bridge.enable_icc": "true",
    "com.docker.network.bridge.enable_ip_masquerade": "true",
    "com.docker.network.bridge.host_binding_ipv4": "0.0.0.0",
    "com.docker.network.bridge.name": "docker0",
    "com.docker.network.driver.mtu": "1500"
  },
  "Labels": {},
  "Containers": {
    "38d4e604b632ed9b3da001999038520dec6be4273e59a0a76e0b70194e5bfa5e": "probe"
  },
  "Status": {
    "IPAM": {
      "Subnets": {
        "172.17.0.0/16": {
          "IPsInUse": 4,
          "DynamicIPsAvailable": 65532
        }
      }
    }
  }
}
```

`Containers` lists the containers attached, by ID; `Status.IPAM` counts the addresses in use (*The default bridge network*).

### Compact JSON

```console runnable
$ docker inspect -f json probe | wc -l; docker inspect -f json probe | cut -c1-150
1
[{"Id":"38d4e604b632ed9b3da001999038520dec6be4273e59a0a76e0b70194e5bfa5e","Created":"2026-10-05T00:47:20.722516625Z","Path":"httpd","Args":["-f","-p",
```

`-f json` printed the same array on one line, 1 line in all. The CLI picks between the two by the format (from the source, `cli/command/inspect/inspector.go`):

```go
// NewTemplateInspectorFromString creates a new TemplateInspector from a string
// which is compiled into a template.
func NewTemplateInspectorFromString(out io.Writer, tmplStr string) (Inspector, error) {
	if out == nil {
		return nil, errors.New("no output stream")
	}
	if tmplStr == "" {
		return NewIndentedInspector(out), nil
	}

	if tmplStr == "json" {
		return NewJSONInspector(out), nil
	}

	tmpl, err := templates.Parse(tmplStr)
	if err != nil {
		return nil, fmt.Errorf("template parsing error: %w", err)
	}
	return NewTemplateInspector(out, tmpl), nil
}
```

```go
// NewIndentedInspector generates a new inspector with an indented representation
// of elements.
func NewIndentedInspector(out io.Writer) Inspector {
	if out == nil {
		out = io.Discard
	}
	return &jsonInspector{
		out: out,
		raw: func(dst *bytes.Buffer, src []byte) error {
			return json.Indent(dst, src, "", "    ")
		},
		el: func(v any) ([]byte, error) {
			return json.MarshalIndent(v, "", "    ")
		},
	}
}

// NewJSONInspector generates a new inspector with a compact representation
// of elements.
func NewJSONInspector(out io.Writer) Inspector {
	if out == nil {
		out = io.Discard
	}
	return &jsonInspector{
		out: out,
		raw: json.Compact,
		el:  json.Marshal,
	}
}
```

No format: `json.Indent` with four spaces. `json`: `json.Compact`. Anything else: a template. The daemon's own bytes (`rawElement`) are what gets indented or compacted, so the JSON is exactly what the API returned.

## Several objects, and missing ones

Four names of four types in one call, with `jq` printing the first three keys of each object:

```console runnable
$ docker inspect probe busybox probedata bridge | jq -r '.[] | keys_unsorted[0:3] | join(" ")'
Id Created Path
Id RepoTags RepoDigests
CreatedAt Driver Labels
Name Id Created
```

A container (`Id Created Path`), an image (`Id RepoTags RepoDigests`), a volume (`CreatedAt Driver Labels`) and a network (`Name Id Created`), in the order given, in one array. A name that doesn't exist:

```console runnable
$ docker inspect probe nosuch > /home/learner/lab/out.json; echo exit $?; jq length /home/learner/lab/out.json
error: no such object: nosuch
exit 1
1
```

```console runnable
$ docker inspect nosuch; echo exit $?
[]
error: no such object: nosuch
exit 1
```

The objects that were found are still printed: the array in `out.json` has 1 element. The error goes to stderr, and the status is 1. With nothing found, the output is `[]`. The CLI collects the errors and keeps going (from the source):

```go
func Inspect(out io.Writer, references []string, tmplStr string, getRef GetRefFunc) error {
	if out == nil {
		return errors.New("no output stream")
	}
	inspector, err := NewTemplateInspectorFromString(out, tmplStr)
	if err != nil {
		return cli.StatusError{StatusCode: 64, Status: err.Error()}
	}

	var errs []error
	for _, ref := range references {
		element, raw, err := getRef(ref)
		if err != nil {
			errs = append(errs, err)
			continue
		}

		if err := inspector.Inspect(element, raw); err != nil {
			errs = append(errs, err)
		}
	}

	if err := inspector.Flush(); err != nil {
		logrus.Error(err)
	}

	if err := errors.Join(errs...); err != nil {
		return cli.StatusError{
			StatusCode: 1,
			Status:     err.Error(),
		}
	}
	return nil
}
```

`errors.Join` puts every error together, and the status is 1 if there was any. A template that can't be parsed fails earlier, with status 64. With a template and nothing found, the output is one empty line:

```console runnable
$ docker inspect -f '{{.Name}}' nosuch 2>/dev/null | od -c
0000000  \n
0000001
```

```go
// Flush writes the result of inspecting all elements into the output stream.
func (i *TemplateInspector) Flush() error {
	if i.buffer.Len() == 0 {
		_, err := io.WriteString(i.out, "\n")
		return err
	}
	_, err := io.Copy(i.out, i.buffer)
	return err
}
```

## Which object a name means

A volume, a network, a container and an image tag, all called `same`:

```console runnable
$ docker volume create same; docker network create same; docker run -d --name same busybox sleep 1d; docker tag busybox same
same
08c349eb33525b0d696941acfbb99e72e5d80100bb1b64eed175fcb1d1bab8f7
e59571252e6ef5e4e1f2d9441832e46d366a90cddcda5f1f1a8bde282f19e38f
```

```console runnable
$ docker inspect same | jq -r '.[] | keys_unsorted[0:3] | join(" ")'
Id Created Path
```

The container won. Remove it, then the others one by one:

```console runnable
$ docker rm -f same; docker inspect same | jq -r '.[] | keys_unsorted[0:3] | join(" ")'
same
Id RepoTags RepoDigests
```

```console runnable
$ docker rmi same; docker inspect same | jq -r '.[] | keys_unsorted[0:3] | join(" ")'
Untagged: same:latest
Name Id Created
```

```console runnable
$ docker network rm same; docker inspect same | jq -r '.[] | keys_unsorted[0:3] | join(" ")'
same
CreatedAt Driver Labels
```

Container, then image, then network, then volume. The CLI tries each type in a fixed order and stops at the first that answers (from the source, `cli/command/system/inspect.go`):

```go
	return func(ref string) (any, []byte, error) {
		const (
			swarmSupportUnknown = iota
			swarmSupported
			swarmUnsupported
		)

		isSwarmSupported := swarmSupportUnknown

		for _, inspectData := range inspectAutodetect {
			if typeConstraint != "" && inspectData.objectType != typeConstraint {
				continue
			}
			if typeConstraint == "" && inspectData.isSwarmObject {
				if isSwarmSupported == swarmSupportUnknown {
					if isSwarmManager() {
						isSwarmSupported = swarmSupported
					} else {
						isSwarmSupported = swarmUnsupported
					}
				}
				if isSwarmSupported == swarmUnsupported {
					continue
				}
			}
			v, raw, err := inspectData.objectInspector(ref)
			if err != nil {
				if typeConstraint == "" && isErrSkippable(err) {
					continue
				}
				return v, raw, err
			}
			if getSize && !inspectData.isSizeSupported {
				_, _ = fmt.Fprintln(dockerCLI.Err(), "WARNING: --size ignored for", inspectData.objectType)
			}
			return v, raw, err
		}
		return nil, nil, fmt.Errorf("error: no such object: %s", ref)
	}
}

func isErrSkippable(err error) bool {
	return errdefs.IsNotFound(err) ||
		strings.Contains(err.Error(), "not supported") ||
		strings.Contains(err.Error(), "invalid reference format")
}
```

The list it walks:

| Order | Type | Tried when |
|---|---|---|
| 1 | container | always |
| 2 | image | always |
| 3 | network | always |
| 4 | volume | always |
| 5 | service | on a swarm manager |
| 6 | task | on a swarm manager |
| 7 | node | on a swarm manager |
| 8 | plugin | always |
| 9 | secret | on a swarm manager |
| 10 | config | on a swarm manager |

A "not found" error, "not supported" or "invalid reference format" moves on to the next type; any other error stops the search. `--type` asks for one type only:

```console runnable
$ docker run -d --name same busybox sleep 1d >/dev/null; docker inspect --type volume -f '{{.Mountpoint}}' same; docker inspect --type=container -f '{{.Name}}' same
/var/lib/docker/volumes/same/_data
/same
```

### The API calls

To see the calls, a small proxy written for this lesson listens on `/tmp/tap.sock`, writes each request line to `~/lab/tap.log`, and passes everything to the daemon's socket:

```python
import socket, threading, os
P = '/tmp/tap.sock'
L = open('/home/learner/lab/tap.log', 'a', buffering=1)
try:
    os.unlink(P)
except FileNotFoundError:
    pass
s = socket.socket(socket.AF_UNIX)
s.bind(P)
s.listen(16)
def pipe(a, b, log):
    while True:
        d = a.recv(65536)
        if not d:
            break
        if log:
            for line in d.split(b'\r\n'):
                if line.split(b' ')[0] in (b'GET', b'POST', b'HEAD', b'DELETE', b'PUT'):
                    L.write(line.decode() + '\n')
        b.sendall(d)
    try:
        b.shutdown(socket.SHUT_WR)
    except OSError:
        pass
def handle(c):
    u = socket.socket(socket.AF_UNIX)
    u.connect('/var/run/docker.sock')
    threading.Thread(target=pipe, args=(c, u, True), daemon=True).start()
    pipe(u, c, False)
while True:
    c, _ = s.accept()
    threading.Thread(target=handle, args=(c,), daemon=True).start()
```

`docker -H unix:///tmp/tap.sock` sends the CLI through it. A name that is nothing:

```console runnable
$ : > /home/learner/lab/tap.log; docker -H unix:///tmp/tap.sock inspect nosuch >/dev/null 2>&1; cat /home/learner/lab/tap.log
HEAD /_ping HTTP/1.1
GET /v1.56/containers/nosuch/json HTTP/1.1
GET /v1.56/images/nosuch/json HTTP/1.1
GET /v1.56/networks/nosuch HTTP/1.1
GET /v1.56/volumes/nosuch HTTP/1.1
GET /v1.56/info HTTP/1.1
GET /v1.56/plugins/nosuch/json HTTP/1.1
```

`HEAD /_ping` first, to learn the API version. Then the container, image, network and volume endpoints, all 404. Then `GET /info`: the next types are swarm types, and `isSwarmManager` asks whether this daemon is a manager. It isn't, so services, tasks and nodes are skipped without a call, then plugins, then secrets and configs skipped again. A name that is a container costs one call; with `--type`, one call to the right endpoint:

```console runnable
$ : > /home/learner/lab/tap.log; docker -H unix:///tmp/tap.sock inspect same >/dev/null; cat /home/learner/lab/tap.log
HEAD /_ping HTTP/1.1
GET /v1.56/containers/same/json HTTP/1.1
```

```console runnable
$ : > /home/learner/lab/tap.log; docker -H unix:///tmp/tap.sock inspect --type volume same >/dev/null; cat /home/learner/lab/tap.log
HEAD /_ping HTTP/1.1
GET /v1.56/volumes/same HTTP/1.1
```

Image names can't have capital letters:

```console runnable
$ : > /home/learner/lab/tap.log; docker -H unix:///tmp/tap.sock inspect Same; echo exit $?; cat /home/learner/lab/tap.log
[]
error: no such object: Same
exit 1
HEAD /_ping HTTP/1.1
GET /v1.56/containers/Same/json HTTP/1.1
GET /v1.56/images/Same/json HTTP/1.1
GET /v1.56/networks/Same HTTP/1.1
GET /v1.56/volumes/Same HTTP/1.1
GET /v1.56/info HTTP/1.1
GET /v1.56/plugins/Same/json HTTP/1.1
```

`GET /images/Same/json` still went out; the daemon's "invalid reference format" counts as "try the next type", and the search went on to plugins and failed.

### --type, and the commands of one type

```console runnable
$ docker inspect --type '' same; echo exit $?; docker inspect --type box same; echo exit $?
type is empty: must be one of "config", "container", "image", "network", "node", "plugin", "secret", "service", "task", "volume"
exit 1
unknown type: "box": must be one of "config", "container", "image", "network", "node", "plugin", "secret", "service", "task", "volume"
exit 1
```

An empty `--type` and an unknown one both fail before anything is sent. With `--type image`, the error is the daemon's own:

```console runnable
$ docker inspect --type image same; echo exit $?
[]
Error response from daemon: No such image: same:latest
exit 1
```

`docker container inspect`, `docker image inspect`, `docker volume inspect`, `docker network inspect` and the others are the same thing with the type fixed:

```console runnable
$ docker container inspect -f '{{.Name}}' same; docker volume inspect -f '{{.Name}}' same; docker image inspect same; echo exit $?
/same
same
[]
Error response from daemon: No such image: same:latest
exit 1
```

`docker image inspect same` added `:latest`, the default tag, and found no image. Each of them takes `-f`:

```console runnable
$ docker container inspect -f '{{.Name}}' probe bare; docker image inspect -f '{{.Id}} {{.Size}}' busybox; docker volume inspect -f '{{.Mountpoint}}' probedata; docker network inspect -f '{{range .IPAM.Config}}{{.Subnet}}{{end}}' bridge
/probe
/bare
sha256:fd7dc98638c8e305f4dc34e979f1c0fdfdcaeb0fbf8fcff77ae834b6da3d7e6e 6221373
/var/lib/docker/volumes/probedata/_data
172.17.0.0/16
```

Two containers, an image's ID and size in bytes, a volume's folder, and the subnet of `bridge`, read from the list in `IPAM.Config`. A container can also be named by the beginning of its ID:

```console runnable
$ id=$(docker inspect -f '{{.Id}}' same); echo $id; docker inspect -f '{{.Name}}' ${id:0:3}; docker inspect -f '{{.Name}}' ${id:0:1}; echo exit $?
cdf7e7fa10d4f750553a281606268fb946505dd36edfc54b72c571fcd299406d
/same
/same
exit 0
```

Three characters, then one, found it: `same` was the only container whose ID began with `c`. *Filters* below shows what a prefix shared by two containers does.

### Sizes

```console runnable
$ docker inspect -s -f '{{.Name}} {{.SizeRw}} {{.SizeRootFs}}' same; docker inspect -f '{{.Name}} {{.SizeRw}} {{.SizeRootFs}}' same
/same 4096 4337664
/same <nil> <nil>
```

`SizeRw` is what the container wrote, `SizeRootFs` everything it sees, in bytes, and computing them takes time, so only `-s` asks for them. Without `-s` the fields are missing, and the template printed `<nil>`. `-s` on anything else:

```console runnable
$ docker inspect -s -f '{{.Id}}' busybox; docker inspect -s -f '{{.Name}}' same
WARNING: --size ignored for image
sha256:fd7dc98638c8e305f4dc34e979f1c0fdfdcaeb0fbf8fcff77ae834b6da3d7e6e
/same
```

The docs' example, writing 1000 bytes:

```console runnable
$ docker inspect -s same | jq '.[0] | {SizeRw, SizeRootFs}'; docker exec same dd if=/dev/zero of=/newfile bs=1000 count=1 2>/dev/null; docker inspect -s -f '{{.SizeRw}}' same
{
  "SizeRw": 4096,
  "SizeRootFs": 4337664
}
8192
```

4096 became 8192: 1000 bytes take a 4096-byte block (*The container writable layer* explains both numbers).

```quiz
id: inspect-order
question: "A container, a network and a volume are all named `db`. What does `docker inspect db` print?"
options:
  - "All three, in one array"
  - text: "The container: the CLI tries containers first, then images, networks and volumes"
    correct: true
  - "An error: the name is ambiguous"
  - "The volume, the most recent object"
explain: "The CLI stops at the first type that answers. Use `--type network` or `docker network inspect db` for the others."
```

## Templates

"If a format is specified, the given template will be executed for each result. Go's text/template package describes all the details of the format" (from the docs). Inside `{{ }}`, `.` is the object, and `.Field.SubField` walks into it. Everything outside `{{ }}` is printed as it is, and each object's output ends with a newline.

### The docs' examples

"For the most part, you can pick out any field from the JSON in a fairly straightforward manner" (from the docs). The docs' examples, on `probe`:

```console runnable
$ docker inspect --format='{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' probe
172.17.0.2
```

```console runnable
$ docker inspect --format='{{range .NetworkSettings.Networks}}{{.MacAddress}}{{end}}' probe
ae:0a:43:40:80:d2
```

```console runnable
$ docker inspect --format='{{.LogPath}}' probe
/var/lib/docker/containers/38d4e604b632ed9b3da001999038520dec6be4273e59a0a76e0b70194e5bfa5e/38d4e604b632ed9b3da001999038520dec6be4273e59a0a76e0b70194e5bfa5e-json.log
```

```console runnable
$ docker inspect --format='{{.Config.Image}}' probe
busybox
```

`range` walks `Networks`, one entry per network, and inside it `.` is that network's entry: one network, one address. "You can loop over arrays and maps in the results to produce simple text output" (from the docs):

```console runnable
$ docker inspect --format='{{range $p, $conf := .NetworkSettings.Ports}} {{$p}} -> {{with $conf}}{{(index . 0).HostPort}}{{else}}none{{end}} {{end}}' probe
 80/tcp -> 8120
```

`range $p, $conf := .NetworkSettings.Ports` puts each key in `$p` (`80/tcp`) and its value in `$conf`, the list of bindings. `with $conf` runs its body only when the list isn't empty, with `.` set to it; `{{else}}none` covers a port with no binding. `(index . 0).HostPort` takes the first binding and its `HostPort`. The two bindings, `0.0.0.0` and `::`, have the same port, and only the first is printed.

"The `.Field` syntax doesn't work when the field name begins with a number, but the template language's `index` function does" (from the docs):

```console runnable
$ docker inspect --format='{{(index (index .NetworkSettings.Ports "80/tcp") 0).HostPort}}' probe
8120
```

`index .NetworkSettings.Ports "80/tcp"` looks the key up in the map; `index … 0` takes the first element of the list. "If you request a field which is itself a structure containing other fields, by default you get a Go-style dump of the inner values. Docker adds a template function, `json`, which can be applied to get results in JSON format" (from the docs):

```console runnable
$ docker inspect --format='{{json .Config}}' probe
{"Hostname":"38d4e604b632","Domainname":"","User":"","AttachStdin":false,"AttachStdout":false,"AttachStderr":false,"ExposedPorts":{"80/tcp":{}},"Tty":false,"OpenStdin":false,"StdinOnce":false,"Env":["MODE=test","PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"],"Cmd":["httpd","-f","-p","80"],"Image":"busybox","Volumes":null,"WorkingDir":"","Entrypoint":null,"Labels":{"com.example.team":"shop","tier":"web"}}
```

### Go values and JSON

```console runnable
$ docker inspect -f '{{.State}}' probe; docker inspect -f '{{.Config.Env}}' probe; docker inspect -f '{{.Config.Labels}}' probe; docker inspect -f '{{.NetworkSettings.Ports}}' probe
{running true false false false false 3552 0  2026-10-05T00:47:20.740652Z 0001-01-01T00:00:00Z <nil>}
[MODE=test PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin]
map[com.example.team:shop tier:web]
map[80/tcp:[{0.0.0.0 8120} {:: 8120}]]
```

A structure prints as its values in braces, without names: `{running true false false false false 3552 0  2026-10-05… 0001-01-01… <nil>}`, `Status` to `Health`, two spaces where `Error` is empty and `<nil>` for the missing `Health`. A list prints in brackets, separated by spaces, a map as `map[key:value …]` with its keys sorted. `json` gives the same values as JSON:

```console runnable
$ docker inspect -f '{{json .Config.Labels}} {{json .Config.Env}} {{json .State.Pid}} {{json .Name}}' probe
{"com.example.team":"shop","tier":"web"} ["MODE=test","PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"] 3552 "/probe"
```

A string comes out quoted (`"/probe"`), a number bare (`3552`).

### Go names first, JSON keys second

The template doesn't run on the JSON text. The CLI decodes the daemon's answer into the Go type of the API and runs the template on that; only if that fails does it run it again on the raw JSON (from the source):

```go
// Inspect executes the inspect template.
// It decodes the raw element into a map if the initial execution fails.
// This allows docker cli to parse inspect structs injected with Swarm fields.
func (i *TemplateInspector) Inspect(typedElement any, rawElement []byte) error {
	buffer := new(bytes.Buffer)
	if err := i.tmpl.Execute(buffer, typedElement); err != nil {
		if rawElement == nil {
			return fmt.Errorf("template parsing error: %w", err)
		}
		return i.tryRawInspectFallback(rawElement)
	}
	i.buffer.Write(buffer.Bytes())
	i.buffer.WriteByte('\n')
	return nil
}

// tryRawInspectFallback executes the inspect template with a raw interface.
// This allows docker cli to parse inspect structs injected with Swarm fields.
func (i *TemplateInspector) tryRawInspectFallback(rawElement []byte) error {
	var raw any
	buffer := new(bytes.Buffer)
	rdr := bytes.NewReader(rawElement)
	dec := json.NewDecoder(rdr)
	dec.UseNumber()

	if err := dec.Decode(&raw); err != nil {
		return fmt.Errorf("unable to read inspect data: %w", err)
	}

	tmplMissingKey := i.tmpl.Option("missingkey=error")
	if err := tmplMissingKey.Execute(buffer, raw); err != nil {
		return fmt.Errorf("template parsing error: %w", err)
	}

	i.buffer.Write(buffer.Bytes())
	i.buffer.WriteByte('\n')
	return nil
}
```

The two passes use different names:

```console runnable
$ docker inspect -f '{{.Id}}' probe; docker inspect -f '{{.ID}}' probe; docker inspect -f '{{.ID}} {{.Id}}' probe; echo exit $?
38d4e604b632ed9b3da001999038520dec6be4273e59a0a76e0b70194e5bfa5e
38d4e604b632ed9b3da001999038520dec6be4273e59a0a76e0b70194e5bfa5e

template parsing error: template: :1:2: executing "" at <.ID>: map has no entry for key "ID"
exit 1
```

The Go type calls the field `ID`, the JSON `Id`. `{{.Id}}` failed on the Go value and worked on the JSON; `{{.ID}}` worked on the Go value. Together, each pass fails on one of them, and the error comes from the second pass, the JSON, which has no `ID`. The same with the DNS servers:

```console runnable
$ docker inspect -f '{{printf "%T" .HostConfig.DNS}} [{{.HostConfig.DNS}}]' bare; docker inspect -f '{{printf "%T" .HostConfig.Dns}} [{{.HostConfig.Dns}}]' bare; echo exit $?
[]netip.Addr [[]]
<nil> [<no value>]
exit 0
```

On the Go value `DNS` is a list of addresses, `[]netip.Addr`, empty: `[]`. On the JSON, `Dns` is `null`, which prints as `<no value>`. And what the values are:

```console runnable
$ docker inspect -f '{{printf "%T" .State.Pid}}' probe; docker inspect -f '{{printf "%T" .State.Pid}} {{.Id}}' probe
int
json.Number 38d4e604b632ed9b3da001999038520dec6be4273e59a0a76e0b70194e5bfa5e
```

`Pid` is a Go `int` in the first pass, a `json.Number` in the second: `{{.Id}}` in the same template forced the JSON pass. The JSON pass sets `missingkey=error`, so a key that isn't there is an error, not an empty value:

```console runnable
$ docker inspect -f '{{.state.status}}' probe; echo exit $?

template parsing error: template: :1:8: executing "" at <.state.status>: map has no entry for key "state"
exit 1
```

`.state.status` with small letters failed in both passes; the error is the JSON pass's. The empty line before it is the output of zero successful objects. Templates are case sensitive.

One template runs on every object, whatever its type:

```console runnable
$ docker inspect -f '{{.Name}}' probe probedata bridge; echo exit $?
/probe
probedata
bridge
exit 0
```

```console runnable
$ docker inspect -f '{{.Name}}' probe busybox bridge; echo exit $?
/probe
bridge
template parsing error: template: :1:2: executing "" at <.Name>: map has no entry for key "Name"
exit 1
```

Containers, volumes and networks all have a `Name`; an image has none. The image failed in both passes, and the other objects still printed.

### Maps and missing keys

```console runnable
$ docker inspect -f '{{.Config.Labels.tier}} [{{.Config.Labels.nosuch}}]' probe; docker inspect -f '{{.Config.Labels.com.example.team}}' probe; echo exit $?
web [<no value>]
<no value>
exit 0
```

On the Go value, `Labels` is a `map[string]string` (`printf "%T"` printed the types):

```console runnable
$ docker inspect -f '{{printf "%T" .Config.Labels}} {{printf "%T" .NetworkSettings.Ports}} {{printf "%T" .State.Pid}}' probe
map[string]string map[network.Port][]network.PortBinding int
```

A key that is a plain word works with a dot: `.Config.Labels.tier` is `web`. A key that isn't in the map prints `<no value>`. `.Config.Labels.com.example.team` reads `com`, a key that doesn't exist, then `example` on nothing, and prints `<no value>` with status 0: no error tells you the key has dots. `index` takes the key as one string:

```console runnable
$ docker inspect -f '{{index .Config.Labels "com.example.team"}} [{{index .Config.Labels "nosuch"}}]' probe
shop []
```

`index` returned an empty string for the missing key, not `<no value>`. A container without labels:

```console runnable
$ docker run -d --name bare busybox sleep 1d >/dev/null; docker inspect -f '[{{.Config.Labels.tier}}] [{{index .Config.Labels "tier"}}] [{{.HostConfig.Dns}}]' bare; docker inspect -f '{{.Config.Labels}} {{json .Config.Labels}}' bare

template parsing error: template: :1:10: executing "" at <.Config.Labels.tier>: map has no entry for key "tier"
map[] {}
```

```console runnable
$ docker inspect -f '[{{.Config.Labels.tier}}]' bare; docker inspect -f '[{{index .Config.Labels "tier"}}]' bare; docker inspect -f '[{{.HostConfig.Dns}}]' bare
[<no value>]
[]
[<no value>]
```

Alone, `.Config.Labels.tier` printed `<no value>`. In a template with `.HostConfig.Dns`, the Go pass failed on `Dns` (the Go name is `DNS`), the JSON pass ran with `missingkey=error`, and there `Labels` is `{}`, without `tier`: an error for a field that works on its own. When a template fails for a strange reason, test its parts one by one.

A healthcheck exists only when the container has one:

```console runnable
$ docker inspect -f '{{.State.Health.Status}}' probe; echo exit $?

template parsing error: template: :1:8: executing "" at <.State.Health.Status>: map has no entry for key "Health"
exit 1
```

```console runnable
$ docker run -d --name doc --health-cmd true --health-interval 1s busybox sleep 1d >/dev/null; sleep 3; docker inspect -f '{{.State.Health.Status}} {{len .State.Health.Log}} {{(index .State.Health.Log 0).ExitCode}}' doc; docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}no healthcheck{{end}}' doc probe
healthy 2 0
healthy
no healthcheck
```

`probe` has no `State.Health`. `if .State.Health` is false when it's missing, so the template works on both containers.

```quiz
id: index-why
question: "Why `{{index .Config.Labels \"com.docker.compose.service\"}}` and not `{{.Config.Labels.com.docker.compose.service}}`?"
options:
  - "`index` is faster"
  - text: "The dotted form reads `com`, a key that doesn't exist, and prints `<no value>` without an error; `index` takes the whole key"
    correct: true
  - "Labels are lists, and `index` takes a position"
  - "The dotted form works only on images"
explain: "Dots separate fields. A key with dots, dashes, slashes or a leading digit needs `index`."
```

```quiz
id: id-or-Id
question: "`docker inspect -f '{{.ID}} {{.Id}}' web` fails with `map has no entry for key \"ID\"`, but each half works alone. Why?"
options:
  - "`ID` is a reserved word"
  - text: "The template runs on the Go value, where the field is `ID`, and if that fails, again on the JSON, where it is `Id`; no single pass has both"
    correct: true
  - "Two fields can't be printed in one template"
  - "`Id` only exists on stopped containers"
explain: "The first pass fails on `.Id`, the second on `.ID`. Use one spelling: `.Id` works on the JSON, `.ID` on the Go value."
```

## Docker's functions

"Docker provides a set of basic functions to manipulate template elements" (from the docs). They are added to Go's own functions in every template the CLI parses (from the source, `templates/templates.go`):

```go
// basicFunctions are the set of initial
// functions provided to every template.
var basicFunctions = template.FuncMap{
	"json":     formatJSON,
	"split":    strings.Split,
	"join":     joinElements,
	"title":    strings.Title, //nolint:nolintlint,staticcheck // strings.Title is deprecated, but we only use it for ASCII, so replacing with golang.org/x/text is out of scope
	"lower":    strings.ToLower,
	"upper":    strings.ToUpper,
	"pad":      padWithSpace,
	"truncate": truncateWithLength,
}
```

### json

"`json` encodes an element as a json string" (from the docs):

```console runnable
$ docker inspect --format '{{json .Mounts}}' probe
[{"Type":"volume","Name":"probedata","Source":"/var/lib/docker/volumes/probedata/_data","Destination":"/data","Driver":"local","Mode":"z","RW":true,"Propagation":""}]
```

```console runnable
$ docker inspect -f '{{json .}}' probe bare | cut -c1-70; docker inspect -f '{{json .}}' probe bare | jq -r .Name
{"Id":"38d4e604b632ed9b3da001999038520dec6be4273e59a0a76e0b70194e5bfa5
{"Id":"8412e37e93bccc3a1a01852f94bb5f87d3de5389fe88b37aa62100433334e43
/probe
/bare
```

`{{json .}}` prints the whole object, one line per object: JSON Lines instead of `-f json`'s single array. `jq` reads both. `formatJSON` turns off HTML escaping, so `<`, `>` and `&` stay as they are, and removes the encoder's trailing newline (from the source):

```go
func formatJSON(v any) string {
	buf := &bytes.Buffer{}
	enc := json.NewEncoder(buf)
	enc.SetEscapeHTML(false)
	err := enc.Encode(v)
	if err != nil {
		panic(err)
	}

	// Remove the trailing new line added by the encoder
	return strings.TrimSpace(buf.String())
}
```

### join

"`join` concatenates a list of strings to create a single string. It puts a separator between each element in the list" (from the docs):

```console runnable
$ docker inspect -f '{{join .Config.Env " , "}}' probe; docker inspect -f '{{join .Config.Labels "+"}}' probe; docker inspect -f '{{join .Config.Cmd " "}}' probe; docker inspect -f '{{join .Name ","}}' probe; echo exit $?
MODE=test , PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
shop+web
httpd -f -p 80

template parsing error: template: :1:2: executing "" at <join .Name ",">: error calling join: expected slice, got string
exit 1
```

```console runnable
$ docker inspect --format '{{join .Args " , "}}' probe
-f , -p , 80
```

A list of strings is joined in order. A map is joined too: its **values**, sorted, without the keys (`shop+web`). A string isn't a list, and `join .Name` failed with status 1 (from the source):

```go
// joinElements joins a slice of items with the given separator. It uses
// [strings.Join] if it's a slice of strings, otherwise uses [fmt.Sprint]
// to join each item to the output.
func joinElements(elems any, sep string) (string, error) {
	if elems == nil {
		return "", nil
	}

	if ss, ok := elems.([]string); ok {
		return strings.Join(ss, sep), nil
	}

	switch rv := reflect.ValueOf(elems); rv.Kind() { //nolint:exhaustive // ignore: too many options to make exhaustive
	case reflect.Array, reflect.Slice:
		var b strings.Builder
		for i := range rv.Len() {
			if i > 0 {
				b.WriteString(sep)
			}
			_, _ = fmt.Fprint(&b, rv.Index(i).Interface())
		}
		return b.String(), nil

	case reflect.Map:
		out := make([]string, 0, rv.Len())
		for _, k := range rv.MapKeys() {
			out = append(out, fmt.Sprint(rv.MapIndex(k).Interface()))
		}
		// Not ideal, but trying to keep a consistent order
		slices.Sort(out)
		return strings.Join(out, sep), nil

	default:
		return "", fmt.Errorf("expected slice, got %T", elems)
	}
}
```

### split

"`split` slices a string into a list of strings separated by a separator" (from the docs):

```console runnable
$ docker inspect --format '{{split .Image ":"}}' probe; docker inspect --format '{{index (split .Image ":") 1}}' probe; docker inspect -f '{{split .Config.Image ":"}} {{len (split .Config.Image ":")}}' probe
[sha256 fd7dc98638c8e305f4dc34e979f1c0fdfdcaeb0fbf8fcff77ae834b6da3d7e6e]
fd7dc98638c8e305f4dc34e979f1c0fdfdcaeb0fbf8fcff77ae834b6da3d7e6e
[busybox] 1
```

The docs' `{{split .Image ":"}}` on a container splits the image **ID**, `sha256:fd7d…`, into `sha256` and the hex digits. `index (split …) 1` takes the second part. `.Config.Image`, the name as typed, has no `:`, and gave a list of one.

### lower, upper, title

```console runnable
$ docker inspect --format '{{lower .Name}} {{upper .Name}} {{title .Name}} {{title "hello wide-world"}} {{upper .State.Status}}' probe
/probe /PROBE /Probe Hello Wide-World RUNNING
```

`lower` and `upper` change every letter. The docs say "`title` capitalizes the first character of a string"; it capitalizes the first letter of **each word**: `Hello Wide-World`, and in `/probe` the `p`, since `/` isn't a letter.

### pad and truncate

"`pad` adds whitespace padding to a string. You can specify the number of spaces to add before and after the string." "`truncate` shortens a string to a specified length" (from the docs):

```console runnable
$ docker inspect -f '[{{pad .Name 5 10}}] [{{pad .Config.User 5 10}}] [{{truncate .Id 12}}] [{{truncate .Name 50}}]' probe
[     /probe          ] [] [38d4e604b632] [/probe]
```

`pad .Name 5 10`: five spaces, `/probe`, ten spaces. `pad` on an empty string returned it empty, with no spaces. `truncate .Id 12` is the short ID; `/probe` is shorter than 50 and stayed whole (from the source):

```go
// padWithSpace adds whitespace to the input if the input is non-empty
func padWithSpace(source string, prefix, suffix int) string {
	if source == "" {
		return source
	}
	return strings.Repeat(" ", prefix) + source + strings.Repeat(" ", suffix)
}

// truncateWithLength truncates the source string up to the length provided by the input
func truncateWithLength(source string, length int) string {
	if len(source) < length {
		return source
	}
	return source[:length]
}
```

`source[:length]` counts bytes, not characters: `truncate "héllo" 2` below cut `é` in half.

### println

"`println` prints each value on a new line" (from the docs):

```console runnable
$ docker inspect --format='{{range .NetworkSettings.Networks}}{{println .IPAddress}}{{end}}' probe | od -c | head -3
0000000   1   7   2   .   1   7   .   0   .   2  \n  \n
0000014
```

`println` is Go's own: it prints its values separated by spaces, then a newline. After `172.17.0.2\n`, `docker inspect` added the object's newline: an empty line at the end.

## The Go template language

The rest is Go's `text/template`, the same in every Docker command that takes a template.

### Lengths, slices and printf

```console runnable
$ docker inspect -f '{{len .Config.Env}} {{len .Config.Labels}} {{len .Name}} {{slice .Id 0 12}} {{slice .Name 1}} {{index .Config.Cmd 0}} {{index .Args 2}}' probe
2 2 6 38d4e604b632 probe httpd 80
```

| Function | Here | Result |
|---|---|---|
| `len` | `.Config.Env`, `.Config.Labels`, `.Name` | 2 entries, 2 keys, 6 bytes |
| `slice` | `.Id 0 12`, `.Name 1` | the short ID; the name from position 1, without `/` |
| `index` | `.Config.Cmd 0`, `.Args 2` | the first element of `Cmd`, the third of `Args` |

```console runnable
$ docker inspect -f '{{printf "%-8s|%5d|%q" .State.Status .State.Pid .Name}}' probe; docker inspect -f '{{print .State.Pid .State.Status}} {{print "a" "b"}}' probe
running | 3552|"/probe"
3552running ab
```

`printf` is Go's `fmt.Sprintf`: `%-8s` pads to 8 characters on the right, `%5d` a number to 5 on the left, `%q` quotes. `print` is `fmt.Sprint`: no space between a number and a string (`3552running`), nor between two strings (`ab`).

### Conditions

```console runnable
$ docker inspect -f '{{if .State.Running}}up{{else}}down{{end}} {{if eq .State.Status "exited" "dead"}}gone{{else if eq .State.Status "running"}}alive{{end}} {{if and .State.Running (not .State.Paused)}}serving{{end}} {{if or .HostConfig.Privileged .HostConfig.CapAdd}}risky{{else}}plain{{end}}' probe
up alive serving plain
```

| Action | Here |
|---|---|
| `{{if X}}A{{else}}B{{end}}` | `.State.Running` is `true`: `up` |
| `eq A B C` | true if `A` equals `B` **or** `C`: `exited` or `dead`, no; |
| `{{else if …}}` | then `eq .State.Status "running"`: `alive` |
| `and`, `not` | `Running` and not `Paused`: `serving` |
| `or` | `Privileged` is `false` and `CapAdd` is `null`, both empty: `plain` |

`false`, `0`, `""`, `nil` and empty lists and maps count as false.

```console runnable
$ docker inspect -f '{{if gt .State.Pid 0}}pid {{.State.Pid}}{{end}} {{if lt (len .Config.Env) 3}}few env{{end}} {{if ne .HostConfig.RestartPolicy.Name "no"}}restarts{{else}}no restart{{end}}' probe
pid 3552 few env no restart
```

`gt`, `lt` and `ne` compare: `ge`, `le` too. `(len .Config.Env)` in parentheses passes a result as an argument.

```console runnable
$ docker inspect -f '{{with .Config.Labels.tier}}tier={{.}}{{end}} {{with .HostConfig.CapAdd}}caps={{.}}{{else}}no caps{{end}}' probe
tier=web no caps
```

`with X` runs its body with `.` set to `X`, only if `X` isn't empty; `{{else}}` runs otherwise.

### Loops

```console runnable
$ docker inspect -f '{{range $i, $e := .Config.Env}}{{$i}}:{{$e}} {{end}}' probe; docker inspect -f '{{range $k, $v := .Config.Labels}}{{$k}}={{$v}};{{end}}' probe; docker inspect -f '{{range .Mounts}}{{.Type}} {{.Name}} {{.Source}} -> {{.Destination}} rw={{.RW}}{{end}}' probe
0:MODE=test 1:PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
com.example.team=shop;tier=web;
volume probedata /var/lib/docker/volumes/probedata/_data -> /data rw=true
```

`range $i, $e := list` gives the position and the element; on a map, `$k, $v` are the key and the value, in sorted key order. Without variables, `.` is each element: each mount's `Type`, `Name`, `Source`, `Destination` and `RW`.

```console runnable
$ docker inspect -f '{{range .Config.Env}}{{if eq . "MODE=test"}}{{continue}}{{end}}{{.}}{{end}}' probe; docker inspect -f '{{range .Config.Cmd}}{{if eq . "-p"}}{{break}}{{end}}{{.}} {{end}}' probe; docker inspect -f '{{range 3}}{{.}} {{end}}' probe; docker inspect -f '{{range .HostConfig.CapAdd}}{{.}}{{else}}none{{end}}' probe
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
httpd -f
0 1 2
none
```

| Form | Result |
|---|---|
| `{{continue}}` | skipped `MODE=test`, printed `PATH=…` |
| `{{break}}` | stopped at `-p`: `httpd -f` |
| `{{range 3}}` | an integer: `0 1 2` |
| `{{range X}}…{{else}}none{{end}}` | `CapAdd` is empty: `none` |

### Variables

```console runnable
$ docker inspect -f '{{$n := .Name}}{{range .Config.Env}}{{$n}} {{.}} {{$.State.Status}}; {{end}}' probe
/probe MODE=test running; /probe PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin running;
```

`{{$n := .Name}}` keeps a value for later; inside `range`, `.` changes but `$n` doesn't. `$` is always the whole object: `$.State.Status` reached the top from inside the loop.

### Comments, spaces and named templates

```console runnable
$ docker inspect -f '{{/* a comment */}}a {{- " b " -}} c {{.Name -}}   !' probe
a b c /probe!
```

`{{/* … */}}` prints nothing. `{{-` removes the spaces before it and `-}}` the spaces after it: `a {{- " b " -}} c` printed `a b c`, the spaces coming from the string `" b "`. `{{.Name -}}   !` lost the three spaces before `!`.

```console runnable
$ docker inspect -f '{{define "net"}}{{.IPAddress}}/{{.IPPrefixLen}}{{end}}{{range .NetworkSettings.Networks}}{{template "net" .}}{{end}}' probe
172.17.0.2/16
```

`define` names a piece of template, `template "net" .` runs it with a value: each network's address and prefix length.

### Escaping

```console runnable
$ docker inspect -f '{{html "<b>&"}} {{js "it'\''s"}} {{urlquery "a b&c"}} {{len "héllo"}} {{truncate "héllo" 2}}' probe | od -c | head -3
0000000   &   l   t   ;   b   &   g   t   ;   &   a   m   p   ;       i
0000020   t   \   '   s       a   +   b   %   2   6   c       6       h
0000040 303  \n
```

`od -c` shows the bytes: `html` gave `&lt;b&gt;&amp;`, `js` escaped the quote as `\'`, `urlquery` gave `a+b%26c`. `len "héllo"` is 6: `é` is two bytes. `truncate "héllo" 2` kept `h` and the first byte of `é`, `303` in octal, and broke the character.

## Template errors

A template that can't be parsed:

```console runnable
$ docker inspect -f '{{.Name' probe; echo exit $?; docker inspect -f '{{nosuch .Name}}' probe; echo exit $?; docker inspect -f '{{end}}' probe; echo exit $?
template parsing error: template: :1: unclosed action
exit 64
template parsing error: template: :1: function "nosuch" not defined
exit 64
template parsing error: template: :1: unexpected {{end}}
exit 64
```

`unclosed action`, a function that doesn't exist, an `{{end}}` with nothing to end: all found before any request, all status 64. A template that parses but fails on the object:

```console runnable
$ docker inspect -f '{{slice .Name 10}}' probe; echo exit $?; docker inspect -f '{{index .Config.Cmd 9}}' probe; echo exit $?

template parsing error: template: :1:2: executing "" at <slice .Name 10>: error calling slice: index out of range: 10
exit 1

template parsing error: template: :1:2: executing "" at <index .Config.Cmd 9>: error calling index: index out of range: 9
exit 1
```

`slice` and `index` out of range fail while running: status 1, after an empty line. The other objects still print:

```console runnable
$ docker inspect -f '{{.Name}}' probe nosuch bare; echo exit $?
/probe
/bare
error: no such object: nosuch
exit 1
```

`probe` and `bare` printed; `nosuch` gave the error and status 1. Templates in `docker inspect` take `\t` as two characters:

```console runnable
$ docker inspect -f '{{.Name}}\t{{.State.Status}}' probe | od -c | head -2
0000000   /   p   r   o   b   e   \   t   r   u   n   n   i   n   g  \n
0000020
```

`od -c` shows `\` and `t`, not a tab: `docker inspect` passes the template to Go as it is. `docker ps` and the other list commands turn `\t` and `\n` into a tab and a newline (below). For a tab in `docker inspect`, put it in a Go string:

```console runnable
$ docker inspect -f '{{.Name}}{{"\t"}}{{.State.Status}}' probe | od -c | head -2; docker inspect -f '{{printf "%s\t%s" .Name .State.Status}}' probe | od -c | head -2
0000000   /   p   r   o   b   e  \t   r   u   n   n   i   n   g  \n
0000017
0000000   /   p   r   o   b   e  \t   r   u   n   n   i   n   g  \n
0000017
```

`{{"\t"}}` and `printf "%s\t%s"` both gave a real tab: inside a quoted string, Go reads `\t` itself.

```quiz
id: template-status
question: "`docker inspect -f '{{.Name' web` and `docker inspect -f '{{.state.status}}' web`: which exit statuses?"
options:
  - "1 and 1"
  - text: "64 and 1: the first can't be parsed, the second parses and fails on the object"
    correct: true
  - "64 and 64"
  - "0 and 1: a parse error only prints a warning"
explain: "Parse errors are found before any request and return 64. Errors while running the template are collected per object and return 1."
```

## Formatting lists

"Many other CLI commands have a `--format` flag" (from the docs): `docker ps`, `docker images`, `docker volume ls`, `docker network ls`, `docker stats` and more. Their templates don't run on the API's objects but on a small object the CLI builds for each line, with its own fields, called placeholders. `docker ps` is the example here; every list command works the same way. Three more containers ran by now: `same`, `bare`, and a short-lived `longmount`.

```console runnable
$ docker ps
CONTAINER ID   IMAGE     COMMAND            CREATED              STATUS              PORTS                                     NAMES
8412e37e93bc   busybox   "sleep 1d"         About a minute ago   Up About a minute                                             bare
cdf7e7fa10d4   busybox   "sleep 1d"         About a minute ago   Up About a minute                                             same
38d4e604b632   busybox   "httpd -f -p 80"   About a minute ago   Up About a minute   0.0.0.0:8120->80/tcp, [::]:8120->80/tcp   probe
```

The default format (from the source, `cli/command/formatter/container.go`):

```go
// NewContainerFormat returns a Format for rendering using a Context
func NewContainerFormat(source string, quiet bool, size bool) Format {
	switch source {
	case TableFormatKey, "": // table formatting is the default if none is set.
		if quiet {
			return DefaultQuietFormat
		}
		format := defaultContainerTableFormat
		if size {
			format += `\t{{.Size}}`
		}
		return Format(format)
	case RawFormatKey:
		if quiet {
			return `container_id: {{.ID}}`
		}
		format := `container_id: {{.ID}}
image: {{.Image}}
command: {{.Command}}
created_at: {{.CreatedAt}}
state: {{- pad .State 1 0}}
status: {{- pad .Status 1 0}}
names: {{.Names}}
labels: {{- pad .Labels 1 0}}
ports: {{- pad .Ports 1 0}}
`
		if size {
			format += `size: {{.Size}}\n`
		}
		return Format(format)
	default: // custom format
		if quiet {
			return DefaultQuietFormat
		}
		return Format(source)
	}
}
```

`table {{.ID}}\t{{.Image}}\t{{.Command}}\t{{.RunningFor}}\t{{.Status}}\t{{.Ports}}\t{{.Names}}`, with `\t{{.Size}}` added by `-s`.

### Every placeholder of docker ps

```console runnable
$ docker ps --format 'ID={{.ID}}\nImage={{.Image}}\nCommand={{.Command}}\nCreatedAt={{.CreatedAt}}\nRunningFor={{.RunningFor}}\nPorts={{.Ports}}\nState={{.State}}\nStatus={{.Status}}\nSize={{.Size}}\nNames={{.Names}}\nLabels={{.Labels}}\nLabel={{.Label "com.example.team"}}\nMounts={{.Mounts}}\nLocalVolumes={{.LocalVolumes}}\nNetworks={{.Networks}}\nPlatform={{.Platform}}\nHealthStatus={{.HealthStatus}}' --filter name=probe
ID=38d4e604b632
Image=busybox
Command="httpd -f -p 80"
CreatedAt=2026-10-05 00:47:20 +0000 UTC
RunningFor=About a minute ago
Ports=0.0.0.0:8120->80/tcp, [::]:8120->80/tcp
State=running
Status=Up About a minute
Size=8.19kB (virtual 4.34MB)
Names=probe
Labels=com.example.team=shop,tier=web
Label=shop
Mounts=probedata
LocalVolumes=1
Networks=bridge
Platform=linux/arm64/v8
HealthStatus=none
```

`\n` in a list command's format is a newline, so one container printed one placeholder per line:

| Placeholder | Here | Notes |
|---|---|---|
| `.ID` | `38d4e604b632` | 12 characters; all 64 with `--no-trunc` |
| `.Image` | `busybox` | The name as given to `docker run` |
| `.Command` | `"httpd -f -p 80"` | Quoted; cut to 20 characters with `…` unless `--no-trunc` |
| `.CreatedAt` | `2026-10-05 00:47:20 +0000 UTC` | In the **client's** time zone |
| `.RunningFor` | `About a minute ago` | Time since creation, computed by the client |
| `.Ports` | `0.0.0.0:8120->80/tcp, [::]:8120->80/tcp` | Published and exposed ports |
| `.State` | `running` | The one-word state |
| `.Status` | `Up About a minute` | The sentence: `Up …`, `Exited (3) … ago`, with `(healthy)` when there is a healthcheck |
| `.Size` | `8.19kB (virtual 4.34MB)` | Written data, and with the image; asks the daemon to compute sizes |
| `.Names` | `probe` | Without `/`; all names, comma-separated, with `--no-trunc` |
| `.Labels` | `com.example.team=shop,tier=web` | All labels, sorted |
| `.Label "com.example.team"` | `shop` | One label's value, empty if missing |
| `.Mounts` | `probedata` | Volume names, or the source path of bind mounts; cut to 15 characters unless `--no-trunc` |
| `.LocalVolumes` | `1` | How many mounts use the `local` volume driver |
| `.Networks` | `bridge` | The networks, comma-separated |
| `.Platform` | `linux/arm64/v8` | The platform of the image the container runs |
| `.HealthStatus` | `none` | `starting`, `healthy`, `unhealthy`, or `none` without a healthcheck |

The source's comment says `.HealthStatus` is empty without a healthcheck; Docker 29.8.1 printed `none`, the daemon's value (from the source):

```go
// HealthStatus returns the container's health status (for example, "healthy","unhealthy", or "starting").
// If no healthcheck is configured, an empty
// string is returned.
func (c *ContainerContext) HealthStatus() string {
	if c.c.Health != nil && c.c.Health.Status != "" {
		return string(c.c.Health.Status)
	}

	// Fallback for API versions before v1.52, which include health only in Status text;
	// see https://github.com/moby/moby/pull/50281
	// see https://github.com/moby/moby/blob/docker-v29.4.3/daemon/container/health.go#L18-L43
	_, health, ok := strings.Cut(c.c.Status, "(")
	if !ok || !strings.HasSuffix(health, ")") {
		return ""
	}

	health = strings.TrimSuffix(health, ")")
	health = strings.TrimPrefix(health, "health: ")

	switch container.HealthStatus(health) {
	case container.Healthy, container.Unhealthy, container.Starting:
		return health
	case container.NoHealthcheck:
		return ""
	default:
		return ""
	}
}
```

With a healthcheck, and the time zone:

```console runnable
$ docker ps --format '{{.Names}}: {{.Status}} | {{.HealthStatus}}'
doc: Up 3 seconds (healthy) | healthy
probe: Up 3 seconds | none
```

```console runnable
$ docker ps --filter name=doc --format '{{.CreatedAt}}'; TZ=Asia/Tokyo docker ps --filter name=doc --format '{{.CreatedAt}}'
2026-10-05 00:54:35 +0000 UTC
2026-10-05 09:54:35 +0900 JST
```

`.Status` has `(healthy)` at the end, `.HealthStatus` just the word. `TZ=Asia/Tokyo` moved `.CreatedAt` to `09:54:35 +0900 JST`: the client formats the time.

Truncation:

```console runnable
$ docker ps --no-trunc --format '{{.ID}} {{.Command}} {{.Mounts}}' --filter name=probe
38d4e604b632ed9b3da001999038520dec6be4273e59a0a76e0b70194e5bfa5e "httpd -f -p 80" probedata
```

```console runnable
$ docker run -d --name longmount -v a-volume-with-a-long-name:/x busybox sh -c 'sleep 1d' >/dev/null; docker ps --format '{{.Names}}|{{.Command}}|{{.Mounts}}' --filter name=longmount; docker ps --no-trunc --format '{{.Names}}|{{.Command}}|{{.Mounts}}' --filter name=longmount
longmount|"sh -c 'sleep 1d'"|a-volume-with-…
longmount|"sh -c 'sleep 1d'"|a-volume-with-a-long-name
```

`--no-trunc` gave the full ID and the whole volume name; without it, `a-volume-with-…` was cut to 15 characters. `.Command` is always quoted with Go's `strconv.Quote` (from the source):

```go
// Command returns's the container's command. If the trunc option is set, the
// returned command is truncated (ellipsized).
func (c *ContainerContext) Command() string {
	command := c.c.Command
	if c.trunc {
		command = Ellipsis(command, 20)
	}
	return strconv.Quote(command)
}
```

```go
// Mounts returns a comma-separated string of mount names present on the container.
// If the trunc option is set, names can be truncated (ellipsized).
func (c *ContainerContext) Mounts() string {
	var name string
	mounts := make([]string, 0, len(c.c.Mounts))
	for _, m := range c.c.Mounts {
		if m.Name == "" {
			name = m.Source
		} else {
			name = m.Name
		}
		if c.trunc {
			name = Ellipsis(name, 15)
		}
		mounts = append(mounts, name)
	}
	return strings.Join(mounts, ",")
}
```

### table

"`table` specifies which fields you want to see its output" (from the docs):

```console runnable
$ docker ps --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'
NAMES       STATUS                  PORTS
longmount   Up Less than a second
bare        Up About a minute
same        Up About a minute
probe       Up About a minute       0.0.0.0:8120->80/tcp, [::]:8120->80/tcp
```

`table` at the start adds a header line, with the column names, and lines the columns up. How the CLI reads the format (from the source, `cli/command/formatter/formatter.go`):

```go
// templateString pre-processes the format and returns it as a string
// for templating.
func (f Format) templateString() string {
	out := string(f)
	switch out {
	case TableFormatKey:
		// A bare "--format table" should already be handled before we
		// hit this; a literal "table" here means a custom "table" format
		// without template.
		return ""
	case JSONFormatKey:
		// "--format json" only; not JSON formats ("--format '{{json .Field}}'").
		return JSONFormat
	}

	// "--format 'table {{.Field}}\t{{.Field}}'" -> "{{.Field}}\t{{.Field}}"
	if after, isTable := strings.CutPrefix(out, TableFormatKey); isTable {
		out = after
	}

	out = strings.Trim(out, " ") // trim spaces, but preserve other whitespace.
	out = strings.NewReplacer(`\t`, "\t", `\n`, "\n").Replace(out)
	return out
}
```

```go
func (c *Context) postFormat(tmpl *template.Template, subContext SubContext) {
	out := c.Output
	if out == nil {
		out = io.Discard
	}
	if !c.Format.IsTable() {
		_, _ = c.buffer.WriteTo(out)
		return
	}

	// Write column-headers and rows to the tab-writer buffer, then flush the output.
	tw := tabwriter.NewWriter(out, 10, 1, 3, ' ', 0)
	_ = tmpl.Funcs(templates.HeaderFunctions).Execute(tw, subContext.FullHeader())
	_, _ = tw.Write([]byte{'\n'})
	_, _ = c.buffer.WriteTo(tw)
	_ = tw.Flush()
}
```

`table` is cut off, the spaces around the rest are trimmed, and `\t` and `\n` become a tab and a newline. With `table`, the lines go through a `tabwriter`: each tab-separated cell is padded to the widest cell of its column plus 3 spaces, and a column is at least 10 wide. The header is the same template run on a map of column names, `FullHeader()`. Without `table`, a tab stays a tab:

```console runnable
$ docker ps --format '{{.Names}}\t{{.Status}}' | od -c | head -3
0000000   l   o   n   g   m   o   u   n   t  \t   U   p       L   e   s
0000020   s       t   h   a   n       a       s   e   c   o   n   d  \n
0000040   b   a   r   e  \t   U   p       A   b   o   u   t       a
```

The header with functions:

```console runnable
$ docker ps --format 'table {{upper .Names}}\t{{pad .State 2 2}}\t{{.Label "com.example.team"}}\t{{json .Networks}}'
NAMES         STATE       team      NETWORKS
LONGMOUNT     running               "bridge"
BARE          running               "bridge"
SAME          running               "bridge"
PROBE         running     shop      "bridge"
```

The header kept `NAMES` in capitals, though the template has `upper .Names`: for headers, the CLI replaces `json`, `split`, `join`, `title`, `lower`, `upper` and `truncate` by functions that return the name unchanged (from the source):

```go
// HeaderFunctions are used to created headers of a table.
// This is a replacement of basicFunctions for header generation
// because we want the header to remain intact.
// Some functions like `pad` are not overridden (to preserve alignment
// with the columns).
var HeaderFunctions = template.FuncMap{
	"json": func(v string) string {
		return v
	},
	"split": func(v string, _ string) string {
		// we want the table header to show the name of the column, and not
		// split the table header itself. Using a different signature
		// here, and return a string instead of []string
		return v
	},
	"join": func(v string, _ string) string {
		// table headers are always a string, so use a different signature
		// for the "join" function (string instead of []string)
		return v
	},
	"title": func(v string) string {
		return v
	},
	"lower": func(v string) string {
		return v
	},
	"upper": func(v string) string {
		return v
	},
	"truncate": func(v string, _ int) string {
		return v
	},
}
```

`pad` isn't replaced, so the header `STATE` got its two spaces too, and the column stays aligned. `json .Networks` printed `"bridge"`, quoted, under a plain `NETWORKS`. `.Label "com.example.team"` printed the header `team`: the header map's own `Label` method keeps the last part after a dot and turns `-` and `_` into spaces (from the source, `formatter/custom.go`):

```go
// Label returns the header label for the specified string
func (SubHeaderContext) Label(name string) string {
	n := strings.Split(name, ".")
	r := strings.NewReplacer("-", " ", "_", " ")
	h := r.Replace(n[len(n)-1])

	return h
}
```

`table` alone is the default table:

```console runnable
$ docker ps --format 'table'; docker ps --format table | head -1
CONTAINER ID   IMAGE     COMMAND              CREATED                  STATUS                  PORTS                                     NAMES
2aecbb5f94c9   busybox   "sh -c 'sleep 1d'"   Less than a second ago   Up Less than a second                                             longmount
8412e37e93bc   busybox   "sleep 1d"           About a minute ago       Up About a minute                                                 bare
cdf7e7fa10d4   busybox   "sleep 1d"           About a minute ago       Up About a minute                                                 same
38d4e604b632   busybox   "httpd -f -p 80"     About a minute ago       Up About a minute       0.0.0.0:8120->80/tcp, [::]:8120->80/tcp   probe
CONTAINER ID   IMAGE     COMMAND              CREATED                  STATUS                  PORTS                                     NAMES
```

Spaces around a format are trimmed:

```console runnable
$ docker ps --format '   {{.Names}}   ' | od -c | head -2
0000000   l   o   n   g   m   o   u   n   t  \n   b   a   r   e  \n   s
0000020   a   m   e  \n   p   r   o   b   e  \n
```

### JSON

```console runnable
$ docker ps --filter name=probe --format json
{"Command":"\"httpd -f -p 80\"","CreatedAt":"2026-10-05 00:47:20 +0000 UTC","HealthStatus":"none","ID":"38d4e604b632","Image":"busybox","Labels":"com.example.team=shop,tier=web","LocalVolumes":"1","Mounts":"probedata","Names":"probe","Networks":"bridge","Platform":{"architecture":"arm64","os":"linux","variant":"v8"},"Ports":"0.0.0.0:8120-\u003e80/tcp, [::]:8120-\u003e80/tcp","RunningFor":"About a minute ago","Size":"0B","State":"running","Status":"Up About a minute"}
```

```console runnable
$ docker ps --filter name=probe --format json | jq -r '.Names + " " + .State'; docker ps --filter name=probe --format '{{json .}}' | jq -c 'keys'
probe running
["Command","CreatedAt","HealthStatus","ID","Image","Labels","LocalVolumes","Mounts","Names","Networks","Platform","Ports","RunningFor","Size","State","Status"]
```

`--format json` printed one JSON object per container per line, with the placeholders as keys, in alphabetical order, and their values as strings, as the table would print them: `"Command":"\"httpd -f -p 80\""`, `"LocalVolumes":"1"`, `->` escaped as `>`. `Platform` is an object. These are the placeholders, not the API's fields: the CLI builds the object from its methods (from the source, `formatter/reflect.go`):

```go
// marshalMap marshals x to map[string]any
func marshalMap(x any) (map[string]any, error) {
	val := reflect.ValueOf(x)
	if val.Kind() != reflect.Pointer {
		return nil, fmt.Errorf("expected a pointer to a struct, got %v", val.Kind())
	}
	if val.IsNil() {
		return nil, errors.New("expected a pointer to a struct, got nil pointer")
	}
	valElem := val.Elem()
	if valElem.Kind() != reflect.Struct {
		return nil, fmt.Errorf("expected a pointer to a struct, got a pointer to %v", valElem.Kind())
	}
	typ := val.Type()
	m := make(map[string]any)
	for i := 0; i < val.NumMethod(); i++ {
		k, v, err := marshalForMethod(typ.Method(i), val.Method(i))
		if err != nil {
			return nil, err
		}
		if k != "" {
			m[k] = v
		}
	}
	return m, nil
}
```

Every exported method without arguments becomes a key: that's why `Label`, which takes a name, isn't there.

### Size, computed only when asked

`"Size":"0B"` above is wrong: `probe` had written 8.19kB. The docs' hint, `--format='{{json .}}'`, and `--format json` look the same, but:

```console runnable
$ : > /home/learner/lab/tap.log; docker -H unix:///tmp/tap.sock ps --filter name=probe --format json | jq -r .Size; docker -H unix:///tmp/tap.sock ps --filter name=probe --format '{{json .}}' | jq -r .Size; docker -H unix:///tmp/tap.sock ps -s --filter name=probe --format json | jq -r .Size; cat /home/learner/lab/tap.log | grep -v _ping
0B
8.19kB (virtual 4.34MB)
8.19kB (virtual 4.34MB)
GET /v1.56/containers/json?filters=%7B%22name%22%3A%7B%22probe%22%3Atrue%7D%7D HTTP/1.1
GET /v1.56/containers/json?filters=%7B%22name%22%3A%7B%22probe%22%3Atrue%7D%7D&size=1 HTTP/1.1
GET /v1.56/containers/json?filters=%7B%22name%22%3A%7B%22probe%22%3Atrue%7D%7D&size=1 HTTP/1.1
```

```console runnable
$ docker container ls --format='{{json .}}' --filter name=bare
{"Command":"\"sleep 1d\"","CreatedAt":"2026-10-05 00:47:51 +0000 UTC","HealthStatus":"none","ID":"8412e37e93bc","Image":"busybox","Labels":"","LocalVolumes":"0","Mounts":"","Names":"bare","Networks":"bridge","Platform":{"architecture":"arm64","os":"linux","variant":"v8"},"Ports":"","RunningFor":"About a minute ago","Size":"4.1kB (virtual 4.34MB)","State":"running","Status":"Up About a minute"}
```

`--format json` gave `0B`; `{{json .}}` and `-s` gave the real size, and only those two sent `size=1` to the API. Before the request, the CLI runs the template once on an empty container to see whether it uses `.Size` (from the source, `cli/command/container/list.go`):

```go
	// always validate template when `--format` is used, for consistency
	if len(options.format) > 0 {
		tmpl, err := templates.Parse(options.format)
		if err != nil {
			return client.ContainerListOptions{}, fmt.Errorf("failed to parse template: %w", err)
		}

		optionsProcessor := formatter.NewContainerContext()

		// This shouldn't error out but swallowing the error makes it harder
		// to track down if preProcessor issues come up.
		if err := tmpl.Execute(io.Discard, optionsProcessor); err != nil {
			return client.ContainerListOptions{}, fmt.Errorf("failed to execute template: %w", err)
		}

		// if `size` was not explicitly set to false (with `--size=false`)
		// and `--quiet` is not set, request size if the template requires it
		if !options.quiet && !listOptions.Size && !options.sizeChanged {
			// The --size option isn't set, but .Size may be used in the template.
			// Parse and execute the given template to detect if the .Size field is
			// used. If it is, then automatically enable the --size option. See #24696
			//
			// Only requesting container size information when needed is an optimization,
			// because calculating the size is a costly operation.

			if _, ok := optionsProcessor.FieldsUsed["Size"]; ok {
				listOptions.Size = true
			}
		}
```

`{{json .}}` calls every method, `Size` among them, so the size is requested. The word `json` isn't a template at that point, nothing is called, and `Size` prints as `0B`. Sizes are slow to compute on a busy node; ask for them on purpose:

```console runnable
$ : > /home/learner/lab/tap.log; docker -H unix:///tmp/tap.sock ps --format '{{.Names}}' >/dev/null; docker -H unix:///tmp/tap.sock ps --format '{{.Names}} {{.Size}}' --filter name=probe; docker -H unix:///tmp/tap.sock ps --size=false --format '{{.Names}} {{.Size}}' --filter name=probe; cat /home/learner/lab/tap.log
probe 8.19kB (virtual 4.34MB)
probe 0B
HEAD /_ping HTTP/1.1
GET /v1.56/containers/json HTTP/1.1
HEAD /_ping HTTP/1.1
GET /v1.56/containers/json?filters=%7B%22name%22%3A%7B%22probe%22%3Atrue%7D%7D&size=1 HTTP/1.1
HEAD /_ping HTTP/1.1
GET /v1.56/containers/json?filters=%7B%22name%22%3A%7B%22probe%22%3Atrue%7D%7D HTTP/1.1
```

`{{.Size}}` added `size=1` by itself, and `--size=false` turned it off: `0B`. The query also shows how filters travel: `filters={"name":{"probe":true}}`, URL-encoded.

### raw, quiet and errors

```console runnable
$ docker ps --filter name=probe --format raw
container_id: 38d4e604b632
image: busybox
command: "httpd -f -p 80"
created_at: 2026-10-05 00:47:20 +0000 UTC
state: running
status: Up About a minute
names: probe
labels: com.example.team=shop,tier=web
ports: 0.0.0.0:8120->80/tcp, [::]:8120->80/tcp
```

`--format raw` is a fixed list of `key: value` lines per container, with an empty line after each: not in the help, but accepted by `docker ps`.

```console runnable
$ docker ps -q --format '{{.Names}}'
WARNING: Ignoring custom format, because both --format and --quiet are set.
2aecbb5f94c9
8412e37e93bc
cdf7e7fa10d4
38d4e604b632
```

`-q` wins over `--format`, with a warning on stderr (from the source):

```go
func runPs(ctx context.Context, dockerCLI command.Cli, options *psOptions) error {
	if len(options.format) == 0 {
		// load custom psFormat from CLI config (if any)
		options.format = dockerCLI.ConfigFile().PsFormat
	} else if options.quiet {
		_, _ = dockerCLI.Err().Write([]byte("WARNING: Ignoring custom format, because both --format and --quiet are set.\n"))
	}
```

```console runnable
$ docker ps --format '{{.Nope}}'; echo exit $?; docker ps --format '{{.Names'; echo exit $?
failed to execute template: template: :1:2: executing "" at <.Nope>: can't evaluate field Nope in type *formatter.ContainerContext
exit 1
failed to parse template: template: :1: unclosed action
exit 1
```

A placeholder that doesn't exist and a template that can't be parsed both fail before the request, with status 1, not 64 as in `docker inspect`. The error names the type: `*formatter.ContainerContext`, the per-line object.

### A default format in config.json

```console runnable
$ mkdir -p /home/learner/lab/cfg; echo '{"psFormat": "table {{.Names}}\\t{{.State}}", "imagesFormat": "{{.Repository}}:{{.Tag}}"}' > /home/learner/lab/cfg/config.json; cat /home/learner/lab/cfg/config.json; DOCKER_CONFIG=/home/learner/lab/cfg docker ps; DOCKER_CONFIG=/home/learner/lab/cfg docker images; DOCKER_CONFIG=/home/learner/lab/cfg docker ps --format '{{.ID}}' --filter name=probe
{"psFormat": "table {{.Names}}\\t{{.State}}", "imagesFormat": "{{.Repository}}:{{.Tag}}"}
NAMES       STATE
longmount   running
bare        running
same        running
probe       running
busybox:latest
38d4e604b632
```

`psFormat` in the CLI's `config.json` replaces the default of `docker ps`, `imagesFormat` that of `docker images`; `--format` still wins. The other keys are `volumesFormat`, `networksFormat`, `pluginsFormat`, `statsFormat`, `servicesFormat`, `serviceInspectFormat`, `secretFormat`, `configFormat`, `nodesFormat` and `tasksFormat` (*The client's configuration and credentials*). In JSON, `\t` is written `\\t`, so the file holds `\t` for the CLI to turn into a tab.

### docker images

```console runnable
$ docker images
IMAGE            ID             DISK USAGE   CONTENT SIZE   EXTRA
alpine:3.22      5291449c3df7       13.4MB         4.21MB
alpine:latest    294b683cb724       13.6MB         4.28MB
busybox:1.36     73aaf090f3d8       6.14MB          1.9MB
busybox:1.37     bdf57e528e45       6.14MB          1.9MB
busybox:latest   fd7dc98638c8       6.22MB         1.92MB   U
```

Docker 29.8.1's default `docker images` lists `IMAGE`, `ID`, `DISK USAGE`, `CONTENT SIZE` and `EXTRA` (`U`: used by a container). The docs' example output, with `REPOSITORY TAG IMAGE ID CREATED SIZE`, is the older layout. A `--format` brings placeholders back:

```console runnable
$ docker image list --format "table {{.ID}}\t{{.Repository}}\t{{.Tag}}\t{{.Size}}"
IMAGE ID       REPOSITORY   TAG       SIZE
5291449c3df7   alpine       3.22      13.4MB
294b683cb724   alpine       latest    13.6MB
fd7dc98638c8   busybox      latest    6.22MB
bdf57e528e45   busybox      1.37      6.14MB
73aaf090f3d8   busybox      1.36      6.14MB
```

```console runnable
$ docker image list --format '[{{pad .Repository 5 10}}]'
[     alpine          ]
[     alpine          ]
[     busybox          ]
[     busybox          ]
[     busybox          ]
```

```console runnable
$ docker image list --format '{{truncate .Repository 4}} {{truncate .ID 5}}'
alpi 52914
alpi 294b6
busy fd7dc
busy bdf57
busy 73aaf
```

`pad .Repository 5 10` and `truncate .Repository 4` from the docs, and `truncate .ID 5`. The placeholders of `docker images`:

```console runnable
$ docker images --format json | head -1
{"Containers":"0","CreatedAt":"2026-09-17 20:37:30 +0000 UTC","CreatedSince":"2 weeks ago","Digest":"\u003cnone\u003e","ID":"5291449c3df7","Repository":"alpine","SharedSize":"N/A","Size":"13.4MB","Tag":"3.22","UniqueSize":"N/A"}
```

`Containers`, `CreatedAt`, `CreatedSince`, `Digest`, `ID`, `Repository`, `SharedSize`, `Size`, `Tag` and `UniqueSize`.

```quiz
id: json-size
question: "`docker ps --format json` shows `\"Size\":\"0B\"` for a container that wrote files. Why?"
options:
  - "The container's writes are in a volume"
  - text: "The CLI asks the daemon for sizes only when the template uses `.Size`, and the word `json` isn't checked as a template; `{{json .}}` or `-s` would ask"
    correct: true
  - "JSON output never includes sizes"
  - "Sizes are only computed for stopped containers"
explain: "The query string showed `size=1` for `{{json .}}`, `{{.Size}}` and `-s`, and not for `--format json`."
```

```quiz
id: table-header
question: "`docker ps --format 'table {{upper .Names}}\\t{{.Label \"com.example.team\"}}'` prints which header?"
options:
  - "`NAMES` and `COM.EXAMPLE.TEAM`"
  - text: "`NAMES` and `team`"
    correct: true
  - "`names` and `LABEL`"
  - "No header: functions turn it off"
explain: "Headers skip `upper` and the other text functions, and `.Label` on the header map keeps the last part after a dot."
```

```command
id: ps-table-cmd
question: List running containers as a table with the columns NAMES and STATUS, in that order.
accept:
  - docker ps --format 'table {{.Names}}\t{{.Status}}'
  - docker ps --format "table {{.Names}}\t{{.Status}}"
  - docker container ls --format 'table {{.Names}}\t{{.Status}}'
  - docker container ps --format 'table {{.Names}}\t{{.Status}}'
  - docker container list --format 'table {{.Names}}\t{{.Status}}'
pattern: '^docker (ps|container (ls|ps|list)) --format[ =](''|")table \{\{ ?\.Names ?\}\}\\t\{\{ ?\.Status ?\}\}(''|")$'
```

## Filters

"You can use the `--filter` flag to scope your commands. When filtering, the commands only include entries that match the pattern you specify" (from the docs). The daemon does the filtering: the CLI sends the filters with the request, and only matching objects come back.

### How the CLI reads --filter

"The `--filter` flag expects a key-value pair separated by an operator. … The key represents the field that you want to filter on. The value is the pattern that the specified field must match. The operator can be either equals (`=`) or not equals (`!=`)" (from the docs). The CLI's side (from the source, `opts/opts.go`):

```go
// Set sets the value of the opt by parsing the command line value
func (o *FilterOpt) Set(value string) error {
	if value == "" {
		return nil
	}
	if !strings.Contains(value, "=") {
		return errors.New("bad format of filter (expected name=value)")
	}
	name, val, _ := strings.Cut(value, "=")

	// TODO(thaJeztah): these options should not be case-insensitive.
	name = strings.ToLower(strings.TrimSpace(name))
	val = strings.TrimSpace(val)
	o.filter.Add(name, val)
	return nil
}
```

The text is cut at the first `=`. The key is trimmed and lowercased, the value trimmed, and an empty `--filter ''` is ignored:

```console runnable
$ docker ps --filter name; echo exit $?
invalid argument "name" for "-f, --filter" flag: bad format of filter (expected name=value)

Usage:  docker ps [OPTIONS]

Run 'docker ps --help' for more information
exit 125
```

```console runnable
$ docker ps --filter 'NAME=api' --filter ' label = team=a ' --format '{{.Names}}'; docker ps --filter '' --format '{{.Names}}' | wc -l
api
6
```

`NAME=api` worked as `name=api`, and `' label = team=a '` as `label=team=a`. There is no separate `!=` operator in the CLI: `label!=foo` is cut at the `=` into the key `label!` and the value `foo`, and the daemon decides whether it knows a key called `label!`. On the wire, each key carries a set of values:

```console runnable
$ : > /home/learner/lab/tap.log; docker -H unix:///tmp/tap.sock ps --filter name=web --filter name=api --filter label=team=a --format '{{.Names}}' >/dev/null; grep containers /home/learner/lab/tap.log | sed 's/.*filters=//; s/ HTTP.*//' | python3 -c 'import sys,urllib.parse; print(urllib.parse.unquote(sys.stdin.read().strip()))'
{"label":{"team=a":true},"name":{"api":true,"web":true}}
```

`{"label":{"team=a":true},"name":{"api":true,"web":true}}`: two `name` values, one `label` value.

### Images by reference

The docs' example, with this node's images:

```console runnable
$ docker images --filter reference=alpine
IMAGE           ID             DISK USAGE   CONTENT SIZE   EXTRA
alpine:3.22     5291449c3df7       13.4MB         4.21MB
alpine:latest   294b683cb724       13.6MB         4.28MB
```

```console runnable
$ docker images --filter reference=alpine:latest --filter=reference=busybox
IMAGE            ID             DISK USAGE   CONTENT SIZE   EXTRA
alpine:latest    294b683cb724       13.6MB         4.28MB
busybox:1.36     73aaf090f3d8       6.14MB          1.9MB
busybox:1.37     bdf57e528e45       6.14MB          1.9MB
busybox:latest   fd7dc98638c8       6.22MB         1.92MB   U
```

"The following example shows how to print all images that match `alpine:latest` or `busybox` - a logical `OR`" (from the docs). `reference=busybox` matched every `busybox` tag. The value is a pattern:

```console runnable
$ docker images --filter 'reference=busybox:1.*'; docker images --filter 'reference=*:latest' --format '{{.Repository}}:{{.Tag}}'; docker images --filter 'reference=busy' --format '{{.Repository}}:{{.Tag}}'; echo end
IMAGE          ID             DISK USAGE   CONTENT SIZE   EXTRA
busybox:1.36   73aaf090f3d8       6.14MB          1.9MB
busybox:1.37   bdf57e528e45       6.14MB          1.9MB
alpine:latest
busybox:latest
end
```

`busybox:1.*` matched `1.36` and `1.37`, `*:latest` every `latest`. `busy` matched nothing: a pattern must match the whole name, unlike `name=` below.

### Same key OR, different keys AND

"Some filters expect an exact match. Others handle partial matches. Some filters let you use regular expressions" (from the docs). Containers to filter:

```console runnable
$ docker ps -a --format 'table {{.Names}}\t{{.State}}\t{{.Labels}}'
NAMES     STATE     LABELS
job       exited    team=b
api       running   team=a,tier=back
myweb2    running   team=b,tier=front
web       running   team=a,tier=front
bare      running
same      running
probe     running   com.example.team=shop,tier=web
```

The daemon's matching functions (from the source, `daemon/internal/filters/parse.go`):

```go
func (args Args) Match(field, source string) bool {
	if args.ExactMatch(field, source) {
		return true
	}

	fieldValues := args.fields[field]
	for name2match := range fieldValues {
		match, err := regexp.MatchString(name2match, source)
		if err != nil {
			continue
		}
		if match {
			return true
		}
	}
	return false
}
```

```go
func (args Args) ExactMatch(key, source string) bool {
	fieldValues := args.fields[key]
	// do not filter if there is no filter set or cannot determine filter
	if len(fieldValues) == 0 {
		return true
	}

	// try to match full name value to avoid O(N) regular expression matching
	return fieldValues[source]
}
```

`Match` tries each value as a regular expression, without anchors: a match anywhere in the text counts, and a value that isn't a valid expression is skipped.

```console runnable
$ docker ps --filter name=web --format '{{.Names}}'
myweb2
web
```

```console runnable
$ docker ps --filter name=web --filter name=api --format '{{.Names}}'
api
myweb2
web
```

`name=web` matched `myweb2` too. Two `name` values: either one. `^` and `$` anchor it, `.` is any character:

```console runnable
$ docker ps --filter 'name=^web$' --format '{{.Names}}'; docker ps --filter 'name=^/web$' --format '{{.Names}}'; docker ps --filter 'name=w.b' --format '{{.Names}}'
web
web
myweb2
web
```

The daemon tries the name with and without its `/`, so `^/web$` works too. An invalid expression:

```console runnable
$ docker ps --filter 'name=[' --format '{{.Names}}'; echo exit $?
exit 0
```

`name=[` listed nothing, with status 0: no error.

```console runnable
$ docker ps --filter label=tier=front --filter name=web --format '{{.Names}}'
myweb2
web
```

`label` and `name`, two keys: both must match. `label` is the exception to "same key, OR":

```go
func (args Args) MatchKVList(key string, sources map[string]string) bool {
	fieldValues := args.fields[key]

	// do not filter if there is no filter set or cannot determine filter
	if len(fieldValues) == 0 {
		return true
	}

	if len(sources) == 0 {
		return false
	}

	for value := range fieldValues {
		testK, testV, hasValue := strings.Cut(value, "=")

		v, ok := sources[testK]
		if !ok {
			return false
		}
		if hasValue && testV != v {
			return false
		}
	}

	return true
}
```

`MatchKVList` returns `false` as soon as **one** `label` value doesn't match: several `label` values must all match.

```console runnable
$ docker ps --filter label=team=a --filter label=team=b --format '{{.Names}}'; echo none above; docker ps --filter label=team=a --filter label=tier=front --format '{{.Names}}'; docker ps --filter label=team --filter label=tier --format '{{.Names}}'
none above
web
api
myweb2
web
```

`label=team=a` and `label=team=b` listed nothing: no container has both. `label=team=a` and `label=tier=front` listed `web`. `label=team` and `label=tier`, keys without values, listed the containers that have both keys.

### The keys of docker ps

```console runnable
$ docker ps -a --filter status=exited --filter status=running --format '{{.Names}} {{.State}}'; docker ps --filter status=exited --format '{{.Names}} {{.State}}'; docker ps -a --filter exited=3 --format '{{.Names}} {{.Status}}'
job exited
api running
myweb2 running
web running
bare running
same running
probe running
job exited
job Exited (3) Less than a second ago
```

`status=exited` or `status=running`: both kinds. A `status` filter shows stopped containers without `-a`. `exited=3` matched the exit code.

```console runnable
$ docker ps --filter status=up; echo exit $?
Error response from daemon: invalid filter 'status=up': invalid value for state (up): must be one of created, running, paused, restarting, removing, exited, dead
exit 1
```

`status` values are checked first: one of `created`, `running`, `paused`, `restarting`, `removing`, `exited`, `dead`. IDs:

```console runnable
$ id=$(docker inspect -f '{{.Id}}' web); echo "substring ${id:20:4}:"; docker ps --filter id=${id:20:4} --format '{{.Names}}'; echo "prefix ${id:0:4}:"; docker ps --filter id=${id:0:4} --format '{{.Names}}'
substring 178f:
prefix 6959:
web
```

```console runnable
$ for c in 0 1 2 3 4 5 6 7 8 9 a b c d e f; do n=$(docker ps -q --no-trunc | grep -c ^$c); [ $n -gt 0 ] && echo "$c: $n containers start with it, the filter lists $(docker ps -q --filter id=$c | wc -l)"; done
2: 1 containers start with it, the filter lists 1
3: 1 containers start with it, the filter lists 1
6: 1 containers start with it, the filter lists 1
8: 2 containers start with it, the filter lists 0
a: 1 containers start with it, the filter lists 1
c: 1 containers start with it, the filter lists 1
```

`id` is a **prefix**: the four characters from the middle of `web`'s ID found nothing, its first four found it. One character shared by two containers found **neither** (`8: 2 containers start with it, the filter lists 0`): the daemon looks the prefix up in its index of IDs, and an ambiguous prefix is not found (from the source, `daemon/list.go`):

```go
	matches := make(map[string]bool)
	// find ID matches; errors represent "not found" and can be ignored
	for _, id := range ids {
		if fullID, err := daemon.containersReplica.GetByPrefix(id); err == nil {
			matches[fullID] = true
		}
	}
```

```console runnable
$ docker ps --filter ancestor=busybox --format '{{.Names}} {{.Image}}' | sort; echo; docker ps --filter ancestor=busybox:1.36 --format '{{.Names}} {{.Image}}'; docker ps --filter ancestor=nosuch --format '{{.Names}}'; echo exit $?
bare busybox
net busybox
probe busybox
same busybox
vol busybox
web busybox

old busybox:1.36
exit 0
```

`ancestor=busybox` matched the containers of `busybox`, which is `busybox:latest`, and not `old`, from `busybox:1.36`: the name is resolved to one image, and the containers of that image and of images built on it match. An image that doesn't exist matched nothing, with status 0.

```console runnable
$ docker ps --filter volume=probedata --format '{{.Names}}' | sort; docker ps --filter volume=/data --format '{{.Names}}' | sort; docker ps --filter volume=probe --format '{{.Names}}'; echo end
probe
vol
probe
vol
end
```

`volume` matches a volume name or a mount destination, exactly: `probe` isn't `probedata`.

```console runnable
$ nid=$(docker network inspect -f '{{.Id}}' backnet); docker ps --filter network=backnet --format '{{.Names}}'; docker ps --filter network=${nid:0:6} --format '{{.Names}}'; docker ps --filter network=back --format '{{.Names}}'; echo end
net
net
end
```

`network` matches a network name exactly, or the beginning of a network ID: `back` isn't a name, and isn't an ID prefix.

```console runnable
$ docker ps --format '{{.Names}}'; echo; docker ps --filter before=vol --format '{{.Names}}'; echo; docker ps --filter since=vol --format '{{.Names}}'; echo; docker ps --filter since=nosuch; echo exit $?
net
vol
old
web
bare
same
probe

old
web
bare
same
probe

net

Error response from daemon: No such container: nosuch
exit 1
```

Containers come newest first. `before=vol` lists the ones created before `vol`, `since=vol` the ones created after it; the name must exist.

```console runnable
$ docker ps --filter health=none --format '{{.Names}}' | wc -l; docker ps --filter health=healthy --format '{{.Names}}' | wc -l; docker ps --filter health=sick; echo exit $?
7
0
Error response from daemon: invalid filter 'health=sick': invalid value for health (sick): must be one of none, starting, healthy, unhealthy
exit 1
```

`health` is checked against `none`, `starting`, `healthy`, `unhealthy`; `none` means no healthcheck. With a healthcheck:

```console runnable
$ docker ps --filter health=healthy --format '{{.Names}}'; docker ps --filter health=none --format '{{.Names}}'
doc
probe
```

Every key `docker ps` accepts (from the source):

```go
var acceptedPsFilterTags = map[string]bool{
	"ancestor":   true,
	"annotation": true,
	"before":     true,
	"exited":     true,
	"id":         true,
	"isolation":  true,
	"label":      true,
	"name":       true,
	"status":     true,
	"health":     true,
	"since":      true,
	"volume":     true,
	"network":    true,
	"is-task":    true,
	"publish":    true,
	"expose":     true,
}
```

| Key | Matches | How |
|---|---|---|
| `name` | the name, with and without `/` | regular expression, anywhere in the name |
| `id` | the ID | prefix, unique |
| `label` | labels: `key` or `key=value` | exact; all `label` values must match |
| `annotation` | the container's annotations | like `label` |
| `status` | the state | one of the seven states |
| `exited` | the exit code of a container that ran and stopped | number |
| `health` | the health status | one of four |
| `ancestor` | the image, by name or ID, and images built on it | resolved to an image first |
| `before`, `since` | containers created before or after another | name or ID of that container |
| `volume` | a volume name or a mount destination | exact |
| `network` | a network name, or an ID prefix | exact or prefix |
| `publish`, `expose` | a published or container port, `80` or `80/tcp` | exact (*Port publishing in depth*) |
| `isolation` | `default`, `process`, `hyperv` | Windows |
| `is-task` | `true` or `false`: started by a swarm service | boolean |

### Unknown keys are errors

```console runnable
$ docker ps --filter foo=bar; echo exit $?; docker ps --filter label!=team=a; echo exit $?
Error response from daemon: invalid filter 'foo'
exit 1
Error response from daemon: invalid filter 'label!'
exit 1
```

`docker ps` refuses a key it doesn't know, status 1, and `label!` is one of them (from the source):

```go
func (args Args) Validate(accepted map[string]bool) error {
	for name := range args.fields {
		if !accepted[name] {
			return &invalidFilter{name, nil}
		}
	}
	return nil
}
```

`docker events` is different: it ignores unknown keys (*The events stream*). Each command has its own list of keys.

## Negated filters

"Some commands support negated filters on labels. Negated filters only consider results that don't match the specified patterns" (from the docs). The prune commands accept `label!` (from the source, `daemon/prune.go`):

```go
func matchLabels(pruneFilters filters.Args, labels map[string]string) bool {
	if !pruneFilters.MatchKVList("label", labels) {
		return false
	}
	// By default MatchKVList will return true if field (like 'label!') does not exist
	// So we have to add additional Contains("label!") check
	if pruneFilters.Contains("label!") {
		if pruneFilters.MatchKVList("label!", labels) {
			return false
		}
	}
	return true
}
```

"There's a catch in combining multiple negated label filters. Multiple negated filters create a single negative constraint - a logical `AND`" (from the docs). Four stopped containers:

```console runnable
$ docker ps -a --filter name=c- --format '{{.Names}} {{.Labels}}'
c-none
c-both bar=1,foo=1
c-bar bar=1
c-foo foo=1
```

The docs' command:

```console runnable
$ docker container prune -f --filter label!=foo --filter label!=bar; docker ps -a --filter name=c- --format '{{.Names}} {{.Labels}}'
Deleted Containers:
b4071cd1df74ec01e5f4db21ae53631867baa4bf05c7650fc667d7fdea9d98e5
e34851ebee75e4ff044b64dc9261b11f715fcb582b9632a7d5995274daaf28d2
5139fc2a93d38b819c7e08977d8df902f99ceeb3f5a193fb87076af938920ff8

Total reclaimed space: 12.29kB
c-both bar=1,foo=1
```

`label!=foo` and `label!=bar` kept only `c-both`. `MatchKVList("label!", …)` is true only when **all** the `label!` values match, so the containers excluded from pruning are those with both labels. `c-foo`, with only one of them, was pruned. The four again, with one negated filter:

```console runnable
$ docker container prune -f --filter label!=foo; docker ps -a --filter name=c- --format '{{.Names}} {{.Labels}}'
Deleted Containers:
9c28d6a0a603db241922a916a4715fb814cbf80ab95b0f7166834cda6c060d5b
3046ffdc7373a46a91a72346abad4a2f5451f1d81dfc0f00fe655ddb334d334f

Total reclaimed space: 8.192kB
c-both bar=1,foo=1
c-foo foo=1
```

`label!=foo` kept the two with `foo` and pruned `c-bar` and `c-none`. Plain `label` values, also ANDed:

```console runnable
$ docker container prune -f --filter label=foo --filter label=bar; docker ps -a --filter name=c- --format '{{.Names}} {{.Labels}}'
Deleted Containers:
c29a8a027ecef18a15b3dbc21f627014a171e070986a227074c6c10f1f139847

Total reclaimed space: 4.096kB
c-foo foo=1
```

`label=foo` and `label=bar` pruned only `c-both`, the one with both.

| Filters | Pruned | Kept |
|---|---|---|
| `label!=foo` | `c-bar`, `c-none` | `c-foo`, `c-both` |
| `label!=foo`, `label!=bar` | `c-foo`, `c-bar`, `c-none` | `c-both` |
| `label=foo`, `label=bar` | `c-both` | `c-foo`, `c-bar`, `c-none` |

The commands that take `--filter`, each with its own keys, from the docs' list: `docker config ls`, `docker container prune`, `docker image prune`, `docker image ls`, `docker network ls`, `docker network prune`, `docker node ls`, `docker node ps`, `docker plugin ls`, `docker container ls`, `docker search`, `docker secret ls`, `docker service ls`, `docker service ps`, `docker stack ps`, `docker system prune`, `docker volume ls`, `docker volume prune`. `docker events` has filters too.

```quiz
id: filter-logic
question: "What does `docker ps --filter label=team=a --filter label=team=b --filter status=running` list?"
options:
  - "Running containers labeled `team=a` or `team=b`"
  - text: "Nothing: every `label` value must match, and no container has both `team=a` and `team=b`"
    correct: true
  - "Every running container"
  - "An error: the filters conflict"
explain: "Repeating `name` or `status` is an OR, but `label` values are ANDed. For either team, run two commands, or list `--filter label=team` and check the value in `--format`."
```

```quiz
id: negated-and
question: "`docker container prune --filter label!=keep --filter label!=pinned` removes which stopped containers?"
options:
  - "Those with neither label"
  - text: "All except those that have both `keep` and `pinned`"
    correct: true
  - "Those with exactly one of the labels"
  - "None: two negated filters cancel out"
explain: "Several `label!` values form one condition: a container is spared only if it matches all of them."
```

```command
id: inspect-cmd
question: Print only the health status of the container `api` using a Go template.
accept:
  - docker inspect -f '{{.State.Health.Status}}' api
  - docker inspect --format '{{.State.Health.Status}}' api
  - docker container inspect -f '{{.State.Health.Status}}' api
  - docker inspect -f "{{.State.Health.Status}}" api
pattern: '^docker (container )?inspect (-f|--format)[ =](''|")\{\{ ?\.State\.Health\.Status ?\}\}(''|") api$'
```

```command
id: ps-exact-name
question: List the running container named exactly `web`, not `myweb2` or `webcache`, printing only its name.
accept:
  - docker ps --filter 'name=^web$' --format '{{.Names}}'
  - docker ps --filter "name=^web$" --format '{{.Names}}'
  - docker ps -f 'name=^web$' --format '{{.Names}}'
  - docker ps --format '{{.Names}}' --filter 'name=^web$'
  - docker container ls --filter 'name=^web$' --format '{{.Names}}'
pattern: '^docker (ps|container (ls|ps|list)) ((--filter|-f)[ =](''|")name=\^/?web\$(''|") --format[ =](''|")\{\{ ?\.Names ?\}\}(''|")|--format[ =](''|")\{\{ ?\.Names ?\}\}(''|") (--filter|-f)[ =](''|")name=\^/?web\$(''|"))$'
```

```mistakes
- **Parsing the default `docker ps` table with `awk`.** Columns shift with the content. Use `--format`.
- **Dotted access to keys with dots, dashes or a leading digit.** `.Config.Labels.com.example.team` prints `<no value>` without an error. Use `index`.
- **Mixing `.ID` and `.Id` in one template.** One is the Go name, the other the JSON key; no pass has both.
- **`\t` in `docker inspect -f`.** It stays two characters there; use `{{"\t"}}`. List commands turn it into a tab.
- **`--format json` for sizes.** It prints `0B` unless `-s` is given; `{{json .}}` asks for them.
- **Confusing `docker ps -f` (filter) with `docker inspect -f` (format).**
- **Expecting two `label` filters to mean OR.** Every `label` value must match.
- **`name=web` for one container.** It's a regular expression that matches `myweb2` too; use `name=^web$`.
- **A one-character `id=` filter.** A prefix shared by two containers matches neither.
- **`label!=` with `docker ps`.** Only the prune commands accept it; `docker ps` fails with `invalid filter 'label!'`.
- **Inspecting a name used by several objects without `--type`.** The container wins, then the image, the network and the volume.
```

## Practice

```task
id: web-report
title: A report of labeled containers
goal: |
  Run two `nginx:alpine` containers in the background labeled `tier=web`, named `web-a` and `web-b`, published on host ports **8122** and **8123**, and one `busybox` container `batch` (`sleep 1d`) labeled `tier=jobs`. Then write the **names and ports** of the running `tier=web` containers, one per line as `NAME PORTS`, sorted by name, into `~/lab/m09/web.txt`.
hints:
  - "`docker ps --filter label=tier=web --format '{{.Names}} {{.Ports}}' | sort`"
setup: |
  mkdir -p /home/learner/lab/m09
  docker rm -f web-a web-b batch >/dev/null 2>&1
  rm -f /home/learner/lab/m09/web.txt
checks:
  - name: web.txt lists exactly web-a and web-b with their ports
    run: sed -E 's/, \[::\]:[0-9]+->80\/tcp//' /home/learner/lab/m09/web.txt
    expect: |-
      web-a 0.0.0.0:8122->80/tcp
      web-b 0.0.0.0:8123->80/tcp
  - name: batch is running with tier=jobs
    run: docker ps --filter label=tier=jobs --format '{{.Names}}'
    expect: batch
solution: |
  mkdir -p /home/learner/lab/m09
  docker run -d --name web-a -l tier=web -p 8122:80 nginx:alpine
  docker run -d --name web-b -l tier=web -p 8123:80 nginx:alpine
  docker run -d --name batch -l tier=jobs busybox sleep 1d
  docker ps --filter label=tier=web --format '{{.Names}} {{.Ports}}' | sort > /home/learner/lab/m09/web.txt
```

```task
id: same-name
title: Three objects, one name
goal: |
  The button below creates a container, a network and a volume, all named `data`. Write the **volume's** mount point into `~/lab/m09/mount.txt` and the **network's** subnet into `~/lab/m09/subnet.txt`, one value each and nothing else.
hints:
  - "`docker inspect data` alone finds the container."
  - "`--type volume`, or `docker volume inspect`, with `{{.Mountpoint}}`."
  - "The subnet is in `.IPAM.Config`, a list: `{{range .IPAM.Config}}{{.Subnet}}{{end}}`."
setup: |
  mkdir -p /home/learner/lab/m09
  rm -f /home/learner/lab/m09/mount.txt /home/learner/lab/m09/subnet.txt
  docker rm -f data >/dev/null 2>&1
  docker network rm data >/dev/null 2>&1
  docker volume rm data >/dev/null 2>&1
  docker volume create data >/dev/null
  docker network create --subnet 10.77.0.0/24 data >/dev/null
  docker run -d --name data busybox sleep 1d >/dev/null
checks:
  - name: mount.txt holds the volume's mount point
    run: test "$(cat /home/learner/lab/m09/mount.txt)" = "$(docker volume inspect -f '{{.Mountpoint}}' data)" && echo same
    expect: same
  - name: subnet.txt holds the network's subnet
    run: cat /home/learner/lab/m09/subnet.txt
    expect: 10.77.0.0/24
solution: |
  docker inspect --type volume -f '{{.Mountpoint}}' data > /home/learner/lab/m09/mount.txt
  docker inspect --type network -f '{{range .IPAM.Config}}{{.Subnet}}{{end}}' data > /home/learner/lab/m09/subnet.txt
```

```task
id: prune-pair
title: Prune all but the pinned pairs
goal: |
  The button below creates four stopped containers, `k-none`, `k-keep` (label `keep`), `k-pin` (label `pinned`) and `k-both` (both labels), and a running one, `k-run`. With **one** `docker container prune` command, remove every stopped container except those that have **both** labels.
hints:
  - "`label!=` is a negated filter, and several of them form one condition."
setup: |
  docker rm -f k-none k-keep k-pin k-both k-run >/dev/null 2>&1
  docker create --name k-none busybox >/dev/null
  docker create --name k-keep -l keep=yes busybox >/dev/null
  docker create --name k-pin -l pinned=yes busybox >/dev/null
  docker create --name k-both -l keep=yes -l pinned=yes busybox >/dev/null
  docker run -d --name k-run busybox sleep 1d >/dev/null
checks:
  - name: Only k-both and the running k-run are left
    run: docker ps -a --filter 'name=^k-' --format '{{.Names}}' | sort | paste -sd ' '
    expect: k-both k-run
solution: |
  docker container prune -f --filter label!=keep --filter label!=pinned
```

```exercise
id: describe
title: Describe a container in one line
prompt: |
  Write `describe.sh NAME`, printing `NAME STATUS IMAGE` for the container given as the first argument, without the leading `/` of `.Name`. For a stopped container the status is `exited`. For a container that does not exist, print `NAME missing` and exit with code 1.

  The checker runs it against a running nginx, a stopped busybox and a name that does not exist.
file: /home/learner/lab/m09/describe.sh
lang: shell
starter: |
  #!/bin/sh
  # usage: describe.sh NAME
lint:
  - name: Uses docker inspect with a template
    match: 'docker (container )?inspect (-f|--format)'
before: |
  docker rm -f probe-run probe-stop >/dev/null 2>&1
  docker run -d --name probe-run nginx:alpine >/dev/null
  docker create --name probe-stop busybox true >/dev/null && docker start -a probe-stop >/dev/null
checks:
  - name: A running container
    run: sh /home/learner/lab/m09/describe.sh probe-run
    expect: probe-run running nginx:alpine
  - name: A stopped container
    run: sh /home/learner/lab/m09/describe.sh probe-stop
    expect: probe-stop exited busybox
  - name: A missing container, exit code 1
    run: sh /home/learner/lab/m09/describe.sh nosuch; echo "exit $?"
    expect: |-
      nosuch missing
      exit 1
solution: |
  #!/bin/sh
  # usage: describe.sh NAME
  out=$(docker container inspect -f '{{slice .Name 1}} {{.State.Status}} {{.Config.Image}}' "$1" 2>/dev/null) || { echo "$1 missing"; exit 1; }
  echo "$out"
```
