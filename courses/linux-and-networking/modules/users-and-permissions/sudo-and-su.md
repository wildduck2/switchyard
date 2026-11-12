---
id: sudo-and-su
title: sudo and su
summary: "Act as another account with su, sudo and runuser, in the lab machine. Read what /etc/sudoers and /etc/sudoers.d let each user run, write a rule of your own and check it with visudo, see why a rule for find or an editor gives away root and what sudoedit gives instead, and find what everyone ran in the journal and in sudo's session recordings."
minutes: 55
objectives:
  - Switch to another account with `su`, `su -` and `su -c`, and say why `su -` to root fails on Ubuntu
  - Run a command as another user with `sudo -u`, open a root shell with `sudo -i` and `sudo -s`, and use `runuser` where root needs no password
  - Read `/etc/sudoers` and `/etc/sudoers.d`, list what a user may run with `sudo -l`, and say what each `Defaults` line does
  - Write a rule in `/etc/sudoers.d` and check it with `visudo`, and say why a rule names full paths and why `find`, editors and pagers give away root
  - Let a user edit one file as root with `sudoedit`
  - Find what users ran with `sudo` and `su` in the journal, record and replay a session with `log_output` and `sudoreplay`, and say how `run0` differs from `sudo`
sources:
  - title: "sudo(8)"
    url: https://manpages.debian.org/unstable/sudo/sudo.8.en.html
  - title: "sudoers(5)"
    url: https://manpages.debian.org/unstable/sudo/sudoers.5.en.html
  - title: "visudo(8)"
    url: https://manpages.debian.org/unstable/sudo/visudo.8.en.html
  - title: "sudoreplay(8)"
    url: https://manpages.debian.org/unstable/sudo/sudoreplay.8.en.html
  - title: "cvtsudoers(1)"
    url: https://manpages.debian.org/unstable/sudo/cvtsudoers.1.en.html
  - title: "su(1)"
    url: https://manpages.debian.org/unstable/util-linux/su.1.en.html
  - title: "runuser(1)"
    url: https://manpages.debian.org/unstable/util-linux/runuser.1.en.html
  - title: "run0(1)"
    url: https://manpages.debian.org/unstable/systemd/run0.1.en.html
  - title: "LPIC-1 objectives 110.1"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "Sudoers manual"
    url: https://www.sudo.ws/docs/man/sudoers.man/
    kind: docs
    note: "The whole rule language from sudo's own site: every Defaults setting, every tag, aliases for users, hosts and commands, and the section on commands that can run other commands."
  - title: "sudo-rs is now default for Questing Quokka"
    url: https://discourse.ubuntu.com/t/sudo-rs-is-now-default-for-questing-quokka/66497
    kind: docs
    note: "Ubuntu's announcement that sudo-rs, a rewrite in Rust, took over the name sudo, and how to switch back to the original with update-alternatives."
---

## Three ways to be someone else

A process runs as one user, and three programs start a new one as another:

- **`su`** switches to another account, and asks for *that account's* password.
- **`sudo`** runs a command as another account, root unless you say otherwise, and asks for *your own* password. A list of rules says who may run what.
- **`runuser`** is `su` for root: it asks for nothing, and only root may use it.

Each has to change its user, which only root may do, so `su` and `sudo` are setuid root, as the *Special bits* lesson showed. Look at them in the node:

```console runnable
$ ls -l /usr/bin/su /usr/bin/sudo /usr/bin/sudo.ws /usr/sbin/runuser /usr/bin/run0
lrwxrwxrwx 1 root root     11 Jul 27 20:44 /usr/bin/run0 -> systemd-run
-rwsr-xr-x 1 root root  68024 Aug 19 14:23 /usr/bin/su
lrwxrwxrwx 1 root root     22 Oct  6 13:13 /usr/bin/sudo -> /etc/alternatives/sudo
-rwsr-xr-x 1 root root 335248 Oct  6 13:13 /usr/bin/sudo.ws
-rwxr-xr-x 1 root root  68024 Aug 19 14:23 /usr/sbin/runuser
```

- **`su`** has the `s`. `runuser` is the same size because util-linux builds both from one source, and it has no `s`: run by anyone but root, it cannot change its user, so it refuses.
- **`sudo`** is a link to `/etc/alternatives/sudo`, and the program with the `s` is `sudo.ws`.
- **`run0`** is a link to `systemd-run`, with no `s` at all. It comes at the end of the lesson.

Follow the links to the end with `readlink -f`, and list every program whose name ends in `.ws`:

```console runnable
$ readlink -f /usr/bin/sudo /usr/bin/sudoedit /usr/sbin/visudo
/usr/bin/sudo.ws
/usr/bin/sudo.ws
/usr/sbin/visudo.ws

$ ls -1 /usr/bin/*.ws /usr/sbin/*.ws
/usr/bin/cvtsudoers.ws
/usr/bin/sudo.ws
/usr/bin/sudoreplay.ws
/usr/sbin/sudo_sendlog.ws
/usr/sbin/visudo.ws

$ update-alternatives --display sudo | head -3
sudo - auto mode
  link best version is /usr/bin/sudo.ws
  link currently points to /usr/bin/sudo.ws
```

There are two sudos now. The original, from sudo.ws, is the one Linux has used for decades. **sudo-rs** is a rewrite in Rust, and since Ubuntu 25.10 it is Ubuntu's default. Both are installed side by side, the original's programs renamed with `.ws`, and the alternatives system decides which one the names `sudo`, `sudoedit` and `visudo` start. This sandbox has only the original, so every name leads to `sudo.ws`, and it is the one this lesson teaches. sudo-rs reads the same rule files and leaves out some of the original's rarely used features. Two of the original's programs, **`sudoreplay.ws`** and **`cvtsudoers.ws`**, have no plain name at all, so you type them with `.ws`.

```console runnable
$ sudo --version | head -3
Sudo version 1.9.17p2
Sudoers policy plugin version 1.9.17p2
Sudoers file grammar version 50
```

## In the lab machine

Making accounts and writing rules changes `/etc`, so the rest of the lesson works in the lab machine, where `lab stop` throws every change away. Start it, and make an account with a password to switch to:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo useradd -m -s /bin/bash amira

$ printf 'amira:Lab-pass-2026\n' | sudo chpasswd
```

Every command below runs in `lab1`, until the last `exit`.

## su

**`su - amira`** asks for amira's password, and then starts their login shell, as if they had logged in. The prompt shows the new user, and the first line is the greeting the sandbox's `/etc/profile.d/switchyard.sh` prints at every login that is not root's:

```console
$ su - amira
Password:
Ubuntu 26.04 LTS

$ id
uid=1001(amira) gid=1001(amira) groups=1001(amira)
$ pwd
/home/amira
$ exit
logout
```

Type `Lab-pass-2026` at `Password:`. Nothing shows as you type. The **`-`**, which you can also write `-l` or `--login`, is what makes it a login: the shell starts in amira's home and reads their startup files, and the environment is theirs. Without it, you get amira's user and a shell that keeps most of yours, the directory you were in included:

```console
$ su amira
Password:
$ pwd; echo "$HOME $USER"
/home/learner
/home/amira amira
$ exit
exit
```

`su` set `HOME`, `USER`, `LOGNAME` and `SHELL` for amira, and kept the rest: your `PATH`, your variables, your directory. A shell half yours and half theirs is how commands run from the wrong place, so write `su -` unless you mean it. `exit` printed `exit`, not `logout`, because the shell was not a login shell.

A wrong password, or none, gets one line:

```console
$ su - amira
Password:
su: Authentication failure
```

**`su`** with no name means root. On Ubuntu, root has no password at all: its account is locked, the `L` in the second field.

```console runnable
$ sudo passwd -S root
root L 2026-09-27 0 99999 7 -1
```

So `su -` asks for root's password, and no answer is right:

```console
$ su -
Password:
su: Authentication failure
```

That is on purpose. Ubuntu gives root's power through `sudo` instead, where each person types their own password and the rules say what they may do. Nobody needs to know a shared root password, and the log says who did what.

**`su -c`** runs one command as the account, and goes back:

```console
$ su -c 'id; pwd' - amira
Password:
Ubuntu 26.04 LTS

uid=1001(amira) gid=1001(amira) groups=1001(amira)
/home/amira
```

Root may `su` to anyone without a password, so `sudo su` asks only for yours:

```console runnable
$ sudo su - amira -c id
Ubuntu 26.04 LTS

uid=1001(amira) gid=1001(amira) groups=1001(amira)
```

## sudo -u, -i and -s

`sudo su` works, but `sudo` switches users by itself. **`-u NAME`** runs the command as NAME instead of root:

```console runnable
$ sudo -u amira id
uid=1001(amira) gid=1001(amira) groups=1001(amira)

$ sudo -u amira whoami
amira
```

No greeting: `sudo -u` starts the command directly, with no login and no shell, which is how you test a command as another account. **`-i`** makes it a login, like `su -`, and **`-s`** starts a shell without a login, like `su` with no `-`:

```console runnable
$ sudo -u amira -i pwd
Ubuntu 26.04 LTS

/home/amira

$ sudo -i pwd
/root

$ sudo -s pwd
/home/learner
```

- **`sudo -u amira -i pwd`** ran `pwd` in amira's login shell, from their home, after the greeting.
- **`sudo -i pwd`** did the same as root: from `/root`, and no greeting, which `switchyard.sh` does not print for root.
- **`sudo -s pwd`** ran root's shell where you are.

With no command, **`sudo -i`** and **`sudo -s`** leave you in a root shell, until `exit`. Prefer `sudo COMMAND`, one command at a time. Each one is logged, and nothing runs as root by mistake because you forgot which shell you were in.

## runuser

**`runuser`** is for root, in scripts and services that are already root and need to run something as another account. It never asks for a password, so it never stops a script waiting for one. Run by anyone else, it refuses:

```console runnable
$ runuser -u amira -- id
runuser: may not be used by non-root users

$ sudo runuser -u amira -- id
uid=1001(amira) gid=1001(amira) groups=1001(amira)

$ sudo runuser -l amira -c pwd
Ubuntu 26.04 LTS

/home/amira
```

**`-u NAME -- COMMAND`** runs a command without a shell. The `--` ends `runuser`'s options, so the command's own options are not taken for them. **`-l NAME -c COMMAND`** starts a login shell, as `su -` does, and passes it the command.

| | Asks for | Who may use it | A login with |
|---|---|---|---|
| `su NAME` | NAME's password | anyone who knows it | `-` or `-l` |
| `sudo -u NAME COMMAND` | your own password | whoever a rule names | `-i` |
| `runuser -u NAME -- COMMAND` | nothing | root | `-l` |

## Who may run what

You may use `sudo` because of a group. **`sudo -l`** lists what *you* may run, and the rules that say so are in `/etc/sudoers` and the files in `/etc/sudoers.d`:

```console runnable
$ id
uid=1000(learner) gid=1000(learner) groups=1000(learner),27(sudo),999(docker)

$ getent group sudo
sudo:x:27:learner

$ sudo -l
Matching Defaults entries for learner on lab1:
    env_reset, mail_badpass, secure_path=/usr/local/sbin\:/usr/local/bin\:/usr/sbin\:/usr/bin\:/sbin\:/bin\:/snap/bin, use_pty

User learner may run the following commands on lab1:
    (ALL : ALL) ALL
    (ALL : ALL) NOPASSWD: ALL

$ sudo ls -l /etc/sudoers /etc/sudoers.d
-r--r----- 1 root root 1800 Jan 21  2026 /etc/sudoers

/etc/sudoers.d:
total 8
-r--r----- 1 root root 863 Jan 14  2026 README
-r--r----- 1 root root  36 Oct 18 14:35 learner
```

The files are `r--r-----`, root's alone: a user may not even read the rules. Without the comments and blank lines, `/etc/sudoers` is eight lines:

```console runnable
$ sudo grep -v -E '^(#|$)' /etc/sudoers
Defaults	env_reset
Defaults	mail_badpass
Defaults	secure_path="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/snap/bin"
Defaults	use_pty
root	ALL=(ALL:ALL) ALL
%admin ALL=(ALL) ALL
%sudo	ALL=(ALL:ALL) ALL
@includedir /etc/sudoers.d

$ sudo cat /etc/sudoers.d/learner
learner ALL=(ALL:ALL) NOPASSWD: ALL
```

A rule has four parts. Take `%sudo ALL=(ALL:ALL) ALL`:

| Part | Here | Means |
|---|---|---|
| Who | `%sudo` | the members of the group `sudo`. A name without `%` is one user. |
| On which machines | `ALL=` | any. One file can serve many machines, and a rule can name some of them by hostname. |
| As whom | `(ALL:ALL)` | as any user, and any group: what `-u` and `-g` may ask for. `(root)` allows root alone, and with no brackets at all, root is all you get. |
| Which commands | `ALL` | any command. Otherwise a list of full paths, with or without arguments, separated by commas. |

A **tag** before the commands changes how they run. **`NOPASSWD:`** lets them run without a password. The other lines:

- **`root ALL=(ALL:ALL) ALL`** lets root run `sudo` too. Root needs no rule to do anything, but `sudo` checks the rules for everyone.
- **`%admin`** is the group older Ubuntu releases gave the same power to, kept so that upgraded machines go on working. This machine has no `admin` group.
- **`@includedir /etc/sudoers.d`** reads every file in that directory, in name order, as if it were written here. Packages and you put rules there, and never edit `/etc/sudoers` itself, which an upgrade may replace.

learner is in `sudo`, which matches `%sudo`, and `/etc/sudoers.d/learner`, which the sandbox added, matches too. `sudo -l` showed both, in the order they were read. When several rules match a command, **the last one wins**, not the strictest: the `NOPASSWD` line comes later, so `sudo` never asks you for a password in this sandbox. On a machine of your own, it asks.

## The Defaults

The `Defaults` lines set how `sudo` behaves for everyone; `Defaults:amira` would set it for one user. Ubuntu's four:

- **`env_reset`**: the command starts with a small, clean environment: `TERM`, `PATH`, `HOME`, `MAIL`, `SHELL`, `LOGNAME`, `USER` and the `SUDO_*` variables. Nothing else of yours reaches a program running as root.
- **`mail_badpass`**: a wrong password sends mail to root. This machine has no mail system, so nothing is sent.
- **`secure_path`**: the `PATH` that commands run with `sudo` get, and that `sudo` searches for the program. Yours is ignored, so a program called `ls` in a directory you can write is never the one root runs.
- **`use_pty`**: the command runs in a new terminal of its own, so a program left running in the background cannot type into your terminal after `sudo` has finished.

`env_reset` and `secure_path` at work:

```console runnable
$ FOO=bar sudo sh -c 'echo "FOO is ${FOO:-unset}"'
FOO is unset

$ FOO=bar sudo --preserve-env=FOO sh -c 'echo "FOO is ${FOO:-unset}"'
FOO is bar

$ sudo printenv HOME USER LOGNAME SUDO_USER SUDO_UID PATH
/root
root
root
learner
1000
/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/snap/bin
```

`FOO` did not get through, until **`--preserve-env=FOO`** asked for it by name, which only works when a rule allows it; for learner, whose rule is `ALL`, it does. `HOME` is root's, so the command writes its settings into root's home and not yours. **`SUDO_USER`** and **`SUDO_UID`** say who ran `sudo`, which scripts read to find the person behind root.

More defaults are built in. Root's `sudo -V` prints them all; two matter every day:

```console runnable
$ sudo sudo -V | grep -E '^(Authentication timestamp timeout|Type of authentication timestamp)'
Authentication timestamp timeout: 15.0 minutes
Type of authentication timestamp record: tty
```

After you type your password, `sudo` remembers it for 15 minutes, in that terminal only: another terminal asks again. **`sudo -v`** starts the 15 minutes again without running anything, and **`sudo -k`** forgets the password at once, so the next `sudo` asks. **`sudo -n`** never asks: if a password is needed, it fails instead, which is what a script wants.

## Writing a rule

amira may run nothing:

```console runnable
$ sudo -l -U amira
User amira is not allowed to run sudo on lab1.

$ sudo -u amira sudo -n id; echo "status $?"
sudo: a password is required
status 1
```

**`sudo -l -U NAME`** lists another user's rules, which only root and users allowed `ALL` may do. The second line is how you try a command as amira without their password: `sudo -u amira` runs the inner `sudo` as amira, and **`-n`** stops it before it asks. `sudo` asks for a password first and checks the rules after, so to a user with no rule it says the same thing as to one who forgot it.

Let amira restart the cron service, and nothing else, without a password. Write the rule into a file, and check it before it goes anywhere near `/etc/sudoers.d`:

```console runnable
$ printf 'amira ALL=(root) systemctl restart cron\n' > bad.rule

$ sudo visudo -c -f bad.rule
bad.rule:1:18: expected a fully-qualified path name
amira ALL=(root) systemctl restart cron
                 ^~~~~~~~~
```

**`visudo -c -f FILE`** checks a file's grammar without changing anything. A command in a rule must be a full path: `sudo` will not search for it, or a program called `systemctl` in some other directory could match. `1:18` is the line and the column. Give the path, and add `NOPASSWD:`:

```console runnable
$ printf 'amira ALL=(root) NOPASSWD: /usr/bin/systemctl restart cron\n' > good.rule

$ sudo visudo -c -f good.rule
good.rule: parsed OK

$ sudo install -m 440 good.rule /etc/sudoers.d/amira

$ sudo visudo -c
/etc/sudoers: parsed OK
/etc/sudoers.d/README: parsed OK
/etc/sudoers.d/amira: parsed OK
/etc/sudoers.d/learner: parsed OK
```

**`install -m 440`** copies the file and sets its mode in one step; it is root's, because root ran `install`. **`visudo -c`** with no file checks `/etc/sudoers` and everything it includes, and their owners and modes. Now amira has a rule:

```console runnable
$ sudo -l -U amira
Matching Defaults entries for amira on lab1:
    env_reset, mail_badpass, secure_path=/usr/local/sbin\:/usr/local/bin\:/usr/sbin\:/usr/bin\:/sbin\:/bin\:/snap/bin, use_pty

User amira may run the following commands on lab1:
    (root) NOPASSWD: /usr/bin/systemctl restart cron

$ sudo -u amira sudo -n systemctl restart cron; echo "status $?"
status 0

$ sudo -u amira sudo -n systemctl stop cron; echo "status $?"
sudo: a password is required
status 1
```

`restart cron` ran as root, with no password. amira typed `systemctl` without the path, which is fine: `sudo` finds it in `secure_path` and compares the full path with the rule. `stop cron` has other arguments, so the rule does not match it. A command with arguments in a rule matches those arguments exactly; a command without any matches it with any arguments at all.

At their own keyboard, amira sees what a refused command really is. Their password is asked, because no rule says otherwise, and then refused anyway:

```console
$ su - amira
Password:
Ubuntu 26.04 LTS

$ sudo systemctl restart cron; echo "status $?"
status 0
$ sudo systemctl stop cron
[sudo] password for amira:
Sorry, user amira is not allowed to execute '/usr/bin/systemctl stop cron' as root on lab1.
$ sudo id
[sudo] password for amira:
Sorry, try again.
[sudo] password for amira:
Sorry, try again.
[sudo] password for amira:
sudo: 3 incorrect password attempts
$ exit
logout
```

Three wrong passwords end the attempt. Every refusal, and every wrong password, goes to the journal, as the last part of the lesson shows.

### A dot in the name

`@includedir` skips files whose names contain a `.` or end in `~`, which are what editors and package managers leave behind as backups. Name a rule file like a configuration file, and `sudo` never reads it:

```console runnable
$ sudo mv /etc/sudoers.d/amira /etc/sudoers.d/amira.conf

$ sudo -l -U amira
User amira is not allowed to run sudo on lab1.

$ sudo mv /etc/sudoers.d/amira.conf /etc/sudoers.d/amira
```

`visudo -c` does not list a skipped file either, which is the hint: a rule file missing from its list is a rule `sudo` does not use.

## visudo

To edit a rule file in place, use **`visudo`**: `sudo visudo` edits `/etc/sudoers`, and **`sudo visudo -f FILE`** any other. It locks the file, so that two people cannot edit it at once, opens a copy in your editor, and when you save and quit, checks the copy before it puts it in place. The editor is the one `SUDO_EDITOR`, `VISUAL` or `EDITOR` names, or `/usr/bin/editor`. A mistake stops it:

```console
$ sudo visudo -f /etc/sudoers.d/amira
/etc/sudoers.d/amira:1:18: expected a fully-qualified path name
amira ALL=(root) systemctl
                 ^~~~~~~~~
What now? ?
Options are:
  (e)dit sudoers file again
  e(x)it without saving changes to sudoers file
  (Q)uit and save changes to sudoers file (DANGER!)

What now? x
```

**`e`** reopens the editor to fix it, and **`x`** throws the change away. **`Q`** saves the broken file, which is what `visudo` exists to prevent. This `sudo` prints the error at every run and skips the broken rule, so a typo costs you that rule and whatever it gave; older versions stopped working altogether. On Ubuntu, where root is locked and `sudo` is the way to root, a `sudo` that refuses takes a rescue boot to fix.

A new file that `visudo -f` makes gets mode `0640`, and `visudo -c` then reports `bad permissions, should be mode 0440` until you `chmod 440` it. Writing the rule to a file of your own, checking it with `visudo -c -f`, and `install -m 440`, as above, gets the mode right in one step, and is what a script does.

## What a rule gives away

A rule lets a program run as root, and gives whatever that program can do. Some programs can start any other program. `find` does it with `-exec`:

```console runnable
$ printf 'amira ALL=(root) NOPASSWD: /usr/bin/find\n' > find.rule

$ sudo install -m 440 find.rule /etc/sudoers.d/amira-find

$ sudo -u amira sudo -n find /etc/hostname -exec id \;
uid=0(root) gid=0(root) groups=0(root)
```

amira asked to run `find`, and `find` ran `id` as root. It could as well have run `bash`. The same goes for every editor (Vim runs a shell with `:!bash`), every pager (`less` runs one with `!`), `awk`, `tar`, `python3`, `git`, `systemctl edit`, and anything else that runs commands, writes files, or has a shell escape. A rule for any of them is a rule for `ALL`.

The **`NOEXEC:`** tag tells `sudo` to stop the command from starting other programs:

```console runnable
$ printf 'amira ALL=(root) NOPASSWD: NOEXEC: /usr/bin/find\n' > find.rule

$ sudo install -m 440 find.rule /etc/sudoers.d/amira-find

$ sudo -u amira sudo -n find /etc/hostname -exec id \; ; echo "status $?"
find: ‘id’: Permission denied
status 0

$ sudo -u amira sudo -n find /etc/hostname; echo "status $?"
/etc/hostname
status 0

$ sudo rm /etc/sudoers.d/amira-find
```

`find` still searches, but the kernel refused the `-exec`. `NOEXEC` does nothing for programs that are dangerous without starting anything: an editor running as root can still write `/etc/shadow`. The safe rules are short lists of exact commands, with their arguments, of programs that do one thing.

## sudoedit

To let someone change one file root owns, give them **`sudoedit`**, not an editor. Make a file for amira to edit, and a rule for it. In the rule, `sudoedit` is written without a path:

```console runnable
$ printf 'port=80\n' | sudo tee /etc/app.conf > /dev/null

$ printf 'amira ALL=(root) NOPASSWD: sudoedit /etc/app.conf\n' > edit.rule

$ sudo install -m 440 edit.rule /etc/sudoers.d/amira-edit
```

`sudoedit FILE`, which is the same as `sudo -e FILE`, copies the file to a temporary file amira owns, runs their editor on the copy *as amira*, and when the editor exits, copies the result back as root. Their editor is the one `SUDO_EDITOR`, `VISUAL` or `EDITOR` names, in that order. A shell escape in it gets amira a shell as amira, which amira had anyway. Any program that edits a file in place will do as an editor, so `sed -i` stands in for one here:

```console runnable
$ sudo -u amira env SUDO_EDITOR="sed -i s/80/8080/" sudoedit -n /etc/app.conf; echo "status $?"
status 0

$ cat /etc/app.conf
port=8080

$ ls -l /etc/app.conf
-rw-r--r-- 1 root root 10 Oct 28 04:50 /etc/app.conf

$ sudo -u amira env SUDO_EDITOR="sed -i s/80/8080/" sudo -n -e /etc/hosts; echo "status $?"
sudo: a password is required
status 1
```

The file changed, and stayed root's, `rw-r--r--`. `/etc/hosts` is not in the rule, so `sudo -e` refused it.

## What happened: the journal

Every `sudo`, and every `su`, writes a line to the journal: who, from which terminal and directory, as whom, and the whole command. **`journalctl -t sudo`** shows the ones `sudo` wrote; **`-o cat`** prints only the message. Those that amira ran:

```console runnable
$ sudo journalctl -t sudo -o cat --no-pager | grep -E '^ *amira :'
   amira : TTY=pts/2 ; PWD=/home/learner ; USER=root ; COMMAND=/usr/bin/systemctl restart cron
   amira : TTY=pts/2 ; PWD=/home/learner ; USER=root ; COMMAND=/usr/bin/find /etc/hostname -exec id ;
   amira : TTY=pts/2 ; PWD=/home/learner ; USER=root ; COMMAND=/usr/bin/find /etc/hostname -exec id ;
   amira : TTY=pts/2 ; PWD=/home/learner ; USER=root ; COMMAND=/usr/bin/find /etc/hostname
   amira : TTY=pts/2 ; PWD=/home/learner ; USER=root ; COMMAND=/usr/bin/sed -i s/80/8080/ -- /etc/app.conf
```

- **`amira :`** is who ran `sudo`, whatever user the command ran as.
- **`TTY=pts/2`** is the terminal. Yours is `pts/1`; the outer `sudo -u amira` ran its command in a new one, `pts/2`, because of `use_pty`.
- **`PWD`** is the directory, which `sudo -u` kept.
- **`USER=root`** is who the command ran as, and **`COMMAND`** is the command, with its full path.
- The `sudoedit` line names amira's editor and the real file, though the editor ran as amira, on a copy.

The `-n` attempts that stopped at the password are not there. If you typed amira's commands at their keyboard above, their refusals are, with `command not allowed` before `TTY`, and so are the wrong passwords, as a line from `pam_unix(sudo:auth)`:

```console
   amira : command not allowed ; TTY=pts/1 ; PWD=/home/amira ; USER=root ; COMMAND=/usr/bin/systemctl stop cron
pam_unix(sudo:auth): authentication failure; logname=learner uid=1001 euid=0 tty=/dev/pts/1 ruser=amira rhost=  user=amira
```

`su` writes its own lines, which **`_COMM=su`** picks out: every message from a process named `su`. `grep -v` drops a harmless line about a missing locale file:

```console runnable
$ sudo journalctl _COMM=su -o cat --no-pager | grep -v pam_env
(to amira) root on pts/2
pam_unix(su-l:session): session opened for user amira(uid=1001) by learner(uid=0)
pam_unix(su-l:session): session closed for user amira
```

That is the `sudo su - amira -c id` from the start: `su` ran as root, from `pts/2`, and opened amira's session for learner, the name you logged in with, at UID 0. `su-l` is the PAM service `su -` uses. A wrong password at `su - amira` adds these, the second one being the line to look for:

```console
pam_unix(su-l:auth): authentication failure; logname=learner uid=1000 euid=0 tty=/dev/pts/1 ruser=learner rhost=  user=amira
FAILED SU (to amira) learner on pts/1
```

## Recording sessions

The journal has the command, not what it did. **`Defaults log_output`** makes `sudo` record everything a command prints, with the timing, and **`sudoreplay`** plays it back. Turn it on for learner:

```console runnable
$ printf 'Defaults:learner log_output\n' > log.rule

$ sudo install -m 440 log.rule /etc/sudoers.d/learner-log

$ sudo id
uid=0(root) gid=0(root) groups=0(root)

$ sudo sudoreplay.ws -l
Oct 28 05:10:33 2026 : learner : HOST=lab1 ; TTY=pts/1 ; CWD=/home/learner ; USER=root ; TSID=000001 ; COMMAND=/usr/bin/id
Oct 28 05:10:33 2026 : learner : HOST=lab1 ; TTY=pts/1 ; CWD=/home/learner ; USER=root ; TSID=000002 ; COMMAND=/usr/bin/sudoreplay.ws -l
```

**`sudoreplay -l`** lists the recordings; it was recorded too, since it ran with `sudo`. **`TSID`** is each one's name, and `sudoreplay TSID` plays it, at the speed it first ran:

```console runnable
$ sudo sudoreplay.ws 000001; echo "status $?"
Replaying sudo session: /usr/bin/id
uid=0(root) gid=0(root) groups=0(root)
status 0

$ sudo ls /var/log/sudo-io/00/00/01
log  log.json  stderr  stdout  timing  ttyout

$ sudo rm /etc/sudoers.d/learner-log
```

Each recording is a directory under `/var/log/sudo-io`: the session's details in `log` and `log.json`, what it printed in `stdout`, `stderr` and `ttyout`, and when, in `timing`. `log_input` would record what was typed as well, passwords typed into the command included. `sudoreplay -l user amira` or `-l command id` picks recordings out by who or what.

**`cvtsudoers`** converts rules to other formats, JSON among them, which a program can read without parsing the rule language:

```console runnable
$ sudo cvtsudoers.ws -f json /etc/sudoers.d/amira
{
    "User_Specs": [
        {
            "User_List": [
                { "username": "amira" }
            ],
            "Host_List": [
                { "hostname": "ALL" }
            ],
            "Cmnd_Specs": [
                {
                    "runasusers": [
                        { "username": "root" }
                    ],
                    "Options": [
                        { "authenticate": false }
                    ],
                    "Commands": [
                        { "command": "/usr/bin/systemctl restart cron" }
                    ]
                }
            ]
        }
    ]
}
```

The four parts of the rule are all there, and `NOPASSWD` has become `"authenticate": false`.

## run0

**`run0`** is systemd's answer to `sudo`, and has no setuid bit. It asks systemd to start the command as a new service, as root, and asks **polkit**, the service that decides such questions, whether you may. The command does not inherit anything from your shell, and `run0` connects it to your terminal with **`systemd-pty-forward`**, which also tints the terminal's background while it runs. This machine has no polkit:

```console runnable
$ dpkg -l polkitd | tail -1
un  polkitd        <none>       <none>       (no description available)

$ run0 id
Failed to start transient service unit: Access denied
```

With nobody to ask, systemd refuses everyone but root. On a desktop with polkit, `run0` opens a password prompt instead. `systemd-pty-forward` can also run a command by itself, in a terminal of its own:

```console runnable
$ systemd-pty-forward id
Press ^] three times within 1s to disconnect TTY.
uid=1000(learner) gid=1000(learner) groups=1000(learner),27(sudo),999(docker)
```

That is the lesson's work. Leave the machine, and stop it, which throws every account and rule away:

```console runnable
$ exit
logout

$ lab stop
```

## The commands

| To | Use |
|---|---|
| Log in as another account | `su - NAME`, or `sudo -u NAME -i` |
| Run one command as another account | `sudo -u NAME COMMAND`, or as root `runuser -u NAME -- COMMAND` |
| Run one command as root | `sudo COMMAND` |
| A root shell | `sudo -i`, or `sudo -s` where you are |
| See what someone may run | `sudo -l`, `sudo -l -U NAME` |
| Check rules | `visudo -c`, `visudo -c -f FILE` |
| Add a rule | write it to a file, `visudo -c -f FILE`, `install -m 440 FILE /etc/sudoers.d/NAME` |
| Edit a rule file | `visudo -f FILE` |
| Let someone edit one file | `NAME ALL=(root) sudoedit /path`, then `sudoedit /path` |
| Never ask for a password | `sudo -n`; forget it with `sudo -k` |
| What was run | `journalctl -t sudo`, `journalctl _COMM=su` |
| Record and replay | `Defaults:NAME log_output`, `sudoreplay -l`, `sudoreplay TSID` |

```quiz
id: su-dash
question: "You are in /srv/app and run  su amira  without a dash. Which is true in the new shell?"
options:
  - "You are in /home/amira, with amira's PATH"
  - text: "You are amira, still in /srv/app, with your own PATH"
    correct: true
  - "You are still learner until you type exit"
  - "su without a dash switches to root"
explain: "Without -, su changes the user and sets HOME, USER, LOGNAME and SHELL, and keeps the rest: the directory, PATH and your variables. su - starts amira's login shell, in their home, with their environment."
```

```quiz
id: su-root-locked
question: "On Ubuntu,  su -  says Authentication failure, even when you type your own password correctly. Why?"
options:
  - "su needs sudo in front of it on Ubuntu"
  - text: "su asks for root's password, and Ubuntu's root has none: the account is locked"
    correct: true
  - "Your account is not in the sudo group"
  - "su - only works from a console"
explain: "su asks for the target account's password. passwd -S root shows L. Ubuntu gives root's power through sudo, with each person's own password; sudo -i gives a root shell."
```

```quiz
id: su-dot-file
question: "You saved a rule as /etc/sudoers.d/deploy.conf. visudo -c -f on it says parsed OK, and  sudo -l -U deploy  says deploy may not run sudo. Why?"
options:
  - "The file must be mode 0644"
  - "Rules only take effect after a reboot"
  - text: "@includedir skips file names that contain a dot"
    correct: true
  - "The rule must also be in /etc/sudoers"
explain: "sudo skips files in sudoers.d whose names contain . or end in ~, which are what editors and package managers leave as backups. Name the file deploy. visudo -c, which lists every file it reads, would not have listed it."
```

```quiz
id: su-less
question: "A rule lets amira run  /usr/bin/less /var/log/syslog  as root, and nothing else. What may amira do as root?"
options:
  - "Only read /var/log/syslog"
  - "Read any file under /var/log"
  - text: "Anything: less runs a shell with !, and the shell runs as root"
    correct: true
  - "Nothing, until amira types their password"
explain: "A program that can start others gives away root. Pagers, editors, find -exec, awk and tar all can. Give access to the logs through a group such as adm, and to edit files, a sudoedit rule."
```

```mistakes
- **Editing `/etc/sudoers` with a plain editor.** One typo costs a rule, or on older versions all of `sudo`. Use `visudo`, or check a file with `visudo -c -f` before installing it.
- **A command without its full path.** `visudo` refuses it; write `/usr/bin/systemctl`.
- **A dot in a file name in `/etc/sudoers.d`.** `amira.conf` is never read. Name it `amira`.
- **Rules for `find`, `less`, `vim`, `tar`, interpreters or shells.** Each gives away root. List exact commands, and use `sudoedit` for files.
- **Expecting the strictest rule to win.** The last matching rule wins, so a later `NOPASSWD` beats an earlier rule that asks.
- **`su` without `-`.** You keep your `PATH` and directory, and commands run from the wrong place.
- **`sudo -s` or `sudo -i` and staying there.** Everything after runs as root. Run single commands with `sudo`.
- **Looking for `sudoreplay` or `cvtsudoers` on Ubuntu.** The original's programs end in `.ws`: `sudoreplay.ws`, `cvtsudoers.ws`.
```

## Practice

These tasks work in the lab machine. Each one's setup stops it first, so it starts fresh. Make the change with `lab` and `sudo`, or from the node with `lab run`, which runs a command as root in the machine, then press **Check my work**.

```task
id: sudo-restart-rule
title: Let deploy restart cron
goal: |
  In the lab machine, the account `deploy` changes cron jobs and has to restart the cron service afterwards. Let it run `systemctl restart cron` as root without a password, and nothing else: no other command, not even another `systemctl` command, and as no user but root. Put the rule in a file of its own in `/etc/sudoers.d`, which `visudo -c` accepts.
setup: |
  lab stop
  lab run 'useradd -m -s /bin/bash deploy'
hints:
  - 'A rule reads `WHO HOSTS=(AS_WHOM) NOPASSWD: COMMAND ARGUMENTS`, with the command as a full path. `command -v systemctl` prints it.'
  - 'Write the rule to a file, check it with `visudo -c -f FILE`, then `install -m 440 FILE /etc/sudoers.d/deploy`. A file name with a dot in it is skipped.'
  - '`lab run "runuser -u deploy -- sudo -n -l"` shows what deploy may run.'
checks:
  - name: deploy may restart cron without a password, and may not stop it or run id
    run: lab run 'runuser -u deploy -- sudo -n systemctl restart cron && echo restarted; runuser -u deploy -- sudo -n systemctl stop cron 2>&1; runuser -u deploy -- sudo -n id 2>&1'
    expect: |
      restarted
      sudo: a password is required
      sudo: a password is required
  - name: only as root
    run: lab run 'runuser -u deploy -- sudo -n -u root systemctl restart cron && echo "as root"; runuser -u deploy -- sudo -n -u nobody systemctl restart cron 2>&1'
    expect: |
      as root
      sudo: a password is required
  - name: visudo -c accepts every file, and the rule is in a file of its own in /etc/sudoers.d
    run: lab run 'visudo -c -q && echo valid; grep -c deploy /etc/sudoers; grep -l -r deploy /etc/sudoers.d | wc -l'
    expect: |
      valid
      0
      1
solution: |
  lab run "echo 'deploy ALL=(root) NOPASSWD: /usr/bin/systemctl restart cron' > /tmp/deploy.rule"
  lab run 'visudo -c -f /tmp/deploy.rule && install -m 440 /tmp/deploy.rule /etc/sudoers.d/deploy'
  lab run 'runuser -u deploy -- sudo -n -l'
```

```task
id: sudo-edit-group
title: Let the web admins edit one file
goal: |
  In the lab machine, `/etc/app.conf` belongs to root. Members of the group `webadmins` must be able to edit it as root with `sudoedit`, without a password, and run nothing else with `sudo`. tomas is a member. lina will join next week and must get the same right without anyone touching the rules again, so write the rule for the group, not for tomas. amira, who is not a member, must not be able to edit it. The file stays root's, `rw-r--r--`.
setup: |
  lab stop
  lab run 'groupadd webadmins && useradd -m -G webadmins tomas && useradd -m lina && useradd -m amira && printf "port=80\n" > /etc/app.conf'
hints:
  - '`%webadmins` at the start of a rule means the members of the group.'
  - 'In a rule, `sudoedit` is written without a path, followed by the file.'
  - 'To test as tomas from the node: `lab run "runuser -u tomas -- env SUDO_EDITOR=true sudoedit -n /etc/app.conf"`.'
checks:
  - name: tomas edits /etc/app.conf with sudoedit, and it stays root's
    run: |
      lab run 'runuser -u tomas -- env SUDO_EDITOR="sed -i s/^port=.*/port=8080/" sudoedit -n /etc/app.conf && cat /etc/app.conf && stat -c "%a %U %G" /etc/app.conf'
    expect: |
      port=8080
      644 root root
  - name: lina, once in webadmins, may edit it too
    run: lab run 'usermod -aG webadmins lina && runuser -u lina -- env SUDO_EDITOR=true sudoedit -n /etc/app.conf && echo "lina may"'
    expect: lina may
  - name: amira may not edit it, and tomas may run nothing else
    run: lab run 'runuser -u tomas -- env SUDO_EDITOR=true sudoedit -n /etc/app.conf && echo "tomas may"; runuser -u amira -- env SUDO_EDITOR=true sudoedit -n /etc/app.conf 2>&1; runuser -u tomas -- sudo -n id 2>&1'
    expect: |
      tomas may
      sudoedit: a password is required
      sudo: a password is required
solution: |
  lab run "echo '%webadmins ALL=(root) NOPASSWD: sudoedit /etc/app.conf' > /tmp/webadmins.rule"
  lab run 'visudo -c -f /tmp/webadmins.rule && install -m 440 /tmp/webadmins.rule /etc/sudoers.d/webadmins'
  lab run 'runuser -u tomas -- sudo -n -l'
```

```task
id: sudo-audit
title: What did ops run?
goal: |
  In the lab machine, the account `ops` was given `NOPASSWD: ALL` in `/etc/sudoers.d/ops`, and has used it. Before ops loses that: write the commands ops ran as root, in the order it ran them, one per line, as the journal names them (the full path and the arguments), into `~/lab/users-and-permissions/sudo-and-su/found.txt` in the node. Then take away ops's `sudo` rights, keeping the account, and remove the account ops made, with its home.
setup: |
  mkdir -p /home/learner/lab/users-and-permissions/sudo-and-su
  rm -f /home/learner/lab/users-and-permissions/sudo-and-su/found.txt
  lab stop
  lab run 'useradd -m -s /bin/bash ops && echo "ops ALL=(ALL) NOPASSWD: ALL" > /etc/sudoers.d/ops && chmod 440 /etc/sudoers.d/ops'
  lab run 'cd /home/ops && runuser -u ops -- sudo -n id >/dev/null && runuser -u ops -- sudo -n cat /etc/shadow >/dev/null && runuser -u ops -- sudo -n useradd -m helper'
hints:
  - '`lab run "journalctl -t sudo -o cat"` prints what sudo logged. The lines that start with `ops :` are ops''s.'
  - '`sed "s/.*COMMAND=//"` keeps what follows `COMMAND=`.'
  - 'ops''s rights are in one file. `userdel -r` removes an account and its home.'
checks:
  - name: found.txt lists ops's three commands, in order
    run: cat /home/learner/lab/users-and-permissions/sudo-and-su/found.txt
    expect: |
      /usr/bin/id
      /usr/bin/cat /etc/shadow
      /usr/sbin/useradd -m helper
  - name: ops may run nothing with sudo, and still has its account
    run: lab run 'id -un ops && sudo -l -U ops'
    expect: |
      ops
      User ops is not allowed to run sudo on lab1.
  - name: helper and its home are gone
    run: lab run 'getent passwd helper || echo "no helper"; test -e /home/helper || echo "no home"'
    expect: |
      no helper
      no home
solution: |
  lab run 'journalctl -t sudo -o cat' | grep -E '^ *ops :' | sed 's/.*COMMAND=//' > ~/lab/users-and-permissions/sudo-and-su/found.txt
  cat ~/lab/users-and-permissions/sudo-and-su/found.txt
  lab run 'rm /etc/sudoers.d/ops'
  lab run 'userdel -r helper'
```
