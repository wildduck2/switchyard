---
id: hostnames-and-local-names
title: "Hostnames and local names"
summary: "Read the machine's three hostnames and set them with `hostnamectl`, give it a full name with a domain that `hostname -f` finds without DNS, map names to addresses in `/etc/hosts`, look them up with `getent` as programs do, and choose the order of the sources in `/etc/nsswitch.conf`, timed against a DNS server that does not answer."
minutes: 35
objectives:
  - Read the static, transient and pretty hostnames, set them with `hostnamectl` and `hostname`, and say where each is kept
  - Give the machine a full name in `/etc/hosts`, so that `hostname -f` works without DNS
  - Map names and aliases to addresses in `/etc/hosts`, and look them up with `getent hosts` and `getent ahosts`
  - Say why `dig` can fail on a name that `ping` finds
  - Read `/etc/nsswitch.conf`, put its sources in the order a machine needs, and stop a lookup with an action such as `[NOTFOUND=return]`
sources:
  - title: "hostnamectl(1)"
    url: https://www.freedesktop.org/software/systemd/man/latest/hostnamectl.html
  - title: "hostname(5)"
    url: https://www.freedesktop.org/software/systemd/man/latest/hostname.html
  - title: "hosts(5)"
    url: https://man7.org/linux/man-pages/man5/hosts.5.html
  - title: "nsswitch.conf(5)"
    url: https://man7.org/linux/man-pages/man5/nsswitch.conf.5.html
  - title: "getent(1)"
    url: https://man7.org/linux/man-pages/man1/getent.1.html
  - title: "LPI 109.4: Configure client side DNS"
    url: https://wiki.lpi.org/wiki/LPIC-1_Objectives_V5.0#109.4_Configure_client_side_DNS
resources:
  - title: "Debian Reference: The hostname resolution"
    url: https://www.debian.org/doc/manuals/debian-reference/ch05.en.html#_the_hostname_resolution
    kind: guide
    note: "Why Debian and Ubuntu put `127.0.1.1` in `/etc/hosts`, and the order of the sources on a desktop."
  - title: "nss-myhostname(8)"
    url: https://www.freedesktop.org/software/systemd/man/latest/nss-myhostname.html
    kind: reference
    note: "The source that finds the machine's own name, `localhost` and `_gateway` with no file at all, which many distributions put in the `hosts` line."
---

## Three hostnames

```console runnable
$ lab
Ubuntu 26.04 LTS

$ hostnamectl
Failed to query product UUID, ignoring: Access denied
Failed to query hardware serial, ignoring: Access denied
 Static hostname: lab1
       Icon name: computer-container
         Chassis: container ☐
      Machine ID: 5d393ea81412428a8b2bb85df5d5dc9c
         Boot ID: 4f421260829b47a595d46d51896e8f9b
  Virtualization: systemd-nspawn
Operating System: Ubuntu 26.04.1 LTS
          Kernel: Linux 6.12.76-linuxkit
    Architecture: arm64
```

**`hostnamectl`** asks systemd-hostnamed about the machine: its name, what it runs on (a container, here systemd-nspawn), the operating system and the kernel. The first two lines say that hostnamed reads the hardware's UUID and serial number only for root. A machine has three hostnames:

| Kind | Kept in | Is |
| --- | --- | --- |
| **static** | `/etc/hostname` | The name the machine takes at boot |
| **transient** | the kernel | The name now, which `hostname` prints; DHCP or a command can change it until the next boot |
| **pretty** | `PRETTY_HOSTNAME=` in `/etc/machine-info` | A name for people, with spaces and capitals, which nothing resolves |

```console runnable
$ cat /etc/hostname
lab1

$ hostname
lab1

$ uname -n
lab1

$ cat /proc/sys/kernel/hostname
lab1
```

The kernel keeps the transient name for each **UTS namespace**, which is why a container or this machine has a name of its own: *Isolation from scratch* made one by hand.

## Setting it

```console runnable
$ hostnamectl set-hostname web1
Could not set static hostname: Access denied

$ sudo hostname temp9

$ hostnamectl --transient hostname
temp9

$ hostnamectl --static hostname
lab1

$ cat /etc/hostname
lab1
```

**`hostname NAME`** changes the kernel's name and nothing else: `/etc/hostname` still says `lab1`, and the next boot brings it back. `hostnamectl --transient hostname` and `--static hostname` print one of the two; `hostnamectl` shows a `Transient hostname` line beside the static one while they differ. **`hostnamectl set-hostname`** changes the static name and the transient one together:

```console runnable
$ sudo hostnamectl set-hostname web1
sudo: unable to resolve host temp9: Temporary failure in name resolution

$ hostnamectl --static hostname
web1

$ cat /etc/hostname
web1

$ hostname
web1
```

**`sudo: unable to resolve host temp9`** is sudo looking the machine's own name up, as its rules can name the hosts they apply to, and finding it neither in `/etc/hosts` nor in DNS. The command ran all the same, and sudo warns on every command until the name resolves. A hostname is letters, digits and `-`, with dots between the parts of a longer name. Given anything else, hostnamectl keeps it as the pretty name and makes a static one from it:

```console runnable
$ sudo hostnamectl set-hostname 'Web Server 1'
sudo: unable to resolve host web1: Temporary failure in name resolution

$ hostnamectl --static hostname
WebServer1

$ hostnamectl --pretty hostname
Web Server 1

$ cat /etc/machine-info
PRETTY_HOSTNAME="Web Server 1"

$ sudo hostnamectl set-hostname --pretty ''
sudo: unable to resolve host WebServer1: Temporary failure in name resolution

$ sudo hostnamectl set-hostname web1
sudo: unable to resolve host WebServer1: Temporary failure in name resolution

$ hostnamectl --static hostname
web1
```

`--static`, `--transient` and `--pretty` change one of the three alone; an empty pretty name deletes it.

## A full name, with a domain

```console runnable
$ hostname -f
hostname: Temporary failure in name resolution
```

**`hostname -f`** prints the **fully qualified domain name**, the hostname with its domain, and it does not keep one: it looks `web1` up, as any program would, and prints the name the answer gives. This machine has no DNS server, and `/etc/hosts` has no line for `web1`. Debian's and Ubuntu's installers write one, with the address `127.0.1.1`, so that the machine finds its own full name without DNS:

```console runnable
$ printf '%s\n' '127.0.1.1 web1.lab.internal web1' | sudo tee -a /etc/hosts
sudo: unable to resolve host web1: Temporary failure in name resolution
127.0.1.1 web1.lab.internal web1

$ hostname -f
web1.lab.internal

$ hostname -s
web1

$ hostname -d
lab.internal

$ dnsdomainname
lab.internal
```

sudo warned once more, and not again: `web1` resolves now. `-s` is the short name, before the first dot, and `-d` and `dnsdomainname` the domain, after it. `/etc/hostname` keeps the short name, as Debian does; some machines keep the full name there.

## /etc/hosts

```console runnable
$ cat /etc/hosts
127.0.0.1 localhost
::1 localhost ip6-localhost ip6-loopback
10.200.1.2 lab1
10.200.2.2 lab2
10.200.3.2 lab3
127.0.1.1 web1.lab.internal web1
```

**`/etc/hosts`** maps names to addresses, one address on a line, then its **canonical name**, the name an answer gives, then any **aliases**, all separated by spaces or tabs; `#` starts a comment. The lab wrote the three machines `lab1` to `lab3` here, one for each node, until the DNS module gives them a server. Add a database's name, and two lines for one name:

```sh runnable
cat > lab-hosts <<'EOF'
10.95.0.10  db.lab.internal db
10.95.0.20  web
10.95.0.21  web
EOF
sudo sh -c 'cat lab-hosts >> /etc/hosts'
```

**`getent`** looks a name up the way programs do, through the C library, and prints what it found:

```console runnable
$ getent hosts db
10.95.0.10      db.lab.internal db

$ getent hosts 10.95.0.10
10.95.0.10      db.lab.internal db

$ getent ahosts db
10.95.0.10      STREAM db.lab.internal
10.95.0.10      DGRAM
10.95.0.10      RAW

$ getent ahostsv4 web
10.95.0.20      STREAM web
10.95.0.20      DGRAM
10.95.0.20      RAW
10.95.0.21      STREAM
10.95.0.21      DGRAM
10.95.0.21      RAW

$ grep -v '^#' /etc/host.conf
order hosts,bind
multi on

$ ping -c 1 lab1
PING lab1 (10.200.1.2) 56(84) bytes of data.
64 bytes from lab1 (10.200.1.2): icmp_seq=1 ttl=64 time=0.027 ms

--- lab1 ping statistics ---
1 packets transmitted, 1 received, 0% packet loss, time 0ms
rtt min/avg/max/mdev = 0.027/0.027/0.027/0.000 ms
```

| Command | Asks the way |
| --- | --- |
| `getent hosts NAME` | `gethostbyname`, the old call: one name, its addresses, its aliases; an address finds its name |
| `getent ahosts NAME` | `getaddrinfo`, which programs use now: each address once for each kind of socket, stream (TCP), datagram (UDP) and raw, with the canonical name on the first |
| `getent ahostsv4 NAME`, `ahostsv6` | `getaddrinfo` for IPv4 or IPv6 alone |

The name `web` has two lines, and both came back: **`multi on`** in `/etc/host.conf` returns every line for a name, not the first alone. `ping lab1` found its address the same way.

## dig asks DNS alone

`dig` is a DNS client: it sends the question to the servers in `/etc/resolv.conf`, and reads nothing else. Give the machine a DNS server that does not answer, an address in the lab network where nothing is, and wait one second for it rather than the default five:

```console runnable
$ printf '%s\n' 'nameserver 10.200.1.99' 'options timeout:1 attempts:1' | sudo tee /etc/resolv.conf
nameserver 10.200.1.99
options timeout:1 attempts:1

$ dig +short +timeout=1 +tries=1 db
;; communications error to 10.200.1.99#53: timed out
;; no servers could be reached

$ getent -s files hosts db
10.95.0.10      db.lab.internal db

$ getent -s dns hosts db

$ echo $?
2
```

`ping db` and `ssh db` find `db` in `/etc/hosts`, and `dig db` asks DNS, which knows nothing of it. **`getent -s SOURCE`** asks one source alone: `files` is `/etc/hosts`, `dns` the DNS server, and exit status 2 means not found. The DNS module reads `/etc/resolv.conf` and `dig` closely.

## The order of the sources

```console runnable
$ grep -v '^#' /etc/nsswitch.conf | grep .
passwd:         files
group:          files
shadow:         files
gshadow:        files
hosts:          files dns
networks:       files
protocols:      db files
services:       db files
ethers:         db files
rpc:            db files
netgroup:       nis

$ ls /usr/lib/*-linux-gnu/libnss_*
/usr/lib/aarch64-linux-gnu/libnss_compat.so.2  /usr/lib/aarch64-linux-gnu/libnss_files.so.2
/usr/lib/aarch64-linux-gnu/libnss_dns.so.2     /usr/lib/aarch64-linux-gnu/libnss_hesiod.so.2

$ getent passwd learner
learner:x:1000:1000::/home/learner:/usr/bin/bash

$ getent services ssh
ssh                   22/tcp
```

**`/etc/nsswitch.conf`**, the name service switch, says where the C library looks for each kind of name: accounts in `passwd`, groups, host names in `hosts`, port names in `services`. Each source is a library, `libnss_files` for the files in `/etc`, `libnss_dns` for DNS, in a folder named for the processor, `aarch64` here, and they are asked in the order of the line. `hosts: files dns` reads `/etc/hosts`, and asks DNS when the name is not there. Time it, with the server that does not answer:

```console runnable
$ time getent ahosts db
10.95.0.10      STREAM db.lab.internal
10.95.0.10      DGRAM
10.95.0.10      RAW

real	0m0.001s
user	0m0.001s
sys	0m0.000s

$ time getent ahosts nosuch.example

real	0m1.004s
user	0m0.000s
sys	0m0.001s
```

`db` was in the file and came back at once; `nosuch.example` was not, went to DNS and waited the second out. Put DNS first, as a machine set up by hand sometimes has it:

```console runnable
$ sudo sed -i 's/^hosts:.*/hosts:          dns files/' /etc/nsswitch.conf

$ time getent ahosts db
10.95.0.10      STREAM db.lab.internal
10.95.0.10      DGRAM
10.95.0.10      RAW

real	0m1.007s
user	0m0.000s
sys	0m0.001s
```

Now every name waits for DNS first, `db` too: with a server down, every connection a machine makes starts a second late, and up to ten with the defaults, five seconds and two attempts. Each source answers with a **status**, and an **action** in brackets after a source says what to do on one:

| Status | Means |
| --- | --- |
| `SUCCESS` | Found; the default action is `return` |
| `NOTFOUND` | Asked, and the name is not there; the default is `continue` to the next source |
| `UNAVAIL` | The source cannot be asked: no file, no server; `continue` |
| `TRYAGAIN` | Busy, or a temporary failure; `continue` |

```console runnable
$ sudo sed -i 's/^hosts:.*/hosts:          files [NOTFOUND=return] dns/' /etc/nsswitch.conf

$ time getent ahosts nosuch.example

real	0m0.001s
user	0m0.001s
sys	0m0.000s

$ echo $?
2
```

**`[NOTFOUND=return]`** after `files` ends the lookup when the name is not in `/etc/hosts`, so DNS is never asked at all. A desktop Ubuntu puts it after `mdns4_minimal`, which asks the machines on the local network for names that end in `.local`: such a name that no machine answers for ends there, and never goes to DNS, and every other name goes on to `dns`:

```sh
hosts:          files mdns4_minimal [NOTFOUND=return] dns
```

systemd's own sources ask systemd-resolved, and fall back to the files and DNS only when it is not running, with `[!UNAVAIL=return]`, a `!` for "any status but":

```sh
hosts:          mymachines resolve [!UNAVAIL=return] files myhostname dns
```

**`myhostname`** answers for the machine's own name, `localhost` and `_gateway`, its default route's router, without any file; this machine has only the four libraries above. Put the line back as it was:

```console runnable
$ sudo sed -i 's/^hosts:.*/hosts:          files dns/' /etc/nsswitch.conf

$ grep '^hosts' /etc/nsswitch.conf
hosts:          files dns

$ exit
logout
```

## Cleaning up

```console runnable
$ lab stop
```

The hostname, the lines in `/etc/hosts`, the DNS server and the order of the sources went with the machine.

## Mistakes

- **Renaming a machine with `hostname` alone.** The kernel's name changes until the next boot: `hostnamectl set-hostname` writes `/etc/hostname` too.
- **Editing `/etc/hostname` and expecting the name to change.** It is read at boot; `hostnamectl` changes both.
- **A hostname with no line in `/etc/hosts` and no DNS.** sudo warns `unable to resolve host` on every command, and `hostname -f` fails: the `127.0.1.1` line, with the new name, when you rename a machine.
- **Testing a name in `/etc/hosts` with `dig`.** `dig` asks DNS alone: `getent hosts NAME`.
- **`dns` before `files` in the `hosts` line.** Every name waits for DNS first, and with a DNS server down every connection waits.
- **`[NOTFOUND=return]` where it was not meant.** After `files` it keeps every name that is not in `/etc/hosts` from DNS.
- **A second line for a name, to change its address.** With `multi on` both come back; change the line, or delete the old one.

## Check yourself

```quiz
id: hn-kinds
question: "You run `sudo hostname test1` on a server whose `/etc/hostname` says `web1`, and reboot it. What is its name?"
options:
  - text: "`web1`: `hostname` changed only the kernel's transient name, and the boot read `/etc/hostname`"
    correct: true
  - "`test1`, as `hostname` writes `/etc/hostname`"
  - "`test1.web1`"
  - "None until someone sets one"
explain: "`sudo hostnamectl set-hostname test1` would have changed both."
```

```quiz
id: hn-fqdn
question: "On a machine with no DNS server, `hostname -f` prints `Temporary failure in name resolution`. What makes it print `web1.example.internal`?"
options:
  - text: "A line `127.0.1.1 web1.example.internal web1` in `/etc/hosts`"
    correct: true
  - "`sudo hostnamectl set-hostname --pretty web1.example.internal`"
  - "`search example.internal` in `/etc/hostname`"
  - "Nothing: `hostname -f` needs DNS"
explain: "`hostname -f` looks the hostname up and prints the canonical name the answer gives; the first name after the address in `/etc/hosts` is it."
```

```quiz
id: hn-canon
question: "`/etc/hosts` has `10.0.0.5 db.example.internal db pg`. What does `getent hosts pg` print?"
options:
  - text: "`10.0.0.5        db.example.internal db pg`: the address, the canonical name and the aliases"
    correct: true
  - "`10.0.0.5        pg`"
  - "Nothing: only the first name after the address is looked up"
  - "`pg.example.internal`"
explain: "Every name on the line finds it; the first is the canonical name."
```

```quiz
id: hn-dig
question: "`ping db` reaches 10.95.0.10, and `dig db` says `no servers could be reached`. Why?"
options:
  - text: "`ping` finds names through nsswitch, which reads `/etc/hosts`; `dig` asks the DNS servers in `/etc/resolv.conf` alone"
    correct: true
  - "`dig` needs root"
  - "`db` is an alias, and `dig` reads only canonical names"
  - "`ping` keeps a cache of names"
explain: "`getent hosts db` asks the way `ping` does."
```

```quiz
id: hn-first
question: "A machine has `hosts: dns files`, and its DNS server goes down. What happens to a connection to a name in `/etc/hosts`?"
options:
  - text: "It waits for the DNS server's timeout first, then finds the name in the file"
    correct: true
  - "It fails, as DNS is asked first"
  - "It is as quick as before, since the name is in the file"
  - "It uses the address DNS gave last time"
explain: "`hosts: files dns` reads the file first, and asks DNS only for the other names."
```

```quiz
id: hn-notfound
question: "With `hosts: files [NOTFOUND=return] dns`, what happens to a name that is not in `/etc/hosts`?"
options:
  - text: "The lookup ends with not found, and DNS is never asked"
    correct: true
  - "DNS is asked, as it is the next source"
  - "The lookup waits and tries the file again"
  - "The C library refuses the line"
explain: "`[NOTFOUND=return]` turns `files`' not found into the answer. Without it, the default is to go on to the next source."
```

```command
id: hn-set-cmd
question: "Set the machine's static and transient hostname to `db2`."
accept:
  - "sudo hostnamectl set-hostname db2"
  - "hostnamectl set-hostname db2"
  - "sudo hostnamectl hostname db2"
pattern: '^(sudo )?hostnamectl (set-hostname|hostname) db2$'
explain: "`hostname db2` would change the transient name alone, until the next boot."
```

```command
id: hn-getent-cmd
question: "Look `db` up the way programs do, through `/etc/nsswitch.conf`, and print its addresses and names."
accept:
  - "getent hosts db"
  - "getent ahosts db"
  - "getent ahostsv4 db"
pattern: '^getent (hosts|ahosts|ahostsv4|ahostsv6) db$'
explain: "`dig db` would ask DNS alone."
```

## Practice

```task
id: hn-name
title: A name and a domain
goal: |
  In the lab machine, give the machine the static hostname `app1`, and make `hostname -f` print `app1.lab.internal`, without a DNS server.
setup: |
  lab stop
hints:
  - '`hostnamectl set-hostname` changes `/etc/hostname` and the kernel''s name together.'
  - '`hostname -f` looks the name up: `/etc/hosts` needs a line for it, with the full name first.'
checks:
  - name: /etc/hostname and the kernel say app1
    run: lab run 'cat /etc/hostname; hostname'
    expect: |
      app1
      app1
  - name: hostname -f prints app1.lab.internal
    run: lab run 'hostname -f 2>&1'
    expect: app1.lab.internal
  - name: hostname -d prints lab.internal
    run: lab run 'hostname -d 2>&1'
    expect: lab.internal
solution: |
  lab run 'hostnamectl set-hostname app1'
  lab run 'printf "%s\n" "127.0.1.1 app1.lab.internal app1" >> /etc/hosts'
  lab run 'hostname -f'
```

```task
id: hn-hosts
title: Names for two services
goal: |
  In the lab machine, make `api.lab.internal`, with the short name `api`, find `10.97.0.10`, and make `cache` find both `10.97.0.11` and `10.97.0.12`, without a DNS server.
setup: |
  lab stop
hints:
  - 'One line in `/etc/hosts` for each address: the address, the canonical name, then the aliases.'
  - '`cache` needs two lines, one for each address.'
  - '`getent hosts api` and `getent ahostsv4 cache` read them as programs do.'
checks:
  - name: api finds 10.97.0.10, with the canonical name api.lab.internal
    run: lab run 'getent hosts api | tr -s " "'
    expect: 10.97.0.10 api.lab.internal api
  - name: api.lab.internal finds 10.97.0.10
    run: lab run 'getent ahostsv4 api.lab.internal | awk "NR == 1 { print \$1 }"'
    expect: 10.97.0.10
  - name: cache finds 10.97.0.11 and 10.97.0.12
    run: |
      lab run 'getent ahostsv4 cache | awk "\$2 == \"STREAM\" { print \$1 }" | sort'
    expect: |
      10.97.0.11
      10.97.0.12
solution: |
  lab run 'printf "%s\n" "10.97.0.10 api.lab.internal api" "10.97.0.11 cache" "10.97.0.12 cache" >> /etc/hosts'
  lab run 'getent hosts api'
  lab run 'getent ahostsv4 cache'
```

```task
id: hn-order
title: Every name a second late
goal: |
  In the lab machine, the DNS server in `/etc/resolv.conf` does not answer, and every name takes a second to look up, `lab1` too, which is in `/etc/hosts`. Make the names in `/etc/hosts` answer at once, and keep DNS for the others. Leave `/etc/resolv.conf` as it is.
setup: |
  lab stop
  lab run 'printf "%s\n" "nameserver 10.200.1.99" "options timeout:1 attempts:1" > /etc/resolv.conf; sed -i "s/^hosts:.*/hosts:          dns files/" /etc/nsswitch.conf'
hints:
  - '`grep ^hosts /etc/nsswitch.conf` shows the order of the sources.'
  - '`time getent ahosts lab1` shows the wait.'
checks:
  - name: lab1 answers within 0.8 seconds
    run: lab run 'timeout 0.8 getent ahostsv4 lab1 | awk "NR == 1 { print \$1 }"'
    expect: 10.200.1.2
  - name: the hosts line asks files before dns
    run: lab run 'sed -n "s/^hosts:[[:space:]]*//p" /etc/nsswitch.conf'
    match: 'files(\s+\S+)*\s+dns(\s.*)?'
  - name: /etc/resolv.conf still names 10.200.1.99
    run: lab run 'grep "^nameserver" /etc/resolv.conf'
    expect: nameserver 10.200.1.99
solution: |
  lab run 'grep "^hosts" /etc/nsswitch.conf'
  lab run 'sed -i "s/^hosts:.*/hosts:          files dns/" /etc/nsswitch.conf'
  lab run 'getent ahostsv4 lab1'
```
