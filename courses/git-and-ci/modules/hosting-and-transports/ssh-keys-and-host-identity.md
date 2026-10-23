---
id: ssh-keys-and-host-identity
title: SSH keys and host identity
summary: "Two identities meet on every SSH connection: the account's, proved by a key pair, and the server's, proved by its host key. This lesson generates a key, authorizes it, runs an SSH server of its own on the loopback address, diagnoses a refusal that has nothing to do with the key, pins the host key, clones over ssh://, names the server in the client's config, and then replaces the host key to see what the client does about it."
minutes: 60
objectives:
  - "Generate an ed25519 key pair with ssh-keygen and read its public half and fingerprint"
  - "Authorize a key for an account with authorized_keys and the permissions sshd requires"
  - "Run an sshd of your own on a loopback port with its own configuration and host key"
  - "Read an sshd log to separate a key problem from an account problem"
  - "Pin a server's host key in known_hosts with ssh-keyscan and verify the pin against the server's own key"
  - "Clone and fetch over ssh:// and tell Git which key to use with core.sshCommand"
  - "Name a server in ~/.ssh/config and use the alias as a Git URL"
  - "Recognise the changed-host-key refusal and clear a stale entry with ssh-keygen -R"
sources:
  - title: "Pro Git, Setting Up the Server"
    url: https://git-scm.com/book/en/v2/Git-on-the-Server-Setting-Up-the-Server
  - title: "Pro Git, Generating Your SSH Public Key"
    url: https://git-scm.com/book/en/v2/Git-on-the-Server-Generating-Your-SSH-Public-Key
  - title: "git-config, core.sshCommand"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-coresshCommand
resources:
  - title: "ssh-keygen(1)"
    url: https://man.openbsd.org/ssh-keygen
    kind: reference
    note: "Generating keys, reading fingerprints, and the -F and -R options that search and edit known_hosts."
  - title: "ssh_config(5)"
    url: https://man.openbsd.org/ssh_config
    kind: reference
    note: "Host blocks, IdentityFile, IdentitiesOnly and StrictHostKeyChecking, which ssh -G resolves for you."
  - title: "sshd_config(5)"
    url: https://man.openbsd.org/sshd_config
    kind: reference
    note: "The server side: HostKey, AuthorizedKeysFile, AllowUsers, PasswordAuthentication and UsePAM."
---

## Two identities

An SSH connection proves two things, in this order. First the **server** proves who it is, with its host key: the client has either seen that key before or it has not, and what it does about that is the subject of half this lesson. Only then does the **client** prove who it is, with a key of the account's.

Git does not take part in either. When you run `git clone ssh://…`, Git runs the `ssh` program, hands it a command to run on the far side, and reads the result. Everything in this lesson is therefore SSH's doing, which is why the errors read the way they do.

The lab has a repository being served, a configuration file for a server of our own, and that server's host key. Nothing is running yet, and this account has no SSH of its own at all.

```console runnable
$ ls
hostkey
hostkey.pub
sshd_config
work

$ cat sshd_config
# A Git server for one machine: it listens on the loopback address only, on a port above 1024, and
# it takes keys and nothing else. The host key, the pid file and the log are this folder's, so the
# machine's own SSH configuration in /etc/ssh is untouched.
Port 2222
ListenAddress 127.0.0.1
HostKey /home/learner/lab/hosting-and-transports/keys/hostkey
AuthorizedKeysFile /home/learner/.ssh/authorized_keys
PidFile /home/learner/lab/hosting-and-transports/keys/sshd.pid
PasswordAuthentication no
PermitRootLogin no
AllowUsers learner
UsePAM no

$ ssh -V
OpenSSH_10.2p1 Ubuntu-2ubuntu3.7, OpenSSL 3.5.5 27 Jan 2026

$ ls -a ~/.ssh
ls: cannot access '/home/learner/.ssh': No such file or directory

$ ss -ltn | grep 2222

$ git -C /srv/git/keys/yard.git for-each-ref --format="%(refname) %(objectname:short)"
refs/heads/main e709e20
refs/heads/specials 72607aa
refs/tags/v1 edb3f1f
```

Read `sshd_config` before anything else: it is nine lines, and every one of them matters.

`Port 2222` and `ListenAddress 127.0.0.1` put the server on a high port of the loopback address, so it is reachable from this machine and nowhere else, and so starting it needs no privileged port. `HostKey` is the key the server proves itself with, here a file in the lab rather than one of the machine's own in `/etc/ssh`. `AuthorizedKeysFile` is where the server looks for the keys an account allows. `PasswordAuthentication no` and `PermitRootLogin no` close the two doors nobody wants open, and `AllowUsers learner` limits the accounts that may log in at all. `UsePAM no` we will come back to, because it is the lesson's one deliberate mistake.

`ssh -V` reports the client's version; `~/.ssh` does not exist yet, and `ls` says so with exit status 2. Nothing is listening on the port, so the `grep` finds no line and exits 1. The repository being served has `main`, `specials` and the tag `v1`, and it is the learner's own, because the permissions of a shared server were the previous lesson's subject.

## A key pair

```console runnable
$ ssh-keygen -t ed25519 -f ~/.ssh/lab -N '' -C 'learner@node1'
Created directory '/home/learner/.ssh'.
Generating public/private ed25519 key pair.
Your identification has been saved in /home/learner/.ssh/lab
Your public key has been saved in /home/learner/.ssh/lab.pub
The key fingerprint is:
SHA256:1CgwauWBSCCBxeLIxN2kG9GOP2ywj/kp4JWL4U4PbZw learner@node1
The key's randomart image is:
+--[ED25519 256]--+
|O*ooO.           |
|=oo=o*   o       |
|=.oo+ . o .      |
|.+ oo. o         |
|   .*   S        |
| oo+.=           |
|oo=E* .          |
|.++= ..          |
|.. .oo           |
+----[SHA256]-----+

$ ls -l ~/.ssh
total 8
-rw------- 1 learner learner 399 Oct 20 04:49 lab
-rw-r--r-- 1 learner learner  95 Oct 20 04:49 lab.pub

$ cat ~/.ssh/lab.pub
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICowyg/LLHbj1nSRrZuDuf1L07AW2OInnQNt62eyjPMf learner@node1

$ ssh-keygen -lf ~/.ssh/lab.pub
256 SHA256:1CgwauWBSCCBxeLIxN2kG9GOP2ywj/kp4JWL4U4PbZw learner@node1 (ED25519)

$ ssh-keygen -y -f ~/.ssh/lab
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICowyg/LLHbj1nSRrZuDuf1L07AW2OInnQNt62eyjPMf learner@node1
```

`ssh-keygen -t ed25519` makes an Ed25519 key pair, today's default choice: short keys, fast signatures, no parameters to get wrong. `-f ~/.ssh/lab` names the file, `-C 'learner@node1'` adds a comment that travels with the public half, and `-N ''` gives it an empty passphrase. Empty is right for a key a lab generates and wrong for a key you keep: a passphrase means the file alone is not enough, and the agent is what keeps you from typing it all day.

Two files come out. `lab` is the private half, mode 600, and it never leaves the machine. `lab.pub` is the public half, mode 644, one line, three fields: the key type, the key itself in base64, and the comment. That line is what you give to a server.

`ssh-keygen -lf` prints the **fingerprint**: the key's length, a SHA-256 digest of the public key, the comment, and the type. The fingerprint is how keys are compared by eye — and `ssh-keygen -y -f ~/.ssh/lab` prints the public half straight out of the private file, which is the way back when a `.pub` is lost. The randomart beside the fingerprint is the same digest drawn as a picture, on the theory that people notice a changed picture faster than a changed string.

Your own fingerprints will not match the ones here. They are this machine's keys, generated when the lab was built; only their shape is the same.

## Authorizing the key

```console runnable
$ cat ~/.ssh/lab.pub >> ~/.ssh/authorized_keys

$ chmod 600 ~/.ssh/authorized_keys

$ stat -c "%a %U %n" ~/.ssh ~/.ssh/authorized_keys ~/.ssh/lab ~/.ssh/lab.pub
700 learner /home/learner/.ssh
600 learner /home/learner/.ssh/authorized_keys
600 learner /home/learner/.ssh/lab
644 learner /home/learner/.ssh/lab.pub
```

`authorized_keys` is a list of public keys, one per line, and a key in it may log in as the account that owns the file. Appending with `>>` is the habit worth keeping: a `>` truncates it, and on a real server that is how you lock yourself out.

The modes are not decoration. `sshd` runs a check it calls **strict modes** and refuses to use an `authorized_keys` that the group or the world may write, along with a home directory or an `.ssh` that is group-writable — because anybody who can write the file can add their own key. `ssh-keygen` creates `~/.ssh` as 700 for the same reason, and 600 on `authorized_keys` is the convention that keeps it out of trouble.

## Starting a server of our own

```console runnable
$ sudo /usr/sbin/sshd -t -f "$PWD/sshd_config"

$ sudo /usr/sbin/sshd -f "$PWD/sshd_config" -E "$PWD/sshd.log"

$ ss -ltn | grep 2222
LISTEN 0      128        127.0.0.1:2222       0.0.0.0:*   

$ pgrep -ax sshd
163047 sshd: /usr/sbin/sshd -f /home/learner/lab/hosting-and-transports/keys/sshd_config -E /home/learner/lab/hosting-and-transports/keys/sshd.log [listener] 0 of 10-100 startups

$ cat sshd.pid
163047
```

`sshd -t` is the configuration test. It parses the file, checks the host key, prints nothing when there is nothing to say, and exits 0 — the thing to run before a restart rather than after one. The configuration file has to be named by an absolute path, which is why `$PWD` is in both commands.

Then the server starts: `sudo` because `sshd` needs root to read shadow and to switch to the account logging in, `-f` for our configuration and `-E` for a log file of our own. It daemonizes immediately and says nothing.

`ss -ltn` shows a listening socket on `127.0.0.1:2222` and nothing else; the address matters, because the same server bound to `0.0.0.0` would be reachable from outside the machine. `pgrep -ax sshd` shows the process with the arguments it was started with and the `[listener]` state, and the pid file named in the configuration holds that number — which is how it gets restarted later.

## The first connection

```console runnable
$ ssh -o BatchMode=yes -i ~/.ssh/lab -p 2222 learner@127.0.0.1 true
Host key verification failed.
```

`Host key verification failed.`, exit status 255. Nothing is wrong with the key, the account or the server: the client has never seen this host's key, and it will not take a key on trust.

In your own terminal the first connection is a question rather than a refusal — the authenticity of the host cannot be established, here is the fingerprint, do you want to continue. Answering yes writes the key into `~/.ssh/known_hosts` and the question never comes again. `-o BatchMode=yes` is what turns the question into the refusal above, and it is the right option for anything run by a script, by a timer, or by Git in a pipeline: a prompt no one can answer is a hang.

Answering yes also means trusting whatever answered, which is fine on a network you control and the weak point of the whole arrangement elsewhere. The alternative is to put the key there yourself, deliberately.

## Pinning the host key

```console runnable
$ ssh-keyscan -t ed25519 -p 2222 127.0.0.1 2>/dev/null
# 127.0.0.1:2222 SSH-2.0-OpenSSH_10.2p1 Ubuntu-2ubuntu3.7
[127.0.0.1]:2222 ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEP1OWkhZLA3JtJhucI786rvj+852azPoXAQHvhrP6LO

$ ssh-keyscan -t ed25519 -p 2222 127.0.0.1 2>/dev/null > ~/.ssh/known_hosts

$ cat ~/.ssh/known_hosts
# 127.0.0.1:2222 SSH-2.0-OpenSSH_10.2p1 Ubuntu-2ubuntu3.7
[127.0.0.1]:2222 ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEP1OWkhZLA3JtJhucI786rvj+852azPoXAQHvhrP6LO

$ ssh-keygen -lf ~/.ssh/known_hosts
256 SHA256:t0Y0V2GX6cryz4Glg/Y52pVPPStl7EXB6iBL0vS2Vnc [127.0.0.1]:2222 (ED25519)

$ ssh-keygen -lf hostkey.pub
256 SHA256:t0Y0V2GX6cryz4Glg/Y52pVPPStl7EXB6iBL0vS2Vnc yard server (ED25519)
```

`ssh-keyscan` connects to the address, asks for the host key of the type you name, and prints it in the format `known_hosts` uses. The first line is a comment recording which server version answered; the second is the entry itself: `[127.0.0.1]:2222`, the key type, the key. The brackets and the port are how a non-standard port is written in that file, and an entry for the standard port 22 has neither.

Writing it to `~/.ssh/known_hosts` is the pin. And then the step that makes the pin worth anything: `ssh-keygen -lf` on the pinned entry prints a fingerprint, `ssh-keygen -lf hostkey.pub` prints the server's own, and they match. A pin copied from the connection you are trying to verify proves nothing by itself; a pin checked against the key as the server's administrator published it is the whole point. On a hosted service that published list is on their website, and `ssh-keyscan` is how you get something to compare with it.

## A refusal that is not about the key

```console runnable
$ ssh -o BatchMode=yes -i ~/.ssh/lab -p 2222 learner@127.0.0.1 true
learner@127.0.0.1: Permission denied (publickey,keyboard-interactive).

$ sudo tail -3 sshd.log
Connection closed by 127.0.0.1 port 53706 [preauth]
User learner not allowed because account is locked
Connection closed by invalid user learner 127.0.0.1 port 53710 [preauth]

$ sudo passwd -S learner
learner L 2026-10-18 0 99999 7 -1

$ grep UsePAM sshd_config
UsePAM no
```

Now the client knows the host, and the connection gets further: `Permission denied (publickey,keyboard-interactive)`. The parenthesis lists the methods the server offered, and it is tempting to read this as a key problem and start regenerating keys.

The log says otherwise. `User learner not allowed because account is locked` — the server refused the account before it ever got to the key. `passwd -S` explains it: `L` for locked, because this account was created without a password and has never had one. It logs in with a key and has no password to lock or unlock, which is normal for an account on a machine like this.

So why does the server care? Because of `UsePAM no`. With PAM out of the picture, `sshd` does its own account check and reads a locked password as a disabled account. With `UsePAM yes` the decision goes to PAM, whose Ubuntu configuration allows a key-only account, and which is what the machine's own SSH service runs with.

Two lessons, one practical and one general. The practical one: `UsePAM yes` belongs in a configuration on a system that uses PAM. The general one is the log. A client can only report what it was told, and `Permission denied` is the server declining to explain itself; the reason is on the server's side, and reading it there is the difference between a diagnosis and a guess.

```console runnable
$ sed -i "s/^UsePAM no/UsePAM yes/" sshd_config

$ grep UsePAM sshd_config
UsePAM yes

$ sudo kill "$(cat sshd.pid)"

$ sudo /usr/sbin/sshd -f "$PWD/sshd_config" -E "$PWD/sshd.log"

$ ssh -o BatchMode=yes -i ~/.ssh/lab -p 2222 learner@127.0.0.1 "id -un; pwd"
learner
/home/learner
```

One line changes, the server is restarted by killing the pid from its pid file and starting it again, and the connection goes through: the command runs as `learner`, in the learner's home directory. That is a shell session over SSH, which is exactly what Git is about to use as a transport.

## Cloning over SSH

```console runnable
$ GIT_SSH_COMMAND="ssh -i ~/.ssh/lab" git clone ssh://learner@127.0.0.1:2222/srv/git/keys/yard.git clone
Cloning into 'clone'...

$ git -C clone remote get-url origin
ssh://learner@127.0.0.1:2222/srv/git/keys/yard.git

$ git -C clone log --oneline -1
e709e20 Note the gate hour

$ git -C clone branch -r
  origin/HEAD -> origin/main
  origin/main
  origin/specials

$ git -C clone fetch
learner@127.0.0.1: Permission denied (publickey,keyboard-interactive).
fatal: Could not read from remote repository.

Please make sure you have the correct access rights
and the repository exists.

$ git -C clone config set core.sshCommand "ssh -i ~/.ssh/lab"

$ printf "Compost goes out on Thursday.\n" >> work/yard.md

$ git -C work commit -q -a -m "Note the compost day"

$ git -C work push -q origin main

$ git -C clone fetch
From ssh://127.0.0.1:2222/srv/git/keys/yard
   e709e20..a176450  main       -> origin/main
```

`ssh://learner@127.0.0.1:2222/srv/git/keys/yard.git` is the explicit form of an SSH URL: scheme, account, host, port, and an absolute path on the far side. `GIT_SSH_COMMAND` is how you hand Git the options that `ssh` would otherwise have to guess — here the key to use, since this machine has no default key in `~/.ssh/id_ed25519`.

The clone works, the remote keeps the URL, and the clone has `main`, `specials` and an `origin/HEAD`. Then the first fetch fails, and it fails for a reason worth seeing once: `GIT_SSH_COMMAND` was an environment variable that lived for one command, the clone kept no record of it, and without the key the server has nothing to let in.

`git config set core.sshCommand` is the durable form of the same thing, stored in the clone's own config. With it in place, a commit pushed into the server from the working repository arrives in the clone on the next fetch — `e709e20..a176450  main -> origin/main`, the ordinary fetch output, now travelling over SSH. Where that setting can live and which config file wins is [[configuration-and-credentials]].

## Naming the server

```console runnable
$ printf "Host yard\n  HostName 127.0.0.1\n  Port 2222\n  User learner\n  IdentityFile ~/.ssh/lab\n  IdentitiesOnly yes\n" > ~/.ssh/config

$ chmod 600 ~/.ssh/config

$ cat ~/.ssh/config
Host yard
  HostName 127.0.0.1
  Port 2222
  User learner
  IdentityFile ~/.ssh/lab
  IdentitiesOnly yes

$ ssh -G yard true | grep -E "^(hostname|port|user|identityfile|identitiesonly) "
user learner
hostname 127.0.0.1
port 2222
identitiesonly yes
identityfile ~/.ssh/lab

$ git clone yard:/srv/git/keys/yard.git clone-alias
Cloning into 'clone-alias'...

$ git -C clone-alias remote get-url origin
yard:/srv/git/keys/yard.git
```

`~/.ssh/config` lets the client keep what it knows about a server under a name. `Host yard` opens a block; `HostName`, `Port` and `User` say where and as whom; `IdentityFile` names the key; `IdentitiesOnly yes` tells `ssh` to offer that key and nothing else, which matters once an agent is holding several and the server starts refusing after too many tries.

`ssh -G` resolves the configuration without connecting and prints what the client would actually use — the one command to reach for when a connection behaves as though your config file were not read. Note that it prints the identity file unexpanded; the tilde is the client's to resolve.

With the alias in place, `yard:/srv/git/keys/yard.git` is a complete Git URL. That is the scp-style form — a host, a colon, a path — and the host part can be any name the SSH client knows, which is why a cloned-from-GitHub remote and a `git@github.com` alias in your config are the same thing to Git. The clone remembers the alias rather than the address, so a server that moves needs one line changed in `~/.ssh/config` and nothing changed in any repository.

## When the host key changes

A rebuilt machine gets new host keys. From the client's side that looks exactly like somebody standing in the middle, and SSH treats it that way.

```console runnable
$ sudo kill "$(cat sshd.pid)"

$ rm -f hostkey hostkey.pub

$ ssh-keygen -q -t ed25519 -f hostkey -N '' -C 'yard server, rebuilt'

$ sudo /usr/sbin/sshd -f "$PWD/sshd_config" -E "$PWD/sshd.log"

$ ssh yard true
@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
@    WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!     @
@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
IT IS POSSIBLE THAT SOMEONE IS DOING SOMETHING NASTY!
Someone could be eavesdropping on you right now (man-in-the-middle attack)!
It is also possible that a host key has just been changed.
The fingerprint for the ED25519 key sent by the remote host is
SHA256:/pdYa/MRwfEZpZXy9Huo/1D50FmwwU2RPA8JqJEEwPM.
Please contact your system administrator.
Add correct host key in /home/learner/.ssh/known_hosts to get rid of this message.
Offending ED25519 key in /home/learner/.ssh/known_hosts:2
  remove with:
  ssh-keygen -f '/home/learner/.ssh/known_hosts' -R '[127.0.0.1]:2222'
Host key for [127.0.0.1]:2222 has changed and you have requested strict checking.
Host key verification failed.

$ git -C clone fetch
@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
@    WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!     @
@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@@
IT IS POSSIBLE THAT SOMEONE IS DOING SOMETHING NASTY!
Someone could be eavesdropping on you right now (man-in-the-middle attack)!
It is also possible that a host key has just been changed.
The fingerprint for the ED25519 key sent by the remote host is
SHA256:/pdYa/MRwfEZpZXy9Huo/1D50FmwwU2RPA8JqJEEwPM.
Please contact your system administrator.
Add correct host key in /home/learner/.ssh/known_hosts to get rid of this message.
Offending ED25519 key in /home/learner/.ssh/known_hosts:2
  remove with:
  ssh-keygen -f '/home/learner/.ssh/known_hosts' -R '[127.0.0.1]:2222'
Host key for [127.0.0.1]:2222 has changed and you have requested strict checking.
Host key verification failed.
fatal: Could not read from remote repository.

Please make sure you have the correct access rights
and the repository exists.
```

The host key is replaced, the server restarts with it, and the next connection is a wall of warning text rather than a session. Read what it offers: the fingerprint the server sent, the file and the **line number** of the offending entry, and the `ssh-keygen -R` command that removes it. Exit status 255, and `git fetch` gets the same treatment with `fatal: Could not read from remote repository` tacked on — Git reporting that its transport would not start.

This is the client doing its job. The key in `known_hosts` is a promise that the host had this identity, and a different key means the promise is broken; whether it was a rebuild or an interception is not something the client can know.

```console runnable
$ ssh-keygen -F "[127.0.0.1]:2222"
# Host [127.0.0.1]:2222 found: line 2 
[127.0.0.1]:2222 ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIEP1OWkhZLA3JtJhucI786rvj+852azPoXAQHvhrP6LO

$ ssh-keygen -R "[127.0.0.1]:2222"
# Host [127.0.0.1]:2222 found: line 2
/home/learner/.ssh/known_hosts updated.
Original contents retained as /home/learner/.ssh/known_hosts.old

$ cat ~/.ssh/known_hosts
# 127.0.0.1:2222 SSH-2.0-OpenSSH_10.2p1 Ubuntu-2ubuntu3.7

$ ssh-keyscan -t ed25519 -p 2222 127.0.0.1 2>/dev/null >> ~/.ssh/known_hosts

$ ssh-keygen -lf ~/.ssh/known_hosts
256 SHA256:/pdYa/MRwfEZpZXy9Huo/1D50FmwwU2RPA8JqJEEwPM [127.0.0.1]:2222 (ED25519)

$ ssh-keygen -lf hostkey.pub
256 SHA256:/pdYa/MRwfEZpZXy9Huo/1D50FmwwU2RPA8JqJEEwPM yard server, rebuilt (ED25519)

$ ssh yard "echo connected again"
connected again

$ git -C clone fetch
```

`ssh-keygen -F` searches `known_hosts` for a host and prints the entry it finds along with the line it is on. `ssh-keygen -R` removes every entry for that host, keeps the old file as `known_hosts.old`, and leaves the comment line behind — a comment is not an entry. Then the new key is scanned in, the fingerprint matches the server's rebuilt key, and both `ssh` and `git fetch` work again.

The discipline is: find out why the key changed, from somewhere other than the connection in front of you, and only then remove the entry. `ssh-keygen -R` is a quick command and that is its danger — it is also exactly what someone intercepting your traffic would like you to run.

## Where this leaves us

```console runnable
$ ls -a ~/.ssh
.
..
authorized_keys
config
known_hosts
known_hosts.old
lab
lab.pub

$ ls
clone
clone-alias
hostkey
hostkey.pub
sshd.log
sshd.pid
sshd_config
work

$ ss -ltn | grep 2222
LISTEN 0      128        127.0.0.1:2222       0.0.0.0:*   

$ git -C clone log --oneline -1 origin/main
a176450 Note the compost day
```

`~/.ssh` now holds the pair of keys, the authorized list, the known hosts with its backup, and the client config; the lab holds two clones, the server's key, its configuration, its log and its pid file. The server is still listening on the loopback address, and the clone's `origin/main` carries the commit that was pushed into it.

What this arrangement still gives away is a shell: anybody who can log in with a key gets a login on the machine, not just access to the repositories. Narrowing that down to Git and nothing else is the next lesson's job. What is underneath — what the client and server actually say to each other once the transport is up, and how a fetch decides what to send — is [[protocols-and-negotiation]].

```quiz
id: sshkeys-two-identities
question: "On an SSH connection, what does known_hosts hold?"
options:
  - text: "The public host keys of servers this client has decided to trust, which is how the server proves it is the same machine as last time"
    correct: true
  - "The public keys that are allowed to log in to this machine"
  - "The private keys this client offers to servers"
  - "A record of every host this client has connected to, for auditing"
explain: "authorized_keys is the other direction: keys allowed in. known_hosts is the client's record of server identities."
```

```quiz
id: sshkeys-batchmode
question: "Why does a first connection with -o BatchMode=yes fail where an ordinary one asks a question?"
options:
  - text: "BatchMode turns off every prompt, so an unknown host key becomes a refusal instead of a question"
    correct: true
  - "BatchMode refuses to use a key that has no passphrase"
  - "BatchMode disables host key checking entirely"
  - "BatchMode requires the key to be loaded in an agent first"
explain: "It is the right option for anything no one is sitting in front of: a prompt nobody can answer is a hang."
```

```quiz
id: sshkeys-permission-denied
question: "A key-only account is refused with Permission denied (publickey,keyboard-interactive), and the server's log says the account is locked. Where is the problem?"
options:
  - text: "On the server: with UsePAM no, sshd reads an account with no password as disabled and refuses it before checking the key"
    correct: true
  - "In the key: it must be regenerated with a passphrase"
  - "In authorized_keys: the key was appended with the wrong permissions"
  - "In known_hosts: the host key entry is stale"
explain: "The client can only report that it was refused. The reason is on the server's side, in its log."
```

```quiz
id: sshkeys-core-sshcommand
question: "A clone made with GIT_SSH_COMMAND set fails on its next fetch. Why, and what fixes it durably?"
options:
  - text: "The variable lived for one command and the clone kept no record of it; git config set core.sshCommand stores it in the clone"
    correct: true
  - "The clone's remote URL is wrong and must be rewritten with git remote set-url"
  - "The host key expired and must be scanned again"
  - "Git caches the SSH connection and the cache went stale"
explain: "core.sshCommand, or a Host block in ~/.ssh/config, is where the key belongs if later commands are to find it."
```

```task
id: sshkeys-make-the-key-and-authorize-it
title: Make a key and authorize it
goal: |
  This account has no SSH of its own: there is no `~/.ssh` at all.

  Generate an Ed25519 key pair in `~/.ssh/lab`, with no passphrase and the comment `learner@node1`, and authorize it so that a server reading `~/.ssh/authorized_keys` would let it in. Leave `authorized_keys` readable and writable by its owner only, and holding that one key.
hints:
  - 'ssh-keygen takes -t for the type, -f for the file, -C for the comment and -N for the passphrase.'
  - 'The public half is the file ending in .pub, and authorized_keys is a list of exactly those lines.'
  - 'Append rather than overwrite, and chmod 600 the result.'
setup: |
  SSH_DIR=/home/learner/lab/hosting-and-transports/make-the-key
  SSH_SHAPE=fresh
  @include shared/ssh-start.sh
checks:
  - name: An Ed25519 pair with the comment and the modes
    run: ssh-keygen -lf /home/learner/.ssh/lab.pub | cut -d' ' -f1,3,4 && stat -c '%a' /home/learner/.ssh /home/learner/.ssh/lab /home/learner/.ssh/authorized_keys
    expect: |
      256 learner@node1 (ED25519)
      700
      600
      600
  - name: The authorized key is this key
    run: test -s /home/learner/.ssh/lab.pub && test "$(cut -d' ' -f2 /home/learner/.ssh/lab.pub)" = "$(cut -d' ' -f2 /home/learner/.ssh/authorized_keys)" && echo "the authorized key is the lab key" && wc -l < /home/learner/.ssh/authorized_keys
    expect: |
      the authorized key is the lab key
      1
solution: |
  ssh-keygen -t ed25519 -f ~/.ssh/lab -N '' -C 'learner@node1'
  cat ~/.ssh/lab.pub >> ~/.ssh/authorized_keys
  chmod 600 ~/.ssh/authorized_keys
  ls -l ~/.ssh
```

```task
id: sshkeys-pin-the-host-key
title: Pin the server's host key
goal: |
  The server is running on `127.0.0.1:2222`, the lab key is authorized, and its host key is `hostkey.pub` in `~/lab/hosting-and-transports/pin-the-key`. The client has never seen this host, so a strict connection is refused.

  Pin the server's host key in `~/.ssh/known_hosts` so that a connection with `StrictHostKeyChecking=yes` succeeds. Do not weaken the check, and the entry you leave behind must be the key this server actually holds.
hints:
  - 'ssh-keyscan prints a host key in the format known_hosts uses; -t names the key type and -p the port.'
  - 'A server on a port other than 22 is written as [address]:port in that file.'
  - 'Compare what you pinned with hostkey.pub before you believe it.'
setup: |
  SSH_DIR=/home/learner/lab/hosting-and-transports/pin-the-key
  SSH_SHAPE=running
  @include shared/ssh-start.sh
checks:
  - name: A strict connection goes through
    run: ssh -o BatchMode=yes -o StrictHostKeyChecking=yes -i /home/learner/.ssh/lab -p 2222 learner@127.0.0.1 'echo connected as $(id -un)'
    expect: |
      connected as learner
  - name: The pinned key is the server's own
    run: cd /home/learner/lab/hosting-and-transports/pin-the-key && test "$(ssh-keygen -F '[127.0.0.1]:2222' | sed -n 2p | cut -d' ' -f3)" = "$(cut -d' ' -f2 hostkey.pub)" && echo "the pinned key is the server's" && grep -c '^\[127.0.0.1\]:2222 ' /home/learner/.ssh/known_hosts
    expect: |
      the pinned key is the server's
      1
solution: |
  cd ~/lab/hosting-and-transports/pin-the-key
  ssh-keyscan -t ed25519 -p 2222 127.0.0.1 >> ~/.ssh/known_hosts
  ssh-keygen -lf ~/.ssh/known_hosts
  ssh-keygen -lf hostkey.pub
  ssh -o StrictHostKeyChecking=yes -i ~/.ssh/lab -p 2222 learner@127.0.0.1 true
```

```task
id: sshkeys-clone-over-ssh
title: Clone over SSH, and keep fetching
goal: |
  The server is running and its host key is already pinned. The repository it serves is `/srv/git/clone-over-ssh/yard.git`.

  Clone it over SSH into `clone` inside `~/lab/hosting-and-transports/clone-over-ssh`, using an `ssh://` URL that names the account and the port, and the key `~/.ssh/lab`. A plain `git fetch` in the clone must then work on its own, without any environment variable in front of it.
hints:
  - 'An explicit SSH URL is ssh://user@host:port/absolute/path.'
  - 'GIT_SSH_COMMAND lasts for one command; the config setting that outlives it is core.sshCommand.'
  - 'Set it in the clone after cloning, or pass -c core.sshCommand=... to the clone itself.'
setup: |
  SSH_DIR=/home/learner/lab/hosting-and-transports/clone-over-ssh
  SSH_SHAPE=pinned
  @include shared/ssh-start.sh
checks:
  - name: Cloned from the SSH URL
    run: cd /home/learner/lab/hosting-and-transports/clone-over-ssh && git -C clone remote get-url origin && git -C clone log --format=%s -1
    expect: |
      ssh://learner@127.0.0.1:2222/srv/git/clone-over-ssh/yard.git
      Note the gate hour
  - name: A fetch of its own works
    run: cd /home/learner/lab/hosting-and-transports/clone-over-ssh && git -C clone fetch && git -C clone for-each-ref --format='%(refname)' refs/remotes/origin
    expect: |
      refs/remotes/origin/HEAD
      refs/remotes/origin/main
      refs/remotes/origin/specials
solution: |
  cd ~/lab/hosting-and-transports/clone-over-ssh
  GIT_SSH_COMMAND="ssh -i ~/.ssh/lab" git clone ssh://learner@127.0.0.1:2222/srv/git/clone-over-ssh/yard.git clone
  git -C clone config set core.sshCommand "ssh -i ~/.ssh/lab"
  git -C clone fetch
```

```task
id: sshkeys-forget-the-old-identity
title: Forget an identity the server no longer has
goal: |
  The server in `~/lab/hosting-and-transports/forget-the-key` was rebuilt: it is running on the same port with a new host key, and `~/.ssh/known_hosts` still holds the old one, so the client refuses to connect.

  Make a strict connection work again. Leave exactly one entry for that host in `known_hosts`, and let it be the key the server holds now.
hints:
  - 'The refusal prints the file, the line number and the command that removes the entry.'
  - 'ssh-keygen -R takes the host as it is written in the file, brackets and port included.'
  - 'Removing the old entry is only half of it; the new key still has to get in there.'
setup: |
  SSH_DIR=/home/learner/lab/hosting-and-transports/forget-the-key
  SSH_SHAPE=moved
  @include shared/ssh-start.sh
checks:
  - name: A strict connection goes through again
    run: ssh -o BatchMode=yes -o StrictHostKeyChecking=yes -i /home/learner/.ssh/lab -p 2222 learner@127.0.0.1 'echo connected as $(id -un)'
    expect: |
      connected as learner
  - name: One entry, and it is the current key
    run: cd /home/learner/lab/hosting-and-transports/forget-the-key && test "$(ssh-keygen -F '[127.0.0.1]:2222' | sed -n 2p | cut -d' ' -f3)" = "$(cut -d' ' -f2 hostkey.pub)" && echo "the pinned key is the server's" && grep -c '^\[127.0.0.1\]:2222 ' /home/learner/.ssh/known_hosts
    expect: |
      the pinned key is the server's
      1
solution: |
  cd ~/lab/hosting-and-transports/forget-the-key
  ssh-keygen -F '[127.0.0.1]:2222'
  ssh-keygen -R '[127.0.0.1]:2222'
  ssh-keyscan -t ed25519 -p 2222 127.0.0.1 >> ~/.ssh/known_hosts
  ssh -o StrictHostKeyChecking=yes -i ~/.ssh/lab -p 2222 learner@127.0.0.1 true
```
