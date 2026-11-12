---
id: unused-network-services
title: Turning off unused services
summary: "Every port a machine listens on is a program strangers can talk to. Find out which systemd unit opens each one, including the sockets systemd holds itself and hands to a service when someone connects, turn off what isn't needed so it stays off, read the SysV and inetd ways older systems did the same, run a service from xinetd, and limit who may reach it with TCP wrappers' hosts.allow and hosts.deny."
minutes: 55
objectives:
  - Say what socket activation is, and find the socket unit that opens a port with `systemctl list-sockets` and `ss -tlnp`
  - Turn a service off so that it stays off, with `systemctl disable --now` on its socket, path and service units, and `systemctl mask`
  - Say what `/etc/inittab`, `/etc/init.d` and the `rc` directories were for, and how `systemctl disable` keeps them in step
  - Run and switch off a service under xinetd, from `/etc/xinetd.conf` and `/etc/xinetd.d`
  - Allow and deny clients with `/etc/hosts.allow` and `/etc/hosts.deny`, test rules with `tcpdmatch` and `tcpdchk`, and say which programs still read them
sources:
  - title: "systemd.socket(5)"
    url: https://www.freedesktop.org/software/systemd/man/latest/systemd.socket.html
  - title: "systemctl(1)"
    url: https://www.freedesktop.org/software/systemd/man/latest/systemctl.html
  - title: "xinetd.conf(5)"
    url: https://manpages.debian.org/unstable/xinetd/xinetd.conf.5.en.html
  - title: "hosts_access(5)"
    url: https://manpages.debian.org/unstable/libwrap0-dev/hosts_access.5.en.html
  - title: "tcpd(8), tcpdmatch(8), tcpdchk(8)"
    url: https://manpages.debian.org/unstable/tcpd/tcpdchk.8.en.html
  - title: "update-rc.d(8)"
    url: https://manpages.debian.org/unstable/init-system-helpers/update-rc.d.8.en.html
  - title: "LPIC-1 objectives 110.1 and 110.2"
    url: https://www.lpi.org/our-certifications/exam-102-objectives/
resources:
  - title: "systemd for Administrators: Socket Activated Internet Services and OS Containers"
    url: https://0pointer.de/blog/projects/inetd.html
    kind: article
    note: "Lennart Poettering on how a socket unit with Accept=yes does what inetd did."
---

## Fewer doors

The first lesson of the module listed what a machine listens on and found the program behind each port. This one switches off what isn't needed, so that it stays off after a reboot and after the next package upgrade. A service that isn't running can't be attacked, however many holes it has; that is the cheapest hardening there is. For what must stay, it limits who can reach it.

It works in the lab machine, which `lab stop` resets. Install `nmap` and two old tools for later, xinetd and TCP wrappers' `tcpd`, from the archive copy:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo apt-get update -qq; sudo DEBIAN_FRONTEND=noninteractive apt-get install -qq -y nmap xinetd tcpd > /dev/null 2>&1
```

Every command below runs in `lab1`, until the last `exit`. The lab machine boots with its packages' services switched off, which a real one doesn't. A unit's **preset** is what its package wants at install, and the lab image skipped that step:

```console runnable
$ systemctl list-unit-files --type=socket --no-pager | head -4
UNIT FILE                            STATE     PRESET
cups.socket                          disabled  enabled
dbus.socket                          static    -
ssh.socket                           disabled  enabled

$ systemctl list-unit-files 'cups*' --no-pager
UNIT FILE    STATE    PRESET
cups.path    disabled enabled
cups.service disabled enabled
cups.socket  disabled enabled

3 unit files listed.
```

On an ordinary install, `cups.socket` and `cups.service`, the printing system, and `ssh.socket` would all be enabled. Start them, as a fresh install would have:

```console runnable
$ sudo systemctl start ssh.socket cups.service

$ sudo ss -tlnp
State          Recv-Q          Send-Q                   Local Address:Port                   Peer Address:Port         Process
LISTEN         0               4096                         127.0.0.1:631                         0.0.0.0:*             users:(("cupsd",pid=356,fd=7))
LISTEN         0               4096                           0.0.0.0:22                          0.0.0.0:*             users:(("systemd",pid=1,fd=76))
LISTEN         0               4096                              [::]:22                             [::]:*             users:(("systemd",pid=1,fd=77))
LISTEN         0               4096                             [::1]:631                            [::]:*             users:(("cupsd",pid=356,fd=6))
```

Two programs listen. xinetd is running too, but every service in its files is switched off, so it listens on nothing; the xinetd section comes to it. The printing scheduler, `cupsd`, is only on the loopback addresses, which another machine can't reach, but any user of this one can. And port 22 belongs to `systemd`, PID 1, not to `sshd`.

## Socket activation

systemd can open a service's listening socket itself and start the service only when the first connection arrives. The socket lives in a **socket unit**, named like the service, `ssh.socket` for `ssh.service`:

```console runnable
$ systemctl cat ssh.socket --no-pager | grep -v '^#' | grep .
[Unit]
Description=OpenBSD Secure Shell server socket
Before=sockets.target ssh.service
ConditionPathExists=!/etc/ssh/sshd_not_to_be_run
[Socket]
ListenStream=0.0.0.0:22
ListenStream=[::]:22
BindIPv6Only=ipv6-only
Accept=no
FreeBind=yes
[Install]
WantedBy=sockets.target
RequiredBy=ssh.service

$ systemctl is-active ssh.service
inactive
```

- **`ListenStream=`**: a TCP port, an address and port, or a path for a Unix socket. `ListenDatagram=` is UDP.
- **`Accept=no`**: when a connection comes, start the service once and hand it the listening socket; it accepts every connection from then on. `Accept=yes` is the other model, below.
- **`WantedBy=sockets.target`**: enabling it starts it at boot. **`RequiredBy=ssh.service`** makes starting the service start the socket too.

`ssh.service` isn't running. Connect to port 22, as an SSH client would; `nc` prints whatever the server sends first:

```console runnable
$ nc -w 2 10.200.1.2 22 < /dev/null
SSH-2.0-OpenSSH_10.2p1 Ubuntu-2ubuntu3.7

$ systemctl is-active ssh.service
active

$ sudo ss -tlnp | grep ':22 '
LISTEN 0      4096         0.0.0.0:22        0.0.0.0:*    users:(("sshd",pid=405,fd=3),("systemd",pid=1,fd=76))
LISTEN 0      4096            [::]:22           [::]:*    users:(("sshd",pid=405,fd=4),("systemd",pid=1,fd=77))
```

The server's banner, and now `sshd` is running and shares the socket with systemd. Booting is faster this way, since nothing starts until it's wanted, and a service can restart without a moment where the port is closed. It also means that **a service that isn't running can still be listening**: `ss` names systemd, not the service, and `systemctl list-sockets` lists every socket systemd holds and the unit each one starts:

```console runnable
$ systemctl list-sockets --no-pager | grep -v systemd
LISTEN                                       UNIT                                 ACTIVATES
0.0.0.0:22                                   ssh.socket                           ssh.service
[::]:22                                      ssh.socket                           ssh.service
/run/cups/cups.sock                          cups.socket                          cups.service
/run/dbus/system_bus_socket                  dbus.socket                          dbus.service
/run/host/unix-export/ssh                    sshd-unix-export.socket              -
/run/ssh-unix-local/socket                   sshd-unix-local.socket               -

22 sockets listed.
Pass --all to see loaded but inactive sockets, too.
```

`sshd-unix-export.socket` and `sshd-unix-local.socket` are SSH over a Unix socket, which only a program on the machine, or the machine's own host, can reach, and which is how `lab` gets in; leave those.

### Accept=yes: one service per connection

With **`Accept=yes`**, systemd accepts each connection itself and starts a new instance of a **template** service for it, `NAME@.service`, with the connection as its standard input and output. The program needn't know anything about networks. Make one that greets whoever connects:

```console runnable
$ printf '[Socket]\nListenStream=7777\nAccept=yes\n\n[Install]\nWantedBy=sockets.target\n' | sudo tee /etc/systemd/system/hello.socket
[Socket]
ListenStream=7777
Accept=yes

[Install]
WantedBy=sockets.target

$ printf '[Service]\nExecStart=/usr/bin/echo hello from %%n\nStandardOutput=socket\n' | sudo tee /etc/systemd/system/hello@.service
[Service]
ExecStart=/usr/bin/echo hello from %n
StandardOutput=socket

$ sudo systemctl daemon-reload; sudo systemctl start hello.socket

$ nc -w 2 127.0.0.1 7777 < /dev/null; nc -w 2 127.0.0.1 7777 < /dev/null
hello from hello@0-4106-127.0.0.1:7777-127.0.0.1:37674.service
hello from hello@1-8208-127.0.0.1:7777-127.0.0.1:37678.service

$ sudo journalctl -u 'hello@*' -o cat --no-pager
Started hello@0-4106-127.0.0.1:7777-127.0.0.1:37674.service - 127.0.0.1:37674.
hello@0-4106-127.0.0.1:7777-127.0.0.1:37674.service: Deactivated successfully.
Started hello@1-8208-127.0.0.1:7777-127.0.0.1:37678.service - 127.0.0.1:37678.
hello@1-8208-127.0.0.1:7777-127.0.0.1:37678.service: Deactivated successfully.
```

`%n` in a unit is the unit's full name, and `%%` is how `printf` writes one `%`. Each connection got an instance of its own, named after a counter, the connection's addresses and ports, and each ended when `echo` did. This is what **inetd** did, which the xinetd section comes to.

## Switching off so it stays off

Stop `ssh.service` and see what happens:

```console runnable
$ sudo systemctl stop ssh.service
Stopping 'ssh.service', but its triggering units are still active:
ssh.socket

$ systemctl is-active ssh.service ssh.socket
inactive
active

$ nc -w 2 10.200.1.2 22 < /dev/null
SSH-2.0-OpenSSH_10.2p1 Ubuntu-2ubuntu3.7

$ systemctl is-active ssh.service
active
```

`systemctl` warned that the socket was still active, and the next connection started the service again. A socket-activated service is switched off at its socket. And `stop` lasts until the next boot; **`disable`** removes the links that start it at boot, and **`--now`** stops it as well:

```console runnable
$ sudo systemctl disable --now ssh.socket ssh.service hello.socket
Synchronizing state of ssh.service with SysV service script with /usr/lib/systemd/systemd-sysv-install.
Executing: /usr/lib/systemd/systemd-sysv-install disable ssh
Disabling 'ssh.service', but its triggering units are still active:
ssh.socket

$ sudo ss -tln | grep -c -E ':(22|7777) '
0
```

The warning is printed before the socket stops, and the count shows nothing is left on either port. The two lines about SysV are for the next section.

CUPS has three units, a socket for its Unix socket, a **path unit**, which starts the service when a file appears in its spool directory, and the service. On a server with no printers, all three go:

```console runnable
$ sudo systemctl disable --now cups.socket cups.path cups.service
Synchronizing state of cups.service with SysV service script with /usr/lib/systemd/systemd-sysv-install.
Executing: /usr/lib/systemd/systemd-sysv-install disable cups
Disabling 'cups.service', but its triggering units are still active:
cups.socket

$ systemctl is-active cups.socket cups.path cups.service
inactive
inactive
inactive
```

A disabled unit can still be started, by hand or because another unit wants it. **`mask`** links the unit's name to `/dev/null`, so it can't be started at all until it's unmasked:

```console runnable
$ sudo systemctl mask cups.service
Created symlink '/etc/systemd/system/cups.service' → '/dev/null'.

$ sudo systemctl start cups.service
Failed to start cups.service: Unit cups.service is masked.

$ sudo systemctl unmask cups.service
Removed '/etc/systemd/system/cups.service'.
```

Surer than all of these is to remove the package, `apt purge cups`: nothing installed, nothing to start, and nothing to patch. That's the right answer when a package came with the install and nobody uses it.

### Before systemd

Older systems started services with **SysV init**, whose configuration was **`/etc/inittab`**: the default **runlevel**, a number for the set of services to run (2 to 5 for multi-user, 1 for single-user, 0 halt, 6 reboot), and the `getty` lines for the consoles. systemd doesn't read it, and Ubuntu doesn't have one:

```console runnable
$ ls /etc/inittab
ls: cannot access '/etc/inittab': No such file or directory

$ ls /etc/init.d
anacron  atd  chrony  cron  cups  dbus  fio  procps  quota  quotarpc  rsync  screen-cleanup  ssh  x11-common  xinetd

$ ls /etc/rc2.d | head -5
K01cups
K01fio
K01ssh
S01anacron
S01atd
```

Each service had a shell script in **`/etc/init.d`**, which took `start`, `stop`, `restart` and `status`, and each runlevel a directory, `/etc/rc2.d` for runlevel 2, of links to those scripts: `S` for start, `K` for kill, and a number for the order. Disabling a service meant turning its `S` links into `K` links, which `update-rc.d NAME disable` does on Debian and `chkconfig NAME off` on Red Hat, and `service NAME stop` stopped it. Packages still ship scripts for systems without systemd, and systemd runs a script only for a service with no unit of its own. `K01cups` and `K01ssh` are the two services just disabled: `systemctl disable` ran `systemd-sysv-install`, which on Debian calls `update-rc.d`, so the links say the same as the units.

## xinetd

**inetd**, the *internet super-server*, listened on every port in `/etc/inetd.conf` and, when a connection came, started that line's program with the connection as its input and output, just as `Accept=yes` does. Small services didn't need a daemon each. **xinetd**, extended inetd, replaced it with a file per service, per-service limits and logging, and access rules. It's rare now, socket units having taken its job, but it still turns up. Its main file holds defaults and reads a directory:

```console runnable
$ grep -v '^#' /etc/xinetd.conf | grep .
defaults
{
}
includedir /etc/xinetd.d

$ ls /etc/xinetd.d
chargen  chargen-udp  daytime  daytime-udp  discard  discard-udp  echo  echo-udp  servers  services  time  time-udp

$ grep -v '^#' /etc/xinetd.d/daytime | grep .
service daytime
{
	disable		= yes
	type		= INTERNAL
	id		= daytime-stream
	socket_type	= stream
	protocol	= tcp
	user		= root
	wait		= no
}
service daytime
{
	disable		= yes
	type		= INTERNAL
	id		= daytime-dgram
	socket_type	= dgram
	protocol	= udp
	user		= root
	wait		= yes
}
```

Each file holds `service` blocks. These are xinetd's **internal** services, old test protocols it answers itself: `daytime` sends the date, `echo` sends back what it gets, `chargen` sends characters until the other side hangs up, `discard` reads and drops. Each has a TCP and a UDP version, and the `id` tells them apart. All of them are `disable = yes`. A service that runs a program has `server =` and `server_args =` instead of `type = INTERNAL`. Switch on daytime, both versions, and restart xinetd:

```console runnable
$ sudo sed -i 's/disable\t\t= yes/disable\t\t= no/' /etc/xinetd.d/daytime

$ sudo systemctl restart xinetd; timeout 5 sh -c 'until ss -tln | grep -q ":13 "; do sleep 0.2; done'

$ sudo ss -tulnp | grep xinetd
udp   UNCONN 0      0                  *:13              *:*    users:(("xinetd",pid=1019,fd=6))
tcp   LISTEN 0      64                 *:13              *:*    users:(("xinetd",pid=1019,fd=5))

$ nc -w 2 10.200.1.2 13 < /dev/null
08 NOV 2026 01:09:16 UTC

$ sudo journalctl -t xinetd -n 2 -o cat --no-pager
2.3.15.4 started with libwrap loadavg labeled-networking options compiled in.
Started working: 2 available services
```

The `until` loop waits for the port: xinetd's unit is `Type=simple`, so `systemctl` returns as soon as the program has started, before it has read its files and opened its sockets. xinetd itself listens on 13, TCP and UDP, and answers. To switch one service off, set `disable = yes` and reload; to switch xinetd off, disable its unit. Its SysV link is an `S` link for now:

```console runnable
$ ls /etc/rc2.d | grep xinetd
S01xinetd
```

That comes at the end of the lesson; daytime is needed for the next section first.

## TCP wrappers

**TCP wrappers** check a client's address against two files before a service answers it. A service built with the library, **libwrap**, checks itself; for one that isn't, inetd ran **`tcpd`** instead, with the real program as its argument, and `tcpd` checked and then ran it. xinetd was built with the library:

```console runnable
$ ldd /usr/sbin/xinetd | grep wrap
	libwrap.so.0 => /usr/lib/aarch64-linux-gnu/libwrap.so.0 (0x0000ffffa9f70000)

$ grep -v '^#' /etc/hosts.allow /etc/hosts.deny
/etc/hosts.allow:
/etc/hosts.deny:
```

Both files are only comments. The rules are `daemons: clients`, and the order is everything:

1. If a rule in **`/etc/hosts.allow`** matches, the client is allowed.
2. Otherwise, if a rule in **`/etc/hosts.deny`** matches, it's refused.
3. Otherwise, it's allowed.

So the usual setup is a list of what's allowed in `hosts.allow` and `ALL: ALL` in `hosts.deny`. A client can be an address, a network such as `10.200.1.` or `10.200.1.0/255.255.255.0`, a name, or a wildcard: `ALL`, `LOCAL`, `KNOWN`, `UNKNOWN`, `PARANOID`, and `EXCEPT` makes exceptions. Let daytime answer only the machine itself:

```console runnable
$ echo 'daytime: 127.0.0.1' | sudo tee -a /etc/hosts.allow
daytime: 127.0.0.1

$ echo 'daytime: ALL' | sudo tee -a /etc/hosts.deny
daytime: ALL

$ nc -w 2 127.0.0.1 13 < /dev/null
08 NOV 2026 01:09:17 UTC

$ nc -w 2 10.200.1.2 13 < /dev/null

$ sudo journalctl -t xinetd -n 1 -o cat --no-pager
libwrap refused connection to daytime-stream (libwrap=daytime) from ::ffff:10.200.1.2
```

The files are read for every connection, so the rules work at once, with no restart. A refused client sees its connection accepted and then closed with nothing sent. The log says why, and shows two things worth knowing. The daemon name the rules match, `libwrap=daytime`, is xinetd's service name, not the `id`: a rule for `daytime-stream` would match nothing. And the address is IPv6, the IPv4 address mapped into it, since xinetd listens on IPv6 for both; libwrap matches it against IPv4 rules anyway.

`tcpdmatch` says what the files decide for a daemon and a client, without a connection; `tcpdchk` checks the files and, with `-v`, lists every rule with its file and line. Its first line is about `/etc/inetd.conf`, which it would check too, and which this machine doesn't have:

```console runnable
$ tcpdmatch daytime 10.200.1.2
client:   address  10.200.1.2
server:   process  daytime
access:   denied

$ tcpdmatch daytime 127.0.0.1
client:   address  127.0.0.1
server:   process  daytime
access:   granted

$ tcpdchk -v
Using network configuration file: (null)

>>> Rule /etc/hosts.allow line 11:
daemons:  daytime
clients:  127.0.0.1
access:   granted

>>> Rule /etc/hosts.deny line 18:
daemons:  daytime
clients:  ALL
access:   denied
```

Few programs read these files any more. OpenSSH removed libwrap in 2014, so `hosts.deny` doesn't protect `sshd`:

```console runnable
$ ldd /usr/sbin/sshd | grep -c wrap
0
```

`sshd`'s own `AllowUsers` and `Match Address` settings, in [[ssh]], and the firewall, in [[firewalls]], do this job now, and the firewall does it for every program at once. Take the rules out, and switch xinetd off:

```console runnable
$ sudo sed -i '/^daytime: /d' /etc/hosts.allow /etc/hosts.deny

$ sudo systemctl disable --now xinetd
Synchronizing state of xinetd.service with SysV service script with /usr/lib/systemd/systemd-sysv-install.
Executing: /usr/lib/systemd/systemd-sysv-install disable xinetd
Removed '/etc/systemd/system/multi-user.target.wants/xinetd.service'.

$ ls /etc/rc2.d | grep xinetd
K01xinetd

$ nmap -n 10.200.1.2
Starting Nmap 7.98 ( https://nmap.org ) at 2026-11-08 01:09 +0000
Nmap scan report for 10.200.1.2
Host is up (0.000046s latency).
All 1000 scanned ports on 10.200.1.2 are in ignored states.
Not shown: 1000 closed tcp ports (conn-refused)

Nmap done: 1 IP address (1 host up) scanned in 0.03 seconds
```

`S01xinetd` became `K01xinetd`, as for ssh and cups. And `nmap`, from the first lesson of the module, finds nothing answering on any of the thousand ports it tries.

Leave the lab machine:

```console runnable
$ exit
logout
```

```quiz
id: un-socket-owner
question: "`ss -tlnp` shows port 22 owned by `systemd`, PID 1, and `sshd` isn't running. What does that mean?"
options:
  - text: "A socket unit holds the port, and systemd will start ssh.service when someone connects"
    correct: true
  - text: "Port 22 is closed"
  - text: "systemd has its own SSH server"
  - text: "sshd crashed and systemd kept the port"
explain: "Socket activation: systemd opens the listening socket and starts the service on the first connection."
```

```quiz
id: un-stop-service
question: "An administrator runs `systemctl stop ssh.service` on a machine using ssh.socket. What happens at the next connection to port 22?"
options:
  - text: "systemd starts ssh.service again, since the socket is still listening"
    correct: true
  - text: "The connection is refused"
  - text: "systemd answers the client itself"
  - text: "Nothing until the next boot"
explain: "The socket unit triggers the service. Switch it off with `systemctl disable --now ssh.socket ssh.service`."
```

```quiz
id: un-accept-yes
question: "What does `Accept=yes` in a socket unit do?"
options:
  - text: "systemd accepts each connection and starts a new instance of NAME@.service for it, with the connection as its input and output"
    correct: true
  - text: "Accept connections from any address"
  - text: "Start the service once and hand it the listening socket"
  - text: "Accept connections even when the service is masked"
explain: "That's the inetd model. Accept=no hands the listening socket to one service that accepts every connection itself."
```

```quiz
id: un-disable-mask
question: "What does `systemctl mask` add to `systemctl disable`?"
options:
  - text: "A masked unit can't be started at all, by hand or by another unit, until it's unmasked"
    correct: true
  - text: "It also stops the unit"
  - text: "It removes the package"
  - text: "It hides the unit from `systemctl list-units`"
explain: "disable removes the boot-time links; mask links the unit's name to /dev/null."
```

```quiz
id: un-rc-links
question: "In `/etc/rc2.d`, what does a link named `K01xinetd` say?"
options:
  - text: "In runlevel 2, the xinetd script is run with `stop`, first in order"
    correct: true
  - text: "xinetd is killed every 1 minute"
  - text: "xinetd is started at boot, first in order"
  - text: "xinetd is masked"
explain: "S links start a script, K links stop it, and the number orders them. update-rc.d manages them, and systemctl disable calls it."
```

```quiz
id: un-inetd
question: "What did inetd do for a small service like daytime?"
options:
  - text: "Listened on its port and started its program for each connection, with the connection as the program's input and output"
    correct: true
  - text: "Ran it as a daemon at boot"
  - text: "Filtered its packets"
  - text: "Logged its connections only"
explain: "One super-server for many ports, so small services needed no daemon each; systemd's Accept=yes socket does the same."
```

```quiz
id: un-wrapper-order
question: "`hosts.allow` has `daytime: 127.0.0.1` and `hosts.deny` has `ALL: ALL`. A client at 10.200.1.7 connects to daytime, then to a wrapped FTP server. What happens?"
options:
  - text: "Both are refused: no allow rule matches it, and ALL: ALL in hosts.deny does"
    correct: true
  - text: "daytime is refused and FTP is allowed"
  - text: "Both are allowed, since hosts.allow is read first"
  - text: "Both are allowed: the rules apply only after a restart"
explain: "hosts.allow first, then hosts.deny, then allow. The files are read for every connection."
```

```quiz
id: un-libwrap-name
question: "xinetd's daytime service has `id = daytime-stream`, and a rule `daytime-stream: ALL` in hosts.deny lets everyone in. Why?"
options:
  - text: "The name libwrap checks is the service name, daytime, not the id"
    correct: true
  - text: "hosts.deny is only read for UDP"
  - text: "xinetd's internal services skip libwrap"
  - text: "The rule needs a restart"
explain: "xinetd's log says libwrap=daytime. tcpdmatch daytime ADDRESS tests the right name."
```

```quiz
id: un-sshd-wrap
question: "Why doesn't `sshd: ALL` in `/etc/hosts.deny` keep anyone out of a current OpenSSH server?"
options:
  - text: "OpenSSH no longer links libwrap, so it never reads the files"
    correct: true
  - text: "sshd reads only hosts.allow"
  - text: "The daemon name is ssh, not sshd"
  - text: "Socket activation bypasses it"
explain: "Support was removed in 2014. sshd's own settings and the firewall do the job now."
```

## The commands

| Command | What it does |
| --- | --- |
| `ss -tulnp` | Listening sockets and the process that holds each |
| `systemctl list-sockets` | The sockets systemd holds and the unit each starts |
| `systemctl list-unit-files --type=socket` | Socket units with their state and preset |
| `systemctl disable --now UNIT...` | Stops units and stops them starting at boot |
| `systemctl mask`, `unmask` | Stops a unit being started at all, and undoes it |
| `ListenStream=`, `Accept=yes`, `NAME@.service` | A socket unit, and a service per connection |
| `/etc/inittab`, `/etc/init.d`, `/etc/rcN.d` | SysV init's configuration, scripts and runlevel links |
| `update-rc.d NAME disable`, `chkconfig NAME off` | Disables a SysV service on Debian and Red Hat |
| `/etc/xinetd.conf`, `/etc/xinetd.d/` | xinetd's defaults and one file per service |
| `/etc/hosts.allow`, `/etc/hosts.deny` | TCP wrappers' rules: allow first, then deny, else allow |
| `tcpdmatch DAEMON CLIENT`, `tcpdchk -v` | Tests and lists the wrapper rules |
| `nmap -n ADDRESS` | What answers from the network |

```mistakes
- **Stopping a socket-activated service and not its socket.** The next connection starts it again.
- **`stop` without `disable`.** The service is back after the next boot.
- **Disabling a unit that another unit pulls in.** It still starts; mask it, or remove the package.
- **Reading `ss` and missing ports systemd holds.** The process is `systemd`; `systemctl list-sockets` names the unit.
- **Writing wrapper rules for xinetd's `id`.** libwrap matches the service name.
- **Trusting hosts.deny to protect sshd.** OpenSSH doesn't read it; use sshd's settings and the firewall.
- **Disabling the sockets `lab` uses.** `sshd-unix-export.socket` and `sshd-unix-local.socket` are how a local manager gets in.
```

## Practice

These tasks work in the lab machine. Each one's setup stops it first, so it starts fresh. Make the change with `lab` and `sudo`, or from the node with `lab run`, which runs a command as root in the machine, then press **Check my work**.

```task
id: un-print-server
title: No printing on a server
goal: |
  In the lab machine, which is a server with no printers, CUPS is enabled and running, and a test socket `hello.socket` on port 7777, left from someone's experiment, is enabled too. Switch off every CUPS unit, socket, path and service, and the test socket, so that none of them is running or starts at boot. SSH, through `ssh.socket`, must keep working.
setup: |
  lab stop
  lab run "printf '[Socket]\nListenStream=7777\nAccept=yes\n\n[Install]\nWantedBy=sockets.target\n' > /etc/systemd/system/hello.socket && printf '[Service]\nExecStart=/usr/bin/echo hello\nStandardOutput=socket\n' > /etc/systemd/system/hello@.service && systemctl daemon-reload"
  lab run 'systemctl enable --now ssh.socket cups.socket cups.path cups.service hello.socket > /dev/null 2>&1'
hints:
  - '`systemctl list-unit-files "cups*"` lists the three CUPS units.'
  - '`systemctl disable --now` takes several units at once.'
  - '`ss -tln` should show only port 22.'
checks:
  - name: only port 22 listens, SSH answers there, and it starts at boot
    run: lab run 'ss -Htln | awk "{ print \$4 }" | sed "s/.*://" | sort -un; nc -w 2 10.200.1.2 22 < /dev/null | cut -d_ -f1; systemctl is-enabled ssh.socket'
    expect: |
      22
      SSH-2.0-OpenSSH
      enabled
  - name: no CUPS unit or test socket is running or enabled
    run: lab run 'for u in cups.socket cups.path cups.service hello.socket; do echo "$u $(systemctl is-active $u) $(systemctl is-enabled $u)"; done | sed "s/ masked$/ disabled/"'
    expect: |
      cups.socket inactive disabled
      cups.path inactive disabled
      cups.service inactive disabled
      hello.socket inactive disabled
solution: |
  lab run 'systemctl disable --now cups.socket cups.path cups.service hello.socket'
  lab run 'ss -tln'
```

```task
id: un-xinetd-trim
title: One xinetd service, not three
goal: |
  In the lab machine, xinetd answers TCP `daytime`, `echo` and `chargen`. Only daytime is wanted. Switch off echo and chargen in their files in `/etc/xinetd.d` and reload xinetd, leaving daytime on and xinetd running.
setup: |
  lab stop
  lab run 'apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -qq -y xinetd > /dev/null 2>&1'
  lab run "for s in daytime echo chargen; do sed -i '0,/disable\t\t= yes/s//disable\t\t= no/' /etc/xinetd.d/\$s; done; systemctl restart xinetd"
hints:
  - 'In each file the first `service` block is the TCP one; set its `disable` back to `yes`.'
  - '`systemctl reload xinetd` sends it a hangup signal, and it reads its files again.'
  - '`ss -tlnp` lists what xinetd listens on.'
checks:
  - name: xinetd listens only on daytime's port, 13, and daytime answers
    run: lab run 'timeout 5 sh -c "until [ \"\$(ss -Htlnp | grep -c xinetd)\" = 1 ]; do sleep 0.2; done"; ss -Htlnp | grep xinetd | awk "{ print \$4 }" | sed "s/.*://"; nc -w 2 127.0.0.1 13 < /dev/null | grep -c UTC'
    expect: |
      13
      1
  - name: echo and chargen are disabled in their files, and xinetd is running
    run: lab run 'grep -h -m1 -E "^\s+disable" /etc/xinetd.d/echo /etc/xinetd.d/chargen | tr -d "\t "; systemctl is-active xinetd'
    expect: |
      disable=yes
      disable=yes
      active
solution: |
  lab run "for s in echo chargen; do sed -i '0,/disable\t\t= no/s//disable\t\t= yes/' /etc/xinetd.d/\$s; done"
  lab run 'systemctl reload xinetd'
  lab run 'ss -tlnp'
```

```task
id: un-wrappers
title: daytime for this machine only
goal: |
  In the lab machine, xinetd answers TCP `daytime` to anyone. With TCP wrappers, let daytime answer only connections from the machine itself, 127.0.0.1, and refuse every other client of every wrapped service. Add to `/etc/hosts.allow` and `/etc/hosts.deny`; don't touch xinetd's files.
setup: |
  lab stop
  lab run 'apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -qq -y xinetd tcpd > /dev/null 2>&1'
  lab run "sed -i '0,/disable\t\t= yes/s//disable\t\t= no/' /etc/xinetd.d/daytime && systemctl restart xinetd"
hints:
  - 'The rule names the service, `daytime`, not its id.'
  - '`hosts.allow` is read first, then `hosts.deny`, and no match means allowed.'
  - '`tcpdmatch daytime 10.200.1.2` says what the files decide.'
checks:
  - name: 127.0.0.1 gets the time and 10.200.1.2 doesn't
    run: lab run 'timeout 5 sh -c "until ss -tln | grep -q \":13 \"; do sleep 0.2; done"; nc -w 2 127.0.0.1 13 < /dev/null | grep -c UTC; nc -w 2 10.200.1.2 13 < /dev/null | grep -c UTC'
    expect: |
      1
      0
  - name: any other wrapped service refuses everyone, and xinetd's daytime file is unchanged
    run: lab run 'tcpdmatch in.telnetd 127.0.0.1 | grep access; tcpdmatch daytime 10.200.1.2 | grep access; grep -c "disable.*= no" /etc/xinetd.d/daytime'
    expect: |
      access:   denied
      access:   denied
      1
solution: |
  lab run "echo 'daytime: 127.0.0.1' >> /etc/hosts.allow && echo 'ALL: ALL' >> /etc/hosts.deny"
  lab run 'tcpdmatch daytime 10.200.1.2; tcpdmatch daytime 127.0.0.1'
```
