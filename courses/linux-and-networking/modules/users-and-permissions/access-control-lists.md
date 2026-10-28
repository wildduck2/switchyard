---
id: access-control-lists
title: Access control lists
summary: "The mode has room for one owner and one group. An access control list adds entries for more users and groups, each with its own rwx. Give the web server's account read access to one file with setfacl, read the entries and the mask with getfacl, and see why chmod g= shuts every extra entry out. Then give a directory a default ACL that every new file in it inherits, whatever the umask, and keep ACLs when you copy, archive, back up and restore."
minutes: 45
objectives:
  - Add, change and remove an entry for one more user or group with `setfacl -m`, `-x` and `-b`
  - Read an ACL with `getfacl`, and spot a file that has one by the `+` in `ls -l`
  - Say what the mask is, why `ls -l` shows it in the group's place, and what `#effective` means
  - Set a default ACL on a directory, and predict the ACL of a file and a directory made in it
  - Keep ACLs through `cp -p`, `mv`, `tar --acls`, and `getfacl -R` with `setfacl --restore`
sources:
  - title: "acl(5)"
    url: https://man7.org/linux/man-pages/man5/acl.5.html
  - title: "setfacl(1)"
    url: https://man7.org/linux/man-pages/man1/setfacl.1.html
  - title: "getfacl(1)"
    url: https://man7.org/linux/man-pages/man1/getfacl.1.html
  - title: "chacl(1)"
    url: https://man7.org/linux/man-pages/man1/chacl.1.html
  - title: "LPIC-1 objective 104.5"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "GNU tar: Extended File Attributes"
    url: https://www.gnu.org/software/tar/manual/html_node/Extended-File-Attributes.html
    kind: docs
    note: "The --acls, --xattrs and --selinux options: what tar keeps only when asked."
---

## One more user

The mode gives a file one owner and one group. Often that is not enough. Say a web server, which runs as the account **`www-data`**, should read one of your files, and nobody else should. Giving the file to `www-data`'s group would take it away from your own, and you may not anyway: you can `chgrp` a file only to a group you are in. Opening the file to others is too much.

```console runnable
$ mkdir -p ~/lab/users-and-permissions/access-control-lists

$ cd ~/lab/users-and-permissions/access-control-lists

$ getent passwd www-data
www-data:x:33:33:www-data:/var/www:/usr/sbin/nologin

$ printf 'hello\n' > index.html; chmod 640 index.html

$ ls -l index.html
-rw-r----- 1 learner learner 6 Oct 28 04:37 index.html

$ sudo -u www-data cat index.html
cat: index.html: Permission denied
```

`www-data` is in neither the owner's nor the group's place, so it gets others' set: nothing. As in the *Permissions and ownership* lesson, `sudo -u` keeps your working directory, so the relative name works although `www-data` may not pass through `/home/learner`.

An **access control list**, ACL, solves this. It is a list of entries kept with the file, each naming a user or a group and giving it its own `rwx`. The `acl` package's two programs work with it: **`getfacl`** reads an ACL, and **`setfacl`** sets it.

## Reading an ACL

Every file has an ACL, even before you set one. Without extra entries it is just the mode, written out:

```console runnable
$ getfacl index.html
# file: index.html
# owner: learner
# group: learner
user::rw-
group::r--
other::---

```

The three `#` lines name the file, its owner and its group. Then one entry per line, `TYPE:NAME:PERMS`. An empty name means the owner's or the group's: `user::rw-` is the owner, `learner`, and `group::r--` the owning group. These three are the mode's three sets; `chmod` and `setfacl` change the same bits.

## Adding an entry

**`setfacl -m ENTRY FILE`** modifies the ACL, adding the entry or changing it if one for that name is there. `u:` is short for `user:`, `g:` for `group:`, and `r` for `r--`:

```console runnable
$ setfacl -m u:www-data:r index.html

$ ls -l index.html
-rw-r-----+ 1 learner learner 6 Oct 28 04:37 index.html

$ getfacl index.html
# file: index.html
# owner: learner
# group: learner
user::rw-
user:www-data:r--
group::r--
mask::r--
other::---

$ sudo -u www-data cat index.html
hello
```

`www-data` reads the file, and others still get nothing. The **`+`** after the mode in `ls -l` is how you notice a file has more than the mode: an ACL with extra entries. Two lines appeared in `getfacl`: the named entry, `user:www-data:r--`, and a **`mask`**.

## The mask

With an ACL, the kernel checks a process in this order: the owner gets `user::`; a named user gets their `user:NAME:` entry; anyone in the owning group or a named group gets that group's entry; everyone else gets `other::`. The **mask** caps every entry in the middle: named users, the owning group and named groups. Each gets only the bits that are both in its entry and in the mask.

And the mask sits where the group's bits were. `ls -l` and `stat` show the mask in the group's place, and `chmod g=` changes the mask, not `group::`:

```console runnable
$ stat -c '%a %A' index.html
640 -rw-r-----

$ chmod g= index.html; getfacl index.html
# file: index.html
# owner: learner
# group: learner
user::rw-
user:www-data:r--		#effective:---
group::r--			#effective:---
mask::---
other::---

$ sudo -u www-data cat index.html
cat: index.html: Permission denied
```

`www-data` still has `r--` in its entry, but **`#effective:---`** says what it gets after the mask: nothing. That is the point of the design: a program that knows only the mode, and runs `chmod g=` or `chmod 600` to keep a file to its owner, shuts out every extra entry with it. Put the bit back, and `getfacl -c` leaves out the three `#` lines:

```console runnable
$ chmod g=r index.html; getfacl -c index.html
user::rw-
user:www-data:r--
group::r--
mask::r--
other::---

```

### setfacl sets the mask for you

A named group works the same way. Give the `docker` group read and write:

```console runnable
$ setfacl -m g:docker:rw index.html; getfacl -c index.html
user::rw-
user:www-data:r--
group::r--
group:docker:rw-
mask::rw-
other::---

$ ls -l index.html
-rw-rw----+ 1 learner learner 6 Oct 28 04:37 index.html
```

`setfacl -m` recalculated the mask to the union of every entry it caps, `rw-`, so the new entry works. That is why `ls -l` now shows `rw-` in the group's place, although the owning group still has only `r--`. Reading the group's bits of a file with a `+` tells you the most any entry in the middle gets, not what the group gets. To set the mask by hand, use `m::`. `-n` keeps `setfacl` from recalculating it:

```console runnable
$ setfacl -m m::r index.html; getfacl -c index.html
user::rw-
user:www-data:r--
group::r--
group:docker:rw-		#effective:r--
mask::r--
other::---

$ setfacl -n -m u:www-data:rw index.html; getfacl -c index.html
user::rw-
user:www-data:rw-		#effective:r--
group::r--
group:docker:rw-		#effective:r--
mask::r--
other::---

$ setfacl -m u:www-data:rw index.html; getfacl -c index.html
user::rw-
user:www-data:rw-
group::r--
group:docker:rw-
mask::rw-
other::---

```

## Removing entries

**`setfacl -x`** removes one entry, named without permissions. **`setfacl -b`** removes them all, leaving the mode:

```console runnable
$ setfacl -x g:docker index.html; getfacl -c index.html
user::rw-
user:www-data:rw-
group::r--
mask::rw-
other::---

$ setfacl -x u:www-data index.html; getfacl -c index.html
user::rw-
group::r--
mask::r--
other::---

$ ls -l index.html
-rw-r-----+ 1 learner learner 6 Oct 28 04:37 index.html

$ setfacl -b index.html; ls -l index.html
-rw-r----- 1 learner learner 6 Oct 28 04:37 index.html
```

With every named entry gone, a mask was still there and so was the `+`. `-b` took that away too.

### Several at once, and names

Entries are separated by commas. A name must exist, or `setfacl` stops at it; `getfacl -n` shows numbers instead of names:

```console runnable
$ setfacl -m u:www-data:r,u:nobody:r index.html; getfacl -c index.html
user::rw-
user:www-data:r--
user:nobody:r--
group::r--
mask::r--
other::---

$ setfacl -m u:nosuch:r index.html
setfacl: Option -m: Invalid argument near character 3

$ getfacl -c -n index.html
user::rw-
user:33:r--
user:65534:r--
group::r--
mask::r--
other::---

```

**`chacl`** is an older program from the same package, with a short form on one line. `chacl -l` lists:

```console runnable
$ chacl -l index.html
index.html [u::rw-,u:www-data:r--,u:nobody:r--,g::r--,m::r--,o::---]
```

## Copies and archives

An ACL lives with the file, as extended attributes on its inode, so whatever copies a file decides whether it comes along:

```console runnable
$ cp index.html copy.html; getfacl -c copy.html
user::rw-
group::r--
other::---

$ cp -p index.html copy-p.html; getfacl -c copy-p.html
user::rw-
user:www-data:r--
user:nobody:r--
group::r--
mask::r--
other::---

$ mv copy-p.html moved.html; getfacl -c moved.html
user::rw-
user:www-data:r--
user:nobody:r--
group::r--
mask::r--
other::---

```

A plain `cp` dropped the entries; `cp -p`, and `cp -a`, which includes it, kept them, and so did `mv`, which on the same filesystem only renames. `tar` keeps an ACL only with **`--acls`**, both when it makes the archive and when it extracts it:

```console runnable
$ tar --acls -cf acls.tar index.html

$ mkdir out; tar --acls -xf acls.tar -C out; getfacl -c out/index.html
user::rw-
user:www-data:r--
user:nobody:r--
group::r--
mask::r--
other::---

$ mkdir out2; tar -xf acls.tar -C out2; getfacl -c out2/index.html
user::rw-
group::r--
other::---

```

## Default ACLs: what a directory hands down

An ACL on a directory controls the directory, like its mode. A directory can also hold a second list, a **default ACL**, which every file and directory made in it starts with. Say `www-data` should read and write everything that ever lands in `uploads`. **`setfacl -d`** sets the default list; `X` is `x` only for directories and files that already have it:

```console runnable
$ mkdir uploads

$ setfacl -m u:www-data:rwx uploads

$ setfacl -d -m u:www-data:rwX uploads

$ getfacl uploads
# file: uploads
# owner: learner
# group: learner
user::rwx
user:www-data:rwx
group::r-x
mask::rwx
other::r-x
default:user::rwx
default:user:www-data:rwx
default:group::r-x
default:mask::rwx
default:other::r-x

```

The first command lets `www-data` into the directory itself, and the second sets the `default:` lines, which do nothing for `uploads` and everything for what is made in it. `setfacl -d` filled in the rest of the default list from the directory's mode. Now make a file and a directory in it:

```console runnable
$ touch uploads/a.txt; mkdir uploads/sub

$ ls -l uploads
total 4
-rw-rw-r--+ 1 learner learner    0 Oct 28 04:37 a.txt
drwxrwxr-x+ 2 learner learner 4096 Oct 28 04:37 sub

$ getfacl -c uploads/a.txt
user::rw-
user:www-data:rwx		#effective:rw-
group::r-x			#effective:r--
mask::rw-
other::r--

$ getfacl -c uploads/sub
user::rwx
user:www-data:rwx
group::r-x
mask::rwx
other::r-x
default:user::rwx
default:user:www-data:rwx
default:group::r-x
default:mask::rwx
default:other::r-x

```

Both got the `www-data` entry. A new file's ACL is the default ACL, cut by the mode the program asked for: `touch` asks for `rw-rw-rw-`, so the owner, the mask and others lost `x`, and through the mask `www-data`'s `rwx` became `rw-`. A new directory gets the default ACL as its ACL and again as its own default, so the rule goes all the way down.

### The umask steps aside

When the directory has a default ACL, the kernel does not apply the umask at all: the default ACL decides.

```console runnable
$ umask 077; touch uploads/b.txt; umask 022

$ getfacl -c uploads/b.txt
user::rw-
user:www-data:rwx		#effective:rw-
group::r-x			#effective:r--
mask::rw-
other::r--

```

Under `umask 077`, `b.txt` would have been `rw-------`. It came out the same as `a.txt`, `www-data` included. That is what a shared upload directory needs, and also a surprise: here others got `r--`, from `default:other::r-x`. To keep others out, set that too, `setfacl -d -m o::--- uploads`.

`www-data` can now write in `uploads`, and since `w` on a directory means deleting any name in it, it can delete your files there too:

```console runnable
$ sudo -u www-data sh -c 'echo w > uploads/fromweb.txt'; ls -l uploads/fromweb.txt
-rw-rw-r--+ 1 www-data www-data 2 Oct 28 04:37 uploads/fromweb.txt

$ sudo -u www-data rm uploads/a.txt; echo "status $?"
status 0
```

**`setfacl -k`** removes the default ACL and leaves the rest:

```console runnable
$ setfacl -k uploads; getfacl -c uploads
user::rwx
user:www-data:rwx
group::r-x
mask::rwx
other::r-x

```

## A whole tree

**`setfacl -R`** works through a directory and everything in it. `X` keeps `x` to directories:

```console runnable
$ setfacl -R -m u:nobody:rX uploads; getfacl -c uploads/sub
setfacl: uploads/fromweb.txt: Operation not permitted
user::rwx
user:www-data:rwx
user:nobody:r-x
group::r-x
mask::rwx
other::r-x
default:user::rwx
default:user:www-data:rwx
default:group::r-x
default:mask::rwx
default:other::r-x

```

Only a file's owner, or root, may change its ACL, like its mode, and `fromweb.txt` is `www-data`'s.

### Back up and restore

`getfacl -R` writes every file's ACL in a form `setfacl --restore` reads back, owners and groups included. Save the tree's ACLs, take them all off, and put them back:

```console runnable
$ getfacl -R uploads > uploads.acl; head -12 uploads.acl
# file: uploads
# owner: learner
# group: learner
user::rwx
user:www-data:rwx
user:nobody:r-x
group::r-x
mask::rwx
other::r-x

# file: uploads/b.txt
# owner: learner

$ setfacl -R -b uploads; ls -l uploads
setfacl: uploads/fromweb.txt: Operation not permitted
total 8
-rw-r-xr--  1 learner  learner     0 Oct 28 04:37 b.txt
-rw-rw-r--+ 1 www-data www-data    2 Oct 28 04:37 fromweb.txt
drwxr-xr-x  2 learner  learner  4096 Oct 28 04:37 sub

$ setfacl --restore=uploads.acl; getfacl -c uploads/sub
user::rwx
user:www-data:rwx
user:nobody:r-x
group::r-x
mask::rwx
other::r-x
default:user::rwx
default:user:www-data:rwx
default:group::r-x
default:mask::rwx
default:other::r-x

```

Look at `b.txt` after `-b`: `rw-r-xr--`, group-executable. With the ACL gone, the group's bits are `group::` again, and that was `r-x`, the `x` the mask had been hiding. Before you strip ACLs, read them.

`chacl -B` also removes every entry, the default ones included:

```console runnable
$ chacl -B uploads; getfacl -c uploads
user::rwx
group::r-x
other::r-x

```

## Where you meet them

Ubuntu itself uses one. The journal's directory gives the group `adm` read access with an ACL, so members of `adm` can read every log without being in the journal's own group. `-p` keeps the leading `/` and stops `getfacl` from saying it removed it:

```console runnable
$ getfacl -p /var/log/journal
# file: /var/log/journal
# owner: root
# group: systemd-journal
# flags: -s-
user::rwx
group::r-x
group:adm:r-x
mask::r-x
other::r-x
default:user::rwx
default:group::r-x
default:group:adm:r-x
default:mask::r-x
default:other::r-x

```

The `# flags:` line shows the special bits, setuid, setgid and sticky, when any is set: `-s-` is setgid, so new journal files take the group `systemd-journal`, as in the *Special bits* lesson.

The filesystems Linux installs on, ext4, XFS and Btrfs, keep ACLs. FAT, which USB sticks and EFI partitions use, has no place for them.

## The commands

| Command | Does |
|---|---|
| `getfacl FILE`, `getfacl -c FILE` | the ACL, with or without the `#` header lines |
| `getfacl -n FILE`, `getfacl -p /PATH` | numeric IDs; keep the leading `/` |
| `setfacl -m u:NAME:rw FILE` | add or change an entry; `g:` for a group, `m::` for the mask |
| `setfacl -x u:NAME FILE` | remove one entry |
| `setfacl -b FILE` | remove every entry |
| `setfacl -d -m u:NAME:rwX DIR` | add an entry to the directory's default ACL |
| `setfacl -k DIR` | remove the default ACL |
| `setfacl -R -m ...` | a whole tree; `X` for `x` on directories only |
| `setfacl -n -m ...` | leave the mask alone |
| `getfacl -R DIR > F`, `setfacl --restore=F` | back up and restore a tree's ACLs |
| `chacl -l FILE`, `chacl -B FILE` | list in the short form; remove every entry |
| `cp -p`, `tar --acls` | copy and archive with the ACLs |

```quiz
id: acl-mask-wins
question: "getfacl shows  user:www-data:rw-  and  mask::r-- . What may www-data do?"
options:
  - "Read and write: its entry says rw-"
  - text: "Read only: every named entry gets only what is also in the mask"
    correct: true
  - "Nothing: a mask of r-- shuts out named users"
  - "Write only"
explanation: "The mask caps named users, the owning group and named groups. getfacl marks such a line #effective:r--. setfacl -m recalculates the mask, unless given -n; chmod on the group's bits sets it directly."
```

```quiz
id: acl-chmod-g
question: "A file has an entry  user:www-data:r-- . You run  chmod 600  on it. Can www-data still read it?"
options:
  - "Yes: chmod changes the mode, not the ACL"
  - text: "No: chmod's group bits set the mask, and a mask of --- shuts out every named entry"
    correct: true
  - "Yes, but only through sudo"
  - "chmod refuses to run on a file with an ACL"
explanation: "With an ACL, the group's place in the mode is the mask. The entry is still there, #effective:---, and comes back when the mask does."
```

```quiz
id: acl-default-umask
question: "uploads has a default ACL with  default:user:www-data:rwx . You run  umask 077; touch uploads/new.txt . Can www-data read new.txt?"
options:
  - "No: umask 077 takes away everything from everyone but the owner"
  - text: "Yes: in a directory with a default ACL the umask is not applied, and the file gets the www-data entry, effective rw-"
    correct: true
  - "Only if uploads is setgid"
  - "Only after setfacl -R"
explanation: "A new file's ACL comes from the directory's default ACL, cut by the mode the program asked for. touch asks for rw-rw-rw-, so the mask is rw- and www-data gets rw-."
```

```quiz
id: acl-copy
question: "Which of these keeps a file's ACL entries?"
options:
  - "cp FILE COPY"
  - text: "cp -p FILE COPY"
    correct: true
  - "tar cf a.tar FILE, then tar xf a.tar"
  - "cat FILE > COPY"
explanation: "cp keeps the ACL with -p or -a, mv on one filesystem keeps it because it only renames, and tar needs --acls when it creates the archive and when it extracts it."
```

```mistakes
- **Reading the group's bits of a file with a `+` as the group's permissions.** They are the mask. Read `getfacl`.
- **`chmod g=` or `chmod 600` on a file with entries.** It sets the mask, and every named user and group loses access with it. The entries look fine in `getfacl` until you read `#effective`.
- **`setfacl -n`, then wondering why the new entry does nothing.** Without a recalculated mask, the entry is capped by the old one.
- **Forgetting the directory itself.** A default ACL does nothing for the directory. Set an access entry too, or the other user cannot get in.
- **Expecting the umask to keep files private in a directory with a default ACL.** It is not applied there. Set `default:other::` and the default mask to what you want.
- **Copying with plain `cp` or archiving with plain `tar`.** Both drop the entries. Use `cp -a` or `cp -p`, and `tar --acls` both ways.
- **Stripping ACLs with `-b` without reading them first.** The group's bits become `group::` again, which may hold bits the mask was hiding.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/users-and-permissions/access-control-lists`.

```task
id: acl-read
title: One more reader
goal: |
  `report.txt` is `-rw-------`. The web server's account, `www-data`, must be able to read it, and nothing else may change: `www-data` may not write it, and the owning group and others still get nothing. Do it with an ACL entry for the user `www-data`.
setup: |
  mkdir -p /home/learner/lab/users-and-permissions/access-control-lists
  cd /home/learner/lab/users-and-permissions/access-control-lists && rm -f report.txt && printf 'quarterly numbers\n' > report.txt && chmod 600 report.txt
hints:
  - '`setfacl -m u:NAME:PERMS FILE` adds an entry for one user.'
  - '`getfacl report.txt` should show `user:www-data:r--`, and `group::---` and `other::---` unchanged.'
checks:
  - name: report.txt has an entry giving www-data read
    run: cd /home/learner/lab/users-and-permissions/access-control-lists && getfacl -c report.txt 2>/dev/null | grep '^user:www-data:'
    expect: user:www-data:r--
  - name: www-data can read it but not write it, and the group and others get nothing
    run: |
      cd /home/learner/lab/users-and-permissions/access-control-lists && sudo -n -u www-data sh -c 'cat report.txt; test -w report.txt && echo writable' 2>/dev/null; sudo -n -u nobody cat report.txt 2>/dev/null; getfacl -c report.txt | grep -E '^(group|other)::'
    expect: |
      quarterly numbers
      group::---
      other::---
solution: |
  cd ~/lab/users-and-permissions/access-control-lists
  setfacl -m u:www-data:r report.txt
  getfacl report.txt
```

```task
id: acl-mask
title: An entry that does nothing
goal: |
  `deploy.conf` has an ACL entry giving the group `docker` read and write, yet members of `docker` can only read it. Find out why, and fix it so they can write too. The owning group keeps `r--`, and others keep nothing.
setup: |
  mkdir -p /home/learner/lab/users-and-permissions/access-control-lists
  cd /home/learner/lab/users-and-permissions/access-control-lists && rm -f deploy.conf && printf 'port=8080\n' > deploy.conf && chmod 640 deploy.conf && setfacl -m g:docker:rw deploy.conf && chmod g-w deploy.conf
hints:
  - '`getfacl deploy.conf` marks the entry with `#effective:`. What caps it?'
  - 'The mask is set with `setfacl -m m::PERMS`, or through the group''s bits with `chmod`.'
checks:
  - name: the ACL gives docker rw- with nothing hiding it, and the rest is unchanged
    run: cd /home/learner/lab/users-and-permissions/access-control-lists && getfacl -c deploy.conf 2>/dev/null
    expect: |
      user::rw-
      group::r--
      group:docker:rw-
      mask::rw-
      other::---
  - name: a member of docker can read and write it
    run: |
      cd /home/learner/lab/users-and-permissions/access-control-lists && sudo -n -u nobody -g docker sh -c 'test -r deploy.conf && echo readable; test -w deploy.conf && echo writable'
    expect: |
      readable
      writable
solution: |
  cd ~/lab/users-and-permissions/access-control-lists
  getfacl deploy.conf
  setfacl -m m::rw deploy.conf
  getfacl deploy.conf
```

```task
id: acl-default
title: Everything new, readable
goal: |
  `drop` is a directory you will keep putting files and directories in, often with `umask 077`. Make sure `www-data` can read every file made in it from now on, and get into every directory made in it, whatever your umask is at the time.
setup: |
  mkdir -p /home/learner/lab/users-and-permissions/access-control-lists
  cd /home/learner/lab/users-and-permissions/access-control-lists && { rm -rf drop 2>/dev/null || sudo -n rm -rf drop; } && mkdir drop
hints:
  - 'What a directory hands down is its default ACL: `setfacl -d -m ...`.'
  - '`X` gives `x` to directories and not to files: `u:www-data:rX`.'
  - 'Try it: `(umask 077; touch drop/t)`, then `getfacl drop/t`.'
checks:
  - name: a file made under umask 077 can be read by www-data
    run: |
      cd /home/learner/lab/users-and-permissions/access-control-lists && (umask 077; echo new > drop/.check-file); sudo -n -u www-data cat drop/.check-file 2>/dev/null; rm -f drop/.check-file
    expect: new
  - name: a directory made under umask 077 lets www-data in to read a file
    run: |
      cd /home/learner/lab/users-and-permissions/access-control-lists && (umask 077; mkdir drop/.check-dir && echo inside > drop/.check-dir/f); sudo -n -u www-data cat drop/.check-dir/f 2>/dev/null; rm -rf drop/.check-dir
    expect: inside
solution: |
  cd ~/lab/users-and-permissions/access-control-lists
  setfacl -d -m u:www-data:rX drop
  getfacl drop
```
