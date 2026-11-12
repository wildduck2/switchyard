---
id: finding-risk
title: Finding risk
summary: "Audit the lab machine the way an attacker would look at it: setuid and setgid programs no package installed, files anyone can write, files that belong to no account, who is logged in, and every port that listens, from inside with ss and lsof and from outside with nmap. Then read a security update's changelog for the CVE it fixes, and find where Ubuntu's notices and CERT's advisories say what to patch first."
minutes: 60
objectives:
  - Find setuid and setgid files with `find -perm`, check each against the package that installed it with `dpkg -S`, and keep a baseline to compare with
  - Find world-writable files and directories without the sticky bit, and files that belong to no user or group, and say what each lets someone do
  - List who is logged in with `who`, `w` and `loginctl`
  - List the ports a machine listens on and the program behind each with `ss -tulpn`, `lsof -i` and `ps -o unit`, and compare it with what `nmap` sees from the network
  - Read a security update's changelog for its CVE, compare installed and fixed versions with `dpkg --compare-versions`, and say what CVE, USN, CERT and KEV entries each tell you
sources:
  - title: "find(1)"
    url: https://manpages.debian.org/unstable/findutils/find.1.en.html
  - title: "dpkg(1)"
    url: https://manpages.debian.org/unstable/dpkg/dpkg.1.en.html
  - title: "ss(8)"
    url: https://manpages.debian.org/unstable/iproute2/ss.8.en.html
  - title: "lsof(8)"
    url: https://manpages.debian.org/unstable/lsof/lsof.8.en.html
  - title: "nmap(1)"
    url: https://manpages.debian.org/unstable/nmap/nmap.1.en.html
  - title: "who(1)"
    url: https://manpages.debian.org/unstable/coreutils/who.1.en.html
  - title: "w(1)"
    url: https://manpages.debian.org/unstable/procps/w.1.en.html
  - title: "loginctl(1)"
    url: https://manpages.debian.org/unstable/systemd/loginctl.1.en.html
  - title: "LPIC-1 objectives 110.1"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "Ubuntu Security Notices"
    url: https://ubuntu.com/security/notices
    kind: docs
    note: "Every USN Ubuntu publishes: the packages it fixes, the CVEs it covers, and the fixed version for each supported release."
  - title: "CVE Program"
    url: https://www.cve.org/
    kind: docs
    note: "The list of CVE identifiers itself, with each one's short description and the advisories that reference it."
  - title: "CERT Coordination Center vulnerability notes"
    url: https://www.kb.cert.org/vuls/
    kind: docs
    note: "CERT/CC's notes on vulnerabilities it coordinated, many affecting several vendors at once."
  - title: "CISA Known Exploited Vulnerabilities Catalog"
    url: https://www.cisa.gov/known-exploited-vulnerabilities-catalog
    kind: docs
    note: "The CVEs attackers are known to be using, which is the list to patch first."
  - title: "GTFOBins"
    url: https://gtfobins.github.io/
    kind: docs
    note: "Ordinary programs that give a shell, read files or write them when they run setuid or under sudo."
---

## Five questions

An attacker who reaches a machine, as a user or over the network, looks for a way further in. An audit asks the same questions first, before they do:

1. **Which programs run as root for anyone?** A setuid program runs as its owner whoever starts it, so one that shouldn't be setuid is a way to root.
2. **What can anyone write?** A file or directory everyone can write lets any account change what another account, or root, will read or run.
3. **What belongs to nobody?** A file whose owner was deleted belongs to whichever account gets that number next.
4. **Who is here?** Every session on the machine, and where it came from.
5. **What listens?** Every port is a program accepting input from the network, and the ones nobody knew about are the ones nobody patches.

Then one question about the software: which of these programs have a known hole, and is the fix installed?

Each question has a command that answers it, and each answer has to be read against what the machine should look like, which is the part no command does for you.

## In the lab machine

The lesson changes files in `/usr` and `/etc`, makes accounts and starts services, so it works in the lab machine, where `lab stop` throws every change away. Start it:

```console runnable
$ lab
Ubuntu 26.04 LTS
```

Every command below runs in `lab1`, until the last `exit`.

The lab machine has no network, so its `apt` installs from a copy of part of Ubuntu's archive, as the packages module showed. Install `nmap`, the port scanner, for the end of the lesson:

```console runnable
$ sudo apt-get update -qq

$ sudo apt-get install -qq -y nmap > /dev/null 2>&1

$ nmap --version | head -1
Nmap version 7.98 ( https://nmap.org )
```

## Setuid and setgid programs

`find -perm -4000` matches files with the setuid bit, `4000` in the octal mode. The minus means *at least these bits*: any file whose mode has `4000` in it, whatever else it has. Search the whole machine:

```console runnable
$ find / -xdev -type f -perm -4000 2>/dev/null
/usr/bin/mount
/usr/bin/chsh
/usr/bin/umount
/usr/bin/passwd
/usr/bin/chfn
/usr/bin/gpasswd
/usr/bin/su
/usr/bin/newgidmap
/usr/bin/newuidmap
/usr/bin/at
/usr/bin/sudo.ws
/usr/lib/openssh/ssh-keysign
/usr/lib/dbus-1.0/dbus-daemon-launch-helper
```

- **`-xdev`** keeps `find` on the filesystem it started on. Without it, it walks into `/proc` and `/sys` too, which hold no programs. A machine with `/usr` or `/home` on filesystems of their own needs one search per filesystem, or no `-xdev` and a `-path` list to skip.
- **`-type f`**: regular files only.
- **`2>/dev/null`** drops the *Permission denied* for every directory you can't read. As learner you can't search root's home, so a setuid file there would be missed; a real audit runs as root.

Each one is a program that has to do something only root may do, for an ordinary user:

- **`passwd`, `chfn`, `chsh`** write `/etc/shadow` and `/etc/passwd` for you, for your own account.
- **`su`, `sudo.ws`** start processes as another user.
- **`mount`, `umount`** mount what `/etc/fstab` marks `user`.
- **`newuidmap`, `newgidmap`** map ID ranges for rootless containers.
- **`dbus-daemon-launch-helper`** starts system services D-Bus is asked for, and **`ssh-keysign`** reads the host's private key for host-based SSH login.
- **`at`** is the exception: setuid to `daemon`, not root, the account that owns the queue in `/var/spool/cron/atjobs`. Setuid makes a program run as its *owner*, whoever that is.

`-perm /6000`, with a slash, means *any of these bits*: setuid, `4000`, or setgid, `2000`, or both. `-printf` prints each with its symbolic mode, owner and group:

```console runnable
$ find / -xdev -type f -perm /6000 -printf '%M %u:%g %p\n' 2>/dev/null | sort -k3
-rwsr-sr-x daemon:daemon /usr/bin/at
-rwxr-sr-x root:shadow /usr/bin/chage
-rwsr-xr-x root:root /usr/bin/chfn
-rwsr-xr-x root:root /usr/bin/chsh
-rwxr-sr-x root:crontab /usr/bin/crontab
-rwxr-sr-x root:shadow /usr/bin/expiry
-rwsr-xr-x root:root /usr/bin/gpasswd
-rwsr-xr-x root:root /usr/bin/mount
-rwsr-xr-x root:root /usr/bin/newgidmap
-rwsr-xr-x root:root /usr/bin/newuidmap
-rwsr-xr-x root:root /usr/bin/passwd
-rwxr-sr-x root:plocate /usr/bin/plocate
-rwxr-sr-x root:_ssh /usr/bin/ssh-agent
-rwsr-xr-x root:root /usr/bin/su
-rwsr-xr-x root:root /usr/bin/sudo.ws
-rwsr-xr-x root:root /usr/bin/umount
-rwsr-xr-- root:messagebus /usr/lib/dbus-1.0/dbus-daemon-launch-helper
-rwsr-xr-x root:root /usr/lib/openssh/ssh-keysign
-rwxr-sr-x root:shadow /usr/sbin/pam_extrausers_chkpwd
-rwxr-sr-x root:shadow /usr/sbin/unix_chkpwd
```

An `s` in the owner's place is setuid, in the group's place setgid; `at` has both. A setgid program runs with its group, not root:

- **`chage`, `expiry`, `unix_chkpwd` and `pam_extrausers_chkpwd`** are group `shadow`, which may read `/etc/shadow` and nothing more. `unix_chkpwd` is how a screen locker, running as you, checks your password.
- **`crontab`** is group `crontab`, which may write the spool of cron tables.
- **`plocate`** is group `plocate`, which may read the database of every file name, and prints only the ones you could see anyway.
- **`ssh-agent`** is group `_ssh`, which keeps other processes of yours from reading its memory with a debugger.

A program that needs one file gets a group for it, not root. `dbus-daemon-launch-helper`'s mode ends in `r--`, not `r-x`: only the group `messagebus`, the D-Bus daemon's, may run it at all.

### Which package put it there

Every one of these came with a package, and the package's maintainer decided it should be setuid. `dpkg -S` names the package a file came from:

```console runnable
$ dpkg -S /usr/bin/passwd /usr/bin/chage /usr/bin/sudo.ws
passwd: /usr/bin/passwd
passwd: /usr/bin/chage
sudo: /usr/bin/sudo.ws
```

A setuid file no package owns is the first thing to look at. Plant one, the way an attacker who had root once leaves a way back: a copy of `bash`, setuid root, with a name nobody would look twice at:

```console runnable
$ sudo install -m 4755 /usr/bin/bash /var/tmp/.font-cache

$ ls -l /var/tmp/.font-cache
-rwsr-xr-x 1 root root 1609176 Nov  8 00:37 /var/tmp/.font-cache
```

Ask `dpkg` about every setuid and setgid file, and print the ones it doesn't know:

```console runnable
$ for f in $(find / -xdev -type f -perm /6000 2>/dev/null); do dpkg -S "$f" > /dev/null 2>&1 || echo "no package: $f"; done
no package: /var/tmp/.font-cache
```

That is the planted one, and nothing else. Run as learner, it starts a shell whose *effective* user is root:

```console runnable
$ /var/tmp/.font-cache -p -c id
uid=1000(learner) gid=1000(learner) euid=0(root) groups=1000(learner),27(sudo),999(docker)
```

`uid=1000(learner)` is who started it, the real user; `euid=0(root)` is who it acts as, because of the `s`. `-p` stops `bash` from dropping the effective user back to the real one, which it does on its own otherwise. Any file root alone may read or write is now yours.

### A packaged program made setuid

The package check misses the other way to do it: the setuid bit added to a program a package did install. `find` is everywhere, and setuid it runs any command as root with `-exec`:

```console runnable
$ sudo chmod u+s /usr/bin/find

$ wc -l /etc/shadow
wc: /etc/shadow: Permission denied

$ find /etc/shadow -exec wc -l {} \;
24 /etc/shadow
```

`wc` alone can't open `/etc/shadow`, which is mode `640`, root and group `shadow`. Started by a setuid `find`, it runs as root and reads it. GTFOBins, in the resources, lists hundreds of ordinary programs that do something like this: editors, pagers, interpreters, `tar`, `cp`. None of them should ever be setuid, and none of them should be in a `sudo` rule for a user who isn't trusted with root.

The package check doesn't see it, since `dpkg -S` only says which package installed the path:

```console runnable
$ dpkg -S /usr/bin/find
findutils: /usr/bin/find
```

`dpkg --verify` compares installed files with the checksums their package recorded, and it doesn't see it either, because only the content is checked, not the mode:

```console runnable
$ dpkg --verify findutils; echo "exit $?"
exit 0
```

What finds it is a **baseline**: the list from when the machine was known to be good, kept somewhere an attacker can't change, and compared with every new list. Make one without the two changes, then compare:

```console runnable
$ sudo chmod u-s /usr/bin/find; sudo rm /var/tmp/.font-cache

$ find / -xdev -type f -perm /6000 2>/dev/null | sort > ~/setuid.baseline

$ sudo chmod u+s /usr/bin/find

$ find / -xdev -type f -perm /6000 2>/dev/null | sort | diff ~/setuid.baseline -
6a7
> /usr/bin/find
```

`6a7` is `diff`'s way of saying *after line 6 of the first, add line 7 of the second*, and `>` marks a line only in the second list: a file that became setuid since the baseline. A package update can add or remove one too, which is why the baseline is made again after each update, once its changes are read. Keeping a baseline of every file's checksum, mode and owner, and comparing it every night, is what AIDE does, in this module's intrusion detection lesson.

Put `find` back:

```console runnable
$ sudo chmod u-s /usr/bin/find
```

Two mount options take the danger out of whole filesystems: **`nosuid`** makes the kernel ignore setuid and setgid bits on it, and **`noexec`** refuses to run anything from it. A server's `/tmp`, `/var/tmp`, `/home` and removable media are the usual places for them, in `/etc/fstab`, since nothing there needs either.

## What anyone can write

`-perm -0002` matches the *write for others* bit. On a directory, it means anyone may create, rename and delete files in it. `/tmp` has it, and so does `/var/tmp`:

```console runnable
$ ls -ld /tmp /var/tmp
drwxrwxrwt 7 root root 140 Nov  8 00:37 /tmp
drwxrwxrwt 1 root root  60 Nov  8 00:37 /var/tmp
```

The `t` at the end is the **sticky bit**, `1000`: in a sticky directory, a file may be renamed or deleted only by its owner, the directory's owner or root, however the directory is writable. That's what lets everyone share `/tmp` without deleting each other's files. A world-writable directory *without* it is the one to find:

```console runnable
$ find / -xdev -type d -perm -0002 ! -perm -1000 2>/dev/null
/var/lib/pebble/default
```

One, from the Ubuntu image this machine is built from:

```console runnable
$ ls -ld /var/lib/pebble /var/lib/pebble/default
drwxr-xr-x 3 root root 4096 Sep 27 10:29 /var/lib/pebble
drwxrwxrwx 3 root root 4096 Sep 27 10:29 /var/lib/pebble/default

$ dpkg -S /var/lib/pebble/default
dpkg-query: no path found matching pattern /var/lib/pebble/default
```

Pebble is Canonical's small service manager, which Ubuntu's container images ship for running services in a container without systemd. Its state directory came with the image, not with a package, and nothing here runs Pebble. Anyone can put files in it, or delete the ones that are there. A program that later trusts what it finds in that directory trusts every account on the machine. Nothing here uses it, so take the write bit away from others:

```console runnable
$ sudo chmod o-w /var/lib/pebble/default

$ find / -xdev -type d -perm -0002 ! -perm -1000 2>/dev/null
```

World-writable *files* are worse when root uses them. Make the classic one, a script root's cron runs every night, that anyone can edit:

```console runnable
$ sudo install -m 777 /dev/null /usr/local/bin/nightly-backup.sh

$ echo '0 2 * * * root /usr/local/bin/nightly-backup.sh' | sudo tee /etc/cron.d/nightly-backup
0 2 * * * root /usr/local/bin/nightly-backup.sh

$ find / -xdev -type f -perm -0002 -printf '%M %u %p\n' 2>/dev/null
-rwxrwxrwx root /usr/local/bin/nightly-backup.sh
```

Anyone who adds a line to that script has it run as root at two in the morning. The fix is the mode root's scripts should have, writable by root alone:

```console runnable
$ sudo chmod 755 /usr/local/bin/nightly-backup.sh

$ find / -xdev -type f -perm -0002 2>/dev/null | wc -l
0
```

The same goes for a directory root runs scripts from, and every directory above it: a user who can write `/usr/local/bin`, or rename it, can replace the script.

## Files that belong to nobody

A file's owner is a number. When an account is deleted without its files, they keep the number, and `ls` shows it bare, since no name in `/etc/passwd` matches it any more. Make an account, give it some files, and delete it the careless way, without `-r`:

```console runnable
$ sudo useradd -m -s /bin/bash contractor

$ sudo -u contractor sh -c 'echo "draft" > ~/notes.txt; mkdir /var/tmp/build; echo 1 > /var/tmp/build/out.o'

$ sudo userdel contractor

$ ls -ln /home /var/tmp/build
/home:
total 0
drwxr-x--- 2 1001 1001 120 Nov  8 00:37 contractor
drwxr-x--- 1 1000 1000  60 Nov  8 00:37 learner

/var/tmp/build:
total 4
-rw-rw-r-- 1 1001 1001 2 Nov  8 00:37 out.o
```

`-n` prints the numbers whatever `ls` finds for them. `1001` was contractor's user and group. `find -nouser` matches a file whose owner is no user, and `-nogroup` one whose group is no group:

```console runnable
$ sudo find / -xdev \( -nouser -o -nogroup \) 2>/dev/null
/var/tmp/build
/var/tmp/build/out.o
/home/contractor
/home/contractor/notes.txt
/home/contractor/.bashrc
/home/contractor/.profile
/home/contractor/.bash_logout
```

`sudo` this time, since a file you can't see into can't be found. The danger is the number. The next account made gets the lowest one free, which is `1001` again:

```console runnable
$ sudo useradd -m newhire

$ id newhire
uid=1001(newhire) gid=1001(newhire) groups=1001(newhire)

$ ls -l /var/tmp/build/out.o
-rw-rw-r-- 1 newhire newhire 2 Nov  8 00:37 /var/tmp/build/out.o
```

newhire, who never touched them, owns every file contractor left, and can read, change and delete them. A machine whose accounts come from a directory service, as the directory services module sets up, has this problem across every machine at once.

What to do with them depends on what they are: give them to whoever took over the work with `chown`, archive them, or delete them. `userdel -r` deletes an account's home and mail spool with it, but not its files anywhere else, so look first:

```console runnable
$ sudo find / -xdev -uid 1001 2>/dev/null
/var/tmp/build
/var/tmp/build/out.o
/home/newhire
/home/newhire/.bashrc
/home/newhire/.profile
/home/newhire/.bash_logout
/home/contractor
/home/contractor/notes.txt
/home/contractor/.bashrc
/home/contractor/.profile
/home/contractor/.bash_logout

$ sudo userdel -r newhire; sudo rm -r /var/tmp/build
userdel: newhire mail spool (/var/mail/newhire) not found
```

`-uid 1001` matches by number, whether or not an account has it: newhire's own home, and everything contractor left. `userdel -r` took newhire's home and looked for a mail spool to delete, which it says it didn't find; `/home/contractor`, still `1001`'s, stays behind for whoever decides.

## Who is here

`who` lists the sessions logged in now: the user, the terminal, when they logged in, and, for a remote login, where from. `w` adds what each is running and how long it has been idle:

```console runnable
$ who
learner  pts/1        2026-11-08 00:37

$ w
 00:37:15 up 2 days,  9:42,  1 user,  load average: 0.76, 0.50, 0.54
USER     TTY      FROM             LOGIN@   IDLE   JCPU   PCPU  WHAT
learner  pts/1    -                00:37    3.00s  0.14s   ?    w
```

One session: learner on `pts/1`, the pseudo-terminal `lab` opened, logged in at the time shown. A login over SSH would add the address it came from in brackets.

The first line of `w` is the same as `uptime`'s: the time, how long the machine has been up, how many users and the load averages. The lab machine shares the node's kernel, so the uptime is the node's. In the table, `FROM` is the remote address of an SSH login, `-` for a local one; `IDLE` is the time since anything was typed; `JCPU` the CPU time of every process on the terminal and `PCPU` that of the current one; and `WHAT` the current command, which is `w` itself.

`loginctl` lists the sessions systemd-logind tracks, which on a systemd machine is every login, through PAM's `pam_systemd`:

```console runnable
$ loginctl list-sessions
SESSION  UID USER    SEAT LEADER CLASS   TTY   IDLE SINCE
     c1 1000 learner -    65     user    pts/1 no   -
     c2 1000 learner -    69     manager -     no   -

2 sessions listed.
```

`c1` is the session `lab` opened, class `user`, on `pts/1`, with `LEADER` the process ID of the login that started it. `c2`, class `manager`, is learner's own systemd, `systemd --user`, which logind starts for every user with a session. Neither has a seat, which only a local console with a screen and keyboard has. `loginctl session-status c1` shows one in full, with every process it holds, and `loginctl terminate-session` ends one, which is how a session nobody recognises is thrown out. Who logged in *before*, and when, is in `last` and `lastlog2`, which the logs module covers, and failed attempts are in the journal.

## What listens

A process listens on a port by asking the kernel for it, and the kernel's table of sockets says which, whatever the program claims. Start two things the way they're often left running: the SSH server, and a developer's quick web server sharing their home directory, plus a second one bound to the loopback address only:

```console runnable
$ sudo systemctl start ssh

$ setsid -f python3 -m http.server 8000 > /dev/null 2>&1; setsid -f python3 -m http.server 8080 --bind 127.0.0.1 > /dev/null 2>&1; sleep 1
```

`setsid -f` starts each in a session of its own, so the shell has no job to report, and `sleep 1` gives them a second to open their ports.

`ss` reads the kernel's socket table. `-t` TCP, `-u` UDP, `-l` listening sockets only, `-n` numbers instead of names, `-p` the process:

```console runnable
$ ss -tulpn
Netid        State         Recv-Q        Send-Q               Local Address:Port               Peer Address:Port       Process
tcp          LISTEN        0             5                          0.0.0.0:8000                    0.0.0.0:*           users:(("python3",pid=803,fd=3))
tcp          LISTEN        0             5                        127.0.0.1:8080                    0.0.0.0:*           users:(("python3",pid=805,fd=3))
tcp          LISTEN        0             128                        0.0.0.0:22                      0.0.0.0:*
tcp          LISTEN        0             128                           [::]:22                         [::]:*
```

- **`Netid`** is the protocol and **`State`** `LISTEN` for a TCP socket waiting for connections. Only TCP lines here: nothing in the lab machine listens on UDP.
- **`Recv-Q`** and **`Send-Q`**, for a listening socket, are how many connections are waiting to be accepted now, and the most that may wait, the *backlog*: `5` for Python's server, `128` for sshd.
- **`Local Address:Port`** is where it listens. `0.0.0.0` is every IPv4 address the machine has, `[::]` every IPv6 one, and `*` both; `127.0.0.1` only the loopback address, which other machines can't reach.
- **`Process`** is empty for sshd, because only root may see another user's processes this way. Your own two show.

```console runnable
$ sudo ss -tulpn
Netid        State         Recv-Q        Send-Q               Local Address:Port               Peer Address:Port       Process
tcp          LISTEN        0             5                          0.0.0.0:8000                    0.0.0.0:*           users:(("python3",pid=803,fd=3))
tcp          LISTEN        0             5                        127.0.0.1:8080                    0.0.0.0:*           users:(("python3",pid=805,fd=3))
tcp          LISTEN        0             128                        0.0.0.0:22                      0.0.0.0:*           users:(("sshd",pid=791,fd=6))
tcp          LISTEN        0             128                           [::]:22                         [::]:*           users:(("sshd",pid=791,fd=7))
```

Now every line has its program, process ID and the file descriptor the socket is. Older guides use `netstat -tulpn`, from the `net-tools` package, which takes the same letters and prints much the same table; `ss` replaced it, and Ubuntu no longer installs `net-tools`. `lsof` lists the same from the other side, every open file that is a network socket:

```console runnable
$ sudo lsof -i -P -n -sTCP:LISTEN
COMMAND PID    USER FD   TYPE   DEVICE SIZE/OFF NODE NAME
sshd    791    root 6u  IPv4 12448996      0t0  TCP *:22 (LISTEN)
sshd    791    root 7u  IPv6 12448998      0t0  TCP *:22 (LISTEN)
python3 803 learner 3u  IPv4 12448117      0t0  TCP *:8000 (LISTEN)
python3 805 learner 3u  IPv4 12447377      0t0  TCP 127.0.0.1:8080 (LISTEN)
```

`-i` selects internet sockets, `-P` and `-n` keep ports and addresses as numbers, and `-sTCP:LISTEN` only listening ones. `NAME` is the address and port, `*` for every address, and `DEVICE` an identifier of the socket in the kernel. `lsof -i :8000` asks about one port, and `fuser 8000/tcp` prints only the process IDs.

A process ID says little on its own. `ps -o unit` adds the systemd unit each process belongs to, which says who started it and how to stop it for good:

```console runnable
$ ps -o pid,user,unit,args -C sshd,python3
    PID USER     UNIT                            COMMAND
    791 root     ssh.service                     sshd: /usr/sbin/sshd -D [listener] 0 of 10-100 startups
    803 learner  session-c1.scope                python3 -m http.server 8000
    805 learner  session-c1.scope                python3 -m http.server 8080 --bind 127.0.0.1
```

sshd belongs to `ssh.service`, a service: `systemctl stop ssh` stops it and `systemctl disable ssh` keeps it from starting at boot. Its command line is a title sshd sets itself: the listener, and how many connections are in the middle of logging in, against its `MaxStartups` limits. The two Python servers belong to `session-c1.scope`, the session `loginctl` listed as `c1`: someone started them by hand, they stop when they're killed or when the session ends, and no unit file brings them back.

### From the outside

`ss` says what listens; what matters is what can be reached. `nmap` tries to connect, as a client on another machine would. Scan the lab machine's own network address:

```console runnable
$ nmap -n 10.200.1.2
Starting Nmap 7.98 ( https://nmap.org ) at 2026-11-08 00:37 +0000
Nmap scan report for 10.200.1.2
Host is up (0.000050s latency).
Not shown: 998 closed tcp ports (conn-refused)
PORT     STATE SERVICE
22/tcp   open  ssh
8000/tcp open  http-alt

Nmap done: 1 IP address (1 host up) scanned in 0.04 seconds
```

- **`Host is up`**, and how long the first answer took.
- **`Not shown: 998 closed tcp ports (conn-refused)`**: `nmap` tries the thousand most common ports by default, and 998 refused the connection.
- **`22/tcp open ssh`** and **`8000/tcp open http-alt`**: a port it connected to, and the service usually there, guessed from the number alone.

8080 isn't there: a connection to `10.200.1.2` can't reach a socket bound to `127.0.0.1`. That's exactly what binding to loopback is for, and the reason a service only local programs use should be bound there. Ask for it on the loopback address and it's open:

```console runnable
$ nmap -n -p 8080 127.0.0.1
Starting Nmap 7.98 ( https://nmap.org ) at 2026-11-08 00:37 +0000
Nmap scan report for 127.0.0.1
Host is up (0.000027s latency).

PORT     STATE SERVICE
8080/tcp open  http-proxy

Nmap done: 1 IP address (1 host up) scanned in 0.02 seconds
```

`8080/tcp open http-proxy`, and no *Not shown* line, since only the one port was asked for. `-sV` connects to each open port and reads what the service says, to name the program and its version:

```console runnable
$ nmap -n -sV -p 22,8000 10.200.1.2
Starting Nmap 7.98 ( https://nmap.org ) at 2026-11-08 00:37 +0000
Nmap scan report for 10.200.1.2
Host is up (0.000030s latency).

PORT     STATE SERVICE VERSION
22/tcp   open  ssh     OpenSSH 10.2p1 Ubuntu 2ubuntu3.7 (Ubuntu Linux; protocol 2.0)
8000/tcp open  http    SimpleHTTPServer 0.6 (Python 3.14.4)
Service Info: OS: Linux; CPE: cpe:/o:linux:linux_kernel

Service detection performed. Please report any incorrect results at https://nmap.org/submit/ .
Nmap done: 1 IP address (1 host up) scanned in 6.23 seconds
```

sshd announces its version in the first line it sends, before anyone logs in: OpenSSH 10.2p1, and Ubuntu's package revision, `2ubuntu3.7`. Python's server puts its own in every HTTP response's `Server` header. That's what a vulnerability scanner compares with its list of known holes, and what an attacker reads first. The `Service Info` line is nmap's guess at the operating system from the same answers.

From another machine, a firewall between them can hide ports `ss` shows, and a scan from the machine itself never sees that. A real audit scans from where an attacker would be, too. The network troubleshooting module goes through `nmap` properly: host discovery, scan types and timing.

Stop what nobody needs:

```console runnable
$ pkill -f 'http.server'; sudo systemctl stop ssh

$ ss -tln
State               Recv-Q                Send-Q                               Local Address:Port                               Peer Address:Port
```

The empty table, its header only, is the goal of the unused network services lesson for every port nobody can name a reason for.

## Known holes: CVE, USN, CERT

A known vulnerability gets a **CVE** identifier, `CVE-` the year and a number, from the CVE Program: one name for one flaw, used by every vendor and scanner. A CVE is only an identifier and a short description; it doesn't say whether *your* package is fixed. That's the distribution's job.

Ubuntu fixes a vulnerability by patching the version it ships, not by moving to a new upstream release, and says so in three places: the package's changelog, a **USN**, an Ubuntu Security Notice, and its CVE tracker. The archive copy has an nginx with a security update:

```console runnable
$ apt-cache policy nginx-common
nginx-common:
  Installed: (none)
  Candidate: 1.28.3-2ubuntu1.11
  Version table:
     1.28.3-2ubuntu1.11 500
        500 file:/srv/ubuntu resolute-updates/main arm64 Packages
        500 file:/srv/ubuntu resolute-security/main arm64 Packages
     1.28.3-2ubuntu1 500
        500 file:/srv/ubuntu resolute/main arm64 Packages
```

Two versions: `1.28.3-2ubuntu1` from `resolute`, the release, and `1.28.3-2ubuntu1.11` from `resolute-security`, the pocket security updates go to, and from `resolute-updates`, which gets a copy of every security update. `Installed: (none)`: nginx isn't installed here. The `.11` is the eleventh update of that version. Download the newer one without installing it, and read its changelog:

```console runnable
$ cd ~ && apt-get download -q nginx-common=1.28.3-2ubuntu1.11 2>/dev/null; ls nginx-common*
Get:1 file:/srv/ubuntu resolute-updates/main arm64 nginx-common all 1.28.3-2ubuntu1.11 [37.9 kB]
nginx-common_1.28.3-2ubuntu1.11_all.deb

$ dpkg-deb --fsys-tarfile nginx-common_1.28.3-2ubuntu1.11_all.deb | tar -xO ./usr/share/doc/nginx-common/changelog.Debian.gz | zcat | grep -E '^nginx |SECURITY|^    - CVE-' | head -12
nginx (1.28.3-2ubuntu1.11) resolute-security; urgency=medium
  * SECURITY UPDATE: DoS and possible code execution via map directive
    - CVE-2026-42533
nginx (1.28.3-2ubuntu1.10) resolute-security; urgency=medium
  * SECURITY REGRESSION: "no buffer space in script copy" (LP: #2164558)
nginx (1.28.3-2ubuntu1.9) resolute-security; urgency=medium
  * SECURITY UPDATE: DoS and possible code execution via map directive
    - CVE-2026-42533
nginx (1.28.3-2ubuntu1.8) resolute-security; urgency=medium
  * SECURITY REGRESSION: Security fix may break ABI (LP: #2161362)
nginx (1.28.3-2ubuntu1.7) resolute-security; urgency=medium
  * SECURITY UPDATE: DoS and possible code execution via map directive
```

`apt-get download` fetches a package file into the current directory, here from the archive copy. The `grep` keeps each entry's first line, its *SECURITY* lines and the CVE lines. Read from the bottom, the oldest, up:

- **`.7`** patched `CVE-2026-42533`, a denial of service and possible code execution through nginx's `map` directive.
- **`.8`** is a *security regression*: the patch could break nginx's ABI, which modules built against it rely on, so it was taken out.
- **`.9`** applied it again, and **`.10`** took it out again, after it broke some configurations with *no buffer space in script copy*. `LP: #` is the Launchpad bug where each was reported.
- **`.11`**, the newest, applied it a third time.

So a machine on `.8` or `.10` is no longer broken and is vulnerable again. The version is what to check, and `dpkg --compare-versions` compares two the way `apt` does:

```console runnable
$ dpkg --compare-versions 1.28.3-2ubuntu1.10 lt 1.28.3-2ubuntu1.11 && echo "older than the fix"
older than the fix
```

An installed package's version is `dpkg-query -W -f='${Version}\n' PACKAGE`.

Where each kind of advisory comes from, and what it tells you:

- **A USN**, at ubuntu.com/security/notices, numbered like `USN-7890-1`: one per update, listing the CVEs fixed, and, for each supported release, the package and the version that fixes them. The ubuntu-security-announce mailing list sends each one. Ubuntu's CVE tracker has a page per CVE saying, for each release, whether it's *needed*, *released*, *not-affected* or *deferred*.
- **NVD**, the US National Vulnerability Database, adds a CVSS score from 0 to 10 to each CVE, a rough measure of how bad it is if nothing else is known.
- **CERT/CC**, the CERT Coordination Center, publishes vulnerability notes numbered `VU#` for flaws it coordinated between vendors, often one affecting many products at once. CERT once meant that one centre; many countries now have a national CERT or CSIRT publishing advisories of their own.
- **CISA's KEV**, the Known Exploited Vulnerabilities catalogue, lists the CVEs attackers are using now. A CVE in it is patched before a higher score that nobody is exploiting.

On Ubuntu, `unattended-upgrades` installs everything from the security pocket automatically, as the packages module set up, and `pro fix CVE-…` from Ubuntu Pro's client checks one CVE and installs its fix. Neither helps with software installed from outside the archive, which needs its own list and its own advisories.

Leave the lab machine:

```console runnable
$ exit
logout
```

## What to do with what you found

| Found | Usual answer |
| --- | --- |
| Setuid or setgid file no package owns | Remove it, then find out how it got there |
| Setuid bit on a packaged program that never has it | `chmod ug-s`, compare with the baseline, find out how |
| World-writable directory without the sticky bit | `chmod o-w`, or `+t` if sharing is its purpose |
| World-writable file | `chmod o-w`; if root runs or reads it, treat the machine as possibly changed |
| File with no owner | `chown` to whoever took over, archive or delete; `userdel -r` next time |
| Session nobody recognises | `loginctl terminate-session`, lock the account, read the logs |
| Port nobody can explain | Stop and disable the unit, or bind it to `127.0.0.1` |
| Package older than its security fix | Upgrade it now, sooner if its CVE is in KEV |

```quiz
id: fr-perm-minus
question: "What does `find / -perm -4000` match that `find / -perm 4000` does not?"
options:
  - text: "Every file with the setuid bit, whatever its other bits; without the minus only a file whose mode is exactly 4000"
    correct: true
  - text: "Setgid files as well as setuid ones"
  - text: "Files with any of the bits in 4000"
  - text: "Nothing: the minus only hides errors"
explain: "`-perm -MODE` means at least these bits. `-perm /MODE` means any of them, and a bare mode means exactly that mode."
```

```quiz
id: fr-dpkg-s
question: "Every setuid file on a machine is owned by a package, according to `dpkg -S`. What has that not ruled out?"
options:
  - text: "A packaged program that someone made setuid, such as `find`"
    correct: true
  - text: "A setuid copy of `bash` in `/var/tmp`"
  - text: "A setuid file in a directory you can't read"
  - text: "Nothing: the packages are trusted"
explain: "`dpkg -S` says which package installed a path, not what its mode should be. A baseline list of setuid files catches the bit being added."
```

```quiz
id: fr-verify
question: "`dpkg --verify findutils` prints nothing after `chmod u+s /usr/bin/find`. Why?"
options:
  - text: "It only compares file contents with the package's checksums, and the content didn't change"
    correct: true
  - text: "`chmod` updates the package's checksums"
  - text: "It needs `sudo` to see modes"
  - text: "`find` is not part of findutils"
explain: "dpkg's verify checks the md5sums file only. A mode, owner or setuid bit changed on a packaged file needs another check, such as a baseline or AIDE."
```

```quiz
id: fr-euid
question: "A setuid-root copy of `bash`, started by learner with `-p -c id`, prints `uid=1000(learner) ... euid=0(root)`. What does `euid` mean?"
options:
  - text: "The effective user, which permission checks use: root, because of the setuid bit"
    correct: true
  - text: "The user that owns the file the shell is reading"
  - text: "The user the shell will switch to when it exits"
  - text: "The user that started the shell"
explain: "The real user is who started the process; the effective user is who it acts as. `-p` stops bash from setting the effective user back to the real one."
```

```quiz
id: fr-sticky
question: "Why is `/tmp`, writable by everyone, not a finding, when `/var/lib/pebble/default` is?"
options:
  - text: "`/tmp` has the sticky bit, so only a file's owner can rename or delete it"
    correct: true
  - text: "`/tmp` is cleared at every boot"
  - text: "`/tmp` is on a filesystem of its own"
  - text: "Only root can write to `/tmp`"
explain: "In a sticky directory, `t` in the mode, deleting or renaming a file needs its owner, the directory's owner or root. Without it, anyone can delete or replace anyone's file."
```

```quiz
id: fr-nouser
question: "An account with UID 1001 was deleted with `userdel` and no `-r`. Why do its leftover files matter?"
options:
  - text: "The next account made gets UID 1001 and owns them all"
    correct: true
  - text: "Nobody can ever delete them"
  - text: "They count against root's quota"
  - text: "They become world-writable"
explain: "A file's owner is a number. `useradd` takes the lowest free UID, and the new account inherits every file that number owns."
```

```quiz
id: fr-loopback
question: "`ss -tln` shows `127.0.0.1:8080`, but `nmap 10.200.1.2` run on the same machine doesn't list 8080. Why?"
options:
  - text: "The socket is bound to the loopback address, and a connection to 10.200.1.2 can't reach it"
    correct: true
  - text: "nmap skips port 8080 by default"
  - text: "nmap can't scan the machine it runs on"
  - text: "A firewall is blocking 8080"
explain: "A socket bound to 127.0.0.1 accepts connections to that address only. That's why a service only local programs use should be bound there."
```

```quiz
id: fr-unit
question: "`ps -o unit` puts an unknown listening program in `session-4.scope`. What does that tell you?"
options:
  - text: "Someone started it by hand in a login session; no unit file will start it again"
    correct: true
  - text: "systemd starts it at every boot"
  - text: "It is a socket-activated service"
  - text: "It runs in a container"
explain: "A `.scope` groups processes started outside systemd, such as by a login shell. A `.service` is started and restarted by systemd from a unit."
```

```quiz
id: fr-regression
question: "A package's changelog shows `.9` fixing a CVE, `.10` disabling that fix as a security regression, and `.11` fixing it again. A server has `.10`. Is it patched?"
options:
  - text: "No: `.10` took the fix out, so the server is vulnerable until it has `.11`"
    correct: true
  - text: "Yes: `.10` is newer than `.9`"
  - text: "Yes, but only partly"
  - text: "It depends on the CVSS score"
explain: "What fixes a CVE is a version that contains the fix. `dpkg --compare-versions INSTALLED lt FIXED` compares the two the way apt does."
```

## The commands

| Command | What it does |
| --- | --- |
| `find / -xdev -type f -perm -4000`, `-perm /6000` | Finds setuid files, or setuid and setgid files |
| `find / -xdev -type d -perm -0002 ! -perm -1000` | Finds world-writable directories without the sticky bit |
| `find / -xdev -type f -perm -0002` | Finds world-writable files |
| `find / -xdev \( -nouser -o -nogroup \)`, `-uid N` | Finds files with no owner or group, or with one UID |
| `dpkg -S PATH` | Names the package that installed a file |
| `dpkg --verify PACKAGE` | Compares a package's files with its checksums |
| `who`, `w`, `loginctl list-sessions` | Lists who is logged in, and what they run |
| `ss -tulpn` | Lists listening TCP and UDP sockets with their processes |
| `lsof -i -P -n -sTCP:LISTEN`, `lsof -i :PORT`, `fuser PORT/tcp` | Lists sockets as open files, or one port's processes |
| `ps -o pid,user,unit,args -C NAME` | Shows the systemd unit a process belongs to |
| `nmap -n HOST`, `-p PORTS`, `-sV` | Scans a host's ports, and reads what each service says |
| `apt-cache policy PACKAGE` | Shows the installed version and every version available |
| `dpkg --compare-versions A lt B` | Compares two package versions |

```mistakes
- **Searching as an ordinary user.** Directories you can't read hide what's in them; audit as root.
- **Trusting `dpkg -S` alone.** It names the package, not the mode; a setuid bit added to a packaged program needs a baseline.
- **Keeping the baseline on the machine it describes.** Whoever can change the machine can change the list.
- **Reading `ss` without `sudo`.** Other users' processes are missing from the `Process` column.
- **Scanning only from the machine itself.** A firewall between it and the attacker changes what can be reached, in both directions.
- **Calling a machine patched because its version is newer.** A regression can take a fix out again; compare with the version the advisory names.
```

## Practice

These tasks work in the lab machine. Each one's setup stops it first, so it starts fresh. Make the change with `lab` and `sudo`, or from the node with `lab run`, which runs a command as root in the machine, then press **Check my work**.

```task
id: fr-rogue-setuid
title: Take away the setuid bits nobody approved
goal: |
  In the lab machine, `/var/backups/setuid.list` is the list of setuid and setgid files from when the machine was known to be good, one path per line, sorted. Since then, someone has made more. Find every setuid or setgid regular file that is not on the list, and take both bits away from each, without deleting any of them. Every file on the list keeps its bits.
setup: |
  lab stop
  lab run 'find / -xdev -type f -perm /6000 2>/dev/null | sort > /var/backups/setuid.list'
  lab run 'install -m 4755 /usr/bin/bash /usr/local/sbin/.dbus-cache && mkdir -p /opt/tools && install -m 2755 /usr/bin/dash /opt/tools/report && chmod u+s /usr/bin/find && chmod g+s /usr/bin/tar'
hints:
  - '`find / -xdev -type f -perm /6000 2>/dev/null | sort` lists what is setuid or setgid now, sorted the same way as the list.'
  - '`comm -23 NOW BASELINE` prints the lines only in NOW. `diff` shows the same with `<` and `>`.'
  - '`chmod ug-s FILE` takes away both bits and leaves the rest of the mode alone.'
checks:
  - name: no setuid or setgid file is missing from the list
    run: lab run 'find / -xdev -type f -perm /6000 2>/dev/null | sort | comm -23 - /var/backups/setuid.list | wc -l'
    expect: "0"
  - name: every file on the list keeps its bits
    run: lab run 'for f in $(cat /var/backups/setuid.list); do [ -u "$f" ] || [ -g "$f" ] || echo "lost $f"; done; echo checked'
    expect: checked
  - name: none of them was deleted
    run: lab run 'stat -c "%a %n" /usr/local/sbin/.dbus-cache /opt/tools/report /usr/bin/find /usr/bin/tar'
    expect: |
      755 /usr/local/sbin/.dbus-cache
      755 /opt/tools/report
      755 /usr/bin/find
      755 /usr/bin/tar
solution: |
  lab run 'find / -xdev -type f -perm /6000 2>/dev/null | sort | comm -23 - /var/backups/setuid.list'
  lab run 'find / -xdev -type f -perm /6000 2>/dev/null | sort | comm -23 - /var/backups/setuid.list | xargs -r chmod ug-s'
```

```task
id: fr-unowned
title: Files nobody owns
goal: |
  In the lab machine, an account was deleted without its files. Write the path of every file and directory that belongs to no user or no group, one per line, into `~/lab/system-security/finding-risk/unowned.txt` in the node. Then give every one of them to `root:root`.
setup: |
  mkdir -p /home/learner/lab/system-security/finding-risk
  rm -f /home/learner/lab/system-security/finding-risk/unowned.txt
  lab stop
  lab run 'useradd -m -s /bin/bash olddev && mkdir -p /srv/reports && chmod 1777 /srv/reports'
  lab run 'runuser -u olddev -- sh -c "echo q3 > /srv/reports/q3.csv; echo key > /home/olddev/deploy.key" && userdel olddev'
hints:
  - '`find / -xdev \( -nouser -o -nogroup \)` as root finds them. `lab run` runs it as root, and its output can go to a file in the node.'
  - '`find ... -exec chown root:root {} +` changes them all at once.'
checks:
  - name: unowned.txt lists the unowned files
    run: LC_ALL=C sort ~/lab/system-security/finding-risk/unowned.txt
    expect: |
      /home/olddev
      /home/olddev/.bash_logout
      /home/olddev/.bashrc
      /home/olddev/.profile
      /home/olddev/deploy.key
      /srv/reports/q3.csv
  - name: no file in the lab machine is unowned
    run: lab run 'find / -xdev \( -nouser -o -nogroup \) 2>/dev/null | wc -l'
    expect: "0"
  - name: they belong to root
    run: lab run 'stat -c "%U:%G %n" /home/olddev/deploy.key /srv/reports/q3.csv'
    expect: |
      root:root /home/olddev/deploy.key
      root:root /srv/reports/q3.csv
solution: |
  lab run 'find / -xdev \( -nouser -o -nogroup \) 2>/dev/null' > ~/lab/system-security/finding-risk/unowned.txt
  lab run 'find / -xdev \( -nouser -o -nogroup \) -exec chown root:root {} + 2>/dev/null'
```

```task
id: fr-listeners
title: Only SSH from outside
goal: |
  In the lab machine, several services listen on TCP. Other machines must be able to reach SSH on port 22 and nothing else. Stop every service that listens on an address other machines can reach, apart from the SSH server, so that it stays stopped. Services that listen on the loopback address only stay running.
setup: |
  lab stop
  lab run 'systemctl start ssh'
  lab run 'systemd-run -q --unit=preview -p DynamicUser=yes python3 -m http.server 8000'
  lab run 'systemd-run -q --unit=legacy-admin -p DynamicUser=yes python3 -m http.server 2323'
  lab run 'systemd-run -q --unit=metrics -p DynamicUser=yes python3 -m http.server 9100 --bind 127.0.0.1'
hints:
  - '`ss -tlnp` as root shows each listening socket with its process ID.'
  - '`ps -o unit= -p PID` names the unit a process belongs to.'
  - 'A socket bound to `127.0.0.1` or `[::1]` can only be reached from the machine itself.'
checks:
  - name: only port 22 listens on an address other machines can reach
    run: lab run 'ss -Htln | awk "{print \$4}" | grep -v -e "^127\." -e "^\[::1\]" | sed "s/.*://" | sort -un'
    expect: "22"
  - name: the loopback service still listens
    run: lab run 'ss -Htln "sport = :9100" | awk "{print \$4}"'
    expect: 127.0.0.1:9100
  - name: sshd is still running
    run: lab run 'systemctl is-active ssh'
    expect: active
solution: |
  lab run 'ss -tlnp'
  lab run 'systemctl stop preview legacy-admin'
```
