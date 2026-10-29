---
id: timers
title: Timers
summary: "Run a service on a schedule with a timer unit: the timers a machine has, timers that count from an event and timers on the calendar, OnCalendar= expressions checked with systemd-analyze calendar, a cron job turned into a service and a timer, a missed run caught up with Persistent=, what AccuracySec= and RandomizedDelaySec= change, and one-off timers from systemd-run."
minutes: 45
objectives:
  - List timers with `systemctl list-timers` and read when each last ran and runs next
  - Say how a timer is paired with the unit it starts, by name or with `Unit=`, and what `WantedBy=timers.target` does
  - Tell timers that count from an event (`OnBootSec=`, `OnActiveSec=`, `OnUnitActiveSec=`) from timers on the calendar (`OnCalendar=`)
  - Write `OnCalendar=` expressions, and check them and the next times they match with `systemd-analyze calendar`
  - Replace a cron job with a service and a timer, and say what each of the two does better
  - Catch up a run missed while the machine was off with `Persistent=`, and say what `AccuracySec=` and `RandomizedDelaySec=` change
  - Start a one-off timer with `systemd-run --on-active=` and `--on-calendar=`
sources:
  - title: "systemd.timer(5)"
    url: https://man7.org/linux/man-pages/man5/systemd.timer.5.html
  - title: "systemd.time(7)"
    url: https://man7.org/linux/man-pages/man7/systemd.time.7.html
  - title: "systemd-analyze(1)"
    url: https://man7.org/linux/man-pages/man1/systemd-analyze.1.html
  - title: "systemctl(1)"
    url: https://man7.org/linux/man-pages/man1/systemctl.1.html
  - title: "systemd-run(1)"
    url: https://man7.org/linux/man-pages/man1/systemd-run.1.html
  - title: "LPIC-1 objective 107.2: Automate system administration tasks by scheduling jobs"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "Arch Linux wiki: systemd/Timers"
    url: https://wiki.archlinux.org/title/Systemd/Timers
    kind: guide
    note: "Both kinds of timer with examples, transient timers, and a side-by-side of timers against cron."
  - title: "Use systemd timers instead of cronjobs"
    url: https://opensource.com/article/20/7/systemd-timers
    kind: article
    note: "A cron job turned into a service and a timer step by step, with the calendar forms checked as it goes."
---

## The timers a machine has

A **timer** is a unit whose file ends in `.timer`, and its job is to start another unit at a set time. **`systemctl list-timers`** lists the ones that run:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ mkdir -p ~/lab/systemd/timers; cd ~/lab/systemd/timers

$ systemctl list-timers
NEXT                         LEFT LAST PASSED UNIT                         ACTIVATES
Thu 2026-10-29 15:39:00 UTC 14min -         - systemd-tmpfiles-clean.timer systemd-tmpfiles-clean.service

1 timers listed.
Pass --all to see loaded but inactive timers, too.
```

- **`NEXT`** and **`LEFT`**: when the timer goes off next, and how long until then.
- **`LAST`** and **`PASSED`**: when it last went off, and how long ago; `-` is never.
- **`UNIT`** is the timer, and **`ACTIVATES`** the unit it starts.

A machine as Ubuntu installs it has a dozen: apt's daily update, `man-db`, `logrotate`, `e2scrub` and others. The lab machine boots with systemd's own units and none of the packages' links, so one is left. **`--all`** adds the timers that are loaded and not running.

## A timer and its service

```console runnable
$ systemctl cat systemd-tmpfiles-clean.timer
# /usr/lib/systemd/system/systemd-tmpfiles-clean.timer
#  SPDX-License-Identifier: LGPL-2.1-or-later
#
#  This file is part of systemd.
#
#  systemd is free software; you can redistribute it and/or modify it
#  under the terms of the GNU Lesser General Public License as published by
#  the Free Software Foundation; either version 2.1 of the License, or
#  (at your option) any later version.

[Unit]
Description=Daily Cleanup of Temporary Directories
Documentation=man:tmpfiles.d(5) man:systemd-tmpfiles(8)
ConditionPathExists=!/etc/initrd-release

[Timer]
OnBootSec=15min
OnUnitActiveSec=1d
```

The `[Timer]` section says when, and nothing says what: a timer starts the unit of the same name with `.service`, here `systemd-tmpfiles-clean.service`. **`Unit=`** in `[Timer]` names another one. Its two settings:

- **`OnBootSec=15min`**: fifteen minutes after the machine booted.
- **`OnUnitActiveSec=1d`**: a day after the service last started. Together, once a day, the first time a quarter of an hour after boot.

The service is an ordinary unit, and the timer only starts it:

```console runnable
$ systemctl cat systemd-tmpfiles-clean.service | grep -v '^#'

[Unit]
Description=Cleanup of Temporary Directories
Documentation=man:tmpfiles.d(5) man:systemd-tmpfiles(8)

DefaultDependencies=no
After=local-fs.target time-set.target
Conflicts=shutdown.target initrd-switch-root.target
Before=shutdown.target initrd-switch-root.target

[Service]
Type=oneshot
ExecStart=systemd-tmpfiles --clean
SuccessExitStatus=DATAERR
IOSchedulingClass=idle
ImportCredential=tmpfiles.*
```

**`Type=oneshot`** fits a job: the service runs its command to the end and goes inactive again, until the next time. `systemd-tmpfiles --clean` removes old files from the folders the `tmpfiles.d` files name, `/tmp` after ten days and `/var/tmp` after thirty on Ubuntu.

## Two kinds of timer

**Timers that count from an event**, which systemd.timer(5) calls monotonic, since they run on a clock that only goes forward and knows nothing of the date:

- **`OnActiveSec=`**: from when the timer itself started.
- **`OnBootSec=`**: from the boot.
- **`OnStartupSec=`**: from when the service manager started, the same as the boot for the system's, and the login for a user's.
- **`OnUnitActiveSec=`** and **`OnUnitInactiveSec=`**: from when the unit the timer starts last started, or last stopped.

Their values are time spans, `15min`, `1d`, `1h 30min`. `systemd-analyze timespan` reads one the way systemd does:

```console runnable
$ systemd-analyze timespan '1h 30min'
Original: 1h 30min
      μs: 5400000000
   Human: 1h 30min
```

`μs` is the span in microseconds, which is how systemd keeps it. **A timer on the calendar**, `OnCalendar=`, goes off at times of the clock and the date: every day at 02:30, every Monday. Both kinds can be in one timer, and it goes off at whichever comes first.

## A timer of your own

A backup job, and a timer that counts from its own start so as not to wait for a time of day:

```sh runnable
sudo mkdir -p /srv/data
echo 'notes' | sudo tee /srv/data/notes.txt > /dev/null
sudo tee /usr/local/bin/backup > /dev/null <<'EOF'
#!/bin/sh
# pack /srv/data into /var/backups, one file a run
mkdir -p /var/backups
tar -czf "/var/backups/data-$(date +%H%M%S).tar.gz" -C /srv data
echo "backed up /srv/data"
EOF
sudo chmod +x /usr/local/bin/backup
sudo tee /etc/systemd/system/backup.service > /dev/null <<'EOF'
[Unit]
Description=Back up /srv/data

[Service]
Type=oneshot
ExecStart=/usr/local/bin/backup
EOF
sudo tee /etc/systemd/system/backup.timer > /dev/null <<'EOF'
[Unit]
Description=Back up /srv/data every few seconds

[Timer]
OnActiveSec=3s
OnUnitActiveSec=5s
AccuracySec=1s
EOF
sudo systemctl daemon-reload
```

The timer goes off three seconds after it starts, then five seconds after each start of the backup. **`AccuracySec=1s`** is for this demo: by default a timer goes off at any moment in the minute after it is due, which lets systemd wake the machine once for several timers, and a demo would wait a minute. Start the timer, not the service:

```console runnable
$ sudo systemctl start backup.timer; systemctl list-timers backup.timer
NEXT                        LEFT LAST PASSED UNIT         ACTIVATES
Thu 2026-10-29 15:24:14 UTC   2s -         - backup.timer backup.service

1 timers listed.
Pass --all to see loaded but inactive timers, too.

$ sleep 10; sudo journalctl -u backup -o cat
Starting backup.service - Back up /srv/data...
backed up /srv/data
backup.service: Deactivated successfully.
Finished backup.service - Back up /srv/data.
Starting backup.service - Back up /srv/data...
backed up /srv/data
backup.service: Deactivated successfully.
Finished backup.service - Back up /srv/data.

$ ls /var/backups/ | grep data-
data-152414.tar.gz
data-152420.tar.gz

$ systemctl list-timers backup.timer
NEXT                        LEFT LAST                           PASSED UNIT         ACTIVATES
Thu 2026-10-29 15:24:25 UTC   4s Thu 2026-10-29 15:24:20 UTC 793ms ago backup.timer backup.service

1 timers listed.
Pass --all to see loaded but inactive timers, too.

$ sudo systemctl stop backup.timer
```

Two runs in ten seconds, and each wrote its line to the journal, as any service does. `systemctl list-timers` now has a `LAST`. Stopping the timer leaves the service and its files alone.

## Calendar expressions

**`OnCalendar=`** takes a day of the week, a date and a time, `DayOfWeek Year-Month-Day Hour:Minute:Second`, and any part can be `*` or left out. **`systemd-analyze calendar`** reads an expression, writes it out in full, and says when it next matches:

```console runnable
$ systemd-analyze calendar daily 'Mon..Fri 09:00' '*-*-01 03:00'
  Original form: daily
Normalized form: *-*-* 00:00:00
    Next elapse: Fri 2026-10-30 00:00:00 UTC
       From now: 8h left

  Original form: Mon..Fri 09:00
Normalized form: Mon..Fri *-*-* 09:00:00
    Next elapse: Fri 2026-10-30 09:00:00 UTC
       From now: 17h left

  Original form: *-*-01 03:00
Normalized form: *-*-01 03:00:00
    Next elapse: Sun 2026-11-01 03:00:00 UTC
       From now: 2 days left
```

- **`daily`** is midnight every day. `minutely`, `hourly`, `weekly`, `monthly`, `quarterly`, `semiannually` and `yearly` work the same way.
- **`Mon..Fri`** is a range of days, and `Mon,Wed` a list. Days are in English, cut to three letters or not.
- **`*-*-01`**: any year, any month, the first. A time with no seconds gets `:00`.

**`--iterations=N`** gives the next N times, which shows a repetition at work. `/15` is every fifteen, starting from the number before it:

```console runnable
$ systemd-analyze calendar --iterations=3 '*:0/15'
  Original form: *:0/15
Normalized form: *-*-* *:00/15:00
    Next elapse: Thu 2026-10-29 15:30:00 UTC
       From now: 5min left
   Iteration #2: Thu 2026-10-29 15:45:00 UTC
       From now: 20min left
   Iteration #3: Thu 2026-10-29 16:00:00 UTC
       From now: 35min left
```

`*:0/15` has only hours and minutes: every hour, at 0, 15, 30 and 45 past. A mistake shows here before it reaches a timer:

```console runnable
$ systemd-analyze calendar 'Mon 25:00'
Failed to parse calendar specification 'Mon 25:00': Invalid argument

$ systemd-analyze calendar '30 2 * * *'
Failed to parse calendar specification '30 2 * * *': Invalid argument
```

There is no hour 25, and a cron line is not a calendar expression. The cron forms of *cron*, and what they become:

| cron | `OnCalendar=` |
|---|---|
| `30 2 * * *` | `02:30` |
| `*/15 * * * *` | `*:0/15` |
| `0 9 * * 1-5` | `Mon..Fri 09:00` |
| `0 3 1 * *` | `*-*-01 03:00` |
| `@daily` | `daily` |

The times are the machine's own, in its time zone; an expression that ends in a zone, `02:30 Europe/Berlin`, uses that one. The lab machine runs in UTC:

```console runnable
$ timedatectl | head -n 4
               Local time: Thu 2026-10-29 15:24:22 UTC
           Universal time: Thu 2026-10-29 15:24:22 UTC
                 RTC time: n/a
                Time zone: Etc/UTC (UTC, +0000)
```

## From a cron job to a timer

A backup that cron runs at 02:30 every night, as *cron* wrote them:

```console runnable
$ echo '30 2 * * * root /usr/local/bin/backup' | sudo tee /etc/cron.d/backup
30 2 * * * root /usr/local/bin/backup
```

The service is there already. The timer gets the time, and two more lines:

```sh runnable
sudo tee /etc/systemd/system/backup.timer > /dev/null <<'EOF'
[Unit]
Description=Back up /srv/data at 02:30

[Timer]
OnCalendar=02:30
Persistent=true

[Install]
WantedBy=timers.target
EOF
sudo rm /etc/cron.d/backup
sudo systemctl daemon-reload
```

- **`Persistent=true`**: when the machine was off at 02:30, run the backup as soon as the timer starts again, below.
- **`WantedBy=timers.target`**: `enable` links the timer into `timers.target`, so it starts at boot.
- The cron line goes, or the backup runs twice a night.

```console runnable
$ sudo systemctl enable --now backup.timer
Created symlink '/etc/systemd/system/timers.target.wants/backup.timer' → '/etc/systemd/system/backup.timer'.

$ systemctl list-dependencies --reverse backup.timer
backup.timer
● └─timers.target
●   └─basic.target
○     ├─initrd.target
●     └─multi-user.target
●       └─graphical.target

$ systemctl status backup.timer | head -n 6
● backup.timer - Back up /srv/data at 02:30
     Loaded: loaded (/etc/systemd/system/backup.timer; enabled; preset: enabled)
     Active: active (waiting) since Thu 2026-10-29 15:24:26 UTC; 233ms ago
 Invocation: c7f508d5dcc24b7ca9e526c4ee09115d
    Trigger: Fri 2026-10-30 02:30:00 UTC; 11h left
   Triggers: ● backup.service
```

- **`--now`** starts the timer as well as enabling it.
- `basic.target` pulls in `timers.target`, and every target after it pulls in `basic.target`, so an enabled timer starts with any boot.
- **`active (waiting)`** is a timer that runs and waits for its time. **`Trigger:`** gives the time, and **`Triggers:`** the unit.
- The service is not enabled, and must not be: enabled, it would run once at every boot as well.

What the timer gives over the cron line:

- **The journal.** The job's output goes to `journalctl -u backup`, with the time and the exit status, where cron mails it or loses it.
- **A unit.** `sudo systemctl start backup` runs the job now, the same way the timer does. `systemctl status backup` says how the last run ended, and a failed run shows in `systemctl --failed`.
- **Settings.** The service can have `After=`, `Nice=`, `User=` and the resource limits of the next lessons, and `OnFailure=` starts another unit when a run fails.
- **No overlap.** A timer that goes off while its service still runs starts nothing; cron starts a second copy.

What cron keeps: one line for one job, a crontab each user can edit with `crontab -e`, and `MAILTO`.

A package can ship both, and let the machine choose. *cron* listed e2fsprogs' file in `/etc/cron.d`:

```console runnable
$ grep -v '^#' /etc/cron.d/e2scrub_all
30 3 * * 0 root test -e /run/systemd/system || SERVICE_MODE=1 /usr/libexec/e2fsprogs/e2scrub_all_cron
10 3 * * * root test -e /run/systemd/system || SERVICE_MODE=1 /sbin/e2scrub_all -A -r

$ systemctl cat e2scrub_all.timer | grep -A 4 '^\[Timer\]'
[Timer]
# Run on Sunday at 3:10am, to avoid running afoul of DST changes
OnCalendar=Sun *-*-* 03:10:00
RandomizedDelaySec=60
Persistent=true
```

`/run/systemd/system` exists when systemd is PID 1, so `test -e` succeeds and `||` runs nothing: on a systemd machine the cron lines step aside, and the package's timer does the job. Its comment says why 03:10, clear of the hour a clock change skips or repeats, and `RandomizedDelaySec=60` spreads the machines over a minute, below.

## A missed run: Persistent=

A timer with `Persistent=true` keeps the time it last went off in a file, as its modification time:

```console runnable
$ ls -l --time-style=+%F /var/lib/systemd/timers/
total 0
-rw-r--r-- 1 root root 0 2026-10-29 stamp-backup.timer
```

The timer has not gone off yet, so the file holds the time it started. A boot starts the timer, systemd compares the file with the calendar, and a run that fell between the two happens at once. A machine that was off for the last two nights is a stamp two days old, and a timer that starts again:

```console runnable
$ sudo systemctl stop backup.timer; sudo touch -d '2 days ago' /var/lib/systemd/timers/stamp-backup.timer

$ sudo systemctl start backup.timer; sleep 1; ls /var/backups/ | grep data-
data-152414.tar.gz
data-152420.tar.gz
data-152427.tar.gz

$ systemctl list-timers backup.timer
NEXT                        LEFT LAST                        PASSED UNIT         ACTIVATES
Fri 2026-10-30 02:30:00 UTC  11h Thu 2026-10-29 15:24:27 UTC 1s ago backup.timer backup.service

1 timers listed.
Pass --all to see loaded but inactive timers, too.
```

A third backup, made as the timer started, and `LAST` says when: two missed nights make one run, not two. Without `Persistent=`, a missed 02:30 waits for the next 02:30. `Persistent=` only acts on `OnCalendar=`; a timer that counts from the boot starts counting again at every boot. anacron, in *anacron, at and batch*, does the same for cron's daily jobs.

**`RandomizedDelaySec=`** goes the other way, and puts off each run by a random time up to the value: a thousand machines with `OnCalendar=daily` and `RandomizedDelaySec=1h` do not all hit the backup server at midnight.

## One-off timers: systemd-run

**`systemd-run`** runs a command as a unit made on the spot, and with **`--on-active=`** or **`--on-calendar=`** it makes a timer for it, as `at` would:

```console runnable
$ sudo systemd-run --on-active=2s --timer-property=AccuracySec=1s /bin/echo hello from a timer
Running timer as unit: run-p653-i1340009.timer
Will run service as unit: run-p653-i1340009.service

$ sleep 4; sudo journalctl -u 'run-*.service' -o cat
Started run-p62-i1338943.service - [systemd-run] /usr/bin/bash -l.
pam_unix(login:session): session opened for user learner(uid=1000) by learner(uid=0)
Started run-p653-i1340009.service - [systemd-run] /bin/echo hello from a timer.
hello from a timer
run-p653-i1340009.service: Deactivated successfully.
```

systemd named both units, and the timer went off two seconds later. **`--timer-property=`** sets a line of the timer's `[Timer]`, here the `AccuracySec=` of *A timer of your own*: without it, the echo comes at any moment in the next minute. `journalctl -u` takes a pattern, which finds a unit whose name systemd chose. It found one more: the first two lines are the shell you type in, which `lab` started with systemd-run too, as a login. *Transient units and resource control* has more of both. **`--unit=`** gives them a name, and a calendar timer stays until it is stopped:

```console runnable
$ sudo systemd-run --on-calendar='*:*:0/10' --unit=tick /bin/echo tick
Running timer as unit: tick.timer
Will run service as unit: tick.service

$ systemctl cat tick.timer
# /run/systemd/transient/tick.timer
# This is a transient unit file, created programmatically via the systemd API. Do not edit.
[Unit]
Description=[systemd-run] /bin/echo tick

[Timer]
OnCalendar=*:*:0/10
RemainAfterElapse=no

$ sudo systemctl stop tick.timer
```

`*:*:0/10` is every ten seconds. The units are **transient**: their files are in `/run/systemd/transient`, and they go when they stop or the machine reboots. *Transient units and resources* runs commands this way for their limits.

```console runnable
$ exit
logout
```

```mistakes
- **Enabling the service instead of the timer.** The job then runs once at boot and never on its schedule. `systemctl enable --now NAME.timer`, and the service left as it is.
- **Starting a timer without enabling it.** It runs until the next boot, and then nothing starts it. `enable --now`.
- **A cron line in `OnCalendar=`.** `30 2 * * *` does not parse. `systemd-analyze calendar` before the timer.
- **A timer named apart from its service, and no `Unit=`.** It looks for the service of its own name. `Unit=` in `[Timer]`.
- **Expecting a timer on the second.** It goes off within `AccuracySec=` after it is due, a minute by default.
- **`Persistent=` on a timer that counts from the boot.** It only catches up `OnCalendar=`.
- **The cron line left in place after the timer.** The job runs twice.
```

```quiz
id: ti-pair
question: "`/etc/systemd/system/backup.timer` has `OnCalendar=daily` and no `Unit=`. Which unit does it start?"
options:
  - text: "`backup.service`"
    correct: true
  - "Nothing, until `Unit=` names one"
  - "`timers.target`"
  - "Every service whose name starts with `backup`"
explanation: "A timer starts the unit of its own name with `.service`. `Unit=` in `[Timer]` names another. A timer whose unit does not exist fails to start."
```

```quiz
id: ti-mono
question: "A timer has `OnBootSec=15min` and `OnUnitActiveSec=1d`. When does its service run?"
options:
  - text: "A quarter of an hour after each boot, then a day after each start"
    correct: true
  - "Every day at 00:15"
  - "Fifteen minutes after each run, every day"
  - "Once, fifteen minutes after the timer is enabled"
explanation: "Both count from an event: `OnBootSec=` from the boot, `OnUnitActiveSec=` from when the service last started. Neither knows the time of day; that is `OnCalendar=`."
```

```quiz
id: ti-cal
question: "Which `OnCalendar=` runs a job at 09:00 on Mondays to Fridays?"
options:
  - text: "`Mon..Fri 09:00`"
    correct: true
  - "`0 9 * * 1-5`"
  - "`*-*-* 09:00 Mon..Fri`"
  - "`weekdays 09:00`"
explanation: "The day of the week comes first, then the date, then the time, and the date may be left out. `0 9 * * 1-5` is cron's form, and it does not parse. `systemd-analyze calendar` says which do."
```

```quiz
id: ti-persist
question: "A laptop's `backup.timer` has `OnCalendar=02:30` and `Persistent=true`. The laptop was off from 22:00 to 08:00. When does the night's backup run?"
options:
  - text: "At 08:00, as soon as the timer starts at boot"
    correct: true
  - "At 02:30 the next night, as if nothing were missed"
  - "Never: a missed run is dropped"
  - "At 08:00, and again at 02:30 the night after to make up for it"
explanation: "`Persistent=` keeps the time of the last run in `/var/lib/systemd/timers/`, and a timer that finds a run missed since then starts the service at once. Without it, the backup waits for the next 02:30."
```

```quiz
id: ti-late
question: "A timer with `OnCalendar=02:30` and nothing else in `[Timer]` started its service at 02:30:41. Why?"
options:
  - text: "`AccuracySec=` is a minute by default, and a timer goes off at any moment in that minute"
    correct: true
  - "The machine was busy, and the service waited for a free CPU"
  - "`RandomizedDelaySec=` is 41 seconds by default"
  - "The clock was 41 seconds wrong"
explanation: "systemd puts timers due in the same minute together, so the machine wakes once for them. `AccuracySec=1s` makes it go off within a second; `RandomizedDelaySec=` adds a random delay, and is 0 unless set."
```

```quiz
id: ti-enable
question: "`backup.timer` and `backup.service` are written, and the backup must run every night from now on, after reboots too. Which command?"
options:
  - text: "`sudo systemctl enable --now backup.timer`"
    correct: true
  - "`sudo systemctl enable --now backup.service`"
  - "`sudo systemctl start backup.timer`"
  - "`sudo systemctl enable backup.service backup.timer`"
explanation: "The timer is what starts at boot, from `WantedBy=timers.target`, and it starts the service on time. An enabled service would also run once at every boot, and a timer that is only started is gone at the next."
```

```task
id: ti-cron
title: From cron to a timer
goal: |
  On the lab machine, `/etc/cron.d/rotate-reports` runs `/usr/local/bin/rotate-reports` as root at 03:15 every day. Move the job to systemd: `rotate-reports.service` runs the program, and `rotate-reports.timer` starts it at the same time every day, from every boot on. Then the cron job goes.
setup: |
  lab stop
  lab run "mkdir -p /var/lib/reports && printf '%s\n' '#!/bin/sh' 'echo rotated >> /var/lib/reports/rotated' > /usr/local/bin/rotate-reports && chmod +x /usr/local/bin/rotate-reports && echo '15 3 * * * root /usr/local/bin/rotate-reports' > /etc/cron.d/rotate-reports" > /dev/null 2>&1
hints:
  - 'The service is `Type=oneshot` with the program in `ExecStart=`. The timer needs a `[Timer]` with `OnCalendar=`, and an `[Install]`.'
  - 'cron''s `15 3 * * *` is `03:15` in `OnCalendar=`. `systemd-analyze calendar 03:15` checks it.'
  - '`WantedBy=timers.target` in the timer''s `[Install]`, then `sudo systemctl daemon-reload` and `sudo systemctl enable --now rotate-reports.timer`.'
checks:
  - name: no cron job runs it
    run: |
      lab run 'if grep -rhs rotate-reports /etc/cron.d /etc/crontab /var/spool/cron | grep -qv "^ *#"; then echo "a cron job still runs it"; else echo "no cron job"; fi'
    expect: no cron job
  - name: the timer goes off at 03:15 every day
    run: |
      lab run 'systemctl daemon-reload; systemctl show -p TimersCalendar --value rotate-reports.timer | grep -o "OnCalendar=[^;]*" | sed "s/ *$//"'
    expect: OnCalendar=*-*-* 03:15:00
  - name: the timer starts at boot, and waits now
    run: |
      lab run 'systemctl is-enabled rotate-reports.timer; systemctl is-active rotate-reports.timer'
    expect: |
      enabled
      active
  - name: the timer starts the service, and the service runs the program
    run: |
      lab run ': > /var/lib/reports/rotated; systemctl show -p Triggers --value rotate-reports.timer; systemctl start rotate-reports.service; cat /var/lib/reports/rotated'
    expect: |
      rotate-reports.service
      rotated
solution: |
  lab run "printf '%s\n' '[Unit]' 'Description=Rotate the reports' '' '[Service]' 'Type=oneshot' 'ExecStart=/usr/local/bin/rotate-reports' > /etc/systemd/system/rotate-reports.service"
  lab run "printf '%s\n' '[Unit]' 'Description=Rotate the reports at 03:15' '' '[Timer]' 'OnCalendar=03:15' '' '[Install]' 'WantedBy=timers.target' > /etc/systemd/system/rotate-reports.timer"
  lab run 'rm /etc/cron.d/rotate-reports && systemctl daemon-reload && systemctl enable --now rotate-reports.timer'
```

```task
id: ti-calendar
title: Weekdays and the first of the month
goal: |
  On the lab machine, `invoice.service` sends the invoices. It must run at 06:30 on every Monday to Friday, and at 06:30 on the first of every month as well, whatever day that is. Write `invoice.timer` for it, and have it start at boot and run now.
setup: |
  lab stop
  lab run "printf '%s\n' '[Unit]' 'Description=Send the invoices' '' '[Service]' 'Type=oneshot' 'ExecStart=/bin/true' > /etc/systemd/system/invoice.service && systemctl daemon-reload" > /dev/null 2>&1
hints:
  - 'One `OnCalendar=` cannot say both: `Mon..Fri *-*-01` is a Monday to Friday that is also the first.'
  - 'A timer may have several `OnCalendar=` lines, and goes off at each.'
  - '`systemd-analyze calendar --iterations=5 ''Mon..Fri 06:30''` shows the next five times an expression matches.'
checks:
  - name: the timer's next four times after Friday 30 October 2026, 07:00
    run: |
      lab run 'systemctl daemon-reload; systemctl show -p TimersCalendar --value invoice.timer | grep -o "OnCalendar=[^;]*" | sed "s/^OnCalendar=//; s/ *$//" | while read -r e; do systemd-analyze calendar --base-time="2026-10-30 07:00" --iterations=4 "$e" | grep -E "Next elapse|Iteration" | awk "{print \$(NF-2), \$(NF-1)}"; done | sort -u | head -n 4'
    expect: |
      2026-11-01 06:30:00
      2026-11-02 06:30:00
      2026-11-03 06:30:00
      2026-11-04 06:30:00
  - name: the timer starts at boot, and waits now
    run: |
      lab run 'systemctl is-enabled invoice.timer; systemctl is-active invoice.timer'
    expect: |
      enabled
      active
  - name: the timer starts invoice.service
    run: |
      lab run 'systemctl show -p Triggers --value invoice.timer'
    expect: invoice.service
solution: |
  lab run "printf '%s\n' '[Unit]' 'Description=Send the invoices on weekdays and the first' '' '[Timer]' 'OnCalendar=Mon..Fri 06:30' 'OnCalendar=*-*-01 06:30' '' '[Install]' 'WantedBy=timers.target' > /etc/systemd/system/invoice.timer"
  lab run 'systemctl daemon-reload && systemctl enable --now invoice.timer'
```

```task
id: ti-catchup
title: The nights the office is closed
goal: |
  On the lab machine, `reports.timer` starts `reports.service` at 23:00, and most nights the office machine is off by then, so the reports never run. Make a run missed while the machine was off happen as soon as the timer starts again. The timer does not start at boot yet either: make it. It must still go off at 23:00.
setup: |
  lab stop
  lab run "mkdir -p /var/lib/reports && printf '%s\n' '[Unit]' 'Description=Build the reports' '' '[Service]' 'Type=oneshot' 'ExecStart=/bin/sh -c \"echo ran >> /var/lib/reports/ran\"' > /etc/systemd/system/reports.service && printf '%s\n' '[Unit]' 'Description=Build the reports at night' '' '[Timer]' 'OnCalendar=23:00' > /etc/systemd/system/reports.timer && systemctl daemon-reload && systemctl start reports.timer" > /dev/null 2>&1
hints:
  - '`Persistent=true` in `[Timer]` keeps the time of the last run, and catches up a missed one when the timer starts.'
  - 'A timer starts at boot when `timers.target` wants it: an `[Install]` with `WantedBy=timers.target`, then `enable`.'
  - 'After changing the timer, `sudo systemctl daemon-reload`, then `sudo systemctl enable reports.timer`, and `restart` it.'
checks:
  - name: timers.target wants reports.timer, so it starts at boot
    run: |
      lab run 'systemctl daemon-reload; if systemctl show -p Wants --value timers.target | tr " " "\n" | grep -qx reports.timer; then echo "timers.target wants reports.timer"; else echo "nothing starts reports.timer at boot"; fi'
    expect: timers.target wants reports.timer
  - name: a timer that last ran two days ago runs the reports as it starts
    run: |
      lab run 'systemctl stop reports.timer; mkdir -p /var/lib/systemd/timers; touch -d "2 days ago" /var/lib/systemd/timers/stamp-reports.timer; : > /var/lib/reports/ran; systemctl start reports.timer; for i in $(seq 1 25); do [ -s /var/lib/reports/ran ] && break; sleep 0.2; done; cat /var/lib/reports/ran'
    expect: ran
  - name: the timer still goes off at 23:00
    run: |
      lab run 'systemctl show -p TimersCalendar --value reports.timer | grep -o "OnCalendar=[^;]*" | sed "s/ *$//"'
    expect: OnCalendar=*-*-* 23:00:00
solution: |
  lab run "printf '%s\n' '[Unit]' 'Description=Build the reports at night' '' '[Timer]' 'OnCalendar=23:00' 'Persistent=true' '' '[Install]' 'WantedBy=timers.target' > /etc/systemd/system/reports.timer"
  lab run 'systemctl daemon-reload && systemctl enable reports.timer && systemctl restart reports.timer'
```
