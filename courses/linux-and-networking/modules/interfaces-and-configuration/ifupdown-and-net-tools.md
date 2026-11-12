---
id: ifupdown-and-net-tools
title: "ifupdown and net-tools"
summary: "Write a stanza in `/etc/network/interfaces.d`, bring it up and down with `ifup` and `ifdown`, run scripts when it changes, read the mistakes `ifup` reports, read a Red Hat `ifcfg` file, and use `ifconfig`, `route`, `arp` and `netstat` beside the `ip` and `ss` commands that replaced them, including the addresses `ifconfig` cannot see."
minutes: 45
objectives:
  - Read and write stanzas in `/etc/network/interfaces`, with `auto`, `iface`, addresses and the `pre-up`, `up`, `down` and `post-down` commands
  - Bring interfaces up and down with `ifup` and `ifdown`, and read their state with `ifquery` and `/run/network/ifstate`
  - Run a script for every interface ifupdown brings up, from `/etc/network/if-up.d`
  - Read a Red Hat `ifcfg` file in `/etc/sysconfig/network-scripts`
  - Read `ifconfig`, `route -n`, `arp -n` and `netstat` output, and say what each looks like with `ip` and `ss`
  - Find the addresses `ifconfig` does not show
sources:
  - title: "interfaces(5)"
    url: https://manpages.debian.org/trixie/ifupdown/interfaces.5.en.html
  - title: "ifup(8), ifdown and ifquery"
    url: https://manpages.debian.org/trixie/ifupdown/ifup.8.en.html
  - title: "Debian Reference: Network setup"
    url: https://www.debian.org/doc/manuals/debian-reference/ch05.en.html
  - title: "ifconfig(8)"
    url: https://manpages.debian.org/trixie/net-tools/ifconfig.8.en.html
  - title: "Red Hat: ifcfg files and NetworkManager"
    url: https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html/configuring_and_managing_networking/assembly_networkmanager-connection-profiles-in-keyfile-format_configuring-and-managing-networking
  - title: "LPI 109.3: Basic network troubleshooting"
    url: https://wiki.lpi.org/wiki/LPIC-1_Objectives_V5.0#109.3_Basic_network_troubleshooting
resources:
  - title: "Debian wiki: NetworkConfiguration"
    url: https://wiki.debian.org/NetworkConfiguration
    kind: guide
    note: "ifupdown on Debian, from one card with DHCP to bridges, bonds, VLANs and several addresses, and where it meets NetworkManager."
  - title: "Deprecated Linux networking commands and their replacements"
    url: https://www.tecmint.com/deprecated-linux-networking-commands-and-their-replacements/
    kind: reference
    note: "A longer table of net-tools commands and the `ip` and `ss` commands that replace them."
---

## /etc/network/interfaces

**ifupdown** is Debian's oldest way to configure interfaces: a file of **stanzas**, `/etc/network/interfaces`, and the commands `ifup` and `ifdown` that apply them. A Debian server installed without a desktop still uses it, and so do many older Ubuntu machines. The lab machine has it, with nothing configured:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ cat /etc/network/interfaces
# interfaces(5) file used by ifup(8) and ifdown(8)
# Include files from /etc/network/interfaces.d:
source /etc/network/interfaces.d/*

$ ls /etc/network
if-down.d  if-post-down.d  if-pre-up.d  if-up.d  interfaces  interfaces.d

$ systemctl is-enabled networking
disabled

$ systemctl cat networking | grep -E '^Exec'
ExecStart=/usr/sbin/ifup -a --read-environment
ExecStart=-/bin/sh -c 'if [ -f /run/network/restart-hotplug ]; then /usr/sbin/ifup -a --read-environment --allow=hotplug; fi'
ExecStop=/usr/sbin/ifdown -a --read-environment --exclude=lo
ExecStopPost=/usr/bin/touch /run/network/restart-hotplug
```

**`source`** reads more files into this one, here every file in `interfaces.d`. At boot, `networking.service` runs `ifup -a`, which brings up every interface marked `auto`; in the lab machine networkd configures `host0`, and the service is off. Write a stanza for a dummy interface `dm0`:

```sh runnable
cat > dm0 <<'EOF'
auto dm0
iface dm0 inet static
    address 10.90.0.1/24
    pre-up ip link add dm0 type dummy
    up ip route add 192.0.2.0/24 via 10.90.0.254 dev dm0
    post-down ip link del dm0
EOF
sudo install -m 644 dm0 /etc/network/interfaces.d/
```

| Line | Means |
| --- | --- |
| `auto dm0` | `ifup -a` brings it up, at boot too |
| `allow-hotplug eth0` | Brought up when the card appears, by udev, rather than at boot |
| `iface dm0 inet static` | A stanza for `dm0`'s IPv4 (`inet6` for IPv6), with a method: `static`, `dhcp`, `manual` for none, `loopback` |
| `address 10.90.0.1/24` | The address; `netmask 255.255.255.0` is the older way to give the length |
| `gateway`, `mtu`, `hwaddress` | The default route's router, the MTU, the MAC address |
| `pre-up`, `up`, `down`, `post-down` | Commands run before the interface is configured, after it, before it is taken down, and after |

The indented lines belong to the `iface` line above them. ifupdown does not make interfaces, so a dummy needs `pre-up` to make it and `post-down` to delete it; a card is there already. **`ifquery`** reads the files as `ifup` will:

```console runnable
$ ifquery --list
lo
dm0

$ ifquery dm0
address: 10.90.0.1
pre-up: ip link add dm0 type dummy
up: ip route add 192.0.2.0/24 via 10.90.0.254 dev dm0
post-down: ip link del dm0
broadcast: 10.90.0.255
netmask: 255.255.255.0
```

`--list` names the interfaces marked `auto`, with `lo`, which ifupdown adds by itself. `ifquery dm0` shows the stanza with what ifupdown worked out from it: the netmask and the broadcast address.

## ifup and ifdown

```console runnable
$ ifup dm0
ifup: failed to open lockfile /run/network/ifstate.dm0: No such file or directory

$ sudo ifup -v dm0
ifup: parsing file /etc/network/interfaces.d/dm0

ifup: configuring interface dm0=dm0 (inet)
ip link add dm0 type dummy
run-parts --exit-on-error --verbose /etc/network/if-pre-up.d
run-parts: executing /etc/network/if-pre-up.d/bridge
run-parts: executing /etc/network/if-pre-up.d/ethtool
ip addr add 10.90.0.1/255.255.255.0 broadcast 10.90.0.255 	  dev dm0 label dm0
ip link set dev dm0   up

ip route add 192.0.2.0/24 via 10.90.0.254 dev dm0
run-parts --exit-on-error --verbose /etc/network/if-up.d
run-parts: executing /etc/network/if-up.d/chrony
run-parts: executing /etc/network/if-up.d/ethtool
run-parts: executing /etc/network/if-up.d/resolved
```

As learner, `ifup` cannot take its lock file in `/run/network`, which only root writes; on a fresh machine the folder is not there yet, and the first `sudo ifup` makes it. **`-v`** prints each command as ifupdown runs it: the `pre-up` line, the scripts in `/etc/network/if-pre-up.d`, then `ip addr add` and `ip link set up`, which is all a `static` stanza does, then the `up` line and the scripts in `if-up.d`. ifupdown is a list of `ip` commands, written down. The result, and what ifupdown recorded:

```console runnable
$ ip -br addr show dm0
dm0              UNKNOWN        10.90.0.1/24 fe80::207b:87ff:fe58:2bdd/64

$ ip route show dev dm0
10.90.0.0/24 proto kernel scope link src 10.90.0.1
192.0.2.0/24 via 10.90.0.254

$ cat /run/network/ifstate
dm0=dm0

$ sudo ifup dm0
ifup: interface dm0 already configured
```

**`/run/network/ifstate`** lists the interfaces ifupdown has brought up, with the stanza each one used: `dm0=dm0`, as one stanza can configure an interface of another name. ifupdown goes by this file, not by the interface: it refuses to bring up `dm0` twice, and it does not notice changes made with `ip`. A changed stanza is applied with `ifdown` and `ifup`:

```console runnable
$ sudo ifdown dm0

$ ip link show dm0
Device "dm0" does not exist.

$ cat /run/network/ifstate

$ sudo ifdown dm0
ifdown: interface dm0 not configured

$ sudo ifup -a

$ ip -br addr show dm0
dm0              UNKNOWN        10.90.0.1/24 fe80::207b:87ff:fe58:2bdd/64
```

`ifdown` took the address off, ran `post-down`, which deleted the dummy, and emptied `ifstate`. `ifup -a` brought up every `auto` interface, as at boot.

## Scripts for every interface

The scripts in `/etc/network/if-pre-up.d`, `if-up.d`, `if-down.d` and `if-post-down.d` run for every interface, as packages need: `chrony` asks the time servers again when a link comes up, `resolved` hands DNS servers to systemd-resolved. Each gets the interface and its stanza in its environment. Write one that records them:

```sh runnable
printf '%s\n' '#!/bin/sh' > zz-lab
cat >> zz-lab <<'EOF'
echo "$IFACE $MODE $PHASE $ADDRFAM $METHOD $IF_ADDRESS" >> /run/ifhooks
EOF
sudo install -m 755 zz-lab /etc/network/if-up.d/
```

The first line, `#!/bin/sh`, is written by `printf` because bash would read the `!` in a typed heredoc as a command from its history. `run-parts` runs only executable files, with names of letters, digits, `-` and `_`, in the order of their names: `zz-lab` runs last, and `zz-lab.sh` would not run at all. **`run-parts --test`** lists the files it would run, without running them:

```console runnable
$ run-parts --test /etc/network/if-up.d
/etc/network/if-up.d/chrony
/etc/network/if-up.d/ethtool
/etc/network/if-up.d/resolved
/etc/network/if-up.d/zz-lab

$ sudo ifdown dm0

$ sudo ifup dm0

$ cat /run/ifhooks
dm0 start post-up inet static 10.90.0.1
```

| Variable | Holds |
| --- | --- |
| `IFACE` | The interface |
| `MODE`, `PHASE` | `start` or `stop`; `pre-up`, `post-up`, `pre-down`, `post-down` |
| `ADDRFAM`, `METHOD` | `inet` or `inet6`; `static`, `dhcp`, `manual` |
| `IF_ADDRESS`, `IF_MTU`, … | Each line of the stanza, in capitals after `IF_` |

## Mistakes ifup reports

```sh runnable
cat > dm1 <<'EOF'
iface dm1 inet static
    adress 10.91.0.1/24
    pre-up ip link add dm1 type dummy
EOF
sudo install -m 644 dm1 /etc/network/interfaces.d/
```

```console runnable
$ sudo ifup dm1
ifup: missing required variable: address
ifup: missing required configuration variables for interface dm1/inet
ifup: failed to bring up dm1

$ echo $?
1

$ sudo ifup nosuch
ifup: unknown interface nosuch

$ sudo rm /etc/network/interfaces.d/dm1
```

`adress` is not a word ifupdown knows, and a `static` stanza needs an `address`. Have it ask for DHCP on `ve1`, a veth made by hand:

```console runnable
$ sudo ip link add ve0 type veth peer name ve1

$ printf '%s\n' 'iface ve1 inet dhcp' | sudo tee /etc/network/interfaces.d/ve1
iface ve1 inet dhcp

$ sudo ifup ve1
No DHCP client software found!
ifup: failed to bring up ve1

$ sudo rm /etc/network/interfaces.d/ve1

$ sudo ip link del ve0
```

**`inet dhcp`** runs a DHCP client program, `dhclient`, `dhcpcd` or `udhcpc`, and this machine has none of them; networkd and NetworkManager have DHCP clients of their own. Deleting `ve0` deletes its peer `ve1` too.

## Red Hat's network-scripts

Red Hat, CentOS and Fedora kept each interface in a file of shell variables, **`/etc/sysconfig/network-scripts/ifcfg-NAME`**, which their own `ifup` and `ifdown` read. A machine with a fixed address had:

```sh
# /etc/sysconfig/network-scripts/ifcfg-eth0
DEVICE=eth0
TYPE=Ethernet
ONBOOT=yes
BOOTPROTO=none
IPADDR=192.0.2.10
PREFIX=24
GATEWAY=192.0.2.1
DNS1=192.0.2.53
MTU=9000
```

| Variable | Means |
| --- | --- |
| `DEVICE`, `TYPE` | The interface, and its kind: `Ethernet`, `Bridge`, `Bond`, `Vlan` |
| `ONBOOT=yes` | Bring it up at boot |
| `BOOTPROTO` | `none` or `static` for fixed addresses, `dhcp` for a lease |
| `IPADDR`, `PREFIX` | The address and its prefix length; `NETMASK=255.255.255.0` in older files; `IPADDR1`, `PREFIX1` for a second |
| `GATEWAY`, `DNS1`, `DNS2` | The default route's router, and DNS servers |
| `NM_CONTROLLED=no` | Leave it to the old scripts, not NetworkManager |

Since Red Hat Enterprise Linux 7, NetworkManager reads these files itself, and `ifup eth0` asks it to activate the profile. Red Hat Enterprise Linux 9 writes new profiles as keyfiles and calls `ifcfg` files deprecated; `nmcli connection migrate` turns them into keyfiles. They are still on many running servers.

## ifconfig and what it cannot see

**net-tools** is the package of `ifconfig`, `route`, `arp` and `netstat`, the commands every Unix had before `ip`. They still work, and books and runbooks still use them:

```console runnable
$ ifconfig dm0
dm0: flags=195<UP,BROADCAST,RUNNING,NOARP>  mtu 1500
        inet 10.90.0.1  netmask 255.255.255.0  broadcast 10.90.0.255
        inet6 fe80::207b:87ff:fe58:2bdd  prefixlen 64  scopeid 0x20<link>
        ether 22:7b:87:58:2b:dd  txqueuelen 1000  (Ethernet)
        RX packets 0  bytes 0 (0.0 B)
        RX errors 0  dropped 0  overruns 0  frame 0
        TX packets 1  bytes 70 (70.0 B)
        TX errors 0  dropped 0 overruns 0  carrier 0  collisions 0
```

The flags, the MTU, the address with its netmask and broadcast address, the link-local IPv6 address, the MAC address and the counters of packets in (`RX`) and out (`TX`). Give `dm0` two more addresses with `ip`, one with a **label**, a name for an address, and a third with `ifconfig`:

```console runnable
$ sudo ip addr add 10.90.1.1/24 dev dm0

$ sudo ip addr add 10.90.2.1/24 dev dm0 label dm0:web

$ sudo ifconfig dm0:7 10.90.7.1 netmask 255.255.255.0

$ ifconfig | grep -A1 '^dm0'
dm0: flags=195<UP,BROADCAST,RUNNING,NOARP>  mtu 1500
        inet 10.90.0.1  netmask 255.255.255.0  broadcast 10.90.0.255
--
dm0:7: flags=195<UP,BROADCAST,RUNNING,NOARP>  mtu 1500
        inet 10.90.7.1  netmask 255.255.255.0  broadcast 10.90.7.255
--
dm0:web: flags=195<UP,BROADCAST,RUNNING,NOARP>  mtu 1500
        inet 10.90.2.1  netmask 255.255.255.0  broadcast 0.0.0.0

$ ip -4 addr show dev dm0
14: dm0: <BROADCAST,NOARP,UP,LOWER_UP> mtu 1500 qdisc noqueue state UNKNOWN group default qlen 1000
    inet 10.90.0.1/24 brd 10.90.0.255 scope global dm0
       valid_lft forever preferred_lft forever
    inet 10.90.1.1/24 scope global dm0
       valid_lft forever preferred_lft forever
    inet 10.90.2.1/24 scope global dm0:web
       valid_lft forever preferred_lft forever
    inet 10.90.7.1/24 brd 10.90.7.255 scope global dm0:7
       valid_lft forever preferred_lft forever
```

`grep -A1` prints each matching line and the one after it, with `--` between the groups. `ifconfig` shows an interface with one address. It shows the labelled addresses as **aliases**, `dm0:7` and `dm0:web`, as if they were interfaces, and it does not show `10.90.1.1` at all: an address without a label has no name `ifconfig` could print. `ip addr` shows all four. A server answering on an address that `ifconfig` does not list is a puzzle that `ip` ends. `ifconfig` changes links as well:

```console runnable
$ sudo ifconfig dm0 mtu 1400

$ sudo ifconfig dm0:7 down

$ ip -br addr show dm0
dm0              UNKNOWN        10.90.0.1/24 10.90.1.1/24 10.90.2.1/24 fe80::207b:87ff:fe58:2bdd/64

$ ip link show dm0 | head -n 1
14: dm0: <BROADCAST,NOARP,UP,LOWER_UP> mtu 1400 qdisc noqueue state UNKNOWN mode DEFAULT group default qlen 1000
```

Taking an alias down deletes its address. `ifconfig` alone lists the interfaces that are up; `ifconfig -a` lists them all.

## route, arp and netstat

```console runnable
$ route -n
Kernel IP routing table
Destination     Gateway         Genmask         Flags Metric Ref    Use Iface
0.0.0.0         10.200.1.1      0.0.0.0         UG    0      0        0 host0
10.90.0.0       0.0.0.0         255.255.255.0   U     0      0        0 dm0
10.90.1.0       0.0.0.0         255.255.255.0   U     0      0        0 dm0
10.90.2.0       0.0.0.0         255.255.255.0   U     0      0        0 dm0
10.200.1.0      0.0.0.0         255.255.255.0   U     0      0        0 host0
192.0.2.0       10.90.0.254     255.255.255.0   UG    0      0        0 dm0

$ sudo route add -net 198.51.100.0/24 gw 10.90.0.254

$ ip route
default via 10.200.1.1 dev host0 proto static
10.90.0.0/24 dev dm0 proto kernel scope link src 10.90.0.1
10.90.1.0/24 dev dm0 proto kernel scope link src 10.90.1.1
10.90.2.0/24 dev dm0 proto kernel scope link src 10.90.2.1
10.200.1.0/24 dev host0 proto kernel scope link src 10.200.1.2
192.0.2.0/24 via 10.90.0.254 dev dm0
198.51.100.0/24 via 10.90.0.254 dev dm0
```

**`route -n`** is the main routing table, `-n` for numbers rather than names. A `Destination` of `0.0.0.0` with `Genmask` `0.0.0.0` is the default route. The flags: `U` up, `G` through a router, `H` a route to one host. `route` shows only the main table, and none of the `proto` and `src` that `ip route` shows; the *Routing* module reads both. The neighbour table:

```console runnable
$ ping -c 1 -q 10.200.1.1 > /dev/null

$ arp -n
Address                  HWtype  HWaddress           Flags Mask            Iface
10.200.1.1               ether   fe:76:5f:13:bb:df   C                     host0

$ ip neigh
10.200.1.1 dev host0 lladdr fe:76:5f:13:bb:df REACHABLE
```

`C` is a complete entry, which `ip neigh` shows with its state. **`netstat`** read many tables: `-r` the routes, `-i` the interfaces' counters, and with `-tlnp` the listening TCP sockets and their programs, which `ss` reads now. Start a listener, and compare:

```console runnable
$ sudo systemd-run --unit=lab-listen ncat -lk 8080
Running as unit: lab-listen.service; invocation ID: 4955a4d68f08460494198a5e14f6920e

$ sudo netstat -tlnp
Active Internet connections (only servers)
Proto Recv-Q Send-Q Local Address           Foreign Address         State       PID/Program name
tcp        0      0 0.0.0.0:8080            0.0.0.0:*               LISTEN      969/ncat
tcp6       0      0 :::8080                 :::*                    LISTEN      969/ncat

$ sudo ss -tlnp
State           Recv-Q          Send-Q                   Local Address:Port                   Peer Address:Port         Process
LISTEN          0               10                             0.0.0.0:8080                        0.0.0.0:*             users:(("ncat",pid=969,fd=4))
LISTEN          0               10                                [::]:8080                           [::]:*             users:(("ncat",pid=969,fd=3))

$ netstat -i
Kernel Interface table
Iface             MTU    RX-OK RX-ERR RX-DRP RX-OVR    TX-OK TX-ERR TX-DRP TX-OVR Flg
dm0              1400        0      0      0 0             2      0      0      0 BORU
dm0:web          1400      - no statistics available -                        BORU
host0            1500       10      0      0 0            10      0      0      0 BMRU
lo              65536        0      0      0 0             0      0      0      0 LRU
```

Both found `ncat` on port 8080, for IPv4 and IPv6; `ss` asks the kernel through netlink, and is quicker on a server with many thousand sockets. `netstat -i` counts packets for each interface, and lists the alias `dm0:web` without counters, as an alias is an address, not an interface. *Ports and sockets* read `ss` closely. The commands, side by side:

| net-tools | iproute2 |
| --- | --- |
| `ifconfig -a` | `ip addr`, `ip -br addr` |
| `ifconfig eth0 up`, `down` | `ip link set eth0 up`, `down` |
| `ifconfig eth0 192.0.2.10 netmask 255.255.255.0` | `ip addr add 192.0.2.10/24 dev eth0` |
| `ifconfig eth0:1 192.0.2.11/24` | `ip addr add 192.0.2.11/24 dev eth0 label eth0:1` |
| `ifconfig eth0 mtu 9000` | `ip link set eth0 mtu 9000` |
| `ifconfig eth0 hw ether 02:00:00:00:00:01` | `ip link set eth0 address 02:00:00:00:00:01` |
| `route -n`, `netstat -rn` | `ip route` |
| `route add -net 198.51.100.0/24 gw 192.0.2.1` | `ip route add 198.51.100.0/24 via 192.0.2.1` |
| `route add default gw 192.0.2.1` | `ip route add default via 192.0.2.1` |
| `arp -n`, `arp -d 192.0.2.1` | `ip neigh`, `ip neigh del 192.0.2.1 dev eth0` |
| `netstat -tlnp`, `netstat -anp` | `ss -tlnp`, `ss -anp` |
| `netstat -i` | `ip -s link` |
| `nameif`, `iptunnel`, `mii-tool` | `ip link set NAME name NEW`, `ip tunnel`, `ethtool` |

```console runnable
$ exit
logout
```

## Cleaning up

```console runnable
$ lab stop
```

The stanzas, the hook, the listener and the routes went with the machine. On a real machine, `ifdown` the interface before you delete its stanza, or `ifstate` still lists it.

## Mistakes

- **Expecting ifupdown to make an interface.** It configures the interfaces there are: a virtual one needs a `pre-up` command that makes it, or a stanza type such as a bridge's, from its own package.
- **Editing a stanza and running `ifup` again.** `interface already configured`: `ifdown`, then `ifup`, applies the change.
- **Changing an interface with `ip` that ifupdown brought up.** `ifstate` does not change, so `ifdown` undoes only what the stanza did.
- **Deleting a stanza while the interface is up.** `ifdown` then knows nothing of it: take it down first.
- **A hook named `name.sh`.** `run-parts` skips names with a dot.
- **`inet dhcp` on a machine without a DHCP client program.** `No DHCP client software found!`
- **Trusting `ifconfig` for the list of addresses.** It does not show addresses without a label: `ip addr`.
- **Reading `route -n` for policy routing.** It shows the main table alone: `ip route show table all`.

## Check yourself

```quiz
id: if-auto
question: "`/etc/network/interfaces` has `iface eth1 inet static` with an address, and no `auto eth1` line. What happens at boot?"
options:
  - text: "Nothing for `eth1`: `ifup -a` brings up only interfaces marked `auto`, and `sudo ifup eth1` would bring it up by hand"
    correct: true
  - "`eth1` gets the address at boot, as its stanza is there"
  - "ifupdown refuses the file"
  - "`eth1` gets its address by DHCP instead"
explain: "`allow-hotplug eth1` would bring it up when udev sees the card."
```

```quiz
id: if-again
question: "You change the address in `dm0`'s stanza while `dm0` is up, and run `sudo ifup dm0`. What happens?"
options:
  - text: "`ifup: interface dm0 already configured`, and nothing changes: `ifdown dm0` and then `ifup dm0` applies the new address"
    correct: true
  - "The new address replaces the old one"
  - "The new address is added beside the old one"
  - "ifup takes the interface down and up again"
explain: "ifupdown goes by `/run/network/ifstate`, which lists `dm0` as up."
```

```quiz
id: if-hook
question: "Which file in `/etc/network/if-up.d` runs when an interface comes up?"
options:
  - text: "An executable file named with letters, digits, `-` and `_`, such as `50-notify`"
    correct: true
  - "Any file ending in `.sh`"
  - "Any file at all, executable or not"
  - "Only files that a stanza names with `up`"
explain: "`run-parts` runs the executable files whose names fit that pattern, in the order of their names, with the interface in `IFACE`."
```

```quiz
id: if-ifcfg
question: "An `ifcfg-eth0` file has `BOOTPROTO=dhcp` and `ONBOOT=yes`. What does it ask for?"
options:
  - text: "A DHCP lease on `eth0`, and `eth0` up at boot"
    correct: true
  - "A fixed address, read from DHCP once at boot"
  - "A DHCP server on `eth0`"
  - "`eth0` down until someone runs `ifup`"
explain: "`BOOTPROTO=none` or `static` would ask for the fixed `IPADDR` and `PREFIX`."
```

```quiz
id: if-alias
question: "`ifconfig eth0` shows one address, 192.0.2.10, and the machine still answers on 192.0.2.99. Why might that be?"
options:
  - text: "192.0.2.99 is a second address without a label, which `ifconfig` cannot show and `ip addr` does"
    correct: true
  - "`ifconfig` shows only the addresses it added itself"
  - "The address is on a down interface, which `ifconfig` hides without `-a`"
  - "The kernel answers for any address in the network"
explain: "Addresses with labels show as aliases such as `eth0:1`; one without a label does not show at all."
```

```quiz
id: if-route
question: "In `route -n`, what is the line `0.0.0.0  192.0.2.1  0.0.0.0  UG ... eth0`?"
options:
  - text: "The default route, through the router 192.0.2.1 on `eth0`"
    correct: true
  - "A route to the address 0.0.0.0"
  - "A route that is switched off"
  - "The route to the router itself"
explain: "A destination and genmask of 0.0.0.0 match every address; `G` says it goes through a router. `ip route` writes it `default via 192.0.2.1 dev eth0`."
```

```command
id: if-ip-cmd
question: "Write `route add -net 198.51.100.0/24 gw 10.0.0.1` as an `ip` command."
accept:
  - "ip route add 198.51.100.0/24 via 10.0.0.1"
  - "sudo ip route add 198.51.100.0/24 via 10.0.0.1"
  - "ip r add 198.51.100.0/24 via 10.0.0.1"
pattern: '^(sudo )?ip (route|ro|r) (add|a) 198\.51\.100\.0/24 via 10\.0\.0\.1( dev \S+)?$'
explain: "`gw` becomes `via`; `ip route` takes the prefix length with the network."
```

```command
id: if-ss-cmd
question: "Write `netstat -tlnp`, the listening TCP sockets with their programs, as an `ss` command."
accept:
  - "ss -tlnp"
  - "sudo ss -tlnp"
  - "ss -ltnp"
  - "ss -tlpn"
pattern: '^(sudo )?ss -(?=[tlnp]{4}$)(?!.*(.).*\2)[tlnp]{4}$'
explain: "`ss` takes the same letters: `-t` TCP, `-l` listening, `-n` numbers, `-p` programs, which needs root for other users' programs."
```

## Practice

```task
id: if-static
title: A stanza of your own
goal: |
  In the lab machine, write a stanza in `/etc/network/interfaces.d` for a dummy interface `lan1`, marked `auto`, with the address `10.92.0.1/24` and the MTU 1400. ifupdown must make the dummy itself. Bring it up with `ifup`.
setup: |
  lab stop
hints:
  - '`auto lan1`, then `iface lan1 inet static` with its lines indented below it.'
  - '`pre-up ip link add lan1 type dummy` makes it; `address` and `mtu` configure it.'
  - '`ifquery lan1` reads the stanza as `ifup` will; then `sudo ifup lan1`.'
checks:
  - name: lan1's stanza is marked auto and has the address and the MTU
    run: |
      lab run 'ifquery --list | grep -x lan1; ifquery lan1 2>&1 | grep -E "^(address|netmask|mtu): " | sort'
    expect: |
      lan1
      address: 10.92.0.1
      mtu: 1400
      netmask: 255.255.255.0
  - name: ifupdown brought lan1 up
    run: lab run 'grep "^lan1=" /run/network/ifstate'
    expect: lan1=lan1
  - name: lan1 has 10.92.0.1/24 and the MTU 1400
    run: lab run 'ip -br -4 addr show lan1 | tr -s " "; cat /sys/class/net/lan1/mtu'
    match: 'lan1 \S+ 10\.92\.0\.1/24\n1400'
solution: |
  lab run 'printf "%s\n" "auto lan1" "iface lan1 inet static" "    address 10.92.0.1/24" "    mtu 1400" "    pre-up ip link add lan1 type dummy" "    post-down ip link del lan1" > /etc/network/interfaces.d/lan1'
  lab run 'ifup lan1'
  lab run 'ip addr show lan1'
```

```task
id: if-fix
title: A stanza ifup refuses
goal: |
  In the lab machine, `/etc/network/interfaces.d/lan2` should bring up a dummy `lan2` with the address `10.93.0.1/24`, and `sudo ifup lan2` fails. Find out why, fix the stanza, and bring `lan2` up with `ifup`.
setup: |
  lab stop
  lab run 'printf "%s\n" "auto lan2" "iface lan2 inet static" "    adress 10.93.0.1/24" "    pre-up ip link add lan2 type dummy" "    post-down ip link del lan2" > /etc/network/interfaces.d/lan2'
hints:
  - '`sudo ifup lan2` says which line it is missing.'
  - 'The stanza has a line ifupdown does not know.'
checks:
  - name: ifquery reads lan2's address
    run: |
      lab run 'ifquery lan2 2>&1 | grep -E "^(address|netmask): " | sort'
    expect: |
      address: 10.93.0.1
      netmask: 255.255.255.0
  - name: ifupdown brought lan2 up
    run: lab run 'grep "^lan2=" /run/network/ifstate'
    expect: lan2=lan2
  - name: lan2 has 10.93.0.1/24
    run: lab run 'ip -br -4 addr show lan2 2>&1 | tr -s " "'
    match: 'lan2 \S+ 10\.93\.0\.1/24'
solution: |
  lab run 'ifup lan2 || :'
  lab run 'sed -i "s/adress/address/" /etc/network/interfaces.d/lan2'
  lab run 'ifup lan2'
```

```task
id: if-hidden
title: The address ifconfig does not show
goal: |
  In the lab machine, `ifconfig lan3` shows one address, `10.94.0.1`, and yet `lan3` answers on another. Find the other IPv4 address and remove it, so that `lan3` has `10.94.0.1/24` alone, and add the route a runbook gives as `route add -net 198.51.100.0/24 gw 10.94.0.254`.
setup: |
  lab stop
  lab run 'ip link add lan3 type dummy; ip link set lan3 up; ip addr add 10.94.0.1/24 dev lan3; ip addr add 10.94.5.5/24 dev lan3'
hints:
  - '`ip addr show lan3` shows every address, with or without a label.'
  - '`ip addr del ADDRESS/LENGTH dev lan3` removes one.'
  - '`gw` is `via` in `ip route add`.'
checks:
  - name: lan3 has 10.94.0.1/24 alone
    run: lab run 'ip -br -4 addr show lan3 | tr -s " "'
    match: 'lan3 \S+ 10\.94\.0\.1/24'
  - name: the route to 198.51.100.0/24 goes through 10.94.0.254
    run: lab run 'ip route show 198.51.100.0/24'
    match: '198\.51\.100\.0/24 via 10\.94\.0\.254 dev lan3( .*)?'
solution: |
  lab run 'ip addr show lan3'
  lab run 'ip addr del 10.94.5.5/24 dev lan3'
  lab run 'ip route add 198.51.100.0/24 via 10.94.0.254'
```
