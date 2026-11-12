---
id: tun-and-tap
title: "TUN and TAP"
summary: "Make network interfaces whose other end is a program: create persistent TUN and TAP devices with `ip tuntap`, write a small Python program that answers pings through a TUN device, watch a VPN-style device appear and vanish with its program, put a TAP device in a bridge as a virtual machine's card, and remove devices whose flags must match."
minutes: 35
objectives:
  - Say what a TUN and a TAP device carry, and who uses each
  - Make, read and remove TUN and TAP devices with `ip tuntap`, owned by a user
  - Attach a program to a device through `/dev/net/tun`, and see the carrier follow the program
  - Tell a persistent device from one that lives as long as its program
  - Put a TAP device in a bridge, as a virtual machine's network card
sources:
  - title: "Linux kernel: Universal TUN/TAP device driver"
    url: https://docs.kernel.org/networking/tuntap.html
  - title: "ip(8): the tuntap object"
    url: https://man7.org/linux/man-pages/man8/ip.8.html
  - title: "ip-link(8)"
    url: https://man7.org/linux/man-pages/man8/ip-link.8.html
resources:
  - title: "QEMU: Network emulation, TAP"
    url: https://www.qemu.org/docs/master/system/devices/net.html
    kind: article
    note: "How a virtual machine's card is joined to a TAP device and a bridge."
  - title: "openvpn(8): the --dev option"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/openvpn.8.html
    kind: reference
    note: "A VPN that runs over a TUN device, or over a TAP device to bridge whole Ethernet segments."
---

## A network card with a program on the other end

Every interface so far had another interface at its far end: a cable, a veth peer, a bridge. A **TUN** or **TAP** device has a program there instead. What the kernel sends out of the device, the program reads from a file; what the program writes, arrives in the kernel as if it came in from a wire. A **TUN** device carries IP packets, for programs that work at layer 3; a **TAP** device carries Ethernet frames, with MAC addresses, for programs that work at layer 2.

That is how most of the software that moves packets outside the kernel does it. A VPN such as OpenVPN, or WireGuard's userspace implementations, reads the packets the system sends into its TUN device, encrypts them and sends them over the internet, and writes the ones it receives back. A virtual machine's network card is a TAP device on the host: the hypervisor, QEMU for instance, reads the frames the host sends into it and gives them to the guest, and the guest's frames go the other way. Every such program opens the same file, `/dev/net/tun`.

## A persistent TUN device

`ip tuntap` makes a device ahead of time, so that a program can attach to it later. A device made this way is **persistent**: it stays when no program has it open. `user` names who may attach to it without root. In a namespace of its own:

```console runnable
$ sudo ip netns add tt; sudo ip netns exec tt sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n tt link set lo up

$ sudo ip -n tt tuntap add dev tun0 mode tun user learner

$ sudo ip -n tt tuntap show
tun0: tun persist user 1000

$ sudo ip -n tt link show tun0
11: tun0: <POINTOPOINT,MULTICAST,NOARP> mtu 1500 qdisc noop state DOWN mode DEFAULT group default qlen 500
    link/none

$ sudo ip -n tt -d link show tun0 | grep -o 'tun type.*user [a-z]*'
tun type tun pi off vnet_hdr off persist on user learner
```

`ip tuntap show` lists the devices with their flags. A TUN device is `POINTOPOINT` and `NOARP`, and its link is `link/none`: it has no MAC address, since what it carries has no Ethernet header. The detailed line says `tun type tun`, `persist on`, `user learner`, and `pi off` and `vnet_hdr off`, two headers a program can ask for in front of each packet: `pi`, four bytes of flags and protocol, and `vnet_hdr`, the header virtual machines use for offloads. Give it an address and bring it up:

```console runnable
$ sudo ip -n tt addr add 10.90.0.1/24 dev tun0; sudo ip -n tt link set tun0 up

$ sudo ip -n tt -br link show tun0; sudo ip -n tt route
tun0             DOWN           <NO-CARRIER,POINTOPOINT,MULTICAST,NOARP,UP>
10.90.0.0/24 dev tun0 proto kernel scope link src 10.90.0.1 linkdown

$ sudo ip netns exec tt ping -c 1 -W 1 10.90.0.2 | grep received
1 packets transmitted, 0 received, 100% packet loss, time 0ms
```

Up, but `NO-CARRIER`, and its route is `linkdown`: a TUN device has a carrier exactly while a program has it open, as a veth end has one while its peer is up. The ping went nowhere. The door to the other side is a character device that everyone may open; what decides who may attach to which device is the device's owner:

```console runnable
$ ls -l /dev/net/tun
crw-rw-rw- 1 root root 10, 200 Oct 30 19:21 /dev/net/tun
```

## The program at the other end

A program attaches by opening `/dev/net/tun` and asking for a device by name with the `TUNSETIFF` ioctl, with flags that say TUN or TAP and whether it wants the `pi` header. From then on, each `read` returns one packet and each `write` sends one in. This one answers pings: for every ICMP echo request it reads, it swaps the addresses, makes it a reply, fixes the ICMP checksum, and writes it back. Write it to a file:

```sh runnable
cat > tunecho.py <<'EOF'
import fcntl, os, struct, sys

TUNSETIFF = 0x400454ca
IFF_TUN, IFF_NO_PI = 0x0001, 0x1000

fd = os.open("/dev/net/tun", os.O_RDWR)
fcntl.ioctl(fd, TUNSETIFF, struct.pack("16sH", sys.argv[1].encode(), IFF_TUN | IFF_NO_PI))
print("attached to", sys.argv[1], flush=True)

def checksum(b):
    if len(b) % 2:
        b += b"\0"
    s = sum(struct.unpack(">%dH" % (len(b) // 2), b))
    s = (s >> 16) + (s & 0xFFFF)
    s += s >> 16
    return ~s & 0xFFFF

while True:
    p = bytearray(os.read(fd, 2048))
    if p[0] >> 4 != 4 or p[9] != 1:
        continue
    h = (p[0] & 0x0F) * 4
    src, dst = bytes(p[12:16]), bytes(p[16:20])
    print("read", len(p), "bytes:", ".".join(map(str, src)), ">", ".".join(map(str, dst)), "ICMP type", p[h], flush=True)
    if p[h] == 8:
        p[12:16], p[16:20] = dst, src
        p[h] = 0
        p[h + 2:h + 4] = b"\0\0"
        p[h + 2:h + 4] = struct.pack(">H", checksum(bytes(p[h:])))
        os.write(fd, bytes(p))
EOF
```

`p[0] >> 4` is the IP version, `p[9]` the protocol, 1 for ICMP, and `h` the length of the IP header, where the ICMP message starts with its type, 8 for a request and 0 for a reply. Swapping the addresses leaves the IP header's checksum right, since a sum does not depend on the order. Run it as `learner`, who owns `tun0`, inside the namespace, in the background:

```console runnable
$ sudo ip netns exec tt sudo -u learner python3 tunecho.py tun0 > tunecho.log &
[1] 143351

$ sleep 1; sudo ip -n tt -br link show tun0
tun0             UP             <POINTOPOINT,MULTICAST,NOARP,UP,LOWER_UP>

$ sudo ip netns exec tt ping -c 2 10.90.0.2
PING 10.90.0.2 (10.90.0.2) 56(84) bytes of data.
64 bytes from 10.90.0.2: icmp_seq=1 ttl=64 time=1.41 ms
64 bytes from 10.90.0.2: icmp_seq=2 ttl=64 time=0.292 ms

--- 10.90.0.2 ping statistics ---
2 packets transmitted, 2 received, 0% packet loss, time 1003ms
rtt min/avg/max/mdev = 0.292/0.852/1.412/0.560 ms

$ cat tunecho.log
attached to tun0
read 84 bytes: 10.90.0.1 > 10.90.0.2 ICMP type 8
read 84 bytes: 10.90.0.1 > 10.90.0.2 ICMP type 8
```

`sudo -u learner` runs the program as `learner` again, inside the namespace that `sudo ip netns exec` entered. The moment it attached, `tun0` got its carrier, `UP` with `LOWER_UP`. The kernel routed the pings to `10.90.0.2` into `tun0`, the program read each one, 84 bytes of IP packet, and the replies it wrote came back in as if from a machine at `10.90.0.2`. A VPN does the same with a network in the middle: it writes in what arrives from the other side. End the program, and the carrier goes with it:

```console runnable
$ sudo pkill -f '^python3 tunecho'; wait %1
[1]+  Terminated                 sudo ip netns exec tt sudo -u learner python3 tunecho.py tun0 > tunecho.log

$ sudo ip -n tt -br link show tun0
tun0             DOWN           <NO-CARRIER,POINTOPOINT,MULTICAST,NOARP,UP>
```

`tun0` stays, being persistent, ready for the next program. Making a device takes `CAP_NET_ADMIN`; attaching to one that `learner` owns does not, which is what `user` is for: a VPN client or a virtual machine can run without root once the device exists.

## Devices that live with their program

A program can also name a device that does not exist yet, and `TUNSETIFF` makes it, if the program may: that takes root. A device made that way is not persistent, and goes away when the program closes it. That is what a VPN does: `openvpn` makes `tun0` when it starts, and it is gone when it stops. As `learner`, there is no right to make one:

```console runnable
$ sudo ip netns exec tt sudo -u learner python3 tunecho.py vpn0 2>&1 | tail -n 1
PermissionError: [Errno 1] Operation not permitted
```

With root, the same program makes `vpn0`, and `ip tuntap show` lists it without `persist`:

```console runnable
$ sudo ip netns exec tt python3 tunecho.py vpn0 > vpn0.log &
[1] 143454

$ sleep 1; sudo ip -n tt tuntap show
tun0: tun persist user 1000
vpn0: tun

$ sudo pkill -f '^python3 tunecho'; wait %1
[1]+  Terminated                 sudo ip netns exec tt python3 tunecho.py vpn0 > vpn0.log

$ sudo ip -n tt link show vpn0
Device "vpn0" does not exist.
```

## TAP: a virtual machine's card

A TAP device carries whole Ethernet frames, so it has a MAC address and can be a bridge port. That is how a virtual machine joins a LAN: the host makes a TAP device, puts it in the bridge that holds its own card, and the hypervisor attaches to it. Make a small LAN, the bridge `br0` in `tb` with a host `th` on it, and a TAP device as the machine's card, with a fixed MAC address:

```console runnable
$ for n in tb th; do sudo ip netns add $n; sudo ip netns exec $n sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n $n link set lo up; done

$ sudo ip -n tb link add br0 type bridge; sudo ip -n tb link set br0 up

$ sudo ip -n th link add eth0 address 02:00:00:00:00:61 type veth peer name p1 address 02:00:00:00:06:01 netns tb; sudo ip -n tb link set p1 master br0 up

$ sudo ip -n th addr add 10.92.0.11/24 dev eth0; sudo ip -n th link set eth0 up

$ sudo ip -n tb tuntap add dev tap0 mode tap user learner; sudo ip -n tb link set tap0 address 02:00:00:00:00:a0

$ sudo ip -n tb link set tap0 master br0 up

$ sudo ip -n tb -br link show tap0; sudo bridge -n tb link show dev tap0
tap0             DOWN           02:00:00:00:00:a0 <NO-CARRIER,BROADCAST,MULTICAST,UP>
13: tap0: <NO-CARRIER,BROADCAST,MULTICAST,UP> mtu 1500 master br0 state disabled priority 32 cost 2
```

With no program attached, `tap0` has no carrier, and the bridge keeps the port `disabled`. The program in place of the machine prints the ARP requests it reads, the first thing any machine on a LAN hears:

```sh runnable
cat > tapdump.py <<'EOF'
import fcntl, os, struct, sys

TUNSETIFF = 0x400454ca
IFF_TAP, IFF_NO_PI = 0x0002, 0x1000

fd = os.open("/dev/net/tun", os.O_RDWR)
fcntl.ioctl(fd, TUNSETIFF, struct.pack("16sH", sys.argv[1].encode(), IFF_TAP | IFF_NO_PI))
print("attached to", sys.argv[1], flush=True)

def mac(b):
    return ":".join("%02x" % x for x in b)

def ip(b):
    return ".".join(map(str, b))

while True:
    f = os.read(fd, 2048)
    if f[12:14] == b"\x08\x06":
        print(mac(f[6:12]), ">", mac(f[0:6]), "ARP, who has", ip(f[38:42]), "tell", ip(f[28:32]), flush=True)
EOF
```

Run it as `learner`, who owns `tap0`, in the bridge's namespace, where `tap0` is:

```console runnable
$ sudo ip netns exec tb sudo -u learner python3 tapdump.py tap0 > tapdump.log &
[1] 143669

$ sleep 1; sudo ip -n tb -br link show tap0; sudo bridge -n tb link show dev tap0
tap0             UP             02:00:00:00:00:a0 <BROADCAST,MULTICAST,UP,LOWER_UP>
13: tap0: <BROADCAST,MULTICAST,UP,LOWER_UP> mtu 1500 master br0 state forwarding priority 32 cost 2
```

The only differences from `tunecho.py` are `IFF_TAP`, and that each read now starts with the Ethernet header: destination MAC address, source MAC address, and EtherType, `0x0806` for ARP. Attached, `tap0` has its carrier, and the port is `forwarding`. When `th` looks for an address on the LAN, the program reads the broadcast like every other machine:

```console runnable
$ sudo ip netns exec th ping -c 1 -W 1 10.92.0.99 | grep received
1 packets transmitted, 0 received, 100% packet loss, time 0ms

$ sudo pkill -f '^python3 tapdump'; wait %1
[1]+  Terminated                 sudo ip netns exec tb sudo -u learner python3 tapdump.py tap0 > tapdump.log

$ cat tapdump.log
attached to tap0
02:00:00:00:00:61 > ff:ff:ff:ff:ff:ff ARP, who has 10.92.0.99 tell 10.92.0.11
02:00:00:00:00:61 > ff:ff:ff:ff:ff:ff ARP, who has 10.92.0.99 tell 10.92.0.11
```

Two requests for one ping: with no answer, `th` asks again after a second, and the program was ended before a third. A real guest would answer for its own address, and its frames would leave through `tap0` into the bridge. QEMU attaches with `-netdev tap,id=n0,ifname=tap0,script=no,downscript=no`; libvirt makes the TAP devices itself and names them `vnet0`, `vnet1` and on.

## Removing devices

`ip tuntap del` takes the same `mode` as the device, and the same flags: a device made with `multi_queue`, which lets several programs or threads attach to one device, each with a queue of its own, is not found without it:

```console runnable
$ sudo ip -n tb tuntap add dev tun9 mode tun multi_queue; sudo ip -n tb tuntap show
tap0: tap persist user 1000
tun9: tun multi_queue persist

$ sudo ip -n tb tuntap del dev tun9 mode tun
ioctl(TUNSETIFF): Invalid argument

$ sudo ip -n tb tuntap del dev tun9 mode tun multi_queue; sudo ip -n tb tuntap show
tap0: tap persist user 1000
```

`ioctl(TUNSETIFF): Invalid argument` is the kernel refusing to attach to `tun9` without the flag it was made with, since `ip tuntap del` works by attaching and then dropping `persist`. `ip link del tun9` would have worked too, whatever the flags.

## Cleaning up

```console runnable
$ for n in tt tb th; do sudo ip netns delete $n; done; rm tunecho.py tunecho.log vpn0.log tapdump.py tapdump.log
```

## Mistakes

- **Expecting a carrier with nothing attached.** A TUN or TAP device is `NO-CARRIER` and its routes `linkdown` until a program opens it; a TAP bridge port stays `disabled`.
- **A TUN device in a bridge.** A bridge needs Ethernet frames; it is a TAP device that can be a port.
- **Making the device as the user who will run the program.** Making one needs `CAP_NET_ADMIN`; make it with `sudo ip tuntap add ... user NAME`, and the program attaches without root.
- **Deleting with different flags.** `ip tuntap del` must match `mode` and flags such as `multi_queue`; `ip link del` does not care.
- **A device that vanished.** One made by a program without `persist` lives as long as the program's file descriptor; it is gone after a VPN client stops or crashes.
- **Forgetting `IFF_NO_PI`.** Without it, every read starts with four bytes of packet information, and the IP header is not at offset 0.

## Check yourself

```quiz
id: tt-what
question: "What does a program read from a TUN device, and from a TAP device?"
options:
  - "Ethernet frames from both"
  - text: "IP packets from a TUN device, Ethernet frames from a TAP device"
    correct: true
  - "Ethernet frames from a TUN device, IP packets from a TAP device"
  - "Raw bits from both, which the program decodes"
explain: "TUN works at layer 3 and has no MAC address; TAP works at layer 2, has one, and can be a bridge port."
```

```quiz
id: tt-carrier
question: "`ip -br link show tun0` prints `DOWN` with `<NO-CARRIER,POINTOPOINT,MULTICAST,NOARP,UP>`. What is wrong?"
options:
  - "`tun0` has no address"
  - "`tun0` is not persistent"
  - text: "No program has `tun0` open"
    correct: true
  - "The far end of `tun0`'s cable is down"
explain: "A TUN or TAP device has a carrier exactly while a program has it open. Start the VPN or the virtual machine, and it comes up."
```

```quiz
id: tt-persist
question: "A VPN client made `tun0` itself when it started. It crashes. What happens to `tun0`?"
options:
  - text: "It disappears, with its addresses and routes"
    correct: true
  - "It stays, with no carrier, until the client starts again"
  - "It stays and keeps forwarding packets"
  - "It stays until it is deleted with `ip tuntap del`"
explain: "A device made through `TUNSETIFF` without `persist` lives as long as the file descriptor that made it. `ip tuntap add` makes persistent ones, which outlive their programs."
```

```quiz
id: tt-user
question: "What does `user learner` in `ip tuntap add dev tun0 mode tun user learner` allow?"
options:
  - "`learner` may make new TUN devices"
  - "`learner` may change `tun0`'s addresses"
  - text: "A program running as `learner` may attach to `tun0` without root"
    correct: true
  - "Only `learner` may send packets through `tun0`"
explain: "Making a device and configuring it still take `CAP_NET_ADMIN`; the owner may only open it, which is all a VPN client or a virtual machine needs."
```

```quiz
id: tt-vm
question: "A virtual machine must be a machine on the host's LAN, with its own MAC address. What does the host give it?"
options:
  - "A TUN device with an address on the LAN"
  - text: "A TAP device in the bridge that holds the host's card"
    correct: true
  - "A TUN device in the bridge that holds the host's card"
  - "A TAP device with the host's own address"
explain: "The guest sends Ethernet frames with its own MAC address, so it needs a TAP device, and the bridge joins it to the LAN. A TUN device carries no MAC addresses and cannot be a bridge port."
```

```quiz
id: tt-del
question: "`sudo ip tuntap del dev tun9 mode tun` answers `ioctl(TUNSETIFF): Invalid argument`, and `ip tuntap show` lists `tun9: tun multi_queue persist`. What now?"
options:
  - "Stop the program attached to `tun9`"
  - "Delete it as `mode tap`"
  - text: "Repeat it with `multi_queue`, or use `ip link del tun9`"
    correct: true
  - "Reboot: persistent devices cannot be removed"
explain: "`ip tuntap del` attaches to the device to drop `persist`, and attaching needs the same flags it was made with. `ip link del` removes it through netlink, with no flags at all."
```

```command
id: tt-add-cmd
question: "Make a persistent TAP device `tap0` that a program running as the user `qemu` may attach to without root."
accept:
  - "ip tuntap add dev tap0 mode tap user qemu"
pattern: '^(sudo )?ip tuntap add (dev |name )?tap0 mode tap user qemu$|^(sudo )?ip tuntap add mode tap (dev |name )?tap0 user qemu$|^(sudo )?ip tuntap add mode tap user qemu (dev |name )?tap0$'
explain: "`mode tap` for Ethernet frames, `user` for the owner. Devices made by `ip tuntap add` are persistent."
```

```command
id: tt-show-cmd
question: "List the TUN and TAP devices, with their flags and owners."
accept:
  - "ip tuntap show"
pattern: '^(sudo )?ip tuntap( show| list| ls)?$'
explain: "Each line is a device with its mode and flags, such as `tun0: tun persist user 1000`. `ip -d link show tun0` gives the same details for one."
```

## Practice

```task
id: tt-tun
title: A device for the VPN client
goal: |
  A VPN client will run as `learner` in the namespace `vt`, without root, and expects to find a TUN device named `tun0` there, with the address `10.93.0.1/24`, up. Make the device so that it is there before the client starts and stays when the client stops, and so that `learner` may attach to it.
setup: |
  sudo ip netns delete vt 2>/dev/null
  sudo ip netns add vt; sudo ip netns exec vt sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n vt link set lo up
hints:
  - '`ip tuntap add` makes a persistent device; `mode tun` carries IP packets.'
  - '`user learner` lets `learner` attach: `sudo ip -n vt tuntap add dev tun0 mode tun user learner`.'
  - 'Then the address with `ip -n vt addr add`, and `ip -n vt link set tun0 up`.'
checks:
  - name: tun0 is a persistent TUN device owned by learner
    run: |
      sudo ip -n vt -d link show tun0 2>&1 | grep -o 'tun type [a-z]*\|persist [a-z]*\|user [a-z]*' | tr '\n' ' ' | sed 's/ $//'; echo
    expect: tun type tun persist on user learner
  - name: tun0 has 10.93.0.1/24 and is up
    run: |
      sudo ip -n vt -o -4 addr show dev tun0 2>&1 | awk '{print $4}'
      sudo ip -n vt link show tun0 2>/dev/null | grep -q '[<,]UP[,>]' && echo "tun0 is up" || echo "tun0 is not up"
    expect: |
      10.93.0.1/24
      tun0 is up
  - name: learner can attach to tun0 without root, and it gets a carrier
    run: |
      sudo ip netns exec vt sudo -u learner python3 -c 'import fcntl, os, struct; fd = os.open("/dev/net/tun", os.O_RDWR); fcntl.ioctl(fd, 0x400454ca, struct.pack("16sH", b"tun0", 0x1001)); print("attached"); print(open("/sys/class/net/tun0/carrier").read().strip() == "1" and "carrier" or "no carrier")' 2>&1 | tail -n 2
    expect: |
      attached
      carrier
solution: |
  sudo ip -n vt tuntap add dev tun0 mode tun user learner
  sudo ip -n vt addr add 10.93.0.1/24 dev tun0
  sudo ip -n vt link set tun0 up
```

```task
id: tt-tap-bridge
title: A card for the virtual machine
goal: |
  A virtual machine will run as `learner` and join the LAN of the bridge `br0` in the namespace `vb`. Make it a card: a persistent TAP device named `vm0` that `learner` may attach to, a port of `br0`, up.
setup: |
  sudo ip netns delete vb 2>/dev/null
  sudo ip netns add vb; sudo ip netns exec vb sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n vb link set lo up
  sudo ip -n vb link add br0 type bridge; sudo ip -n vb link set br0 up
hints:
  - 'A virtual machine sends Ethernet frames: `mode tap`.'
  - '`sudo ip -n vb tuntap add dev vm0 mode tap user learner` makes it.'
  - '`sudo ip -n vb link set vm0 master br0 up` makes it a port of the bridge.'
checks:
  - name: vm0 is a persistent TAP device owned by learner
    run: |
      sudo ip -n vb -d link show vm0 2>&1 | grep -o 'tun type [a-z]*\|persist [a-z]*\|user [a-z]*' | tr '\n' ' ' | sed 's/ $//'; echo
    expect: tun type tap persist on user learner
  - name: vm0 is an up port of br0
    run: |
      sudo ip -n vb link show vm0 2>&1 | grep -o 'master [^ ]*'
      sudo ip -n vb link show vm0 2>/dev/null | grep -q '[<,]UP[,>]' && echo "vm0 is up" || echo "vm0 is not up"
    expect: |
      master br0
      vm0 is up
  - name: with learner's program attached, the port forwards
    run: |
      sudo ip netns exec vb sudo -u learner python3 -c 'import fcntl, os, struct, time; fd = os.open("/dev/net/tun", os.O_RDWR); fcntl.ioctl(fd, 0x400454ca, struct.pack("16sH", b"vm0", 0x1002)); time.sleep(3)' > /dev/null 2>&1 &
      s=""; i=0; while [ $i -lt 30 ]; do s=$(sudo bridge -n vb link show dev vm0 2>/dev/null | grep -o 'state [a-z]*'); [ "$s" = "state forwarding" ] && break; sleep 0.1; i=$((i+1)); done
      wait
      echo "${s:-no state}"
    expect: state forwarding
solution: |
  sudo ip -n vb tuntap add dev vm0 mode tap user learner
  sudo ip -n vb link set vm0 master br0 up
```

```task
id: tt-remove
title: One device too many
goal: |
  The namespace `vq` has three persistent devices: `tun0`, `tap0`, and `tun9`, which nothing uses any more. Remove `tun9`, and only `tun9`.
setup: |
  sudo ip netns delete vq 2>/dev/null
  sudo ip netns add vq; sudo ip netns exec vq sysctl -q -w net.ipv6.conf.all.disable_ipv6=1 net.ipv6.conf.default.disable_ipv6=1; sudo ip -n vq link set lo up
  sudo ip -n vq tuntap add dev tun0 mode tun
  sudo ip -n vq tuntap add dev tap0 mode tap
  sudo ip -n vq tuntap add dev tun9 mode tun multi_queue
hints:
  - '`sudo ip -n vq tuntap show` lists the devices with the flags they were made with.'
  - '`ip tuntap del` needs the same mode and flags: `sudo ip -n vq tuntap del dev tun9 mode tun multi_queue`.'
  - '`sudo ip -n vq link del tun9` works whatever the flags.'
checks:
  - name: tun9 is gone
    run: |
      sudo ip -n vq link show tun9 > /dev/null 2>&1 && echo "tun9 is still there" || echo "tun9 is gone"
    expect: tun9 is gone
  - name: tun0 and tap0 are still there
    run: |
      sudo ip -n vq tuntap show 2>&1 | sort
    expect: |
      tap0: tap persist
      tun0: tun persist
solution: |
  sudo ip -n vq tuntap del dev tun9 mode tun multi_queue
```
