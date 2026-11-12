---
id: login-records
title: "Login records"
summary: "Who is logged in now with `who` and `w`, every login and boot since with `last`, each user's latest with `lastlog2`, the databases they read and why they replaced `wtmp`, `btmp` and `lastlog`, failed logins in the journal, and ending a session that should not be there."
minutes: 35
sandbox: { addons: [linux-logins] }
objectives:
  - Say who is logged in now, on which terminal and from where, with `who` and `w`
  - Read every login, logout and boot with `last`, and each user's latest login with `lastlog2`
  - Say where these records are kept, which PAM modules write them, and why `lastb` and `lastlog` are gone
  - Find failed logins, and the names and addresses they came from, in the journal
  - End a user's sessions with `loginctl`
sources:
  - title: "who(1)"
    url: https://man7.org/linux/man-pages/man1/who.1.html
  - title: "w(1)"
    url: https://man7.org/linux/man-pages/man1/w.1.html
  - title: "utmp(5)"
    url: https://man7.org/linux/man-pages/man5/utmp.5.html
  - title: "wtmpdb(8)"
    url: https://manpages.debian.org/unstable/wtmpdb/wtmpdb.8.en.html
  - title: "pam_wtmpdb(8)"
    url: https://manpages.debian.org/unstable/libpam-wtmpdb/pam_wtmpdb.8.en.html
  - title: "lastlog2(8)"
    url: https://man7.org/linux/man-pages/man8/lastlog2.8.html
  - title: "loginctl(1)"
    url: https://man7.org/linux/man-pages/man1/loginctl.1.html
  - title: "sshd(8)"
    url: https://manpages.debian.org/unstable/openssh-server/sshd.8.en.html
resources:
  - title: "Thorsten Kukuk: Y2038, glibc and wtmp on 64bit architectures"
    url: https://www.thkukuk.de/blog/Y2038_glibc_wtmp_64bit/
    kind: guide
    note: "Why `wtmp` gave way to a database, by the author of wtmpdb and lastlog2."
  - title: "wtmpdb on GitHub"
    url: https://github.com/thkukuk/wtmpdb
    kind: reference
    note: "The library, the PAM module and the command, with the database's layout."
  - title: "sshd_config(5)"
    url: https://manpages.debian.org/unstable/openssh-server/sshd_config.5.en.html
    kind: reference
    note: "`LogLevel VERBOSE` adds the key that each login used to sshd's lines; `MaxAuthTries`, `PasswordAuthentication` and the rest."
  - title: "pam_faildelay(8)"
    url: https://man7.org/linux/man-pages/man8/pam_faildelay.8.html
    kind: reference
    note: "The pause after a wrong password, which makes guessing slow."
---

## Three questions

Who is on the machine now? Who was, and when, and from where? Who tried and failed? The first two have records of their own, written at each login; the third is in the journal. This lesson's machine also has **wtmpdb** and **lastlog2**, which Ubuntu 26.04 no longer installs by itself, for `last` and `lastlog2`.

It runs in the lab machine:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ mkdir -p ~/lab/logs/login-records; cd ~/lab/logs/login-records
```

## Who is on now

```console runnable
$ who
learner  pts/1        2026-10-29 17:53

$ w
 17:53:30 up  8:12,  1 user,  load average: 1.28, 1.08, 1.08
USER     TTY      FROM             LOGIN@   IDLE   JCPU   PCPU  WHAT
learner  pts/1    -                17:53    1.00s  0.02s   ?    w
```

**`who`** lists each login: the user, the **terminal**, `pts/1`, a pseudo-terminal, the kind a terminal window or an SSH login gets, and the time it began. **`w`** adds what each is doing: how long the terminal has been **idle**, the processor time of all its processes, `JCPU`, and of the one that runs now, `PCPU`, and that one's command, `WHAT`. Its first line is `uptime`'s: the time, how long the machine has been up, the number of users, and the load.

Both used to read `/run/utmp`, a file of the logins now. That file is gone on Ubuntu 26.04, and both ask **systemd-logind**, which knows every session, as in *What systemd is*:

```console runnable
$ ls /run/utmp
ls: cannot access '/run/utmp': No such file or directory

$ loginctl list-sessions
SESSION  UID USER    SEAT LEADER CLASS   TTY   IDLE SINCE
     c1 1000 learner -    66     user    pts/1 no   -
     c2 1000 learner -    70     manager -     no   -

2 sessions listed.
```

`c1` is your login, of the class `user`, on `pts/1`. `c2`, of the class `manager`, is your own systemd, `systemd --user`, which your first session started and which runs your user units.

## Every login since: `last`

```console runnable
$ last
learner  pts/1                         Thu Oct 29 17:53 - still logged in
reboot   system boot  6.12.76-linuxkit Thu Oct 29 09:41 - still running

wtmpdb begins Thu Oct 29 09:41:13 2026
```

**`last`** lists the logins newest first: the user, the terminal, the address it came from for a login over the network, the time in and out, `still logged in` for one that has not ended, and how long it lasted. Then the boots: `reboot`, `system boot`, the kernel's version, and `still running` for the one now. The last line says when the records begin.

The boot is at the time the kernel started, not this lab machine: the lab machine shares its kernel with `node1`, and its boot record takes the kernel's start.

Your own logins to this lab machine stay `still logged in` after you leave them: `lab` opens them through systemd, which on Ubuntu 26.04 cannot write their end. Logins through sshd and `su` get their end, as you will see.

## The records

`last` here is **wtmpdb**'s, and its records are in a database:

```console runnable
$ ls -l $(command -v last)
lrwxrwxrwx 1 root root 6 Dec  2  2025 /usr/bin/last -> wtmpdb

$ ls -l /var/log/wtmp.db /var/lib/lastlog/lastlog2.db
ls: cannot access '/var/lib/lastlog/lastlog2.db': No such file or directory
-rw-r--r-- 1 root root 8192 Oct 29 17:53 /var/log/wtmp.db

$ grep -E 'wtmpdb|lastlog2' /etc/pam.d/common-session
session	optional			pam_wtmpdb.so
session	optional			pam_lastlog2.so
```

- **`/var/log/wtmp.db`**: every login, logout and boot, an SQLite database that **`pam_wtmpdb`** writes at each login and logout.
- **`/var/lib/lastlog/lastlog2.db`**: each user's latest login, one record a user, that **`pam_lastlog2`** writes.
- **`/etc/pam.d/common-session`**: the session part of PAM that every login includes, the console's `login`, `sshd`, `su -` and the rest, so every kind of login is recorded. PAM comes with *PAM*.

`lastlog2.db` is not there yet: no login has been written to it, and why yours was not comes below.

Before these two, the records were three files of fixed-size records: **`/var/log/wtmp`** for `last`, **`/var/log/btmp`** for failed logins, read with **`lastb`**, and **`/var/log/lastlog`** for **`lastlog`**. On x86-64, glibc keeps their time in 32 bits, for programs built for 32-bit machines, and those run out on 19 January 2038; wtmpdb and lastlog2 keep it in 64. On older machines and other distributions they are still the records. Here the commands that read them are gone:

```console runnable
$ lastb
bash: lastb: command not found

$ lastlog
bash: lastlog: command not found
```

The files are still there, and some programs still write them; which ones comes below.

## A login over SSH

A second user, and a login from the network. SSH has a module of its own later in the course; here it is only a way in. `localhost` is this machine itself, so the login goes out and comes back as if from another:

```console runnable
$ sudo useradd -m -s /bin/bash amira

$ echo 'amira:Lab-pass-1' | sudo chpasswd

$ sudo systemctl start ssh

$ ssh amira@localhost
The authenticity of host 'localhost (::1)' can't be established.
ED25519 key fingerprint is: SHA256:AEhQPYKjHU6brY/woBx1nAbV6mbQQjMSGQrYPWjopCQ
This key is not known by any other names.
Are you sure you want to continue connecting (yes/no/[fingerprint])? yes
Warning: Permanently added 'localhost' (ED25519) to the list of known hosts.
amira@localhost's password:
Welcome to Ubuntu 26.04.1 LTS (GNU/Linux 6.12.76-linuxkit aarch64)

 * Documentation:  https://docs.ubuntu.com
 * Management:     https://landscape.canonical.com
 * Support:        https://ubuntu.com/pro

The programs included with the Ubuntu system are free software;
the exact distribution terms for each program are described in the
individual files in /usr/share/doc/*/copyright.

Ubuntu comes with ABSOLUTELY NO WARRANTY, to the extent permitted by
applicable law.

Ubuntu 26.04 LTS

$ who
amira    sshd pts/2   2026-10-29 17:53 (::1)
learner  pts/1        2026-10-29 17:53

$ exit
logout
Connection to localhost closed.
```

The first time, `ssh` asks whether to trust this machine's key; `yes`. Then amira's password, `Lab-pass-1`, which it does not show as you type it. The lines after it are the **message of the day**, which `pam_motd` prints at each login. In amira's session, `who` lists both logins: yours, and theirs, opened by `sshd`, on `pts/2`, from `::1`, `localhost`'s IPv6 address.

```console runnable
$ last -n 3
amira    ssh          ::1              Thu Oct 29 17:53 - 17:53  (00:00)
learner  pts/1                         Thu Oct 29 17:53 - still logged in
reboot   system boot  6.12.76-linuxkit Thu Oct 29 09:41 - still running

wtmpdb begins Thu Oct 29 09:41:13 2026

$ lastlog2
Username         Port     From                                       Latest
amira            ssh      ::1                                        Thu Oct 29 17:53:33 +0000 2026
```

`last -n 3` is the newest three: amira's login, ended, from `::1`, on `ssh`, the name sshd gives PAM for the terminal before it has made one, and yours, still going. **`lastlog2`** has a line for each user with a record, with the latest time and where from: the question "when did this account last log in?", which `last` can answer only by searching every login.

Your own login is not in it. The journal says why:

```console runnable
$ sudo journalctl -b -g pam_lastlog2 -o cat | head -n 2
PAM unable to dlopen(pam_lastlog2.so): /usr/lib/security/pam_lastlog2.so: cannot open shared object file: No such file or directory
PAM adding faulty module: pam_lastlog2.so
```

The logins that `lab` opens go through systemd's PAM, and there `pam_lastlog2.so` fails to load, a fault of Ubuntu 26.04's package: the file is there, in `/usr/lib/aarch64-linux-gnu/security` or the folder of your machine's architecture, and the message names only the last place PAM looked. `PAM adding faulty module` and the login goes on without it, as the line in `common-session` is `optional`. sshd's and su's PAM load it, and their logins are recorded.

## Failed logins

A wrong password, twice, then `Ctrl-C`; and a user that does not exist:

```console runnable
$ ssh amira@localhost
amira@localhost's password:
Permission denied, please try again.
amira@localhost's password:
Permission denied, please try again.
amira@localhost's password:

$ ssh nosuch@localhost
nosuch@localhost's password:
Permission denied, please try again.
nosuch@localhost's password:
```

Each wrong password waits about two seconds before `Permission denied`: pam_unix asks for a pause after each failure, and `pam_faildelay` sets a longer one for the console's `login`, so that guessing is slow. These failures are in the journal, from sshd:

```console runnable
$ sudo journalctl -u ssh -g 'Failed password|Invalid user' -o cat
Failed password for amira from ::1 port 57790 ssh2
Failed password for amira from ::1 port 57790 ssh2
Invalid user nosuch from ::1 port 43040
Failed password for invalid user nosuch from ::1 port 43040 ssh2
```

- **`Failed password for amira from ::1 port ...`**: a real user, a wrong password.
- **`Invalid user nosuch from ...`**, then **`Failed password for invalid user nosuch`**: a name with no account. sshd asks for a password all the same, so a guesser cannot tell which names exist.

On a machine on the internet, these lines come by the thousand, from programs that try common names and passwords. Which addresses, and how often:

```console runnable
$ sudo journalctl -u ssh -g 'Failed password' -o cat | grep -oE 'from [^ ]+' | sort | uniq -c
      3 from ::1
```

A wrong password for `su` is in the journal too, as is one for `sudo`:

```console runnable
$ su - amira
Password:
su: Authentication failure

$ sudo journalctl -t su -o cat | tail -n 2
pam_unix(su-l:auth): authentication failure; logname=learner uid=1000 euid=0 tty=/dev/pts/1 ruser=learner rhost=  user=amira
FAILED SU (to amira) learner on pts/1
```

`pam_unix(su-l:auth): authentication failure` with who asked, `logname=learner`, and for whom, `user=amira`; then su's own `FAILED SU (to amira) learner on pts/1`. With rsyslog on, all these lines also go to `/var/log/auth.log`, as in *syslog and rsyslog*: sshd and su log to the `auth` and `authpriv` facilities.

And the old files:

```console runnable
$ ls -l /var/log/wtmp /var/log/btmp
-rw-rw---- 1 root utmp 400 Oct 29 17:53 /var/log/btmp
-rw-rw-r-- 1 root utmp 800 Oct 29 17:53 /var/log/wtmp
```

Each record is 400 bytes on this machine, 384 on x86-64. `wtmp` has two: one from `agetty`, the login prompt on this machine's console, and amira's login on `pts/2` from sshd, which still writes one for each session with a terminal. `btmp` has one, su's failure for amira; sshd's failures are not in it. Nothing on this machine reads either, and they are a partial copy: the journal and wtmpdb have it all.

## A session that should not be there

`ssh -f` asks for the password, then goes on in the background: amira is logged in, and you have your prompt back:

```console runnable
$ ssh -f amira@localhost sleep 600
amira@localhost's password:

$ who
amira    sshd         2026-10-29 17:54 (::1)
learner  pts/1        2026-10-29 17:53

$ loginctl list-sessions
SESSION  UID USER    SEAT LEADER CLASS   TTY   IDLE SINCE
     c1 1000 learner -    66     user    pts/1 no   -
     c2 1000 learner -    70     manager -     no   -
     c5 1001 amira   -    519    user    -     no   -
     c6 1001 amira   -    530    manager -     no   -

4 sessions listed.
```

Their session is a line of `who`, opened by `sshd` with no terminal, as `sleep` needs none, and two of `loginctl`: their login, `c5`, of the class `user`, and their `systemd --user`, `c6`, of the class `manager`. To end it, **`loginctl terminate-session NUMBER`** ends that one, and **`loginctl terminate-user amira`** every one of theirs, with all their processes:

```console runnable
$ sudo loginctl terminate-user amira

$ who
learner  pts/1        2026-10-29 17:53

$ last -n 2 amira
amira    ssh          ::1              Thu Oct 29 17:54 - 17:54  (00:00)
amira    ssh          ::1              Thu Oct 29 17:53 - 17:53  (00:00)

wtmpdb begins Thu Oct 29 17:53:33 2026
```

amira is gone from `who`, and `last` has their session's end. With a name, `wtmpdb begins` is the time of the oldest record it lists, their first login, not of the database's first. This ends what runs now and nothing more: amira can log in again. `sudo usermod -L amira` locks their password, and `sudo chage -E 0 amira` the whole account, SSH keys too, as in *Passwords and logins*.

## `last`'s options

| Option | What |
|---|---|
| `last -n 10` | the newest ten |
| `last amira`, `last reboot` | one user's logins, or the boots |
| `last -F` | the full times, with seconds and years |
| `last -s today`, `last -t "2026-10-01"` | since, and until, a time |
| `last -p "2026-10-29 14:00"` | who was logged in at that time |
| `last -x` | the shutdowns too |
| `last -S` | the PAM service of each login: `sshd`, `login`, `su-l` |
| `last -j` | JSON, for a script |
| `lastlog2 -u amira` | one user's latest login |
| `lastlog2 -b 90` | the users whose latest login is more than 90 days old |

Put the machine back, and leave it:

```console runnable
$ sudo systemctl stop ssh

$ sudo userdel -r amira
userdel: amira mail spool (/var/mail/amira) not found

$ exit
logout
```

```mistakes
- **Looking for failed logins with `lastb`.** There is none on Ubuntu 26.04, and sshd's failures are not in `btmp`. The journal has them all: `journalctl -u ssh -g 'Failed password'`.
- **`last -f /var/log/wtmp` on Ubuntu 26.04.** wtmpdb's `last -f` takes another wtmpdb database, not the old file; the logins are in `/var/log/wtmp.db`.
- **Taking `who` for every login since boot.** It is the logins now. `last` is every one since the records began.
- **Taking `Invalid user` for the only sign of an attack.** A guesser who knows a real name gets `Failed password for` that name. Both lines, and the addresses.
- **Locking an account, and expecting that to end the session.** `usermod -L` stops the next login. `loginctl terminate-user` ends the ones now.
- **`kill` on a user's shell, and their other sessions go on.** `loginctl terminate-user` ends all of them.
```

```quiz
id: li-who
question: "What is the difference between `who` and `last`?"
options:
  - text: "`who` lists the logins now, and `last` every login, logout and boot since its records began"
    correct: true
  - "`who` lists the users in `/etc/passwd`, and `last` the ones who logged in"
  - "`who` reads the journal, and `last` the kernel's ring buffer"
  - "`who` is for local logins, and `last` for SSH"
explain: "`who` and `w` ask systemd-logind for the sessions that exist now. `last` reads wtmpdb's database, where each login has its start and its end."
```

```quiz
id: li-records
question: "On Ubuntu 26.04, where does `last` read its records, and what writes them?"
options:
  - text: "`/var/log/wtmp.db`, an SQLite database, which `pam_wtmpdb` writes at each login and logout"
    correct: true
  - "`/var/log/wtmp`, which `login` writes"
  - "The journal, which `systemd-logind` writes"
  - "`/run/utmp`, which `sshd` writes"
explain: "The fixed-size `wtmp` records keep their time in 32 bits, which run out in 2038. wtmpdb keeps it in 64, in a database, written through PAM by every kind of login."
```

```quiz
id: li-lastlog2
question: "Which command answers \"when did each account last log in?\" fastest?"
options:
  - text: "`lastlog2`"
    correct: true
  - "`last`"
  - "`who -a`"
  - "`journalctl -u ssh`"
explain: "lastlog2's database has one record a user, the latest login. `last` has every login, and the latest of a user is the first of theirs it lists; `lastlog2 -b 90` lists the accounts unused for 90 days."
```

```quiz
id: li-invalid
question: "sshd's journal has `Invalid user oracle from 203.0.113.9`, then `Failed password for invalid user oracle`. Why does it ask a user that does not exist for a password?"
options:
  - text: "So that the one guessing cannot tell which names have accounts"
    correct: true
  - "So that the password can be checked against the root account instead"
  - "To make an account for that name if the password is right"
  - "Because sshd learns that the user does not exist only after the password"
explain: "sshd knows the name is invalid at once, and logs it. Refusing at once would tell a guesser that the name is not worth trying; asking for a password, and refusing it, looks the same as a wrong one."
```

```quiz
id: li-end
question: "amira is logged in over SSH, and must not be. Which command ends every session of theirs, now?"
options:
  - text: "`sudo loginctl terminate-user amira`"
    correct: true
  - "`sudo usermod -L amira`"
  - "`sudo passwd -d amira`"
  - "`sudo systemctl stop ssh`"
explain: "Locking their password, or removing it, changes the next login, not the sessions they have. Stopping ssh stops new logins over SSH; the sessions that run go on."
```

```task
id: li-names
title: Names that do not exist
goal: |
  Someone tried to log in to the lab machine over SSH, as users that have no account there, and as one that has. Write the names that have no account to `/home/learner/lab/logs/login-records/invalid.txt`, each once, one a line, in alphabetical order.
setup: |
  lab stop
  mkdir -p /home/learner/lab/logs/login-records; rm -f /home/learner/lab/logs/login-records/invalid.txt
  lab run 'systemctl start ssh; for u in admin oracle admin deploy learner test oracle; do ssh -n -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null "$u@localhost" true; done; exit 0' > /dev/null 2>&1
hints:
  - 'sshd logs a name with no account as `Invalid user NAME from ...`.'
  - '`sudo journalctl -u ssh -g "Invalid user" -o cat` has a line for each try.'
  - '`awk ''{print $3}''` takes the name, and `sort -u` sorts and keeps each once.'
checks:
  - name: the names that have no account, each once, in order
    run: |
      cat /home/learner/lab/logs/login-records/invalid.txt
    expect: |
      admin
      deploy
      oracle
      test
solution: |
  lab run "journalctl -u ssh -g 'Invalid user' -o cat | awk '{print \$3}' | sort -u > /home/learner/lab/logs/login-records/invalid.txt"
```

```task
id: li-came-in
title: Who came in over SSH
goal: |
  Since the lab machine started, some of its users logged in over SSH, and some in other ways. Write the names of the users who logged in over SSH to `/home/learner/lab/logs/login-records/ssh-users.txt`, each once, one a line, in alphabetical order.
setup: |
  lab stop
  mkdir -p /home/learner/lab/logs/login-records; rm -f /home/learner/lab/logs/login-records/ssh-users.txt
  rm -rf /tmp/li-key; mkdir /tmp/li-key; ssh-keygen -q -t ed25519 -N "" -f /tmp/li-key/k; cp /tmp/li-key/k.pub /home/learner/lab/.li-key.pub
  lab run 'systemctl start ssh; for u in amira bilal chen; do useradd -m -s /bin/bash $u; done; for u in amira bilal; do mkdir -p /home/$u/.ssh; cp /home/learner/lab/.li-key.pub /home/$u/.ssh/authorized_keys; chown -R $u: /home/$u/.ssh; chmod 700 /home/$u/.ssh; done; su - chen -c true' > /dev/null 2>&1
  for u in bilal amira bilal; do ssh -n -i /tmp/li-key/k -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null "$u@10.200.1.2" true > /dev/null 2>&1; done
  rm -rf /tmp/li-key /home/learner/lab/.li-key.pub
hints:
  - '`last` lists every login; `last -S` adds the PAM service of each, `sshd` for SSH.'
  - 'Or the journal: sshd logs each login as `Accepted publickey for NAME` or `Accepted password for NAME`.'
  - '`sort -u` keeps each name once.'
checks:
  - name: the users who logged in over SSH, each once, in order
    run: |
      cat /home/learner/lab/logs/login-records/ssh-users.txt
    expect: |
      amira
      bilal
solution: |
  lab run "journalctl -u ssh -g '^Accepted ' -o cat | awk '{print \$4}' | sort -u > /home/learner/lab/logs/login-records/ssh-users.txt"
```

```task
id: li-send-home
title: End amira's sessions
goal: |
  amira is logged in to the lab machine over SSH, and should not be. End every session of theirs, now, and keep their account.
setup: |
  lab stop
  rm -rf /tmp/li-key; mkdir /tmp/li-key; ssh-keygen -q -t ed25519 -N "" -f /tmp/li-key/k; cp /tmp/li-key/k.pub /home/learner/lab/.li-key.pub
  lab run 'systemctl start ssh; useradd -m -s /bin/bash amira; mkdir -p /home/amira/.ssh; cp /home/learner/lab/.li-key.pub /home/amira/.ssh/authorized_keys; chown -R amira: /home/amira/.ssh; chmod 700 /home/amira/.ssh' > /dev/null 2>&1
  rm -f /home/learner/lab/.li-key.pub
  for n in 1 2; do setsid ssh -n -i /tmp/li-key/k -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null amira@10.200.1.2 sleep 3600 > /dev/null 2>&1 < /dev/null & done
  i=0; until [ "$(lab run 'loginctl list-sessions --no-legend' 2>/dev/null | grep -cw amira)" -ge 2 ] || [ $i -ge 30 ]; do i=$((i+1)); sleep 0.5; done
hints:
  - '`who` and `loginctl list-sessions` list their sessions.'
  - '`loginctl terminate-user` ends every session of a user, with all their processes.'
  - 'Locking their password changes the next login, not the ones they have.'
checks:
  - name: no process of amira's runs
    run: |
      i=0; until [ "$(lab run 'pgrep -u amira | wc -l')" -eq 0 ] || [ $i -ge 30 ]; do i=$((i+1)); sleep 0.5; done; lab run 'echo "$(pgrep -u amira | wc -l) processes"'
    expect: 0 processes
  - name: amira's account is still there
    run: |
      lab run 'id -un amira'
    expect: amira
solution: |
  lab run 'loginctl terminate-user amira'
```
