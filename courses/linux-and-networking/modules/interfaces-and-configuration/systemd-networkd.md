---
id: systemd-networkd
title: "systemd-networkd"
summary: "Read the folders systemd-networkd takes its files from and which file wins for an interface, write a `.netdev` that makes a veth pair and `.network` files that give one end a DHCP server and the other a lease from it, wait for the lease, add to a file with a drop-in, put back what `ip` took away with `networkctl reconfigure`, and give new interfaces a MAC address and a name with udev's `.link` files."
minutes: 50
objectives:
  - Name the three folders systemd-networkd reads, and say which file configures an interface when several match it
  - Tell `.link`, `.netdev` and `.network` files apart, and which program reads each
  - Make a virtual interface with a `.netdev` file, and configure interfaces with `.network` files, a static address on one and DHCP on another
  - Wait for an interface to be configured with `systemd-networkd-wait-online`, and read a link's state with `networkctl list` and `status`
  - Change a file without editing it, with a drop-in, and choose between `networkctl reload` and `reconfigure`
  - Set a new interface's MAC address, alternative name and name with a `.link` file, and say when udev applies one
sources:
  - title: "systemd.network(5)"
    url: https://www.freedesktop.org/software/systemd/man/latest/systemd.network.html
  - title: "systemd.netdev(5)"
    url: https://www.freedesktop.org/software/systemd/man/latest/systemd.netdev.html
  - title: "systemd.link(5)"
    url: https://www.freedesktop.org/software/systemd/man/latest/systemd.link.html
  - title: "networkctl(1)"
    url: https://www.freedesktop.org/software/systemd/man/latest/networkctl.html
  - title: "systemd-networkd-wait-online.service(8)"
    url: https://www.freedesktop.org/software/systemd/man/latest/systemd-networkd-wait-online.service.html
  - title: "systemd.net-naming-scheme(7)"
    url: https://www.freedesktop.org/software/systemd/man/latest/systemd.net-naming-scheme.html
  - title: "LPI 109.2: Persistent network configuration"
    url: https://wiki.lpi.org/wiki/LPIC-1_Objectives_V5.0#109.2_Persistent_network_configuration
resources:
  - title: "ArchWiki: systemd-networkd"
    url: https://wiki.archlinux.org/title/Systemd-networkd
    kind: guide
    note: "Every common setup as networkd files: a wired card with DHCP or a static address, bridges, bonds, VLANs and wireless, with the mistakes people make."
  - title: "Predictable Network Interface Names"
    url: https://systemd.io/PREDICTABLE_INTERFACE_NAMES/
    kind: reference
    note: "Why cards are called `enp1s0` rather than `eth0`, and the rules udev follows to name them."
---

## Three folders, one file for each interface

**systemd-networkd** is systemd's network service: it reads files that describe interfaces and configures them, and keeps them configured as links come and go. *netplan* wrote its files for it; on Debian, Arch and Fedora's server images, and in containers, people write them by hand. It reads three folders:

| Folder | Holds |
| --- | --- |
| `/usr/lib/systemd/network` | The files that packages install. An upgrade replaces them, so they are never edited |
| `/run/systemd/network` | Files that last until a reboot, such as netplan's |
| `/etc/systemd/network` | The machine's own files, written by its administrator |

The lab machine has files in two of them:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ ls /usr/lib/systemd/network
73-usb-net-by-mac.link              80-container-host0.network  80-container-vz.link         80-namespace-ns.network     80-wifi-station.network.example
80-6rd-tunnel.link                  80-container-vb.link        80-container-vz.network      80-vm-vt.link               89-ethernet.network.example
80-6rd-tunnel.network               80-container-vb.network     80-namespace-ns-tun.link     80-vm-vt.network            99-default.link
80-auto-link-local.network.example  80-container-ve.link        80-namespace-ns-tun.network  80-wifi-adhoc.network
80-container-host0-tun.network      80-container-ve.network     80-namespace-ns.link         80-wifi-ap.network.example

$ ls -l /etc/systemd/network
total 4
-rw-r--r-- 1 root root 71 Oct 30 17:52 10-lab.network

$ ls /run/systemd/network
ls: cannot access '/run/systemd/network': No such file or directory
```

The files of all three are one list, sorted by name. A file with the same name in more than one folder is read once, and `/etc`'s hides `/run`'s, which hides `/usr/lib`'s: copying a package's file to `/etc` and changing the copy is how it is changed. For each interface, networkd takes the first `.network` file in the list that matches it, and that one file alone: two files are never combined. **`networkctl cat`** prints the files an interface was configured with, named as `@` and the interface:

```console runnable
$ networkctl cat @host0
# /etc/systemd/network/10-lab.network
[Match]
Name=host0

[Network]
Address=10.200.1.2/24
Gateway=10.200.1.1

$ grep -v '^#' /usr/lib/systemd/network/80-container-host0.network | grep .
[Match]
Kind=veth
Name=host0
Virtualization=container
[Network]
DHCP=yes
LinkLocalAddressing=yes
LLDP=yes
EmitLLDP=customer-bridge
[DHCP]
UseTimezone=yes
```

systemd ships `80-container-host0.network` for exactly this link, the container's end of a veth that `systemd-nspawn` makes, and it asks for DHCP. It matches `host0` too, but `10-lab.network` comes first in the list, so `host0` has the fixed address the `lab` command wrote and no DHCP. That is why the files' names start with numbers.

**`[Match]`** decides whether a file is for an interface, and every setting in it must be true:

| Setting | Matches |
| --- | --- |
| `Name=` | The interface's name, with `*` and `?` as in the shell: `Name=en*` |
| `MACAddress=` | Its MAC address |
| `Type=`, `Kind=` | What it is: `ether`, `wlan`, `loopback`; or the virtual kind, `veth`, `bridge`, `dummy` |
| `Driver=`, `Path=` | Its driver, or where the card sits on the machine's buses, as udev names it |
| `Virtualization=` | Whether the machine is a virtual machine or a container, and which |

networkd itself runs as the user `systemd-network`, not root, which is why netplan made its files readable by that group:

```console runnable
$ systemctl cat systemd-networkd | grep -E '^(ExecStart|User)='
ExecStart=/usr/lib/systemd/systemd-networkd
User=systemd-network
```

## Three kinds of file

| File | Read by | Says |
| --- | --- | --- |
| `.link` | udev, when an interface appears | Its name, MAC address, MTU and the card's own settings |
| `.netdev` | networkd | A virtual interface to make: a veth, a bridge, a VLAN, a dummy |
| `.network` | networkd | How to configure an interface: addresses, routes, DHCP, DNS |

Every interface gets a `.link` file, often the default one, `99-default.link`:

```console runnable
$ grep -v '^#' /usr/lib/systemd/network/99-default.link | grep .
[Match]
OriginalName=*
[Link]
NamePolicy=keep kernel database onboard slot path
AlternativeNamesPolicy=database onboard slot path mac
MACAddressPolicy=persistent
```

`OriginalName=*` matches every interface by the name the kernel gave it. **`NamePolicy`** is how a card that the kernel called `eth0` gets a name like `enp1s0`: udev tries each source in turn, keeping a name that was set on purpose (`keep`), then the firmware's number for an onboard card, its slot, and its place on the bus (`path`), and takes the first that gives a name. **`MACAddressPolicy=persistent`** gives a virtual interface the same made-up MAC address every time it is made, worked out from its name and the machine's ID. *.link files* below writes files of its own.

## A veth pair with DHCP

Make a veth pair with a `.netdev` file, and configure its ends with two `.network` files: `ve0` with a fixed address and a DHCP server, and `ve1` as a DHCP client of it. Both ends are in the lab machine, so it plays the server and the client, over the veth's link:

```sh runnable
cat > 20-ve.netdev <<'EOF'
[NetDev]
Name=ve0
Kind=veth

[Peer]
Name=ve1
EOF
cat > 20-ve0.network <<'EOF'
[Match]
Name=ve0

[Network]
Address=10.80.0.1/24
DHCPServer=yes

[DHCPServer]
PoolOffset=100
PoolSize=20
EmitDNS=yes
DNS=10.80.0.53
EOF
cat > 20-ve1.network <<'EOF'
[Match]
Name=ve1

[Network]
DHCP=ipv4
EOF
sudo install -m 644 20-ve.netdev 20-ve0.network 20-ve1.network /etc/systemd/network/
```

| Setting | Means |
| --- | --- |
| `[NetDev]` `Name=`, `Kind=` | The interface to make, and what kind: a veth here |
| `[Peer]` `Name=` | A veth's other end |
| `Address=` | A fixed address with its prefix length; one line for each |
| `DHCPServer=yes` | Run networkd's DHCP server on this interface |
| `PoolOffset=`, `PoolSize=` | Hand out 20 addresses from the 100th in the network: 10.80.0.100 to 10.80.0.119 |
| `EmitDNS=`, `DNS=` | Tell clients to ask 10.80.0.53 for names |
| `DHCP=ipv4` | Get an IPv4 address, a router and DNS servers from a DHCP server; `yes` for IPv4 and IPv6 |

**`networkctl reload`** reads the files again, makes the new virtual interfaces, and configures the interfaces whose files changed:

```console runnable
$ sudo networkctl reload
```

The veth is made at once, but `ve1` has no address until the server has answered it. **`systemd-networkd-wait-online`** waits for that: with `-i`, for one interface, and with `--ipv4`, until it has an IPv4 address:

```console runnable
$ /usr/lib/systemd/systemd-networkd-wait-online -i ve1 --ipv4 --timeout 30

$ echo $?
0

$ networkctl list ve0 ve1
IDX LINK TYPE  OPERATIONAL SETUP
 12 ve1  ether routable    configured
 13 ve0  ether routable    configured

2 links listed.
```

It printed nothing and exited 0: `ve1` was online before the 30 seconds were up, and a script can go on; after 30 seconds it would have exited 1. **OPERATIONAL** is the link's state: `off` is down, `no-carrier` is up with no link, `carrier` has a link and no address, **`degraded`** has only a link-local address, and **`routable`** has an address that reaches beyond its link. **SETUP** is networkd's work on it: `configuring`, `configured`, `failed`, or `unmanaged` when no `.network` file matches. At boot, `systemd-networkd-wait-online.service` runs it for every interface, and services that need the network wait for it. What `ve1` got:

```console runnable
$ networkctl status ve1 --no-pager
● 12: ve1
                 NetDev File: /etc/systemd/network/20-ve.netdev
                   Link File: /usr/lib/systemd/network/99-default.link
                Network File: /etc/systemd/network/20-ve1.network
                       State: routable (configured)
                Online state: online
                        Type: ether
                        Kind: veth
                      Driver: veth
            Hardware Address: 52:51:86:4e:67:a6
                         MTU: 1500 (min: 68, max: 65535)
                       QDisc: noqueue
IPv6 Address Generation Mode: eui64
    Number of Queues (Tx/Rx): 4/4
            Auto negotiation: no
                       Speed: 10Gbps
                      Duplex: full
                        Port: tp
                     Address: 10.80.0.105 (DHCPv4 via 10.80.0.1)
                              fe80::5051:86ff:fe4e:67a6
                     Gateway: 10.80.0.1
                         DNS: 10.80.0.53
           Activation Policy: up
         Required For Online: yes
                   Time Zone: Etc/UTC
            DHCPv4 Client ID: IAID:0x264b21ec/DUID
          DHCPv6 Client DUID: DUID-EN/Vendor:0000ab1114d3b3241c654b34

$ networkctl status ve0 --no-pager | grep Offered
         Offered DHCP leases: 10.80.0.105 (to IAID:0x264b21ec/DUID)
```

`(DHCPv4 via 10.80.0.1)` marks the address as a lease from the server at 10.80.0.1, which also sent the router, `Gateway`, and the DNS server. The **client ID** is how the client names itself to the server, made from an interface number (`IAID`) and the machine's **DUID**, its DHCP identity; the server's list of leases names the client by it. The *DHCP and address autoconfiguration* module reads the exchange packet by packet. The kernel's view:

```console runnable
$ ip -4 addr show ve1
12: ve1@ve0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 qdisc noqueue state UP group default qlen 1000
    inet 10.80.0.105/24 metric 1024 brd 10.80.0.255 scope global dynamic ve1
       valid_lft 3600sec preferred_lft 3600sec

$ ip route
default via 10.200.1.1 dev host0 proto static
default via 10.80.0.1 dev ve1 proto dhcp src 10.80.0.105 metric 1024
10.80.0.0/24 dev ve0 proto kernel scope link src 10.80.0.1
10.80.0.0/24 dev ve1 proto kernel scope link src 10.80.0.105 metric 1024
10.80.0.1 dev ve1 proto dhcp scope link src 10.80.0.105 metric 1024
10.80.0.53 dev ve1 proto dhcp scope link src 10.80.0.105 metric 1024
10.200.1.0/24 dev host0 proto kernel scope link src 10.200.1.2
```

**`dynamic`** marks an address with a lease: `valid_lft 3600sec` is the hour it lasts, and networkd renews it before then. The DHCP routes say `proto dhcp`, and **`metric 1024`**: a route's metric is its cost, and of two routes to the same place the kernel takes the one with the lower metric. `host0`'s default route has none, which is 0, so the lab machine still leaves through `host0`. networkd gives DHCP routes 1024 so that a fixed route wins; *Routing* covers metrics.

## reload and reconfigure

networkd configures an interface when its file changes or the link comes back, and does not watch it in between. Take an address away with `ip`:

```console runnable
$ sudo ip addr del 10.80.0.1/24 dev ve0

$ sudo networkctl reload

$ ip -br addr show ve0
ve0@ve1          UP             fe80::fce1:a8ff:fe16:8f29/64

$ sudo networkctl reconfigure ve0

$ ip -br addr show ve0
ve0@ve1          UP             10.80.0.1/24 fe80::fce1:a8ff:fe16:8f29/64
```

`reload` found no file that changed, so it left `ve0` alone, without the address. **`networkctl reconfigure`** configures an interface again from its files whether they changed or not, and the address is back. The other commands for one link:

| Command | Does |
| --- | --- |
| `networkctl up`, `down` | Brings the link up or down, as `ip link set` does |
| `networkctl renew` | Asks the DHCP server for the lease again |
| `networkctl forcerenew` | On a DHCP server's interface, tells every client to renew |
| `networkctl delete` | Deletes a virtual interface |
| `networkctl edit`, `mask` | Opens a file in an editor, copying a package's file to `/etc` first; hides a file with a link to `/dev/null` in `/etc` |

## Drop-ins

A file `NAME.network` can be added to by **drop-ins**: files ending in `.conf` in a folder `NAME.network.d`, in any of the three folders, read after the file itself, like a unit's drop-ins in the systemd module. It is how a package's file is changed without a copy that hides its updates. Add an address and an MTU to `20-ve0.network`:

```sh runnable
cat > extra.conf <<'EOF'
[Network]
Address=10.80.1.1/24

[Link]
MTUBytes=1400
EOF
sudo install -D -m 644 extra.conf /etc/systemd/network/20-ve0.network.d/extra.conf
```

`install -D` makes the folder too. Reload, and the drop-in is part of the file:

```console runnable
$ sudo networkctl reload

$ ip -br addr show ve0
ve0@ve1          UP             10.80.0.1/24 10.80.1.1/24 fe80::fce1:a8ff:fe16:8f29/64

$ ip link show ve0 | head -n 1
13: ve0@ve1: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1400 qdisc noqueue state UP mode DEFAULT group default qlen 1000

$ networkctl status ve0 --no-pager | head -n 5
● 13: ve0
                 NetDev File: /etc/systemd/network/20-ve.netdev
                   Link File: /usr/lib/systemd/network/99-default.link
                Network File: /etc/systemd/network/20-ve0.network
                              └─/etc/systemd/network/20-ve0.network.d/extra.conf

$ networkctl cat @ve0
# /etc/systemd/network/20-ve0.network
[Match]
Name=ve0

[Network]
Address=10.80.0.1/24
DHCPServer=yes

[DHCPServer]
PoolOffset=100
PoolSize=20
EmitDNS=yes
DNS=10.80.0.53

# /etc/systemd/network/20-ve0.network.d/extra.conf
[Network]
Address=10.80.1.1/24

[Link]
MTUBytes=1400
```

A setting that can be given many times, like `Address=`, adds to the file's; one that has a single value, like `MTUBytes=`, replaces it. `ve1`'s MTU is still 1500: an MTU belongs at both ends of a link, as *Interfaces with ip* found.

## .link files

udev reads the `.link` files, not networkd, and it applies one at the moment an interface appears: at boot for a card, when it is made for a virtual one. Give every new interface whose name starts with `lab` a fixed MAC address, an alternative name and an MTU:

```sh runnable
cat > 10-lab.link <<'EOF'
[Match]
OriginalName=lab*

[Link]
MACAddress=02:00:00:00:00:42
AlternativeName=lab-office
MTUBytes=1300
EOF
sudo install -m 644 10-lab.link /etc/systemd/network/
```

udev reads the files when it starts, and again only when told to: **`udevadm control --reload`**. Without it, a changed `.link` file is not seen. Reload, and make an interface:

```console runnable
$ sudo udevadm control --reload

$ sudo ip link add lab9 type dummy

$ udevadm settle

$ ip link show lab9
14: lab9: <BROADCAST,NOARP> mtu 1300 qdisc noop state DOWN mode DEFAULT group default qlen 1000
    link/ether 02:00:00:00:00:42 brd ff:ff:ff:ff:ff:ff
    altname lab-office

$ udevadm info /sys/class/net/lab9 | grep LINK_FILE
E: ID_NET_LINK_FILE=/etc/systemd/network/10-lab.link

$ networkctl status lab9 --no-pager | head -n 4
● 14: lab9
                   Link File: /etc/systemd/network/10-lab.link
                Network File: n/a
                       State: off (unmanaged)
```

udev applies a `.link` file a moment after the interface appears; **`udevadm settle`** waits until udev has handled every event it has been sent. The MAC address, the MTU and the alternative name came from `10-lab.link`, and `udevadm info` records which file udev used. No `.network` file matches `lab9`, so networkd leaves it alone: `unmanaged`. An interface that was there before the file is not changed until udev sees it appear again, at the next boot, or with `udevadm trigger`, which the lab machine's read-only `/sys` does not allow.

**`Name=`** renames. Give the name `office0` to an interface the kernel calls `dummy` and a number, or to one called `lab6`, but keep a name that someone chose:

```sh runnable
cat > 05-office.link <<'EOF'
[Match]
OriginalName=dummy* lab6

[Link]
NamePolicy=keep
Name=office0
EOF
sudo install -m 644 05-office.link /etc/systemd/network/
```

`OriginalName=` takes several patterns, with spaces between them. Reload, and make two dummies, one with a name and one without:

```console runnable
$ sudo udevadm control --reload

$ sudo ip link add lab6 type dummy

$ sudo ip link add type dummy

$ udevadm settle

$ ip -br link show type dummy
lab9             DOWN           02:00:00:00:00:42 <BROADCAST,NOARP>
lab6             DOWN           9e:b3:d4:86:d8:17 <BROADCAST,NOARP>
office0          DOWN           02:14:db:9b:16:4c <BROADCAST,NOARP>

$ cat /sys/class/net/lab6/name_assign_type /sys/class/net/office0/name_assign_type
3
4
```

The second dummy had no name in the command, so the kernel numbered it, `dummy0`, and udev renamed it `office0`. `lab6` kept its name: `ip link add lab6` named it, and **`NamePolicy=keep`** keeps a name that came from userspace. Without that line, `Name=` renames `lab6` as well. `99-default.link` starts its policy with `keep`, which is why a name given to `ip link add` usually stays. The kernel records where a name came from in **`name_assign_type`**: 1 for a name it numbered, like `eth0` or `dummy0`, 2 for one a driver made from the hardware, 3 for one userspace gave, and 4 for a rename.

`lab6` matches `10-lab.link` as well, and did not get its MAC address: `05-office.link` comes first, and as with `.network` files, only the first `.link` file that matches is applied. **`udevadm test-builtin net_setup_link`** shows udev's choice for an interface, and changes nothing:

```console runnable
$ sudo udevadm test-builtin net_setup_link /sys/class/net/lab6 2>&1 | grep 'lab6:'
lab6: Device has name_assign_type attribute: 3
lab6: Device has addr_assign_type attribute: 1
lab6: Config file /etc/systemd/network/05-office.link is applied
lab6: Running in test mode, skipping application of ethtool settings.
lab6: Running in test mode, skipping application of rtnl settings.
lab6: Policy *keep*: keeping existing userspace name
lab6: Running in test mode, skipping application of SR-IOV settings.
lab6: Running in test mode, skipping application of RPS setting.
```

On a real machine, the `[Match]` of a card's `.link` file is its `MACAddress=` or `Path=`, and `Name=lan0` gives it the same name at every boot, whichever order the kernel found the cards in.

```console runnable
$ exit
logout
```

## Cleaning up

```console runnable
$ lab stop
```

The files, the veth pair and the dummies went with the machine. On a real machine, delete the files from `/etc/systemd/network`, run `networkctl delete` for the virtual interfaces, and `networkctl reload`.

## Mistakes

- **Writing two `.network` files for one interface.** The first by name is used and the other ignored, unlike netplan, which merges. One file, and drop-ins for the rest.
- **Leaving out `[Match]`.** networkd ignores a `.network` file with nothing in its `[Match]`, and says so in its journal. `Name=*` matches every interface on purpose.
- **Editing files in `/usr/lib/systemd/network`.** The next upgrade puts them back. A file with the same name in `/etc`, or a drop-in.
- **Expecting `reload` to undo a change made with `ip`.** It configures only links whose files changed: `networkctl reconfigure`.
- **Editing a `.link` file and looking at an interface that was there already.** udev applies `.link` files when an interface appears, and reads them again only after `udevadm control --reload`.
- **Forgetting that a `.link` file of your own replaces the default one.** Only the first `.link` file that matches is applied: without `NamePolicy=keep`, its `Name=` renames even an interface a command named, and `99-default.link`'s policies no longer apply.
- **Two default routes and a surprise.** A DHCP lease brings a default route with metric 1024; the lowest metric is used, and a fixed route wins.
- **Booting services that need the network before it is there.** They wait for `network-online.target`, which `systemd-networkd-wait-online.service` holds until the interfaces are configured. `RequiredForOnline=no` for an interface that should not hold the boot.

## Check yourself

```quiz
id: nd-first
question: "`10-lan.network` and `50-lan.network` both match `eth0`, and give it different addresses. What does `eth0` get?"
options:
  - text: "The address from `10-lan.network`: networkd uses the first matching file, and only that one"
    correct: true
  - "Both addresses: the files are merged"
  - "The address from `50-lan.network`: a later file wins"
  - "Neither: networkd refuses an interface that two files match"
explain: "The files of the three folders are sorted by name, and the first `.network` that matches an interface is its file. Drop-ins add to a file."
```

```quiz
id: nd-hide
question: "A package installs `/usr/lib/systemd/network/80-eth.network`, and you put a file with the same name in `/etc/systemd/network`. What is read?"
options:
  - text: "Only the file in `/etc`: it hides the package's"
    correct: true
  - "Both, `/usr/lib`'s first"
  - "Only the package's: `/usr/lib` comes first"
  - "Both, as one file and its drop-in"
explain: "`/etc` hides `/run`, which hides `/usr/lib`. A drop-in in `80-eth.network.d` would add to the package's file instead."
```

```quiz
id: nd-reload
question: "Someone ran `ip addr flush dev eth0` on a machine where networkd configures `eth0`. Which command puts its addresses back?"
options:
  - text: "`networkctl reconfigure eth0`"
    correct: true
  - "`networkctl reload`, which reads the files again"
  - "Nothing: networkd puts them back by itself within seconds"
  - "`networkctl renew eth0`"
explain: "`reload` configures only interfaces whose files changed. `reconfigure` configures one again from its files. `renew` asks for a DHCP lease again."
```

```quiz
id: nd-online
question: "`networkctl list` shows `eth0` as `degraded` and `configuring`. What is happening?"
options:
  - text: "networkd is still at work on it, and so far it has only a link-local address: often a DHCP client waiting for a lease"
    correct: true
  - "The link has no carrier"
  - "No `.network` file matches it"
  - "Its configuration failed"
explain: "`no-carrier` would say there is no link, `unmanaged` no matching file, and `failed` a failed configuration."
```

```quiz
id: nd-link
question: "You add a `.link` file that gives `eth1` a new MAC address, and nothing changes. Why?"
options:
  - text: "udev applies `.link` files when an interface appears, and `eth1` was there already"
    correct: true
  - "networkd needs `networkctl reload` to apply it"
  - "`.link` files only apply to virtual interfaces"
  - "The MAC address of a card cannot be changed"
explain: "At the next boot, or when udev sees the card appear again, the file applies. `udevadm control --reload` makes udev read changed files for interfaces that appear after it."
```

```quiz
id: nd-name
question: "`/etc/systemd/network/10-x.link` has `OriginalName=br-lab` in `[Match]`, and `NamePolicy=keep` and `Name=lan0` in `[Link]`. After `ip link add br-lab type bridge`, what is the bridge called?"
options:
  - text: "`br-lab`: the command named it, and `keep` keeps a name that userspace gave"
    correct: true
  - "`lan0`: `Name=` comes after the policy"
  - "`br-lab`, with `lan0` as its alternative name"
  - "Nothing: the command fails, as the name is taken by the `.link` file"
explain: "`name_assign_type` 3 marks a name that userspace gave, and `keep` stops there. Without `NamePolicy=keep`, `Name=` would have renamed the bridge `lan0`; a kernel-numbered name like `eth0` is renamed either way."
```

```command
id: nd-reconf-cmd
question: "Have systemd-networkd configure `eth0` again from its files."
accept:
  - "sudo networkctl reconfigure eth0"
  - "networkctl reconfigure eth0"
pattern: '^(sudo )?networkctl reconfigure eth0$'
explain: "`reconfigure` takes interface names, and applies their files whether they changed or not."
```

```command
id: nd-wait-cmd
question: "Wait until `eth0` has an IPv4 address from networkd, for at most 20 seconds."
accept:
  - "/usr/lib/systemd/systemd-networkd-wait-online -i eth0 --ipv4 --timeout 20"
  - "/usr/lib/systemd/systemd-networkd-wait-online -i eth0 -4 --timeout 20"
  - "/usr/lib/systemd/systemd-networkd-wait-online --interface eth0 --ipv4 --timeout 20"
pattern: '^(sudo )?/usr/lib/systemd/systemd-networkd-wait-online( (-i|--interface)[ =]eth0| (-4|--ipv4)| --timeout[ =]20){3}$'
explain: "`-i` names the interface, `--ipv4` waits for an IPv4 address, and the exit status says whether it came in time."
```

## Practice

```task
id: nd-dummy
title: An interface made by networkd
goal: |
  In the lab machine, have systemd-networkd make a dummy interface `lan0` and give it the address `10.81.0.1/24`, from two files of your own in `/etc/systemd/network`, and have it read them.
setup: |
  lab stop
hints:
  - 'A `.netdev` file makes the interface: `[NetDev]` with `Name=` and `Kind=dummy`.'
  - 'A `.network` file configures it: `[Match]` with `Name=lan0`, and `[Network]` with `Address=`.'
  - '`sudo networkctl reload`, then `networkctl status lan0`.'
checks:
  - name: networkd made lan0 from a .netdev file in /etc/systemd/network
    run: |
      lab run 'networkctl status lan0 --no-pager 2>&1 | sed -n "s/^ *NetDev File: //p"'
    match: '/etc/systemd/network/[^/]+\.netdev'
  - name: networkd configures lan0 from a .network file in /etc/systemd/network
    run: |
      lab run 'networkctl status lan0 --no-pager 2>&1 | sed -n "s/^ *Network File: //p"'
    match: '/etc/systemd/network/[^/]+\.network'
  - name: lan0 has 10.81.0.1/24, and networkd has configured it
    run: |
      lab run 'i=0; until networkctl status lan0 --no-pager 2>/dev/null | grep -q "State: .*(configured)" || [ $i -ge 20 ]; do sleep 0.5; i=$((i+1)); done; ip -br -4 addr show lan0 | tr -s " "; networkctl status lan0 --no-pager 2>&1 | sed -n "s/^ *State: //p"'
    match: 'lan0 \S+ 10\.81\.0\.1/24\n\S+ \(configured\)'
solution: |
  lab run 'printf "%s\n" "[NetDev]" "Name=lan0" "Kind=dummy" > /etc/systemd/network/30-lan0.netdev'
  lab run 'printf "%s\n" "[Match]" "Name=lan0" "" "[Network]" "Address=10.81.0.1/24" > /etc/systemd/network/30-lan0.network'
  lab run 'networkctl reload'
  lab run 'networkctl status lan0 --no-pager'
```

```task
id: nd-dhcp
title: A lease from the next interface
goal: |
  In the lab machine, networkd makes a veth pair, `srv0` and `cli0`, and runs a DHCP server on `srv0` for 10.82.0.0/24. Have networkd get `cli0` an IPv4 address from it, with a `.network` file of your own in `/etc/systemd/network`.
setup: |
  lab stop
  lab run 'printf "%s\n" "[NetDev]" "Name=srv0" "Kind=veth" "" "[Peer]" "Name=cli0" > /etc/systemd/network/20-srv.netdev; printf "%s\n" "[Match]" "Name=srv0" "" "[Network]" "Address=10.82.0.1/24" "DHCPServer=yes" "" "[DHCPServer]" "PoolOffset=50" "PoolSize=10" > /etc/systemd/network/20-srv0.network; networkctl reload'
hints:
  - '`networkctl list` shows `cli0` as `unmanaged`: no `.network` file matches it.'
  - '`DHCP=ipv4` in `[Network]` asks a DHCP server for an address.'
  - '`/usr/lib/systemd/systemd-networkd-wait-online -i cli0 --ipv4` waits for the lease.'
checks:
  - name: networkd configures cli0 from a .network file in /etc/systemd/network
    run: |
      lab run 'networkctl status cli0 --no-pager 2>&1 | sed -n "s/^ *Network File: //p"'
    match: '/etc/systemd/network/[^/]+\.network'
  - name: cli0 has an address from the server's pool, 10.82.0.50 to 10.82.0.59, with a lease
    timeout: 45
    run: lab run '/usr/lib/systemd/systemd-networkd-wait-online -q -i cli0 --ipv4 --timeout 30; ip -4 -o addr show cli0 | grep -o "inet 10\.82\.0\.5[0-9]/24 .*dynamic" | cut -d " " -f 2 | sed "s/[0-9]\//N\//"'
    expect: 10.82.0.5N/24
solution: |
  lab run 'printf "%s\n" "[Match]" "Name=cli0" "" "[Network]" "DHCP=ipv4" > /etc/systemd/network/20-cli0.network'
  lab run 'networkctl reload'
  lab run '/usr/lib/systemd/systemd-networkd-wait-online -i cli0 --ipv4 --timeout 30'
  lab run 'networkctl status cli0 --no-pager'
```

```task
id: nd-override
title: A package's file, changed without editing it
goal: |
  In the lab machine, a package installed `/usr/lib/systemd/network/50-vendor.netdev` and `50-vendor.network`, which make a dummy `vnd0` with the address `10.83.0.1/24`. Give `vnd0` the MTU 1400 and a second address, `10.83.1.1/24`, as well, without changing the package's files, and have networkd apply it.
setup: |
  lab stop
  lab run 'printf "%s\n" "[NetDev]" "Name=vnd0" "Kind=dummy" > /usr/lib/systemd/network/50-vendor.netdev; printf "%s\n" "[Match]" "Name=vnd0" "" "[Network]" "Address=10.83.0.1/24" > /usr/lib/systemd/network/50-vendor.network; networkctl reload'
hints:
  - 'A folder `50-vendor.network.d` in `/etc/systemd/network` holds drop-ins for the package''s file.'
  - 'The MTU goes in `[Link]`, as `MTUBytes=`; the address in `[Network]`.'
  - '`networkctl reload` applies a changed file; `networkctl cat @vnd0` shows what networkd read.'
checks:
  - name: the package's .network file is as it was installed
    run: lab run 'cat /usr/lib/systemd/network/50-vendor.network'
    expect: |
      [Match]
      Name=vnd0

      [Network]
      Address=10.83.0.1/24
  - name: vnd0 has both addresses
    run: lab run 'i=0; while ! ip -br addr show vnd0 2>/dev/null | grep -q 10.83.1.1/24 && [ $i -lt 20 ]; do sleep 0.5; i=$((i+1)); done; ip -br -4 addr show vnd0 | tr -s " "'
    match: 'vnd0 \S+ (10\.83\.0\.1/24 10\.83\.1\.1/24|10\.83\.1\.1/24 10\.83\.0\.1/24)'
  - name: vnd0's MTU is 1400
    run: lab run 'i=0; while [ "$(cat /sys/class/net/vnd0/mtu 2>/dev/null)" != 1400 ] && [ $i -lt 20 ]; do sleep 0.5; i=$((i+1)); done; cat /sys/class/net/vnd0/mtu'
    expect: "1400"
solution: |
  lab run 'mkdir -p /etc/systemd/network/50-vendor.network.d'
  lab run 'printf "%s\n" "[Network]" "Address=10.83.1.1/24" "" "[Link]" "MTUBytes=1400" > /etc/systemd/network/50-vendor.network.d/lab.conf'
  lab run 'networkctl reload'
  lab run 'networkctl cat @vnd0'
```
