---
id: time-synchronisation
title: "Time synchronisation"
summary: "Every computer's clock drifts. Set chrony up as a client and a server, read chronyc tracking and sources until each field means something, and know the systemd-timesyncd, pool.ntp.org and older ntpd names you'll meet on other machines."
minutes: 35
objectives:
  - Say why a clock needs synchronising, and how NTP measures an offset
  - Configure chrony as a client and as a server, and read its Ubuntu and Red Hat files
  - Read `chronyc tracking` and `chronyc sources`, field by field
  - Use the `pool.ntp.org` servers, and tell chrony from `systemd-timesyncd`
  - Read the older `ntpd`, `ntpdate`, `ntpq` and `/etc/ntp.conf`
sources:
  - title: "chrony.conf(5)"
    url: https://chrony-project.org/doc/4.6/chrony.conf.html
  - title: "chronyc(1)"
    url: https://chrony-project.org/doc/4.6/chronyc.html
  - title: "chronyd(8)"
    url: https://chrony-project.org/doc/4.6/chronyd.html
  - title: "timesyncd.conf(5)"
    url: https://www.freedesktop.org/software/systemd/man/latest/timesyncd.conf.html
resources:
  - title: "NTP Pool Project"
    url: https://www.ntppool.org/
    kind: docs
    note: "The volunteer servers behind `pool.ntp.org`, and how to choose a zone."
---

## Clocks drift

The crystal behind a computer's clock runs a little fast or a little slow, and how much depends on temperature. Tens of parts per million is normal, and that's a few seconds a day.

A few seconds matters. TLS certificates and Kerberos tickets fail when clocks disagree, a distributed database can pick the wrong write, and logs from two machines stop lining up.

The fix is NTP, the Network Time Protocol. A client sends a server a packet on UDP port 123, and the server answers with its own time. The client knows when it sent the packet and when the answer came back, so it can subtract the network delay and work out how far off it is.

It repeats this, and rather than jumping the clock it *slews* it. The kernel runs the clock very slightly fast or slow until the offset is gone, so time keeps moving forward. A jump is called a *step*. It's only safe at boot, because programs can see time go backward.

Servers are arranged in a hierarchy. A server with an atomic clock or GPS attached is *stratum 1*, a machine that gets its time from it is *stratum 2*, and so on. The stratum is a distance from the source and nothing else. A lower stratum doesn't always mean a better time.

## The tools you'll meet

| Name | What it is |
|---|---|
| `chronyd` and `chronyc` | chrony's daemon and client. The default on Ubuntu, Red Hat and most others |
| `systemd-timesyncd` | A small client only, in systemd. Can't serve time, and doesn't discipline the clock as tightly |
| `ntpd`, `ntpq`, `ntpdate` | The original NTP suite, and now NTPsec on some systems |

## Chrony's files on this Ubuntu

The lab machine has chrony installed. Look at the service first:

```console runnable
$ lab
Ubuntu 26.04 LTS
$ systemctl is-active chrony
inactive
$ sudo systemctl start chrony
$ systemctl is-active chrony
inactive
$ systemctl status chrony --no-pager | sed -n 1,3p
○ chrony.service - chrony, an NTP client/server
     Loaded: loaded (/usr/lib/systemd/system/chrony.service; disabled; preset: enabled)
     Active: inactive (dead)
$ systemctl cat chrony | grep -E '^Condition'
ConditionVirtualization=|!container
ConditionVirtualization=|wsl
$ grep SYNC_IN /etc/default/chrony
SYNC_IN_CONTAINER="no"
$ exit
logout
```

The service didn't start, and the unit's conditions say why. `ConditionVirtualization=|!container` means run only outside a container. The kernel's clock belongs to the machine, and a container isn't allowed to steer it (the last lesson's `date -s` was refused for the same reason). `SYNC_IN_CONTAINER` is the Debian package's own switch for the same thing.

The configuration is what you'd have on a real server, so read it:

```console runnable
$ lab run "grep -vE '^(#|$)' /etc/chrony/chrony.conf"
sourcedir /run/chrony-dhcp
sourcedir /etc/chrony/sources.d
keyfile /etc/chrony/chrony.keys
driftfile /var/lib/chrony/chrony.drift
ntsdumpdir /var/lib/chrony
logdir /var/log/chrony
maxupdateskew 100.0
rtcsync
makestep 1 3
leapseclist /usr/share/zoneinfo/leap-seconds.list
confdir /etc/chrony/conf.d
$ lab run 'ls /etc/chrony /etc/chrony/sources.d /etc/chrony/conf.d'
/etc/chrony:
chrony.conf  chrony.keys  conf.d  nts-bootstrap-staging-ubuntu.crt  nts-bootstrap-ubuntu.crt  sources.d

/etc/chrony/conf.d:
README	ubuntu-nts.conf

/etc/chrony/sources.d:
README	ubuntu-ntp-pools.sources
$ lab run "grep -E '^pool' /etc/chrony/sources.d/ubuntu-ntp-pools.sources"
pool 1.ntp.ubuntu.com iburst maxsources 1 nts prefer
pool 2.ntp.ubuntu.com iburst maxsources 1 nts prefer
pool 3.ntp.ubuntu.com iburst maxsources 1 nts prefer
pool 4.ntp.ubuntu.com iburst maxsources 1 nts prefer
pool ntp-bootstrap.ubuntu.com iburst maxsources 1 nts certset 1
$ lab run "grep -E '^#pool' /etc/chrony/sources.d/ubuntu-ntp-pools.sources"
#pool ntp.ubuntu.com        iburst maxsources 4
#pool 0.ubuntu.pool.ntp.org iburst maxsources 1
#pool 1.ubuntu.pool.ntp.org iburst maxsources 1
#pool 2.ubuntu.pool.ntp.org iburst maxsources 2
$ lab run 'ls /etc/chrony.conf /etc/ntp.conf'
ls: cannot access '/etc/chrony.conf': No such file or directory
ls: cannot access '/etc/ntp.conf': No such file or directory
```

| Line | Means |
|---|---|
| `sourcedir /etc/chrony/sources.d` | Read every `*.sources` file in this folder for servers |
| `sourcedir /run/chrony-dhcp` | Also use the NTP servers a DHCP server offered |
| `keyfile` | Keys for authenticating with a server, or for `chronyc` |
| `driftfile` | Where it saves how fast this crystal runs, so it starts right next boot |
| `ntsdumpdir` | Where it keeps NTS cookies between restarts |
| `logdir` | Where logs go, if a `log` line turns them on |
| `maxupdateskew 100.0` | Ignore a measurement whose estimate of the rate is worse than 100 ppm |
| `rtcsync` | Have the kernel copy the system clock to the hardware clock every eleven minutes |
| `makestep 1 3` | Step, rather than slew, if the offset is over 1 second, in the first 3 updates only |
| `leapseclist` | Where to read upcoming leap seconds |
| `confdir /etc/chrony/conf.d` | Read every `*.conf` file in this folder too |

`rtcsync` is the line the last lesson mentioned. `makestep` is what makes a machine right quickly after boot, when stepping is safe.

`ls` shows the file naming differs by family. Debian and Ubuntu use `/etc/chrony/chrony.conf`, and Red Hat, SUSE and most others use `/etc/chrony.conf`. It's the same format in both.

## Pools

A `pool` line names a DNS name that resolves to many servers, and chrony takes several of them. `iburst` sends a quick run of packets at the start, so it syncs in seconds rather than minutes.

Ubuntu's default uses its own pool with NTS, which authenticates the time with TLS, since plain NTP can be spoofed. The commented lines are the old form, which point at `pool.ntp.org`, the volunteer pool most machines used for years:

```text
pool 2.pool.ntp.org iburst
pool de.pool.ntp.org iburst
pool 0.rhel.pool.ntp.org iburst
```

`pool.ntp.org` has country zones (`de.`) and numbered names (`0.` to `3.`) to spread the load. Vendors get zones of their own (`rhel.`), so that their default doesn't overload the rest. A `server` line is the same idea for one named machine.

## A server and a client

Chrony's `-x` option stops it from touching the clock, and that's enough to run all of it in a container: it measures, chooses, and reports. Everything except the last step.

This lab has no route to the outside, so we'll serve time to ourselves. One daemon is the server, and one is its client. They run side by side on one machine, so each needs its own ports. The client's NTP `port 0` means it doesn't serve, and `cmdport` is what `chronyc` talks to:

```sh runnable
mkdir -p ~/lab/sync
cd ~/lab/sync
printf '%s\n' 'port 11123' 'local stratum 8' 'allow 127.0.0.1' 'cmdport 11124' 'bindcmdaddress 127.0.0.1' 'pidfile /run/lab-ntp-server.pid' 'driftfile /run/lab-ntp-server.drift' > server.conf
printf '%s\n' 'port 0' 'server 127.0.0.1 port 11123 iburst minpoll 1 maxpoll 2' 'cmdport 11125' 'bindcmdaddress 127.0.0.1' 'pidfile /run/lab-ntp-client.pid' 'driftfile /run/lab-ntp-client.drift' > client.conf
```

On the server, `local stratum 8` says "serve your own clock, as stratum 8, when you have no source". `allow` says who may ask. Without an `allow` line chrony doesn't serve at all, and this is how you make a machine a time server for a network, with `allow 192.168.1.0/24` and UDP port 123 open.

Start both inside the machine. `-f` picks the file, `-d` keeps the daemon in the foreground, and `systemd-run` makes each one a service of the machine, so that it outlives this shell:

```console runnable
$ lab
Ubuntu 26.04 LTS
$ sudo systemd-run --quiet --unit=ntp-server chronyd -d -x -f /home/learner/lab/sync/server.conf
$ sudo systemd-run --quiet --unit=ntp-client chronyd -d -x -f /home/learner/lab/sync/client.conf
$ systemctl is-active ntp-server ntp-client
active
active
$ for i in $(seq 40); do chronyc -h 127.0.0.1 -p 11125 -n sources | grep -q '^\^\*' && break; sleep 0.5; done
$ sudo journalctl -u ntp-client -o cat --no-pager | grep -E 'Selected|Enabled|Disabled|Frequency'
2026-11-07T06:46:20Z Disabled control of system clock
2026-11-07T06:46:21Z Selected source 127.0.0.1
$ exit
logout
```

Start them this way, not with `lab run`. A `lab` shell can't touch the clock, as the last lesson read. `lab run` holds the node's capabilities, and a daemon started through it without `-x` would steer the clock of every container on your Docker.

`Disabled control of system clock` is `-x` doing its job, and `Selected source 127.0.0.1` is the moment the client found its server.

## chronyc sources

`chronyc` asks a running daemon. `-h` and `-p` name its host and command port, since these aren't on the default. Leave them out here and you reach whichever daemon took the Unix socket last. On a normal machine you'd write `chronyc sources`:

```console runnable
$ lab run 'chronyc -h 127.0.0.1 -p 11125 sources'
MS Name/IP address         Stratum Poll Reach LastRx Last sample
===============================================================================
^* localhost                     8   1    17     1  +1251ns[+2779ns] +/- 9133ns
```

Each server chrony knows is a line:

| Column | Means |
|---|---|
| `M` | Mode: `^` a server, `=` a peer, `#` a local clock |
| `S` | State: `*` the one in use, `+` acceptable and combined, `-` acceptable and left out, `?` unusable, `x` a clock that seems wrong, `~` too variable |
| `Name/IP address` | The source |
| `Stratum` | The source's stratum |
| `Poll` | Log₂ of the interval between polls. `6` is every 64 seconds, `1` is every 2 |
| `Reach` | The last eight polls, as an octal bitmap |
| `LastRx` | Seconds since the last good sample |
| `Last sample` | Offset, adjusted offset and margin of error |

`Reach` is worth learning, since it's the first column to read when something's wrong. It's a shift register in octal: each poll shifts in a 1 for an answer or a 0 for silence. `377` is eight answers out of eight, and `0` means the server has never answered, which usually means a firewall or a wrong name. A source that's just started shows a small number that grows, because it's only had a few polls so far. That's what you see above.

`sourcestats` adds the long-term view:

```console runnable
$ lab run 'chronyc -h 127.0.0.1 -p 11125 sourcestats'
Name/IP Address            NP  NR  Span  Frequency  Freq Skew  Offset  Std Dev
==============================================================================
localhost                   4   3     2     +0.000     56.472     +0ns  1609ns
```

`NP` is the sample points kept, `Span` how many seconds they cover, `Frequency` and `Freq Skew` the estimated rate error and its uncertainty in ppm, and `Offset` and `Std Dev` where the source sits and how much it wanders.

## chronyc tracking

`tracking` is about this machine's clock:

```console runnable
$ lab run 'chronyc -h 127.0.0.1 -p 11125 tracking'
Reference ID    : 7F000001 (localhost)
Stratum         : 9
Ref time (UTC)  : Sat Nov 07 06:46:21 2026
System time     : 0.000005897 seconds fast of NTP time
Last offset     : +0.000001528 seconds
RMS offset      : 0.000001528 seconds
Frequency       : 0.817 ppm fast
Residual freq   : +0.000 ppm
Skew            : 56.473 ppm
Root delay      : 0.000017766 seconds
Root dispersion : 0.000026751 seconds
Update interval : 0.5 seconds
Leap status     : Normal
```

| Field | Means |
|---|---|
| `Reference ID` | The source in use, as a hex IP (`7F000001` is `127.0.0.1`) and a name |
| `Stratum` | This machine's stratum: its source's stratum, plus one |
| `Ref time (UTC)` | When the last measurement was made |
| `System time` | How far the system clock is from NTP time right now, which it's slewing away |
| `Last offset` | The offset at the last update |
| `RMS offset` | The long-term average offset |
| `Frequency` | How fast the system clock would run if not corrected, in ppm |
| `Residual freq` | The difference between the source's frequency and the one in use |
| `Skew` | The error bound on the frequency |
| `Root delay` | The total network delay to the stratum 1 |
| `Root dispersion` | The total error building up on the way from stratum 1 |
| `Update interval` | Seconds between updates to the clock |
| `Leap status` | `Normal`, `Insert second`, `Delete second` or `Not synchronised` |

Here `Stratum` is 9, which is the server's 8 plus one, and the delay is measured in microseconds because the "network" is the loopback interface. On a real machine, delays and offsets are in milliseconds.

If you want one number, `Leap status: Not synchronised` is the alarm. It means there's no usable source, and it's what a machine says when a firewall blocks UDP 123.

The server's side looks like this:

```console runnable
$ lab run 'chronyc -h 127.0.0.1 -p 11124 tracking | sed -n 1,3p'
Reference ID    : 7F7F0101 ()
Stratum         : 8
Ref time (UTC)  : Sat Nov 07 06:46:18 2026
$ lab run 'chronyc -h 127.0.0.1 -p 11125 activity'
200 OK
1 sources online
0 sources offline
0 sources doing burst (return to online)
0 sources doing burst (return to offline)
0 sources with unknown address
```

The server's `Reference ID` is `7F7F0101`, the special value for "I'm my own local clock". `activity` says how many sources are online.

## Making chrony do things

A few commands change a running daemon, and they need the local Unix socket that a real install has:

| Command | What it does |
|---|---|
| `chronyc makestep` | Step the clock now, rather than slewing it slowly |
| `chronyc burst 4/4` | Send a quick burst of measurements |
| `chronyc online` / `offline` | Tell it the network is up or down |
| `chronyc add server NAME iburst` | Add a source without editing a file |
| `chronyc clients` | List the clients a server has seen |

Over the UDP port we're using, they're refused:

```console runnable
$ lab run 'chronyc -h 127.0.0.1 -p 11125 makestep'
501 Not authorised
$ lab run 'chronyc -h 127.0.0.1 -p 11124 clients'
Hostname                      NTP   Drop Int IntL Last     Cmd   Drop Int  Last
===============================================================================
501 Not authorised
$ lab run 'systemctl stop ntp-server ntp-client; rm -f /run/lab-ntp-*'
```

`501 Not authorised` is the answer to anything that changes state when it comes from the network rather than the socket. `clients` is one of those. It's a good default: nobody on the network can step your clock through `chronyc`.

## systemd-timesyncd

`systemd-timesyncd` is a client and nothing more. Many cloud and desktop images run it because it's small, and it's what `timedatectl`'s `NTP service` line refers to on those systems. It's configured in `/etc/systemd/timesyncd.conf`:

```text
[Time]
NTP=0.pool.ntp.org 1.pool.ntp.org
FallbackNTP=ntp.ubuntu.com
```

and read through `timedatectl`:

```text
$ timedatectl timesync-status
       Server: 192.0.2.7 (0.pool.ntp.org)
Poll interval: 34min 8s (min: 32s; max 34min 8s)
         Leap: normal
      Stratum: 2
    Reference: 8F3A0C11
    Precision: 1us (-25)
Root distance: 12.2ms (max: 5s)
       Offset: +1.104ms
        Delay: 8.712ms
       Jitter: 1.391ms
```

Installing chrony removes it on this Ubuntu, because a machine should have one time service, and two fighting over the clock is worse than none. So in the lab machine, which has chrony's package, it's absent:

```console runnable
$ lab run 'timedatectl timesync-status 2>&1 | cut -c1-70'
Command requires systemd-timesyncd.service, but it is not available: T
$ lab run 'timedatectl show -p NTP -p CanNTP'
CanNTP=yes
NTP=no
$ lab run 'dpkg -l systemd-timesyncd 2>/dev/null | grep -c ^ii'
0
```

`timedatectl set-ntp true` starts whichever time service the system has. Use timesyncd for a client that only needs to be about right, and chrony for a server, a machine that sleeps and wakes, or one on a poor network.

## The older names

On older systems, and in plenty of documentation, you'll meet the original NTP suite. `ntpd` is the daemon, and `/etc/ntp.conf` is its file:

```text
driftfile /var/lib/ntp/ntp.drift
pool 0.pool.ntp.org iburst
pool 1.pool.ntp.org iburst
restrict default kod nomodify notrap nopeer noquery
restrict 127.0.0.1
```

`ntpq -p` is its version of `chronyc sources`:

```text
$ ntpq -p
     remote           refid      st t when poll reach   delay   offset  jitter
==============================================================================
*ntp1.example.net .GPS.            1 u   33   64  377   12.204   -0.331   0.402
+ntp2.example.net 192.0.2.10       2 u   21   64  377   18.911    0.127   0.588
```

The columns mean what chrony's do, and `reach` is the same octal register. `*` marks the source in use, and `+` a good one, as in chrony.

`ntpdate` is the one-shot: `ntpdate -q pool.ntp.org` asks a server and prints the offset, without touching the clock. It's deprecated, and `chronyd -q 'pool pool.ntp.org iburst'` does the same job today. NTPsec, a cleaned-up fork, keeps the same command names and the same file.

## The commands

| Command | What it does |
|---|---|
| `systemctl status chrony` | See whether the daemon runs |
| `chronyd -x -f FILE` | Run with a chosen file, not touching the clock |
| `chronyc sources` | List the sources and what's in use |
| `chronyc sourcestats` | Show each source's long-term statistics |
| `chronyc tracking` | Show this machine's clock against its source |
| `chronyc activity` | Count sources online and offline |
| `chronyc makestep` | Step the clock now |
| `chronyc clients` | List who a server has answered |
| `timedatectl set-ntp true` | Start the system's time service |
| `timedatectl timesync-status` | `systemd-timesyncd`'s view |
| `ntpq -p` | The older daemon's sources |

## Practice

```quiz
id: sync-slew
question: 'Why does a time daemon slew the clock rather than stepping it?'
options:
  - text: 'A step can move time backward under running programs, and slewing keeps time moving forward'
    correct: true
  - text: 'Slewing is more accurate, because a step can only move whole seconds'
  - text: 'The kernel doesn''t allow a step while the machine is running'
  - text: 'A step needs a hardware clock, and slewing doesn''t'
explain: 'A program measuring a duration or ordering events can break when time jumps. That''s why `makestep 1 3` only allows a step in the first three updates, near boot.'
```

```quiz
id: sync-reach
question: '`chronyc sources` shows a server with `Reach` at `0`. What''s your first guess?'
options:
  - text: 'It has never answered, so check the firewall (UDP 123) and the name'
    correct: true
  - text: 'It''s perfectly in sync, with zero offset'
  - text: 'It''s the source in use, as its stratum is lowest'
  - text: 'It''s answering, but the answers have zero delay'
explain: '`Reach` is an octal record of the last eight polls, and each answer shifts in a 1. Zero means no answers in that whole window.'
```

```quiz
id: sync-stratum
question: 'A machine''s `chronyc tracking` shows `Stratum : 3`. What does that say?'
options:
  - text: 'Its source is stratum 2: it says how many steps it is from a reference clock'
    correct: true
  - text: 'It''s accurate to within three milliseconds'
  - text: 'It has three sources'
  - text: 'It has been in sync for three polls'
explain: 'The stratum is a distance. Each machine adds one to its source''s stratum. It isn''t a quality measure, and a stratum 3 can be closer to true time than a far-away stratum 1.'
```

```quiz
id: sync-container
question: 'Why does `systemctl start chrony` do nothing in the lab machine?'
options:
  - text: 'A container can''t set the clock, and the unit''s `ConditionVirtualization` skips it there'
    correct: true
  - text: 'The configuration file has an error'
  - text: 'chrony can''t reach any server, so it exits'
  - text: 'The package isn''t installed in the lab machine'
explain: 'The clock belongs to the kernel, which the container shares. `systemctl status` says the condition wasn''t met. `chronyd -x` runs anyway, since `-x` promises not to touch the clock.'
```

```quiz
id: sync-allow
question: 'Which line turns chrony from a client into a server for the 10.0.0.0/8 network?'
options:
  - text: '`allow 10.0.0.0/8`'
    correct: true
  - text: '`server 10.0.0.0/8`'
  - text: '`pool 10.0.0.0/8 iburst`'
  - text: '`bindcmdaddress 10.0.0.0`'
explain: 'chrony serves nothing until an `allow` line names who may ask. `local stratum N` is what lets it answer when it has no source of its own.'
```

```quiz
id: sync-timesyncd
question: 'What can `chronyd` do that `systemd-timesyncd` can''t?'
options:
  - text: 'Serve time to other machines'
    correct: true
  - text: 'Read a list of servers from a configuration file'
  - text: 'Show its state through a command'
  - text: 'Reach `pool.ntp.org`'
explain: '`systemd-timesyncd` is a client only. Use it where a machine only needs to be about right, and chrony where it has to serve time or keep it tightly.'
```

```task
id: sync-serve
title: Serve time, and take it
goal: |
  In the lab machine, get a chrony server and a chrony client running, both with `-x`:

  - The server's file is `/home/learner/lab/sync/s.conf`. It answers NTP on port `12123`, as a local clock of stratum `5`, for `127.0.0.1`, and takes `chronyc` commands on port `12124`.
  - The client's file is `/home/learner/lab/sync/c.conf`. It doesn't serve NTP (`port 0`), takes `chronyc` commands on port `12125`, and uses the server above with `iburst`, `minpoll 1` and `maxpoll 2`.

  Both files also need `bindcmdaddress 127.0.0.1`, and a `pidfile` of their own under `/run`, or the second daemon refuses to start.

  The client ends up using the server, at a stratum one higher.
setup: |
  rm -rf /home/learner/lab/sync
  mkdir -p /home/learner/lab/sync
  chown learner:learner /home/learner/lab/sync
  lab stop
  lab run 'systemctl stop ntp-s ntp-c ntp-server ntp-client; pkill -x chronyd; rm -f /run/lab-ntp-*; systemctl reset-failed; true'
hints:
  - 'The lesson''s `server.conf` and `client.conf` show every line, with other numbers.'
  - 'Inside `lab`, `sudo systemd-run --unit=ntp-s chronyd -d -x -f /home/learner/lab/sync/s.conf` starts one as a service, so that it outlives your shell.'
  - '`lab run ''chronyc -h 127.0.0.1 -p 12125 sources''` shows whether it worked, once the `S` column reads `*`.'
checks:
  - name: the client uses the server
    run: |
      lab run 'for i in $(seq 60); do chronyc -h 127.0.0.1 -p 12125 -n sources 2>/dev/null | grep -q "^\^\* 127.0.0.1" && break; sleep 0.5; done; chronyc -h 127.0.0.1 -p 12125 -n sources | grep -o "^\^\* 127.0.0.1"'
    expect: |
      ^* 127.0.0.1
    timeout: 120
  - name: the client's stratum
    run: |
      lab run 'chronyc -h 127.0.0.1 -p 12125 tracking | grep -E "^Stratum"'
    expect: |
      Stratum         : 6
  - name: the server's stratum
    run: |
      lab run 'chronyc -h 127.0.0.1 -p 12124 tracking | grep -E "^Stratum"'
    expect: |
      Stratum         : 5
solution: |
  cd ~/lab/sync
  printf '%s\n' 'port 12123' 'local stratum 5' 'allow 127.0.0.1' 'cmdport 12124' 'bindcmdaddress 127.0.0.1' 'pidfile /run/lab-ntp-s.pid' 'driftfile /run/lab-ntp-s.drift' > s.conf
  printf '%s\n' 'port 0' 'server 127.0.0.1 port 12123 iburst minpoll 1 maxpoll 2' 'cmdport 12125' 'bindcmdaddress 127.0.0.1' 'pidfile /run/lab-ntp-c.pid' 'driftfile /run/lab-ntp-c.drift' > c.conf
  lab
  sudo systemd-run --quiet --unit=ntp-s chronyd -d -x -f /home/learner/lab/sync/s.conf
  sudo systemd-run --quiet --unit=ntp-c chronyd -d -x -f /home/learner/lab/sync/c.conf
```

```task
id: sync-read
title: Read another machine's clock
goal: |
  A colleague sent `/home/learner/lab/sync-read/sources.txt` and `tracking.txt`, the output of `chronyc sources` and `chronyc tracking` from a server. Write your answers to `/home/learner/lab/sync-read/answers.txt`, one a line, in this order:

  1. The address of the source in use.
  2. The address of the source that has never answered.
  3. How many of its last eight polls `192.0.2.20` answered, as a number.
  4. This machine's stratum.
  5. The value of `Leap status`.
setup: |
  mkdir -p /home/learner/lab/sync-read
  cd /home/learner/lab/sync-read
  rm -f answers.txt
  printf '%s\n' 'MS Name/IP address         Stratum Poll Reach LastRx Last sample' '===============================================================================' '^- 192.0.2.10                    2   7   377    91   +812us[ +812us] +/-   31ms' '^* 192.0.2.11                    1   7   377    88    -41us[  -53us] +/- 6312us' '^+ 192.0.2.20                    2   7   275    90   +224us[ +212us] +/-   14ms' '^? 192.0.2.99                    0   7     0     -     +0ns[   +0ns] +/-    0ns' > sources.txt
  printf '%s\n' 'Reference ID    : C000020B (192.0.2.11)' 'Stratum         : 2' 'Ref time (UTC)  : Sat Nov 07 09:12:44 2026' 'System time     : 0.000012410 seconds slow of NTP time' 'Last offset     : -0.000011234 seconds' 'RMS offset      : 0.000034120 seconds' 'Frequency       : 12.104 ppm slow' 'Residual freq   : -0.002 ppm' 'Skew            : 0.041 ppm' 'Root delay      : 0.011234100 seconds' 'Root dispersion : 0.000712344 seconds' 'Update interval : 128.3 seconds' 'Leap status     : Normal' > tracking.txt
hints:
  - 'The `S` column''s `*` marks the source in use.'
  - '`Reach` is octal. `275` in binary is `10 111 101`, and each 1 is an answer.'
  - 'A `Reach` of `0` means no answers at all.'
checks:
  - name: the answers
    run: |
      cat /home/learner/lab/sync-read/answers.txt
    expect: |
      192.0.2.11
      192.0.2.99
      6
      2
      Normal
solution: |
  printf '%s\n' 192.0.2.11 192.0.2.99 6 2 Normal > ~/lab/sync-read/answers.txt
```

```mistakes
- Reading `Stratum` as quality. It only counts steps from a reference clock.
- Running two time services at once. They fight over the clock, so pick one.
- Stepping a running system's clock to fix an offset, when a slew would do it safely.
- Forgetting `allow` on a would-be server. Without it, chrony answers nobody.
- Blaming the server when `Reach` is `0`. That's often a firewall dropping UDP 123.
```
