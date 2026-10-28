---
id: umask-and-defaults
title: umask and defaults
summary: "A new file's mode is what the program asked for, less the bits in the process's umask. Read the umask in octal and symbolic form, predict the mode of a new file and a new directory, and see which programs it touches and which ignore it. Set it for one shell, for a script, and for every login of yours in ~/.profile, then follow a login's umask to pam_umask, /etc/login.defs and the user-private-group rule in the lab machine."
minutes: 40
objectives:
  - Read the umask with `umask`, `umask -S` and `/proc/PID/status`, and say what each of its bits takes away
  - Predict the mode of a new file and a new directory from the umask, as a mask and not a subtraction
  - Say which mode `touch`, a redirection, `mkdir`, `cp`, `mktemp` and `install` ask for, and when the umask changes it
  - Set the umask for one shell, at the top of a script, and for every login of one user in `~/.profile`
  - Follow a login's umask to `pam_umask`, `UMASK` and `USERGROUPS_ENAB` in `/etc/login.defs`, and the `umask=` entry an account's comment can hold
sources:
  - title: "umask(2)"
    url: https://man7.org/linux/man-pages/man2/umask.2.html
  - title: "open(2)"
    url: https://man7.org/linux/man-pages/man2/open.2.html
  - title: "Bash Reference Manual: Bourne Shell Builtins"
    url: https://www.gnu.org/software/bash/manual/html_node/Bourne-Shell-Builtins.html
  - title: "pam_umask(8)"
    url: https://manpages.debian.org/unstable/libpam-modules/pam_umask.8.en.html
  - title: "login.defs(5)"
    url: https://man7.org/linux/man-pages/man5/login.defs.5.html
  - title: "chfn(1)"
    url: https://manpages.debian.org/unstable/passwd/chfn.1.en.html
  - title: "LPIC-1 objective 104.5"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "systemd.exec(5): UMask="
    url: https://man7.org/linux/man-pages/man5/systemd.exec.5.html
    kind: docs
    note: "A service never logs in, so pam_umask never sets its umask: the unit's UMask= does, 0022 unless the unit says otherwise."
---

## What the umask is

The last lesson's `notes.txt` came out `rw-r--r--` without anyone asking for that. When a program makes a file, it asks the kernel for a mode, and the kernel clears from it every bit that is set in the process's **umask**, the *user file-creation mask*. **`umask`** prints yours:

```console runnable
$ mkdir -p ~/lab/users-and-permissions/umask-and-defaults

$ cd ~/lab/users-and-permissions/umask-and-defaults

$ umask
0022

$ umask -S
u=rwx,g=rx,o=rx
```

`0022` is octal, like a mode. The leading `0` is for the special bits; `022` sets the write bit of the group and of others, so new files never get those. **`-S`** says the same thing the other way round, as the permissions the mask lets through.

`touch` asks for 666, read and write for all, and `mkdir` for 777. With nothing masked, that is what they get:

```console runnable
$ umask 0; touch f7; mkdir d7; stat -c '%a %n' f7 d7; umask 022
666 f7
777 d7

$ touch f1; mkdir d1; stat -c '%a %A %n' f1 d1
644 -rw-r--r-- f1
755 drwxr-xr-x d1
```

With 022 back, the group's and others' write bits are cleared: 666 becomes 644 and 777 becomes 755.

The umask belongs to a process, like its working directory, and a child starts with its parent's. The kernel shows each process's in `/proc/PID/status`, and `$$` is your shell's PID:

```console runnable
$ grep Umask /proc/$$/status
Umask:	0022
```

## Predicting a mode

The umask takes bits away; it is not a number to subtract. A bit survives if the program asked for it and the umask does not have it:

```console runnable
$ umask 077; touch f2; mkdir d2; stat -c '%a %A %n' f2 d2
600 -rw------- f2
700 drwx------ d2

$ umask 027; touch f3; mkdir d3; stat -c '%a %A %n' f3 d3
640 -rw-r----- f3
750 drwxr-x--- d3

$ umask 033; touch f4; mkdir d4; stat -c '%a %A %n' f4 d4
644 -rw-r--r-- f4
744 drwxr--r-- d4
```

The last one is where subtracting goes wrong. 666 less 033 would be 633, but the file is 644: a 3 masks write and execute, and the file never asked for execute, so only write goes. Work digit by digit, in letters:

| umask | A new file | A new directory | Used for |
|---|---|---|---|
| `022` | `644` `rw-r--r--` | `755` `rwxr-xr-x` | root, services, and the node's terminal |
| `002` | `664` `rw-rw-r--` | `775` `rwxrwxr-x` | a login whose account has a group of its own |
| `027` | `640` `rw-r-----` | `750` `rwxr-x---` | the group may read, others nothing |
| `077` | `600` `rw-------` | `700` `rwx------` | only you |

`umask` also takes the symbolic form, which names what is *allowed*, as `chmod` does, and works the mask out for you. `g-x` takes execute from what the group is allowed, which adds it to the mask:

```console runnable
$ umask u=rwx,g=rx,o=; umask; umask -S
0027
u=rwx,g=rx,o=

$ umask g-x; umask
0037

$ umask 022
```

A umask only ever takes bits away. A script written with a redirection asks for 666 and gets 644, never `x`: that takes a `chmod +x`.

```console runnable
$ printf '#!/bin/sh\necho hi\n' > s.sh; stat -c '%a %n' s.sh
644 s.sh
```

## Who asks for what

Each program picks the mode it asks for, and some ask for less than 666:

```console runnable
$ t=$(mktemp -p .); stat -c '%a' "$t"
600

$ chmod 750 f1; cp f1 f1-copy; stat -c '%a %n' f1-copy
750 f1-copy

$ umask 077; cp f1 f1-copy2; stat -c '%a %n' f1-copy2; umask 022
700 f1-copy2

$ umask 077; cp -p f1 f1-copy3; stat -c '%a %n' f1-copy3; umask 022
750 f1-copy3
```

- **`mktemp`** asks for 600, since a temporary file may hold anything.
- **`cp`** asks for the source's mode, so the copy of a 750 file is 750, and the umask still applies: under 077 it is 700.
- **`cp -p`** sets the source's mode afterwards, umask or not.

A mode given on the command line is set as given. And the umask works only when a file is made: an existing file keeps its mode whatever touches it.

```console runnable
$ mkdir -m 700 d5; stat -c '%a %n' d5
700 d5

$ mkdir -p -m 700 p1/p2/p3; stat -c '%a %n' p1 p1/p2 p1/p2/p3
755 p1
755 p1/p2
700 p1/p2/p3

$ install -m 640 /dev/null f6; stat -c '%a %n' f6
640 f6

$ chmod 600 f1; touch f1; stat -c '%a %n' f1
600 f1
```

`mkdir -p -m` gives the mode to the last directory only; the parents it makes on the way get the umask's. `install -m` makes a file with exactly the mode given, which is how packages and scripts install files that must have one.

## For one shell, and for a script

`umask` with a value changes the shell it runs in, and everything that shell starts from then on. A subshell's change dies with it:

```console runnable
$ (umask 077; touch f5; umask); stat -c '%a %n' f5; umask
0077
600 f5
0022

$ bash -c umask
0022

$ umask 077; bash -c umask; umask 022
0077
```

The `bash` started under 077 began with 077. So a script that makes files only its owner should read sets **`umask 077`** near its top: it changes the script's own process and whatever it starts, and the shell that ran the script keeps its own. A script that makes files for others sets `umask 022` for the same reason, so that it does not depend on the caller's.

## For every login of yours

To start every login shell with another umask, put a `umask` line in **`~/.profile`**, which a login shell reads. Nothing sets one there now, and nothing in Bash's system-wide files does:

```console runnable
$ grep -n umask ~/.profile ~/.bashrc /etc/profile /etc/bash.bashrc
/home/learner/.profile:7:# the default umask is set in /etc/profile; for setting the umask
/home/learner/.profile:8:# for ssh logins, install and configure the libpam-umask package.
/home/learner/.profile:9:#umask 022
```

The comment is older than the system: `/etc/profile` sets no umask today, and the PAM module it means is part of every Ubuntu, as the next section shows. Add a line and start a new login shell with **`bash -l`**:

```console runnable
$ printf 'umask 027\n' >> ~/.profile

$ bash -l -c umask
0027

$ bash -lic umask
0027
```

A login shell, and an interactive one, both start with 027. Every program you start from them inherits it. Take the line out again:

```console runnable
$ sed -i '/^umask 027$/d' ~/.profile

$ bash -l -c umask
0022
```

## For every login on the machine

A login does not go through `~/.profile` alone. In the lab machine, log in and look:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ umask
0002

$ id
uid=1000(learner) gid=1000(learner) groups=1000(learner),27(sudo),999(docker)
```

The lab login's umask is 0002, where the node's terminal has 0022. A login runs PAM's session modules, and Ubuntu's include **`pam_umask`**:

```console runnable
$ grep -rn pam_umask /etc/pam.d/
/etc/pam.d/common-session-noninteractive:23:# The pam_umask module will set the umask according to the system default in
/etc/pam.d/common-session-noninteractive:26:# See "man pam_umask".
/etc/pam.d/common-session-noninteractive:27:session optional			pam_umask.so
/etc/pam.d/common-session:22:# The pam_umask module will set the umask according to the system default in
/etc/pam.d/common-session:25:# See "man pam_umask".
/etc/pam.d/common-session:26:session optional			pam_umask.so

$ grep -n -E '^(UMASK|USERGROUPS_ENAB)' /etc/login.defs
192:USERGROUPS_ENAB yes

$ exit
logout
```

`pam_umask` looks for a umask in four places, and takes the first it finds:

1. a `umask=` entry in the account's comment field in `/etc/passwd`;
2. a `umask=` argument on its own line in the PAM file;
3. **`UMASK`** in `/etc/login.defs`;
4. `UMASK=` in `/etc/default/login`.

Ubuntu 26.04 has none of them: its `login.defs` no longer has a `UMASK` line, and there is no `/etc/default/login`. So the login keeps the 0022 it started with. Then **`USERGROUPS_ENAB yes`** applies the *user private group* rule: for an account other than root whose primary group has its own name, the group's bits of the mask are made the same as the owner's. `learner`'s group is `learner`, so 022 became 002. Nobody else is in a private group, so giving it write costs nothing, and it lets the shared group directories of the *Special bits* lesson work: files made there are writable by the whole group.

Set a machine-wide default by adding `UMASK` to `login.defs`, and log in again:

```console runnable
$ lab run 'printf "UMASK\t\t027\n" >> /etc/login.defs'

$ lab run 'grep -n "^UMASK" /etc/login.defs'
193:UMASK		027

$ lab
Ubuntu 26.04 LTS

$ umask
0007

$ exit
logout
```

027 came in, and the private group rule made it 007 for `learner`. Root is never under that rule, and nor is an account without a group of its own. `useradd -N -g users` makes one whose primary group is the shared `users`. **`su - NAME`** starts a login as NAME, through PAM like any other, and prints the machine's welcome line first:

```console runnable
$ lab run 'su - root -c umask'
0027

$ lab run 'useradd -m -s /bin/bash -N -g users tomas'

$ lab run 'su - tomas -c umask'
Ubuntu 26.04 LTS

0027
```

### For one account

The first place `pam_umask` looks is the account's own entry. **`chfn -o`** sets the *other* part of the comment field, and `umask=` there wins over `login.defs`:

```console runnable
$ lab run 'chfn -o umask=077 tomas'

$ lab run 'getent passwd tomas'
tomas:x:1001:100:,,,,umask=077:/home/tomas:/bin/bash

$ lab run 'su - tomas -c umask'
Ubuntu 26.04 LTS

0077
```

The comment field is split on commas: full name, room, work phone, home phone, and other. `chfn -o` filled the fifth and left the first four empty. Unlike a line in `~/.profile`, which tomas may edit, this one only root can change.

### Services

A service does not log in, so `pam_umask` never runs for it. systemd gives it the **`UMask=`** its unit sets, 0022 unless the unit says otherwise:

```console runnable
$ lab run 'systemd-run --wait --pipe -q sh -c umask'
0022

$ lab run 'systemctl show -p UMask systemd-journald.service'
UMask=0022

$ lab stop
```

Units, and `UMask=` in them, are the [[systemd]] module's.

## Where a umask comes from

| Where | Applies to | How |
|---|---|---|
| `umask` in a shell | that shell, and what it starts | `umask 027` |
| the top of a script | the script, and what it starts | `umask 077` |
| `~/.profile` | your login shells | a `umask` line |
| `UMASK` in `/etc/login.defs` | every login, through `pam_umask` | `UMASK 027` |
| `USERGROUPS_ENAB yes` in `/etc/login.defs` | logins of accounts with a group of their own | the group's bits made the owner's |
| `umask=` in the comment field | one account's logins | `chfn -o umask=077 NAME` |
| `UMask=` in a unit | one systemd service | the unit file |

```quiz
id: um-predict
question: "Your umask is 033. What mode does  touch new.txt  give the new file?"
options:
  - "633"
  - text: "644"
    correct: true
  - "744"
  - "600"
explanation: "touch asks for 666. A 3 in the mask clears write and execute, and the file never asked for execute, so only write goes: rw-r--r--, 644. Subtracting digits gives the wrong 633."
```

```quiz
id: um-own-process
question: "backup.sh starts with  umask 077 . You run ./backup.sh from a shell whose umask is 022. What is your shell's umask afterwards?"
options:
  - text: "022: the script ran in its own process, and its umask went with it"
    correct: true
  - "077: the script changed it"
  - "077 until you log out"
  - "000: umask is reset when a script ends"
explanation: "A umask belongs to a process. The script's process changed its own and passed it to whatever it started; the shell that started it keeps its own. Only a script read with . or source runs in your shell, and would change it."
```

```quiz
id: um-upg
question: "/etc/login.defs has  UMASK 022  and  USERGROUPS_ENAB yes . amira's primary group is amira. What umask does her login get?"
options:
  - "022"
  - text: "002"
    correct: true
  - "000"
  - "027"
explanation: "With USERGROUPS_ENAB yes, pam_umask copies the owner's bits of the mask to the group's for an account, not root, whose primary group has its name. The owner's digit is 0, so the group's becomes 0 too: 002."
```

```quiz
id: um-cp
question: "Your umask is 022. You run  cp key.pem copy.pem , and key.pem is  rw------- . What is copy.pem's mode?"
options:
  - "644: a new file gets 666 less the umask"
  - text: "600: cp asks for the source's mode, and the umask takes nothing more from it"
    correct: true
  - "666"
  - "It depends on who owns key.pem"
explanation: "cp asks for the source's mode, and the umask can only take bits away from that. 600 less 022 is still 600. Under umask 077, a 750 source would come out 700."
```

```mistakes
- **Subtracting the umask from 666.** It is a mask, bit by bit. 033 gives 644, not 633, and no umask ever adds `x` to a file.
- **Expecting a new umask to change existing files.** It works only when a file is made. `chmod` changes what is there.
- **Running `umask` in a script and expecting your shell to keep it.** The script's process has its own. Put it in `~/.profile` for your logins, or source the file with `.`.
- **Setting `UMASK 022` in `/etc/login.defs` and expecting 022 everywhere.** With `USERGROUPS_ENAB yes`, accounts with a group of their own get 002. Root, and accounts that share a group, get the value as written.
- **Expecting a login's umask in a service.** A service never logs in. Set `UMask=` in its unit.
- **Leaving the mode of a secret to the umask.** Another user's umask, or a `cp`, may differ. Make the file with `install -m 600`, or set `umask 077` at the top of the script that writes it.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/users-and-permissions/umask-and-defaults`, and the last one in the lab machine.

```task
id: um-script
title: A script that keeps its output private
goal: |
  `~/lab/users-and-permissions/umask-and-defaults/export.sh` writes the names of the accounts into `accounts.txt` next to it. Make it create `accounts.txt` as `rw-------`, whatever umask the shell that runs it has, without a `chmod` in the script.
setup: |
  mkdir -p /home/learner/lab/users-and-permissions/umask-and-defaults
  cd /home/learner/lab/users-and-permissions/umask-and-defaults && rm -f accounts.txt export.sh && printf '%s\n' '#!/bin/sh' '# writes the names of the accounts into accounts.txt, next to this script' 'cd "$(dirname "$0")" || exit 1' 'getent passwd | cut -d: -f1 > accounts.txt' > export.sh && chmod 755 export.sh
hints:
  - 'A redirection asks for 666, and the umask of the process running the script decides the rest.'
  - 'A `umask` line in the script changes the script''s own process only, before it writes anything.'
  - 'Put it after the `#!` line: `sed -i ''2i umask 077'' export.sh` inserts it as line 2.'
checks:
  - name: under umask 000, export.sh makes accounts.txt rw-------
    run: cd /home/learner/lab/users-and-permissions/umask-and-defaults && rm -f accounts.txt && (umask 0; sh export.sh) && stat -c '%A %n' accounts.txt
    expect: -rw------- accounts.txt
  - name: under umask 022 too, the list is still there, and the script has no chmod
    run: cd /home/learner/lab/users-and-permissions/umask-and-defaults && rm -f accounts.txt && (umask 022; sh export.sh) && stat -c '%A' accounts.txt && grep -c -x learner accounts.txt; grep -c -w chmod export.sh
    expect: |
      -rw-------
      1
      0
solution: |
  cd ~/lab/users-and-permissions/umask-and-defaults
  sed -i '2i umask 077' export.sh
  ./export.sh
  ls -l accounts.txt
```

```task
id: um-profile
title: Private by default
goal: |
  Make every new login shell of yours start with the umask that makes new files `rw-------` and new directories `rwx------`. The terminal you have open may keep its umask.
setup: |
  sed -i '/^[[:space:]]*umask[[:space:]]/d' /home/learner/.profile /home/learner/.bashrc
hints:
  - 'Work out the mask that clears every bit of the group''s and the others''.'
  - 'A login shell reads `~/.profile`. Add a line to its end.'
  - '`bash -l -c umask` starts a new login shell and prints what it got.'
checks:
  - name: a new login shell starts with umask 0077
    run: cd /home/learner && bash -lic umask 2>/dev/null | grep -E '^[0-7]{4}$'
    expect: "0077"
solution: |
  printf 'umask 077\n' >> ~/.profile
  bash -l -c umask
```

```task
id: um-lab-defaults
title: A default for the machine, and one exception
goal: |
  In the lab machine, the accounts `tomas` and `lin` share the group `users`. Make every login there start with umask 027 by default, set in `/etc/login.defs`, and make `tomas`'s logins start with 077 instead.
setup: |
  lab stop
  lab run 'useradd -m -s /bin/bash -N -g users tomas && useradd -m -s /bin/bash -N -g users lin'
hints:
  - '`/etc/login.defs` has no `UMASK` line today: add one, `UMASK` and the value. `sed` replacing a line that is not there changes nothing.'
  - '`pam_umask` reads a `umask=` entry in the account''s comment field before `login.defs`: `chfn -o` sets it.'
  - '`lab run ''su - lin -c umask''` shows what a login of `lin` gets.'
checks:
  - name: root's and lin's logins start with 0027
    run: lab run 'su - root -c umask; su - lin -c umask' | grep -E '^[0-7]{4}$'
    expect: |
      0027
      0027
  - name: tomas's logins start with 0077
    run: lab run 'su - tomas -c umask' | grep -E '^[0-7]{4}$'
    expect: "0077"
solution: |
  lab run 'printf "UMASK\t\t027\n" >> /etc/login.defs'
  lab run 'chfn -o umask=077 tomas'
  lab run 'su - lin -c umask; su - tomas -c umask'
```
