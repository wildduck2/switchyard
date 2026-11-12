---
id: a-dhcp-server
title: "A DHCP server"
summary: "Run Kea's DHCPv4 server: its configuration file with a subnet, a pool, options and reservations, checked with `kea-dhcp4 -t`; its log, its lease file and its control socket, through which it lists, deletes and counts leases and reloads its configuration; then the same setup in ISC `dhcpd.conf`, with `dhcpd`'s lease file and log."
minutes: 55
objectives:
  - Write a `kea-dhcp4.conf` with an interface, a subnet, a pool, options and a reservation, and check it with `kea-dhcp4 -t`
  - Read Kea's log and its lease file, and say which row of `kea-leases4.csv` is a lease's current state
  - List and delete leases and reload the configuration through Kea's control socket
  - Translate a Kea configuration into `dhcpd.conf`, choose `dhcpd`'s interfaces, and read `dhcpd.leases` and `dhcpd`'s log lines
sources:
  - title: "Kea Administrator Reference Manual: The DHCPv4 Server"
    url: https://kea.readthedocs.io/en/stable/arm/dhcp4-srv.html
  - title: "Kea Administrator Reference Manual: Management API"
    url: https://kea.readthedocs.io/en/stable/arm/ctrl-channel.html
  - title: "Kea Administrator Reference Manual: The LFC Process"
    url: https://kea.readthedocs.io/en/stable/arm/lfc.html
  - title: "Kea Administrator Reference Manual: Hook Libraries"
    url: https://kea.readthedocs.io/en/stable/arm/hooks.html
  - title: "dhcpd(8)"
    url: https://manpages.debian.org/unstable/isc-dhcp-server/dhcpd.8.en.html
  - title: "dhcpd.conf(5)"
    url: https://manpages.debian.org/unstable/isc-dhcp-server/dhcpd.conf.5.en.html
  - title: "dhcpd.leases(5)"
    url: https://manpages.debian.org/unstable/isc-dhcp-server/dhcpd.leases.5.en.html
  - title: "dhcp-options(5)"
    url: https://manpages.debian.org/unstable/isc-dhcp-common/dhcp-options.5.en.html
resources:
  - title: "ISC: ISC DHCP has reached end of life"
    url: https://www.isc.org/blogs/isc-dhcp-eol/
    kind: guide
    note: "Why ISC stopped maintaining `dhcpd` at the end of 2022, and what it says about moving to Kea."
  - title: "Kea configuration examples"
    url: https://gitlab.isc.org/isc-projects/kea/-/tree/master/doc/examples/kea4
    kind: reference
    note: "ISC's example `kea-dhcp4` files, one per feature: reservations, classes, several subnets, a database for leases."
---

## Two servers from ISC

The Internet Systems Consortium wrote both DHCP servers this lesson runs. **`dhcpd`**, ISC DHCP, served most of the Internet's networks from 1997. Its configuration is `dhcpd.conf`, and its leases are in `dhcpd.leases`; LPI's objectives name both. ISC stopped maintaining it at the end of 2022: 4.4.3-P1, Ubuntu's version, is the last. **Kea** is its successor: a JSON configuration, leases in a file or a database, and a socket through which a running server takes commands. This lesson runs Kea first, then says the same in `dhcpd.conf`.

Both come with the lab machine's packages, stopped and disabled. The LAN from *How DHCP works*:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/dhcp-lab lan

$ systemctl is-enabled kea-dhcp4-server; systemctl is-active kea-dhcp4-server
disabled
inactive
```

## Kea's files

```console runnable
$ ls /etc/kea; ls -ld /etc/kea
ls: cannot open directory '/etc/kea': Permission denied
drwxr-x--- 3 _kea _kea 4096 Oct 31 16:41 /etc/kea

$ sudo ls -l /etc/kea; sudo grep -c . /etc/kea/kea-dhcp4.conf; sudo grep -Ec "^ *(//|#)" /etc/kea/kea-dhcp4.conf
total 52
-rw-r--r-- 1 root root 23853 Mar 25  2026 kea-dhcp4.conf
-rw-r--r-- 1 root root 21102 Mar 25  2026 kea-dhcp6.conf
drwxr-xr-x 2 root root  4096 Oct 31 16:41 radius
452
324
```

Kea runs as the user **`_kea`**, and its directory is `_kea`'s, mode `750`: other users cannot list it, so every command on it here takes `sudo`. **`kea-dhcp4.conf`** is the DHCPv4 server's file, and `kea-dhcp6.conf` the DHCPv6 server's, which *DHCPv6* runs. The packaged file has 452 lines that are not empty, 324 of them comments: an example to read, with most of its settings commented out. Kea's JSON takes comments, which plain JSON does not: `//` and `#` to the end of the line, and `/* */`.

Where it keeps the rest:

```console runnable
$ sudo grep -n "socket-name\|lease-database\|\"output\"" /etc/kea/kea-dhcp4.conf
52:        "socket-name": "kea4-ctrl-socket"
61:    "lease-database": {
463:                "output": "stdout",
```

The **control socket**, `kea4-ctrl-socket`, a Unix socket in `/run/kea`; the **lease database**, a file in `/var/lib/kea`; and the log, to standard output, which systemd hands to the journal.

## A configuration

The file this lesson writes, in place of the packaged one:

```console runnable
$ sudo tee /etc/kea/kea-dhcp4.conf >/dev/null <<'EOF'
> // Kea's DHCPv4 server for lan0: one subnet, its pool, its options and one reservation
> {
> "Dhcp4": {
>     "interfaces-config": { "interfaces": [ "lan0" ] },
>     "control-socket": { "socket-type": "unix", "socket-name": "kea4-ctrl-socket" },
>     "lease-database": { "type": "memfile", "lfc-interval": 3600 },
>     "hooks-libraries": [ { "library": "libdhcp_lease_cmds.so" } ],
>
>     "valid-lifetime": 3600,
>     "renew-timer": 1800,
>     "rebind-timer": 3150,
>
>     // for every subnet
>     "option-data": [
>         { "name": "domain-name-servers", "data": "192.168.10.1" },
>         { "name": "domain-name", "data": "lan.test" }
>     ],
>
>     "subnet4": [
>         {
>             "id": 1,
>             "subnet": "192.168.10.0/24",
>             "pools": [ { "pool": "192.168.10.100 - 192.168.10.199" } ],
>             "option-data": [
>                 { "name": "routers", "data": "192.168.10.1" }
>             ],
>             "reservations": [
>                 { "hw-address": "52:54:00:00:10:01", "ip-address": "192.168.10.10", "hostname": "pc1" }
>             ]
>         }
>     ]
> }
> }
> EOF
```

Everything is inside **`"Dhcp4"`**, the DHCPv4 server's part; a file can hold the other servers' parts too, and each reads its own.

- **`interfaces-config`**: the interfaces Kea serves. With none, it serves nothing.
- **`control-socket`**: the socket for commands, in `/run/kea`.
- **`lease-database`**: **`memfile`** keeps the leases in memory and writes every change to a CSV file; Kea can keep them in MySQL or PostgreSQL instead. **`lfc-interval`** is how often, in seconds, the file is cleaned up; this page comes to it below.
- **`hooks-libraries`**: libraries Kea loads to do more. **`libdhcp_lease_cmds.so`**, which Kea's package ships, adds the commands that list, add and delete leases.
- **`valid-lifetime`**, **`renew-timer`** and **`rebind-timer`**: an hour's leases, renewed at half and rebound at seven eighths, as *How DHCP works* explained.
- **`option-data`** at the top level: options for every subnet, by name, here the DNS server and the domain.
- **`subnet4`**: the subnets, each with an **`id`**, the number that ties a lease to its subnet; its **`pools`**; its own options, here the router; and its **`reservations`**.

A **reservation** promises one client one address: whatever asks with the MAC `52:54:00:00:10:01` gets `192.168.10.10`. It can identify the client by its client ID, `client-id`, or its DUID instead of its MAC, `hw-address`, and can give it a `hostname` and options of its own. Its address need not be in the pool, and here is not: the pool is for whoever comes, and the addresses below `.100` are for machines that must always be found at the same one.

## Checking it

**`kea-dhcp4 -t`** reads a file the way the server would, and says whether it would start with it:

```console runnable
$ sudo kea-dhcp4 -t /etc/kea/kea-dhcp4.conf | sed "s/^.*\] //"; echo "exit ${PIPESTATUS[0]}"
DHCPSRV_MT_DISABLED_QUEUE_CONTROL disabling dhcp queue control when multi-threading is enabled.
DHCP4_RESERVATIONS_LOOKUP_FIRST_ENABLED Multi-threading is enabled and host reservations lookup is always performed first.
HOOKS_LIBRARY_CLOSED hooks library /usr/lib/aarch64-linux-gnu/kea/hooks/libdhcp_lease_cmds.so successfully closed
DHCPSRV_CFGMGR_NEW_SUBNET4 a new subnet has been added to configuration: 192.168.10.0/24 with params: t1=1800, t2=3150, valid-lifetime=3600
DHCPSRV_CFGMGR_SOCKET_TYPE_SELECT using socket type raw
DHCPSRV_CFGMGR_ADD_IFACE listening on interface lan0
DHCPSRV_CFGMGR_SOCKET_TYPE_DEFAULT "dhcp-socket-type" not specified , using default socket type raw
DHCPSRV_LEASE_MGR_BACKENDS_REGISTERED the following lease backend types are available: memfile
HOSTS_BACKENDS_REGISTERED the following host backend types are available:
DHCPSRV_FORENSIC_BACKENDS_REGISTERED the following forensic backend types are available:
CONFIG_BACKENDS_REGISTERED the following config backend types are available:
exit 0
```

Each of Kea's log lines starts with a date, a severity and the part of Kea that wrote it, in brackets; the `sed` cuts that off, to keep the lines readable. What stays is a message ID in capitals, which the manual's list of messages explains, and the message. **`${PIPESTATUS[0]}`** is bash's exit status of the first command in the pipe, `kea-dhcp4`, where `$?` would be `sed`'s. **0**: the file is good. The lines say what Kea understood: one subnet, with T1 1800, T2 3150 and a lifetime of 3600; interface `lan0`, with a **raw** socket. The hook library's path has the machine's architecture in it, `aarch64` here.

What it says about a mistake. A reservation outside its subnet:

```console runnable
$ sudo sed -i "s/192.168.10.10\"/192.168.20.10\"/" /etc/kea/kea-dhcp4.conf; sudo kea-dhcp4 -t /etc/kea/kea-dhcp4.conf | grep -i error | sed "s/^.*\] //"; echo "exit ${PIPESTATUS[0]}"
Error encountered: specified reservation '192.168.20.10' is not within the IPv4 subnet '192.168.10.0/24'
DHCP4_PARSER_FAIL failed to create or run parser for configuration element subnet4: specified reservation '192.168.20.10' is not within the IPv4 subnet '192.168.10.0/24'
exit 1
```

A comma after the last item of a list, which strict JSON refuses:

```console runnable
$ sudo sed -i "s/192.168.20.10\"/192.168.10.10\"/; s/\"lan.test\" }/\"lan.test\" },/" /etc/kea/kea-dhcp4.conf; sudo kea-dhcp4 -t /etc/kea/kea-dhcp4.conf | grep -i syntax | sed "s/^.*\] //"; echo "exit ${PIPESTATUS[0]}"
DHCP4_CONFIG_SYNTAX_WARNING configuration syntax warning: /etc/kea/kea-dhcp4.conf:16.54: Extraneous comma. A piece of configuration may have been omitted.
exit 0
```

Only a warning, with the line and the column, `16.54`; the file still loads. An option name Kea does not know, `router` for `routers`:

```console runnable
$ sudo sed -i "s/\"lan.test\" },/\"lan.test\" }/; s/\"routers\", \"data\"/\"router\", \"data\"/" /etc/kea/kea-dhcp4.conf; sudo kea-dhcp4 -t /etc/kea/kea-dhcp4.conf | grep -i error | sed "s/^.*\] //"; echo "exit ${PIPESTATUS[0]}"
Error encountered: definition for the option 'dhcp4.router' does not exist (/etc/kea/kea-dhcp4.conf:25:27)
DHCP4_PARSER_FAIL failed to create or run parser for configuration element subnet4: definition for the option 'dhcp4.router' does not exist (/etc/kea/kea-dhcp4.conf:25:27)
exit 1

$ sudo sed -i "s/\"router\", \"data\"/\"routers\", \"data\"/" /etc/kea/kea-dhcp4.conf; sudo kea-dhcp4 -t /etc/kea/kea-dhcp4.conf >/dev/null && echo OK
OK
```

Option names are the server's own: `routers`, `domain-name-servers`, `domain-name`, `ntp-servers`, and so on; the manual's table of DHCPv4 options gives each one's name and code. `dhcp4.` is the **option space**, the set of names DHCPv4's standard options live in.

## Starting it

```console runnable
$ sudo systemctl start kea-dhcp4-server; sleep 1; systemctl is-active kea-dhcp4-server; ps -o user,args -C kea-dhcp4
active
USER     COMMAND
_kea     /usr/sbin/kea-dhcp4 -c /etc/kea/kea-dhcp4.conf

$ sudo journalctl -u kea-dhcp4-server -o cat | sed "s/^.*\] //" | head -n 30
Started kea-dhcp4-server.service - Kea IPv4 DHCP daemon.
kea-dhcp4-server.service: ConfigurationDirectory 'kea' already exists but the mode is different. (File system: 750 ConfigurationDirectoryMode: 755)
DHCP4_STARTING Kea DHCPv4 server version 3.0.3 (stable) starting
COMMAND_RECEIVED Received command 'config-set'
DHCPSRV_MT_DISABLED_QUEUE_CONTROL disabling dhcp queue control when multi-threading is enabled.
DHCP4_RESERVATIONS_LOOKUP_FIRST_ENABLED Multi-threading is enabled and host reservations lookup is always performed first.
HOOKS_LIBRARY_CLOSED hooks library /usr/lib/aarch64-linux-gnu/kea/hooks/libdhcp_lease_cmds.so successfully closed
DHCPSRV_CFGMGR_NEW_SUBNET4 a new subnet has been added to configuration: 192.168.10.0/24 with params: t1=1800, t2=3150, valid-lifetime=3600
DHCPSRV_CFGMGR_SOCKET_TYPE_SELECT using socket type raw
DHCPSRV_CFGMGR_ADD_IFACE listening on interface lan0
DHCPSRV_CFGMGR_SOCKET_TYPE_DEFAULT "dhcp-socket-type" not specified , using default socket type raw
COMMAND_ACCEPTOR_START Starting to accept connections via unix domain socket bound to /run/kea/kea4-ctrl-socket
LEASE_CMDS_INIT_OK loading Lease Commands hooks library successful
HOOKS_LIBRARY_LOADED hooks library /usr/lib/aarch64-linux-gnu/kea/hooks/libdhcp_lease_cmds.so successfully loaded
DHCPSRV_LEASE_MGR_BACKENDS_REGISTERED the following lease backend types are available: memfile
HOSTS_BACKENDS_REGISTERED the following host backend types are available:
DHCPSRV_FORENSIC_BACKENDS_REGISTERED the following forensic backend types are available:
CONFIG_BACKENDS_REGISTERED the following config backend types are available:
DHCP4_CONFIG_COMPLETE DHCPv4 server has completed configuration: added IPv4 subnets: 1; DDNS: disabled
DHCPSRV_MEMFILE_DB opening memory file lease database: lfc-interval=3600 type=memfile universe=4
DHCPSRV_MEMFILE_LEASE_FILE_LOAD loading leases from file /var/lib/kea/kea-leases4.csv
DHCPSRV_MEMFILE_EXTRACT_EXTENDED_INFO4 extracting extended info saw 0 leases, extended info sanity checks modified 0 / updated 0 leases and 0 leases have relay or remote id
DHCPSRV_MEMFILE_LFC_SETUP setting up the Lease File Cleanup interval to 3600 sec
DHCPSRV_CFGMGR_USE_ALLOCATOR using the iterative allocator for V4 leases in subnet 192.168.10.0/24
DHCP4_MULTI_THREADING_INFO enabled: yes, number of threads: 4, queue size: 64
DHCP4_STARTED Kea DHCPv4 server version 3.0.3 started
```

The server runs as `_kea`, with **`-c`**, the configuration file. Its log, in order:

- systemd's own line, **`ConfigurationDirectory 'kea' already exists but the mode is different`**: the unit asks for `/etc/kea` with mode `755`, and the package made it `750`. systemd leaves it as it is, and says so each start. It is harmless.
- **`DHCP4_STARTING`**, Kea 3.0.3, and **`config-set`**: Kea loads its file by sending itself the command that the control socket also takes.
- the same lines as `kea-dhcp4 -t`, then the socket, open at `/run/kea/kea4-ctrl-socket`, and the hook library, loaded.
- the lease file, loaded, empty; the cleanup set for every 3600 seconds.
- the **iterative allocator**: Kea lends a pool's addresses in order, from the first. `"allocator": "random"` lends them at random.
- **multi-threading**: four threads take packets at once.

How it listens:

```console runnable
$ sudo ss -Hulpn "sport = :67"; sudo ss -H -0 -p | grep kea
UNCONN 0      0      192.168.10.1:67 0.0.0.0:* users:(("kea-dhcp4",pid=251,fd=16))
p_raw 0      0         *:lan0  * users:(("kea-dhcp4",pid=251,fd=17))
```

Two sockets. A UDP socket on `192.168.10.1:67`, `lan0`'s address, for messages sent to the server's address: renewals, releases, relayed messages. And **`p_raw`**, a packet socket on `lan0`, which **`-0`** lists: the raw socket of `kea-dhcp4 -t`'s lines, for the broadcasts from clients with no address, and for replies to them, as *How DHCP works* said of `dhclient`. `"dhcp-socket-type": "udp"` makes Kea use UDP only: enough for a server that hears only relays, and not for clients on its own LAN.

## Leases

`pc1` and `pc2` ask:

```console runnable
$ sudo ip netns exec pc1 dhclient -v enp1s0 2>&1 | grep -E "^DHCP|bound"
DHCPDISCOVER on enp1s0 to 255.255.255.255 port 67 interval 3 (xid=0xa87ff85a)
DHCPOFFER of 192.168.10.10 from 192.168.10.1
DHCPREQUEST for 192.168.10.10 on enp1s0 to 255.255.255.255 port 67 (xid=0x5af87fa8)
DHCPACK of 192.168.10.10 from 192.168.10.1 (xid=0xa87ff85a)
bound to 192.168.10.10 -- renewal in 1457 seconds.

$ sudo ip netns exec pc2 dhcpcd -4 enp2s0 2>&1 | grep -E "offered|leased"
enp2s0: offered 192.168.10.100 from 192.168.10.1
enp2s0: leased 192.168.10.100 for 3600 seconds
```

`pc1` has its reservation, `192.168.10.10`; `pc2`, with no reservation, the pool's first address. What Kea logged for `pc1`:

```console runnable
$ sudo journalctl -u kea-dhcp4-server -o cat | grep 52:54:00:00:10:01 | sed "s/^.*\] //"
DHCP4_QUERY_LABEL received query: [hwtype=1 52:54:00:00:10:01], cid=[no info], tid=0xa87ff85a
DHCP4_PACKET_RECEIVED [hwtype=1 52:54:00:00:10:01], cid=[no info], tid=0xa87ff85a: DHCPDISCOVER (type 1) received from 0.0.0.0 to 255.255.255.255 on interface lan0
DHCP4_LEASE_OFFER [hwtype=1 52:54:00:00:10:01], cid=[no info], tid=0xa87ff85a: lease 192.168.10.10 will be offered
DHCP4_PACKET_SEND [hwtype=1 52:54:00:00:10:01], cid=[no info], tid=0xa87ff85a: trying to send packet DHCPOFFER (type 2) from 192.168.10.1:67 to 192.168.10.10:68 on interface lan0
DHCP4_QUERY_LABEL received query: [hwtype=1 52:54:00:00:10:01], cid=[no info], tid=0xa87ff85a
DHCP4_PACKET_RECEIVED [hwtype=1 52:54:00:00:10:01], cid=[no info], tid=0xa87ff85a: DHCPREQUEST (type 3) received from 0.0.0.0 to 255.255.255.255 on interface lan0
DHCP4_LEASE_ALLOC [hwtype=1 52:54:00:00:10:01], cid=[no info], tid=0xa87ff85a: lease 192.168.10.10 has been allocated for 3600 seconds
DHCP4_PACKET_SEND [hwtype=1 52:54:00:00:10:01], cid=[no info], tid=0xa87ff85a: trying to send packet DHCPACK (type 5) from 192.168.10.1:67 to 192.168.10.10:68 on interface lan0
```

Four lines for each message that came in. **`QUERY_LABEL`** names the client: its MAC, with hardware type 1, Ethernet; its client ID, **`cid`**, which `dhclient` did not send; and the xid, **`tid`**. **`PACKET_RECEIVED`** says what came, from where, on which interface. **`LEASE_OFFER`** and **`LEASE_ALLOC`** say what Kea decided, and **`PACKET_SEND`** what it sent back. A MAC, or an xid, is how to find one client's exchanges in a busy server's log.

Kea's files:

```console runnable
$ sudo ls -l /var/lib/kea /run/kea
/run/kea:
total 4
-rw-r----- 1 _kea _kea 4 Oct 31 17:11 kea-dhcp4.kea-dhcp4.pid
srwxrwx--- 1 _kea _kea 0 Oct 31 17:11 kea4-ctrl-socket
-rw------- 1 _kea _kea 0 Oct 31 17:11 kea4-ctrl-socket.lock

/var/lib/kea:
total 4
-rw-r----- 1 _kea _kea 284 Oct 31 17:11 kea-leases4.csv

$ sudo cat /var/lib/kea/kea-leases4.csv | cut -d, -f 1-6,9,10 | column -s, -t
address         hwaddr             client_id                                     valid_lifetime  expire      subnet_id  hostname  state
192.168.10.10   52:54:00:00:10:01                                                3600            1793470298  1          pc1       0
192.168.10.100  52:54:00:00:10:02  ff:00:00:10:02:00:03:00:01:52:54:00:00:10:02  3600            1793470298  1          pc2       0
```

The socket, **`s`** at the start of its mode, and the lease file, a row per change. **`cut -f 1-6,9,10`** keeps the columns worth reading, and **`column -s, -t`** lines them up:

| Column | What it holds |
| --- | --- |
| `address` | the address lent |
| `hwaddr` | the client's MAC |
| `client_id` | its client ID, option 61, when it sent one |
| `valid_lifetime` | the lease's length, in seconds; 0 for a lease that is gone |
| `expire` | when it ends, in seconds since 1970: `date -d @1793470298` |
| `subnet_id` | the `id` of its subnet |
| `hostname` | the name the client sent |
| `state` | 0 in use, 1 declined, 2 expired and reclaimed, 3 released |

The columns `cut` left out are `fqdn_fwd` and `fqdn_rev`, whether Kea updated DNS for the lease, which *Dynamic updates and views* did with BIND; `user_context`, notes for the lease; and `pool_id`.

## The control socket

Kea takes commands on its socket, as JSON, and answers in JSON. **`socat`** connects its standard input and output to the socket, and **`jq`** prints the answer:

```console runnable
$ echo "{ \"command\": \"list-commands\" }" | sudo socat - UNIX-CONNECT:/run/kea/kea4-ctrl-socket | jq -c ".arguments"
["build-report","config-backend-pull","config-get","config-hash-get","config-reload","config-set","config-test","config-write","dhcp-disable","dhcp-enable","lease4-add","lease4-del","lease4-get","lease4-get-all","lease4-get-by-client-id","lease4-get-by-hostname","lease4-get-by-hw-address","lease4-get-page","lease4-resend-ddns","lease4-update","lease4-wipe","lease4-write","lease6-add","lease6-bulk-apply","lease6-del","lease6-get","lease6-get-all","lease6-get-by-duid","lease6-get-by-hostname","lease6-get-page","lease6-resend-ddns","lease6-update","lease6-wipe","lease6-write","leases-reclaim","list-commands","server-tag-get","shutdown","statistic-get","statistic-get-all","statistic-remove","statistic-remove-all","statistic-reset","statistic-reset-all","statistic-sample-age-set","statistic-sample-age-set-all","statistic-sample-count-set","statistic-sample-count-set-all","status-get","subnet4-select-test","subnet4o6-select-test","version-get"]
```

**`list-commands`** lists what this server takes. Most are Kea's own; the `lease4-` and `lease6-` commands are the hook library's. **`-c`** prints `jq`'s answer on one line. The leases, as the server holds them:

```console runnable
$ echo "{ \"command\": \"lease4-get-all\" }" | sudo socat - UNIX-CONNECT:/run/kea/kea4-ctrl-socket | jq
{
  "arguments": {
    "leases": [
      {
        "cltt": 1793466698,
        "fqdn-fwd": false,
        "fqdn-rev": false,
        "hostname": "pc1",
        "hw-address": "52:54:00:00:10:01",
        "ip-address": "192.168.10.10",
        "state": 0,
        "subnet-id": 1,
        "valid-lft": 3600
      },
      {
        "client-id": "ff:00:00:10:02:00:03:00:01:52:54:00:00:10:02",
        "cltt": 1793466698,
        "fqdn-fwd": false,
        "fqdn-rev": false,
        "hostname": "pc2",
        "hw-address": "52:54:00:00:10:02",
        "ip-address": "192.168.10.100",
        "state": 0,
        "subnet-id": 1,
        "valid-lft": 3600
      }
    ]
  },
  "result": 0,
  "text": "2 IPv4 lease(s) found."
}
```

Every answer has a **`result`**, 0 for success, a **`text`**, and its **`arguments`**. **`cltt`** is the client's last transaction time, when the lease last started; it plus `valid-lft` is the file's `expire`. How many addresses the subnet has lent, and when that changed:

```console runnable
$ echo "{ \"command\": \"statistic-get\", \"arguments\": { \"name\": \"subnet[1].assigned-addresses\" } }" | sudo socat - UNIX-CONNECT:/run/kea/kea4-ctrl-socket | jq -c
{"arguments":{"subnet[1].assigned-addresses":[[2,"2026-10-31 17:11:38.368316"],[1,"2026-10-31 17:11:38.190408"],[0,"2026-10-31 17:11:37.172601"]]},"result":0}
```

Two now, newest first; `statistic-get-all` lists every statistic, among them `subnet[1].total-addresses`, the pool's size, and `pkt4-received`. **`config-get`** returns the configuration the server runs with, the defaults filled in. A few that *How DHCP works* met:

```console runnable
$ echo "{ \"command\": \"config-get\" }" | sudo socat - UNIX-CONNECT:/run/kea/kea4-ctrl-socket | jq ".arguments.Dhcp4 | {\"decline-probation-period\", authoritative, \"match-client-id\", \"t1-percent\", \"t2-percent\", \"dhcp-socket-type\": .\"interfaces-config\".\"dhcp-socket-type\"}"
{
  "decline-probation-period": 86400,
  "authoritative": false,
  "match-client-id": true,
  "t1-percent": 0.5,
  "t2-percent": 0.875,
  "dhcp-socket-type": null
}
```

A declined address waits a day; Kea is not **authoritative**, so it does not NAK clients it knows nothing of; with **`match-client-id`**, a client that sends a client ID is known by it before its MAC; **`t1-percent`** and **`t2-percent`** set T1 and T2 when `renew-timer` and `rebind-timer` are not; and no socket type is set, so raw, the default. `jq`'s **`{"name", …}`** keeps the named keys of an object, and `"key": .path` takes one from deeper in.

## Changing the configuration

`pc2` gets a reservation too, added to the file:

```console runnable
$ sudo sed -i 's|"hostname": "pc1" }|"hostname": "pc1" },\n                { "hw-address": "52:54:00:00:10:02", "ip-address": "192.168.10.20", "hostname": "pc2" }|' /etc/kea/kea-dhcp4.conf

$ sudo grep -A 3 "\"reservations\"" /etc/kea/kea-dhcp4.conf
            "reservations": [
                { "hw-address": "52:54:00:00:10:01", "ip-address": "192.168.10.10", "hostname": "pc1" },
                { "hw-address": "52:54:00:00:10:02", "ip-address": "192.168.10.20", "hostname": "pc2" }
            ]
```

Kea reads its file when it starts. **`config-reload`** makes it read the file again, without a restart: its leases stay in memory, and nothing it is doing is cut off. A file that fails leaves the running configuration as it was.

```console runnable
$ echo "{ \"command\": \"config-reload\" }" | sudo socat - UNIX-CONNECT:/run/kea/kea4-ctrl-socket | jq -c
{"arguments":{"hash":"709AD7897DD66385C9B4E0A6E4FAD3617EEF7FF6A7D34E8939611A7215BC962E"},"result":0,"text":"Configuration successful."}
```

`pc2` keeps `.100` until it next talks to the server, at T1. **`dhcpcd -n`** makes it rebind now:

```console runnable
$ sudo ip netns exec pc2 dhcpcd -4 -n enp2s0; sleep 8; sudo ip -n pc2 -br -4 addr show enp2s0
sending signal HUP to pid 311
enp2s0@if14      UP             192.168.10.20/24

$ sudo journalctl -u kea-dhcp4-server -o cat | grep -E "(LEASE_OFFER|LEASE_ALLOC) \[hwtype=1 52:54:00:00:10:02" | sed "s/^.*\] //" | tail -n 2
DHCP4_LEASE_OFFER [hwtype=1 52:54:00:00:10:02], cid=[ff:00:00:10:02:00:03:00:01:52:54:00:00:10:02], tid=0x93baad0f: lease 192.168.10.20 will be offered
DHCP4_LEASE_ALLOC [hwtype=1 52:54:00:00:10:02], cid=[ff:00:00:10:02:00:03:00:01:52:54:00:00:10:02], tid=0x93baad0f: lease 192.168.10.20 has been allocated for 3600 seconds
```

The running `dhcpcd` got the signal **HUP**, and asked again. An offer means a DISCOVER: `pc2` started over, and Kea gave a client with a reservation its reserved address. The server's leases, and its file:

```console runnable
$ echo "{ \"command\": \"lease4-get-all\" }" | sudo socat - UNIX-CONNECT:/run/kea/kea4-ctrl-socket | jq -r ".arguments.leases[] | [.\"ip-address\", .\"hw-address\", .hostname, .state, .\"valid-lft\"] | @tsv"
192.168.10.10	52:54:00:00:10:01	pc1	0	3600
192.168.10.20	52:54:00:00:10:02	pc2	0	3600

$ sudo cat /var/lib/kea/kea-leases4.csv | cut -d, -f 1-6,9,10 | column -s, -t
address         hwaddr             client_id                                     valid_lifetime  expire      subnet_id  hostname  state
192.168.10.10   52:54:00:00:10:01                                                3600            1793470298  1          pc1       0
192.168.10.100  52:54:00:00:10:02  ff:00:00:10:02:00:03:00:01:52:54:00:00:10:02  3600            1793470298  1          pc2       0
192.168.10.20   52:54:00:00:10:02  ff:00:00:10:02:00:03:00:01:52:54:00:00:10:02  3600            1793470303  1          pc2       0
192.168.10.100  52:54:00:00:10:02  ff:00:00:10:02:00:03:00:01:52:54:00:00:10:02  0               1793466698  1          pc2       0
```

**`@tsv`** prints each array as a line of tab-separated values. Two leases in memory, four rows in the file: `.100`'s last row, with a lifetime of **0**, says that lease is gone. A lease ended by the server, not released by the client, keeps state 0.

**`lease4-del`** ends a lease by hand, as when a machine is gone for good and its address is needed:

```console runnable
$ echo "{ \"command\": \"lease4-del\", \"arguments\": { \"ip-address\": \"192.168.10.20\" } }" | sudo socat - UNIX-CONNECT:/run/kea/kea4-ctrl-socket | jq -c
{"result":0,"text":"IPv4 lease deleted."}

$ sudo tail -n 1 /var/lib/kea/kea-leases4.csv
192.168.10.20,52:54:00:00:10:02,ff:00:00:10:02:00:03:00:01:52:54:00:00:10:02,0,1793466703,1,0,0,pc2,0,,0
```

Kea told nobody: `pc2` still has the address, and will ask for it again at T1. Deleting a lease is for clients that are gone.

## Cleaning the lease file

A file that only grows would one day fill the disk, and take ever longer to load. Every **`lfc-interval`** seconds, Kea runs **`kea-lfc`**, the lease file cleanup, which keeps only each address's last row, and only for leases still in use. Set to 10 seconds, and reloaded:

```console runnable
$ sudo sed -i 's/"lfc-interval": 3600/"lfc-interval": 10/' /etc/kea/kea-dhcp4.conf

$ echo "{ \"command\": \"config-reload\" }" | sudo socat - UNIX-CONNECT:/run/kea/kea4-ctrl-socket | jq -c ".text"; sleep 12; sudo ls -l /var/lib/kea
"Configuration successful."
total 8
-rw-r----- 1 _kea _kea 111 Oct 31 17:12 kea-leases4.csv
-rw-r----- 1 _kea _kea 175 Oct 31 17:12 kea-leases4.csv.2

$ sudo cat /var/lib/kea/kea-leases4.csv.2 | cut -d, -f 1-6,9,10 | column -s, -t; sudo cat /var/lib/kea/kea-leases4.csv
address        hwaddr             client_id  valid_lifetime  expire      subnet_id  hostname  state
192.168.10.10  52:54:00:00:10:01             3600            1793470298  1          pc1       0
address,hwaddr,client_id,valid_lifetime,expire,subnet_id,fqdn_fwd,fqdn_rev,hostname,state,user_context,pool_id

$ sudo journalctl -u kea-dhcp4-server -o cat | grep -i lfc | sed "s/^.*\] //" | tail -n 3
LFC_WRITE_STATS Leases: 1, attempts: 1, errors: 0.
LFC_ROTATING LFC rotating files
LFC_TERMINATE LFC finished processing
```

The cleanup moved the file aside, as **`.1`**, for itself, and Kea went on writing to a new, empty `kea-leases4.csv`. It wrote what was left of `.1` into **`.2`**, one lease, `pc1`'s, and removed `.1`. The leases are now `.2` and the new file together: Kea, starting, reads `.2`, then `.1` if a cleanup was cut off, then `kea-leases4.csv`, and the last row for an address wins. To read every lease in use, ask the server, `lease4-get-all`, rather than the files.

## The same in dhcpd.conf

Kea is stopped, and the clients give their leases back:

```console runnable
$ sudo systemctl stop kea-dhcp4-server; sudo ip netns exec pc1 dhclient -r; sudo ip netns exec pc2 dhcpcd -4 -k enp2s0 >/dev/null 2>&1; echo done
Killed old client process
done
```

`dhcpd` comes in the package **`isc-dhcp-server`**, whose unit has the same name. Which interfaces it serves is in **`/etc/default/isc-dhcp-server`**, and how the unit uses that is in the unit:

```console runnable
$ systemctl is-enabled isc-dhcp-server; grep -v "^#" /etc/default/isc-dhcp-server | grep .
disabled
INTERFACESv4=""
INTERFACESv6=""

$ systemctl cat isc-dhcp-server | sed -n "/ExecStart/,/^$/p"
ExecStart=/bin/sh -ec '\
    CONFIG_FILE=/etc/dhcp/dhcpd.conf; \
    if [ -f /etc/ltsp/dhcpd.conf ]; then CONFIG_FILE=/etc/ltsp/dhcpd.conf; fi; \
    [ -e /var/lib/dhcp/dhcpd.leases ] || touch /var/lib/dhcp/dhcpd.leases; \
    chown root:dhcpd /var/lib/dhcp /var/lib/dhcp/dhcpd.leases; \
    chmod 775 /var/lib/dhcp ; chmod 664 /var/lib/dhcp/dhcpd.leases; \
    exec dhcpd -user dhcpd -group dhcpd -f -4 -pf /run/dhcp-server/dhcpd.pid -cf $CONFIG_FILE $INTERFACESv4'
```

A small shell script: the configuration is **`/etc/dhcp/dhcpd.conf`**, or LTSP's, for networks of thin clients, if that exists; the lease file **`/var/lib/dhcp/dhcpd.leases`** is made if missing, and given to the group `dhcpd`. Then `dhcpd` itself: **`-user`** and **`-group`**, the user it becomes once it has its sockets; **`-f`**, in the foreground, for systemd; **`-4`**, IPv4; **`-pf`**, its PID file; **`-cf`**, the configuration; and last **`$INTERFACESv4`**, the interfaces, which `EnvironmentFile=` in the unit reads from `/etc/default/isc-dhcp-server`. The packaged `dhcpd.conf`, without its comments:

```console runnable
$ grep -v "^#" /etc/dhcp/dhcpd.conf | grep -c .; grep -v "^#" /etc/dhcp/dhcpd.conf | grep .
5
option domain-name "example.org";
option domain-name-servers ns1.example.org, ns2.example.org;
default-lease-time 600;
max-lease-time 7200;
ddns-update-style none;
```

The Kea file of this lesson, in `dhcpd`'s words:

```console runnable
$ sudo tee /etc/dhcp/dhcpd.conf >/dev/null <<'EOF'
> # ISC dhcpd for lan0: what kea-dhcp4.conf says, in dhcpd's words
> default-lease-time 3600;
> max-lease-time 7200;
> authoritative;
>
> option domain-name "lan.test";
> option domain-name-servers 192.168.10.1;
>
> subnet 192.168.10.0 netmask 255.255.255.0 {
>   range 192.168.10.100 192.168.10.199;
>   option routers 192.168.10.1;
> }
>
> host pc1 {
>   hardware ethernet 52:54:00:00:10:01;
>   fixed-address 192.168.10.10;
> }
> EOF
```

Statements end with **`;`**, and blocks are in braces. Comments start with `#`.

| Kea | `dhcpd.conf` |
| --- | --- |
| `"valid-lifetime": 3600` | `default-lease-time 3600;`: the lease, when the client asks for no length |
| `"max-valid-lifetime"` | `max-lease-time 7200;`: the most a client that asks for a length gets |
| `"authoritative": true` | `authoritative;`: NAK what this server knows to be wrong; `dhcpd`, like Kea, is not by default |
| `"option-data"` at the top | `option` statements outside any block |
| `"subnet4"`: `"subnet": "192.168.10.0/24"` | `subnet 192.168.10.0 netmask 255.255.255.0 { … }`, a mask and not a prefix length |
| `"pools"` | `range FIRST LAST;` |
| the subnet's `"option-data"` | `option` statements inside its block |
| `"reservations"` | `host NAME { hardware ethernet MAC; fixed-address ADDRESS; }` |
| `"renew-timer"`, `"rebind-timer"` | `option dhcp-renewal-time` and `option dhcp-rebinding-time`; without them, the clients take half and seven eighths |
| `"interfaces-config"` | `INTERFACESv4` in `/etc/default/isc-dhcp-server`, or the end of `dhcpd`'s command line |

`dhcpd`'s option names are those of `dhclient.leases` and of the man page **`dhcp-options(5)`**: `routers`, `domain-name-servers`, `domain-name`. **`authoritative;`** is one line more than the Kea file: with it, `dhcpd` NAKs an INIT-REBOOT for an address that does not belong on the subnet even from a client it does not know.

**`dhcpd -t`** checks the file:

```console runnable
$ sudo dhcpd -t -cf /etc/dhcp/dhcpd.conf; echo "exit $?"
Internet Systems Consortium DHCP Server 4.4.3-P1
Copyright 2004-2022 Internet Systems Consortium.
All rights reserved.
For info, please visit https://www.isc.org/software/dhcp/
Config file: /etc/dhcp/dhcpd.conf
Database file: /var/lib/dhcp/dhcpd.leases
PID file: /var/run/dhcpd.pid
exit 0
```

A banner, and the files it would use. The PID file is its default, `/var/run/dhcpd.pid`, where the unit gives `-pf`. With the semicolon after `range` left out:

```console runnable
$ sudo sed -i "s/192.168.10.199;/192.168.10.199/" /etc/dhcp/dhcpd.conf; sudo dhcpd -t -cf /etc/dhcp/dhcpd.conf; echo "exit $?"
Internet Systems Consortium DHCP Server 4.4.3-P1
Copyright 2004-2022 Internet Systems Consortium.
All rights reserved.
For info, please visit https://www.isc.org/software/dhcp/
/etc/dhcp/dhcpd.conf line 11: semicolon expected.
  option
   ^
Configuration file errors encountered -- exiting

If you think you have received this message due to a bug rather
than a configuration issue please read the section on submitting
bugs on either our web page at www.isc.org or in the README file
before submitting a bug.  These pages explain the proper
process and the information we find helpful for debugging.

exiting.
exit 1

$ sudo sed -i "s/192.168.10.199$/192.168.10.199;/" /etc/dhcp/dhcpd.conf; sudo dhcpd -t -cf /etc/dhcp/dhcpd.conf 2>/dev/null; echo "exit $?"
exit 0
```

**`line 11`**, and `option`, the word where it found something other than the semicolon: the mistake is at the end of the statement before, line 10's `range`. The parser only knows a statement has not ended when the next one starts.

## Starting dhcpd

```console runnable
$ sudo systemctl start isc-dhcp-server; sleep 1; systemctl is-active isc-dhcp-server; sudo journalctl -u isc-dhcp-server -o cat | grep -c .
active
58

$ sudo journalctl -t dhcpd -o cat -n 28
Wrote 0 deleted host decls to leases file.
Wrote 0 new dynamic host decls to leases file.
Wrote 0 leases to leases file.

No subnet declaration for pc2 (no IPv4 addresses).
** Ignoring requests on pc2.  If this is not what
   you want, please write a subnet declaration
   in your dhcpd.conf file for the network segment
   to which interface pc2 is attached. **


No subnet declaration for pc1 (no IPv4 addresses).
** Ignoring requests on pc1.  If this is not what
   you want, please write a subnet declaration
   in your dhcpd.conf file for the network segment
   to which interface pc1 is attached. **

Listening on LPF/lan0/52:54:00:00:10:fe/192.168.10.0/24
Sending on   LPF/lan0/52:54:00:00:10:fe/192.168.10.0/24

No subnet declaration for host0 (10.200.1.2).
** Ignoring requests on host0.  If this is not what
   you want, please write a subnet declaration
   in your dhcpd.conf file for the network segment
   to which interface host0 is attached. **

Sending on   Socket/fallback/fallback-net
Server starting service.
```

58 lines: systemd's own, that it started the unit, and `dhcpd`'s, nearly every one twice. While it starts, `dhcpd` writes each line to its standard error as well as to syslog, and the unit's journal gets both; from `Server starting service.` on, to syslog only. **`-t dhcpd`** picks the syslog copies, by the name they were logged under, and with them the lines of the three `dhcpd -t` above; **`-n 28`**, the last 28 lines, keeps this start's, after its banner and its files.

**`INTERFACESv4`** was empty, so `dhcpd` looked at every interface the lab machine has, and served those with an address in a `subnet` it was given: `lan0`, on **LPF**, the packet sockets `dhclient` uses too. It says so about each of the others: `pc1` and `pc2`, `lan0`'s ports, with no address; and `host0`, the lab machine's own link to the outside, with an address in no subnet of the file. A server with an empty `INTERFACESv4` on a machine with two networks would serve both, if its file has both; naming the interface is safer:

```console runnable
$ sudo sed -i "s/^INTERFACESv4=\"\"/INTERFACESv4=\"lan0\"/" /etc/default/isc-dhcp-server; grep ^INTERFACESv4 /etc/default/isc-dhcp-server
INTERFACESv4="lan0"

$ sudo systemctl restart isc-dhcp-server; sleep 1; systemctl is-active isc-dhcp-server; ps -o user,args -C dhcpd
active
USER     COMMAND
dhcpd    dhcpd -user dhcpd -group dhcpd -f -4 -pf /run/dhcp-server/dhcpd.pid -cf /etc/dhcp/dhcpd.conf lan0

$ sudo journalctl -t dhcpd -o cat -n 9
Database file: /var/lib/dhcp/dhcpd.leases
PID file: /run/dhcp-server/dhcpd.pid
Wrote 0 deleted host decls to leases file.
Wrote 0 new dynamic host decls to leases file.
Wrote 0 leases to leases file.
Listening on LPF/lan0/52:54:00:00:10:fe/192.168.10.0/24
Sending on   LPF/lan0/52:54:00:00:10:fe/192.168.10.0/24
Sending on   Socket/fallback/fallback-net
Server starting service.
```

`lan0` at the end of the command line, and no more complaints. **`Wrote 0 leases`**: `dhcpd`, starting, writes its lease file anew from what it read.

## dhcpd's leases and log

```console runnable
$ sudo ip netns exec pc2 dhcpcd -4 enp2s0 2>&1 | grep -E "offered|leased"; sudo ip netns exec pc1 dhclient -v enp1s0 2>&1 | grep -E "^DHCP|bound"
enp2s0: offered 192.168.10.100 from 192.168.10.1
enp2s0: leased 192.168.10.100 for 3600 seconds
DHCPDISCOVER on enp1s0 to 255.255.255.255 port 67 interval 3 (xid=0x28f4b30e)
DHCPOFFER of 192.168.10.10 from 192.168.10.1
DHCPREQUEST for 192.168.10.10 on enp1s0 to 255.255.255.255 port 67 (xid=0xeb3f428)
DHCPACK of 192.168.10.10 from 192.168.10.1 (xid=0x28f4b30e)
bound to 192.168.10.10 -- renewal in 1624 seconds.

$ sudo journalctl -u isc-dhcp-server -o cat | grep -E "^DHCP"
DHCPDISCOVER from 52:54:00:00:10:02 via lan0
DHCPOFFER on 192.168.10.100 to 52:54:00:00:10:02 (pc2) via lan0
DHCPREQUEST for 192.168.10.100 (192.168.10.1) from 52:54:00:00:10:02 (pc2) via lan0
DHCPACK on 192.168.10.100 to 52:54:00:00:10:02 (pc2) via lan0
DHCPDISCOVER from 52:54:00:00:10:01 via lan0
DHCPOFFER on 192.168.10.10 to 52:54:00:00:10:01 via lan0
DHCPREQUEST for 192.168.10.10 (192.168.10.1) from 52:54:00:00:10:01 via lan0
DHCPACK on 192.168.10.10 to 52:54:00:00:10:01 via lan0
```

The same answers as Kea's. `dhclient` renews after 1624 seconds, before half the hour, as with Kea. `dhcpd`'s log has one line a message, which is what LPI means by *DHCP log messages in syslog or the systemd journal*: the message, the address, the MAC, the client's name in parentheses when it sent one, and **`via lan0`**, the interface, or the relay, it came through. In the REQUEST's line, **`(192.168.10.1)`** is the server whose offer was taken. On a machine with rsyslog, the same lines go to `/var/log/syslog`. The lines the rest of a lease's life writes, from another run on this LAN with a range of two addresses:

| Line | What it says |
| --- | --- |
| `DHCPREQUEST for 192.168.10.100 from 52:54:00:00:10:01 (pc1) via lan0` | no server in parentheses: a renewal, or an INIT-REBOOT |
| `DHCPRELEASE of 192.168.10.101 from 52:54:00:00:10:02 (pc2) via lan0 (found)` | a release, of a lease `dhcpd` knew |
| `DHCPREQUEST for 192.168.99.7 from 52:54:00:00:10:01 via lan0: wrong network.` | an INIT-REBOOT for an address of another network; the next line is `DHCPNAK on 192.168.99.7 to 52:54:00:00:10:01 via lan0` |
| `DHCPINFORM from 192.168.10.50 via lan0` | an INFORM, answered with `DHCPACK to 192.168.10.50 (52:54:00:00:10:02) via lan0` |
| `Abandoning IP address 192.168.10.100: pinged before offer` | `dhcpd` pings an address before it offers it, and something answered; it marks the address **abandoned** and offers the next |
| `Reclaiming abandoned lease 192.168.10.100.` | with no free address left, `dhcpd` lends an abandoned one again |

The ping is **`ping-check`**, on unless `dhcpd.conf` says `ping-check false;`: it waits a second for an answer before each offer of an address it has not lent before. A machine set by hand inside the range costs that address, as `dhcpcd`'s probe did for Kea in *How DHCP works*, but the server finds out first and no DECLINE is needed.

The lease file:

```console runnable
$ sudo cat /var/lib/dhcp/dhcpd.leases
# The format of this file is documented in the dhcpd.leases(5) manual page.
# This lease file was written by isc-dhcp-4.4.3-P1

# authoring-byte-order entry is generated, DO NOT DELETE
authoring-byte-order little-endian;

server-duid "\000\001\000\0012x\335\346RT\000\000\020\376";

lease 192.168.10.100 {
  starts 6 2026/10/31 17:12:09;
  ends 6 2026/10/31 18:12:09;
  cltt 6 2026/10/31 17:12:09;
  binding state active;
  next binding state free;
  rewind binding state free;
  hardware ethernet 52:54:00:00:10:02;
  uid "\377\000\000\020\002\000\003\000\001RT\000\000\020\002";
  client-hostname "pc2";
}
```

Like Kea's, a journal: `dhcpd` adds a `lease` block for each change, and the last one for an address counts. Now and then it writes the file anew with only the last blocks, and keeps the old one as **`dhcpd.leases~`**. A block's lines:

- **`starts`**, **`ends`** and **`cltt`**, the client's last transaction time: the weekday, 6 for Saturday, then the date and time, in UTC.
- **`binding state active`**: in use. **`next binding state free`**: what it becomes when it ends. **`rewind binding state`** is for two servers sharing leases in failover.
- **`hardware ethernet`**, the MAC; **`uid`**, the client ID, with the bytes that are not printable in octal: `\377` is `0xff`, and `RT` is `0x52 0x54`, the start of the MAC inside the DUID; **`client-hostname`**, the name it sent.
- **`server-duid`**, at the top, is the server's DUID, for DHCPv6.

There is no block for `pc1`: an address given with **`fixed-address`** is no lease to `dhcpd`, and it keeps no record of it. **`dhcp-lease-list`**, from the package, prints the active leases:

```console runnable
$ sudo dhcp-lease-list
To get manufacturer names please download http://standards-oui.ieee.org/oui.txt to /usr/local/etc/oui.txt
Reading leases from /var/lib/dhcp/dhcpd.leases
Processing: 100% completeMAC                IP              hostname       valid until         manufacturer
===============================================================================================
52:54:00:00:10:02  192.168.10.100  pc2            2026-10-31 18:12:09 -NA-

$ sudo systemctl stop isc-dhcp-server; ls -l /var/lib/dhcp
total 12
-rw-r--r-- 1 root  root  910 Oct 31 17:12 dhclient.leases
-rw-r--r-- 1 dhcpd dhcpd 608 Oct 31 17:12 dhcpd.leases
-rw-rw-r-- 1 root  dhcpd 283 Oct 31 17:12 dhcpd.leases~
```

With IEEE's list of MAC prefixes, it would name each NIC's maker; without, `-NA-`. `/var/lib/dhcp` holds the clients' leases and the server's together: `dhclient.leases` is `pc1`'s.

```mistakes
- **Editing `kea-dhcp4.conf` and expecting Kea to notice.** It reads the file when it starts. `config-reload` on its socket, or a restart, applies a change; `kea-dhcp4 -t` first, as a file that fails `config-reload` leaves the old configuration running.
- **Reading `kea-leases4.csv` as a list of leases.** It is a list of changes: an address has a row for each, and the last row counts. After a cleanup, the leases are in `.2` and the file together. `lease4-get-all` asks the server.
- **A Kea option name from `dhcpd.conf` or from habit.** `router` is not `routers`; Kea refuses to start, and `kea-dhcp4 -t` names the option and its line.
- **Looking for a `dhcpd` syntax error on the line it names.** `semicolon expected` at line 11 is a statement on line 10 that never ended.
- **An empty `INTERFACESv4`.** `dhcpd` serves every interface with an address in one of its subnets. Name the interfaces.
- **A machine set by hand inside `dhcpd`'s range.** `dhcpd` pings the address before offering it, abandons it, and logs `pinged before offer`; the address is lost until the range runs out.
- **Looking for a reserved client in `dhcpd.leases`.** A `fixed-address` host gets no lease block; `dhcpd`'s log shows its DISCOVER and ACK.
- **Deleting a lease to move a client.** `lease4-del` tells only the server; the client keeps the address and asks for it at T1. Change the reservation, reload, and have the client renew.
```

```quiz
id: ads-reload
question: "You add a reservation to `/etc/kea/kea-dhcp4.conf` while Kea runs. What makes Kea use it?"
options:
  - text: "Sending `config-reload` to its control socket, or restarting it"
    correct: true
  - "Nothing: Kea watches its file and rereads it when it changes"
  - "`kea-dhcp4 -t /etc/kea/kea-dhcp4.conf`"
  - "The next client that asks"
explain: "Kea reads its file when it starts. `config-reload` reads it again without a restart, keeping the leases; `kea-dhcp4 -t` only checks a file."
```

```quiz
id: ads-csv
question: "`kea-leases4.csv` has three rows for `192.168.10.100`. Which one is the lease as it stands?"
options:
  - text: "The last one"
    correct: true
  - "The first one"
  - "The one with the latest `expire`"
  - "The one with `state` 0"
explain: "The memfile backend only ever adds rows, one per change; a lifetime of 0 in the last row means the lease is gone. The cleanup, `kea-lfc`, keeps only the last row of each lease still in use."
```

```quiz
id: ads-reservation
question: "Kea's pool is `192.168.10.100 - 192.168.10.199`, and a reservation gives `pc1` `192.168.10.10`. What does `pc1` get?"
options:
  - text: "`192.168.10.10`: a reservation may be outside the pool, as long as it is in the subnet"
    correct: true
  - "Nothing: `kea-dhcp4 -t` refuses an address outside the pool"
  - "The pool's first free address, as `.10` is not in the pool"
  - "`192.168.10.10` for this lease, and an address from the pool at its renewal"
explain: "The pool is for clients with no reservation. Kea refuses a reservation outside the subnet, as `kea-dhcp4 -t` showed with `192.168.20.10`, not outside the pool."
```

```quiz
id: ads-semicolon
question: "`dhcpd -t` says `/etc/dhcp/dhcpd.conf line 11: semicolon expected.` Where is the mistake most likely?"
options:
  - text: "At the end of the statement before line 11"
    correct: true
  - "At the start of line 11"
  - "In the last line of the file"
  - "In `/etc/default/isc-dhcp-server`, line 11"
explain: "The parser finds that a statement has not ended only when it reads the next word, and names the line of that word."
```

```quiz
id: ads-translate
question: "Which line in `dhcpd.conf` does what Kea's `\"pools\": [ { \"pool\": \"192.168.10.100 - 192.168.10.199\" } ]` does?"
options:
  - text: "`range 192.168.10.100 192.168.10.199;`, inside the subnet's block"
    correct: true
  - "`pool 192.168.10.100 - 192.168.10.199;`"
  - "`fixed-address 192.168.10.100 192.168.10.199;`"
  - "`subnet 192.168.10.100 netmask 255.255.255.0;`"
explain: "`dhcpd.conf` has a `pool { }` block too, for ranges with rules of their own, but the addresses in it are still given with `range`."
```

```task
id: ads-reserve
title: Always the same address
goal: |
  In the lab machine, Kea serves `lan0`, and `pc2` has an address from its pool. `pc2` is becoming a printer, and must always get `192.168.10.20`. Make Kea promise it that address, in its configuration file, without restarting Kea, and get `pc2` onto it.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dhcp-lab lan'
  lab run 'cat > /etc/kea/kea-dhcp4.conf' <<'EOF'
  {
  "Dhcp4": {
      "interfaces-config": { "interfaces": [ "lan0" ] },
      "control-socket": { "socket-type": "unix", "socket-name": "kea4-ctrl-socket" },
      "lease-database": { "type": "memfile" },
      "valid-lifetime": 3600,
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
  lab run 'systemctl start kea-dhcp4-server; ip netns exec pc2 dhcpcd -4 enp2s0' >/dev/null 2>&1
hints:
  - 'A reservation is an object in the subnet''s `"reservations"` list, with `"hw-address"` and `"ip-address"`; `pc2`''s MAC is `52:54:00:00:10:02`.'
  - '`echo "{ \"command\": \"config-reload\" }" | sudo socat - UNIX-CONNECT:/run/kea/kea4-ctrl-socket` makes Kea read its file again.'
  - '`pc2` asks again at T1; `sudo ip netns exec pc2 dhcpcd -4 -n enp2s0` makes it ask now.'
checks:
  - name: the configuration file has the reservation, and is valid
    run: |
      lab run 'kea-dhcp4 -t /etc/kea/kea-dhcp4.conf >/dev/null 2>&1 && grep -q "52:54:00:00:10:02" /etc/kea/kea-dhcp4.conf && grep -q "192.168.10.20" /etc/kea/kea-dhcp4.conf && echo "in the file"'
    expect: in the file
  - name: the running Kea has the reservation
    run: |
      lab run 'echo "{ \"command\": \"config-get\" }" | socat - UNIX-CONNECT:/run/kea/kea4-ctrl-socket | jq -r ".arguments.Dhcp4.subnet4[].reservations[] | select(.\"hw-address\" == \"52:54:00:00:10:02\") | .\"ip-address\""'
    expect: 192.168.10.20
  - name: pc2 has 192.168.10.20
    run: |
      lab run 'i=0; until ip -n pc2 -4 -br addr show enp2s0 | grep -q "192.168.10.20/" || [ $i -ge 20 ]; do i=$((i+1)); sleep 0.5; done; ip -n pc2 -4 -br addr show enp2s0' | grep -o '192\.168\.10\.20/24'
    expect: 192.168.10.20/24
  - name: Kea was not restarted
    run: |
      lab run 'journalctl -u kea-dhcp4-server -b -o cat | grep -c DHCP4_STARTING'
    expect: "1"
solution: |
  lab run 'sed -i "s|\"192.168.10.10\" }|\"192.168.10.10\" }, { \"hw-address\": \"52:54:00:00:10:02\", \"ip-address\": \"192.168.10.20\" }|" /etc/kea/kea-dhcp4.conf'
  lab run 'echo "{ \"command\": \"config-reload\" }" | socat - UNIX-CONNECT:/run/kea/kea4-ctrl-socket'
  lab run 'ip netns exec pc2 dhcpcd -4 -n enp2s0'
```

```task
id: ads-broken
title: Kea will not start
goal: |
  In the lab machine, Kea's DHCPv4 server fails to start. Find out why and fix its configuration, keeping everything it means to say: `pc1` is meant to get `192.168.10.10`, with `192.168.10.1` as its router. Start Kea, and get `pc1` its lease.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dhcp-lab lan'
  lab run 'cat > /etc/kea/kea-dhcp4.conf' <<'EOF'
  {
  "Dhcp4": {
      "interfaces-config": { "interfaces": [ "lan0" ] },
      "lease-database": { "type": "memfile" },
      "valid-lifetime": 3600,
      "subnet4": [
          {
              "id": 1,
              "subnet": "192.168.10.0/24",
              "pools": [ { "pool": "192.168.10.100 - 192.168.10.199" } ],
              "option-data": [ { "name": "router", "data": "192.168.10.1" } ],
              "reservations": [ { "hw-address": "52:54:00:00:10:01", "ip-address": "192.168.11.10" } ]
          }
      ]
  }
  }
  EOF
  lab run 'systemctl start kea-dhcp4-server' >/dev/null 2>&1 || true
hints:
  - '`sudo kea-dhcp4 -t /etc/kea/kea-dhcp4.conf` names the first mistake, with its line; there may be more than one.'
  - 'Kea''s name for the router option is `routers`. A reservation must be inside its subnet.'
  - 'After a fix, `sudo systemctl start kea-dhcp4-server`, then `sudo ip netns exec pc1 dhclient -v enp1s0`.'
checks:
  - name: Kea runs
    run: |
      lab run 'systemctl is-active kea-dhcp4-server'
    expect: active
  - name: pc1 has 192.168.10.10
    run: |
      lab run 'ip -n pc1 -4 -br addr show enp1s0' | grep -o '192\.168\.10\.10/24'
    expect: 192.168.10.10/24
  - name: pc1 routes through 192.168.10.1
    run: |
      lab run 'ip -n pc1 -4 route show default' | grep -o 'default via 192\.168\.10\.1 '
    expect: "default via 192.168.10.1 "
solution: |
  lab run 'sed -i "s/192.168.11.10/192.168.10.10/; s/\"router\"/\"routers\"/" /etc/kea/kea-dhcp4.conf; systemctl start kea-dhcp4-server; ip netns exec pc1 dhclient enp1s0 >/dev/null 2>&1'
```

```task
id: ads-dhcpd
title: Back to dhcpd
goal: |
  The lab machine is to serve `lan0` with ISC `dhcpd` in place of Kea. Kea's configuration, in `/etc/kea/kea-dhcp4.conf`, says what to serve; Kea is stopped. Serve the same with `isc-dhcp-server`, on `lan0` only, and so that it starts at boot too. Then get `pc2` a lease from it, and `pc1` its reserved address.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/dhcp-lab lan'
  lab run 'cat > /etc/kea/kea-dhcp4.conf' <<'EOF'
  {
  "Dhcp4": {
      "interfaces-config": { "interfaces": [ "lan0" ] },
      "lease-database": { "type": "memfile" },
      "valid-lifetime": 1800,
      "option-data": [
          { "name": "domain-name-servers", "data": "192.168.10.1" },
          { "name": "domain-name", "data": "corp.test" }
      ],
      "subnet4": [
          {
              "id": 1,
              "subnet": "192.168.10.0/24",
              "pools": [ { "pool": "192.168.10.150 - 192.168.10.159" } ],
              "option-data": [ { "name": "routers", "data": "192.168.10.1" } ],
              "reservations": [ { "hw-address": "52:54:00:00:10:01", "ip-address": "192.168.10.10" } ]
          }
      ]
  }
  }
  EOF
hints:
  - '`subnet 192.168.10.0 netmask 255.255.255.0 { range …; option routers …; }`, with the other options and `default-lease-time` outside it.'
  - 'A reservation is a `host` block, with `hardware ethernet` and `fixed-address`. `sudo dhcpd -t -cf /etc/dhcp/dhcpd.conf` checks the file.'
  - '`INTERFACESv4` in `/etc/default/isc-dhcp-server`; `systemctl enable --now` starts the unit and enables it.'
checks:
  - name: isc-dhcp-server is enabled and running
    run: |
      lab run 'systemctl is-enabled isc-dhcp-server; systemctl is-active isc-dhcp-server'
    expect: |
      enabled
      active
  - name: dhcpd serves lan0 only
    run: |
      lab run 'grep "^INTERFACESv4=" /etc/default/isc-dhcp-server' | tr -d '"'
    expect: INTERFACESv4=lan0
  - name: pc2 has an address from the range
    run: |
      lab run 'ip -n pc2 -4 -br addr show enp2s0' | grep -Eo '192\.168\.10\.15[0-9]/24' | head -n 1 | sed 's/.*/an address from the range/'
    expect: an address from the range
  - name: pc2's lease has the lease time and the domain
    run: |
      lab run 'ip netns exec pc2 dhcpcd -4 -U enp2s0' | grep -E '^(dhcp_lease_time|domain_name)=' | sort
    expect: |
      dhcp_lease_time=1800
      domain_name=corp.test
  - name: dhcpd lent pc2 its address
    run: |
      lab run 'grep -q "hardware ethernet 52:54:00:00:10:02;" /var/lib/dhcp/dhcpd.leases && echo "in dhcpd.leases"'
    expect: in dhcpd.leases
  - name: pc1 has 192.168.10.10
    run: |
      lab run 'ip -n pc1 -4 -br addr show enp1s0' | grep -o '192\.168\.10\.10/24'
    expect: 192.168.10.10/24
solution: |
  lab run 'cat > /etc/dhcp/dhcpd.conf' <<'EOF'
  default-lease-time 1800;
  option domain-name "corp.test";
  option domain-name-servers 192.168.10.1;
  subnet 192.168.10.0 netmask 255.255.255.0 {
    range 192.168.10.150 192.168.10.159;
    option routers 192.168.10.1;
  }
  host pc1 {
    hardware ethernet 52:54:00:00:10:01;
    fixed-address 192.168.10.10;
  }
  EOF
  lab run 'sed -i "s/^INTERFACESv4=.*/INTERFACESv4=\"lan0\"/" /etc/default/isc-dhcp-server; systemctl enable --now isc-dhcp-server'
  lab run 'ip netns exec pc2 dhcpcd -4 enp2s0; ip netns exec pc1 dhclient enp1s0' >/dev/null 2>&1
```
