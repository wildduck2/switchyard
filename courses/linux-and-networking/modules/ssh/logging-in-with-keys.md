---
id: logging-in-with-keys
title: "Logging in with keys"
summary: "SSH from `lab1` to `lab2`: the first login with a password and the host key it records, a key pair made with `ssh-keygen` and installed with `ssh-copy-id`, the files in `~/.ssh` on both sides and the modes they need, a public-key login followed in `ssh -v` and in the server's journal, commands run remotely and quoted for the side that expands them, key types and why DSA is gone, `restrict`, `command=` and `from=` in `authorized_keys`, and a passphrase on the private key."
minutes: 60
objectives:
  - Log in to another machine with `ssh`, and run one command there, quoted for the side that should expand it
  - Make a key pair with `ssh-keygen`, and say what each of its two files is for and who may read it
  - Install a public key with `ssh-copy-id`, and read the server's `~/.ssh/authorized_keys`
  - Follow a public-key login in `ssh -v`, and in the server's journal
  - Choose a key type, and say why `id_dsa` keys no longer load
  - Fix the modes that make the client ignore a key and the server refuse one
  - Limit what a key may do with `restrict`, `command=` and `from=`
sources:
  - title: "LPI 110.3: Securing data with encryption"
    url: https://wiki.lpi.org/wiki/LPIC-1_Objectives_V5.0#110.3_Securing_data_with_encryption
  - title: "LPI 212.3: Secure shell (SSH)"
    url: https://wiki.lpi.org/wiki/LPIC-2_Objectives_V4.5#212.3_Secure_shell_.28SSH.29_.28weight:_4.29
  - title: "ssh(1)"
    url: https://manpages.ubuntu.com/manpages/resolute/man1/ssh.1.html
  - title: "ssh-keygen(1)"
    url: https://manpages.ubuntu.com/manpages/resolute/man1/ssh-keygen.1.html
  - title: "ssh-copy-id(1)"
    url: https://manpages.ubuntu.com/manpages/resolute/man1/ssh-copy-id.1.html
  - title: "sshd(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/sshd.8.html
  - title: "RFC 4252: The Secure Shell (SSH) Authentication Protocol"
    url: https://www.rfc-editor.org/rfc/rfc4252
  - title: "RFC 4253: The Secure Shell (SSH) Transport Layer Protocol"
    url: https://www.rfc-editor.org/rfc/rfc4253
resources:
  - title: "OpenSSH release notes"
    url: https://www.openssh.com/releasenotes.html
    kind: reference
    note: "When each default changed: Ed25519 keys by default in 9.5, `ssh-rsa` signatures off in 8.8, DSA gone in 10.0."
  - title: "RFC 4251: The Secure Shell (SSH) Protocol Architecture"
    url: https://www.rfc-editor.org/rfc/rfc4251
    kind: spec
    note: "The three layers, transport, authentication and connection, that a login goes through."
  - title: "Ubuntu Server: OpenSSH server"
    url: https://documentation.ubuntu.com/server/how-to/security/openssh-server/
    kind: guide
    note: "Ubuntu's own walk through installing the server and logging in with keys."
  - title: "ArchWiki: SSH keys"
    url: https://wiki.archlinux.org/title/SSH_keys
    kind: guide
    note: "Key types compared, passphrases, and the agents of the next lesson."
---

## A shell on another machine

**SSH**, the secure shell, logs you in to another machine over the network, runs commands there, and carries files and other connections, with everything encrypted on the way. Two programs from OpenSSH do it: **`ssh`**, the client, from the package `openssh-client`, and **`sshd`**, the server, from `openssh-server`, which listens on TCP port 22. This module's two machines have both: `lab1`, on node 1, and `lab2`, on node 2, at `10.200.1.2` and `10.200.2.2`.

`ssh-lab` gets the machines ready for each lesson. It starts `sshd`, gives `learner` the password `Lab-ssh-26`, since the image locks it and a locked account has no password anyone could log in with, and makes two more accounts, `kim` and `alex`, with the passwords `Kim-ssh-26` and `Alex-ssh-26`. Run it on both:

```console runnable node=1
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/ssh-lab
```

```console runnable node=2
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/ssh-lab

$ sudo ss -Htlnp 'sport = :22'
LISTEN            0                 128                          0.0.0.0:22                       0.0.0.0:*            users:(("sshd",pid=116,fd=6))
LISTEN            0                 128                             [::]:22                          [::]:*            users:(("sshd",pid=116,fd=7))
```

`sshd` listens on every address the machine has, IPv4's `0.0.0.0` and IPv6's `[::]`, on port 22. `ssh-lab` also wrote one file into the server's configuration, `/etc/ssh/sshd_config.d/05-lab.conf`, which *The SSH server* explains: it stops `sshd` from turning `lab1` away after the failures this module makes on purpose.

## The first login

`ssh HOST COMMAND` logs in to HOST as the user you are, runs COMMAND there, prints what it prints, and logs out. On `lab1`:

```console runnable node=1
$ ssh lab2 hostname
The authenticity of host 'lab2 (10.200.2.2)' can't be established.
ED25519 key fingerprint is: SHA256:AvXrAxIqy2J7Dlai5MjPwcnEXWOg0ZzjwfIN16q8Ti4
This key is not known by any other names.
Are you sure you want to continue connecting (yes/no/[fingerprint])? yes
Warning: Permanently added 'lab2' (ED25519) to the list of known hosts.
learner@lab2's password:
lab2
```

Three things happened before `lab2` printed its name:

- `ssh` looked `lab2` up, as every program does, and connected to `10.200.2.2`, port 22.
- The server proved who it is with its **host key**, and `ssh` had never seen that key before. It showed the key's **fingerprint**, a short hash of it, and asked whether to trust it; `yes` was typed, and `ssh` wrote the key into `~/.ssh/known_hosts`, so that it can tell next time whether `lab2` is still the machine it was. *Host keys* is about checking that fingerprint properly, which typing `yes` did not.
- `lab2` asked for `learner`'s password there, which was typed and is not shown.

The first connection made `~/.ssh`, the folder for everything SSH keeps for you, mode 700 so that only you can enter it, and in it `known_hosts`:

```console runnable node=1
$ ls -la ~/.ssh
total 8
drwx------ 2 learner learner  80 Nov  1 06:24 .
drwxr-x--- 1 learner learner  60 Nov  1 06:24 ..
-rw------- 1 learner learner 978 Nov  1 06:24 known_hosts
-rw-r--r-- 1 learner learner 142 Nov  1 06:24 known_hosts.old
```

`known_hosts` holds three keys, not the one `ssh` showed: once the login was done, `lab2` sent its other host keys too, RSA and ECDSA, and `ssh` added them, keeping the file as it was in `known_hosts.old`. That is `UpdateHostKeys`, which *Host keys* comes back to.

## A key pair

A password crosses the network, encrypted, to the server, which compares it; whoever learns it logs in from anywhere, and every server you use it on can see it. **Public-key authentication** sends no secret. You make a **key pair**: a **private key**, which stays on your machine, and a **public key**, which goes to every server you want to log in to. To log in, the client signs some data unique to this connection with the private key, and the server checks the signature with the public key it has on file. Only the private key can make that signature, and the public key cannot be turned back into it, so it does no harm wherever it is copied.

**`ssh-keygen`** makes the pair. With no options it asks where to put it and for a passphrase; Enter takes the default file, and Enter twice leaves the passphrase empty, which the last section of this lesson changes:

```console runnable node=1
$ ssh-keygen
Generating public/private ed25519 key pair.
Enter file in which to save the key (/home/learner/.ssh/id_ed25519):
Enter passphrase for "/home/learner/.ssh/id_ed25519" (empty for no passphrase):
Enter same passphrase again:
Your identification has been saved in /home/learner/.ssh/id_ed25519
Your public key has been saved in /home/learner/.ssh/id_ed25519.pub
The key fingerprint is:
SHA256:8+TmAitd/l9p+8Zl9O/FHqpOHnuEqUneyqu0fkJQE5Q learner@lab1
The key's randomart image is:
+--[ED25519 256]--+
|      .oo        |
|       E         |
|      . .        |
|     .          .|
|      . S . o  ..|
|      ...* o . o+|
|     ..*o Bo. ++=|
|    . +.=Bo.o+.o*|
|     ..++***+..++|
+----[SHA256]-----+
```

It made an **Ed25519** key, the default type since OpenSSH 9.5, in two files, and printed the public key's fingerprint, with the key's **comment**, `learner@lab1`, the user and host that made it, which is only a label. The **randomart** is the same fingerprint drawn as a picture, for people who compare keys by eye. The two files:

```console runnable node=1
$ ls -l ~/.ssh
total 16
-rw------- 1 learner learner 399 Nov  1 06:24 id_ed25519
-rw-r--r-- 1 learner learner  94 Nov  1 06:24 id_ed25519.pub
-rw------- 1 learner learner 978 Nov  1 06:24 known_hosts
-rw-r--r-- 1 learner learner 142 Nov  1 06:24 known_hosts.old
```

- **`~/.ssh/id_ed25519`**, the private key, is mode 600, readable by you alone. Anyone who has it can log in as you wherever the public key is installed.
- **`~/.ssh/id_ed25519.pub`**, the public key, is mode 644: anyone may read it.

The public key is one line:

```console runnable node=1
$ cat ~/.ssh/id_ed25519.pub
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAING6S0RvI/xBirkYHSRatFBSn3tMU7KrZ0V37uKbKie6 learner@lab1
```

Its three fields are the key's type, `ssh-ed25519`; the key itself, in base64; and the comment. The private key is a text file in OpenSSH's own format, between two marker lines; it holds the public key as well, so `ssh-keygen -y` can write the public key again from it, should the `.pub` file be lost:

```console runnable node=1
$ head -1 ~/.ssh/id_ed25519; tail -1 ~/.ssh/id_ed25519
-----BEGIN OPENSSH PRIVATE KEY-----
-----END OPENSSH PRIVATE KEY-----

$ ssh-keygen -y -f ~/.ssh/id_ed25519
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAING6S0RvI/xBirkYHSRatFBSn3tMU7KrZ0V37uKbKie6 learner@lab1

$ ssh-keygen -l -f ~/.ssh/id_ed25519.pub
256 SHA256:8+TmAitd/l9p+8Zl9O/FHqpOHnuEqUneyqu0fkJQE5Q learner@lab1 (ED25519)
```

`ssh-keygen -l` prints a key's fingerprint: its size in bits, 256 for Ed25519, the SHA-256 hash, the comment and the type. It is how you compare a key you have with one somebody shows you, without reading 70 characters of base64.

## Installing the public key

The server keeps the public keys allowed to log in to an account in that account's **`~/.ssh/authorized_keys`**, one per line. **`ssh-copy-id`** puts yours there: it logs in once with the password, makes `~/.ssh` and the file if they are missing, with the right modes, and adds every key it finds that the file does not already have:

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

It first tried to log in with the new key, which `lab2` did not take yet, to leave out keys that are installed already; then it logged in with the password, typed again and not shown, and added one key. Now the key logs in, and nothing asks for a password:

```console runnable node=1
$ ssh lab2 hostname
lab2
```

On `lab2`, the file is `learner`'s, mode 600, in a folder of mode 700, and holds the very line that `id_ed25519.pub` holds on `lab1`:

```console runnable node=2
$ ls -la ~/.ssh
total 4
drwx------ 2 learner learner 60 Nov  1 06:24 .
drwxr-x--- 1 learner learner 80 Nov  1 06:24 ..
-rw------- 1 learner learner 94 Nov  1 06:24 authorized_keys

$ cat ~/.ssh/authorized_keys
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAING6S0RvI/xBirkYHSRatFBSn3tMU7KrZ0V37uKbKie6 learner@lab1
```

Running `ssh-copy-id` again adds nothing, since every key it would add is there:

```console runnable node=1
$ ssh-copy-id lab2
/usr/bin/ssh-copy-id: INFO: Source of key(s) to be installed: "/home/learner/.ssh/id_ed25519.pub"
/usr/bin/ssh-copy-id: INFO: attempting to log in with the new key(s), to filter out any that are already installed

/usr/bin/ssh-copy-id: WARNING: All keys were skipped because they already exist on the remote system.
		(if you think this is a mistake, you may want to use -f option)
```

Where `ssh-copy-id` is missing, the same is a pipe: `cat ~/.ssh/id_ed25519.pub | ssh HOST 'mkdir -p -m 700 ~/.ssh && cat >> ~/.ssh/authorized_keys'`, run once, since it adds the line again every time.

## What happens at a login

`ssh -v` prints what the client does, as lines starting with `debug1:` on standard error. It prints a lot; these lines are a login's steps:

```console runnable node=1
$ ssh -v lab2 true 2>&1 | grep -E 'Connecting to|remote software|kex: algorithm|kex: host key|kex: server->client|Server host key|is known and matches|Authentications that can continue|Offering public key|Server accepts key|Authenticated to'
debug1: Connecting to lab2 [10.200.2.2] port 22.
debug1: Remote protocol version 2.0, remote software version OpenSSH_10.2p1 Ubuntu-2ubuntu3.7
debug1: kex: algorithm: mlkem768x25519-sha256
debug1: kex: host key algorithm: ssh-ed25519
debug1: kex: server->client cipher: chacha20-poly1305@openssh.com MAC: <implicit> compression: none
debug1: Server host key: ssh-ed25519 SHA256:AvXrAxIqy2J7Dlai5MjPwcnEXWOg0ZzjwfIN16q8Ti4
debug1: Host 'lab2' is known and matches the ED25519 host key.
debug1: Authentications that can continue: publickey,password
debug1: Offering public key: /home/learner/.ssh/id_ed25519 ED25519 SHA256:8+TmAitd/l9p+8Zl9O/FHqpOHnuEqUneyqu0fkJQE5Q
debug1: Server accepts key: /home/learner/.ssh/id_ed25519 ED25519 SHA256:8+TmAitd/l9p+8Zl9O/FHqpOHnuEqUneyqu0fkJQE5Q
Authenticated to lab2 ([10.200.2.2]:22) using "publickey".
```

```figure ssh-connection
```

1. **The connection.** TCP to port 22, and each side sends a line with its version, `SSH-2.0-OpenSSH_10.2p1 Ubuntu-2ubuntu3.7`: SSH protocol version 2, the only one OpenSSH still speaks.
2. **The key exchange.** The two sides agree on algorithms, from lists each sends, and compute a shared secret that never crosses the network: here `mlkem768x25519-sha256`, which mixes X25519, the elliptic-curve exchange, with ML-KEM, which holds out against a quantum computer recording traffic now to break it later. Every key that encrypts the session comes from that secret, and `chacha20-poly1305` is the cipher that uses them.
3. **The server's proof.** The server signs the exchange with its host key, `ssh-ed25519` here, and the client checks the signature, and then the key against `known_hosts`. Everything from here on is encrypted, and only that server could have made the signature.
4. **The user's proof.** The server lists the methods it will take, `publickey,password`. The client offers its public key; the server finds it in `authorized_keys` and says so; the client signs the session's identifier with the private key; the server checks it, and the user is in.

The server writes every login to the journal, under its unit, `ssh.service`. On `lab2`:

```console runnable node=2
$ sudo journalctl -u ssh -o cat --no-pager | grep '^Accepted'
Accepted password for learner from 10.200.1.2 port 41460 ssh2
Accepted password for learner from 10.200.1.2 port 41488 ssh2
Accepted publickey for learner from 10.200.1.2 port 41502 ssh2: ED25519 SHA256:8+TmAitd/l9p+8Zl9O/FHqpOHnuEqUneyqu0fkJQE5Q
Accepted publickey for learner from 10.200.1.2 port 41524 ssh2: ED25519 SHA256:8+TmAitd/l9p+8Zl9O/FHqpOHnuEqUneyqu0fkJQE5Q
Accepted publickey for learner from 10.200.1.2 port 41538 ssh2: ED25519 SHA256:8+TmAitd/l9p+8Zl9O/FHqpOHnuEqUneyqu0fkJQE5Q
```

`Accepted password` twice, for the first login and for `ssh-copy-id`'s, and `Accepted publickey` for every login since, the second `ssh-copy-id`'s among them, with the fingerprint of the key that logged in: the one `ssh-keygen -l` printed on `lab1`. The port is the client's, a new one each time. A login that ends before it is accepted, such as `ssh-copy-id`'s try with a key `lab2` did not have yet, leaves `Connection closed by authenticating user learner … [preauth]` instead.

## Commands on the other side

What follows the host is one command line, which `ssh` joins with spaces and sends to the server, where the user's shell runs it. Your own shell reads the line first: unquoted, `$HOSTNAME` is expanded on `lab1`, before `ssh` runs; in single quotes it reaches `lab2` as written, and `lab2`'s shell expands it:

```console runnable node=1
$ ssh lab2 echo $HOSTNAME
lab1

$ ssh lab2 'echo $HOSTNAME'
lab2

$ ssh lab2 'echo $SSH_CONNECTION'
10.200.1.2 41556 10.200.2.2 22
```

The server gives the session **`SSH_CONNECTION`**: the client's address and port, then the server's address and port. The remote command's exit status comes back as `ssh`'s own, and `ssh` uses 255 for its own failures, so a script can tell the two apart:

```console runnable node=1
$ ssh lab2 'exit 3'; echo $?
3

$ ssh nosuch true; echo $?
ssh: Could not resolve hostname nosuch: Temporary failure in name resolution
255
```

Standard input goes to the remote command, and its output comes back, so a pipe can cross from one machine to the other:

```console runnable node=1
$ echo 'written on lab1' | ssh lab2 'cat > hello.txt'

$ ssh lab2 cat hello.txt
written on lab1
```

With a command, the server gives the session no terminal, which suits pipes; a program that needs one, an editor or `top`, needs **`-t`**:

```console runnable node=1
$ ssh lab2 tty
not a tty

$ ssh -t lab2 tty
/dev/pts/2
Connection to lab2 closed.
```

With a terminal, `ssh` says `Connection to lab2 closed.` at the end. `ssh lab2` with no command at all gives you a terminal and a login shell on `lab2`, which `exit` or Ctrl-D ends. A session that hangs, when the network has gone, ends with **`~.`**, typed at the start of a line: `~` is `ssh`'s escape character, and `~?` lists the rest.

## Other accounts

`ssh USER@HOST`, or `ssh -l USER HOST`, logs in as another user. Keys belong to accounts: `learner`'s key is in `learner`'s `authorized_keys` on `lab2`, and in no one else's, so for `kim` the server asks for `kim`'s password, typed here:

```console runnable node=1
$ ssh kim@lab2 id
kim@lab2's password:
uid=1001(kim) gid=1001(kim) groups=1001(kim)
```

## Key types

`-t` chooses a key type, `-f` the file, `-N` the passphrase, and `-q` leaves out the messages:

```console runnable node=1
$ ssh-keygen -q -t rsa -b 4096 -N '' -f ~/.ssh/id_rsa

$ ssh-keygen -q -t ecdsa -N '' -f ~/.ssh/id_ecdsa

$ ssh-keygen -t dsa -f ~/.ssh/id_dsa
unknown key type dsa

$ ls ~/.ssh
id_ecdsa  id_ecdsa.pub  id_ed25519  id_ed25519.pub  id_rsa  id_rsa.pub  known_hosts  known_hosts.old

$ wc -c ~/.ssh/*.pub
 174 /home/learner/.ssh/id_ecdsa.pub
  94 /home/learner/.ssh/id_ed25519.pub
 738 /home/learner/.ssh/id_rsa.pub
1006 total
```

- **Ed25519**, `id_ed25519`, is the default and the one to make: small, fast, and with no choices to get wrong.
- **RSA**, `id_rsa`, is the oldest that still works, and what an old server may require. Its size is chosen with `-b`; the default is 3072 bits, and 4096 is common. Its public key is nearly eight times the size of Ed25519's.
- **ECDSA**, `id_ecdsa`, uses NIST's curves, 256 bits by default.
- **DSA**, `id_dsa` and `id_dsa.pub`, is gone: OpenSSH 10.0 removed it, so `ssh-keygen` no longer knows the type, and an `id_dsa` copied from an old machine no longer loads.
- The types ending in **`-sk`**, `ecdsa-sk` and `ed25519-sk`, keep the private key on a FIDO security key, which must be present, and often touched, for every login.

With no `-i` and no `IdentityFile` in its configuration, `ssh` tries every default file that exists, in this order, offering each to the server until one is taken:

```console runnable node=1
$ ssh -G lab2 | grep ^identityfile
identityfile ~/.ssh/id_rsa
identityfile ~/.ssh/id_ecdsa
identityfile ~/.ssh/id_ecdsa_sk
identityfile ~/.ssh/id_ed25519
identityfile ~/.ssh/id_ed25519_sk
```

`ssh -G` prints the options `ssh` would use for a host, after every file it reads; *Agents and client config* is about setting them. The keys only `lab1` has would be offered, and refused, before `id_ed25519` on every login, so they go:

```console runnable node=1
$ rm ~/.ssh/id_rsa ~/.ssh/id_rsa.pub ~/.ssh/id_ecdsa ~/.ssh/id_ecdsa.pub
```

## Modes that matter

Both sides refuse files others could have changed or read. A private key others may read is ignored by the client. **`-o BatchMode=yes`** makes `ssh` fail instead of asking for anything, which is what a script wants, and shows here that the key alone fails:

```console runnable node=1
$ chmod 644 ~/.ssh/id_ed25519

$ ssh -o BatchMode=yes lab2 hostname
@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
@         WARNING: UNPROTECTED PRIVATE KEY FILE!          @
@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
Permissions 0644 for '/home/learner/.ssh/id_ed25519' are too open.
It is required that your private key files are NOT accessible by others.
This private key will be ignored.
Load key "/home/learner/.ssh/id_ed25519": bad permissions
learner@lab2: Permission denied (publickey,password).

$ chmod 600 ~/.ssh/id_ed25519
```

The server checks `authorized_keys`, `~/.ssh` and the home folder: each must belong to the user or root, and none may be writable by others. This is `sshd`'s **`StrictModes`**, on by default: whoever could write the file could put their own key in it. Debian and Ubuntu also take a file writable by its group when that group is the user's own, which holds no one else. Make `lab2`'s file writable by everyone:

```console runnable node=2
$ chmod o+w ~/.ssh/authorized_keys
```

```console runnable node=1
$ ssh -o BatchMode=yes lab2 hostname
learner@lab2: Permission denied (publickey,password).
```

The client only sees `Permission denied`; the reason is on the server:

```console runnable node=2
$ sudo journalctl -u ssh -n 2 -o cat --no-pager
Authentication refused: bad ownership or modes for file /home/learner/.ssh/authorized_keys
Connection closed by authenticating user learner 10.200.1.2 port 56576 [preauth]

$ chmod o-w ~/.ssh/authorized_keys
```

## Limiting a key

A line in `authorized_keys` can start with **options**, separated by commas, that limit what a login with that key may do:

- **`command="…"`** runs that command instead of whatever the client asked for, which the server puts in `SSH_ORIGINAL_COMMAND`.
- **`restrict`** turns off everything a key could do besides run its command: a terminal, forwarding of ports, agents and X11, and `~/.ssh/rc`.
- **`from="…"`** takes the key only from these addresses or host names, with `*` and `?` as wildcards, or CIDR blocks such as `10.200.1.0/24`, and `!` before a pattern to refuse it.

On `lab2`, give the key a command and `restrict`:

```console runnable node=2
$ sed -i 's/^/restrict,command="echo asked for $SSH_ORIGINAL_COMMAND" /' ~/.ssh/authorized_keys

$ cat ~/.ssh/authorized_keys
restrict,command="echo asked for $SSH_ORIGINAL_COMMAND" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAING6S0RvI/xBirkYHSRatFBSn3tMU7KrZ0V37uKbKie6 learner@lab1
```

```console runnable node=1
$ ssh lab2 hostname
asked for hostname

$ ssh -t lab2 ls; echo $?
PTY allocation request failed on channel 0
255
```

Whatever `lab1` asks for, the key runs its own command; and a terminal, which `-t` asks for, is refused, so `ssh` stops there, with 255, and runs nothing. This is how a backup server lets a key run its one job and nothing else. Now take the key only from a network `lab1` is not on:

```console runnable node=2
$ sed -i 's/^restrict,command="[^"]*" /from="10.200.9.0\/24" /' ~/.ssh/authorized_keys

$ cat ~/.ssh/authorized_keys
from="10.200.9.0/24" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAING6S0RvI/xBirkYHSRatFBSn3tMU7KrZ0V37uKbKie6 learner@lab1
```

```console runnable node=1
$ ssh -o BatchMode=yes lab2 hostname
learner@lab2: Permission denied (publickey,password).
```

```console runnable node=2
$ sed -i 's/^from="[^"]*" //' ~/.ssh/authorized_keys
```

## A passphrase

Anyone who copies a private key with no passphrase can use it. A **passphrase** encrypts the key in its file, so a copy is of no use without it. `ssh-keygen -p` adds one to a key, or changes it, without changing the key, so nothing on the servers changes:

```console runnable node=1
$ ssh-keygen -p -f ~/.ssh/id_ed25519
Key has comment 'learner@lab1'
Enter new passphrase (empty for no passphrase):
Enter same passphrase again:
Your identification has been saved with the new passphrase.
```

The passphrase was typed twice, and is not shown. Now each login asks for it, on `lab1`; it never goes to the server:

```console runnable node=1
$ ssh lab2 id -un
Enter passphrase for key '/home/learner/.ssh/id_ed25519':
learner
```

Typing it for every login is what the agent of *Agents and client config* saves: it asks once, and keeps the key unlocked in memory.

```console runnable node=1
$ exit
logout
```

```console runnable node=2
$ exit
logout
```

```mistakes
- **Typing `yes` to a host key without checking it.** The first login trusts whatever key the machine at that address sends, a stranger's in the middle included; compare the fingerprint with one you got another way, as *Host keys* does.
- **Copying the private key to the server.** Only the `.pub` file goes there; the private key never leaves your machine, and each machine you work from gets its own pair.
- **A private key without a passphrase on a laptop.** Whoever copies the file, from a backup or a stolen disk, logs in as you everywhere; give it a passphrase with `ssh-keygen -p`, and an agent to type it once.
- **Unquoted variables in a remote command.** `ssh host echo $HOME` prints your own home, expanded before `ssh` runs; put the remote command in single quotes.
- **`authorized_keys` writable by others, or a home folder that is.** `StrictModes` refuses the key and the client only says `Permission denied`; read the server's journal, and make them 600, 700 and not writable by others.
- **Appending the key with `>` instead of `>>`.** `cat key.pub | ssh host 'cat > ~/.ssh/authorized_keys'` replaces every key that was there; use `ssh-copy-id`, or `>>`.
- **An `id_dsa` from an old machine.** OpenSSH 10 no longer loads DSA keys at all; make an Ed25519 pair and install it while another way in still works.
- **A wrong key offered first, many times.** Each key `ssh` offers and the server refuses counts against `MaxAuthTries`, 6 by default; with many keys, the server can close the connection before the right one, so name it with `-i` or `IdentityFile`.
```

```quiz
id: kl-private
question: "Which of the two files `ssh-keygen` makes goes into `~/.ssh/authorized_keys` on the server?"
options:
  - text: "The `.pub` file, the public key"
    correct: true
  - "The file without `.pub`, the private key"
  - "Both, one line each"
  - "Neither: the server keeps only the fingerprint"
explain: "The server checks a signature with the public key; the private key makes the signature and never leaves the client."
```

```quiz
id: kl-quote
question: "On `lab1`, what does `ssh lab2 echo $HOSTNAME` print?"
options:
  - text: "`lab1`, since the local shell expands `$HOSTNAME` before `ssh` runs"
    correct: true
  - "`lab2`"
  - "`$HOSTNAME`"
  - "Nothing: the variable is not sent"
explain: "Unquoted, the variable is expanded on `lab1`, and `lab2` only runs `echo lab1`; in single quotes, `lab2`'s shell would expand it."
```

```quiz
id: kl-255
question: "A script runs `ssh backup1 /usr/local/bin/backup` and gets exit status 255. What failed?"
options:
  - text: "Most likely `ssh` itself: the connection or the login, before or instead of the command"
    correct: true
  - "The backup command, which returned 255"
  - "Nothing: 255 means the command ran in the background"
  - "The server's shell, which could not find the command"
explain: "`ssh` passes the remote command's status through and uses 255 for its own errors; a command could also exit 255, which is why scripts avoid it."
```

```quiz
id: kl-batchmode
question: "What does `-o BatchMode=yes` change?"
options:
  - text: "`ssh` asks for nothing, no password, passphrase or host key, and fails where it would have asked"
    correct: true
  - "`ssh` runs several commands from a file"
  - "`ssh` sends the password from the environment"
  - "`ssh` turns on compression for scripts"
explain: "In a script nobody can answer a prompt, so a failure that says why is better than a hang."
```

```quiz
id: kl-strictmodes
question: "A key login stops working after someone runs `chmod 777 /home/kim` on the server. Why?"
options:
  - text: "`StrictModes` refuses `authorized_keys` when its folder or the home folder is writable by others"
    correct: true
  - "`sshd` cannot read the home folder any more"
  - "The key's fingerprint changed with the folder's mode"
  - "Home folders must be mode 755 exactly"
explain: "Whoever can write the home folder can replace `~/.ssh` and put their own key in; the journal says `bad ownership or modes`."
```

```quiz
id: kl-command
question: "An `authorized_keys` line starts with `command=\"/usr/local/bin/backup\"`. The client runs `ssh host rm -rf /tmp/x` with that key. What runs?"
options:
  - text: "`/usr/local/bin/backup`, with `rm -rf /tmp/x` in `SSH_ORIGINAL_COMMAND`"
    correct: true
  - "`rm -rf /tmp/x`, since the client's command wins"
  - "Both, the backup first"
  - "Nothing: the server refuses the login"
explain: "A forced command replaces whatever the client asks for; a script can read `SSH_ORIGINAL_COMMAND` to decide what to allow."
```

```quiz
id: kl-passphrase
question: "`ssh-keygen -p` gives an installed key a passphrase. What must change on the servers?"
options:
  - text: "Nothing: the key is the same, only its file on the client is encrypted"
    correct: true
  - "Every `authorized_keys` needs the new public key"
  - "The servers need the passphrase"
  - "The servers must allow password logins"
explain: "The passphrase protects the private key's file; the key pair, and the public key, stay as they were."
```

```quiz
id: kl-dsa
question: "Which key type can OpenSSH 10's `ssh-keygen` no longer make?"
options:
  - text: "DSA"
    correct: true
  - "RSA"
  - "ECDSA"
  - "Ed25519"
explain: "OpenSSH 10.0 removed DSA; RSA keys still work, with SHA-2 signatures, and Ed25519 is the default."
```

```task
id: kl-kim-key
title: A key for kim
goal: |
  On `lab1`, make yourself an Ed25519 key pair in the default files, `~/.ssh/id_ed25519` and `~/.ssh/id_ed25519.pub`, with no passphrase, and install its public key for the account `kim` on `lab1` itself, so that `ssh kim@lab1` logs you in without a password. `kim`'s password is `Kim-ssh-26`.
setup: |
  lab stop
  lab run /usr/local/lib/lab/ssh-lab >/dev/null 2>&1
hints:
  - '`ssh-keygen -t ed25519`, Enter for the file, and Enter twice for no passphrase.'
  - '`ssh-copy-id kim@lab1` logs in once with `kim`''s password and adds the key.'
  - '`ssh -o BatchMode=yes kim@lab1 id -un` tests it: it prints `kim`, or fails without asking.'
checks:
  - name: the key is an Ed25519 pair in the default files
    run: |
      lab run 'ssh-keygen -l -f /home/learner/.ssh/id_ed25519.pub | sed -n "s/.*(\(.*\))$/\1/p"'
    expect: "ED25519"
  - name: ssh kim@lab1 logs in with it
    run: |
      lab run 'su learner -c "cd && ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new -i ~/.ssh/id_ed25519 kim@lab1 id -un" 2>/dev/null'
    expect: "kim"
solution: |
  lab
  ssh-keygen -q -t ed25519 -N '' -f ~/.ssh/id_ed25519
  sudo install -d -m 700 -o kim -g kim /home/kim/.ssh
  cat ~/.ssh/id_ed25519.pub | sudo tee -a /home/kim/.ssh/authorized_keys >/dev/null
  sudo chown kim:kim /home/kim/.ssh/authorized_keys
  sudo chmod 600 /home/kim/.ssh/authorized_keys
```

```task
id: kl-from
title: Only from this machine
goal: |
  On `lab1`, `alex` has your key in their `authorized_keys`. Limit it so that it logs in only from `127.0.0.1`: `ssh alex@127.0.0.1` keeps working with the key, and `ssh alex@10.200.1.2`, `lab1`'s own address on its network, which reaches `sshd` from that address, no longer takes it.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/ssh-lab; su - learner -c "ssh-keygen -q -t ed25519 -N \"\" -f ~/.ssh/id_ed25519"; install -d -m 700 -o alex -g alex /home/alex/.ssh; cp /home/learner/.ssh/id_ed25519.pub /home/alex/.ssh/authorized_keys; chown alex:alex /home/alex/.ssh/authorized_keys; chmod 600 /home/alex/.ssh/authorized_keys' >/dev/null 2>&1
hints:
  - 'The option goes at the start of the key''s line in `/home/alex/.ssh/authorized_keys`, which is `alex`''s: edit it with `sudo`.'
  - '`from="127.0.0.1"`, then a space, then the line as it was.'
  - '`ssh -o BatchMode=yes alex@10.200.1.2 true` should now say `Permission denied`.'
checks:
  - name: the key logs in from 127.0.0.1
    run: |
      lab run 'su learner -c "cd && ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new alex@127.0.0.1 id -un" 2>/dev/null'
    expect: "alex"
  - name: the key is refused from 10.200.1.2
    run: |
      lab run 'su learner -c "cd && ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new alex@10.200.1.2 id -un" 2>&1 | grep -o "Permission denied"'
    expect: "Permission denied"
  - name: the line is still the key
    run: |
      lab run 'grep -c "ssh-ed25519" /home/alex/.ssh/authorized_keys'
    expect: "1"
solution: |
  lab
  sudo sed -i 's/^ssh-ed25519/from="127.0.0.1" ssh-ed25519/' /home/alex/.ssh/authorized_keys
```

```task
id: kl-modes
title: The key that stopped working
goal: |
  On `lab1`, your key is installed for `kim`, and yet `ssh kim@lab1` asks for a password. Find out why, from the client's messages and the server's journal, and fix it, so that `ssh -o BatchMode=yes kim@lab1 id -un` prints `kim`. Change modes only: the key and `kim`'s `authorized_keys` are right as they are.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/ssh-lab; su - learner -c "ssh-keygen -q -t ed25519 -N \"\" -f ~/.ssh/id_ed25519"; install -d -m 700 -o kim -g kim /home/kim/.ssh; cp /home/learner/.ssh/id_ed25519.pub /home/kim/.ssh/authorized_keys; chown kim:kim /home/kim/.ssh/authorized_keys; chmod 666 /home/kim/.ssh/authorized_keys; chmod 777 /home/kim; chmod 644 /home/learner/.ssh/id_ed25519' >/dev/null 2>&1
hints:
  - '`ssh -o BatchMode=yes kim@lab1 true` prints the client''s complaint; `sudo journalctl -u ssh -n 5` the server''s.'
  - 'A private key is 600; `authorized_keys` is not writable by others, and nor are `~/.ssh` and the home folder.'
  - 'There are three things to fix, one on the client''s side and two on the server''s.'
checks:
  - name: the private key is yours alone
    run: |
      lab run 'stat -c %a /home/learner/.ssh/id_ed25519'
    expect: "600"
  - name: ssh kim@lab1 logs in with the key
    run: |
      lab run 'su learner -c "cd && ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new kim@lab1 id -un" 2>/dev/null'
    expect: "kim"
solution: |
  lab
  chmod 600 ~/.ssh/id_ed25519
  sudo chmod 600 /home/kim/.ssh/authorized_keys
  sudo chmod 750 /home/kim
```
