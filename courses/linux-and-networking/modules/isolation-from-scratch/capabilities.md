---
id: capabilities
title: "Capabilities"
summary: "Root is not one power but 41. Read a process's five capability sets, decode them with capsh, give one capability to a program with setcap instead of making it setuid, take some away from root with capsh and setpriv, and hand one to an ordinary user's program through the ambient set."
minutes: 40
objectives:
  - Name the capabilities that matter most, and read a process's permitted, effective, inheritable, bounding and ambient sets
  - Give a program one capability with `setcap`, read it with `getcap`, and say what a file capability risks
  - Take capabilities from root with `capsh --drop` and `setpriv --bounding-set`, and say why the bounding set is the one that holds
  - Run an ordinary user's program with one capability through the ambient set, with `setpriv`
sources:
  - title: "capabilities(7)"
    url: https://man7.org/linux/man-pages/man7/capabilities.7.html
  - title: "capsh(1)"
    url: https://man7.org/linux/man-pages/man1/capsh.1.html
  - title: "setcap(8)"
    url: https://man7.org/linux/man-pages/man8/setcap.8.html
  - title: "getcap(8)"
    url: https://man7.org/linux/man-pages/man8/getcap.8.html
  - title: "getpcaps(8)"
    url: https://man7.org/linux/man-pages/man8/getpcaps.8.html
  - title: "setpriv(1)"
    url: https://man7.org/linux/man-pages/man1/setpriv.1.html
resources:
  - title: "Linux Capabilities: Why They Exist and How They Work, by Adrian Mouat"
    url: https://blog.container-solutions.com/linux-capabilities-why-they-exist-and-how-they-work
    kind: article
    note: "The five sets and the rules at execve, worked through with small examples."
  - title: "CAP_SYS_ADMIN: the new root, on LWN"
    url: https://lwn.net/Articles/486306/
    kind: article
    note: "Why one capability ended up guarding a third of the kernel's privileged operations."
---

## Root, in pieces

On a traditional Unix, a process with UID 0 passed every permission check and every other process passed none of them. Linux split root's power into **capabilities**. capabilities(7):

```text
Starting with Linux 2.2, Linux divides the privileges traditionally
associated with superuser into distinct units, known as capabilities,
which can be independently enabled and disabled.  Capabilities are a
per-thread attribute.
```

Each is a bit, numbered from 0. **`/proc/sys/kernel/cap_last_cap`** holds the highest number this kernel knows, and **`capsh --decode`** turns bits into names:

```console runnable
$ mkdir -p ~/lab/isolation-from-scratch/capabilities; cd ~/lab/isolation-from-scratch/capabilities

$ cat /proc/sys/kernel/cap_last_cap
40

$ capsh --decode=0000000000000400
0x0000000000000400=cap_net_bind_service
```

41 capabilities, 0 to 40. Bit 10, hexadecimal `400`, is `cap_net_bind_service`. The ones this module meets most:

| Capability | Lets a process |
| --- | --- |
| `CAP_CHOWN` | change any file's owner and group |
| `CAP_DAC_OVERRIDE` | read, write and run files whatever their mode says |
| `CAP_DAC_READ_SEARCH` | read any file and list any folder |
| `CAP_FOWNER` | do what only a file's owner may, such as `chmod` |
| `CAP_KILL` | send signals to any process |
| `CAP_SETUID`, `CAP_SETGID` | change its user and group IDs to any |
| `CAP_NET_BIND_SERVICE` | listen on a port below 1024 |
| `CAP_NET_RAW` | use raw sockets, as `ping` and `tcpdump` do |
| `CAP_NET_ADMIN` | configure interfaces, routes and the firewall |
| `CAP_SYS_CHROOT` | `chroot`, and `setns` into a mount namespace |
| `CAP_SYS_PTRACE` | trace and read the memory of any process |
| `CAP_SYS_TIME` | set the clock |
| `CAP_SYS_MODULE` | load kernel modules |
| `CAP_SYS_ADMIN` | mount, make namespaces, and a long list besides |

`DAC` is discretionary access control: the owners and modes of files. capabilities(7) marks `CAP_SYS_ADMIN` as `overloaded`: so much of the kernel checks it that holding it is close to holding root.

## A process's five sets

A process, each thread in fact, has five sets of capabilities, and `/proc/PID/status` shows them in hexadecimal:

```console runnable
$ grep Cap /proc/self/status
CapInh:	0000000000000000
CapPrm:	0000000000000000
CapEff:	0000000000000000
CapBnd:	000001ffffffffff
CapAmb:	0000000000000000

$ sudo grep Cap /proc/self/status
CapInh:	0000000000000000
CapPrm:	000001ffffffffff
CapEff:	000001ffffffffff
CapBnd:	000001ffffffffff
CapAmb:	0000000000000000
```

`000001ffffffffff` is 41 ones: every capability. The sets are these:

- **Effective**, `CapEff`: what the kernel checks. A capability counts only while it is here.
- **Permitted**, `CapPrm`: what the process may put in its effective set. Dropped from here, a capability is gone until the process runs a program that grants it again.
- **Inheritable**, `CapInh`: what may pass to a program the process runs, if the program's file allows it too.
- **Bounding**, `CapBnd`: the most the process may ever gain by running a program, setuid root included. It can only shrink.
- **Ambient**, `CapAmb`: what passes to a program that has no file capabilities of its own, as an ordinary user's programs.

You have nothing in the first three and the whole bounding set; root, through `sudo`, has everything. **`getpcaps PID`** prints a process's sets as text, `=` for none and `=ep` for all of them in the effective and permitted sets:

```console runnable
$ getpcaps $$; sudo sh -c 'getpcaps $$'
441236: =
441333: =ep
```

When a process runs a program, the kernel works out its new sets from the old ones, P, and the program file's, F. capabilities(7):

```text
P'(ambient)     = (file is privileged) ? 0 : P(ambient)

P'(permitted)   = (P(inheritable) & F(inheritable)) |
                  (F(permitted) & P(bounding)) | P'(ambient)

P'(effective)   = F(effective) ? P'(permitted) : P'(ambient)

P'(inheritable) = P(inheritable)    [i.e., unchanged]

P'(bounding)    = P(bounding)       [i.e., unchanged]
```

For root, the kernel treats every program as having all capabilities in `F(permitted)`, and so root gets its bounding set, all of it, whatever it runs. The rest of this lesson uses each line of that.

## File capabilities

A program file can carry capabilities in its extended attributes, as **file capabilities**, so that whoever runs it gets them, without being root and without the program being setuid root. **`getcap`** reads them, `-r` through a folder:

```console runnable
$ getcap -r /usr/bin /usr/sbin /usr/lib 2>/dev/null
/usr/bin/ping cap_net_raw=ep

$ ls -l /usr/bin/ping
-rwxr-xr-x 1 root root 212672 Oct 31  2025 /usr/bin/ping
```

`ping` has no setuid bit: it has `cap_net_raw` in its permitted set, `p`, with the effective flag, `e`, set, so the capability is effective as soon as it starts. **`setcap`** sets them. Give a copy of `cat` the power to read any file:

```console runnable
$ cp /usr/bin/cat rcat; ./rcat /etc/shadow
rcat: /etc/shadow: Permission denied

$ sudo setcap cap_dac_read_search+ep rcat; getcap rcat
rcat cap_dac_read_search=ep

$ ./rcat /etc/shadow | head -n 1 | cut -c1-12
root:*:20723

$ ./rcat /proc/self/status | grep -E '^Cap(Prm|Eff)'
CapPrm:	0000000000000004
CapEff:	0000000000000004
```

`rcat` ran as you, with bit 2, `cap_dac_read_search`, and nothing else: it can read every file, and write none, and kill nothing. That is less than a setuid root `cat`, and still enough for anyone on the machine to read every password hash: a file capability is as dangerous as what it grants. `cp` makes a file without it, and **`setcap -r`** removes it:

```console runnable
$ cp rcat rcat2; getcap rcat2; echo "[none]"
[none]

$ sudo setcap -r rcat; getcap rcat; echo "[none]"
[none]
```

A script cannot carry capabilities that do anything: the kernel runs its interpreter, `/usr/bin/sh` or `python3`, and the interpreter's file is the one it reads.

## Root without some of root

**`capsh`** runs a shell with sets of your choosing, and `--drop=CAPS` takes capabilities out of the bounding set, so that root keeps its UID and loses those powers. Make a file only you may read, and have root try:

```console runnable
$ echo secret > mine; chmod 600 mine; sudo cat mine
secret

$ sudo capsh --drop=cap_dac_override,cap_dac_read_search -- -c 'cat mine'; echo "status $?"
cat: mine: Permission denied
status 1
```

Root reads other users' files with `CAP_DAC_OVERRIDE`, not because its UID is 0: without it, the mode `rw-------` holds against root too. `--` hands the rest to `bash`. **`setpriv --bounding-set -CAP`** does the same for one command:

```console runnable
$ sudo setpriv --bounding-set -chown chown nobody mine; echo "status $?"
chown: changing ownership of 'mine': Operation not permitted
status 1

$ sudo setpriv --bounding-set -chown sh -c 'id -u; grep CapEff /proc/self/status'
0
CapEff:	000001fffffffffe

$ sudo setpriv --bounding-set -chown sudo chown nobody mine
chown: changing ownership of 'mine': Operation not permitted
```

UID 0, every capability but bit 0, `cap_chown`, and not even `sudo`, a setuid root program, could get it back: what is not in the bounding set no program grants again. Dropping a capability from the effective set alone would not hold that way, as the next program run would get it back. Docker's `--cap-drop` and `--cap-add` set a container's bounding set this way; a container starts with 14 of the 41.

## Some of root without root: ambient capabilities

The reverse is common too: a service that runs as an ordinary user and needs one power, a web server listening on port 80. **`/proc/sys/net/ipv4/ip_unprivileged_port_start`** is the first port that needs no capability, and it belongs to each network namespace:

```console runnable
$ cat /proc/sys/net/ipv4/ip_unprivileged_port_start; sudo unshare --net cat /proc/sys/net/ipv4/ip_unprivileged_port_start
0
1024
```

Docker sets it to 0 in its containers, the node among them, so anyone here may listen on any port. A new network namespace has the kernel's default, 1024. When root changes its UID to another user's, the kernel clears its capabilities, so `sudo` cannot simply become you and keep one:

```console runnable
$ sudo setpriv --reuid=learner --regid=learner --init-groups grep -E '^Cap(Prm|Eff)' /proc/self/status
CapPrm:	0000000000000000
CapEff:	0000000000000000
```

The **ambient** set is the way through. `setpriv` puts a capability in the inheritable set with `--inh-caps`, then in the ambient set with `--ambient-caps`, keeps it across the change of UID, and runs the program, which gets it under the first line of the rules above, `P'(ambient)`. Try a Python program that listens on port 80, as you, in a new network namespace, without it and with it:

```console runnable
$ sudo unshare --net setpriv --reuid=learner --regid=learner --init-groups python3 -c 'import socket; socket.socket().bind(("127.0.0.1", 80)); print("bound")' 2>&1 | tail -n 1
PermissionError: [Errno 13] Permission denied

$ sudo unshare --net setpriv --reuid=learner --regid=learner --init-groups --inh-caps=+net_bind_service --ambient-caps=+net_bind_service python3 -c 'import socket; socket.socket().bind(("127.0.0.1", 80)); print("bound")'
bound

$ sudo unshare --net setpriv --reuid=learner --regid=learner --init-groups --inh-caps=+net_bind_service --ambient-caps=+net_bind_service grep Cap /proc/self/status
CapInh:	0000000000000400
CapPrm:	0000000000000400
CapEff:	0000000000000400
CapBnd:	000001ffffffffff
CapAmb:	0000000000000400
```

Bit 10 alone, in four of the sets, and `python3` needed no file capability and no setuid bit. systemd's `AmbientCapabilities=` does exactly this for a service, and `CapabilityBoundingSet=` sets its bounding set; *Sandboxing services* uses both.

## Mistakes

- **Giving `CAP_SYS_ADMIN` because something needs one more power.** It is close to root. Find the narrow one in capabilities(7).
- **A file capability on a program anyone may run.** `cap_dac_read_search+ep` on a copy of `cat` lets every user read `/etc/shadow`. Treat a file capability like a setuid bit.
- **Expecting a capability to survive `cp` or a package upgrade.** It lives in the file's extended attributes, and a new file has none: set it again.
- **`setcap` on a script.** The kernel reads the interpreter's capabilities, not the script's.
- **Dropping a capability from the effective set and counting on it.** The next program run gets it back from the bounding set; drop it there.

## Check yourself

```quiz
id: cp-bnd
question: "A root shell started with `capsh --drop=cap_net_raw` runs `sudo ping -c 1 127.0.0.1`. Does `ping` get `CAP_NET_RAW`?"
options:
  - text: "No: it is not in the bounding set, and nothing run from that shell, setuid or with file capabilities, may gain it"
    correct: true
  - "Yes: `sudo` starts every program with all capabilities"
  - "Yes: `ping` has `cap_net_raw=ep` in its file"
  - "Only if the shell runs as UID 0"
explain: "`P'(permitted)` takes `F(permitted) & P(bounding)`: a capability missing from the bounding set is never granted again."
```

```quiz
id: cp-file
question: "`getcap /usr/local/bin/backup` prints `cap_dac_read_search=ep`, and the file's mode is `rwxr-xr-x`. What may any user do with it?"
options:
  - text: "Read any file on the machine, through whatever `backup` reads"
    correct: true
  - "Nothing more than before: file capabilities work only for root"
  - "Write any file"
  - "Become root"
explain: "`=ep` puts the capability in the permitted and effective sets of whoever runs it; `DAC_READ_SEARCH` bypasses read and search permission checks."
```

```quiz
id: cp-eff
question: "`/proc/1234/status` shows `CapPrm: 0000000000000400` and `CapEff: 0000000000000000`. Can process 1234 listen on port 80 right now?"
options:
  - text: "No: the kernel checks the effective set, though the process may raise the capability into it, as it is permitted"
    correct: true
  - "Yes: permitted is what the kernel checks"
  - "No, and it can never get it"
  - "Yes, because 400 is bit 10"
explain: "Effective is what counts; permitted is what a process may move into effective."
```

```quiz
id: cp-uid
question: "Why does `sudo setpriv --reuid=learner grep CapEff /proc/self/status` print all zeros?"
options:
  - text: "When a process with UID 0 changes all its UIDs to non-zero ones, the kernel clears its permitted, effective and ambient sets"
    correct: true
  - "`setpriv` drops every capability unless `--keep-caps` is given before the command name"
  - "`grep` has no file capabilities"
  - "learner's bounding set is empty"
explain: "To keep one, put it in the inheritable and ambient sets: `--inh-caps=+CAP --ambient-caps=+CAP`."
```

```quiz
id: cp-script
question: "You run `sudo setcap cap_net_bind_service+ep serve.py` on a Python script, and it still cannot listen on port 80. Why?"
options:
  - text: "The kernel runs `python3`, and reads capabilities from the interpreter's file, not the script's"
    correct: true
  - "Capabilities need a reboot to take effect"
  - "`+ep` should be `+i`"
  - "Port 80 needs `CAP_NET_ADMIN`"
explain: "Give the capability to the process instead: the ambient set, with `setpriv` or systemd's `AmbientCapabilities=`."
```

```command
id: cp-setcap-cmd
question: "Let the program `./server` listen on ports below 1024 for whoever runs it, with that one capability effective from the start."
accept:
  - "sudo setcap cap_net_bind_service+ep ./server"
  - "sudo setcap cap_net_bind_service=ep ./server"
pattern: '^sudo setcap ''?cap_net_bind_service(\+ep|=ep|\+pe|=pe)''? (\./)?server$'
explain: "`p` puts it in the file's permitted set and `e` makes it effective when the program starts; `getcap ./server` shows it."
```

## Practice

```task
id: cp-reader
title: A reader for the logs
goal: |
  Make `~/lab/isolation-from-scratch/capabilities/reader`, a copy of `cat` that can read any file for whoever runs it, with that one capability and no other. `/usr/bin/cat` stays as it is.
setup: |
  mkdir -p /home/learner/lab/isolation-from-scratch/capabilities; rm -f /home/learner/lab/isolation-from-scratch/capabilities/reader
hints:
  - 'Copy `/usr/bin/cat` first; a file capability belongs to the file it is set on.'
  - '`CAP_DAC_READ_SEARCH` bypasses read permission on files; `+ep` makes it permitted and effective from the start.'
checks:
  - name: reader has cap_dac_read_search, effective and permitted, and nothing else
    run: |
      f=/home/learner/lab/isolation-from-scratch/capabilities/reader; [ -f $f ] || { echo "no reader"; exit; }; getcap $f | awk '{print $2}'
    expect: cap_dac_read_search=ep
  - name: reader reads /etc/shadow as learner
    run: |
      /home/learner/lab/isolation-from-scratch/capabilities/reader /etc/shadow 2>/dev/null | grep -q '^root:' && echo "reads /etc/shadow" || echo "cannot read /etc/shadow"
    expect: reads /etc/shadow
  - name: /usr/bin/cat has no capabilities
    run: |
      [ -z "$(getcap /usr/bin/cat)" ] && echo "cat as it was" || echo "cat has $(getcap /usr/bin/cat)"
    expect: cat as it was
solution: |
  cd ~/lab/isolation-from-scratch/capabilities && cp /usr/bin/cat reader && sudo setcap cap_dac_read_search+ep reader
```

```task
id: cp-nochown
title: Root that cannot give files away
goal: |
  Write `~/lab/isolation-from-scratch/capabilities/nochown.sh`, a script that runs the command it is given, with its arguments, as root, without `CAP_CHOWN`: neither the command nor anything it starts may change a file's owner, `sudo` included. Root keeps every other capability.
setup: |
  mkdir -p /home/learner/lab/isolation-from-scratch/capabilities; rm -f /home/learner/lab/isolation-from-scratch/capabilities/nochown.sh
hints:
  - 'A capability out of the bounding set is out for good: no program run after may gain it.'
  - '`sudo setpriv --bounding-set -chown CMD` runs CMD as root with `CAP_CHOWN` out of it; `"$@"` is the script''s arguments.'
checks:
  - name: the command runs as root
    run: |
      f=/home/learner/lab/isolation-from-scratch/capabilities/nochown.sh; [ -f $f ] && sh $f id -u 2>&1 || echo "no nochown.sh"
    expect: "0"
  - name: neither the command nor sudo in it may change an owner
    run: |
      f=/home/learner/lab/isolation-from-scratch/capabilities/nochown.sh; [ -f $f ] || { echo "no nochown.sh"; exit; }; t=$(mktemp)
      sh $f chown nobody $t 2>/dev/null; a=$(stat -c %U $t); sh $f sudo chown nobody $t 2>/dev/null; b=$(stat -c %U $t); rm -f $t
      [ "$a $b" = "learner learner" ] && echo "no chown, sudo or not" || echo "the owner became $a, then $b"
    expect: no chown, sudo or not
  - name: root keeps its other capabilities
    run: |
      f=/home/learner/lab/isolation-from-scratch/capabilities/nochown.sh; [ -f $f ] || { echo "no nochown.sh"; exit; }; t=$(mktemp)
      sh $f sh -c "cat $t > /dev/null && kill -0 $$ && echo 'reads your files, signals your processes'" 2>&1; rm -f $t
    expect: reads your files, signals your processes
solution: |
  printf '%s\n' 'sudo setpriv --bounding-set -chown "$@"' > ~/lab/isolation-from-scratch/capabilities/nochown.sh
```

```task
id: cp-port
title: Port 80, as you
goal: |
  Write `~/lab/isolation-from-scratch/capabilities/low.sh`, a script that runs the command it is given, with its arguments, in a new network namespace whose loopback is up, as you, `learner`, with `CAP_NET_BIND_SERVICE` and no other capability, so that a program it runs may listen on port 80 there.
setup: |
  mkdir -p /home/learner/lab/isolation-from-scratch/capabilities; rm -f /home/learner/lab/isolation-from-scratch/capabilities/low.sh
hints:
  - 'In a new network namespace, ports below 1024 need `CAP_NET_BIND_SERVICE`: `sudo unshare --net` makes one.'
  - 'Root loses its capabilities when it becomes another user; `setpriv --inh-caps=+net_bind_service --ambient-caps=+net_bind_service` keeps that one through the change.'
  - '`sh -c ''ip link set lo up && exec setpriv ... "$@"'' sh "$@"` brings the loopback up first, and passes the arguments on.'
checks:
  - name: the command runs as learner, in a network of its own
    run: |
      f=/home/learner/lab/isolation-from-scratch/capabilities/low.sh; [ -f $f ] || { echo "no low.sh"; exit; }; n=$(readlink /proc/$$/ns/net)
      echo "$(sh $f id -un 2>&1) $(sh $f readlink /proc/self/ns/net 2>&1 | grep -qx "$n" && echo "in the node's network" || echo "in a network of its own")"
    expect: learner in a network of its own
  - name: the command has CAP_NET_BIND_SERVICE and no other capability
    run: |
      f=/home/learner/lab/isolation-from-scratch/capabilities/low.sh; [ -f $f ] && sh $f grep -E '^Cap(Prm|Eff|Amb)' /proc/self/status 2>&1 | awk '{print $2}' | sort -u || echo "no low.sh"
    expect: "0000000000000400"
  - name: the command listens on port 80 on 127.0.0.1, and connects to itself
    run: |
      f=/home/learner/lab/isolation-from-scratch/capabilities/low.sh; [ -f $f ] && sh $f python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 80)); s.listen(); socket.create_connection(("127.0.0.1", 80), 2); print("listening on 80")' 2>&1 | tail -n 1 || echo "no low.sh"
    expect: listening on 80
solution: |
  printf '%s\n' 'sudo unshare --net sh -c '"'"'ip link set lo up && exec setpriv --reuid=learner --regid=learner --init-groups --inh-caps=+net_bind_service --ambient-caps=+net_bind_service "$@"'"'"' sh "$@"' > ~/lab/isolation-from-scratch/capabilities/low.sh
```
