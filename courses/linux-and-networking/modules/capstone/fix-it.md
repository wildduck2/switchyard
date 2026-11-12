---
id: fix-it
title: "Fix it"
summary: "The finished office, broken one fault at a time, and mended with the troubleshooting method: the symptom where the user sees it, the boundary between what works and what doesn't, the layer the fault is in, one change, and the same test again. A backend that stopped, a name that points nowhere and a VPN peer that knocks on the wrong port, with the office's own check and what it doesn't see."
minutes: 50
objectives:
  - Start from the symptom where a user sees it, and find the boundary between what works and what doesn't
  - Read what a status code, an error message and a time-out each say about where a fault is
  - Follow a fault to its layer with one test a layer, and change one thing to mend it
  - Check a mend from where the symptom was seen, and make sure a boot keeps it
sources:
  - title: "nginx: ngx_http_upstream_module"
    url: https://nginx.org/en/docs/http/ngx_http_upstream_module.html
  - title: "dnsmasq(8)"
    url: https://thekelleys.org.uk/dnsmasq/docs/dnsmasq-man.html
  - title: "wg(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/wg.8.html
  - title: "systemctl(1)"
    url: https://man7.org/linux/man-pages/man1/systemctl.1.html
  - title: "exportfs(8)"
    url: https://man7.org/linux/man-pages/man8/exportfs.8.html
resources:
  - title: "nftables wiki: Quick reference"
    url: https://wiki.nftables.org/wiki-nftables/index.php/Quick_reference-nftables_in_10_minutes
    kind: reference
    note: "Every nft command and match on one page, for reading a ruleset you didn't write."
---

## Where it starts

The whole office, as *Back it up and watch it* left it: built, served, secured, backed up and watched. `office-lab watched` makes it, in each node's terminal, `ops` before `www`:

```console runnable node=1
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/office-lab watched
```

```console runnable node=3
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/office-lab watched
```

```console runnable node=2
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/office-lab watched
```

`office-lab break FAULT` puts one fault into the machine it runs on, and running `office-lab watched` there again takes it out. Each section here puts one in by name, and then finds it as if the name meant nothing. The tasks at the end put theirs in without saying which.

## The method

The method is *A troubleshooting method*'s, for an office rather than one connection:

1. **The symptom, exactly, from where the user sees it.** Not "the website is down", but what `curl` on a desk says. The exact message is half the diagnosis.
2. **The boundary.** What still works, next to what doesn't. Every working thing rules out every part it needed.
3. **The layer.** Follow the path from the user to the service, one test a layer, starting from the boundary: address, route, name, port, the program, its data.
4. **One change**, at the place the fault is, in the file a boot reads.
5. **The same test as the symptom**, from the same place, then the office's own check.

Before anything breaks, the office's own check, on `ops`, which every fault is measured against:

```console runnable node=3
$ sudo check-office; echo "exit $?"
ok    dns: gw answers for www.office.test
ok    web: https://www.office.test/ answers 200
ok    nfs: the website is exported
ok    logs: rsyslog listens on 514
exit 0
```

## The website answers 502

```console runnable node=2
$ sudo /usr/local/lib/lab/office-lab break backend
```

The symptom, from a desk:

```console runnable node=1
$ sudo ip netns exec pc1 curl -sS -o /dev/null -w '%{http_code}\n' https://www.office.test/
502
```

A 502, `Bad Gateway`, is an answer, and the answer is the boundary: something on `www` took the request, over TLS, with a certificate the desk trusts. The name, the route, the masquerade, `www`'s firewall, the certificate and nginx all work, which leaves what's behind nginx. A proxy that can't reach its backend says 502, and says why in its error log:

```console runnable node=2
$ sudo tail -n 1 /var/log/nginx/error.log | grep -o 'connect() failed.*upstream: "[^"]*"'
connect() failed (111: Connection refused) while connecting to upstream, client: 10.200.1.2, server: www.office.test, request: "GET / HTTP/1.1", upstream: "http://127.0.0.1:8080/"
$ ss -Hltn 'sport = :8080'
$ systemctl is-enabled office-site; systemctl is-active office-site
disabled
inactive
$ sudo journalctl -u office-site -n 2 -o cat
office-site.service: Deactivated successfully.
Stopped office-site.service - The office's website, the backend nginx sends requests to.
```

`Connection refused` on `127.0.0.1:8080`: nothing listens there, and `ss` agrees. The backend isn't running, and isn't enabled either, so it wouldn't come back at the next boot; its journal says it was stopped, not that it crashed. Someone turned it off. One change, the one that undoes both halves:

```console runnable node=2
$ sudo systemctl enable --now office-site
Created symlink '/etc/systemd/system/multi-user.target.wants/office-site.service' → '/etc/systemd/system/office-site.service'.
```

And the same test, from the same desk, then the office's check:

```console runnable node=1
$ sudo ip netns exec pc1 curl -sS -o /dev/null -w '%{http_code}\n' https://www.office.test/
200
```

```console runnable node=3
$ sudo check-office; echo "exit $?"
ok    dns: gw answers for www.office.test
ok    web: https://www.office.test/ answers 200
ok    nfs: the website is exported
ok    logs: rsyslog listens on 514
exit 0
```

## The website doesn't answer at all

```console runnable node=1
$ sudo /usr/local/lib/lab/office-lab break dns
```

```console runnable node=1
$ sudo ip netns exec pc1 curl -sS --max-time 5 -o /dev/null https://www.office.test/
curl: (7) Failed to connect to www.office.test port 443 after 3101 ms: Could not connect to server
```

No status code this time: the connection was never made, so nothing on `www` was reached, not even its firewall. And it gave up after about three seconds, well inside the five it was allowed: something on the way said the address isn't there, which is what a router does when nothing on its network answers for an address. The layers below a connection are a name, an address and a route. The name first, as the desk sees it:

```console runnable node=1
$ sudo ip netns exec pc1 getent hosts www.office.test
10.200.2.20     www.office.test
$ sudo ip netns exec pc1 ping -c 1 -W 2 10.200.2.2
PING 10.200.2.2 (10.200.2.2) 56(84) bytes of data.
64 bytes from 10.200.2.2: icmp_seq=1 ttl=61 time=0.382 ms

--- 10.200.2.2 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.382/0.382/0.382/0.000 ms
```

`10.200.2.20`, and the plan says `www` is `10.200.2.2`, which answers a ping from the same desk. The route and the masquerade work; the name leads somewhere else. The desk asks `gw`, and `gw` answers from dnsmasq's configuration:

```console runnable node=1
$ dig +short @10.20.0.1 www.office.test
10.200.2.20
$ grep -n '^host-record' /etc/dnsmasq.d/office.conf
13:host-record=gw.office.test,10.20.0.1
14:host-record=www.office.test,10.200.2.20
15:host-record=ops.office.test,10.200.3.2
```

One line, one digit. The mend is in the file, so a boot keeps it, and a restart makes dnsmasq read it:

```console runnable node=1
$ sudo sed -i 's/^host-record=www.office.test,10.200.2.20$/host-record=www.office.test,10.200.2.2/' /etc/dnsmasq.d/office.conf
$ sudo systemctl restart dnsmasq
$ sudo ip netns exec pc1 getent hosts www.office.test
10.200.2.2      www.office.test
$ sudo ip netns exec pc1 curl -sS -o /dev/null -w '%{http_code}\n' https://www.office.test/
200
```

```console runnable node=3
$ sudo check-office; echo "exit $?"
ok    dns: gw answers for www.office.test
ok    web: https://www.office.test/ answers 200
ok    nfs: the website is exported
ok    logs: rsyslog listens on 514
exit 0
```

A line in the desk's `/etc/hosts` would have made the symptom go away on that desk, and left the fault for every other: a mend goes where the fault is.

## SSH to `www` times out

```console runnable node=2
$ sudo /usr/local/lib/lab/office-lab break vpn
```

The symptom is an admin's, on `gw`:

```console runnable node=1
$ ssh -o ConnectTimeout=5 www hostname
ssh: connect to host 10.20.3.2 port 22: Connection timed out
$ ssh -o ConnectTimeout=5 ops hostname
Warning: Permanently added '10.20.3.3' (ED25519) to the list of known hosts.
lab3
$ sudo ip netns exec pc1 curl -sS -o /dev/null -w '%{http_code}\n' https://www.office.test/
200
```

A time-out to `www` and not to `ops`, and the website answers. `www` is up, and so is the VPN's hub, so the fault is between the two, on the one path SSH takes and the website doesn't: the VPN. One layer down from SSH, the VPN address:

```console runnable node=1
$ ping -c 1 -W 2 10.20.3.2
PING 10.20.3.2 (10.20.3.2) 56(84) bytes of data.

--- 10.20.3.2 ping statistics ---
1 packets transmitted, 0 received, 100% packet loss, time 0ms
```

No answer from `www`'s VPN address. A WireGuard tunnel is only as good as its last handshake, and the spoke starts them, so the spoke is where to look:

```console runnable node=2
$ sudo wg show wg0 | grep -E 'endpoint|handshake|transfer'
  endpoint: 10.200.1.2:51280
  transfer: 0 B received, 296 B sent
$ sudo grep -n '^Endpoint' /etc/wireguard/wg0.conf
8:Endpoint = 10.200.1.2:51280
```

No `latest handshake` line at all, and a transfer that has sent and never received: `www` is knocking, and nothing answers. It knocks on `10.200.1.2:51280`. The hub listens on 51820:

```console runnable node=1
$ sudo wg show wg0 listen-port
51820
```

Two digits swapped. `gw`'s firewall drops a packet to a port it doesn't know without a word, which is why it looked like a time-out and not like an error. The mend, on `www`, in the file:

```console runnable node=2
$ sudo sed -i 's/^Endpoint = 10.200.1.2:51280$/Endpoint = 10.200.1.2:51820/' /etc/wireguard/wg0.conf
$ sudo systemctl restart wg-quick@wg0
$ ping -c 1 10.20.3.1
PING 10.20.3.1 (10.20.3.1) 56(84) bytes of data.
64 bytes from 10.20.3.1: icmp_seq=1 ttl=64 time=0.311 ms

--- 10.20.3.1 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.311/0.311/0.311/0.000 ms
```

```console runnable node=1
$ ssh -o ConnectTimeout=5 www hostname
Warning: Permanently added '10.20.3.2' (ED25519) to the list of known hosts.
lab2
```

```console runnable node=3
$ sudo check-office; echo "exit $?"
ok    dns: gw answers for www.office.test
ok    web: https://www.office.test/ answers 200
ok    nfs: the website is exported
ok    logs: rsyslog listens on 514
exit 0
```

`check-office` said `ok` all the way through this one: it asks the services the users use, and the VPN isn't one of them. A check sees what it asks and nothing else, so what it doesn't ask is the next thing to add to it, and a fault the admins find by hand is a good way to find out what.

```mistakes
- **Starting from the cause you suspect.** The symptom says where to look: a 502 rules out everything up to nginx, a time-out rules out nothing beyond the route.
- **Two changes at once.** If it works afterwards, you don't know which mended it, and the other may have broken something else.
- **Mending where the symptom is.** A line in a desk's `/etc/hosts` mends that desk; the record in dnsmasq mends the office.
- **Mending the running system and not the file.** `nft add rule` or `exportfs -o` lasts until the next boot, and then the fault is back with no one remembering it.
- **Restarting everything.** It may make the symptom go, and it destroys the state that said why: a crashed service's last journal lines, a peer's handshake time.
- **Stopping at "it works for me".** Test from where the symptom was seen, the desk or the admin's machine, and then run the office's check.
- **Trusting the check to have seen it.** It sees what it asks; the VPN fault passed it.
```

```quiz
id: fi-502
question: "A desk gets a 502 from `https://www.office.test/`. Which parts of the path are ruled out?"
options:
  - text: "Everything up to nginx: the name, the route, the masquerade, the firewall, TLS and nginx itself all worked to produce the answer"
    correct: true
  - "Nothing: a 502 can come from anywhere"
  - "Only the desk's own network"
  - "Everything except DNS"
explain: "A status code is something on the far end answering; 502 is nginx saying what's behind it didn't."
```

```quiz
id: fi-refused
question: "nginx's error log says `connect() failed (111: Connection refused)` to `127.0.0.1:8080`. What does that say?"
options:
  - text: "Nothing listens on that port on `www`: the backend isn't running, or listens somewhere else"
    correct: true
  - "A firewall dropped the connection"
  - "The backend is too slow"
  - "The certificate is wrong"
explain: "Refused is an answer from the kernel: no socket. A firewall's drop is silence, which nginx would report as a time-out."
```

```quiz
id: fi-disabled
question: "The backend is stopped and disabled. Why does `systemctl enable --now` beat `systemctl start`?"
options:
  - text: "`start` mends today; a disabled service stays off at the next boot, and the fault comes back"
    correct: true
  - "`start` can't start a disabled service"
  - "`enable --now` restarts nginx too"
  - "There's no difference"
explain: "A mend has to be in what a boot reads, as the fault was."
```

```quiz
id: fi-no-status
question: "`curl` from a desk fails to connect, with no status code. What has it ruled out?"
options:
  - text: "Nothing on `www`: the connection never reached anything there, so the fault is in the name, the address or the route"
    correct: true
  - "The DNS: a wrong name would give an error"
  - "The route: a missing route would give an error"
  - "Everything up to nginx"
explain: "`getent hosts` on the desk shows the address the name leads to; a ping to the plan's address tests the route."
```

```quiz
id: fi-hosts
question: "A desk's `/etc/hosts` gets `10.200.2.2 www.office.test`, and its website works again. What's wrong with that mend?"
options:
  - text: "It mends one desk and hides the fault, which is still in the office's DNS for every other machine"
    correct: true
  - "Nothing: `/etc/hosts` is read before DNS"
  - "`/etc/hosts` can't hold names in `office.test`"
  - "It breaks the certificate"
explain: "The mend goes where the fault is."
```

```quiz
id: fi-handshake
question: "On `www`, `wg show` has no `latest handshake` line, and the transfer line says bytes sent and none received. What does that say?"
options:
  - text: "`www` is sending handshakes and getting no answer: the peer's endpoint, its key or a firewall between them"
    correct: true
  - "The VPN is fine and SSH is broken"
  - "`www`'s private key is missing"
  - "The hub has too many peers"
explain: "A handshake needs an answer; nothing received means the knock never arrived where it was meant to, or wasn't recognised."
```

```quiz
id: fi-silent-drop
question: "`www` sends its VPN packets to `gw`'s port 51280, which nothing listens on. Why did SSH time out instead of failing at once?"
options:
  - text: "`gw`'s firewall drops a packet to a port it doesn't allow, without an answer, so nothing on `www` ever hears no"
    correct: true
  - "WireGuard retries for ever"
  - "UDP never gives errors"
  - "SSH ignores errors"
explain: "Without the firewall, `gw` would send an ICMP port unreachable, which is an answer."
```

```quiz
id: fi-check-blind
question: "The VPN fault left `check-office` saying `ok` for everything. What does that say about the check?"
options:
  - text: "It checks the services the users use and nothing else, so it can't see a fault in the admins' way in"
    correct: true
  - "It's broken"
  - "The fault wasn't real"
  - "It only runs every minute"
explain: "A check sees what it asks; a fault found by hand shows what to add to it."
```

## Tasks

Each task puts one fault into one machine of the finished office. Nothing says which.

```task
id: fi-desks
title: The desks have no addresses
goal: |
  On `lab1`, `gw`, the desks `pc1` and `pc2` lost their addresses this morning and haven't got them back. Find out why and mend it, so each desk gets a lease from the office's range, `10.20.0.100` to `10.20.0.199`, and names work from it again, now and after a boot.
setup: |
  lab stop
  lab run /usr/local/lib/lab/office-lab watched
  lab run /usr/local/lib/lab/office-lab break dhcp
hints:
  - '`sudo ip netns exec pc1 dhclient -v -1 enp1s0` shows what the desk asks and whether anything answers.'
  - 'The answers come from dnsmasq on `gw`: `sudo journalctl -u dnsmasq -n 5` says why it gave none, and `/etc/dnsmasq.d/office.conf` is what it was told.'
  - 'After the mend, `sudo systemctl restart dnsmasq`, then each desk asks again.'
checks:
  - name: each desk gets a lease from the office's range
    timeout: 120
    run: |
      lab run 'python3 -' <<'EOF'
      import ipaddress, subprocess
      low, high = ipaddress.ip_address("10.20.0.100"), ipaddress.ip_address("10.20.0.199")
      subprocess.run(["systemctl", "restart", "dnsmasq"], capture_output=True)
      for ns, dev in (("pc1", "enp1s0"), ("pc2", "enp2s0")):
          subprocess.run(["ip", "-n", ns, "addr", "flush", "dev", dev], capture_output=True)
          subprocess.run(["timeout", "20", "ip", "netns", "exec", ns, "dhclient", "-1", dev], capture_output=True)
          words = subprocess.run(["ip", "-n", ns, "-4", "-o", "addr", "show", dev], capture_output=True, text=True).stdout.split()
          addr = ipaddress.ip_interface(words[words.index("inet") + 1]) if "inet" in words else None
          inside = addr is not None and low <= addr.ip <= high and addr.network.prefixlen == 24
          print(ns, "in the office's range" if inside else "has %s" % (addr or "no address"))
      EOF
    expect: |
      pc1 in the office's range
      pc2 in the office's range
  - name: names work from a desk
    run: |
      lab run 'ip netns exec pc1 getent hosts www.office.test | awk "{print \$1}"'
    expect: "10.200.2.2"
solution: |
  lab
  sudo sed -i 's/^dhcp-range=lan0,10.20.1.100,10.20.1.199,12h$/dhcp-range=lan0,10.20.0.100,10.20.0.199,12h/' /etc/dnsmasq.d/office.conf
  sudo systemctl restart dnsmasq
  sudo ip netns exec pc1 dhclient -1 enp1s0
  sudo ip netns exec pc2 dhclient -1 enp2s0
```

```task
id: fi-out
title: The desks can't get out
goal: |
  On `lab1`, `gw`, the desks have addresses and names, and nothing outside the office answers them: `sudo ip netns exec pc1 ping -c 1 -W 2 10.200.1.1` gets nothing back, though `gw` itself reaches `10.200.1.1`. Find out why and mend it, so it stays mended after a boot.
setup: |
  lab stop
  lab run /usr/local/lib/lab/office-lab watched
  lab run /usr/local/lib/lab/office-lab break nat
hints:
  - 'The desk''s packets leave through `gw`; the replies have to find their way back to an address only `gw` knows about.'
  - '`sudo nft list table ip nat` shows how `gw` rewrites what the desks send out; `ip -br link` shows the names of its interfaces.'
  - 'The rules come from `/etc/nftables.conf`, which a boot reads: mend it there, then `sudo nft -f /etc/nftables.conf`.'
checks:
  - name: a desk reaches the provider, with the rules a boot loads
    timeout: 120
    run: |
      lab run 'nft -f /etc/nftables.conf && ip netns exec pc1 ping -c 1 -W 2 10.200.1.1 >/dev/null && echo answered'
    expect: "answered"
  - name: the firewall is still loaded at boot, and still drops by default
    run: |
      lab run 'systemctl is-enabled nftables; nft list ruleset | grep -cE "hook (input|forward) priority filter; policy drop;"'
    expect: |
      enabled
      2
solution: |
  lab
  sudo sed -i 's/oifname "eth0" ip saddr 10.20.0.0\/24 masquerade/oifname "host0" ip saddr 10.20.0.0\/24 masquerade/' /etc/nftables.conf
  sudo nft -f /etc/nftables.conf
```

```task
id: fi-export
title: www can't mount the website
node: 3
goal: |
  On `lab3`, `ops`, someone changed the NFS export yesterday, and since then `www`, `10.200.2.2`, can't mount the website. Find out what changed on `ops` and mend it, so the export is as the plan has it, read-only to `www` alone, now and after a boot.
setup: |
  lab stop
  lab run /usr/local/lib/lab/office-lab watched
  lab run /usr/local/lib/lab/office-lab break export
hints:
  - '`sudo exportfs -s` shows what `ops` exports, and to whom.'
  - '`/etc/exports` is what a boot reads.'
  - '`sudo exportfs -ra` makes the server read it again.'
checks:
  - name: /srv/export to www alone, as a boot loads it
    timeout: 120
    run: |
      lab run 'exportfs -ra 2>/dev/null; exportfs -s | awk "{print \$1, \$2}" | sed "s/(.*//"'
    expect: "/srv/export 10.200.2.2"
  - name: read-only, as the NFSv4 root
    run: |
      lab run 'exportfs -s | grep -o "(.*)" | tr "(,)" "\n\n\n" | grep -xE "ro|fsid=0" | sort'
    expect: |
      fsid=0
      ro
solution: |
  lab
  sudo sed -i 's|^/srv/export 10.200.2.20(|/srv/export 10.200.2.2(|' /etc/exports
  sudo exportfs -ra
```
