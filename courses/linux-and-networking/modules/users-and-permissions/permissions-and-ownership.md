---
id: permissions-and-ownership
title: Permissions and ownership
summary: "Every file has an owner, a group and nine permission bits. Read them in ls -l and stat, turn them into octal and back, and work out which of the three sets the kernel uses for a process. Set them with chmod in symbolic and octal form, over a whole tree with -R and X, change a file's owner and group with chown and chgrp, and learn what read, write and execute mean on a directory, which is where deleting a file is decided."
minutes: 50
objectives:
  - Read a file's type, permissions, owner and group in `ls -l`, `stat` and `namei -l`, and turn the permissions into octal and back
  - Say which of the owner, group and other sets the kernel uses for a process, and what root may do anyway
  - Set permissions with `chmod` in symbolic form (`u+x`, `go-w`, `a=r`, `X`) and octal form (`644`, `750`), on one file and over a tree with `-R`
  - Change a file's group with `chgrp`, and its owner and group with `chown`, and say who may do each
  - Say what read, write and execute mean on a directory, and why a file's own permissions do not stop you deleting it
sources:
  - title: "chmod(1)"
    url: https://man7.org/linux/man-pages/man1/chmod.1.html
  - title: "chown(1)"
    url: https://man7.org/linux/man-pages/man1/chown.1.html
  - title: "chgrp(1)"
    url: https://man7.org/linux/man-pages/man1/chgrp.1.html
  - title: "namei(1)"
    url: https://man7.org/linux/man-pages/man1/namei.1.html
  - title: "path_resolution(7)"
    url: https://man7.org/linux/man-pages/man7/path_resolution.7.html
  - title: "GNU coreutils: File permissions"
    url: https://www.gnu.org/software/coreutils/manual/html_node/File-permissions.html
  - title: "LPIC-1 objective 104.5"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "inode(7)"
    url: https://man7.org/linux/man-pages/man7/inode.7.html
    kind: docs
    note: "Where the mode lives: the file type and the twelve permission bits are one number in the inode, st_mode, with a constant for each bit."
---

## The mode

Every file has an **owner**, a **group**, and a set of permission bits that say what each may do with it. Make the lesson's folder and a file in it:

```console runnable
$ mkdir -p ~/lab/users-and-permissions/permissions-and-ownership

$ cd ~/lab/users-and-permissions/permissions-and-ownership

$ printf 'hello\n' > notes.txt

$ ls -l notes.txt
-rw-r--r-- 1 learner learner 6 Oct 28 03:54 notes.txt
```

The first ten characters, `-rw-r--r--`, are the file's **mode**. After the link count come the owner, `learner`, and the group, `learner`: a file you make belongs to you and to your primary group. The mode reads in four parts:

- **`-`**, the type: `-` for a regular file, `d` for a directory, `l` for a symbolic link. The rarer `c`, `b`, `p` and `s` are character devices, block devices, named pipes and sockets.
- **`rw-`**, what the owner may do: read and write, not execute. This set is called the **user**'s, `u` for short.
- **`r--`**, what members of the file's group may do: read. This is `g`.
- **`r--`**, what every other user may do: read. This is `o`, for **others**.

Each set is three letters in a fixed order, `r`, `w`, `x`, and a `-` where a permission is missing.

```figure permission-bits
The mode -rwxr-x--- as ls -l prints it, split into the type, the owner's rwx, the group's r-x and the others' ---. Under each set its octal digit: r is worth 4, w 2 and x 1, so rwx is 7, r-x is 5 and --- is 0, the mode 750. A card says what r, w and x allow on a file: read it, change it, run it. Another says what they allow on a directory: list its names, add, remove and rename names, and go through it to what is inside; a path needs x on every directory in it.
```

### In octal

Each permission is one bit, and each set of three bits is one octal digit: **r is worth 4, w is 2, x is 1**, and a set adds up what it has. `rw-` is 4 + 2 = 6 and `r--` is 4, so `-rw-r--r--` is **644**. `stat` prints the mode both ways, with `%a` for octal and `%A` for letters, and `%U` and `%G` for the owner and the group:

```console runnable
$ stat -c '%a %A %U %G %n' notes.txt
644 -rw-r--r-- learner learner notes.txt
```

| Digit | Letters | Means |
|---|---|---|
| `0` | `---` | nothing |
| `1` | `--x` | execute |
| `2` | `-w-` | write |
| `3` | `-wx` | write, execute |
| `4` | `r--` | read |
| `5` | `r-x` | read, execute |
| `6` | `rw-` | read, write |
| `7` | `rwx` | read, write, execute |

The file came out 644 because a new file starts from 666, read and write for all, and your `umask` takes the group's and others' write away. The *umask and defaults* lesson of this module is about that number.

## chmod in symbolic form

**`chmod`** changes a mode. Its symbolic form says *who*, then *how*, then *what*:

- **who**: `u` the owner, `g` the group, `o` others, `a` all three. Several at once are fine: `go`.
- **how**: `+` adds the permissions, `-` takes them away, `=` sets exactly these and clears the rest.
- **what**: any of `r`, `w` and `x`, or nothing at all, which with `=` means none.

```console runnable
$ chmod u+x notes.txt; ls -l notes.txt
-rwxr--r-- 1 learner learner 6 Oct 28 03:54 notes.txt

$ chmod go-r notes.txt; ls -l notes.txt
-rwx------ 1 learner learner 6 Oct 28 03:54 notes.txt

$ chmod a=r notes.txt; ls -l notes.txt
-r--r--r-- 1 learner learner 6 Oct 28 03:54 notes.txt
```

`u+x` gave the owner execute and left the rest alone. `go-r` took read from the group and others. `a=r` made all three sets exactly `r--`, which cleared the owner's `w` and `x`.

Leave *who* out and `chmod` acts for all three, but holds back whatever your umask holds back. With the umask at 022, `+w` gives write to the owner only, while `a+w` gives it to everyone:

```console runnable
$ chmod +w notes.txt; ls -l notes.txt
-rw-r--r-- 1 learner learner 6 Oct 28 03:54 notes.txt

$ chmod a+w notes.txt; ls -l notes.txt
-rw-rw-rw- 1 learner learner 6 Oct 28 03:54 notes.txt
```

Write *who* every time, and the result does not depend on the umask.

Several changes go in one argument, separated by commas, and run left to right. `o=` with nothing after it clears the others' set:

```console runnable
$ chmod u=rw,g=r,o= notes.txt; ls -l notes.txt
-rw-r----- 1 learner learner 6 Oct 28 03:54 notes.txt
```

## chmod in octal form

The octal form gives all three digits at once, and sets every bit: what you do not give, the file loses.

```console runnable
$ chmod 644 notes.txt; ls -l notes.txt
-rw-r--r-- 1 learner learner 6 Oct 28 03:54 notes.txt

$ chmod 0600 notes.txt; stat -c '%a %A' notes.txt
600 -rw-------
```

`0600` is the same as `600`. A fourth digit in front holds the special bits, setuid, setgid and sticky, which are the *Special bits* lesson of this module; `0` sets none. These are the modes you will meet most:

| Mode | Letters | For |
|---|---|---|
| `644` | `rw-r--r--` | a file everyone may read and only you change |
| `640` | `rw-r-----` | a file your group may read and others not |
| `600` | `rw-------` | a private file: a key, a password store |
| `755` | `rwxr-xr-x` | a program, or a directory, everyone may use |
| `750` | `rwxr-x---` | a program or directory for you and the group |
| `700` | `rwx------` | a private directory or program |
| `444` | `r--r--r--` | a file nobody should change |

Use the octal form to set a whole mode, and the symbolic form to change one bit and keep the rest.

### Seeing what changed

**`-v`** reports every file, and **`-c`** only the ones it changed. A second `-c` with the same mode prints nothing, because nothing changed:

```console runnable
$ chmod -v 640 notes.txt
mode of 'notes.txt' changed from 0600 (rw-------) to 0640 (rw-r-----)

$ chmod -c 640 notes.txt

$ chmod -c 644 notes.txt
mode of 'notes.txt' changed from 0640 (rw-r-----) to 0644 (rw-r--r--)
```

## Which set applies

When a process opens a file, the kernel picks **one** of the three sets, in this order:

1. If the process runs as the file's owner, the owner's set.
2. Otherwise, if the file's group is one of the process's groups, primary or supplementary, the group's set.
3. Otherwise, the others' set.

It never goes on to the next set. If the owner's set says no, the others' set is not read, even when it would say yes. A mode of 004 shuts the owner out and lets every other account read:

```console runnable
$ chmod 004 notes.txt

$ cat notes.txt; echo "status $?"
cat: notes.txt: Permission denied
status 1

$ sudo -u nobody cat notes.txt
hello
```

**`sudo -u nobody`** runs a command as the account `nobody`, UID 65534, which owns no files and is in none of your groups: to every file here it is "others". It is the quickest way to see what other users may do.

Being shut out of your own file is never final. `chmod` asks whether you own the file, not what its mode says, so the owner can always change it back:

```console runnable
$ chmod 644 notes.txt

$ cat notes.txt
hello
```

### Root

For **root**, the kernel skips the read and write checks altogether:

```console runnable
$ chmod 000 notes.txt

$ cat notes.txt; echo "status $?"
cat: notes.txt: Permission denied
status 1

$ sudo cat notes.txt
hello

$ chmod 644 notes.txt
```

Mode 000 protects a file from every account but root. Execute is the one check root does not skip entirely: the next section but one shows it.

## Owners and groups

**`chgrp`** changes a file's group. As an ordinary user you may give a file you own to any group you are in, and no other. You are in `docker` and not in `root`:

```console runnable
$ chgrp docker notes.txt; ls -l notes.txt
-rw-r--r-- 1 learner docker 6 Oct 28 03:54 notes.txt

$ chgrp root notes.txt; echo "status $?"
chgrp: changing group of 'notes.txt': Operation not permitted
status 1
```

**`chown`** changes the owner, and only root may do that. If anyone could give their files away, nobody could trust who a file belongs to:

```console runnable
$ chown nobody notes.txt; echo "status $?"
chown: changing ownership of 'notes.txt': Operation not permitted
status 1

$ sudo chown root notes.txt; ls -l notes.txt
-rw-r--r-- 1 root docker 6 Oct 28 03:54 notes.txt

$ chmod 600 notes.txt; echo "status $?"
chmod: changing permissions of 'notes.txt': Operation not permitted
status 1
```

The file is root's now, so its mode is root's to change: only the owner and root may run `chmod` on a file. `chown` also takes the group, after a colon:

```console runnable
$ sudo chown learner:learner notes.txt; ls -l notes.txt
-rw-r--r-- 1 learner learner 6 Oct 28 03:54 notes.txt

$ sudo chown root: notes.txt; ls -l notes.txt
-rw-r--r-- 1 root root 6 Oct 28 03:54 notes.txt

$ sudo chown :learner notes.txt; ls -l notes.txt
-rw-r--r-- 1 root learner 6 Oct 28 03:54 notes.txt
```

- **`USER:GROUP`** sets both.
- **`USER:`**, with nothing after the colon, sets the owner and the owner's primary group, here `root` and `root`.
- **`:GROUP`** sets only the group, as `chgrp` does.

Two more options pick what to change from somewhere else. **`--from=OWNER`** changes the file only if its owner is OWNER now, which makes a `chown -R` over a tree touch only one person's files. **`--reference=FILE`** copies the owner and group of another file, here the folder itself. `-v` says what it did:

```console runnable
$ sudo chown learner notes.txt

$ sudo chown -v --from=learner root notes.txt
changed ownership of 'notes.txt' from learner to root

$ sudo chown --reference=. notes.txt; ls -l notes.txt
-rw-r--r-- 1 learner learner 6 Oct 28 03:54 notes.txt
```

`chown`, `chgrp` and `chmod` all take **`-R`** to work through a directory and everything in it.

### The group's set at work

To watch the group's set decide, give the file to `docker` with mode 640, so the group may read and others may not. `nobody` alone is "others"; with **`-g docker`**, `sudo` runs it with `docker` as its group too:

```console runnable
$ chgrp docker notes.txt; chmod 640 notes.txt; ls -l notes.txt
-rw-r----- 1 learner docker 6 Oct 28 03:54 notes.txt

$ sudo -u nobody cat notes.txt; echo "status $?"
cat: notes.txt: Permission denied
status 1

$ sudo -u nobody -g docker id
uid=65534(nobody) gid=999(docker) groups=999(docker),65534(nogroup)

$ sudo -u nobody -g docker cat notes.txt
hello
```

The same account, the same file: in the group it reads, out of it it does not. This is how a team shares files: one group, mode 640 or 660, and everyone in it.

## Execute on a file

`x` on a file lets you run it as a program. A script without it is refused, with the shell's status 126, "found but cannot run":

```console runnable
$ printf '#!/bin/sh\necho hi from the script\n' > hello.sh

$ ./hello.sh; echo "status $?"
bash: ./hello.sh: Permission denied
status 126

$ sh hello.sh
hi from the script
```

`sh hello.sh` works, because there the program being run is `sh`, and `sh` only *reads* the script, which `r` allows. Root may read the script too, but even root cannot run a file with no `x` bit at all:

```console runnable
$ sudo sh -c ./hello.sh; echo "status $?"
sh: 1: ./hello.sh: Permission denied
status 126

$ chmod u+x hello.sh; ./hello.sh
hi from the script
```

Root needs at least one `x` in the mode, anyone's; then it may run the file whoever the `x` was for.

## Directories

A directory is a list of names, each pointing to an inode, as the *Links and inodes* lesson of [[files-and-directories]] showed. Its three permissions are about that list:

- **`r`** reads the list: `ls` may show the names.
- **`w`** changes the list: create, delete and rename names in it. It works only together with `x`.
- **`x`** lets a path go *through* the directory: `cd` into it, and reach a file in it by name, to open it or read its details.

`ls -ld` shows a directory's own mode, where `ls -l` would list what is in it. Make a directory with a file in it, and take its `r` away:

```console runnable
$ mkdir box && printf 'secret\n' > box/inside.txt

$ chmod 300 box; ls -ld box
d-wx------ 2 learner learner 4096 Oct 28 03:54 box

$ ls -l box; echo "status $?"
ls: cannot open directory 'box': Permission denied
status 2

$ cat box/inside.txt
secret
```

With `-wx` and no `r`, the names cannot be listed, but a name you already know still works. Now the other way round, `r` and `w` without `x`:

```console runnable
$ chmod 600 box; ls box; echo "status $?"
ls: cannot access 'box/inside.txt': Permission denied
inside.txt
status 1

$ ls -l box
ls: cannot access 'box/inside.txt': Permission denied
total 0
-????????? ? ? ? ?            ? inside.txt

$ cat box/inside.txt; echo "status $?"
cat: box/inside.txt: Permission denied
status 1
```

`ls` read the name `inside.txt` from the list, but without `x` it cannot reach the file to read its details: every field is `?`. Nor can `cat` open it, though the file's own mode would let it. A directory needs `r` and `x` together to be of use, which is why directories are 755 or 700 where files are 644 or 600.

### Deleting is the directory's business

Deleting a file removes its name from a directory's list, so it is the *directory's* `w` that decides, never the file's own mode:

```console runnable
$ chmod 555 box; rm box/inside.txt; echo "status $?"
rm: cannot remove 'box/inside.txt': Permission denied
status 1

$ chmod 755 box; chmod 444 box/inside.txt; rm -f box/inside.txt; echo "status $?"
status 0

$ ls box
```

In the read-only directory, `rm` could not delete a file you own with `rw-`. In a writable one, it deleted a file nobody may write to. Without `-f`, `rm` asks first before it deletes a read-only file, a courtesy and not the kernel's rule. The same is true of renaming with `mv`: it changes the directory, not the file.

### Every directory on the path

To reach a file by its path, a process needs `x` on every directory along it. **`namei -l`** splits a path and shows each step's mode, owner and group:

```console runnable
$ namei -l ~/lab/users-and-permissions/permissions-and-ownership/hello.sh
f: /home/learner/lab/users-and-permissions/permissions-and-ownership/hello.sh
drwxr-xr-x root    root    /
drwxr-xr-x root    root    home
drwxr-x--- learner learner learner
drwxr-xr-x learner learner lab
drwxr-xr-x learner learner users-and-permissions
drwxr-xr-x learner learner permissions-and-ownership
-rwxr--r-- learner learner hello.sh
```

Your home directory is `drwxr-x---`: others have no `x` on it, so no other account may reach anything under it, whatever the modes further down say. `hello.sh` is `r--` for others, yet `nobody` cannot read it by its path:

```console runnable
$ sudo -u nobody cat /home/learner/lab/users-and-permissions/permissions-and-ownership/hello.sh; echo "status $?"
cat: /home/learner/lab/users-and-permissions/permissions-and-ownership/hello.sh: Permission denied
status 1

$ sudo -u nobody namei -l /home/learner/lab/users-and-permissions/permissions-and-ownership/hello.sh
f: /home/learner/lab/users-and-permissions/permissions-and-ownership/hello.sh
drwxr-xr-x root    root    /
drwxr-xr-x root    root    home
drwxr-x--- learner learner learner
                            lab - Permission denied
```

Run as `nobody`, `namei` stops at the first directory it cannot pass. The earlier `sudo -u nobody cat notes.txt` worked only because `sudo` kept your working directory: a short name is looked up from the working directory, which `nobody` was already inside, and `/home/learner` was never on its path.

## A whole tree

**`chmod -R`** changes a directory and everything under it:

```console runnable
$ mkdir -p tree/a/b && touch tree/f1 tree/a/f2 tree/a/b/f3

$ chmod -R go-rwx tree; ls -lR tree
tree:
total 4
drwx------ 3 learner learner 4096 Oct 28 03:54 a
-rw------- 1 learner learner    0 Oct 28 03:54 f1

tree/a:
total 4
drwx------ 2 learner learner 4096 Oct 28 03:54 b
-rw------- 1 learner learner    0 Oct 28 03:54 f2

tree/a/b:
total 0
-rw------- 1 learner learner 0 Oct 28 03:54 f3
```

`go-rwx` took everything from the group and others, files and directories alike. Opening the tree up again is harder: directories want `x` and files mostly do not, and `chmod -R 755` would make every file executable. A capital **`X`** solves it: it gives `x` to directories, and to files only if one of the three sets already has `x`:

```console runnable
$ chmod -R u=rwX,go=rX tree; ls -lR tree
tree:
total 4
drwxr-xr-x 3 learner learner 4096 Oct 28 03:54 a
-rw-r--r-- 1 learner learner    0 Oct 28 03:54 f1

tree/a:
total 4
drwxr-xr-x 2 learner learner 4096 Oct 28 03:54 b
-rw-r--r-- 1 learner learner    0 Oct 28 03:54 f2

tree/a/b:
total 0
-rw-r--r-- 1 learner learner 0 Oct 28 03:54 f3
```

That "already has `x`" is the trap. After a `chmod -R 777`, every file has `x`, and `X` keeps it:

```console runnable
$ chmod -R 777 tree

$ chmod -R u=rwX,go=rX tree

$ stat -c '%a %n' tree tree/f1 tree/a tree/a/f2
755 tree
755 tree/f1
755 tree/a
755 tree/a/f2

$ chmod -R a-x,u=rwX,go=rX tree

$ stat -c '%a %n' tree tree/f1 tree/a tree/a/f2
755 tree
644 tree/f1
755 tree/a
644 tree/a/f2
```

`a-x` first takes `x` from everything, and then `X` gives it back to the directories only. The other way is `find` from [[files-and-directories]], which picks files and directories apart: `find tree -type d -exec chmod 755 {} +` and `find tree -type f -exec chmod 644 {} +`.

## The commands

| Command | Does |
|---|---|
| `ls -l FILE`, `ls -ld DIR` | the mode, owner and group of a file, and of a directory itself |
| `stat -c '%a %A %U %G %n' FILE` | the mode in octal and letters, the owner and the group |
| `namei -l PATH` | every directory along a path, with its mode |
| `chmod u+x,go-w FILE` | add and take away permissions, keeping the rest |
| `chmod 640 FILE` | set the whole mode |
| `chmod -R u=rwX,go=rX DIR` | a tree: directories 755, files 644 unless they had `x` |
| `chmod -v`, `chmod -c` | report every file, or only the ones changed |
| `chgrp GROUP FILE` | give a file to a group you are in |
| `sudo chown USER FILE` | give a file to another owner; only root may |
| `sudo chown USER:GROUP FILE`, `USER:`, `:GROUP` | owner and group, the owner's group, the group only |
| `chown --from=OWNER`, `--reference=FILE` | change only one owner's files; copy another file's owner |
| `sudo -u nobody CMD`, `-g GROUP` | test what others, or a group, may do |

```quiz
id: po-one-set
question: "notes.txt is  ----r--r--  and owned by learner. Can learner read it with cat?"
options:
  - "Yes: the others' set gives read to everyone"
  - text: "No: learner is the owner, so only the owner's set counts, and it has no r"
    correct: true
  - "Yes: the owner may always read their own files"
  - "No: a file needs r in all three sets"
explanation: "The kernel picks one set: the owner's for the owner, the group's for a member of the group, the others' for the rest. It never goes on to the next one. The owner may still chmod the file back, since chmod asks about ownership, not the mode."
```

```quiz
id: po-dir-x
question: "A directory you own is  drw------- . What works?"
options:
  - "Everything: you own it"
  - "cat dir/file.txt, but not ls dir"
  - text: "ls dir prints the names, but cat dir/file.txt and cd dir are refused"
    correct: true
  - "Nothing at all"
explanation: "r lets ls read the list of names. Reaching a file through the directory, or cd into it, needs x, which is missing. ls -l shows ? for every detail, because getting them needs x too."
```

```quiz
id: po-delete
question: "box is  drwxr-xr-x  and yours. box/old.txt is  -r--r--r--  and root's. Can you delete box/old.txt?"
options:
  - text: "Yes: deleting removes a name from box, and you may write to box"
    correct: true
  - "No: nobody may write to old.txt"
  - "No: only root may delete root's files"
  - "Only with sudo"
explanation: "Deleting and renaming change the directory, so the directory's w decides. rm -f deletes the file without asking; plain rm asks first, as a courtesy. Directories like /tmp stop this with the sticky bit, the subject of the Special bits lesson."
```

```quiz
id: po-big-x
question: "What does  chmod -R go=rX site  give a file in site that is  -rwxr--r-- ?"
options:
  - "-rwxr--r--: X only touches directories"
  - text: "-rwxr-xr-x: the file already had x for its owner, so X gives it to the group and others"
    correct: true
  - "-rwxr--r-- with the group and others cleared"
  - "-rw-r--r--: X takes x from files"
explanation: "X means x for a directory, and for a file that already has x in any of its three sets. That is right for scripts, and wrong after a chmod -R 777, when every file has x: take it away with a-x first."
```

```mistakes
- **`chmod -R 755` on a tree of files.** Every file becomes executable. Use `u=rwX,go=rX`, with `a-x,` in front if the files already have `x`, or two `find -exec chmod` runs.
- **`chmod 777` to make an error go away.** It lets every account on the machine change the file, or every file in the directory. Find which set the process falls in, its owner, group or others, and give that set what it needs.
- **A directory without `x`.** A directory at 644 can be listed and nothing more: no `cd`, nothing in it opened. Directories need `r` and `x` together: 755, 750, 700.
- **Reading the mode as a sum of all three sets.** The owner gets the owner's set and nothing else. `----r--r--` locks the owner out while everyone else reads.
- **Protecting a file from deletion with its mode.** A `444` file is deleted by anyone who may write to its directory. Take `w` from the directory, or set the sticky bit on a shared one.
- **`chown USER:` for `chown USER`.** The colon also changes the group, to the user's primary group. Leave it out to keep the group.
- **Forgetting the path.** Others need `x` on every directory above a file. Check with `namei -l` before changing the file's own mode.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/users-and-permissions/permissions-and-ownership`.

```task
id: po-handout
title: Three files, three modes
goal: |
  `~/lab/users-and-permissions/permissions-and-ownership/handout` holds three files, all `rw-rw-rw-`. Set their modes:
  - `report.txt`: you may read and change it, everyone else may only read it.
  - `backup.sh`: you may read, change and run it, your group may read and run it, and nobody else may do anything with it.
  - `api.key`: you may read and change it, and nobody else may do anything with it.
setup: |
  mkdir -p /home/learner/lab/users-and-permissions/permissions-and-ownership/handout
  cd /home/learner/lab/users-and-permissions/permissions-and-ownership && chmod 755 handout && cd handout && rm -f report.txt backup.sh api.key && printf 'Q3 numbers\n' > report.txt && printf '#!/bin/sh\necho backing up\n' > backup.sh && printf 'k-3f9a71\n' > api.key && chmod 666 report.txt backup.sh api.key
hints:
  - 'Work out each set as a digit: r is 4, w is 2, x is 1. "Read and change" is 6.'
  - '`stat -c ''%a %A %n'' *` shows each file''s mode in octal and letters.'
  - 'Symbolic works too: `chmod go-w report.txt` takes write from the group and others and keeps the rest.'
checks:
  - name: report.txt is rw-r--r--
    run: cd /home/learner/lab/users-and-permissions/permissions-and-ownership/handout && stat -c '%A %n' report.txt
    expect: -rw-r--r-- report.txt
  - name: backup.sh is rwxr-x---
    run: cd /home/learner/lab/users-and-permissions/permissions-and-ownership/handout && stat -c '%A %n' backup.sh
    expect: -rwxr-x--- backup.sh
  - name: api.key is rw-------
    run: cd /home/learner/lab/users-and-permissions/permissions-and-ownership/handout && stat -c '%A %n' api.key
    expect: -rw------- api.key
solution: |
  cd ~/lab/users-and-permissions/permissions-and-ownership/handout
  chmod 644 report.txt
  chmod 750 backup.sh
  chmod 600 api.key
  stat -c '%a %A %n' report.txt backup.sh api.key
```

```task
id: po-site
title: Undo a chmod -R 777
goal: |
  Somebody ran `chmod -R 777` on `~/lab/users-and-permissions/permissions-and-ownership/site`, so every directory and file in it is `rwxrwxrwx`. Put it right: every directory `755`, every file `644`, except `site/bin/deploy.sh`, a script that must stay runnable, at `755`.
setup: |
  mkdir -p /home/learner/lab/users-and-permissions/permissions-and-ownership
  cd /home/learner/lab/users-and-permissions/permissions-and-ownership && { chmod -R u+rwx site 2>/dev/null; rm -rf site; } && mkdir -p site/css site/img site/bin && printf '<h1>Hello</h1>\n' > site/index.html && printf 'h1 { color: teal; }\n' > site/css/main.css && printf '<svg/>\n' > site/img/logo.svg && printf '#!/bin/sh\necho deploying\n' > site/bin/deploy.sh && chmod -R 777 site
hints:
  - '`chmod -R u=rwX,go=rX site` alone keeps `x` on every file here, because they all have it already.'
  - '`a-x,` in front takes `x` from everything first; `X` then gives it back to the directories.'
  - 'Or work with `find site -type d` and `find site -type f` and `-exec chmod … {} +`. Set `deploy.sh` last.'
checks:
  - name: every directory is 755
    run: cd /home/learner/lab/users-and-permissions/permissions-and-ownership && find site -type d -printf '%m %p\n' | sort -k2
    expect: |
      755 site
      755 site/bin
      755 site/css
      755 site/img
  - name: every file is 644, and deploy.sh is 755
    run: cd /home/learner/lab/users-and-permissions/permissions-and-ownership && find site -type f -printf '%m %p\n' | sort -k2
    expect: |
      755 site/bin/deploy.sh
      644 site/css/main.css
      644 site/img/logo.svg
      644 site/index.html
solution: |
  cd ~/lab/users-and-permissions/permissions-and-ownership
  chmod -R a-x,u=rwX,go=rX site
  chmod 755 site/bin/deploy.sh
  find site -printf '%m %p\n'
```

```task
id: po-inbox
title: A drop box for a group
goal: |
  Make a directory `inbox` in `~/lab/users-and-permissions/permissions-and-ownership` that works as a drop box for the group `docker`, which you are in:
  - you may do anything in it;
  - members of `docker` may put files into it, and open a file whose name they know, but may not list what is in it;
  - nobody else may do anything with it.
setup: |
  mkdir -p /home/learner/lab/users-and-permissions/permissions-and-ownership
  cd /home/learner/lab/users-and-permissions/permissions-and-ownership && { chmod -R u+rwx inbox 2>/dev/null; rm -rf inbox; true; }
hints:
  - 'Adding a file is a change to the directory''s list: `w`, which works only with `x`. Listing it is `r`.'
  - 'So the group needs `-wx`, a 3, and others nothing, a 0.'
  - '`chgrp docker inbox` gives it to the group; `ls -ld inbox` shows the result.'
checks:
  - name: inbox is yours, belongs to docker, and is rwx-wx---
    run: cd /home/learner/lab/users-and-permissions/permissions-and-ownership && stat -c '%U %G %A' inbox
    expect: learner docker drwx-wx---
  - name: a member of docker can drop a file in, but cannot list inbox
    run: |
      cd /home/learner/lab/users-and-permissions/permissions-and-ownership && sudo -n -u nobody -g docker sh -c 'echo hi > inbox/.probe && echo drops; ls inbox > /dev/null 2>&1 && echo lists || echo "cannot list"'; rm -f inbox/.probe
    expect: |
      drops
      cannot list
solution: |
  cd ~/lab/users-and-permissions/permissions-and-ownership
  mkdir inbox
  chgrp docker inbox
  chmod 730 inbox
  ls -ld inbox
```
