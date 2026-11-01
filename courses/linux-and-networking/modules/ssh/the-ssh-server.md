---
id: the-ssh-server
title: "The SSH server"
summary: "`sshd` on `lab2`: the listener and the unit that runs it, `/etc/ssh/sshd_config` and the drop-ins in `sshd_config.d` that win over it, `sshd -T` for the settings in force, `Protocol` and why it does nothing now, a typo caught by `sshd -t`, by `systemctl reload` and, too late, by `restart`, `PasswordAuthentication`, `PermitRootLogin`, `PubkeyAuthentication` and `AllowUsers`, a `Match` block checked with `sshd -T -C`, the journal's side of a refused login, and `PerSourcePenalties` turning away a source that keeps failing."
minutes: 55
objectives:
  - Find `sshd`'s configuration in `/etc/ssh/sshd_config` and `sshd_config.d`, and say which value wins
  - Read the settings in force with `sshd -T`, and for one user and address with `sshd -T -C`
  - Change the configuration safely, with `sshd -t`, `systemctl reload ssh` and a second session open
  - Turn password and root logins off with `PasswordAuthentication` and `PermitRootLogin`, and limit who may log in with `AllowUsers`
  - Write a `Match` block that changes settings for some users or addresses
  - Find why a login was refused in the journal, and say what `PerSourcePenalties` does
sources:
  - title: "LPI 212.3: Secure shell (SSH)"
    url: https://wiki.lpi.org/wiki/LPIC-2_Objectives_V4.5#212.3_Secure_shell_.28SSH.29_.28weight:_4.29
  - title: "sshd(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/sshd.8.html
  - title: "sshd_config(5)"
    url: https://manpages.ubuntu.com/manpages/resolute/man5/sshd_config.5.html
  - title: "OpenSSH 9.8 release notes"
    url: https://www.openssh.com/txt/release-9.8
resources:
  - title: "Ubuntu Server: OpenSSH server"
    url: https://documentation.ubuntu.com/server/how-to/security/openssh-server/
    kind: guide
    note: "Ubuntu's own setup, with `ssh.socket` starting `sshd` on the first connection, and what changing the port takes then."
  - title: "Mozilla: OpenSSH guidelines"
    url: https://infosec.mozilla.org/guidelines/openssh
    kind: guide
    note: "A server configuration for production, setting by setting, with the reason for each."
  - title: "ssh-audit"
    url: https://github.com/jtesta/ssh-audit
    kind: tool
    note: "Connects to a server and reports its algorithms, key types and version against current advice."
---

## sshd

The server is **`sshd`**. Start both machines, `lab2` with `inner` too, a machine behind it that this lesson uses at the end:

```console runnable node=1
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/ssh-lab
```

```console runnable node=2
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/ssh-lab inner

$ systemctl is-active ssh.service ssh.socket
active
inactive

$ ps -o pid,user,args -C sshd
    PID USER     COMMAND
    116 root     sshd: /usr/sbin/sshd -D [listener] 0 of 10-100 startups
    193 root     sshd: /usr/sbin/sshd -D -o HostKey=/etc/ssh/inner/ssh_host_ed25519_key -o PidFile=/run/sshd-inner.pid [listener] 0 of 10-100 startups
```

One `sshd` runs as root, the **listener**: it accepts connections, and for each one starts an `sshd-session`, which does the key exchange, the login and the session, so a crash in one connection is that connection's alone. `0 of 10-100 startups` counts connections that have not logged in yet, against `MaxStartups`. The second listener is `inner`'s, started by `ssh-lab inner` with a host key of its own. The unit is **`ssh.service`**, which `ssh-lab` started. A plain Ubuntu install has **`ssh.socket`** enabled instead: systemd listens on port 22, and starts `ssh.service` on the first connection, so `sshd` takes no memory until someone connects; there, the port comes from the socket unit, and changing `Port` needs `systemctl daemon-reload` and a restart of `ssh.socket`.

## The files

```console runnable node=2
$ ls /etc/ssh
inner   ssh_config    ssh_host_ecdsa_key      ssh_host_ed25519_key      ssh_host_rsa_key      sshd_config
moduli  ssh_config.d  ssh_host_ecdsa_key.pub  ssh_host_ed25519_key.pub  ssh_host_rsa_key.pub  sshd_config.d

$ grep -v -E '^#|^$' /etc/ssh/sshd_config
Include /etc/ssh/sshd_config.d/*.conf
KbdInteractiveAuthentication no
UsePAM yes
X11Forwarding yes
PrintMotd no
AcceptEnv LANG LC_* COLORTERM NO_COLOR
Subsystem	sftp	/usr/lib/openssh/sftp-server

$ ls /etc/ssh/sshd_config.d
05-lab.conf

$ cat /etc/ssh/sshd_config.d/05-lab.conf
# ssh-lab: no penalties for the lab machines, which fail on purpose
PerSourcePenaltyExemptList 127.0.0.0/8,::1,10.200.0.0/16,10.201.0.1
```

`/etc/ssh` holds both sides: `ssh_config` is the client's, and `sshd_config` the server's, with the host keys of *Host keys* and `moduli`, the primes for the older Diffie-Hellman key exchange; `inner` is the lab's, with `inner`'s host key. Most of `sshd_config` is comments, each a setting at its default. Like the client, **`sshd` takes the first value it finds** for each setting, and the first line is `Include /etc/ssh/sshd_config.d/*.conf`, so **a drop-in wins over the main file**, and drop-ins are read in name order, so `05-lab.conf` wins over `10-anything.conf`. Change settings in a drop-in of your own and leave `sshd_config` as the package shipped it, which keeps upgrades from asking about it; cloud images add `50-cloud-init.conf`, which can set `PasswordAuthentication` before yours if yours sorts after it.

`05-lab.conf` is the lab's own: it exempts the lab's addresses from `PerSourcePenalties`, which the end of this lesson shows, because the lessons and the tasks fail logins on purpose.

## What sshd will do: sshd -T

Reading the files tells you what is set; **`sshd -T`** tells you what `sshd` will do, every setting with its value after every file and every default, in lower case:

```console runnable node=2
$ sudo sshd -T | wc -l
103

$ sudo sshd -T | grep -E '^(port|listenaddress|permitrootlogin|pubkeyauthentication|passwordauthentication|kbdinteractiveauthentication|usepam|authorizedkeysfile|maxauthtries|logingracetime|x11forwarding) '
port 22
listenaddress [::]:22
listenaddress 0.0.0.0:22
usepam yes
logingracetime 120
maxauthtries 6
permitrootlogin prohibit-password
pubkeyauthentication yes
passwordauthentication yes
kbdinteractiveauthentication no
x11forwarding yes
authorizedkeysfile .ssh/authorized_keys .ssh/authorized_keys2
```

- **`port`** and **`listenaddress`**: port 22 on every address, IPv4 and IPv6.
- **`permitrootlogin prohibit-password`**: root may log in, but not with a password, so only with a key; `no` refuses root altogether, `forced-commands-only` allows only keys with `command=`, and `yes` allows passwords too.
- **`pubkeyauthentication yes`**: keys in **`authorizedkeysfile`**, `~/.ssh/authorized_keys` or `authorized_keys2`, relative to the user's home.
- **`passwordauthentication yes`**: the account's password, checked by PAM, since **`usepam yes`**.
- **`kbdinteractiveauthentication no`**: the other way to ask for a password, a conversation PAM leads, which also does one-time codes; Ubuntu turns it off, so that `PasswordAuthentication` alone decides about passwords.
- **`maxauthtries 6`** attempts per connection, and **`logingracetime 120`** seconds to finish logging in.

The LPI objectives list **`Protocol`**, which chose between SSH protocol versions 1 and 2. Version 1 was broken, and OpenSSH removed it in 7.6, in 2017; `Protocol` is still accepted, and does nothing:

```console runnable node=2
$ echo 'Protocol 2' | sudo tee /etc/ssh/sshd_config.d/10-lab.conf
Protocol 2

$ sudo sshd -t; echo $?
0

$ sudo sshd -T | grep -c '^protocol'
0
```

**`sshd -t`** tests the configuration and prints nothing when it is good; `sshd -T` has no `protocol` line, since there is nothing left to choose.

## Changing it safely

A mistake in `sshd`'s configuration can lock everyone out, you included, and over the network there is no second way in. Three habits:

1. **Test with `sshd -t`** before telling `sshd` about the change.
2. **Reload, do not restart.** A reload makes the listener read the files again, for new connections only; a restart stops it and starts it.
3. **Keep a session open**, and log in again from a second terminal before closing it. Each session is its own process, and survives both a reload and a restart; only new logins use the new settings, so a new login is the test.

Here is a typo, seen by each of them:

```console runnable node=2
$ echo 'PasswordAuthentcation no' | sudo tee /etc/ssh/sshd_config.d/10-lab.conf
PasswordAuthentcation no

$ sudo sshd -t; echo $?
/etc/ssh/sshd_config.d/10-lab.conf: line 1: Bad configuration option: PasswordAuthentcation
/etc/ssh/sshd_config.d/10-lab.conf: terminating, 1 bad configuration options
255

$ sudo systemctl reload ssh; systemctl is-active ssh
Job for ssh.service failed.
See "systemctl status ssh.service" and "journalctl -xeu ssh.service" for details.
active

$ systemctl cat ssh | grep -E '^(ExecStartPre|ExecReload|KillMode|Restart)'
ExecStartPre=/usr/sbin/sshd -t
ExecReload=/usr/sbin/sshd -t
ExecReload=/bin/kill -HUP $MAINPID
KillMode=process
Restart=on-failure
RestartPreventExitStatus=255
```

`sshd -t` names the file, the line and the word. The unit's `ExecReload` runs `sshd -t` first and sends `SIGHUP` only if it passes, so the reload failed and `sshd` kept running with the old settings. A restart runs the same test in `ExecStartPre`, but only after stopping the listener:

```console runnable node=2
$ sudo systemctl restart ssh; systemctl is-active ssh
Job for ssh.service failed because the control process exited with error code.
See "systemctl status ssh.service" and "journalctl -xeu ssh.service" for details.
activating
```

```console runnable node=1
$ ssh lab2 true; echo $?
ssh: connect to host lab2 port 22: Connection refused
255
```

`activating` is systemd trying again, as `Restart=on-failure` says, and failing each time. Nothing listens on `lab2` now: every new connection is refused, which on a server you reach only over SSH means a trip to its console. **`KillMode=process`** is why a session already open survives: stopping the unit kills only the listener, not the `sshd-session` processes. Fix the word, test, and start it:

```console runnable node=2
$ echo 'PasswordAuthentication no' | sudo tee /etc/ssh/sshd_config.d/10-lab.conf
PasswordAuthentication no

$ sudo sshd -t && sudo systemctl start ssh; systemctl is-active ssh
active
```

## Who may log in

That drop-in turned **`PasswordAuthentication`** off, and before a key was installed, which on a real server is the wrong order:

```console runnable node=2
$ sudo sshd -T | grep -E '^(passwordauthentication|permitrootlogin) '
permitrootlogin prohibit-password
passwordauthentication no
```

```console runnable node=1
$ ssh-keygen -q -t ed25519 -N '' -f ~/.ssh/id_ed25519

$ ssh-copy-id -o StrictHostKeyChecking=accept-new lab2; echo $?
/usr/bin/ssh-copy-id: INFO: Source of key(s) to be installed: "/home/learner/.ssh/id_ed25519.pub"
/usr/bin/ssh-copy-id: INFO: attempting to log in with the new key(s), to filter out any that are already installed
/usr/bin/ssh-copy-id: INFO: 1 key(s) remain to be installed -- if you are prompted now it is to install the new keys
learner@lab2: Permission denied (publickey).
1
```

`ssh-copy-id` needs a password login to install the key, and there is none. Turn passwords back on for a moment with a reload, install the key, and turn them off again:

```console runnable node=2
$ sudo rm /etc/ssh/sshd_config.d/10-lab.conf; sudo systemctl reload ssh
```

```console runnable node=1
$ ssh-copy-id lab2
/usr/bin/ssh-copy-id: INFO: Source of key(s) to be installed: "/home/learner/.ssh/id_ed25519.pub"
/usr/bin/ssh-copy-id: INFO: attempting to log in with the new key(s), to filter out any that are already installed
/usr/bin/ssh-copy-id: INFO: 1 key(s) remain to be installed -- if you are prompted now it is to install the new keys
learner@lab2's password:

Number of key(s) added: 1

Now try logging into the machine, with: "ssh 'lab2'"
and check to make sure that only the key(s) you wanted were added.
```

```console runnable node=2
$ echo 'PasswordAuthentication no' | sudo tee /etc/ssh/sshd_config.d/10-lab.conf
PasswordAuthentication no

$ sudo sshd -t && sudo systemctl reload ssh
```

```console runnable node=1
$ ssh lab2 hostname
lab2

$ ssh -o PubkeyAuthentication=no lab2 true
learner@lab2: Permission denied (publickey).

$ ssh root@lab2 true
root@lab2: Permission denied (publickey).
```

The key logs in; without it, `publickey` is the only method left, and the server says so. Root, with no key of its own, is refused the same way, and with `PermitRootLogin prohibit-password` a password would not help. With keys only, guessing passwords is useless, and the attempts in the journal stop mattering.

**`AllowUsers`** names the accounts that may log in at all, separated by spaces, with `*` and `?`, and `user@host` for a user from somewhere only; anyone not listed is refused, whatever their key or password. **`DenyUsers`**, **`AllowGroups`** and **`DenyGroups`** are the others; `sshd` checks `DenyUsers`, then `AllowUsers`, then `DenyGroups`, then `AllowGroups`, and a login must pass every one that is set:

```console runnable node=2
$ echo 'AllowUsers learner kim' | sudo tee -a /etc/ssh/sshd_config.d/10-lab.conf
AllowUsers learner kim

$ sudo sshd -t && sudo systemctl reload ssh

$ sudo sshd -T | grep '^allowusers'
allowusers learner
allowusers kim
```

```console runnable node=1
$ ssh alex@lab2 true
alex@lab2: Permission denied (publickey).
```

`alex` is refused with the same message as a missing key: the client is told nothing about why, so as not to help someone guessing. The server's journal says, with the logins before it:

```console runnable node=2
$ sudo journalctl -u ssh -o cat --no-pager | grep -E 'alex|root|^Accepted' | tail -6 | cut -c1-120
Accepted password for learner from 10.200.1.2 port 41530 ssh2
Accepted publickey for learner from 10.200.1.2 port 41536 ssh2: ED25519 SHA256:IAjZqka7PVj4a7nVyMrOFgcYgLsBB63EaC0aWOgRt
Connection closed by authenticating user root 10.200.1.2 port 42716 [preauth]
User alex from 10.200.1.2 not allowed because not listed in AllowUsers
Connection closed by invalid user alex 10.200.1.2 port 42722 [preauth]
```

The password login was `ssh-copy-id`'s, and the key login the one after it. Root's connection closed `[preauth]`, before it logged in, since it had no key to offer; `alex` was turned away before any key was looked at, as an `invalid user`.

## Match

A **`Match`** block changes settings for connections that match it: `Match User`, `Group`, `Address`, `Host`, `LocalPort` or `LocalAddress`, with patterns and lists, and several criteria on one line all have to match. The block lasts until the next `Match` or the end of the file, so it goes last, and only some settings, listed in `sshd_config(5)`, may be inside one. Let `kim` use a password from `lab1`'s network, and nobody else, from anywhere:

```console runnable node=2
$ sudo tee -a /etc/ssh/sshd_config.d/10-lab.conf <<'EOF'
> Match User kim Address 10.200.1.0/24
>     PasswordAuthentication yes
> EOF
Match User kim Address 10.200.1.0/24
    PasswordAuthentication yes

$ sudo sshd -t && sudo systemctl reload ssh
```

**`sshd -T -C`** prints the settings for a connection you describe, by user, host and address, without anyone connecting:

```console runnable node=2
$ sudo sshd -T -C user=kim,host=lab1,addr=10.200.1.2 | grep '^passwordauthentication'
passwordauthentication yes

$ sudo sshd -T -C user=kim,host=inner,addr=10.201.0.2 | grep '^passwordauthentication'
passwordauthentication no

$ sudo sshd -T -C user=learner,host=lab1,addr=10.200.1.2 | grep '^passwordauthentication'
passwordauthentication no
```

And from `lab1`, `kim` logs in with their password, `Kim-ssh-26`, typed here:

```console runnable node=1
$ ssh kim@lab2 id -un
kim@lab2's password:
kim
```

## Penalties

A server on the internet sees connections all day from machines trying passwords, or opening connections and doing nothing. Since OpenSSH 9.8, **`PerSourcePenalties`** turns away an address that keeps doing that: each failure adds seconds to a penalty for its source, and once a penalty passes a minimum, connections from there are dropped until it runs out. `inner` has no exemption; make it open twenty connections that never log in, which is what `ssh-keyscan` does:

```console runnable node=2
$ for i in $(seq 20); do sudo ip netns exec inner ssh-keyscan -t ed25519 10.201.0.1 2>&1 | head -1 | cut -c1-40; done | uniq -c
     16 # 10.201.0.1:22 SSH-2.0-OpenSSH_10.2p1 U
      4 10.201.0.1: Connection closed by remote

$ sudo journalctl -u ssh -o cat --no-pager | grep -E 'srclimit_penalise|drop connection' | head -2 | cut -c1-140
srclimit_penalise: 10.201.0.2/32: activating ipv4 penalty of 16 seconds for penalty: connections without attempting authentication
drop connection #0 from [10.201.0.2]:54596 on [10.201.0.1]:22 penalty: connections without attempting authentication

$ sudo sshd -T | grep -E '^persourcepenalt'
persourcepenaltyexemptlist 127.0.0.0/8,::1,10.200.0.0/16,10.201.0.1
persourcepenalties crash:90 authfail:5 noauth:1 grace-exceeded:10 refuseconnection:10 max:600 min:15 max-sources4:65536 max-sources6:65536 overflow:permissive overflow6:permissive
```

`noauth:1` adds a second for each connection that does not try to log in, `authfail:5` five for a failed login, and `crash:90` ninety for one that crashes its `sshd-session`; `min:15` is how much is needed before anything is dropped, and `max:600` the longest a penalty lasts. The penalty is per address, so it is gone for `inner` in seconds, and a firewall or `fail2ban` can still block for longer. `PerSourcePenaltyExemptList` names addresses that are never penalised, which is what `05-lab.conf` does for `lab1` and `lab2`; on a real server it is for your own monitoring and your own office.

```console runnable node=1
$ exit
logout
```

```console runnable node=2
$ exit
logout
```

```mistakes
- **Editing settings in a drop-in that sorts after another that sets them.** The first value wins, so `50-cloud-init.conf`'s `PasswordAuthentication yes` beats `60-mine.conf`; name yours to sort first, and check with `sshd -T`.
- **`systemctl restart ssh` after an untested change.** A typo stops the listener and leaves nothing to log in to; run `sshd -t`, then `systemctl reload ssh`.
- **Closing your only session after a change.** Each session survives the change, and only new logins test it; log in from a second terminal first.
- **Turning passwords off before your key is installed.** `ssh-copy-id` needs a password to install it; install the key, test it, then turn passwords off.
- **A `Match` block in the middle of a file.** Everything after it, to the next `Match` or the end of the file, belongs to it; put `Match` blocks last.
- **Reading the files and not `sshd -T`.** The files say what is set, not what wins; `sshd -T`, and `sshd -T -C` for one connection, say what `sshd` will do.
- **Expecting `Protocol 2` to change something.** Protocol 1 is gone since OpenSSH 7.6; the setting is ignored.
- **Looking at the client for why a login was refused.** The client is told only `Permission denied`; the reason, `not listed in AllowUsers` among them, is in the server's journal.
```

```quiz
id: ss-dropin
question: "`sshd_config` has `PasswordAuthentication yes` after its `Include` line, and `sshd_config.d/10-local.conf` has `PasswordAuthentication no`. What does `sshd` use?"
options:
  - text: "`no`: the drop-in is read at the `Include`, first, and the first value wins"
    correct: true
  - "`yes`: the main file wins"
  - "`yes`: the last value wins"
  - "Neither: `sshd -t` reports a conflict"
explain: "`sshd -T | grep passwordauthentication` settles it; on Ubuntu the `Include` is the main file's first line."
```

```quiz
id: ss-reload
question: "A drop-in has a typo, and you run `systemctl reload ssh`. What happens?"
options:
  - text: "The reload fails its `sshd -t`, and `sshd` keeps running with the old settings"
    correct: true
  - "`sshd` stops, and no one can log in"
  - "`sshd` skips the bad line and loads the rest"
  - "Every open session is closed"
explain: "Ubuntu's unit runs `sshd -t` before sending `SIGHUP`; a restart would stop the listener first and leave nothing running."
```

```quiz
id: ss-session
question: "Why keep a session open while you change `sshd`'s configuration?"
options:
  - text: "Open sessions keep running whatever the change, so you can still fix it if new logins fail"
    correct: true
  - "`sshd` only reads its files while a session is open"
  - "A reload needs a logged-in user"
  - "It stops PerSourcePenalties from blocking you"
explain: "Each session is its own `sshd-session` process; only new logins use the new settings."
```

```quiz
id: ss-prohibit
question: "What does `PermitRootLogin prohibit-password` allow?"
options:
  - text: "Root may log in with a key, never with a password"
    correct: true
  - "Root may never log in"
  - "Root may log in with a password only from the console"
  - "Root may log in only with a key that has `command=`"
explain: "`no` refuses root entirely, and `forced-commands-only` is the last option."
```

```quiz
id: ss-test-match
question: "Which command shows whether `kim` gets password logins from 10.0.0.5, without connecting?"
options:
  - text: "`sudo sshd -T -C user=kim,host=x,addr=10.0.0.5 | grep passwordauthentication`"
    correct: true
  - "`sudo sshd -t -u kim`"
  - "`ssh -G kim@10.0.0.5 | grep passwordauthentication`"
  - "`sudo grep -A2 Match /etc/ssh/sshd_config`"
explain: "`-C` describes a connection to test `Match` blocks against; `ssh -G` prints the client's settings, not the server's."
```

```quiz
id: ss-allow-denied
question: "After adding `AllowUsers learner`, `alex` gets `Permission denied (publickey)`. Where is the reason recorded?"
options:
  - text: "In the server's journal: `User alex from … not allowed because not listed in AllowUsers`"
    correct: true
  - "In `alex`'s `~/.ssh/known_hosts`"
  - "In the client's output with `-v`, which shows `AllowUsers`"
  - "Nowhere: `sshd` does not log refusals"
explain: "The client is told only that it was refused, on purpose; `journalctl -u ssh` on the server has the reason."
```

```quiz
id: ss-protocol
question: "A guide says to put `Protocol 2` in `sshd_config`. What does it do on a current OpenSSH?"
options:
  - text: "Nothing: protocol 1 was removed in OpenSSH 7.6, and the setting is ignored"
    correct: true
  - "It turns protocol 1 off"
  - "It makes `sshd -t` fail"
  - "It allows both protocols"
explain: "`sshd -t` accepts the line, and `sshd -T` shows no `protocol` setting at all."
```

```quiz
id: ss-penalty
question: "An address that opened hundreds of connections without logging in now gets its connections closed at once. What is doing that?"
options:
  - text: "`PerSourcePenalties`, which drops a source's connections for a while once it has failed enough"
    correct: true
  - "`MaxAuthTries`"
  - "`LoginGraceTime`"
  - "`AllowUsers`"
explain: "The journal says `srclimit_penalise` and `drop connection`; `PerSourcePenaltyExemptList` names addresses it never applies to."
```

```task
id: ss-keys-only
title: Keys only
goal: |
  On `lab1`, your key is installed for `learner`. Turn password logins off in `lab1`'s `sshd`, and root logins off altogether, in a drop-in in `/etc/ssh/sshd_config.d`, and make the running `sshd` use it. Your key must still log in.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/ssh-lab; su - learner -c "ssh-keygen -q -t ed25519 -N \"\" -f ~/.ssh/id_ed25519; cp ~/.ssh/id_ed25519.pub ~/.ssh/authorized_keys; chmod 600 ~/.ssh/authorized_keys"' >/dev/null 2>&1
hints:
  - '`PasswordAuthentication no` and `PermitRootLogin no`, in a file such as `/etc/ssh/sshd_config.d/10-keys.conf`.'
  - '`sudo sshd -t` before `sudo systemctl reload ssh`.'
  - '`sudo sshd -T | grep -E "^(passwordauthentication|permitrootlogin) "` shows what wins.'
checks:
  - name: sshd -T says no to both
    run: |
      lab run 'sshd -T | grep -E "^(passwordauthentication|permitrootlogin) " | sort | tr "\n" " "'
    expect: "passwordauthentication no permitrootlogin no "
  - name: the running sshd offers only keys
    run: |
      lab run 'for i in $(seq 30); do r=$(su learner -c "cd && ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o PubkeyAuthentication=no lab1 true" 2>&1 | grep -o "Permission denied ([a-z,-]*)"); [ -n "$r" ] && break; sleep 0.1; done; echo "$r"'
    expect: "Permission denied (publickey)"
  - name: your key still logs in
    run: |
      lab run 'for i in $(seq 30); do r=$(su learner -c "cd && ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new lab1 hostname" 2>/dev/null); [ -n "$r" ] && break; sleep 0.1; done; echo "$r"'
    expect: "lab1"
solution: |
  lab
  printf 'PasswordAuthentication no\nPermitRootLogin no\n' | sudo tee /etc/ssh/sshd_config.d/10-keys.conf
  sudo sshd -t
  sudo systemctl reload ssh
```

```task
id: ss-allow
title: Two accounts only
goal: |
  On `lab1`, your key is installed for `learner`, `kim` and `alex`. Let only `learner` and `kim` log in to `lab1` over SSH, with a setting in a drop-in, and make the running `sshd` use it.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/ssh-lab; su - learner -c "ssh-keygen -q -t ed25519 -N \"\" -f ~/.ssh/id_ed25519"; for u in learner kim alex; do install -d -m 700 -o $u -g $u /home/$u/.ssh; cp /home/learner/.ssh/id_ed25519.pub /home/$u/.ssh/authorized_keys; chown $u:$u /home/$u/.ssh/authorized_keys; chmod 600 /home/$u/.ssh/authorized_keys; done' >/dev/null 2>&1
hints:
  - '`AllowUsers` takes a list of names separated by spaces.'
  - 'Put it in a file in `/etc/ssh/sshd_config.d`, test with `sudo sshd -t`, and reload.'
  - '`ssh -o BatchMode=yes alex@lab1 true` should be refused, and the journal says why.'
checks:
  - name: sshd -T allows learner and kim
    run: |
      lab run 'sshd -T | sed -n "s/^allowusers //p" | sort | tr "\n" " "'
    expect: "kim learner "
  - name: kim logs in
    run: |
      lab run 'for i in $(seq 30); do r=$(su learner -c "cd && ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new kim@lab1 id -un" 2>/dev/null); [ -n "$r" ] && break; sleep 0.1; done; echo "$r"'
    expect: "kim"
  - name: alex is refused
    run: |
      lab run 'for i in $(seq 30); do r=$(su learner -c "cd && ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new alex@lab1 id -un" 2>&1 | grep -o -E "^alex$|Permission denied"); [ -n "$r" ] && break; sleep 0.1; done; echo "$r"'
    expect: "Permission denied"
solution: |
  lab
  echo 'AllowUsers learner kim' | sudo tee /etc/ssh/sshd_config.d/10-allow.conf
  sudo sshd -t
  sudo systemctl reload ssh
```

```task
id: ss-match
title: One exception
goal: |
  Turn password logins off on `lab1`, except for `kim` connecting from `127.0.0.1`, who may still use their password, `Kim-ssh-26`. Do it in a drop-in, and make the running `sshd` use it.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/ssh-lab' >/dev/null 2>&1
hints:
  - '`PasswordAuthentication no` for everyone, then a `Match` block at the end of the file.'
  - '`Match User kim Address 127.0.0.1`, with `PasswordAuthentication yes` under it.'
  - '`sudo sshd -T -C user=kim,host=localhost,addr=127.0.0.1` shows what `kim` gets from there.'
checks:
  - name: kim gets passwords from 127.0.0.1 only
    run: |
      lab run 'for c in user=kim,host=localhost,addr=127.0.0.1 user=kim,host=lab1,addr=10.200.1.2 user=alex,host=localhost,addr=127.0.0.1; do sshd -T -C $c | sed -n "s/^passwordauthentication //p"; done | tr "\n" " "'
    expect: "yes no no "
  - name: kim logs in with the password from 127.0.0.1
    run: |
      lab run 'printf "#!/bin/sh\necho Kim-ssh-26\n" > /tmp/ask-kim; chmod 755 /tmp/ask-kim; for i in $(seq 30); do r=$(su learner -c "cd && SSH_ASKPASS=/tmp/ask-kim SSH_ASKPASS_REQUIRE=force ssh -o StrictHostKeyChecking=accept-new -o PreferredAuthentications=password -o NumberOfPasswordPrompts=1 kim@127.0.0.1 id -un" 2>/dev/null </dev/null); [ -n "$r" ] && break; sleep 0.1; done; echo "$r"'
    expect: "kim"
  - name: kim's password is refused from lab1's address
    run: |
      lab run 'printf "#!/bin/sh\necho Kim-ssh-26\n" > /tmp/ask-kim; chmod 755 /tmp/ask-kim; for i in $(seq 30); do r=$(su learner -c "cd && SSH_ASKPASS=/tmp/ask-kim SSH_ASKPASS_REQUIRE=force ssh -o StrictHostKeyChecking=accept-new -o PreferredAuthentications=password -o NumberOfPasswordPrompts=1 kim@10.200.1.2 id -un" 2>&1 </dev/null | grep -o -E "^kim$|Permission denied \([a-z,-]*\)"); [ -n "$r" ] && break; sleep 0.1; done; echo "$r"'
    expect: "Permission denied (publickey)"
solution: |
  lab
  sudo tee /etc/ssh/sshd_config.d/10-kim.conf <<'EOF'
  PasswordAuthentication no
  Match User kim Address 127.0.0.1
      PasswordAuthentication yes
  EOF
  sudo sshd -t
  sudo systemctl reload ssh
```
