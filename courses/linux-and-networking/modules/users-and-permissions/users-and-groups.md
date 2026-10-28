---
id: users-and-groups
title: Users and groups
summary: "Every process runs as a user, and every file belongs to one. Read who you are with id and groups, read /etc/passwd, /etc/group and /etc/shadow field by field, look accounts up with getent and see where it looks, and tell a locked password from none at all. Then meet the lab machine, a second Ubuntu inside your node, where you set passwords with passwd and see your login with who, w, users, pinky and logname."
minutes: 45
objectives:
  - Read your identity with `id`, `groups` and `whoami`, and say what a UID, a primary group and a supplementary group are
  - Read `/etc/passwd` field by field, and say which UIDs belong to people and which to the system
  - Look accounts and groups up with `getent`, and read in `/etc/nsswitch.conf` where it looks
  - Read `/etc/group` and `/etc/gshadow`, and find every member of a group, those it is the primary group of included
  - Read `/etc/shadow`, its hash and the method that made it, a locked or unset password, and the dates kept in days
  - Open a login in the lab machine with `lab`, set and change passwords with `passwd`, and see the login with `who`, `w`, `users`, `pinky` and `logname`
sources:
  - title: "passwd(5)"
    url: https://man7.org/linux/man-pages/man5/passwd.5.html
  - title: "group(5)"
    url: https://man7.org/linux/man-pages/man5/group.5.html
  - title: "shadow(5)"
    url: https://man7.org/linux/man-pages/man5/shadow.5.html
  - title: "gshadow(5)"
    url: https://manpages.debian.org/unstable/passwd/gshadow.5.en.html
  - title: "getent(1)"
    url: https://man7.org/linux/man-pages/man1/getent.1.html
  - title: "nsswitch.conf(5)"
    url: https://man7.org/linux/man-pages/man5/nsswitch.conf.5.html
  - title: "passwd(1)"
    url: https://manpages.debian.org/unstable/passwd/passwd.1.en.html
  - title: "crypt(5)"
    url: https://manpages.debian.org/unstable/libcrypt-dev/crypt.5.en.html
  - title: "GNU coreutils: User information"
    url: https://www.gnu.org/software/coreutils/manual/html_node/User-information.html
  - title: "LPIC-1 objectives 107.1 and 110.2"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "credentials(7)"
    url: https://man7.org/linux/man-pages/man7/credentials.7.html
    kind: docs
    note: "What the kernel keeps for each process: its real and effective user and group IDs and its supplementary groups, the numbers id prints."
---

## Who you are

Every process on Linux runs as a *user*, and every file belongs to one. The kernel knows a user only as a number, the **user ID** or **UID**; the names are for people. **`id`** prints the numbers your shell runs with, and the name of each:

```console runnable
$ mkdir -p ~/lab/users-and-permissions/users-and-groups

$ cd ~/lab/users-and-permissions/users-and-groups

$ id
uid=1000(learner) gid=1000(learner) groups=1000(learner),27(sudo),999(docker)
```

- **`uid=1000(learner)`**: your UID is 1000, and its name is `learner`.
- **`gid=1000(learner)`**: your **primary group**, group ID 1000, also named `learner`. A file you make belongs to you and to this group.
- **`groups=…`**: every group you are in. The first is the primary group again. The others are **supplementary groups**, which give you their rights too: being in `sudo` lets you run commands as root with `sudo`, and being in `docker` lets you use Docker.

`id` prints each part alone, as a number, or with **`-n`** as a name, which is what a script wants:

```console runnable
$ id -un; id -u; id -gn; id -g; id -G; id -Gn
learner
1000
learner
1000
1000 27 999
learner sudo docker
```

`-u` is the user, `-g` the primary group, and `-G` every group. **`groups`** prints what `id -Gn` does, and **`whoami`** what `id -un` does. `id` and `groups` take another user's name too:

```console runnable
$ groups
learner sudo docker

$ whoami
learner

$ id root
uid=0(root) gid=0(root) groups=0(root)

$ groups root
root : root
```

UID **0** is **root**, the administrator. The kernel lets UID 0 past every permission check, so what makes root root is the number, not the name. With another user's name, `groups` prints the name first, then a colon.

## /etc/passwd

The names come from **`/etc/passwd`**, one line per account. Everyone may read it, since every `ls -l` needs it to turn a file's UID into a name:

```console runnable
$ head -5 /etc/passwd
root:x:0:0:root:/root:/usr/bin/zsh
daemon:x:1:1:daemon:/usr/sbin:/usr/sbin/nologin
bin:x:2:2:bin:/bin:/usr/sbin/nologin
sys:x:3:3:sys:/dev:/usr/sbin/nologin
sync:x:4:65534:sync:/bin:/bin/sync

$ grep -n learner /etc/passwd
19:learner:x:1000:1000::/home/learner:/usr/bin/zsh
```

Each line has seven fields, split by `:`. Here is `learner`'s line taken apart:

| Field | `learner`'s | What it is |
|---|---|---|
| 1. Name | `learner` | The login name. |
| 2. Password | `x` | `x` says the password is kept in `/etc/shadow`, which only root may read. A hash here could be read by anyone. |
| 3. UID | `1000` | The user ID. |
| 4. GID | `1000` | The primary group's ID, a group in `/etc/group`. |
| 5. Comment | *(empty)* | Called *GECOS*: the person's full name, and for some tools a room and phone numbers, split by commas. `daemon`'s is `daemon`. |
| 6. Home | `/home/learner` | The home directory, `~`, where a login starts. |
| 7. Shell | `/usr/bin/zsh` | The program a login runs. |

The node gives `learner` and `root` zsh, the shell the sandbox's other courses use. This course's terminal starts Bash for you instead, and in the lab machine below every account's login shell is Bash. Most accounts have **`/usr/sbin/nologin`**, a program that refuses politely:

```console runnable
$ /usr/sbin/nologin; echo "status $?"
This account is currently not available.
status 1
```

Those are **system accounts**. `daemon`, `bin` and the rest exist so that programs and files can belong to a user that is not a person, and their login shell is what keeps anyone from logging in as them. Count them:

```console runnable
$ wc -l /etc/passwd
24 /etc/passwd

$ grep -c /usr/sbin/nologin /etc/passwd
21

$ grep -v nologin /etc/passwd
root:x:0:0:root:/root:/usr/bin/zsh
sync:x:4:65534:sync:/bin:/bin/sync
learner:x:1000:1000::/home/learner:/usr/bin/zsh
```

Of 24 accounts, 21 have `nologin`. `sync`'s shell is `/bin/sync`, which writes the disks' pending data and exits, so a login as `sync` ends at once. Another common shell for such accounts is **`/bin/false`**, which does what `nologin` does without the message. Only `root` and `learner` can start a shell.

The UID says which kind an account is. **`/etc/login.defs`** sets the ranges `useradd` picks numbers from:

```console runnable
$ grep -E '^#?(SYS_)?UID_(MIN|MAX)' /etc/login.defs
UID_MIN			 1000
UID_MAX			60000
#SYS_UID_MIN		  101
#SYS_UID_MAX		  999
```

A `#` makes a line a comment, so `SYS_UID_MIN` and `SYS_UID_MAX` are shown at the values `useradd` uses when nothing sets them.

| UIDs | Who |
|---|---|
| 0 | root |
| 1 to 99 | System accounts Debian fixes in advance, the same on every Debian and Ubuntu machine: `daemon` is 1 and `bin` 2 |
| 100 to 999 | System accounts a package makes when it is installed (`SYS_UID_MIN` to `SYS_UID_MAX`) |
| 1000 to 60000 | People (`UID_MIN` to `UID_MAX`). The first person's account on a machine gets 1000 |
| 65534 | `nobody`, a user that owns nothing, for processes that should have no rights at all |

Other distributions draw the lines elsewhere: older Red Hat systems started people at 500.

## getent, and where it looks

`grep` on `/etc/passwd` works on this machine, but accounts can come from elsewhere: a directory server, say, for a company's thousands of users. **`getent`** asks the system's own account lookup, the one `ls` and `login` use, and prints the answer in the file's format:

```console runnable
$ getent passwd learner
learner:x:1000:1000::/home/learner:/usr/bin/zsh

$ getent passwd 1000
learner:x:1000:1000::/home/learner:/usr/bin/zsh

$ getent passwd nobody
nobody:x:65534:65534:nobody:/nonexistent:/usr/sbin/nologin

$ getent passwd nosuchuser; echo "status $?"
status 2
```

It takes a name or a number. When there is no such account it prints nothing and exits with status **2**, which a script can test. The first word is the *database*: `passwd`, `group`, `shadow`, `hosts` and others. Where each database looks is set in **`/etc/nsswitch.conf`**, the *name service switch*:

```console runnable
$ grep -E '^(passwd|group|shadow|gshadow):' /etc/nsswitch.conf
passwd:         files
group:          files
shadow:         files
gshadow:        files
```

**`files`** means the files in `/etc`. A machine that takes accounts from a directory adds a source after it, such as `passwd: files ldap` or `files sss`, and `getent passwd` with no name then lists the accounts from both; [[directory-services]] sets one up. Here the two agree, line for line:

```console runnable
$ getent passwd | wc -l
24
```

## /etc/group

Groups are in **`/etc/group`**, four fields a line:

```console runnable
$ grep -E '^(sudo|users|docker|learner):' /etc/group
sudo:x:27:learner
users:x:100:
docker:x:999:learner
learner:x:1000:

$ getent group 27
sudo:x:27:learner
```

| Field | `sudo`'s | What it is |
|---|---|---|
| 1. Name | `sudo` | The group's name. |
| 2. Password | `x` | Kept in `/etc/gshadow`. Group passwords are hardly ever used. |
| 3. GID | `27` | The group ID. |
| 4. Members | `learner` | The users who have it as a **supplementary** group, split by commas. |

The members field lists supplementary members only. `learner` is in the group `learner`, as `id` showed, yet that line's members field is empty: `learner` has it as its *primary* group, and that is recorded in `/etc/passwd`'s fourth field, not here. So to find everyone in a group, read both files: the group's member list, and every account whose GID is the group's.

The group `learner`, with the user's name and number and nobody else in it, is a **user private group**. Ubuntu makes one for each person (`USERGROUPS_ENAB yes` in `/etc/login.defs`), so a file you make belongs to a group only you are in, and sharing a file with a team means giving it to the team's group on purpose. The *Special bits* lesson of this module builds a shared directory that way.

## /etc/shadow and /etc/gshadow

The password hashes are in **`/etc/shadow`**, and the groups' in **`/etc/gshadow`**. Neither is yours to read:

```console runnable
$ ls -l /etc/passwd /etc/group /etc/shadow /etc/gshadow
-rw-r--r-- 1 root root    619 Oct 28 03:24 /etc/group
-rw-r----- 1 root shadow  523 Oct 28 03:24 /etc/gshadow
-rw-r--r-- 1 root root   1204 Oct 28 03:24 /etc/passwd
-rw-r----- 1 root shadow  625 Oct 28 03:24 /etc/shadow

$ cat /etc/shadow
cat: /etc/shadow: Permission denied
```

`/etc/passwd` and `/etc/group` are `rw-r--r--`: everyone reads them. `/etc/shadow` and `/etc/gshadow` are `rw-r-----` with the group **`shadow`**: root writes them, members of `shadow` read them, and everyone else is refused. *Permissions and ownership*, two lessons on, reads those letters. With `sudo` you may read them, by `grep` or by `getent shadow`:

```console runnable
$ sudo grep -E '^(root|daemon|nobody|learner):' /etc/shadow
root:*:20723:0:99999:7:::
daemon:*:20723:0:99999:7:::
nobody:*:20723:0:99999:7:::
learner:!:20744:0:99999:7:::

$ sudo getent shadow learner
learner:!:20744:0:99999:7:::
```

Each line has nine fields:

| Field | `learner`'s | What it is |
|---|---|---|
| 1. Name | `learner` | The account. |
| 2. Password | `!` | The hash, or a mark that no password can match, as below. |
| 3. Last changed | `20744` | The day the password last changed, counted in **days since 1970-01-01**. |
| 4. Minimum | `0` | Days before it may be changed again. 0 means any time. |
| 5. Maximum | `99999` | Days after which it must be changed. 99999 days is 273 years: never. |
| 6. Warning | `7` | Days of warning before it must be changed. |
| 7. Inactive | *(empty)* | Days after that during which a login is still let in, to change it. |
| 8. Expires | *(empty)* | The day the account itself stops working, in days since 1970. |
| 9. Reserved | *(empty)* | Kept for future use. |

`date` turns a day count into a date: multiply by the 86400 seconds in a day, and give it the seconds after an `@`:

```console runnable
$ date -d @$((20744 * 86400)) +%F
2026-10-18
```

That is the day the sandbox's image was built. Fields 4 to 8 are *password aging*, which [[system-security]] sets with `chage`. Field 2 is what decides a login:

| Field 2 | Means |
|---|---|
| `$y$j9T$…$…` | A hash: the password that hashes to it logs you in |
| `*` | No password was ever set, and none can match |
| `!`, or `!` before a hash | **Locked**: no hash starts with `!`, so no password matches. `!` before a hash keeps the hash for an unlock |
| *(empty)* | **No password is asked for at all.** Most login programs refuse such an account, but never leave one |

`learner` has `!`, so no password works for it, which is why the course's terminal never asks you for one and its `sudo` is set to need none. `/etc/gshadow` has four fields: the group's name, its password, its administrators, and its members:

```console runnable
$ sudo grep -E '^(sudo|learner):' /etc/gshadow
sudo:*::learner
learner:!::
```

```figure login-account-files
A login as learner reads three files in /etc. /etc/passwd, which everyone may read, gives learner's UID 1000, its primary group 1000, its home and its shell, and has an x in the password field. /etc/shadow, which only root and the shadow group may read, gives the hash: $y$ for yescrypt, the salt and the hash, and the day it last changed; the typed password, hashed with that salt, must match it. /etc/group gives the groups that list learner as a member, sudo 27 and docker 999, and the name of group 1000. The shell then runs with uid 1000, gid 1000 and groups 1000, 27 and 999, as id prints them. /etc/gshadow, with the groups' passwords and administrators, is not read at a login.
```

## The lab machine

Setting passwords, making accounts and logging in need a machine where a broken account breaks nothing. Your node is a container: its accounts are what the sandbox itself runs on, and nothing in it handles logins. So from this lesson on, some lessons work in the **lab machine**, a full Ubuntu with systemd running it, started inside your node from the node's own files. **`lab`** starts it if it is not running yet, and logs you in as `learner`:

```console runnable
$ lab
Ubuntu 26.04 LTS
```

The prompt now says **`learner@lab1`**: you are in the machine, and every command you type runs there until `exit` takes you back to `node1`. Four things to know about it:

- It is a copy of the node, so the same programs are there, and the same `learner` with the same `sudo`. Its login shell is Bash for every account.
- **`~/lab` is one folder** in both: a file you make there is in the node too. Anything else you change belongs to the machine alone.
- **`lab stop`**, run in the node, shuts the machine down, and everything it changed goes with it: the next `lab` starts a fresh copy. Moving to another lesson does the same.
- **`lab run COMMAND`**, run in the node, runs a command in the machine as root and prints what it prints. The checks in this course use it to look inside the machine.

In the machine, `learner` is locked just as in the node:

```console runnable
$ sudo getent shadow learner
learner:!:20744:0:99999:7:::

$ sudo passwd -S learner
learner L 2026-10-18 0 99999 7 -1
```

**`passwd -S`** prints a password's status: the name, then **`L`** for locked, **`P`** for a usable password or **`NP`** for none, the day it last changed, and fields 4 to 7 of the shadow line, with `-1` where one is empty. Only root may ask about another account.

## Setting a password

As root, **`passwd USER`** sets that account's password without asking for the old one. It asks for the new one twice, and shows nothing while you type:

```console
$ sudo passwd learner
New password:
Retype new password:
passwd: password updated successfully
```

A script cannot type at a prompt. **`--stdin`**, or **`-s`**, makes `passwd` read the new password from standard input instead, once, and print nothing when it works:

```console runnable
$ printf '%s\n' Lab-pass-2026 | sudo passwd -s learner

$ sudo getent shadow learner
learner:$y$j9T$k9l3FVCFLIIm5pU2Nz/l8.$2ie2xJ06r41ye6BtuuJZD.LR8FgjyP8l9pM46hbO5U1:20754:0:99999:7:::

$ sudo passwd -S learner
learner P 2026-10-28 0 99999 7 -1
```

The status is now `P`, and field 3 is today. The hash has three parts after `$y$`, each ended by a `$`:

- **`y`** names the method, *yescrypt*, which `ENCRYPT_METHOD YESCRYPT` in `/etc/login.defs` chose. Older systems show **`$6$`**, SHA-512, and **`$1$`** is MD5, too weak to keep.
- **`j9T`** is yescrypt's cost: how much work each guess takes.
- **`k9l3FVCFLIIm5pU2Nz/l8.`** is the **salt**, random characters picked by this `passwd` and kept with the hash.
- **`2ie2…U1`** is the hash itself.

Your hash differs from this one though the password is the same, because your `passwd` picked another salt. So two accounts with one password have different hashes, and nobody can look a hash up in a table of common passwords worked out in advance.

You change your own password with plain **`passwd`**. It asks for your current password first, and turns a weak one down:

```console
$ passwd
Changing password for learner.
Current password:
New password:
Retype new password:
You must choose a longer password.
New password:
Retype new password:
passwd: password updated successfully
```

The first new password here was `abc`. `pam_unix`, the part of the system that checks passwords, wants at least six characters, and one not too like the old. Root's `passwd USER` checks less.

**`passwd -l`** locks a password and **`-u`** unlocks it. Locking puts a `!` before the hash and keeps it, so unlocking brings the same password back:

```console runnable
$ sudo passwd -l learner
passwd: password changed.

$ sudo getent shadow learner | cut -c1-16
learner:!$y$j9T$

$ sudo passwd -S learner
learner L 2026-10-28 0 99999 7 -1

$ sudo passwd -u learner
passwd: password changed.

$ sudo passwd -S learner
learner P 2026-10-28 0 99999 7 -1
```

## Who is logged in

Your `lab` is a login, and the machine records it. Four commands read the record:

```console runnable
$ tty
/dev/pts/1

$ who
learner  pts/1        2026-10-28 03:25

$ who -H
NAME     LINE         TIME             COMMENT
learner  pts/1        2026-10-28 03:25

$ users
learner
```

- **`tty`** prints the terminal device you type into, here `/dev/pts/1`, a *pseudo-terminal*: a terminal made by a program rather than a screen and keyboard.
- **`who`** lists each login: the user, the terminal, and when it began. **`-H`** adds headings. For a login over the network, `COMMENT` says where from.
- **`users`** prints only the names, once per login, on one line.

**`w`** adds what each login is doing, and how busy the machine is:

```console runnable
$ w
 03:25:18 up 17:50,  1 user,  load average: 0.15, 0.18, 0.18
USER     TTY      FROM             LOGIN@   IDLE   JCPU   PCPU  WHAT
learner  pts/1    -                03:25    1.00s  0.03s   ?    w
```

The first line is what `uptime` prints: the time, how long the kernel has been up, the number of logins, and the load averages [[processes]] reads. Then one line per login: its terminal, where it came from, when it began, how long since you last typed (`IDLE`), the processor time used by every process on that terminal (`JCPU`) and by the current one (`PCPU`), and the current command (`WHAT`), which is `w` itself.

**`pinky`** is a short form of the old `finger`, with the full name from field 5 of `/etc/passwd`, empty for `learner`. **`logname`** prints the name you logged in as, which stays `learner` even after you switch to another user:

```console runnable
$ pinky
Login    Name                 TTY      Idle   When             Where
learner                      *pts/1           2026-10-28 03:25

$ logname
learner
```

The `*` before `pts/1` says other users may not write messages to your terminal. Now leave the machine. In the node, the same commands find no login at all:

```console runnable
$ exit
logout

$ who

$ logname
logname: no login name
```

The node's terminal is not a login: the runner starts its shell in the container directly, and nothing records it. That is one more reason the accounts lessons use the lab machine.

From the node, **`lab run`** reads the machine as root, and **`lab stop`** throws away everything it changed:

```console runnable
$ lab run 'passwd -S learner'
learner P 2026-10-28 0 99999 7 -1

$ lab run 'id -un; hostname'
root
lab1

$ lab stop

$ lab run 'passwd -S learner'
learner L 2026-10-18 0 99999 7 -1
```

After the stop, `lab run` booted a fresh machine, in which `learner` is locked again.

## The four files

| File | One line per | Fields | Who may read it |
|---|---|---|---|
| `/etc/passwd` | account | name, `x`, UID, GID, comment, home, shell | everyone |
| `/etc/shadow` | account | name, hash, last change, min, max, warn, inactive, expires, reserved | root and `shadow` |
| `/etc/group` | group | name, `x`, GID, supplementary members | everyone |
| `/etc/gshadow` | group | name, password, administrators, members | root and `shadow` |

```quiz
id: ug-primary-members
question: "/etc/group has  devs:x:1100:tomas,lin  and /etc/passwd has  deploy:x:998:1100:Deploy bot:/srv/deploy:/bin/sh . Who is in the group devs?"
options:
  - "tomas and lin"
  - text: "tomas, lin and deploy"
    correct: true
  - "Only deploy"
  - "Nobody, until they log in again"
explanation: "The members field lists supplementary members only. deploy's fourth field in /etc/passwd is 1100, so devs is its primary group: it is in the group without being listed. id deploy shows both kinds."
```

```quiz
id: ug-shadow-mark
question: "Which password field in /etc/shadow lets an account log in without being asked for a password?"
options:
  - "*"
  - "!"
  - "!$y$j9T$…"
  - text: "An empty field"
    correct: true
explanation: "An empty field means no password is asked for. Most login programs refuse it, but it must never be left. * means none was ever set and ! means locked; with either, no password can match."
```

```quiz
id: ug-getent-why
question: "Why does a script look an account up with  getent passwd NAME  rather than  grep NAME /etc/passwd ?"
options:
  - text: "getent asks the lookup the system itself uses, which may read a directory server as well as the file"
    correct: true
  - "grep cannot read /etc/passwd without sudo"
  - "getent also prints the password hash"
  - "getent is faster on a small file"
explanation: "/etc/nsswitch.conf says where accounts come from, and getent follows it. On a machine that takes its users from LDAP, grep finds only the local ones. getent passwd prints the x from /etc/passwd, never a hash."
```

```quiz
id: ug-salt
question: "Two accounts have the same password. Why do their /etc/shadow hashes differ?"
options:
  - "The hash includes the account's name"
  - text: "Each hash was made with its own random salt, which is kept in the field"
    correct: true
  - "yescrypt makes a new hash every time the file is read"
  - "One of them is locked"
explanation: "passwd picks a random salt for each hash and stores it between the $ signs. The same password with another salt gives another hash, so no table worked out in advance can turn a hash back into a password."
```

```mistakes
- **Reading the members field as the whole group.** `/etc/group`'s fourth field leaves out everyone who has the group as their primary group. Read `/etc/passwd`'s fourth field too, or ask `id USER`, which shows both.
- **Taking `*` or `!` for a password.** Neither is a hash: `*` means none was ever set, `!` means locked. Such an account cannot log in with a password, though it may still log in with an SSH key, which never asks for one.
- **Editing `/etc/passwd` or `/etc/shadow` in an editor.** A slip in either can stop every login. The next lesson's `useradd`, `usermod` and `passwd` change them safely, and `vipw` and `vigr` lock the files while you edit.
- **`grep NAME /etc/passwd` in a script.** It matches other names that contain NAME, and misses accounts from a directory server. Use `getent passwd NAME`.
- **Expecting the lab machine to keep your changes.** `lab stop`, or moving to another lesson, throws away everything it changed outside `~/lab`.
```

## Practice

These tasks run in your sandbox. Do them in the terminal, then press **Check my work**. Each one works in `~/lab/users-and-permissions/users-and-groups`, and the last one in the lab machine.

```task
id: ug-login-accounts
title: Which accounts can log in
goal: |
  `~/lab/users-and-permissions/users-and-groups/old-server/etc` holds `passwd` and `shadow`, copied from another machine. Write the names of the accounts that can log in there by typing a password, one per line, into `~/lab/users-and-permissions/users-and-groups/can-log-in.txt`. Such an account has a hash that a password can match, and a login shell that starts a shell.
setup: |
  mkdir -p /home/learner/lab/users-and-permissions/users-and-groups/old-server/etc
  cd /home/learner/lab/users-and-permissions/users-and-groups && rm -f can-log-in.txt && printf '%s\n' 'root:x:0:0:root:/root:/bin/bash' 'daemon:x:1:1:daemon:/usr/sbin:/usr/sbin/nologin' 'www-data:x:33:33:www-data:/var/www:/usr/sbin/nologin' 'postgres:x:110:118:PostgreSQL administrator:/var/lib/postgresql:/bin/bash' 'deploy:x:998:1100:Deploy bot:/srv/deploy:/bin/sh' 'amira:x:1000:1000:Amira Haddad,,,:/home/amira:/bin/bash' 'tomas:x:1001:1001:Tomas Berg:/home/tomas:/usr/bin/zsh' 'lin:x:1002:1002::/home/lin:/bin/bash' 'olek:x:1003:1003:Olek (left 2025):/home/olek:/usr/sbin/nologin' > old-server/etc/passwd
  cd /home/learner/lab/users-and-permissions/users-and-groups && printf '%s\n' 'root:*:20100:0:99999:7:::' 'daemon:*:20100:0:99999:7:::' 'www-data:*:20100:0:99999:7:::' 'postgres:!:20110:0:99999:7:::' 'deploy:$y$j9T$Qm4rT0uV$3kq8yH0aZpLx2sW9cVbN1mE7tR5oP4iU6yT3rE2wQ1:20300:0:99999:7:::' 'amira:$y$j9T$aB3dE5fG$9hJ2kL4mN6pQ8rS0tU1vW3xY5zA7bC9dE1fG3hJ5kL7:20350:0:99999:7:::' 'tomas:$6$rN4dS4lT$Zk1x8Qw3Er5Ty7Ui9Op1As3Df5Gh7Jk9Lz1Xc3Vb5Nm7Qw9Er1Ty3Ui5Op7As9Df1Gh3Jk5Lz7Xc9Vb1Nm3Q:20200:0:99999:7:::' 'lin:!$y$j9T$Lp0oK9iJ$8uH7yG6tF5rD4eS3wA2qZ1xC0vB9nM8lK7jH6gF5dS4a:20320:0:99999:7:::' 'olek:$y$j9T$Mn2bV3cX$4zA5sD6fG7hJ8kL9qW0eR1tY2uI3oP4aS5dF6gH7jK8l:20250:0:99999:7:::' > old-server/etc/shadow
hints:
  - 'Field 2 of `shadow` is the hash. `*` and `!` match no password, and nor does a hash with `!` before it.'
  - 'Field 7 of `passwd` is the login shell, and `nologin` lets nobody in.'
  - 'An account needs both: a hash that can match, and a shell that lets it in.'
checks:
  - name: can-log-in.txt names the three accounts, in any order
    run: cd /home/learner/lab/users-and-permissions/users-and-groups && test -f can-log-in.txt && sort can-log-in.txt
    expect: |
      amira
      deploy
      tomas
solution: |
  cd ~/lab/users-and-permissions/users-and-groups
  grep -v -E '^[^:]*:[*!]' old-server/etc/shadow | cut -d: -f1
  grep -v nologin old-server/etc/passwd | cut -d: -f1,7
  printf '%s\n' amira deploy tomas > can-log-in.txt
```

```task
id: ug-group-members
title: Everyone in a group
goal: |
  `~/lab/users-and-permissions/users-and-groups/old-server/etc` holds `passwd` and `group` from another machine. Write every account that is in the group `devs` there, as its primary group or as a supplementary one, one name per line, into `~/lab/users-and-permissions/users-and-groups/devs.txt`.
setup: |
  mkdir -p /home/learner/lab/users-and-permissions/users-and-groups/old-server/etc
  cd /home/learner/lab/users-and-permissions/users-and-groups && rm -f devs.txt && printf '%s\n' 'root:x:0:0:root:/root:/bin/bash' 'daemon:x:1:1:daemon:/usr/sbin:/usr/sbin/nologin' 'www-data:x:33:33:www-data:/var/www:/usr/sbin/nologin' 'postgres:x:110:118:PostgreSQL administrator:/var/lib/postgresql:/bin/bash' 'deploy:x:998:1100:Deploy bot:/srv/deploy:/bin/sh' 'amira:x:1000:1000:Amira Haddad,,,:/home/amira:/bin/bash' 'tomas:x:1001:1001:Tomas Berg:/home/tomas:/usr/bin/zsh' 'lin:x:1002:1002::/home/lin:/bin/bash' 'olek:x:1003:1003:Olek (left 2025):/home/olek:/usr/sbin/nologin' > old-server/etc/passwd
  cd /home/learner/lab/users-and-permissions/users-and-groups && printf '%s\n' 'root:x:0:' 'daemon:x:1:' 'sudo:x:27:amira' 'www-data:x:33:' 'postgres:x:118:' 'amira:x:1000:' 'tomas:x:1001:' 'lin:x:1002:' 'olek:x:1003:' 'devs:x:1100:tomas,lin' > old-server/etc/group
hints:
  - '`grep ^devs: old-server/etc/group` gives the group''s number and its supplementary members.'
  - 'An account whose fourth field in `passwd` is that number has `devs` as its primary group, and `group` does not list it.'
checks:
  - name: devs.txt names all three members, in any order
    run: cd /home/learner/lab/users-and-permissions/users-and-groups && test -f devs.txt && sort devs.txt
    expect: |
      deploy
      lin
      tomas
solution: |
  cd ~/lab/users-and-permissions/users-and-groups
  grep ^devs: old-server/etc/group
  grep ':1100:' old-server/etc/passwd
  printf '%s\n' tomas lin deploy > devs.txt
```

```task
id: ug-lab-password
title: A password in the lab machine
goal: |
  In the lab machine, `learner`'s password is locked. Give `learner` the password `Lab-pass-2026` there.
setup: |
  lab stop
hints:
  - '`lab` logs you in to the machine, and `exit` brings you back. Set the password there: the node''s own `learner` stays locked.'
  - 'As root, `sudo passwd learner` sets the password without asking for the old one. It asks twice and shows nothing as you type.'
  - '`sudo passwd -S learner` should then say `P`.'
checks:
  - name: learner's password is usable in the machine, and the node's learner is still locked
    run: lab run 'passwd -S learner' | cut -d' ' -f1,2; sudo -n getent shadow learner | cut -c1-9
    expect: |
      learner P
      learner:!
  - name: and it is Lab-pass-2026
    run: |
      lab run "perl -le 'my \$h = (getpwnam(q(learner)))[1]; print crypt(q(Lab-pass-2026), \$h) eq \$h ? q(matches) : q(differs)'"
    expect: matches
solution: |
  lab run 'printf "%s\n" Lab-pass-2026 | passwd -s learner'
  lab run 'passwd -S learner'
```
