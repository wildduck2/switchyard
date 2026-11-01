---
id: back-it-up-and-watch-it
title: "Back it up and watch it"
summary: "Keeping the office running: `ops` backs up the website and the logs every night with restic, and a restore proves the backup is worth having; logrotate keeps the collected logs from filling the disk; and a check every minute, with systemd's `OnFailure=`, says when a service stops answering."
minutes: 50
objectives:
  - Back up directories into a restic repository, and restore from it, one file or all of them
  - Run a backup every night from a timer that catches up after a night the machine was off, and keep a fixed number of snapshots
  - Rotate collected logs, and have the program writing them start new files
  - Check every minute that each service answers, and have a failure reported by systemd
sources:
  - title: "restic: Backing up"
    url: https://restic.readthedocs.io/en/stable/040_backup.html
  - title: "restic: Restoring from backup"
    url: https://restic.readthedocs.io/en/stable/050_restore.html
  - title: "systemd.timer(5)"
    url: https://man7.org/linux/man-pages/man5/systemd.timer.5.html
  - title: "systemd.unit(5)"
    url: https://man7.org/linux/man-pages/man5/systemd.unit.5.html
  - title: "logrotate(8)"
    url: https://manpages.debian.org/unstable/logrotate/logrotate.8.en.html
resources:
  - title: "restic: Removing backup snapshots"
    url: https://restic.readthedocs.io/en/stable/060_forget.html
    kind: reference
    note: "Every `--keep-*` option, how snapshots are grouped, and what `--prune` does after `forget`."
  - title: "logrotate.conf(5)"
    url: https://manpages.debian.org/unstable/logrotate/logrotate.conf.5.en.html
    kind: reference
    note: "Every directive a file in `/etc/logrotate.d` can use, `delaycompress` and `sharedscripts` among them."
---

## Where it starts

The office as *Secure it* left it: services running, firewalls up, admins in over the VPN. `office-lab secured` makes it, in each node's terminal, `ops` before `www`:

```console runnable node=1
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/office-lab secured
```

```console runnable node=3
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/office-lab secured
```

```console runnable node=2
$ lab
Ubuntu 26.04 LTS

$ sudo /usr/local/lib/lab/office-lab secured
```

Three jobs are left, and none of them is ever finished: keeping a copy of what the office can't lose, keeping the logs from filling `ops`'s disk, and noticing when something stops. All three run on `ops`, by themselves, from timers.

## A repository for the backups

Two things on `ops` can't be made again: the website's files, and the logs from every machine. restic backs them up into a repository, a directory of encrypted, deduplicated pieces: a file that hasn't changed since the last backup costs nothing the second time, and a file that has changed costs only its changed parts. The repository goes on `/srv/backup`, the second disk `office-lab` gave `ops`, so losing the export disk doesn't lose its backups:

```console runnable node=3
$ df -h --output=target,fstype,size /srv/export /srv/backup
Mounted on  Type   Size
/srv/export tmpfs   64M
/srv/backup tmpfs   64M
$ sudo install -d -m 700 /etc/restic
$ sudo install -m 600 /dev/null /etc/restic/password
$ echo 'the lab backup password' | sudo tee /etc/restic/password >/dev/null
$ sudo restic -q -r /srv/backup/restic --password-file /etc/restic/password init
$ sudo ls /srv/backup/restic
config	data  index  keys  locks  snapshots
```

The password encrypts everything in the repository, and without it nothing in there can be read, by a thief or by you: an office keeps a copy of it somewhere that isn't `ops`. It goes in a file root alone can read, made empty with the right mode before anything is written to it, so it is never readable by anyone else even for a moment. `-q` keeps `init` from printing the repository's random ID. `config` and `keys` say how the repository is encrypted, `data` holds the pieces, `index` says which piece is where, and `snapshots` has one small file for each backup.

Every restic command names the repository and the password file. An alias saves typing them, in this shell:

```console runnable node=3
$ alias office-restic='sudo restic -r /srv/backup/restic --password-file /etc/restic/password'
$ office-restic backup --tag nightly /srv/export/www /var/log/remote
repository e236adf2 opened (version 2, compression level auto)
created new cache in /root/.cache/restic
no parent snapshot found, will read all files
[0:00]          0 index files loaded

Files:           4 new,     0 changed,     0 unmodified
Dirs:            6 new,     0 changed,     0 unmodified
Added to the repository: 7.026 KiB (3.517 KiB stored)

processed 4 files, 3.655 KiB in 0:00
snapshot 7cde4ed6 saved
$ office-restic snapshots
repository e236adf2 opened (version 2, compression level auto)
ID        Time                 Host        Tags        Paths            Size
---------------------------------------------------------------------------------
7cde4ed6  2026-11-01 13:52:54  lab3        nightly     /srv/export/www  3.655 KiB
                                                       /var/log/remote
---------------------------------------------------------------------------------
1 snapshots
```

The first backup reads every file, since there's nothing to compare with. A snapshot is the state of both directories at that moment, with an ID, the time, the machine, the tag and the paths. `--tag nightly` marks the snapshots the timer will make, so the rule about which to keep applies to those and to no others.

## A restore, before you need one

A backup you've never restored from is a guess. The mistake to restore from is the commonest kind, someone changing a file they shouldn't have:

```console runnable node=3
$ echo '<h1>Closed</h1>' | sudo tee /srv/export/www/team.html
<h1>Closed</h1>
$ curl -sS https://www.office.test/team.html
<h1>Closed</h1>
```

`www` serves it at once: it reads the file over NFS at every request. One file back, straight out of the latest snapshot, which `dump` prints:

```console runnable node=3
$ office-restic dump latest /srv/export/www/team.html
repository e236adf2 opened (version 2, compression level auto)
[0:00] 100.00%  1 / 1 index files loaded
<!doctype html>
<title>The team</title>
<h1>The team</h1>
<p>Four people, two desks and one coffee machine.</p>
$ office-restic dump latest /srv/export/www/team.html | sudo tee /srv/export/www/team.html >/dev/null
$ curl -sS https://www.office.test/team.html
<!doctype html>
<title>The team</title>
<h1>The team</h1>
<p>Four people, two desks and one coffee machine.</p>
```

`latest` is right here because no backup has run since the mistake; after a night's backup it would hold the mistake too, and `snapshots` gives the ID of the one before. Then the whole website, restored somewhere else and compared with what's there, which is the restore test to run now and then:

```console runnable node=3
$ office-restic restore latest --target /tmp/restore --include /srv/export/www
repository e236adf2 opened (version 2, compression level auto)
[0:00] 100.00%  1 / 1 index files loaded
restoring snapshot 7cde4ed6 of [/srv/export/www /var/log/remote] at 2026-11-01 13:52:54.047159503 +0000 UTC by root@lab3 to /tmp/restore
Summary: Restored 6 / 4 files/dirs (280 B / 280 B) in 0:00
$ sudo diff -r /tmp/restore/srv/export/www /srv/export/www && echo same
same
$ sudo rm -r /tmp/restore
$ office-restic check
using temporary cache in /tmp/restic-check-cache-2304294236
create exclusive lock for repository
repository e236adf2 opened (version 2, compression level auto)
created new cache in /tmp/restic-check-cache-2304294236
load indexes
[0:00] 100.00%  1 / 1 index files loaded
check all packs
check snapshots, trees and blobs
[0:00] 100.00%  1 / 1 snapshots
no errors were found
```

`--include` restores only what's under that path, and `--target` puts it under `/tmp/restore` with its full path, so nothing on the machine is overwritten. `diff -r` printing nothing means every file is the same as the one it would replace. `check` reads the repository's structure and says whether anything is missing or damaged; `check --read-data` would read every piece as well, which on a large repository takes as long as a restore.

## Every night

The backup runs from a service and a timer, like every job in the office. The service is two commands, run in turn; if the first fails, the second doesn't run:

```console runnable node=3
$ sudo tee /etc/systemd/system/office-backup.service >/dev/null <<'EOF'
> [Unit]
> Description=Back up the website and the office's logs to /srv/backup
>
> [Service]
> Type=oneshot
> ExecStart=/usr/bin/restic -r /srv/backup/restic --password-file /etc/restic/password backup --tag nightly /srv/export/www /var/log/remote
> ExecStart=/usr/bin/restic -r /srv/backup/restic --password-file /etc/restic/password forget --tag nightly --keep-daily 7 --keep-weekly 4 --prune
> EOF
$ sudo tee /etc/systemd/system/office-backup.timer >/dev/null <<'EOF'
> [Unit]
> Description=Back up the office every night
>
> [Timer]
> OnCalendar=*-*-* 02:00
> Persistent=true
> RandomizedDelaySec=15m
>
> [Install]
> WantedBy=timers.target
> EOF
$ sudo systemctl daemon-reload
$ sudo systemctl enable --now office-backup.timer
Created symlink '/etc/systemd/system/timers.target.wants/office-backup.timer' → '/etc/systemd/system/office-backup.timer'.
$ systemctl list-timers office-backup.timer
NEXT                        LEFT LAST PASSED UNIT                ACTIVATES
Mon 2026-11-02 02:05:38 UTC  12h -         - office-backup.timer office-backup.service

1 timers listed.
Pass --all to see loaded but inactive timers, too.
```

`OnCalendar=*-*-* 02:00` is every day at two in the morning. `Persistent=true` remembers the last run on disk, so a machine that was off at two runs the backup as soon as it starts, rather than skipping a night. `RandomizedDelaySec=15m` adds up to a quarter of an hour, a different delay each time, which matters when many machines back up to one place and would otherwise all start on the same second. `list-timers` shows when it runs next.

`forget` is the other half: a rule about which snapshots to keep. One for each of the last seven days, one for each of the last four weeks, and none else; `--prune` then deletes the pieces no snapshot left uses any more. A run of the service now, without waiting for two o'clock:

```console runnable node=3
$ sudo systemctl start office-backup.service
$ sudo journalctl -u office-backup -o cat | sed -n '/^Applying/,/snapshots$/p'
Applying Policy: keep 7 daily, 4 weekly snapshots
keep 2 snapshots:
ID        Time                 Host        Tags        Reasons                 Paths            Size
---------------------------------------------------------------------------------------------------------
7cde4ed6  2026-11-01 13:52:54  lab3        nightly     oldest daily snapshot   /srv/export/www  3.655 KiB
                                                       oldest weekly snapshot  /var/log/remote
7b75f353  2026-11-01 13:53:07  lab3        nightly     daily snapshot          /srv/export/www  4.141 KiB
                                                       weekly snapshot         /var/log/remote
---------------------------------------------------------------------------------------------------------
2 snapshots
$ office-restic forget --tag nightly --keep-daily 1 --dry-run | grep -E '^(Applying|keep|remove) '
Applying Policy: keep 1 daily snapshots
keep 1 snapshots:
remove 1 snapshots:
```

`start` on a oneshot service waits until it's done. Both snapshots are kept, and the Reasons column says why: the newer is the day's snapshot and the week's, and the older is kept as the oldest. While a rule has fewer days of snapshots than it asks for, restic keeps the oldest snapshot as well, so a new repository reaches back as far as it can. A dry run of a rule that is already full shows the rule itself: one a day keeps the newer of the two and removes the older. Once `ops` has a week of nightly snapshots, each night's run removes the one that has fallen out of the rule, and `--prune` deletes the pieces only that snapshot used.

## Rotating the logs

`/var/log/remote` grows by every line every machine writes, and nothing stops it. logrotate is what does, for the machine's own logs already, from a timer, with a file for each set of logs in `/etc/logrotate.d`. One for the office's:

```console runnable node=3
$ sudo tee /etc/logrotate.d/remote >/dev/null <<'EOF'
> /var/log/remote/*.log {
>     daily
>     rotate 14
>     compress
>     delaycompress
>     missingok
>     notifempty
>     sharedscripts
>     postrotate
>         /usr/lib/rsyslog/rsyslog-rotate
>     endscript
> }
> EOF
$ cat /usr/lib/rsyslog/rsyslog-rotate
#!/bin/sh

if [ -d /run/systemd/system ]; then
    systemctl kill -s HUP --kill-whom=main rsyslog.service
fi
```

Every day, each `lab2.log` is renamed `lab2.log.1`, last day's `.1` becomes `.2` and so on, and the fifteenth is deleted: fourteen days kept. `compress` gzips the old ones, and `delaycompress` leaves `.1` alone until the next day, since a line can still be on its way into it. `missingok` and `notifempty` skip a machine that has sent nothing. `postrotate` runs once all of them are renamed, once and not per file because of `sharedscripts`, and what it runs is the script Ubuntu's own rsyslog rotation uses, a `HUP` that makes rsyslog close its files and open them again by name. Without it rsyslog keeps writing to the file it has open, which is now `lab2.log.1`.

The timer runs logrotate once a day, over every file in `/etc/logrotate.d`, and each set is rotated when it's due. In the lab machine it isn't on, so it goes on, and then a rotation now, with `-f`, since nothing is due yet:

```console runnable node=3
$ systemctl is-enabled logrotate.timer
disabled
$ sudo systemctl enable --now logrotate.timer
Created symlink '/etc/systemd/system/timers.target.wants/logrotate.timer' → '/usr/lib/systemd/system/logrotate.timer'.
$ ls /var/log/remote/lab2.log*
/var/log/remote/lab2.log
$ sudo logrotate -f /etc/logrotate.d/remote
$ ls /var/log/remote/lab2.log*
/var/log/remote/lab2.log.1
```

`lab2.log` is now `lab2.log.1`, and there's no `lab2.log` until `www` sends its next line, which rsyslog writes to a new file. The loop on `ops` waits up to ten seconds for the file, since the line takes a moment to cross the network:

```console runnable node=2
$ logger -t office "www after the rotation"
```

```console runnable node=3
$ for i in $(seq 50); do [ -e /var/log/remote/lab2.log ] && break; sleep 0.2; done
$ ls /var/log/remote/lab2.log*
/var/log/remote/lab2.log  /var/log/remote/lab2.log.1
$ grep -c 'after the rotation' /var/log/remote/lab2.log /var/log/remote/lab2.log.1
/var/log/remote/lab2.log:1
/var/log/remote/lab2.log.1:0
```

The new line went to the new file, and none to the old one.

## Watching it

A service that stops answering at night should be noticed before the office opens. `check-office` asks each service the question a user would, in a way that needs no one to read the answer, and fails if any of them doesn't answer:

```console runnable node=3
$ sudo tee /usr/local/bin/check-office >/dev/null <<'EOF'
> #!/bin/sh
> # check-office: does each of the office's services answer? One line a service, and a failure if one does not
> bad=0
> check() {
>   if "$@" >/dev/null 2>&1; then echo "ok    $what"; else echo "FAIL  $what"; bad=1; fi
> }
> what="dns: gw answers for www.office.test"
> check sh -c 'dig +short +time=2 +tries=1 @10.200.1.2 www.office.test | grep -qx 10.200.2.2'
> what="web: https://www.office.test/ answers 200"
> check curl -fsS --max-time 5 -o /dev/null https://www.office.test/
> what="nfs: the website is exported"
> check sh -c 'exportfs -s | grep -q "^/srv/export "'
> what="logs: rsyslog listens on 514"
> check sh -c 'ss -Hltn "sport = :514" | grep -q .'
> exit $bad
> EOF
$ sudo chmod 755 /usr/local/bin/check-office
$ sudo check-office; echo "exit $?"
ok    dns: gw answers for www.office.test
ok    web: https://www.office.test/ answers 200
ok    nfs: the website is exported
ok    logs: rsyslog listens on 514
exit 0
```

Each check has a time limit, so a service that hangs is a failure rather than a check that never ends, and the web check uses the office's CA, so an expired certificate is a failure too.

systemd runs it every minute, and `OnFailure=` is what makes a failure reach someone: when the service fails, systemd starts the unit named there. `office-alert@.service` is a template, one unit file for many instances, and `%n` passes it the name of the unit that failed, which it gets back as `%i`:

```console runnable node=3
$ sudo tee /etc/systemd/system/check-office.service >/dev/null <<'EOF'
> [Unit]
> Description=Check that the office's services answer
> OnFailure=office-alert@%n.service
>
> [Service]
> Type=oneshot
> ExecStart=/usr/local/bin/check-office
> EOF
$ sudo tee /etc/systemd/system/office-alert@.service >/dev/null <<'EOF'
> [Unit]
> Description=Tell the admins that %i failed
>
> [Service]
> Type=oneshot
> ExecStart=/usr/bin/logger -p daemon.alert -t office-alert "%i failed: see journalctl -u %i"
> EOF
$ sudo tee /etc/systemd/system/check-office.timer >/dev/null <<'EOF'
> [Unit]
> Description=Check the office's services every minute
>
> [Timer]
> OnBootSec=1min
> OnUnitActiveSec=1min
>
> [Install]
> WantedBy=timers.target
> EOF
$ sudo systemctl daemon-reload
$ sudo systemctl enable --now check-office.timer
Created symlink '/etc/systemd/system/timers.target.wants/check-office.timer' → '/etc/systemd/system/check-office.timer'.
```

The alert here is a line in the log at priority `alert`, which is as far as a lab with no mail server can take it; in an office the same template would send a mail or a message, and nothing else would change. `OnBootSec` and `OnUnitActiveSec` are relative times: a minute after boot, and then a minute after each run started.

The way to trust a check is to watch it fail. On `www`, nginx stops:

```console runnable node=2
$ sudo systemctl stop nginx
```

```console runnable node=3
$ sudo check-office; echo "exit $?"
ok    dns: gw answers for www.office.test
FAIL  web: https://www.office.test/ answers 200
ok    nfs: the website is exported
ok    logs: rsyslog listens on 514
exit 1
$ sudo systemctl start check-office.service
Job for check-office.service failed because the control process exited with error code.
See "systemctl status check-office.service" and "journalctl -xeu check-office.service" for details.
$ sudo journalctl -t office-alert -n 1 -o cat
check-office.service failed: see journalctl -u check-office.service
```

The web check fails, and the others don't: the line says which service, which is the first thing the admin who reads it wants to know. `systemctl start` reports the failure, and the alert is in the log, from the `office-alert@` instance `OnFailure=` started. The timer would have found it within a minute without anyone running anything.

nginx back, and the check passes:

```console runnable node=2
$ sudo systemctl start nginx
```

```console runnable node=3
$ sudo systemctl start check-office.service
$ systemctl show -P Result check-office.service
success
$ systemctl list-timers --all | grep -E 'office|logrotate' | awk '{print $(NF-1)}' | sort
check-office.timer
logrotate.timer
office-backup.timer
```

Two timers of the office's own, and logrotate's. The office is built, served, secured, backed up and watched. *Fix it* breaks it, one fault at a time.

```mistakes
- **A backup on the disk it backs up.** A disk that fails takes its backups with it. `/srv/backup` is a disk of its own; an office also copies the repository off the machine, with `restic copy` to a second repository somewhere else.
- **The repository's password only in the repository's machine.** Without it the backups can't be read; a copy belongs somewhere that isn't `ops`.
- **A password file written with `tee` and fixed with `chmod` afterwards.** For a moment it's readable by everyone. Make it empty with the mode first.
- **Never restoring.** A backup is a claim until a restore proves it; restore somewhere else and compare.
- **`forget` without `--prune`.** The snapshots go, and the disk space stays: `forget` removes the list, `prune` the pieces.
- **A nightly timer without `Persistent=true`.** A machine that is off at two misses the night, and nothing says so.
- **Rotating logs without telling the writer.** rsyslog goes on writing to the renamed file; `postrotate` with a `HUP` makes it open the new one.
- **`compress` without `delaycompress` on a log that is still being written to.** A line that arrives while the file is being compressed is lost.
- **A check with no time limit.** A service that hangs makes the check hang, and a hung check fails nothing.
- **A check that has never failed.** Stop the service and watch it fail before trusting it to.
```

```quiz
id: bw-second-disk
question: "Why does the restic repository go on `/srv/backup` rather than next to the website on `/srv/export`?"
options:
  - text: "A disk that fails takes everything on it, backups included; a second disk survives the first"
    correct: true
  - "restic can't write to an NFS export"
  - "`/srv/export` is read-only"
  - "restic needs a tmpfs"
explain: "A second disk in the same machine survives a disk, not the machine: an office also copies the repository elsewhere."
```

```quiz
id: bw-password
question: "The repository's password file is lost, and the repository is fine. What can be restored?"
options:
  - text: "Nothing: everything in the repository is encrypted with it"
    correct: true
  - "Everything, with `sudo`"
  - "The files, but not their names"
  - "The latest snapshot"
explain: "That's what makes it safe to copy a repository anywhere, and why the password needs a copy of its own."
```

```quiz
id: bw-latest
question: "A file was changed by mistake yesterday, and last night's backup ran. Which snapshot has the file as it was?"
options:
  - text: "The one before last night's: `snapshots` lists them with their times, and `dump` or `restore` take an ID"
    correct: true
  - "`latest`"
  - "None: a backup overwrites the one before"
  - "Last night's, since restic keeps the old version inside it"
explain: "Every snapshot is the whole state at its moment; `latest` has the mistake in it."
```

```quiz
id: bw-restore-test
question: "What does restoring the website to `/tmp/restore` and running `diff -r` against `/srv/export/www` prove?"
options:
  - text: "That the backup can be read and holds the files as they are, without overwriting anything"
    correct: true
  - "Nothing: the restore copies from `/srv/export/www`"
  - "That the repository's disk is healthy"
  - "That the timer works"
explain: "`check` says the repository is whole; only a restore says your files come back."
```

```quiz
id: bw-keep-daily
question: "A repository has nightly snapshots from each of the last seven days, and two from today. What does `forget --keep-daily 7` keep?"
options:
  - text: "Seven: the newest snapshot of each day, so the older of today's two goes"
    correct: true
  - "Eight, since today has two"
  - "One, the newest"
  - "Nine, all of them, since none is a week old"
explain: "Each rule keeps the newest snapshot in each of its days or weeks; restic also keeps the oldest only while a rule has fewer days than it asks for."
```

```quiz
id: bw-persistent
question: "`ops` is off from midnight to six. What does `Persistent=true` do for the two o'clock backup?"
options:
  - text: "It runs as soon as the machine is up, since the timer recorded that the last run was before a time it missed"
    correct: true
  - "Nothing: the backup is skipped until the next night"
  - "It runs at two the next night twice"
  - "systemd delays the boot until it has run"
explain: "Without it, a timer only fires at times the machine is on."
```

```quiz
id: bw-hup
question: "A rotation renames `lab2.log` and nothing tells rsyslog. Where does `www`'s next line go?"
options:
  - text: "Into `lab2.log.1`, the file rsyslog still has open under its new name"
    correct: true
  - "Into a new `lab2.log`"
  - "Nowhere: rsyslog drops it"
  - "Into `/var/log/syslog`"
explain: "A file open in a program is the file, whatever its name becomes: the `HUP` in `postrotate` makes rsyslog open by name again."
```

```quiz
id: bw-onfailure
question: "`check-office.service` fails. What does `OnFailure=office-alert@%n.service` make systemd do?"
options:
  - text: "Start `office-alert@check-office.service.service`, an instance of the template, which logs the alert with the failed unit's name"
    correct: true
  - "Restart `check-office.service`"
  - "Mail root"
  - "Stop the timer"
explain: "`%n` is the unit's full name, and in the template `%i` is the instance; any unit can be started this way."
```

## Tasks

Each task starts with `ops` as *Run the services* left it.

```task
id: bw-backup
title: Back up every night
node: 3
goal: |
  On `lab3`, back up `/srv/export/www` and `/var/log/remote` with restic, into a repository at `/srv/backup/restic` whose password is in `/etc/restic/password`, which root alone can read. `office-backup.service` makes the backup, and `office-backup.timer` runs it every night at 02:00, and as soon as the machine is up after a night it was off at 02:00.
setup: |
  lab stop
  lab run /usr/local/lib/lab/office-lab services
hints:
  - 'The password file first, empty with mode 600, then the password into it; then `sudo restic -r /srv/backup/restic --password-file /etc/restic/password init`.'
  - 'A `Type=oneshot` service whose `ExecStart=` is `/usr/bin/restic -r … --password-file … backup /srv/export/www /var/log/remote`.'
  - 'The timer: `OnCalendar=*-*-* 02:00` and `Persistent=true`, `WantedBy=timers.target`, then `daemon-reload` and `enable --now`.'
checks:
  - name: the repository opens with the password, which root alone can read
    timeout: 120
    run: |
      lab run 'stat -c %a /etc/restic/password | cut -c2-; restic -r /srv/backup/restic --password-file /etc/restic/password cat config >/dev/null 2>&1 && echo opens'
    expect: |
      00
      opens
  - name: the service backs up both directories
    timeout: 180
    run: |
      lab run 'systemctl start office-backup.service >/dev/null 2>&1; restic -r /srv/backup/restic --password-file /etc/restic/password snapshots --json latest 2>/dev/null | jq -r ".[-1].paths | sort | join(\" \")"'
    expect: "/srv/export/www /var/log/remote"
  - name: the timer runs it at 02:00, and after a night the machine was off
    run: |
      lab run 'systemctl is-enabled office-backup.timer; systemctl is-active office-backup.timer; systemctl show -P TimersCalendar office-backup.timer | grep -o "OnCalendar=[^ ]* [^ ]*"; systemctl show -P Persistent office-backup.timer'
    expect: |
      enabled
      active
      OnCalendar=*-*-* 02:00:00
      yes
solution: |
  lab
  sudo install -d -m 700 /etc/restic
  sudo install -m 600 /dev/null /etc/restic/password
  echo 'the lab backup password' | sudo tee /etc/restic/password >/dev/null
  sudo restic -q -r /srv/backup/restic --password-file /etc/restic/password init
  printf '%s\n' '[Unit]' 'Description=Back up the website and the logs' '' '[Service]' 'Type=oneshot' 'ExecStart=/usr/bin/restic -r /srv/backup/restic --password-file /etc/restic/password backup --tag nightly /srv/export/www /var/log/remote' | sudo tee /etc/systemd/system/office-backup.service
  printf '%s\n' '[Unit]' 'Description=Back up every night' '' '[Timer]' 'OnCalendar=*-*-* 02:00' 'Persistent=true' '' '[Install]' 'WantedBy=timers.target' | sudo tee /etc/systemd/system/office-backup.timer
  sudo systemctl daemon-reload
  sudo systemctl enable --now office-backup.timer
```

```task
id: bw-rotate
title: Rotate the collected logs
node: 3
goal: |
  On `lab3`, rsyslog writes the office's logs into `/var/log/remote`, one file a machine. Have logrotate rotate them every day, keeping fourteen, compressed, and have rsyslog start writing a new file when its file is rotated. The timer that runs logrotate is on.
setup: |
  lab stop
  lab run /usr/local/lib/lab/office-lab services
hints:
  - 'A file in `/etc/logrotate.d` with `/var/log/remote/*.log { … }` and `daily`, `rotate 14`, `compress` and `delaycompress` inside.'
  - '`sharedscripts`, then `postrotate`, `/usr/lib/rsyslog/rsyslog-rotate` and `endscript`, which sends rsyslog a `HUP`.'
  - '`sudo systemctl enable --now logrotate.timer`; `sudo logrotate -f FILE` rotates now.'
checks:
  - name: the timer that runs logrotate is on
    timeout: 120
    run: |
      lab run 'systemctl is-enabled logrotate.timer'
    expect: "enabled"
  - name: every day, fourteen kept, compressed
    run: |
      lab run 'python3 -' <<'EOF'
      import glob, re
      want = set()
      for f in glob.glob("/etc/logrotate.d/*"):
          text = open(f).read()
          if "/var/log/remote" not in text:
              continue
          for line in text.splitlines():
              words = line.split()
              if words[:1] in (["daily"], ["compress"]) or words[:2] == ["rotate", "14"]:
                  want.add(" ".join(words[:2]))
      print(*sorted(want), sep="\n")
      EOF
    expect: |
      compress
      daily
      rotate 14
  - name: after a rotation, rsyslog writes to a new file
    timeout: 90
    run: |
      lab run 'python3 -' <<'EOF'
      import glob, gzip, subprocess, time
      log = "/var/log/remote/lab3.log"
      def send(text):
          subprocess.run(["logger", "-T", "-n", "127.0.0.1", "-P", "514", "-t", "check", text])
      def holds(path, text):
          try:
              with (gzip.open(path, "rt") if path.endswith(".gz") else open(path)) as f:
                  return text in f.read()
          except OSError:
              return False
      def wait(path, text, tries=100):
          for _ in range(tries):
              if holds(path, text):
                  return True
              time.sleep(0.2)
          return False
      send("bw-rotate before")
      wait(log, "bw-rotate before")
      conf = [f for f in glob.glob("/etc/logrotate.d/*") if "/var/log/remote" in open(f).read()]
      if conf:
          subprocess.run(["logrotate", "-f", conf[0]], capture_output=True)
      new = False
      for i in range(40):
          send("bw-rotate after %d" % i)
          if wait(log, "bw-rotate after", tries=3):
              new = True
              break
      old = [p for p in glob.glob(log + ".1*") if holds(p, "bw-rotate before")]
      print("rotated:", "yes" if old else "no")
      print("new file:", "yes" if new else "no")
      EOF
    expect: |
      rotated: yes
      new file: yes
solution: |
  lab
  printf '%s\n' '/var/log/remote/*.log {' '    daily' '    rotate 14' '    compress' '    delaycompress' '    missingok' '    notifempty' '    sharedscripts' '    postrotate' '        /usr/lib/rsyslog/rsyslog-rotate' '    endscript' '}' | sudo tee /etc/logrotate.d/remote
  sudo systemctl enable --now logrotate.timer
```

```task
id: bw-watch
title: Say when the logs stop
node: 3
goal: |
  On `lab3`, `/usr/local/bin/check-logs` exits 0 when rsyslog takes the office's logs, and 1 when it doesn't. Run it every minute, from `check-logs.service` and `check-logs.timer`. When it fails, systemd starts an instance of a template, `office-alert@.service`, given the failed unit's name, which writes `NAME failed` to the log at priority `alert` with the tag `office-alert`, `NAME` being the unit's name.
setup: |
  lab stop
  lab run /usr/local/lib/lab/office-lab services
  lab run 'printf "%s\n" "#!/bin/sh" "# check-logs: does rsyslog take the office logs on 514?" "ss -Hltn \"sport = :514\" | grep -q ." > /usr/local/bin/check-logs && chmod 755 /usr/local/bin/check-logs'
hints:
  - '`check-logs.service` is `Type=oneshot` with `ExecStart=/usr/local/bin/check-logs`, and `OnFailure=office-alert@%n.service` in `[Unit]`.'
  - 'The template runs `/usr/bin/logger -p daemon.alert -t office-alert "%i failed"`.'
  - 'The timer has `OnBootSec=1min` and `OnUnitActiveSec=1min`, and is enabled and started.'
checks:
  - name: the check runs every minute
    timeout: 120
    run: |
      lab run 'systemctl is-enabled check-logs.timer; systemctl is-active check-logs.timer; systemctl show -P TimersMonotonic -P TimersCalendar check-logs.timer | grep -qE "OnUnitActiveUSec=1min|OnUnitInactiveUSec=1min|OnCalendar=\*-\*-\* \*:\*:00" && echo "every minute"'
    expect: |
      enabled
      active
      every minute
  - name: a failure is reported
    timeout: 90
    run: |
      lab run 'systemctl stop syslog.socket rsyslog.service; systemctl start check-logs.service >/dev/null 2>&1; for i in $(seq 100); do journalctl -q -t office-alert -p alert -o cat | grep -q "check-logs.service failed" && break; sleep 0.2; done; systemctl start syslog.socket rsyslog.service; journalctl -q -t office-alert -p alert -o cat | grep -c "check-logs.service failed" | sed "s/^[1-9][0-9]*$/reported/"'
    expect: "reported"
  - name: a success passes
    timeout: 60
    run: |
      lab run 'for i in $(seq 50); do ss -Hltn "sport = :514" | grep -q . && break; sleep 0.2; done; systemctl start check-logs.service; systemctl show -P LoadState check-logs.service; systemctl show -P Result check-logs.service'
    expect: |
      loaded
      success
solution: |
  lab
  printf '%s\n' '[Unit]' 'Description=Check that rsyslog takes the logs' 'OnFailure=office-alert@%n.service' '' '[Service]' 'Type=oneshot' 'ExecStart=/usr/local/bin/check-logs' | sudo tee /etc/systemd/system/check-logs.service
  printf '%s\n' '[Unit]' 'Description=Tell the admins that %i failed' '' '[Service]' 'Type=oneshot' 'ExecStart=/usr/bin/logger -p daemon.alert -t office-alert "%i failed"' | sudo tee /etc/systemd/system/office-alert@.service
  printf '%s\n' '[Unit]' 'Description=Check the logs every minute' '' '[Timer]' 'OnBootSec=1min' 'OnUnitActiveSec=1min' '' '[Install]' 'WantedBy=timers.target' | sudo tee /etc/systemd/system/check-logs.timer
  sudo systemctl daemon-reload
  sudo systemctl enable --now check-logs.timer
```
