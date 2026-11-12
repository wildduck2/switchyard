---
id: ipsec
title: "IPsec"
summary: "The VPN standard of routers, firewalls and clouds, built into the Linux kernel: ESP, which encrypts packets, IKE, which agrees on its keys, and strongSwan's `charon`, configured with `swanctl`. Two LANs joined with a pre-shared key, the kernel's security associations and policies read with `ip xfrm state` and `ip xfrm policy`, the routing table 220 strongSwan adds, a capture with nothing but ESP in it, proposals that both ends must accept, and tunnels that come up when traffic needs them or as soon as they are loaded."
minutes: 50
objectives:
  - Say what ESP, IKE, security associations and security policies are, and where each lives
  - Join two LANs with strongSwan, from a `swanctl` file with a pre-shared key
  - Read the kernel's security associations and policies with `ip xfrm state` and `ip xfrm policy`
  - Find why a tunnel doesn't come up in `charon`'s journal, among them proposals that don't match
  - Bring a tunnel up when traffic needs it or at once, with `start_action`
sources:
  - title: "swanctl.conf(5)"
    url: https://manpages.ubuntu.com/manpages/resolute/man5/swanctl.conf.5.html
  - title: "swanctl(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/swanctl.8.html
  - title: "strongswan.conf(5)"
    url: https://manpages.ubuntu.com/manpages/resolute/man5/strongswan.conf.5.html
  - title: "ip-xfrm(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/ip-xfrm.8.html
  - title: "RFC 7296: Internet Key Exchange Protocol Version 2 (IKEv2)"
    url: https://www.rfc-editor.org/rfc/rfc7296
  - title: "RFC 4303: IP Encapsulating Security Payload (ESP)"
    url: https://www.rfc-editor.org/rfc/rfc4303
resources:
  - title: "strongSwan: swanctl.conf"
    url: https://docs.strongswan.org/docs/latest/swanctl/swanctlConf.html
    kind: reference
    note: "Every setting of a connection, its ends and its children, with its default."
  - title: "strongSwan: IKEv2 cipher suites"
    url: https://docs.strongswan.org/docs/latest/config/IKEv2CipherSuites.html
    kind: reference
    note: "The names that go in `proposals` and `esp_proposals`, and which algorithms they stand for."
  - title: "strongSwan: Route-based VPNs"
    url: https://docs.strongswan.org/docs/latest/features/routeBasedVpn.html
    kind: guide
    note: "XFRM interfaces and VTI: IPsec with an interface to route into, as GRE and WireGuard have, in place of policies."
---

## Packets the kernel encrypts

**IPsec** is the IETF's VPN, and the one every router, firewall and cloud speaks: a tunnel between two offices' firewalls of different makers, or from an office to a cloud's VPN gateway, is IPsec. It is two protocols:

- **ESP**, the Encapsulating Security Payload, IP protocol 50, carries the packets. In **tunnel mode** it encrypts the whole packet and puts it in a new one between the two gateways, as the other tunnels do; in transport mode it encrypts only what follows the IP header, between two hosts.
- **IKE**, the Internet Key Exchange, on UDP port 500, is how the two ends prove who they are and agree on ESP's keys. IKE's own session is the **IKE SA**; the ESP tunnels it sets up are its **CHILD SAs**.

In Linux, ESP is the kernel's, in the part called **xfrm**, and IKE is a program's. The kernel holds two tables. Its **security associations**, `ip xfrm state`, each one direction of a tunnel: the two gateways, the SPI, a number that names the association in every packet, the algorithms and the keys. Its **security policies**, `ip xfrm policy`, say which packets must go through which tunnel, by their addresses, the **traffic selectors**. A packet that matches a policy going out is encrypted by its association; one that arrives must match a policy, or it is dropped. There is no interface to route into: the policy decides.

**strongSwan** is the IKE program on Linux. Its daemon, **`charon`**, runs as `strongswan.service`, and **`swanctl`** loads its configuration, **`/etc/swanctl/swanctl.conf`** and the files in `/etc/swanctl/conf.d`, and asks it about its tunnels. `vpn-lab` gives each machine its LAN, as in *IP tunnels*:

```console runnable node=1
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/vpn-lab
```

```console runnable node=2
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/vpn-lab
```

## A connection

A **connection** in `swanctl.conf` is an IKE SA: the two gateways' addresses, how each end proves who it is, and its **children**, the CHILD SAs, each with the networks it joins. `lab1`'s:

```console runnable node=1
$ printf '%s\n' 'connections {' '  site {' '    local_addrs = 10.200.1.2' '    remote_addrs = 10.200.2.2' '    local {' '      auth = psk' '      id = lab1' '    }' '    remote {' '      auth = psk' '      id = lab2' '    }' '    children {' '      lans {' '        local_ts = 192.168.1.0/24' '        remote_ts = 192.168.2.0/24' '        start_action = trap' '      }' '    }' '  }' '}' 'secrets {' '  ike-site {' '    id-1 = lab1' '    id-2 = lab2' '    secret = "printed in a lesson, so not a secret"' '  }' '}' | sudo tee /etc/swanctl/conf.d/site.conf > /dev/null

$ sudo chmod 600 /etc/swanctl/conf.d/site.conf

$ sudo cat /etc/swanctl/conf.d/site.conf
connections {
  site {
    local_addrs = 10.200.1.2
    remote_addrs = 10.200.2.2
    local {
      auth = psk
      id = lab1
    }
    remote {
      auth = psk
      id = lab2
    }
    children {
      lans {
        local_ts = 192.168.1.0/24
        remote_ts = 192.168.2.0/24
        start_action = trap
      }
    }
  }
}
secrets {
  ike-site {
    id-1 = lab1
    id-2 = lab2
    secret = "printed in a lesson, so not a secret"
  }
}
```

- **`local_addrs`** and **`remote_addrs`**: the two gateways, between which IKE and ESP go.
- **`local`** and **`remote`**: how each end proves who it is. **`auth = psk`** is a **pre-shared key**, a secret both ends know; **`id`** is the name each end gives. Certificates, `auth = pubkey`, are what a network of many ends uses, with a CA as in *OpenVPN*.
- **`children`**: here one, `lans`. **`local_ts`** and **`remote_ts`** are its traffic selectors, the networks it joins: `lab1`'s LAN and `lab2`'s.
- **`start_action = trap`**: install the policies at once, and make the tunnel when the first packet needs it. **`start`** makes it as soon as the connection is loaded; the default, `none`, waits to be asked, by `swanctl --initiate` or by the other end.
- **`secrets`**: the key, for the IKE SA between the ids `lab1` and `lab2`. A real one is long and random, `openssl rand -base64 32`, the same on both ends, and only root reads the file.

`lab2`'s is the mirror image, with the same secret:

```console runnable node=2
$ printf '%s\n' 'connections {' '  site {' '    local_addrs = 10.200.2.2' '    remote_addrs = 10.200.1.2' '    local {' '      auth = psk' '      id = lab2' '    }' '    remote {' '      auth = psk' '      id = lab1' '    }' '    children {' '      lans {' '        local_ts = 192.168.2.0/24' '        remote_ts = 192.168.1.0/24' '        start_action = trap' '      }' '    }' '  }' '}' 'secrets {' '  ike-site {' '    id-1 = lab1' '    id-2 = lab2' '    secret = "printed in a lesson, so not a secret"' '  }' '}' | sudo tee /etc/swanctl/conf.d/site.conf > /dev/null

$ sudo chmod 600 /etc/swanctl/conf.d/site.conf
```

One thing to fix in Ubuntu 26.04's `swanctl` before using it. Asked anything, it starts with lines like these, on its standard error:

```console runnable node=1
$ sudo swanctl --list-conns 2>&1 | head -3
plugin 'test-vectors': failed to load - test_vectors_plugin_create not found and no plugin file available
plugin 'ldap': failed to load - ldap_plugin_create not found and no plugin file available
plugin 'pkcs11': failed to load - pkcs11_plugin_create not found and no plugin file available
```

`swanctl` loads a list of plugins built into it, and several on that list, among them the ones that did AES and SHA themselves, are in packages that aren't installed: Ubuntu's strongSwan does that work with its `openssl` plugin. Each missing one is a line, at every command. Every strongSwan program reads **`/etc/strongswan.conf`**, which reads every file in **`/etc/strongswan.d`**, and a **`load`** setting in a program's own section replaces its built-in list. A file of your own there names the plugins `swanctl` has:

```console runnable node=1
$ printf '%s\n' 'swanctl {' '  load = pem pkcs1 pkcs8 x509 openssl pubkey random nonce' '}' | sudo tee /etc/strongswan.d/swanctl-plugins.conf > /dev/null
```

`pem` and the two `pkcs` read key files, `x509` certificates, `pubkey` bare public keys, `openssl` does the cryptography, and `random` and `nonce` make random numbers. `charon` has its own section, `charon-systemd`, and its own files in `/etc/strongswan.d/charon`, one per plugin, so it loads only what is there. The same on `lab2`:

```console runnable node=2
$ printf '%s\n' 'swanctl {' '  load = pem pkcs1 pkcs8 x509 openssl pubkey random nonce' '}' | sudo tee /etc/strongswan.d/swanctl-plugins.conf > /dev/null
```

`strongswan.service` is installed disabled. Enable it and start it, on both: as it starts it runs **`swanctl --load-all`**, which gives `charon` every connection and secret in the files:

```console runnable node=1
$ sudo systemctl enable --now strongswan
Created symlink '/etc/systemd/system/strongswan-swanctl.service' → '/usr/lib/systemd/system/strongswan.service'.
Created symlink '/etc/systemd/system/multi-user.target.wants/strongswan.service' → '/usr/lib/systemd/system/strongswan.service'.

$ sudo swanctl --list-conns
site: IKEv1/2, no reauthentication, rekeying every 14400s
  local:  10.200.1.2[500]
  remote: 10.200.2.2[500]
  local pre-shared key authentication:
    id: lab1
  remote pre-shared key authentication:
    id: lab2
  lans: TUNNEL, rekeying every 3600s
    local:  192.168.1.0/24
    remote: 192.168.2.0/24
```

```console runnable node=2
$ sudo systemctl enable --now strongswan
Created symlink '/etc/systemd/system/strongswan-swanctl.service' → '/usr/lib/systemd/system/strongswan.service'.
Created symlink '/etc/systemd/system/multi-user.target.wants/strongswan.service' → '/usr/lib/systemd/system/strongswan.service'.
```

The unit has a second name, `strongswan-swanctl`, from the days when Ubuntu had two ways to run strongSwan, and `enable` makes its link too. **`--list-conns`** shows the connection as `charon` has it, the files read and filled in with defaults: `IKEv1/2`, as no `version` was given, so either is accepted and IKEv2 is used to start one; IKE's keys renewed every four hours and the child's every hour; each end's address, with IKE's port, 500, and its id and how it proves it; and the child in `TUNNEL` mode, with its two networks. After a change to the files, `sudo swanctl --load-all` loads them again, with no restart.

## Policies first

`trap` has installed the policies, and no tunnel yet:

```console runnable node=1
$ sudo ip xfrm policy
src 192.168.1.0/24 dst 192.168.2.0/24
	dir out priority 375424 ptype main
	tmpl src 10.200.1.2 dst 10.200.2.2
		proto esp reqid 1 mode tunnel
src 192.168.2.0/24 dst 192.168.1.0/24
	dir fwd priority 375424 ptype main
	tmpl src 10.200.2.2 dst 10.200.1.2
		proto esp reqid 1 mode tunnel
src 192.168.2.0/24 dst 192.168.1.0/24
	dir in priority 375424 ptype main
	tmpl src 10.200.2.2 dst 10.200.1.2
		proto esp reqid 1 mode tunnel
src ::/0 dst ::/0
	socket in priority 0 ptype main
src ::/0 dst ::/0
	socket out priority 0 ptype main
src ::/0 dst ::/0
	socket in priority 0 ptype main
src ::/0 dst ::/0
	socket out priority 0 ptype main
src 0.0.0.0/0 dst 0.0.0.0/0
	socket in priority 0 ptype main
src 0.0.0.0/0 dst 0.0.0.0/0
	socket out priority 0 ptype main
src 0.0.0.0/0 dst 0.0.0.0/0
	socket in priority 0 ptype main
src 0.0.0.0/0 dst 0.0.0.0/0
	socket out priority 0 ptype main

$ sudo ip xfrm state
```

Three policies for the one child. **`dir out`**: packets from `192.168.1.0/24` to `192.168.2.0/24` leaving this machine must go through ESP, in tunnel mode, between `10.200.1.2` and `10.200.2.2`, by the `tmpl`, the template. **`dir in`** and **`dir fwd`**: packets the other way must have come through it, for this machine and for those it forwards to. `reqid` ties the policies to their associations. The eight **`socket`** policies after them are `charon`'s own, on its sockets for ports 500 and 4500, IPv4 and IPv6, each way: they let IKE's own packets past every other policy, so that no tunnel ever swallows the messages that make tunnels. `ip xfrm state` is empty: there are no associations, so no keys yet.

`pc1` asks `pc2`'s web server:

```console runnable node=1
$ sudo ip netns exec pc1 curl -s http://192.168.2.10/ | head -1
pc2 got GET / HTTP/1.1 from 192.168.1.10

$ sudo swanctl --list-sas
site: #1, ESTABLISHED, IKEv2, fadce9f1126c8d95_i* 2fd01e8f050e88f1_r
  local  'lab1' @ 10.200.1.2[4500]
  remote 'lab2' @ 10.200.2.2[4500]
  AES_CBC-128/HMAC_SHA2_256_128/PRF_HMAC_SHA2_256/ECP_256
  established 1s ago, rekeying in 13689s
  lans: #2, reqid 1, INSTALLED, TUNNEL, ESP:AES_GCM_16-128
    installed 1s ago, rekeying in 3437s, expires in 3959s
    in  c0dd7ab6,    494 bytes,     5 packets,     0s ago
    out ca9056a3,    448 bytes,     7 packets,     0s ago
    local  192.168.1.0/24
    remote 192.168.2.0/24
```

The first packet matched the `out` policy and had no association, so the kernel asked `charon` for one, an **acquire**, and dropped the packet; `curl`'s next try went through the tunnel. **`--list-sas`** shows the IKE SA, `site`, `ESTABLISHED`, with each end's address and id, and its algorithms: AES-128 in CBC mode to encrypt, HMAC-SHA-256 to prove each message unchanged, and the elliptic-curve group of 256 bits for the key exchange. Then the CHILD SA, `lans`, `INSTALLED` in `TUNNEL` mode, with its own algorithm, **`AES_GCM_16-128`**, AES-128 in GCM mode with a 16-byte tag, the first on strongSwan's default list; its SPIs, one for each direction; its bytes and packets; and when its keys will be renewed. IKE is on port **4500**, not 500: both ends support **MOBIKE**, which lets a tunnel move to new addresses, and it moves IKE to 4500 after the first exchange, the port it would use with a NAT between them. The kernel's side:

```console runnable node=1
$ sudo ip xfrm state
src 10.200.1.2 dst 10.200.2.2
	proto esp spi 0xca9056a3 reqid 1 mode tunnel
	replay-window 0 flag af-unspec
	aead rfc4106(gcm(aes)) 0xd1e5cfc239edc3d3ef4dc31c3322762b126024bc 128
	lastused 2026-11-01 12:32:31
	anti-replay context: seq 0x0, oseq 0x7, bitmap 0x00000000
	dir out
src 10.200.2.2 dst 10.200.1.2
	proto esp spi 0xc0dd7ab6 reqid 1 mode tunnel
	replay-window 32 flag af-unspec
	aead rfc4106(gcm(aes)) 0x2b4f4618b003869bd8a082f94925285d88daba8b 128
	lastused 2026-11-01 12:32:31
	anti-replay context: seq 0x5, oseq 0x0, bitmap 0x0000001f
	dir in
```

Two associations, one each way, each with its gateways, `proto esp`, its `spi`, `mode tunnel`, the `reqid` of the policies it serves, and **`aead rfc4106(gcm(aes))`**: AES in GCM mode, which encrypts and proves the packet unchanged in one, with its key in hex, 40 digits for 16 bytes of AES-128 key and 4 of salt, and the tag's length in bits, `128`. The `in` association's **`replay-window 32`** is how far back it remembers sequence numbers, to drop a packet that comes twice. `ip xfrm state` shows the keys to root; anyone with them can read the tunnel's traffic.

## Routing table 220

`lab1`'s main table still has `vpn-lab`'s `unreachable 192.168.0.0/16`, and a policy is looked up only after a route is found. strongSwan adds its own:

```console runnable node=1
$ ip rule
0:	from all lookup local
220:	from all lookup 220
32766:	from all lookup main
32767:	from all lookup default

$ ip route show table 220
192.168.2.0/24 via 10.200.1.1 dev host0 proto static src 192.168.1.1
```

**Table 220**, tried before `main`, has a route to each remote network by the way to the other gateway, `via 10.200.1.1`, the router between them, and **`src 192.168.1.1`**, so that what `lab1` itself sends to `lab2`'s LAN leaves from its own LAN's address and matches the policy. A packet for `pc2` finds that route, then the policy, and leaves as ESP.

## On the wire

Capture what crosses between the gateways while `pc2` asks `pc1`:

```console runnable node=2
$ (sudo timeout 3 tcpdump -n -i host0 -w esp.pcap esp or udp port 500 or udp port 4500 < /dev/null > /dev/null 2>&1 &); sleep 1; sudo ip netns exec pc2 curl -s http://192.168.1.10/ | head -1; sleep 3
pc1 got GET / HTTP/1.1 from 192.168.2.10

$ tcpdump -n -r esp.pcap
reading from file esp.pcap, link-type EN10MB (Ethernet), snapshot length 262144
12:32:32.918091 IP 10.200.2.2 > 10.200.1.2: ESP(spi=0xc0dd7ab6,seq=0x6), length 96
12:32:32.918176 IP 10.200.1.2 > 10.200.2.2: ESP(spi=0xca9056a3,seq=0x8), length 96
12:32:32.918200 IP 10.200.2.2 > 10.200.1.2: ESP(spi=0xc0dd7ab6,seq=0x7), length 88
12:32:32.918286 IP 10.200.2.2 > 10.200.1.2: ESP(spi=0xc0dd7ab6,seq=0x8), length 164
12:32:32.918313 IP 10.200.1.2 > 10.200.2.2: ESP(spi=0xca9056a3,seq=0x9), length 88
12:32:32.919842 IP 10.200.1.2 > 10.200.2.2: ESP(spi=0xca9056a3,seq=0xa), length 216
12:32:32.919872 IP 10.200.2.2 > 10.200.1.2: ESP(spi=0xc0dd7ab6,seq=0x9), length 88
12:32:32.919917 IP 10.200.1.2 > 10.200.2.2: ESP(spi=0xca9056a3,seq=0xb), length 184
12:32:32.919927 IP 10.200.2.2 > 10.200.1.2: ESP(spi=0xc0dd7ab6,seq=0xa), length 88
12:32:32.920054 IP 10.200.2.2 > 10.200.1.2: ESP(spi=0xc0dd7ab6,seq=0xb), length 88
12:32:32.920157 IP 10.200.1.2 > 10.200.2.2: ESP(spi=0xca9056a3,seq=0xc), length 88
12:32:32.920176 IP 10.200.2.2 > 10.200.1.2: ESP(spi=0xc0dd7ab6,seq=0xc), length 88
```

Only **ESP** packets between the gateways, each with its SPI, the association it belongs to, and a sequence number, which goes on from where `pc1`'s request left it and which the receiver uses to throw away a packet sent twice; each association has its own. Nothing of the LANs' addresses or the web request shows. No IKE: it ran once, at `pc1`'s first packet, and runs again only to renew keys. `lab2`'s journal has that first exchange:

```console runnable node=2
$ sudo journalctl -u strongswan -o cat | grep -E 'established|IKE_SA_INIT|IKE_AUTH'
parsed IKE_SA_INIT request 0 [ SA KE No N(NATD_S_IP) N(NATD_D_IP) N(FRAG_SUP) N(HASH_ALG) N(REDIR_SUP) ]
generating IKE_SA_INIT response 0 [ SA KE No N(NATD_S_IP) N(NATD_D_IP) N(FRAG_SUP) N(HASH_ALG) N(CHDLESS_SUP) N(MULT_AUTH) ]
parsed IKE_AUTH request 1 [ IDi N(INIT_CONTACT) IDr AUTH SA TSi TSr N(MOBIKE_SUP) N(ADD_4_ADDR) N(MULT_AUTH) N(EAP_ONLY) N(MSG_ID_SYN_SUP) ]
IKE_SA site[1] established between 10.200.2.2[lab2]...10.200.1.2[lab1]
CHILD_SA lans{2} established with SPIs ca9056a3_i c0dd7ab6_o and TS 192.168.2.0/24 === 192.168.1.0/24
generating IKE_AUTH response 1 [ IDr AUTH SA TSi TSr N(MOBIKE_SUP) N(ADD_4_ADDR) ]
```

**`IKE_SA_INIT`**, the first pair of messages, agrees on IKE's algorithms and keys; **`IKE_AUTH`**, the second pair, encrypted, proves each end's id with the pre-shared key and sets up the first child. `lab1` started it, so `lab2` answered.

## Proposals

Each end has a list of algorithms it accepts, its **proposals**: `proposals` for the IKE SA and **`esp_proposals`** for each child. The initiator offers its own, and the responder picks the first it also accepts. `default` is strongSwan's own list, current and strong, which is why these two agreed without being told. A tunnel to another maker's firewall usually needs them named, as the other side's administrator gives them:

```text
esp_proposals = aes256gcm16-ecp384
```

`aes256gcm16` is AES-256 in GCM mode with a 16-byte tag, and `ecp384` the elliptic-curve group for new keys at each renewal, **perfect forward secrecy**. No algorithm in common, and the responder answers **`NO_PROPOSAL_CHOSEN`**: the IKE SA can come up and its child not, and the initiator's journal says `received NO_PROPOSAL_CHOSEN notify, no CHILD_SA built`.

Two more things change a real tunnel. A gateway behind a NAT can't carry ESP, which has no ports to translate: IKE notices the NAT, and both ends put ESP inside UDP on port 4500, **NAT traversal**, by themselves. And strongSwan can make an interface to route into, an **XFRM interface**, with `if_id_in` and `if_id_out` on the child, for a **route-based** tunnel as GRE and WireGuard have, where the policies match everything and routes decide. This lab machine's kernel has no XFRM interfaces, so policies it is.

```mistakes
- **The two ends' traffic selectors not mirror images.** `lab1`'s `local_ts` is `lab2`'s `remote_ts`; anything else, and the responder answers `TS_UNACCEPTABLE`.
- **Ids that don't match.** Each end looks up the key by the two ids; an id the other end doesn't expect fails with `AUTHENTICATION_FAILED`, even with the right key.
- **A firewall that lets UDP 500 through and not the rest.** IKE comes up, and the tunnel carries nothing: ESP is IP protocol 50, and IKE moves to UDP 4500.
- **Masquerading the LAN out of the gateway's outside interface.** The source is rewritten before IPsec looks, so the packets no longer match the policy and leave in the clear; the NAT rule must skip what goes to the other LAN.
- **Changing the files and not loading them.** `charon` keeps what it was given; `swanctl --load-all` gives it the new files.
- **`start_action` left at `none` on both ends.** Neither starts the tunnel, and it never comes up.
- **A short pre-shared key.** IKE's messages can be captured and the key guessed from them offline; it must be long and random, in a file only root reads.
- **Looking for an interface.** A policy-based tunnel has none: `ip link` shows nothing new, and `ip xfrm state` and `swanctl --list-sas` are where it is.
```

```quiz
id: is-protocols
question: "Which protocols does an IPsec site-to-site tunnel use between the two gateways?"
options:
  - text: "IKE on UDP 500, later 4500, to agree on keys, and ESP, IP protocol 50, for the packets"
    correct: true
  - "ESP on TCP 443, for both"
  - "IKE for the packets and ESP for the keys"
  - "GRE, encrypted by IKE"
explain: "IKE is a program's conversation, `charon`'s; ESP is the kernel's, with the keys IKE agreed on. A firewall between the gateways must pass both."
```

```quiz
id: is-state-policy
question: "What is the difference between `ip xfrm policy` and `ip xfrm state`?"
options:
  - text: "Policies say which packets must go through IPsec and between which gateways; states are the associations, with the SPIs, algorithms and keys"
    correct: true
  - "Policies are for IKE and states for ESP"
  - "Policies are the configuration, and states the same after loading"
  - "States are the routes into the tunnel"
explain: "A policy matches by addresses and points at an association by its `reqid`. With `trap`, policies exist before any association does."
```

```quiz
id: is-trap
question: "A child has `start_action = trap`. What happens when its connection is loaded?"
options:
  - text: "Its policies go into the kernel, and IKE starts when the first packet matches one"
    correct: true
  - "IKE starts at once"
  - "Nothing until `swanctl --initiate`"
  - "The first packet is sent in the clear, and the rest encrypted"
explain: "The kernel finds a policy and no association, asks `charon` for one, and drops that packet. The tunnel is up for the next."
```

```quiz
id: is-fwd
question: "Why does each child have a `dir fwd` policy as well as `dir in`?"
options:
  - text: "Packets from the tunnel for `pc1` are forwarded, not for `lab1` itself, and are checked against the `fwd` policies"
    correct: true
  - "`fwd` policies send packets on to the other gateway"
  - "They are a copy, in case `in` is deleted"
  - "`fwd` is for IKE's own packets"
explain: "The kernel checks what arrives decrypted against `in` if it is for this machine, and against `fwd` if it routes it on. A gateway for a LAN needs both."
```

```quiz
id: is-table220
question: "Table 220 has `192.168.2.0/24 via 10.200.1.1 dev host0 proto static src 192.168.1.1`. What is the `src` for?"
options:
  - text: "So that `lab1`'s own packets to `lab2`'s LAN leave from `192.168.1.1`, an address in the policy's `local_ts`"
    correct: true
  - "So that replies come back to `pc1`"
  - "It is the address IKE uses"
  - "So that the main table's routes are ignored"
explain: "From `10.200.1.2`, `lab1`'s packets wouldn't match the policy for `192.168.1.0/24`, and would leave in the clear, or not at all."
```

```quiz
id: is-capture
question: "`tcpdump` on the gateways' link captures traffic between `pc1` and `pc2` through the tunnel. What does it show?"
options:
  - text: "ESP packets between the gateways, each with its SPI and sequence number, and nothing of what is inside"
    correct: true
  - "The web requests, with ESP headers before them"
  - "`pc1` and `pc2`'s addresses, with the data encrypted"
  - "Only IKE packets"
explain: "Tunnel mode encrypts the whole inner packet, addresses included. The SPI tells the receiver which association to decrypt with."
```

```quiz
id: is-no-proposal
question: "`lab1`'s journal says `received NO_PROPOSAL_CHOSEN notify, no CHILD_SA built`, after `IKE_SA ... established`. What is wrong?"
options:
  - text: "The two ends have no ESP algorithms in common for the child: `esp_proposals` must share one"
    correct: true
  - "The pre-shared keys differ"
  - "The traffic selectors aren't mirror images"
  - "UDP 4500 is blocked"
explain: "The IKE SA came up, so the key and the ids are right. A wrong selector says `TS_UNACCEPTABLE`, and a wrong key `AUTHENTICATION_FAILED`."
```

```quiz
id: is-nat
question: "One gateway is behind a NAT. What changes?"
options:
  - text: "IKE detects it, and both ends put ESP inside UDP on port 4500, which the NAT can translate"
    correct: true
  - "Nothing: ESP passes through NATs"
  - "The tunnel can't work"
  - "IKE moves to TCP"
explain: "ESP has no ports, so a NAT can't keep track of it. NAT traversal is on by default, and needs UDP 4500 open."
```

```task
id: is-site
title: Join the two sites
goal: |
  This task runs on `lab1` alone, with `vpn-lab far`'s second site in it: `gw2`, the second site's router, at `203.0.113.2`, with `pc2` behind it on `192.168.2.0/24`, and `lab1` at `203.0.113.1`, with `pc1` on `192.168.1.0/24`. `gw2` runs strongSwan with a connection to `lab1`: its id is `gw2`, it expects `lab1`'s to be `lab1`, both prove them with the pre-shared key `site-key-for-the-lab`, and its child joins `192.168.2.0/24` to `192.168.1.0/24`. It waits for `lab1` to start the tunnel. `swanctl` on `lab1` already has its plugin list.

  Write `lab1`'s side in `/etc/swanctl/conf.d/site.conf`, a connection `site` whose child `lans` comes up when traffic needs it, and start strongSwan, now and at every boot, so that `pc1` and `pc2` reach each other through the tunnel.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/vpn-lab far > /dev/null && printf "%s\n" "swanctl {" "  load = pem pkcs1 pkcs8 x509 openssl pubkey random nonce" "}" > /etc/strongswan.d/swanctl-plugins.conf && mkdir -p /run/vpn-ike2 && printf "%s\n" "include /etc/strongswan.conf" "charon-systemd {" "  plugins {" "    vici {" "      socket = unix:///run/vpn-ike2/charon.vici" "    }" "  }" "}" > /run/vpn-ike2/strongswan.conf'
  lab run 'printf "%s\n" "connections {" "  site {" "    local_addrs = 203.0.113.2" "    remote_addrs = 203.0.113.1" "    local {" "      auth = psk" "      id = gw2" "    }" "    remote {" "      auth = psk" "      id = lab1" "    }" "    children {" "      lans {" "        local_ts = 192.168.2.0/24" "        remote_ts = 192.168.1.0/24" "      }" "    }" "  }" "}" "secrets {" "  ike-site {" "    id-1 = lab1" "    id-2 = gw2" "    secret = site-key-for-the-lab" "  }" "}" > /run/vpn-ike2/swanctl.conf'
  lab run 'systemd-run -q --unit=vpn-ike2 -p NetworkNamespacePath=/run/netns/gw2 -E STRONGSWAN_CONF=/run/vpn-ike2/strongswan.conf /usr/sbin/charon-systemd && for i in $(seq 40); do [ -S /run/vpn-ike2/charon.vici ] && break; sleep 0.5; done; swanctl --load-all --noprompt --uri unix:///run/vpn-ike2/charon.vici --file /run/vpn-ike2/swanctl.conf > /dev/null 2>&1'
hints:
  - '`lab2`''s file in the lesson is the pattern: the addresses are now `203.0.113.1` and `203.0.113.2`, the other id `gw2`, and the secret `site-key-for-the-lab`.'
  - '`start_action = trap` in the child makes the tunnel when traffic needs it. `printf ''%s\n'' LINE LINE ... | sudo tee /etc/swanctl/conf.d/site.conf`, then `sudo chmod 600` it.'
  - '`sudo systemctl enable --now strongswan` loads the files as it starts; `sudo journalctl -u strongswan` says what went wrong.'
checks:
  - name: pc1 reaches pc2's web server through the tunnel
    run: |
      lab run 'for i in $(seq 60); do ip netns exec pc1 curl -s -m 2 http://192.168.2.10/ | grep -q got && break; sleep 1; done; ip netns exec pc1 curl -s -m 5 http://192.168.2.10/ | head -1'
    expect: "pc2 got GET / HTTP/1.1 from 192.168.1.10"
    timeout: 120
  - name: lab1's kernel has the tunnel's two ESP associations
    run: |
      lab run 'ip xfrm state | grep -c "proto esp spi 0x[0-9a-f]* reqid [0-9]* mode tunnel"'
    expect: "2"
  - name: strongswan is enabled and running
    run: |
      lab run 'systemctl is-enabled strongswan; systemctl is-active strongswan'
    expect: |
      enabled
      active
solution: |
  lab
  printf '%s\n' 'connections {' '  site {' '    local_addrs = 203.0.113.1' '    remote_addrs = 203.0.113.2' '    local {' '      auth = psk' '      id = lab1' '    }' '    remote {' '      auth = psk' '      id = gw2' '    }' '    children {' '      lans {' '        local_ts = 192.168.1.0/24' '        remote_ts = 192.168.2.0/24' '        start_action = trap' '      }' '    }' '  }' '}' 'secrets {' '  ike-site {' '    id-1 = lab1' '    id-2 = gw2' '    secret = site-key-for-the-lab' '  }' '}' | sudo tee /etc/swanctl/conf.d/site.conf > /dev/null
  sudo chmod 600 /etc/swanctl/conf.d/site.conf
  sudo systemctl enable --now strongswan
```

```task
id: is-proposal
title: Agree on the algorithms
goal: |
  This task runs on `lab1` alone, with `vpn-lab far`'s second site in it: `gw2`, the second site's router, with `pc2` behind it on `192.168.2.0/24`. `lab1` has a connection `site` to `gw2` in `/etc/swanctl/conf.d/site.conf`, with a child `lans` for `pc1`'s LAN and `pc2`'s, and strongSwan is running, but `pc1` can't reach `pc2`: the tunnel doesn't come up.

  Find in `lab1`'s journal what goes wrong. `gw2`'s administrator says its tunnels use AES-256 in GCM mode with a 16-byte tag, and the 384-bit elliptic-curve group for new keys. Make `lab1`'s child offer that, load the change, and bring the child up.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/vpn-lab far > /dev/null && printf "%s\n" "swanctl {" "  load = pem pkcs1 pkcs8 x509 openssl pubkey random nonce" "}" > /etc/strongswan.d/swanctl-plugins.conf && mkdir -p /run/vpn-ike2 && printf "%s\n" "include /etc/strongswan.conf" "charon-systemd {" "  plugins {" "    vici {" "      socket = unix:///run/vpn-ike2/charon.vici" "    }" "  }" "}" > /run/vpn-ike2/strongswan.conf'
  lab run 'printf "%s\n" "connections {" "  site {" "    local_addrs = 203.0.113.2" "    remote_addrs = 203.0.113.1" "    local {" "      auth = psk" "      id = gw2" "    }" "    remote {" "      auth = psk" "      id = lab1" "    }" "    children {" "      lans {" "        local_ts = 192.168.2.0/24" "        remote_ts = 192.168.1.0/24" "        esp_proposals = aes256gcm16-ecp384" "      }" "    }" "  }" "}" "secrets {" "  ike-site {" "    id-1 = lab1" "    id-2 = gw2" "    secret = site-key-for-the-lab" "  }" "}" > /run/vpn-ike2/swanctl.conf'
  lab run 'systemd-run -q --unit=vpn-ike2 -p NetworkNamespacePath=/run/netns/gw2 -E STRONGSWAN_CONF=/run/vpn-ike2/strongswan.conf /usr/sbin/charon-systemd && for i in $(seq 40); do [ -S /run/vpn-ike2/charon.vici ] && break; sleep 0.5; done; swanctl --load-all --noprompt --uri unix:///run/vpn-ike2/charon.vici --file /run/vpn-ike2/swanctl.conf > /dev/null 2>&1'
  lab run 'printf "%s\n" "connections {" "  site {" "    local_addrs = 203.0.113.1" "    remote_addrs = 203.0.113.2" "    local {" "      auth = psk" "      id = lab1" "    }" "    remote {" "      auth = psk" "      id = gw2" "    }" "    children {" "      lans {" "        local_ts = 192.168.1.0/24" "        remote_ts = 192.168.2.0/24" "        esp_proposals = aes128-sha256-modp3072" "        start_action = trap" "      }" "    }" "  }" "}" "secrets {" "  ike-site {" "    id-1 = lab1" "    id-2 = gw2" "    secret = site-key-for-the-lab" "  }" "}" > /etc/swanctl/conf.d/site.conf && chmod 600 /etc/swanctl/conf.d/site.conf && systemctl start strongswan && ip netns exec pc1 curl -s -m 3 http://192.168.2.10/ > /dev/null; true'
hints:
  - '`sudo journalctl -u strongswan -o cat | grep -i proposal` shows what `gw2` answered.'
  - 'In strongSwan''s names, AES-256 in GCM mode with a 16-byte tag is `aes256gcm16`, and the 384-bit elliptic-curve group `ecp384`: `esp_proposals = aes256gcm16-ecp384`. `sudo sed -i` can change the line.'
  - '`sudo swanctl --load-all` gives `charon` the changed file, and `sudo swanctl --initiate --child lans` brings the child up now.'
checks:
  - name: pc1 reaches pc2's web server through the tunnel
    run: |
      lab run 'for i in $(seq 90); do ip netns exec pc1 curl -s -m 2 http://192.168.2.10/ | grep -q got && break; sleep 1; done; ip netns exec pc1 curl -s -m 5 http://192.168.2.10/ | head -1'
    expect: "pc2 got GET / HTTP/1.1 from 192.168.1.10"
    timeout: 150
  - name: the ESP associations use AES-256 in GCM mode with a 16-byte tag
    run: |
      lab run 'n=$(ip xfrm state | grep -c "aead rfc4106(gcm(aes)) 0x[0-9a-f]\{72\} 128"); [ "$n" -ge 2 ] && echo "both ways" || echo "$n"'
    expect: "both ways"
solution: |
  lab
  sudo journalctl -u strongswan -o cat | grep -i proposal
  sudo sed -i 's/esp_proposals = .*/esp_proposals = aes256gcm16-ecp384/' /etc/swanctl/conf.d/site.conf
  sudo swanctl --load-all
  sudo swanctl --initiate --child lans
```

```task
id: is-start
title: Up before the first packet
goal: |
  This task runs on `lab1` alone, with `vpn-lab far`'s second site in it: `gw2`, the second site's router, with `pc2` behind it on `192.168.2.0/24`. `lab1` has a connection `site` to `gw2` in `/etc/swanctl/conf.d/site.conf`, and strongSwan is running, but only until the next boot. Its child `lans` has `start_action = trap`: the tunnel comes up when `pc1`'s or `pc2`'s traffic needs it, and that first packet is lost. `gw2` never starts it.

  Make `lab1` start the tunnel as soon as the connection is loaded, with no traffic needed, load the change, and make strongSwan start at every boot.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/vpn-lab far > /dev/null && printf "%s\n" "swanctl {" "  load = pem pkcs1 pkcs8 x509 openssl pubkey random nonce" "}" > /etc/strongswan.d/swanctl-plugins.conf && mkdir -p /run/vpn-ike2 && printf "%s\n" "include /etc/strongswan.conf" "charon-systemd {" "  plugins {" "    vici {" "      socket = unix:///run/vpn-ike2/charon.vici" "    }" "  }" "}" > /run/vpn-ike2/strongswan.conf'
  lab run 'printf "%s\n" "connections {" "  site {" "    local_addrs = 203.0.113.2" "    remote_addrs = 203.0.113.1" "    local {" "      auth = psk" "      id = gw2" "    }" "    remote {" "      auth = psk" "      id = lab1" "    }" "    children {" "      lans {" "        local_ts = 192.168.2.0/24" "        remote_ts = 192.168.1.0/24" "      }" "    }" "  }" "}" "secrets {" "  ike-site {" "    id-1 = lab1" "    id-2 = gw2" "    secret = site-key-for-the-lab" "  }" "}" > /run/vpn-ike2/swanctl.conf'
  lab run 'systemd-run -q --unit=vpn-ike2 -p NetworkNamespacePath=/run/netns/gw2 -E STRONGSWAN_CONF=/run/vpn-ike2/strongswan.conf /usr/sbin/charon-systemd && for i in $(seq 40); do [ -S /run/vpn-ike2/charon.vici ] && break; sleep 0.5; done; swanctl --load-all --noprompt --uri unix:///run/vpn-ike2/charon.vici --file /run/vpn-ike2/swanctl.conf > /dev/null 2>&1'
  lab run 'printf "%s\n" "connections {" "  site {" "    local_addrs = 203.0.113.1" "    remote_addrs = 203.0.113.2" "    local {" "      auth = psk" "      id = lab1" "    }" "    remote {" "      auth = psk" "      id = gw2" "    }" "    children {" "      lans {" "        local_ts = 192.168.1.0/24" "        remote_ts = 192.168.2.0/24" "        start_action = trap" "      }" "    }" "  }" "}" "secrets {" "  ike-site {" "    id-1 = lab1" "    id-2 = gw2" "    secret = site-key-for-the-lab" "  }" "}" > /etc/swanctl/conf.d/site.conf && chmod 600 /etc/swanctl/conf.d/site.conf && systemctl start strongswan'
hints:
  - '`start_action = start` in the child starts it when the connection is loaded.'
  - '`sudo sed -i ''s/start_action = trap/start_action = start/'' FILE` changes it, and `sudo swanctl --load-all` loads it.'
  - '`sudo systemctl enable strongswan` starts it at every boot; it loads the files as it starts.'
checks:
  - name: lab1 has the tunnel's two ESP associations, with no traffic sent
    run: |
      lab run 'for i in $(seq 30); do [ "$(ip xfrm state | grep -c "proto esp")" -ge 2 ] && break; sleep 1; done; ip xfrm state | grep -c "proto esp spi 0x[0-9a-f]* reqid [0-9]* mode tunnel"'
    expect: "2"
    timeout: 60
  - name: strongswan is enabled and running
    run: |
      lab run 'systemctl is-enabled strongswan; systemctl is-active strongswan'
    expect: |
      enabled
      active
  - name: pc1 reaches pc2's web server through the tunnel
    run: |
      lab run 'ip netns exec pc1 curl -s -m 5 http://192.168.2.10/ | head -1'
    expect: "pc2 got GET / HTTP/1.1 from 192.168.1.10"
solution: |
  lab
  sudo sed -i 's/start_action = trap/start_action = start/' /etc/swanctl/conf.d/site.conf
  sudo swanctl --load-all
  sudo systemctl enable strongswan
```
