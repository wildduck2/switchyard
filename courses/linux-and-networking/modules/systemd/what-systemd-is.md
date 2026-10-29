---
id: what-systemd-is
title: What systemd is
summary: "Meet the program that starts and runs every other one. See that systemd is process 1 and what that job is, list its units and their eleven types with systemctl list-units, read each unit's load, active and sub states, read the unit files and whether each one is enabled with list-unit-files and is-enabled, find the unit a process runs in, and see what the boot waited on with systemd-analyze."
minutes: 40
objectives:
  - Say what process 1 does, and show that it is systemd with `ps` and the link `/sbin/init`
  - List units with `systemctl list-units`, by type with `--type` and by state with `--state` and `--all`, and name the unit types
  - Read a unit's LOAD, ACTIVE and SUB states, and tell them from its unit file state and preset in `systemctl list-unit-files` and `is-enabled`
  - Find failed units with `systemctl --failed`, the unit a process runs in with `ps -o unit` and `/proc/PID/cgroup`, and the whole machine's state with `is-system-running`
  - Read how long the boot took, and what it waited on, with `systemd-analyze`, `blame` and `critical-chain`
sources:
  - title: "systemd(1)"
    url: https://man7.org/linux/man-pages/man1/systemd.1.html
  - title: "systemctl(1)"
    url: https://man7.org/linux/man-pages/man1/systemctl.1.html
  - title: "systemd.unit(5)"
    url: https://man7.org/linux/man-pages/man5/systemd.unit.5.html
  - title: "systemd.preset(5)"
    url: https://man7.org/linux/man-pages/man5/systemd.preset.5.html
  - title: "bootup(7)"
    url: https://man7.org/linux/man-pages/man7/bootup.7.html
  - title: "systemd-analyze(1)"
    url: https://man7.org/linux/man-pages/man1/systemd-analyze.1.html
  - title: "LPIC-1 objective 101.3: Change runlevels / boot targets and shutdown or reboot system"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
  - title: "LPIC-2 objective 206.3: Notify users on system-related issues"
    url: https://www.lpi.org/our-certifications/exam-201-202-objectives/
resources:
  - title: "Rethinking PID 1"
    url: https://0pointer.de/blog/projects/systemd.html
    kind: article
    note: "The 2010 post in which systemd's author explains what was wrong with starting services from shell scripts, and the ideas systemd was built on: sockets first, units, cgroups."
  - title: "systemd.io"
    url: https://systemd.io/
    kind: docs
    note: "The project's own site: design documents on each part of systemd, from the boot to the interfaces between its programs."
  - title: "systemctl, on freedesktop.org"
    url: https://www.freedesktop.org/software/systemd/man/latest/systemctl.html
    kind: docs
    note: "The newest version of the systemctl page, with a note on the version that added each option and command."
---

## The first process

When the kernel has finished starting, it runs one program as process 1 and leaves everything else to it: mounting the file systems, starting the services, starting the login prompts, and stopping it all again at shutdown. On Ubuntu, and on nearly every distribution since about 2015, that program is **systemd**. This module runs it in the lab machine, which boots a systemd of its own:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ mkdir -p ~/lab/systemd/what-systemd-is; cd ~/lab/systemd/what-systemd-is

$ ps -o pid,ppid,user,args -p 1
    PID    PPID USER     COMMAND
      1       0 root     /usr/lib/systemd/systemd

$ ls -l /sbin/init
lrwxrwxrwx 1 root root 22 Jul 27 20:44 /sbin/init -> ../lib/systemd/systemd

$ systemctl --version
systemd 259 (259.5-0ubuntu3.4)
+PAM +AUDIT +SELINUX +APPARMOR +IMA +IPE +SMACK +SECCOMP +GCRYPT -GNUTLS +OPENSSL +ACL +BLKID +CURL +ELFUTILS +FIDO2 +IDN2 -IDN +KMOD +LIBCRYPTSETUP +LIBCRYPTSETUP_PLUGINS +LIBFDISK +PCRE2 +PWQUALITY +P11KIT +QRENCODE +TPM2 +BZIP2 +LZ4 +XZ +ZLIB +ZSTD +BPF_FRAMEWORK +BTF -XKBCOMMON -UTMP +SYSVINIT +LIBARCHIVE
```

Process 1 runs `/usr/lib/systemd/systemd`, as root, and its parent is 0: nothing started it but the kernel. `/sbin/init` is the program a kernel runs when its command line names no other, and here it is a link to systemd. `systemctl --version` prints the version, 259, and the features it was built with: `+` for one built in, `-` for one left out. `+SELINUX`, `+APPARMOR` and `+SECCOMP` are security modules it can use, `+BPF_FRAMEWORK` lets it filter a service's network traffic, and `-UTMP` says this build keeps no `/var/run/utmp` list of who is logged in.

The lab machine is a container that `systemd-nspawn` started, and nspawn played the kernel's part: it started systemd as process 1 of a PID namespace of its own. Everything below works the same on a machine that booted.

Process 1 has two jobs no other process can do. It starts everything else, so every other process descends from it. And when a process's parent exits first, the kernel makes process 1 its parent, and process 1 collects its exit status when it ends, as *Processes* showed for orphans. If process 1 exits, the kernel panics: there is nothing left to run the machine. Its children here:

```console runnable
$ ps -o pid,ppid,user,args --ppid 1
    PID    PPID USER     COMMAND
     22       1 root     /usr/lib/systemd/systemd-journald
     35       1 systemd+ /usr/lib/systemd/systemd-networkd
     51       1 message+ @dbus-daemon --system --address=systemd: --nofork --nopidfile --systemd-activation --syslog-only
     52       1 root     /usr/lib/systemd/systemd-logind
     61       1 root     /usr/sbin/agetty --noreset --noclear --issue-file=/etc/issue:/etc/issue.d:/run/issue.d:/usr/lib/issue.d --keep-baud 115200,57600,38400,
     64       1 learner  /usr/bin/bash -l
     68       1 learner  /usr/lib/systemd/systemd --user
```

`systemd-journald` keeps the logs, `systemd-networkd` the network, `dbus-daemon` carries messages between programs, `systemd-logind` tracks who is logged in, and `agetty` is the login prompt on the container's console. `bash -l` is this shell: the `lab` command asked systemd to start it, so its parent is process 1 too. And `systemd --user` is a second systemd, running as learner: logging in started a service manager for the user, which runs the user's own units. `USER` shows `systemd+` and `message+` because ps cuts a name longer than eight characters; they are `systemd-network` and `messagebus`. Each service runs as a user of its own.

## Units

Everything systemd manages is a **unit**, and its name says what kind: `dbus.service` is a service, `dbus.socket` a socket. `-t help` lists the types:

```console runnable
$ systemctl -t help
Available unit types:
service
mount
swap
socket
target
device
automount
timer
path
slice
scope
```

- **service**: a program systemd starts, watches and stops, such as `cron.service`.
- **socket**: a socket systemd listens on, which starts a service when the first connection arrives. *Socket and path activation* uses them.
- **target**: a group of units, which a unit joins to be started with it. `multi-user.target` is the system with its services and no graphical login.
- **device**: a device the kernel reported, which other units can wait for.
- **mount** and **automount**: a mounted file system, and a mount point that mounts on first use. systemd makes mount units from `/etc/fstab`.
- **swap**: a swap area.
- **timer**: a clock that starts a unit, in place of cron. *Timers* covers them.
- **path**: a file or folder to watch, which starts a unit when it changes.
- **slice** and **scope**: groups of processes, for limiting the resources they use. A scope holds processes systemd did not start itself, such as a login's. *Transient units and resource control* covers them.

**`systemctl list-units`**, or `systemctl` alone, lists the units systemd has in memory. `--type` picks the type:

```console runnable
$ systemctl list-units --type=service
  UNIT                                        LOAD   ACTIVE SUB     DESCRIPTION
  console-getty.service                       loaded active running Console Getty
  dbus.service                                loaded active running D-Bus System Message Bus
  ldconfig.service                            loaded active exited  Rebuild Dynamic Linker Cache
  run-p62-i1036811.service                    loaded active running [systemd-run] /usr/bin/bash -l
  systemd-journal-catalog-update.service      loaded active exited  Rebuild Journal Catalog
  systemd-journal-flush.service               loaded active exited  Flush Journal to Persistent Storage
  systemd-journald.service                    loaded active running Journal Service
  systemd-logind.service                      loaded active running User Login Management
  systemd-networkd-persistent-storage.service loaded active exited  Enable Persistent Storage in systemd-networkd
  systemd-networkd.service                    loaded active running Network Management
  systemd-remount-fs.service                  loaded active exited  Remount Root and Kernel File Systems
  systemd-sysctl.service                      loaded active exited  Apply Kernel Variables
  systemd-sysusers.service                    loaded active exited  Create System Users
  systemd-tmpfiles-setup-dev-early.service    loaded active exited  Create Static Device Nodes in /dev gracefully
  systemd-tmpfiles-setup-dev.service          loaded active exited  Create Static Device Nodes in /dev
  systemd-tmpfiles-setup.service              loaded active exited  Create System Files and Directories
  systemd-update-done.service                 loaded active exited  Update is Completed
  systemd-user-sessions.service               loaded active exited  Permit User Sessions
  user-runtime-dir@1000.service               loaded active exited  User Runtime Directory /run/user/1000
  user@1000.service                           loaded active running User Manager for UID 1000

Legend: LOAD   → Reflects whether the unit definition was properly loaded.
        ACTIVE → The high-level unit activation state, i.e. generalization of SUB.
        SUB    → The low-level unit activation state, values depend on unit type.

20 loaded units listed. Pass --all to see loaded but inactive units, too.
To show all installed unit files use 'systemctl list-unit-files'.
```

One line per unit, and five columns:

- **UNIT**: the unit's name.
- **LOAD**: whether systemd read its definition. `loaded` says it did.
- **ACTIVE**: whether it runs, in general terms: `active`, `inactive`, `failed`, or `activating` and `deactivating` on the way.
- **SUB**: the detail, which depends on the type. A service is `running` while its program runs, and `exited` when it ran once and finished, as `ldconfig.service` did at boot. Such a service stays `active`, since what it did is still done.
- **DESCRIPTION**: the unit's own description.

The legend says the same, and the count says 20 units were listed. Three came with the login: `user@1000.service` is the `systemd --user` above, `user-runtime-dir@1000.service` made learner's `/run/user/1000`, and `run-p62-i1036811.service` is the unit systemd made to start this shell, named after the process that asked for it. By default the list has only units that are active, or failed, or waited for by a job. **`--all`** adds the ones systemd loaded and that are not running:

```console runnable
$ systemctl list-units --type=service --all | tail -n 2
76 loaded units listed.
To show all installed unit files use 'systemctl list-unit-files'.
```

76 services are loaded, and 56 of them are not active. systemd loads a unit when something refers to it: another unit's dependency, a socket for it, or a command such as `systemctl status`. **`--state`** picks by state, and `not-found` lists units that something refers to and that have no file:

```console runnable
$ systemctl list-units --all --state=not-found
  UNIT                           LOAD      ACTIVE   SUB  DESCRIPTION
● home.mount                     not-found inactive dead home.mount
● display-manager.service        not-found inactive dead display-manager.service
● plymouth-quit-wait.service     not-found inactive dead plymouth-quit-wait.service
● plymouth-start.service         not-found inactive dead plymouth-start.service
● syslog.service                 not-found inactive dead syslog.service
● systemd-oomd.service           not-found inactive dead systemd-oomd.service
● systemd-udev-settle.service    not-found inactive dead systemd-udev-settle.service
● systemd-udev-trigger.service   not-found inactive dead systemd-udev-trigger.service
● systemd-udevd.service          not-found inactive dead systemd-udevd.service
● systemd-vconsole-setup.service not-found inactive dead systemd-vconsole-setup.service
● cryptsetup-pre.target          not-found inactive dead cryptsetup-pre.target
● cryptsetup.target              not-found inactive dead cryptsetup.target
● remote-cryptsetup.target       not-found inactive dead remote-cryptsetup.target

Legend: LOAD   → Reflects whether the unit definition was properly loaded.
        ACTIVE → The high-level unit activation state, i.e. generalization of SUB.
        SUB    → The low-level unit activation state, values depend on unit type.

13 loaded units listed.
To show all installed unit files use 'systemctl list-unit-files'.
```

`●` marks a unit whose state needs attention: one that was not found, or that failed. `plymouth-start.service`, the boot splash, and `systemd-udevd.service`, the device manager, are named by other units and not installed in a container, which has no screen and whose devices the host manages. `systemd-oomd.service`, which kills processes before memory runs out, is one `user@1000.service` would use. A unit someone refers to and nobody installed is normal, and harmless: the units that name it say `Wants=`, which carries on without it.

## A unit's three states

**`systemctl show`** prints a unit's properties, and `-p` picks them. The three states for a running service, a service that ran and finished, one nobody installed, and `sudo.service`:

```console runnable
$ systemctl show -p LoadState,ActiveState,SubState dbus.service ldconfig.service nosuch.service sudo.service
LoadState=loaded
ActiveState=active
SubState=running

LoadState=loaded
ActiveState=active
SubState=exited

LoadState=not-found
ActiveState=inactive
SubState=dead

LoadState=masked
ActiveState=inactive
SubState=dead
```

Each unit gets a block of `NAME=VALUE` lines, in the order named, and a blank line between. `nosuch.service` has no file, and systemd says `not-found`. `sudo.service` is **`masked`**: its file is a link to `/dev/null`, which stops anything from starting it. sudo the command needs no service, and the package masks the old one by that name.

`--state=help` lists every state systemd has, in 147 lines; the first two lists are the LOAD and ACTIVE states:

```console runnable
$ systemctl --state=help | head -n 18
Available unit load states:
stub
loaded
not-found
bad-setting
error
merged
masked

Available unit active states:
active
reloading
inactive
failed
activating
deactivating
maintenance
refreshing
```

`stub` and `merged` are states a unit passes through inside systemd, `bad-setting` is a unit file with a setting systemd cannot use, and `error` one it could not read at all. `maintenance` and `refreshing` belong to services that systemd is cleaning up after or refreshing in place.

For a script, **`systemctl is-active`** prints the ACTIVE state alone, a line per unit, and its exit status says whether any of them is active:

```console runnable
$ systemctl is-active dbus cron nosuch
active
inactive
inactive

$ systemctl is-active cron; echo "status $?"
inactive
status 3
```

The name needs no `.service`: systemd adds it to a name with no type. A unit that was not found is `inactive`. With three names, the status is 0 because one of them is active; `cron` alone gives 3, which is what `if systemctl is-active --quiet cron` tests.

## Unit files

A **unit file** is the text file a unit is read from. **`systemctl list-unit-files`** lists the files installed, whether or not systemd has loaded them:

```console runnable
$ systemctl list-unit-files --type=service | head -n 12
UNIT FILE                                    STATE           PRESET
anacron.service                              disabled        enabled
apt-daily-upgrade.service                    static          -
apt-daily.service                            static          -
atd.service                                  disabled        enabled
autovt@.service                              alias           -
breakpoint-pre-basic.service                 static          -
breakpoint-pre-mount.service                 static          -
breakpoint-pre-switch-root.service           static          -
breakpoint-pre-udev.service                  static          -
capsule@.service                             static          -
chrony-dnssrv@.service                       static          -

$ systemctl list-unit-files | tail -n 1
316 unit files listed.
```

316 files, many of them for units nothing has loaded. **STATE** is the unit file's state: what makes the unit start, which is a different question from whether it runs now.

- **enabled**: a link to the file sits in another unit's `.wants` folder, usually a target's, so the unit starts whenever that target does. *Managing services* makes and removes the links with `systemctl enable` and `disable`.
- **disabled**: the file has an `[Install]` section that says where it would be linked, and it is not linked there.
- **static**: the file has no `[Install]` section, so it cannot be enabled. It starts only when another unit, a socket or a timer asks for it. `apt-daily.service` is static: its timer starts it.
- **masked**: the file is a link to `/dev/null`.
- **alias**: a second name for another unit. `autovt@.service` is a link to `getty@.service`, the login prompt.
- **indirect**, **generated** and **transient** are rarer: a unit enabled through another one, a unit a generator wrote from another file such as `/etc/fstab`, and a unit made at run time, such as this shell's `run-` unit, whose file lives in `/run` and goes away with it.

**PRESET** is the state the distribution chose for it. Most services here are `disabled` with preset `enabled`: Ubuntu enables every service a package installs, and the lab machine was built with its services disabled so that it starts in a second and runs little. The presets are rules in files, and here there is one:

```console runnable
$ ls /usr/lib/systemd/system-preset/
90-systemd.preset

$ grep -c '^enable' /usr/lib/systemd/system-preset/90-systemd.preset
24
```

The file comes with systemd, and names the units of its own it enables, 24 of them, and a few it disables. A unit no rule names gets `enable`, which is how Ubuntu enables everything else. Fedora ships a file with `disable *` as its last rule, so a service there starts disabled until someone enables it.

**`systemctl is-enabled`** prints the unit file state alone. `getty@.service` is a template, one file for many units, which *Unit files* covers:

```console runnable
$ systemctl is-enabled cron dbus getty@.service sudo
disabled
static
enabled
masked
```

An enabled unit is a link in a `.wants` folder under `/etc/systemd/system`. In the lab machine, only four links make units start at boot:

```console runnable
$ ls /etc/systemd/system/*.wants/*
/etc/systemd/system/getty.target.wants/getty@tty1.service     /etc/systemd/system/multi-user.target.wants/systemd-networkd.service
/etc/systemd/system/multi-user.target.wants/remote-fs.target  /etc/systemd/system/sysinit.target.wants/systemd-pstore.service
```

`getty@tty1.service` is the login prompt on the first console, which `getty.target` wants. `multi-user.target` wants `remote-fs.target` and `systemd-networkd.service`, and `sysinit.target` wants `systemd-pstore.service`, which saves the kernel's crash records when there are any. Every other unit that ran at boot was pulled in by one of these, or by a target's own dependencies, which *Dependencies and targets* draws.

## Which unit a process belongs to

Every process systemd started runs in a unit, and `ps` has a column for it, **`unit`**:

```console runnable
$ ps -eo pid,unit,args
    PID UNIT                            COMMAND
      1 init.scope                      /usr/lib/systemd/systemd
     22 systemd-journald.service        /usr/lib/systemd/systemd-journald
     35 systemd-networkd.service        /usr/lib/systemd/systemd-networkd
     51 dbus.service                    @dbus-daemon --system --address=systemd: --nofork --nopidfile --systemd-activation --syslog-only
     52 systemd-logind.service          /usr/lib/systemd/systemd-logind
     61 console-getty.service           /usr/sbin/agetty --noreset --noclear --issue-file=/etc/issue:/etc/issue.d:/run/issue.d:/usr/lib/issue.d --keep-baud 1152
     62 -                               systemd-run --quiet --pty --wait --collect --uid=learner -p PAMName=login -p WorkingDirectory=~ -E TERM=xterm-256color /
     64 session-c1.scope                /usr/bin/bash -l
     68 user@1000.service               /usr/lib/systemd/systemd --user
     70 user@1000.service               (sd-pam)
     86 session-c1.scope                (sd-pam)
    316 session-c1.scope                ps -eo pid,unit,args
```

Process 1 is in **`init.scope`**, a scope of its own, and each service's program is in its service. `systemd-run` is the program `lab` used to ask for this shell; it came into the machine from outside, through `nsenter`, so it is in no unit, and ps shows `-`. The shell started in its `run-` service, and logging in moved it: `PAMName=login` made the start a login, and logind put it in **`session-c1.scope`**, the scope for login session `c1`, where `ps` runs too, as the shell's child. `user@1000.service` holds learner's `systemd --user` and `(sd-pam)`, a helper that holds the manager's PAM session open and closes it when the manager stops; the `(sd-pam)` in the session does the same for this shell's login. The kernel records the unit, as a control group, in `/proc/PID/cgroup`:

```console runnable
$ cat /proc/self/cgroup
0::/user.slice/user-1000.slice/session-c1.scope

$ cat /proc/1/cgroup
0::/init.scope
```

`0::` and a path: the process's place in the cgroup tree, under `/sys/fs/cgroup`. `user.slice` holds the logged-in users, a slice for each, and their sessions in them; `system.slice` holds the services, and `init.scope` sits at the top beside both. A process cannot leave its cgroup, and its children start in it, so systemd always knows which unit a process belongs to, even after it forks and its parent exits: the trick a shell-script init system could not do. *Transient units and resource control* draws the whole tree.

## Is the machine well

**`systemctl is-system-running`** sums up the whole machine in a word, and **`--failed`** lists the units that failed:

```console runnable
$ systemctl is-system-running
running

$ systemctl --failed
  UNIT LOAD ACTIVE SUB DESCRIPTION

0 loaded units listed.
```

`running` says the boot finished and nothing failed. The other words are `initializing` and `starting` during the boot, `degraded` once it finished with a unit failed, `maintenance` in the rescue or emergency target, and `stopping` at shutdown. A machine that says `degraded` has something in `systemctl --failed` to read, with `systemctl status` and the journal, as the next lessons do.

**`systemctl get-default`** names the target the machine boots into:

```console runnable
$ systemctl get-default
graphical.target
```

`graphical.target` is `multi-user.target` with a graphical login on top; with no display manager installed, as here, the two start the same units. Older systems called the targets runlevels, numbered 0 to 6, and *Dependencies and targets* maps them.

## How the boot went

systemd records when each unit started. **`systemd-analyze`** sums up the boot:

```console runnable
$ systemd-analyze
Startup finished in 1.584s (userspace)
graphical.target reached after 1.584s in userspace.
```

On a machine that booted, the line also has the time spent in the firmware, the boot loader, the kernel and the initrd. A container has only userspace: the time from systemd's start to the default target. **`blame`** lists the units by how long each took to start, slowest first:

```console runnable
$ systemd-analyze blame | head -n 8
 45ms ldconfig.service
 40ms systemd-tmpfiles-setup.service
 38ms systemd-journal-catalog-update.service
 37ms user@1000.service
 21ms systemd-networkd-persistent-storage.service
 20ms user-runtime-dir@1000.service
 19ms systemd-logind.service
 18ms systemd-networkd.service
```

`ldconfig.service` rebuilt the cache of shared libraries, and `systemd-tmpfiles-setup.service` made the files and folders `tmpfiles.d` lists, which *Timers* meets again. `user@1000.service` started after the boot, at the login, and blame counts it with the rest. blame says how long each unit took, and nothing about whether the boot waited for it, since systemd starts units side by side. **`critical-chain`** follows the chain the default target actually waited on:

```console runnable
$ systemd-analyze critical-chain
The time when unit became active or started is printed after the "@" character.
The time the unit took to start is printed after the "+" character.

graphical.target @1.584s
└─multi-user.target @1.584s
  └─systemd-logind.service @1.564s +19ms
    └─basic.target @1.563s
      └─sockets.target @1.563s
        └─systemd-machined.socket @1.563s +45us
          └─sysinit.target @1.561s
            └─systemd-update-done.service @1.556s +4ms
              └─ldconfig.service @1.510s +45ms
                └─systemd-tmpfiles-setup.service @1.467s +40ms
                  └─local-fs.target @1.462s
                    └─local-fs-pre.target @481ms
                      └─systemd-tmpfiles-setup-dev.service @477ms +3ms
                        └─systemd-sysusers.service @472ms +4ms
                          └─systemd-tmpfiles-setup-dev-early.service @459ms +12ms
                            └─systemd-journald.socket @454ms +16us
                              └─system.slice @419ms
                                └─-.slice @419ms
```

Read it from the bottom up. `@` is when a unit became active, counted from systemd's start, and `+` how long it took to start. Each unit waited on the one below it, so a slow link is one with a large `+`, here `ldconfig.service` and `systemd-tmpfiles-setup.service`. Where the time jumps with no unit to take it, as the second between `local-fs-pre.target` at 481ms and `local-fs.target` at 1.462s, the wait was in something the chain does not time. `systemd-analyze plot > boot.svg` draws every unit on one time line, for a closer look in a browser.

```console runnable
$ exit
logout
```

```mistakes
- **Reading `inactive` as broken.** A service that is `inactive (dead)` and `disabled` is simply not started. Broken is `failed`, which `systemctl --failed` lists.
- **Reading `active (exited)` as stopped.** A service that ran once and finished, such as `ldconfig.service`, stays `active`: what it did is still in effect.
- **Thinking `enabled` means running.** `enabled` says the unit starts with a target, at boot. `is-active` says whether it runs now; a unit can be enabled and stopped, or disabled and running.
- **Expecting `systemctl list-units` to list everything.** It lists units that are active or failed. `--all` adds loaded units that are not running, and `list-unit-files` lists every file installed.
- **Worrying about `not-found` units.** Units name others they would use if installed. A `not-found` unit with ACTIVE `inactive` is something the system was built without.
- **Trusting `blame` for what slowed the boot.** It sorts by start time, and units start side by side. `critical-chain` shows what the boot waited on.
```

```quiz
id: wi-pid1
question: "A daemon's parent exits, and the daemon keeps running. Which process becomes its parent?"
options:
  - text: "Process 1, systemd, which also collects its exit status when it ends"
    correct: true
  - "None: the daemon has no parent until it exits"
  - "The shell that started the parent"
  - "systemd-journald, which collects every service's output"
explanation: "The kernel makes process 1 the parent of every orphan, and process 1 reaps it, so no orphan is left a zombie for long."
```

```quiz
id: wi-exited
question: "`systemctl list-units` shows `ldconfig.service loaded active exited`. What does it say?"
options:
  - text: "The service ran its program once at boot, and the program finished without an error"
    correct: true
  - "The service crashed, and systemd will restart it"
  - "The service's program runs, and its main process exited and left a child"
  - "The service was stopped by an administrator"
explanation: "`exited` is the SUB state of a service whose program has finished; ACTIVE stays `active` because what it did is still in effect. A crash would make it `failed`."
```

```quiz
id: wi-loadstate
question: "`systemctl show -p LoadState x.service` prints `LoadState=masked`. Why will `systemctl start x` fail?"
options:
  - text: "The unit file is a link to `/dev/null`, which stops anything from starting the unit"
    correct: true
  - "The unit is disabled, so it cannot start until it is enabled"
  - "The unit file has a setting systemd cannot read"
  - "The unit has no `[Install]` section"
explanation: "A disabled unit can still be started by hand; only a masked one cannot. A file systemd could not use is `bad-setting` or `error`, and a file with no `[Install]` section is `static`."
```

```quiz
id: wi-static
question: "`systemctl list-unit-files` says `apt-daily.service static -`. How does it ever start?"
options:
  - text: "Another unit starts it: its timer, `apt-daily.timer`"
    correct: true
  - "It starts at every boot, as every static unit does"
  - "It never starts until someone enables it"
  - "cron starts it"
explanation: "A static unit has no `[Install]` section, so it cannot be enabled. It runs when a timer, a socket, or another unit's dependency asks for it."
```

```quiz
id: wi-preset
question: "A service shows `disabled` in STATE and `enabled` in PRESET. What does that say?"
options:
  - text: "It does not start at boot now, though the distribution's presets would enable it"
    correct: true
  - "It runs now, and will not start at the next boot"
  - "It is enabled, and the preset will disable it at the next boot"
  - "Its file is broken, so its state and preset disagree"
explanation: "STATE is what the links on disk say now. PRESET is what `systemctl preset` would make it, from the rules in the `system-preset` folders."
```

```quiz
id: wi-chain
question: "The boot is slow. `blame` puts `fstrim.service` first with 3s, and `critical-chain` does not name it. What does that say?"
options:
  - text: "fstrim took 3s while other units started, and the default target did not wait for it"
    correct: true
  - "fstrim made the boot 3s slower, and should be disabled"
  - "critical-chain hides units that took more than a second"
  - "fstrim started after the boot finished, so blame counts it twice"
explanation: "systemd starts units side by side. blame sorts by how long each took; only the chain the default target waited on made the boot slower."
```

```task
id: wi-failed
title: What failed
goal: |
  Some of the lab machine's services failed. Write the names of the units that failed into `failed.txt` in this lesson's folder, `~/lab/systemd/what-systemd-is`, one name per line.
setup: |
  lab stop
  lab run "printf '%s\n' '[Service]' 'ExecStart=/usr/local/bin/nightly-report' > /etc/systemd/system/nightly-report.service; printf '%s\n' '[Service]' 'Type=oneshot' 'ExecStart=/bin/true' > /etc/systemd/system/cache-warm.service; printf '%s\n' '[Service]' 'ExecStart=/bin/sh -c \"sleep 1; exit 3\"' > /etc/systemd/system/sync-mirror.service; printf '%s\n' '[Service]' 'ExecStart=/bin/sleep infinity' > /etc/systemd/system/queue-worker.service; systemctl daemon-reload; systemctl start cache-warm queue-worker; systemctl start nightly-report; systemctl start sync-mirror; sleep 2" > /dev/null 2>&1
  mkdir -p ~/lab/systemd/what-systemd-is
hints:
  - '`systemctl --failed` lists the units that failed, with `●` in front of each.'
  - 'A unit that ran and finished, such as one in `active (exited)` or `inactive (dead)`, did not fail.'
  - "`systemctl --failed --no-legend --plain` drops the header, the legend and the `●`, which leaves each name first on its line for `awk '{ print $1 }'`."
checks:
  - name: failed.txt names the units that failed
    run: |
      sed 's/\.service$//' ~/lab/systemd/what-systemd-is/failed.txt | sort
    expect: |
      nightly-report
      sync-mirror
solution: |
  cd ~/lab/systemd/what-systemd-is
  lab run 'systemctl --failed'
  printf '%s\n' nightly-report.service sync-mirror.service > failed.txt
```

```task
id: wi-states
title: Four services, four states
goal: |
  `services.txt`, in `~/lab/systemd/what-systemd-is`, names four services of the lab machine. Write `states.txt` beside it: one line for each service, in the same order, with its name, a space, and its unit file state, as `systemctl is-enabled` reports it.
setup: |
  lab stop
  lab run 'systemctl enable cron && systemctl mask atd' > /dev/null 2>&1
  mkdir -p ~/lab/systemd/what-systemd-is
  printf '%s\n' atd cron dbus rsyslog > ~/lab/systemd/what-systemd-is/services.txt
hints:
  - '`systemctl is-enabled` takes several names, and prints one state per line, in order.'
  - '`paste -d " " services.txt states-only.txt` joins two files line by line.'
checks:
  - name: states.txt has each service and its state
    run: |
      sed 's/\.service / /' ~/lab/systemd/what-systemd-is/states.txt
    expect: |
      atd masked
      cron enabled
      dbus static
      rsyslog disabled
solution: |
  cd ~/lab/systemd/what-systemd-is
  lab run "systemctl is-enabled $(tr '\n' ' ' < services.txt)" > states-only.txt
  paste -d ' ' services.txt states-only.txt > states.txt
  rm states-only.txt
```

```task
id: wi-owner
title: Whose process is it
goal: |
  A process running `sleep 7200` on the lab machine is using memory, and nobody knows what started it. Write the name of the unit it runs in into `unit.txt` in `~/lab/systemd/what-systemd-is`.
setup: |
  lab stop
  lab run 'systemd-run --quiet --unit=ledger-sync --description="Ledger sync" /bin/sleep 7200' > /dev/null 2>&1
  mkdir -p ~/lab/systemd/what-systemd-is
hints:
  - '`ps -eo pid,unit,args` has a column with each process''s unit.'
  - '`cat /proc/PID/cgroup` shows the same, as a path in the cgroup tree.'
checks:
  - name: unit.txt names the unit
    run: |
      sed 's/\.service$//' ~/lab/systemd/what-systemd-is/unit.txt
    expect: ledger-sync
solution: |
  cd ~/lab/systemd/what-systemd-is
  lab run 'ps -eo pid,unit,args' | grep 'sleep 7200'
  echo ledger-sync.service > unit.txt
```
