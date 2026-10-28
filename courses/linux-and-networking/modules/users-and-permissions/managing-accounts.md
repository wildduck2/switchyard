---
id: managing-accounts
title: Managing accounts
summary: "Make, change and remove accounts and groups with useradd, usermod, userdel, groupadd, groupmod, groupdel and gpasswd, and with adduser, Debian's front end to them. Fill a new home from /etc/skel, add members without dropping their other groups, make a system account no one can log in to, set passwords in bulk with chpasswd and newusers, and check the account files with pwck and grpck, all in the lab machine."
minutes: 60
objectives:
  - Make accounts with `useradd` and `adduser`, and say what each fills in by default from `useradd -D`, `/etc/login.defs` and `/etc/skel`
  - Make, rename, renumber and remove groups with `groupadd`, `groupmod` and `groupdel`, and add and remove members with `usermod -aG` and `gpasswd`
  - Change an account's shell, comment, name, home, lock and expiry date with `usermod`, `chsh` and `chfn`, and say why a renamed user keeps its old group
  - Make a system account that cannot log in, and tell what `nologin` stops from what it does not
  - Set passwords for many accounts at once with `chpasswd`, `chgpasswd` and `newusers`, and force a change or remove a password with `passwd -e` and `passwd -d`
  - Remove accounts with `userdel`, `userdel -r` and `deluser`, and find what they leave behind
  - Check the account files with `pwck`, `grpck` and `update-passwd`, keep `/etc/shells` with `add-shell` and `remove-shell`, and say what `pwconv`, `pwunconv`, `vipw` and `vigr` are for
sources:
  - title: "useradd(8)"
    url: https://manpages.debian.org/unstable/passwd/useradd.8.en.html
  - title: "usermod(8)"
    url: https://manpages.debian.org/unstable/passwd/usermod.8.en.html
  - title: "userdel(8)"
    url: https://manpages.debian.org/unstable/passwd/userdel.8.en.html
  - title: "groupadd(8)"
    url: https://manpages.debian.org/unstable/passwd/groupadd.8.en.html
  - title: "gpasswd(1)"
    url: https://manpages.debian.org/unstable/passwd/gpasswd.1.en.html
  - title: "adduser(8)"
    url: https://manpages.debian.org/unstable/adduser/adduser.8.en.html
  - title: "newusers(8)"
    url: https://manpages.debian.org/unstable/passwd/newusers.8.en.html
  - title: "pwck(8)"
    url: https://manpages.debian.org/unstable/passwd/pwck.8.en.html
  - title: "login.defs(5)"
    url: https://manpages.debian.org/unstable/login.defs/login.defs.5.en.html
  - title: "LPIC-1 objectives 107.1 and 110.1"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "Debian Policy: users and groups"
    url: https://www.debian.org/doc/debian-policy/ch-opersys.html#users-and-groups
    kind: docs
    note: "Which UIDs and GIDs Debian fixes for every machine, which a package may make for itself, and how a package should make a system account."
---

## In the lab machine

Making and removing accounts changes `/etc`, so this whole lesson works in the lab machine, where `lab stop` throws every change away. Start it:

```console runnable
$ lab
Ubuntu 26.04 LTS
```

Every command below runs in `lab1`, until the last `exit`.

## The defaults

**`useradd`** makes an account. What it fills in when you give it nothing comes from two places. **`useradd -D`** prints the first, `/etc/default/useradd`:

```console runnable
$ useradd -D
GROUP=100
GROUPS=
HOME=/home
INACTIVE=-1
EXPIRE=
SHELL=/bin/sh
SKEL=/etc/skel
USRSKEL=/usr/etc/skel
CREATE_MAIL_SPOOL=no
LOG_INIT=yes
```

- **`HOME=/home`**: a new home is `/home/NAME`.
- **`SHELL=/bin/sh`**: the login shell, unless you give one. On Ubuntu that is `dash`, not Bash.
- **`SKEL=/etc/skel`**: the folder whose files are copied into a new home. `USRSKEL` is a second one, which Ubuntu leaves empty.
- **`GROUP=100`**: the primary group, `users`, used only when user private groups are off. **`GROUPS=`** lists supplementary groups to add, none here.
- **`INACTIVE=-1`** and **`EXPIRE=`**: fields 7 and 8 of the shadow line, empty.
- **`CREATE_MAIL_SPOOL=no`**: no mailbox in `/var/mail`. **`LOG_INIT=yes`**: the new account's old login records are cleared.

The second place is **`/etc/login.defs`**, which you met for the UID ranges:

```console runnable
$ grep -E '^(HOME_MODE|USERGROUPS_ENAB|ENCRYPT_METHOD|GID_MIN|GID_MAX)' /etc/login.defs
HOME_MODE	0750
GID_MIN			 1000
GID_MAX			60000
ENCRYPT_METHOD YESCRYPT
USERGROUPS_ENAB yes
```

A new home gets mode **`0750`**: its owner may do everything, its group may look, and others may not enter. Groups for people are numbered from 1000 to 60000. **`USERGROUPS_ENAB yes`** gives each account a user private group, and removes it with the account. And a password is hashed with yescrypt. Here is what `/etc/skel` holds:

```console runnable
$ ls -A /etc/skel
.bash_logout  .bashrc  .profile
```

The three startup files from [[the-command-line]]: every new home starts with a copy.

## useradd

Give `useradd` what the defaults leave out: **`-m`** to make the home, **`-c`** the comment, and **`-s`** a shell:

```console runnable
$ sudo useradd -m -c 'Amira Haddad' -s /bin/bash amira

$ getent passwd amira
amira:x:1001:1001:Amira Haddad:/home/amira:/bin/bash

$ getent group amira
amira:x:1001:

$ sudo getent shadow amira
amira:!:20754:0:99999:7:::

$ id amira
uid=1001(amira) gid=1001(amira) groups=1001(amira)
```

`useradd` prints nothing when it works. It took the next free UID, 1001, made the group `amira` with the same number, and wrote `!` in the shadow line: the account has no password yet, so nobody can log in to it with one. The home is there, with `/etc/skel`'s files, but at mode 0750 only `amira` and its group may look in:

```console runnable
$ ls -ld /home/amira
drwxr-x--- 2 amira amira 100 Oct 28 03:44 /home/amira

$ ls -A /home/amira
ls: cannot open directory '/home/amira': Permission denied

$ sudo ls -A /home/amira
.bash_logout  .bashrc  .profile
```

Without its options, `useradd` makes a poorer account:

```console runnable
$ sudo useradd tomas

$ getent passwd tomas
tomas:x:1002:1002::/home/tomas:/bin/sh

$ ls -d /home/tomas
ls: cannot access '/home/tomas': No such file or directory

$ sudo useradd tomas; echo "status $?"
useradd: user 'tomas' already exists
status 9

$ sudo userdel tomas
```

`/etc/passwd` names a home that was never made, and the shell is `/bin/sh`. A login as `tomas` would start in `/` with a bare prompt. A name already taken gets exit status **9**, which a script can test. **`userdel`** took `tomas` away again, and its group with it. The options you will use most:

| Option | Sets |
|---|---|
| `-m` | Make the home, from `/etc/skel`. `-M` makes none, whatever the defaults say |
| `-d DIR` | The home's path, instead of `/home/NAME` |
| `-s SHELL` | The login shell |
| `-c TEXT` | The comment, field 5 |
| `-u UID`, `-g GROUP` | The UID, and the primary group instead of a new private one |
| `-G G1,G2` | Supplementary groups |
| `-r` | A system account: a UID below 1000, no aging, no home unless `-m` |
| `-e DATE` | The day the account stops working, `YYYY-MM-DD` |
| `-p HASH` | A hash for field 2, made elsewhere. Never a plain password: it is stored as it is given |

## adduser

Debian and Ubuntu add **`adduser`**, a Perl script in front of `useradd` that does the usual thing without options: it makes the home, gives Bash, and asks for a password and the comment's fields. **`--disabled-password`** skips the password, which leaves `!`, and **`--comment`** gives the comment, so it asks nothing:

```console runnable
$ adduser --version | head -1
adduser version 3.153ubuntu1

$ sudo adduser --disabled-password --comment 'Tomas Berg' tomas

$ getent passwd tomas
tomas:x:1002:1002:Tomas Berg:/home/tomas:/bin/bash

$ ls -ld /home/tomas
drwxr-x--- 2 tomas tomas 100 Oct 28 03:44 /home/tomas

$ id tomas
uid=1002(tomas) gid=1002(tomas) groups=1002(tomas),100(users)
```

It got the UID 1002 that `userdel` freed. Besides its private group, `adduser` put `tomas` in **`users`**, group 100, as it does every account it makes for a person. `adduser`'s own defaults are in **`/etc/adduser.conf`**, where every line is a comment, so it uses its built-in ones, `USERS_GROUP=users` among them:

```console runnable
$ grep -c -v -E '^#|^$' /etc/adduser.conf
0
```

`adduser` has three siblings: **`addgroup`** makes a group, **`deluser`** removes an account, and **`delgroup`** a group. A script that must work on any distribution uses `useradd` and its family, which every Linux has. `adduser` is for typing.

## Groups

**`groupadd`** makes a group, with the next free GID or the one **`-g`** gives. **`-r`** makes a system group, numbered below 1000:

```console runnable
$ sudo groupadd devs

$ sudo groupadd -g 1500 ops

$ sudo groupadd -r agents

$ getent group devs ops agents
devs:x:1003:
ops:x:1500:
agents:x:993:

$ sudo groupadd devs; echo "status $?"
groupadd: group 'devs' already exists
status 9
```

A new group has no members. There are two ways to add some: `usermod` from the user's side, and `gpasswd` from the group's.

**`usermod -aG GROUP USER`** adds a user to a group, keeping the others. **`-a`**, append, matters: **`-G`** alone *sets* the list of supplementary groups, and takes the user out of every one not named:

```console runnable
$ sudo usermod -aG devs amira

$ id amira
uid=1001(amira) gid=1001(amira) groups=1001(amira),1003(devs)

$ sudo usermod -G ops amira

$ id amira
uid=1001(amira) gid=1001(amira) groups=1001(amira),1500(ops)

$ sudo usermod -aG devs amira

$ id amira
uid=1001(amira) gid=1001(amira) groups=1001(amira),1003(devs),1500(ops)
```

`usermod -G ops` dropped `devs`, and nothing warned. On a real machine that is how someone loses `sudo`. **`gpasswd`** works on one group: **`-a`** adds one member and **`-d`** removes one, saying so, and **`-M`** sets the whole list:

```console runnable
$ sudo gpasswd -a tomas devs
Adding user tomas to group devs

$ getent group devs
devs:x:1003:amira,tomas

$ sudo gpasswd -d tomas devs
Removing user tomas from group devs

$ sudo gpasswd -M amira,tomas devs

$ getent group devs
devs:x:1003:amira,tomas
```

**`gpasswd -A`** names a group's *administrators*, who may then add and remove its members with `gpasswd` without root. They are kept in field 3 of `/etc/gshadow`:

```console runnable
$ sudo gpasswd -A amira devs

$ sudo getent gshadow devs
devs:!:amira:amira,tomas
```

The fields are the name, the password (`!`: none), the administrators, and the members.

## When a new group takes effect

Add yourself to `devs`, and compare what your shell has with what the files say:

```console runnable
$ sudo usermod -aG devs learner

$ id
uid=1000(learner) gid=1000(learner) groups=1000(learner),27(sudo),999(docker)

$ id learner
uid=1000(learner) gid=1000(learner) groups=1000(learner),27(sudo),999(docker),1003(devs)
```

`id` with no name prints the groups of the shell you are in, which it got when you logged in. `id learner` reads the files, which already have `devs`. A process keeps the groups it started with, so a new group reaches you at your next login:

```console runnable
$ exit
logout

$ lab
Ubuntu 26.04 LTS

$ id
uid=1000(learner) gid=1000(learner) groups=1000(learner),27(sudo),999(docker),1003(devs)
```

The machine was still running, so the second `lab` logged in to the same `lab1`, and the new login has `devs`. A desktop needs a full log out and in; a server's SSH session needs a new connection.

## Changing an account

**`usermod`** changes any field of an account, with the same letters `useradd` uses. **`chsh`** changes only the shell, and **`chfn`** only the comment, which it treats as four fields: full name (**`-f`**), room (**`-r`**), work phone (**`-w`**) and home phone (**`-h`**):

```console runnable
$ sudo usermod -s /usr/bin/zsh -c 'Amira H.' amira

$ getent passwd amira
amira:x:1001:1001:Amira H.:/home/amira:/usr/bin/zsh

$ sudo chsh -s /bin/bash amira

$ sudo chfn -f 'Amira Haddad' -r B-12 amira

$ getent passwd amira
amira:x:1001:1001:Amira Haddad,B-12,,:/home/amira:/bin/bash
```

`chfn` wrote the four fields with commas between them, the phones empty. `chsh` and `chfn` are also what a user runs to change their own, after typing their password. Then the shell must be one listed in **`/etc/shells`**:

```console runnable
$ cat /etc/shells
# /etc/shells: valid login shells
/bin/sh
/usr/bin/sh
/bin/bash
/usr/bin/bash
/bin/rbash
/usr/bin/rbash
/usr/bin/dash
/bin/zsh
/usr/bin/zsh
/usr/bin/screen
/usr/bin/tmux

$ sudo usermod -s /usr/local/bin/nosuch amira; echo "status $?"
usermod: Warning: missing or non-executable shell '/usr/local/bin/nosuch'
status 0

$ sudo usermod -s /bin/bash amira
```

Root is only warned, and the change is made: a login as `amira` would have failed until the last command put Bash back. Every shell a package installs adds itself to the list, `screen` and `tmux` included.

**`usermod -L`** locks an account's password and **`-U`** unlocks it, as `passwd -l` and `-u` do. Unlocking an account that never had a password is refused, since it would leave none at all:

```console runnable
$ sudo usermod -L amira

$ sudo passwd -S amira
amira L 2026-10-28 0 99999 7 -1

$ sudo usermod -U amira
usermod: unlocking the user's password would result in a passwordless account.
You should set a password with usermod -p to unlock this user's password.
```

**`-e DATE`** sets the day the account stops working, field 8 of the shadow line, and `-e ''` clears it. Unlike a locked password, an expired account refuses every way in, an SSH key too:

```console runnable
$ sudo usermod -e 2026-12-31 amira

$ sudo getent shadow amira
amira:!:20754:0:99999:7::20818:

$ date -d @$((20818 * 86400)) +%F
2026-12-31

$ sudo usermod -e '' amira

$ sudo getent shadow amira
amira:!:20754:0:99999:7:::
```

**`-l NEW`** renames an account, and **`-d DIR -m`** moves its home to match, contents and all. The UID stays, so every file the account owns is still its own. But its private group keeps the old name:

```console runnable
$ sudo usermod -l tberg -d /home/tberg -m tomas

$ getent passwd tberg
tberg:x:1002:1002:Tomas Berg:/home/tberg:/bin/bash

$ ls -ld /home/tberg
drwxr-x--- 2 tberg tomas 100 Oct 28 03:44 /home/tberg

$ getent group tomas tberg
tomas:x:1002:
```

**`groupmod -n NEW OLD`** renames the group, and the home's listing follows, since `ls` turns the same GID into the new name:

```console runnable
$ sudo groupmod -n tberg tomas

$ ls -ld /home/tberg
drwxr-x--- 2 tberg tberg 100 Oct 28 03:44 /home/tberg

$ id tberg
uid=1002(tberg) gid=1002(tberg) groups=1002(tberg),100(users),1003(devs)
```

`tberg` is still in `users` and `devs`: `usermod -l` renamed the member in every group's list as well. Only the private group's own name needed `groupmod`.

## System accounts

A service such as a database or a backup agent runs as an account of its own, so that a fault in it reaches only what that account owns. Such an account is a **system account**: **`-r`** gives it a UID below 1000, `-s /usr/sbin/nologin` keeps everyone from logging in to it, and its home is where its data lives:

```console runnable
$ sudo useradd -r -s /usr/sbin/nologin -d /var/lib/backup-agent -M backup-agent

$ getent passwd backup-agent
backup-agent:x:992:992::/var/lib/backup-agent:/usr/sbin/nologin

$ sudo getent shadow backup-agent
backup-agent:!:20754::::::
```

System IDs are given from 999 down, so they never meet the people's from 1000 up. 993 to 999 were taken, by the accounts and groups of the machine's services, such as `sshd` and `messagebus`, and by `agents`, so `backup-agent` got 992 for both its UID and its group. The shadow line has `!` and no aging fields: nobody should ever be asked to change this password. **`-M`** made no home, as a package does when it makes the folder itself. `nologin` stops a login, even root's `su -`:

```console runnable
$ sudo su - backup-agent; echo "status $?"
su: warning: cannot change directory to /var/lib/backup-agent: No such file or directory
This account is currently not available.
status 1

$ sudo -u backup-agent id
uid=992(backup-agent) gid=992(backup-agent) groups=992(backup-agent)
```

`su -` starts the account's login shell, which is `nologin`, and that refuses. But `sudo -u` runs a command as the account without its login shell, which is how a service is started too. So `nologin` keeps people out, and does not stop the account from running programs. [[systemd]] starts services as such accounts. `adduser --system` makes one in a single step, with `nologin` and a home.

## Passwords for many accounts

`passwd` asks at a terminal. **`chpasswd`** reads `NAME:PASSWORD` lines from standard input, as many as you like, and hashes each:

```console runnable
$ echo 'amira:Amira-pass-26' | sudo chpasswd

$ sudo passwd -S amira
amira P 2026-10-28 0 99999 7 -1
```

**`chgpasswd`** does the same for group passwords, with `GROUP:PASSWORD` lines. **`newusers`** makes whole accounts from lines in `/etc/passwd`'s own format, with the password in clear in field 2, and makes each one's group and an empty home:

```console runnable
$ printf '%s\n' 'lin:Lin-pass-2026:1100:1100:Lin Wu:/home/lin:/bin/bash' 'olek:Olek-pass-2026:1101:1101:Olek Nowak:/home/olek:/bin/bash' | sudo newusers

$ getent passwd lin olek
lin:x:1100:1100:Lin Wu:/home/lin:/bin/bash
olek:x:1101:1101:Olek Nowak:/home/olek:/bin/bash

$ getent group lin olek
lin:x:1100:
olek:x:1101:

$ sudo passwd -S lin
lin P 2026-10-28 0 99999 7 -1

$ sudo ls -A /home/lin
```

`newusers` copies nothing from `/etc/skel`, so `/home/lin` has no startup files. A password typed on a command line lands in your shell's history, so on a real machine these lines come from a file that you delete afterwards. Two more `passwd` options matter when you hand an account to someone. **`-e`** expires the password, so the next login must change it, and **`-d`** deletes it:

```console runnable
$ sudo passwd -e amira
passwd: password changed.

$ sudo passwd -S amira
amira P 1970-01-01 0 99999 7 -1

$ sudo getent shadow amira | cut -d: -f1,3
amira:0

$ sudo passwd -d olek
passwd: password changed.

$ sudo passwd -S olek
olek NP 2026-10-28 0 99999 7 -1

$ sudo getent shadow olek
olek::20754:0:99999:7:::

$ sudo passwd -l olek
passwd: password changed.
```

`-e` set field 3, the last change, to day 0, 1970-01-01, so the password is older than any maximum: a login must change it first. `-d` left field 2 empty, **`NP`**, which asks for no password at all, so the last command locked it at once. Hand out a temporary password with `-e`; never use `-d`.

## /etc/skel

Whatever is in `/etc/skel` when an account is made is copied into its home. Put a file there, and the next account gets it:

```console runnable
$ echo 'Read me first' | sudo tee /etc/skel/README.txt
Read me first

$ sudo useradd -m nina

$ sudo ls -A /home/nina
.bash_logout  .bashrc  .profile  README.txt
```

Homes made before keep what they had: `/etc/skel` is copied once, when the home is made.

## Renumbering and removing

**`groupmod -n`** renames a group and **`groupmod -g`** gives it a new number. A file stores a group's number, not its name, so a rename is safe, but a renumber leaves the files with the old number:

```console runnable
$ sudo install -d -g devs /srv/shared

$ sudo groupmod -n developers devs

$ ls -ld /srv/shared
drwxr-xr-x 2 root developers 40 Oct 28 03:44 /srv/shared

$ sudo groupmod -g 1600 developers

$ getent group developers
developers:x:1600:amira,learner,tberg

$ ls -ld /srv/shared
drwxr-xr-x 2 root 1003 40 Oct 28 03:44 /srv/shared
```

`/srv/shared` now belongs to a group number that no group has: `ls` prints the bare 1003. After a renumber, `find / -gid 1003` finds such files, and `chgrp`, in the next lesson, gives them back. The members kept their places, `tberg` at the end since its rename. **`groupdel`** removes a group, unless it is someone's primary group:

```console runnable
$ sudo groupdel amira; echo "status $?"
groupdel: cannot remove the primary group of user 'amira'
status 8

$ sudo groupdel developers
```

**`userdel`** removes an account, and leaves its home and files where they are, owned by a number. **`-r`** removes the home and the mail spool too:

```console runnable
$ sudo userdel lin

$ sudo ls -ld /home/lin
drwxr-x--- 2 1100 1100 40 Oct 28 03:44 /home/lin

$ sudo userdel -r olek; echo "status $?"
userdel: olek mail spool (/var/mail/olek) not found
status 0

$ ls -d /home/olek
ls: cannot access '/home/olek': No such file or directory

$ getent group lin olek
```

`userdel` took the private groups `lin` and `olek` too, since nobody else had them as their primary group. Its warning is harmless: this machine makes no mail spools. Files `olek` had elsewhere, in `/srv` or `/tmp`, are still there, owned by 1101; `find / -uid 1101` lists them. If a new account later gets UID 1100, it inherits `/home/lin` and everything `lin` left. **`deluser`** and **`delgroup`** are `adduser`'s ways to do the same:

```console runnable
$ sudo deluser --remove-home tberg

$ sudo delgroup agents
```

## Checking the files

**`pwck`** checks `/etc/passwd` and `/etc/shadow`, and **`grpck`** `/etc/group` and `/etc/gshadow`: every line has its fields, every name is unique, every account has a shadow line, and every home exists. **`-r`** reads only, so they report and change nothing:

```console runnable
$ sudo pwck -r; echo "status $?"
user 'lp': directory '/var/spool/lpd' does not exist
user 'news': directory '/var/spool/news' does not exist
user 'uucp': directory '/var/spool/uucp' does not exist
user 'www-data': directory '/var/www' does not exist
user 'list': directory '/var/list' does not exist
user 'irc': directory '/run/ircd' does not exist
pwck: no changes
status 2

$ sudo grpck -r; echo "status $?"
status 0
```

The six homes are system accounts' that no installed package uses yet, which is normal. Exit status 2 means `pwck` found something; 0 means all was well. Without `-r`, both offer to fix what they find, one question at a time. **`update-passwd`** compares the accounts with Debian's fixed list in `/usr/share/base-passwd`, the UIDs below 100 every Debian machine shares:

```console runnable
$ sudo update-passwd --dry-run --verbose
No changes needed
```

Hashes did not always live in `/etc/shadow`. **`pwunconv`** moves them back into `/etc/passwd` and removes `/etc/shadow`; **`pwconv`** moves them out again, and **`grpunconv`** and **`grpconv`** do the same for groups. See it once, in this machine only:

```console runnable
$ sudo pwunconv

$ sudo grep ^amira: /etc/passwd
amira:$y$j9T$zEylQ8Wo.rx.zwqaQod4i.$eHvSnOe0E0A.cOsLAbth7foZosWoJWUwi/llM5HzsAB:1001:1001:Amira Haddad,B-12,,:/home/amira:/bin/bash

$ ls -l /etc/shadow
ls: cannot access '/etc/shadow': No such file or directory

$ sudo pwconv

$ sudo grep ^amira: /etc/passwd
amira:x:1001:1001:Amira Haddad,B-12,,:/home/amira:/bin/bash

$ ls -l /etc/shadow
-r--r----- 1 root shadow 818 Oct 28 03:44 /etc/shadow
```

For a moment, every account's hash was in a file anyone may read. `pwconv` made a new `/etc/shadow`, mode `r--r-----`, which root may still write because root passes every permission check. Debian's **`shadowconfig on`** runs `pwconv` and `grpconv` together; there is no going back on today's systems.

To edit the files by hand, use **`vipw`** for `/etc/passwd` and **`vigr`** for `/etc/group`, with **`-s`** for their shadow files. Each locks the file so that no `useradd` writes it at the same moment, opens your editor on a copy, and puts the copy in place only when you quit:

```console
$ sudo vipw -s
```

**`add-shell`** and **`remove-shell`** add a path to `/etc/shells` and take it out, which a package does when it installs a shell, and **`update-shells`** rebuilds the list from the files packages leave in `/usr/share/debianutils/shells.d`:

```console runnable
$ sudo add-shell /usr/local/bin/fish

$ tail -3 /etc/shells
/usr/bin/screen
/usr/bin/tmux
/usr/local/bin/fish

$ sudo remove-shell /usr/local/bin/fish

$ ls /usr/share/debianutils/shells.d
bash  dash  screen  tmux  zsh
```

That is the lesson's work. Leave the machine, and stop it, which throws all of it away:

```console runnable
$ exit
logout

$ lab stop
```

## The commands

| To | Use |
|---|---|
| Make an account | `useradd -m -s /bin/bash -c TEXT NAME`, or `adduser NAME` |
| Make a system account | `useradd -r -s /usr/sbin/nologin -d DIR NAME`, or `adduser --system NAME` |
| Add to a group, keeping the others | `usermod -aG GROUP NAME`, or `gpasswd -a NAME GROUP` |
| Set a group's members | `gpasswd -M A,B GROUP` |
| Change the shell or comment | `usermod -s` and `-c`, or `chsh` and `chfn` |
| Rename an account and its home | `usermod -l NEW -d /home/NEW -m OLD`, then `groupmod -n NEW OLD` |
| Lock, or end the account on a day | `usermod -L` (or `passwd -l`), `usermod -e YYYY-MM-DD` |
| Set many passwords | `chpasswd`, `chgpasswd`, `newusers` |
| Make the next login change it | `passwd -e NAME` |
| Remove an account | `userdel -r NAME`, or `deluser --remove-home NAME` |
| Make, rename, renumber or remove a group | `groupadd`, `groupmod -n`, `groupmod -g`, `groupdel` |
| Check the files | `pwck -r`, `grpck -r`, `update-passwd --dry-run` |

```quiz
id: ma-dash-g
question: "amira is in sudo and devs. You run  sudo usermod -G ops amira . What are amira's supplementary groups now?"
options:
  - "sudo, devs and ops"
  - text: "Only ops"
    correct: true
  - "sudo and devs: usermod refuses without -a"
  - "ops, until amira's next login, then sudo, devs and ops"
explanation: "-G sets the whole list of supplementary groups, and takes amira out of every one it does not name. usermod -aG ops amira appends, which is almost always what you mean. gpasswd -a amira ops adds one too."
```

```quiz
id: ma-new-group
question: "You ran  sudo usermod -aG docker learner , and  docker ps  still says permission denied. Why?"
options:
  - "usermod -aG needs -m to take effect"
  - text: "Your shell has the groups of your login; a new login gets docker"
    correct: true
  - "The docker group needs a password first"
  - "id learner would show the group is missing"
explanation: "A process keeps the groups it started with. id learner reads the files and shows docker at once; id with no name shows your shell's groups, without it. Log out and in again, or open a new SSH session."
```

```quiz
id: ma-nologin
question: "backup-agent has /usr/sbin/nologin as its shell. Which of these still runs a command as backup-agent?"
options:
  - "su - backup-agent"
  - "ssh backup-agent@host"
  - "A login at the console"
  - text: "sudo -u backup-agent COMMAND"
    correct: true
explanation: "nologin is a login shell, and only what starts the login shell meets it: su -, ssh and console logins. sudo -u runs the command directly, which is also how a service runs as its account."
```

```quiz
id: ma-userdel
question: "You ran  sudo userdel lin , without -r. What is left?"
options:
  - "Nothing: userdel always removes the home"
  - text: "/home/lin and lin's other files, owned by lin's old UID, which a future account with that UID would own"
    correct: true
  - "The account, locked"
  - "Only lin's group, which groupdel must remove"
explanation: "userdel takes the lines out of the four files, and the private group with them. The home and every other file keep their owner's number, which ls shows bare. userdel -r removes the home and mail spool, and find / -uid N finds the rest."
```

```mistakes
- **`usermod -G` without `-a`.** It replaces the supplementary groups, and can take someone out of `sudo` without a word. Write `usermod -aG`, or use `gpasswd -a`.
- **`useradd NAME` with no options on Ubuntu.** No home is made and the shell is `/bin/sh`. Give `-m -s /bin/bash`, or use `adduser`.
- **Expecting a new group in the same shell.** It comes with the next login; `id NAME` shows the files, `id` shows the shell.
- **Renaming an account and not its group.** `usermod -l` leaves the private group's old name; `groupmod -n` renames it.
- **`passwd -d` to "reset" a password.** It leaves an account that needs none. Set a temporary one, then `passwd -e`.
- **`userdel` without `-r`, and forgetting the files.** They keep the old UID, and the next account given that UID owns them all.
- **A password on the command line.** `chpasswd` and `newusers` lines typed at the prompt go into the history; read them from a file and delete it.
```

## Practice

These tasks work in the lab machine. Each one's setup stops it first, so it starts fresh. Make the change with `lab` and `sudo`, or from the node with `lab run`, then press **Check my work**.

```task
id: ma-new-user
title: An account for a new developer
goal: |
  In the lab machine, make an account for Amira Haddad: the name `amira`, the comment `Amira Haddad`, Bash as the login shell, a home `/home/amira` filled from `/etc/skel`, and membership of the group `devs`, which is already there. Her primary group is her own, `amira`.
setup: |
  lab stop
  lab run 'groupadd -f devs'
hints:
  - '`useradd` needs `-m` for the home, `-s` for the shell and `-c` for the comment. `adduser` gives a home and Bash by itself.'
  - '`-G devs` at `useradd` time, or `usermod -aG devs amira` afterwards.'
  - '`id amira` and `getent passwd amira` show what you made.'
checks:
  - name: amira's comment, home and shell
    run: |
      lab run 'getent passwd amira | cut -d: -f1,5,6,7'
    expect: "amira:Amira Haddad:/home/amira:/bin/bash"
  - name: amira's primary group is amira, and she is in devs
    run: lab run 'id -gn amira; id -nG amira | tr " " "\n" | grep -x devs'
    expect: |
      amira
      devs
  - name: the home is amira's, with the startup files from /etc/skel
    run: lab run 'stat -c "%U %G" /home/amira; ls -A /home/amira'
    expect: |
      amira amira
      .bash_logout
      .bashrc
      .profile
solution: |
  lab run "useradd -m -c 'Amira Haddad' -s /bin/bash -G devs amira"
  lab run 'id amira'
```

```task
id: ma-service-account
title: An account for a service
goal: |
  In the lab machine, make a system account `backup-agent` for a backup service: a UID below 1000, `/usr/sbin/nologin` as its shell, and a home `/var/lib/backup-agent` that exists and belongs to it. It must also be a member of the group `backup`, which the system already has, so that it may read what that group may.
setup: |
  lab stop
hints:
  - '`useradd -r` gives a system UID. `-d` names the home and `-m` makes it.'
  - '`-G backup` adds the supplementary group.'
  - '`adduser --system --home /var/lib/backup-agent backup-agent` also makes one, with `nologin`; add the group after.'
checks:
  - name: a system UID, the home and nologin
    run: |
      lab run 'getent passwd backup-agent | awk -F: "{ print (\$3 < 1000 ? \"system\" : \"uid \" \$3), \$6, \$7 }"'
    expect: system /var/lib/backup-agent /usr/sbin/nologin
  - name: the home exists and belongs to backup-agent
    run: lab run 'stat -c "%U %F" /var/lib/backup-agent'
    expect: backup-agent directory
  - name: backup-agent is in the group backup
    run: lab run 'id -nG backup-agent | tr " " "\n" | grep -x backup'
    expect: backup
solution: |
  lab run 'useradd -r -m -d /var/lib/backup-agent -s /usr/sbin/nologin -G backup backup-agent'
  lab run 'id backup-agent'
```

```task
id: ma-rename
title: A new name
goal: |
  In the lab machine, the account `lin` belongs to Lin Wu, who wants to be `lwu`. Rename the account to `lwu`, move its home from `/home/lin` to `/home/lwu` with everything in it, and rename its private group `lin` to `lwu` too. Its UID, and the files it owns, stay as they are.
setup: |
  lab stop
  lab run "useradd -m -c 'Lin Wu' -s /bin/bash lin && printf 'notes\n' > /home/lin/notes.txt && chown lin:lin /home/lin/notes.txt"
hints:
  - '`usermod -l NEW OLD` renames; add `-d /home/lwu -m` to move the home.'
  - 'The private group keeps the old name: `groupmod -n NEW OLD`.'
  - '`ls -l /home/lwu` should show `lwu lwu` on every file.'
checks:
  - name: lwu's account has the home /home/lwu, and lin is gone
    run: |
      lab run 'getent passwd lwu | cut -d: -f1,6; getent passwd lin || echo "no lin"'
    expect: |
      lwu:/home/lwu
      no lin
  - name: the group is lwu, and lin is gone
    run: lab run 'id -gn lwu; getent group lin || echo "no group lin"'
    expect: |
      lwu
      no group lin
  - name: notes.txt moved with the home, owned by lwu
    run: lab run 'stat -c "%U %G %n" /home/lwu/notes.txt; test -e /home/lin && echo "/home/lin is still there"'
    expect: lwu lwu /home/lwu/notes.txt
solution: |
  lab run 'usermod -l lwu -d /home/lwu -m lin'
  lab run 'groupmod -n lwu lin'
  lab run 'ls -l /home/lwu'
```
