---
id: openvpn
title: "OpenVPN"
summary: "The VPN that came before WireGuard, and still runs in many places: a certificate authority made with Easy-RSA, a client that makes its own key and sends only a request, a server in `/etc/openvpn/server` started by `openvpn-server@`, a client in `/etc/openvpn/client` started by `openvpn-client@`, routes pushed to the client, a client's own network routed with `route` and `iroute`, and a certificate revoked with a CRL."
minutes: 55
objectives:
  - Make a certificate authority with Easy-RSA, and sign a client's request without its private key leaving the client
  - Run an OpenVPN server from `/etc/openvpn/server` with `openvpn-server@`, and a client from `/etc/openvpn/client` with `openvpn-client@`
  - Push routes to clients, and route a client's own network with `route` and `iroute`
  - Read a connection in the server's and the client's journals
  - Revoke a client's certificate, and make the server refuse it with `crl-verify`
sources:
  - title: "openvpn(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/openvpn.8.html
  - title: "OpenVPN 2.6 manual: TLS options"
    url: https://github.com/OpenVPN/openvpn/blob/release/2.6/doc/man-sections/tls-options.rst
  - title: "Easy-RSA documentation: EasyRSA-Readme"
    url: https://easy-rsa.readthedocs.io/en/latest/
resources:
  - title: "Ubuntu Server: How to install and use OpenVPN"
    url: https://documentation.ubuntu.com/server/how-to/security/install-openvpn/
    kind: guide
    note: "Ubuntu's own guide: Easy-RSA, the server and client files, and the systemd units, with the bridged variant and the network manager plugins."
  - title: "OpenVPN 2.6 manual: server options"
    url: https://github.com/OpenVPN/openvpn/blob/release/2.6/doc/man-sections/server-options.rst
    kind: reference
    note: "The server's options in OpenVPN's own source: `server`, `push`, `client-config-dir` and `iroute`, for the networks behind a client and behind the server."
  - title: "Easy-RSA on GitHub"
    url: https://github.com/OpenVPN/easy-rsa
    kind: reference
    note: "Easy-RSA's source and its documents, among them the commands for requests made elsewhere: `import-req`, `sign-req` and `revoke`."
---

## An older way

**OpenVPN** was the usual open-source VPN for twenty years before WireGuard, and many companies, routers and VPN services still run it. It differs from WireGuard in almost every choice. It runs as a program, not in the kernel, and moves packets between a `tun` interface and a UDP or TCP socket. The two ends prove who they are with **TLS** and **certificates**, as a web server does, and agree on keys for the packets there. A server serves many clients, gives each an address, and can **push** settings to them: routes, DNS servers, timers. It runs over TCP as well, on port 443 if it must, where a network lets nothing else through. The cost is a bigger program and slower packets.

`vpn-lab` gives each machine its LAN, as in *IP tunnels*. Run it on both:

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

`lab1` is the server, and `lab2` a client with its LAN behind it, so that `pc1` and `pc2` reach each other through the VPN, `172.16.30.0/24`.

## A certificate authority

Every certificate in the VPN is signed by one **certificate authority**, a CA, which the server and the clients trust, and nothing else: a client with a certificate from this CA may connect, and the server proves it is the server with a certificate from it too. *Certificates* made a CA with `openssl` by hand; **Easy-RSA**, the package `easy-rsa`, wraps the same commands for a VPN's needs. **`make-cadir`** makes a directory for it, and **`./easyrsa`** in it does the rest:

```console runnable node=1
$ make-cadir ca

$ cd ca

$ ./easyrsa init-pki

Notice
------
'init-pki' complete; you may now create a CA or requests.

Your newly created PKI dir is:
* /home/learner/ca/pki

IMPORTANT: PKI algorithm is

Using Easy-RSA Auto-configured 'vars' file:
* /home/learner/ca/vars

$ ./easyrsa --batch --req-cn='Lab VPN CA' build-ca nopass
Using Easy-RSA 'vars' configuration:
* /home/learner/ca/vars
...+...+.......+......+.....+.+...........+.......+...+.........+......+.........+...+..+.........+......+++++++++++++++++++++++++++++++++++++++*...+..+...+....+..................+......+.....+++++++++++++++++++++++++++++++++++++++*..+...+.+.....+.......+.....+.......+..+.+.........+...+......+.........+..+....+..+.......+..++++++
.+...+.......+.....+....+...+...+........+....+..+...+.......+...+............+...........+.........+...+.+.....+.+.....+....+..............+.......+.....+.........+.......+++++++++++++++++++++++++++++++++++++++*.+....+...+...+..+.........+...+.+......+......+.........+........+......+..........+++++++++++++++++++++++++++++++++++++++*..+...+.....+............+.+.................+.........+...+...+...+.......+...+............+....................+...+....+.....+.+.........+...+.........+.....+....+..............+.......+.....+....+..+.........+.+..+.......+..............+............+...+.+...+.....+.+......+.....+......+...+.......+........++++++

Notice
------
CA creation complete. Your new CA certificate is at:
* /home/learner/ca/pki/ca.crt

Build-ca completed successfully.

$ ./easyrsa --batch build-server-full server nopass
Using Easy-RSA 'vars' configuration:
* /home/learner/ca/vars
.....+...+...........+.+..+...+...+......+.........+.......+............+...............+...........+.+......+...+.........+..+..........+.........+..+....+...+..+...+.......+...+...........+.........+...............+......+...............+....+..+.+........+......+....+.....+.+...+...+..+...+.........+.+.....+..........+..+...+....+.....+..........+......+..+.+..+....+...+.....+......+++++++++++++++++++++++++++++++++++++++*.+.........+.....+......+......+....+.........+..+...+.+......+..............+.+........+......+.+........+.+.....+.+......+.........+++++++++++++++++++++++++++++++++++++++*.+............+....+......+........+...+.......+.....+.+.....+...............+.+........+......+....+...+.....+.......++++++
.+.........+.+..+...+......+.+........+....+..+.+...+.....+.......+++++++++++++++++++++++++++++++++++++++*.........+...+++++++++++++++++++++++++++++++++++++++*.......+.+.................+...+....+...+...............+.....+.......+.........+..+...+.+..................+...+........+.......+........+....+...........+.+..............+......+....+..+...............+.......+.....+...+...+.+......+...+.....+.+.....+...+...+...+............+....+...+...+.....+...............+....+...+..+......+............+.......+...+..+.+...+......+.....+..................+................+..+...++++++
-----

Notice
------
Private-Key and Public-Certificate-Request files created.
Your files are:
* req: /home/learner/ca/pki/reqs/server.req
* key: /home/learner/ca/pki/private/server.key

Using configuration from /home/learner/ca/pki/774b783d/temp.02
Check that the request matches the signature
Signature ok
The Subject's Distinguished Name is as follows
commonName            :ASN.1 12:'server'
Certificate is to be certified until Feb  3 12:04:20 2029 GMT (825 days)

Write out database with 1 new entries
Database updated

WARNING
=======
INCOMPLETE Inline file created:
* /home/learner/ca/pki/inline/private/server.inline


Notice
------
Certificate created at:
* /home/learner/ca/pki/issued/server.crt
```

**`init-pki`** makes the directory `pki`, the CA's records. **`build-ca`** makes the CA's key, `pki/private/ca.key`, and its certificate, `pki/ca.crt`, named by `--req-cn`. **`build-server-full server`** makes a key and a certificate for the server, `pki/private/server.key` and `pki/issued/server.crt`, signed by the CA in one step. **`--batch`** answers every question with its default, and **`nopass`** leaves the keys unencrypted, so that the server can start without anyone typing a passphrase. A real CA's key gets a passphrase, and lives on a machine that does nothing else: anyone with it can make certificates for the VPN. The server's certificate:

```console runnable node=1
$ openssl x509 -in pki/issued/server.crt -noout -subject -issuer -ext extendedKeyUsage
subject=CN=server
issuer=CN=Lab VPN CA
X509v3 Extended Key Usage:
    TLS Web Server Authentication
```

Easy-RSA marks a server's certificate for **TLS Web Server Authentication**, and a client's for client authentication: a client checks for the first, so that another client's certificate can't pose as the server.

## The client's request

A client's private key is best made on the client, and never sent anywhere. The client makes a **certificate signing request**, its public key and its name, and the CA signs it. `lab2` makes its key and request with a `pki` of its own, which holds no CA:

```console runnable node=2
$ make-cadir req

$ cd req

$ ./easyrsa init-pki

Notice
------
'init-pki' complete; you may now create a CA or requests.

Your newly created PKI dir is:
* /home/learner/req/pki

IMPORTANT: PKI algorithm is

Using Easy-RSA Auto-configured 'vars' file:
* /home/learner/req/vars

$ ./easyrsa --batch --req-cn=lab2 gen-req lab2 nopass
Using Easy-RSA 'vars' configuration:
* /home/learner/req/vars
...+...+........+......+.+..+......+.......+...+............+..............+++++++++++++++++++++++++++++++++++++++*.+...+..+...+......+....+...........+......+++++++++++++++++++++++++++++++++++++++*.......+...+.......++++++
....+.....+.+.....+....+.....+..................+.+...........+...+++++++++++++++++++++++++++++++++++++++*......+..............+++++++++++++++++++++++++++++++++++++++*...........+.+.....+...............+.......+...............+....................+.............+..............+.+...+...........+.+.........+...+..+......+....+...+......+..+..........+..+.+.....+.......+........+.......+..+...+.........+......+...+............+....+.........+.........+............+...+..+.+..+.+..............+.+..+...............+...+...............+....+..+...+.......+...+...........+.......+........+.+.....+...+......+......+.+...+..+....+......+..+...+...+......+.+...+...........+....+..............+.+......+...+...+..+...+...+.+.....+...+............+....+.....+....+..+..........+...........+.........+...+.+..+....+...+......+...............+..+...+......+...+.+...........+..........++++++
-----

Notice
------
Private-Key and Public-Certificate-Request files created.
Your files are:
* req: /home/learner/req/pki/reqs/lab2.req
* key: /home/learner/req/pki/private/lab2.key
```

**`gen-req lab2`** makes `pki/private/lab2.key` and the request `pki/reqs/lab2.req`. The request is public and can travel any way at all: copied with `scp`, sent by email, pasted. Here, a web server that stops by itself after a minute, for `lab1` to fetch it from:

```console runnable node=2
$ (timeout 60 python3 -m http.server 8080 --bind 10.200.2.2 --directory pki/reqs > /dev/null 2>&1 &); sleep 1
```

On `lab1`, fetch the request, **`import-req`** it under the name `lab2`, and **`sign-req client lab2`** it as a client:

```console runnable node=1
$ curl -s -O http://10.200.2.2:8080/lab2.req

$ ./easyrsa --batch import-req lab2.req lab2
Using Easy-RSA 'vars' configuration:
* /home/learner/ca/vars

Notice
------
Request successfully imported with short-name: lab2
This request is now ready to be signed.

$ ./easyrsa --batch sign-req client lab2
Using Easy-RSA 'vars' configuration:
* /home/learner/ca/vars
Using configuration from /home/learner/ca/pki/7e20ed29/temp.00
Check that the request matches the signature
Signature ok
The Subject's Distinguished Name is as follows
commonName            :ASN.1 12:'lab2'
Certificate is to be certified until Feb  3 12:04:23 2029 GMT (825 days)

Write out database with 1 new entries
Database updated

WARNING
=======
INCOMPLETE Inline file created:
* /home/learner/ca/pki/inline/lab2.inline


Notice
------
Certificate created at:
* /home/learner/ca/pki/issued/lab2.crt
```

`lab2` needs its certificate, `pki/issued/lab2.crt`, and the CA's, to check the server's. Both are public too:

```console runnable node=1
$ mkdir out

$ cp pki/ca.crt pki/issued/lab2.crt out/

$ (timeout 60 python3 -m http.server 8080 --bind 10.200.1.2 --directory out > /dev/null 2>&1 &); sleep 1
```

```console runnable node=2
$ curl -s -O http://10.200.1.2:8080/ca.crt -O http://10.200.1.2:8080/lab2.crt

$ openssl x509 -in lab2.crt -noout -subject -issuer -ext extendedKeyUsage
subject=CN=lab2
issuer=CN=Lab VPN CA
X509v3 Extended Key Usage:
    TLS Web Client Authentication

$ openssl x509 -in ca.crt -noout -fingerprint -sha256
sha256 Fingerprint=3C:A3:73:29:81:15:96:A7:EE:3D:AF:2B:E0:3F:ED:49:4E:E9:75:6E:C6:9D:E4:04:36:72:4F:D7:EB:56:6C:97
```

A CA's certificate that arrives over the network could be anyone's: one made by someone in the middle would make `lab2` trust their server. The **fingerprint**, a hash of the certificate, is short enough to compare by another way, over the phone, or here on `lab1`:

```console runnable node=1
$ openssl x509 -in pki/ca.crt -noout -fingerprint -sha256
sha256 Fingerprint=3C:A3:73:29:81:15:96:A7:EE:3D:AF:2B:E0:3F:ED:49:4E:E9:75:6E:C6:9D:E4:04:36:72:4F:D7:EB:56:6C:97
```

The two are the same.

## The server

`openvpn-server@NAME.service` runs `openvpn` with **`/etc/openvpn/server/NAME.conf`**, from that directory, so the files it names are found there. The server's key, its certificate and the CA's go next to it:

```console runnable node=1
$ sudo cp pki/ca.crt pki/issued/server.crt pki/private/server.key /etc/openvpn/server/

$ printf '%s\n' 'dev tun' 'proto udp' 'port 1194' 'ca ca.crt' 'cert server.crt' 'key server.key' 'dh none' 'topology subnet' 'server 172.16.30.0 255.255.255.0' 'push "route 192.168.1.0 255.255.255.0"' 'route 192.168.2.0 255.255.255.0' 'client-config-dir ccd' 'keepalive 10 60' 'explicit-exit-notify 1' 'user nobody' 'group nogroup' 'persist-key' 'persist-tun' 'verb 3' | sudo tee /etc/openvpn/server/server.conf > /dev/null

$ sudo mkdir /etc/openvpn/server/ccd

$ echo 'iroute 192.168.2.0 255.255.255.0' | sudo tee /etc/openvpn/server/ccd/lab2
iroute 192.168.2.0 255.255.255.0
```

A line for each option, as `openvpn`'s own options without the `--`:

- **`dev tun`**: a `tun` interface, which carries IP packets, as `wg0` does. `dev tap` would carry Ethernet frames, for a bridge.
- **`proto udp`** and **`port 1194`**, OpenVPN's port. `proto tcp-server` would listen on TCP.
- **`ca`**, **`cert`** and **`key`**: the CA's certificate and the server's own pair. **`dh none`** lets the two ends agree on keys with elliptic curves, with no Diffie-Hellman parameters file.
- **`server 172.16.30.0 255.255.255.0`** makes this a server for many clients, with the VPN's network: the server takes `172.16.30.1` and gives each client the next free address. **`topology subnet`** gives every client an address in that one `/24`, as on a LAN.
- **`push "route 192.168.1.0 255.255.255.0"`** sends every client a route to `lab1`'s LAN, into the tunnel.
- **`route 192.168.2.0 255.255.255.0`** adds a route to `lab2`'s LAN into `tun0` on the server. The kernel sends `pc2`'s packets to OpenVPN with it; which client gets them is OpenVPN's own routing, below.
- **`client-config-dir ccd`**: a file for each client, by the name in its certificate, read when it connects. `ccd/lab2`'s **`iroute 192.168.2.0 255.255.255.0`** tells OpenVPN that `lab2`'s LAN is behind `lab2`: packets for it go to that client, and packets from it are accepted from that client.
- **`keepalive 10 60`** pings each side every 10 seconds, and restarts a connection that has been silent for 60. **`explicit-exit-notify 1`** tells the clients when the server stops, so that they connect again at once, not 60 seconds later.
- **`user nobody`** and **`group nogroup`**: after it starts, `openvpn` drops root. **`persist-key`** and **`persist-tun`** keep the keys and `tun0` across its own restarts, which it couldn't make again without root.
- **`verb 3`**: how much it logs.

Start it, and look:

```console runnable node=1
$ sudo systemctl enable --now openvpn-server@server
Created symlink '/etc/systemd/system/multi-user.target.wants/openvpn-server@server.service' → '/usr/lib/systemd/system/openvpn-server@.service'.

$ ip -4 -br addr show tun0
tun0             UNKNOWN        172.16.30.1/24

$ sudo ss -ulpn sport = :1194
State          Recv-Q         Send-Q                   Local Address:Port                   Peer Address:Port         Process
UNCONN         0              0                              0.0.0.0:1194                        0.0.0.0:*             users:(("openvpn",pid=671,fd=5))

$ ip route show dev tun0
172.16.30.0/24 proto kernel scope link src 172.16.30.1
192.168.2.0/24 via 172.16.30.2
```

`openvpn` listens on UDP 1194, `tun0` has `172.16.30.1/24`, and the route to `lab2`'s LAN goes into it, `via 172.16.30.2`. That is the second address of the VPN's network, which OpenVPN gives its routes as their gateway; on a `tun` interface every route leads to OpenVPN itself, whatever the gateway, and which client gets a packet is decided inside OpenVPN.

## The client

`openvpn-client@NAME.service` runs `openvpn` with **`/etc/openvpn/client/NAME.conf`**. `lab2`'s key, its certificate and the CA's go next to it:

```console runnable node=2
$ sudo cp ca.crt lab2.crt pki/private/lab2.key /etc/openvpn/client/

$ printf '%s\n' 'client' 'dev tun' 'proto udp' 'remote 10.200.1.2 1194' 'ca ca.crt' 'cert lab2.crt' 'key lab2.key' 'remote-cert-tls server' 'verb 3' | sudo tee /etc/openvpn/client/lab1.conf > /dev/null

$ sudo systemctl enable --now openvpn-client@lab1
Created symlink '/etc/systemd/system/multi-user.target.wants/openvpn-client@lab1.service' → '/usr/lib/systemd/system/openvpn-client@.service'.
```

**`client`** makes it a client that takes what the server pushes. **`remote 10.200.1.2 1194`** is the server; a file may list several, tried in turn. **`remote-cert-tls server`** accepts only a certificate marked for a server, so that another client of the same CA can't pose as the server. The client's journal says what the server pushed:

```console runnable node=2
$ sudo journalctl -u openvpn-client@lab1 -o cat | grep -E 'PUSH_REPLY|Initialization Sequence'
PUSH: Received control message: 'PUSH_REPLY,route 192.168.1.0 255.255.255.0,route-gateway 172.16.30.1,topology subnet,ping 10,ping-restart 60,ifconfig 172.16.30.2 255.255.255.0,peer-id 0,cipher AES-256-GCM,protocol-flags cc-exit tls-ekm dyn-tls-crypt aead-epoch,tun-mtu 1500'
Initialization Sequence Completed

$ ip -4 -br addr show tun0
tun0             UNKNOWN        172.16.30.2/24

$ ip route show dev tun0
172.16.30.0/24 proto kernel scope link src 172.16.30.2
192.168.1.0/24 via 172.16.30.1
```

The server pushed the route, the topology and `lab2`'s address, `ifconfig 172.16.30.2 255.255.255.0`, the timers of its `keepalive`, as `ping` and `ping-restart`, and the cipher the two agreed on for the packets, `AES-256-GCM`. `Initialization Sequence Completed` is OpenVPN's word that the tunnel is up. The server's journal has the other side:

```console runnable node=1
$ sudo journalctl -u openvpn-server@server -o cat | grep -E 'ccd/lab2|MULTI: (Learn|primary)|internal route'
lab2/udp4:10.200.2.2:33216 OPTIONS IMPORT: reading client specific options from: ccd/lab2
lab2/udp4:10.200.2.2:33216 MULTI: Learn: 172.16.30.2 -> lab2/udp4:10.200.2.2:33216
lab2/udp4:10.200.2.2:33216 MULTI: primary virtual IP for lab2/udp4:10.200.2.2:33216: 172.16.30.2
lab2/udp4:10.200.2.2:33216 MULTI: internal route 192.168.2.0/24 -> lab2/udp4:10.200.2.2:33216
lab2/udp4:10.200.2.2:33216 MULTI: Learn: 192.168.2.0/24 -> lab2/udp4:10.200.2.2:33216
```

The server read `ccd/lab2`, gave `lab2` its address, and learned the two routes OpenVPN keeps for that client: `172.16.30.2`, and `192.168.2.0/24` from its `iroute`. The LANs reach each other:

```console runnable node=2
$ sudo ip netns exec pc2 curl -s http://192.168.1.10/ | head -1
pc1 got GET / HTTP/1.1 from 192.168.2.10
```

```console runnable node=1
$ sudo ip netns exec pc1 curl -s http://192.168.2.10/ | head -1
pc2 got GET / HTTP/1.1 from 192.168.1.10
```

A client's whole configuration fits in one file too: an **`.ovpn`** file, `lab1.conf` with the files it names put inside it between `<ca>` and `</ca>`, `<cert>` and `</cert>`, and `<key>` and `</key>`. That is what VPN services and network managers hand out. A server should also have **`tls-crypt`**, a key shared by the server and all its clients that signs and encrypts the TLS handshake itself, so that the server drops anyone without it before any TLS runs, and the handshake can't be read or told apart as OpenVPN's by anyone watching. `openvpn --genkey secret tc.key` makes one, and every client needs a copy.

## Revoking a certificate

A laptop is lost, or a person leaves: their certificate is still good until it expires, years from now. The CA **revokes** it, and publishes a **certificate revocation list**, the CRL, which the server checks every client against:

```console runnable node=1
$ ./easyrsa --batch revoke lab2
Using Easy-RSA 'vars' configuration:
* /home/learner/ca/vars

WARNING
=======
This process is destructive!

These files will be MOVED to the 'revoked' sub-directory:
* /home/learner/ca/pki/issued/lab2.crt
* /home/learner/ca/pki/reqs/lab2.req

These files will be DELETED:
All PKCS files for commonName: lab2

The inline credentials files:
* /home/learner/ca/pki/inline/lab2.inline
* /home/learner/ca/pki/inline/private/lab2.inline

Using configuration from /home/learner/ca/pki/8659de7e/temp.00
Revoking Certificate B1E430263AF0C2019DE51D981229BB78.
Database updated

Notice
------
                    * IMPORTANT *

Revocation was successful. You must run 'gen-crl' and upload
a new CRL to your infrastructure in order to prevent the revoked
certificate from being accepted.

$ ./easyrsa gen-crl
Using Easy-RSA 'vars' configuration:
* /home/learner/ca/vars
Using configuration from /home/learner/ca/pki/455531e6/temp.00

Notice
------
An updated CRL DER copy has been created:
* /home/learner/ca/pki/crl.der

An updated CRL has been created:
* /home/learner/ca/pki/crl.pem

IMPORTANT: When the CRL expires, an OpenVPN Server which uses a
CRL will reject ALL new connections, until the CRL is replaced.

$ sudo install -m 644 pki/crl.pem /etc/openvpn/server/crl.pem

$ echo 'crl-verify crl.pem' | sudo tee -a /etc/openvpn/server/server.conf
crl-verify crl.pem

$ sudo systemctl restart openvpn-server@server

$ sudo timeout 30 sh -c 'until journalctl -u openvpn-server@server -o cat | grep -m 1 "certificate revoked"; do sleep 1; done'
udp4:10.200.2.2:39034 VERIFY ERROR: depth=0, error=certificate revoked: CN=lab2, serial=236458175522248389960771459200861191032
```

**`revoke lab2`** marks the certificate revoked in the CA's records, and **`gen-crl`** writes the list, `pki/crl.pem`, signed by the CA. **`crl-verify crl.pem`** makes the server check every client's certificate against it, at every connection. The server reads it after dropping root, as `nobody`, so it must be readable by everyone: **`install -m 644`** copies it with that mode, where `cp` would keep the CA's `-rw-------`. The server restarted, told `lab2` so, `lab2` connected again, and the server refused its certificate. A new CRL is needed after every revocation, and before the old one's expiry, six months by default.

```mistakes
- **Sending a private key over the network.** The client makes its own key; only its request and its certificate travel.
- **The CA's key on the VPN server.** Anyone with it can make certificates the server accepts. It belongs on a machine that does nothing else, with a passphrase.
- **A client without `remote-cert-tls server`.** Any certificate from the same CA would satisfy it, a client's too, so another client could pose as the server.
- **`route` without `iroute`, or `iroute` without `route`.** The kernel needs `route` to send the client's network into `tun0`; OpenVPN needs `iroute` to know which client it belongs to, and to accept packets from it. Either missing, and packets for that network are dropped.
- **Pushing routes the client's machines don't know about.** `push "route"` routes the client itself. The machines on a client's LAN need the client as their way to the VPN, as `pc2` has `lab2` as its gateway.
- **A CRL that only root can read.** The server reads it as `nobody`; a CRL it can't read refuses every client.
- **Restarting the server without `explicit-exit-notify`.** Clients notice only when `ping-restart` runs out, 60 seconds here, and are cut off until then.
- **UDP 1194 closed in the server's firewall.** The client's attempts go nowhere, and it says only that the TLS handshake failed.
```

```quiz
id: ov-ca
question: "What lets a client connect to this OpenVPN server?"
options:
  - text: "A certificate signed by the CA in the server's `ca` file, and the key that goes with it"
    correct: true
  - "Its public key in the server's configuration, as in WireGuard"
  - "A username and password in `/etc/openvpn/server`"
  - "An address in the server's `server` network"
explain: "The server trusts its CA: any certificate the CA signed is accepted, unless the CA revoked it. Usernames and passwords need a plugin, on top of certificates."
```

```quiz
id: ov-request
question: "`lab2` makes its key with `gen-req`, and the CA signs the request on `lab1`. What crosses the network?"
options:
  - text: "The request, to the CA, and the certificates, back: all public"
    correct: true
  - "`lab2`'s private key, to the CA"
  - "The CA's private key, to `lab2`"
  - "Nothing: `sign-req` reaches `lab2` itself"
explain: "A request holds the public key and the name. The private key never leaves `lab2`, and the CA's never leaves the CA."
```

```quiz
id: ov-fingerprint
question: "Why compare the CA certificate's fingerprint on `lab2` with the one on `lab1`?"
options:
  - text: "A CA certificate from the network could be someone else's, and `lab2` would then trust any server they made"
    correct: true
  - "OpenVPN refuses a CA certificate whose fingerprint it hasn't seen"
  - "To check that the download finished"
  - "`openssl x509` needs it to read the certificate"
explain: "The CA's certificate decides which servers `lab2` believes. A fingerprint is short enough to check by a second way, such as a phone call or a printed page."
```

```quiz
id: ov-remote-cert
question: "What does `remote-cert-tls server` in a client's file protect against?"
options:
  - text: "Another client of the same CA posing as the server: only a certificate marked for a server is accepted"
    correct: true
  - "A server whose certificate has expired"
  - "A server on the wrong port"
  - "A revoked client certificate"
explain: "Every client's certificate comes from the same CA as the server's. Easy-RSA marks the server's for TLS Web Server Authentication, and this option insists on it."
```

```quiz
id: ov-server-line
question: "`server 172.16.30.0 255.255.255.0` with `topology subnet`. What does the server do with it?"
options:
  - text: "Takes `172.16.30.1` for `tun0`, and gives each connecting client the next free address in the `/24`"
    correct: true
  - "Accepts clients only from `172.16.30.0/24`"
  - "Routes `172.16.30.0/24` to the internet"
  - "Listens on `172.16.30.1` only"
explain: "`server` sets up a server for many clients and a pool of addresses for them. The address it listens on is a different option, `local`, and defaults to all of them."
```

```quiz
id: ov-push
question: "Where does `push \"route 192.168.1.0 255.255.255.0\"` take effect?"
options:
  - text: "On every client, as a route into its `tun0`, when it connects"
    correct: true
  - "On the server, as a route into `tun0`"
  - "On `pc1`, so that it can reach the clients"
  - "In OpenVPN's own routing table on the server"
explain: "Pushed options go to clients; a client with `client` in its file takes them. The server's own route to a client's network is `route`, and OpenVPN's is `iroute`."
```

```quiz
id: ov-iroute
question: "The server has `route 192.168.2.0 255.255.255.0`, but no `iroute` for `lab2`. `pc1` pings `pc2`. What happens?"
options:
  - text: "The kernel sends the ping into `tun0`, and OpenVPN drops it: no client has `192.168.2.0/24`"
    correct: true
  - "It works: `route` is enough"
  - "OpenVPN sends it to every client"
  - "The server refuses to start"
explain: "One `tun0` serves every client, so OpenVPN keeps its own table of which client has which addresses. A client's address goes in it when it connects; a network behind a client needs `iroute`."
```

```quiz
id: ov-crl
question: "A client's certificate was revoked and the CRL rebuilt. What else does the server need?"
options:
  - text: "`crl-verify` naming the CRL, readable by the user the server runs as, and a restart for the new option"
    correct: true
  - "Nothing: OpenVPN asks the CA"
  - "The client's certificate deleted from `/etc/openvpn/server`"
  - "A new server certificate"
explain: "The server checks clients against the CRL file it is given, at every connection, after it has dropped root. The CA's records alone change nothing on the server."
```

```task
id: ov-server
title: Start the server
goal: |
  This task runs on `lab1` alone, with `vpn-lab far`'s second site in it: `gw2`, the second site's router, at `203.0.113.2`, with `pc2` behind it on `192.168.2.0/24`, and `lab1` at `203.0.113.1`. A CA in `~/ca` has signed a certificate for the server, and its files are in `/etc/openvpn/server`: `ca.crt`, `server.crt` and `server.key`. `gw2` is an OpenVPN client of `203.0.113.1`, UDP port 1194, with a certificate from the same CA, trying to connect.

  Write `/etc/openvpn/server/server.conf` for a `tun` server on UDP 1194 with those files, no Diffie-Hellman file, and the network `172.16.30.0/24` with `topology subnet`, and start it with `openvpn-server@server`, now and at every boot, so that `gw2` gets an address in the VPN.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/vpn-lab far && rm -rf /home/learner/ca && su learner -c "cd && make-cadir ca && cd ca && ./easyrsa init-pki && ./easyrsa --batch --req-cn=LabCA build-ca nopass && ./easyrsa --batch build-server-full server nopass && ./easyrsa --batch build-client-full gw2 nopass" > /dev/null 2>&1'
  lab run 'cd /home/learner/ca/pki && cp ca.crt issued/server.crt private/server.key /etc/openvpn/server/ && mkdir -p /run/vpn-ov && cp ca.crt issued/gw2.crt private/gw2.key /run/vpn-ov/ && printf "%s\n" client "dev tun" "proto udp" "remote 203.0.113.1 1194" "ca ca.crt" "cert gw2.crt" "key gw2.key" "remote-cert-tls server" "verb 3" > /run/vpn-ov/gw2.conf'
  lab run 'systemd-run -q --unit=vpn-ovc -p NetworkNamespacePath=/run/netns/gw2 -p WorkingDirectory=/run/vpn-ov /usr/sbin/openvpn --config gw2.conf'
hints:
  - 'One option per line: `dev tun`, `proto udp`, `port 1194`, `ca ca.crt`, `cert server.crt`, `key server.key`, `dh none`, `topology subnet`, `server 172.16.30.0 255.255.255.0`.'
  - '`printf ''%s\n'' LINE LINE ... | sudo tee /etc/openvpn/server/server.conf`, then `sudo systemctl enable --now openvpn-server@server`.'
  - '`sudo journalctl -u openvpn-server@server` says why it stopped, if it did.'
checks:
  - name: gw2 got 172.16.30.2 from the server
    run: |
      lab run 'for i in $(seq 90); do ip -n gw2 -4 -br addr show tun0 2>/dev/null | grep -q 172.16.30.2 && break; sleep 1; done; ip -n gw2 -4 -br addr show tun0 | awk "{print \$3}"'
    expect: "172.16.30.2/24"
    timeout: 120
  - name: the server's tun0 has 172.16.30.1/24
    run: |
      lab run 'ip -4 -br addr show tun0 | awk "{print \$3}"'
    expect: "172.16.30.1/24"
  - name: openvpn-server@server is enabled and running
    run: |
      lab run 'systemctl is-enabled openvpn-server@server; systemctl is-active openvpn-server@server'
    expect: |
      enabled
      active
solution: |
  lab
  printf '%s\n' 'dev tun' 'proto udp' 'port 1194' 'ca ca.crt' 'cert server.crt' 'key server.key' 'dh none' 'topology subnet' 'server 172.16.30.0 255.255.255.0' | sudo tee /etc/openvpn/server/server.conf > /dev/null
  sudo systemctl enable --now openvpn-server@server
```

```task
id: ov-routes
title: Two LANs through the server
goal: |
  This task runs on `lab1` alone, with `vpn-lab far`'s second site in it: `gw2`, the second site's router, with `pc2` behind it on `192.168.2.0/24`. `lab1` runs an OpenVPN server, `openvpn-server@server` from `/etc/openvpn/server/server.conf`, for the VPN `172.16.30.0/24`, and `gw2` is connected to it as a client whose certificate names it `gw2`. `pc1`, on `lab1`'s LAN `192.168.1.0/24`, can't reach `pc2` yet.

  Change the server so that `gw2` gets a route to `lab1`'s LAN when it connects, the server routes `gw2`'s LAN into its `tun0`, and OpenVPN knows that LAN is behind `gw2`, in a client file of its own in `/etc/openvpn/server/ccd`. Restart the server: `gw2` connects again by itself.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/vpn-lab far && rm -rf /home/learner/ca && su learner -c "cd && make-cadir ca && cd ca && ./easyrsa init-pki && ./easyrsa --batch --req-cn=LabCA build-ca nopass && ./easyrsa --batch build-server-full server nopass && ./easyrsa --batch build-client-full gw2 nopass" > /dev/null 2>&1'
  lab run 'cd /home/learner/ca/pki && cp ca.crt issued/server.crt private/server.key /etc/openvpn/server/ && mkdir -p /run/vpn-ov && cp ca.crt issued/gw2.crt private/gw2.key /run/vpn-ov/ && printf "%s\n" client "dev tun" "proto udp" "remote 203.0.113.1 1194" "ca ca.crt" "cert gw2.crt" "key gw2.key" "remote-cert-tls server" "verb 3" > /run/vpn-ov/gw2.conf'
  lab run 'printf "%s\n" "dev tun" "proto udp" "port 1194" "ca ca.crt" "cert server.crt" "key server.key" "dh none" "topology subnet" "server 172.16.30.0 255.255.255.0" "keepalive 10 60" "explicit-exit-notify 1" "user nobody" "group nogroup" "persist-key" "persist-tun" "verb 3" > /etc/openvpn/server/server.conf && systemctl enable --now openvpn-server@server 2>/dev/null'
  lab run 'systemd-run -q --unit=vpn-ovc -p NetworkNamespacePath=/run/netns/gw2 -p WorkingDirectory=/run/vpn-ov /usr/sbin/openvpn --config gw2.conf'
hints:
  - '`push "route 192.168.1.0 255.255.255.0"` goes to the clients; `route 192.168.2.0 255.255.255.0` is the server''s own route.'
  - '`client-config-dir ccd` in `server.conf`, and `iroute 192.168.2.0 255.255.255.0` in `/etc/openvpn/server/ccd/gw2`.'
  - '`printf ''%s\n'' LINE ... | sudo tee -a FILE` adds lines; `sudo systemctl restart openvpn-server@server` applies them.'
checks:
  - name: pc2 reaches pc1's web server, from its own address
    run: |
      lab run 'for i in $(seq 60); do ip netns exec pc2 curl -s -m 2 http://192.168.1.10/ | grep -q got && break; sleep 1; done; ip netns exec pc2 curl -s -m 5 http://192.168.1.10/ | head -1'
    expect: "pc1 got GET / HTTP/1.1 from 192.168.2.10"
    timeout: 120
  - name: pc1 reaches pc2's web server, from its own address
    run: |
      lab run 'ip netns exec pc1 curl -s -m 5 http://192.168.2.10/ | head -1'
    expect: "pc2 got GET / HTTP/1.1 from 192.168.1.10"
  - name: gw2's LAN is an iroute in its client file
    run: |
      lab run 'grep -c "^iroute 192.168.2.0 255.255.255.0" /etc/openvpn/server/ccd/gw2'
    expect: "1"
solution: |
  lab
  printf '%s\n' 'push "route 192.168.1.0 255.255.255.0"' 'route 192.168.2.0 255.255.255.0' 'client-config-dir ccd' | sudo tee -a /etc/openvpn/server/server.conf > /dev/null
  sudo mkdir /etc/openvpn/server/ccd
  echo 'iroute 192.168.2.0 255.255.255.0' | sudo tee /etc/openvpn/server/ccd/gw2 > /dev/null
  sudo systemctl restart openvpn-server@server
```

```task
id: ov-revoke
title: Revoke a certificate
goal: |
  This task runs on `lab1` alone, with `vpn-lab far`'s second site in it. `lab1` runs an OpenVPN server, `openvpn-server@server` from `/etc/openvpn/server/server.conf`, which drops root to `nobody` after it starts, and `gw2`, the second site's router, is connected to it with a certificate named `gw2`. The CA that signed it is yours, in `~/ca`, made with Easy-RSA.

  `gw2`'s key has been stolen. Revoke its certificate in the CA, make a CRL, and make the server check every client against it, so that `gw2` can no longer connect.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/vpn-lab far && rm -rf /home/learner/ca && su learner -c "cd && make-cadir ca && cd ca && ./easyrsa init-pki && ./easyrsa --batch --req-cn=LabCA build-ca nopass && ./easyrsa --batch build-server-full server nopass && ./easyrsa --batch build-client-full gw2 nopass" > /dev/null 2>&1'
  lab run 'cd /home/learner/ca/pki && cp ca.crt issued/server.crt private/server.key /etc/openvpn/server/ && mkdir -p /run/vpn-ov && cp ca.crt issued/gw2.crt private/gw2.key /run/vpn-ov/ && printf "%s\n" client "dev tun" "proto udp" "remote 203.0.113.1 1194" "ca ca.crt" "cert gw2.crt" "key gw2.key" "remote-cert-tls server" "verb 3" > /run/vpn-ov/gw2.conf'
  lab run 'printf "%s\n" "dev tun" "proto udp" "port 1194" "ca ca.crt" "cert server.crt" "key server.key" "dh none" "topology subnet" "server 172.16.30.0 255.255.255.0" "keepalive 10 60" "explicit-exit-notify 1" "user nobody" "group nogroup" "persist-key" "persist-tun" "verb 3" > /etc/openvpn/server/server.conf && systemctl enable --now openvpn-server@server 2>/dev/null'
  lab run 'systemd-run -q --unit=vpn-ovc -p NetworkNamespacePath=/run/netns/gw2 -p WorkingDirectory=/run/vpn-ov /usr/sbin/openvpn --config gw2.conf'
hints:
  - 'In `~/ca`: `./easyrsa --batch revoke gw2`, then `./easyrsa gen-crl` writes `pki/crl.pem`. `(cd ca && ...)` runs them there and leaves you where you are.'
  - '`crl-verify crl.pem` in `server.conf`, with the CRL in `/etc/openvpn/server`; the server reads it as `nobody`, so `sudo install -m 644` it there.'
  - '`sudo systemctl restart openvpn-server@server`, then `sudo journalctl -u openvpn-server@server` shows what it made of `gw2`.'
checks:
  - name: the server refused gw2's certificate as revoked
    run: |
      lab run 'for i in $(seq 60); do journalctl -u openvpn-server@server -o cat | grep -q "certificate revoked" && break; sleep 1; done; journalctl -u openvpn-server@server -o cat | grep -m 1 -o "error=certificate revoked"'
    expect: "error=certificate revoked"
    timeout: 90
  - name: gw2 has no tunnel any more
    run: |
      lab run 'for i in $(seq 30); do ip -n gw2 link show tun0 > /dev/null 2>&1 || break; sleep 1; done; ip -n gw2 link show tun0 2>&1 | grep -c "does not exist"'
    expect: "1"
    timeout: 60
  - name: the server checks clients against a CRL
    run: |
      lab run 'grep -c "^crl-verify" /etc/openvpn/server/server.conf'
    expect: "1"
solution: |
  lab
  (cd ca && ./easyrsa --batch revoke gw2 && ./easyrsa gen-crl)
  sudo install -m 644 ca/pki/crl.pem /etc/openvpn/server/crl.pem
  echo 'crl-verify crl.pem' | sudo tee -a /etc/openvpn/server/server.conf > /dev/null
  sudo systemctl restart openvpn-server@server
```
