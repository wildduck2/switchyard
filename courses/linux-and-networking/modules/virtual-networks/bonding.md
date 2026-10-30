---
id: bonding
title: "Bonding"
summary: "Join two links into one interface with the bonding driver: build an active-backup bond, read `/proc/net/bonding`, cut a cable and watch it fail over with a gratuitous ARP, choose the active link with `primary`, see why a bond without a link monitor never fails over, and aggregate two links with LACP."
minutes: 40
objectives:
  - Say what each bonding mode does, and which ones need the switch's help
  - Make a bond with `ip link add type bond`, enslave links with `master`, and read it in `/proc/net/bonding` and `/sys/class/net/*/bonding`
  - Watch an active-backup bond fail over, and read the gratuitous ARP that moves the switch's table
  - Choose the active link with `primary` and `active_slave`, and monitor links with `miimon` or ARP
  - Aggregate two links with 802.3ad and LACP, read the partner and the port state, and write a bond for netplan
sources:
  - title: "Linux kernel: Linux Ethernet Bonding Driver HOWTO"
    url: https://docs.kernel.org/networking/bonding.html
  - title: "ip-link(8)"
    url: https://man7.org/linux/man-pages/man8/ip-link.8.html
  - title: "Netplan: YAML configuration, bonds"
    url: https://netplan.readthedocs.io/en/stable/netplan-yaml/#properties-for-device-type-bonds
resources:
  - title: "Red Hat: Configuring a network bond"
    url: https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html/configuring_and_managing_networking/configuring-network-bonding_configuring-and-managing-networking
    kind: article
    note: "The same bonds with NetworkManager, nmcli and nmstate, and which modes need which switch settings."
  - title: "IEEE 802.1AX: Link Aggregation"
    url: https://standards.ieee.org/ieee/802.1AX/6768/
    kind: reference
    note: "The standard LACP comes from, once part of 802.3 as 802.3ad."
---

## Two cables, one interface

A server with one network cable loses the network when the cable, the card or the switch port fails. Give it two, to two ports, and **bond** them: the kernel's bonding driver makes one interface, `bond0`, out of both, with one address, and the two links under it are its **slaves**, or ports. What the bond does with them is its **mode**:

| Mode | Number | Sends | Needs from the switch |
|------|--------|-------|-----------------------|
| `balance-rr` | 0 | each frame on the next link in turn | the ports grouped by hand |
| `active-backup` | 1 | on one link; the other waits | nothing |
| `balance-xor` | 2 | on a link picked by a hash of the addresses | the ports grouped by hand |
| `broadcast` | 3 | every frame on every link | the ports grouped by hand |
| `802.3ad` | 4 | on a link picked by a hash, links agreed with LACP | LACP on the ports |
| `balance-tlb` | 5 | on the least busy link; receives on one | nothing |
| `balance-alb` | 6 | as `balance-tlb`, and spreads what it receives with ARP | nothing |

`active-backup` is for when the switches know nothing of the bond, and `802.3ad` for when they speak LACP, the protocol that lets both ends agree on which links form a group. Those two are what you meet almost everywhere. A grouped set of switch ports is what vendors call a port channel, an EtherChannel or a LAG.

## An active-backup bond

Make a host, `bh`, with two links to a switch, `bsw`, whose bridge has the address `10.70.0.1`. As in the bridges lesson, the MAC addresses are fixed and IPv6 is off:

```console runnable
$ for n in bh bsw; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done

$ sudo ip -n bh link add eth0 address 02:00:00:00:00:31 type veth peer name p1 address 02:00:00:00:03:01 netns bsw

$ sudo ip -n bh link add eth1 address 02:00:00:00:00:32 type veth peer name p2 address 02:00:00:00:03:02 netns bsw

$ sudo ip -n bsw link add br0 type bridge; for p in p1 p2; do sudo ip -n bsw link set $p master br0 up; done

$ sudo ip -n bsw addr add 10.70.0.1/24 dev br0; sudo ip -n bsw link set br0 up
```

Now the bond. `mode` picks the mode, and `miimon 100` checks every link's carrier every 100 milliseconds; links join it with `master`, the same word that puts a port in a bridge:

```console runnable
$ sudo ip -n bh link add bond0 type bond mode active-backup miimon 100

$ sudo ip -n bh link set eth0 master bond0; sudo ip -n bh link set eth1 master bond0

$ sudo ip -n bh addr add 10.70.0.10/24 dev bond0; sudo ip -n bh link set bond0 up

$ sudo ip -n bh -br link show master bond0; sudo ip -n bh -br link show bond0
eth0@if11        UP             02:00:00:00:00:31 <BROADCAST,MULTICAST,SLAVE,UP,LOWER_UP>
eth1@if12        UP             02:00:00:00:00:31 <BROADCAST,MULTICAST,SLAVE,UP,LOWER_UP>
bond0            UP             02:00:00:00:00:31 <BROADCAST,MULTICAST,MASTER,UP,LOWER_UP>
```

`ip link show master bond0` lists the bond's links. Bringing the bond up brought them up, and all three now have the same MAC address, `eth0`'s, the first link's: the switch must see one address whichever link carries it. The driver tells everything it knows in `/proc/net/bonding`:

```console runnable
$ sudo ip netns exec bh cat /proc/net/bonding/bond0
Ethernet Channel Bonding Driver: v6.12.76-linuxkit

Bonding Mode: fault-tolerance (active-backup)
Primary Slave: None
Currently Active Slave: eth0
MII Status: up
MII Polling Interval (ms): 100
Up Delay (ms): 0
Down Delay (ms): 0
Peer Notification Delay (ms): 0

Slave Interface: eth0
MII Status: up
Speed: 10000 Mbps
Duplex: full
Link Failure Count: 0
Permanent HW addr: 02:00:00:00:00:31
Slave queue ID: 0

Slave Interface: eth1
MII Status: up
Speed: 10000 Mbps
Duplex: full
Link Failure Count: 0
Permanent HW addr: 02:00:00:00:00:32
Slave queue ID: 0
```

`Bonding Mode: fault-tolerance (active-backup)`, and `Currently Active Slave: eth0`: every frame goes out of `eth0`, and `eth1` waits. `MII Status` is each link's carrier as `miimon` last saw it, `Link Failure Count` how often it has gone down, and `Permanent HW addr` the address each link had before the bond took them. The version line names the kernel. The host reaches the switch, which has learned the bond's address on `p1`:

```console runnable
$ sudo ip netns exec bh ping -c 1 10.70.0.1 | grep received
1 packets transmitted, 1 received, 0% packet loss, time 0ms

$ sudo bridge -n bsw fdb show br br0 dynamic
02:00:00:00:00:31 dev p1 master br0
```

## Failing over

Cut the cable: take the switch's end of `eth0`'s link, `p1`, down, while a capture listens on `p2`:

```figure bond-failover
```

```console runnable
$ sudo ip netns exec bsw tcpdump -i p2 --immediate-mode -U -w failover.pcap 2> failover.log &
[1] 139230

$ sudo ip -n bsw link set p1 down; sleep 1; sudo pkill -x tcpdump; wait %1
[1]+  Done                       sudo ip netns exec bsw tcpdump -i p2 --immediate-mode -U -w failover.pcap 2> failover.log

$ tcpdump -r failover.pcap -nn -t -e
reading from file failover.pcap, link-type EN10MB (Ethernet), snapshot length 262144
02:00:00:00:00:31 > ff:ff:ff:ff:ff:ff, ethertype ARP (0x0806), length 42: Request who-has 10.70.0.10 tell 10.70.0.10, length 28
```

Within 100 milliseconds `miimon` saw `eth0` lose its carrier and made `eth1` active, and the first thing the bond sent on it was a **gratuitous ARP**, a broadcast asking for its own address, `who-has 10.70.0.10 tell 10.70.0.10`. Nobody answers it; it is there for the switch, which learns the bond's MAC address on the port the frame came in by:

```console runnable
$ sudo ip netns exec bh grep -E 'Currently Active|Link Failure' /proc/net/bonding/bond0
Currently Active Slave: eth1
Link Failure Count: 1
Link Failure Count: 0

$ sudo bridge -n bsw fdb show br br0 dynamic
02:00:00:00:00:31 dev p2 master br0

$ sudo ip netns exec bh ping -c 1 10.70.0.1 | grep received
1 packets transmitted, 1 received, 0% packet loss, time 0ms
```

`eth1` is active, `eth0` has one failure, and the switch has the address on `p2`. The host's address and MAC address never changed, so nothing above the bond noticed. `num_grat_arp 1`, the default, is the number of those ARPs; a busy network with switches that learn slowly may want more. Mend the cable:

```console runnable
$ sudo ip -n bsw link set p1 up; sleep 1; sudo ip netns exec bh grep -E 'Currently Active|MII Status' /proc/net/bonding/bond0
Currently Active Slave: eth1
MII Status: up
MII Status: up
MII Status: up
```

Every link is up again, and `eth1` stays active: an active-backup bond changes link only when it must, since each change costs the switch a relearning.

## Choosing the active link

To have one link carry the traffic whenever it can, the faster one or the one into the better switch, make it the **primary**. It becomes active at once if it is up, and again each time it comes back:

```console runnable
$ sudo ip -n bh link set bond0 type bond primary eth0

$ sudo ip netns exec bh grep -E 'Primary Slave|Currently Active' /proc/net/bonding/bond0
Primary Slave: eth0 (primary_reselect always)
Currently Active Slave: eth0
```

`primary_reselect always`, the default, is that rule; `better` and `failure` make the primary wait for a faster link or a failure. `active_slave` moves the traffic by hand, for instance before unplugging a cable, and each link's state shows in `ip -d link show`:

```console runnable
$ sudo ip -n bh link set bond0 type bond active_slave eth1

$ sudo ip -n bh -d link show eth1 | grep -o 'bond_slave.*perm_hwaddr [0-9a-f:]*'
bond_slave state ACTIVE mii_status UP link_failure_count 0 perm_hwaddr 02:00:00:00:00:32

$ sudo ip -n bh -d link show eth0 | grep -o 'bond_slave.*perm_hwaddr [0-9a-f:]*'
bond_slave state BACKUP mii_status UP link_failure_count 1 perm_hwaddr 02:00:00:00:00:31
```

`eth1` is `ACTIVE`, `eth0` `BACKUP`. The bond's own options are in the detailed line of `bond0`, and each also has a file in `/sys/class/net/bond0/bonding`, which is what older scripts and the `ifenslave` tool read and write:

```console runnable
$ sudo ip -n bh -d link show bond0 | grep -o 'bond mode.*fail_over_mac [a-z]*'
bond mode active-backup active_slave eth1 miimon 100 updelay 0 downdelay 0 peer_notify_delay 0 use_carrier 1 arp_interval 0 arp_missed_max 2 arp_validate none arp_all_targets any primary eth0 primary_reselect always fail_over_mac none

$ sudo ip netns exec bh ls /sys/class/net/bond0/bonding
active_slave	   ad_num_ports      all_slaves_active	arp_validate   lp_interval  num_grat_arp       primary_reselect  updelay
ad_actor_key	   ad_partner_key    arp_all_targets	downdelay      mii_status   num_unsol_na       queue_id		 use_carrier
ad_actor_sys_prio  ad_partner_mac    arp_interval	fail_over_mac  miimon	    packets_per_slave  resend_igmp	 xmit_hash_policy
ad_actor_system    ad_select	     arp_ip_target	lacp_active    min_links    peer_notif_delay   slaves
ad_aggregator	   ad_user_port_key  arp_missed_max	lacp_rate      mode	    primary	       tlb_dynamic_lb

$ sudo ip netns exec bh cat /sys/class/net/bond0/bonding/mode /sys/class/net/bond0/bonding/slaves /sys/class/net/bond0/bonding/active_slave
active-backup 1
eth0 eth1
eth1
```

`mode` prints the name and the number. Most options change on a live bond; the mode does not, while the bond has links:

```console runnable
$ sudo ip -n bh link set bond0 type bond mode balance-rr
Error: unable to set option because the bond device has slaves.
```

To change it, take the links out with `ip link set eth0 nomaster` and bring the bond down, since a bond with no links is still refused while it is up, `unable to set option because the bond is up`; or delete the bond, which lets its links go, each with its own MAC address back, and make it again.

## Noticing a failure

The bond fails over only if something tells it a link is down. That is `miimon`. The three modes that cannot work without a monitor, 802.3ad, balance-tlb and balance-alb, get `miimon 100` when none is named; every other mode gets `miimon 0`, which is no monitor at all:

```console runnable
$ sudo ip -n bh link del bond0

$ sudo ip -n bh link add bond0 type bond mode active-backup; sudo ip -n bh link set eth0 master bond0; sudo ip -n bh link set eth1 master bond0

$ sudo ip -n bh addr add 10.70.0.10/24 dev bond0; sudo ip -n bh link set bond0 up

$ sudo ip -n bsw link set p1 down; sleep 1; sudo ip netns exec bh grep -E 'MII Polling|Currently Active|MII Status' /proc/net/bonding/bond0
Currently Active Slave: eth0
MII Status: up
MII Polling Interval (ms): 0
MII Status: up
MII Status: up

$ sudo ip netns exec bh ping -c 1 -W 1 10.70.0.1 | grep received
1 packets transmitted, 0 received, 100% packet loss, time 0ms
```

`eth0`'s cable is cut, and the bond still says it is up and still sends on it: every frame is lost. `miimon` can be set on a live bond, and the next check finds the failure:

```console runnable
$ sudo ip -n bh link set bond0 type bond miimon 100; sleep 1; sudo ip netns exec bh grep -E 'Currently Active|MII Status:' /proc/net/bonding/bond0
Currently Active Slave: eth1
MII Status: up
MII Status: down
MII Status: up

$ sudo ip netns exec bh ping -c 1 10.70.0.1 | grep received
1 packets transmitted, 1 received, 0% packet loss, time 0ms
```

`miimon` sees only the carrier, the cable to the switch. A switch whose own uplink has died still gives a carrier. The other monitor asks a real neighbour: with `arp_interval 200 arp_ip_target 10.70.0.1` in place of `miimon`, the bond sends an ARP request for the target every 200 milliseconds, and counts a link as down after `arp_missed_max`, 2, intervals with nothing heard on it. The target is best the gateway, which must always answer. A bond runs one monitor or the other: setting `arp_interval` turns `miimon` off, and the other way round. The lab is done:

```console runnable
$ for n in bh bsw; do sudo ip netns delete $n; done
```

## Aggregating with LACP

`active-backup` uses one link at a time. To use both, the switch has to know that its two ports are one, or it sees the bond's MAC address jump from port to port. **LACP**, the Link Aggregation Control Protocol of mode `802.3ad`, lets both ends find that out: each side sends a small frame on every link, naming itself and the group the link is in, every second or every 30 as the other end's `lacp_rate`, `fast` or `slow`, asks; and a link carries traffic only when both ends agree. Here a second namespace, `r2`, plays the switch, with a bond of its own:

```console runnable
$ for n in r1 r2; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done

$ sudo ip -n r1 link add eth0 address 02:00:00:00:00:41 type veth peer name eth0 address 02:00:00:00:00:43 netns r2

$ sudo ip -n r1 link add eth1 address 02:00:00:00:00:42 type veth peer name eth1 address 02:00:00:00:00:44 netns r2

$ for n in r1 r2; do sudo ip -n $n link add bond0 type bond mode 802.3ad miimon 100 lacp_rate fast xmit_hash_policy layer3+4; sudo ip -n $n link set eth0 master bond0; sudo ip -n $n link set eth1 master bond0; sudo ip -n $n link set bond0 up; done

$ sudo ip -n r1 addr add 10.71.0.1/24 dev bond0; sudo ip -n r2 addr add 10.71.0.2/24 dev bond0

$ sleep 3; sudo ip netns exec r1 ping -c 1 10.71.0.2 | grep received
1 packets transmitted, 1 received, 0% packet loss, time 0ms

$ sudo ip netns exec r1 grep -E 'Bonding Mode|Hash Policy|System MAC|Aggregator ID|Number of ports|Partner Mac|port state' /proc/net/bonding/bond0
Bonding Mode: IEEE 802.3ad Dynamic link aggregation
Transmit Hash Policy: layer3+4 (1)
System MAC address: 02:00:00:00:00:41
	Aggregator ID: 1
	Number of ports: 2
	Partner Mac Address: 02:00:00:00:00:43
Aggregator ID: 1
    port state: 63
    port state: 63
Aggregator ID: 1
    port state: 63
    port state: 63
```

`System MAC address` is `r1`'s own bond, the name it gives itself in LACP. Both links are in `Aggregator ID: 1`, `Number of ports: 2`, and `Partner Mac Address` is `r2`'s bond, `02:00:00:00:00:43`: the two ends found each other. Each link prints two port states, its own and its partner's. `port state: 63` is six bits set, 1 + 2 + 4 + 8 + 16 + 32: LACP active, fast timeout, can aggregate, in sync, collecting, distributing; a port that is not `63` on both sides is not carrying traffic. The **transmit hash** picks a link for each frame: `layer2`, the default, hashes the MAC addresses, `layer3+4` the IP addresses and ports. Either way one connection stays on one link, so its packets arrive in order, and one download never goes faster than one link; many connections spread over both.

```console runnable
$ for n in r1 r2; do sudo ip netns delete $n; done
```

## Bonds in netplan

On a machine netplan configures, bonds go under `bonds`, with their links under `interfaces` and the options under `parameters`:

```yaml
network:
  version: 2
  ethernets:
    eth0: {}
    eth1: {}
  bonds:
    bond0:
      interfaces: [eth0, eth1]
      addresses: [10.70.0.10/24]
      routes:
        - to: default
          via: 10.70.0.1
      parameters:
        mode: active-backup
        mii-monitor-interval: 100
        primary: eth0
```

The links get no addresses of their own. For LACP, `mode: 802.3ad`, `lacp-rate: fast` and `transmit-hash-policy: layer3+4`. NetworkManager's way is `nmcli connection add type bond ifname bond0 bond.options "mode=active-backup,miimon=100"`, then one `bond-slave` connection per link. Red Hat once offered a second driver for this, teaming with `teamd`; RHEL 9 deprecated it, and bonding is what is left.

## Mistakes

- **No `miimon`.** An active-backup bond made without it, like any but the 802.3ad, balance-tlb and balance-alb ones, which get 100, never notices a failed link, and keeps sending into it.
- **802.3ad against a switch without LACP.** Nothing answers, so `Partner Mac Address` is `00:00:00:00:00:00`, each link ends up in an aggregator of its own, and only one carries traffic: a bond that works, with half its links idle.
- **`balance-rr` or `balance-xor` into ungrouped switch ports.** The switch sees the bond's MAC address on two ports at once and keeps relearning it; traffic drops and flaps.
- **Changing the mode of a bond with links.** It is refused, and so it is while the bond is up; release the links and bring the bond down, or delete the bond and make it again.
- **Enslaving a link that is up.** `Device can not be enslaved while up`: take it down first. The bond brings its links up with it.
- **Addresses on the links.** The address goes on `bond0`; links of a bond carry none.
- **Expecting one connection to go twice as fast.** The hash keeps a connection on one link; aggregation adds up across connections.

## Check yourself

```quiz
id: bd-mac
question: "In an active-backup bond of `eth0` and `eth1`, what MAC address do `bond0`, `eth0` and `eth1` have?"
options:
  - text: "The same one, by default the first link's"
    correct: true
  - "Each its own; `bond0` takes the active link's"
  - "A random one for `bond0`, and their own for the links"
  - "`bond0` has none; the links keep their own"
explain: "The switch must see one address whichever link carries it, so the bond gives its address to every link. `fail_over_mac` changes that, for links that cannot take an address."
```

```quiz
id: bd-garp
question: "After an active-backup bond fails over, how does the switch learn that the bond's address is now on the other port?"
options:
  - "The switch asks every port with an ARP request"
  - "It waits until the old entry ages out, after 300 seconds"
  - "The switch sees the old port's carrier go and moves every entry"
  - text: "The bond sends a gratuitous ARP out of the new link, and the switch learns the source"
    correct: true
explain: "A switch learns from the source address of each frame it sees; the gratuitous ARP gives it one at once. Waiting for the old entry to age would cut the host off for minutes."
```

```quiz
id: bd-failback
question: "An active-backup bond with no `primary` failed over from `eth0` to `eth1`. `eth0`'s cable is mended. Which link is active?"
options:
  - "`eth0`, as soon as its carrier is back"
  - text: "`eth1`, until it fails or a `primary` or `active_slave` is set"
    correct: true
  - "Both, until the next failure"
  - "Neither, until the bond is brought down and up"
explain: "Without a primary, the bond changes link only when it must; each change makes the switch relearn. `primary eth0` makes `eth0` active whenever it is up."
```

```quiz
id: bd-miimon
question: "A bond was made with `ip link add bond0 type bond mode active-backup`. The active link's cable is pulled. What happens?"
options:
  - "It fails over at once: the carrier going is enough"
  - "It fails over after the default 100 milliseconds"
  - text: "Nothing: with `miimon 0` and no ARP monitor, it keeps sending into the dead link"
    correct: true
  - "The bond goes down until the cable is back"
explain: "A bond needs a monitor, `miimon` or `arp_interval`, to notice a failure, and in active-backup both default to 0; only 802.3ad, balance-tlb and balance-alb are given `miimon 100` unasked. `ip link set bond0 type bond miimon 100` turns one on, live."
```

```quiz
id: bd-switch
question: "Which bonding mode needs the switch to run LACP on its ports?"
options:
  - "`active-backup`"
  - "`balance-alb`"
  - "`balance-tlb`"
  - text: "`802.3ad`"
    correct: true
explain: "802.3ad agrees on the group with LACP at both ends. `active-backup`, `balance-tlb` and `balance-alb` need nothing from the switch; `balance-rr` and `balance-xor` need the ports grouped by hand."
```

```quiz
id: bd-hash
question: "Two 1 Gb/s links form an 802.3ad bond. One large file is copied over one TCP connection. How fast can it go?"
options:
  - text: "1 Gb/s: the hash keeps the connection on one link"
    correct: true
  - "2 Gb/s: the bond sends alternate frames on each link"
  - "2 Gb/s with `layer3+4`, 1 Gb/s with `layer2`"
  - "0.5 Gb/s: LACP takes half of each link"
explain: "Every policy hashes something that stays the same for one connection, so its packets keep their order on one link. Several connections spread over both. LACP's own frames are tiny."
```

```quiz
id: bd-lacp-state
question: "In `/proc/net/bonding/bond0` of an 802.3ad bond, one link shows `Partner Mac Address: 00:00:00:00:00:00` and its own aggregator. What is wrong?"
options:
  - "The link's cable is cut"
  - text: "Nothing answers LACP on that link: the switch port is not set up for it"
    correct: true
  - "The bond's MAC address was never set"
  - "`lacp_rate` must be `fast` on both ends"
explain: "The partner is whoever sends LACP frames back. With nobody, the link stays alone, still up, carrying traffic only if its aggregator is the active one. `lacp_rate` only sets how often the frames go."
```

```command
id: bd-add-cmd
question: "Make an active-backup bond named `bond0` that checks its links' carrier every 100 milliseconds."
accept:
  - "ip link add bond0 type bond mode active-backup miimon 100"
pattern: '^(sudo )?ip link add (name |dev )?bond0 type bond (mode (active-backup|1) miimon 100|miimon 100 mode (active-backup|1))$'
explain: "`mode` picks the mode, by name or number, and `miimon` the monitor's interval in milliseconds. Links join with `ip link set eth0 master bond0`."
```

```command
id: bd-primary-cmd
question: "Make `eth0` the primary link of the bond `bond0`, so that it is active whenever it is up."
accept:
  - "ip link set bond0 type bond primary eth0"
pattern: '^(sudo )?ip link set (dev )?bond0 type bond primary eth0$'
explain: "`primary` takes effect at once if `eth0` is up, and again every time it comes back, as `primary_reselect always` says."
```

## Practice

```task
id: bd-backup
title: A second cable
goal: |
  The server `sb` has two links, `eth0` and `eth1`, to two ports of the switch `ss`, whose address is `10.73.0.1`. Make an active-backup bond `bond0` of both links on `sb`, that notices a failed link within a second, with the address `10.73.0.10/24`. Losing either cable must not cut `sb` off.
setup: |
  for n in sb ss; do sudo ip netns delete $n 2>/dev/null; done
  for n in sb ss; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n sb link add eth0 type veth peer name p1 netns ss
  sudo ip -n sb link add eth1 type veth peer name p2 netns ss
  sudo ip -n ss link add br0 type bridge
  for p in p1 p2; do sudo ip -n ss link set $p master br0 up; done
  sudo ip -n ss addr add 10.73.0.1/24 dev br0; sudo ip -n ss link set br0 up
hints:
  - '`sudo ip -n sb link add bond0 type bond mode active-backup miimon 100` makes the bond; `miimon` is what notices a failure.'
  - 'Each link joins with `sudo ip -n sb link set eth0 master bond0`, and the same for `eth1`.'
  - 'The address goes on `bond0`, and the bond comes up with `sudo ip -n sb link set bond0 up`.'
checks:
  - name: bond0 is an active-backup bond of eth0 and eth1
    run: |
      sudo ip netns exec sb sh -c 'cat /sys/class/net/bond0/bonding/mode; tr " " "\n" < /sys/class/net/bond0/bonding/slaves | sort | tr "\n" " "; echo' 2>&1 | sed 's/ *$//'
    expect: |
      active-backup 1
      eth0 eth1
  - name: sb reaches the switch
    run: |
      sudo ip netns exec sb ping -c 1 -w 3 10.73.0.1 > /dev/null 2>&1 && echo "10.73.0.1 answers" || echo "10.73.0.1 does not answer"
    expect: 10.73.0.1 answers
  - name: cutting the active link's cable does not cut sb off
    run: |
      a=$(sudo ip netns exec sb cat /sys/class/net/bond0/bonding/active_slave 2>/dev/null)
      case "$a" in eth0) p=p1;; eth1) p=p2;; *) echo "no active link"; exit 0;; esac
      sudo ip -n ss link set $p down
      i=0; while [ $i -lt 30 ] && [ "$(sudo ip netns exec sb cat /sys/class/net/bond0/bonding/active_slave)" = "$a" ]; do sleep 0.1; i=$((i+1)); done
      sudo ip netns exec sb ping -c 1 -w 3 10.73.0.1 > /dev/null 2>&1 && echo "still reaches 10.73.0.1" || echo "cut off from 10.73.0.1"
      sudo ip -n ss link set $p up
    expect: still reaches 10.73.0.1
solution: |
  sudo ip -n sb link add bond0 type bond mode active-backup miimon 100
  sudo ip -n sb link set eth0 master bond0
  sudo ip -n sb link set eth1 master bond0
  sudo ip -n sb addr add 10.73.0.10/24 dev bond0
  sudo ip -n sb link set bond0 up
```

```task
id: bd-primary
title: Back to the fast link
goal: |
  The server `pb` has an active-backup bond `bond0` of `eth0`, its fast link, and `eth1`, a slow spare. After a failure last night, `eth1` is still carrying the traffic although `eth0` is fine again. Make `eth0` the bond's preferred link, so that it is active now and takes over again each time it comes back from a failure.
setup: |
  for n in pb ps; do sudo ip netns delete $n 2>/dev/null; done
  for n in pb ps; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n pb link add eth0 type veth peer name p1 netns ps
  sudo ip -n pb link add eth1 type veth peer name p2 netns ps
  sudo ip -n ps link add br0 type bridge
  for p in p1 p2; do sudo ip -n ps link set $p master br0 up; done
  sudo ip -n ps addr add 10.75.0.1/24 dev br0; sudo ip -n ps link set br0 up
  sudo ip -n pb link add bond0 type bond mode active-backup miimon 100
  sudo ip -n pb link set eth0 master bond0; sudo ip -n pb link set eth1 master bond0
  sudo ip -n pb addr add 10.75.0.10/24 dev bond0; sudo ip -n pb link set bond0 up
  sudo ip -n pb link set bond0 type bond active_slave eth1
hints:
  - '`sudo ip netns exec pb cat /proc/net/bonding/bond0` shows `Primary Slave` and `Currently Active Slave`.'
  - '`active_slave` moves the traffic once; the bond''s `primary` is the link it goes back to.'
  - '`sudo ip -n pb link set bond0 type bond primary eth0`.'
checks:
  - name: eth0 is the bond's primary
    run: |
      sudo ip netns exec pb cat /sys/class/net/bond0/bonding/primary 2>&1
    expect: eth0
  - name: eth0 is active now
    run: |
      sudo ip netns exec pb cat /sys/class/net/bond0/bonding/active_slave 2>&1
    expect: eth0
  - name: eth0 takes over again after a failure
    run: |
      sudo ip -n ps link set p1 down
      i=0; while [ $i -lt 30 ] && [ "$(sudo ip netns exec pb cat /sys/class/net/bond0/bonding/active_slave)" = eth0 ]; do sleep 0.1; i=$((i+1)); done
      sudo ip -n ps link set p1 up
      i=0; while [ $i -lt 30 ] && [ "$(sudo ip netns exec pb cat /sys/class/net/bond0/bonding/active_slave)" != eth0 ]; do sleep 0.1; i=$((i+1)); done
      echo "active: $(sudo ip netns exec pb cat /sys/class/net/bond0/bonding/active_slave)"
    expect: "active: eth0"
solution: |
  sudo ip -n pb link set bond0 type bond primary eth0
```

```task
id: bd-lacp
title: The server's half of the port channel
goal: |
  The switch `ls` has grouped the two ports it has to the server `lh` with LACP, as an 802.3ad bond with the address `10.74.0.2`. Make `lh`'s side: a bond `bond0` of `eth0` and `eth1` that agrees with the switch on both links, that checks its links every 100 milliseconds, with the address `10.74.0.1/24`.
setup: |
  for n in lh ls; do sudo ip netns delete $n 2>/dev/null; done
  for n in lh ls; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done
  sudo ip -n lh link add eth0 type veth peer name eth0 netns ls
  sudo ip -n lh link add eth1 type veth peer name eth1 netns ls
  sudo ip -n ls link add bond0 type bond mode 802.3ad miimon 100 lacp_rate fast
  sudo ip -n ls link set eth0 master bond0; sudo ip -n ls link set eth1 master bond0
  sudo ip -n ls addr add 10.74.0.2/24 dev bond0; sudo ip -n ls link set bond0 up
hints:
  - 'A bond that agrees on its links with LACP is mode `802.3ad`.'
  - '`sudo ip -n lh link add bond0 type bond mode 802.3ad miimon 100`, then `eth0` and `eth1` with `master bond0`, the address, and up.'
  - '`sudo ip netns exec lh cat /proc/net/bonding/bond0` shows the partner and the number of ports once LACP has agreed.'
checks:
  - name: lh reaches the switch
    run: |
      sudo ip netns exec lh ping -c 1 -w 5 10.74.0.2 > /dev/null 2>&1 && echo "10.74.0.2 answers" || echo "10.74.0.2 does not answer"
    expect: 10.74.0.2 answers
  - name: bond0 is an 802.3ad bond checked every 100 ms
    run: |
      sudo ip netns exec lh cat /sys/class/net/bond0/bonding/mode /sys/class/net/bond0/bonding/miimon 2>&1
    expect: |
      802.3ad 4
      100
  - name: both links are in one aggregator with the switch as partner
    run: |
      m=$(sudo ip netns exec ls cat /sys/class/net/bond0/address)
      i=0; while [ $i -lt 100 ]; do n=$(sudo ip netns exec lh cat /sys/class/net/bond0/bonding/ad_num_ports 2>/dev/null); p=$(sudo ip netns exec lh cat /sys/class/net/bond0/bonding/ad_partner_mac 2>/dev/null); [ "$n" = 2 ] && [ "$p" = "$m" ] && break; sleep 0.1; i=$((i+1)); done
      echo "ports: ${n:-none}, partner is the switch: $([ "$p" = "$m" ] && echo yes || echo no)"
    expect: "ports: 2, partner is the switch: yes"
solution: |
  sudo ip -n lh link add bond0 type bond mode 802.3ad miimon 100
  sudo ip -n lh link set eth0 master bond0
  sudo ip -n lh link set eth1 master bond0
  sudo ip -n lh addr add 10.74.0.1/24 dev bond0
  sudo ip -n lh link set bond0 up
```
