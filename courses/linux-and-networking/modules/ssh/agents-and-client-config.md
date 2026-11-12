---
id: agents-and-client-config
title: "Agents and client config"
summary: "`ssh-agent` holding a key unlocked so the passphrase is typed once: `eval \"$(ssh-agent)\"`, `SSH_AUTH_SOCK`, `ssh-add` with `-l`, `-L`, `-t`, `-d` and `-D`, the agent forwarded with `-A`, and what root on the far side can do with it, then `~/.ssh/config`: `Host` blocks and patterns, the first value winning, `HostName`, `User`, `IdentityFile`, `IdentitiesOnly`, `ForwardAgent`, `AddKeysToAgent` and `ServerAliveInterval`, `ssh -G` to see the result, and the system's `/etc/ssh/ssh_config`."
minutes: 50
objectives:
  - Start `ssh-agent`, load a key with `ssh-add`, and list, time out and remove the keys it holds
  - Say what `SSH_AUTH_SOCK` is for, and why a script or another terminal does not see your agent
  - Forward the agent with `-A`, and say what anyone with root on the far side can do while it is forwarded
  - Write `Host` blocks in `~/.ssh/config` with `HostName`, `User`, `IdentityFile` and `ForwardAgent`, ordered so the right value wins
  - Read the options `ssh` will use for a host with `ssh -G`
sources:
  - title: "LPI 110.3: Securing data with encryption"
    url: https://wiki.lpi.org/wiki/LPIC-1_Objectives_V5.0#110.3_Securing_data_with_encryption
  - title: "ssh-agent(1)"
    url: https://manpages.ubuntu.com/manpages/resolute/man1/ssh-agent.1.html
  - title: "ssh-add(1)"
    url: https://manpages.ubuntu.com/manpages/resolute/man1/ssh-add.1.html
  - title: "ssh_config(5)"
    url: https://manpages.ubuntu.com/manpages/resolute/man5/ssh_config.5.html
  - title: "ssh(1)"
    url: https://manpages.ubuntu.com/manpages/resolute/man1/ssh.1.html
resources:
  - title: "OpenSSH: agent restrictions"
    url: https://www.openssh.com/agent-restrict.html
    kind: article
    note: "Why a forwarded agent is a risk, and `ssh-add -h`, which limits the hosts a key may be used for and through."
  - title: "ArchWiki: SSH keys, SSH agents"
    url: https://wiki.archlinux.org/title/SSH_keys#SSH_agents
    kind: guide
    note: "Starting an agent with a session, as a systemd user unit, and the keyrings that act as one."
  - title: "ssh-keygen(1)"
    url: https://manpages.ubuntu.com/manpages/resolute/man1/ssh-keygen.1.html
    kind: reference
    note: "`-p`, `-P` and `-N` for a passphrase, used here to set this lesson's key up quickly."
---

## The passphrase, every time

The last lesson ended with a key that has a passphrase. Every lesson starts from a fresh machine, so make that key again: a pair without a passphrase, installed on `lab2` with `ssh-copy-id`, and then the passphrase, `Key-pass-26`, added with `ssh-keygen -p`, which takes the old one with `-P` and the new one with `-N`. `-o StrictHostKeyChecking=accept-new` takes `lab2`'s host key without asking, as typing `yes` did; *Host keys* is about when that is safe:

```console runnable node=1
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/ssh-lab
```

```console runnable node=2
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/ssh-lab
```

```console runnable node=1
$ ssh-keygen -q -t ed25519 -N '' -f ~/.ssh/id_ed25519

$ ssh-copy-id -o StrictHostKeyChecking=accept-new lab2
/usr/bin/ssh-copy-id: INFO: Source of key(s) to be installed: "/home/learner/.ssh/id_ed25519.pub"
/usr/bin/ssh-copy-id: INFO: attempting to log in with the new key(s), to filter out any that are already installed
/usr/bin/ssh-copy-id: INFO: 1 key(s) remain to be installed -- if you are prompted now it is to install the new keys
learner@lab2's password:

Number of key(s) added: 1

Now try logging into the machine, with: "ssh -o 'StrictHostKeyChecking=accept-new' 'lab2'"
and check to make sure that only the key(s) you wanted were added.

$ ssh-keygen -p -P '' -N 'Key-pass-26' -f ~/.ssh/id_ed25519
Key has comment 'learner@lab1'
Your identification has been saved with the new passphrase.
```

A passphrase on the command line ends up in your shell's history and in `ps` while the command runs; it is done here to keep the setup short. Now every login asks for it, typed here:

```console runnable node=1
$ ssh lab2 hostname
Enter passphrase for key '/home/learner/.ssh/id_ed25519':
lab2
```

## ssh-agent

**`ssh-agent`** is a small program that holds private keys in memory, unlocked, and makes signatures with them for any `ssh` that asks. You type the passphrase once, to load the key, and never again while the agent runs; the key itself never leaves the agent, not even to `ssh`. A program finds the agent through **`SSH_AUTH_SOCK`**, the path of the Unix socket it listens on. This shell has none:

```console runnable node=1
$ echo "${SSH_AUTH_SOCK:-none}"
none
```

A desktop session usually starts an agent for you and sets `SSH_AUTH_SOCK` in everything it starts; a login over the network does not. Started by hand, `ssh-agent` goes into the background and prints shell commands that set the two variables it needs, and `eval` runs them in this shell:

```console runnable node=1
$ eval "$(ssh-agent)"
Agent pid 262

$ echo $SSH_AUTH_SOCK; echo $SSH_AGENT_PID
/home/learner/.ssh/agent/s.3Z94j8S7V0.agent.bIog7z7zd2
262

$ ls -l ~/.ssh/agent
total 0
srw------- 1 learner learner 0 Nov  1 06:42 s.3Z94j8S7V0.agent.bIog7z7zd2
```

The socket is mode 600 and yours, in `~/.ssh/agent`, where OpenSSH 10.1 and later put it, instead of a folder in `/tmp`. **`ssh-add`** talks to the agent: `-l` lists the keys it holds, by fingerprint, and with no file named it loads the default keys, the files `ssh -G` listed in the last lesson, asking for each one's passphrase, typed here:

```console runnable node=1
$ ssh-add -l
The agent has no identities.

$ ssh-add
Enter passphrase for /home/learner/.ssh/id_ed25519:
Identity added: /home/learner/.ssh/id_ed25519 (learner@lab1)

$ ssh-add -l
256 SHA256:7g1tc4xU31cIbPCxpl10zY69ny8EDV+imeegbd7wunU learner@lab1 (ED25519)

$ ssh-add -L
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIL7mzOq5ry4Fl0+gv+985A8uSUcl1yUCB99NG9l/SuCh learner@lab1
```

`-L` lists the public keys themselves, as they would go into `authorized_keys`. Now the login asks for nothing, and `ssh -v` shows where the key came from:

```console runnable node=1
$ ssh lab2 hostname
lab2

$ ssh -v lab2 true 2>&1 | grep -E 'get_agent_identities|Offering public key|Authenticated to'
debug1: get_agent_identities: bound agent to hostkey
debug1: get_agent_identities: agent returned 1 keys
debug1: Offering public key: /home/learner/.ssh/id_ed25519 ED25519 SHA256:7g1tc4xU31cIbPCxpl10zY69ny8EDV+imeegbd7wunU agent
Authenticated to lab2 ([10.200.2.2]:22) using "publickey".
```

The key is offered with `agent` at the end of the line: `ssh` asked the agent for the list of keys, and for the signature, and the file on disk was never decrypted again. `bound agent to hostkey` is `ssh` telling the agent which server this connection is to, which `ssh-add -h` can use to allow a key only for some hosts.

Keys can be given a lifetime, after which the agent forgets them, and taken out:

```console runnable node=1
$ ssh-add -D
All identities removed.

$ ssh-add -t 10m ~/.ssh/id_ed25519
Enter passphrase for /home/learner/.ssh/id_ed25519:
Identity added: /home/learner/.ssh/id_ed25519 (learner@lab1)
Lifetime set to 00:10:00

$ ssh-add -l
256 SHA256:7g1tc4xU31cIbPCxpl10zY69ny8EDV+imeegbd7wunU learner@lab1 (ED25519)
```

- **`-D`** removes every key, and **`-d FILE`** one.
- **`-t`** sets a lifetime, here ten minutes, in seconds or with `m`, `h` or `d`; `ssh-agent -t` sets one for every key it is given.
- **`-c`** makes the agent ask before each use of the key, in a window of `ssh-askpass`, which needs a desktop.
- **`-x`** locks the agent with a password until **`-X`** unlocks it.

The agent is this shell's: another terminal, a `cron` job or a script started elsewhere has no `SSH_AUTH_SOCK`, and so no agent, unless the variable is set for it. `ssh-agent -a PATH` listens on a path you choose, which other programs can then be given.

## Forwarding the agent

From `lab2`, the key cannot log in anywhere: it is on `lab1`. Let it log in to `lab1` itself, by putting the public key in `lab1`'s own `authorized_keys`, and try from `lab2`:

```console runnable node=1
$ cat ~/.ssh/id_ed25519.pub >> ~/.ssh/authorized_keys

$ ssh lab2 'ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new lab1 hostname'
Warning: Permanently added 'lab1' (ED25519) to the list of known hosts.
learner@lab1: Permission denied (publickey,password).
```

`lab2` has no key of `learner`'s, so the login fails. **`-A`**, or `ForwardAgent yes`, **forwards the agent**: the server makes a socket on `lab2`, and sets `SSH_AUTH_SOCK` to it in the session, and every request to it travels back through the connection to `lab1`'s agent. An `ssh` on `lab2` then logs in with `lab1`'s key, which never leaves `lab1`:

```console runnable node=1
$ ssh -A lab2 'ssh lab1 hostname'
lab1

$ ssh -A lab2 'echo $SSH_AUTH_SOCK; ssh-add -l'
/home/learner/.ssh/agent/s.4w9gdlT2hW.sshd.5oud7s8K6H
256 SHA256:7g1tc4xU31cIbPCxpl10zY69ny8EDV+imeegbd7wunU learner@lab1 (ED25519)
```

That socket is the risk. While the session lasts, anyone who can open it on `lab2`, which means `learner` there and root, can ask your agent to sign, and so log in wherever your key does, without the passphrase and without the key. `-f` sends `ssh` into the background once it has logged in, which leaves a session open:

```console runnable node=1
$ ssh -A -f lab2 sleep 300
```

On `lab2`, root, or anyone who has become root there, finds the socket and uses it:

```console runnable node=2
$ ls -l ~/.ssh/agent
total 0
srw------- 1 learner learner 0 Nov  1 06:42 s.4w9gdlT2hW.sshd.1lKXVESxqF

$ sudo env SSH_AUTH_SOCK="$(ls -d ~/.ssh/agent/s.*)" ssh-add -l
256 SHA256:7g1tc4xU31cIbPCxpl10zY69ny8EDV+imeegbd7wunU learner@lab1 (ED25519)

$ sudo env SSH_AUTH_SOCK="$(ls -d ~/.ssh/agent/s.*)" ssh -o StrictHostKeyChecking=accept-new learner@lab1 hostname
Warning: Permanently added 'lab1' (ED25519) to the list of known hosts.
lab1
```

Root on `lab2` logged in to `lab1` as `learner`, with a key it never had. Forward the agent only to machines whose root you trust as much as your own, and only when you need it; reaching a machine through another one is better done with `ProxyJump`, in *Jump hosts and multiplexing*, which needs no forwarding at all. End the background session:

```console runnable node=1
$ pkill -u learner -f 'lab2 sleep 300'
```

## ~/.ssh/config

Options come from three places, read in this order: the command line, with `-o` or the flags; your **`~/.ssh/config`**; and the system's **`/etc/ssh/ssh_config`**. For each option, **the first value found wins**, so a later file only fills in what the earlier ones left unset. Inside a file, **`Host`** starts a block that applies when the name you typed matches one of its patterns, with `*` and `?` as wildcards; options before the first `Host` apply to every host. Since the first value wins, specific blocks go first and `Host *` last:

```console runnable node=1
$ cat > ~/.ssh/config <<'EOF'
> Host two
>     HostName lab2
>     ForwardAgent yes
> Host kim2
>     HostName lab2
>     User kim
> Host lab*
>     IdentityFile ~/.ssh/id_ed25519
>     IdentitiesOnly yes
> Host *
>     AddKeysToAgent yes
>     ServerAliveInterval 30
> EOF

$ ls -l ~/.ssh/config
-rw-rw-r-- 1 learner learner 214 Nov  1 06:42 /home/learner/.ssh/config
```

- **`HostName`** is the real name or address to connect to, so `two` is a short name for `lab2`.
- **`User`** is the account to log in as.
- **`IdentityFile`** names a key to offer, and **`IdentitiesOnly yes`** offers only the keys named, and none of the agent's others, which keeps `MaxAuthTries` from running out.
- **`ForwardAgent yes`** is `-A` for that host alone.
- **`AddKeysToAgent yes`** gives the agent a key the first time its passphrase is typed.
- **`ServerAliveInterval 30`** sends a message through the connection after 30 quiet seconds, so a firewall that forgets idle connections keeps it, and a dead one is noticed.

The file may be group-writable here only because `learner`'s group holds no one else; writable by others, `ssh` refuses it with `Bad owner or permissions`. `ssh -G` prints the options a name gets:

```console runnable node=1
$ ssh -G two | grep -E '^(host|hostname|user|forwardagent|identityfile|identitiesonly|addkeystoagent|serveraliveinterval) '
host two
user learner
hostname lab2
identitiesonly no
serveraliveinterval 30
identityfile ~/.ssh/id_rsa
identityfile ~/.ssh/id_ecdsa
identityfile ~/.ssh/id_ecdsa_sk
identityfile ~/.ssh/id_ed25519
identityfile ~/.ssh/id_ed25519_sk
addkeystoagent true
forwardagent yes

$ ssh -G lab2 | grep -E '^(identityfile|identitiesonly|forwardagent) '
identitiesonly yes
identityfile ~/.ssh/id_ed25519
forwardagent no

$ ssh -G kim2 | grep -E '^(hostname|user) '
user kim
hostname lab2

$ ssh -G -l alex kim2 | grep '^user '
user alex
```

`Host lab*` did not match `two`, whose `HostName` is `lab2`: patterns are matched against the name typed on the command line, and `two` kept the five default key files. `lab2` matched it and got one key, with forwarding off, the default. `-l alex` on the command line wins over the file's `User kim`.

`AddKeysToAgent` at work: empty the agent, log in by the short name, and type the passphrase once:

```console runnable node=1
$ ssh-add -D
All identities removed.

$ ssh two hostname
Enter passphrase for key '/home/learner/.ssh/id_ed25519':
lab2

$ ssh-add -l
256 SHA256:7g1tc4xU31cIbPCxpl10zY69ny8EDV+imeegbd7wunU learner@lab1 (ED25519)
```

The system's file sets what every user gets, after their own:

```console runnable node=1
$ grep -v '^#' /etc/ssh/ssh_config | grep .
Include /etc/ssh/ssh_config.d/*.conf
Host *
    SendEnv LANG LC_* COLORTERM NO_COLOR
    HashKnownHosts yes
    GSSAPIAuthentication yes

$ ls /etc/ssh/ssh_config.d
20-systemd-ssh-proxy.conf
```

`Include` reads `ssh_config.d` first, where systemd's file lets `ssh` reach local containers and virtual machines by names such as `machine/NAME`. Then `Host *` for everyone: **`SendEnv`** passes the locale and colour variables to the server, which takes the ones its `AcceptEnv` names; **`HashKnownHosts yes`** writes `known_hosts` with the names hashed, which *Host keys* looks at; and **`GSSAPIAuthentication yes`** tries Kerberos where there is any.

## Stopping the agent

`ssh-agent -k` kills the agent `SSH_AGENT_PID` names, and prints the commands that unset the variables, for `eval`:

```console runnable node=1
$ eval "$(ssh-agent -k)"
Agent pid 262 killed

$ ssh-add -l
Could not open a connection to your authentication agent.
```

An agent started in a shell outlives it: log out without `-k` and it keeps running, keys and all, until the machine stops.

```console runnable node=1
$ exit
logout
```

```console runnable node=2
$ exit
logout
```

```mistakes
- **`ssh-agent` without `eval`.** It prints the variables and goes into the background, and the shell never sets them, so `ssh-add` says `Could not open a connection to your authentication agent`; run `eval "$(ssh-agent)"`.
- **Forwarding the agent everywhere with `Host *` and `ForwardAgent yes`.** Root on every server you log in to can use your keys while you are logged in; forward only to a host you trust, or use `ProxyJump` instead.
- **`Host *` first in `~/.ssh/config`.** Its values are found first and win over every block after it; put the specific blocks first and `Host *` last.
- **Expecting a pattern to match `HostName`.** `Host lab*` matches the name typed, so an alias such as `two` does not get its options even if its `HostName` is `lab2`.
- **Many keys in the agent and no `IdentitiesOnly`.** Every key is offered in turn, and a server with `MaxAuthTries 6` can close the connection before the right one; name the key with `IdentityFile` and set `IdentitiesOnly yes`.
- **A config file writable by others.** `ssh` stops with `Bad owner or permissions on ~/.ssh/config`; make it 600, or 644.
- **An agent left running after logout.** Its keys stay unlocked until the machine stops; `ssh-agent -k`, or `ssh-add -t` lifetimes, end that.
- **A script that expects your agent.** A `cron` job has no `SSH_AUTH_SOCK`; give it a key of its own, limited in `authorized_keys`, or an agent on a path made with `ssh-agent -a`.
```

```quiz
id: ac-sock
question: "In one terminal you ran `eval \"$(ssh-agent)\"` and `ssh-add`. In a second terminal, `ssh-add -l` says it cannot connect to an agent. Why?"
options:
  - text: "The second shell has no `SSH_AUTH_SOCK`, which only the first shell set"
    correct: true
  - "The agent allows one connection at a time"
  - "The second terminal needs the passphrase typed again first"
  - "The agent only answers the process that started it"
explain: "The agent is found through the variable, which `eval` set in the first shell alone; setting it in the second to the same path would work."
```

```quiz
id: ac-forward-risk
question: "You log in to a server with `ssh -A` and stay logged in. What can root on that server do?"
options:
  - text: "Use your agent through the forwarded socket, and log in wherever your key does, while your session lasts"
    correct: true
  - "Copy your private key out of the agent"
  - "Nothing: the socket is yours and mode 600"
  - "Read your passphrase"
explain: "The agent signs for whoever reaches the socket, and root can reach any socket; the key itself never leaves the agent, which limits the harm to the session's time."
```

```quiz
id: ac-first-wins
question: "`~/.ssh/config` has `Host *` with `User admin` first, then `Host db1` with `User kim`. Which user does `ssh db1` log in as?"
options:
  - text: "`admin`, the first value found"
    correct: true
  - "`kim`, the more specific block"
  - "Your own user name"
  - "Neither: `ssh` stops on the conflict"
explain: "Each option takes the first value found, in file order; put `Host *` last."
```

```quiz
id: ac-pattern
question: "A block is `Host web*` with `User deploy`. Another is `Host shop` with `HostName web3`. Which user does `ssh shop` log in as?"
options:
  - text: "Your own user name, since `web*` is matched against `shop`, the name typed"
    correct: true
  - "`deploy`, since the host name is `web3`"
  - "`shop`"
  - "`root`"
explain: "`Host` patterns match the name on the command line; `Match host` would test the `HostName`."
```

```quiz
id: ac-lifetime
question: "What does `ssh-add -t 1h` do?"
options:
  - text: "Loads the default keys, and the agent forgets them after an hour"
    correct: true
  - "Keeps the agent running for an hour"
  - "Lets `ssh` log in for an hour, then asks for the passphrase on every login"
  - "Lists the keys loaded in the last hour"
explain: "A lifetime belongs to each key the agent holds; when it runs out, the key is removed and must be added again."
```

```quiz
id: ac-g
question: "Which command prints the user, host name and key files `ssh` would use for `db1`, after every config file, without connecting?"
options:
  - text: "`ssh -G db1`"
    correct: true
  - "`ssh -v db1`"
  - "`ssh -T db1`"
  - "`ssh -Q db1`"
explain: "`-G` evaluates the configuration for the host and prints it; `-v` connects, `-T` turns off the terminal, and `-Q` lists supported algorithms."
```

```quiz
id: ac-identitiesonly
question: "An agent holds eight keys, and a server allows six attempts. What does `IdentitiesOnly yes` with `IdentityFile ~/.ssh/db_key` change?"
options:
  - text: "Only `db_key` is offered, even though the agent holds others"
    correct: true
  - "The agent is not used"
  - "Only keys in the agent are offered"
  - "The server allows more attempts"
explain: "The agent can still make the signature for `db_key`; it just does not offer its seven other keys first."
```

```quiz
id: ac-addkeys
question: "With `AddKeysToAgent yes` and an agent running, you type a key's passphrase for a login. What happens on the next login?"
options:
  - text: "No passphrase is asked: the first login gave the key to the agent"
    correct: true
  - "The passphrase is asked again, since the agent only holds keys given with `ssh-add`"
  - "The passphrase is written to `~/.ssh/config`"
  - "`ssh` starts a new agent"
explain: "`AddKeysToAgent` adds a key to a running agent when it is first used; it does not start one."
```

```task
id: ac-config
title: A short name for kim
goal: |
  On `lab1`, your key `~/.ssh/kim_ed25519`, not one of the default files, is installed for `kim` on `lab1`. Add a block to `~/.ssh/config` so that `ssh kimhere` logs in to `lab1` as `kim` with that key, and no option on the command line is needed.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/ssh-lab; su - learner -c "ssh-keygen -q -t ed25519 -N \"\" -C kim-key -f ~/.ssh/kim_ed25519"; install -d -m 700 -o kim -g kim /home/kim/.ssh; cp /home/learner/.ssh/kim_ed25519.pub /home/kim/.ssh/authorized_keys; chown kim:kim /home/kim/.ssh/authorized_keys; chmod 600 /home/kim/.ssh/authorized_keys' >/dev/null 2>&1
hints:
  - '`Host kimhere`, then `HostName`, `User` and `IdentityFile` lines under it.'
  - '`ssh -G kimhere` shows what the block gives the name.'
  - '`ssh -o BatchMode=yes kimhere id -un` should print `kim`.'
checks:
  - name: kimhere is lab1
    run: |
      lab run 'su learner -c "cd && ssh -G kimhere" 2>/dev/null | sed -n "s/^hostname //p"'
    expect: "lab1"
  - name: kimhere logs in as kim
    run: |
      lab run 'su learner -c "cd && ssh -G kimhere" 2>/dev/null | sed -n "s/^user //p"'
    expect: "kim"
  - name: ssh kimhere logs in with the key
    run: |
      lab run 'su learner -c "cd && ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new kimhere id -un" 2>/dev/null'
    expect: "kim"
solution: |
  lab
  cat >> ~/.ssh/config <<'EOF'
  Host kimhere
      HostName lab1
      User kim
      IdentityFile ~/.ssh/kim_ed25519
  EOF
```

```task
id: ac-agent
title: An agent for a script
goal: |
  On `lab1`, your key `~/.ssh/id_ed25519` has the passphrase `Key-pass-26` and is installed for `kim` on `lab1`. A script will log in with `SSH_AUTH_SOCK=/home/learner/.ssh/agent.sock`. Start an agent that listens there, and load the key into it, so that the script's `ssh kim@lab1` needs no passphrase. The key keeps its passphrase.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/ssh-lab; su - learner -c "ssh-keygen -q -t ed25519 -N Key-pass-26 -f ~/.ssh/id_ed25519"; install -d -m 700 -o kim -g kim /home/kim/.ssh; cp /home/learner/.ssh/id_ed25519.pub /home/kim/.ssh/authorized_keys; chown kim:kim /home/kim/.ssh/authorized_keys; chmod 600 /home/kim/.ssh/authorized_keys' >/dev/null 2>&1
hints:
  - '`ssh-agent -a PATH` listens on PATH; run it with `eval "$(…)"` to set the variables in your shell too.'
  - '`ssh-add ~/.ssh/id_ed25519` asks for the passphrase and loads the key into the agent `SSH_AUTH_SOCK` names.'
  - '`SSH_AUTH_SOCK=/home/learner/.ssh/agent.sock ssh-add -l` shows what the script will find.'
checks:
  - name: the agent at agent.sock holds the key
    run: |
      lab run 'a=$(su learner -c "cd && SSH_AUTH_SOCK=/home/learner/.ssh/agent.sock ssh-add -l" 2>/dev/null | cut -d" " -f2); b=$(ssh-keygen -l -f /home/learner/.ssh/id_ed25519.pub | cut -d" " -f2); [ -n "$a" ] && [ "$a" = "$b" ] && echo loaded'
    expect: "loaded"
  - name: ssh kim@lab1 logs in through it
    run: |
      lab run 'su learner -c "cd && SSH_AUTH_SOCK=/home/learner/.ssh/agent.sock ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new kim@lab1 id -un" 2>/dev/null'
    expect: "kim"
  - name: the key still has its passphrase
    run: |
      lab run 'ssh-keygen -y -P "" -f /home/learner/.ssh/id_ed25519 >/dev/null 2>&1 || echo protected'
    expect: "protected"
solution: |
  lab
  eval "$(ssh-agent -a ~/.ssh/agent.sock)"
  echo Key-pass-26 | setsid -w ssh-add ~/.ssh/id_ed25519
```

```task
id: ac-forward
title: Forwarding to one host only
goal: |
  On `lab1`, an agent at `/home/learner/.ssh/agent.sock` holds your key, which is installed for `kim` and for `alex` on `lab1`. Add a block to `~/.ssh/config` so that `ssh alexhere` logs in to `lab1` as `alex` and forwards the agent; `ssh kim@lab1`, and every other name, still does not forward it.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/ssh-lab; su - learner -c "ssh-keygen -q -t ed25519 -N \"\" -f ~/.ssh/id_ed25519"; systemctl stop lab-agent 2>/dev/null; rm -f /home/learner/.ssh/agent.sock; systemd-run -q --uid=learner --unit=lab-agent ssh-agent -D -a /home/learner/.ssh/agent.sock; i=0; until [ -S /home/learner/.ssh/agent.sock ] || [ $i -ge 50 ]; do i=$((i + 1)); sleep 0.1; done; su - learner -c "SSH_AUTH_SOCK=/home/learner/.ssh/agent.sock ssh-add -q"; for u in kim alex; do install -d -m 700 -o $u -g $u /home/$u/.ssh; cp /home/learner/.ssh/id_ed25519.pub /home/$u/.ssh/authorized_keys; chown $u:$u /home/$u/.ssh/authorized_keys; chmod 600 /home/$u/.ssh/authorized_keys; done' >/dev/null 2>&1
hints:
  - '`Host alexhere`, with `HostName lab1`, `User alex` and `ForwardAgent yes`.'
  - 'Leave `ForwardAgent` out of `Host *`: it is off by default.'
  - 'Through `alexhere`, `ssh-add -l` on the far side lists your key.'
checks:
  - name: alexhere logs in as alex
    run: |
      lab run 'su learner -c "cd && ssh -G alexhere" 2>/dev/null | sed -n "s/^user //p"'
    expect: "alex"
  - name: alexhere forwards the agent
    run: |
      lab run 'su learner -c "cd && SSH_AUTH_SOCK=/home/learner/.ssh/agent.sock ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new alexhere ssh-add -l" 2>/dev/null | grep -c "(ED25519)"'
    expect: "1"
  - name: kim@lab1 does not
    run: |
      lab run 'su learner -c "cd && SSH_AUTH_SOCK=/home/learner/.ssh/agent.sock ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new kim@lab1 ssh-add -l" 2>&1 | grep -o "Could not open a connection to your authentication agent"'
    expect: "Could not open a connection to your authentication agent"
solution: |
  lab
  cat >> ~/.ssh/config <<'EOF'
  Host alexhere
      HostName lab1
      User alex
      ForwardAgent yes
  EOF
```
