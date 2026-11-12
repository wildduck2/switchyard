---
id: host-keys
title: "Host keys"
summary: "The server's side of trust: the host key pairs in `/etc/ssh`, one per type and none for DSA, new ones made with `ssh-keygen -A` for a machine copied from an image, the fingerprint checked on the server before typing `yes`, `known_hosts` with its hashed names, `ssh-keygen -F` and `-R`, `UpdateHostKeys`, `ssh-keyscan` and what it does not prove, `StrictHostKeyChecking` and its four values, a changed host key from both sides, the system-wide `/etc/ssh/ssh_known_hosts`, and fingerprints in DNS."
minutes: 45
objectives:
  - Name the host key files in `/etc/ssh`, and the modes the private and public halves need
  - Make new host keys with `ssh-keygen -A`, and say why a machine copied from an image needs them
  - Check a server's fingerprint on the server before accepting it, and find a host in a hashed `known_hosts` with `ssh-keygen -F`
  - Handle a changed host key, removing the old one with `ssh-keygen -R` only once the new one is checked
  - Choose a `StrictHostKeyChecking` value, and say what `ssh-keyscan` does and does not prove
  - Give every user the host keys in `/etc/ssh/ssh_known_hosts`
sources:
  - title: "LPI 110.3: Securing data with encryption"
    url: https://wiki.lpi.org/wiki/LPIC-1_Objectives_V5.0#110.3_Securing_data_with_encryption
  - title: "ssh(1): Verifying host keys"
    url: https://manpages.ubuntu.com/manpages/resolute/man1/ssh.1.html
  - title: "sshd(8): SSH_KNOWN_HOSTS file format"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/sshd.8.html
  - title: "ssh-keygen(1)"
    url: https://manpages.ubuntu.com/manpages/resolute/man1/ssh-keygen.1.html
  - title: "ssh-keyscan(1)"
    url: https://manpages.ubuntu.com/manpages/resolute/man1/ssh-keyscan.1.html
  - title: "ssh_config(5)"
    url: https://manpages.ubuntu.com/manpages/resolute/man5/ssh_config.5.html
resources:
  - title: "OpenSSH 10.0 release notes"
    url: https://www.openssh.com/txt/release-10.0
    kind: reference
    note: "DSA removed from OpenSSH altogether, which is why `/etc/ssh` has no `ssh_host_dsa_key` any more."
  - title: "RFC 4255: Using DNS to Securely Publish SSH Key Fingerprints"
    url: https://www.rfc-editor.org/rfc/rfc4255
    kind: spec
    note: "The SSHFP record that `ssh-keygen -r` prints and `VerifyHostKeyDNS` checks."
  - title: "ArchWiki: OpenSSH"
    url: https://wiki.archlinux.org/title/OpenSSH
    kind: guide
    note: "The server's setup and its host keys, and fingerprints checked from the server's console."
---

## The server's keys

A user proves who they are with a key in `authorized_keys`; the server proves which machine it is with a **host key**, one pair per key type, made when `openssh-server` was installed. Start both machines, and look on `lab2`:

```console runnable node=1
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/ssh-lab
```

```console runnable node=2
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/ssh-lab

$ ls -l /etc/ssh/ssh_host_*
-rw------- 1 root root  505 Nov  1 05:58 /etc/ssh/ssh_host_ecdsa_key
-rw-r--r-- 1 root root  172 Nov  1 05:58 /etc/ssh/ssh_host_ecdsa_key.pub
-rw------- 1 root root  399 Nov  1 05:58 /etc/ssh/ssh_host_ed25519_key
-rw-r--r-- 1 root root   92 Nov  1 05:58 /etc/ssh/ssh_host_ed25519_key.pub
-rw------- 1 root root 2590 Nov  1 05:58 /etc/ssh/ssh_host_rsa_key
-rw-r--r-- 1 root root  564 Nov  1 05:58 /etc/ssh/ssh_host_rsa_key.pub

$ grep -i '^#*HostKey ' /etc/ssh/sshd_config
#HostKey /etc/ssh/ssh_host_rsa_key
#HostKey /etc/ssh/ssh_host_ecdsa_key
#HostKey /etc/ssh/ssh_host_ed25519_key
```

- **`ssh_host_ed25519_key`**, **`ssh_host_ecdsa_key`** and **`ssh_host_rsa_key`** are the private halves, mode 600 and root's: anyone who reads one can pretend to be this machine.
- The **`.pub`** files are the public halves, readable by all, since every client is sent them anyway.
- There is no **`/etc/ssh/ssh_host_dsa_key`**, and no `ssh_host_dsa_key.pub`. Older systems had them, and a guide may still list them, but DSA was turned off by default in OpenSSH 7.0 and removed in 10.0.

`sshd` loads these three by default; the `HostKey` lines, commented out, name them, and a `HostKey` line set in a drop-in would replace the list.

## New host keys

A machine copied from an image, a cloned virtual machine or a restored backup, has the host keys of the machine it was copied from, and so does every other copy: one of them could pretend to be any other, and none of them can be told apart. Each copy needs keys of its own. **`ssh-keygen -A`** makes every default host key type that is missing, so remove the old ones first, and restart `sshd`, which reads its keys when it starts:

```console runnable node=2
$ sudo rm /etc/ssh/ssh_host_*

$ sudo ssh-keygen -A
ssh-keygen: generating new host keys: RSA ECDSA ED25519

$ sudo systemctl restart ssh

$ ls -l /etc/ssh/ssh_host_*
-rw------- 1 root root  505 Nov  1 06:45 /etc/ssh/ssh_host_ecdsa_key
-rw-r--r-- 1 root root  171 Nov  1 06:45 /etc/ssh/ssh_host_ecdsa_key.pub
-rw------- 1 root root  399 Nov  1 06:45 /etc/ssh/ssh_host_ed25519_key
-rw-r--r-- 1 root root   91 Nov  1 06:45 /etc/ssh/ssh_host_ed25519_key.pub
-rw------- 1 root root 2590 Nov  1 06:45 /etc/ssh/ssh_host_rsa_key
-rw-r--r-- 1 root root  563 Nov  1 06:45 /etc/ssh/ssh_host_rsa_key.pub

$ ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
256 SHA256:VRgXlAwl3JZ0+vWQw/7Hx7Q6UrnAFLWxGy5JXyx6v1A root@lab2 (ED25519)
```

The keys are new, with the comment `root@lab2`, the user and machine that made them. Image tools such as `cloud-init` do this on a copy's first boot, and on Debian and Ubuntu `dpkg-reconfigure openssh-server` makes them too. The last line is the fingerprint every client should see for `lab2`, and it is how you check one.

## The first connection, checked

Make a key on `lab1` and install it, which is the first connection to `lab2`, and so the question:

```console runnable node=1
$ ssh-keygen -q -t ed25519 -N '' -f ~/.ssh/id_ed25519

$ ssh-copy-id lab2
/usr/bin/ssh-copy-id: INFO: Source of key(s) to be installed: "/home/learner/.ssh/id_ed25519.pub"
The authenticity of host 'lab2 (10.200.2.2)' can't be established.
ED25519 key fingerprint is: SHA256:VRgXlAwl3JZ0+vWQw/7Hx7Q6UrnAFLWxGy5JXyx6v1A
This key is not known by any other names.
Are you sure you want to continue connecting (yes/no/[fingerprint])? yes
/usr/bin/ssh-copy-id: INFO: attempting to log in with the new key(s), to filter out any that are already installed
/usr/bin/ssh-copy-id: INFO: 1 key(s) remain to be installed -- if you are prompted now it is to install the new keys
learner@lab2's password:

Number of key(s) added: 1

Now try logging into the machine, with: "ssh 'lab2'"
and check to make sure that only the key(s) you wanted were added.
```

`ED25519 key fingerprint is` is the line to compare with the one `lab2` printed for its own key, and they match, so `yes` was typed, and then the password. On a real network you get the fingerprint from somewhere the network between you cannot change: from the server's console, from its administrator, from a cloud provider's boot log, which prints the new host keys, or from DNS signed with DNSSEC, at the end of this lesson. Instead of `yes`, you can paste the fingerprint you were given, and `ssh` compares it for you.

Typing `yes` without comparing defeats the point: a machine that sits between you and `lab2`, and answers in its place, shows its own key, and gets the same `yes`. Once a key is known, `ssh` checks it at every login, so the first one is the only time a person has to.

## known_hosts

```console runnable node=1
$ wc -l ~/.ssh/known_hosts
3 /home/learner/.ssh/known_hosts

$ cut -d' ' -f1,2 ~/.ssh/known_hosts
|1|7IHcKVGZ/e1TaxvowKgLaMovhY8=|Ul7k36Krf2S+XM4ONn0mObK87UA= ssh-ed25519
|1|oK4+IdacydAH2wkEb9nLc4OwrPc=|t3kvPuxqRYWHYQbVEYzd26Wm9tY= ssh-rsa
|1|uFeGFDxbl7xM8+ICQl4ZB1Dk+F4=|rSeGXicHmKlDQmVNWay06tEzMAU= ecdsa-sha2-nistp256

$ ssh-keygen -F lab2 | cut -c1-90
# Host lab2 found: line 1
|1|7IHcKVGZ/e1TaxvowKgLaMovhY8=|Ul7k36Krf2S+XM4ONn0mObK87UA= ssh-ed25519 AAAAC3NzaC1lZDI1N
# Host lab2 found: line 2
|1|oK4+IdacydAH2wkEb9nLc4OwrPc=|t3kvPuxqRYWHYQbVEYzd26Wm9tY= ssh-rsa AAAAB3NzaC1yc2EAAAADA
# Host lab2 found: line 3
|1|uFeGFDxbl7xM8+ICQl4ZB1Dk+F4=|rSeGXicHmKlDQmVNWay06tEzMAU= ecdsa-sha2-nistp256 AAAAE2VjZ
```

Each line is a name, a key type and the key. The name is **hashed**: `|1|`, a random salt, and an HMAC of `lab2` made with that salt, so someone who reads your `known_hosts` cannot list the machines you log in to, which `HashKnownHosts yes` in Ubuntu's `/etc/ssh/ssh_config` asks for. You cannot read the names back either, so you look a host up: **`ssh-keygen -F NAME`** hashes the name with each line's salt and prints the lines that match, with their numbers.

There are three lines for one host: after the first login, the server sent its other host keys, RSA and ECDSA, signed with the one already trusted, and `ssh` added them. That is **`UpdateHostKeys`**, on by default when you use the default `known_hosts`; it lets a server add a new key before an old one is retired, and clients learn it without a question.

## ssh-keyscan

**`ssh-keyscan`** connects, takes a server's host keys and prints them in `known_hosts` form, without logging in. `-t` picks the types, and `ssh-keygen -lf -` reads keys from its input and prints their fingerprints:

```console runnable node=1
$ ssh-keyscan lab2 2>&1 | cut -c1-70
# lab2:22 SSH-2.0-OpenSSH_10.2p1 Ubuntu-2ubuntu3.7
lab2 ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQDQnAwMhz7mLBHKTySWEG5kcbyTd
# lab2:22 SSH-2.0-OpenSSH_10.2p1 Ubuntu-2ubuntu3.7
lab2 ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyN
# lab2:22 SSH-2.0-OpenSSH_10.2p1 Ubuntu-2ubuntu3.7
lab2 ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFHuXqiPGJizvkmX41gZGg0LXcQZ0
# lab2:22 SSH-2.0-OpenSSH_10.2p1 Ubuntu-2ubuntu3.7
# lab2:22 SSH-2.0-OpenSSH_10.2p1 Ubuntu-2ubuntu3.7

$ ssh-keyscan -t ed25519 lab2 2>/dev/null | ssh-keygen -lf -
256 SHA256:VRgXlAwl3JZ0+vWQw/7Hx7Q6UrnAFLWxGy5JXyx6v1A lab2 (ED25519)
```

The `#` lines, on standard error, are the version each connection was answered with. `ssh-keyscan` is quick for collecting the keys of many machines, but it checks nothing: it prints whatever key answers, and adding its output to `known_hosts` trusts it as blindly as typing `yes`. Compare its fingerprints with ones from the servers themselves, or scan only from a network you trust, when the machines are new.

## StrictHostKeyChecking

What `ssh` does with a key it has not seen is **`StrictHostKeyChecking`**:

- **`ask`**, the default, shows the fingerprint and asks.
- **`accept-new`** adds a new host's key without asking, and still refuses a changed one; it is the usual choice for scripts.
- **`yes`** never adds a key: hosts must be in `known_hosts` already, put there by you or by your configuration.
- **`no`** adds new keys, and even connects to a host whose key changed, with password logins and forwarding turned off for that connection; it is never a fix for a warning.

**`ssh-keygen -R NAME`** removes a host's lines, keeping the old file as `known_hosts.old`. Remove `lab2`, and see `yes` and `accept-new`:

```console runnable node=1
$ ssh-keygen -R lab2
# Host lab2 found: line 1
# Host lab2 found: line 2
# Host lab2 found: line 3
/home/learner/.ssh/known_hosts updated.
Original contents retained as /home/learner/.ssh/known_hosts.old

$ ssh -o StrictHostKeyChecking=yes lab2 true; echo $?
No ED25519 host key is known for lab2 and you have requested strict checking.
Host key verification failed.
255

$ ssh -o StrictHostKeyChecking=accept-new lab2 true; echo $?
Warning: Permanently added 'lab2' (ED25519) to the list of known hosts.
0

$ wc -l ~/.ssh/known_hosts
1 /home/learner/.ssh/known_hosts
```

`accept-new` added one key, the ED25519 one this connection checked, and `yes` added none.

## A changed host key

Give `lab2` new keys again, as a reinstalled server, or a machine now answering in its place, would have:

```console runnable node=2
$ sudo rm /etc/ssh/ssh_host_*

$ sudo ssh-keygen -A
ssh-keygen: generating new host keys: RSA ECDSA ED25519

$ sudo systemctl restart ssh

$ ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub
256 SHA256:4tHJwvKpMlxM1XOVsLzJrQF/Y+zLisEdU/X4z6FYRvA root@lab2 (ED25519)
```

```console runnable node=1
$ ssh lab2 true; echo $?
@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
@    WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!     @
@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
IT IS POSSIBLE THAT SOMEONE IS DOING SOMETHING NASTY!
Someone could be eavesdropping on you right now (man-in-the-middle attack)!
It is also possible that a host key has just been changed.
The fingerprint for the ED25519 key sent by the remote host is
SHA256:4tHJwvKpMlxM1XOVsLzJrQF/Y+zLisEdU/X4z6FYRvA.
Please contact your system administrator.
Add correct host key in /home/learner/.ssh/known_hosts to get rid of this message.
Offending ED25519 key in /home/learner/.ssh/known_hosts:1
  remove with:
  ssh-keygen -f '/home/learner/.ssh/known_hosts' -R 'lab2'
Host key for lab2 has changed and you have requested strict checking.
Host key verification failed.
255
```

`ssh` stops before sending anything that matters, a password or a signature, and every value of `StrictHostKeyChecking` but `no` does the same. The message gives the fingerprint of the key the server sent, and the line in `known_hosts` that disagrees with it: `Offending ED25519 key in ...known_hosts:1`. It even prints the command that removes the old key, which is the last step, not the first: find out why the key changed. A server you rebuilt, or one your administrator says was reinstalled, has a new key whose fingerprint you can get as before; otherwise, treat it as someone between you and the server, and do not log in. Here, compare what the network offers now with what `lab2` printed, and only then replace the old lines:

```console runnable node=1
$ ssh-keyscan -t ed25519 lab2 2>/dev/null | ssh-keygen -lf -
256 SHA256:4tHJwvKpMlxM1XOVsLzJrQF/Y+zLisEdU/X4z6FYRvA lab2 (ED25519)

$ ssh-keygen -R lab2
# Host lab2 found: line 1
/home/learner/.ssh/known_hosts updated.
Original contents retained as /home/learner/.ssh/known_hosts.old

$ ssh -o StrictHostKeyChecking=accept-new lab2 hostname
Warning: Permanently added 'lab2' (ED25519) to the list of known hosts.
lab2
```

## The system's known hosts

Besides `~/.ssh/known_hosts`, `ssh` reads lists of the system's own, for every user:

```console runnable node=1
$ ssh -G lab2 | grep -E '^(globalknownhostsfile|userknownhostsfile|stricthostkeychecking|updatehostkeys|hashknownhosts) '
hashknownhosts yes
stricthostkeychecking ask
updatehostkeys true
globalknownhostsfile /etc/ssh/ssh_known_hosts /etc/ssh/ssh_known_hosts2
userknownhostsfile /home/learner/.ssh/known_hosts /home/learner/.ssh/known_hosts2
```

**`/etc/ssh/ssh_known_hosts`** is where an administrator puts the keys of the organisation's servers, usually from a configuration management tool, so no user is ever asked; `ssh_known_hosts2` is an older second name. Its lines are the same as `known_hosts`', and a line can name a host by several names and addresses, separated by commas. Put `lab2`'s key in it, with `lab2`'s own key from the file on `lab2`, which you checked, rather than a scan:

```console runnable node=2
$ cut -d' ' -f1,2 /etc/ssh/ssh_host_ed25519_key.pub
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAID6lKrrNP3unNYJbPTugiSFgCaoMAaPBXJ6+/TblT2bU
```

```console runnable node=1
$ ssh lab2 cat /etc/ssh/ssh_host_ed25519_key.pub | cut -d' ' -f1,2 | sed 's/^/lab2,10.200.2.2 /' | sudo tee /etc/ssh/ssh_known_hosts
lab2,10.200.2.2 ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAID6lKrrNP3unNYJbPTugiSFgCaoMAaPBXJ6+/TblT2bU

$ ssh -o UserKnownHostsFile=/dev/null lab2 hostname
lab2

$ ssh -o UserKnownHostsFile=/dev/null 10.200.2.2 hostname
lab2
```

With an empty personal file, `ssh` trusted `lab2` by both names, and asked nothing. That `ssh lab2` was one you already trusted, which is what makes its copy of the key safe to use.

## Fingerprints in DNS

A zone can publish the fingerprints of a host's keys in **SSHFP** records, which `ssh-keygen -r` prints for a name:

```console runnable node=2
$ ssh-keygen -r lab2 -f /etc/ssh/ssh_host_ed25519_key.pub
lab2 IN SSHFP 4 1 85fcc42830f2b3626a1f97e4f73aa66d5a052d53
lab2 IN SSHFP 4 2 e2d1c9c2f2a9325c4cd57395b0bcc9ad017f63eccb8ac11d53f5f8cfa15846f0
```

`4` is the key type, Ed25519, and `1` and `2` are SHA-1 and SHA-256 hashes of the key. With `VerifyHostKeyDNS yes`, `ssh` looks them up, and trusts a match without asking only if the answer was signed with DNSSEC; unsigned, it shows that a match was found, and asks as usual.

```console runnable node=1
$ exit
logout
```

```console runnable node=2
$ exit
logout
```

```mistakes
- **Typing `yes` without comparing the fingerprint.** It is the one check a person makes; get the fingerprint from the server's console, its administrator, a boot log or DNSSEC, and compare it.
- **Running `ssh-keygen -R` as soon as the warning appears.** The warning may be an attack; find out why the key changed, and check the new fingerprint, before removing the old one.
- **`StrictHostKeyChecking no` to silence a warning.** It connects to anyone who answers; `accept-new` gives a script new hosts and still refuses changed ones.
- **Trusting `ssh-keyscan` output as checked.** It prints whatever key answered; it is no safer than typing `yes`.
- **Cloned machines with the image's host keys.** Every copy can pretend to be the others; remove them and run `ssh-keygen -A` on each copy, then restart `sshd`.
- **Looking for a host with `grep` in a hashed `known_hosts`.** The names are hashed; `ssh-keygen -F NAME` finds the lines.
- **New host keys without restarting `sshd`.** It reads its keys when it starts, and keeps serving the old ones until then.
- **Expecting `ssh_host_dsa_key`.** DSA is gone from OpenSSH 10; a server has RSA, ECDSA and Ed25519 keys.
```

```quiz
id: hk-private-mode
question: "Which mode and owner should `/etc/ssh/ssh_host_ed25519_key` have?"
options:
  - text: "600, root: only root may read the private key"
    correct: true
  - "644, root, since every client is sent the key"
  - "600, sshd"
  - "755, root"
explain: "The `.pub` file is the half clients get; whoever reads the private half can pretend to be the machine."
```

```quiz
id: hk-clone
question: "Ten virtual machines are copied from one image. What must be done on each copy before clients learn its host key?"
options:
  - text: "Remove the image's host keys, make new ones with `ssh-keygen -A`, and restart `sshd`"
    correct: true
  - "Nothing: host keys are made again at every boot"
  - "Remove `~/.ssh/known_hosts` for every user"
  - "Run `ssh-keyscan` on each copy"
explain: "Copies of an image share its host keys, so any one could pretend to be another; image tools such as `cloud-init` usually do this at first boot."
```

```quiz
id: hk-hashed
question: "A `known_hosts` line starts with `|1|`. What does that mean?"
options:
  - text: "The host name is hashed with a salt, so it cannot be read back from the file"
    correct: true
  - "The key is encrypted"
  - "It is the first key of the host"
  - "The key is a certificate"
explain: "`HashKnownHosts yes` writes names hashed; `ssh-keygen -F NAME` finds a host's lines."
```

```quiz
id: hk-accept-new
question: "A script logs in to new servers. Which `StrictHostKeyChecking` value takes a new server's key, and still refuses one whose key changed?"
options:
  - text: "`accept-new`"
    correct: true
  - "`no`"
  - "`yes`"
  - "`ask`"
explain: "`no` would also connect to a changed host; `yes` never adds a key, and `ask` needs a person."
```

```quiz
id: hk-keyscan
question: "What does adding `ssh-keyscan newhost >> ~/.ssh/known_hosts` prove about newhost's key?"
options:
  - text: "Nothing: it records whatever answered, which is as blind as typing `yes`"
    correct: true
  - "That the key is signed by a certificate authority"
  - "That the key matches DNS"
  - "That the key was made on newhost"
explain: "`ssh-keyscan` is useful for collecting keys, but they still have to be compared with fingerprints from a trusted source."
```

```quiz
id: hk-changed
question: "`ssh` warns that a server's host key has changed. What is the right first step?"
options:
  - text: "Find out why, and get the new fingerprint from a trusted source, before removing the old key"
    correct: true
  - "Run the `ssh-keygen -R` command the message prints"
  - "Connect with `-o StrictHostKeyChecking=no`"
  - "Delete `~/.ssh/known_hosts`"
explain: "A changed key is what someone between you and the server would show; the old line goes only once the new key is known to be right."
```

```quiz
id: hk-global-file
question: "Which file gives every user on a machine the host keys of the organisation's servers?"
options:
  - text: "`/etc/ssh/ssh_known_hosts`"
    correct: true
  - "`/etc/ssh/known_hosts`"
  - "`/etc/ssh/authorized_keys`"
  - "`/root/.ssh/known_hosts`"
explain: "It is `GlobalKnownHostsFile`'s default, read with each user's `~/.ssh/known_hosts`."
```

```quiz
id: hk-update
question: "After a first login, `known_hosts` holds three lines for the server, though only an ED25519 key was shown. Why?"
options:
  - text: "With `UpdateHostKeys`, the server sent its other host keys after the login, and `ssh` added them"
    correct: true
  - "`ssh-copy-id` adds every key type"
  - "Each line is one login"
  - "`HashKnownHosts` writes each key three times"
explain: "The extra keys come signed through a connection already trusted, which lets a server add a key before retiring an old one."
```

```task
id: hk-stale
title: A stale host key
goal: |
  On `lab1`, `~/.ssh/known_hosts` holds an old key for `lab1`, and `ssh lab1` refuses with a changed host key warning. You are on `lab1` itself, so its real key is in `/etc/ssh`. Remove the old key, and record `lab1`'s real ED25519 host key for the name `lab1`, so that `ssh -o StrictHostKeyChecking=yes lab1` logs in. Your key is already in `authorized_keys`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/ssh-lab; su - learner -c "ssh-keygen -q -t ed25519 -N \"\" -f ~/.ssh/id_ed25519; cp ~/.ssh/id_ed25519.pub ~/.ssh/authorized_keys; chmod 600 ~/.ssh/authorized_keys; ssh-keygen -q -t ed25519 -N \"\" -f ~/.ssh/old_host; echo \"lab1 \$(cut -d\" \" -f1,2 ~/.ssh/old_host.pub)\" > ~/.ssh/known_hosts; rm ~/.ssh/old_host"' >/dev/null 2>&1
hints:
  - '`ssh-keygen -R lab1` removes the lines for `lab1`.'
  - 'The real key is the first two fields of `/etc/ssh/ssh_host_ed25519_key.pub`; a `known_hosts` line is a name, then those two fields.'
  - '`ssh -o StrictHostKeyChecking=yes lab1 hostname` should print `lab1`.'
checks:
  - name: ssh lab1 logs in with strict checking
    run: |
      lab run 'su learner -c "cd && ssh -o BatchMode=yes -o StrictHostKeyChecking=yes lab1 hostname" 2>/dev/null'
    expect: "lab1"
  - name: known_hosts has lab1's real ED25519 key
    run: |
      lab run 'k=$(cut -d" " -f2 /etc/ssh/ssh_host_ed25519_key.pub); ssh-keygen -F lab1 -f /home/learner/.ssh/known_hosts 2>/dev/null | grep -v "^#" | grep -q -F "$k" && echo real'
    expect: "real"
  - name: the old key is gone
    run: |
      lab run 'ssh-keygen -F lab1 -f /home/learner/.ssh/known_hosts 2>/dev/null | grep -v "^#" | grep ssh-ed25519 | grep -v -c -F "$(cut -d" " -f2 /etc/ssh/ssh_host_ed25519_key.pub)"'
    expect: "0"
solution: |
  lab
  ssh-keygen -R lab1
  echo "lab1 $(cut -d' ' -f1,2 /etc/ssh/ssh_host_ed25519_key.pub)" >> ~/.ssh/known_hosts
```

```task
id: hk-global
title: Host keys for everyone
goal: |
  On `lab1`, `kim` has a key installed for their own account on `lab1`, and no `known_hosts`. Put `lab1`'s ED25519 host key in the system-wide known hosts file, for the name `lab1` and the address `10.200.1.2`, readable by all, so that `kim` logs in to either with `StrictHostKeyChecking=yes` and nothing in their own `~/.ssh`.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/ssh-lab; rm -f /etc/ssh/ssh_known_hosts; su - kim -c "ssh-keygen -q -t ed25519 -N \"\" -f ~/.ssh/id_ed25519; cp ~/.ssh/id_ed25519.pub ~/.ssh/authorized_keys; chmod 600 ~/.ssh/authorized_keys"' >/dev/null 2>&1
hints:
  - 'The file is `/etc/ssh/ssh_known_hosts`, and it belongs to root.'
  - 'One line can name several hosts: `lab1,10.200.1.2 ssh-ed25519 AAAA…`.'
  - '`sudo tee` writes a file as root from your shell''s output.'
checks:
  - name: kim reaches lab1 by name
    run: |
      lab run 'su kim -c "cd && ssh -o BatchMode=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile=/dev/null lab1 id -un" 2>/dev/null'
    expect: "kim"
  - name: kim reaches 10.200.1.2
    run: |
      lab run 'su kim -c "cd && ssh -o BatchMode=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile=/dev/null 10.200.1.2 id -un" 2>/dev/null'
    expect: "kim"
  - name: the file is root's and readable by all
    run: |
      lab run 'stat -c "%U %a" /etc/ssh/ssh_known_hosts | sed "s/ 6[0-7]4$/ readable/"'
    expect: "root readable"
solution: |
  lab
  echo "lab1,10.200.1.2 $(cut -d' ' -f1,2 /etc/ssh/ssh_host_ed25519_key.pub)" | sudo tee /etc/ssh/ssh_known_hosts
```

```task
id: hk-newkeys
title: Keys of its own
goal: |
  `lab1` was copied from an image, and has the image's host keys. Give it new host keys of every default type, with the old ones gone, and make `sshd` serve the new ones.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/ssh-lab; ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub | cut -d" " -f2 > /root/image-hostkey.fp' >/dev/null 2>&1
hints:
  - 'Remove `/etc/ssh/ssh_host_*` first: `ssh-keygen -A` only makes the types that are missing.'
  - '`sudo ssh-keygen -A` makes them.'
  - '`sshd` reads its keys when it starts; `ssh-keyscan -t ed25519 localhost` shows the key it serves.'
checks:
  - name: the ED25519 key is new
    run: |
      lab run 'f=$(ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub 2>/dev/null | cut -d" " -f2); [ -n "$f" ] && [ "$f" != "$(cat /root/image-hostkey.fp)" ] && echo new'
    expect: "new"
  - name: three host key pairs
    run: |
      lab run 'for t in rsa ecdsa ed25519; do [ -s /etc/ssh/ssh_host_${t}_key ] && [ -s /etc/ssh/ssh_host_${t}_key.pub ] && echo $t; done | wc -l'
    expect: "3"
  - name: sshd serves the new key
    run: |
      lab run 'f=$(ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub | cut -d" " -f2); for i in $(seq 50); do s=$(ssh-keyscan -t ed25519 localhost 2>/dev/null | ssh-keygen -lf - 2>/dev/null | cut -d" " -f2); [ -n "$s" ] && break; sleep 0.1; done; [ "$s" = "$f" ] && echo serving || echo "serving $s, file $f"'
    expect: "serving"
solution: |
  lab
  sudo rm /etc/ssh/ssh_host_*
  sudo ssh-keygen -A
  sudo systemctl restart ssh
```
