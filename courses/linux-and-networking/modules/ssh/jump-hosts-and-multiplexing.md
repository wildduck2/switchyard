---
id: jump-hosts-and-multiplexing
title: "Jump hosts and multiplexing"
summary: "`inner`, a machine only `lab2` reaches, logged in to from `lab1` with `ssh -J lab2`: the connection `lab2` makes with `-W`, the login that stays between `lab1` and `inner`, chains of jumps and `ProxyJump` in `~/.ssh/config`, then one connection shared by many sessions with `ControlMaster`, `ControlPath` and `ControlPersist`, timed, seen from the server, controlled with `ssh -O check`, `forward`, `stop` and `exit`, and the socket that has to stay private."
minutes: 40
objectives:
  - Log in to a machine behind a bastion with `ssh -J`, and say what the bastion sees and does not see
  - Say what `ssh -W` does, and how `ProxyJump` uses it
  - Keep jump hosts in `~/.ssh/config` with `ProxyJump`, for one hop or several
  - Share one connection between sessions with `ControlMaster`, `ControlPath` and `ControlPersist`
  - Check, extend and end a shared connection with `ssh -O`
sources:
  - title: "ssh(1)"
    url: https://manpages.ubuntu.com/manpages/resolute/man1/ssh.1.html
  - title: "ssh_config(5)"
    url: https://manpages.ubuntu.com/manpages/resolute/man5/ssh_config.5.html
  - title: "OpenSSH 7.3 release notes"
    url: https://www.openssh.com/txt/release-7.3
resources:
  - title: "OpenSSH Cookbook: Proxies and jump hosts"
    url: https://en.wikibooks.org/wiki/OpenSSH/Cookbook/Proxies_and_Jump_Hosts
    kind: guide
    note: "`ProxyJump`, the older `ProxyCommand` forms, and jumps through several hosts."
  - title: "OpenSSH Cookbook: Multiplexing"
    url: https://en.wikibooks.org/wiki/OpenSSH/Cookbook/Multiplexing
    kind: guide
    note: "`ControlMaster` and its sockets, and what a shared connection changes for forwards and options."
  - title: "RFC 4254: The Secure Shell (SSH) Connection Protocol"
    url: https://www.rfc-editor.org/rfc/rfc4254
    kind: spec
    note: "Channels, which carry each session, forward and `-W` connection inside one SSH connection."
---

## A machine behind another

Networks often keep their servers where the internet cannot reach them, and let people in through one machine that can, a **bastion** or **jump host**. `lab2` is one here: behind it is `inner`, on a network of `lab2`'s own. Start both machines, and give `lab2`, and so `inner`, which shares its accounts, your key:

```console runnable node=1
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/ssh-lab
```

```console runnable node=2
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/ssh-lab inner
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

$ ssh -o ConnectTimeout=3 inner true; echo $?
ssh: Could not resolve hostname inner: Temporary failure in name resolution
255

$ ssh -o ConnectTimeout=3 10.201.0.2 true; echo $?
ssh: connect to host 10.201.0.2 port 22: Connection timed out
255
```

`lab1` cannot resolve `inner`, and cannot reach its address. Logging in to `lab2` and running `ssh inner` there would work, but it needs a key on `lab2`, or your agent forwarded to it, with the risk *Agents and client config* showed.

## ssh -J

**`-J HOST`**, or **`ProxyJump`**, goes through `HOST` without logging in to a shell there:

```console runnable node=1
$ ssh -J lab2 -o StrictHostKeyChecking=accept-new inner 'hostname; echo $SSH_CONNECTION'
Warning: Permanently added 'inner' (ED25519) to the list of known hosts.
inner
10.201.0.1 39814 10.201.0.2 22
```

`inner` saw the connection come from `10.201.0.1`, `lab2`'s address on its network. `ssh -v` shows how:

```console runnable node=1
$ ssh -v -J lab2 inner true 2>&1 | grep -E 'ProxyJump|Executing proxy|channel_connect_stdio_fwd|Authenticated to'
debug1: Setting implicit ProxyCommand from ProxyJump: ssh -v -W '[%h]:%p' lab2
debug1: Executing proxy command: exec ssh -v -W '[inner]:22' lab2
Authenticated to lab2 ([10.200.2.2]:22) using "publickey".
debug1: channel_connect_stdio_fwd: inner:22
Authenticated to inner (via proxy) using "publickey".
```

1. `ssh` started a second `ssh`, to `lab2`, with **`-W '[inner]:22'`**, as its `ProxyCommand`.
2. That one logged in to `lab2`, and asked it to connect to `inner`'s port 22, and to join that connection to its own input and output.
3. The first `ssh` then spoke SSH to `inner` through it: its own key exchange, its own check of `inner`'s host key in `lab1`'s `known_hosts`, and its own login, with the key on `lab1`.

`lab2` passes bytes it cannot read, and needs no key and no agent of yours: the session with `inner` is encrypted end to end, from `lab1`. It does need `AllowTcpForwarding` on `lab2`, since a `-W` connection is a forward. `-W` on its own shows the first thing `inner`'s `sshd` sends, its version:

```console runnable node=1
$ timeout 5 ssh -W inner:22 lab2 </dev/null | head -1
SSH-2.0-OpenSSH_10.2p1 Ubuntu-2ubuntu3.7
```

`-J a,b` goes through `a`, then `b`, each hop inside the one before. In `~/.ssh/config`, `ProxyJump` names the hop for a host, and the hop's own block applies to it, its user and key among them:

```console runnable node=1
$ cat >> ~/.ssh/config <<'EOF'
> Host inner
>     ProxyJump lab2
> EOF

$ ssh -G inner | grep -E '^(hostname|proxyjump|proxycommand) '
hostname inner
proxyjump lab2

$ ssh inner hostname
inner
```

`ProxyJump none` turns a jump off for one command, and before OpenSSH 7.3 the same was written `ProxyCommand ssh -W %h:%p lab2`, which you will still find in old configurations. Files go through jumps too, with `scp -J` and `rsync -e 'ssh -J …'`, in *Copying files*.

## Sharing one connection

Every `ssh` makes a TCP connection, a key exchange and a login, which is most of the time a short command takes. **Multiplexing** lets later sessions to the same host use one connection already made, the **master**, each in a channel of its own:

- **`ControlMaster auto`** uses a master if there is one, and makes this connection one if there is not.
- **`ControlPath`** is the master's Unix socket, which later sessions connect to; `%C` is a hash of the host, port, user and jump, so each destination gets its own.
- **`ControlPersist 10m`** keeps the master in the background for ten minutes after its last session ends.

```console runnable node=1
$ cat >> ~/.ssh/config <<'EOF'
> Host lab2
>     ControlMaster auto
>     ControlPath ~/.ssh/cm-%C
>     ControlPersist 10m
> EOF

$ ssh lab2 true

$ ls ~/.ssh
cm-f976f15eae11a8b382fabab277b642088d667de5  config  id_ed25519  id_ed25519.pub  known_hosts  known_hosts.old

$ ssh -O check lab2
Master running (pid=332)
```

The first `ssh` made the master, left it running and finished; `cm-…` is its socket. Compare a session through it with one that makes its own connection, `ControlPath none`:

```console runnable node=1
$ time ssh lab2 true

real	0m0.003s
user	0m0.001s
sys	0m0.001s

$ time ssh -o ControlPath=none lab2 true

real	0m0.105s
user	0m0.007s
sys	0m0.003s
```

`real` is the time on the clock: 3 ms through the master, and about 100 ms for a connection of its own, between two machines on one host; across the internet, each new connection also waits several round trips. On the server, there is one connection however many sessions use it:

```console runnable node=1
$ ssh lab2 'ss -Htn state established "sport = :22"'
0      72     10.200.2.2:22 10.200.1.2:43264
```

That command's own session came through the master, and so does the first hop of every `ssh inner` now, since the `ssh` to `lab2` that `ProxyJump` runs reads the `lab2` block too.

## ssh -O

**`ssh -O COMMAND HOST`** talks to the master:

```console runnable node=1
$ ssh -O forward -L 2222:inner:22 lab2

$ ssh -p 2222 -o StrictHostKeyChecking=accept-new localhost hostname
Warning: Permanently added '[localhost]:2222' (ED25519) to the list of known hosts.
inner

$ ssh -O cancel -L 2222:inner:22 lab2

$ ssh -O stop lab2
Stop listening request sent.

$ ssh -O exit lab2
Control socket connect(/home/learner/.ssh/cm-f976f15eae11a8b382fabab277b642088d667de5): No such file or directory

$ ssh -O check lab2
Control socket connect(/home/learner/.ssh/cm-f976f15eae11a8b382fabab277b642088d667de5): No such file or directory
```

- **`forward`** adds a forward to the running master, and **`cancel`** removes it.
- **`stop`** stops taking new sessions, and lets the open ones finish.
- **`exit`** ends the master, and every session in it, at once; here it found no socket, since `stop` had already ended the master, which had no sessions open.
- **`check`** says whether one runs.

Three things to know about a shared connection. If the master dies, so does every session in it. Options a later session asks for, such as `-A` or `-X` or another user, do not change the master, which keeps those it was made with, so a session that needs different ones should use `-o ControlPath=none`. And anyone who can open the socket can use your connection, logged in as you, which is why it goes in `~/.ssh`, mode 700, and never in a shared folder such as `/tmp`.

```console runnable node=1
$ exit
logout
```

```console runnable node=2
$ exit
logout
```

```mistakes
- **Forwarding the agent to a bastion to reach the machines behind it.** Root on the bastion can use your keys; `ProxyJump` needs no agent and no key there.
- **Expecting a jump host to see the session.** It passes encrypted bytes; the login, the host key check and the key are all `lab1`'s and the target's.
- **Forgetting the target's host key is checked from your machine.** The first `ssh -J` to a new host asks about its key, which goes in your own `known_hosts`.
- **A bastion with `AllowTcpForwarding no`.** `-W`, and so `-J`, is a forward, and the bastion refuses it.
- **Writing `ProxyCommand ssh -W …` on a current OpenSSH.** `ProxyJump` does the same, with the hop's own config block and several hops.
- **A `ControlPath` in `/tmp` or another shared folder.** Whoever can open the socket uses your login; keep it in `~/.ssh`.
- **Adding `-A`, `-X` or another user to a session that goes through a master.** The master keeps what it was started with; use `-o ControlPath=none` for a connection of its own.
- **`ssh -O exit` with work open.** It ends every session in the master; `-O stop` lets them finish.
```

```quiz
id: jm-source
question: "You run `ssh -J bastion db1`. From which machine does `db1` see the TCP connection come?"
options:
  - text: "`bastion`, which made the connection with `-W`"
    correct: true
  - "Your machine"
  - "`db1` itself"
  - "Neither: it is a SOCKS connection"
explain: "`SSH_CONNECTION` on `db1` shows the bastion's address; the SSH session inside it is still yours, end to end."
```

```quiz
id: jm-sees
question: "What does a jump host see of a session that goes through it with `ProxyJump`?"
options:
  - text: "Encrypted bytes between you and the target, and the target's address and port"
    correct: true
  - "Your keystrokes, since it relays them"
  - "Your private key, which it uses to log in to the target"
  - "Nothing at all, not even the target's address"
explain: "The bastion makes the TCP connection and passes it on; the key exchange and the login are between your machine and the target."
```

```quiz
id: jm-w
question: "What does `ssh -W db1:22 bastion` do?"
options:
  - text: "Logs in to `bastion`, has it connect to `db1:22`, and joins that connection to the command's input and output"
    correct: true
  - "Opens a shell on `db1` as `bastion`"
  - "Listens on port 22 and forwards to `db1`"
  - "Waits until `db1` answers on port 22"
explain: "It is what `ProxyJump` runs as its `ProxyCommand`, for an outer `ssh` to speak SSH through."
```

```quiz
id: jm-chain
question: "Which option goes through `gw1`, then `gw2`, to reach `db1`?"
options:
  - text: "`ssh -J gw1,gw2 db1`"
    correct: true
  - "`ssh -J gw2,gw1 db1`"
  - "`ssh -J gw1 -J gw2 db1`"
  - "`ssh gw1 gw2 db1`"
explain: "The hops are listed in order, each reached through the one before it."
```

```quiz
id: jm-config
question: "Which `~/.ssh/config` block makes `ssh db1` go through `bastion` every time?"
options:
  - text: "`Host db1` with `ProxyJump bastion`"
    correct: true
  - "`Host bastion` with `ProxyJump db1`"
  - "`Host db1` with `HostName bastion`"
  - "`Host db1` with `ForwardAgent yes`"
explain: "`ProxyJump` names the hop for the host it is set on; `bastion`'s own block applies to the hop."
```

```quiz
id: jm-mux-why
question: "With `ControlMaster auto` and `ControlPersist 10m`, why is the second `ssh lab2 true` much faster than the first?"
options:
  - text: "It uses the master's connection: no TCP connection, key exchange or login of its own"
    correct: true
  - "The host key is cached in memory"
  - "The server keeps the shell running"
  - "The agent remembers the passphrase"
explain: "A multiplexed session is a new channel in a connection already made; on the server there is still one connection."
```

```quiz
id: jm-o
question: "Which command ends a master and every session in it?"
options:
  - text: "`ssh -O exit lab2`"
    correct: true
  - "`ssh -O stop lab2`"
  - "`ssh -O check lab2`"
  - "`ssh -O cancel lab2`"
explain: "`stop` only stops new sessions, `check` reports, and `cancel` removes a forward."
```

```quiz
id: jm-socket
question: "Why should `ControlPath` be in `~/.ssh` and not in `/tmp`?"
options:
  - text: "Anyone who can open the socket uses your connection, logged in as you"
    correct: true
  - "`/tmp` is emptied at every login"
  - "`ssh` cannot make sockets in `/tmp`"
  - "The socket holds your private key"
explain: "The master accepts sessions from whoever reaches the socket, so it needs a folder only you can enter."
```

```task
id: jm-jump
title: A jump in the config
goal: |
  On `lab1`, your key is installed for `learner` and for `kim`. Add a block to `~/.ssh/config` so that `ssh inside` logs in as `learner` to `127.0.0.1`, going through `kim@lab1` as a jump host.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/ssh-lab; su - learner -c "ssh-keygen -q -t ed25519 -N \"\" -f ~/.ssh/id_ed25519; ssh-keyscan lab1 127.0.0.1 > ~/.ssh/known_hosts 2>/dev/null"; for u in learner kim; do install -d -m 700 -o $u -g $u /home/$u/.ssh; cp /home/learner/.ssh/id_ed25519.pub /home/$u/.ssh/authorized_keys; chown $u:$u /home/$u/.ssh/authorized_keys; chmod 600 /home/$u/.ssh/authorized_keys; done' >/dev/null 2>&1
hints:
  - '`Host inside`, then `HostName 127.0.0.1`, `User learner` and `ProxyJump kim@lab1`.'
  - '`ssh -G inside | grep proxyjump` shows the hop.'
  - '`ssh inside hostname` should print `lab1`.'
checks:
  - name: inside jumps through kim@lab1
    run: |
      lab run 'su learner -c "cd && ssh -G inside" 2>/dev/null | sed -n "s/^proxyjump //p"'
    expect: "kim@lab1"
  - name: inside is learner at 127.0.0.1
    run: |
      lab run 'su learner -c "cd && ssh -G inside" 2>/dev/null | grep -E "^(user|hostname) " | sort | tr "\n" " "'
    expect: "hostname 127.0.0.1 user learner "
  - name: ssh inside logs in
    run: |
      lab run 'su learner -c "cd && ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new inside hostname" 2>/dev/null'
    expect: "lab1"
solution: |
  lab
  cat >> ~/.ssh/config <<'EOF'
  Host inside
      HostName 127.0.0.1
      User learner
      ProxyJump kim@lab1
  EOF
```

```task
id: jm-mux
title: One connection for lab1
goal: |
  On `lab1`, your key is installed for `learner`. Make every `ssh` to `lab1` share one connection: a master made by the first one, with its socket in `~/.ssh` and a name made with `%C`, kept for ten minutes after the last session.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/ssh-lab; su - learner -c "ssh-keygen -q -t ed25519 -N \"\" -f ~/.ssh/id_ed25519; cp ~/.ssh/id_ed25519.pub ~/.ssh/authorized_keys; chmod 600 ~/.ssh/authorized_keys; ssh-keyscan lab1 > ~/.ssh/known_hosts 2>/dev/null"' >/dev/null 2>&1
hints:
  - '`ControlMaster auto`, `ControlPath ~/.ssh/cm-%C` and `ControlPersist 10m`, in a `Host lab1` block.'
  - '`ssh -G lab1 | grep -i control` shows what `lab1` gets.'
  - 'After `ssh lab1 true`, `ssh -O check lab1` says `Master running`.'
checks:
  - name: lab1 gets a master, kept ten minutes
    run: |
      lab run 'su learner -c "cd && ssh -G lab1" 2>/dev/null | grep -E "^(controlmaster|controlpersist) " | sort | tr "\n" " "'
    expect: "controlmaster auto controlpersist 600 "
  - name: the socket is in ~/.ssh, named with %C
    run: |
      lab run 'su learner -c "cd && ssh -G lab1" 2>/dev/null | sed -n "s/^controlpath //p" | grep -E -c "^(~|/home/learner)/\.ssh/.*(%C|[0-9a-f]{40})"'
    expect: "1"
  - name: a login leaves a master running
    run: |
      lab run 'su learner -c "cd && ssh -o BatchMode=yes lab1 true; ssh -O check lab1" 2>&1 | grep -o "Master running"'
    expect: "Master running"
solution: |
  lab
  cat >> ~/.ssh/config <<'EOF'
  Host lab1
      ControlMaster auto
      ControlPath ~/.ssh/cm-%C
      ControlPersist 10m
  EOF
```

```task
id: jm-master
title: A master by hand
goal: |
  On `lab1`, your key is installed for `kim`. Without changing `~/.ssh/config`, start a master connection to `kim@lab1` in the background, running no command, with its socket at `~/.ssh/kim.sock`, so that `ssh -S ~/.ssh/kim.sock kim@lab1 id -un` runs through it.
setup: |
  lab stop
  lab run '/usr/local/lib/lab/ssh-lab; su - learner -c "ssh-keygen -q -t ed25519 -N \"\" -f ~/.ssh/id_ed25519; ssh-keyscan lab1 > ~/.ssh/known_hosts 2>/dev/null; rm -f ~/.ssh/config ~/.ssh/kim.sock"; install -d -m 700 -o kim -g kim /home/kim/.ssh; cp /home/learner/.ssh/id_ed25519.pub /home/kim/.ssh/authorized_keys; chown kim:kim /home/kim/.ssh/authorized_keys; chmod 600 /home/kim/.ssh/authorized_keys' >/dev/null 2>&1
hints:
  - '`-M` makes the connection a master, and `-S PATH` names its socket.'
  - '`-f -N` leaves it in the background with no command.'
  - '`ssh -S ~/.ssh/kim.sock -O check kim@lab1` asks it whether it runs.'
checks:
  - name: a master listens on kim.sock
    run: |
      lab run 'su learner -c "cd && ssh -S ~/.ssh/kim.sock -O check kim@lab1" 2>&1 | grep -o "Master running"'
    expect: "Master running"
  - name: a session runs through it
    run: |
      lab run 'su learner -c "cd && ssh -o BatchMode=yes -S ~/.ssh/kim.sock kim@lab1 id -un" 2>/dev/null'
    expect: "kim"
  - name: the config is unchanged
    run: |
      lab run '[ -e /home/learner/.ssh/config ] && echo changed || echo unchanged'
    expect: "unchanged"
solution: |
  lab
  ssh -f -N -M -S ~/.ssh/kim.sock kim@lab1
```
