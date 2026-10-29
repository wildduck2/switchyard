---
id: dependencies-and-targets
title: Dependencies and targets
summary: "Tell the settings that pull a unit in from the ones that order it, and see each at work on two units of your own: Wants= that does not care, After= that waits, Requires= and BindsTo= that share a fate. Read the graph with systemctl list-dependencies and the job queue with list-jobs, see the links that make up a target's wants, change the default target, and learn what became of runlevels and what isolate does."
minutes: 50
objectives:
  - Tell the settings that pull another unit in (`Wants=`, `Requires=`, `Requisite=`, `BindsTo=`, `PartOf=`, `Conflicts=`) from the ones that order two units (`After=`, `Before=`)
  - Say what a unit does under each setting when the other unit fails to start, is stopped, or ends by itself
  - Read a unit's dependencies with `systemctl show -p`, `systemctl list-dependencies` both ways and `systemd-analyze dot`, and the queue of jobs with `systemctl list-jobs`
  - Say where dependencies come from besides the unit's own file, the default dependencies and the links in `.wants` folders, and add one with `systemctl add-wants`
  - Say what a target is and which targets a boot passes through, and read and change the default with `systemctl get-default` and `set-default`
  - Map the SysV runlevels to targets, say what systemd 258 removed, and say what `systemctl isolate` does and which targets allow it
sources:
  - title: "systemd.unit(5)"
    url: https://man7.org/linux/man-pages/man5/systemd.unit.5.html
  - title: "systemd.target(5)"
    url: https://man7.org/linux/man-pages/man5/systemd.target.5.html
  - title: "systemd.special(7)"
    url: https://man7.org/linux/man-pages/man7/systemd.special.7.html
  - title: "bootup(7)"
    url: https://man7.org/linux/man-pages/man7/bootup.7.html
  - title: "systemctl(1)"
    url: https://man7.org/linux/man-pages/man1/systemctl.1.html
  - title: "systemd-analyze(1)"
    url: https://man7.org/linux/man-pages/man1/systemd-analyze.1.html
  - title: "runlevel(8)"
    url: https://man7.org/linux/man-pages/man8/runlevel.8.html
  - title: "systemd NEWS: CHANGES WITH 258, System V state control removed"
    url: https://github.com/systemd/systemd/blob/main/NEWS
  - title: "LPIC-1 objective 101.3: Change runlevels / boot targets and shutdown or reboot system"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
  - title: "LPIC-2 objective 202.1: Customizing system startup"
    url: https://www.lpi.org/our-certifications/exam-201-202-objectives/
resources:
  - title: "systemd for Administrators, Part I: Verifying Bootup"
    url: https://0pointer.de/blog/projects/systemd-for-admins-1.html
    kind: article
    note: "systemd's author on reading what a boot did, from the units that started to the ones that failed."
  - title: "Arch Linux wiki: systemd targets"
    url: https://wiki.archlinux.org/title/Systemd#Targets
    kind: guide
    note: "The targets, the runlevels they map to, and how to change the default and the current target."
  - title: "Fedora: Understanding and administering systemd"
    url: https://docs.fedoraproject.org/en-US/quick-docs/systemd-understanding-and-administering/
    kind: guide
    note: "A tour of units, dependencies and targets from the administrator's side, with the commands for each."
---

## Two things a unit says about another

cron's unit, in *Unit files*, has `After=remote-fs.target nss-user-lookup.target`. That line starts neither target. A unit says two separate things about another unit:

- **Requirement**: when this unit starts, start that one too. `Wants=` and `Requires=` are the common ones.
- **Ordering**: when both start, which goes first. `After=` and `Before=` are the only two.

Each works without the other. With a requirement and no ordering, systemd starts both at once, which is why a boot is fast. With an ordering and no requirement, systemd starts nothing: it waits for the other unit only if something else starts it too. A unit that needs another one up first has both lines.

A unit has more dependencies than its file says. **`systemctl show -p`** prints the ones systemd uses:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ mkdir -p ~/lab/systemd/dependencies-and-targets; cd ~/lab/systemd/dependencies-and-targets

$ systemctl show -p Requires,Wants,After,Conflicts,Before cron
Requires=sysinit.target system.slice
Wants=
Conflicts=shutdown.target
Before=shutdown.target
After=system.slice nss-user-lookup.target systemd-journald.socket sysinit.target basic.target remote-fs.target
```

`show` prints them in its own order, not the order asked. cron's file gave two of the `After=` units; systemd added the rest. Every service gets these **default dependencies** unless its file says `DefaultDependencies=no`:

- `Requires=` and `After=` **`sysinit.target`**, the early boot: file systems mounted, swap on, the journal running.
- `After=` **`basic.target`**, the point where the basic system is up and ordinary services start.
- `Conflicts=` and `Before=` **`shutdown.target`**: when the machine shuts down, every service is stopped, and stopped before the end.

`system.slice` is the cgroup every system service runs in, which *Transient units and resources* opens up, and `systemd-journald.socket` is the journal's socket, there because the service logs to it. Units of the early boot, such as `systemd-journald.service` itself, set `DefaultDependencies=no` and list their own.

## Wants: start it too, and do not care

Two units of your own show each setting at work. `db` is a database that takes three seconds to get ready, and says so with `systemd-notify`, as in *Unit files*. `app` wants it:

```sh runnable
sudo tee /usr/local/bin/slow-db > /dev/null <<'EOF'
#!/bin/sh
# a database that takes three seconds to get ready
sleep 3
systemd-notify --ready
exec sleep infinity
EOF
sudo chmod +x /usr/local/bin/slow-db
sudo tee /etc/systemd/system/db.service > /dev/null <<'EOF'
[Unit]
Description=Database

[Service]
Type=notify
NotifyAccess=all
ExecStart=/usr/local/bin/slow-db
EOF
sudo tee /etc/systemd/system/app.service > /dev/null <<'EOF'
[Unit]
Description=App
Wants=db.service

[Service]
Type=exec
ExecStart=/bin/sleep infinity
EOF
sudo systemctl daemon-reload
```

Start app alone, and ask at once how both are, and what systemd still has to do:

```console runnable
$ sudo systemctl start app; systemctl is-active app db; systemctl list-jobs
active
activating
JOB UNIT       TYPE  STATE
395 db.service start running

1 jobs listed.
```

`Wants=` pulled db in: systemd started it, though nobody asked for db. With no ordering, it started app at the same moment, and `start` returned as soon as app was up, while db was still getting ready. Each start or stop systemd has to carry out is a **job**, and **`systemctl list-jobs`** shows the ones not yet done: db's start, `running`. Three seconds later it is done:

```console runnable
$ sleep 3; systemctl is-active db; systemctl list-jobs
active
No jobs running.
```

## After: wait for it

Stop both, and give app the ordering line next to its `Wants=`. The `--no-block` option makes `systemctl start` return at once, before its job is done, so the queue can be seen:

```console runnable
$ sudo systemctl stop app db

$ sudo sed -i '/^Wants=/a After=db.service' /etc/systemd/system/app.service

$ sudo systemctl daemon-reload

$ sudo systemctl start --no-block app; systemctl list-jobs; systemctl is-active app db
JOB UNIT        TYPE  STATE
398 app.service start waiting
455 db.service  start running

2 jobs listed.
inactive
activating
```

Two jobs now. db's start is `running`, and app's is **`waiting`**: it waits for the jobs of the units it is ordered after. app is not even started yet. When db is ready, app starts:

```console runnable
$ sleep 4; systemctl is-active app db
active
active
```

Without `--no-block`, `systemctl start app` would have taken the three seconds itself. `Wants=` does not care about db after the start either. Stop db, and app goes on:

```console runnable
$ sudo systemctl stop db; systemctl is-active app db
active
inactive
```

And `After=` alone pulls nothing in. A third unit, ordered after db and nothing more:

```sh runnable
printf '%s\n' '[Unit]' 'Description=Report' 'After=db.service' '[Service]' 'ExecStart=/bin/sleep infinity' | sudo tee /etc/systemd/system/report.service > /dev/null
sudo systemctl daemon-reload
```

```console runnable
$ sudo systemctl start report; systemctl is-active report db
active
inactive
```

report started at once, and db stayed stopped. `After=db.service` only means: if db starts in the same go, wait for it.

## Requires and BindsTo: share its fate

**`Requires=`** is the strong form of `Wants=`: if db fails to start, app's start fails too, and if db is stopped or restarted, app is stopped or restarted with it. Change app's line, and stop db again:

```console runnable
$ sudo sed -i 's/^Wants=/Requires=/' /etc/systemd/system/app.service

$ sudo systemctl daemon-reload

$ sudo systemctl start app

$ sudo systemctl stop db; systemctl is-active app db
inactive
inactive

$ sudo journalctl -u app -n 3 --no-pager
Oct 29 14:50:47 lab1 systemd[1]: Stopping app.service - App...
Oct 29 14:50:47 lab1 systemd[1]: app.service: Deactivated successfully.
Oct 29 14:50:47 lab1 systemd[1]: Stopped app.service - App.
```

Stopping db stopped app first, though nobody stopped app. `Requires=` follows what is done to db, its jobs. It does not follow db ending by itself. Start app again, and kill db's process, which ends it cleanly, as a program that exits does:

```console runnable
$ sudo systemctl start app

$ sudo kill $(systemctl show -p MainPID --value db); sleep 1; systemctl is-active app db
active
inactive
```

db is gone, and app runs on without it. **`BindsTo=`** follows the state too: when db stops for any reason, app is stopped:

```console runnable
$ sudo sed -i 's/^Requires=/BindsTo=/' /etc/systemd/system/app.service

$ sudo systemctl daemon-reload

$ sudo systemctl start app

$ sudo kill $(systemctl show -p MainPID --value db); sleep 1; systemctl is-active app db
inactive
inactive
```

`BindsTo=` is what a service that cannot work without a device uses: when the disk is unplugged and its unit stops, the service stops. Now break db, so that its start fails:

```console runnable
$ sudo sed -i 's|^ExecStart=.*|ExecStart=/usr/local/bin/no-such-db|' /etc/systemd/system/db.service

$ sudo systemctl daemon-reload

$ sudo systemctl start app
A dependency job for app.service failed. See 'journalctl -xe' for details.

$ sudo journalctl -u app -n 2 --no-pager
Oct 29 14:50:57 lab1 systemd[1]: Dependency failed for app.service - App.
Oct 29 14:50:57 lab1 systemd[1]: app.service: Job app.service/start failed with result 'dependency'.
```

app was never started: its job ended with the result **`dependency`**, because db's job failed. The same start with `Wants=`:

```console runnable
$ sudo sed -i 's/^BindsTo=/Wants=/' /etc/systemd/system/app.service

$ sudo systemctl daemon-reload

$ sudo systemctl start app; echo "status $?"; systemctl is-active app db
status 0
active
failed
```

app runs, and db is `failed`. That is why `Wants=` is what most units use: one unit that fails does not take down the ones that only wanted it. The other settings of the kind, all in `[Unit]`:

- **`Requisite=`**: db must be active already. systemd does not start it, and app's start fails at once if it is not.
- **`PartOf=`**: stop and restart of db reach app, one way, and nothing else does. A start of db does not start app.
- **`Conflicts=`**: the two never run together. Starting one stops the other, as every service's `Conflicts=shutdown.target` stops it at shutdown.
- **`Upholds=`**: while app is active, start db again whenever it is not running.
- **`OnFailure=`**: a unit to start when app fails, such as one that sends a mail.

## Reading the graph

**`systemctl list-dependencies`** draws a unit's requirements as a tree, with a dot for each unit's state. It opens up targets, and lists other units without what they pull in:

```console runnable
$ systemctl list-dependencies app | head -n 5
app.service
× ├─db.service
● ├─system.slice
● └─sysinit.target
●   ├─dev-hugepages.mount
```

db, `×`, failed; `system.slice` and `sysinit.target` from the default dependencies, and below `sysinit.target`, the long list it pulls in. `--reverse` turns the tree over: the units that pull db in.

```console runnable
$ systemctl list-dependencies --reverse db
db.service
● └─app.service
```

Both directions know only the units systemd has loaded: a unit that is stopped and unloaded, such as cron in the lab machine, shows nothing that pulls it in. **`systemd-analyze dot`** prints the graph in Graphviz's language, an arrow per dependency, coloured by kind, with the key on its standard error:

```console runnable
$ systemd-analyze dot app.service
digraph systemd {
	"shutdown.target"->"app.service" [color="green"];
	"app.service"->"basic.target" [color="green"];
	"app.service"->"db.service" [color="green"];
	"app.service"->"sysinit.target" [color="green"];
	"app.service"->"systemd-journald.socket" [color="green"];
	"app.service"->"system.slice" [color="green"];
	"app.service"->"sysinit.target" [color="black"];
	"app.service"->"system.slice" [color="black"];
	"app.service"->"db.service" [color="grey66"];
	"app.service"->"shutdown.target" [color="red"];
}
   Color legend: black     = Requires
                 dark blue = Requisite
                 gold      = BindsTo
                 dark grey = Wants
                 red       = Conflicts
                 green     = After
-- You probably want to process this output with graphviz' dot tool.
-- Try a shell pipeline like 'systemd-analyze dot | dot -Tsvg > systemd.svg'!
```

Each line is an arrow from the unit to one it names: green the `After=` lines, among them the one from `shutdown.target`, which comes after app; black `Requires=`, `grey66`, the key's dark grey, `Wants=`, and red `Conflicts=`. The two lines at the end are the command's own advice. The lab machine has no Graphviz. With it, `systemd-analyze dot app.service | dot -Tsvg > app.svg` draws the picture, which looks like this:

```figure unit-deps
app.service and the units it depends on. Wants= pulls db.service in and After= orders app after it; the default dependencies add Requires= and After= on sysinit.target and system.slice, After= on basic.target, and Conflicts= with shutdown.target, which is ordered after app.
```

## Where else dependencies come from

A unit file is not the only source. A link in a **`.wants`** folder is a `Wants=` line: `multi-user.target.wants/cron.service` makes multi-user.target want cron, the link `enable` makes from `WantedBy=` in `[Install]`. A `.requires` folder, from `RequiredBy=`, works the same for `Requires=`. multi-user.target's file has no `Wants=` at all:

```console runnable
$ systemctl show -p Wants --value multi-user.target
systemd-logind.service systemd-ask-password-wall.path systemd-user-sessions.service dbus.service systemd-networkd.service remote-fs.target getty.target

$ ls /usr/lib/systemd/system/multi-user.target.wants/ /etc/systemd/system/multi-user.target.wants/
/etc/systemd/system/multi-user.target.wants/:
remote-fs.target  systemd-networkd.service

/usr/lib/systemd/system/multi-user.target.wants/:
dbus.service  getty.target  systemd-ask-password-wall.path  systemd-logind.service  systemd-user-sessions.service
```

Packages put links in `/usr/lib`, and `enable` puts them in `/etc`. Each link is one of the wants. **`systemctl add-wants`** makes such a link for a unit with no `[Install]` section:

```console runnable
$ sudo systemctl add-wants multi-user.target app.service
Created symlink '/etc/systemd/system/multi-user.target.wants/app.service' → '/etc/systemd/system/app.service'.

$ systemctl show -p WantedBy --value app
multi-user.target
```

app now starts at every boot. `add-requires` makes a `.requires` link the same way. `systemctl disable app` would not remove this link: there is no `[Install]` to say where to look. `rm` it, and reload.

## Targets

multi-user.target is a **target**: a unit that runs no program. It groups units, by what it wants and requires, and marks a point the boot reaches:

```console runnable
$ systemctl cat multi-user.target
# /usr/lib/systemd/system/multi-user.target
#  SPDX-License-Identifier: LGPL-2.1-or-later
#
#  This file is part of systemd.
#
#  systemd is free software; you can redistribute it and/or modify it
#  under the terms of the GNU Lesser General Public License as published by
#  the Free Software Foundation; either version 2.1 of the License, or
#  (at your option) any later version.

[Unit]
Description=Multi-User System
Documentation=man:systemd.special(7)
Requires=basic.target
Conflicts=rescue.service rescue.target
After=basic.target rescue.service rescue.target
AllowIsolate=yes
```

After the licence comment, a target's whole file: what it requires, what it conflicts with and comes after, and **`AllowIsolate=yes`**, which the next section uses. The targets active now:

```console runnable
$ systemctl list-units --type=target
  UNIT                LOAD   ACTIVE SUB    DESCRIPTION
  basic.target        loaded active active Basic System
  getty.target        loaded active active Login Prompts
  graphical.target    loaded active active Graphical Interface
  imports.target      loaded active active Image Downloads
  local-fs-pre.target loaded active active Preparation for Local File Systems
  local-fs.target     loaded active active Local File Systems
  multi-user.target   loaded active active Multi-User System
  network.target      loaded active active Network
  paths.target        loaded active active Path Units
  remote-fs.target    loaded active active Remote File Systems
  slices.target       loaded active active Slice Units
  sockets.target      loaded active active Socket Units
  ssh-access.target   loaded active active SSH Access Available
  swap.target         loaded active active Swaps
  sysinit.target      loaded active active System Initialization
  timers.target       loaded active active Timer Units

Legend: LOAD   → Reflects whether the unit definition was properly loaded.
        ACTIVE → The high-level unit activation state, i.e. generalization of SUB.
        SUB    → The low-level unit activation state, values depend on unit type.

16 loaded units listed. Pass --all to see loaded but inactive units, too.
To show all installed unit files use 'systemctl list-unit-files'.
```

Some are points in the boot, and `bootup(7)` draws them in order: `local-fs.target` and `swap.target` lead to **`sysinit.target`**; `sockets.target`, `timers.target` and `paths.target` lead to **`basic.target`**; then **`multi-user.target`**, the services of a working system, then **`graphical.target`**, which adds a graphical login. The rest are groups other units order themselves by, such as `network.target`, which `notes-web` used in *Unit files*. `graphical.target` is active in the lab machine, which has no screen: it is the target the boot aims at, the **default target**:

```console runnable
$ systemctl get-default
graphical.target

$ ls -l /usr/lib/systemd/system/default.target
lrwxrwxrwx 1 root root 16 Jul 27 20:44 /usr/lib/systemd/system/default.target -> graphical.target
```

`default.target` is a link to the target the boot starts. **`systemctl set-default`** makes a new link in `/etc`, which wins over the one in `/usr/lib`:

```console runnable
$ sudo systemctl set-default multi-user.target
Created symlink '/etc/systemd/system/default.target' → '/usr/lib/systemd/system/multi-user.target'.

$ systemctl get-default
multi-user.target
```

The next boot stops at multi-user.target: a server with no screen needs no more. For one boot alone, the kernel command line can say `systemd.unit=multi-user.target`, which *Boot and recovery* shows from the boot menu.

## Runlevels and isolate

Before systemd, SysV init had **runlevels**, numbered states of the machine, and systemd maps them to targets:

| Runlevel | Target | What it was |
|---|---|---|
| 0 | `poweroff.target` | halt and power off |
| 1, `S` | `rescue.target` | one user, root, for repairs |
| 2, 3, 4 | `multi-user.target` | many users, no graphical login; 3 on most distributions |
| 5 | `graphical.target` | many users, with a graphical login |
| 6 | `reboot.target` | reboot |

Older systemd shipped `runlevel3.target` and the rest as links to these targets, the `runlevel` command printed the last and the current runlevel, and `telinit 3` or `init 3` changed it. systemd 258 removed all of them, and Ubuntu 26.04 has systemd 259:

```console runnable
$ ls /usr/lib/systemd/system/runlevel*.target
ls: cannot access '/usr/lib/systemd/system/runlevel*.target': No such file or directory

$ type runlevel telinit
bash: type: runlevel: not found
bash: type: telinit: not found
```

The numbers still matter: older systems and documentation, and the LPIC exams, use them. On this machine, use targets. What `telinit 3` did is now **`systemctl isolate multi-user.target`**: start the target and what it pulls in, and stop every unit it does not pull in. Only targets with `AllowIsolate=yes` can be isolated:

```console runnable
$ systemctl show -p Id,AllowIsolate multi-user.target sysinit.target
Id=multi-user.target
AllowIsolate=yes

Id=sysinit.target
AllowIsolate=no

$ sudo systemctl isolate sysinit.target
Failed to start sysinit.target: Operation refused, unit may not be isolated.
See system logs and 'systemctl status sysinit.target' for details.
```

Don't isolate here: the lab terminal runs in a unit no target pulls in, and isolating would stop it. On a machine with a screen, `systemctl isolate multi-user.target` stops the graphical login and keeps the rest. `isolate rescue.target`, or **`systemctl rescue`**, stops nearly everything, network and ssh with it, and leaves a root shell on the console: run over ssh, it cuts you off. *Boot and recovery* uses rescue and emergency mode, and `systemctl poweroff` and `reboot`, which start `poweroff.target` and `reboot.target`.

```console runnable
$ exit
logout
```

```mistakes
- **`Wants=` or `Requires=` with no `After=`.** Both start at once, and app may come up before db is ready to take its connections. Add `After=` next to the requirement.
- **`After=` alone, to start another unit.** It orders, and starts nothing. Add `Wants=` or `Requires=`.
- **`Requires=`, to stop a unit when the other one dies.** It follows jobs, stops and restarts, and not a unit ending by itself. `BindsTo=` follows the state.
- **`Requires=` where `Wants=` would do.** One failed dependency then fails the unit too, and its own dependents with it.
- **`systemctl disable` on a link that `add-wants` made.** With no `[Install]`, disable has nothing to go by. Remove the link by hand.
- **`isolate rescue.target` over ssh.** It stops the network and sshd; you are left with nothing to type into.
- **`telinit 3` and `runlevel` on a systemd 258 or newer.** They are gone. `systemctl isolate multi-user.target` and `systemctl get-default`.
```

```quiz
id: dg-after-alone
question: "`report.service` has `After=db.service`, and nothing else names db. db is stopped. What does `systemctl start report` do?"
options:
  - text: "Starts report at once, and leaves db stopped"
    correct: true
  - "Starts db, waits for it, then starts report"
  - "Waits until something else starts db"
  - "Fails, since db is not running"
explanation: "`After=` orders two units that start in the same go. It pulls nothing in: `Wants=` or `Requires=` would."
```

```quiz
id: dg-no-after
question: "`app.service` has `Requires=db.service` and no `After=`. db takes ten seconds to get ready. When does `systemctl start app` return?"
options:
  - text: "As soon as app is started, while db is still getting ready"
    correct: true
  - "After ten seconds, once db is ready"
  - "Never: app waits until db is stopped"
  - "At once, without starting db"
explanation: "With no ordering, systemd starts both at the same moment. `Requires=` pulls db in, and `After=db.service` would make app wait for it."
```

```quiz
id: dg-wants-fail
question: "`app.service` has `Wants=db.service` and `After=db.service`, and db's program is missing. What does `systemctl start app` leave?"
options:
  - text: "app active and db failed"
    correct: true
  - "Both failed, with the result `dependency` for app"
  - "app waiting, until db starts"
  - "Neither started: systemd checks the whole tree first"
explanation: "`Wants=` does not care whether db starts. With `Requires=` or `BindsTo=`, app's job would fail with the result `dependency`."
```

```quiz
id: dg-exit
question: "`app.service` has `Requires=db.service` and `After=db.service`, and both run. db's program exits by itself. What happens to app?"
options:
  - text: "Nothing: it runs on, since `Requires=` follows jobs on db, not db ending by itself"
    correct: true
  - "It is stopped, since it requires db"
  - "It is restarted, and db with it"
  - "It fails, with the result `dependency`"
explanation: "`systemctl stop db` or `restart db` would reach app. A unit that ends by itself is not a job; `BindsTo=` stops app when db stops for any reason."
```

```quiz
id: dg-runlevel
question: "An old guide says to switch a server to runlevel 3. What is that on a systemd machine?"
options:
  - text: "`systemctl isolate multi-user.target`"
    correct: true
  - "`systemctl isolate graphical.target`"
  - "`systemctl isolate rescue.target`"
  - "`telinit 3`, which systemd still has"
explanation: "Runlevels 2, 3 and 4 map to `multi-user.target`, 5 to `graphical.target`, 1 to `rescue.target`. systemd 258 removed `telinit`, `runlevel` and the `runlevelN.target` links."
```

```quiz
id: dg-isolate
question: "`systemctl isolate sysinit.target` answers `Operation refused, unit may not be isolated`. Why?"
options:
  - text: "sysinit.target does not have `AllowIsolate=yes`, which isolate needs"
    correct: true
  - "Isolate needs `sudo`, and the refusal is about rights"
  - "sysinit.target is active already, so there is nothing to do"
  - "Only `multi-user.target` and `graphical.target` can be isolated"
explanation: "isolate stops every unit the target does not pull in, so only targets meant to be a whole state of the machine allow it: multi-user, graphical, rescue, emergency and a few more."
```

```task
id: dg-order
title: The web server needs its cache
goal: |
  On the lab machine, `web.service` serves pages from what `cache.service` holds, and cache takes three seconds to get ready. Change web so that starting it starts cache too, and waits until cache is ready, and so that stopping cache stops web.
setup: |
  lab stop
  lab run "printf '%s\n' '#!/bin/sh' 'sleep 3' 'systemd-notify --ready' 'exec sleep infinity' > /usr/local/bin/slow-cache && chmod +x /usr/local/bin/slow-cache && printf '%s\n' '[Unit]' 'Description=Page cache' '' '[Service]' 'Type=notify' 'NotifyAccess=all' 'ExecStart=/usr/local/bin/slow-cache' > /etc/systemd/system/cache.service && printf '%s\n' '[Unit]' 'Description=Web server' '' '[Service]' 'Type=exec' 'ExecStart=/bin/sleep infinity' > /etc/systemd/system/web.service && systemctl daemon-reload" > /dev/null 2>&1
hints:
  - 'Two separate things: a requirement, which pulls cache in, and an ordering, which makes web wait.'
  - '`Wants=` does not stop web when cache stops. `Requires=` does.'
  - 'Both lines go in `[Unit]` of `/etc/systemd/system/web.service`, and `sudo systemctl daemon-reload` after.'
checks:
  - name: starting web starts cache, and returns once cache is ready
    run: |
      lab run 'systemctl stop web cache; systemctl start web; systemctl is-active web cache'
    expect: |
      active
      active
  - name: stopping cache stops web
    run: |
      lab run 'systemctl start web; systemctl stop cache; systemctl is-active web'
    expect: inactive
solution: |
  lab run "printf '%s\n' '[Unit]' 'Description=Web server' 'Requires=cache.service' 'After=cache.service' '' '[Service]' 'Type=exec' 'ExecStart=/bin/sleep infinity' > /etc/systemd/system/web.service"
  lab run 'systemctl daemon-reload'
```

```task
id: dg-boot
title: A server with no screen
goal: |
  The lab machine boots to `graphical.target`, and `kiosk.service` is enabled to start with it. The machine has no screen. Make it boot to `multi-user.target` instead, and make kiosk still start at boot, as part of `multi-user.target`.
setup: |
  lab stop
  lab run "printf '%s\n' '[Unit]' 'Description=Kiosk' '' '[Service]' 'Type=exec' 'ExecStart=/bin/sleep infinity' '' '[Install]' 'WantedBy=graphical.target' > /etc/systemd/system/kiosk.service && systemctl daemon-reload && systemctl enable kiosk" > /dev/null 2>&1
hints:
  - '`systemctl get-default` says where the boot goes; `set-default` changes it.'
  - '`WantedBy=` in kiosk''s `[Install]` says which `.wants` folder `enable` puts the link in.'
  - 'After changing `[Install]`, `sudo systemctl reenable kiosk` removes the old link and makes the new one.'
checks:
  - name: the machine boots to multi-user.target
    run: |
      lab run 'systemctl get-default'
    expect: multi-user.target
  - name: multi-user.target wants kiosk
    run: |
      lab run 'systemctl daemon-reload; if systemctl show -p Wants --value multi-user.target | tr " " "\n" | grep -qx kiosk.service; then echo "multi-user.target wants kiosk"; else echo "multi-user.target does not want kiosk"; fi'
    expect: multi-user.target wants kiosk
solution: |
  lab run 'systemctl set-default multi-user.target'
  lab run "sed -i 's/^WantedBy=graphical.target/WantedBy=multi-user.target/' /etc/systemd/system/kiosk.service"
  lab run 'systemctl daemon-reload && systemctl reenable kiosk'
```

```task
id: dg-chain
title: The shop will not open
goal: |
  On the lab machine, `systemctl start shop` fails. Find out why, and fix it so that shop starts. shop must still need stock: when stock is stopped, shop must stop with it.
setup: |
  lab stop
  lab run "mkdir -p /opt/stock/bin && printf '%s\n' '#!/bin/sh' 'exec sleep infinity' > /opt/stock/bin/stockd && chmod +x /opt/stock/bin/stockd && printf '%s\n' '[Unit]' 'Description=Stock keeper' '' '[Service]' 'Type=exec' 'ExecStart=/usr/local/bin/stockd' > /etc/systemd/system/stock.service && printf '%s\n' '[Unit]' 'Description=Shop' 'Requires=stock.service' 'After=stock.service' '' '[Service]' 'Type=exec' 'ExecStart=/bin/sleep infinity' > /etc/systemd/system/shop.service && systemctl daemon-reload; systemctl start shop; true" > /dev/null 2>&1
hints:
  - '`systemctl status shop` and `sudo journalctl -u shop` say whose fault it is. `systemctl list-dependencies shop` marks the unit that failed.'
  - '`systemctl status stock` gives the exit status, and what it means: a program that is not where the unit says.'
  - 'stock''s program is in `/opt/stock/bin`. Fix stock''s `ExecStart=`, then `sudo systemctl daemon-reload`.'
checks:
  - name: shop and stock run
    run: |
      lab run 'systemctl start shop; systemctl is-active shop stock'
    expect: |
      active
      active
  - name: shop still stops with stock
    run: |
      lab run 'systemctl start shop; if ! systemctl is-active -q shop; then echo "shop is not running"; else systemctl stop stock; systemctl is-active shop; fi'
    expect: inactive
solution: |
  lab run 'systemctl status shop stock' || true
  lab run "sed -i 's|^ExecStart=.*|ExecStart=/opt/stock/bin/stockd|' /etc/systemd/system/stock.service"
  lab run 'systemctl daemon-reload'
```
