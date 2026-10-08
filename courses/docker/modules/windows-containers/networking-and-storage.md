---
id: networking-and-storage
title: Networks, storage and domain identity
summary: "A Windows container plugs a virtual adapter into a Hyper-V switch that the Host Network Service creates, and its disk is a scratch space on NTFS. Learn the default nat network and WinNAT, the five network drivers and when each fits, their windowsshim options, what Windows does not support, the default firewall rules for each isolation mode, and the fixes for common network errors. Then the storage side: the 20 GB virtual C: drive, bind mount rules and permissions, SMB global mappings and named volumes. Last, how a container that cannot join a domain still signs in to Active Directory with a gMSA and a credential spec, in docker run, Compose and a swarm stack, with what a Linux Engine does with each."
minutes: 22
sandbox: none
objectives:
  - Describe the vSwitch, WinNAT and HNS pieces behind a Windows container's network
  - Pick among the nat, transparent, overlay, l2bridge and l2tunnel drivers, and set their windowsshim options
  - "Size a container's C: drive, and write bind mounts and volumes that follow the Windows rules"
  - Run a container as a gMSA with a credential spec from docker run, Compose or a stack file
sources:
  - title: Windows container networking
    url: https://learn.microsoft.com/en-us/virtualization/windowscontainers/container-networking/architecture
  - title: Windows container network drivers
    url: https://learn.microsoft.com/en-us/virtualization/windowscontainers/container-networking/network-drivers-topologies
  - title: Advanced network options in Windows
    url: https://learn.microsoft.com/en-us/virtualization/windowscontainers/container-networking/advanced
  - title: Network isolation and security
    url: https://learn.microsoft.com/en-us/virtualization/windowscontainers/container-networking/network-isolation-security
  - title: Container storage overview
    url: https://learn.microsoft.com/en-us/virtualization/windowscontainers/manage-containers/container-storage
  - title: Persistent storage in containers
    url: https://learn.microsoft.com/en-us/virtualization/windowscontainers/manage-containers/persistent-storage
  - title: Create gMSAs for Windows containers
    url: https://learn.microsoft.com/en-us/virtualization/windowscontainers/manage-containers/manage-serviceaccounts
  - title: Run a container with a gMSA
    url: https://learn.microsoft.com/en-us/virtualization/windowscontainers/manage-containers/gmsa-run-container
  - title: docker container run
    url: https://docs.docker.com/reference/cli/docker/container/run/
  - title: dockerd
    url: https://docs.docker.com/reference/cli/dockerd/
  - title: Compose services, credential_spec
    url: https://docs.docker.com/reference/compose-file/services/#credential_spec
  - title: docker service create
    url: https://docs.docker.com/reference/cli/docker/service/create/
resources:
  - title: HNS PowerShell helper module
    url: https://www.powershellgallery.com/packages/HNS
    kind: tool
    note: "Cmdlets that read and change the Host Network Service's networks, endpoints and policies."
  - title: CredentialSpec PowerShell module
    url: https://aka.ms/credspec
    kind: tool
    note: "New-CredentialSpec and Get-CredentialSpec, which write and list the JSON files Docker reads."
  - title: Configure your app to use a gMSA
    url: https://learn.microsoft.com/en-us/virtualization/windowscontainers/manage-containers/gmsa-configure-app
    kind: docs
    note: "Running IIS app pools, services and console apps as Network Service so they use the gMSA."
---

## A virtual adapter on a virtual switch

Microsoft's networking page starts from the Hyper-V model (from Microsoft's docs): "Windows containers function similarly to virtual machines in regards to networking. Each container has a virtual network adapter (vNIC) which is connected to a Hyper-V virtual switch (vSwitch). Windows supports five different networking drivers or modes which can be created through Docker: *nat*, *overlay*, *transparent*, *l2bridge*, and *l2tunnel*."

A virtual switch comes in two kinds. The page defines them: an **internal** vSwitch "isn't directly connected to a network adapter on the container host", and an **external** vSwitch "is directly connected to a network adapter on the container host". A container on an internal switch reaches the outside through NAT; a container on an external switch sits on the physical network itself.

```diagram windows-networks
```

### The default network: nat

"The first time Docker Engine runs, it creates a default NAT network, 'nat', which uses an internal vSwitch and a Windows component named `WinNAT`." (from Microsoft's docs). It is to Windows what the `bridge` network is to Linux: "Any containers that are run on Windows without any flags or arguments to implement specific network configurations will be attached to the default 'nat' network, and automatically assigned an IP address from the 'nat' network's internal prefix IP range. The default internal IP prefix used for 'nat' is 172.16.0.0/16."

The same ideas have different names on each side:

| | Linux Engine | Windows Engine |
| --- | --- | --- |
| Default network | `bridge`, driver `bridge` | `nat`, driver `nat` |
| Default subnet | `172.17.0.0/16` | `172.16.0.0/16` |
| The switch | the `docker0` Linux bridge | an internal Hyper-V vSwitch |
| Outbound NAT and `-p` | iptables or nftables rules | WinNAT rules plus Windows Firewall ALLOW rules |
| Per-container stack | a network namespace | a network compartment |
| Who builds it | dockerd's network drivers | the Host Network Service, called by dockerd's Windows drivers |

Two daemon settings change the default network. The `dockerd` reference's list of Windows `daemon.json` options, in `%programdata%\docker\config\daemon.json`, includes `"fixed-cidr": ""` and `"bridge": ""`. Microsoft's network drivers page says "It is possible to customize the subnet used by the default 'nat' network via the `fixed-cidr` setting", and its daemon page shows how to skip the network entirely (from Microsoft's docs):

```json
{
    "bridge" : "none"
}
```

With `"bridge": "none"`, the Engine starts without a default nat network, and every container must be given a network.

Any external vSwitch that already exists on the host, made in Hyper-V Manager or PowerShell, also shows up: such switches "will also be available to Docker using the *transparent* network driver and can be seen when you run the `docker network ls` command." (from Microsoft's docs).

## The Host Network Service

dockerd on Windows does not build networks itself. From Microsoft's docs: "The Host Networking Service (HNS) and the Host Compute Service (HCS) work together to create containers and attach endpoints to a network." The page lists what HNS does at each step:

- **Network creation:** "HNS creates a Hyper-V virtual switch for each network" and "creates NAT and IP pools as required".
- **Endpoint creation:** "HNS creates network namespace per container endpoint", "HNS/HCS places v(m)NIC inside network namespace", "HNS creates (vSwitch) ports", and "HNS assigns IP address, DNS information, routes, etc. (subject to networking mode) to the endpoint".
- **Policy creation:** "For the default network address translation (NAT) network, HNS creates the WinNAT port forwarding rules and mappings with the corresponding Windows Firewall ALLOW rules." For every other driver, "HNS utilizes the Virtual Filtering Platform (VFP) for policy creation which includes load balancing, ACLs, and encapsulation."

So a `docker run -p 8080:80` on the nat network becomes a WinNAT port mapping and a firewall rule that HNS writes, where a Linux Engine writes a DNAT rule and a filter rule. VFP is the programmable switch extension that the other drivers use; Microsoft warns that its diagnostic tool, `vfpctrl.exe`, "should be used by Administrators only under the direction of Microsoft Support."

Each endpoint lands in its own network namespace, which Windows calls a compartment. From Microsoft's docs: "The management host virtual network adapter and host network stack are located in the default network namespace." To list the compartments, run this PowerShell cmdlet on the host:

```text
Get-NetCompartment
```

The HNS PowerShell helper module in this lesson's resources reads the networks, endpoints and policies HNS keeps.

## The five drivers

`docker network create -d <driver> <name>` makes a user-defined network, as on Linux, with Windows drivers.

### nat

"Containers attached to a network created with the 'nat' driver will be connected to an *internal* Hyper-V switch and receive an IP address from the user-specified (`--subnet`) IP prefix. Port forwarding / mapping from the container host to container endpoints is supported." (from Microsoft's docs). The page's example (from Microsoft's docs):

```text
docker network create -d "nat" --subnet "10.244.0.0/24" my_nat
```

- `-d "nat"` picks the driver.
- `--subnet "10.244.0.0/24"` is the range HNS hands addresses out from.
- `my_nat` is the network's name for Docker.

The page adds: "NAT networks created on Windows Server 2019 (or above) are no longer persisted after reboot." A script or orchestrator that relies on a custom nat network must create it again after the host restarts; the default `nat` network is recreated by the Engine each time it starts.

### transparent

"Containers attached to a network created with the 'transparent' driver will be directly connected to the physical network through an *external* Hyper-V switch. IPs from the physical network can be assigned statically (requires user-specified `--subnet` option) or dynamically using an external DHCP server." (from Microsoft's docs). The page's example sets a subnet, gateway, DNS server and VLAN (from Microsoft's docs):

```text
docker network create -d "transparent" --subnet 10.244.0.0/24 --gateway 10.244.0.1 -o com.docker.network.windowsshim.vlanid=7 -o com.docker.network.windowsshim.dnsservers="10.244.0.7" my_transparent
```

- `--subnet 10.244.0.0/24` and `--gateway 10.244.0.1` must be the physical network's own subnet and gateway, since the container sits on that network.
- `-o com.docker.network.windowsshim.vlanid=7` tags the containers' ports with VLAN 7.
- `-o com.docker.network.windowsshim.dnsservers="10.244.0.7"` gives the containers that DNS server.

A container on it gets a static address with `--ip`, as in the advanced page's example (from Microsoft's docs):

```text
C:\> docker network create -d transparent --subnet=10.123.174.0/23 --gateway=10.123.174.1 MyTransparentNet
C:\> docker run -it --network=MyTransparentNet --ip=10.123.174.105 windowsservercore cmd
```

The driver has a condition when the host is a VM: "When this mode is used in a virtualization scenario (container host is a VM) _MAC address spoofing is required_", and for that reason "connecting your container hosts over a transparent network is not supported on Azure VMs." (from Microsoft's docs).

### overlay

The overlay driver spans hosts: "containers attached to an overlay network can communicate with other containers attached to the same network across multiple container hosts. … The overlay network driver uses VXLAN encapsulation" (from Microsoft's docs). It is the driver Swarm uses. The page's example (from Microsoft's docs):

```text
docker network create -d "overlay" --attachable --subnet "10.244.0.0/24" -o com.docker.network.windowsshim.dnsservers="168.63.129.16" -o com.docker.network.driver.overlay.vxlanid_list="4096" my_overlay
```

- `--attachable` lets standalone `docker run` containers join, not only swarm services, as on Linux.
- `-o com.docker.network.driver.overlay.vxlanid_list="4096"` sets the VXLAN ID, which the page calls the VSID.
- `168.63.129.16` is Azure's DNS address in the example; use your own DNS server elsewhere.

One note changes how you debug it: "On Windows Server 2019 and above, overlay networks created by Docker Swarm leverage VFP NAT rules for outbound connectivity. This means that a given container receives 1 IP address. It also means that ICMP-based tools such as `ping` or `Test-NetConnection` should be configured using their TCP/UDP options in debugging situations." (from Microsoft's docs). A failed ping from such a container proves nothing; test a TCP port instead.

### l2bridge

"Containers attached to a network created with the 'l2bridge' driver will be connected to the physical network through an *external* Hyper-V switch. In l2bridge, container network traffic will have the same MAC address as the host due to Layer-2 address translation (MAC re-write) operation on ingress and egress." (from Microsoft's docs). Physical switches then learn one MAC address per host instead of one per short-lived container. The network either uses the host's own subnet, or a new subnet, in which case "users will need to add a endpoint on the host network compartment that acts as a gateway and configure routing capabilities for the designated prefix." It is created like transparent (from Microsoft's docs):

```text
docker network create -d "l2bridge" --subnet 10.244.0.0/24 --gateway 10.244.0.1 -o com.docker.network.windowsshim.vlanid=7 -o com.docker.network.windowsshim.dnsservers="10.244.0.7" my_l2bridge
```

Two l2bridge rules from the advanced page: "Only static IP assignment is supported with container networks created using the l2bridge driver", and by default its containers "do not have an HNS OutboundNAT policy applied, resulting in containers being unable to reach the outside world" until you set `enable_outboundnat`, shown below.

### l2tunnel

"Creation is identical to l2bridge, however _this driver should only be used in a Microsoft Cloud Stack (Azure)_." All container traffic goes to the virtualization host, where Azure's SDN policies, such as Network Security Groups, apply. (from Microsoft's docs)

### Choosing one

Microsoft's topology table, cut to its first two columns and the multi-host column (from Microsoft's docs):

| Driver | Typical uses | Container to container across hosts |
| --- | --- | --- |
| nat (default) | "Good for Developers" | "Not directly supported: requires exposing ports through host" |
| transparent | "Good for Developers or small deployments" | "Routed through container host with direct access to (physical) network adapter" |
| overlay | "Good for multi-node; required for Docker Swarm, available in Kubernetes" | "Same/Cross Subnet: Network traffic is encapsulated using VXLAN and routed through Mgmt vNIC" |
| l2bridge | "Used for Kubernetes and Microsoft SDN" | "Same Subnet: Bridged connection", "Cross Subnet: routed through Mgmt vNIC on WSv1809 and above" |
| l2tunnel | "Azure only" | "Hair-pinned to physical host's Hyper-V virtual switch to where policy is applied" |

Who hands out addresses differs too. The page's IPAM table: nat and l2bridge get "Dynamic IP allocation and assignment by Host Networking Service (HNS)", transparent gets "Static or dynamic (using external DHCP server)" addresses from the host's network, overlay gets "Dynamic IP allocation from Docker Engine Swarm Mode managed prefixes and assignment through HNS", and l2tunnel gets them "from plugin".

And name resolution: the page's service discovery table gives local discovery, finding other containers by name on the same host, to `nat` and `overlay`, none to `transparent`, and to `l2bridge` only "with kube-dns" (from Microsoft's docs).

## Driver options

Windows drivers take options under `com.docker.network.windowsshim.`, passed with `-o` to `docker network create`. The advanced page lists them (from Microsoft's docs):

| Option | Applies to | What it sets |
| --- | --- | --- |
| `interface=<adapter name>` | all but nat | the physical adapter the external vSwitch binds to; several, separated by commas, for Switch Embedded Teaming |
| `vlanid=<id>` | transparent, l2bridge | VLAN isolation for every endpoint on the network |
| `enable_outboundnat=<true\|false>` | l2bridge | applies the OutboundNAT policy so containers reach the outside |
| `outboundnat_exceptions=<cidr>` | l2bridge | destinations that are not NATed, such as other containers |
| `networkname=<name>` | all | the name HNS gives the network, which otherwise differs from Docker's |
| `dnssuffix=<suffix>` | all | the DNS suffix of the network |
| `dnsservers=<ip,ip>` | all | the DNS servers of the network |

Three of the page's examples (from Microsoft's docs):

```text
C:\> docker network create -d transparent -o com.docker.network.windowsshim.interface="Ethernet 2" TransparentNet2
C:\> docker network create -d l2bridge -o com.docker.network.windowsshim.enable_outboundnat=true -o com.docker.network.windowsshim.outboundnat_exceptions=10.244.10.0/24
C:\> docker network create -d transparent -o com.docker.network.windowsshim.dnssuffix=abc.com -o com.docker.network.windowsshim.dnsservers=4.4.4.4,8.8.8.8 MyTransparentNetwork
```

The value of `interface` is the adapter's **Name** column in PowerShell's `Get-NetAdapter`. For VLANs, the page adds: "Ensure that your host network adapter (physical) is in trunk mode to enable all tagged traffic to be processed by the vSwitch with the vNIC (container endpoint) port in access mode on the correct VLAN." Note the second example is copied as the page prints it, with no network name at the end; `docker network create` needs one.

### The same commands on a Linux Engine

On this course's Linux nodes, none of the Windows drivers exist:

```console
$ docker network create -d nat natnet
Error response from daemon: plugin "nat" not found
$ docker network create -d transparent tnet
Error response from daemon: plugin "transparent" not found
$ docker network create -d l2bridge l2net
Error response from daemon: plugin "l2bridge" not found
```

Each exits with code 1. The Engine looks for a built-in driver of that name, finds none, and then looks for a network plugin, which is why the message says `plugin`. A Windows option with the default `bridge` driver is worse, because it is accepted:

```console
$ docker network create -o com.docker.network.windowsshim.vlanid=7 vnet
90765baa99cfff12f1b9d7133b7ecaf11491eceaa245b8cdf36a13c65023fc50
$ docker network inspect vnet --format '{{.Driver}} {{json .Options}}'
bridge {"com.docker.network.windowsshim.vlanid":"7"}
```

The bridge driver ignores option keys it does not know, and the network keeps the option as a label that does nothing. No VLAN was set. A typo in an option name fails the same silent way on either OS, so read `docker network inspect` after creating a network with options.

## What Windows does not support

Microsoft's architecture page lists the gaps (from Microsoft's docs):

- IPv6 is partial. From Windows Server 2022, "Containers attached to l2bridge networks support the IPv6 stack", and containers on transparent networks can use self-assigned IPv6 addresses without HNS services. "Windows containers attached to NAT and overlay networks do not support communicating over the IPv6 stack."
- "Encrypted container communication via IPsec."
- "Host mode networking."
- "Networking on virtualized Azure infrastructure via the transparent network driver."

And the flags that go with them:

| Command | Unsupported options |
| --- | --- |
| `docker run` | `--ip6`, `--dns-option` |
| `docker network create` | `--aux-address`, `--internal`, `--ip-range`, `--ipam-driver`, `--ipam-opt`, `--ipv6`, `--opt encrypted` |

No `--network host` means a Windows container always has its own IP stack. No `--internal` means Docker cannot make a network without outside access for you. No `--opt encrypted` means a Windows overlay network carries VXLAN in the clear, so a mixed swarm that needs encryption must get it from the application, for example TLS.

## Firewall rules by isolation

Which firewall filters a container's traffic depends on its isolation mode (from Microsoft's docs). Process-isolated containers, which the page calls Windows Server containers, use "the Windows hosts' firewall (enlightened with network namespaces) as well as VFP", with these defaults:

- "Default Outbound: ALLOW ALL"
- "Default Inbound: ALLOW ALL (TCP, UDP, ICMP, IGMP) unsolicited network traffic", and "DENY ALL other network traffic not from these protocols"

Hyper-V isolated containers "have their own isolated kernel, and therefore, run their own instance of Windows Firewall", with "Default ALLOW ALL in both Windows Firewall (running in the utility VM) and VFP."

Changing those defaults happens in different places for each driver: Windows Firewall for process isolation on transparent and nat, both Windows Firewall and VFP for l2bridge, l2tunnel and overlay, and VFP alone for Hyper-V isolation on those three. For Hyper-V isolation on transparent and nat, the page says "currently you can't reconfigure the default port ACLs".

## When the network fails

The advanced page collects the common problems (from Microsoft's docs).

**IPv6 disabled on the host.** HNS requires it. With IPv6 off, creating any container fails like this:

```text
docker: Error response from daemon: container e15d99c06e312302f4d23747f2dfda4b11b92d488e8c5b53ab5e4331fd80636d encountered an error during CreateContainer: failure in a Windows system call: Element not found.
```

The page's workaround removes the registry value that disables IPv6:

```text
C:\> reg delete HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Services\Tcpip6\Parameters  /v DisabledComponents  /f
```

**DHCP on a host that is a VM.** "If the container host is virtualized, and you wish to use DHCP for IP assignment, you must enable MACAddressSpoofing on the virtual machine's network adapter. Otherwise, the Hyper-V host will block network traffic from the containers in the VM with multiple MAC addresses." On the Hyper-V host that runs the container host VM:

```console
PS C:\> Get-VMNetworkAdapter -VMName ContainerHostVM | Set-VMNetworkAdapter -MacAddressSpoofing On
```

On VMware, the page says to enable promiscuous mode instead.

**A second transparent network.** Each network on an external vSwitch "requires its own network adapter", so the second one needs `-o com.docker.network.windowsshim.interface=<INTERFACE NAME>` naming a free adapter.

**A vSwitch Docker cannot see.** A switch created in Hyper-V Manager or PowerShell while the Engine was running is not visible to Docker, which then tries to make its own switch on the same adapter and fails. The page's three ways out: delete the out-of-band switch, bind the new network to another adapter with `interface`, or restart both services so Docker sees the switch:

```console
PS C:\> restart-service hns
PS C:\> restart-service docker
```

**Static addresses on a running container.** "Static IP assignment is performed directly on the container's network adapter and must only be performed when the container is in a STOPPED state." (Windows Server 2016 did not support changing a running container's network stack.)

## Compose networks on Windows

Microsoft's page shows a Compose file that makes the existing `nat` network every service's default (from Microsoft's docs):

```yaml
networks:
 default:
  external:
   name: "nat"
```

That `external.name` form is old. Compose v5.5.1 still reads it, with a warning, on a Linux node:

```console
$ docker compose config
time="2026-09-29T00:09:28Z" level=warning msg="networks.default: external.name is deprecated. Please set name and external: true"
name: netw
services:
  web:
    image: alpine:3.22
    networks:
      default: null
networks:
  default:
    name: nat
    external: true
```

The output is the current form, which you should write instead:

```yaml
networks:
  default:
    name: nat
    external: true
```

`external: true` tells Compose not to create or remove the network, and `name: nat` is the Engine's name for it. On the Linux node, `docker compose up -d` then stops with `network nat declared as external, but could not be found` and exit code 1, since no `nat` network exists there. On a Windows Engine, the network always exists.

A project-owned network uses the driver instead, as the page's second example does (from Microsoft's docs):

```yaml
networks:
  default:
    driver: nat
    ipam:
      driver: default
      config:
      - subnet: 172.16.3.0/24
```

The page notes this subnet is inside the host's 172.16.0.0/16 NAT prefix because Windows Server 2016 required that; later versions do not.

## Storage: the scratch space and the layers

"Windows containers by default use ephemeral storage. All container I/O happens in a "scratch space" and each container gets their own scratch." Writes stay there and "do not escape to the host". (from Microsoft's docs). On Microsoft's storage page, "When a container instance is stopped, all changes that occurred in the scratch space are thrown away", which describes a container that is removed: the Engine keeps a stopped container's scratch space until `docker rm`, on Windows as on Linux, where it is the container's writable layer.

Image layers live in `C:\ProgramData\docker`, "split across the "image" and "windowsfilter" directories", and the location changes with the `data-root` setting in `daemon.json`. Microsoft's page calls it the `docker-root` configuration; the `dockerd` reference's Windows example names the key `"data-root"`. Two rules from the page: "Only NTFS is supported for layer storage. ReFS and cluster shared volumes (CSV) are not supported", and "You should not modify any files in the layer directories". The `dockerd` reference adds: "On Windows, the Docker daemon only supports the `windowsfilter` storage driver."

Inside, a container can use "most NTFS operations with the exception of transactions. This includes setting ACLs, and all ACLs are checked inside the container." (from Microsoft's docs). That is why the ACLs BuildKit wrote in the previous lesson matter: `ContainerUser` could run `pwsh.exe` only because the `Users` group had read and execute on it.

### The size of C:

"With the goal of maximizing application compatibility, the C: drive in a Windows container represents a virtual free size of 20GB." (from Microsoft's docs). Windows apps often check free space before they install or write, so the drive reports a fixed size. To change it for one container, the page's example:

```text
docker run --storage-opt "size=50GB" mcr.microsoft.com/windows/servercore:ltsc2019 cmd
```

or for every container, in `daemon.json`:

```json
"storage-opts": [
    "size=50GB"
  ]
```

The `dockerd` reference documents the same option for `windowsfilter`: `size` "Specifies the size to use when creating the sandbox which is used for containers. Defaults to 20G.", with `dockerd --storage-opt size=40G`. And the `docker run` reference sets a floor: "For the `windowsfilter`, `btrfs`, and `zfs` storage drivers, you cannot pass a size less than the Default BaseFS Size." So `size=10GB` fails where `size=50GB` works. Microsoft's page adds that the daemon setting also applies to `docker build`.

On this course's Linux node, which uses the containerd image store, the option is accepted and recorded, and nothing happens:

```console
$ docker create --name so --storage-opt size=50GB alpine:3.22 df -h /
$ docker inspect so --format '{{json .HostConfig.StorageOpt}}'
{"size":"50GB"}
$ docker start -a so
Filesystem                Size      Used Available Use% Mounted on
overlay                 223.6G     14.0G    198.2G   7% /
```

The container ID that `docker create` printed is not shown. The root filesystem is the node's whole 223.6G disk, not 50G. On Linux, the `docker run` reference says the size works for `overlay2` only when "the backing filesystem is `xfs` and mounted with the `pquota` mount option"; this node's snapshotter does not apply it at all.

## Bind mounts

"On Windows, you must specify the paths using Windows-style path semantics." The `docker run` reference's examples (from the docs):

```console
PS C:\> docker run -v c:\foo:c:\dest microsoft/nanoserver cmd /s /c type c:\dest\somefile.txt
Contents of file

PS C:\> docker run -v c:\foo:d: microsoft/nanoserver cmd /s /c type d:\somefile.txt
Contents of file
```

The second maps the host folder to a whole drive letter, `D:`, inside the container. The reference then lists five mounts that fail, because "the destination of a volume or bind mount inside the container must be one of: a non-existing or empty directory; or a drive other than `C:`. Further, the source of a bind mount must be a local directory, not a file." (from the docs):

```text
net use z: \\remotemachine\share
docker run -v z:\foo:c:\dest ...
docker run -v \\uncpath\to\directory:c:\dest ...
docker run -v c:\foo\somefile.txt:c:\dest ...
docker run -v c:\foo:c: ...
docker run -v c:\foo:c:\existing-directory-with-contents ...
```

In order, they fail because the source is a mapped network drive, a UNC path, or a file, and because the destination is the `C:` drive or a folder that already has files. On Linux, a bind mount may hide a non-empty directory and may mount a single file; on Windows neither works.

A Linux Engine cannot parse a Windows spec at all:

```console
$ docker run --rm -v 'c:\foo:c:\dest' alpine:3.22 true
docker: Error response from daemon: invalid volume specification: 'c:\foo:c:\dest'

Run 'docker run --help' for more information
```

The Linux parser splits the spec at every colon, gets four parts, `c`, `\foo`, `c` and `\dest`, where a spec has at most three, and exits with code 125.

### Who reads the files

"The permission model used for bind mounts varies based on the isolation level for your container." (from Microsoft's docs):

- **Hyper-V isolation:** "Files are accessed on the host using the `LocalSystem` account. If you get access denied in the container, make sure `LocalSystem` has access to that directory on the host."
- **Process isolation:** the container's process identity is used, "meaning that file ACLs are honored": "ContainerAdministrator" on Windows Server Core and "ContainerUser" on Nano Server by default. "Since these identities only exist within the context of the container--not on the host where the files are stored--you should use a well-known security group such as `Authenticated Users` when configuring the ACLs to grant access to the containers."

The mode is a suffix, in the page's examples:

```text
docker run -v c:\ContainerData:c:\data:RO
docker run -v c:\ContainerData:c:\data:RW
docker run -v c:\ContainerData:c:\data
```

`:RO` is read-only, `:RW` read-write, and no suffix is read-write. Under Hyper-V isolation with `:RO`, the page notes that "changes made to the volume inside the container will not be visible or persisted to the directory on the host."

Three more rules from the page: "Do not bind-mount sensitive directories such as `C:\` into an untrusted container"; "Symlinks are resolved in the container. If you bind-mount a host path to a container that is a symlink, or contains symlinks - the container will not be able to access them"; and "Bind mounting directly on cluster shared volumes (CSV) is not supported."

### A share for many hosts: SMB global mapping

A bind mount stays on one host. For data several hosts share, Windows Server 1709 and later can map an SMB share once on the host and hand folders of it to containers, which never see the server, share or credentials. The page's steps (from Microsoft's docs):

```text
$creds = Get-Credential
New-SmbGlobalMapping -RemotePath \\contosofileserver\share1 -Credential $creds -LocalPath G:
```

- `Get-Credential` prompts for the share's user name and password and keeps them in `$creds`.
- `New-SmbGlobalMapping` signs in to `\\contosofileserver\share1` with them and maps it to `G:` for the whole host.

Then:

```text
docker run -it --name demo -v g:\ContainerData:c:\AppData1 mcr.microsoft.com/windows/servercore:ltsc2019 cmd.exe
```

`c:\AppData1` in the container is now the share's `ContainerData` folder. This works with the mapped drive where the `net use` drive above did not, because a global mapping belongs to the host, not to one user's session. Two cautions from the page: "When using SMB global mapping for containers, all users on the container host can access the remote share", and "SMB global mapping does not support DFS Namespaces (DFSN) folders".

## Named volumes

Named volumes work as on Linux, with the Engine's built-in local driver. The page's steps, with an image name from before the MCR move (from Microsoft's docs):

```text
docker volume create unwound
docker run -v unwound:c:\data microsoft/windowsservercore
```

Files written to `c:\data`, then read from a second container started with the same `-v`, are still there. One Windows twist: "Windows Server will convert target pathnames (the path inside of the container) to lower-case; i. e. `-v unwound:c:\MyData` … will result in a directory inside the container of `c:\mydata`". A Linux Engine keeps the case:

```console
$ docker run --rm -v unwound:/app/MyData alpine:3.22 ls /app
MyData
```

`docker volume rm unwound` removed the volume afterwards. On Windows the lower-casing rarely matters, since NTFS paths are not case-sensitive by default.

## Domain identity with a gMSA

Windows apps often sign users in with Active Directory. A container cannot join a domain, but it can use a domain identity (from Microsoft's docs): "you can configure a Windows container to run with a group Managed Service Account (gMSA), which is a special type of service account introduced in Windows Server 2012 and designed to allow multiple computers to share an identity without needing to know its password."

The whole setup, from Microsoft's gMSA pages:

1. **Once per forest**, a domain admin checks for a Key Distribution Service root key with `Get-KdsRootKey`, and creates one with `Add-KdsRootKey -EffectiveImmediately` if there is none. The page warns: "You should only create one KDS root key per forest", and the key takes 10 hours to replicate.
2. **Create the gMSA** with `New-ADServiceAccount`, giving it a name such as `WebApp01`, a `DnsHostName`, at least a host SPN, and `PrincipalsAllowedToRetrieveManagedPassword`, a security group allowed to read its password. The page: "The name of the gMSA will become the container's name on the network, regardless of the hostname assigned to the container."
3. **Prepare each host.** A domain-joined host joins that security group and restarts. A non-domain-joined host instead needs a plug-in for `ccg.exe`, Container Credential Guard, which fetches a standard user's credentials from a secret store and uses them to fetch the gMSA's password. "Windows does not currently offer a built-in, default plug-in."
4. **Write a credential spec** on a domain-joined machine with the CredentialSpec module: `Install-Module CredentialSpec`, then `New-CredentialSpec -AccountName WebApp01`. "Docker expects to find the credential spec file under the **CredentialSpecs** directory in the Docker data directory", by default `C:\ProgramData\Docker\CredentialSpecs`. The file "does not contain any secrets, such as the gMSA password".

The page's example spec, from Microsoft's docs:

```json
{
    "CmsPlugins": [
        "ActiveDirectory"
    ],
    "DomainJoinConfig": {
        "Sid": "S-1-5-21-702590844-1001920913-2680819671",
        "MachineAccountName": "webapp01",
        "Guid": "56d9b66c-d746-4f87-bd26-26760cfdca2e",
        "DnsTreeName": "contoso.com",
        "DnsName": "contoso.com",
        "NetBiosName": "CONTOSO"
    },
    "ActiveDirectoryConfig": {
        "GroupManagedServiceAccounts": [
            {
                "Name": "webapp01",
                "Scope": "contoso.com"
            },
            {
                "Name": "webapp01",
                "Scope": "CONTOSO"
            }
        ]
    }
}
```

- `DomainJoinConfig` describes the domain the container will act as a member of: its SID, GUID, DNS and NetBIOS names, and `MachineAccountName`, the gMSA the container presents as its computer account.
- `ActiveDirectoryConfig.GroupManagedServiceAccounts` lists the gMSA under both the DNS and the NetBIOS domain name.
- For a non-domain-joined host, a `HostAccountConfig` block goes inside `ActiveDirectoryConfig` with `PortableCcgVersion` set to `"1"`, `PluginGUID`, the plug-in's COM CLSID, and `PluginInput`, whatever that plug-in needs to find the user account in its secret store.

### Running with the spec

`docker run` takes the spec with `--security-opt`. The reference: "On Windows, you can use the `--security-opt` flag to specify the `credentialspec` option. The `credentialspec` must be in the format `file://spec.txt` or `registry://keyname`." Microsoft's example (from Microsoft's docs):

```text
docker run --security-opt "credentialspec=file://contoso_webapp01.json" --hostname webapp01 -it mcr.microsoft.com/windows/server:ltsc2022 powershell
```

- `file://contoso_webapp01.json` is a file name relative to the `CredentialSpecs` directory, not to the current folder.
- `registry://keyname` instead reads a value from `HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Virtualization\Containers\CredentialSpecs`, the path the `docker service create` reference gives.
- `--hostname webapp01` matched the gMSA's name, which Windows Server 2016 versions 1709 and 1803 required. From Windows Server 2019, "the hostname field is not required, but the container will still identify itself by the gMSA name".

Inside, `nltest /sc_verify:contoso.com` checks the secure channel to the domain; a working container prints `NERR_Success` for both the connection and the trust verification. Only processes running as `SYSTEM` or Network Service use the gMSA, so a console app runs with `--user "NT AUTHORITY\NETWORK SERVICE"` or `USER "NT AUTHORITY\NETWORK SERVICE"` in its Dockerfile, and an IIS app pool is set to `NetworkService`.

A Linux Engine refuses the option:

```console
$ docker run --rm --security-opt "credentialspec=file://spec.json" alpine:3.22 true
docker: Error response from daemon: invalid --security-opt 2: "credentialspec=file://spec.json"

Run 'docker run --help' for more information
```

The Linux daemon's list of security options has no `credentialspec` key, so it returns this error, and the CLI exits with 125.

### In Compose and in a stack

The Compose file reference has `credential_spec`: "If you have services that use Windows containers, you can use `file:` and `registry:` protocols for `credential_spec`." In YAML:

```yaml
services:
  web:
    image: myimage:latest
    credential_spec:
      file: contoso_webapp01.json
  api:
    image: myimage:latest
    credential_spec:
      registry: webapp01
```

`docker compose config` on the Linux node reads both and prints them unchanged. But `docker compose` does not pass the key to the Engine. With `web` changed to `alpine:3.22` and `command: "true"`, `docker compose create` made the container, and:

```console
$ docker inspect gmsa-web-1 --format '{{json .HostConfig.SecurityOpt}}'
null
```

No security option was sent, so the container started on Linux without the error `docker run` gave. The source of Compose v5.5.1 has no code that reads the field. The key takes effect in a swarm stack, where the Docker CLI converts it into the service's `CredentialSpec`. `docker service create` has the same thing as a flag, `--credential-spec`, in the `file://` or `registry://` format; for `file://spec.json`, the reference says it "loads `C:\ProgramData\Docker\CredentialSpecs\spec.json`".

A stack can also take the spec from a swarm config, the third form. The Compose reference's gMSA example is:

```yaml
services:
  myservice:
    image: myimage:latest
    credential_spec:
      config: my_credential_spec

configs:
  my_credentials_spec:
    file: ./my-credential-spec.json
```

The two names differ: `my_credential_spec` in the service, `my_credentials_spec` under `configs`. Deployed as it is written, with `alpine:3.22` and `command: sleep 300`, on the Linux node after `docker swarm init`:

```console
$ docker stack deploy -c stack.yaml gm
Since --detach=false was not specified, tasks will be created in the background.
In a future release, --detach=false will become the default.
Creating network gm_default
Creating config gm_my_credentials_spec
service myservice: undefined config "my_credential_spec"
```

Exit code 1. `docker compose config` did not catch it; the stack converter did, because it looks the name up in the file's `configs`. With the names made the same:

```console
$ docker stack deploy -c stack.yaml gm
Since --detach=false was not specified, tasks will be created in the background.
In a future release, --detach=false will become the default.
Creating config gm_my_credential_spec
Creating service gm_myservice
$ docker service inspect gm_myservice --format '{{json .Spec.TaskTemplate.ContainerSpec.Privileges.CredentialSpec}}'
{"Config":"3iddsdb2uaa6wcjgc8lf2xtzu","File":"","Registry":""}
$ docker service inspect gm_myservice --format '{{json .Spec.TaskTemplate.ContainerSpec.Configs}}'
[{"Runtime":{},"ConfigID":"3iddsdb2uaa6wcjgc8lf2xtzu","ConfigName":"gm_my_credential_spec"}]
```

- `CredentialSpec.Config` holds the config's ID, not its name.
- The config is attached with a `Runtime` target instead of a `File` target: it is not mounted into the container, but handed to the runtime.

Then the Linux Engine rejected each task:

```console
$ docker service ps gm_myservice --no-trunc --format '{{.Name}} {{.CurrentState}} | {{.Error}}'
gm_myservice.1 Rejected less than a second ago | "invalid --security-opt 2: "credentialspec=config://3iddsdb2uaa6wcjgc8lf2xtzu""
gm_myservice.1 Rejected 5 seconds ago | "invalid --security-opt 2: "credentialspec=config://3iddsdb2uaa6wcjgc8lf2xtzu""
gm_myservice.1 Rejected 6 seconds ago | "invalid --security-opt 2: "credentialspec=config://3iddsdb2uaa6wcjgc8lf2xtzu""
```

The output shows the first three of the tasks the swarm retried. The error shows what a Windows node receives: a security option `credentialspec=config://<config ID>`, which it reads from the config the swarm delivered. In a mixed swarm, a placement constraint such as `node.platform.os == windows` keeps such a service off Linux nodes, as the next lesson shows. `docker stack rm gm` removed the service, both configs and the network, and `docker swarm leave -f` left the swarm.

```quiz
id: default-net
question: "A container is started on Windows Server with no --network flag. Where does it get its address, and how does it reach the internet?"
options:
  - text: "From 172.16.0.0/16 on the default nat network, through an internal vSwitch and WinNAT"
    correct: true
  - text: "From 172.17.0.0/16 on the bridge network, through iptables"
    why: "That is a Linux Engine's default network."
  - text: "From the LAN's DHCP server, through an external vSwitch"
    why: "That is a transparent network, which must be created and chosen."
  - text: "It shares the host's network stack"
    why: "Host networking is not supported on Windows."
explain: "The Engine creates the nat network on first start; HNS assigns addresses from its prefix, 172.16.0.0/16 unless fixed-cidr changes it, and WinNAT translates outbound traffic and -p mappings."
```

```quiz
id: pick-driver
question: "Containers must get addresses on the physical LAN from its DHCP server, and the container host is a physical server. Which driver fits?"
options:
  - text: "transparent"
    correct: true
  - text: "l2bridge"
    why: "l2bridge supports only static addresses."
  - text: "nat"
    why: "nat hands out addresses from an internal prefix behind WinNAT."
  - text: "overlay"
    why: "Overlay addresses come from the swarm's managed prefixes."
explain: "Transparent connects containers to the physical network through an external vSwitch, with static or DHCP addresses. On a VM host it also needs MAC address spoofing."
```

```quiz
id: bind-rules
question: "Which bind mount works on a Windows Engine?"
options:
  - text: "-v c:\\data:d:"
    correct: true
  - text: "-v c:\\data\\app.config:c:\\app\\app.config"
    why: "The source must be a directory, not a file."
  - text: "-v \\\\fileserver\\share:c:\\data"
    why: "UNC paths are not allowed as a source; map the share globally first."
  - text: "-v c:\\data:c:\\windows"
    why: "The destination must be a non-existing or empty directory, or a drive other than C:."
explain: "The docker run reference: the destination must be a non-existing or empty directory or a drive other than C:, and the source must be a local directory."
```

```quiz
id: gmsa-compose
question: "A Compose file for a Windows service sets `credential_spec: file: webapp01.json`. `docker compose up` starts it, but the app cannot authenticate to the domain. What is the likely cause?"
options:
  - text: "docker compose does not pass credential_spec to the Engine; run it as a swarm stack or use docker run --security-opt"
    correct: true
  - text: "The file must be given as an absolute path"
    why: "file:// names are relative to the CredentialSpecs directory, and here the spec was not sent at all."
  - text: "credential_spec only accepts registry:"
    why: "file:, registry: and, in a stack, config: are all accepted."
  - text: "The container must run with --isolation=hyperv"
    why: "gMSA works with both isolation modes."
explain: "Compose v5.5.1 parses the key but creates the container with no security options. docker stack deploy converts it into the service's CredentialSpec, and docker run takes --security-opt credentialspec=."
```

```command
id: storage-size
question: "Run a Server Core ltsc2022 container with cmd whose C: drive reports 50 GB instead of 20 GB."
accept:
  - docker run --storage-opt size=50GB mcr.microsoft.com/windows/servercore:ltsc2022 cmd
  - docker run --storage-opt "size=50GB" mcr.microsoft.com/windows/servercore:ltsc2022 cmd
  - docker container run --storage-opt size=50GB mcr.microsoft.com/windows/servercore:ltsc2022 cmd
pattern: '^docker (container )?run (-it )?--storage-opt[ =]"?size=50GB?"? (-it )?mcr\.microsoft\.com/windows/servercore:ltsc2022 cmd(\.exe)?$'
placeholder: docker run …
```

```checklist
id: try-windows-network
title: Networks and storage on a Windows host
intro: "On Windows Server 2022 or 2025 with the Containers feature and Docker Engine, in an elevated PowerShell. Use a test machine: the transparent network changes the host's network."
items:
  - id: ls
    text: "Run `docker network ls` and `docker network inspect nat`, and find the nat driver and its subnet."
  - id: compartments
    text: "Start `docker run -d --name n1 mcr.microsoft.com/windows/nanoserver:ltsc2022 ping -t localhost`, then run `Get-NetCompartment` and find a compartment for it."
  - id: publish
    text: "Run `docker run -d --name web -p 8080:80 mcr.microsoft.com/windows/servercore/iis:windowsservercore-ltsc2022`, then `Get-NetNatStaticMapping` to see the WinNAT mapping HNS made."
  - id: custom
    text: "Create `docker network create -d nat --subnet 10.244.0.0/24 my_nat`, attach a container with `--network my_nat`, and read its address with `docker inspect`."
  - id: size
    text: "Run `docker run --rm --storage-opt size=50GB mcr.microsoft.com/windows/servercore:ltsc2022 fsutil volume diskfree c:` and compare with the same command without the option."
  - id: bind
    text: "Make `C:\\ContainerData`, grant `Authenticated Users` read access, and mount it with `-v C:\\ContainerData:C:\\data:RO` into a Nano Server container."
  - id: cleanup
    text: "Remove the containers with `docker rm -f -v n1 web`, the network with `docker network rm my_nat`, and the folder."
```

```mistakes Common mistakes
- **Pinging to test an overlay network on Windows Server 2019 or later.** Outbound traffic goes through VFP NAT; test a TCP or UDP port instead.
- **Passing a windowsshim option to the wrong driver or with a typo.** It can be stored and ignored; read the network back with `docker network inspect`.
- **Expecting a custom nat network to survive a reboot.** On Windows Server 2019 and later, it does not; create it again at startup.
- **Mounting a file, a mapped drive or a UNC path.** The source must be a local directory; for shares, use SMB global mapping.
- **Granting a bind mount's folder to ContainerUser on the host.** That account exists only in the container; grant `Authenticated Users`, or `LocalSystem` for Hyper-V isolation.
- **Relying on `credential_spec` with `docker compose up`.** It is not sent to the Engine; use a stack, `docker service create --credential-spec` or `docker run --security-opt`.
```
