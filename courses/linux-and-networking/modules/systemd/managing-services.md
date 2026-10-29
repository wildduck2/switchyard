---
id: managing-services
title: Managing services
summary: "Run services by hand. Read systemctl status line by line, start, stop, restart and reload a service and tell restart from reload by its main PID, enable and disable it for the next boot and do both at once with --now, mask it so nothing can start it, watch systemd restart a service that crashed, and find why one failed from its status, its journal and its own test of its configuration."
minutes: 45
objectives:
  - Read every line of `systemctl status`, for a stopped, a running and a failed service, and say why `sudo` shows more of it
  - Start, stop, restart and reload a service, tell `restart` from `reload` by the main PID, and use `reload-or-restart` and `try-restart`
  - Make a service start at boot or not with `enable` and `disable`, and do it now as well with `--now`, and say what the links and the SysV line in their output are
  - Stop anything from starting a service with `mask`, and undo it with `unmask`
  - Watch `Restart=` bring back a service that was killed, find why a service failed with `status` and `journalctl -u`, and clear it with `reset-failed`
sources:
  - title: "systemctl(1)"
    url: https://man7.org/linux/man-pages/man1/systemctl.1.html
  - title: "systemd.service(5)"
    url: https://man7.org/linux/man-pages/man5/systemd.service.5.html
  - title: "systemd.unit(5)"
    url: https://man7.org/linux/man-pages/man5/systemd.unit.5.html
  - title: "sshd(8)"
    url: https://manpages.debian.org/unstable/openssh-server/sshd.8.en.html
  - title: "service(8)"
    url: https://manpages.debian.org/unstable/init-system-helpers/service.8.en.html
  - title: "LPIC-1 objective 101.3: Change runlevels / boot targets and shutdown or reboot system"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "Arch Linux wiki: systemd"
    url: https://wiki.archlinux.org/title/Systemd
    kind: guide
    note: "The most complete practical guide to systemd: managing units, writing them, targets, timers, the journal, and a long list of problems and their fixes."
  - title: "Fedora: Understanding and administering systemd"
    url: https://docs.fedoraproject.org/en-US/quick-docs/systemd-understanding-and-administering/
    kind: docs
    note: "Fedora's own introduction, with a table that maps each old SysV command to the systemctl one."
  - title: "Debian wiki: systemd"
    url: https://wiki.debian.org/systemd
    kind: docs
    note: "systemd as Debian and Ubuntu ship it: the SysV scripts it still runs, and how packages enable their services."
---

## A service's status

A **service** is a program systemd starts, watches and stops for you. The lab machine has cron installed, the program that runs jobs on a schedule, and it is not running. **`systemctl status`** tells all of that:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ mkdir -p ~/lab/systemd/managing-services; cd ~/lab/systemd/managing-services

$ systemctl status cron
○ cron.service - Regular background program processing daemon
     Loaded: loaded (/usr/lib/systemd/system/cron.service; disabled; preset: enabled)
     Active: inactive (dead)
       Docs: man:cron(8)
```

Line by line:

- **`○ cron.service - Regular background program processing daemon`**: the dot is the state at a glance, `○` for inactive, `●` for active, `×` for failed, and the text after the name is the unit's `Description=`. `cron` became `cron.service`.
- **`Loaded:`** says systemd read the unit, from `/usr/lib/systemd/system/cron.service`, that its unit file state is `disabled`, and that the preset would have it `enabled`.
- **`Active:`** is ACTIVE and SUB, `inactive (dead)`: nothing runs.
- **`Docs:`** names the manual page, `cron(8)`.

**`systemctl start`** starts it. Changing what runs needs root:

```console runnable
$ sudo systemctl start cron

$ systemctl status cron
● cron.service - Regular background program processing daemon
     Loaded: loaded (/usr/lib/systemd/system/cron.service; disabled; preset: enabled)
     Active: active (running) since Thu 2026-10-29 14:31:12 UTC; 155ms ago
 Invocation: 3ddf09842630408c9b1d244f486987cc
       Docs: man:cron(8)
   Main PID: 145 (cron)
      Tasks: 1 (limit: 2364)
     Memory: 392K (peak: 1.9M)
        CPU: 4ms
     CGroup: /system.slice/cron.service
             └─145 /usr/sbin/cron -f -P
```

Now the dot is `●`, and there are more lines:

- **`Active: active (running) since`** a time, and how long ago.
- **`Invocation:`** an ID for this run of the unit. The journal tags each log line with it, so the lines of one run can be picked out.
- **`Main PID:`** the process systemd watches: when it exits, systemd treats the service as stopped. `(cron)` is its name.
- **`Tasks:`** how many processes and threads run in the unit, and the most it may have.
- **`Memory:`** and **`CPU:`** the memory the unit's processes use now, and in brackets the most they have used, then the CPU time they used since the start, all counted by its cgroup.
- **`CGroup:`** the unit's cgroup and every process in it, as a tree. Here there is one, `cron -f -P`: `-f` keeps cron in the foreground, so its process is the one systemd started, and `-P` keeps the `PATH` systemd gave it.

The last lines of a status are the unit's lines from the journal, and learner may not read the system's journal. `sudo` shows them:

```console runnable
$ sudo systemctl status cron
● cron.service - Regular background program processing daemon
     Loaded: loaded (/usr/lib/systemd/system/cron.service; disabled; preset: enabled)
     Active: active (running) since Thu 2026-10-29 14:31:12 UTC; 323ms ago
 Invocation: 3ddf09842630408c9b1d244f486987cc
       Docs: man:cron(8)
   Main PID: 145 (cron)
      Tasks: 1 (limit: 2364)
     Memory: 392K (peak: 1.9M)
        CPU: 4ms
     CGroup: /system.slice/cron.service
             └─145 /usr/sbin/cron -f -P

Oct 29 14:31:12 lab1 systemd[1]: Started cron.service - Regular background program processing daemon.
Oct 29 14:31:12 lab1 (cron)[145]: cron.service: Referenced but unset environment variable evaluates to an empty string: EXTRA_OPTS
Oct 29 14:31:12 lab1 cron[145]: (CRON) INFO (pidfile fd = 3)
Oct 29 14:31:12 lab1 cron[145]: (CRON) INFO (Running @reboot jobs)
```

`Started cron.service` is systemd's line. The line from `(cron)` warns that `$EXTRA_OPTS` in `ExecStart=` is set nowhere: the unit reads it from `/etc/default/cron`, where it is commented out, so it adds nothing. Then cron's own lines, from its process: it holds its PID file open, and ran its `@reboot` jobs, the jobs crontabs mark to run once at start. *Logs* reads the journal in full; `status` shows the last ten lines.

**`systemctl stop`** stops it, by sending the main process `SIGTERM`, and `SIGKILL` if it is still there 90 seconds later:

```console runnable
$ sudo systemctl stop cron

$ sudo systemctl status cron
○ cron.service - Regular background program processing daemon
     Loaded: loaded (/usr/lib/systemd/system/cron.service; disabled; preset: enabled)
     Active: inactive (dead)
       Docs: man:cron(8)

Oct 29 14:31:12 lab1 systemd[1]: Started cron.service - Regular background program processing daemon.
Oct 29 14:31:12 lab1 (cron)[145]: cron.service: Referenced but unset environment variable evaluates to an empty string: EXTRA_OPTS
Oct 29 14:31:12 lab1 cron[145]: (CRON) INFO (pidfile fd = 3)
Oct 29 14:31:12 lab1 cron[145]: (CRON) INFO (Running @reboot jobs)
Oct 29 14:31:13 lab1 systemd[1]: Stopping cron.service - Regular background program processing daemon...
Oct 29 14:31:13 lab1 systemd[1]: cron.service: Deactivated successfully.
Oct 29 14:31:13 lab1 systemd[1]: Stopped cron.service - Regular background program processing daemon.
```

The dot is `○` again, the lines about processes are gone with them, and the journal has the stop: `Stopping`, `Deactivated successfully`, `Stopped`. `systemctl status` with no unit sums up the whole machine instead:

```console runnable
$ systemctl status | head -n 7
● lab1
    State: running
    Units: 188 loaded (incl. loaded aliases)
     Jobs: 0 queued
   Failed: 0 units
    Since: Thu 2026-10-29 14:31:10 UTC; 3s ago
  systemd: 259.5-0ubuntu3.4
```

The machine's name, `lab1`, then `State: running`, which is `is-system-running`. `Units:` counts every unit loaded, 188, and counts a unit's second names, its aliases, as units too. Then the jobs waiting, the units failed, when systemd started, and its version; below them, cut off here, comes the whole cgroup tree.

## Restart and reload

**`restart`** stops the service and starts it again, a new process with a new PID. **`reload`** asks the running program to read its configuration again, and keeps the process. The program has to support it, and the unit says how in `ExecReload=`. The ssh server does:

```console runnable
$ grep -E '^Exec' /usr/lib/systemd/system/ssh.service
ExecStartPre=/usr/sbin/sshd -t
ExecStart=/usr/sbin/sshd -D $SSHD_OPTS
ExecReload=/usr/sbin/sshd -t
ExecReload=/bin/kill -HUP $MAINPID

$ sudo systemctl start ssh

$ systemctl show -p MainPID ssh
MainPID=238
```

Before reloading, `sshd -t` tests the configuration, and a broken one stops the reload there. Then `kill -HUP $MAINPID` sends `SIGHUP` to the main process, which sshd takes as the signal to read its configuration again. The same before the start: `ExecStartPre=` runs `sshd -t` first. Reload, then restart, and watch the PID:

```console runnable
$ sudo systemctl reload ssh

$ systemctl show -p MainPID ssh
MainPID=238

$ sudo systemctl restart ssh

$ systemctl show -p MainPID ssh
MainPID=299
```

The reload kept the PID, so the connections sshd held stayed open; the restart made a new process. cron has no `ExecReload=`, and systemd refuses:

```console runnable
$ sudo systemctl reload cron
Failed to reload cron.service: Job type reload is not applicable for unit cron.service.
```

Two commands choose for you. **`reload-or-restart`** reloads a service that can, and restarts one that cannot. **`try-restart`** restarts a service only if it is running, which suits a script that changed a file the service reads and should not start it if someone stopped it:

```console runnable
$ sudo systemctl reload-or-restart cron

$ systemctl is-active cron
active

$ sudo systemctl try-restart atd

$ systemctl is-active atd
inactive
```

cron could not reload, so it restarted, and since it was stopped, that started it. atd was stopped, and `try-restart` left it stopped.

## Enable and disable

`start` runs a service now, and the next boot does not know. **`systemctl enable`** makes it start at every boot:

```console runnable
$ sudo systemctl enable cron
Synchronizing state of cron.service with SysV service script with /usr/lib/systemd/systemd-sysv-install.
Executing: /usr/lib/systemd/systemd-sysv-install enable cron
Created symlink '/etc/systemd/system/multi-user.target.wants/cron.service' → '/usr/lib/systemd/system/cron.service'.
```

Three lines. The last is the work: a link, in the folder of the target that `WantedBy=` names in the unit's `[Install]` section, to the unit file. The first two are for **SysV init**, the system before systemd, whose services were scripts in `/etc/init.d` that links in `/etc/rc0.d` to `/etc/rc6.d` started and stopped. Ubuntu still ships the scripts, and `systemd-sysv-install` keeps their links in step, for a system that runs without systemd. The link:

```console runnable
$ ls -l /etc/systemd/system/multi-user.target.wants/
total 0
lrwxrwxrwx 1 root root 36 Oct 29 14:31 cron.service -> /usr/lib/systemd/system/cron.service
lrwxrwxrwx 1 root root 40 Oct 29 12:14 remote-fs.target -> /usr/lib/systemd/system/remote-fs.target
lrwxrwxrwx 1 root root 48 Oct 29 14:31 systemd-networkd.service -> /usr/lib/systemd/system/systemd-networkd.service

$ systemctl is-enabled cron
enabled
```

When `multi-user.target` starts at boot, it starts everything in its `.wants` folder. Enabling did not start or stop anything, and `disable` does not either: it removes the link. **`--now`** does both jobs, the link and the start or stop:

```console runnable
$ sudo systemctl disable --now cron
Synchronizing state of cron.service with SysV service script with /usr/lib/systemd/systemd-sysv-install.
Executing: /usr/lib/systemd/systemd-sysv-install disable cron
Removed '/etc/systemd/system/multi-user.target.wants/cron.service'.

$ systemctl is-enabled cron; systemctl is-active cron
disabled
inactive

$ sudo systemctl enable --now atd
Synchronizing state of atd.service with SysV service script with /usr/lib/systemd/systemd-sysv-install.
Executing: /usr/lib/systemd/systemd-sysv-install enable atd
Created symlink '/etc/systemd/system/multi-user.target.wants/atd.service' → '/usr/lib/systemd/system/atd.service'.

$ systemctl is-enabled atd; systemctl is-active atd
enabled
active
```

**`service`**, the SysV command, still works and passes the work to systemctl, so old guides and scripts run unchanged:

```console runnable
$ service atd status | head -n 3
● atd.service - Deferred execution scheduler
     Loaded: loaded (/usr/lib/systemd/system/atd.service; enabled; preset: enabled)
     Active: active (running) since Thu 2026-10-29 14:31:16 UTC; 230ms ago
```

## Mask

A disabled service can still start: by hand, or because another unit or a socket asks for it. **`mask`** stops all of that, by putting a link to `/dev/null` in `/etc/systemd/system`, where it wins over the file in `/usr/lib`. With `--now` it stops the service too:

```console runnable
$ sudo systemctl mask --now atd
Created symlink '/etc/systemd/system/atd.service' → '/dev/null'.

$ ls -l /etc/systemd/system/atd.service
lrwxrwxrwx 1 root root 9 Oct 29 14:31 /etc/systemd/system/atd.service -> /dev/null

$ sudo systemctl start atd
Failed to start atd.service: Unit atd.service is masked.

$ systemctl is-enabled atd
masked
```

**`unmask`** removes the link, and leaves the service as it was before, here enabled and stopped:

```console runnable
$ sudo systemctl unmask atd
Removed '/etc/systemd/system/atd.service'.

$ systemctl is-enabled atd; systemctl is-active atd
enabled
inactive
```

Mask a service that must never run on this machine, such as a second firewall that would fight the first.

## When a service dies

cron's unit says `Restart=on-failure`: if its program dies, systemd starts it again. Kill it with `SIGKILL`, which no program can catch:

```console runnable
$ sudo systemctl start cron

$ systemctl show -p MainPID,NRestarts cron
MainPID=884
NRestarts=0

$ sudo kill -9 $(systemctl show -p MainPID --value cron); sleep 1

$ systemctl show -p MainPID,NRestarts cron
MainPID=912
NRestarts=1
```

`--value` prints the value alone, without `MainPID=`, for the shell to use, and `sleep 1` gives systemd time to act. A new PID, and `NRestarts=1`. The journal says what happened:

```console runnable
$ sudo journalctl -u cron -n 7 --no-pager
Oct 29 14:31:18 lab1 systemd[1]: cron.service: Main process exited, code=killed, status=9/KILL
Oct 29 14:31:18 lab1 systemd[1]: cron.service: Failed with result 'signal'.
Oct 29 14:31:18 lab1 systemd[1]: cron.service: Scheduled restart job, restart counter is at 1.
Oct 29 14:31:18 lab1 systemd[1]: Started cron.service - Regular background program processing daemon.
Oct 29 14:31:18 lab1 (cron)[912]: cron.service: Referenced but unset environment variable evaluates to an empty string: EXTRA_OPTS
Oct 29 14:31:18 lab1 cron[912]: (CRON) INFO (pidfile fd = 3)
Oct 29 14:31:18 lab1 cron[912]: (CRON) INFO (Skipping @reboot jobs -- not system startup)
```

**`journalctl -u UNIT`** prints the unit's lines from the journal, `-n 7` the last seven. The main process `exited, code=killed, status=9/KILL`, the unit `Failed with result 'signal'`, and 100 milliseconds later, the default `RestartSec=`, systemd scheduled the restart and counted it. The new cron skipped the `@reboot` jobs: it found the file it leaves in `/run` at its first start, and knew the machine had not just booted. `on-failure` means an exit status other than 0, a signal that kills, a timeout or a watchdog. A clean stop is not a failure: `SIGTERM`, the signal a program gets to stop, gives a clean exit, and cron stays down:

```console runnable
$ sudo kill $(systemctl show -p MainPID --value cron)

$ systemctl show -p ActiveState,Result,NRestarts cron
ActiveState=inactive
Result=success
NRestarts=0
```

`Result=success` and no restart. `NRestarts` went back to 0: a stop that was not a failure ends the count.

## When a service will not start

A typo in sshd's configuration, in a file in `sshd_config.d`, the folder of extra files the main `sshd_config` reads:

```console runnable
$ echo 'PermitRootLogn no' | sudo tee /etc/ssh/sshd_config.d/50-typo.conf
PermitRootLogn no

$ sudo systemctl restart ssh
Job for ssh.service failed because the control process exited with error code.
See "systemctl status ssh.service" and "journalctl -xeu ssh.service" for details.
```

systemctl waits for the job, so a start that fails says so, with the two commands to run next. A moment later, the status:

```console runnable
$ sleep 2; systemctl status ssh
× ssh.service - OpenBSD Secure Shell server
     Loaded: loaded (/usr/lib/systemd/system/ssh.service; disabled; preset: enabled)
     Active: failed (Result: exit-code) since Thu 2026-10-29 14:31:21 UTC; 1s ago
   Duration: 5.679s
 Invocation: 2d44a470e285448492e3451261f37960
       Docs: man:sshd(8)
             man:sshd_config(5)
    Process: 1008 ExecStartPre=/usr/sbin/sshd -t (code=exited, status=255/EXCEPTION)
   Mem peak: 2.2M
        CPU: 4ms
```

`×` and `failed`, and `Result: exit-code`, the way the last try ended: `ExecStartPre=`'s test exited with `status=255/EXCEPTION`. `Duration:` is how long the unit was last active, the 5.7 seconds the sshd that the restart stopped had run. `Restart=on-failure` tried again, and again, while the status said `activating (auto-restart)`, a unit waiting for its next try. But a unit may start only five times in ten seconds, `StartLimitBurst=` and `StartLimitIntervalSec=`, and this lesson's start and two restarts count too: the sixth start was refused, and systemd stopped trying. The status does not say why sshd refused. Its journal does, and the last lines are systemd giving up:

```console runnable
$ sudo journalctl -u ssh -n 4 --no-pager
Oct 29 14:31:21 lab1 systemd[1]: ssh.service: Scheduled restart job, restart counter is at 3.
Oct 29 14:31:21 lab1 systemd[1]: ssh.service: Start request repeated too quickly.
Oct 29 14:31:21 lab1 systemd[1]: ssh.service: Failed with result 'exit-code'.
Oct 29 14:31:21 lab1 systemd[1]: Failed to start ssh.service - OpenBSD Secure Shell server.
```

`restart counter is at 3` was the third try after the failure, and `Start request repeated too quickly` is the start limit refusing it. sshd's own lines are further up, once for each try; `--grep` picks the lines that match a pattern:

```console runnable
$ sudo journalctl -u ssh --no-pager --grep 'Bad configuration'
Oct 29 14:31:20 lab1 sshd[992]: /etc/ssh/sshd_config.d/50-typo.conf: line 1: Bad configuration option: PermitRootLogn
Oct 29 14:31:20 lab1 sshd[1005]: /etc/ssh/sshd_config.d/50-typo.conf: line 1: Bad configuration option: PermitRootLogn
Oct 29 14:31:20 lab1 sshd[1008]: /etc/ssh/sshd_config.d/50-typo.conf: line 1: Bad configuration option: PermitRootLogn
```

sshd names the file, the line and the word: `Bad configuration option: PermitRootLogn`, three times, once for each start that ran. The program's own test says the same, without systemd:

```console runnable
$ sudo sshd -t
/etc/ssh/sshd_config.d/50-typo.conf: line 1: Bad configuration option: PermitRootLogn
/etc/ssh/sshd_config.d/50-typo.conf: terminating, 1 bad configuration options
```

Fix the file, here by spelling the option right, and test again:

```console runnable
$ echo 'PermitRootLogin no' | sudo tee /etc/ssh/sshd_config.d/50-typo.conf
PermitRootLogin no

$ sudo sshd -t
Missing privilege separation directory: /run/sshd
```

A new complaint, and a good sign. sshd read its files with no mistake this time, and went on to check the folder it runs its logins in, `/run/sshd`. The unit makes that folder, with `RuntimeDirectory=sshd`, when the service starts, and removes it when the service stops, and the failed starts removed it. With ssh running, `sshd -t` prints nothing for a good configuration, which is how `ExecReload=` uses it.

The unit stays `failed` until something clears it, and the start limit counts for ten seconds. **`reset-failed`** forgets the failure and the count, and the start works:

```console runnable
$ sudo systemctl reset-failed ssh

$ sudo systemctl start ssh

$ systemctl is-active ssh
active

$ sudo sshd -t
```

Test a configuration before restarting the service that reads it, and a typo costs nothing: most daemons have such a test, such as `nginx -t` and `apachectl configtest`.

```console runnable
$ exit
logout
```

```mistakes
- **`systemctl restart` after every change.** A restart drops the service's connections and work in progress. `reload` keeps the process where the unit has an `ExecReload=`, and `reload-or-restart` picks for you.
- **Thinking `enable` starts the service.** It makes it start at the next boot. `enable --now` starts it too, and `disable --now` stops it.
- **Thinking `disable` keeps a service from running.** A disabled service still starts by hand, or when another unit or a socket asks for it. `mask` stops all of them.
- **Reading `systemctl status` as learner and missing the log.** The journal lines need root, or the `adm` or `systemd-journal` group; `sudo systemctl status` shows them.
- **Starting again and again after `Start request repeated too quickly`.** The unit refuses until the interval passes. Find the cause in `journalctl -u UNIT`, fix it, then `systemctl reset-failed UNIT`.
- **Killing a service's process to stop it.** With `Restart=always` or after a crash systemd starts it again. `systemctl stop` stops it, and stays stopped.
```

```quiz
id: sv-status-dot
question: "`systemctl status myapp` begins `× myapp.service - My app`. What does the `×` say?"
options:
  - text: "The unit failed; its `Active:` line says how"
    correct: true
  - "The unit is masked"
  - "The unit is not installed"
  - "The unit is stopped, as any unit that is not running"
explanation: "`●` is active, `○` inactive, and `×` failed. A masked unit shows `○` and `Loaded: masked`; a missing one, `Unit myapp.service could not be found.`"
```

```quiz
id: sv-reload-pid
question: "`systemctl show -p MainPID nginx` says `MainPID=812` before `systemctl reload nginx`. What does it say after, and why?"
options:
  - text: "`MainPID=812`: a reload asks the running process to read its configuration, and keeps it"
    correct: true
  - "A new PID: every reload starts a new process"
  - "`MainPID=0`: the service is stopped during the reload"
  - "`MainPID=1`: systemd itself rereads the configuration"
explanation: "`ExecReload=` usually sends the main process a signal, such as `SIGHUP`. A `restart` stops the process and starts a new one."
```

```quiz
id: sv-enable-now
question: "A service is stopped and disabled. Which one command makes it run now and at every boot?"
options:
  - text: "`systemctl enable --now SERVICE`"
    correct: true
  - "`systemctl enable SERVICE`"
  - "`systemctl start SERVICE`"
  - "`systemctl unmask SERVICE`"
explanation: "`enable` only makes the link for the next boot, and `start` only runs it now. `--now` does both."
```

```quiz
id: sv-mask-link
question: "What does `systemctl mask atd` put on disk?"
options:
  - text: "A link from `/etc/systemd/system/atd.service` to `/dev/null`"
    correct: true
  - "A `.masked` copy of the unit file in `/usr/lib/systemd/system`"
  - "A line in `/etc/systemd/system.conf`"
  - "It removes the links in the `.wants` folders, as `disable` does"
explanation: "A unit file in `/etc/systemd/system` wins over the one in `/usr/lib/systemd/system`, and an empty one from `/dev/null` is a unit nothing can start. `unmask` removes the link."
```

```quiz
id: sv-term-restart
question: "A unit has `Restart=on-failure`. Its main process gets `SIGTERM` from someone's `kill` and exits. What does systemd do?"
options:
  - text: "Nothing: an exit on `SIGTERM` is a clean stop, so the unit stays inactive"
    correct: true
  - "Restarts it 100ms later"
  - "Restarts it five times, then marks it `start-limit-hit`"
  - "Marks it `failed`"
explanation: "`on-failure` restarts after an unclean exit status, a killing signal, a timeout or a watchdog. `SIGTERM`, `SIGINT`, `SIGHUP` and `SIGPIPE` count as clean; `Restart=always` would restart anyway."
```

```quiz
id: sv-why-failed
question: "`systemctl restart nginx` says `Job for nginx.service failed because the control process exited with error code`. Which commands say why?"
options:
  - text: "`journalctl -u nginx`, for nginx's own lines, and `nginx -t`, its test of its configuration"
    correct: true
  - "`systemctl is-failed nginx`"
  - "`systemctl list-unit-files nginx.service`"
  - "`systemctl reset-failed nginx`"
explanation: "systemd knows the process exited with an error; the program's own lines in the journal, or its own test, say why. `reset-failed` only clears the state, once the cause is fixed."
```

```task
id: sv-boot
title: Who runs at boot
goal: |
  On the lab machine, cron must run now and at every boot. atd must stop now, and must never start again: not at boot, not by hand, and not because another unit asks for it.
setup: |
  lab stop
  lab run 'systemctl start atd' > /dev/null 2>&1
hints:
  - '`systemctl enable --now` makes the link for the boot and starts the service.'
  - 'A disabled service still starts by hand. `systemctl mask` makes a unit nothing can start.'
  - '`mask --now` stops the service as well.'
checks:
  - name: cron is enabled and running
    run: |
      lab run 'systemctl is-enabled cron; systemctl is-active cron'
    expect: |
      enabled
      active
  - name: atd is masked and stopped
    run: |
      lab run 'systemctl is-enabled atd; systemctl is-active atd'
    expect: |
      masked
      inactive
solution: |
  lab run 'systemctl enable --now cron'
  lab run 'systemctl mask --now atd'
```

```task
id: sv-fix
title: sshd will not start
goal: |
  Someone changed sshd's settings on the lab machine, and now ssh will not start. Find the mistake, fix it so that every setting they meant to make takes effect, and get ssh running.
setup: |
  lab stop
  lab run "printf '%s\n' 'Banner /etc/issue.net' > /etc/ssh/sshd_config.d/40-banner.conf; printf '%s\n' 'PermitRootLogin no' 'MaxAuthTries 3' 'PasswordAuthentcation no' > /etc/ssh/sshd_config.d/60-login.conf; systemctl start ssh; sleep 2" > /dev/null 2>&1
hints:
  - '`sudo journalctl -u ssh` has sshd''s own lines, with the file and the line it refused.'
  - '`sudo sshd -t` tests the configuration and names the mistake. Once the files are good, it gets as far as `Missing privilege separation directory`, a folder the service makes when it starts.'
  - 'After the fix, `sudo systemctl reset-failed ssh` clears the failure, and `sudo systemctl start ssh` starts it.'
checks:
  - name: ssh is running
    run: |
      lab run 'systemctl is-active ssh'
    expect: active
  - name: sshd uses every setting from the two files
    run: |
      lab run 'sshd -T' | grep -E '^(banner|maxauthtries|passwordauthentication|permitrootlogin) ' | sort
    expect: |
      banner /etc/issue.net
      maxauthtries 3
      passwordauthentication no
      permitrootlogin no
solution: |
  lab run 'sshd -t' || true
  lab run "sed -i 's/^PasswordAuthentcation/PasswordAuthentication/' /etc/ssh/sshd_config.d/60-login.conf"
  lab run 'systemctl reset-failed ssh && systemctl start ssh'
```

```task
id: sv-port
title: A new port, the same process
goal: |
  ssh runs on the lab machine, and its configuration now has a new file that moves it to port 2222. Make the running sshd use the new configuration without stopping it: its main process must be the one that runs now, so that nobody connected loses their session.
setup: |
  lab stop
  lab run "systemctl start ssh && systemctl show -p MainPID --value ssh > /root/sshd.pid && echo 'Port 2222' > /etc/ssh/sshd_config.d/50-port.conf" > /dev/null 2>&1
hints:
  - '`systemctl restart` makes a new process. Another verb asks the running one to read its configuration again.'
  - '`grep ExecReload /usr/lib/systemd/system/ssh.service` shows what `systemctl reload ssh` does.'
  - '`ss -ltn` lists the ports that are listening.'
checks:
  - name: sshd listens on port 2222
    run: |
      if lab run 'ss -Hltn' | grep -q ':2222 '; then echo "listening on 2222"; else echo "not listening on 2222"; fi
    expect: listening on 2222
  - name: the process that listens on 2222 is the one that ran before
    run: |
      lab run 'if ! ss -Hltn | grep -q ":2222 "; then echo "nothing on 2222 yet"; elif [ "$(systemctl show -p MainPID --value ssh)" = "$(cat /root/sshd.pid)" ]; then echo "same process"; else echo "a new process"; fi'
    expect: same process
solution: |
  lab run 'systemctl reload ssh'
  sleep 1
  lab run 'ss -ltn'
```
