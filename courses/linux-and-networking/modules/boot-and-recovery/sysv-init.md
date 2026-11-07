---
id: sysv-init
title: "SysV init"
summary: "The init system that came before systemd, and is still all over old machines and old scripts: inittab, runlevels and telinit, the scripts in /etc/init.d and the links in /etc/rc?.d, writing and registering one with start-stop-daemon and update-rc.d, chkconfig on the Red Hat side, and how far systemd still honours any of it."
minutes: 40
objectives:
  - Say what SysVinit does at boot, and read `/etc/inittab`
  - Say what `init` and `telinit` do with a runlevel, and what this machine does with them
  - Read an init script's header, and the `S` and `K` links in `/etc/rc?.d`
  - Write an init script around `start-stop-daemon`, and run it with `service` and `invoke-rc.d`
  - Register one with `update-rc.d`, and say what `chkconfig` and `/etc/rc.d/` are on other systems
  - Show how `systemd` turns an init script into a unit
sources:
  - title: "update-rc.d(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/update-rc.d.8.html
  - title: "invoke-rc.d(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/invoke-rc.d.8.html
  - title: "service(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/service.8.html
  - title: "start-stop-daemon(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/start-stop-daemon.8.html
  - title: "killall5(8)"
    url: https://manpages.ubuntu.com/manpages/resolute/man8/killall5.8.html
  - title: "systemd-sysv-generator(8)"
    url: https://man7.org/linux/man-pages/man8/systemd-sysv-generator.8.html
  - title: "The LSB init script conventions"
    url: https://refspecs.linuxbase.org/LSB_5.0.0/LSB-Core-generic/LSB-Core-generic/iniscrptact.html
resources:
  - title: "inittab(5)"
    url: https://manpages.debian.org/bookworm/sysvinit-core/inittab.5.en.html
    kind: reference
    note: "From a system that still has it. Every action and field."
  - title: "Debian Policy: system run levels and init.d scripts"
    url: https://www.debian.org/doc/debian-policy/ch-opersys.html#system-run-levels-and-init-d-scripts
    kind: docs
    note: "What a package's init script has to do, and the rules update-rc.d follows."
---

## Before systemd

For about twenty-five years, PID 1 on Linux was a small program from **SysVinit**, named after AT&T's System V Unix. It did something very simple. It read one file saying what to run, started a shell script for the current *runlevel*, and restarted a few programs if they died. All the intelligence was in the shell scripts, and all the ordering was in their names.

You will still meet it. Old servers run it, some small and embedded systems still choose it, and every script that says `/etc/init.d/nginx restart` or `service nginx restart` comes from it. Log in to the lab machine. It runs systemd, and SysVinit's own package is not on it, but a good many of the pieces are:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ ps -p 1 -o comm=; readlink /usr/sbin/init
systemd
../lib/systemd/systemd

$ ls /etc/inittab /etc/init.d/
ls: cannot access '/etc/inittab': No such file or directory
/etc/init.d/:
anacron  atd  chrony  cron  cups  dbus  fio  procps  rsync  screen-cleanup  ssh  x11-common

$ dpkg -S /usr/sbin/killall5 /usr/sbin/service /usr/sbin/update-rc.d /usr/sbin/start-stop-daemon
sysvinit-utils: /usr/sbin/killall5
init-system-helpers: /usr/sbin/service
init-system-helpers: /usr/sbin/update-rc.d
dpkg: /usr/sbin/start-stop-daemon
```

There is no `/etc/inittab`, and `init` is a link to `systemd`. But `/etc/init.d/` is full of scripts, since packages still ship them, and the tools to use them are there.

## inittab

On a real SysV machine, **`/etc/inittab`** is the first thing `init` reads. This is a typical one, written out here, since this machine does not have one:

```console
# /etc/inittab
id:3:initdefault:

si::sysinit:/etc/init.d/rcS

l0:0:wait:/etc/init.d/rc 0
l1:1:wait:/etc/init.d/rc 1
l2:2:wait:/etc/init.d/rc 2
l3:3:wait:/etc/init.d/rc 3
l5:5:wait:/etc/init.d/rc 5
l6:6:wait:/etc/init.d/rc 6

ca::ctrlaltdel:/sbin/shutdown -t3 -r now

1:2345:respawn:/sbin/getty 38400 tty1
2:23:respawn:/sbin/getty 38400 tty2
```

Each line has four fields, `id:runlevels:action:process`:

| Field | Meaning |
| --- | --- |
| `id` | A short name for the line, unique in the file |
| `runlevels` | The runlevels this line applies to, as digits together; empty means all |
| `action` | How to run it |
| `process` | The command |

And the actions you will see:

| Action | Meaning |
| --- | --- |
| `initdefault` | Not a command: this line's runlevel is the one to boot to |
| `sysinit` | Run once at boot, before anything else, and wait for it |
| `wait` | Run when entering the runlevel, and wait for it to finish |
| `once` | Run when entering the runlevel, and do not wait |
| `respawn` | Run it, and start it again each time it exits |
| `ctrlaltdel` | Run this when someone presses Ctrl-Alt-Delete |
| `powerfail`, `powerokwait` | Run these on a signal from a UPS daemon |

So read the file top to bottom, as `init` does. The default runlevel is 3. It runs `rcS` once, then `rc 3`, and when that finishes, it starts a `getty` on the first two terminals, and restarts each whenever someone logs out, which is the login prompt coming back. Every word of that is plain, and that is why it stayed for so long.

## Runlevels, init and telinit

A **runlevel** is the whole machine's state, as one digit:

| Runlevel | Meaning |
| --- | --- |
| 0 | Halt |
| 1, S | Single user: one root shell, no network |
| 2 | Multi-user. On Debian this is the normal one |
| 3 | Multi-user, text. On Red Hat this is the normal one for a server |
| 4 | Unused, for you to define |
| 5 | Multi-user, graphical. On Red Hat, a desktop |
| 6 | Reboot |

The only levels with a fixed meaning are 0, 1 and 6. What 2 to 5 mean is whatever a distribution set up in those folders.

The commands on that system are `init` and `telinit`, and they are the same program. PID 1 is the process called `init`, and running the command `init 3` from a shell does not start another: it notices it is not PID 1, and tells the real one to switch:

```console
# On a SysV machine
$ runlevel
N 3
$ who -r
         run-level 3  2010-05-04 09:12
$ sudo telinit 1      # goes to single user
$ sudo telinit q      # re-reads /etc/inittab, with no change of level
$ sudo init 6         # reboots
```

`runlevel` prints the previous and the current level, and `N` means there was no previous one. Going from level 3 to 1 stops whatever 1 does not run, and goes down to a single root shell, and `telinit q` is how to apply a change to `inittab`. That is the classic way to use **`inittab`, `telinit` and `init` with SysV init**.

Now try those commands here:

```console runnable
$ which telinit runlevel; echo "which says $?"
which says 1

$ who -r; echo "who says $?"
who says 0

$ ls /usr/lib/systemd/system | grep -c runlevel
0

$ sudo init 3; echo "init says $?"
init says 1
```

None of them does a thing. There is no `telinit` and no `runlevel`, `who -r` prints nothing since there is no `/run/utmp` to read, and `init 3` fails with no message at all, since this `init` is `systemd`, which no longer has a compatibility mode. The same goes for the `runlevelN.target` links. This is new. Ubuntu 24.04, Red Hat 9 and most machines in use today do have all of these, and there `init 3` is `systemctl isolate runlevel3.target`, and it works as you would expect. Here, the only names for those states are the target names from the last lesson. So learn both.

## The scripts

The work of a runlevel is in shell scripts. Each service has one in **`/etc/init.d/`**, and it takes a verb. Here is the start of a real one:

```console runnable
$ sed -n 1,18p /etc/init.d/cron | cut -c1-72
#!/bin/sh
# Start/stop the cron daemon.
#
### BEGIN INIT INFO
# Provides:          cron
# Required-Start:    $remote_fs $syslog $time
# Required-Stop:     $remote_fs $syslog $time
# Should-Start:      $network $named slapd autofs ypbind nscd nslcd winb
# Should-Stop:       $network $named slapd autofs ypbind nscd nslcd winb
# Default-Start:     2 3 4 5
# Default-Stop:
# Short-Description: Regular background program processing daemon
# Description:       cron is a standard UNIX program that runs user-spec
#                    programs at periodic scheduled times. vixie cron ad
#                    number of features to the basic UNIX cron, includin
#                    security and more powerful configuration options.
### END INIT INFO
```

The `### BEGIN INIT INFO` block is a comment that a program reads. It is the **LSB header**, a standard from the Linux Standard Base:

| Line | Meaning |
| --- | --- |
| `Provides` | The name others use to depend on this |
| `Required-Start` | What has to be running first; `$remote_fs` and friends are standard groups |
| `Should-Start` | What goes first, if it is there |
| `Default-Start` | The runlevels it should be on in |
| `Default-Stop` | The runlevels it should be stopped in |
| `Short-Description` | One line for status output |

Which runlevels it is on in is not settled by that header, though: it is settled by links in a folder per level, **`/etc/rc?.d/`**:

```console runnable
$ ls /etc/rc0.d /etc/rc1.d /etc/rc2.d /etc/rcS.d
/etc/rc0.d:
K01atd  K01chrony  K01fio

/etc/rc1.d:
K01atd  K01chrony  K01cups  K01fio

/etc/rc2.d:
K01fio  S01anacron  S01atd  S01chrony  S01cron  S01cups  S01dbus  S01rsync  S01ssh

/etc/rcS.d:
S01procps  S01screen-cleanup  S01x11-common

$ readlink /etc/rc2.d/S01cron
../init.d/cron
```

Every link has a name of the form `S01cron` or `K01fio`, and its parts are:

- **`S`** means start in this runlevel, and **`K`** means kill, that is, stop.
- **`01`** is the order, within that folder. The order *is* the dependency system: `S20` goes after `S10`. Here, all are `01`, as nothing on this machine computes an order, but on an older system you would see a range of numbers from 01 to 99.
- **`cron`** is the service, and the link points to its script.

So to enter runlevel 2, `/etc/init.d/rc 2` does the simplest thing possible: run every `K*` link in `/etc/rc2.d` with the word `stop`, in order, then every `S*` link with the word `start`, in order. Because it goes in order and waits, the machine boots one service at a time, and a service that hangs holds up every one behind it. That is the main thing systemd was built to fix. `rcS.d` is run once at boot, before any other level, for the early work that the `sysinit` line calls.

Run a script, and it does its own work. With this machine's scripts, you also see something that came later. Each of those includes a shared file, `/lib/lsb/init-functions`, and on a systemd machine that file changes the behaviour of the script:

```console runnable
$ /etc/init.d/cron status | sed -n 1,3p
○ cron.service - Regular background program processing daemon
     Loaded: loaded (/usr/lib/systemd/system/cron.service; disabled; preset: enabled)
     Active: inactive (dead)

$ ls /lib/lsb/init-functions.d/
00-verbose  40-systemd  50-ubuntu-logging
```

That is `systemctl status` answering, not the script's own code, since the file `40-systemd` passes it along. So on this machine, a command in an old habit gets the new behaviour.

## Writing one

To see every part, write a service. **`start-stop-daemon`** is Debian's helper for this: it starts a program in the background, records its PID, and later finds it and stops it. That part is hard to do well in plain shell. Here is a small program and a script for it:

```sh runnable
sudo tee /usr/local/bin/tickd > /dev/null <<'P'
#!/bin/sh
while :; do date +%s >> /var/log/tickd.log; sleep 1; done
P
sudo chmod 755 /usr/local/bin/tickd
sudo tee /etc/init.d/tickd > /dev/null <<'S'
#!/bin/sh
### BEGIN INIT INFO
# Provides:          tickd
# Required-Start:    $local_fs
# Required-Stop:     $local_fs
# Default-Start:     2 3 4 5
# Default-Stop:      0 1 6
# Short-Description: Writes a tick every second
### END INIT INFO
DAEMON=/usr/local/bin/tickd
PIDFILE=/run/tickd.pid
case "$1" in
  start)
    start-stop-daemon --start --background --make-pidfile --pidfile $PIDFILE --startas $DAEMON
    ;;
  stop)
    start-stop-daemon --stop --pidfile $PIDFILE --remove-pidfile
    ;;
  restart)
    $0 stop; $0 start
    ;;
  status)
    start-stop-daemon --status --pidfile $PIDFILE
    ;;
  *)
    echo "Usage: $0 {start|stop|restart|status}" >&2
    exit 3
    ;;
esac
S
sudo chmod 755 /etc/init.d/tickd
```

There is nothing to it but a `case`, and those verbs are the whole interface. Run it directly:

```console runnable
$ /etc/init.d/tickd; echo "with no verb: $?"
Usage: /etc/init.d/tickd {start|stop|restart|status}
with no verb: 3

$ sudo /etc/init.d/tickd start; echo "start: $?"
start: 0

$ sudo /etc/init.d/tickd status; echo "status: $?"
status: 0

$ sudo /etc/init.d/tickd stop; echo "stop: $?"
stop: 0

$ sudo /etc/init.d/tickd status; echo "status: $?"
status: 3
```

Those exit statuses are a convention, and the LSB defines them: status says `0` for running and `3` for stopped, and 3 is also what the script returns for a word it does not know.

The `start-stop-daemon` options in that script:

| Option | What it does |
| --- | --- |
| `--start`, `--stop`, `--status` | What to do |
| `--startas FILE` | The program to run |
| `--background` | Puts it in the background, for a program that does not do it itself |
| `--make-pidfile`, `--pidfile FILE` | Records its PID in this file |
| `--remove-pidfile` | Removes the file once it has stopped |
| `--exec FILE`, `--name NAME` | With no PID file, what to look for |

## Registering it

To make it start at boot, it needs those links. **`update-rc.d`** makes them from the script's header. It does not touch the script, and you never have to make them by hand:

```console runnable
$ sudo update-rc.d tickd defaults

$ ls /etc/rc?.d/*tickd
/etc/rc0.d/K01tickd  /etc/rc1.d/K01tickd  /etc/rc2.d/S01tickd  /etc/rc3.d/S01tickd  /etc/rc4.d/S01tickd  /etc/rc5.d/S01tickd  /etc/rc6.d/K01tickd

$ sudo update-rc.d tickd disable

$ ls /etc/rc2.d/*tickd /etc/rc3.d/*tickd
/etc/rc2.d/K01tickd  /etc/rc3.d/K01tickd

$ sudo update-rc.d tickd enable
Failed to enable unit: Unit /run/systemd/generator.late/tickd.service is transient or generated

$ ls /etc/rc2.d/*tickd /etc/rc3.d/*tickd
/etc/rc2.d/S01tickd  /etc/rc3.d/S01tickd
```

`defaults` follows the header: `S` links in 2, 3, 4 and 5, and `K` links in 0, 1 and 6. `disable` turns the `S` links to `K`, and `enable` turns them back. A link stays in place either way, so that a package's upgrade will not re-enable a service you turned off, and that is why there are two states and not only "present". The `Failed to enable unit` on `enable` is `update-rc.d` passing the request on to `systemd`, which has nothing to enable in a generated unit. The links change all the same. To remove them, it takes `-f` if the script still exists:

```console
$ sudo update-rc.d -f tickd remove
```

On the Red Hat family, the links were managed by **`chkconfig`**, with a different header and the same idea, and the scripts were in **`/etc/rc.d/init.d/`**, with the levels in `/etc/rc.d/rc3.d/` and so on. `/etc/init.d` was a link to the first:

```console
# On a Red Hat system with SysV init
$ chkconfig --list crond
crond           0:off   1:off   2:on    3:on    4:on    5:on    6:off
$ sudo chkconfig --add tickd        # makes the links from the header
$ sudo chkconfig --level 35 tickd on
$ sudo chkconfig tickd off
```

`chkconfig` is the Red Hat version of `update-rc.d`, and its script header has one line of its own, `# chkconfig: 2345 20 80`: the levels, the start number and the stop number. Slackware's `/etc/rc.d/` is different again, with one script per level and no links.

## Running one the right way

Calling `/etc/init.d/tickd start` from your shell runs the script with your shell's environment and your working directory, which is not what it gets at boot. **`service`** cleans that up first, and it works whether the machine runs SysV init or systemd:

```console runnable
$ sudo service tickd start; echo "service says $?"
service says 0

$ service --status-all | sed -n 1,5p
 [ - ]  anacron
 [ - ]  atd
 [ - ]  chrony
 [ - ]  cron
 [ - ]  cups

$ sudo invoke-rc.d tickd restart; echo "invoke-rc.d says $?"
invoke-rc.d says 0
```

| Command | What it does |
| --- | --- |
| `service NAME VERB` | Runs a service's script or unit in a clean environment |
| `service --status-all` | Shows `+` running, `-` stopped, `?` unknown for each script |
| `invoke-rc.d NAME VERB` | The same, for a package's install script: it respects the links and policy |

`invoke-rc.d` is what a package's install script calls, so that installing a package on a machine in the wrong runlevel or inside a chroot does not start a service. As an administrator, you use `service`.

## What systemd does with them

It is no accident that all of that worked with PID 1 being `systemd`. When it reloads, it runs generators, and one of those, `systemd-sysv-generator`, turns each script with no unit of its own into a unit:

```console runnable
$ sed -n '1,12p;/^ExecSt/p' /run/systemd/generator.late/tickd.service
# Automatically generated by systemd-sysv-generator

[Unit]
Documentation=man:systemd-sysv-generator(8)
SourcePath=/etc/init.d/tickd
Description=LSB: Writes a tick every second
Before=multi-user.target
Before=multi-user.target
Before=multi-user.target
Before=graphical.target

[Service]
ExecStart=/etc/init.d/tickd start
ExecStop=/etc/init.d/tickd stop

$ systemctl status tickd --no-pager | sed -n 1,2p
● tickd.service - LSB: Writes a tick every second
     Loaded: loaded (/etc/init.d/tickd; generated)

$ systemctl show -p FragmentPath -p SourcePath -p ControlGroup tickd
FragmentPath=/run/systemd/generator.late/tickd.service
SourcePath=/etc/init.d/tickd
ControlGroup=/system.slice/tickd.service
```

- `Loaded: … generated` says it came from the script, and `SourcePath` names it. The unit file itself is in `/run`, and is rebuilt on every reload.
- The `Before=` lines came from which levels had `S` links: 2, 3 and 4 give `multi-user.target`, and 5 gives `graphical.target`.
- `ExecStart` is the script with `start`, and that is all that "supporting SysV" comes to.

It is a real unit, with a cgroup, and `service` and `systemctl` both see it. Since this conversion needs nothing more than that header, old packages keep working. systemd's own documentation calls this support deprecated, so a new service should be a unit, as in the systemd module. The scripts you find in `/etc/init.d` on this machine with a unit of their own, such as `cron`, are ignored by the generator. They are there for machines not running systemd.

Tidy up before the next parts:

```console runnable
$ sudo service tickd stop; sudo update-rc.d -f tickd remove; sudo rm /etc/init.d/tickd /usr/local/bin/tickd /var/log/tickd.log; sudo systemctl daemon-reload
```

## killall5 and pidof

One more SysV tool is on this machine, and the name explains it. **`killall5`** is System V's `killall`, which sends a signal to *every* process except those in its own session and the kernel's threads. That is the last step of a SysV shutdown, the moment `rc 0` calls it with `-15` and then `-9`, to deal with whatever is left. Do not try it, as it does just what it says.

It has a friendlier side. When called by the name `pidof`, the same program prints the PIDs of a named program:

```console runnable
$ readlink /usr/bin/pidof
../sbin/killall5

$ pidof systemd
68 1

$ exit
logout
```

## Upstart

Between the two, there was **Upstart**, written for Ubuntu, and used by it from 2006 until 2015, and by Red Hat 6 too. It reacted to events ("the filesystem is mounted, so start this") with job files in `/etc/init/*.conf`, and kept the `service` command and an `initctl`. You might find its files on a machine that has been upgraded for a long time, but not one that is in use. It is the reason `/etc/init` and `/etc/init.d` both exist.

```quiz
id: si-inittab
question: "What does `2:23:respawn:/sbin/getty 38400 tty2` in `/etc/inittab` do?"
options:
  - "Runs getty on tty2 twice in runlevel 23"
  - text: "In runlevels 2 and 3, runs a getty on tty2, and starts it again each time it exits"
    correct: true
  - "Runs getty once, then waits for level 2 to finish"
  - "Sets the default runlevel to 2"
explain: "The fields are id:runlevels:action:process. id is 2, the levels are 2 and 3, and respawn restarts it. That is why the login prompt returns after a logout."
```

```quiz
id: si-links
question: "`/etc/rc3.d` holds `S10net`, `S20db`, `K05web`. What happens entering runlevel 3?"
options:
  - "S10net, S20db, then K05web"
  - text: "`K05web stop`, then `S10net start`, then `S20db start`"
    correct: true
  - "All three together"
  - "K05web is removed"
explain: "rc runs the K links with stop first, then the S links with start, each group in name order, one at a time."
```

```quiz
id: si-disable
question: "Why does `update-rc.d NAME disable` leave a `K` link in place, and not remove the links?"
options:
  - "So the script can still be run by hand"
  - text: "A link's presence records your choice, so a package upgrade running `defaults` will not re-enable the service"
    correct: true
  - "K links are faster"
  - "It cannot remove them without -f"
explain: "defaults does nothing when links already exist. Removing them would make it look as though nothing had been decided."
```

```quiz
id: si-telinit
question: "On a machine with SysV init, what is the difference between `telinit 3` and `init 3`?"
options:
  - "telinit is for going down, and init for going up"
  - text: "None: they are one program, and when not PID 1 it tells the running init to switch"
    correct: true
  - "init 3 starts a second init"
  - "telinit also re-reads inittab"
explain: "telinit is a link to init. telinit q is the form that re-reads inittab. On this machine's systemd, neither works, since the compatibility is gone."
```

## The commands

| Command | What it does |
| --- | --- |
| `init N`, `telinit N` | Switch runlevel on a SysV machine, or under an older systemd |
| `telinit q` | Re-reads `/etc/inittab` |
| `runlevel`, `who -r` | Show the current runlevel where it is recorded |
| `/etc/init.d/NAME VERB` | Runs a service's script directly |
| `service NAME VERB` | Runs it in a clean environment |
| `service --status-all` | Lists every script's state |
| `invoke-rc.d NAME VERB` | Runs it as a package install script should |
| `update-rc.d NAME defaults`, `disable`, `enable` | Manage its links on Debian and Ubuntu |
| `update-rc.d -f NAME remove` | Removes its links |
| `chkconfig` | Manages its links on the Red Hat family |
| `start-stop-daemon --start`, `--stop`, `--status` | Runs and finds a daemon by a PID file |
| `killall5 -SIGNAL` | Signals every process outside its session, as a shutdown does |
| `pidof NAME` | Prints a program's PIDs |

```mistakes
- **Trusting `init 3` to have worked.** On this systemd it fails silently. Check `$?`, or use `systemctl isolate`.
- **Editing `Default-Start` and expecting a change.** The links settle it. Run `update-rc.d NAME defaults` to rebuild them, after removing the old ones.
- **Leaving out a verb.** `start`, `stop`, `restart` and `status` are expected by everything that runs a script. `status` is the one most often forgotten, and `service --status-all` then shows it as `?`.
- **Backgrounding a daemon with `&` in a script.** There is then no PID to find later. `start-stop-daemon --background --make-pidfile` keeps one.
- **Running `killall5` to see what it does.** It takes your whole system with it.
- **Writing a new init script today.** Write a unit. Scripts run through a generator that its own project has deprecated.
```

## Practice

Two tasks use the lab machine. Your home folder is shared with it, so you can write a file on either side. The third needs only a text file.

```task
id: si-install
title: Install an old-style service
goal: |
  Your lab folder `~/lab/sysv/` holds a daemon, `beatd`, and its init script, `beatd.init`.

  On the lab machine:

  1. Install them as `/usr/local/bin/beatd` and `/etc/init.d/beatd`, both executable.
  2. Register the service so that it starts in its default runlevels.
  3. Start it with `service`.
setup: |
  lab stop
  mkdir -p /home/learner/lab/sysv
  printf '%s\n' '#!/bin/sh' 'while :; do date +%s >> /var/log/beatd.log; sleep 1; done' > /home/learner/lab/sysv/beatd
  printf '%s\n' '#!/bin/sh' '### BEGIN INIT INFO' '# Provides:          beatd' '# Required-Start:    $local_fs' '# Required-Stop:     $local_fs' '# Default-Start:     2 3 4 5' '# Default-Stop:      0 1 6' '# Short-Description: Writes a beat every second' '### END INIT INFO' 'case "$1" in' '  start) start-stop-daemon --start --background --make-pidfile --pidfile /run/beatd.pid --startas /usr/local/bin/beatd ;;' '  stop) start-stop-daemon --stop --pidfile /run/beatd.pid --remove-pidfile ;;' '  status) start-stop-daemon --status --pidfile /run/beatd.pid ;;' '  *) exit 3 ;;' 'esac' > /home/learner/lab/sysv/beatd.init
hints:
  - 'Your home is the same folder in the lab machine. `sudo install -m 755 FILE TARGET` copies a file and sets its mode.'
  - '`sudo update-rc.d beatd defaults`, then `sudo service beatd start`.'
checks:
  - name: the script and the daemon are installed and executable
    run: |
      lab run 'test -x /etc/init.d/beatd && test -x /usr/local/bin/beatd && echo yes'
    expect: "yes"
    timeout: 120
  - name: the links follow the header
    run: |
      lab run 'cd /etc; ls rc0.d rc1.d rc2.d rc3.d rc4.d rc5.d rc6.d | grep -c beatd; ls rc3.d/S*beatd rc6.d/K*beatd'
    expect: |
      7
      rc3.d/S01beatd
      rc6.d/K01beatd
  - name: it is running under a unit made from the script
    run: |
      lab run 'systemctl is-active beatd; systemctl show -p FragmentPath --value beatd; /etc/init.d/beatd status; echo status $?'
    expect: |
      active
      /run/systemd/generator.late/beatd.service
      status 0
solution: |
  lab run 'install -m 755 /home/learner/lab/sysv/beatd /usr/local/bin/beatd; install -m 755 /home/learner/lab/sysv/beatd.init /etc/init.d/beatd'
  lab run 'update-rc.d beatd defaults'
  lab run 'service beatd start'
```

```task
id: si-levels
title: Off in most runlevels
goal: |
  The lab machine has an init script, `/etc/init.d/logrelay`, with no links yet.

  Change its header so that it starts only in runlevels 3 and 5, and stops in all the others (0, 1, 2, 4 and 6). Then make the links from the header, without running the service. Do not make the links by hand.
setup: |
  lab stop
  lab run "printf '%s\n' '#!/bin/sh' '### BEGIN INIT INFO' '# Provides:          logrelay' '# Required-Start:    \$local_fs' '# Required-Stop:     \$local_fs' '# Default-Start:     2 3 4 5' '# Default-Stop:      0 1 6' '# Short-Description: Relays logs' '### END INIT INFO' 'exit 0' > /etc/init.d/logrelay; chmod 755 /etc/init.d/logrelay; update-rc.d -f logrelay remove"
hints:
  - 'Two lines in the header say this: `# Default-Start:` and `# Default-Stop:`.'
  - '`sudo sed -i "s/^# Default-Start:.*/# Default-Start:     3 5/" /etc/init.d/logrelay`, and likewise for the other.'
  - '`update-rc.d` gives a warning when the header disagrees with its idea of the defaults. That is all right.'
checks:
  - name: the header says 3 and 5, and 0 1 2 4 6
    run: |
      lab run 'grep -E "^# Default-(Start|Stop):" /etc/init.d/logrelay | tr -s " "'
    expect: |
      # Default-Start: 3 5
      # Default-Stop: 0 1 2 4 6
    timeout: 120
  - name: start links are only in 3 and 5
    run: |
      lab run 'cd /etc; ls -d rc?.d/S*logrelay'
    expect: |
      rc3.d/S01logrelay
      rc5.d/S01logrelay
  - name: kill links are in the other five
    run: |
      lab run 'cd /etc; ls -d rc?.d/K*logrelay'
    expect: |
      rc0.d/K01logrelay
      rc1.d/K01logrelay
      rc2.d/K01logrelay
      rc4.d/K01logrelay
      rc6.d/K01logrelay
solution: |
  lab run 'sed -i -e "s/^# Default-Start:.*/# Default-Start:     3 5/" -e "s/^# Default-Stop:.*/# Default-Stop:      0 1 2 4 6/" /etc/init.d/logrelay'
  lab run 'update-rc.d logrelay defaults'
```

```task
id: si-tab
title: Write an inittab
goal: |
  Write `~/lab/sysv/inittab` for a SysV machine. It does not go on any machine here, so that only its contents count. It must:

  - Boot to runlevel 3.
  - Run `/etc/init.d/rcS` once at boot, and wait for it.
  - Run `/etc/init.d/rc 3` on entering runlevel 3, and wait for it.
  - Keep a `/sbin/getty 38400 tty1` running in runlevels 2, 3, 4 and 5, starting it again whenever it exits.
  - Reboot with `/sbin/shutdown -t3 -r now` on Ctrl-Alt-Delete.

  Pick your own short id for each line.
setup: |
  mkdir -p /home/learner/lab/sysv
  rm -f /home/learner/lab/sysv/inittab
hints:
  - 'Every line is `id:runlevels:action:process`, and a field can be empty, but its colons stay.'
  - 'The actions you need are `initdefault`, `sysinit`, `wait`, `respawn` and `ctrlaltdel`.'
checks:
  - name: the default runlevel is 3
    run: |
      cut -d: -f2,3 /home/learner/lab/sysv/inittab | grep ':initdefault$'
    expect: "3:initdefault"
  - name: rcS runs once at boot
    run: |
      cut -d: -f3,4 /home/learner/lab/sysv/inittab | grep '/etc/init.d/rcS'
    expect: "sysinit:/etc/init.d/rcS"
  - name: rc 3 runs on entering 3
    run: |
      cut -d: -f2- /home/learner/lab/sysv/inittab | grep '/etc/init.d/rc 3'
    expect: "3:wait:/etc/init.d/rc 3"
  - name: the getty is respawned in 2 3 4 5
    run: |
      cut -d: -f2- /home/learner/lab/sysv/inittab | grep getty
    expect: "2345:respawn:/sbin/getty 38400 tty1"
  - name: Ctrl-Alt-Delete reboots
    run: |
      cut -d: -f3- /home/learner/lab/sysv/inittab | grep ctrlaltdel
    expect: "ctrlaltdel:/sbin/shutdown -t3 -r now"
solution: |
  cd ~/lab/sysv
  echo "id:3:initdefault:" > inittab
  echo "si::sysinit:/etc/init.d/rcS" >> inittab
  echo "l3:3:wait:/etc/init.d/rc 3" >> inittab
  echo "1:2345:respawn:/sbin/getty 38400 tty1" >> inittab
  echo "ca::ctrlaltdel:/sbin/shutdown -t3 -r now" >> inittab
```
