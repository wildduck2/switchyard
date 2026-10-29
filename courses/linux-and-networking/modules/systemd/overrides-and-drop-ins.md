---
id: overrides-and-drop-ins
title: Overrides and drop-ins
summary: "Change a packaged unit and leave the package's file alone: a drop-in from systemctl edit, the empty line that resets a list, the order in which drop-ins win, set-property for the resources of a unit that runs, and a full copy for what a drop-in cannot do. Then find the local changes with systemd-delta, see the ones it does not show, put the package's unit back with systemctl revert, and write drop-ins that reach many units at once."
minutes: 50
objectives:
  - Say why a packaged unit is changed from `/etc` and not in `/usr/lib`, and what a full copy costs against a drop-in
  - Add a drop-in with `systemctl edit`, `--stdin`, `--drop-in=` and `--runtime`, and say when a change reaches the running service
  - Reset a list such as `ExecStart=` with an empty assignment, and say why `After=` and the other dependencies cannot be reset
  - Say which drop-in wins, by the order of the file names across the folders and, for two files of the same name, by the folder
  - Change the resources of a running unit with `systemctl set-property`, with and without `--runtime`, and find its files in `system.control`
  - Find local changes with `systemd-delta`, say which ones it does not show, and undo them with `systemctl revert`
  - Write drop-ins for every instance of a template, every unit whose name starts with a prefix, and every service
sources:
  - title: "systemd.unit(5)"
    url: https://man7.org/linux/man-pages/man5/systemd.unit.5.html
  - title: "systemctl(1)"
    url: https://man7.org/linux/man-pages/man1/systemctl.1.html
  - title: "systemd-delta(1)"
    url: https://man7.org/linux/man-pages/man1/systemd-delta.1.html
  - title: "systemd.service(5)"
    url: https://man7.org/linux/man-pages/man5/systemd.service.5.html
  - title: "systemd.resource-control(5)"
    url: https://man7.org/linux/man-pages/man5/systemd.resource-control.5.html
  - title: "LPIC-2 objective 202.1: Customizing system startup"
    url: https://www.lpi.org/our-certifications/exam-201-202-objectives/
resources:
  - title: "Arch Linux wiki: systemd drop-in files"
    url: https://wiki.archlinux.org/title/Systemd#Drop-in_files
    kind: guide
    note: "Drop-ins, `systemctl edit`, the empty `ExecStart=` and the full copy, in a page of examples."
  - title: "Red Hat Enterprise Linux 9: Working with systemd unit files"
    url: https://docs.redhat.com/en/documentation/red_hat_enterprise_linux/9/html/using_systemd_unit_files_to_customize_and_optimize_your_system/assembly_working-with-systemd-unit-files_working-with-systemd
    kind: guide
    note: "Its sections on extending and overriding the default unit configuration, with the folders and the precedence between them."
  - title: "systemd for Administrators, Part IX: On /etc/sysconfig and /etc/default"
    url: https://0pointer.de/blog/projects/on-etc-sysinit.html
    kind: article
    note: "systemd's author on why the options an init script read from `/etc/default` belong in the unit, changed from `/etc`."
---

## The package's file, and yours

cron's unit came with the cron package:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ mkdir -p ~/lab/systemd/overrides-and-drop-ins; cd ~/lab/systemd/overrides-and-drop-ins

$ dpkg -S /usr/lib/systemd/system/cron.service
cron: /usr/lib/systemd/system/cron.service
```

`dpkg -S` names the package a file belongs to. dpkg asks before it replaces a configuration file you changed in `/etc`, but a unit file in `/usr/lib` is not one of those: the next upgrade of cron writes its own over yours, and says nothing. So a packaged unit is changed from `/etc/systemd/system`, where no package writes, in one of two ways:

- **A drop-in**: a file whose name ends in `.conf`, in a folder named after the unit with `.d` added, here `/etc/systemd/system/cron.service.d/`. It holds only the lines you change. systemd reads the package's file first and the drop-ins on top, so every line you did not change still comes from the package, upgrades included.
- **A full copy**: a whole unit file of the same name in `/etc/systemd/system`, which wins over `/usr/lib`, as *Unit files* showed. systemd no longer reads the package's file at all, so whatever a later version of the package changes in it never reaches you.

Packages use drop-ins too. Ubuntu changes one line of the journal's unit that it gets from systemd's own sources:

```console runnable
$ systemctl show -p DropInPaths systemd-journald
DropInPaths=/usr/lib/systemd/system/systemd-journald.service.d/nice.conf

$ cat /usr/lib/systemd/system/systemd-journald.service.d/nice.conf
# Set Nice=-1 to dodge watchdog on soft lockups (LP: #1696970).

[Service]
Nice=-1
```

**`DropInPaths`** lists the drop-ins systemd read for a unit, in the order it applied them. The comment gives the reason and the bug, `LP` being Launchpad, Ubuntu's bug tracker. A drop-in is a piece of a unit file: the line goes under the section it belongs to, `[Service]` here, as in the unit itself.

cron's package sends you to a drop-in too:

```console runnable
$ cat /etc/default/cron
# This file has been deprecated. Please add custom options for cron using
# $ systemctl edit cron.service
# or
# $ systemctl edit --full cron.service
```

cron's unit reads that file with `EnvironmentFile=-/etc/default/cron`, so a line `EXTRA_OPTS=...` there would reach `$EXTRA_OPTS` in its `ExecStart=`. Files in `/etc/default`, and in `/etc/sysconfig` on Red Hat's family, are where init scripts read their options; with systemd the options go in the unit, and from `/etc` that means a drop-in or a full copy.

## systemctl edit

**`sudo systemctl edit cron`** makes the drop-in for you. It opens an editor on a temporary file: the first of `$SYSTEMD_EDITOR`, `$EDITOR` and `$VISUAL` that is set, and failing those the first of `editor`, `nano`, `vim` and `vi` that is installed. The lab machine has nano. This is the file it opens:

```text
### Editing /etc/systemd/system/cron.service.d/override.conf
### Anything between here and the comment below will become the contents of the drop-in file



### Edits below this comment will be discarded


### /usr/lib/systemd/system/cron.service
# [Unit]
# Description=Regular background program processing daemon
# Documentation=man:cron(8)
# After=remote-fs.target nss-user-lookup.target
# 
# [Service]
# EnvironmentFile=-/etc/default/cron
# ExecStart=/usr/sbin/cron -f -P $EXTRA_OPTS
# IgnoreSIGPIPE=false
# KillMode=process
# Restart=on-failure
# SyslogFacility=cron
# 
# [Install]
# WantedBy=multi-user.target
```

- The first line names the drop-in it will write, **`override.conf`** in `cron.service.d`.
- What you type between the first two comments becomes that file. systemctl starts the editor at line 4, the first empty line, so nano opens with the cursor there.
- Below, the unit as it stands, every line commented out, to copy from. Nothing down there is kept.

When the editor exits, systemctl writes the drop-in and runs `daemon-reload` itself. Leave the space between the comments empty and it writes nothing. `true` is a command that does nothing and exits, so as the editor it shows that case:

```console runnable
$ sudo SYSTEMD_EDITOR=true systemctl edit cron
/etc/systemd/system/cron.service.d/override.conf: after editing, new contents are empty, not writing file.
```

`sudo NAME=value command` sets a variable for the command; sudo allows it to a user who may run any command, as the lab's learner may.

In scripts, and in this lesson, **`--stdin`** takes the drop-in from standard input and opens no editor. First cron, running, and the nice value it runs at, the priority from -20 to 19 of *Priorities*:

```console runnable
$ sudo systemctl start cron

$ ps -o ni,comm -C cron
 NI COMMAND
  0 cron
```

`ps -o` picks the columns, `ni` the nice value and `comm` the name, and `-C` the processes by name. Now a drop-in that sets **`Nice=10`**:

```console runnable
$ printf '[Service]\nNice=10\n' | sudo systemctl edit --stdin cron
Successfully installed edited file '/etc/systemd/system/cron.service.d/override.conf'.

$ cat /etc/systemd/system/cron.service.d/override.conf
[Service]
Nice=10

$ systemctl show -p Nice,DropInPaths,NeedDaemonReload cron
DropInPaths=/etc/systemd/system/cron.service.d/override.conf
NeedDaemonReload=no
Nice=10
```

systemd has the new setting already, since edit reloaded, and `NeedDaemonReload=no` says nothing is waiting. The process that runs is another matter:

```console runnable
$ ps -o ni,comm -C cron
 NI COMMAND
  0 cron

$ sudo systemctl restart cron

$ ps -o ni,comm -C cron
 NI COMMAND
 10 cron
```

A setting that acts when the process starts, such as `Nice=`, `ExecStart=`, `Environment=` or `User=`, reaches a running service at its next restart. Resource settings are different, and *set-property* below shows them reaching a unit while it runs.

`systemctl status` shows the drop-in under the unit's file, and `systemctl cat` prints both, each under a comment that names it:

```console runnable
$ systemctl status cron | head -n 5
● cron.service - Regular background program processing daemon
     Loaded: loaded (/usr/lib/systemd/system/cron.service; disabled; preset: enabled)
    Drop-In: /etc/systemd/system/cron.service.d
             └─override.conf
     Active: active (running) since Thu 2026-10-29 15:12:13 UTC; 293ms ago

$ systemctl cat cron
# /usr/lib/systemd/system/cron.service
[Unit]
Description=Regular background program processing daemon
Documentation=man:cron(8)
After=remote-fs.target nss-user-lookup.target

[Service]
EnvironmentFile=-/etc/default/cron
ExecStart=/usr/sbin/cron -f -P $EXTRA_OPTS
IgnoreSIGPIPE=false
KillMode=process
Restart=on-failure
SyslogFacility=cron

[Install]
WantedBy=multi-user.target

# /etc/systemd/system/cron.service.d/override.conf
[Service]
Nice=10
```

A drop-in that leaves out `[Service]` does nothing: systemd logs `Assignment outside of section. Ignoring.` for each line, and the unit runs as before. So does a file whose name does not end in `.conf`, which systemd does not read.

## Lists, and the empty line

Most settings hold one value, and when the unit and a drop-in both set it, the one read last wins: `Nice=10` above replaced the unit's default of 0. Some settings hold a list, and every line adds to it: `ExecStart=`, `ExecStartPre=`, `Environment=`, `EnvironmentFile=` and others. cron's `-L 15` logs the start and end of every job, the failed ones and their process numbers; a drop-in that gives cron a new `ExecStart=` adds a second one:

```console runnable
$ printf '[Service]\nExecStart=/usr/sbin/cron -f -P -L 15\n' | sudo systemctl edit --stdin --drop-in=loglevel cron
Successfully installed edited file '/etc/systemd/system/cron.service.d/loglevel.conf'.

$ sudo systemctl restart cron
Failed to restart cron.service: Unit cron.service has a bad unit file setting.
See system logs and 'systemctl status cron.service' for details.
```

**`--drop-in=loglevel`** names the file `loglevel.conf`, so it sits next to `override.conf` and does not replace it. edit took the file, and the restart refused:

```console runnable
$ systemctl status cron | head -n 5
● cron.service - Regular background program processing daemon
     Loaded: bad-setting (Reason: Unit cron.service has a bad unit file setting.)
    Drop-In: /etc/systemd/system/cron.service.d
             └─loglevel.conf, override.conf
     Active: active (running) since Thu 2026-10-29 15:12:13 UTC; 938ms ago

$ sudo journalctl -u cron -n 1 -o cat
cron.service: Service has more than one ExecStart= setting, which is only allowed for Type=oneshot services. Refusing.
```

- **`Loaded: bad-setting`**: the unit no longer loads, with the reason in brackets.
- **`Active: active (running)`**: the cron that ran before still runs. A unit that fails to load stops nothing, and it cannot be restarted until it loads again.
- The journal gives the setting. A service runs one main process, so it may have one `ExecStart=`; only `Type=oneshot`, which runs its commands to the end one after another, may have more.

**An empty assignment** clears a list. `ExecStart=` with nothing after it drops the unit's command, and the next line starts the list again:

```console runnable
$ printf '[Service]\nExecStart=\nExecStart=/usr/sbin/cron -f -P -L 15\n' | sudo systemctl edit --stdin --drop-in=loglevel cron
Successfully installed edited file '/etc/systemd/system/cron.service.d/loglevel.conf'.

$ sudo systemctl restart cron

$ ps -o ni,args -C cron
 NI COMMAND
 10 /usr/sbin/cron -f -P -L 15
```

`args` is the whole command line. A `Type=oneshot` unit needs the empty line as much: with no error to say so, its old command would run first and the new one after it.

**Dependencies cannot be reset.** `After=`, `Wants=`, `Requires=` and the rest are lists too, but systemd.unit(5) says a drop-in can only add to them:

```console runnable
$ printf '[Unit]\nAfter=\n' | sudo systemctl edit --stdin --drop-in=noafter cron
Successfully installed edited file '/etc/systemd/system/cron.service.d/noafter.conf'.

$ systemctl show -p After cron
After=remote-fs.target basic.target systemd-journald.socket system.slice nss-user-lookup.target sysinit.target

$ sudo rm /etc/systemd/system/cron.service.d/noafter.conf; sudo systemctl daemon-reload
```

`remote-fs.target` and `nss-user-lookup.target`, from cron's own `After=`, are still there. To take a dependency away, the unit needs a full copy, further down.

## Which drop-in wins

A unit's drop-ins can sit in more than one folder: `/etc/systemd/system`, `/run/systemd/system`, `/usr/local/lib/systemd/system` and `/usr/lib/systemd/system`, among others. systemd.unit(5) gives two rules:

- **The file names set the order.** systemd reads the drop-ins from all the folders together, sorted by file name, whatever folder each is in. For a setting with one value, the file read last wins. That is why drop-ins are often numbered, `10-hardening.conf` and `50-limits.conf`.
- **Of two files of the same name, the folder decides.** Only the one in the folder that comes first counts: `/etc` before `/run` before `/usr/lib`. A file in `/etc` with the name of a package's drop-in replaces it, and an empty one cancels it.

**`--runtime`** puts a drop-in in `/run/systemd/system`, which lives in memory and is empty again at the next boot: a change to try out. With the default name it is refused:

```console runnable
$ printf '[Service]\nNice=5\n' | sudo systemctl edit --stdin --runtime cron
Refusing to create "/run/systemd/system/cron.service.d/override.conf" because it would be overridden by "/etc/systemd/system/cron.service.d/override.conf" anyway.
```

Same name, and `/etc` comes first, so the file would never count. With a name of its own:

```console runnable
$ printf '[Service]\nNice=5\n' | sudo systemctl edit --stdin --runtime --drop-in=zz-try cron
Successfully installed edited file '/run/systemd/system/cron.service.d/zz-try.conf'.

$ systemctl show -p DropInPaths --value cron | tr ' ' '\n'
/etc/systemd/system/cron.service.d/loglevel.conf
/etc/systemd/system/cron.service.d/override.conf
/run/systemd/system/cron.service.d/zz-try.conf

$ systemctl show -p Nice cron
Nice=5
```

`--value` prints the value alone, and `tr` puts each path on a line of its own. `zz-try.conf` sorts after `override.conf`, so its `Nice=5` wins over `Nice=10`, though `/etc` comes before `/run`. The folder only matters between two files of the same name.

## A running unit's resources: set-property

systemd keeps each unit's processes in a cgroup, a folder under `/sys/fs/cgroup` whose files hold the limits the kernel applies; *Transient units and resources* goes through them. cron's is `/sys/fs/cgroup/system.slice/cron.service`, and it has no file for CPU yet:

```console runnable
$ cat /sys/fs/cgroup/system.slice/cron.service/cpu.weight
cat: /sys/fs/cgroup/system.slice/cron.service/cpu.weight: No such file or directory

$ sudo systemctl set-property cron CPUWeight=50

$ cat /sys/fs/cgroup/system.slice/cron.service/cpu.weight
50
```

**`systemctl set-property UNIT SETTING=VALUE`** changes the running unit at once and keeps the change. **`CPUWeight=`** is a unit's share of the CPU against the others when there is not enough for all, 100 by default; asked for one, systemd turned on the CPU controller for cron's cgroup, and the file appeared with no restart. The change is kept in a drop-in of its own:

```console runnable
$ cat /etc/systemd/system.control/cron.service.d/50-CPUWeight.conf
# This is a drop-in unit file extension, created via "systemctl set-property"
# or an equivalent operation. Do not edit.
[Service]
CPUWeight=50

$ sudo systemctl set-property --runtime cron MemoryMax=100M

$ cat /sys/fs/cgroup/system.slice/cron.service/memory.max
104857600

$ ls /run/systemd/system.control/cron.service.d/
50-MemoryMax.conf
```

- **`/etc/systemd/system.control`** holds set-property's files, and comes before `/etc/systemd/system` among the folders: what set-property set wins over your own drop-ins.
- **`--runtime`** writes to `/run/systemd/system.control` instead, gone at the next boot.
- **`MemoryMax=100M`** is a hard limit on the cgroup's memory, and `memory.max` holds it in bytes, 100 × 1024 × 1024.

set-property takes the settings of systemd.resource-control(5), and not the rest:

```console runnable
$ sudo systemctl set-property cron Nice=5
Failed to set unit properties on cron.service: Cannot set property Nice, or unknown property.
```

A resource setting in a drop-in or a unit file also reaches the running unit, at the next `daemon-reload`, with no restart; set-property is the same in one step, with no file to write.

## Every change in one list: systemd-delta

**`systemd-delta`** lists the files in `/etc` and `/run` that change what `/usr` ships, units and their drop-ins first among them:

```console runnable
$ systemd-delta
[OVERRIDDEN] /etc/tmpfiles.d/screen-cleanup.conf → /usr/lib/tmpfiles.d/screen-cleanup.conf

--- /usr/lib/tmpfiles.d/screen-cleanup.conf     2025-09-19 12:15:54.000000000 +0000
+++ /etc/tmpfiles.d/screen-cleanup.conf 2026-10-29 12:14:21.227241002 +0000
@@ -1 +1,2 @@
-d /run/screen 0777 root utmp
+# This file is generated by /var/lib/dpkg/info/screen.postinst upon package configuration
+d /run/screen 1777 root utmp

[OVERRIDDEN] /usr/lib/systemd/system/user@.service.d/10-login-barrier.conf → /usr/lib/systemd/system/user@0.service.d/10-login-barrier.conf

--- /usr/lib/systemd/system/user@0.service.d/10-login-barrier.conf      2026-03-13 15:35:08.000000000 +0000
+++ /usr/lib/systemd/system/user@.service.d/10-login-barrier.conf       2026-03-13 15:35:08.000000000 +0000
@@ -7,6 +7,8 @@
 #  the Free Software Foundation; either version 2.1 of the License, or
 #  (at your option) any later version.

-# Empty file to mask its counterpart for unprivileged users and thus cancels
-# "After=systemd-user-session.service" ordering constraint so that root can log
-# in even if the boot process is not yet finished.
+[Unit]
+# Make sure user instances are started after logins are allowed. However this
+# is not desirable for user@0.service since root should be able to log in
+# earlier during the boot process especially if something goes wrong.
+After=systemd-user-sessions.service

[EXTENDED]   /usr/lib/systemd/system/cron.service → /etc/systemd/system/cron.service.d/loglevel.conf
[EXTENDED]   /usr/lib/systemd/system/cron.service → /etc/systemd/system/cron.service.d/override.conf
[EXTENDED]   /usr/lib/systemd/system/cron.service → /run/systemd/system/cron.service.d/zz-try.conf
[EXTENDED]   /usr/lib/systemd/system/rc-local.service → /usr/lib/systemd/system/rc-local.service.d/debian.conf
[EXTENDED]   /usr/lib/systemd/system/systemd-fsck-root.service → /usr/lib/systemd/system/systemd-fsck-root.service.d/10-skip-fsck-initramfs.conf
[EXTENDED]   /usr/lib/systemd/system/systemd-journald.service → /usr/lib/systemd/system/systemd-journald.service.d/nice.conf
[EXTENDED]   /usr/lib/systemd/system/systemd-localed.service → /usr/lib/systemd/system/systemd-localed.service.d/x11-keyboard.conf
[EXTENDED]   /usr/lib/systemd/system/systemd-logind.service → /usr/lib/systemd/system/systemd-logind.service.d/dbus.conf
[EXTENDED]   /usr/lib/systemd/system/user@.service → /usr/lib/systemd/system/user@.service.d/10-login-barrier.conf
[EXTENDED]   /usr/lib/systemd/system/user@.service → /usr/lib/systemd/system/user@.service.d/timeout.conf

12 overridden configuration files found.
```

Each line has a kind in brackets, then the file that is changed, an arrow, and the file that changes it:

- **`[EXTENDED]`**: a unit with a drop-in. cron's three are here, the two in `/etc` and the one in `/run`, after them the drop-ins Ubuntu's packages ship, journald's `nice.conf` among them.
- **`[OVERRIDDEN]`**: a file replaced by another of the same name, with a `diff` of the two under it. The first is not a unit: `systemd-delta` also covers `tmpfiles.d`, `sysctl.d` and the other folders where `/etc` overrides `/usr`, and the screen package's install script wrote this copy. The second is a drop-in Ubuntu cancels for one instance of a template, further down.
- **`[MASKED]`**, **`[EQUIVALENT]`** and **`[REDIRECTED]`** are the other kinds: a unit masked, an override that only differs in whitespace or comments, and a link to another file.

`--type=extended`, `overridden` or `masked` keeps one kind, and a path such as `systemd/system` keeps one folder.

**What it does not show:** set-property's two files for cron are not in the list. systemd-delta reads `/etc/systemd/system` and `/run/systemd/system`, not `system.control`, and it does not list drop-ins that reach many units, below either. The unit's own list has them all:

```console runnable
$ systemctl show -p DropInPaths --value cron | tr ' ' '\n'
/etc/systemd/system.control/cron.service.d/50-CPUWeight.conf
/run/systemd/system.control/cron.service.d/50-MemoryMax.conf
/etc/systemd/system/cron.service.d/loglevel.conf
/etc/systemd/system/cron.service.d/override.conf
/run/systemd/system/cron.service.d/zz-try.conf
```

So for one unit, `DropInPaths` or the `Drop-In:` lines of `systemctl status`; for the whole machine, `systemd-delta`, and a look in `system.control`.

## Putting it back: systemctl revert

**`systemctl revert`** removes every change to a unit from `/etc` and `/run`:

```console runnable
$ sudo systemctl revert cron
Removed '/etc/systemd/system.control/cron.service.d/50-CPUWeight.conf'.
Removed '/etc/systemd/system.control/cron.service.d'.
Removed '/run/systemd/system.control/cron.service.d/50-MemoryMax.conf'.
Removed '/run/systemd/system.control/cron.service.d'.
Removed '/etc/systemd/system/cron.service.d/loglevel.conf'.
Removed '/etc/systemd/system/cron.service.d/override.conf'.
Removed '/etc/systemd/system/cron.service.d'.
Removed '/run/systemd/system/cron.service.d/zz-try.conf'.
Removed '/run/systemd/system/cron.service.d'.

$ systemctl show -p DropInPaths,Nice cron
DropInPaths=
Nice=0

$ cat /sys/fs/cgroup/system.slice/cron.service/memory.max
max
```

systemctl(1) says what it removes: the unit's `.d` folders in `/etc/systemd/system` and `/run/systemd/system`, set-property's files, a full copy in either folder when `/usr` has the unit, and a mask. It leaves `/usr/lib` alone, and a unit that exists only in `/etc`, with no package's file to go back to. It reloads, and the resource settings went back at once: `max` is no limit. The process still runs with the rest:

```console runnable
$ ps -o ni,args -C cron
 NI COMMAND
 10 /usr/sbin/cron -f -P -L 15

$ sudo systemctl restart cron

$ ps -o ni,args -C cron
 NI COMMAND
  0 /usr/sbin/cron -f -P
```

## The whole file: edit --full

**`systemctl edit --full`** opens a copy of the whole unit, and saving it installs the copy in `/etc/systemd/system`. It does so even when nothing changed:

```console runnable
$ sudo SYSTEMD_EDITOR=true systemctl edit --full cron
Successfully installed edited file '/etc/systemd/system/cron.service'.

$ systemctl cat cron | head -n 1
# /etc/systemd/system/cron.service

$ systemd-delta --type=overridden systemd/system
[OVERRIDDEN] /etc/systemd/system/cron.service → /usr/lib/systemd/system/cron.service

Files /usr/lib/systemd/system/cron.service and /etc/systemd/system/cron.service are identical

[OVERRIDDEN] /usr/lib/systemd/system/user@.service.d/10-login-barrier.conf → /usr/lib/systemd/system/user@0.service.d/10-login-barrier.conf

--- /usr/lib/systemd/system/user@0.service.d/10-login-barrier.conf      2026-03-13 15:35:08.000000000 +0000
+++ /usr/lib/systemd/system/user@.service.d/10-login-barrier.conf       2026-03-13 15:35:08.000000000 +0000
@@ -7,6 +7,8 @@
 #  the Free Software Foundation; either version 2.1 of the License, or
 #  (at your option) any later version.

-# Empty file to mask its counterpart for unprivileged users and thus cancels
-# "After=systemd-user-session.service" ordering constraint so that root can log
-# in even if the boot process is not yet finished.
+[Unit]
+# Make sure user instances are started after logins are allowed. However this
+# is not desirable for user@0.service since root should be able to log in
+# earlier during the boot process especially if something goes wrong.
+After=systemd-user-sessions.service


2 overridden configuration files found.
```

The copy is identical today, and it is the file systemd reads from now on: when the next cron package changes its unit, the change stops at `/usr/lib`. A full copy is for what a drop-in cannot do, taking a dependency away, or a unit changed nearly everywhere. To look at a unit, `systemctl cat`.

A mask shows in the list as well, and revert takes both away:

```console runnable
$ sudo systemctl mask atd
Created symlink '/etc/systemd/system/atd.service' → '/dev/null'.

$ systemd-delta --type=masked
[MASKED]     /etc/systemd/system/atd.service → /usr/lib/systemd/system/atd.service

1 overridden configuration files found.

$ sudo systemctl revert cron atd
Removed '/etc/systemd/system/cron.service'.
Removed '/etc/systemd/system/atd.service'.
```

atd is the daemon behind `at`, from the at package. edit needs a unit that exists, and with **`--force --full`** it writes a new one:

```console runnable
$ printf '[Service]\nNice=1\n' | sudo systemctl edit --stdin nosuch
No files found for nosuch.service.
Run 'systemctl edit --force --full nosuch.service' to create a new unit.
```

## Drop-ins for many units

A drop-in folder can be named for more than one unit:

- **A template**: `user@.service.d/` reaches every instance of `user@.service`, the user managers of *Unit files*, and `user@0.service.d/` reaches root's alone.
- **A prefix**: for a unit whose name has dashes, systemd also reads the folders named after each part up to a dash. `t-.service.d/` reaches `t-a.service`, `t-b.service` and every service whose name starts with `t-`; `foo-bar-baz.service` reads `foo-.service.d/`, then `foo-bar-.service.d/`, then its own.
- **A type**: `service.d/` reaches every service, `socket.d/` every socket, and so on.

Ubuntu uses the first. systemd-delta showed root's `10-login-barrier.conf` overriding the template's, which orders every user manager after `systemd-user-sessions.service`:

```console runnable
$ cat /usr/lib/systemd/system/user@0.service.d/10-login-barrier.conf
#  SPDX-License-Identifier: LGPL-2.1-or-later
#
#  This file is part of systemd.
#
#  systemd is free software; you can redistribute it and/or modify it
#  under the terms of the GNU Lesser General Public License as published by
#  the Free Software Foundation; either version 2.1 of the License, or
#  (at your option) any later version.

# Empty file to mask its counterpart for unprivileged users and thus cancels
# "After=systemd-user-session.service" ordering constraint so that root can log
# in even if the boot process is not yet finished.
```

Comments and nothing else: a file of the same name in a folder read for one instance, which cancels the template's, so root can log in before the boot lets anyone else. A prefix, with two units of your own:

```sh runnable
sudo tee /etc/systemd/system/t-a.service /etc/systemd/system/t-b.service > /dev/null <<'EOF'
[Service]
Type=oneshot
ExecStart=/bin/sh -c "echo $GREETING from %n"
EOF
sudo mkdir -p /etc/systemd/system/t-.service.d
printf '[Service]\nEnvironment=GREETING=hello\n' | sudo tee /etc/systemd/system/t-.service.d/greet.conf > /dev/null
sudo systemctl daemon-reload
```

`tee` writes the same unit to both files, and `%n` is the unit's full name, a specifier from *Unit files*. Neither unit sets `GREETING`; the drop-in in `t-.service.d` does:

```console runnable
$ sudo systemctl start t-a t-b

$ sudo journalctl -u t-a -u t-b -o cat | grep from
hello from t-b.service
hello from t-a.service

$ systemctl cat t-b
# /etc/systemd/system/t-b.service
[Service]
Type=oneshot
ExecStart=/bin/sh -c "echo $GREETING from %n"

# /etc/systemd/system/t-.service.d/greet.conf
[Service]
Environment=GREETING=hello
```

And a drop-in for every service, a site-wide variable, which cron and t-a both get:

```console runnable
$ sudo mkdir -p /etc/systemd/system/service.d; printf '[Service]\nEnvironment=SITE=lab\n' | sudo tee /etc/systemd/system/service.d/site.conf
[Service]
Environment=SITE=lab

$ sudo systemctl daemon-reload; systemctl show -p Environment cron t-a
Environment=SITE=lab

Environment=GREETING=hello SITE=lab

$ systemd-delta --type=extended | grep -c site.conf
0

$ sudo rm -r /etc/systemd/system/service.d; sudo systemctl daemon-reload
```

`show` with two units prints one block for each, an empty line between. `service.d` reaches every service on the machine, systemd's own with them, and systemd-delta does not list it.

```console runnable
$ exit
logout
```

```mistakes
- **Changing the file in `/usr/lib/systemd/system`.** The next upgrade of the package writes over it without a word. A drop-in from `systemctl edit`.
- **A second `ExecStart=` with no empty one before it.** A service then fails to load with `bad unit file setting`, and a `Type=oneshot` runs both commands. `ExecStart=` with nothing after it first.
- **An empty `After=` or `Requires=` to drop a dependency.** A drop-in can only add to them, and nothing changes. A full copy with `systemctl edit --full`.
- **A drop-in with no section header, or a name with no `.conf`.** The lines are ignored with `Assignment outside of section`, or the file is not read at all.
- **Expecting edit to change the running process.** It reloads systemd, and `Nice=`, `ExecStart=` and the like wait for a restart.
- **`systemctl edit --full` to look at a unit.** It installs a copy in `/etc` even when nothing changed, and the package's unit is not read again. `systemctl cat`.
- **Taking systemd-delta for the whole story.** It does not show set-property's files or the drop-ins for many units. `DropInPaths` and `systemctl status` show every drop-in a unit has.
- **`--runtime` for a change meant to last.** `/run` is empty again at the next boot.
```

```quiz
id: od-where
question: "`sudo systemctl edit nginx` opens the editor, you add two lines and save. Where does the change go?"
options:
  - text: "`/etc/systemd/system/nginx.service.d/override.conf`"
    correct: true
  - "`/usr/lib/systemd/system/nginx.service.d/override.conf`"
  - "`/etc/systemd/system/nginx.service`, a copy of the whole unit"
  - "`/run/systemd/system/nginx.service.d/override.conf`"
explanation: "Without options, edit writes a drop-in named `override.conf` in the unit's `.d` folder in `/etc`. `--full` writes the whole unit, `--runtime` writes to `/run`, and `--drop-in=` picks another name."
```

```quiz
id: od-reset
question: "A drop-in for `app.service`, a `Type=simple` service that runs, has `[Service]` and `ExecStart=/usr/bin/app --debug`. What does `systemctl restart app` do?"
options:
  - text: "Refuses, since the unit now has two `ExecStart=`; the app that runs keeps running"
    correct: true
  - "Restarts app with `--debug`"
  - "Starts both commands, the unit's and the drop-in's"
  - "Stops app and leaves it failed"
explanation: "`ExecStart=` is a list, and the drop-in added to it. A service may have one, so the unit fails to load with `bad-setting`, and a unit that fails to load stops nothing. `ExecStart=` with nothing after it, first, clears the list."
```

```quiz
id: od-after
question: "To stop cron waiting for `remote-fs.target`, a drop-in has `[Unit]` and `After=` with nothing after it. What changes?"
options:
  - text: "Nothing: a drop-in can add dependencies but not reset them"
    correct: true
  - "cron no longer waits for anything"
  - "cron no longer waits for the units in its own file, and keeps the default ones"
  - "cron fails to load, as with two `ExecStart=`"
explanation: "systemd.unit(5) says dependencies can only be added in drop-ins. To take one away, the unit needs a full copy in `/etc/systemd/system`."
```

```quiz
id: od-order
question: "`/etc/systemd/system/app.service.d/50-limits.conf` has `Nice=5`, and `/run/systemd/system/app.service.d/90-test.conf` has `Nice=15`. Which nice value does app get?"
options:
  - text: "15, since `90-test.conf` sorts after `50-limits.conf`"
    correct: true
  - "5, since `/etc` comes before `/run`"
  - "5, since a drop-in in `/run` only counts when `/etc` has none"
  - "Neither: two drop-ins that set the same thing make the unit fail to load"
explanation: "systemd reads the drop-ins of all the folders in the order of their file names, and for a setting with one value the last wins. The folder only decides between two files of the same name."
```

```quiz
id: od-samename
question: "A package ships `/usr/lib/systemd/system/app.service.d/10-hardening.conf`. You create an empty `/etc/systemd/system/app.service.d/10-hardening.conf` and reload. What happens?"
options:
  - text: "The package's drop-in no longer counts, and the empty file adds nothing"
    correct: true
  - "Both count, the package's first"
  - "The package's still counts, since an empty file is skipped"
  - "The unit fails to load until the empty file is removed"
explanation: "Of two drop-ins with the same name, only the one in the folder that comes first counts, `/etc` before `/usr/lib`. Ubuntu's `user@0.service.d/10-login-barrier.conf` cancels the template's drop-in the same way."
```

```quiz
id: od-delta
question: "Last week someone ran `sudo systemctl set-property web MemoryMax=1G`. Where does `systemd-delta` show it?"
options:
  - text: "Nowhere: its file is in `/etc/systemd/system.control`, which systemd-delta does not read"
    correct: true
  - "As `[EXTENDED]`, with web's other drop-ins"
  - "As `[OVERRIDDEN]`, with a diff"
  - "Nowhere, since set-property writes no file"
explanation: "set-property keeps its change in `system.control`, in `/etc`, or in `/run` with `--runtime`. `systemctl status web` and `systemctl show -p DropInPaths web` list it, and `systemctl revert web` removes it."
```

```quiz
id: od-when
question: "`systemctl edit` adds `Nice=10` to a service that runs. When does its process run at nice 10?"
options:
  - text: "When the service is restarted"
    correct: true
  - "At once, since edit reloads systemd"
  - "Only after the next boot"
  - "After `systemctl daemon-reload`, which edit leaves to you"
explanation: "edit reloads, so systemd has the setting, and `NeedDaemonReload=no`. Nice is set when a process starts. Resource settings such as `CPUWeight=` reach the running unit at the reload."
```

```task
id: od-report
title: JSON from the packaged report
goal: |
  On the lab machine, a package installed `report.service` in `/usr/lib/systemd/system`, and it runs `/usr/local/bin/report --format=text`. Make it run `/usr/local/bin/report --format=json` instead, once each time it starts. Leave the package's file as it is, and make the change one that the next upgrade of the package and the next boot both keep.
setup: |
  lab stop
  lab run "mkdir -p /var/lib/report && printf '%s\n' '#!/bin/sh' 'echo \"\$*\" >> /var/lib/report/runs' > /usr/local/bin/report && chmod +x /usr/local/bin/report && printf '%s\n' '[Unit]' 'Description=Nightly report' '' '[Service]' 'Type=oneshot' 'ExecStart=/usr/local/bin/report --format=text' > /usr/lib/systemd/system/report.service && sha256sum /usr/lib/systemd/system/report.service > /root/report.sha256 && systemctl daemon-reload" > /dev/null 2>&1
hints:
  - 'A drop-in in `/etc/systemd/system/report.service.d/` changes the unit and leaves the package''s file alone. `sudo systemctl edit report` writes one.'
  - 'report is `Type=oneshot`, which may have several `ExecStart=` lines, and runs them all, one after another. `/var/lib/report/runs` gets a line for each run.'
  - 'An empty `ExecStart=` clears the list, and the next `ExecStart=` starts it again.'
checks:
  - name: the package's file is untouched
    run: |
      lab run 'sha256sum -c --quiet /root/report.sha256 && echo "the package file is untouched"'
    expect: the package file is untouched
  - name: systemd still reads the package's file, not a copy
    run: |
      lab run 'systemctl show -p FragmentPath --value report'
    expect: /usr/lib/systemd/system/report.service
  - name: a start runs the JSON report, and nothing else
    run: |
      lab run 'systemctl daemon-reload; : > /var/lib/report/runs; systemctl start report; cat /var/lib/report/runs'
    expect: --format=json
  - name: the change is a drop-in in /etc, which a reboot keeps
    run: |
      lab run 'systemctl show -p DropInPaths --value report | tr " " "\n" | grep . | cut -d/ -f2 | sort -u'
    expect: etc
solution: |
  lab run "printf '%s\n' '[Service]' 'ExecStart=' 'ExecStart=/usr/local/bin/report --format=json' | systemctl edit --stdin report"
```

```task
id: od-limit
title: Hold back the cruncher
goal: |
  On the lab machine, `crunch.service` runs a long job and takes more CPU than it should. Limit it to a fifth of one CPU, 20 %, while it runs: do not restart it, or the job starts over. The limit must still be there after the next boot.
setup: |
  lab stop
  lab run "printf '%s\n' '[Unit]' 'Description=Number cruncher' '' '[Service]' 'Type=exec' 'ExecStart=/bin/sleep infinity' > /etc/systemd/system/crunch.service && systemctl daemon-reload && systemctl start crunch && systemctl show -p MainPID --value crunch > /root/crunch.pid" > /dev/null 2>&1
hints:
  - '`CPUQuota=` caps the share of one CPU a unit may use, in per cent.'
  - 'A resource setting can reach a unit while it runs. `systemctl set-property` changes it in one step.'
  - 'Without `--runtime`, set-property keeps its file in `/etc/systemd/system.control`; with it, in `/run`, which the next boot empties.'
checks:
  - name: crunch is the process that ran before
    run: |
      lab run 'if [ "$(systemctl show -p MainPID --value crunch)" = "$(cat /root/crunch.pid)" ]; then echo "the same process"; else echo "a new process, or none"; fi'
    expect: the same process
  - name: the running crunch is held to 20 % of one CPU
    run: |
      lab run 'cat /sys/fs/cgroup/system.slice/crunch.service/cpu.max'
    expect: 20000 100000
  - name: the limit is in a file the next boot keeps
    run: |
      lab run 'for f in $(systemctl show -p FragmentPath,DropInPaths --value crunch); do case $f in /run/*) ;; *) grep -Eqs "^CPUQuota=20(\.0+)?%" "$f" && echo "$f";; esac; done | grep -q . && echo "kept at the next boot" || echo "gone at the next boot"'
    expect: kept at the next boot
solution: |
  lab run 'systemctl set-property crunch CPUQuota=20%'
```

```task
id: od-clean
title: Put atd back
goal: |
  Someone changed `atd`, the daemon behind `at`, on the lab machine, in more than one place, and nobody remembers where. Find every change and remove it, so that systemd reads the unit the at package ships and nothing on top of it, and leave atd running as that unit starts it.
setup: |
  lab stop
  lab run "systemctl cat atd | grep -v '^#' | sed 's/^\[Service\]/[Service]\nNice=19/' | systemctl edit --full --stdin atd && printf '%s\n' '[Service]' 'ExecStart=' 'ExecStart=/usr/sbin/atd -f -l 0.1' | systemctl edit --stdin --drop-in=quiet atd && systemctl set-property --runtime atd CPUWeight=10 && systemctl start atd" > /dev/null 2>&1
hints:
  - '`systemd-delta` lists the files in `/etc` and `/run` that change a unit, but not all of them. `systemctl status atd` lists every drop-in, set-property''s too.'
  - '`systemctl show -p FragmentPath,DropInPaths atd` gives the unit file systemd reads, and every drop-in on top of it.'
  - '`sudo systemctl revert atd` removes them all. The atd that runs keeps its old settings until it restarts.'
checks:
  - name: atd is the package's unit, with no drop-ins
    run: |
      lab run 'systemctl show -p FragmentPath,DropInPaths atd'
    expect: |
      FragmentPath=/usr/lib/systemd/system/atd.service
      DropInPaths=
  - name: atd runs at nice 0, with the package's command
    run: |
      lab run 'p=$(systemctl show -p MainPID --value atd); for i in 1 2 3 4 5 6 7 8 9 10; do [ "$(ps -o comm= -p "$p")" = atd ] && break; sleep 0.2; done; ps -o ni=,args= -p "$p" | sed "s/^ *//"'
    expect: 0 /usr/sbin/atd -f
  - name: systemd-delta finds nothing for atd
    run: |
      lab run 'systemd-delta --no-pager | grep -c atd'
    expect: "0"
solution: |
  lab run 'systemd-delta --no-pager; systemctl status atd --no-pager' || true
  lab run 'systemctl revert atd && systemctl restart atd'
```
