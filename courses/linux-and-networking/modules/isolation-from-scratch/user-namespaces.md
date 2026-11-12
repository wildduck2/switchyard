---
id: user-namespaces
title: "User namespaces"
summary: "Be root without sudo: in a user namespace of your own, your UID is 0 and you hold every capability, over that namespace and the ones it owns, and nothing else. Read and write the ID maps, borrow a whole range of IDs from /etc/subuid with newuidmap, and see why a rootless container can do what it does."
minutes: 40
objectives:
  - Make a user namespace with `unshare --user`, and say why its first process is `nobody` until a map is written
  - Read `/proc/PID/uid_map`, and write one by hand and with `newuidmap`
  - Say what root in a user namespace can and cannot do, and why it needs the other namespaces to be its own
  - Map a range of IDs from `/etc/subuid`, and work with the files it leaves behind
sources:
  - title: "user_namespaces(7)"
    url: https://man7.org/linux/man-pages/man7/user_namespaces.7.html
  - title: "unshare(1)"
    url: https://man7.org/linux/man-pages/man1/unshare.1.html
  - title: "newuidmap(1)"
    url: https://man7.org/linux/man-pages/man1/newuidmap.1.html
  - title: "subuid(5)"
    url: https://man7.org/linux/man-pages/man5/subuid.5.html
  - title: "getsubids(1)"
    url: https://man7.org/linux/man-pages/man1/getsubids.1.html
resources:
  - title: "Namespaces in operation, part 5: User namespaces"
    url: https://lwn.net/Articles/532593/
    kind: article
    note: "How the maps, the capabilities and the ownership of the other namespaces fit together, with a program that writes the maps."
  - title: "Three bypasses of Ubuntu's unprivileged user namespace restrictions"
    url: https://www.qualys.com/2025/three-bypasses-of-Ubuntu-unprivileged-user-namespace-restrictions.txt
    kind: article
    note: "What Ubuntu's AppArmor restriction on user namespaces does from 24.04, and the error `unshare` gives under it."
---

## Root, inside

Every namespace in *Namespaces* took `sudo`, because making one takes `CAP_SYS_ADMIN`. One kind does not: any user may make a **user namespace**, and in it be root. user_namespaces(7) says what that means:

```text
User namespaces isolate security-related identifiers and attributes, in
particular, user IDs and group IDs (see credentials(7)), the root
directory, keys (see keyrings(7)), and capabilities (see
capabilities(7)).  A process's user and group IDs can be different
inside and outside a user namespace.  In particular, a process can have
a normal unprivileged user ID outside a user namespace while at the
same time having a user ID of 0 inside the namespace; in other words,
the process has full privileges for operations inside the user
namespace, but is unprivileged for operations outside the namespace.
```

This is what lets Podman, and Docker in its rootless mode, run containers for a user with no `sudo`. Start with no options at all:

```console runnable
$ mkdir -p ~/lab/isolation-from-scratch/user-namespaces; cd ~/lab/isolation-from-scratch/user-namespaces

$ unshare --user id
uid=65534(nobody) gid=65534(nogroup) groups=65534(nogroup)

$ unshare --user cat /proc/self/uid_map; echo "[end]"
[end]
```

Not root: `nobody`. A new user namespace has no IDs of its own until someone writes a **map** saying which ID inside is which ID outside, and its **`/proc/PID/uid_map`** is empty. An ID with no map is shown as the overflow ID, user_namespaces(7) says:

```text
In most such cases, an unmapped user ID is converted to the overflow
user ID (group ID); the default value for the overflow user ID (group
ID) is 65534.
```

`65534` is `nobody` in `/etc/passwd` and `nogroup` in `/etc/group`. `/proc/sys/kernel/overflowuid` holds the number.

## A map: --map-root-user

**`--map-root-user`**, or **`-r`**, makes the user namespace and writes a map from UID 0 inside to your own UID outside, and the same for the group:

```console runnable
$ unshare --user --map-root-user id
uid=0(root) gid=0(root) groups=0(root),65534(nogroup)

$ unshare -r cat /proc/self/uid_map /proc/self/gid_map /proc/self/setgroups
         0       1000          1
         0       1000          1
deny
```

A map has a line for each range, in three columns: the first ID inside, the first ID outside, in the parent namespace, and how many. `0 1000 1` maps one ID: 0 inside is 1000 outside, `learner`. Your other groups, `sudo` and `docker`, have no map, so `id` shows them as `nogroup`. **`/proc/PID/setgroups`** is `deny`: no process in here may change its list of groups, because dropping one could open a file whose mode, such as `rwx---rwx`, keeps that group alone out. The kernel insists on it before a user with no privilege may write a `gid_map`.

Root in here has every capability, all 41 bits of them:

```console runnable
$ grep CapEff /proc/self/status; unshare -r grep CapEff /proc/self/status
CapEff:	0000000000000000
CapEff:	000001ffffffffff
```

*Capabilities* reads those bits. The question is what they are good for.

## What that root can do

Files keep their owners. A file you make in here is root's inside and yours outside, which are the same thing:

```console runnable
$ unshare -r sh -c 'touch made; ls -l made'; ls -l made
-rw-r--r-- 1 root root 0 Oct 29 21:39 made
-rw-r--r-- 1 learner learner 0 Oct 29 21:39 made
```

Files that belong to the real root are owned by an ID with no map, so by `nobody`, and root in here gets no more of them than `nobody` would:

```console runnable
$ unshare -r ls -l /etc/shadow
-rw-r----- 1 nobody nogroup 625 Oct 29 16:43 /etc/shadow

$ unshare -r cat /etc/shadow
cat: /etc/shadow: Permission denied

$ unshare -r touch /etc/x
touch: cannot touch '/etc/x': Permission denied

$ unshare -r chown 1:1 made
chown: changing ownership of 'made': Invalid argument
```

`chown` to UID 1 fails with `Invalid argument`, `EINVAL`: UID 1 has no map, so there is no ID outside to give the file. The capabilities only count against what this user namespace owns, and the hostname shows what that is:

```console runnable
$ unshare -r hostname box
hostname: you must be root to change the host name

$ unshare -r --uts sh -c 'hostname box; hostname'
box
```

The first `hostname` ran in the node's UTS namespace, which the node's user namespace owns; the second in a new one, made by root in the new user namespace. user_namespaces(7):

```text
When a nonuser namespace is created, it is owned by the user namespace
in which the creating process was a member at the time of the creation
of the namespace.  Privileged operations on resources governed by the
nonuser namespace require that the process has the necessary
capabilities in the user namespace that owns the nonuser namespace.
```

`unshare` makes the user namespace first, then the others, so they belong to it. Every namespace in *Namespaces* is yours this way, with no `sudo`: a network to bring up, a PID namespace to be PID 1 of, mounts to make:

```console runnable
$ unshare -rn sh -c 'ip link set lo up; ping -c 1 -W 1 127.0.0.1 | head -n 2'
PING 127.0.0.1 (127.0.0.1) 56(84) bytes of data.
64 bytes from 127.0.0.1: icmp_seq=1 ttl=64 time=0.045 ms

$ unshare -r --pid --fork --mount-proc ps -o pid,user,comm
    PID USER     COMMAND
      1 root     ps

$ unshare -rm sh -c 'mount -t tmpfs t /mnt && findmnt -n /mnt'
/mnt t tmpfs rw,relatime,uid=1000,gid=1000

$ unshare -r mount -t tmpfs t /mnt; echo "status $?"
mount: /mnt: permission denied.
       dmesg(1) may have more information after failed mount system call.
status 32
```

The `tmpfs` mounts in a mount namespace of its own, `-m`, and not in the node's. And programs that check for the real root know they are not talking to one:

```console runnable
$ unshare -r sudo true; echo "status $?"
sudo: /etc/sudo.conf is owned by uid 65534, should be 0
sudo: /etc/sudo.conf is owned by uid 65534, should be 0
sudo: PERM_SUDOERS: setresuid(-1, 1, -1): Invalid argument
sudo: unable to open /etc/sudoers: Invalid argument
sudo: error initializing audit plugin sudoers_audit
status 1

$ unshare -r kill -0 1; echo "status $?"
kill: (1): Operation not permitted
status 1
```

`sudo` found its own configuration owned by `nobody`, and could not become UID 1 to read `sudoers`. `kill -0` sends no signal and only asks whether it may: root in here may not signal the node's PID 1. `lsns` lists the namespace as yours while it lives:

```console runnable
$ unshare -r sleep 3 & sleep 0.5; lsns -t user; wait
[1] 432380
        NS TYPE  NPROCS    PID USER    COMMAND
4026531837 user       4  13242 learner /usr/bin/bash -l
4026533919 user       1 432380 learner sleep 3
[1]+  Done                       unshare -r sleep 3
```

## Writing the map yourself

`unshare -r` writes the map from inside, before it runs the command. Another process may write it from outside, once. Start a process in a user namespace with no map, and write its `uid_map`:

```console runnable
$ unshare --user sleep 300 & P=$!
[1] 432392

$ cat /proc/$P/uid_map; echo "[end]"
[end]

$ echo '0 1000 1' > /proc/$P/uid_map; cat /proc/$P/uid_map
         0       1000          1

$ echo '0 1000 1' > /proc/$P/uid_map
bash: echo: write error: Operation not permitted

$ grep Uid /proc/$P/status; kill $P; wait $P
Uid:	1000	1000	1000	1000
[1]+  Terminated                 unshare --user sleep 300
```

The second write failed with `EPERM`, as user_namespaces(7) says it must:

```text
After the creation of a new user namespace, the uid_map file of one of
the processes in the namespace may be written to once to define the
mapping of user IDs in the new user namespace.  An attempt to write
more than once to a uid_map file in a user namespace fails with the
error EPERM.
```

`sleep` is root inside, and `/proc/PID/status`, read from outside, shows it as `1000`: the kernel shows each ID as the reader's namespace numbers it. A user with no privilege may write only one line, mapping its own UID, which is all `--map-root-user` asks for. A whole range takes `CAP_SETUID` in the parent namespace.

## A range of IDs: /etc/subuid and newuidmap

One ID is not enough for a whole system: a container's `apt` runs as `_apt`, its web server as `www-data`. **`/etc/subuid`** and **`/etc/subgid`** give each user a range of **subordinate IDs** to use in its namespaces, and **`getsubids`** prints a user's ranges:

```console runnable
$ cat /etc/subuid; getsubids learner; getsubids -g learner
learner:100000:65536
0: learner 100000 65536
0: learner 100000 65536
```

Name, first ID and count: `learner` may map 100000 to 165535. useradd(8) gives each new user the next free 65536. subuid(5):

```text
This file specifies the user IDs that ordinary users can use, with the
newuidmap command, to configure uid mapping in a user namespace.
```

**`newuidmap`** and **`newgidmap`** write the maps for you, and since writing a range takes `CAP_SETUID`, they are setuid root:

```console runnable
$ ls -l /usr/bin/newuidmap /usr/bin/newgidmap
-rwsr-xr-x 1 root root 70544 Feb  2  2026 /usr/bin/newgidmap
-rwsr-xr-x 1 root root 70536 Feb  2  2026 /usr/bin/newuidmap

$ unshare --user sleep 300 & P=$!
[1] 432464

$ newuidmap $P 0 1000 1 1 100000 65536; cat /proc/$P/uid_map
         0       1000          1
         1     100000      65536

$ kill $P; wait $P
[1]+  Terminated                 unshare --user sleep 300
```

After the PID come triples, as in the map: 0 inside is 1000, and 1 inside and the 65535 after it are 100000 and the 65535 after it. newuidmap(1) checks each range against `/etc/subuid` first. One that is not yours is refused:

```console runnable
$ unshare --user sleep 300 & P=$!
[1] 432495

$ newuidmap $P 0 1000 1 1 200000 10; echo "status $?"
newuidmap: uid range [1-11) -> [200000-200010) not allowed
status 1

$ kill $P; wait $P
[1]+  Terminated                 unshare --user sleep 300
```

**`--map-auto`** makes `unshare` run both programs with your ranges from `/etc/subuid` and `/etc/subgid`, so that with `-r` you are root and have the rest of your range besides:

```console runnable
$ unshare --map-auto --map-root-user sh -c 'cat /proc/self/uid_map; touch auto; chown 33:33 auto; ls -ln auto'; ls -ln auto
         0       1000          1
         1     100000      65535
-rw-r--r-- 1 33 33 0 Oct 29 21:39 auto
-rw-r--r-- 1 100032 100032 0 Oct 29 21:39 auto
```

UID 33, `www-data` in a container, is 1 + 32 inside, so 100000 + 32 outside: `100032`. Outside, that is no user of yours, and the file is no longer yours. A tree made this way is hard to throw away:

```console runnable
$ unshare --map-auto --map-root-user sh -c 'mkdir -p old/cache; touch old/cache/f old/notes; chown -R 33:33 old/cache; chown 100:100 old'

$ ls -ln old
total 4
drwxr-xr-x 2 100032 100032 4096 Oct 29 21:39 cache
-rw-r--r-- 1   1000   1000    0 Oct 29 21:39 notes

$ rm -rf old
rm: cannot remove 'old/cache/f': Permission denied
rm: cannot remove 'old/notes': Permission denied

$ unshare --map-auto --map-root-user rm -rf old; ls
auto  made
```

Removing a file takes write permission on its directory, and `old` and `old/cache` belong to IDs from your range. Back in the namespace that maps them, you are their root. `podman unshare` exists for this.

## Limits

**`/proc/sys/user/max_user_namespaces`** caps how many user namespaces each user may have. User namespaces nest: one made in another maps its IDs to the IDs of the one it was made in, and a process that reads its own map sees the map to its parent:

```console runnable
$ cat /proc/sys/user/max_user_namespaces
7881

$ unshare -r unshare -r cat /proc/self/uid_map
         0          0          1
```

Root in the inner namespace is root in the middle one, which is 1000 in the node.

Making a user namespace is how many kernel exploits start: it gives a user with no privilege capabilities to reach code that once only root could. **Ubuntu, from 24.04, restricts it with AppArmor**: a program may still make a user namespace, but gets no capabilities in it unless its AppArmor profile has a `userns` rule, and `kernel.apparmor_restrict_unprivileged_userns` is the switch. On an Ubuntu desktop or server, `unshare -r` fails:

```text
$ unshare -U -r -m /bin/sh
unshare: write failed /proc/self/uid_map: Operation not permitted
```

This node runs on Docker Desktop's kernel, which has no AppArmor, so the commands here work. Podman and the browsers that sandbox themselves this way come with profiles that allow it.

## Mistakes

- **Taking root in a user namespace for root on the machine.** It holds every capability over what its namespace owns, and over everything else it has your UID's rights, or `nobody`'s.
- **Changing the hostname, a network or a mount in the node's namespaces.** They belong to the node's user namespace: make new ones together with the user namespace, `unshare -r --uts`, `-rn`, `-rm`.
- **`chown` to an ID with no map.** `Invalid argument`: with `-r` only 0 is mapped. `--map-auto` maps your subordinate range.
- **Writing a map twice.** The second write fails with `Operation not permitted`; a namespace's map is set once, for its life.
- **`rm -rf` on a tree made with subordinate IDs.** Its directories belong to IDs that are not yours outside. Remove it from a namespace with the same map.

## Check yourself

```quiz
id: un-nobody
question: "`unshare --user id` prints `uid=65534(nobody)`. Why?"
options:
  - text: "The new user namespace has no map yet, and an ID with no map is shown as the overflow ID, 65534"
    correct: true
  - "unshare runs the command as the user nobody, for safety"
  - "User namespaces need sudo, and without it you get nobody"
  - "65534 is the first ID of your subordinate range"
explain: "`--map-root-user` writes a map, `0 1000 1`, and then `id` says root."
```

```quiz
id: un-map
question: "A process's `uid_map` reads `0 1000 1` and `1 100000 65536`. Which UID outside is UID 1000 inside?"
options:
  - text: "100999"
    correct: true
  - "1000"
  - "101000"
  - "None: 1000 is not mapped"
explain: "The second line starts 1 at 100000, so 1000 inside is 100000 + 999."
```

```quiz
id: un-hostname
question: "`unshare -r hostname box` fails with `you must be root to change the host name`, though `id` in the same namespace says root. What does it need?"
options:
  - text: "A UTS namespace of its own, made with the user namespace: `unshare -r --uts`"
    correct: true
  - "sudo before unshare"
  - "The `--map-auto` option, to map more IDs"
  - "`CAP_SYS_ADMIN` in its effective set, which `-r` does not give"
explain: "Root in the new user namespace holds `CAP_SYS_ADMIN` only over namespaces that user namespace owns; the node's UTS namespace belongs to the node's."
```

```quiz
id: un-shadow
question: "In `unshare -r`, `/etc/shadow` shows as owned by `nobody`, mode `rw-r-----`. Can root in there read it?"
options:
  - text: "No: its owner has no map, and root in the namespace has no capability over files outside it"
    correct: true
  - "Yes: root reads every file whatever its mode"
  - "Yes, after `chown root /etc/shadow`"
  - "Only with `--map-auto`"
explain: "`cat` fails with `Permission denied`, and `chown` would fail too."
```

```quiz
id: un-sub
question: "In `unshare --map-auto --map-root-user`, with `learner:100000:65536` in `/etc/subuid`, you `chown 33 f`. Which UID owns `f` in the node?"
options:
  - text: "100032"
    correct: true
  - "100033"
  - "33"
  - "1033"
explain: "0 inside is 1000; 1 inside is 100000, so 33 inside is 100000 + 32."
```

```command
id: un-root-cmd
question: "Run `id` as root in a new user namespace, without sudo."
accept:
  - "unshare --user --map-root-user id"
  - "unshare -r id"
pattern: '^unshare ((--user|-U) )?(--map-root-user|-r)( (--user|-U))? id$|^unshare -(Ur|rU) id$'
explain: "`--map-root-user` implies `--user`, and maps 0 inside to your own UID outside."
```

## Practice

```task
id: un-lo
title: A network of your own, with no sudo
goal: |
  Write `~/lab/isolation-from-scratch/user-namespaces/lo.sh`, a script that, run by you with no `sudo`, makes a new network namespace, brings its loopback up, prints the name of each interface that is up in it, one a line, and then prints `ok` once `127.0.0.1` answers a ping. It prints nothing else.
setup: |
  mkdir -p /home/learner/lab/isolation-from-scratch/user-namespaces; rm -f /home/learner/lab/isolation-from-scratch/user-namespaces/lo.sh
hints:
  - '`unshare -rn CMD` gives you a user namespace in which you are root, and a network namespace it owns.'
  - '`ip -br link show up` lists the interfaces that are up; `cut -d" " -f1` keeps the names.'
  - '`ping -c 1 -W 2 127.0.0.1 > /dev/null && echo ok` prints `ok` alone.'
checks:
  - name: lo.sh does not use sudo
    run: |
      f=/home/learner/lab/isolation-from-scratch/user-namespaces/lo.sh; [ -f $f ] || { echo "no lo.sh"; exit; }; grep -q sudo $f && echo "lo.sh uses sudo" || echo "no sudo"
    expect: no sudo
  - name: lo.sh prints lo, alone, and then ok
    run: |
      f=/home/learner/lab/isolation-from-scratch/user-namespaces/lo.sh; [ -f $f ] && sh $f 2>&1 || echo "no lo.sh"
    expect: |
      lo
      ok
solution: |
  printf '%s\n' "unshare -rn sh -c 'ip link set lo up && ip -br link show up | cut -d\" \" -f1 && ping -c 1 -W 2 127.0.0.1 > /dev/null && echo ok'" > ~/lab/isolation-from-scratch/user-namespaces/lo.sh
```

```task
id: un-www
title: A file for www-data
goal: |
  In `~/lab/isolation-from-scratch/user-namespaces/www`, make a file `index.html` owned by UID 33 and GID 33, `www-data`, as a container that maps your subordinate IDs sees them. In the node, its owner is then the ID that UID 33 maps to.
setup: |
  mkdir -p /home/learner/lab/isolation-from-scratch/user-namespaces; cd /home/learner/lab/isolation-from-scratch/user-namespaces && sudo rm -rf www && mkdir www
hints:
  - '`unshare --map-auto --map-root-user` maps 0 to you, and 1 onwards to your range in `/etc/subuid`.'
  - '`chown 33:33 FILE` in there gives the file to `www-data` as the namespace numbers it.'
checks:
  - name: index.html's owner and group are UID 33 and GID 33 in a namespace with your subordinate IDs
    run: |
      f=/home/learner/lab/isolation-from-scratch/user-namespaces/www/index.html; [ -f $f ] || { echo "no index.html"; exit; }
      u=$(awk -F: '$1 == "learner" {print $2 + 32; exit}' /etc/subuid); g=$(awk -F: '$1 == "learner" {print $2 + 32; exit}' /etc/subgid)
      [ "$(stat -c '%u %g' $f)" = "$u $g" ] && echo "owned by 33:33 inside" || echo "owned by $(stat -c '%u:%g' $f) in the node"
    expect: owned by 33:33 inside
solution: |
  cd ~/lab/isolation-from-scratch/user-namespaces && unshare --map-auto --map-root-user sh -c 'touch www/index.html && chown 33:33 www/index.html'
```

```task
id: un-clear
title: Clear away a container's files
goal: |
  `~/lab/isolation-from-scratch/user-namespaces/rootfs` was made in a user namespace with your subordinate IDs, and `rm -rf` refuses part of it. Remove it, all of it, without `sudo`.
setup: |
  mkdir -p /home/learner/lab/isolation-from-scratch/user-namespaces; cd /home/learner/lab/isolation-from-scratch/user-namespaces && sudo rm -rf rootfs
  unshare --map-auto --map-root-user sh -c 'mkdir -p rootfs/etc rootfs/var/cache/apt rootfs/home/app; echo box > rootfs/etc/hostname; touch rootfs/var/cache/apt/pkgcache.bin rootfs/home/app/.profile; chown -R 100:100 rootfs/var/cache/apt; chown -R 1000:1000 rootfs/home/app; chown 0:0 rootfs'
hints:
  - 'In the node, `rootfs/home/app` and `rootfs/var/cache/apt` belong to IDs from your subordinate range.'
  - 'In a namespace made with `unshare --map-auto --map-root-user`, you are root over those IDs.'
checks:
  - name: rootfs is gone
    run: |
      [ -e /home/learner/lab/isolation-from-scratch/user-namespaces/rootfs ] && echo "rootfs is still there" || echo "rootfs is gone"
    expect: rootfs is gone
solution: |
  cd ~/lab/isolation-from-scratch/user-namespaces && unshare --map-auto --map-root-user rm -rf rootfs
```
