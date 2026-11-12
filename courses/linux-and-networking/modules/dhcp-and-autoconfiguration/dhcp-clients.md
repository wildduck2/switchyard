---
id: dhcp-clients
title: "DHCP clients"
summary: "Get, renew and release leases with Ubuntu's three DHCP clients: systemd-networkd, configured in a `.network` file and driven with `networkctl`; ISC `dhclient`, with `dhclient.conf`, `dhclient-script` and its hooks; and `dhcpcd`, with `dhcpcd.conf`, its hooks and its lease files; and see what each sends the server, and what it leaves behind."
minutes: 50
objectives:
  - Configure a DHCP client in a systemd-networkd `.network` file, and say when `networkctl reload`, `renew` and `reconfigure` apply a change
  - Change what `dhclient` asks for and what it keeps with `dhclient.conf`, and run a hook on each of its events
  - Run `dhcpcd` as a daemon and for one lease, read its lease, and run a hook on each of its events
  - Find each client's lease file, client identifier and way to release a lease
sources:
  - title: "systemd.network(5)"
    url: https://www.freedesktop.org/software/systemd/man/latest/systemd.network.html
  - title: "networkctl(1)"
    url: https://www.freedesktop.org/software/systemd/man/latest/networkctl.html
  - title: "dhclient(8)"
    url: https://manpages.debian.org/unstable/isc-dhcp-client/dhclient.8.en.html
  - title: "dhclient.conf(5)"
    url: https://manpages.debian.org/unstable/isc-dhcp-client/dhclient.conf.5.en.html
  - title: "dhclient-script(8)"
    url: https://manpages.debian.org/unstable/isc-dhcp-client/dhclient-script.8.en.html
  - title: "dhcpcd(8)"
    url: https://manpages.debian.org/unstable/dhcpcd-base/dhcpcd.8.en.html
  - title: "dhcpcd.conf(5)"
    url: https://manpages.debian.org/unstable/dhcpcd-base/dhcpcd.conf.5.en.html
  - title: "dhcpcd-run-hooks(8)"
    url: https://manpages.debian.org/unstable/dhcpcd-base/dhcpcd-run-hooks.8.en.html
  - title: "RFC 4361: Node-specific Client Identifiers for DHCPv4"
    url: https://www.rfc-editor.org/rfc/rfc4361
resources:
  - title: "ArchWiki: systemd-networkd"
    url: https://wiki.archlinux.org/title/Systemd-networkd
    kind: guide
    note: "`.network` files for wired, wireless and bridged links, with DHCP, static addresses and the options of `[DHCPv4]`."
  - title: "ArchWiki: dhcpcd"
    url: https://wiki.archlinux.org/title/Dhcpcd
    kind: guide
    note: "dhcpcd's configuration: client identifiers, static fallbacks, hooks, and running it beside other network managers."
  - title: "dhcpcd on GitHub"
    url: https://github.com/NetworkConfiguration/dhcpcd
    kind: reference
    note: "dhcpcd's source, with its hooks in `hooks/` and its release notes."
---

## Three clients

A machine that gets its address from DHCP runs a **client**: the program that sends the DISCOVER, keeps the lease, renews it at T1 and gives it back. Ubuntu has three.

- **systemd-networkd**'s own client, configured in a `.network` file. On Ubuntu's servers, netplan writes those files, as *systemd-networkd* and *netplan* showed; on its desktops, NetworkManager does the same job with a client of its own.
- **`dhclient`**, ISC's, from the package `isc-dhcp-client`. ISC stopped maintaining it in 2022, with its server, but it is still in many scripts and guides, and *How DHCP works* used it to watch each step.
- **`dhcpcd`**, from the package `dhcpcd-base`: a small client that is still developed, and that also does IPv6.

The clients in this module's lab are namespaces on `lan0`; this lesson starts with the lab machine itself, as the client of an ISP.

## networkd, on an uplink

`dhcp-lab isp` gives the lab machine a second NIC, **`wan0`**, whose cable goes to an ISP's router, a dnsmasq in the namespace `isp` that lends `203.0.113.0/24`:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/dhcp-lab isp; ip -br link show wan0; networkctl list --no-pager
wan0@if11        DOWN           52:54:00:00:71:01 <BROADCAST,MULTICAST>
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
 11 host0    ether    routable    configuring
 12 wan0     ether    off         unmanaged

12 links listed.

$ ls /usr/lib/systemd/network /etc/systemd/network; systemctl is-active systemd-networkd
/etc/systemd/network:
10-lab.network

/usr/lib/systemd/network:
73-usb-net-by-mac.link
80-6rd-tunnel.link
80-6rd-tunnel.network
80-auto-link-local.network.example
80-container-host0-tun.network
80-container-host0.network
80-container-vb.link
80-container-vb.network
80-container-ve.link
80-container-ve.network
80-container-vz.link
80-container-vz.network
80-namespace-ns-tun.link
80-namespace-ns-tun.network
80-namespace-ns.link
80-namespace-ns.network
80-vm-vt.link
80-vm-vt.network
80-wifi-adhoc.network
80-wifi-ap.network.example
80-wifi-station.network.example
89-ethernet.network.example
99-default.link
active
```

`wan0` is **`unmanaged`**: no `.network` file matches it. The one in `/etc` is the lab machine's own, for `host0`; those in `/usr/lib` come with systemd, and the `.example` ones are only examples. A file for `wan0`:

```console runnable
$ sudo tee /etc/systemd/network/20-wan0.network >/dev/null <<'EOF'
> [Match]
> Name=wan0
>
> [Network]
> DHCP=ipv4
> EOF

$ sudo networkctl reload; sleep 4; networkctl status wan0 --no-pager
● 12: wan0
                   Link File: /usr/lib/systemd/network/99-default.link
                Network File: /etc/systemd/network/20-wan0.network
                       State: routable (configured)
                Online state: online
                        Type: ether
                        Kind: veth
                      Driver: veth
            Hardware Address: 52:54:00:00:71:01
                         MTU: 1500 (min: 68, max: 65535)
                       QDisc: noqueue
IPv6 Address Generation Mode: eui64
    Number of Queues (Tx/Rx): 4/4
            Auto negotiation: no
                       Speed: 10Gbps
                      Duplex: full
                        Port: tp
                     Address: 203.0.113.122 (DHCPv4 via 203.0.113.1)
                              fe80::5054:ff:fe00:7101
                     Gateway: 203.0.113.1
                         DNS: 203.0.113.1
           Activation Policy: up
         Required For Online: yes
            DHCPv4 Client ID: IAID:0xece0c920/DUID
          DHCPv6 Client DUID: DUID-EN/Vendor:0000ab11033b68c1edcd747f
```

**`DHCP=ipv4`** in `[Network]` turns the client on, for IPv4 only; `yes` would add DHCPv6. **`networkctl reload`** rereads the files, finds one for `wan0`, and configures it: up, and a lease, `203.0.113.122` from `203.0.113.1`. The **client ID** networkd sent is the kind RFC 4361 describes: an **IAID**, a number for the interface, and the machine's **DUID**, here a `DUID-EN` made from the machine ID, the same for every interface of the machine.

What the lease set up:

```console runnable
$ ip -br addr show wan0; ip route show dev wan0; resolvectl dns wan0; resolvectl domain wan0
wan0@if11        UP             203.0.113.122/24 metric 1024 fe80::5054:ff:fe00:7101/64
default via 203.0.113.1 proto dhcp src 203.0.113.122 metric 1024
203.0.113.0/24 proto kernel scope link src 203.0.113.122 metric 1024
203.0.113.1 proto dhcp scope link src 203.0.113.122 metric 1024
Link 12 (wan0): 203.0.113.1
Link 12 (wan0):
```

The address, and routes **`proto dhcp`**: the default route through the router, and a route to the router itself, so that it is reachable even when it is outside the subnet. All have **metric 1024**, networkd's for routes from DHCP, so that a route set by hand with a lower metric wins. The DNS server went to systemd-resolved, for `wan0`. The domain did not: networkd uses the lease's domain only when told to.

networkd keeps the lease in **`/run/systemd/netif/leases`**, in a file named after the interface's index:

```console runnable
$ ls /run/systemd/netif/leases/; ip -o link show wan0 | cut -d: -f1; sudo cat /run/systemd/netif/leases/$(ip -o link show wan0 | cut -d: -f1)
12
12
# This is private data. Do not parse.
ADDRESS=203.0.113.122
NETMASK=255.255.255.0
ROUTER=203.0.113.1
SERVER_ADDRESS=203.0.113.1
NEXT_SERVER=203.0.113.1
BROADCAST=203.0.113.255
T1=30min
T2=52min 30s
LIFETIME=1h
DNS=203.0.113.1
DOMAINNAME=isp.test
HOSTNAME=lab1
CLIENTID=ffece0c92000020000ab11033b68c1edcd747f

$ sudo cat /run/isp/dnsmasq.leases
1793471452 52:54:00:00:71:01 203.0.113.122 lab1 ff:ec:e0:c9:20:00:02:00:00:ab:11:03:3b:68:c1:ed:cd:74:7f

$ sudo journalctl -u systemd-networkd -b -o cat | grep wan0
wan0: Configuring with /etc/systemd/network/20-wan0.network.
wan0: Link UP
wan0: Gained carrier
wan0: Gained IPv6LL
wan0: DHCPv4 address 203.0.113.122/24, gateway 203.0.113.1 acquired from 203.0.113.1
```

**`Do not parse`**: the file is networkd's, and its format may change; `networkctl status` is the way to read it. It is worth a look all the same: the times, the domain the ISP sent, the name the server gave back, the machine's own, and the client ID in full, which the ISP's server keeps beside the lease: **`ff`**, then the IAID, `ece0c920`, then the DUID.

To renew now rather than at T1:

```console runnable
$ sudo networkctl renew wan0; sleep 2; sudo journalctl -u isp -o cat | tail -n 2
DHCPREQUEST(eth0) 203.0.113.122 52:54:00:00:71:01
DHCPACK(eth0) 203.0.113.122 52:54:00:00:71:01 lab1
```

## Changing what networkd sends

**`[DHCPv4]`** holds the client's settings. Three, added to the file:

```console runnable
$ sudo tee -a /etc/systemd/network/20-wan0.network >/dev/null <<'EOF'
>
> [DHCPv4]
> ClientIdentifier=mac
> Hostname=shop-router
> UseDomains=yes
> EOF
```

- **`ClientIdentifier=mac`**: send the MAC as the client ID, rather than the IAID and DUID.
- **`Hostname=shop-router`**: send this name in option 12, rather than the machine's.
- **`UseDomains=yes`**: use the lease's domain as a search domain for this link.

```console runnable
$ sudo networkctl reload; sleep 4; sudo cat /run/isp/dnsmasq.leases; sudo journalctl -u isp -o cat | tail -n 3; resolvectl domain wan0
1793472123 52:54:00:00:71:01 203.0.113.122 lab1 ff:ec:e0:c9:20:00:02:00:00:ab:11:03:3b:68:c1:ed:cd:74:7f
DHCPOFFER(eth0) 203.0.113.122 52:54:00:00:71:01
DHCPREQUEST(eth0) 203.0.113.122 52:54:00:00:71:01
DHCPACK(eth0) 203.0.113.122 52:54:00:00:71:01 lab1
Link 12 (wan0): isp.test
```

The reload applied `UseDomains`, from the lease networkd already had. It did not start the DHCP client over: the server heard nothing new, and still has the old client ID and the name `lab1`. **`networkctl reconfigure`** does:

```console runnable
$ sudo networkctl reconfigure wan0; sleep 4; sudo cat /run/isp/dnsmasq.leases; sudo journalctl -u isp -o cat | tail -n 6; dig +short @203.0.113.1 shop-router.isp.test
1793472131 52:54:00:00:71:01 203.0.113.123 shop-router 01:52:54:00:00:71:01
1793472123 52:54:00:00:71:01 203.0.113.122 lab1 ff:ec:e0:c9:20:00:02:00:00:ab:11:03:3b:68:c1:ed:cd:74:7f
DHCPDISCOVER(eth0) 203.0.113.122 52:54:00:00:71:01
DHCPOFFER(eth0) 203.0.113.123 52:54:00:00:71:01
DHCPDISCOVER(eth0) 52:54:00:00:71:01
DHCPOFFER(eth0) 203.0.113.123 52:54:00:00:71:01
DHCPREQUEST(eth0) 203.0.113.123 52:54:00:00:71:01
DHCPACK(eth0) 203.0.113.123 52:54:00:00:71:01 shop-router
203.0.113.123

$ networkctl status wan0 --no-pager | grep -E "Address|Client ID"; sudo journalctl -u systemd-networkd -b -o cat | grep wan0 | tail -n 5
            Hardware Address: 52:54:00:00:71:01
IPv6 Address Generation Mode: eui64
                     Address: 203.0.113.123 (DHCPv4 via 203.0.113.1)
            DHCPv4 Client ID: 52:54:00:00:71:01
wan0: DHCPv4 address 203.0.113.122/24, gateway 203.0.113.1 acquired from 203.0.113.1
wan0: Reconfiguring with /etc/systemd/network/20-wan0.network.
wan0: Reconfiguring with /etc/systemd/network/20-wan0.network.
wan0: DHCP lease lost
wan0: DHCPv4 address 203.0.113.123/24, gateway 203.0.113.1 acquired from 203.0.113.1
```

`reconfigure` dropped the lease, **`DHCP lease lost`**, and started from a DISCOVER, asking for `.122` again. The server offered **`.123`**: the new client ID, **`01:52:54:00:00:71:01`**, hardware type 1 and the MAC, is a new client to it, and `.122` is still lent to the old one, until that lease runs out. The new lease carries the new name, which the ISP's DNS now answers for. The journal has two `Reconfiguring` lines: the reload's and `reconfigure`'s.

## Letting go

```console runnable
$ sudo networkctl down wan0; sleep 2; sudo journalctl -u isp -o cat | tail -n 2; sudo networkctl up wan0; sleep 5; ip -br -4 addr show wan0; sudo journalctl -u isp -o cat | tail -n 4
DHCPREQUEST(eth0) 203.0.113.123 52:54:00:00:71:01
DHCPACK(eth0) 203.0.113.123 52:54:00:00:71:01 shop-router
wan0@if11        UP             203.0.113.123/24 metric 1024
DHCPREQUEST(eth0) 203.0.113.123 52:54:00:00:71:01
DHCPACK(eth0) 203.0.113.123 52:54:00:00:71:01 shop-router
DHCPREQUEST(eth0) 203.0.113.123 52:54:00:00:71:01
DHCPACK(eth0) 203.0.113.123 52:54:00:00:71:01 shop-router

$ sudo rm /etc/systemd/network/20-wan0.network; sudo networkctl reload; sleep 2; ip -br -4 addr show wan0; sudo journalctl -u isp -o cat | tail -n 2; sudo cat /run/isp/dnsmasq.leases
DHCPREQUEST(eth0) 203.0.113.123 52:54:00:00:71:01
DHCPACK(eth0) 203.0.113.123 52:54:00:00:71:01 shop-router
1793472134 52:54:00:00:71:01 203.0.113.123 shop-router 01:52:54:00:00:71:01
1793472123 52:54:00:00:71:01 203.0.113.122 lab1 ff:ec:e0:c9:20:00:02:00:00:ab:11:03:3b:68:c1:ed:cd:74:7f
```

**`networkctl down`** sent the server nothing; **`up`** asked for the same address again, with one REQUEST, the INIT-REBOOT of *How DHCP works*. With its file gone, networkd took the address off `wan0`, again without a word to the server: both leases are still lent, until they run out. networkd sends no DHCPRELEASE here.

| `networkctl` | What it does |
| --- | --- |
| `list`, `status LINK` | the links, and one link's addresses, routes, DNS and lease |
| `reload` | reread the `.network` and `.netdev` files and apply them; a DHCP client that runs keeps its lease |
| `reconfigure LINK` | configure a link from scratch: a new lease, with the file's current settings |
| `renew LINK` | renew the lease now |
| `up LINK`, `down LINK` | bring a link up or down |
| `forcerenew LINK` | when networkd is the DHCP server on the link: tell its clients to renew |

## dhclient

The LAN again, with a Kea whose leases are short enough to watch: a minute, renewed after 20 seconds.

```console runnable
$ sudo /usr/local/lib/lab/dhcp-lab lan

$ sudo tee /etc/kea/kea-dhcp4.conf >/dev/null <<'EOF'
> {
> "Dhcp4": {
>     "interfaces-config": { "interfaces": [ "lan0" ] },
>     "valid-lifetime": 60,
>     "renew-timer": 20,
>     "rebind-timer": 45,
>     "subnet4": [
>         {
>             "id": 1,
>             "subnet": "192.168.10.0/24",
>             "pools": [ { "pool": "192.168.10.100 - 192.168.10.199" } ],
>             "option-data": [
>                 { "name": "routers", "data": "192.168.10.1" },
>                 { "name": "domain-name-servers", "data": "192.168.10.1" },
>                 { "name": "domain-name", "data": "lan.test" }
>             ]
>         }
>     ]
> }
> }
> EOF

$ sudo systemctl start kea-dhcp4-server

$ dhclient --help 2>&1 | head -n 8
Usage: dhclient [-4|-6] [-SNTPRI1dvrxi] [-nw] [-p <port>] [-D LL|LLT]
                [--dad-wait-time <seconds>] [--prefix-len-hint <length>]
                [--decline-wait-time <seconds>]
                [--address-prefix-len <length>]
                [-s server-addr] [-cf config-file]
                [-df duid-file] [-lf lease-file]
                [-pf pid-file] [--no-pid] [-e VAR=val]
                [-sf script-file] [interface]*
```

Its files, each with an option to name another: **`-cf`**, the configuration, `/etc/dhcp/dhclient.conf`; **`-lf`**, the leases, `/var/lib/dhcp/dhclient.leases`; **`-pf`**, the PID file, `/run/dhclient.pid`; **`-sf`**, the script that applies a lease, `/usr/sbin/dhclient-script`. The configuration Ubuntu ships:

```console runnable
$ grep -v "^#" /etc/dhcp/dhclient.conf | grep .
option rfc3442-classless-static-routes code 121 = array of unsigned integer 8;
send host-name = gethostname();
request subnet-mask, broadcast-address, time-offset, routers,
	domain-name, domain-name-servers, domain-search, host-name,
	dhcp6.name-servers, dhcp6.domain-search, dhcp6.fqdn, dhcp6.sntp-servers,
	netbios-name-servers, netbios-scope, interface-mtu,
	rfc3442-classless-static-routes, ntp-servers;
timeout 300;
```

- **`option … code 121 = …`**: teaches `dhclient` the format of option 121, classless static routes, which it does not know by name.
- **`send host-name`**: option 12, the machine's name.
- **`request`**: option 55, the options to ask for.
- **`timeout 300`**: give up after five minutes with no lease.

`dhclient` itself sets no address. It runs **`dhclient-script`** at each event, with what happened in **`$reason`** and the lease in variables, and the script calls `ip`. Before and after its own work, the script runs **hooks**:

```console runnable
$ grep -n "run_hook\|exit-hooks\|enter-hooks" /usr/sbin/dhclient-script | head -n 12
193:run_hook() {
210:run_hookdir() {
216:            run_hook $script
229:    if ! run_hook /etc/dhcp/dhclient-exit-hooks; then
234:    if ! run_hookdir /etc/dhcp/dhclient-exit-hooks.d; then
255:run_hook /etc/dhcp/dhclient-enter-hooks
256:run_hookdir /etc/dhcp/dhclient-enter-hooks.d

$ sed -n "193,220p" /usr/sbin/dhclient-script
run_hook() {
    local script="$1"
    local exit_status=0

    if [ -f $script ]; then
        . $script
        exit_status=$?
    fi

    if [ -n "$exit_status" ] && [ "$exit_status" -ne 0 ]; then
        logger -p daemon.err "$script returned non-zero exit status $exit_status"
    fi

    return $exit_status
}

# run scripts in given directory
run_hookdir() {
    local dir="$1"
    local exit_status=0

    if [ -d "$dir" ]; then
        for script in $(run-parts --list $dir); do
            run_hook $script
            exit_status=$((exit_status|$?))
        done
    fi
```

**Enter hooks** run first, and can change the variables before the script uses them; **exit hooks** run last, once the address is set. Each is read with **`.`**, into the script's own shell: a hook needs no execute bit, and sees every variable. The directories are listed with **`run-parts --list`**, in order of name. The reasons the script knows:

```console runnable
$ grep -o "^ *[A-Z0-9|]*)" /usr/sbin/dhclient-script | tr -d " )" | tr "\n" " "; echo
MEDIUM|ARPCHECK|ARPSEND PREINIT BOUND|RENEW|REBIND|REBOOT EXPIRE|FAIL|RELEASE|STOP TIMEOUT PREINIT6 BOUND6|RENEW6|REBIND6 DEPREF6 EXPIRE6|RELEASE6|STOP6
```

The hooks Ubuntu installs, and `pc1`'s copy of them:

```console runnable
$ ls /etc/dhcp /etc/dhcp/dhclient-enter-hooks.d /etc/dhcp/dhclient-exit-hooks.d; sudo ls /etc/netns/pc1/dhcp/dhclient-enter-hooks.d /etc/netns/pc1/dhcp/dhclient-exit-hooks.d
/etc/dhcp:
ddns-keys
debug
dhclient-enter-hooks.d
dhclient-exit-hooks.d
dhclient.conf
dhcpd.conf
dhcpd6.conf

/etc/dhcp/dhclient-enter-hooks.d:
debug
resolved-enter

/etc/dhcp/dhclient-exit-hooks.d:
chrony
debug
resolved
rfc3442-classless-routes
/etc/netns/pc1/dhcp/dhclient-enter-hooks.d:
debug

/etc/netns/pc1/dhcp/dhclient-exit-hooks.d:
chrony
debug
rfc3442-classless-routes

$ sudo grep -n "host-name" /etc/netns/pc1/dhcp/dhclient.conf
15:send host-name "pc1";
17:	domain-name, domain-name-servers, domain-search, host-name,
46:#  option host-name "andare.swiftmedia.com";
```

**`resolved-enter`** and **`resolved`** hand the lease's DNS servers to systemd-resolved; **`chrony`** hands its NTP servers to chrony; **`rfc3442-classless-routes`** adds option 121's routes. `dhcp-lab` gave each client namespace its own `/etc/dhcp`, in `/etc/netns`, which `ip netns exec` puts over the machine's: without the two resolved hooks, so that `pc1`'s DNS servers go to `pc1`'s own `resolv.conf`, and sending `pc1` as its name.

### A hook of your own

An exit hook that logs each event, for `pc1`:

```console runnable
$ sudo tee /etc/netns/pc1/dhcp/dhclient-exit-hooks.d/zz-log >/dev/null <<'EOF'
> # log each run of dhclient-script: why, and the addresses
> echo "$(date +%T) $reason ${interface:-} new=${new_ip_address:-} old=${old_ip_address:-}" >> /run/pc1-dhclient.log
> EOF

$ sudo ip netns exec pc1 dhclient enp1s0; sudo cat /run/pc1-dhclient.log
17:31:04 PREINIT enp1s0 new= old=
17:31:04 BOUND enp1s0 new=192.168.10.100 old=

$ sleep 25; sudo cat /run/pc1-dhclient.log
17:31:04 PREINIT enp1s0 new= old=
17:31:04 BOUND enp1s0 new=192.168.10.100 old=
17:31:24 RENEW enp1s0 new=192.168.10.100 old=192.168.10.100
```

**`PREINIT`**: bring the interface up, before the first DISCOVER. **`BOUND`**: a new lease, with its address in **`$new_ip_address`**. **`RENEW`**, 20 seconds later, at T1: the same lease, renewed, with the address in `$new_ip_address` and **`$old_ip_address`**. The other variables are named the same way: `$new_routers`, `$new_domain_name_servers`, `$new_dhcp_lease_time`.

```console runnable
$ sudo ip netns exec pc1 dhclient -x; sudo ip netns exec pc1 dhclient enp1s0; sudo ip netns exec pc1 dhclient -r enp1s0; sudo cat /run/pc1-dhclient.log
Killed old client process
Killed old client process
17:31:04 PREINIT enp1s0 new= old=
17:31:04 BOUND enp1s0 new=192.168.10.100 old=
17:31:24 RENEW enp1s0 new=192.168.10.100 old=192.168.10.100
17:31:30 STOP enp1s0 new= old=192.168.10.100
17:31:30 PREINIT enp1s0 new= old=
17:31:30 REBOOT enp1s0 new=192.168.10.100 old=
17:31:31 RELEASE enp1s0 new= old=192.168.10.100
```

**`dhclient -x`** stops the running client, which takes the address off, **`STOP`**, and tells the server nothing. A new `dhclient` finds the lease in its lease file, still good, and asks for it back: **`REBOOT`**, the INIT-REBOOT. **`dhclient -r`** releases: **`RELEASE`**, and a DHCPRELEASE to the server. `Killed old client process` is `-x` and `-r` stopping the `dhclient` the PID file names.

A hook's name matters. Two hooks that log a word each, one named with a dot:

```console runnable
$ printf '%s\n' 'echo "dot $reason" >> /run/pc1-hooks.log' | sudo tee /etc/netns/pc1/dhcp/dhclient-exit-hooks.d/zz-log.sh >/dev/null

$ printf '%s\n' 'echo "nodot $reason" >> /run/pc1-hooks.log' | sudo tee /etc/netns/pc1/dhcp/dhclient-exit-hooks.d/zz-log >/dev/null

$ sudo run-parts --list /etc/netns/pc1/dhcp/dhclient-exit-hooks.d
/etc/netns/pc1/dhcp/dhclient-exit-hooks.d/chrony
/etc/netns/pc1/dhcp/dhclient-exit-hooks.d/debug
/etc/netns/pc1/dhcp/dhclient-exit-hooks.d/rfc3442-classless-routes
/etc/netns/pc1/dhcp/dhclient-exit-hooks.d/zz-log

$ sudo ip netns exec pc1 dhclient enp1s0; sudo cat /run/pc1-hooks.log
nodot PREINIT
nodot BOUND

$ sudo ip netns exec pc1 dhclient -r enp1s0
Killed old client process
```

`run-parts` lists only names made of letters, digits, `-` and `_`: **`zz-log.sh`** is skipped, and never runs.

### What it keeps

**`supersede`**, in `dhclient.conf`, replaces an option the server sent with a value of your own; **`prepend`** and **`append`** add to it. Two lines for `pc1`:

```console runnable
$ printf '%s\n' 'supersede domain-name "corp.test";' 'prepend domain-name-servers 192.0.2.53;' | sudo tee -a /etc/netns/pc1/dhcp/dhclient.conf >/dev/null

$ sudo tail -n 2 /etc/netns/pc1/dhcp/dhclient.conf; sudo ip netns exec pc1 dhclient enp1s0; sudo ip netns exec pc1 cat /etc/resolv.conf
supersede domain-name "corp.test";
prepend domain-name-servers 192.0.2.53;
domain corp.test
search corp.test
nameserver 192.0.2.53
nameserver 192.168.10.1
```

The server's domain, `lan.test`, is gone; its DNS server comes after `192.0.2.53`. **`supersede domain-name-servers 192.0.2.53;`** would leave `192.0.2.53` alone. The lease itself is unchanged: `supersede` and `prepend` change what `dhclient-script` is given, and the server never hears of them.

### Two of them

`dhclient` keeps one PID file and one lease file, whatever the interface. A second one, for `pc2`, gets files of its own:

```console runnable
$ sudo ip netns exec pc2 dhclient -v -pf /run/dhclient-pc2.pid -lf /var/lib/dhcp/dhclient-pc2.leases enp2s0 2>&1 | grep -E "^DHCPACK|bound"; ps -o pid,args -C dhclient; ls /var/lib/dhcp /run/dhclient*
DHCPACK of 192.168.10.101 from 192.168.10.1 (xid=0xa6e9e10e)
bound to 192.168.10.101 -- renewal in 17 seconds.
    PID COMMAND
    464 dhclient enp1s0
    493 dhclient -v -pf /run/dhclient-pc2.pid -lf /var/lib/dhcp/dhclient-pc2.leases enp2s0
/run/dhclient-pc2.pid
/run/dhclient.pid

/var/lib/dhcp:
dhclient-pc2.leases
dhclient.leases

$ sudo ip netns exec pc2 dhclient -r -pf /run/dhclient-pc2.pid -lf /var/lib/dhcp/dhclient-pc2.leases enp2s0; sudo ip netns exec pc1 dhclient -r enp1s0; ps -o pid,args -C dhclient
Killed old client process
Killed old client process
    PID COMMAND
```

`renewal in 17 seconds`: `dhclient` renews a little before T1, at a random point.

## dhcpcd

```console runnable
$ dhcpcd --version | head -n 1
dhcpcd 10.3.0

$ grep -v "^#" /etc/dhcpcd.conf | grep .
hostname
duid
persistent
vendorclassid
option domain_name_servers, domain_name, domain_search
option static_routes, classless_static_routes
option interface_mtu
option host_name
option ntp_servers
require dhcp_server_identifier
slaac private
```

**`/etc/dhcpcd.conf`**, one setting a line:

- **`hostname`**: send the machine's name; `hostname NAME` sends another.
- **`duid`**: send a client ID made of an IAID and the DUID dhcpcd keeps in `/var/lib/dhcpcd`, as networkd does; **`clientid`** would send the MAC.
- **`persistent`**: leave the address on the interface when dhcpcd exits.
- **`vendorclassid`**: send option 60, the vendor class, which names the client and the system it runs on.
- **`option`**: the options to ask for, by dhcpcd's names.
- **`require dhcp_server_identifier`**: ignore replies without option 54.
- **`slaac private`**: for IPv6, build addresses that do not show the MAC, as *SLAAC and router advertisements* explains.

`pc2`'s copy, from `dhcp-lab`:

```console runnable
$ sudo grep -v "^#" /etc/netns/pc2/dhcpcd.conf | grep .
hostname pc2
duid 00:03:00:01:52:54:00:00:10:02
persistent
vendorclassid
option domain_name_servers, domain_name, domain_search
option static_routes, classless_static_routes
option interface_mtu
option host_name
option ntp_servers
require dhcp_server_identifier
slaac private
env resolvconf=none
```

Its own name, a DUID of its own, `DUID-LL`, type 3, made from its MAC, and **`env resolvconf=none`**, a variable for the hooks, which this lesson comes to.

### Its hooks

```console runnable
$ dpkg -L dhcpcd-base | grep -iE "hook"
/usr/libexec/dhcpcd-hooks
/usr/libexec/dhcpcd-hooks/01-test
/usr/libexec/dhcpcd-hooks/20-resolv.conf
/usr/libexec/dhcpcd-hooks/30-hostname
/usr/libexec/dhcpcd-hooks/50-timesyncd.conf
/usr/libexec/dhcpcd-run-hooks
/usr/share/doc/dhcpcd-base/examples/hooks
/usr/share/doc/dhcpcd-base/examples/hooks/90-IPv6_debug
/usr/share/man/man8/dhcpcd-run-hooks.8.gz

$ grep -n "hook" /usr/libexec/dhcpcd-run-hooks | head -n 20
4:# Handy variables and functions for our hooks to use
11:state_dir=/run/dhcpcd/hook-state
182:		logger -i -p daemon."$lvl" -t dhcpcd-run-hooks "$interface: $*"
322:# Handy macros for our hooks
334:# Thus, the user can create their dhcpcd.enter/exit-hook script to configure
336:for hook in \
337:	/etc/dhcpcd.enter-hook \
338:	/usr/libexec/dhcpcd-hooks/* \
339:	/etc/dhcpcd.exit-hook
341:	case "$hook" in
344:	for skip in $skip_hooks; do
345:		case "$hook" in
351:	if [ -f "$hook" ]; then
352:		. "$hook"
```

dhcpcd sets the address and the routes itself; **`dhcpcd-run-hooks`** does the rest: **`/etc/dhcpcd.enter-hook`**, then the hooks in **`/usr/libexec/dhcpcd-hooks`**, in order, then **`/etc/dhcpcd.exit-hook`**, each read with `.`, as `dhclient-script` does. **`20-resolv.conf`** writes the DNS servers:

```console runnable
$ grep -n "resolvconf" /usr/libexec/dhcpcd-hooks/20-resolv.conf | head -n 12
2:# Support resolvconf(8) if available
3:# We can merge other dhcpcd resolv.conf files into one like resolvconf,
4:# but resolvconf is preferred as other applications like VPN clients
6:# Also, resolvconf can configure local nameservers such as bind
13:: ${resolvconf:=resolvconf}
14:if command -v "$resolvconf" >/dev/null 2>&1; then
15:	have_resolvconf=true
17:	have_resolvconf=false
182:	if $have_resolvconf; then
184:		printf %s "$conf" | "$resolvconf" -a "$ifname"
198:	if $have_resolvconf; then
199:		"$resolvconf" -d "$ifname" -f
```

When a command `resolvconf` exists, the hook hands it the servers; Ubuntu's is systemd-resolved's. **`$resolvconf`** names the command, and `env resolvconf=none` names one that does not exist, so for `pc2` the hook writes `resolv.conf` itself, which in `pc2` is `pc2`'s own. An exit hook that logs, as `dhclient`'s did:

```console runnable
$ sudo tee /etc/dhcpcd.exit-hook >/dev/null <<'EOF'
> # log each run of the hooks: why, and the addresses
> echo "$(date +%T) $reason ${interface:-} new=${new_ip_address:-} old=${old_ip_address:-}" >> /run/dhcpcd-hooks.log
> EOF

$ sudo ip netns exec pc2 dhcpcd -4 enp2s0; sudo cat /run/dhcpcd-hooks.log
dhcpcd-10.3.0 starting
network namespace: pc2
DUID 00:03:00:01:52:54:00:00:10:02
enp2s0: IAID 00:00:10:02
enp2s0: soliciting a DHCP lease
enp2s0: offered 192.168.10.101 from 192.168.10.1
enp2s0: probing address 192.168.10.101/24
enp2s0: leased 192.168.10.101 for 60 seconds
enp2s0: adding route to 192.168.10.0/24
enp2s0: adding default route via 192.168.10.1
17:31:34 PREINIT enp2s0 new= old=
17:31:34 CARRIER enp2s0 new= old=
17:31:39 BOUND enp2s0 new=192.168.10.101 old=
```

**`-4`**: IPv4 only. dhcpcd says what it does: its DUID, the interface's IAID, the offer, and **`probing address`**: before it uses an address, dhcpcd asks for it with ARP, as RFC 5227 lays out, and declines it if another machine answers. The probe is why `BOUND` comes five seconds after **`CARRIER`**, the reason dhcpcd gives when the link comes up. Then dhcpcd forks into the background, and stays to renew.

### Its lease

```console runnable
$ sudo ls -l /var/lib/dhcpcd; sudo od -A d -t x1 /var/lib/dhcpcd/enp2s0.lease | head -n 3
total 4
-rw-r----- 1 root root 318 Oct 31 17:31 enp2s0.lease
0000000 02 01 06 00 6e 89 d9 44 00 00 00 00 00 00 00 00
0000016 c0 a8 0a 65 00 00 00 00 00 00 00 00 52 54 00 00
0000032 10 02 00 00 00 00 00 00 00 00 00 00 00 00 00 00

$ sudo ip netns exec pc2 dhcpcd -4 -U enp2s0
reason=BOUND
interface=enp2s0
protocol=dhcp
ip_address=192.168.10.101
subnet_cidr=24
broadcast_address=192.168.10.255
network_number=192.168.10.0
subnet_mask=255.255.255.0
routers=192.168.10.1
domain_name_servers=192.168.10.1
host_name=pc2
domain_name=lan.test
dhcp_lease_time=60
dhcp_message_type=5
dhcp_server_identifier=192.168.10.1
dhcp_renewal_time=20
dhcp_rebinding_time=45
dhcp_client_identifier=ff0000100200030001525400001002
resolvconf=none
```

The lease file, **`/var/lib/dhcpcd/enp2s0.lease`**, named after the interface, is the server's ACK as it came, byte for byte: `02`, a reply; `01` and `06`, Ethernet and a 6-byte address; the xid, `6e 89 d9 44`; and at byte 16, **`yiaddr`**, `c0 a8 0a 65`, 192.168.10.101. **`dhcpcd -U`** prints it as the variables the hooks get, `$new_` taken off. `dhcp_message_type=5` is the ACK; the client ID is `ff`, the IAID, and the DUID.

The hooks' log 22 seconds on, and then **`-n`** and **`-k`**:

```console runnable
$ sleep 22; sudo cat /run/dhcpcd-hooks.log
17:31:34 PREINIT enp2s0 new= old=
17:31:34 CARRIER enp2s0 new= old=
17:31:39 BOUND enp2s0 new=192.168.10.101 old=
17:32:00 RENEW enp2s0 new=192.168.10.101 old=192.168.10.101

$ sudo ip netns exec pc2 dhcpcd -4 -n enp2s0; sleep 3; sudo ip netns exec pc2 dhcpcd -4 -k enp2s0; sleep 1; sudo cat /run/dhcpcd-hooks.log
sending signal HUP to pid 548
sending signal ALRM to pid 548
waiting for pid 548 to exit
17:31:34 PREINIT enp2s0 new= old=
17:31:34 CARRIER enp2s0 new= old=
17:31:39 BOUND enp2s0 new=192.168.10.101 old=
17:32:00 RENEW enp2s0 new=192.168.10.101 old=192.168.10.101
17:32:02 RECONFIGURE enp2s0 new=192.168.10.101 old=192.168.10.101
17:32:03 RENEW enp2s0 new=192.168.10.101 old=192.168.10.101
17:32:06 STOP enp2s0 new= old=192.168.10.101
17:32:06 RELEASE enp2s0 new= old=192.168.10.101
17:32:06 STOPPED enp2s0 new= old=
```

A second `dhcpcd` for the same interface does not start: it signals the one running. **`-n`** sends **HUP**: reread the configuration, **`RECONFIGURE`**, and ask the server again, `RENEW`. **`-k`** sends **ALRM**: release, **`RELEASE`**, and exit, `STOPPED`. **`-x`** would exit without a release.

What Kea saw of `pc2`, `dhclient` first, then dhcpcd:

```console runnable
$ sudo journalctl -u kea-dhcp4-server -o cat | grep -E "DHCP4_(PACKET_RECEIVED|RELEASE)" | grep 52:54:00:00:10:02 | sed "s/^.*\] //" | cut -c 1-170
DHCP4_PACKET_RECEIVED [hwtype=1 52:54:00:00:10:02], cid=[no info], tid=0xa6e9e10e: DHCPDISCOVER (type 1) received from 0.0.0.0 to 255.255.255.255 on interface lan0
DHCP4_PACKET_RECEIVED [hwtype=1 52:54:00:00:10:02], cid=[no info], tid=0xa6e9e10e: DHCPREQUEST (type 3) received from 0.0.0.0 to 255.255.255.255 on interface lan0
DHCP4_PACKET_RECEIVED [hwtype=1 52:54:00:00:10:02], cid=[no info], tid=0x32b83d3c: DHCPRELEASE (type 7) received from 192.168.10.101 to 192.168.10.1 on interface lan0
DHCP4_RELEASE [hwtype=1 52:54:00:00:10:02], cid=[no info], tid=0x32b83d3c: address 192.168.10.101 was released properly.
DHCP4_RELEASE_EXPIRED [hwtype=1 52:54:00:00:10:02], cid=[no info], tid=0x32b83d3c: address 192.168.10.101 expired on release.
DHCP4_PACKET_RECEIVED [hwtype=1 52:54:00:00:10:02], cid=[ff:00:00:10:02:00:03:00:01:52:54:00:00:10:02], tid=0x6e89d944: DHCPDISCOVER (type 1) received from 0.0.0.0 to 255
DHCP4_PACKET_RECEIVED [hwtype=1 52:54:00:00:10:02], cid=[ff:00:00:10:02:00:03:00:01:52:54:00:00:10:02], tid=0x6e89d944: DHCPREQUEST (type 3) received from 0.0.0.0 to 255.
DHCP4_PACKET_RECEIVED [hwtype=1 52:54:00:00:10:02], cid=[ff:00:00:10:02:00:03:00:01:52:54:00:00:10:02], tid=0x876dd545: DHCPREQUEST (type 3) received from 192.168.10.101
DHCP4_PACKET_RECEIVED [hwtype=1 52:54:00:00:10:02], cid=[ff:00:00:10:02:00:03:00:01:52:54:00:00:10:02], tid=0x27358fce: DHCPREQUEST (type 3) received from 192.168.10.101
DHCP4_PACKET_RECEIVED [hwtype=1 52:54:00:00:10:02], cid=[ff:00:00:10:02:00:03:00:01:52:54:00:00:10:02], tid=0x5413aef5: DHCPRELEASE (type 7) received from 192.168.10.101
DHCP4_RELEASE [hwtype=1 52:54:00:00:10:02], cid=[ff:00:00:10:02:00:03:00:01:52:54:00:00:10:02], tid=0x5413aef5: address 192.168.10.101 was released properly.
DHCP4_RELEASE_EXPIRED [hwtype=1 52:54:00:00:10:02], cid=[ff:00:00:10:02:00:03:00:01:52:54:00:00:10:02], tid=0x5413aef5: address 192.168.10.101 expired on release.
```

**`cid=[no info]`**: `dhclient` sent no client ID, and Kea knew it by its MAC. dhcpcd's, `ff:00:00:10:02:…`, is the one `-U` printed. dhcpcd's DISCOVER has the xid in the lease file, **`0x6e89d944`**; its renewal at T1 and the one `-n` asked for came from its address, `192.168.10.101`, where the DISCOVER came from `0.0.0.0`. The cut lines go on as the first ones do.

With `env resolvconf=none`, the `resolv.conf` dhcpcd writes for `pc2`; the lab machine's own stays empty:

```console runnable
$ sudo ip netns exec pc2 dhcpcd -4 enp2s0 >/dev/null 2>&1; sudo ip netns exec pc2 cat /etc/resolv.conf; cat /etc/resolv.conf | grep -c .
# Generated by dhcpcd from enp2s0.dhcp
# /etc/resolv.conf.head can replace this line
domain lan.test
nameserver 192.168.10.1
# /etc/resolv.conf.tail can replace this line
0

$ sudo ip netns exec pc2 dhcpcd -4 -k enp2s0 >/dev/null 2>&1
```

### One lease, and no daemon

**`-1`** gets one lease, sets it up, and exits; **`-t`** gives up after so many seconds:

```console runnable
$ sudo ip netns exec pc2 dhcpcd -4 -1 -t 5 enp2s0 2>&1 | tail -n 3; pgrep -c -x dhcpcd
enp2s0: offered 192.168.10.100 from 192.168.10.1
enp2s0: probing address 192.168.10.100/24
timed out
0

$ sudo ip netns exec pc2 dhcpcd -4 -1 -t 15 enp2s0 2>&1 | tail -n 4; pgrep -c -x dhcpcd; sudo ip -n pc2 -4 addr show enp2s0 | grep -A1 inet
enp2s0: adding route to 192.168.10.0/24
enp2s0: adding default route via 192.168.10.1
exiting due to oneshot
dhcpcd exited
0
    inet 192.168.10.100/24 brd 192.168.10.255 scope global dynamic noprefixroute enp2s0
       valid_lft 56sec preferred_lft 45sec
```

Five seconds were not enough: the probe alone takes about that. With fifteen, dhcpcd got its lease and exited, **`exiting due to oneshot`**, and `persistent` left the address. The address is **`dynamic`**: dhcpcd gave the kernel the lease's times, **`valid_lft`**, what is left of the minute, and **`preferred_lft`**, until T2. With no dhcpcd to renew it:

```console runnable
$ sleep 65; sudo ip -n pc2 -4 addr show enp2s0 | grep -A1 inet; echo "---"
---

$ sudo ip netns exec pc2 dhcpcd -4 -k enp2s0
dhcpcd is not running

$ sudo ip netns exec pc2 dhcpcd -4 -A -1 -t 5 enp2s0 2>&1 | tail -n 3
enp2s0: adding default route via 192.168.10.1
exiting due to oneshot
dhcpcd exited
```

The kernel took the address off when the lease ended. **`-k`** has no dhcpcd to signal, so a one-shot lease is never given back. **`-A`**, `--noarp`, skips the probe, and five seconds are enough.

## The three side by side

| | systemd-networkd | dhclient | dhcpcd |
| --- | --- | --- | --- |
| Configuration | `[DHCPv4]` in a `.network` file | `/etc/dhcp/dhclient.conf` | `/etc/dhcpcd.conf` |
| Lease | `/run/systemd/netif/leases/INDEX` | `/var/lib/dhcp/dhclient.leases` | `/var/lib/dhcpcd/IFACE.lease` |
| Client ID | IAID and DUID; `ClientIdentifier=mac` | none, unless `send dhcp-client-identifier` | IAID and DUID, `duid`; the MAC, `clientid` |
| Hooks | none of its own | `/etc/dhcp/dhclient-{enter,exit}-hooks.d` | `/etc/dhcpcd.{enter,exit}-hook`, `/usr/libexec/dhcpcd-hooks` |
| Renew now | `networkctl renew` | | `dhcpcd -n` |
| Release | none sent | `dhclient -r` | `dhcpcd -k` |
| Stop, keep the lease | `networkctl down` | `dhclient -x` | `dhcpcd -x` |

```mistakes
- **Changing `[DHCPv4]` and running only `networkctl reload`.** The DHCP client keeps its lease, and the server keeps the old name and client ID. `networkctl reconfigure LINK` starts it over.
- **Changing a client's ID and expecting its address back.** To the server, a new client ID is a new client; the old lease, and its address, stay lent until they run out.
- **Expecting networkd to give its lease back.** It sent no DHCPRELEASE when the link went down or its file went away; the server held the address until the lease ran out.
- **A dhclient hook named `something.sh`.** `run-parts` skips names with a dot, and the hook never runs.
- **A second `dhclient`, for another interface or namespace, with the default PID and lease files.** They share them; give each its own `-pf` and `-lf`.
- **Typing `dhcpcd` again to change its settings.** It signals the one running: `-n` rereads the configuration, `-k` releases, `-x` stops.
- **`dhcpcd -1 -t 5`.** The ARP probe alone takes about five seconds, and the run times out; give `-t` more, or skip the probe with `-A`.
- **`dhcpcd -1` on a machine that stays up.** No dhcpcd is left to renew, and the kernel takes the address off when the lease ends.
```

```quiz
id: dcl-reload
question: "You add `Hostname=shop-router` to `wan0`'s `[DHCPv4]` section and run `networkctl reload`. The ISP's server still knows the machine as `lab1`. What sends the new name?"
options:
  - text: "`networkctl reconfigure wan0`, which drops the lease and starts the client over with the file's settings"
    correct: true
  - "Nothing: the name is only sent in a DISCOVER, at the next boot"
  - "`systemctl restart systemd-resolved`"
  - "A second `networkctl reload`"
explain: "The reload reread the file, and applied what the lease it had could give, such as `UseDomains`. What the client sends changes when the client starts again, which `reconfigure` does."
```

```quiz
id: dcl-clientid
question: "After `ClientIdentifier=mac` and `networkctl reconfigure wan0`, the machine has `203.0.113.123` where it had `.122`. Why?"
options:
  - text: "The server keys leases on the client ID: the new one is a new client, and `.122` is still lent to the old one"
    correct: true
  - "The MAC of `wan0` changed"
  - "networkd asked for `.123`"
  - "The old lease had run out"
explain: "networkd even asked for `.122` in its DISCOVER, and was offered `.123`. The old lease stays in the server's file, under the old client ID, until it ends."
```

```quiz
id: dcl-dot
question: "A hook at `/etc/dhcp/dhclient-exit-hooks.d/notify.sh` never runs. Why?"
options:
  - text: "`dhclient-script` lists the directory with `run-parts --list`, which skips names with a dot"
    correct: true
  - "It is not executable"
  - "Exit hooks run only for IPv6"
  - "Hooks must be in `/etc/dhcp/dhclient-exit-hooks`, a file"
explain: "A hook is read with `.`, so it needs no execute bit; it needs a name of letters, digits, `-` and `_`. `run-parts --list DIR` shows which files would run."
```

```quiz
id: dcl-reboot
question: "`dhclient -x` stopped `pc1`'s client; a new `dhclient enp1s0` starts while the old lease has time left. What `$reason` does the exit hook see after `PREINIT`?"
options:
  - text: "`REBOOT`"
    correct: true
  - "`BOUND`"
  - "`RENEW`"
  - "`RELEASE`"
explain: "dhclient finds the lease in its lease file and asks for it back with one REQUEST, the INIT-REBOOT. `BOUND` is a lease got from a DISCOVER."
```

```quiz
id: dcl-probe
question: "dhcpcd logs `offered 192.168.10.101`, then `probing address 192.168.10.101/24`, and `leased` five seconds later. What is it doing in between?"
options:
  - text: "Asking for the address with ARP, to make sure no other machine has it, before it uses it"
    correct: true
  - "Waiting for T1"
  - "Waiting for a second offer"
  - "Asking the DNS server for its name"
explain: "RFC 5227's probe: if another machine answers, dhcpcd declines the address, with a DHCPDECLINE. `-A`, `--noarp`, skips it."
```

```task
id: dcl-uplink
title: An ISP uplink with networkd
goal: |
  In the lab machine, `wan0` goes to an ISP's router, which lends addresses with DHCP. Have systemd-networkd configure it, from a file in `/etc/systemd/network`: an address by DHCP, the domain the ISP sends used as the link's search domain, and the name `edge1` sent to the ISP, so that the ISP's DNS answers for `edge1.isp.test` with the machine's address.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dhcp-lab isp'
hints:
  - '`[Match]` with `Name=wan0`, and `[Network]` with `DHCP=ipv4`.'
  - '`[DHCPv4]` takes `UseDomains=` and `Hostname=`.'
  - '`sudo networkctl reload` reads a new file. If `wan0` already has a lease, `sudo networkctl reconfigure wan0` makes the client start over with the new settings.'
checks:
  - name: wan0 has an address from the ISP
    run: |
      lab run 'for i in $(seq 1 40); do ip -4 -br addr show wan0 | grep -q "203\.0\.113\." && break; sleep 0.25; done; ip -4 -br addr show wan0' | grep -Eo '203\.0\.113\.1[0-9][0-9]/24' | sed 's/.*/an address from the ISP/'
    expect: an address from the ISP
  - name: networkd configures wan0 from /etc/systemd/network
    run: |
      lab run 'networkctl status wan0 --no-pager' | grep -c 'Network File: /etc/systemd/network/'
    expect: "1"
  - name: isp.test is wan0's search domain
    run: |
      lab run 'resolvectl domain wan0' | sed 's/^Link [0-9]* //'
    expect: "(wan0): isp.test"
  - name: edge1.isp.test is wan0's address
    run: |
      lab run 'a=$(ip -4 -br addr show wan0 | grep -o "203\.0\.113\.[0-9]*" | head -n 1); n=$(dig +short @203.0.113.1 edge1.isp.test); if [ -n "$a" ] && [ "$a" = "$n" ]; then echo "the name is the address"; else echo "wan0 has $a, edge1.isp.test gives $n"; fi'
    expect: the name is the address
solution: |
  lab run 'printf "%s\n" "[Match]" "Name=wan0" "" "[Network]" "DHCP=ipv4" "" "[DHCPv4]" "UseDomains=yes" "Hostname=edge1" > /etc/systemd/network/20-wan0.network; networkctl reload'
```

```task
id: dcl-hook
title: A hook that writes the address down
goal: |
  In the lab machine, `pc1` gets its address from Kea with `dhclient`. Each time it gets a lease, renews it or gets it back after a restart, its address must be written to `/home/learner/lab/dhcp/dhcp-clients/address`, alone on one line. Add a hook to `pc1`'s `dhclient`, in the copy of `/etc/dhcp` the lab gave it, then get `pc1` a lease.
setup: |
  rm -rf /home/learner/lab/dhcp/dhcp-clients; mkdir -p /home/learner/lab/dhcp/dhcp-clients
  lab stop
  lab run '/usr/local/lib/lab/dhcp-lab lan'
  lab run 'cat > /etc/kea/kea-dhcp4.conf' <<'EOF'
  {
  "Dhcp4": {
      "interfaces-config": { "interfaces": [ "lan0" ] },
      "subnet4": [
          {
              "id": 1,
              "subnet": "192.168.10.0/24",
              "pools": [ { "pool": "192.168.10.100 - 192.168.10.199" } ],
              "option-data": [ { "name": "routers", "data": "192.168.10.1" } ],
              "reservations": [ { "hw-address": "52:54:00:00:10:01", "ip-address": "192.168.10.10" } ]
          }
      ]
  }
  }
  EOF
  lab run 'systemctl start kea-dhcp4-server'
hints:
  - '`pc1`''s hooks are in `/etc/netns/pc1/dhcp/dhclient-exit-hooks.d`. Name the file with letters, digits, `-` and `_` only.'
  - 'The hook is read by `dhclient-script`, with the event in `$reason` and the address in `$new_ip_address`. `BOUND`, `RENEW`, `REBIND` and `REBOOT` are the events with a lease.'
  - 'Then `sudo ip netns exec pc1 dhclient enp1s0`.'
checks:
  - name: pc1 has a hook of its own that run-parts runs
    run: |
      lab run 'run-parts --list /etc/netns/pc1/dhcp/dhclient-exit-hooks.d' | grep -vcE '/(chrony|debug|rfc3442-classless-routes)$' | sed 's/^[1-9][0-9]*$/a hook of its own/'
    expect: a hook of its own
  - name: pc1 has its address
    run: |
      lab run 'ip -n pc1 -4 -br addr show enp1s0' | grep -o '192\.168\.10\.10/24'
    expect: 192.168.10.10/24
  - name: a new lease writes the address down
    run: |
      lab run 'rm -f /home/learner/lab/dhcp/dhcp-clients/address; ip netns exec pc1 dhclient -r enp1s0 >/dev/null 2>&1; ip netns exec pc1 dhclient enp1s0 >/dev/null 2>&1; cat /home/learner/lab/dhcp/dhcp-clients/address'
    expect: 192.168.10.10
solution: |
  lab run 'printf "%s\n" "case \$reason in" "BOUND|RENEW|REBIND|REBOOT) echo \$new_ip_address > /home/learner/lab/dhcp/dhcp-clients/address ;;" "esac" > /etc/netns/pc1/dhcp/dhclient-exit-hooks.d/address'
  lab run 'ip netns exec pc1 dhclient enp1s0' >/dev/null 2>&1
```

```task
id: dcl-supersede
title: DNS of our own
goal: |
  In the lab machine, `pc1` has a lease from Kea, with `dhclient`. Whatever the server sends, `pc1` must resolve names through `192.0.2.53` alone, in the domain `corp.test`; its address and routes still come from the lease. Change `pc1`'s `dhclient` configuration, in the copy of `/etc/dhcp` the lab gave it, and give `pc1` a new lease.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dhcp-lab lan'
  lab run 'cat > /etc/kea/kea-dhcp4.conf' <<'EOF'
  {
  "Dhcp4": {
      "interfaces-config": { "interfaces": [ "lan0" ] },
      "subnet4": [
          {
              "id": 1,
              "subnet": "192.168.10.0/24",
              "pools": [ { "pool": "192.168.10.100 - 192.168.10.199" } ],
              "option-data": [
                  { "name": "routers", "data": "192.168.10.1" },
                  { "name": "domain-name-servers", "data": "192.168.10.1" },
                  { "name": "domain-name", "data": "lan.test" }
              ]
          }
      ]
  }
  }
  EOF
  lab run 'systemctl start kea-dhcp4-server; ip netns exec pc1 dhclient enp1s0' >/dev/null 2>&1
hints:
  - '`pc1`''s configuration is `/etc/netns/pc1/dhcp/dhclient.conf`.'
  - '`supersede OPTION VALUE;` replaces what the server sends. The options are `domain-name-servers` and `domain-name`, whose value is in double quotes.'
  - '`dhclient -r enp1s0`, then `dhclient enp1s0`, in `pc1`, gets a new lease.'
checks:
  - name: a new lease gives pc1 192.0.2.53 and corp.test
    run: |
      lab run 'ip netns exec pc1 dhclient -r enp1s0 >/dev/null 2>&1; ip netns exec pc1 dhclient enp1s0 >/dev/null 2>&1; ip netns exec pc1 cat /etc/resolv.conf' | grep -E '^(search|nameserver) '
    expect: |
      search corp.test
      nameserver 192.0.2.53
  - name: pc1's default route still comes from the lease
    run: |
      lab run 'ip -n pc1 -4 route show default' | grep -o 'default via 192\.168\.10\.1 '
    expect: "default via 192.168.10.1 "
solution: |
  lab run 'printf "%s\n" "supersede domain-name-servers 192.0.2.53;" "supersede domain-name \"corp.test\";" >> /etc/netns/pc1/dhcp/dhclient.conf'
  lab run 'ip netns exec pc1 dhclient -r enp1s0; ip netns exec pc1 dhclient enp1s0' >/dev/null 2>&1
```
