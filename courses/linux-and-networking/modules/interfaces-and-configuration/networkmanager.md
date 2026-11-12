---
id: networkmanager
title: "NetworkManager"
summary: "Start NetworkManager in the lab machine and find out why Ubuntu's package manages nothing, give it devices with a file in `conf.d`, make and change connection profiles with `nmcli`, find where Ubuntu stores them, write a keyfile by hand, and take a DHCP lease from systemd-networkd's server, without the two programs fighting over an interface."
minutes: 50
objectives:
  - Tell a NetworkManager device from a connection, and read their states with `nmcli device` and `nmcli connection`
  - Say why NetworkManager on Ubuntu leaves wired and virtual devices alone, and choose the devices it manages in `conf.d`
  - Add, change, apply, reapply, take down and delete connection profiles with `nmcli`
  - Find where a profile is stored on Ubuntu and elsewhere, and write a keyfile NetworkManager will load
  - Get an address over DHCP with NetworkManager, and keep it and systemd-networkd off each other's interfaces
  - Read profiles and devices in scripts with `nmcli -t`, `-f` and `-g`
sources:
  - title: "nmcli(1)"
    url: https://networkmanager.dev/docs/api/latest/nmcli.html
  - title: "NetworkManager.conf(5)"
    url: https://networkmanager.dev/docs/api/latest/NetworkManager.conf.html
  - title: "nm-settings-nmcli(5): the settings of a connection"
    url: https://networkmanager.dev/docs/api/latest/nm-settings-nmcli.html
  - title: "nm-settings-keyfile(5)"
    url: https://networkmanager.dev/docs/api/latest/nm-settings-keyfile.html
  - title: "Netplan: NetworkManager and Netplan"
    url: https://netplan.readthedocs.io/en/stable/netplan-everywhere/
  - title: "LPI 109.2: Persistent network configuration"
    url: https://wiki.lpi.org/wiki/LPIC-1_Objectives_V5.0#109.2_Persistent_network_configuration
resources:
  - title: "nmcli-examples(7)"
    url: https://networkmanager.dev/docs/api/latest/nmcli-examples.html
    kind: reference
    note: "Worked `nmcli` sessions: Wi-Fi, a static address, bonds, bridges, VLANs and reading the output in scripts."
  - title: "Red Hat: Configuring and managing networking"
    url: https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html/configuring_and_managing_networking/index
    kind: guide
    note: "NetworkManager on the servers that use it everywhere, with `nmcli`, keyfiles and `nmtui` side by side for each task."
---

## Installed, and managing nothing

**NetworkManager** is the network service of desktops and laptops, and of Fedora's and Red Hat's servers. It configures interfaces from profiles, joins Wi-Fi networks and VPNs, takes a DHCP lease wherever a laptop is plugged in, and changes all of it while it runs, from a menu or from **`nmcli`**, its command line. Ubuntu Server leaves the network to systemd-networkd through netplan; Ubuntu Desktop gives netplan's `renderer: NetworkManager`. The lab machine has it installed, and not running:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ systemctl is-enabled NetworkManager
disabled

$ sudo systemctl start NetworkManager

$ nmcli general
STATE         CONNECTIVITY  WIFI-HW  WIFI     WWAN-HW  WWAN     METERED
disconnected  unknown       missing  enabled  missing  enabled  unknown

$ nmcli device
DEVICE    TYPE      STATE      CONNECTION
erspan0   erspan    unmanaged  --
host0     ethernet  unmanaged  --
gre0      iptunnel  unmanaged  --
gretap0   iptunnel  unmanaged  --
ip6_vti0  iptunnel  unmanaged  --
ip6gre0   iptunnel  unmanaged  --
ip6tnl0   iptunnel  unmanaged  --
ip_vti0   iptunnel  unmanaged  --
sit0      iptunnel  unmanaged  --
tunl0     iptunnel  unmanaged  --
lo        loopback  unmanaged  --
```

`nmcli general` is NetworkManager's view of the machine: `disconnected`, as nothing is connected through it; `WIFI-HW missing`, no Wi-Fi card; `WWAN` is a mobile modem. A **device** is NetworkManager's word for an interface, and its **STATE** is what NetworkManager does with it:

| STATE | Means |
| --- | --- |
| `unmanaged` | NetworkManager leaves it alone |
| `unavailable` | Managed, and cannot be used now: a cable out, Wi-Fi switched off |
| `disconnected` | Managed and ready, with no connection active |
| `connecting` | A connection is being activated: often, waiting for a DHCP lease |
| `connected` | A connection is active on it |
| `connected (externally)` | Configured by something else, which NetworkManager records and leaves |

Every device here is `unmanaged`, and `nmcli device show` says why. nmcli shows its output in `less` when a line is wider than the terminal, and this one is, so pipe it into `grep`, which also picks the lines:

```console runnable
$ nmcli device show host0 | grep -E 'STATE|REASON'
GENERAL.STATE:                          10 (unmanaged)

$ ls /usr/lib/NetworkManager/conf.d /etc/NetworkManager/conf.d
/etc/NetworkManager/conf.d:
default-wifi-powersave-on.conf

/usr/lib/NetworkManager/conf.d:
10-default-firewall-use-iptables.conf  10-globally-managed-devices.conf

$ cat /usr/lib/NetworkManager/conf.d/10-globally-managed-devices.conf
[keyfile]
unmanaged-devices=*,except:type:wifi,except:type:gsm,except:type:cdma

$ cat /etc/NetworkManager/NetworkManager.conf
[main]
plugins=ifupdown,keyfile

[ifupdown]
managed=false

[device]
wifi.scan-rand-mac-address=no
```

Ubuntu's package leaves every device unmanaged but Wi-Fi cards and mobile modems (`gsm`, `cdma`), so installing NetworkManager on a server does not take the cards away from networkd. netplan lifts that: when a netplan file asks for `renderer: NetworkManager`, it writes an empty `/run/NetworkManager/conf.d/10-globally-managed-devices.conf`, which hides this one, as *netplan* found, and NetworkManager manages every device from its next start. `plugins=ifupdown,keyfile` says where profiles come from: keyfiles, NetworkManager's own files, and on Debian and Ubuntu `/etc/network/interfaces`, whose interfaces it leaves to ifupdown (`managed=false`).

## Choosing its devices

NetworkManager's own settings come from `NetworkManager.conf` and the `conf.d` folders, `/usr/lib/NetworkManager/conf.d`, `/run/NetworkManager/conf.d` and `/etc/NetworkManager/conf.d`, read in the order of their names, so that a later file's setting replaces an earlier one's; a file in `/etc` hides one of the same name elsewhere, as networkd's folders do. Manage every device but two, and make no profiles unasked:

```sh runnable
cat > 50-lab.conf <<'EOF'
[main]
no-auto-default=*

[keyfile]
unmanaged-devices=interface-name:host0;interface-name:ve0
EOF
sudo install -m 644 50-lab.conf /etc/NetworkManager/conf.d/
```

| Setting | Means |
| --- | --- |
| `unmanaged-devices=` | Devices to leave alone, separated by `;`: `interface-name:`, `mac:`, `type:`, `driver:`, with `*` and `except:` |
| `no-auto-default=*` | Do not make a DHCP profile, `Wired connection 1`, for each wired device that has none |

`host0` is the lab machine's link, which networkd configures, and `ve0` will be networkd's too, later on. Two programs configuring one interface undo each other's work, each putting back what it was told. **`nmcli general reload conf`** reads the settings again, without a restart:

```console runnable
$ sudo nmcli general reload conf

$ NetworkManager --print-config | head -n 1
# NetworkManager configuration: /etc/NetworkManager/NetworkManager.conf, /usr/lib/NetworkManager/conf.d/{10-default-firewall-use-iptables.conf,10-globally-managed-devices.conf}, /etc/NetworkManager/conf.d/{50-lab.conf,default-wifi-powersave-on.conf}

$ NetworkManager --print-config | grep -A1 '^\[keyfile\]'
[keyfile]
unmanaged-devices=interface-name:host0;interface-name:ve0

$ nmcli device
DEVICE    TYPE      STATE                   CONNECTION
lo        loopback  connected (externally)  lo
erspan0   erspan    unmanaged               --
host0     ethernet  unmanaged               --
gre0      iptunnel  unmanaged               --
gretap0   iptunnel  unmanaged               --
ip6_vti0  iptunnel  unmanaged               --
ip6gre0   iptunnel  unmanaged               --
ip6tnl0   iptunnel  unmanaged               --
ip_vti0   iptunnel  unmanaged               --
sit0      iptunnel  unmanaged               --
tunl0     iptunnel  unmanaged               --
```

**`NetworkManager --print-config`** prints the settings as NetworkManager merged them, and its first line lists the files they came from. `lo` is managed now, and `connected (externally)`: its addresses were there already, so NetworkManager made a connection `lo` that records them, and changes nothing. The tunnels are the kernel's spare devices, which NetworkManager does not take.

## Devices and connections

A **connection** is a profile: settings that can be applied to a device, an address or DHCP, DNS servers, routes, a Wi-Fi network's name and password. A device can have many, home and office, with one active at a time. Ask for a dummy device `nm0` with a fixed address:

```console runnable
$ nmcli connection add type dummy ifname nm0 con-name office ipv4.method manual ipv4.addresses 10.70.0.1/24 ipv6.method disabled
Error: Failed to add 'office' connection: Insufficient privileges

$ sudo nmcli connection add type dummy ifname nm0 con-name office ipv4.method manual ipv4.addresses 10.70.0.1/24 ipv6.method disabled
Connection 'office' (e267e85d-1056-441e-ac20-b511261d07cc) successfully added.
```

Anyone may read NetworkManager; changing it takes root, or polkit's permission, which a desktop gives the person sitting at it. The lab machine has no polkit, so `sudo`. The words after `add` are settings, each `SETTING.PROPERTY VALUE`, with short names for the common ones:

| Words | Means |
| --- | --- |
| `type dummy` | What the profile is for: `ethernet`, `wifi`, `dummy`, `bridge`, `vlan`, `bond` |
| `ifname nm0` | The device, `connection.interface-name`; for a dummy, the one NetworkManager makes |
| `con-name office` | The profile's name, `connection.id` |
| `ipv4.method` | `manual` for fixed addresses, `auto` for DHCP, `disabled`, `link-local`, or `shared` to share this machine's connection |
| `ipv4.addresses` | Addresses with their prefix lengths, separated by commas |
| `ipv6.method disabled` | No IPv6 at all here |

```console runnable
$ nmcli connection
NAME    UUID                                  TYPE      DEVICE
office  e267e85d-1056-441e-ac20-b511261d07cc  dummy     nm0
lo      6045df93-e7a5-485a-b55a-bd3cd0906937  loopback  lo

$ nmcli device | head -n 3
DEVICE    TYPE      STATE                   CONNECTION
nm0       dummy     connected               office
lo        loopback  connected (externally)  lo

$ ip -br addr show nm0
nm0              UNKNOWN        10.70.0.1/24
```

A profile is active at once if it can be: `connection.autoconnect` is `yes` unless it is set otherwise, so NetworkManager made `nm0` and gave it the address. Each profile has a **UUID**, a number for it that stays when its name changes.

## Where Ubuntu keeps a profile

NetworkManager keeps profiles in **keyfiles**, `/etc/NetworkManager/system-connections/NAME.nmconnection`. On Ubuntu that folder is empty:

```console runnable
$ ls /etc/NetworkManager/system-connections

$ ls /etc/netplan
90-NM-e267e85d-1056-441e-ac20-b511261d07cc.yaml

$ sudo cat /etc/netplan/90-NM-*.yaml
network:
  version: 2
  dummy-devices:
    nm0:
      renderer: NetworkManager
      addresses:
      - "10.70.0.1/24"
      networkmanager:
        uuid: "e267e85d-1056-441e-ac20-b511261d07cc"
        name: "office"
        passthrough:
          dummy._: ""
          ipv6.addr-gen-mode: "default"
          ipv6.method: "disabled"
          ipv6.ip6-privacy: "-1"
          proxy._: ""

$ ls /run/NetworkManager/system-connections /run/NetworkManager/conf.d
/run/NetworkManager/conf.d:
10-globally-managed-devices.conf

/run/NetworkManager/system-connections:
lo.nmconnection  netplan-nm0.nmconnection
```

Ubuntu builds NetworkManager to store profiles as netplan YAML: a profile added or changed becomes `/etc/netplan/90-NM-UUID.yaml`, and netplan generates the keyfile NetworkManager reads, `netplan-nm0.nmconnection` in `/run`, as it does at boot. `passthrough` holds the settings netplan has no words for. The file names a NetworkManager renderer, so netplan also wrote the empty `10-globally-managed-devices.conf` that hides Ubuntu's list of unmanaged devices; `50-lab.conf` still keeps `host0` and `ve0` out. Elsewhere, on Fedora, Debian or Arch, the profile is `/etc/NetworkManager/system-connections/office.nmconnection`.

## Change, then apply

**`nmcli connection modify`** changes a profile, and not the device:

```console runnable
$ sudo nmcli connection modify office ipv4.addresses "10.70.0.1/24, 10.70.1.1/24" ipv4.dns 10.70.0.53 +ipv4.routes "192.0.2.0/24 10.70.0.254"

$ ip -br addr show nm0
nm0              UNKNOWN        10.70.0.1/24

$ sudo nmcli connection up office
Connection successfully activated (D-Bus active path: /org/freedesktop/NetworkManager/ActiveConnection/3)

$ ip -br addr show nm0
nm0              UNKNOWN        10.70.0.1/24 10.70.1.1/24

$ ip route show dev nm0
10.70.0.0/24 proto kernel scope link src 10.70.0.1 metric 550
10.70.1.0/24 proto kernel scope link src 10.70.1.1 metric 550
192.0.2.0/24 via 10.70.0.254 proto static metric 550

$ cat /etc/resolv.conf
# Generated by NetworkManager
nameserver 10.70.0.53
```

A property given plainly replaces its value; with `+` in front, as for the route, it adds to a list, and with `-`, it takes away. A route is the network and the router, separated by a space. Nothing changed on `nm0` until **`nmcli connection up`** activated the profile again. NetworkManager gives every route a metric by the kind of device, 100 for a wired card, 600 for Wi-Fi, 550 for a dummy, so that a cable is used before Wi-Fi when both are connected. It also wrote `/etc/resolv.conf`, the file programs read to find a DNS server: here it is a plain file and nothing else owns it. On a desktop, the file belongs to systemd-resolved, and NetworkManager hands the servers to it instead; *Hostnames and local names* reads the file.

The profile is netplan's as well:

```console runnable
$ sudo netplan get dummy-devices.nm0 | head -n 10
renderer: NetworkManager
addresses:
- "10.70.0.1/24"
- "10.70.1.1/24"
nameservers:
  addresses:
  - 10.70.0.53
routes:
- to: "192.0.2.0/24"
  via: "10.70.0.254"
```

## Reading it in scripts

`nmcli connection show NAME` prints every property of a profile, more than a hundred lines. **`-f`** chooses fields, **`-g`** prints only their values, and **`-t`** prints tables with `:` between columns, for scripts:

```console runnable
$ nmcli -f ipv4.addresses,ipv4.dns,ipv4.routes connection show office
ipv4.addresses:                         10.70.0.1/24, 10.70.1.1/24
ipv4.dns:                               10.70.0.53
ipv4.routes:                            { ip = 192.0.2.0/24, nh = 10.70.0.254 }

$ nmcli -g ipv4.addresses connection show office
10.70.0.1/24, 10.70.1.1/24

$ nmcli -t -f NAME,DEVICE connection show --active
office:nm0
lo:lo

$ nmcli -f IP4 device show nm0
IP4.ADDRESS[1]:                         10.70.1.1/24
IP4.ADDRESS[2]:                         10.70.0.1/24
IP4.GATEWAY:                            --
IP4.ROUTE[1]:                           dst = 192.0.2.0/24, nh = 10.70.0.254, mt = 550
IP4.ROUTE[2]:                           dst = 10.70.0.0/24, nh = 0.0.0.0, mt = 550
IP4.ROUTE[3]:                           dst = 10.70.1.0/24, nh = 0.0.0.0, mt = 550
IP4.DNS[1]:                             10.70.0.53
```

`connection show` is the profile, what should be; `device show` is what the device has now, in capitals. `--active` lists only active profiles.

## reapply, down and delete

NetworkManager does not watch what `ip` does to a device it manages, any more than networkd does. **`nmcli device reapply`** sets the device back to its profile without taking it down:

```console runnable
$ sudo ip addr add 10.70.9.9/24 dev nm0

$ ip -br addr show nm0
nm0              UNKNOWN        10.70.0.1/24 10.70.1.1/24 10.70.9.9/24

$ sudo nmcli device reapply nm0
Connection successfully reapplied to device 'nm0'.

$ ip -br addr show nm0
nm0              UNKNOWN        10.70.0.1/24 10.70.1.1/24
```

The address the profile does not have is gone. **`nmcli connection down`** deactivates a profile:

```console runnable
$ sudo nmcli connection down office
Connection 'office' successfully deactivated (D-Bus active path: /org/freedesktop/NetworkManager/ActiveConnection/3)

$ ip -br addr show nm0
Device "nm0" does not exist.

$ nmcli connection
NAME    UUID                                  TYPE      DEVICE
lo      6045df93-e7a5-485a-b55a-bd3cd0906937  loopback  lo
office  e267e85d-1056-441e-ac20-b511261d07cc  dummy     --

$ sudo nmcli connection up office
Connection successfully activated (D-Bus active path: /org/freedesktop/NetworkManager/ActiveConnection/4)
```

NetworkManager made the dummy, so taking the profile down deletes it; on a real card it takes the addresses off and leaves the card. The profile stays, with no device, until `up`, or until **`nmcli connection delete`**, which removes it and its file.

## A keyfile by hand

A keyfile is an INI file, with a section for each setting:

```sh runnable
cat > hand.nmconnection <<'EOF'
[connection]
id=hand
type=dummy
interface-name=nm2

[ipv4]
method=manual
address1=10.72.0.1/24

[ipv6]
method=disabled
EOF
sudo install -m 644 hand.nmconnection /etc/NetworkManager/system-connections/
```

| Key | Means |
| --- | --- |
| `[connection]` `id=`, `type=`, `interface-name=` | The profile's name, its kind and its device; `uuid=` too, or NetworkManager makes one from the file's name |
| `[ipv4]` `method=` | `manual`, `auto`, `disabled` |
| `address1=`, `address2=` | Fixed addresses, numbered, each with its prefix length, and a router after a comma: `address1=10.72.0.1/24,10.72.0.254` |
| `dns=` | DNS servers, separated by `;` |

**`nmcli connection load`** reads one file, and `nmcli connection reload` every file:

```console runnable
$ sudo nmcli connection load /etc/NetworkManager/system-connections/hand.nmconnection
Could not load file '/etc/NetworkManager/system-connections/hand.nmconnection'

$ echo $?
0

$ sudo journalctl -u NetworkManager --no-pager | grep -o 'hand.nmconnection.*insecure'
hand.nmconnection": File permissions (100644) are insecure

$ sudo chmod 600 /etc/NetworkManager/system-connections/hand.nmconnection

$ sudo nmcli connection load /etc/NetworkManager/system-connections/hand.nmconnection

$ nmcli -t -f NAME,DEVICE connection
office:nm0
hand:nm2
lo:lo

$ ip -br addr show nm2
nm2              UNKNOWN        10.72.0.1/24
```

A keyfile can hold a Wi-Fi password or a VPN's key, so NetworkManager refuses one that others can read, says so only in its journal, and `nmcli` exits 0. With mode 600 it loaded, and `autoconnect` brought it up. Change it with `nmcli`, and Ubuntu's NetworkManager moves it to netplan:

```console runnable
$ sudo nmcli connection modify hand ipv4.addresses 10.72.0.9/24

$ ls /etc/NetworkManager/system-connections

$ ls /etc/netplan
90-NM-82f2bae8-ef62-3c63-8ab4-094f28c22fdb.yaml  90-NM-e267e85d-1056-441e-ac20-b511261d07cc.yaml

$ sudo nmcli connection up hand
Connection successfully activated (D-Bus active path: /org/freedesktop/NetworkManager/ActiveConnection/6)

$ ip -br addr show nm2
nm2              UNKNOWN        10.72.0.9/24
```

The keyfile is gone, and its profile is a `90-NM-` file with the same UUID.

## A lease from networkd's server

NetworkManager's DHCP client takes a lease wherever a laptop is plugged in. Have networkd make a veth pair and run a DHCP server on `ve0`, as in *systemd-networkd*, with no file for `ve1`; NetworkManager will leave `ve0`, as `50-lab.conf` says, and take `ve1`:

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
sudo install -m 644 20-ve.netdev 20-ve0.network /etc/systemd/network/
sudo networkctl reload
```

```console runnable
$ nmcli device | grep -E 'DEVICE|ve'
DEVICE    TYPE      STATE                   CONNECTION
ve1       ethernet  disconnected            --
ve0       ethernet  unmanaged               --

$ sudo nmcli connection add type ethernet ifname ve1 con-name lease ipv6.method disabled autoconnect no
Connection 'lease' (74e8feac-8e85-451a-bdf9-2882901f0c87) successfully added.

$ sudo nmcli --wait 30 connection up lease
Connection successfully activated (D-Bus active path: /org/freedesktop/NetworkManager/ActiveConnection/7)
```

`ve1` is `disconnected`: managed, with no profile, and `no-auto-default` kept NetworkManager from making one. An `ethernet` profile asks for DHCP unless told otherwise, `ipv4.method auto`. With `autoconnect no` it waited for **`up`**, which, with **`--wait 30`**, returns once the lease came, or fails after 30 seconds. What it got:

```console runnable
$ nmcli -f IP4 device show ve1
IP4.ADDRESS[1]:                         10.80.0.110/24
IP4.GATEWAY:                            10.80.0.1
IP4.ROUTE[1]:                           dst = 10.80.0.0/24, nh = 0.0.0.0, mt = 100
IP4.ROUTE[2]:                           dst = 0.0.0.0/0, nh = 10.80.0.1, mt = 100
IP4.DNS[1]:                             10.80.0.53

$ nmcli -f DHCP4 device show ve1 | grep -E 'ip_address|lease_time|server_identifier'
DHCP4.OPTION[2]:                        dhcp_lease_time = 3600
DHCP4.OPTION[3]:                        dhcp_server_identifier = 10.80.0.1
DHCP4.OPTION[6]:                        ip_address = 10.80.0.110

$ ip route
default via 10.200.1.1 dev host0 proto static
default via 10.80.0.1 dev ve1 proto dhcp src 10.80.0.110 metric 100
10.70.0.0/24 dev nm0 proto kernel scope link src 10.70.0.1 metric 550
10.70.1.0/24 dev nm0 proto kernel scope link src 10.70.1.1 metric 550
10.72.0.0/24 dev nm2 proto kernel scope link src 10.72.0.9 metric 551
10.80.0.0/24 dev ve0 proto kernel scope link src 10.80.0.1
10.80.0.0/24 dev ve1 proto kernel scope link src 10.80.0.110 metric 100
10.200.1.0/24 dev host0 proto kernel scope link src 10.200.1.2
192.0.2.0/24 via 10.70.0.254 dev nm0 proto static metric 550

$ cat /etc/resolv.conf
# Generated by NetworkManager
nameserver 10.80.0.53
nameserver 10.70.0.53
```

The lease came from networkd's server, an hour long, with a router and a DNS server, which NetworkManager added to `/etc/resolv.conf`. Its default route has metric 100, and `host0`'s fixed one has none, which is 0, so the lab machine still leaves through `host0`. A second dummy got metric 551: each device of a kind gets the next number.

NetworkManager has other faces for the same profiles: **`nmtui`**, menus in the terminal; `nmcli connection edit`, a prompt that edits one profile; GNOME's settings and `nm-connection-editor` on a desktop; `nmcli device wifi list` and `nmcli device wifi connect` for Wi-Fi; and scripts in `/etc/NetworkManager/dispatcher.d`, which it runs when a connection goes up or down.

```console runnable
$ exit
logout
```

## Cleaning up

```console runnable
$ lab stop
```

The profiles, the files and the devices went with the machine. On a real machine, `nmcli connection delete` each profile you made, and remove `50-lab.conf`.

## Mistakes

- **Installing NetworkManager on Ubuntu Server and expecting it to configure the card.** Ubuntu's package leaves wired devices unmanaged until netplan names the NetworkManager renderer, or a `conf.d` file changes `unmanaged-devices`.
- **Letting NetworkManager and networkd manage one interface.** Each puts back its own settings. Keep the interface out of one of them: `unmanaged-devices` in NetworkManager, no matching `.network` file in networkd.
- **Expecting `modify` to change the device.** It changes the profile: `nmcli connection up`, or `nmcli device reapply`, applies it.
- **Replacing a list when you meant to add to it.** `ipv4.addresses 10.0.0.2/24` leaves only that address; `+ipv4.addresses 10.0.0.2/24` adds it.
- **A keyfile with mode 644.** NetworkManager does not load it, `nmcli connection load` prints "Could not load file" and exits 0, and the reason is only in the journal. `chmod 600`.
- **Looking for Ubuntu's profiles in `system-connections`.** They are `/etc/netplan/90-NM-UUID.yaml`, and the keyfiles in `/run/NetworkManager/system-connections` are generated from them, so editing those is undone.
- **Running `nmcli` changes without root on a server.** `Insufficient privileges`: there is no polkit to ask, so `sudo`.
- **Leaving out `no-auto-default` on a machine with several cards.** NetworkManager makes a DHCP profile, `Wired connection 1`, for each wired card without one, and they wait for a lease that never comes.

## Check yourself

```quiz
id: nm-unmanaged
question: "On a fresh Ubuntu Server, someone installs NetworkManager and starts it. `nmcli device` shows the wired card as `unmanaged`. Why?"
options:
  - text: "Ubuntu's `10-globally-managed-devices.conf` leaves every device but Wi-Fi and modems unmanaged until netplan asks for the NetworkManager renderer"
    correct: true
  - "The card has no cable in it"
  - "NetworkManager cannot manage a card that has an address already"
  - "Only root may see managed devices"
explain: "netplan hides that file with an empty one in `/run/NetworkManager/conf.d` when a netplan file names `renderer: NetworkManager`. A missing cable would be `unavailable`."
```

```quiz
id: nm-profile
question: "A laptop has the profiles `home` and `office` for its wired card `eth0`. What is true?"
options:
  - text: "Both can be stored, and one at a time can be active on `eth0`"
    correct: true
  - "A device can have only one profile"
  - "Both are active, and their addresses are added together"
  - "`eth0` must be renamed to use a second profile"
explain: "A connection is a set of settings, a device is an interface: `nmcli connection up office` switches."
```

```quiz
id: nm-modify
question: "`sudo nmcli connection modify office ipv4.dns 10.0.0.53` succeeds, and `/etc/resolv.conf` still names the old server. What is missing?"
options:
  - text: "Applying the profile, with `nmcli connection up office` or `nmcli device reapply`"
    correct: true
  - "`nmcli connection reload`, so NetworkManager reads the change"
  - "A restart of NetworkManager"
  - "Nothing: NetworkManager rewrites `/etc/resolv.conf` only at boot"
explain: "`modify` writes the profile. The device keeps its settings until the profile is activated again, or reapplied."
```

```quiz
id: nm-where
question: "On Ubuntu, `sudo nmcli connection add ... con-name office` succeeds. Where is the profile stored?"
options:
  - text: "In `/etc/netplan/90-NM-` and its UUID `.yaml`, from which netplan generates a keyfile in `/run/NetworkManager/system-connections`"
    correct: true
  - "In `/etc/NetworkManager/system-connections/office.nmconnection`"
  - "Only in memory, until `nmcli connection save`"
  - "In `/etc/network/interfaces`"
explain: "Ubuntu's NetworkManager stores profiles through netplan. On other distributions the keyfile in `/etc/NetworkManager/system-connections` is the profile."
```

```quiz
id: nm-keyfile
question: "You copy a keyfile with mode 644 into `/etc/NetworkManager/system-connections` and run `sudo nmcli connection reload`. The profile does not appear, and nmcli printed no error. Why?"
options:
  - text: "NetworkManager refuses keyfiles others can read, as they can hold passwords, and says so only in its journal"
    correct: true
  - "`reload` reads only files that nmcli made"
  - "Keyfiles must be named after their UUID"
  - "The file needs `chmod +x`"
explain: "`chmod 600` and load it again. `journalctl -u NetworkManager` shows `File permissions (100644) are insecure`."
```

```quiz
id: nm-reapply
question: "Someone added an address to a NetworkManager device with `ip addr add`. What does `sudo nmcli device reapply DEVICE` do?"
options:
  - text: "Sets the device back to its active profile without taking it down, so the extra address is removed"
    correct: true
  - "Adds the address to the profile"
  - "Takes the device down and up again, losing its connection"
  - "Nothing, as NetworkManager keeps addresses it did not set"
explain: "To keep the address, add it to the profile with `nmcli connection modify` and `+ipv4.addresses`."
```

```command
id: nm-up-cmd
question: "Apply the changes made to the NetworkManager profile `office`."
accept:
  - "sudo nmcli connection up office"
  - "nmcli connection up office"
  - "sudo nmcli con up office"
  - "sudo nmcli c up office"
pattern: '^(sudo )?nmcli (connection|con|c) up (id )?office$'
explain: "`up` activates the profile again, with its new settings. `nmcli device reapply` does it without taking the device down."
```

```command
id: nm-get-cmd
question: "Print only the addresses of the profile `office`, for a script."
accept:
  - "nmcli -g ipv4.addresses connection show office"
  - "nmcli -g ipv4.addresses con show office"
  - "nmcli --get-values ipv4.addresses connection show office"
pattern: '^nmcli (-g|--get-values) ipv4\.addresses (connection|con|c) show (id )?office$'
explain: "`-g` chooses the fields and prints their values alone."
```

## Practice

```task
id: nm-static
title: A profile with nmcli
goal: |
  In the lab machine, NetworkManager is running and manages every device but `host0`. With `nmcli`, make an active profile named `lab` for a dummy device `nm5`, with the address `10.74.0.1/24` and the DNS server `10.74.0.53`.
setup: |
  lab stop
  lab run 'printf "%s\n" "[main]" "no-auto-default=*" "" "[keyfile]" "unmanaged-devices=interface-name:host0" > /etc/NetworkManager/conf.d/50-lab.conf; systemctl start NetworkManager'
hints:
  - '`nmcli connection add type dummy ifname nm5 con-name lab` and then the settings, each a property and its value.'
  - '`ipv4.method manual`, `ipv4.addresses` and `ipv4.dns`.'
  - '`nmcli connection` shows whether it is active, and on which device.'
checks:
  - name: the profile lab is for a dummy nm5, with that address and DNS server
    run: lab run 'nmcli -g connection.type,connection.interface-name,ipv4.method,ipv4.addresses,ipv4.dns connection show lab 2>&1'
    expect: |
      dummy
      nm5
      manual
      10.74.0.1/24
      10.74.0.53
  - name: nm5 is connected with the profile lab, and has 10.74.0.1/24
    run: lab run 'i=0; until [ "$(nmcli -g GENERAL.STATE device show nm5 2>/dev/null)" = "100 (connected)" ] || [ $i -ge 20 ]; do sleep 0.5; i=$((i+1)); done; nmcli -g GENERAL.STATE,GENERAL.CONNECTION device show nm5 2>&1; ip -br -4 addr show nm5 | tr -s " "'
    match: '100 \(connected\)\nlab\nnm5 \S+ 10\.74\.0\.1/24'
solution: |
  lab run 'nmcli connection add type dummy ifname nm5 con-name lab ipv4.method manual ipv4.addresses 10.74.0.1/24 ipv4.dns 10.74.0.53'
  lab run 'nmcli connection'
```

```task
id: nm-fix
title: A keyfile that is not loaded
goal: |
  In the lab machine, someone copied a keyfile, `/etc/NetworkManager/system-connections/branch.nmconnection`, for a dummy `nm6` with the address `10.75.0.1/24`. NetworkManager does not list the profile `branch`. Find out why, and have NetworkManager load it and bring it up, without changing its settings.
setup: |
  lab stop
  lab run 'printf "%s\n" "[main]" "no-auto-default=*" "" "[keyfile]" "unmanaged-devices=interface-name:host0" > /etc/NetworkManager/conf.d/50-lab.conf; printf "%s\n" "[connection]" "id=branch" "type=dummy" "interface-name=nm6" "" "[ipv4]" "method=manual" "address1=10.75.0.1/24" "" "[ipv6]" "method=disabled" > /etc/NetworkManager/system-connections/branch.nmconnection; chmod 644 /etc/NetworkManager/system-connections/branch.nmconnection; systemctl start NetworkManager'
hints:
  - '`sudo journalctl -u NetworkManager` says why a keyfile was not loaded.'
  - 'NetworkManager loads keyfiles that root alone can read.'
  - '`sudo nmcli connection load FILE` reads one file again.'
checks:
  - name: NetworkManager has the profile branch, for nm6
    run: lab run 'nmcli -g connection.id,connection.interface-name,ipv4.addresses connection show branch 2>&1'
    expect: |
      branch
      nm6
      10.75.0.1/24
  - name: nm6 is connected with the profile branch, and has 10.75.0.1/24
    run: lab run 'i=0; until [ "$(nmcli -g GENERAL.STATE device show nm6 2>/dev/null)" = "100 (connected)" ] || [ $i -ge 20 ]; do sleep 0.5; i=$((i+1)); done; nmcli -g GENERAL.STATE,GENERAL.CONNECTION device show nm6 2>&1; ip -br -4 addr show nm6 | tr -s " "'
    match: '100 \(connected\)\nbranch\nnm6 \S+ 10\.75\.0\.1/24'
solution: |
  lab run 'journalctl -u NetworkManager --no-pager | grep branch'
  lab run 'chmod 600 /etc/NetworkManager/system-connections/branch.nmconnection'
  lab run 'nmcli connection load /etc/NetworkManager/system-connections/branch.nmconnection'
  lab run 'nmcli --wait 20 connection up branch'
```

```task
id: nm-route
title: A route and a DNS server in a profile
goal: |
  In the lab machine, the active NetworkManager profile `uplink` gives the dummy `nm7` the address `10.76.0.1/24`. Add a route to `198.51.100.0/24` through `10.76.0.254`, and the DNS server `10.76.0.53`, to the profile, and apply them to `nm7`.
setup: |
  lab stop
  lab run 'printf "%s\n" "[main]" "no-auto-default=*" "" "[keyfile]" "unmanaged-devices=interface-name:host0" > /etc/NetworkManager/conf.d/50-lab.conf; systemctl start NetworkManager; nmcli connection add type dummy ifname nm7 con-name uplink ipv4.method manual ipv4.addresses 10.76.0.1/24 ipv6.method disabled > /dev/null'
hints:
  - '`nmcli connection modify uplink` with `+ipv4.routes "NETWORK ROUTER"` and `ipv4.dns`.'
  - 'A changed profile is applied with `nmcli connection up`, or `nmcli device reapply`.'
checks:
  - name: the profile has the route and the DNS server
    run: lab run 'nmcli -g ipv4.routes,ipv4.dns connection show uplink 2>&1'
    match: '198\.51\.100\.0/24 10\.76\.0\.254( \d+)?\n10\.76\.0\.53'
  - name: nm7 has the route
    run: lab run 'i=0; until ip route show 198.51.100.0/24 | grep -q nm7 || [ $i -ge 20 ]; do sleep 0.5; i=$((i+1)); done; ip route show 198.51.100.0/24'
    match: '198\.51\.100\.0/24 via 10\.76\.0\.254 dev nm7 proto static( .*)?'
  - name: /etc/resolv.conf names the DNS server
    run: lab run 'grep "^nameserver" /etc/resolv.conf'
    expect: nameserver 10.76.0.53
solution: |
  lab run 'nmcli connection modify uplink +ipv4.routes "198.51.100.0/24 10.76.0.254" ipv4.dns 10.76.0.53'
  lab run 'nmcli connection up uplink'
  lab run 'ip route show dev nm7'
```
