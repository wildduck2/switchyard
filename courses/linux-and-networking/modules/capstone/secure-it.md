---
id: secure-it
title: "Secure it"
summary: "The office closed to everything the plan doesn't name: a WireGuard VPN with `gw` as its hub, SSH with keys alone and only over the VPN, and a firewall on each machine written from the traffic table, each one tested from both sides."
minutes: 55
objectives:
  - Build a hub-and-spoke WireGuard VPN with the private keys in files of their own
  - Make SSH take keys alone, refuse root, and listen to the VPN alone
  - Write a firewall for each machine from a table of the traffic it must carry
  - Test a firewall from outside, and tell a dropped connection from a refused one
sources:
  - title: "wg-quick(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/wg-quick.8.html
  - title: "sshd_config(5)"
    url: https://manpages.ubuntu.com/manpages/resolute/man5/sshd_config.5.html
  - title: "ssh-keygen(1)"
    url: https://manpages.ubuntu.com/manpages/resolute/man1/ssh-keygen.1.html
  - title: "nft(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/nft.8.html
resources:
  - title: "nftables wiki: Simple ruleset for a server"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Simple_ruleset_for_a_server
    kind: guide
    note: "The shape every input chain in this lesson has, from the people who write nftables."
  - title: "WireGuard hub and spoke configuration"
    url: https://www.procustodibus.com/blog/2020/11/wireguard-hub-and-spoke-config/
    kind: guide
    note: "A hub with spokes, as here, with the forwarding a hub needs for spokes to reach one another."
---

## Where it starts

The office with its services running, as *Run the services* left it, and open: every service listens on every address, and nothing stands between them and the provider's network. `office-lab services` makes it, with the lab's own CA in place of the one you made, in each node's terminal:

```console runnable node=1
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/office-lab services
```

```console runnable node=3
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/office-lab services
```

```console runnable node=2
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/office-lab services
```

`ops` goes before `www`, which mounts the website from it.

The order of the lesson matters more than in any other. The way the admins come in, the VPN and SSH over it, comes first, and is tested; the firewall that closes every other way in comes last. On a real server reached over SSH, a firewall written first can close the connection it was written over, with no way back but a console.

## The VPN

The admins reach the machines through a WireGuard VPN, `10.20.3.0/24`, with `gw` as its hub: `www` and `ops` each have one peer, `gw`, and `gw` has one for each of them. Every WireGuard machine has a key pair, made with `wg genkey` and `wg pubkey` as in *WireGuard*: it keeps the private key and gives the public key to every peer. Each machine in the lab has its key pair already, in `/usr/local/lib/lab/office`, so that the configurations here can be typed with the public keys in them; in an office each machine makes its own, and its private key is never anywhere else. The key goes in a file of its own, in a directory root alone can read:

```console runnable node=1
$ sudo install -m 600 /usr/local/lib/lab/office/gw.wg /etc/wireguard/private.key
$ sudo ls -ld /etc/wireguard /etc/wireguard/private.key
drwx------ 1 root root 60 Nov  1 14:05 /etc/wireguard
-rw------- 1 root root 45 Nov  1 14:05 /etc/wireguard/private.key
$ sudo cat /etc/wireguard/private.key | wg pubkey
wjaZc2TB1xtZZ8PckCGc8D4ZpCd2UndfVnE0vKgXplU=
```

`sudo` runs the command, not a `<` redirect, which the shell opens as you before `sudo` starts; reading the key takes `sudo cat`. Its public key is the one `www` and `ops` will name `gw` by.

The hub's configuration: its VPN address, the port it listens on, and the key, which `PostUp` loads from its file once the interface exists. Then a peer for each spoke, each allowed its own address alone:

```console runnable node=1
$ sudo tee /etc/wireguard/wg0.conf >/dev/null <<'EOF'
> [Interface]
> Address = 10.20.3.1/24
> ListenPort = 51820
> PostUp = wg set %i private-key /etc/wireguard/private.key
>
> [Peer]
> # www
> PublicKey = l2jD7zw6M/2mpXA5AWf3kClnjGQInoj9jsIuIZnAeEM=
> AllowedIPs = 10.20.3.2/32
>
> [Peer]
> # ops
> PublicKey = 51iuB6pbrzpVnpgmmw6KCOouJvXjnKimgL6KcpX1/wM=
> AllowedIPs = 10.20.3.3/32
> EOF
$ sudo systemctl enable --now wg-quick@wg0
Created symlink '/etc/systemd/system/multi-user.target.wants/wg-quick@wg0.service' → '/usr/lib/systemd/system/wg-quick@.service'.
$ ip -br addr show wg0
wg0              UNKNOWN        10.20.3.1/24
$ sudo wg show wg0 allowed-ips
l2jD7zw6M/2mpXA5AWf3kClnjGQInoj9jsIuIZnAeEM=	10.20.3.2/32
51iuB6pbrzpVnpgmmw6KCOouJvXjnKimgL6KcpX1/wM=	10.20.3.3/32
```

`AllowedIPs` is two rules at once. Going out, a packet for `10.20.3.2` is sent to the peer whose list has it, encrypted with that peer's key. Coming in, a packet from that peer is accepted only if its source is in the list. So `www` can't send as `ops`, and the hub knows which spoke each VPN address belongs to.

`www`, a spoke, with `gw` as its one peer, allowed the whole VPN, since everything on the VPN is reached through the hub:

```console runnable node=2
$ sudo install -m 600 /usr/local/lib/lab/office/www.wg /etc/wireguard/private.key
$ sudo tee /etc/wireguard/wg0.conf >/dev/null <<'EOF'
> [Interface]
> Address = 10.20.3.2/24
> PostUp = wg set %i private-key /etc/wireguard/private.key
>
> [Peer]
> # gw, the hub
> PublicKey = wjaZc2TB1xtZZ8PckCGc8D4ZpCd2UndfVnE0vKgXplU=
> AllowedIPs = 10.20.3.0/24
> Endpoint = 10.200.1.2:51820
> PersistentKeepalive = 25
> EOF
$ sudo systemctl enable --now wg-quick@wg0
Created symlink '/etc/systemd/system/multi-user.target.wants/wg-quick@wg0.service' → '/usr/lib/systemd/system/wg-quick@.service'.
$ ping -c 1 10.20.3.1
PING 10.20.3.1 (10.20.3.1) 56(84) bytes of data.
64 bytes from 10.20.3.1: icmp_seq=1 ttl=64 time=0.401 ms

--- 10.20.3.1 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.401/0.401/0.401/0.000 ms
```

`Endpoint` is where the hub is, by its provider address: `gw.office.test` is `gw`'s LAN address, which `www` can't reach. `www` has no `ListenPort`: it starts every exchange with `gw`, and `PersistentKeepalive = 25` sends a packet every 25 seconds when there's nothing else to send, so the hub always knows where `www` is and the firewall `www` is about to get remembers the exchange.

`ops` the same, at `.3`:

```console runnable node=3
$ sudo install -m 600 /usr/local/lib/lab/office/ops.wg /etc/wireguard/private.key
$ sudo tee /etc/wireguard/wg0.conf >/dev/null <<'EOF'
> [Interface]
> Address = 10.20.3.3/24
> PostUp = wg set %i private-key /etc/wireguard/private.key
>
> [Peer]
> # gw, the hub
> PublicKey = wjaZc2TB1xtZZ8PckCGc8D4ZpCd2UndfVnE0vKgXplU=
> AllowedIPs = 10.20.3.0/24
> Endpoint = 10.200.1.2:51820
> PersistentKeepalive = 25
> EOF
$ sudo systemctl enable --now wg-quick@wg0
Created symlink '/etc/systemd/system/multi-user.target.wants/wg-quick@wg0.service' → '/usr/lib/systemd/system/wg-quick@.service'.
$ ping -c 1 10.20.3.1
PING 10.20.3.1 (10.20.3.1) 56(84) bytes of data.
64 bytes from 10.20.3.1: icmp_seq=1 ttl=64 time=0.198 ms

--- 10.20.3.1 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.198/0.198/0.198/0.000 ms
```

From the hub, both spokes, by their VPN addresses:

```console runnable node=1
$ ping -c 1 10.20.3.2
PING 10.20.3.2 (10.20.3.2) 56(84) bytes of data.
64 bytes from 10.20.3.2: icmp_seq=1 ttl=64 time=0.235 ms

--- 10.20.3.2 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.235/0.235/0.235/0.000 ms
$ ping -c 1 10.20.3.3
PING 10.20.3.3 (10.20.3.3) 56(84) bytes of data.
64 bytes from 10.20.3.3: icmp_seq=1 ttl=64 time=0.201 ms

--- 10.20.3.3 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.201/0.201/0.201/0.000 ms
$ sudo wg show wg0 latest-handshakes | awk '{print $1, ($2 > 0 ? "handshake" : "none")}'
l2jD7zw6M/2mpXA5AWf3kClnjGQInoj9jsIuIZnAeEM= handshake
51iuB6pbrzpVnpgmmw6KCOouJvXjnKimgL6KcpX1/wM= handshake
```

Two peers, each with a handshake: the keys match, and every packet between them is encrypted.

## SSH over the VPN

The admins log in with keys, never passwords, and never as root. On every machine, a file of its own in `/etc/ssh/sshd_config.d`, which the main configuration includes before its own settings, so a value here wins:

```console runnable node=2
$ sudo tee /etc/ssh/sshd_config.d/10-office.conf >/dev/null <<'EOF'
> # keys only, and no one logs in as root
> PasswordAuthentication no
> KbdInteractiveAuthentication no
> PermitRootLogin no
> EOF
$ sudo systemctl enable --now ssh
Synchronizing state of ssh.service with SysV service script with /usr/lib/systemd/systemd-sysv-install.
Executing: /usr/lib/systemd/systemd-sysv-install enable ssh
Created symlink '/etc/systemd/system/sshd.service' → '/usr/lib/systemd/system/ssh.service'.
Created symlink '/etc/systemd/system/multi-user.target.wants/ssh.service' → '/usr/lib/systemd/system/ssh.service'.
$ sudo sshd -T | grep -E '^(passwordauthentication|kbdinteractiveauthentication|permitrootlogin|pubkeyauthentication) '
permitrootlogin no
pubkeyauthentication yes
passwordauthentication no
kbdinteractiveauthentication no
```

`sshd -T` prints every setting as the running configuration has it, which is the only reading that counts: a line in a file can be overruled by another file, or misspelled. Passwords and keyboard-interactive logins are off, so a key is the only way in. Ubuntu's default for root is `prohibit-password`, which still lets root in with a key; `no` keeps root out altogether, so an admin logs in as themselves and uses `sudo`, which writes their name in the log.

The same on `ops` and on `gw`:

```console runnable node=3
$ sudo tee /etc/ssh/sshd_config.d/10-office.conf >/dev/null <<'EOF'
> # keys only, and no one logs in as root
> PasswordAuthentication no
> KbdInteractiveAuthentication no
> PermitRootLogin no
> EOF
$ sudo systemctl enable --now ssh
Synchronizing state of ssh.service with SysV service script with /usr/lib/systemd/systemd-sysv-install.
Executing: /usr/lib/systemd/systemd-sysv-install enable ssh
Created symlink '/etc/systemd/system/sshd.service' → '/usr/lib/systemd/system/ssh.service'.
Created symlink '/etc/systemd/system/multi-user.target.wants/ssh.service' → '/usr/lib/systemd/system/ssh.service'.
```

```console runnable node=1
$ sudo tee /etc/ssh/sshd_config.d/10-office.conf >/dev/null <<'EOF'
> # keys only, and no one logs in as root
> PasswordAuthentication no
> KbdInteractiveAuthentication no
> PermitRootLogin no
> EOF
$ sudo systemctl enable --now ssh
Synchronizing state of ssh.service with SysV service script with /usr/lib/systemd/systemd-sysv-install.
Executing: /usr/lib/systemd/systemd-sysv-install enable ssh
Created symlink '/etc/systemd/system/sshd.service' → '/usr/lib/systemd/system/ssh.service'.
Created symlink '/etc/systemd/system/multi-user.target.wants/ssh.service' → '/usr/lib/systemd/system/ssh.service'.
```

The admin's key is made on `gw`, where the admin sits, and the public half goes to the others. An `~/.ssh/config` gives `www` and `ops` their VPN addresses, so `ssh www` goes over the VPN:

```console runnable node=1
$ ssh-keygen -q -t ed25519 -N '' -C learner@gw -f ~/.ssh/id_ed25519
$ printf '%s\n' 'Host www' '    HostName 10.20.3.2' 'Host ops' '    HostName 10.20.3.3' 'Host www ops' '    StrictHostKeyChecking accept-new' > ~/.ssh/config
$ mkdir -p ~/share && cp ~/.ssh/id_ed25519.pub ~/share/
$ sudo systemd-run -q --unit=share --uid=learner python3 -m http.server 8000 --bind 10.20.3.1 --directory /home/learner/share
```

`-N ''` is an empty passphrase, so the terminal never stops to ask; an admin's own key would have one, and `ssh-agent` would ask for it once a session. `accept-new` records a machine's host key the first time and refuses one that changes later, which is the check that matters, without a question to answer. The public key goes out the way the certificates did in *Run the services*, from a file server, here on `gw`'s VPN address alone, so it is reached through the VPN.

`www` and `ops` each add it to learner's `authorized_keys`:

```console runnable node=2
$ mkdir -p -m 700 ~/.ssh
$ curl -fs --retry 5 --retry-connrefused http://10.20.3.1:8000/id_ed25519.pub >> ~/.ssh/authorized_keys
$ cut -d ' ' -f 1,3 ~/.ssh/authorized_keys
ssh-ed25519 learner@gw
```

```console runnable node=3
$ mkdir -p -m 700 ~/.ssh
$ curl -fs --retry 5 --retry-connrefused http://10.20.3.1:8000/id_ed25519.pub >> ~/.ssh/authorized_keys
$ cut -d ' ' -f 1,3 ~/.ssh/authorized_keys
ssh-ed25519 learner@gw
```

And from `gw`, in:

```console runnable node=1
$ sudo systemctl stop share
$ ssh www hostname
Warning: Permanently added '10.20.3.2' (ED25519) to the list of known hosts.
lab2
$ ssh ops hostname
Warning: Permanently added '10.20.3.3' (ED25519) to the list of known hosts.
lab3
$ ssh -o PubkeyAuthentication=no -o BatchMode=yes www true
learner@10.20.3.2: Permission denied (publickey).
```

The first login to each records its host key, once. The last line turns keys off on the client side, and the server has nothing else to offer: `Permission denied (publickey)` lists what it would have taken. Nothing yet stops SSH from the provider's network, though; that's the firewall's job.

## A firewall for each machine

Each machine's firewall is its rows of the traffic table from *Design the network*, and every input chain has the same shape: drop by default, then accept loopback, replies to what this machine started, ICMP, which path MTU discovery and `ping` need, and then the services this machine offers, to whom. `ops` first, with three rows:

```console runnable node=3
$ sudo tee /etc/nftables.conf >/dev/null <<'EOF'
> #!/usr/sbin/nft -f
> flush ruleset
>
> table inet filter {
>     chain input {
>         type filter hook input priority filter; policy drop;
>         iif "lo" accept
>         ct state established,related accept
>         ct state invalid drop
>         meta l4proto { icmp, ipv6-icmp } accept
>         ip saddr 10.200.2.2 tcp dport 2049 accept
>         ip saddr { 10.200.1.2, 10.200.2.2 } tcp dport 514 accept
>         iifname "wg0" tcp dport 22 accept
>     }
> }
> EOF
$ sudo nft -c -f /etc/nftables.conf
$ sudo systemctl enable --now nftables
Created symlink '/etc/systemd/system/sysinit.target.wants/nftables.service' → '/usr/lib/systemd/system/nftables.service'.
```

NFS from `www` alone, logs from `gw` and `www`, and SSH from the VPN, whoever on the provider's network asks. `ct state established,related` is what lets everything else `ops` needs work without a rule each: the answers to its DNS questions, and the VPN, which `ops` started and keeps alive. `nft -c` reads the file and checks it, changing nothing, and `flush ruleset` at the top makes loading the file replace every rule there was rather than add to them. The `nftables` service loads it at boot.

`www`, with two rows:

```console runnable node=2
$ sudo tee /etc/nftables.conf >/dev/null <<'EOF'
> #!/usr/sbin/nft -f
> flush ruleset
>
> table inet filter {
>     chain input {
>         type filter hook input priority filter; policy drop;
>         iif "lo" accept
>         ct state established,related accept
>         ct state invalid drop
>         meta l4proto { icmp, ipv6-icmp } accept
>         tcp dport { 80, 443 } accept
>         iifname "wg0" tcp dport 22 accept
>     }
> }
> EOF
$ sudo nft -c -f /etc/nftables.conf
$ sudo systemctl enable --now nftables
Created symlink '/etc/systemd/system/sysinit.target.wants/nftables.service' → '/usr/lib/systemd/system/nftables.service'.
```

`gw`, which also routes, so it has a forward chain, the traffic passing through it, as well as its input, and keeps the masquerade from *Build the network*:

```console runnable node=1
$ sudo tee /etc/nftables.conf >/dev/null <<'EOF'
> #!/usr/sbin/nft -f
> flush ruleset
>
> table ip nat {
>     chain postrouting {
>         type nat hook postrouting priority srcnat; policy accept;
>         oifname "host0" ip saddr 10.20.0.0/24 masquerade
>     }
> }
>
> table inet filter {
>     chain input {
>         type filter hook input priority filter; policy drop;
>         iif "lo" accept
>         ct state established,related accept
>         ct state invalid drop
>         meta l4proto { icmp, ipv6-icmp } accept
>         iifname "lan0" udp dport { 53, 67 } accept
>         iifname "lan0" tcp dport 53 accept
>         iifname "host0" ip saddr { 10.200.2.2, 10.200.3.2 } meta l4proto { tcp, udp } th dport 53 accept
>         iifname "host0" udp dport 51820 accept
>         iifname "wg0" tcp dport 22 accept
>     }
>
>     chain forward {
>         type filter hook forward priority filter; policy drop;
>         ct state established,related accept
>         ct state invalid drop
>         iifname "lan0" oifname "host0" accept
>         iifname "wg0" oifname "wg0" accept
>     }
> }
> EOF
$ sudo nft -c -f /etc/nftables.conf
$ sudo systemctl reload nftables
```

Input: DHCP and DNS from the desks, on `lan0` alone; DNS from `www` and `ops`, by address, in one rule for both protocols, `th dport` being the port in whatever transport header the packet has; the VPN from anyone, since the admins' laptops will come from addresses no one knows in advance; SSH from the VPN. Forward: the desks out to the provider, VPN peers to one another through the hub, and the replies. Nothing from the provider into the LAN, and nothing from the LAN into the VPN. `gw`'s nftables was already enabled for the masquerade, so `reload` loads the new file.

## What it lets in, and what it doesn't

A firewall is tested from outside, both ways: what should pass, and what shouldn't. From `gw`, on the provider's network, SSH and NFS, then the same SSH over the VPN:

```console runnable node=1
$ nc -zv -w 2 10.200.2.2 22
nc: connect to 10.200.2.2 port 22 (tcp) timed out: Operation now in progress
$ nc -zv -w 2 10.200.3.2 2049
nc: connect to 10.200.3.2 port 2049 (tcp) timed out: Operation now in progress
$ ssh www hostname
lab2
```

`timed out`, not `Connection refused`: the packet was dropped without an answer, which is what a policy of `drop` does, and how a dropped port looks from outside. `sshd` is listening on every address of `www`; the firewall decides who reaches it. And over the VPN, the login works.

From the desks: the website, and the VPN, which the forward chain keeps them out of:

```console runnable node=1
$ sudo ip netns exec pc1 curl -sS -o /dev/null -w '%{http_code}\n' https://www.office.test/
200
$ sudo ip netns exec pc1 ping -c 1 -W 2 10.20.3.2
PING 10.20.3.2 (10.20.3.2) 56(84) bytes of data.

--- 10.20.3.2 ping statistics ---
1 packets transmitted, 0 received, 100% packet loss, time 0ms
```

From `www`, the NFS mount, which goes on working, and a port on `ops` that's listening and closed:

```console runnable node=2
$ ls /srv/www
index.html  robots.txt  team.html
$ logger -t office "www after the firewall"
$ nc -zv -w 2 10.200.3.2 111
nc: connect to 10.200.3.2 port 111 (tcp) timed out: Operation now in progress
```

And on `ops`, what listens, against what the firewall lets in:

```console runnable node=3
$ grep -h 'after the firewall' /var/log/remote/lab2.log
2026-11-01T14:06:47+00:00 lab2 office: www after the firewall
$ sudo ss -Hltn | awk '{print $4}' | sort -u | awk -F: '$NF < 32768; $NF >= 32768 {high++} END {print high, "more on ports above 32767"}'
0.0.0.0:111
0.0.0.0:2049
0.0.0.0:22
0.0.0.0:514
127.0.0.53%lo:53
127.0.0.54:53
[::]:111
[::]:2049
[::]:22
[::]:514
10 more on ports above 32767
```

The logs still arrive. `ss` lists every TCP port something listens on, with the ones above 32767 counted rather than listed: `sshd`, rsyslog and NFS on every address, the local resolver on the loopback, rpcbind on 111, which NFSv3 clients ask where the rest are, and the rest, NFSv3's helpers, `mountd`, `statd` and the lock manager, on ports picked afresh at every start. The firewall lets three of them in, each from whom the plan says, and none of NFSv3's, which NFSv4 doesn't need. A port that listens is not a port that's reachable, and the firewall is the list of the ones that are.

The office is closed to everything its plan doesn't name, and every admin login comes over the VPN with a key. *Back it up and watch it* keeps it that way.

```mistakes
- **The firewall first, from a session over SSH.** A rule that drops SSH ends the session writing it. Build the way in, test it, then close the rest, with a console or a timer that undoes the change at hand.
- **No `ct state established,related accept`.** Every reply to every connection the machine starts, DNS answers included, is dropped by the policy.
- **`flush ruleset` on a machine with other firewall users.** It removes every table, Docker's and libvirt's included; the lab machines have no others.
- **A hub peer with `AllowedIPs = 10.20.3.0/24`.** Two peers can't both have the whole VPN: the hub sends everything to the last one read.
- **A spoke's `Endpoint` by a name that resolves to an address it can't reach.** `gw.office.test` is `gw`'s LAN address; a spoke on the provider's network needs `10.200.1.2`.
- **A spoke with no `PersistentKeepalive` behind a firewall.** Once the exchange goes quiet the firewall forgets it, and the hub can't reach the spoke until the spoke speaks first.
- **`PermitRootLogin prohibit-password` taken for `no`.** It's Ubuntu's default, and it lets root in with a key.
- **Checking `sshd_config` instead of `sshd -T`.** A later file, or an earlier one in `sshd_config.d`, can set the same keyword; `sshd -T` prints what the server will do.
- **A private key pasted into a configuration.** The configuration gets copied, and the key with it; `PostUp = wg set %i private-key FILE` keeps it in a file root alone reads.
```

```quiz
id: si-allowed-ips
question: "On `gw`, `www`'s peer has `AllowedIPs = 10.20.3.2/32`; on `www`, `gw`'s has `10.20.3.0/24`. Why not the same on both?"
options:
  - text: "The hub routes each VPN address to one spoke, so each peer gets its own; a spoke sends the whole VPN through the hub"
    correct: true
  - "WireGuard needs the hub's list to be narrower than the spoke's"
  - "`/32` is faster to look up"
  - "It's a mistake, and both should say `/24`"
explain: "`AllowedIPs` is a route going out and a filter coming in: the hub's lists must not overlap."
```

```quiz
id: si-keepalive
question: "`www` has no WireGuard port open in its firewall. How does the hub's traffic get in?"
options:
  - text: "`www` starts the exchange and keeps it alive every 25 seconds, so the hub's packets are replies, which `ct state established` accepts"
    correct: true
  - "WireGuard packets aren't filtered by nftables"
  - "The ICMP rule lets them in"
  - "`wg0` bypasses the input chain"
explain: "Without the keepalive, conntrack forgets a quiet exchange, and the hub can't reach `www` until `www` speaks first."
```

```quiz
id: si-endpoint
question: "Why is `www`'s `Endpoint` `10.200.1.2:51820` and not `gw.office.test:51820`?"
options:
  - text: "`gw.office.test` is `gw`'s LAN address, `10.20.0.1`, which `www` on the provider's network can't reach"
    correct: true
  - "WireGuard can't resolve names"
  - "A name would leak the VPN's address"
  - "DNS is blocked by `www`'s firewall"
explain: "wg-quick resolves a name once, when the interface comes up; the name has to lead to an address the spoke can reach."
```

```quiz
id: si-private-key-file
question: "What does `PostUp = wg set %i private-key /etc/wireguard/private.key` give that a `PrivateKey =` line doesn't?"
options:
  - text: "The key in a file of its own, root's alone, so the configuration can be read, copied or shown without it"
    correct: true
  - "A stronger key"
  - "A key that changes at every start"
  - "Nothing: wg-quick ignores `PostUp`"
explain: "`%i` is the interface's name, which wg-quick puts in before running the line."
```

```quiz
id: si-root
question: "Ubuntu's default `PermitRootLogin` is `prohibit-password`. What does setting it to `no` add?"
options:
  - text: "Root can't log in at all, not even with a key, so every admin logs in as themselves and their name is in the log"
    correct: true
  - "Nothing, since passwords are already off"
  - "Root can log in only over the VPN"
  - "`sudo` stops working"
explain: "`sshd -T` shows the value the server uses."
```

```quiz
id: si-dropped
question: "`nc -zv -w 2 10.200.2.2 22` from `gw` says `timed out`, though `sshd` listens there. What happened?"
options:
  - text: "`www`'s firewall dropped the connection without an answer; `Connection refused` would mean nothing listened"
    correct: true
  - "`sshd` is too slow to answer"
  - "The route to `www` is gone"
  - "`nc` can't speak SSH"
explain: "A drop looks like silence from outside, which tells a scanner less than a refusal."
```

```quiz
id: si-listening
question: "On `ops`, rpcbind listens on port 111, and `nc` from `www` times out. Which is right?"
options:
  - text: "Both: the service listens, and the firewall keeps everyone from reaching it"
    correct: true
  - "rpcbind has crashed"
  - "`ss` is wrong"
  - "NFS will stop working"
explain: "NFSv4 needs only 2049; rpcbind and the other helpers are for NFSv3, which the office doesn't use."
```

```quiz
id: si-lan-vpn
question: "`pc1`'s ping to `10.20.3.2` gets no answer. Which part of `gw`'s firewall stops it?"
options:
  - text: "The forward chain, whose policy drops everything but `lan0` to `host0` and `wg0` to `wg0`"
    correct: true
  - "The input chain's policy"
  - "The masquerade"
  - "`www`'s firewall"
explain: "A packet `gw` routes goes through forward, not input; the desks have no business on the admin VPN."
```

## Tasks

Each task starts with its machine as *Build the network* left it.

```task
id: si-vpn
title: Make gw the VPN's hub
goal: |
  On `lab1`, make `gw` the hub of the admin VPN: `wg0` with `10.20.3.1/24`, listening on UDP 51820, with the lab's private key for `gw`, `/usr/local/lib/lab/office/gw.wg`, in a file of its own that root alone reads, and two peers, each allowed its own VPN address alone: `www`, `l2jD7zw6M/2mpXA5AWf3kClnjGQInoj9jsIuIZnAeEM=`, at `10.20.3.2`, and `ops`, `51iuB6pbrzpVnpgmmw6KCOouJvXjnKimgL6KcpX1/wM=`, at `10.20.3.3`. A boot brings it up.
setup: |
  lab stop
  lab run /usr/local/lib/lab/office-lab built
hints:
  - '`sudo install -m 600 /usr/local/lib/lab/office/gw.wg /etc/wireguard/private.key`, and `PostUp = wg set %i private-key /etc/wireguard/private.key` in `[Interface]`.'
  - '`[Interface]` has `Address` and `ListenPort`; each `[Peer]` a `PublicKey` and `AllowedIPs = 10.20.3.N/32`.'
  - '`sudo systemctl enable --now wg-quick@wg0`.'
checks:
  - name: wg0 is 10.20.3.1/24
    timeout: 120
    run: |
      lab run 'ip -4 -br addr show wg0 | awk "{print \$3}"'
    expect: "10.20.3.1/24"
  - name: it listens on 51820, with gw's key, from a file root alone reads
    run: |
      lab run 'wg show wg0 listen-port; wg show wg0 public-key; grep -c "^PrivateKey" /etc/wireguard/wg0.conf; grep -l "^PostUp *= *wg set %i private-key" /etc/wireguard/wg0.conf | xargs -r sed -n "s|^PostUp *= *wg set %i private-key *||p" | xargs -r stat -c %a'
    expect: |
      51820
      wjaZc2TB1xtZZ8PckCGc8D4ZpCd2UndfVnE0vKgXplU=
      0
      600
  - name: two peers, each with its own address
    run: |
      lab run 'wg show wg0 allowed-ips | awk "{print \$2, \$1}" | sort'
    expect: |
      10.20.3.2/32 l2jD7zw6M/2mpXA5AWf3kClnjGQInoj9jsIuIZnAeEM=
      10.20.3.3/32 51iuB6pbrzpVnpgmmw6KCOouJvXjnKimgL6KcpX1/wM=
  - name: a boot brings it up
    run: |
      lab run 'systemctl is-enabled wg-quick@wg0'
    expect: "enabled"
solution: |
  lab
  sudo install -m 600 /usr/local/lib/lab/office/gw.wg /etc/wireguard/private.key
  printf '%s\n' '[Interface]' 'Address = 10.20.3.1/24' 'ListenPort = 51820' 'PostUp = wg set %i private-key /etc/wireguard/private.key' '' '[Peer]' 'PublicKey = l2jD7zw6M/2mpXA5AWf3kClnjGQInoj9jsIuIZnAeEM=' 'AllowedIPs = 10.20.3.2/32' '' '[Peer]' 'PublicKey = 51iuB6pbrzpVnpgmmw6KCOouJvXjnKimgL6KcpX1/wM=' 'AllowedIPs = 10.20.3.3/32' | sudo tee /etc/wireguard/wg0.conf
  sudo systemctl enable --now wg-quick@wg0
```

```task
id: si-ssh
title: Keys alone, and no root
node: 2
goal: |
  On `lab2`, let the office's admins in with keys alone: `sshd` running, and started at boot, with passwords, keyboard-interactive logins and root all refused, from a file of its own in `/etc/ssh/sshd_config.d`. learner's `authorized_keys` holds the lab's admin key, `/usr/local/lib/lab/office/learner.key.pub`.
setup: |
  lab stop
  lab run /usr/local/lib/lab/office-lab built
hints:
  - '`PasswordAuthentication no`, `KbdInteractiveAuthentication no` and `PermitRootLogin no`, in a file such as `/etc/ssh/sshd_config.d/10-office.conf`.'
  - '`sudo systemctl enable --now ssh`, then `sudo sshd -T` prints what the server will do.'
  - '`~/.ssh` is mode 700, and the key is one line of `~/.ssh/authorized_keys`.'
checks:
  - name: sshd refuses passwords, keyboard-interactive and root
    timeout: 120
    run: |
      lab run '[ -d /run/sshd ] || mkdir -m 755 /run/sshd; sshd -T 2>/dev/null | grep -E "^(passwordauthentication|kbdinteractiveauthentication|permitrootlogin) " | sort'
    expect: |
      kbdinteractiveauthentication no
      passwordauthentication no
      permitrootlogin no
  - name: from a file in sshd_config.d
    run: |
      lab run 'grep -lisE "^ *PermitRootLogin +no" /etc/ssh/sshd_config.d/*.conf | wc -l'
    match: '[1-9]'
  - name: the admin key logs in, and nothing else does
    run: |
      lab run 'su learner -c "cd && install -m 600 /usr/local/lib/lab/office/learner.key /tmp/si-key && ssh -i /tmp/si-key -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR 127.0.0.1 echo key ok; ssh -o PubkeyAuthentication=no -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR 127.0.0.1 true 2>&1 | grep -o \"Permission denied (publickey)\"; rm -f /tmp/si-key"'
    expect: |
      key ok
      Permission denied (publickey)
  - name: started at boot
    run: |
      lab run '(systemctl is-enabled -q ssh || systemctl is-enabled -q ssh.socket) && echo enabled'
    expect: "enabled"
solution: |
  lab
  printf '%s\n' 'PasswordAuthentication no' 'KbdInteractiveAuthentication no' 'PermitRootLogin no' | sudo tee /etc/ssh/sshd_config.d/10-office.conf
  sudo systemctl enable --now ssh
  mkdir -p -m 700 ~/.ssh
  cat /usr/local/lib/lab/office/learner.key.pub >> ~/.ssh/authorized_keys
```

```task
id: si-firewall
title: gw's firewall
goal: |
  On `lab1`, `gw` routes and masquerades the LAN, hands out its addresses and answers for `office.test`, and SSH is running on it with nothing in the way. Give it the plan's firewall, in `/etc/nftables.conf` and loaded at boot, keeping the masquerade. Input is dropped unless it's loopback, a reply, ICMP, DHCP and DNS from `lan0`, DNS from `www` and `ops` on `host0`, the VPN's UDP 51820 on `host0`, or SSH from `wg0`. Forwarding is dropped unless it's a reply, `lan0` out of `host0`, or `wg0` to `wg0`.
setup: |
  lab stop
  lab run /usr/local/lib/lab/office-lab built
  lab run 'systemctl enable -q --now ssh'
hints:
  - 'Keep the `table ip nat` from the file, and add a `table inet filter` with two chains, `type filter hook input priority filter; policy drop;` and the same with `hook forward`.'
  - 'Each chain starts with `ct state established,related accept`; input also with `iif "lo" accept` and ICMP. Then a rule a row: `iifname "lan0" udp dport { 53, 67 } accept`.'
  - '`sudo nft -c -f /etc/nftables.conf` checks the file; `sudo systemctl enable nftables` and a restart load it.'
checks:
  - name: input and forward drop by default, loaded at boot
    timeout: 120
    run: |
      lab run 'systemctl is-enabled nftables; nft list ruleset | grep -cE "hook (input|forward) priority filter; policy drop;"'
    expect: |
      enabled
      2
  - name: the desks still get names and get out
    run: |
      lab run 'ip netns exec pc1 dig +short +time=2 +tries=1 @10.20.0.1 www.office.test; ip netns exec pc1 ping -c 1 -W 2 10.200.1.1 >/dev/null && echo out'
    expect: |
      10.200.2.2
      out
  - name: SSH from the LAN is dropped
    run: |
      lab run 'ip netns exec pc1 nc -z -w 2 10.20.0.1 22; echo "exit $?"'
    expect: "exit 1"
  - name: the masquerade is kept
    run: |
      lab run 'nft list ruleset | grep -c "oifname \"host0\" ip saddr 10.20.0.0/24 masquerade"'
    expect: "1"
solution: |
  lab
  printf '%s\n' '#!/usr/sbin/nft -f' 'flush ruleset' 'table ip nat {' '    chain postrouting {' '        type nat hook postrouting priority srcnat; policy accept;' '        oifname "host0" ip saddr 10.20.0.0/24 masquerade' '    }' '}' 'table inet filter {' '    chain input {' '        type filter hook input priority filter; policy drop;' '        iif "lo" accept' '        ct state established,related accept' '        ct state invalid drop' '        meta l4proto { icmp, ipv6-icmp } accept' '        iifname "lan0" udp dport { 53, 67 } accept' '        iifname "lan0" tcp dport 53 accept' '        iifname "host0" ip saddr { 10.200.2.2, 10.200.3.2 } meta l4proto { tcp, udp } th dport 53 accept' '        iifname "host0" udp dport 51820 accept' '        iifname "wg0" tcp dport 22 accept' '    }' '    chain forward {' '        type filter hook forward priority filter; policy drop;' '        ct state established,related accept' '        ct state invalid drop' '        iifname "lan0" oifname "host0" accept' '        iifname "wg0" oifname "wg0" accept' '    }' '}' | sudo tee /etc/nftables.conf
  sudo nft -c -f /etc/nftables.conf
  sudo systemctl enable nftables
  sudo systemctl restart nftables
```
