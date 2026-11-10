---
id: wireless
title: "Wireless"
summary: "Wi-Fi with no Wi-Fi card: make three virtual radios with `mac80211_hwsim`, read them with `iw`, put each end in its own namespace, run a WPA2 access point with `hostapd`, join it with `wpa_supplicant` and then with NetworkManager, watch the encrypted frames on the air, switch a radio off with `rfkill`, and read the older `iwconfig` and `iwlist`."
minutes: 55
sandbox: { addons: [linux-vm] }
objectives:
  - Say how a Wi-Fi card is split between a driver, mac80211, cfg80211 and nl80211, and which programs use which
  - Make virtual radios with `mac80211_hwsim`, and read cards, interfaces, channels and the regulatory domain with `iw`
  - Run a WPA2 access point with `hostapd`, and join it with `wpa_supplicant`, reading the link from both ends
  - Join a network with NetworkManager's `nmcli`, as a saved connection, and keep NetworkManager away from an access point's card
  - Switch radios off and on with `rfkill`, and say what a hard block is
  - Read `iwconfig` and `iwlist`, and give the `iw` command that replaces each
sources:
  - title: "Linux kernel: mac80211_hwsim"
    url: https://docs.kernel.org/networking/mac80211_hwsim/mac80211_hwsim.html
  - title: "iw(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/iw.8.html
  - title: "hostapd: the annotated hostapd.conf"
    url: https://w1.fi/cgit/hostap/plain/hostapd/hostapd.conf
  - title: "wpa_supplicant.conf(5)"
    url: https://manpages.ubuntu.com/manpages/resolute/man5/wpa_supplicant.conf.5.html
  - title: "nmcli(1)"
    url: https://manpages.ubuntu.com/manpages/resolute/man1/nmcli.1.html
  - title: "rfkill(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/rfkill.8.html
resources:
  - title: "Linux Wireless: Replacing iwconfig"
    url: https://wireless.docs.kernel.org/en/latest/en/users/documentation/iw/replace-iwconfig.html
    kind: reference
    note: "Every `iwconfig` and `iwlist` command, and the `iw` command that does the same."
  - title: "Linux Wireless: regulatory"
    url: https://wireless.docs.kernel.org/en/latest/en/developers/regulatory.html
    kind: article
    note: "How the kernel decides which channels and powers a card may use, and where the database comes from."
  - title: "NetworkManager.conf(5): the device section"
    url: https://manpages.ubuntu.com/manpages/resolute/man5/NetworkManager.conf.5.html
    kind: reference
    note: "`managed=0` for one device, and why it's safer than `unmanaged-devices=`."
---

## Radios with no hardware

A Wi-Fi card is a radio and a driver, and Linux splits the work above the driver in layers:

- **mac80211**: the 802.11 protocol, written once for every card whose driver hands it frames: joining, power saving, the frame formats. Nearly every card on a PC uses it.
- **cfg80211**: the configuration layer: which cards there are, what each can do, which channels the law allows.
- **nl80211**: cfg80211's netlink interface, the one `iw`, `hostapd`, `wpa_supplicant` and NetworkManager talk to.
- **Wireless Extensions** (WEXT): the older ioctl interface that `iwconfig` and `iwlist` use. The kernel keeps it as a translation into cfg80211, for old programs.

The kernel calls a card a **phy**, and a card can have several interfaces on it, each a network device such as `wlan0`. An interface has a **type**, its role: **managed**, a client of an access point, which 802.11 calls a **station**; **AP**, the access point itself; **monitor**, which hears every frame on its channel. A network is a **BSS**: one access point and its stations, named for people by its **SSID** and for cards by its **BSSID**, the access point's address.

**`mac80211_hwsim`** is a driver for radios that don't exist. Each one is a phy that mac80211 drives like any card, and what one sends, the driver hands to the others in the kernel, as if they shared the air. The Wi-Fi programs can't tell. It's how the kernel's and `hostapd`'s developers test them, and how this lesson gets an access point and its clients on one machine. A driver is part of the kernel, which in a container would be the node's own, so this lesson runs in the virtual machine:

```console runnable
$ vm

$ sudo modprobe mac80211_hwsim radios=3

$ until [ "$(nmcli -g TYPE,STATE device | grep -c '^wifi:disconnected')" = 3 ]; do sleep 1; done

$ ip -br link | grep -E 'wlan|hwsim'
wlan0            DOWN           02:00:00:00:00:00 <NO-CARRIER,BROADCAST,MULTICAST,UP>
wlan1            DOWN           02:00:00:00:01:00 <NO-CARRIER,BROADCAST,MULTICAST,UP>
wlan2            DOWN           02:00:00:00:02:00 <NO-CARRIER,BROADCAST,MULTICAST,UP>
hwsim0           DOWN           12:00:00:00:00:00 <BROADCAST,MULTICAST>
```

The `until` line waits for NetworkManager, which takes a few seconds to take on new cards; it's explained below. `radios=3` asked for three radios, and each came with an interface. The addresses are `hwsim`'s own, the radio's number in the fifth byte. **`hwsim0`** is not a radio: it's a monitor that sees every frame any of the radios sends, which a later section uses.

The three are already `UP`, and nobody here said so. NetworkManager did: it's installed in this machine, and Ubuntu's package has it manage Wi-Fi cards and nothing else, as *NetworkManager* found:

```console runnable
$ nmcli device | grep -E 'DEVICE|wlan'
DEVICE         TYPE      STATE         CONNECTION
wlan0          wifi      disconnected  --
wlan1          wifi      disconnected  --
wlan2          wifi      disconnected  --
p2p-dev-wlan0  wifi-p2p  unmanaged     --
p2p-dev-wlan1  wifi-p2p  unmanaged     --
p2p-dev-wlan2  wifi-p2p  unmanaged     --
```

`disconnected` means managed, and free to join a network. Right after the `modprobe`, the cards are `unmanaged` for a second, then `unavailable` while NetworkManager brings them up, and then `disconnected`, which is what the `until` line waited for. The `p2p-dev-` entries are Wi-Fi Direct, which these radios support, as many cards do. Wi-Fi Direct devices are a type of their own, `wifi-p2p`, and Ubuntu's setting, `unmanaged-devices=*,except:type:wifi,...`, doesn't list that type, so they stay unmanaged. Two programs configuring one card undo each other's work, so the first half of this lesson moves two of the radios where NetworkManager can't see them.

## Reading a radio with iw

**`iw`** is the command for cfg80211. `iw dev` lists interfaces, by card:

```console runnable
$ iw dev | grep -E 'phy|Interface|type'
phy#2
	Interface wlan2
		type managed
phy#1
	Interface wlan1
		type managed
phy#0
		type P2P-device
	Interface wlan0
		type managed

$ iw dev wlan1 info
Interface wlan1
	ifindex 4
	wdev 0x100000001
	addr 02:00:00:00:01:00
	type managed
	wiphy 1
	txpower 20.00 dBm
	multicast TXQ:
		qsz-byt	qsz-pkt	flows	drops	marks	overlmt	hashcol	tx-bytes	tx-packets
		0	0	0	0	0	0	0	0		0
```

Under `phy#0` is an interface with no name, of type `P2P-device`: the Wi-Fi Direct device that `wpa_supplicant`, which NetworkManager runs, adds to a card. It has no network interface of its own, and it's what `nmcli` called `p2p-dev-wlan0`. `wiphy 1` is the card, `phy1`. `txpower` is the transmit power in dBm: 20 dBm is 100 milliwatts, the most most countries allow on 2.4 GHz. The `TXQ` table is the interface's transmit queue.

A card's abilities are under **`iw phy`**, or `iw list`, the same thing; it's long, so take parts of it:

```console runnable
$ iw phy phy1 info | grep -A 10 'Supported interface modes'
	Supported interface modes:
		 * IBSS
		 * managed
		 * AP
		 * AP/VLAN
		 * monitor
		 * mesh point
		 * P2P-client
		 * P2P-GO
		 * P2P-device
		 * outside context of a BSS

$ iw phy phy1 info | grep -E '\* 24[0-9.]+ MHz'
			* 2412.0 MHz [1] (20.0 dBm)
			* 2417.0 MHz [2] (20.0 dBm)
			* 2422.0 MHz [3] (20.0 dBm)
			* 2427.0 MHz [4] (20.0 dBm)
			* 2432.0 MHz [5] (20.0 dBm)
			* 2437.0 MHz [6] (20.0 dBm)
			* 2442.0 MHz [7] (20.0 dBm)
			* 2447.0 MHz [8] (20.0 dBm)
			* 2452.0 MHz [9] (20.0 dBm)
			* 2457.0 MHz [10] (20.0 dBm)
			* 2462.0 MHz [11] (20.0 dBm)
			* 2467.0 MHz [12] (20.0 dBm) (no IR)
			* 2472.0 MHz [13] (20.0 dBm) (no IR)
			* 2484.0 MHz [14] (20.0 dBm) (no IR)
```

The modes are what an interface on this card can be: a station (`managed`), an access point (`AP`), a monitor, a node of an ad-hoc network (`IBSS`) or a mesh, the roles of Wi-Fi Direct, and `outside context of a BSS`, 802.11p, which cars use to talk to each other and to the roadside without joining a network. The second list is the 2.4 GHz band's channels, numbered in brackets, 5 MHz apart, with the most power each may use. Channels 12 to 14 say **`no IR`**: no initiating radiation. The card may listen there and answer, but not speak first: no beacons, so no access point, and no probing for networks.

## The regulatory domain

Which channels a radio may use, and how loudly, is the law of the country it's in, and the kernel keeps it as the **regulatory domain**:

```console runnable
$ iw reg get
global
country 00: DFS-UNSET
	(755 - 928 @ 2), (N/A, 20), (N/A), PASSIVE-SCAN
	(2402 - 2472 @ 40), (N/A, 20), (N/A)
	(2457 - 2482 @ 20), (N/A, 20), (N/A), AUTO-BW, PASSIVE-SCAN
	(2474 - 2494 @ 20), (N/A, 20), (N/A), NO-OFDM, PASSIVE-SCAN
	(5170 - 5250 @ 80), (N/A, 20), (N/A), AUTO-BW, PASSIVE-SCAN
	(5250 - 5330 @ 80), (N/A, 20), (0 ms), DFS, AUTO-BW, PASSIVE-SCAN
	(5490 - 5730 @ 160), (N/A, 20), (0 ms), DFS, PASSIVE-SCAN
	(5735 - 5835 @ 80), (N/A, 20), (N/A), PASSIVE-SCAN
	(57240 - 63720 @ 2160), (N/A, 0), (N/A)
```

Country **`00`** is the **world domain**, what a machine that doesn't know where it is may do anywhere: only what every country allows. Each rule is a frequency range in MHz with the widest channel allowed in it, then the antenna gain and the power in dBm, then the time a radar check takes. The first range, below 1 GHz, is for 802.11ah, a slow Wi-Fi with a long reach that's made for sensors, and the last, near 60 GHz, for 802.11ad, fast across a room and no further. `PASSIVE-SCAN` is the `no IR` above. `DFS` is **dynamic frequency selection**: those 5 GHz channels are shared with weather and military radar, and a radio must listen for radar before using one and leave when it hears it.

The rules for every country come from the **wireless-regdb** package, as `/lib/firmware/regulatory.db`, signed so the kernel can trust it. Set a country:

```console runnable
$ sudo iw reg set DE

$ iw reg get | head -n 4
global
country DE: DFS-ETSI
	(2400 - 2483 @ 40), (N/A, 20), (N/A)
	(5150 - 5250 @ 80), (N/A, 23), (N/A), NO-OUTDOOR, AUTO-BW

$ iw phy phy1 info | grep -E '24[0-9.]+ MHz \[1[234]\]'
			* 2467.0 MHz [12] (20.0 dBm)
			* 2472.0 MHz [13] (20.0 dBm)
			* 2484.0 MHz [14] (disabled)
```

Germany allows channels 1 to 13 and not 14, which is Japan's alone. `DFS-ETSI` names the radar rules, Europe's. The setting is a **hint**: the kernel also listens to the country an access point announces in its beacons, and a card's firmware can insist on its own. Nothing keeps it across a boot; `hostapd`'s `country_code=` sets it each time the access point starts, which is where an access point's country belongs. Put it back to the world domain:

```console runnable
$ sudo iw reg set 00
```

## Two ends in two namespaces

An access point and a station in one machine have a problem beyond NetworkManager: two addresses in one network namespace reach each other through the loopback, and no frame would go over the radio. So each end goes in a namespace of its own. A Wi-Fi interface can't be moved alone:

```console runnable
$ sudo ip netns add ap

$ sudo ip netns add sta

$ sudo ip link set wlan0 netns ap
Error: The interface netns is immutable.
```

Its interfaces belong to the card, so the card moves, with **`iw phy NAME set netns`**, and takes its interfaces with it:

```console runnable
$ sudo iw phy phy0 set netns name ap

$ sudo iw phy phy1 set netns name sta

$ sudo ip netns exec ap iw dev | grep -E 'phy|Interface'
phy#0
	Interface wlan0

$ iw dev | grep -E 'phy|Interface'
phy#2
	Interface wlan2

$ nmcli device | grep -E 'DEVICE|wlan'
DEVICE         TYPE      STATE         CONNECTION
wlan2          wifi      disconnected  --
p2p-dev-wlan2  wifi-p2p  unmanaged     --
```

`iw dev` shows only the cards in the namespace it runs in, and NetworkManager, which runs in the first, has lost `wlan0` and `wlan1`. The radios still hear each other: a namespace divides the network stack, not the simulated air.

## An access point with hostapd

**`hostapd`** turns an interface into an access point: it sends the beacons, answers clients, and runs the WPA handshake that lets them in. Its configuration is one file of `key=value` lines:

```console runnable
$ printf '%s\n' 'interface=wlan0' 'driver=nl80211' 'ctrl_interface=/run/hostapd' 'ssid=lab-net' 'hw_mode=g' 'channel=6' 'wpa=2' 'wpa_key_mgmt=WPA-PSK' 'rsn_pairwise=CCMP' 'wpa_passphrase=correct-horse-42' | sudo tee /etc/hostapd/lab.conf
interface=wlan0
driver=nl80211
ctrl_interface=/run/hostapd
ssid=lab-net
hw_mode=g
channel=6
wpa=2
wpa_key_mgmt=WPA-PSK
rsn_pairwise=CCMP
wpa_passphrase=correct-horse-42

$ sudo chmod 600 /etc/hostapd/lab.conf
```

| Line | Means |
| --- | --- |
| `interface=`, `driver=nl80211` | The interface, and that it's driven through nl80211, as every mac80211 card is |
| `ctrl_interface=` | A folder for the control socket that `hostapd_cli` talks to |
| `ssid=` | The network's name |
| `hw_mode=g`, `channel=6` | The 2.4 GHz band, as 802.11g, on channel 6. `a` is the 5 GHz band; `ieee80211n=1` and `ieee80211ac=1` add the newer standards |
| `wpa=2` | WPA2 only. `1` is the first WPA, broken, and `3` both |
| `wpa_key_mgmt=WPA-PSK` | A **pre-shared key**: everyone knows one passphrase. `WPA-EAP` asks a RADIUS server for each user's password instead; `SAE` is WPA3's |
| `rsn_pairwise=CCMP` | The cipher, AES in CCMP. `TKIP` is the old one, and broken |
| `wpa_passphrase=` | The passphrase, 8 to 63 characters |

Start it in the access point's namespace, in the background with `-B`:

```console runnable
$ sudo ip netns exec ap hostapd -B /etc/hostapd/lab.conf
wlan0: interface state UNINITIALIZED->ENABLED
wlan0: AP-ENABLED

$ sudo ip netns exec ap iw dev wlan0 info | grep -E 'ssid|type|channel'
	ssid lab-net
	type AP
	channel 6 (2437 MHz), width: 20 MHz (no HT), center1: 2437 MHz
```

The interface is an access point now, sending a **beacon** ten times a second, a frame that says the network's name, its channel and its security.

## Finding a network

The station's card, in its namespace, has to be up to scan:

```console runnable
$ sudo ip netns exec sta ip link set wlan1 up

$ sudo ip netns exec sta iw dev wlan1 scan | grep -E '^BSS|freq|capability|signal|SSID|DS Param|RSN|cipher|suites'
BSS 02:00:00:00:00:00(on wlan1)
	freq: 2437.0
	capability: ESS Privacy ShortSlotTime (0x0411)
	signal: -30.00 dBm
	SSID: lab-net
	DS Parameter set: channel 6
	RSN:	 * Version: 1
		 * Group cipher: CCMP
		 * Pairwise ciphers: CCMP
		 * Authentication suites: PSK
		 * SSID List
```

**`iw dev wlan1 scan`** goes over the channels, listening for beacons and sending probes where it may, and prints every network it heard, here one:

- **`BSS`**: the BSSID, the access point's address, `wlan0`'s.
- **`capability`**: `ESS`, an access point's network rather than an ad-hoc one; `Privacy`, encrypted.
- **`signal`**: how strongly it was heard, in dBm. `hwsim` always says -30, which is very strong; -67 is good enough for a call, and below -80 a link barely works.
- **`RSN`**: the **robust security network** element, WPA2's announcement: CCMP, and a pre-shared key (`PSK`).

`iw dev wlan1 scan dump` prints what the last scan found without scanning again, and `iw dev wlan1 scan ssid lab-net` asks for one network by name, which is how a station finds a network whose access point doesn't announce its name.

## Joining with wpa_supplicant

**`wpa_supplicant`** is the client side: it finds the network, joins it, and runs the handshake. It wants the network's key, which **`wpa_passphrase`** computes:

```console runnable
$ wpa_passphrase lab-net correct-horse-42
network={
	ssid="lab-net"
	#psk="correct-horse-42"
	psk=326f813b13a74e27dc6e60d87ae6b2f1669ef18d65edbe0b82d71d17e54a8d30
}
```

The **PSK** is 256 bits made from the passphrase and the SSID by PBKDF2, 4096 rounds of SHA-1: the same passphrase gives a different key on a network with another name. It's what the network really uses, so a file with only the `psk=` line works as well as one with the passphrase, and doesn't show the passphrase; it still lets anyone who reads it in. Write the station's configuration, without the commented passphrase:

```console runnable
$ { echo 'ctrl_interface=/run/wpa_supplicant'; wpa_passphrase lab-net correct-horse-42 | grep -v '#psk'; } | sudo tee /etc/wpa_supplicant/lab.conf
ctrl_interface=/run/wpa_supplicant
network={
	ssid="lab-net"
	psk=326f813b13a74e27dc6e60d87ae6b2f1669ef18d65edbe0b82d71d17e54a8d30
}

$ sudo chmod 600 /etc/wpa_supplicant/lab.conf

$ sudo ip netns exec sta wpa_supplicant -B -i wlan1 -c /etc/wpa_supplicant/lab.conf
Successfully initialized wpa_supplicant
rfkill: Cannot get wiphy information
```

The `rfkill` line is `wpa_supplicant` looking for the card's radio switch, which it can't find from inside the namespace. Joining a network doesn't need it, so it does no harm.

Joining takes a moment. **`wpa_cli`** talks to the running `wpa_supplicant` through the control socket; wait until it says `COMPLETED`, then read the link:

```console runnable
$ sudo ip netns exec sta timeout 30 sh -c 'until wpa_cli -i wlan1 status | grep -q wpa_state=COMPLETED; do sleep 1; done'

$ sudo ip netns exec sta wpa_cli -i wlan1 status | grep -E '^(bssid|ssid|mode|pairwise_cipher|key_mgmt|wpa_state|address)='
bssid=02:00:00:00:00:00
ssid=lab-net
mode=station
pairwise_cipher=CCMP
key_mgmt=WPA2-PSK
wpa_state=COMPLETED
address=02:00:00:00:01:00

$ sudo ip netns exec sta iw dev wlan1 link | grep -E 'Connected|SSID|freq|signal'
Connected to 02:00:00:00:00:00 (on wlan1)
	SSID: lab-net
	freq: 2437.0
	signal: -30 dBm
```

`wpa_state` goes through `SCANNING`, `AUTHENTICATING`, `ASSOCIATING`, `4WAY_HANDSHAKE` and `GROUP_HANDSHAKE` to `COMPLETED`, the steps of joining:

1. **Authentication**, which in WPA2-Personal is a formality, 802.11's "open system".
2. **Association**: the station asks to join, and says what it can do; the access point gives it a number.
3. The **4-way handshake**: four frames in which both prove they know the PSK without sending it, and make keys for this one station, new each time it joins.
4. The **group handshake**: the key for broadcast frames, shared by every station.

The access point sees it from the other end. **`iw dev wlan0 station dump`** lists the stations an access point has, and `hostapd_cli`, `hostapd`'s control program, lists them too:

```console runnable
$ sudo ip netns exec ap iw dev wlan0 station dump | grep -E 'Station|authorized|authenticated|associated:'
Station 02:00:00:00:01:00 (on wlan0)
	authorized:	yes
	authenticated:	yes
	associated:	yes

$ sudo ip netns exec ap hostapd_cli -i wlan0 list_sta
02:00:00:00:01:00
```

`associated` is step 2. **`authorized`** is step 3 done: until then, the access point lets only the handshake's own frames through. A station with the wrong passphrase associates, fails the handshake, is thrown off, and tries again; on the access point it's associated and never authorized.

## Traffic on the air

The link carries Ethernet frames, as *Ethernet and switching* found, so it takes addresses like any interface:

```console runnable
$ sudo ip netns exec ap ip addr add 10.77.0.1/24 dev wlan0

$ sudo ip netns exec sta ip addr add 10.77.0.2/24 dev wlan1

$ sudo ip netns exec sta ping -c 3 10.77.0.1
PING 10.77.0.1 (10.77.0.1) 56(84) bytes of data.
64 bytes from 10.77.0.1: icmp_seq=1 ttl=64 time=10.7 ms
64 bytes from 10.77.0.1: icmp_seq=2 ttl=64 time=2.84 ms
64 bytes from 10.77.0.1: icmp_seq=3 ttl=64 time=4.23 ms

--- 10.77.0.1 ping statistics ---
3 packets transmitted, 3 received, 0% packet loss, time 2006ms
rtt min/avg/max/mdev = 2.842/5.932/10.728/3.437 ms
```

Milliseconds, between two radios in one machine, because the virtual machine's processor is emulated. The first is the slowest, as it also waits for ARP to find the access point's address.

What went over the simulated air is on `hwsim0`, which hears every frame in **radiotap** form, the 802.11 frame with a header of how it was received. Bring it up and read two beacons:

```console runnable
$ sudo ip link set hwsim0 up

$ sudo tcpdump -i hwsim0 -n -c 2 type mgt subtype beacon 2>/dev/null
21:20:47.104516 1794345647104512us tsft 1.0 Mb/s 2437 MHz 11b Beacon (lab-net) [1.0* 2.0* 5.5* 11.0* 6.0 9.0 12.0 18.0 Mbit] ESS CH: 6, PRIVACY
21:20:47.206687 1794345647206685us tsft 1.0 Mb/s 2437 MHz 11b Beacon (lab-net) [1.0* 2.0* 5.5* 11.0* 6.0 9.0 12.0 18.0 Mbit] ESS CH: 6, PRIVACY
```

A tenth of a second apart, at the slowest rate, 1 Mb/s, in the oldest modulation, `11b`, so that every card can hear it, with the name, the rates, the channel and `PRIVACY`. **`tsft`** is the radio's clock, the timing synchronization function in microseconds, which radiotap carries with each frame and `hwsim` takes from the system clock. Now the ping's frames; the parentheses run a ping in the background while `tcpdump` listens:

```console runnable
$ (sudo ip netns exec sta ping -c 4 -i 0.2 10.77.0.1 > /dev/null & sudo tcpdump -i hwsim0 -n -c 4 type data 2>/dev/null)
21:20:48.172109 1794345648172099us tsft 54.0 Mb/s 2437 MHz 11g Data IV:  c Pad 20 KeyID 0
21:20:48.172821 1794345648172820us tsft 54.0 Mb/s 2437 MHz 11g Data IV:  5 Pad 20 KeyID 0
21:20:48.371864 1794345648371859us tsft 54.0 Mb/s 2437 MHz 11g Data IV:  d Pad 20 KeyID 0
21:20:48.372630 1794345648372629us tsft 54.0 Mb/s 2437 MHz 11g Data IV:  6 Pad 20 KeyID 0
```

No ICMP: each frame is **encrypted**, and all `tcpdump` can read is the CCMP header, `IV`, the packet number that keeps every frame's encryption different. Each end counts its own, so the requests and the replies carry two different series. Someone in radio range with the passphrase who saw the station's handshake could decrypt them, which is why WPA2-Personal is for homes, and offices use WPA-EAP, where each user's keys come from their own password. On `wlan0` or `wlan1`, after the radio has decrypted them, the same frames are ordinary pings.

## Joining with NetworkManager

`wlan2`, still in the first namespace, belongs to NetworkManager. **`nmcli radio`** and **`nmcli device wifi`** are its Wi-Fi commands:

```console runnable
$ nmcli radio wifi
enabled

$ nmcli device wifi list ifname wlan2
IN-USE  BSSID              SSID     MODE   CHAN  RATE       SIGNAL  BARS  SECURITY
        02:00:00:00:00:00  lab-net  Infra  6     54 Mbit/s  100     ▂▄▆█  WPA2
```

`MODE Infra` is a network with an access point; `SIGNAL` is in percent, from the dBm. Joining a network with DHCP is one command, `nmcli device wifi connect lab-net password correct-horse-42`, which makes a connection named for the network and activates it. This one has no DHCP server, so make the connection with a fixed address:

```console runnable
$ sudo nmcli connection add type wifi ifname wlan2 con-name lab ssid lab-net wifi-sec.key-mgmt wpa-psk wifi-sec.psk correct-horse-42 ipv4.method manual ipv4.addresses 10.77.0.3/24 ipv6.method disabled
Connection 'lab' (adf0e31c-c4ea-4867-9170-b9c28896b86a) successfully added.

$ sudo nmcli connection up lab
Connection successfully activated (D-Bus active path: /org/freedesktop/NetworkManager/ActiveConnection/1)

$ nmcli -f GENERAL.STATE,GENERAL.CONNECTION,IP4.ADDRESS device show wlan2
GENERAL.STATE:                          100 (connected)
GENERAL.CONNECTION:                     lab
IP4.ADDRESS[1]:                         10.77.0.3/24
```

| Setting | Means |
| --- | --- |
| `type wifi`, `ssid` | A Wi-Fi connection, to this network |
| `wifi-sec.key-mgmt wpa-psk` | WPA with a pre-shared key; `sae` is WPA3, `wpa-eap` the enterprise kind |
| `wifi-sec.psk` | The passphrase, or the 64 hex digits of the key |
| `ipv4.method manual`, `ipv4.addresses` | A fixed address instead of DHCP |

NetworkManager ran its own `wpa_supplicant` for this; it's the program that joins networks for NetworkManager too. The connection is saved, and comes back at every boot, joining whenever the network is in range. On this Ubuntu it's saved through **netplan**, not in a file of NetworkManager's own:

```console runnable
$ nmcli -g NAME,FILENAME connection show | grep '^lab:'
lab:/run/NetworkManager/system-connections/netplan-NM-adf0e31c-c4ea-4867-9170-b9c28896b86a-lab-net.nmconnection

$ sudo ls /etc/NetworkManager/system-connections

$ sudo grep -h -A 4 'access-points:' -r /etc/netplan
      access-points:
        "lab-net":
          auth:
            key-management: "psk"
            password: "correct-horse-42"
```

NetworkManager wrote the connection as YAML, to a file in `/etc/netplan` named `90-NM-` and the connection's UUID, and `/etc/NetworkManager/system-connections`, where it would otherwise keep it, stays empty. At every boot netplan turns that YAML into the `.nmconnection` file in `/run` that NetworkManager reads. The passphrase is in the YAML as typed, which is why the file is readable by root alone. Reach the station in the other namespace from here:

```console runnable
$ ping -c 2 10.77.0.2
PING 10.77.0.2 (10.77.0.2) 56(84) bytes of data.
64 bytes from 10.77.0.2: icmp_seq=1 ttl=64 time=16.3 ms
64 bytes from 10.77.0.2: icmp_seq=2 ttl=64 time=4.05 ms

--- 10.77.0.2 ping statistics ---
2 packets transmitted, 2 received, 0% packet loss, time 1003ms
rtt min/avg/max/mdev = 4.046/10.149/16.253/6.103 ms
```

Two stations never talk directly: `wlan2` sent the frame to the access point, which sent it on to `wlan1`, re-encrypted with `wlan1`'s key. `ap_isolate=1` in `hostapd`'s configuration stops that, as guest networks do, so that each station reaches only what's beyond the access point.

## Switching radios off: rfkill

Every radio has a switch, **rfkill**, in the kernel: the airplane mode of a laptop, and the key with an antenna on it. **`rfkill`** lists and flips them:

```console runnable
$ rfkill
ID TYPE DEVICE      SOFT      HARD
 0             unblocked unblocked
 1             unblocked unblocked
 2 wlan phy2   unblocked unblocked
```

`rfkill` sees every card's switch, whatever namespace the card is in: the switches aren't part of the network stack. It can't name the two whose cards are in other namespaces, so their `TYPE` and `DEVICE` are blank. A **soft** block is software's, and software can lift it. A **hard** block is a physical switch or the firmware's, and only that switch can lift it. Block `wlan2`'s card:

```console runnable
$ sudo rfkill block 2

$ rfkill | grep phy2
 2 wlan phy2     blocked unblocked

$ until nmcli -g GENERAL.STATE device show wlan2 | grep -q '^20'; do sleep 1; done

$ nmcli -g GENERAL.STATE device show wlan2
20 (unavailable)

$ sudo ip link set wlan2 up
RTNETLINK answers: Operation not possible due to RF-kill
```

The radio is off: the interface is down and can't be brought up, and NetworkManager, a second or so later, calls the device **unavailable**. `rfkill block wifi` blocks every Wi-Fi radio and `rfkill block all` every radio, Bluetooth too. `nmcli radio wifi off` is NetworkManager's own switch, for the cards it manages. systemd's `systemd-rfkill` saves the soft blocks when the machine shuts down and puts them back at boot. Unblock it, and bring the connection back:

```console runnable
$ sudo rfkill unblock 2

$ sudo nmcli connection up lab
Connection successfully activated (D-Bus active path: /org/freedesktop/NetworkManager/ActiveConnection/2)
```

## Keeping NetworkManager off an access point

`hostapd` here worked in a namespace NetworkManager can't see. On a real machine, the access point's card is in the first namespace, and NetworkManager, managing every Wi-Fi card, scans with it and tries to join networks while `hostapd` runs an access point on it. Tell it to leave one card alone, with a **device section** in its configuration:

```console runnable
$ printf '%s\n' '[device-ap]' 'match-device=interface-name:wlan0' 'managed=0' | sudo tee /etc/NetworkManager/conf.d/90-ap.conf
[device-ap]
match-device=interface-name:wlan0
managed=0

$ sudo nmcli general reload conf
```

`managed=0` takes one device out, and leaves every other rule as it was. The setting the *NetworkManager* lesson used, `unmanaged-devices=` in `[keyfile]`, would do it too, but replaces the one Ubuntu's package sets, `*,except:type:wifi,...`, and NetworkManager would start managing the wired card networkd configures. The kernel's way, a udev rule setting `ENV{NM_UNMANAGED}="1"` for the interface, works as well.

## The older tools: iwconfig and iwlist

**`iwconfig`** and **`iwlist`**, from the **wireless-tools** package, were Linux's Wi-Fi commands before `iw`. They use Wireless Extensions, which the kernel has frozen: new features are only in nl80211, and Wi-Fi 7 cards refuse the old interface. Ubuntu 26.04 no longer packages them, so they're not in this machine; on a system that still has them, and on the LPI exam, they look like this:

```text
$ iwconfig wlan1
wlan1     IEEE 802.11  ESSID:"lab-net"
          Mode:Managed  Frequency:2.437 GHz  Access Point: 02:00:00:00:00:00
          Bit Rate=54 Mb/s   Tx-Power=20 dBm
          Retry short limit:7   RTS thr:off   Fragment thr:off
          Power Management:off
          Link Quality=70/70  Signal level=-30 dBm
          Rx invalid nwid:0  Rx invalid crypt:0  Rx invalid frag:0
          Tx excessive retries:0  Invalid misc:0   Missed beacon:0

$ iwlist wlan1 scan
wlan1     Scan completed :
          Cell 01 - Address: 02:00:00:00:00:00
                    Channel:6
                    Frequency:2.437 GHz (Channel 6)
                    Quality=70/70  Signal level=-30 dBm
                    Encryption key:on
                    ESSID:"lab-net"
                    Mode:Master
                    IE: IEEE 802.11i/WPA2 Version 1
                        Group Cipher : CCMP
                        Pairwise Ciphers (1) : CCMP
                        Authentication Suites (1) : PSK
```

`iwconfig` with no interface lists every one, and sets things too: `iwconfig wlan1 essid lab-net` joins an open network, and `mode`, `channel`, `txpower` and `power` change the rest. **`iwlist`** reads lists: `scan` (or `scanning`), `frequency` or `channel`, `rate`, `txpower`. `Mode:Master` is its word for an access point. Neither can do WPA: that was always `wpa_supplicant`'s. The translation still exists in this kernel, and its `/proc` file is what `iwconfig` read its numbers from:

```console runnable
$ grep CFG80211_WEXT= /boot/config-$(uname -r)
CONFIG_CFG80211_WEXT=y

$ cat /proc/net/wireless
Inter-| sta-|   Quality        |   Discarded packets               | Missed | WE
 face | tus | link level noise |  nwid  crypt   frag  retry   misc | beacon | 22
 wlan2: 0000   70.  -30.  -256        0      0      0      0      5        0
```

One line per Wi-Fi interface in this namespace: the link quality, 70 out of 70, the signal in dBm, and a noise level the card doesn't report, -256. The counters are frames thrown away: `misc` is received frames dropped for reasons with no column of their own, and `beacon` is beacons missed.

| Old | `iw` |
| --- | --- |
| `iwconfig` | `iw dev`, and `iw dev wlan1 link` for the link |
| `iwconfig wlan1 essid NAME` | `iw dev wlan1 connect NAME` (open networks; WPA needs `wpa_supplicant`) |
| `iwconfig wlan1 mode monitor` | `iw dev wlan1 set type monitor` |
| `iwconfig wlan1 channel 6` | `iw dev wlan1 set channel 6` |
| `iwconfig wlan1 txpower 10` | `iw dev wlan1 set txpower fixed 1000` (in hundredths of a dBm) |
| `iwconfig wlan1 power off` | `iw dev wlan1 set power_save off` |
| `iwlist wlan1 scan` | `iw dev wlan1 scan` |
| `iwlist wlan1 frequency` | `iw phy phy1 info`, or `iw phy phy1 channels` |
| `iwlist wlan1 rate` | `iw dev wlan1 link`, the `bitrate` lines |

## Cleaning up

Stop the two programs in the namespaces by their process lists, since `pkill wpa_supplicant` would also stop NetworkManager's, then remove the namespaces and the radios:

```console runnable
$ sudo ip netns pids ap | sudo xargs kill

$ sudo ip netns pids sta | sudo xargs kill

$ sudo nmcli connection delete lab
Connection 'lab' (adf0e31c-c4ea-4867-9170-b9c28896b86a) successfully deleted.

$ sudo ip netns del ap

$ sudo ip netns del sta

$ sudo modprobe -r mac80211_hwsim

$ iw dev | grep -c Interface
0

$ exit
logout

$ vm stop
```

When a namespace is deleted, its cards go back to the first one, and removing the module removes them. `vm stop` throws the machine's changes away.

## Check yourself

```quiz
id: wl-nl80211
question: "Which interface do `iw`, `hostapd`, `wpa_supplicant` and NetworkManager use to configure a Wi-Fi card?"
options:
  - text: "nl80211, cfg80211's netlink interface"
    correct: true
  - text: "Wireless Extensions ioctls"
  - text: "The card's /sys files"
  - text: "mac80211's character device"
explain: "Wireless Extensions are the older interface `iwconfig` and `iwlist` use, kept as a translation."
```

```quiz
id: wl-move-phy
question: "`ip link set wlan0 netns ap` fails with \"Invalid argument\". How is a Wi-Fi interface moved to another namespace?"
options:
  - text: "By moving its card with `iw phy phy0 set netns name ap`, which takes its interfaces along"
    correct: true
  - text: "By bringing it down first"
  - text: "It can't be; Wi-Fi works only in the first namespace"
  - text: "With `ip link set wlan0 netns ap type wifi`"
explain: "A Wi-Fi interface belongs to its phy, and the phy moves."
```

```quiz
id: wl-no-ir
question: "`iw phy` lists channel 13 as `(no IR)`. What does that mean for an access point on it?"
options:
  - text: "It can't start one: the card may listen there but not transmit first, so it can't send beacons"
    correct: true
  - text: "It works at reduced power"
  - text: "It works without encryption"
  - text: "It works, but stations can't scan for it"
explain: "Setting the right country, with `iw reg set` or `country_code=` in hostapd, can allow it."
```

```quiz
id: wl-psk
question: "Two networks use the same passphrase with different SSIDs. Are their PSKs the same?"
options:
  - text: "No: the PSK is made from the passphrase and the SSID together"
    correct: true
  - text: "Yes: the PSK is a hash of the passphrase"
  - text: "Yes, if they're on the same channel"
  - text: "There is no PSK; the passphrase is sent at each join"
explain: "PBKDF2 over the passphrase, with the SSID as the salt; `wpa_passphrase` prints it."
```

```quiz
id: wl-authorized
question: "`iw dev wlan0 station dump` on an access point shows a station `associated: yes` and `authorized: no`, again and again. What's most likely wrong?"
options:
  - text: "The station has the wrong passphrase, and fails the 4-way handshake"
    correct: true
  - text: "The station is out of range"
  - text: "The access point has no address"
  - text: "The channel is blocked by rfkill"
explain: "Association comes before the handshake; authorized means the handshake succeeded."
```

```quiz
id: wl-monitor
question: "On `hwsim0`, a ping between the station and the access point shows as `Data IV: 5 Pad 20 KeyID 0`, with no ICMP. Why?"
options:
  - text: "The frames on the air are encrypted with CCMP, and the monitor sees them before any card decrypts them"
    correct: true
  - text: "tcpdump can't read radiotap"
  - text: "The ping went through the loopback"
  - text: "hwsim0 sees only management frames"
explain: "On wlan0 or wlan1 the same frames are ordinary pings."
```

```quiz
id: wl-rfkill
question: "`ip link set wlan2 up` says \"Operation not possible due to RF-kill\", and `rfkill` shows the card soft blocked. What turns it back on?"
options:
  - text: "`rfkill unblock` with its ID, or `rfkill unblock wifi`"
    correct: true
  - text: "Only the laptop's physical switch"
  - text: "Reloading the driver"
  - text: "`iw dev wlan2 set power_save off`"
explain: "A soft block is software's to lift; a hard block needs the switch itself."
```

```quiz
id: wl-nm-ap
question: "Ubuntu Server with NetworkManager installed runs `hostapd` on wlan0. How should NetworkManager be kept off wlan0?"
options:
  - text: "A `[device]` section in `/etc/NetworkManager/conf.d` with `match-device=interface-name:wlan0` and `managed=0`"
    correct: true
  - text: "`unmanaged-devices=interface-name:wlan0` in `[keyfile]`, with nothing else lost"
  - text: "Nothing: NetworkManager never manages Wi-Fi on a server"
  - text: "Stop NetworkManager"
explain: "`unmanaged-devices=` replaces Ubuntu's own list, and NetworkManager starts managing the wired card too."
```

```quiz
id: wl-intra-bss
question: "Two stations on one access point ping each other. Which way do the frames go?"
options:
  - text: "From the first station to the access point, which sends them on to the second"
    correct: true
  - text: "Straight from one station to the other"
  - text: "Through the access point's wired network"
  - text: "They can't: stations never reach each other"
explain: "`ap_isolate=1` in hostapd stops the access point passing them on."
```

## The commands

| Command | What it does |
| --- | --- |
| `modprobe mac80211_hwsim radios=N` | Makes N virtual radios, and the monitor `hwsim0` |
| `iw dev`, `iw dev wlan1 info` | Interfaces by card, with type, channel and power |
| `iw phy`, `iw list`, `iw phy phy1 info` | What a card can do: modes, bands, channels |
| `iw reg get`, `iw reg set DE` | The regulatory domain, and a hint to change it |
| `iw phy phy0 set netns name NS` | Moves a card and its interfaces to a namespace |
| `iw dev wlan1 scan`, `scan dump` | Scans, or prints the last scan |
| `iw dev wlan1 link` | The link a station has |
| `iw dev wlan0 station dump` | The stations an access point has |
| `hostapd -B FILE`, `hostapd_cli -i wlan0 list_sta` | Runs an access point, and asks it about its stations |
| `wpa_passphrase SSID PASS` | The PSK, as a `network={}` block |
| `wpa_supplicant -B -i wlan1 -c FILE`, `wpa_cli -i wlan1 status` | Joins a network, and reads its state |
| `nmcli radio wifi`, `nmcli device wifi list` | NetworkManager's switch, and the networks it sees |
| `nmcli device wifi connect SSID password PASS` | Joins a network with DHCP, saving a connection |
| `nmcli connection add type wifi ...` | A connection with any settings, a fixed address too |
| `rfkill`, `rfkill block ID`, `rfkill unblock wifi` | Radio switches |
| `iwconfig`, `iwlist wlan1 scan` | The older tools, through Wireless Extensions |

```mistakes
- **Running hostapd on a card NetworkManager manages.** They fight over it; take the card out with `managed=0`.
- **Using `unmanaged-devices=` on Ubuntu for one card.** It replaces the package's list, and NetworkManager takes the wired card.
- **Moving a Wi-Fi interface with `ip link set netns`.** Move its card with `iw phy`.
- **Choosing a channel the world domain doesn't allow.** Set `country_code=` in `hostapd`'s configuration.
- **Reading `associated` as joined.** Only `authorized` says the handshake succeeded.
- **`pkill wpa_supplicant` on a machine with NetworkManager.** It stops NetworkManager's too.
- **Leaving the passphrase readable.** A `wpa_supplicant` file or a connection file with it lets anyone who reads it in.
```

## Practice

Run these in the virtual machine. Each setup stops it first, so that the first check boots it. Make the change in a `vm` shell with `sudo`, or from the node with `vm run`, which runs a command as root in the machine.

```task
id: wl-ap
title: An access point at every boot
goal: |
  Make the virtual machine an access point that starts at every boot:

  - two `mac80211_hwsim` radios, loaded at boot;
  - `wlan0` an access point run by `hostapd`'s service, with the SSID `office`, WPA2 with the passphrase `blue-fern-7731`, on channel 1;
  - NetworkManager leaves `wlan0` alone, and still manages `wlan1`.

  The check reboots it, then joins the network with `wlan1`.
setup: |
  vm stop
  vm run 'rm -f /etc/modules-load.d/hwsim.conf /etc/modprobe.d/hwsim.conf /etc/hostapd/hostapd.conf /etc/NetworkManager/conf.d/90-ap.conf'
hints:
  - 'A module loads at boot from a file in `/etc/modules-load.d`, and its options come from `/etc/modprobe.d`.'
  - '`hostapd.service` reads `/etc/hostapd/hostapd.conf`; Ubuntu masks it until there is one, so unmask it and enable it.'
  - 'A `[device-ap]` section with `match-device=interface-name:wlan0` and `managed=0`, in `/etc/NetworkManager/conf.d`.'
checks:
  - name: after a reboot, wlan0 is the access point, unmanaged, and wlan1 sees it
    run: |
      vm reboot && vm run 'systemctl is-system-running --wait > /dev/null; iw dev wlan0 info | grep -E "ssid|type" | sed "s/^[[:space:]]*//"; iw dev wlan0 info | grep -o "channel [0-9]*"; nmcli -g GENERAL.STATE device show wlan0; i=0; until nmcli -t -f SSID device wifi list ifname wlan1 | grep -qx office || [ $i -ge 60 ]; do i=$((i+1)); sleep 1; done; nmcli -t -f SSID,SECURITY device wifi list ifname wlan1'
    expect: |
      ssid office
      type AP
      channel 1
      10 (unmanaged)
      office:WPA2
    timeout: 300
  - name: wlan1 joins it with the passphrase
    run: |
      vm run 'nmcli connection delete wl-check > /dev/null 2>&1; nmcli connection add type wifi ifname wlan1 con-name wl-check ssid office wifi-sec.key-mgmt wpa-psk wifi-sec.psk blue-fern-7731 ipv4.method disabled ipv6.method disabled > /dev/null && nmcli -w 60 connection up wl-check > /dev/null && echo joined; nmcli connection delete wl-check > /dev/null'
    expect: joined
    timeout: 300
solution: |
  vm run "echo mac80211_hwsim > /etc/modules-load.d/hwsim.conf && echo 'options mac80211_hwsim radios=2' > /etc/modprobe.d/hwsim.conf"
  vm run "printf '%s\n' 'interface=wlan0' 'driver=nl80211' 'ssid=office' 'hw_mode=g' 'channel=1' 'wpa=2' 'wpa_key_mgmt=WPA-PSK' 'rsn_pairwise=CCMP' 'wpa_passphrase=blue-fern-7731' > /etc/hostapd/hostapd.conf && chmod 600 /etc/hostapd/hostapd.conf"
  vm run "printf '%s\n' '[device-ap]' 'match-device=interface-name:wlan0' 'managed=0' > /etc/NetworkManager/conf.d/90-ap.conf"
  vm run 'systemctl unmask hostapd && systemctl enable hostapd'
```

```task
id: wl-join
title: A saved Wi-Fi connection
goal: |
  The virtual machine runs an access point on `wlan0` at every boot, with the SSID `warehouse` and the WPA2 passphrase `amber-gate-5150`. Make a NetworkManager connection named `warehouse` that joins it with `wlan1`, with the fixed address `10.88.0.2/24` and no DHCP, and that comes up by itself at boot.

  The check reboots it.
setup: |
  vm stop
  vm run "echo mac80211_hwsim > /etc/modules-load.d/hwsim.conf && echo 'options mac80211_hwsim radios=2' > /etc/modprobe.d/hwsim.conf && printf '%s\n' '[device-ap]' 'match-device=interface-name:wlan0' 'managed=0' > /etc/NetworkManager/conf.d/90-ap.conf"
  vm run "printf '%s\n' 'interface=wlan0' 'driver=nl80211' 'ssid=warehouse' 'hw_mode=g' 'channel=11' 'wpa=2' 'wpa_key_mgmt=WPA-PSK' 'rsn_pairwise=CCMP' 'wpa_passphrase=amber-gate-5150' > /etc/hostapd/hostapd.conf && chmod 600 /etc/hostapd/hostapd.conf && systemctl unmask hostapd && systemctl enable hostapd"
  vm run 'nmcli general reload conf && modprobe mac80211_hwsim && systemctl start hostapd'
hints:
  - '`nmcli connection add type wifi ifname wlan1 con-name warehouse ssid warehouse ...`'
  - 'The security is `wifi-sec.key-mgmt wpa-psk` and `wifi-sec.psk`; the address is `ipv4.method manual` and `ipv4.addresses`.'
checks:
  - name: after a reboot, wlan1 is connected through warehouse, with its address
    run: |
      vm reboot && vm run 'i=0; until [ "$(nmcli -g GENERAL.STATE device show wlan1)" = "100 (connected)" ] || [ $i -ge 90 ]; do i=$((i+1)); sleep 1; done; nmcli -g GENERAL.STATE device show wlan1; nmcli -g GENERAL.CONNECTION device show wlan1; nmcli -g IP4.ADDRESS device show wlan1; iw dev wlan1 link | grep -o "SSID: .*"'
    expect: |
      100 (connected)
      warehouse
      10.88.0.2/24
      SSID: warehouse
    timeout: 300
solution: |
  vm run 'nmcli connection add type wifi ifname wlan1 con-name warehouse ssid warehouse wifi-sec.key-mgmt wpa-psk wifi-sec.psk amber-gate-5150 ipv4.method manual ipv4.addresses 10.88.0.2/24'
```

```task
id: wl-country
title: A channel the world domain forbids
goal: |
  The virtual machine is a studio's access point, in Germany, on channel 13, which German law allows. `hostapd`'s service fails at every boot. Find out why from its journal, and fix its configuration in `/etc/hostapd/hostapd.conf` so that it runs on channel 13. Don't change the channel.

  The check reboots it.
setup: |
  vm stop
  vm run "echo mac80211_hwsim > /etc/modules-load.d/hwsim.conf && echo 'options mac80211_hwsim radios=2' > /etc/modprobe.d/hwsim.conf && printf '%s\n' '[device-ap]' 'match-device=interface-name:wlan0' 'managed=0' > /etc/NetworkManager/conf.d/90-ap.conf"
  vm run "printf '%s\n' 'interface=wlan0' 'driver=nl80211' 'ssid=studio' 'hw_mode=g' 'channel=13' 'wpa=2' 'wpa_key_mgmt=WPA-PSK' 'rsn_pairwise=CCMP' 'wpa_passphrase=red-kite-0413' > /etc/hostapd/hostapd.conf && chmod 600 /etc/hostapd/hostapd.conf && systemctl unmask hostapd && systemctl enable hostapd"
  vm run 'nmcli general reload conf && modprobe mac80211_hwsim; systemctl start hostapd || :'
hints:
  - '`journalctl -b -u hostapd` says which channel it refused, and `iw reg get` which country the kernel thinks it is in.'
  - '`country_code=DE` in `hostapd`''s configuration sets the country every time it starts.'
checks:
  - name: after a reboot, wlan0 is an access point on channel 13, under Germany's rules
    run: |
      vm reboot && vm run 'systemctl is-system-running --wait > /dev/null; iw dev wlan0 info | grep -o "type AP\|channel [0-9]*"; iw reg get | grep -m 1 "^country" | cut -d: -f1'
    expect: |
      type AP
      channel 13
      country DE
    timeout: 300
solution: |
  vm run 'journalctl -b -u hostapd | grep -i channel; iw reg get | head -n 2'
  vm run "sed -i '1i country_code=DE' /etc/hostapd/hostapd.conf && systemctl restart hostapd"
```
