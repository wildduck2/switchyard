---
id: file-attributes
title: File attributes
summary: "Some protections sit outside the mode, where even root's rights do not reach. Make a file immutable with chattr +i, so nobody can change, rename or delete it until the flag comes off, and make a log append-only with +a. Read the flags with lsattr, see which filesystems keep them, then store your own name=value notes on a file as extended attributes with setfattr, getfattr and attr, and keep them through copies and archives."
minutes: 35
objectives:
  - Read a file's flags with `lsattr`, and set and clear them with `chattr`
  - Say what the immutable flag `i` and the append-only flag `a` refuse, root included, and who may set them
  - Say what `i` does on a directory, and which filesystems keep the flags
  - Set, read and remove extended attributes with `setfattr`, `getfattr` and `attr`, and name their four namespaces
  - Keep extended attributes through `cp -a` and `tar --xattrs`
sources:
  - title: "chattr(1)"
    url: https://man7.org/linux/man-pages/man1/chattr.1.html
  - title: "lsattr(1)"
    url: https://man7.org/linux/man-pages/man1/lsattr.1.html
  - title: "xattr(7)"
    url: https://man7.org/linux/man-pages/man7/xattr.7.html
  - title: "setfattr(1)"
    url: https://man7.org/linux/man-pages/man1/setfattr.1.html
  - title: "getfattr(1)"
    url: https://man7.org/linux/man-pages/man1/getfattr.1.html
  - title: "attr(1)"
    url: https://man7.org/linux/man-pages/man1/attr.1.html
  - title: "LPIC-1 objective 104.5"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "ioctl_iflags(2)"
    url: https://man7.org/linux/man-pages/man2/ioctl_iflags.2.html
    kind: docs
    note: "The flags as the kernel sees them, and which filesystems honour each."
---

## Flags outside the mode

The mode says who may read, write and run a file, and root may do all of it anyway. A filesystem can also keep a set of **flags** on each file, which change what may be done to it at all. The `e2fsprogs` package, made for ext4, has the two programs: **`lsattr`** lists the flags, and **`chattr`** changes them.

```console runnable
$ mkdir -p ~/lab/users-and-permissions/file-attributes

$ cd ~/lab/users-and-permissions/file-attributes

$ printf 'port=80\n' > app.conf

$ lsattr app.conf
--------------e------- app.conf

$ lsattr -l app.conf
app.conf                     Extents
```

Each place in `lsattr`'s line is one flag, a dash when it is off. `-l` writes the names out. The only one set is **`e`**, **extents**: ext4 sets it itself on every file it stores the modern way, and you leave it alone. `~/lab` is on the node's overlay filesystem, which keeps its files on ext4 underneath, so it has ext4's flags.

## Immutable

**`chattr +i`** makes a file **immutable**. `+` sets a flag, `-` clears it. Setting `i` takes root, even on your own file:

```console runnable
$ chattr +i app.conf
chattr: Operation not permitted while setting flags on app.conf

$ sudo chattr +i app.conf

$ lsattr app.conf
----i---------e------- app.conf

$ lsattr -l app.conf
app.conf                     Immutable, Extents

$ ls -l app.conf
-rw-r--r-- 1 learner learner 8 Oct 28 04:43 app.conf
```

`ls -l` shows nothing of it: the mode still lets you write. Now try to change the file in every way:

```console runnable
$ echo x >> app.conf
bash: app.conf: Operation not permitted

$ rm -f app.conf
rm: cannot remove 'app.conf': Operation not permitted

$ mv app.conf b.conf
mv: cannot move 'app.conf' to 'b.conf': Operation not permitted

$ ln app.conf hard
ln: failed to create hard link 'hard' => 'app.conf': Operation not permitted

$ chmod 600 app.conf
chmod: changing permissions of 'app.conf': Operation not permitted

$ touch app.conf
touch: cannot touch 'app.conf': Operation not permitted
```

Nothing that changes the file, its name, its links, its mode or its times is allowed. The error is **`Operation not permitted`**, not `Permission denied`: it is not about the mode. And root is no exception:

```console runnable
$ sudo rm -f app.conf
rm: cannot remove 'app.conf': Operation not permitted

$ sudo sh -c 'echo x >> app.conf'
sh: 1: cannot create app.conf: Operation not permitted

$ cat app.conf
port=80
```

Reading still works. Root can take the flag off again, so `i` does not stop root; it stops mistakes, a script that overwrites the wrong file, a package upgrade replacing a configuration you hand-tuned, `rm -rf` in the wrong place. When `rm` says `Operation not permitted` to root, look at `lsattr` first.

```console runnable
$ sudo chattr -i app.conf; lsattr app.conf
--------------e------- app.conf
```

## Append-only

**`chattr +a`** makes a file **append-only**: it can be added to, and nothing else. That is a log's flag: a program, or an intruder, can write new lines but cannot erase old ones.

```console runnable
$ printf 'start\n' > app.log; sudo chattr +a app.log; lsattr app.log
-----a--------e------- app.log

$ echo more >> app.log; cat app.log
start
more

$ echo over > app.log
bash: app.log: Operation not permitted

$ rm app.log
rm: cannot remove 'app.log': Operation not permitted

$ truncate -s 0 app.log
truncate: cannot open 'app.log' for writing: Operation not permitted
```

`>>` opens the file for appending and works. `>` would empty it first and `truncate` would cut it, so both fail, as does `rm`. So does `sed -i`, which writes a new file and renames it over the old one: `sed: cannot rename ./sedXXXXXX: Operation not permitted`. Like `i`, setting or clearing `a` takes root:

```console runnable
$ sudo chattr -a app.log; rm app.log; ls
app.conf
```

## On a directory

On a directory, `i` freezes the list of names in it: nothing can be added, removed or renamed. The files already in it are not frozen:

```console runnable
$ mkdir box; touch box/a; sudo chattr +i box; lsattr -d box
----i---------e------- box

$ touch box/b
touch: cannot touch 'box/b': Operation not permitted

$ rm box/a
rm: cannot remove 'box/a': Operation not permitted

$ echo hi > box/a; cat box/a
hi

$ sudo chattr -i box
```

`lsattr -d` shows a directory's own flags, as `ls -d` does; without it, `lsattr` lists what is inside. **`chattr -R`** and **`lsattr -R`** work through a tree:

```console runnable
$ mkdir tree; touch tree/one tree/two; sudo chattr -R +i tree; lsattr -R tree
----i---------e------- tree/one
----i---------e------- tree/two

$ sudo chattr -R -i tree
```

### Flags you may set yourself

`i` and `a` take root, because they bind root too. Most other flags a file's owner may set. **`A`** stops the kernel from updating the file's access time when it is read:

```console runnable
$ chattr +A app.conf; lsattr -l app.conf
app.conf                     No_Atime, Extents

$ chattr -A app.conf
```

| Flag | Name | Does |
|---|---|---|
| `i` | Immutable | no change of any kind; root only |
| `a` | Append_Only | only appending; root only |
| `A` | No_Atime | reading leaves the access time alone |
| `d` | No_Dump | the old `dump` backup program skips the file |
| `e` | Extents | ext4 stores the file in extents; ext4 sets it |

`chattr(1)` lists the rest, and which filesystems honour each.

### Which filesystems keep them

The flags began on ext2 and ext4 has them all. XFS and Btrfs keep `i`, `a`, `A` and `d`, and so does `tmpfs`, the filesystem in memory that `/dev/shm` is:

```console runnable
$ lsattr -d / /home /tmp /dev/shm 2>&1
--------------e------- /
--------------e------- /home
--------------e------- /tmp
---------------------- /dev/shm

$ findmnt -no FSTYPE -T /dev/shm
tmpfs

$ touch /dev/shm/t; sudo chattr +i /dev/shm/t; lsattr /dev/shm/t; sudo chattr -i /dev/shm/t; rm /dev/shm/t
----i----------------- /dev/shm/t
```

A flag lives in the filesystem, not in the file's bytes, so a copy does not get it, and neither does an archive.

## Extended attributes

A second kind of extra data on a file is open-ended: **extended attributes**, xattrs, are `name=value` pairs, as many as the filesystem has room for. Every name has a **namespace** in front of it:

| Namespace | Who may set it | Holds |
|---|---|---|
| `user.` | anyone who may write the file | your own notes |
| `trusted.` | root only | data for programs run as root |
| `security.` | the kernel and root | capabilities, SELinux and AppArmor labels |
| `system.` | the kernel, and `setfacl` | ACLs |

The `attr` package's **`setfattr`** sets one, and **`getfattr`** reads them. `-n` names the attribute and `-v` gives its value:

```console runnable
$ setfattr -n user.comment -v 'from the build' app.conf

$ getfattr app.conf
# file: app.conf
user.comment

$ getfattr -d app.conf
# file: app.conf
user.comment="from the build"

$ getfattr -n user.comment --only-values app.conf; echo
from the build
```

Plain `getfattr` lists the names; `-d`, dump, adds the values; `-n` reads one; `--only-values` prints the bare value with no newline, which the `echo` adds. A name with no namespace is refused, and `trusted.` is root's:

```console runnable
$ setfattr -n comment -v x app.conf
setfattr: app.conf: Operation not supported

$ setfattr -n trusted.x -v x app.conf
setfattr: app.conf: Operation not permitted
```

### The ones the system keeps

`getfattr` shows `user.` names unless told otherwise. `-m -` matches every name. Give the file an ACL from the last lesson and look again:

```console runnable
$ setfacl -m u:www-data:r app.conf; getfattr -d -m - app.conf
# file: app.conf
system.posix_acl_access=0sAgAAAAEABgD/////AgAEACEAAAAEAAQA/////xAABAD/////IAAEAP////8=
user.comment="from the build"

```

The ACL is the attribute `system.posix_acl_access`, in binary; `0s` means the value is shown in base64. `ping` holds another:

```console runnable
$ ls -l /usr/bin/ping
-rwxr-xr-x 1 root root 212672 Oct 31  2025 /usr/bin/ping

$ getfattr -m - -d --absolute-names /usr/bin/ping
# file: /usr/bin/ping
security.capability=0sAQAAAgAgAAAAAAAAAAAAAAAAAAA=

```

`ping` needs to send raw network packets, which takes root. It is not setuid, as it once was; instead `security.capability` grants it that one right, a **capability**, whoever runs it. That is the *Special bits* lesson's lesson carried further: give a program only the power it needs.

### attr

**`attr`** is an older program for the same thing. It works in the `user.` namespace unless told otherwise, so its names have no prefix: `-l` lists, `-g` gets, `-s` with `-V` sets, and `-r` removes.

```console runnable
$ attr -l app.conf
Attribute "comment" has a 14 byte value for app.conf

$ attr -g comment app.conf
Attribute "comment" had a 14 byte value for app.conf:
from the build

$ attr -s owner -V ops app.conf
Attribute "owner" set to a 3 byte value for app.conf:
ops

$ attr -r owner app.conf
```

### Copies and archives

```console runnable
$ cp app.conf c1.conf; getfattr -d c1.conf; echo "status $?"
status 0

$ cp -a app.conf c2.conf; getfattr -d c2.conf
# file: c2.conf
user.comment="from the build"

$ tar cf x.tar c2.conf; mkdir o; tar xf x.tar -C o; getfattr -d o/c2.conf; echo "status $?"
status 0

$ tar --xattrs -cf x2.tar c2.conf; mkdir o2; tar --xattrs -xf x2.tar -C o2; getfattr -d o2/c2.conf
# file: o2/c2.conf
user.comment="from the build"

```

A plain `cp` dropped the attribute, and `getfattr` printed nothing at all. `cp -a` kept it; so does `cp --preserve=xattr`. `tar` keeps them only with **`--xattrs`**, both ways. **`setfattr -x`** removes one:

```console runnable
$ setfattr -x user.comment app.conf; getfattr -d app.conf; echo "status $?"
status 0
```

## The commands

| Command | Does |
|---|---|
| `lsattr FILE`, `lsattr -l FILE` | a file's flags, as letters or as names |
| `lsattr -d DIR`, `lsattr -R DIR` | a directory's own flags; a whole tree |
| `sudo chattr +i FILE`, `sudo chattr -i FILE` | make a file immutable; undo it |
| `sudo chattr +a FILE` | make a file append-only |
| `chattr -R +FLAG DIR` | a whole tree |
| `setfattr -n user.NAME -v VALUE FILE` | set an extended attribute |
| `setfattr -x user.NAME FILE` | remove one |
| `getfattr FILE`, `getfattr -d FILE` | the `user.` names; names and values |
| `getfattr -d -m - FILE` | every namespace |
| `getfattr -n NAME --only-values FILE` | one value, bare |
| `attr -l`, `attr -g NAME`, `attr -s NAME -V VALUE`, `attr -r NAME` | the same, in `user.` |
| `cp -a`, `tar --xattrs` | copy and archive with the attributes |

```quiz
id: fa-root-rm
question: "Root runs  rm -f notes.txt  and gets  Operation not permitted . notes.txt is  -rw-r--r-- . What is the likely cause?"
options:
  - "The directory is not writable by root"
  - text: "The file has the immutable flag; lsattr notes.txt will show an i"
    correct: true
  - "Root needs -r to remove a file"
  - "The file is open in another program"
explanation: "The mode never stops root. The immutable flag stops everyone, root included, until root clears it with chattr -i. The error is Operation not permitted, not Permission denied."
```

```quiz
id: fa-append
question: "app.log has the append-only flag. Which of these works?"
options:
  - "echo line > app.log"
  - text: "echo line >> app.log"
    correct: true
  - "sed -i 's/a/b/' app.log"
  - "truncate -s 0 app.log"
explanation: "Only opening for appending is allowed. > and truncate would cut the file, and sed -i replaces it with a new file by renaming, which append-only refuses too."
```

```quiz
id: fa-dir
question: "A directory has the immutable flag. Which of these still works?"
options:
  - "Making a new file in it"
  - "Deleting a file in it"
  - "Renaming a file in it"
  - text: "Changing what is in a file already in it"
    correct: true
explanation: "On a directory, i freezes its list of names. The files themselves have their own flags, and without i of their own they can still be written."
```

```quiz
id: fa-namespace
question: "As learner, you run  setfattr -n version -v 2 app.tar  and get  Operation not supported . What fixes it?"
options:
  - "Run it with sudo"
  - text: "Give the name a namespace: user.version"
    correct: true
  - "Use chattr instead"
  - "The filesystem has no extended attributes; nothing will"
explanation: "Every attribute name starts with a namespace. user. is the one a file's writer may use; trusted. is root's, security. the kernel's and root's, and system. holds ACLs. attr adds user. for you."
```

```mistakes
- **Trying to fix `Operation not permitted` with `sudo`.** The immutable and append-only flags stop root too. Read `lsattr` and clear the flag with `chattr -i` or `-a`.
- **Looking for the flags in `ls -l`.** It does not show them. Only `lsattr` does.
- **Running `lsattr DIR` to see a directory's flags.** That lists what is inside. Use `lsattr -d`.
- **Expecting an immutable directory to protect its files.** It freezes the names in it, not what the files hold.
- **Expecting a copy or an archive to keep the flags.** It never does. Set them again on the copy.
- **An attribute name with no namespace.** `setfattr` and `getfattr` need `user.` in front; only `attr` adds it for you.
- **Copying with plain `cp` or archiving with plain `tar`.** Both drop extended attributes, and ACLs with them. Use `cp -a` and `tar --xattrs`.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/users-and-permissions/file-attributes`.

```task
id: fa-lock
title: Lock a configuration
goal: |
  `settings.conf` is tuned by hand, and a careless script keeps overwriting it. Make it so that nobody, root included, can change, rename or delete it, while everyone may still read it. Leave what is in it as it is.
setup: |
  sudo -n chattr -R -i -a /home/learner/lab/users-and-permissions/file-attributes 2>/dev/null || true
  mkdir -p /home/learner/lab/users-and-permissions/file-attributes
  cd /home/learner/lab/users-and-permissions/file-attributes && rm -f settings.conf && printf 'workers=4\n' > settings.conf
hints:
  - 'The mode cannot stop root. A flag can.'
  - '`sudo chattr +i settings.conf`, then `lsattr settings.conf` should show an `i`.'
checks:
  - name: settings.conf has the immutable flag
    run: cd /home/learner/lab/users-and-permissions/file-attributes && lsattr -l settings.conf 2>/dev/null | grep -o Immutable
    expect: Immutable
  - name: root can neither touch it nor link it, and it still reads workers=4
    run: |
      cd /home/learner/lab/users-and-permissions/file-attributes && { sudo -n touch -c -r settings.conf settings.conf 2>/dev/null && echo 'root touched it'; sudo -n ln settings.conf .fa-probe 2>/dev/null && { echo 'root linked it'; rm -f .fa-probe; }; cat settings.conf; }
    expect: workers=4
solution: |
  cd ~/lab/users-and-permissions/file-attributes
  sudo chattr +i settings.conf
  lsattr settings.conf
```

```task
id: fa-audit
title: A log that only grows
goal: |
  `audit.log` must keep every line ever written to it. Make it so that lines can still be added to the end, by you and by root, but nobody, root included, can overwrite it, empty it or delete it.
setup: |
  sudo -n chattr -R -i -a /home/learner/lab/users-and-permissions/file-attributes 2>/dev/null || true
  mkdir -p /home/learner/lab/users-and-permissions/file-attributes
  cd /home/learner/lab/users-and-permissions/file-attributes && rm -f audit.log && printf 'started\n' > audit.log
hints:
  - 'Immutable would stop the new lines too. There is a flag for appending only.'
  - '`lsattr -l audit.log` should say `Append_Only`.'
checks:
  - name: a line goes on the end, but root can neither open the log to overwrite it nor link it
    run: |
      cd /home/learner/lab/users-and-permissions/file-attributes && { echo check >> audit.log; sudo -n sh -c 'exec 3<>audit.log' 2>/dev/null && echo 'root opened it to overwrite'; sudo -n ln audit.log .fa-probe 2>/dev/null && { echo 'root linked it'; rm -f .fa-probe; }; head -n 1 audit.log; tail -n 1 audit.log; }
    expect: |
      started
      check
  - name: audit.log has only the append-only flag of the two
    run: cd /home/learner/lab/users-and-permissions/file-attributes && lsattr -l audit.log 2>/dev/null | grep -o -E 'Immutable|Append_Only'
    expect: Append_Only
solution: |
  cd ~/lab/users-and-permissions/file-attributes
  sudo chattr +a audit.log
  lsattr -l audit.log
```

```task
id: fa-tag
title: A version on the file
goal: |
  `release.tar` carries an extended attribute `user.draft`, left from when it was a draft. Remove it, give the file the attribute `user.version` with the value `2.4.1`, and copy it into `backup/` so that the copy has the same attributes.
setup: |
  sudo -n chattr -R -i -a /home/learner/lab/users-and-permissions/file-attributes 2>/dev/null || true
  mkdir -p /home/learner/lab/users-and-permissions/file-attributes
  cd /home/learner/lab/users-and-permissions/file-attributes && rm -rf backup release.tar && tar cf release.tar -C /etc hostname && setfattr -n user.draft -v yes release.tar && mkdir backup
hints:
  - '`setfattr -x NAME FILE` removes an attribute, and `setfattr -n NAME -v VALUE FILE` sets one.'
  - 'A plain `cp` leaves extended attributes behind. Which option keeps them?'
  - '`getfattr -d release.tar backup/release.tar` shows both.'
checks:
  - name: release.tar has user.version 2.4.1 and nothing else
    run: cd /home/learner/lab/users-and-permissions/file-attributes && getfattr -d release.tar 2>/dev/null
    expect: |
      # file: release.tar
      user.version="2.4.1"
  - name: backup/release.tar has the same
    run: cd /home/learner/lab/users-and-permissions/file-attributes && getfattr -d backup/release.tar 2>/dev/null
    expect: |
      # file: backup/release.tar
      user.version="2.4.1"
solution: |
  cd ~/lab/users-and-permissions/file-attributes
  setfattr -x user.draft release.tar
  setfattr -n user.version -v 2.4.1 release.tar
  cp -a release.tar backup/
  getfattr -d release.tar backup/release.tar
```
