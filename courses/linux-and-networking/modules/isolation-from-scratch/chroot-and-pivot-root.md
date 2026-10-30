---
id: chroot-and-pivot-root
title: "chroot and pivot_root"
summary: "A container's files are a folder on the host that its processes see as /. Build one from busybox, enter it with chroot, give a dynamic program the libraries it needs, break out of a chroot as root, and then do what container runtimes do: make the folder the root mount with pivot_root, in a mount namespace of its own, and unmount the old root so there is nothing to break out to."
minutes: 40
objectives:
  - Read a process's root directory in `/proc/PID/root`, and build a root filesystem from `busybox` and copied libraries
  - Run a program in a root filesystem with `chroot`, and say why `chroot` is not a security boundary
  - Make a folder the root mount with `pivot_root` in a new mount namespace, and unmount the old root
  - Tell from inside whether a process is in a chroot, with `ischroot` and `/proc/self/mountinfo`
sources:
  - title: "chroot(2)"
    url: https://man7.org/linux/man-pages/man2/chroot.2.html
  - title: "chroot(1)"
    url: https://man7.org/linux/man-pages/man1/chroot.1.html
  - title: "pivot_root(2)"
    url: https://man7.org/linux/man-pages/man2/pivot_root.2.html
  - title: "pivot_root(8)"
    url: https://man7.org/linux/man-pages/man8/pivot_root.8.html
  - title: "ischroot(1)"
    url: https://manpages.debian.org/unstable/debianutils/ischroot.1.en.html
  - title: "busybox(1)"
    url: https://manpages.debian.org/unstable/busybox/busybox.1.en.html
resources:
  - title: "BusyBox"
    url: https://busybox.net/
    kind: tool
    note: "One static program with 276 small Unix commands in it, made for systems with no room for the full ones."
  - title: "Containers from scratch, by Eric Chiang"
    url: https://ericchiang.github.io/post/containers-from-scratch/
    kind: article
    note: "A root filesystem, chroot, namespaces and cgroups, put together by hand in Go."
---

## A root of its own

Every process has a **root directory**: the folder a path that starts with `/` is looked up from. For nearly every process it is the real `/`, and `/proc/PID/root` is a link to it:

```console runnable
$ ls -l /proc/$$/root
lrwxrwxrwx 1 learner learner 0 Oct 29 22:12 /proc/450073/root -> /
```

**`chroot`**, "change root", sets it to another folder for a process and everything it starts. chroot(2):

```text
chroot() changes the root directory of the calling process to that
specified in path.  This directory will be used for pathnames
beginning with /.  The root directory is inherited by all children
of the calling process.

Only a privileged process (Linux: one with the CAP_SYS_CHROOT
capability in its user namespace) may call chroot().
```

The folder needs whatever the program in it will look for: the program itself, the libraries it loads, the files it reads. That is a **root filesystem**, and a container image is one, packed up.

## A root filesystem from busybox

**BusyBox** is one program with hundreds of small commands in it, `sh`, `ls`, `cat`, `mount` and the rest, that picks which one to be from the name it is run under. The `busybox-static` package's copy is **statically linked**: it carries every piece of library code it uses, and loads nothing. `static-sh` is another name for it, a shell that needs no libraries, for when a system's libraries are broken:

```console runnable
$ ldd /usr/bin/busybox
	not a dynamic executable
$ ls -l /usr/bin/static-sh
lrwxrwxrwx 1 root root 7 Jan 14  2026 /usr/bin/static-sh -> busybox
$ busybox --list | wc -l
276
```

A folder with `busybox` in `bin` is a root filesystem already. **`busybox --install -s /bin`** makes a link in `/bin` for every command it has, so `/bin/ls` runs `busybox` as `ls`; run under `chroot`, the `/bin` it means is the new one:

```console runnable
$ mkdir -p rootfs/bin rootfs/etc rootfs/proc rootfs/tmp
$ cp /usr/bin/busybox rootfs/bin/
$ sudo chroot rootfs /bin/busybox --install -s /bin
$ ls rootfs/bin | wc -l
276
$ ls -l rootfs/bin/sh
lrwxrwxrwx 1 root root 12 Oct 29 22:12 rootfs/bin/sh -> /bin/busybox
$ echo inside > rootfs/etc/hostname
```

## Entering it: chroot

**`chroot DIR COMMAND`** runs COMMAND with DIR as its root:

```console runnable
$ sudo chroot rootfs /bin/sh -c 'ls /; cat /etc/hostname; id'
bin   etc   proc  tmp
inside
uid=0 gid=0 groups=0
$ sudo sh -c 'chroot rootfs /bin/sleep 300 & sleep 0.5; readlink /proc/$!/root; kill $!'
/home/learner/rootfs
```

Inside, `/` is `rootfs`, and `/etc/hostname` is the file you wrote. From outside, the root link of the `sleep` points at the folder. Nothing else changed:

```console runnable
$ sudo chroot rootfs /bin/hostname
node1
$ sudo chroot rootfs /bin/sh -c 'mount -t proc proc /proc; ps -o pid,comm | head -n 4; umount /proc'
PID   COMMAND
    1 docker-init
    7 sandbox-dockerd
 6544 dockerd
```

The host name is the node's, whatever `/etc/hostname` says, and `ps` sees every process on the node: the same hostname, processes, network and users as before, and the same root user. `chroot` changes how paths are looked up and nothing more.

`ischroot`, from debianutils, answers the question from inside: exit status 0 in a chroot, 1 outside, 2 when it cannot tell. It reads `/proc/1/root`, so it needs `/proc`:

```console runnable
$ ischroot; echo $?
1
```

## A program needs its libraries

Most programs are not static. Copy `bash` in and run it:

```console runnable
$ cp /usr/bin/bash rootfs/bin/
$ sudo chroot rootfs /bin/bash
chroot: failed to run command ‘/bin/bash’: No such file or directory
```

`/bin/bash` is there. The file that is not is the one the kernel runs first: a dynamic program names a **loader**, `ld-linux`, which loads the libraries it needs and then starts it. **`ldd`** lists the loader and the libraries:

```console runnable
$ ldd /usr/bin/bash
	linux-vdso.so.1 (0x0000ffffadcf5000)
	libtinfo.so.6 => /usr/lib/aarch64-linux-gnu/libtinfo.so.6 (0x0000ffffadab0000)
	libc.so.6 => /usr/lib/aarch64-linux-gnu/libc.so.6 (0x0000ffffad8e0000)
	/lib/ld-linux-aarch64.so.1 (0x0000ffffadcb0000)
```

`linux-vdso.so.1` is a library the kernel maps into every process, with no file behind it. The rest are files to copy, to the same paths. **`grep -o '/[^ ]*'`** picks the paths out, and **`cp --parents`** makes the folders on the way:

```console runnable
$ for f in $(ldd /usr/bin/bash | grep -o '/[^ ]*'); do cp --parents $f rootfs; done
$ find rootfs -name '*.so*'
rootfs/lib/ld-linux-aarch64.so.1
rootfs/usr/lib/aarch64-linux-gnu/libc.so.6
rootfs/usr/lib/aarch64-linux-gnu/libtinfo.so.6
$ sudo chroot rootfs /bin/bash -c 'echo $BASH_VERSION'
5.3.9(1)-release
```

On x86-64 the names differ, `/lib64/ld-linux-x86-64.so.2` and `/usr/lib/x86_64-linux-gnu`, and the same loop copies them. With the loader and `libc` in place, `ischroot` runs inside too, and with `/proc` mounted it can tell:

```console runnable
$ cp /usr/bin/ischroot rootfs/bin/
$ sudo chroot rootfs /bin/sh -c 'mount -t proc proc /proc; ischroot; echo $?; umount /proc'
0
```

## chroot is not a wall

chroot(2) is plain about it:

```text
This call changes an ingredient in the pathname resolution process
and does nothing else.  In particular, it is not intended to be
used for any kind of security purpose, neither to fully sandbox a
process nor to restrict filesystem system calls.
```

and gives the way out for root:

```text
This call does not change the current working directory, so that
after the call '.' can be outside the tree rooted at '/'.  In
particular, the superuser can escape from a "chroot jail" by
doing:

    mkdir foo;
    chroot foo;
    cd ..;
```

`chroot` only stops `..` at the root directory. A root process chroots again, into a folder below, without moving into it: now its working directory is outside its root, so `..` is never stopped, and it climbs to the real `/` and chroots there. Here it is in C, compiled with **`-static`** so that it needs nothing in `rootfs`:

```sh runnable
cat > escape.c <<'EOF'
/* escape: leave a chroot, as root, by chrooting deeper without moving into it */
#include <stdio.h>
#include <sys/stat.h>
#include <unistd.h>

int main(void)
{
    mkdir("deeper", 0755);
    if (chroot("deeper") == -1) {
        perror("chroot");
        return 1;
    }
    for (int i = 0; i < 64; i++)
        chdir("..");
    chroot(".");
    execl("/bin/sh", "sh", "-c", "cat /etc/hostname; ls /home", (char *)NULL);
    perror("execl");
    return 1;
}
EOF
```

```console runnable
$ gcc -static -Wall -o escape escape.c
$ cp escape rootfs/
$ sudo chroot rootfs /escape
node1
learner
```

It is out: `/etc/hostname` is the node's again, and `/home` is there. The node's files were never gone, only out of reach of paths, while every mount of the node stayed in place under `rootfs`'s feet.

## pivot_root: change the mount, not the path

A container runtime does not chroot. It changes the **root mount** of a mount namespace of the container's own, with **`pivot_root`**, then unmounts the old root, so the node's files are not out of reach but gone from that namespace. pivot_root(2):

```text
pivot_root() changes the root mount in the mount namespace of the
calling process.  More precisely, it moves the root mount to the
directory put_old and makes new_root the new root mount.  The
calling process must have the CAP_SYS_ADMIN capability in the user
namespace that owns the caller's mount namespace.
```

It has rules, and the first try breaks one:

```console runnable
$ sudo unshare --mount sh -c 'cd rootfs && pivot_root . .'
pivot_root: failed to change root from `.' to `.': Device or resource busy
```

```text
•  new_root and put_old must not be on the same mount as the
   current root.

•  put_old must be at or underneath new_root; that is, adding some
   nonnegative number of "/.." suffixes to the pathname pointed to
   by put_old must yield the same directory as new_root.

•  new_root must be a path to a mount point, but can't be "/".  A
   path that is not already a mount point can be converted into
   one by bind mounting the path onto itself.
```

`rootfs` is a folder on the node's root mount. **`mount --bind rootfs rootfs`** mounts it on itself, which makes it a mount of its own. A script that does that and pivots, keeping the old root at `/old`:

```sh runnable
cat > pivot.sh <<'EOF'
# pivot.sh: run a command in rootfs, with rootfs as the root mount
set -e
mount --bind rootfs rootfs
cd rootfs
mkdir -p old
pivot_root . old
cd /
exec /bin/sh -c "$1"
EOF
```

`unshare --mount` gives it a mount namespace of its own, so nothing it mounts or unmounts touches the node. After `pivot_root`, `/old` is the node's old root, still mounted; **`umount -l`**, a lazy unmount, takes it off even while it is busy:

```console runnable
$ sudo unshare --mount sh pivot.sh 'ls /old | head -n 3; cat /etc/hostname; umount -l /old; ls /old; rmdir /old; ls /'
bin
boot
dev
inside
bin     deeper  escape  etc     lib     proc    tmp     usr
```

The first `ls` sees the node's files under `/old`; after the unmount, `/old` is an empty folder, and the namespace has no path to the node's files left. `deeper` is the folder `escape` made, and `lib` and `usr` hold the libraries for `bash`. Try the way out:

```console runnable
$ sudo unshare --mount sh pivot.sh 'umount -l /old; /escape'
inside
ls: /home: No such file or directory
```

`escape` climbs to the top, and the top is `rootfs`. **`/proc/self/mountinfo`** lists a namespace's mounts, mount point in the fifth field; it tells the three cases apart:

```console runnable
$ sudo chroot rootfs /bin/sh -c 'mount -t proc proc /proc && awk "{print \$5}" /proc/self/mountinfo; umount /proc'
/proc
$ sudo unshare --mount sh pivot.sh 'mount -t proc proc /proc; awk "{print \$5}" /proc/self/mountinfo | wc -l'
19
$ sudo unshare --mount sh pivot.sh 'umount -l /old; mount -t proc proc /proc; awk "{print \$5}" /proc/self/mountinfo'
/
/proc
```

- **chroot**: only `/proc`. The root directory is not a mount, so it is not in the list at all, and the node's mounts are hidden, not gone.
- **pivot_root, old root kept**: every mount of the node, under `/old`.
- **pivot_root, old root unmounted**: the new root and `/proc`, and nothing else in the namespace.

Runtimes such as `runc` skip the `old` folder. pivot_root(2) gives the trick:

```text
new_root and put_old may be the same directory.  In particular,
the following sequence allows a pivot-root operation without
needing to create and remove a temporary directory:

    chdir(new_root);
    pivot_root(".", ".");
    umount2(".", MNT_DETACH);
```

The old root lands on top of the new one, at `/`, and `umount -l .` takes it off again. The Docker course does the same with an image's files in its *Under the hood* module, in the lesson *A container from scratch*; the next lesson here adds namespaces, a cgroup and a network to it.

## Mistakes

**`chroot DIR` with no command.** It runs `$SHELL -i` inside, and the shell you log in with is not in a busybox root filesystem:

```text
chroot: failed to run command ‘/usr/bin/zsh’: No such file or directory
```

Name the shell: `chroot DIR /bin/sh`.

**Reading "No such file or directory" as a missing program.** For a program that is there, it is the loader or a library. `ldd` says which.

**Using chroot to contain root.** Root leaves a chroot with one more `chroot`, and shares everything else with the host anyway. Contain root with namespaces, a pivoted root and dropped capabilities: the bounding set without `CAP_SYS_CHROOT` and `CAP_SYS_ADMIN` stops this escape and the next.

**Leaving the old root mounted.** After `pivot_root . old`, the host's files are under `/old` for anything that looks. Unmount it.

**Pivoting with shared mounts.** pivot_root(2) refuses when the new root's parent mount, or the current root, is shared: systemd makes `/` shared, and a mount there is copied to every namespace in its peer group, the host's too. `unshare --mount` makes every mount in the new namespace private for that reason; `--propagation unchanged` keeps them shared, and then `pivot_root` fails with `Invalid argument`, and a `mount --bind` inside shows up on the host.

## Check yourself

```quiz
id: rt-loader
question: "`rootfs/bin/bash` exists, and `sudo chroot rootfs /bin/bash` prints `No such file or directory`. What is missing?"
options:
  - text: "The loader, `ld-linux`, or a library bash needs, inside `rootfs`"
    correct: true
  - "`/bin/bash` on the host"
  - "The execute bit on `rootfs/bin/bash`"
  - "A `/proc` mounted in `rootfs`"
explain: "The kernel runs the loader a dynamic program names first; `ldd /usr/bin/bash` lists the files to copy."
```

```quiz
id: rt-escape
question: "Why can a root process leave a chroot?"
options:
  - text: "It can chroot again into a folder below without moving into it; its working directory is then outside its root, and `..` climbs to the real `/`"
    correct: true
  - "Because chroot only applies to the shell, not to its children"
  - "Because `/proc` shows the real root"
  - "Because chroot needs a mount namespace to work"
explain: "chroot changes how paths are looked up and nothing else; the host's mounts are all still there."
```

```quiz
id: rt-mount
question: "`pivot_root . old` fails with `Device or resource busy`, run in `rootfs`, a plain folder on the host's root filesystem. What fixes it?"
options:
  - text: "`mount --bind rootfs rootfs` first, so that rootfs is a mount of its own"
    correct: true
  - "Running it with `sudo`"
  - "`mkdir rootfs/old` first"
  - "`umount -l /` first"
explain: "new_root must be a mount point, and not on the same mount as the current root; a bind mount on itself makes it one."
```

```quiz
id: rt-old
question: "After `pivot_root . old` in a new mount namespace, what is left to do before the container's program runs?"
options:
  - text: "Unmount `/old`, with `umount -l`, so the host's files are not reachable from the namespace"
    correct: true
  - "Nothing: pivot_root removes the old root"
  - "Run `chroot /old`"
  - "Mount the old root again read-only"
explain: "pivot_root moves the old root to put_old; it stays mounted there until it is unmounted."
```

```quiz
id: rt-ns
question: "Why does `pivot_root` run in a new mount namespace?"
options:
  - text: "It changes the root mount of the namespace it runs in: done in the host's, it would change the host's root for every process there"
    correct: true
  - "Because it needs a new PID 1"
  - "Because mount namespaces are faster"
  - "Because chroot does not work in the host's namespace"
explain: "`unshare --mount` gives the pivot, and the unmount of the old root, a namespace of their own; the host's mounts stay as they were."
```

```command
id: rt-chroot-cmd
question: "Run `/bin/sh` from the folder `jail` as its root directory, with `sudo`."
accept:
  - "sudo chroot jail /bin/sh"
  - "sudo chroot ./jail /bin/sh"
pattern: '^sudo chroot (\./)?jail/? /bin/(sh|busybox sh)$'
explain: "Without a command, chroot runs `$SHELL -i`, which a small root filesystem usually lacks."
```

## Practice

```task
id: rt-jail
title: A busybox jail
goal: |
  Build `~/lab/isolation-from-scratch/chroot-and-pivot-root/jail`, a root filesystem in which `sudo chroot jail /bin/sh` runs busybox's shell, and `ls`, `cat` and `hostname` are commands in `/bin`. Its `/etc/motd` holds the one line `jailed`.
setup: |
  d=/home/learner/lab/isolation-from-scratch/chroot-and-pivot-root; mkdir -p $d; sudo rm -rf $d/jail
hints:
  - '`/usr/bin/busybox` is static: copied to `jail/bin`, it runs with nothing else in the folder.'
  - '`sudo chroot jail /bin/busybox --install -s /bin` makes the links for every command it has.'
checks:
  - name: /etc/motd in the jail says jailed
    run: |
      j=/home/learner/lab/isolation-from-scratch/chroot-and-pivot-root/jail; [ -d $j ] && sudo chroot $j /bin/sh -c 'cat /etc/motd' 2>&1 || echo "no jail"
    expect: jailed
  - name: the jail's shell is busybox, and ls, cat and hostname are in its /bin
    run: |
      j=/home/learner/lab/isolation-from-scratch/chroot-and-pivot-root/jail; [ -d $j ] || { echo "no jail"; exit; }
      sudo chroot $j /bin/sh -c '/bin/sh --help 2>&1 | head -n 1 | cut -d" " -f1; for c in ls cat hostname; do [ -x /bin/$c ] && echo $c || echo "no /bin/$c"; done' 2>&1 | paste -sd ' '
    expect: BusyBox ls cat hostname
solution: |
  cd ~/lab/isolation-from-scratch/chroot-and-pivot-root && mkdir -p jail/bin jail/etc && cp /usr/bin/busybox jail/bin/ && sudo chroot jail /bin/busybox --install -s /bin && echo jailed > jail/etc/motd
```

```task
id: rt-grep
title: GNU grep in the jail
goal: |
  `~/lab/isolation-from-scratch/chroot-and-pivot-root/tree` is a busybox root filesystem. Make the node's `/usr/bin/grep`, GNU grep, run in it, from `/usr/bin/grep`, with everything it needs.
setup: |
  d=/home/learner/lab/isolation-from-scratch/chroot-and-pivot-root; mkdir -p $d; sudo rm -rf $d/tree; mkdir -p $d/tree/bin; cp /usr/bin/busybox $d/tree/bin/; sudo chroot $d/tree /bin/busybox --install -s /bin
hints:
  - '`ldd /usr/bin/grep` lists the loader and the libraries it loads.'
  - '`cp --parents FILE tree` copies FILE to the same path under `tree`, folders and all.'
checks:
  - name: /usr/bin/grep in the tree is GNU grep
    run: |
      t=/home/learner/lab/isolation-from-scratch/chroot-and-pivot-root/tree; [ -d $t ] && sudo chroot $t /usr/bin/grep --version 2>&1 | head -n 1 | cut -d' ' -f1-3 || echo "no tree"
    expect: grep (GNU grep)
  - name: it finds lines, with a Perl regular expression
    run: |
      t=/home/learner/lab/isolation-from-scratch/chroot-and-pivot-root/tree; [ -d $t ] && printf 'a1\nb\nc22\n' | sudo chroot $t /usr/bin/grep -cP '\d' 2>&1 || echo "no tree"
    expect: "2"
solution: |
  cd ~/lab/isolation-from-scratch/chroot-and-pivot-root && for f in /usr/bin/grep $(ldd /usr/bin/grep | grep -o '/[^ ]*'); do cp --parents $f tree; done
```

```task
id: rt-enter
title: Enter a root filesystem the way a runtime does
goal: |
  Write `~/lab/isolation-from-scratch/chroot-and-pivot-root/enter.sh`, a script whose first argument is a root filesystem folder and the rest a command: it runs the command as root in a new mount namespace whose root mount is that folder, with the old root unmounted, and leaves the node's mounts as they were. `~/lab/isolation-from-scratch/chroot-and-pivot-root/box` is a root filesystem to try it on.
setup: |
  d=/home/learner/lab/isolation-from-scratch/chroot-and-pivot-root; mkdir -p $d; rm -f $d/enter.sh; sudo rm -rf $d/box
  mkdir -p $d/box/bin $d/box/etc $d/box/proc; cp /usr/bin/busybox $d/box/bin/; sudo chroot $d/box /bin/busybox --install -s /bin; echo box > $d/box/etc/hostname
hints:
  - '`pivot_root` needs the folder to be a mount point: `mount --bind DIR DIR` makes it one.'
  - '`cd DIR && pivot_root . . && umount -l .` pivots and takes the old root off in one go.'
  - '`sudo unshare --mount sh -c ''...'' sh "$@"` runs the steps in a namespace of their own, with the arguments as `$1` and on; `shift` drops the folder before `exec "$@"`.'
checks:
  - name: the command runs in the root filesystem
    run: |
      d=/home/learner/lab/isolation-from-scratch/chroot-and-pivot-root; [ -f $d/enter.sh ] && sh $d/enter.sh $d/box /bin/cat /etc/hostname 2>&1 || echo "no enter.sh"
    expect: box
  - name: its namespace has the new root and nothing of the old
    run: |
      d=/home/learner/lab/isolation-from-scratch/chroot-and-pivot-root; [ -f $d/enter.sh ] && sh $d/enter.sh $d/box /bin/sh -c 'mount -t proc proc /proc && awk "{print \$5}" /proc/self/mountinfo; umount /proc' 2>&1 | paste -sd ' ' || echo "no enter.sh"
    expect: / /proc
  - name: the node's mounts are as they were
    run: |
      d=/home/learner/lab/isolation-from-scratch/chroot-and-pivot-root; [ -f $d/enter.sh ] || { echo "no enter.sh"; exit; }; sh $d/enter.sh $d/box /bin/true > /dev/null 2>&1
      n=$(awk -v b=$d/box '$5 == b || index($5, b "/") == 1' /proc/self/mountinfo | wc -l); [ $n = 0 ] && echo "nothing new on the node" || echo "$n mounts under box on the node"
    expect: nothing new on the node
solution: |
  printf '%s\n' 'sudo unshare --mount sh -c '"'"'mount --bind "$1" "$1" && cd "$1" && pivot_root . . && umount -l . && shift && exec "$@"'"'"' sh "$@"' > ~/lab/isolation-from-scratch/chroot-and-pivot-root/enter.sh
```
