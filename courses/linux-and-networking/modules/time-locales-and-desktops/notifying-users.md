---
id: notifying-users
title: "Notifying users"
summary: "Tell people what's about to happen to their machine: wall and shutdown for those logged in now, /etc/motd for those who log in later, and /etc/issue and /etc/issue.net for those who haven't logged in yet."
minutes: 25
objectives:
  - Tell logged-in users about maintenance with `wall`, and schedule it with `shutdown`
  - Say what `/etc/nologin` does during a scheduled shutdown
  - Set the message after login with `/etc/motd`, and find the parts Ubuntu generates
  - Set the message before login with `/etc/issue` and `/etc/issue.net`, and read their escape codes
sources:
  - title: "wall(1)"
    url: https://man7.org/linux/man-pages/man1/wall.1.html
  - title: "shutdown(8)"
    url: https://www.freedesktop.org/software/systemd/man/latest/shutdown.html
  - title: "motd(5)"
    url: https://man7.org/linux/man-pages/man5/motd.5.html
  - title: "issue(5)"
    url: https://man7.org/linux/man-pages/man5/issue.5.html
  - title: "agetty(8)"
    url: https://man7.org/linux/man-pages/man8/agetty.8.html
resources:
  - title: "pam_motd(8)"
    url: https://man7.org/linux/man-pages/man8/pam_motd.8.html
    kind: reference
    note: "The PAM module that shows the message, and where it looks."
---

## Who are you telling?

There are three moments you can reach a person, and each has a file or a command:

| Who | When | How |
|---|---|---|
| Logged in now | Right now | `wall`, and `shutdown` when it's about shutting down |
| About to log in | Before the password | `/etc/issue` on a console, `/etc/issue.net` over the network |
| Just logged in | After the password | `/etc/motd` |

This all changes the system, so it's in the lab machine.

## wall

`wall` writes to every logged-in terminal. Its name is "write to all". The message comes from the argument, a file, or standard input, and it arrives with a banner saying who sent it.

A terminal has to be logged in to get it, and `-n` drops the banner if you're root. Try it on your own terminal:

```console runnable
$ lab
Ubuntu 26.04 LTS
$ sudo wall 'The file server restarts at 18:00. Please save your work.'

Broadcast message from root@lab1 (pts/2) (Sat Nov  7 07:12:20 2026):

The file server restarts at 18:00. Please save your work.

$ sudo wall -n 'No banner this time.'

No banner this time.

$ printf 'From a file,\nwith two lines.\n' > ~/notice.txt
$ sudo wall ~/notice.txt

Broadcast message from root@lab1 (pts/2) (Sat Nov  7 07:12:21 2026):

From a file,
with two lines.

$ rm ~/notice.txt
```

The banner names the sender, its terminal and the time. A `wall` line can wait: a terminal gets it when a program writes to it, and full-screen programs like editors can have it drawn over their text, so people need to look twice.

Who can write to a terminal is ordinary file permission. A terminal is a device file, owned by its user:

```console runnable
$ ls -l $(tty) | cut -d' ' -f1,3,4
crw------- learner tty
$ wall 'A message from an ordinary user'

Broadcast message from learner@lab1 (pts/1) (Sat Nov  7 07:12:22 2026):

A message from an ordinary user

$ sudo wall 'A message from root'

Broadcast message from root@lab1 (pts/2) (Sat Nov  7 07:12:22 2026):

A message from root

```

Here only you can write to your terminal, and root isn't held back by permissions. On a machine with the `mesg` command (`util-linux`), `mesg y` adds write permission for the `tty` group, which lets other users' `wall` and `write` reach you, and `mesg n` takes it away. Neither command is in this machine. `write USER` is the one-to-one version of `wall`, and `wall -g GROUP` sends only to members of one group.

## shutdown

`shutdown` takes a time and a message. It warns everyone with `wall`, and it warns them again as the time comes nearer.

The time can be `now`, `+MINUTES` or `HH:MM`:

| Command | Effect |
|---|---|
| `shutdown now` | Power off now |
| `shutdown +15 'Disk swap'` | Power off in 15 minutes, with that message |
| `shutdown -r 18:00 'Kernel update'` | Reboot at 18:00 |
| `shutdown -H now` | Halt: stop the system without cutting power |
| `shutdown -k +15 'Disk swap'` | Warn only. Nothing shuts down |
| `shutdown -c` | Cancel a scheduled shutdown |
| `shutdown --show` | Show what's scheduled |

`-k` is useful when you want the warning alone. Here's a scheduled one. It's far enough ahead that nothing happens, and we cancel it:

```console runnable
$ sudo shutdown +30 'Disk swap in the server room'; sleep 1
Shutdown scheduled for Sat 2026-11-07 07:42:23 UTC, use 'shutdown -c' to cancel.
$ shutdown --show
Shutdown scheduled for Sat 2026-11-07 07:42:23 UTC, use 'shutdown -c' to cancel.
$ sudo cat /run/systemd/shutdown/scheduled | grep -vE '^USEC='
WARN_WALL=1
MODE=poweroff
UID=0
TTY=pts/2
WALL_MESSAGE=Disk\x20swap\x20in\x20the\x20server\x20room
$ sudo shutdown -c; sleep 1

Broadcast message from root@lab1 on pts/2 (Sat 2026-11-07 07:12:25 UTC):

System shutdown has been cancelled
$ shutdown --show; echo status $?
No scheduled shutdown.
status 1
```

On this system `shutdown` is a link to `systemctl`, as an earlier lesson showed. The schedule is that small file, and `systemd-shutdownd`'s job has moved into `logind`, which reads it and sends the warnings.

## /etc/nologin

Five minutes before a scheduled shutdown, `logind` creates `/run/nologin`. PAM's `pam_nologin` module then turns away ordinary users at login, with that file's text as the reason. Root can still get in.

You can use the same mechanism without a shutdown. `/etc/nologin` and `/run/nologin` both work:

```console runnable
$ sudo grep -n nologin /etc/pam.d/sshd /etc/pam.d/login
/etc/pam.d/sshd:6:# Disallow non-root logins when /etc/nologin exists.
/etc/pam.d/sshd:7:account    required     pam_nologin.so
/etc/pam.d/login:15:# Disallows other than root logins when /etc/nologin exists
/etc/pam.d/login:17:auth       requisite  pam_nologin.so
$ printf 'Maintenance until 19:00.\n' | sudo tee /etc/nologin
Maintenance until 19:00.
$ exit
logout
$ lab run 'id -un; ls /etc/nologin'
root
/etc/nologin
$ lab run 'rm -f /etc/nologin'
```

The `lab` command enters the machine without going through a login, so it doesn't get refused. Over `ssh` or on the console, an ordinary user would see `Maintenance until 19:00.` and be disconnected. Remember to remove the file, or nobody can log in tomorrow either. On many systems `/run/nologin` is the safer place, since `/run` is emptied at boot.

## /etc/motd

The *message of the day* appears after a successful login. PAM prints it, through `pam_motd`, in both `login` and `sshd`:

```console runnable
$ lab
Ubuntu 26.04 LTS
$ grep -n pam_motd /etc/pam.d/sshd /etc/pam.d/login
/etc/pam.d/sshd:33:session    optional     pam_motd.so  motd=/run/motd.dynamic
/etc/pam.d/sshd:34:session    optional     pam_motd.so noupdate
/etc/pam.d/login:33:session    optional   pam_motd.so motd=/run/motd.dynamic
/etc/pam.d/login:34:session    optional   pam_motd.so noupdate
$ ls -l /etc/motd
ls: cannot access '/etc/motd': No such file or directory
$ ls /etc/update-motd.d
00-header  10-help-text  50-motd-news
$ sudo sshd -T 2>/dev/null | grep -E '^printmotd '
printmotd no
```

Two lines in PAM's file show the two sources. The first (`motd=/run/motd.dynamic`) is what the scripts in `/etc/update-motd.d` generated: Ubuntu's welcome and its news. The second is the static file, `/etc/motd`, for what you want to say. `sshd`'s own `PrintMotd` is off so that the message doesn't appear twice.

`/etc/motd` doesn't exist here until you write it:

```console runnable
$ printf 'This machine is retired on 1 December.\n' | sudo tee /etc/motd
This machine is retired on 1 December.
$ ls ~/.hushlogin
/home/learner/.hushlogin
```

That last file is in the way. An empty `~/.hushlogin` in a home folder turns the message off for that user, and a learner's home has one, to keep the course's terminal quiet. `lab` doesn't go through a login either, so you won't see the message by opening another `lab` shell.

A real login shows it. Here's one, with `~/.hushlogin` moved aside and the generated scripts turned off, so that only this file's text and Ubuntu's legal notice are left:

```console
$ sudo login -f learner
The programs included with the Ubuntu system are free software;
the exact distribution terms for each program are described in the
individual files in /usr/share/doc/*/copyright.

Ubuntu comes with ABSOLUTELY NO WARRANTY, to the extent permitted by
applicable law.

This machine is retired on 1 December.
```

That one isn't for typing here. `login` hangs up the terminal it runs on, which is right for a console and can take your shell with it. Clean up instead:

```console runnable
$ sudo rm /etc/motd
$ exit
logout
```

The message is printed by the login, between authenticating and starting your shell. Anyone who already had a shell open won't see it, so it's no use for urgent news. That's `wall`'s job.

## /etc/issue and /etc/issue.net

Those files come before the password. `agetty`, the program that prints `login:` on a console, reads `/etc/issue` first. It understands escape codes:

```console runnable
$ lab
Ubuntu 26.04 LTS
$ cat /etc/issue
Ubuntu 26.04.1 LTS \n \l
$ cat /etc/issue.net
Ubuntu 26.04.1 LTS
$ agetty --show-issue
Ubuntu 26.04.1 LTS lab1 tty1
```

| Code | Prints |
|---|---|
| `\n` | The host name |
| `\l` | The terminal's name |
| `\r` | The kernel release |
| `\s` | The operating system's name |
| `\m` | The architecture |
| `\d` `\t` | The date and time |
| `\S` | A name from `/etc/os-release`, as in `\S{PRETTY_NAME}` |
| `\4` | The machine's IPv4 address |

A console login is one of the few places where a user sees the machine's address before they've logged in. `\4{eth0}` is a popular choice for that.

`/etc/issue.net` is the same idea for network logins, and it's not automatic. Ssh shows a file only if `Banner` names one, and it doesn't expand the codes. Nobody reads `\n`-style codes in that file, so plain text is right:

```console runnable
$ sudo sshd -T 2>/dev/null | grep -E '^banner '
banner none
$ printf 'Authorised users only. Activity is logged.\n' | sudo tee /etc/issue.net
Authorised users only. Activity is logged.
$ printf 'Banner /etc/issue.net\n' | sudo tee /etc/ssh/sshd_config.d/banner.conf
Banner /etc/issue.net
$ sudo sshd -T 2>/dev/null | grep -E '^banner '
banner /etc/issue.net
$ sudo rm /etc/ssh/sshd_config.d/banner.conf
$ printf 'Ubuntu 26.04.1 LTS\n' | sudo tee /etc/issue.net
Ubuntu 26.04.1 LTS
$ exit
logout
```

Both of these files are also a legal tool. In many places a warning banner is what lets an organisation prosecute someone who breaks in. A welcome message there has caused real trouble in court, so the text should warn and it shouldn't welcome. Say nothing about the operating system or its version either, since that helps an attacker more than a user.

## The commands

| Command | What it does |
|---|---|
| `wall TEXT` / `wall FILE` | Write to every logged-in terminal |
| `wall -g GROUP` / `-n` | Send to one group, or drop the banner |
| `mesg y` / `mesg n` | Let other users write to your terminal, or not |
| `write USER` | Write to one user |
| `shutdown +M TEXT` / `HH:MM` | Schedule, and warn everyone |
| `shutdown -k +M TEXT` | Warn with no shutdown |
| `shutdown -c` / `--show` | Cancel or show a schedule |
| `agetty --show-issue` | Print `/etc/issue` as a console would |
| `sshd -T` | Print sshd's settings, `banner` among them |

## Practice

```quiz
id: nu-motd-issue
question: 'You want a warning to appear *before* someone types a password over ssh. What do you set?'
options:
  - text: 'A `Banner` line in sshd''s configuration, usually pointing at `/etc/issue.net`'
    correct: true
  - text: '`/etc/motd`'
  - text: '`/etc/issue`, which ssh reads on its own'
  - text: 'A `wall` command in a login script'
explain: '`/etc/motd` appears after login. `/etc/issue` is for the console''s `agetty`. Ssh shows a file only if `Banner` names it.'
```

```quiz
id: nu-k
question: 'What does `shutdown -k +10 ''Reboot soon''` do?'
options:
  - text: 'Sends the warning, and doesn''t shut anything down'
    correct: true
  - text: 'Kills every process after ten minutes'
  - text: 'Reboots in ten minutes without warning'
  - text: 'Cancels any shutdown scheduled for the next ten minutes'
explain: '`-k` is warn-only. The rest of the command is what a real shutdown would say.'
```

```quiz
id: nu-mesg
question: 'A user has run `mesg n`. Who can still put a `wall` message on their terminal?'
options:
  - text: 'Root'
    correct: true
  - text: 'Nobody'
  - text: 'Members of their group'
  - text: 'Any user, since `mesg` only affects `write`'
explain: '`mesg n` removes the group''s write permission on the terminal, and that stops ordinary users. Root isn''t held back by file permissions.'
```

```quiz
id: nu-nologin
question: 'What keeps ordinary users out while `/etc/nologin` exists?'
options:
  - text: 'The PAM module `pam_nologin`, which shows the file''s text and refuses them'
    correct: true
  - text: 'The kernel, which checks that path at every `exec`'
  - text: 'A firewall rule that `shutdown` adds'
  - text: '`logind`, which stops every running session'
explain: 'It''s a PAM check at login. People logged in already stay in, and root isn''t refused.'
```

```quiz
id: nu-hush
question: 'One user never sees `/etc/motd`, and everyone else does. What''s the first thing to check?'
options:
  - text: 'Whether `~/.hushlogin` exists in their home folder'
    correct: true
  - text: 'Whether `/etc/motd` is readable by their group'
  - text: 'Whether their shell is `bash`'
  - text: 'Whether `PrintMotd` is on in `sshd_config`'
explain: 'That empty file turns the message off for that one user. `PrintMotd` applies to every user.'
```

```task
id: nu-messages
title: Set all three messages
goal: |
  In the lab machine:

  1. `/etc/motd` says exactly `Backups run at 02:00.`
  2. `/etc/issue` says the machine's name and terminal with escape codes, in the form `lab1 on tty1` when read at the first console. It's one line, with no other text.
  3. `/etc/issue.net` says exactly `Authorised users only.`
  4. Sshd shows `/etc/issue.net` before a password, through a file you add in `/etc/ssh/sshd_config.d/`.
setup: |
  lab stop
  lab run 'rm -f /etc/motd /etc/ssh/sshd_config.d/*banner*; printf "Ubuntu 26.04.1 LTS\n" > /etc/issue.net; printf "Ubuntu 26.04.1 LTS \\\\n \\\\l\n\n" > /etc/issue'
hints:
  - '`printf ''%s\n'' ''text'' | sudo tee /etc/motd` writes a file as root.'
  - '`\n` and `\l` are the codes, so the line is `\n on \l`. `printf ''%s\n''` keeps them as written.'
  - '`sudo sshd -T | grep banner` shows whether your file took effect.'
checks:
  - name: the message after login
    run: |
      lab run 'cat /etc/motd'
    expect: |
      Backups run at 02:00.
    timeout: 120
  - name: the console's message
    run: |
      lab run 'cat /etc/issue'
    expect: |
      \n on \l
  - name: the network's message
    run: |
      lab run 'cat /etc/issue.net'
    expect: |
      Authorised users only.
  - name: ssh shows it
    run: |
      lab run 'sshd -T 2>/dev/null | grep -E "^banner "'
    expect: |
      banner /etc/issue.net
solution: |
  lab run 'printf "%s\n" "Backups run at 02:00." > /etc/motd'
  lab run 'printf "%s\n" "\\n on \\l" > /etc/issue'
  lab run 'printf "%s\n" "Authorised users only." > /etc/issue.net'
  lab run 'printf "Banner /etc/issue.net\n" > /etc/ssh/sshd_config.d/banner.conf'
```

```task
id: nu-schedule
title: Schedule, read, cancel
goal: |
  In the lab machine:

  1. Schedule a reboot in 45 minutes with the message `Kernel update`.
  2. Read back what's scheduled, and write the value of `MODE=` and of `WALL_MESSAGE=` from `/run/systemd/shutdown/scheduled` to `/home/learner/lab/notify/sched.txt`, one per line, in that order, with only the values. The file stores a space as `\x20`, and you write it as it stands.
  3. Cancel it.
setup: |
  rm -rf /home/learner/lab/notify
  mkdir -p /home/learner/lab/notify
  chown learner:learner /home/learner/lab/notify
  lab stop
  lab run 'shutdown -c 2>/dev/null; true'
hints:
  - '`sudo shutdown -r +45 "Kernel update"`.'
  - 'The file''s lines are `NAME=value`. `sed -n "s/^MODE=//p"` prints one value.'
  - '`sudo shutdown -c` cancels.'
checks:
  - name: what you read
    run: |
      cat /home/learner/lab/notify/sched.txt
    expect: |
      reboot
      Kernel\x20update
  - name: it's cancelled
    run: |
      lab run 'ls /run/systemd/shutdown/scheduled 2>/dev/null | wc -l'
    expect: |
      0
    timeout: 120
solution: |
  lab run 'shutdown -r +45 "Kernel update"'
  lab run 'sed -n -e "s/^MODE=//p" -e "s/^WALL_MESSAGE=//p" /run/systemd/shutdown/scheduled' > ~/lab/notify/sched.txt
  lab run 'shutdown -c'
```

```mistakes
- Leaving `/etc/nologin` behind after maintenance. Nobody but root can log in until it's gone.
- Writing a welcome in `/etc/issue.net`. It should warn, and it shouldn't advertise your system's version.
- Forgetting that ssh ignores `/etc/issue.net` until `Banner` names it.
- Using `shutdown` when you only want to warn people. `shutdown -k` warns and leaves the system running.
- Expecting `\n` and `\l` to work over ssh. Only `agetty` expands them.
```
