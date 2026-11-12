---
id: netplan
title: "netplan"
summary: "Write Ubuntu's network configuration as netplan YAML, read the systemd-networkd files `netplan generate` makes from it, apply it and check what reached the interface, see how several files merge into one configuration, change it with `netplan get` and `set`, try a change with a way back, read netplan's errors, and hand an interface to NetworkManager instead."
minutes: 50
objectives:
  - Say what netplan is, where its files live, and which program does the configuring it describes
  - Write a netplan file for an interface with addresses, a route, a resolver and an MTU, with the mode netplan wants
  - Read the files `netplan generate` writes for systemd-networkd, and tell `generate` from `apply`
  - Predict what several netplan files that name one interface add up to, and read the result with `netplan get`
  - Change a setting with `netplan set`, and say what it does to the files
  - Try a change with `netplan try`, and say what a revert puts back and what it leaves
  - Read netplan's errors, and choose systemd-networkd or NetworkManager as the renderer
sources:
  - title: "Netplan: YAML configuration reference"
    url: https://netplan.readthedocs.io/en/stable/netplan-yaml/
  - title: "netplan-generate(8)"
    url: https://netplan.readthedocs.io/en/stable/netplan-generate/
  - title: "netplan-apply(8)"
    url: https://netplan.readthedocs.io/en/stable/netplan-apply/
  - title: "netplan-try(8)"
    url: https://netplan.readthedocs.io/en/stable/netplan-try/
  - title: "netplan-set(8)"
    url: https://netplan.readthedocs.io/en/stable/netplan-set/
  - title: "netplan-get(8)"
    url: https://netplan.readthedocs.io/en/stable/netplan-get/
  - title: "LPI 109.2: Persistent network configuration"
    url: https://wiki.lpi.org/wiki/LPIC-1_Objectives_V5.0#109.2_Persistent_network_configuration
resources:
  - title: "Ubuntu Server: Configuring networks"
    url: https://documentation.ubuntu.com/server/explanation/networking/configuring-networks/
    kind: guide
    note: "Ubuntu's own guide to netplan on a server: static addresses, DHCP, bridges and bonds, with the YAML for each."
  - title: "Netplan: examples"
    url: https://netplan.readthedocs.io/en/stable/examples/
    kind: reference
    note: "A YAML file for every common setup, from one static address to VLANs, bonds and WireGuard; the same files are in `/usr/share/doc/netplan/examples` on Ubuntu."
---

## One file, two renderers

The changes in *Interfaces with ip* are gone at the next boot. Every distribution keeps the network configuration that lasts in files it reads at boot, and Ubuntu's are **netplan** files: YAML in **`/etc/netplan`**. Netplan configures nothing itself. It is a **generator**: it reads the YAML and writes the configuration of a **renderer**, the program that does the configuring. On a server that is **systemd-networkd**, the subject of the next lesson; on a desktop it is **NetworkManager**. One YAML file describes the network for either.

The lab machine is an Ubuntu server, and this lesson runs in it: a `lab stop` throws away everything it changes. Its `/etc/netplan` is empty:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ ls -la /etc/netplan
total 4
drwxr-xr-x 2 root root 4096 Aug 31 12:23 .
drwxr-xr-x 1 root root  220 Oct 30 17:38 ..

$ ls -1 /usr/lib/systemd/system-generators
netplan
sshd-socket-generator
systemd-debug-generator
systemd-factory-reset-generator
systemd-fstab-generator
systemd-getty-generator
systemd-gpt-auto-generator
systemd-hibernate-resume-generator
systemd-import-generator
systemd-rc-local-generator
systemd-run-generator
systemd-ssh-generator
systemd-system-update-generator
systemd-sysv-generator
systemd-tpm2-generator

$ networkctl list
IDX LINK     TYPE     OPERATIONAL SETUP
  1 lo       loopback carrier     unmanaged
  2 tunl0    tunnel   off         unmanaged
  3 gre0     ipgre    off         unmanaged
  4 gretap0  ether    off         unmanaged
  5 erspan0  ether    off         unmanaged
  6 ip_vti0  tunnel   off         unmanaged
  7 ip6_vti0 tunnel6  off         unmanaged
  8 sit0     sit      off         unmanaged
  9 ip6tnl0  tunnel6  off         unmanaged
 10 ip6gre0  ip6gre   off         unmanaged
 11 host0    ether    routable    configured

11 links listed.

$ networkctl status host0 | grep -E 'State|Network File'
                Network File: /etc/systemd/network/10-lab.network
                       State: routable (configured)
```

**`/usr/lib/systemd/system-generators`** holds programs that systemd runs at the very start of a boot, before it starts any unit, so that they can write configuration for the units that follow. `netplan` is one: at each boot it reads `/etc/netplan` and writes systemd-networkd's files, and networkd, which starts after it, reads them. *Unit files*, in the systemd module, shows the folders generators write in.

**`networkctl list`** is networkd's list of interfaces. The fallback tunnels from *Interfaces with ip* are there too, `unmanaged`: no networkd file names them. `host0` is the lab machine's link to the sandbox, and `configured` says networkd set it up. Its **Network File** is `/etc/systemd/network/10-lab.network`, a networkd file that `lab` writes when it makes the machine: written by hand, not by netplan, which is why `/etc/netplan` has nothing for it.

A fresh Ubuntu server has a file the installer wrote, often `50-cloud-init.yaml`, for its one card:

```yaml
network:
  version: 2
  ethernets:
    enp1s0:
      dhcp4: true
```

and Ubuntu Desktop has `01-network-manager-all.yaml`, which hands every interface to NetworkManager:

```yaml
network:
  version: 2
  renderer: NetworkManager
```

## A first file

YAML writes a tree with indentation. `key: value` is a setting; a key followed by more-indented lines holds a mapping of its own; a list is lines that start with `- `, or `[a, b]` on one line. The indentation is spaces, never tabs, and lines at one level start in the same column. Two spaces for each level is the custom.

A netplan file starts with **`network:`** and, inside it, **`version: 2`**, the only version there is. Then come an optional **`renderer:`**, `networkd` unless something says otherwise, and the interfaces, grouped by their kind:

| Key | Interfaces |
| --- | --- |
| `ethernets` | Cards that exist already, matched by name or by `match:` |
| `dummy-devices` | Dummy interfaces, which netplan creates |
| `virtual-ethernets` | veth pairs, which netplan creates |
| `bridges`, `bonds`, `vlans` | Software switches, joined cards and VLANs, which *Virtual networks* covers |
| `wifis`, `modems`, `tunnels`, `vrfs` | Wi-Fi, mobile broadband, tunnels and routing domains |

Under each interface's name go its settings. Write a file for a dummy interface `dum0`, with two addresses, a route, a resolver and an MTU, and install it in `/etc/netplan` the way most files are written, readable by everyone:

```sh runnable
cat > lab.yaml <<'EOF'
# lab.yaml: a dummy interface with two addresses, a route and a resolver
network:
  version: 2
  renderer: networkd
  dummy-devices:
    dum0:
      addresses:
        - 10.50.0.1/24
        - 2001:db8:50::1/64
      routes:
        - to: 198.51.100.0/24
          via: 10.50.0.254
      nameservers:
        addresses: [10.50.0.53]
        search: [lab.example]
      mtu: 1400
EOF
sudo install -m 644 lab.yaml /etc/netplan/50-lab.yaml
```

| Setting | Means |
| --- | --- |
| `addresses` | A list of addresses with their prefix length, IPv4 and IPv6 together |
| `routes` | A list of routes: each has `to`, the network it reaches, and `via`, the router that leads there |
| `nameservers` | The DNS servers to ask, in `addresses`, and the domains to try a short name in, in `search` |
| `mtu` | The interface's MTU, as `ip link set mtu` sets it |
| `dhcp4`, `dhcp6` | `true` to get addresses from a DHCP server instead, which the *DHCP and address autoconfiguration* module covers |

The `50-` in the name is for the order: netplan reads the files sorted by name, and a later one can add to an earlier one, as *Many files, one configuration* shows.

## generate: what netplan writes

**`netplan generate`** reads every file and writes the renderer's configuration, and does nothing else:

```console runnable
$ sudo netplan generate

** (configure:203): WARNING **: 17:38:36.864: Permissions for /etc/netplan/50-lab.yaml are too open. Netplan configuration should NOT be accessible by others.
```

A netplan file can hold a Wi-Fi password or a VPN's private key, so netplan wants its files readable by root alone, mode 600. It warns and goes on. Give the file that mode, and generate again:

```console runnable
$ sudo chmod 600 /etc/netplan/50-lab.yaml

$ sudo netplan generate

$ ls -l /run/systemd/network
total 8
-rw-r----- 1 root systemd-network  44 Oct 30 17:38 10-netplan-dum0.netdev
-rw-r----- 1 root systemd-network 243 Oct 30 17:38 10-netplan-dum0.network
```

Netplan writes into **`/run/systemd/network`**, one of the three folders networkd reads. `/run` is in memory and empty at each boot, when the generator writes it again, so these files are never edited: the YAML is. They belong to root and to the group `systemd-network`, which networkd runs in, and nobody else may read them:

```console runnable
$ sudo cat /run/systemd/network/10-netplan-dum0.netdev
[NetDev]
Name=dum0
MTUBytes=1400
Kind=dummy

$ sudo cat /run/systemd/network/10-netplan-dum0.network
[Match]
Name=dum0

[Link]
MTUBytes=1400

[Network]
LinkLocalAddressing=ipv6
Address=10.50.0.1/24
Address=2001:db8:50::1/64
DNS=10.50.0.53
Domains=lab.example
ConfigureWithoutCarrier=yes

[Route]
Destination=198.51.100.0/24
Gateway=10.50.0.254
```

A **`.netdev`** file tells networkd to make a virtual interface: `Kind=dummy`, named `dum0`. A **`.network`** file configures interfaces: **`[Match]`** says which, here the one named `dum0`, and the other sections say how. Each YAML setting has its line: the two addresses are two `Address=` lines, the resolver is `DNS=` and `Domains=`, the route is a `[Route]` section, and the MTU is `MTUBytes=`, in both files. Netplan adds two of its own. `LinkLocalAddressing=ipv6` gives the interface an IPv6 link-local address and no IPv4 one, netplan's default. `ConfigureWithoutCarrier=yes` configures it whether or not its link has a carrier, which netplan does for a virtual interface. *systemd-networkd* reads these files section by section.

`generate` wrote files and touched no interface:

```console runnable
$ ip link show dum0
Device "dum0" does not exist.
```

## apply

**`netplan apply`** generates the files, has the renderer read them, and asks udev to look at every network interface again, so that a rename in the YAML takes effect:

```console runnable
$ sudo netplan apply
erspan0: Failed to write 'move' to '/sys/devices/virtual/net/erspan0/uevent': Read-only file system
Ignoring device trigger error: Command '['udevadm', 'trigger', '--action=move', '--subsystem-match=net', '--settle']' returned non-zero exit status 1.

$ echo $?
0
```

The two lines are the lab's, not netplan's. udev is asked to look again by writing `move` to each interface's `uevent` file in `/sys`, and the lab machine is a container whose `/sys` the system mounts read-only. netplan says it ignores the error, and exits 0. On a real machine there is nothing to see. `dum0` is there now:

```console runnable
$ ip -br addr show dum0
dum0             UNKNOWN        10.50.0.1/24 2001:db8:50::1/64 fe80::2a:a8ff:fe56:fa2e/64

$ ip route show dev dum0
10.50.0.0/24 proto kernel scope link src 10.50.0.1
198.51.100.0/24 via 10.50.0.254 proto static

$ networkctl status dum0 --no-pager
● 12: dum0
                 NetDev File: /run/systemd/network/10-netplan-dum0.netdev
                   Link File: /usr/lib/systemd/network/99-default.link
                Network File: /run/systemd/network/10-netplan-dum0.network
                       State: routable (configured)
                Online state: online
                        Type: ether
                        Kind: dummy
                      Driver: dummy
            Hardware Address: 02:2a:a8:56:fa:2e
                         MTU: 1400
                       QDisc: noqueue
IPv6 Address Generation Mode: eui64
    Number of Queues (Tx/Rx): 1/1
                     Address: 10.50.0.1
                              2001:db8:50::1
                              fe80::2a:a8ff:fe56:fa2e
                         DNS: 10.50.0.53
              Search Domains: lab.example
           Activation Policy: up
         Required For Online: yes
```

The addresses are there with the link-local one networkd added, and the route through 10.50.0.254. `proto static` marks a route a program like networkd set from its configuration; the one `ip route add` makes says `proto boot`. **`networkctl status`** names the files networkd used for the interface: the `.netdev` and `.network` netplan wrote, and a **`.link`** file, `99-default.link`, the default that udev applies to every interface for its name and MAC address. **`State: routable (configured)`** says networkd finished, and the interface has an address that reaches beyond its own link. `--no-pager` prints it all instead of opening it in `less`. Run as root, it ends with networkd's last lines in the journal about the interface, which learner may not read.

`DNS` and `Search Domains` went to networkd, which hands them to **systemd-resolved**, the resolver service. The lab machine does not have it, so nothing asks 10.50.0.53 anything; *Hostnames and local names* looks at what the lab does look names up with.

Netplan has a status of its own, **`netplan status`**, which asks networkd, NetworkManager and systemd-resolved what they are doing:

```console runnable
$ sudo netplan status dum0
Error: NetworkManager is not running.
Call failed: The name org.freedesktop.resolve1 was not provided by any .service files
     Online state: offline

● 12: dum0 dummy-device UNKNOWN/UP (networkd: dum0)
      MAC Address: 02:2a:a8:56:fa:2e
        Addresses: 10.50.0.1/24
                   2001:db8:50::1/64
                   fe80::2a:a8ff:fe56:fa2e/64 (link)
           Routes: 10.50.0.0/24 from 10.50.0.1 (link)
                   198.51.100.0/24 via 10.50.0.254 (static)
                   2001:db8:50::/64 metric 256
                   fe80::/64 metric 256

11 inactive interfaces hidden. Use "--all" to show all.
```

The first two lines are the two services the lab does not run: NetworkManager is stopped, and systemd-resolved, `org.freedesktop.resolve1` on the system bus, is not installed. Without them netplan cannot say whether the machine is online, and says `offline`. `(networkd: dum0)` says which renderer has the interface and what it calls it.

## Many files, one configuration

Netplan reads the `*.yaml` files in three folders, **`/lib/netplan`**, **`/etc/netplan`** and **`/run/netplan`**, as one list sorted by file name. A file with the same name in more than one folder is read once: `/run`'s hides `/etc`'s, which hides `/lib`'s. When two files configure the same interface, their settings are merged: a later file's single value replaces an earlier one, and a later list is added to the earlier list. Add a second file for `dum0`, mode 600 from the start:

```sh runnable
cat > more.yaml <<'EOF'
network:
  version: 2
  dummy-devices:
    dum0:
      addresses: [10.50.0.2/24]
      mtu: 9000
EOF
sudo install -m 600 more.yaml /etc/netplan/60-more.yaml
```

**`netplan get`** prints the merged configuration, or the part of it that a dotted key names:

```console runnable
$ sudo netplan get dummy-devices.dum0
addresses:
- "10.50.0.1/24"
- "10.50.0.2/24"
- "2001:db8:50::1/64"
nameservers:
  addresses:
  - 10.50.0.53
  search:
  - lab.example
mtu: 9000
routes:
- to: "198.51.100.0/24"
  via: "10.50.0.254"

$ sudo netplan get dummy-devices.dum0.mtu
9000
```

`60-more.yaml` comes after `50-lab.yaml`, so its MTU replaced 1400, and its address joined the list. Netplan lists IPv4 addresses before IPv6 ones, which puts 10.50.0.2 before the IPv6 address from the first file. It reads the files as root: as anyone else, `netplan get` cannot open them. Apply, and the interface has the merged configuration:

```console runnable
$ sudo netplan apply
dum0: Failed to write 'move' to '/sys/devices/virtual/net/dum0/uevent': Read-only file system
Ignoring device trigger error: Command '['udevadm', 'trigger', '--action=move', '--subsystem-match=net', '--settle']' returned non-zero exit status 1.

$ ip -br addr show dum0
dum0             UNKNOWN        10.50.0.1/24 10.50.0.2/24 2001:db8:50::1/64 fe80::2a:a8ff:fe56:fa2e/64

$ ip link show dum0 | head -n 1
12: dum0: <BROADCAST,NOARP,UP,LOWER_UP> mtu 9000 qdisc noqueue state UNKNOWN mode DEFAULT group default qlen 1000
```

## netplan set

**`netplan set KEY=VALUE`** changes one setting, with the same dotted keys, and saves it in the files. Set the MTU back to 1500, and look at what it did to them:

```console runnable
$ sudo netplan set dummy-devices.dum0.mtu=1500

$ ls -l /etc/netplan
total 8
-rw------- 1 root root  43 Oct 30 17:38 50-lab.yaml
-rw------- 1 root root 324 Oct 30 17:38 60-more.yaml

$ sudo cat /etc/netplan/50-lab.yaml
network:
  version: 2
  renderer: networkd

$ sudo cat /etc/netplan/60-more.yaml
network:
  version: 2
  dummy-devices:
    dum0:
      addresses:
      - "10.50.0.1/24"
      - "10.50.0.2/24"
      - "2001:db8:50::1/64"
      nameservers:
        addresses:
        - 10.50.0.53
        search:
        - lab.example
      mtu: 1500
      routes:
      - to: "198.51.100.0/24"
        via: "10.50.0.254"
```

`set` did more than change a number. It wrote the whole merged definition of `dum0` into one file, the last one that had it, and took `dum0` out of `50-lab.yaml`, with the comment at the top. What it writes is netplan's own layout of the YAML: lists as `- ` lines, addresses in quotes, keys in netplan's order. It changes nothing on the interface: `apply` does that.

A key that no file has goes into a new file, `70-netplan-set.yaml`, or one named with **`--origin-hint`**. A value of `null` deletes a key, and a file left with nothing in it goes too:

```console runnable
$ sudo netplan set --origin-hint 70-lab-vx ethernets.vx0.dhcp4=true

$ ls /etc/netplan
50-lab.yaml  60-more.yaml  70-lab-vx.yaml

$ sudo cat /etc/netplan/70-lab-vx.yaml
network:
  version: 2
  ethernets:
    vx0:
      dhcp4: true

$ sudo netplan set ethernets.vx0=null

$ ls /etc/netplan
50-lab.yaml  60-more.yaml
```

## try: a change with a way back

On a machine reached over SSH, a wrong address in a netplan file cuts off the session that would put it right. **`netplan try`** applies the configuration, asks whether to keep it, and puts the previous one back if nobody answers before the timeout, 120 seconds unless `--timeout` says otherwise. Change `dum0`'s first address in the file, try it, and answer nothing:

```console runnable
$ sudo sed -i 's|10.50.0.1/24|10.50.0.9/24|' /etc/netplan/60-more.yaml

$ sudo netplan try --timeout 10
dum0: Failed to write 'move' to '/sys/devices/virtual/net/dum0/uevent': Read-only file system
Ignoring device trigger error: Command '['udevadm', 'trigger', '--action=move', '--subsystem-match=net', '--settle']' returned non-zero exit status 1.
Do you want to keep these settings?


Press ENTER before the timeout to accept the new configuration


Changes will revert in  1 seconds
Reverting.
dum0: Failed to write 'move' to '/sys/devices/virtual/net/dum0/uevent': Read-only file system
Ignoring device trigger error: Command '['udevadm', 'trigger', '--action=move', '--subsystem-match=net', '--settle']' returned non-zero exit status 1.

$ ip -br addr show dum0
dum0             UNKNOWN        10.50.0.2/24 10.50.0.1/24 2001:db8:50::1/64 fe80::2a:a8ff:fe56:fa2e/64

$ sudo grep -n 10.50.0 /etc/netplan/60-more.yaml
6:      - "10.50.0.9/24"
7:      - "10.50.0.2/24"
11:        - 10.50.0.53
17:        via: "10.50.0.254"
```

The countdown counted down on one line, and at 0 `try` reverted: the interface has 10.50.0.1 again. The file still says 10.50.0.9. `try` put back the files it had generated and the running configuration, and left `/etc/netplan` as it found it, edited: the next `apply`, or the next boot, uses 10.50.0.9. After a revert, put the file right.

Try again, and press Enter at the question:

```console runnable
$ sudo netplan try --timeout 60
dum0: Failed to write 'move' to '/sys/devices/virtual/net/dum0/uevent': Read-only file system
Ignoring device trigger error: Command '['udevadm', 'trigger', '--action=move', '--subsystem-match=net', '--settle']' returned non-zero exit status 1.
Do you want to keep these settings?


Press ENTER before the timeout to accept the new configuration


Changes will revert in 58 seconds
Configuration accepted.

$ ip -br addr show dum0
dum0             UNKNOWN        10.50.0.2/24 10.50.0.9/24 2001:db8:50::1/64 fe80::2a:a8ff:fe56:fa2e/64
```

Accepted, and the file and the interface agree. Over SSH, pressing Enter is the proof that the new configuration still reaches the machine: a session it cut off cannot press it.

**`--config-file FILE`** tries a file that is not in `/etc/netplan` yet. `try` backs up `/etc/netplan` first, copies the file in, and on a revert puts the folder back as it was, so nothing is left behind. Accepted, the file stays:

```sh runnable
cat > trial.yaml <<'EOF'
network:
  version: 2
  dummy-devices:
    dum0:
      mtu: 1280
EOF
```

```console runnable
$ sudo netplan try --config-file trial.yaml --timeout 60

** (process:1010): WARNING **: 17:39:00.121: Permissions for trial.yaml are too open. Netplan configuration should NOT be accessible by others.

** (configure:1012): WARNING **: 17:39:00.123: Permissions for /etc/netplan/tri.1793381940.1215599.yaml are too open. Netplan configuration should NOT be accessible by others.

** (process:1010): WARNING **: 17:39:00.189: Permissions for /etc/netplan/tri.1793381940.1215599.yaml are too open. Netplan configuration should NOT be accessible by others.
dum0: Failed to write 'move' to '/sys/devices/virtual/net/dum0/uevent': Read-only file system
Ignoring device trigger error: Command '['udevadm', 'trigger', '--action=move', '--subsystem-match=net', '--settle']' returned non-zero exit status 1.

** (process:1010): WARNING **: 17:39:00.274: Permissions for /etc/netplan/tri.1793381940.1215599.yaml are too open. Netplan configuration should NOT be accessible by others.
Do you want to keep these settings?


Press ENTER before the timeout to accept the new configuration


Changes will revert in 58 seconds
Configuration accepted.

$ ls -l /etc/netplan
total 12
-rw------- 1 root root  43 Oct 30 17:38 50-lab.yaml
-rw------- 1 root root 324 Oct 30 17:38 60-more.yaml
-rw-rw-r-- 1 root root  65 Oct 30 17:39 tri.1793381940.1215599.yaml

$ ip link show dum0 | head -n 1
12: dum0: <BROADCAST,NOARP,UP,LOWER_UP> mtu 1280 qdisc noqueue state UNKNOWN mode DEFAULT group default qlen 1000
```

netplan warned about the file's mode at each step that read it: `trial.yaml` itself, then its copy. The copy stayed under a name `try` made up, `tri.` and the time, with the mode it had in the home folder, 664, readable by everyone, which every later `generate` warns about. Give it a name that says what it is, and the mode netplan wants:

```console runnable
$ sudo mv /etc/netplan/tri.*.yaml /etc/netplan/70-mtu.yaml

$ sudo chmod 600 /etc/netplan/70-mtu.yaml

$ sudo netplan generate
```

## Mistakes netplan catches

`generate`, `apply` and `try` read every file before they change anything, and stop at the first one they cannot read, with its name, line and column. A file with a misspelt key:

```sh runnable
cat > bad.yaml <<'EOF'
network:
  version: 2
  dummy-devices:
    dum5:
      address: [10.55.0.1/24]
EOF
sudo install -m 600 bad.yaml /etc/netplan/80-bad.yaml
```

```console runnable
$ sudo netplan generate
/etc/netplan/80-bad.yaml:5:7: Error in network definition: unknown key 'address'
      address: [10.55.0.1/24]
      ^

$ echo $?
1

$ sudo netplan apply
/etc/netplan/80-bad.yaml:5:7: Error in network definition: unknown key 'address'
      address: [10.55.0.1/24]
      ^

$ echo $?
78
```

`5:7` is line 5, column 7, and the `^` points at it. `apply` changed nothing and exited 78, which is `EX_CONFIG`, a configuration error. The other files' settings were not applied either: one bad file stops them all. At boot, when `/run` starts empty, the generator stops the same way and writes nothing, and networkd has no netplan configuration for any interface. Run `netplan generate` after every edit. A list written as one value, and a tab:

```console runnable
$ sudo sed -i 's|address: \[10.55.0.1/24\]|addresses: 10.55.0.1/24|' /etc/netplan/80-bad.yaml

$ sudo netplan generate
/etc/netplan/80-bad.yaml:5:18: Error in network definition: expected sequence
      addresses: 10.55.0.1/24
                 ^

$ sudo sed -i 's|^      addresses: 10.55.0.1/24|\taddresses: [10.55.0.1/24]|' /etc/netplan/80-bad.yaml

$ sudo netplan generate
/etc/netplan/80-bad.yaml:5:1: Invalid YAML: tabs are not allowed for indent:
	addresses: [10.55.0.1/24]
^

$ sudo rm /etc/netplan/80-bad.yaml
```

A **sequence** is YAML's word for a list: `addresses` is always one, even with a single address. One mistake netplan only warns about: **`gateway4`** and **`gateway6`**, which many guides still use for the default route. They work, and netplan says so every time:

```sh runnable
cat > gw.yaml <<'EOF'
network:
  version: 2
  dummy-devices:
    dum4:
      addresses: [10.54.0.1/24]
      gateway4: 10.54.0.254
EOF
sudo install -m 600 gw.yaml /etc/netplan/55-gw.yaml
```

```console runnable
$ sudo netplan generate

** (configure:1469): WARNING **: 17:39:10.319: `gateway4` has been deprecated, use default routes instead.
See the 'Default routes' section of the documentation for more details.

$ sudo sed -i 's|      gateway4: 10.54.0.254|      routes:\n        - to: default\n          via: 10.54.0.254|' /etc/netplan/55-gw.yaml

$ sudo netplan get dummy-devices.dum4
addresses:
- "10.54.0.1/24"
routes:
- to: "default"
  via: "10.54.0.254"

$ sudo netplan generate

$ sudo grep -A2 Route /run/systemd/network/10-netplan-dum4.network
[Route]
Destination=0.0.0.0/0
Gateway=10.54.0.254

$ sudo rm /etc/netplan/55-gw.yaml

$ sudo netplan generate
```

**`to: default`** is the default route, `0.0.0.0/0` for IPv4 and `::/0` for IPv6: *Routing* explains what that is. The file was only generated, never applied, and removed: the lab machine's default route goes through `host0`, and a second one on `dum4` would compete with it.

## The other renderer

**`renderer: NetworkManager`** hands interfaces to NetworkManager. Under one interface it hands that one; under a kind such as `dummy-devices`, all of that kind; at the top, under `network:`, every interface in every file that does not choose for itself. Give a new interface to NetworkManager, and see what `generate` writes:

```sh runnable
cat > nm.yaml <<'EOF'
network:
  version: 2
  dummy-devices:
    dum3:
      renderer: NetworkManager
      addresses: [10.53.0.1/24]
EOF
sudo install -m 600 nm.yaml /etc/netplan/80-nm.yaml
```

```console runnable
$ sudo netplan generate

$ ls /run/systemd/network /run/NetworkManager/system-connections
/run/NetworkManager/system-connections:
netplan-dum3.nmconnection

/run/systemd/network:
10-netplan-dum0.netdev  10-netplan-dum0.network

$ sudo cat /run/NetworkManager/system-connections/netplan-dum3.nmconnection
[connection]
id=netplan-dum3
type=dummy
interface-name=dum3

[ipv4]
method=manual
address1=10.53.0.1/24

[ipv6]
method=ignore
```

`dum0` stayed with networkd, and `dum3` became a NetworkManager **connection profile**, a **keyfile** in `/run/NetworkManager/system-connections`, the folder for profiles that last until a reboot. `[connection]` names it and the interface it is for, and `[ipv4]` says the address is set by hand, `manual`, rather than by DHCP. NetworkManager is not running in the lab, so nothing has `dum3` yet: *NetworkManager* starts it and reads its profiles. Now a renderer at the top, as Ubuntu Desktop's `01-network-manager-all.yaml` has it:

```sh runnable
cat > all.yaml <<'EOF'
network:
  version: 2
  renderer: NetworkManager
EOF
sudo install -m 600 all.yaml /etc/netplan/01-nm.yaml
```

```console runnable
$ sudo netplan generate

$ ls /run/systemd/network /run/NetworkManager/system-connections
/run/NetworkManager/system-connections:
netplan-dum3.nmconnection

/run/systemd/network:
10-netplan-dum0.netdev  10-netplan-dum0.network
```

`dum0` did not move. `50-lab.yaml` still has `renderer: networkd` at its top, from the first file of this lesson, and it is read after `01-nm.yaml`: of the two, the later one counted. Take that line out, and only `01-nm.yaml` names a renderer:

```console runnable
$ sudo sed -i '/renderer: networkd/d' /etc/netplan/50-lab.yaml

$ sudo netplan generate

$ ls /run/systemd/network /run/NetworkManager/system-connections
/run/NetworkManager/system-connections:
netplan-dum0.nmconnection  netplan-dum3.nmconnection

/run/systemd/network:
```

Now `01-nm.yaml`, which names no interface, decided for `dum0`, which `60-more.yaml` and `70-mtu.yaml` describe without a renderer. `generate` writes both folders from nothing each time, so `dum0`'s networkd files went when it moved. A renderer under an interface or its kind, like `dum3`'s, wins over the one at the top. Take both files away, and with no renderer anywhere `dum0` is networkd's again, the default:

```console runnable
$ sudo rm /etc/netplan/01-nm.yaml /etc/netplan/80-nm.yaml

$ sudo netplan generate

$ ls /run/systemd/network /run/NetworkManager/system-connections
/run/NetworkManager/system-connections:

/run/systemd/network:
10-netplan-dum0.netdev  10-netplan-dum0.network
```

Leave the lab machine:

```console runnable
$ exit
logout
```

## Cleaning up

```console runnable
$ lab stop
```

`lab stop` throws the machine away, and with it `/etc/netplan` and `dum0`. On a real machine, delete the file in `/etc/netplan` and run `netplan apply`: networkd stops configuring the interface, and one that netplan made, like `dum0`, can go with `ip link delete`.

## Mistakes

- **Editing the files in `/run`.** They are written again at every `generate` and every boot. Edit the YAML in `/etc/netplan`.
- **Indenting with tabs.** YAML refuses them: spaces, and the same number at each level.
- **Writing a list as one value.** `addresses: 10.0.0.5/24` is "expected sequence": `[10.0.0.5/24]`, or a `- ` line.
- **Leaving a file readable by everyone.** netplan warns at every run, and a file with a Wi-Fi password or a key gives it away. Mode 600.
- **Running `apply` on a machine you reach over the network.** A wrong address cuts you off. `netplan try`, and Enter only once you know you still reach it.
- **Trusting a revert to undo the edit.** `try` puts the running configuration back and leaves the file edited; the next boot uses it. Put the file right, or try changes with `--config-file`.
- **Keeping comments in a file you change with `netplan set`.** It rewrites the files in its own layout, and can move a whole interface from one file to another.
- **Using `gateway4`.** It is deprecated: a route `to: default`.
- **Handing everything to NetworkManager in one file and keeping `renderer: networkd` in a later one.** The later one counts, and nothing moves.
- **Rebooting without `netplan generate`.** One broken file and the machine comes up with none of netplan's configuration.

## Check yourself

```quiz
id: np-generate
question: "What does `sudo netplan generate` change?"
options:
  - text: "The renderer's files in `/run`: no interface changes until the renderer reads them"
    correct: true
  - "The interfaces, at once, as the YAML says"
  - "The YAML files in `/etc/netplan`, in netplan's layout"
  - "Nothing: it only checks the files for mistakes"
explain: "`generate` writes networkd's `.netdev` and `.network` files, or NetworkManager's keyfiles. `apply` generates and has the renderer read them; the generator does the same at boot."
```

```quiz
id: np-mode
question: "Why does netplan warn that a file's permissions are too open?"
options:
  - text: "A netplan file can hold a password or a private key, so it should be readable by root alone"
    correct: true
  - "netplan cannot read a file that others can read"
  - "networkd refuses files that are not mode 600"
  - "Another user could change the network with it"
explain: "Mode 644 lets everyone read the file; nobody but root can write it either way. netplan warns and goes on: `chmod 600`."
```

```quiz
id: np-merge
question: "`50-a.yaml` gives `eth0` `addresses: [10.0.0.5/24]` and `mtu: 1500`; `60-b.yaml` gives it `addresses: [10.0.0.6/24]` and `mtu: 9000`. What does `eth0` get?"
options:
  - text: "Both addresses, and MTU 9000"
    correct: true
  - "10.0.0.6/24 and MTU 9000: the later file replaces the earlier one"
  - "10.0.0.5/24 and MTU 1500: the first file for an interface wins"
  - "Nothing: two files may not name the same interface"
explain: "Settings merge in the order of the files' names: a later list is added to the earlier one, and a later single value replaces it."
```

```quiz
id: np-revert
question: "You edit an address in `/etc/netplan/50-lab.yaml`, run `sudo netplan try`, and let it time out. What is true afterwards?"
options:
  - text: "The interface has the old address, the file the new one, and the next boot uses the new one"
    correct: true
  - "The interface and the file both have the old address"
  - "The interface keeps the new address until the next boot"
  - "The file is renamed so that it is not used again"
explain: "Without `--config-file`, `try` backs up the generated files and the running state, not `/etc/netplan`. Put the file right after a revert."
```

```quiz
id: np-set
question: "`dum0` is in `50-lab.yaml` and `60-more.yaml`. What does `sudo netplan set dummy-devices.dum0.mtu=1500` do?"
options:
  - text: "Writes all of `dum0`'s settings into `60-more.yaml` with the new MTU, and takes `dum0` out of `50-lab.yaml`"
    correct: true
  - "Changes the `mtu` line in the file that had one, and nothing else"
  - "Adds a new file with the MTU, `70-netplan-set.yaml`"
  - "Sets the MTU on the interface, and changes no file"
explain: "`set` saves the merged definition in one file, in its own layout, and leaves the interface alone until `apply`."
```

```quiz
id: np-renderer
question: "`01-nm.yaml` has only `renderer: NetworkManager` under `network:`. `50-lab.yaml` gives `dum0` an address and no renderer. Who configures `dum0`?"
options:
  - text: "NetworkManager: a renderer at the top applies to every interface that does not name one"
    correct: true
  - "systemd-networkd: `01-nm.yaml` names no interface"
  - "systemd-networkd: `50-lab.yaml` comes later and its default wins"
  - "Neither: the two files disagree, and generate stops"
explain: "This is how Ubuntu Desktop hands everything to NetworkManager. A renderer under the interface, or under its kind, would win."
```

```quiz
id: np-error
question: "One of five files in `/etc/netplan` has a tab in it. What does `sudo netplan apply` do?"
options:
  - text: "Prints the file, line and column, changes nothing, and exits with a non-zero status"
    correct: true
  - "Applies the other four files and skips that one"
  - "Applies everything up to the tab"
  - "Replaces the tab with spaces and applies"
explain: "netplan reads every file before it changes anything, and one it cannot read stops it. At boot the generator stops the same way."
```

```command
id: np-try-cmd
question: "Apply the netplan configuration, and have it put back unless you accept within 30 seconds."
accept:
  - "sudo netplan try --timeout 30"
  - "sudo netplan try --timeout=30"
  - "netplan try --timeout 30"
pattern: '^(sudo )?netplan try --timeout[ =]30$'
explain: "`try` waits for Enter, and reverts when the timeout passes without one."
```

```command
id: np-get-cmd
question: "Print the MTU that the netplan files give `eth0`, all of them merged."
accept:
  - "sudo netplan get ethernets.eth0.mtu"
  - "netplan get ethernets.eth0.mtu"
pattern: '^(sudo )?netplan get ethernets\.eth0\.mtu$'
explain: "`get` takes the same dotted keys as `set`, and reads the files as netplan merges them."
```

## Practice

```task
id: np-static
title: A dummy interface that lasts
goal: |
  In the lab machine, give it a dummy interface `dum1` with the address `10.61.0.1/24` and the MTU 1400, in a netplan file of its own, `/etc/netplan/60-task.yaml`, that root alone can read. Apply it, so that `dum1` has them now, from systemd-networkd.
setup: |
  lab stop
hints:
  - 'Dummy interfaces go under `dummy-devices:`, and `addresses` is a list.'
  - '`sudo chmod 600` the file, and `sudo netplan generate` to check it.'
  - '`sudo netplan apply` makes the interface. `networkctl status dum1` names the files networkd used.'
checks:
  - name: /etc/netplan/60-task.yaml belongs to root, with mode 600
    run: lab run 'stat -c "%U %a" /etc/netplan/60-task.yaml'
    expect: root 600
  - name: netplan generate reads every file without an error
    run: lab run 'netplan generate >/dev/null 2>&1; echo "exit $?"'
    expect: exit 0
  - name: netplan gives dum1 the address 10.61.0.1/24 and the MTU 1400
    run: lab run 'netplan get dummy-devices.dum1.addresses; netplan get dummy-devices.dum1.mtu'
    match: '- "?10\.61\.0\.1/24"?\n1400'
  - name: dum1 has 10.61.0.1/24 and the MTU 1400
    run: lab run 'i=0; while ! ip -br addr show dum1 2>/dev/null | grep -q 10.61.0.1/24 && [ $i -lt 20 ]; do sleep 0.5; i=$((i+1)); done; ip -br -4 addr show dum1 | tr -s " "; cat /sys/class/net/dum1/mtu 2>&1'
    match: 'dum1 \S+ 10\.61\.0\.1/24\n1400'
  - name: systemd-networkd configures dum1 from the file netplan wrote
    run: |
      lab run 'networkctl status dum1 --no-pager 2>&1 | sed -n "s/^ *Network File: //p"'
    expect: /run/systemd/network/10-netplan-dum1.network
solution: |
  lab run 'printf "%s\n" "network:" "  version: 2" "  dummy-devices:" "    dum1:" "      addresses: [10.61.0.1/24]" "      mtu: 1400" > /etc/netplan/60-task.yaml'
  lab run 'chmod 600 /etc/netplan/60-task.yaml'
  lab run 'netplan apply'
  lab run 'ip -br addr show dum1'
```

```task
id: np-fix
title: A file netplan cannot read
goal: |
  In the lab machine, `/etc/netplan/50-office.yaml` should give a dummy interface `dum2` the address `10.62.0.1/24` and a route to `192.0.2.0/24` through `10.62.0.254`, but `netplan generate` stops at it. Put it right, keep its name and its mode, and apply it.
setup: |
  lab stop
  lab run 'printf "%s\n" "network:" "  version: 2" "  dummy-devices:" "    dum2:" "      address: 10.62.0.1/24" "      routes:" "        - to: 192.0.2.0/24" "          via: 10.62.0.254" > /etc/netplan/50-office.yaml; chmod 600 /etc/netplan/50-office.yaml'
hints:
  - '`sudo netplan generate` names the line and the column of the first mistake. Run it again after each fix.'
  - 'The key is `addresses`, and it is a list even with one address.'
  - '`sudo sed -i`, or an editor run with `sudo`, changes the file and keeps its mode.'
checks:
  - name: netplan generate reads every file without an error
    run: lab run 'netplan generate >/dev/null 2>&1; echo "exit $?"'
    expect: exit 0
  - name: 50-office.yaml is still there, with mode 600
    run: lab run 'stat -c %a /etc/netplan/50-office.yaml'
    expect: "600"
  - name: dum2 has 10.62.0.1/24
    run: lab run 'i=0; while ! ip -br addr show dum2 2>/dev/null | grep -q 10.62.0.1/24 && [ $i -lt 20 ]; do sleep 0.5; i=$((i+1)); done; ip -br -4 addr show dum2 | tr -s " "'
    match: 'dum2 \S+ 10\.62\.0\.1/24'
  - name: networkd routes 192.0.2.0/24 through 10.62.0.254 on dum2
    run: lab run 'i=0; while ! ip route show 192.0.2.0/24 | grep -q via && [ $i -lt 20 ]; do sleep 0.5; i=$((i+1)); done; ip route show 192.0.2.0/24'
    match: '192\.0\.2\.0/24 via 10\.62\.0\.254 dev dum2 proto static( .*)?'
solution: |
  lab run 'sed -i "s|address: 10.62.0.1/24|addresses: [10.62.0.1/24]|" /etc/netplan/50-office.yaml'
  lab run 'netplan generate'
  lab run 'netplan apply'
  lab run 'ip route show dev dum2'
```

```task
id: np-route
title: A route that lasts
goal: |
  In the lab machine, `dum3` has the address `10.63.0.1/24` from `/etc/netplan/50-lab.yaml`, and someone added a route to `203.0.113.0/24` through `10.63.0.254` with `ip route add`. Make the route last: in netplan, applied, so that networkd sets it, as `proto static` shows.
setup: |
  lab stop
  lab run 'printf "%s\n" "network:" "  version: 2" "  dummy-devices:" "    dum3:" "      addresses: [10.63.0.1/24]" > /etc/netplan/50-lab.yaml; chmod 600 /etc/netplan/50-lab.yaml; netplan apply 2>/dev/null; i=0; while ! ip -br addr show dum3 2>/dev/null | grep -q 10.63.0.1 && [ $i -lt 20 ]; do sleep 0.5; i=$((i+1)); done; ip route add 203.0.113.0/24 via 10.63.0.254 dev dum3'
hints:
  - 'A route is an entry in the interface''s `routes:` list, with `to:` and `via:`.'
  - '`sudo netplan get dummy-devices.dum3` shows what netplan has for it.'
  - '`ip route show 203.0.113.0/24` says `proto boot` for the route `ip` added, and `proto static` once networkd sets it.'
checks:
  - name: netplan generate reads every file without an error
    run: lab run 'netplan generate >/dev/null 2>&1; echo "exit $?"'
    expect: exit 0
  - name: netplan has a route to 203.0.113.0/24 through 10.63.0.254 for dum3
    run: |
      lab run 'netplan get dummy-devices.dum3.routes | tr -d "\"" | grep -E "to: 203.0.113.0/24|via: 10.63.0.254" | sed "s/^[ -]*//"'
    expect: |
      to: 203.0.113.0/24
      via: 10.63.0.254
  - name: the route to 203.0.113.0/24 goes through 10.63.0.254 on dum3, set by networkd
    run: lab run 'i=0; while ! ip route show 203.0.113.0/24 | grep -q "proto static" && [ $i -lt 20 ]; do sleep 0.5; i=$((i+1)); done; ip route show 203.0.113.0/24'
    match: '203\.0\.113\.0/24 via 10\.63\.0\.254 dev dum3 proto static( .*)?'
solution: |
  lab run 'netplan set dummy-devices.dum3.routes="[{to: 203.0.113.0/24, via: 10.63.0.254}]"'
  lab run 'netplan apply'
  lab run 'ip route show 203.0.113.0/24'
```
