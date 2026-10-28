---
id: special-bits
title: Special bits
summary: "Three more bits sit in front of the nine: setuid, setgid and sticky. See how passwd changes /etc/shadow for anyone because it runs as its owner, root, and why the same bit on a script does nothing. Build a shared directory where every new file takes the directory's group, keep users from deleting each other's files in /tmp with the sticky bit, and find every setuid program on a machine."
minutes: 45
objectives:
  - Read the setuid, setgid and sticky bits in `ls -l` and in octal, and tell `s` from `S` and `t` from `T`
  - Say what setuid and setgid do to a program's effective user and group, and why `passwd` needs setuid
  - Say why the kernel ignores setuid on a script, and what clears the bits on a file
  - Build a shared directory with setgid, where new files and directories take the directory's group
  - Say what the sticky bit does on `/tmp`, and find setuid and setgid files with `find -perm`
sources:
  - title: "chmod(1)"
    url: https://man7.org/linux/man-pages/man1/chmod.1.html
  - title: "inode(7)"
    url: https://man7.org/linux/man-pages/man7/inode.7.html
  - title: "execve(2)"
    url: https://man7.org/linux/man-pages/man2/execve.2.html
  - title: "credentials(7)"
    url: https://man7.org/linux/man-pages/man7/credentials.7.html
  - title: "GNU coreutils: Directory Setuid and Setgid"
    url: https://www.gnu.org/software/coreutils/manual/html_node/Directory-Setuid-and-Setgid.html
  - title: "LPIC-1 objectives 104.5 and 105.2"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "chown(2)"
    url: https://man7.org/linux/man-pages/man2/chown.2.html
    kind: docs
    note: "Why chown and chgrp clear the setuid and setgid bits of an executable: the bits were granted for one owner and group, not for the next."
---

## Three more bits

A mode has twelve bits, not nine. In front of the owner's, the group's and others' sets come three more, each with a job of its own:

| Bit | Octal | On a program | On a directory | `ls -l` shows |
|---|---|---|---|---|
| **setuid** | `4000` | runs as the file's owner | nothing on Linux | `s` in the owner's `x` place |
| **setgid** | `2000` | runs with the file's group | new files in it take its group | `s` in the group's `x` place |
| **sticky** | `1000` | nothing on Linux | only a file's owner may delete or rename it | `t` in others' `x` place |

They have no place of their own in `ls -l`, so each one shows in the place of an `x`. Some files on every Ubuntu have them:

```console runnable
$ mkdir -p ~/lab/users-and-permissions/special-bits

$ cd ~/lab/users-and-permissions/special-bits

$ stat -c '%A %U %G %n' /usr/bin/passwd /usr/bin/su /usr/bin/crontab /usr/bin/ssh-agent /tmp /var/tmp
-rwsr-xr-x root root /usr/bin/passwd
-rwsr-xr-x root root /usr/bin/su
-rwxr-sr-x root crontab /usr/bin/crontab
-rwxr-sr-x root _ssh /usr/bin/ssh-agent
drwxrwxrwt root root /tmp
drwxrwxrwt root root /var/tmp
```

`passwd` and `su` are setuid, `crontab` and `ssh-agent` setgid, and both temporary directories sticky.

### Setting them

The octal form puts the bits in a fourth digit in front: 4 for setuid, 2 for setgid, 1 for sticky, added up like the others. The symbolic form uses `u+s`, `g+s` and `+t`:

```console runnable
$ touch f; chmod 4755 f; stat -c '%a %A' f
4755 -rwsr-xr-x

$ chmod 2755 f; stat -c '%a %A' f
2755 -rwxr-sr-x

$ chmod 6755 f; stat -c '%a %A' f
6755 -rwsr-sr-x
```

A lowercase `s` or `t` means the bit and the `x` under it are both set. A capital one means the bit is set and the `x` is not, which is almost always a mistake: a setuid file nobody may run does nothing.

```console runnable
$ chmod 644 f; chmod u+s f; stat -c '%a %A' f
4644 -rwSr--r--

$ chmod g+s f; stat -c '%a %A' f
6644 -rwSr-Sr--

$ chmod 755 f; stat -c '%a %A' f
755 -rwxr-xr-x
```

On a file, a three-digit mode clears the special bits, as `755` did. Directories are different, as the shared directory below shows. The sticky bit works the same way, `t` or `T`:

```console runnable
$ mkdir d; chmod +t d; stat -c '%a %A' d
1755 drwxr-xr-t

$ chmod 1777 d; stat -c '%a %A' d
1777 drwxrwxrwt

$ chmod o-x d; stat -c '%a %A' d
1776 drwxrwxrwT
```

## setuid: running as the file's owner

Every process has two user IDs. The **real** one is who started it. The **effective** one is what the kernel checks permissions against. They are the same, unless the program file is setuid: then the effective UID becomes the file's owner.

That is how anyone changes their own password. `/etc/shadow` may be written by root alone, as the *Users and groups* lesson showed, and `passwd` is setuid root: it runs with root's effective UID whoever starts it, and uses the real UID to decide whose password it may change.

To see it, make a setuid copy of `id`. That puts a file in `/usr/local/bin`, outside `~/lab`, so do it in the lab machine:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ cd ~/lab/users-and-permissions/special-bits

$ sudo cp /usr/bin/id /usr/local/bin/myid

$ sudo chmod u+s /usr/local/bin/myid

$ ls -l /usr/local/bin/myid
-rwsr-xr-x 1 root root 68232 Oct 28 04:27 /usr/local/bin/myid

$ myid
uid=1000(learner) gid=1000(learner) euid=0(root) groups=1000(learner),27(sudo),999(docker)

$ id
uid=1000(learner) gid=1000(learner) groups=1000(learner),27(sudo),999(docker)
```

`myid` ran with **`euid=0(root)`**: started by `learner`, it had root's rights. `id` prints `euid` only when it differs from `uid`. A setuid root program can do anything root can, so it must be written to do one careful thing. `id` only reads; a setuid copy of a shell, an editor or `find`, which runs other programs, would hand a root shell to every user.

### What clears the bits

A setuid bit was granted to one owner, so changing the owner or the group takes it away:

```console runnable
$ sudo chown root:root /usr/local/bin/myid; ls -l /usr/local/bin/myid
-rwxr-xr-x 1 root root 68232 Oct 28 04:27 /usr/local/bin/myid

$ sudo chmod u+s /usr/local/bin/myid; sudo chgrp sudo /usr/local/bin/myid; ls -l /usr/local/bin/myid
-rwxr-xr-x 1 root sudo 68232 Oct 28 04:27 /usr/local/bin/myid
```

`chown` cleared it, even run by root, and `chgrp` cleared the one set after it. Set the owner and group first and the special bits last.

### setgid on a program

setgid does the same for the group: the effective group becomes the file's group.

```console runnable
$ sudo chmod g+s /usr/local/bin/myid; myid
uid=1000(learner) gid=1000(learner) egid=27(sudo) groups=27(sudo),999(docker),1000(learner)
```

`crontab` uses it this way. It is setgid `crontab`, and the spool directory where every user's table is kept lets that group in and nobody else, so users can save their own tables there without being able to read anyone else's.

### A setuid script does nothing

Try the bit on a shell script:

```console runnable
$ printf '#!/bin/sh\nid\n' | sudo tee /usr/local/bin/myid.sh > /dev/null

$ sudo chmod 4755 /usr/local/bin/myid.sh; ls -l /usr/local/bin/myid.sh
-rwsr-xr-x 1 root root 13 Oct 28 04:27 /usr/local/bin/myid.sh

$ myid.sh
uid=1000(learner) gid=1000(learner) groups=1000(learner),27(sudo),999(docker)
```

No `euid`. Linux ignores setuid and setgid on any file that starts with `#!`: the kernel runs the interpreter named there, `/bin/sh`, as you, and the shell then reads the script. Honouring the bit would be a hole. Between the kernel looking at the script and the shell opening it, someone could swap the file behind a symbolic link, and the shell would run their commands as root. To let users run one script as root, give them a `sudo` rule for it, the *sudo and su* lesson of this module.

## setgid on a directory: a shared folder

On a directory, setgid changes who new files belong to. Normally a new file takes its maker's primary group. In a setgid directory it takes the directory's group, and a new subdirectory takes the setgid bit too. That is what a team's shared folder needs. Make a team in the machine, `devs`, with two members:

```console runnable
$ sudo groupadd devs

$ sudo useradd -m -s /bin/bash -G devs amira

$ sudo useradd -m -s /bin/bash -G devs tomas

$ sudo mkdir /srv/shared

$ sudo chgrp devs /srv/shared

$ sudo chmod 2775 /srv/shared

$ ls -ld /srv/shared
drwxrwsr-x 2 root devs 40 Oct 28 04:27 /srv/shared
```

**`sudo -u NAME`** runs a command as another account. Let `amira` make a file and a directory:

```console runnable
$ sudo -u amira touch /srv/shared/plan.txt

$ sudo -u amira mkdir /srv/shared/drafts

$ ls -l /srv/shared
total 0
drwxrwsr-x 2 amira devs 40 Oct 28 04:27 drafts
-rw-rw-r-- 1 amira devs  0 Oct 28 04:27 plan.txt

$ sudo -u tomas sh -c 'echo more >> /srv/shared/plan.txt'; echo "status $?"
status 0
```

Both belong to `devs`, not to `amira`'s own group, and `drafts` is setgid too, so the rule goes all the way down. `plan.txt` is `rw-rw-r--` because `amira`'s umask is 0002, from the private group rule of the *umask and defaults* lesson. So `tomas`, in `devs`, may change it. Without setgid, the same file goes to the maker's group:

```console runnable
$ sudo mkdir /srv/nosgid; sudo chgrp devs /srv/nosgid; sudo chmod 775 /srv/nosgid

$ sudo -u amira touch /srv/nosgid/a.txt

$ ls -l /srv/nosgid
total 0
-rw-rw-r-- 1 amira amira 0 Oct 28 04:27 a.txt

$ sudo -u tomas sh -c 'echo more >> /srv/nosgid/a.txt'; echo "status $?"
sh: 1: cannot create /srv/nosgid/a.txt: Permission denied
status 2
```

`a.txt` belongs to the group `amira`, which only `amira` is in, so to `tomas` it is "others": read only.

### chmod keeps setgid on a directory

GNU `chmod` keeps a directory's setgid bit when given a three-digit mode, so that tidying a shared folder's mode does not quietly break it. Take the bit off by name, or with a leading `00`:

```console runnable
$ sudo chmod 755 /srv/shared; ls -ld /srv/shared
drwxr-sr-x 3 root devs 80 Oct 28 04:27 /srv/shared

$ sudo chmod g-s /srv/shared; ls -ld /srv/shared
drwxr-xr-x 3 root devs 80 Oct 28 04:27 /srv/shared

$ sudo chmod 02775 /srv/shared; ls -ld /srv/shared
drwxrwsr-x 3 root devs 80 Oct 28 04:27 /srv/shared

$ sudo chmod 00775 /srv/shared; ls -ld /srv/shared
drwxrwxr-x 3 root devs 80 Oct 28 04:27 /srv/shared

$ sudo chmod 2775 /srv/shared
```

The last command puts the bit back for the rest of the lesson.

## The sticky bit: /tmp

`/tmp` is writable by everyone, so everyone may make files in it. But `w` on a directory also lets you delete and rename any name in it, as the *Permissions and ownership* lesson showed. The **sticky bit** takes that back: in a sticky directory, only a file's owner, the directory's owner or root may delete or rename it.

```console runnable
$ ls -ld /tmp
drwxrwxrwt 7 root root 140 Oct 28 04:27 /tmp

$ sudo -u amira sh -c 'echo hi > /tmp/amira.txt; chmod 666 /tmp/amira.txt'

$ sudo -u tomas rm -f /tmp/amira.txt; echo "status $?"
rm: cannot remove '/tmp/amira.txt': Operation not permitted
status 1

$ sudo -u tomas mv /tmp/amira.txt /tmp/mine.txt; echo "status $?"
mv: cannot move '/tmp/amira.txt' to '/tmp/mine.txt': Operation not permitted
status 1
```

The file itself is `rw-rw-rw-`, yet `tomas` may neither delete nor rename it: those change the directory, and the sticky bit guards the directory. The same pair of directories, with and without the bit:

```console runnable
$ sudo mkdir /srv/drop; sudo chmod 1777 /srv/drop

$ sudo -u amira touch /srv/drop/a.txt

$ sudo -u tomas rm -f /srv/drop/a.txt; echo "status $?"
rm: cannot remove '/srv/drop/a.txt': Operation not permitted
status 1

$ sudo chmod 777 /srv/drop

$ sudo -u tomas rm -f /srv/drop/a.txt; echo "status $?"
status 0
```

## Finding them

A setuid program that should not be there is how an intruder keeps root. **`find -perm`** finds files by their bits: `-perm -4000` matches files that have at least the setuid bit, and `-perm /6000` files that have either setuid or setgid. `-xdev` stays on one filesystem:

```console runnable
$ find / -xdev -perm -4000 -type f 2>/dev/null | sort
/usr/bin/at
/usr/bin/chfn
/usr/bin/chsh
/usr/bin/gpasswd
/usr/bin/mount
/usr/bin/passwd
/usr/bin/su
/usr/bin/sudo.ws
/usr/bin/umount
/usr/lib/dbus-1.0/dbus-daemon-launch-helper
/usr/lib/openssh/ssh-keysign
/usr/local/bin/myid.sh

$ find / -xdev -perm -2000 -type f 2>/dev/null | sort
/usr/bin/at
/usr/bin/chage
/usr/bin/crontab
/usr/bin/expiry
/usr/bin/plocate
/usr/bin/ssh-agent
/usr/local/bin/myid
/usr/sbin/pam_extrausers_chkpwd
/usr/sbin/unix_chkpwd

$ find /srv -perm -2000 -type d
/srv/shared
/srv/shared/drafts
```

Each of Ubuntu's own lives under `/usr/bin`, `/usr/sbin` or `/usr/lib`, and changes passwords, mounts, or switches users. The two in `/usr/local/bin` are this lesson's. That is the lesson's work in the machine; leave it, and stop it:

```console runnable
$ exit
logout

$ lab stop
```

```quiz
id: sb-passwd
question: "/etc/shadow is  rw-r-----  root shadow. How can  passwd , run by learner, write learner's new hash into it?"
options:
  - "passwd asks for root's password first"
  - text: "passwd is setuid root: it runs with root's effective UID, and uses the real UID, learner's, to decide whose password to change"
    correct: true
  - "learner is in the group shadow"
  - "The kernel lets every user write their own line in /etc/shadow"
explanation: "The setuid bit gives the process the file owner's effective UID, and the kernel checks permissions against that. The real UID still says who started it, and passwd lets a user change only their own password unless the real UID is root."
```

```quiz
id: sb-script
question: "You chmod 4755 a shell script that root owns. A user runs it. As whom do its commands run?"
options:
  - "As root"
  - text: "As the user: Linux ignores setuid on a file that starts with #!"
    correct: true
  - "As root, but only the first command"
  - "It refuses to run"
explanation: "The kernel runs the interpreter after #! as the caller and ignores the bit, since a script could be swapped between the kernel's look and the shell's read. Use a sudo rule for a script that must run as root."
```

```quiz
id: sb-setgid-dir
question: "/srv/team is  drwxrwsr-x root devs . amira, whose primary group is amira, runs  touch /srv/team/x . Which group owns x?"
options:
  - "amira, her primary group"
  - text: "devs, the directory's group"
    correct: true
  - "root, the directory's owner"
  - "Whichever group she chose last with newgrp"
explanation: "In a setgid directory a new file takes the directory's group, and a new subdirectory takes the setgid bit too. That keeps every file in a shared folder in the team's group."
```

```quiz
id: sb-sticky
question: "In /tmp, drwxrwxrwt, tomas finds amira's file  -rw-rw-rw- . What can he do?"
options:
  - "Delete it, since /tmp is writable by everyone"
  - "Nothing at all"
  - text: "Change what is in it, but not delete or rename it"
    correct: true
  - "Rename it, but not delete it"
explanation: "The file's mode lets anyone write to it. Deleting and renaming change the directory, and the sticky bit allows those only to the file's owner, the directory's owner and root."
```

```mistakes
- **A capital `S` or `T`.** The bit is set, but the `x` under it is not, so the program cannot run or the directory cannot be passed. Add the `x`.
- **Setting the bits, then changing the owner.** `chown` and `chgrp` clear setuid and setgid on a file. Set the owner and group first.
- **Expecting setuid to work on a script.** Linux ignores it on anything that starts with `#!`. Use a `sudo` rule.
- **Making a general tool setuid root.** A setuid shell, editor, `find` or `cp` gives every user root. Only small programs written for it should have the bit.
- **Expecting `chmod 755` to clear setgid on a directory.** GNU `chmod` keeps it. Use `chmod g-s` or `chmod 00755`.
- **A shared directory without setgid.** Files take each maker's own group, and the rest of the team cannot write them. Set `g+s` when you make it.
- **Expecting the sticky bit to protect what is in a file.** It guards deleting and renaming. A file that others may write is still theirs to change.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. The first works in `~/lab/users-and-permissions/special-bits`, and the other two in the lab machine.

```task
id: sb-exchange
title: A drop folder like /tmp
goal: |
  `~/lab/users-and-permissions/special-bits/exchange` is a directory. Make it work like `/tmp`: every account may put files in it, and nobody may delete or rename a file that belongs to someone else.
setup: |
  mkdir -p /home/learner/lab/users-and-permissions/special-bits
  cd /home/learner/lab/users-and-permissions/special-bits && { chmod -R u+rwx exchange 2>/dev/null; rm -rf exchange; true; } && mkdir exchange
hints:
  - 'Every account needs `w` and `x` on it: `rwx` for all three sets.'
  - 'The sticky bit then keeps each file to its owner: `+t`, or a 1 in front of the octal mode.'
checks:
  - name: exchange is drwxrwxrwt
    run: cd /home/learner/lab/users-and-permissions/special-bits && stat -c '%A' exchange
    expect: drwxrwxrwt
  - name: another account can add a file, but cannot delete yours
    run: cd /home/learner/lab/users-and-permissions/special-bits && touch exchange/.mine && sudo -n -u nobody sh -c 'rm -f exchange/.mine; touch exchange/.theirs' 2>/dev/null; ls -A exchange; rm -f exchange/.mine exchange/.theirs
    expect: |
      .mine
      .theirs
solution: |
  cd ~/lab/users-and-permissions/special-bits
  chmod 1777 exchange
  ls -ld exchange
```

```task
id: sb-shared
title: A folder for a team
goal: |
  In the lab machine, the group `web` has two members, `amira` and `tomas`. Make a directory `/srv/projects`, owned by root, for that team: its members may make files in it, every file and directory made in it belongs to `web`, so the other member may change it, and nobody outside `web` may see inside.
setup: |
  lab stop
  lab run 'groupadd web && useradd -m -s /bin/bash -G web amira && useradd -m -s /bin/bash -G web tomas'
hints:
  - 'The group needs `rwx`; others need nothing: 770.'
  - 'setgid on the directory makes new files take its group: a 2 in front of the mode, or `g+s`.'
  - '`lab run ''ls -ld /srv/projects''` should show `drwxrws---` and the group `web`.'
checks:
  - name: /srv/projects is root's, belongs to web, and is drwxrws---
    run: lab run 'stat -c "%U %G %A" /srv/projects'
    expect: root web drwxrws---
  - name: a file amira makes belongs to web, and tomas can add to it
    run: lab run 'sudo -u amira sh -c "umask 002; echo a > /srv/projects/t.txt" && sudo -u tomas sh -c "echo b >> /srv/projects/t.txt"; stat -c "%G %s" /srv/projects/t.txt; rm -f /srv/projects/t.txt'
    expect: web 4
solution: |
  lab run 'mkdir /srv/projects'
  lab run 'chgrp web /srv/projects'
  lab run 'chmod 2770 /srv/projects'
  lab run 'ls -ld /srv/projects'
```

```task
id: sb-audit
title: Programs that should not be setuid
goal: |
  Someone left programs in the lab machine that run as another user or group for whoever starts them. Ubuntu's own setuid and setgid programs all live under `/usr/bin`, `/usr/sbin` and `/usr/lib`. Find every setuid or setgid file outside those three, write their paths, one per line, into `~/lab/users-and-permissions/special-bits/found.txt`, and take the setuid and setgid bits off them. Keep the files, their owners and their groups.
setup: |
  mkdir -p /home/learner/lab/users-and-permissions/special-bits
  rm -f /home/learner/lab/users-and-permissions/special-bits/found.txt
  lab stop
  lab run 'cp /usr/bin/find /usr/local/bin/ffind && chmod 4755 /usr/local/bin/ffind && mkdir -p /opt/tools && cp /usr/bin/id /opt/tools/report && chgrp shadow /opt/tools/report && chmod 2755 /opt/tools/report'
hints:
  - '`find / -xdev -perm /6000 -type f` lists files with setuid or setgid. Run it in the machine with `lab run`.'
  - 'Leave the ones under `/usr/bin`, `/usr/sbin` and `/usr/lib` alone: those are Ubuntu''s.'
  - '`chmod u-s` and `chmod g-s` take one bit off and keep the rest of the mode.'
checks:
  - name: found.txt names the two files, in any order
    run: cd /home/learner/lab/users-and-permissions/special-bits && test -f found.txt && sort found.txt
    expect: |
      /opt/tools/report
      /usr/local/bin/ffind
  - name: both have lost their bits and kept their owners and groups, and passwd is untouched
    run: lab run 'stat -c "%a %U %G %n" /usr/local/bin/ffind /opt/tools/report /usr/bin/passwd'
    expect: |
      755 root root /usr/local/bin/ffind
      755 root shadow /opt/tools/report
      4755 root root /usr/bin/passwd
solution: |
  lab run 'find / -xdev -perm /6000 -type f'
  printf '%s\n' /usr/local/bin/ffind /opt/tools/report > ~/lab/users-and-permissions/special-bits/found.txt
  lab run 'chmod u-s /usr/local/bin/ffind'
  lab run 'chmod g-s /opt/tools/report'
```
