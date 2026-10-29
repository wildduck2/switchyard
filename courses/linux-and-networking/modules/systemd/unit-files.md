---
id: unit-files
title: Unit files
summary: "Read and write the files units come from. Read a unit with systemctl cat line by line, find which of the folders in /usr/lib/systemd, /etc/systemd and /run/systemd wins, make a system user with sysusers.d, write a service of your own with Type=, ExecStart=, User= and Restart=, check it with systemd-analyze verify, tell the service types apart by when systemctl start returns, and make many units from one template."
minutes: 50
objectives:
  - Read a unit file with `systemctl cat`, and say what each of its three sections and its settings do
  - Find the folders units are read from with `systemd-analyze unit-paths` and `systemd-path`, and say which of `/etc/systemd`, `/run/systemd` and `/usr/lib/systemd` wins, and when `daemon-reload` is needed
  - Make a system user for a service with a `sysusers.d` file and `systemd-sysusers`
  - Write a service with `Type=`, `ExecStart=`, `User=`, `WorkingDirectory=` and `Restart=`, check it with `systemd-analyze verify`, and enable it
  - Tell `simple`, `exec`, `oneshot`, `notify` and `forking` apart by when `systemctl start` returns, and signal readiness with `systemd-notify`
  - Write a template unit, start instances of it, and name them with `systemd-escape`
sources:
  - title: "systemd.unit(5)"
    url: https://man7.org/linux/man-pages/man5/systemd.unit.5.html
  - title: "systemd.service(5)"
    url: https://man7.org/linux/man-pages/man5/systemd.service.5.html
  - title: "systemd.exec(5)"
    url: https://man7.org/linux/man-pages/man5/systemd.exec.5.html
  - title: "systemd-analyze(1)"
    url: https://man7.org/linux/man-pages/man1/systemd-analyze.1.html
  - title: "sysusers.d(5)"
    url: https://man7.org/linux/man-pages/man5/sysusers.d.5.html
  - title: "systemd-sysusers(8)"
    url: https://man7.org/linux/man-pages/man8/systemd-sysusers.8.html
  - title: "systemd-notify(1)"
    url: https://man7.org/linux/man-pages/man1/systemd-notify.1.html
  - title: "systemd-escape(1)"
    url: https://man7.org/linux/man-pages/man1/systemd-escape.1.html
  - title: "systemd-path(1)"
    url: https://man7.org/linux/man-pages/man1/systemd-path.1.html
  - title: "LPIC-1 objective 101.3: Change runlevels / boot targets and shutdown or reboot system"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
  - title: "LPIC-2 objective 202.1: Customizing system startup"
    url: https://www.lpi.org/our-certifications/exam-201-202-objectives/
resources:
  - title: "systemd.directives(7)"
    url: https://man7.org/linux/man-pages/man7/systemd.directives.7.html
    kind: reference
    note: "Every setting a unit file can have, each with the manual page that explains it, for when a unit uses one you have not met."
  - title: "systemd for Administrators, Part III: How Do I Convert A SysV Init Script Into A systemd Service File?"
    url: https://0pointer.de/blog/projects/systemd-for-admins-3.html
    kind: article
    note: "systemd's author turns a long init script into a short unit file, setting by setting."
  - title: "Arch Linux wiki: Writing unit files"
    url: https://wiki.archlinux.org/title/Systemd#Writing_unit_files
    kind: guide
    note: "Practical notes on unit files: the service types, the folders, drop-ins and the editing commands, with examples."
---

## A unit file, line by line

A unit is read from a **unit file**, a text file in the format of an INI file: sections in brackets, and `Key=value` lines in them. **`systemctl cat`** prints a unit's file, with its path on top:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ mkdir -p ~/lab/systemd/unit-files; cd ~/lab/systemd/unit-files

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
```

The `#` line is not in the file: systemctl adds it to say where the file is. Then three sections.

**`[Unit]`** is about the unit, whatever its type:

- **`Description=`** the name `status` and the boot messages show.
- **`Documentation=`** where to read about it, here a manual page.
- **`After=`** the units this one starts after, if they start too: the remote file systems, and the target that says user names can be looked up. It orders, and does not pull them in; *Dependencies and targets* covers both.

**`[Service]`** is for services alone, and says how to run the program:

- **`EnvironmentFile=`** a file of `NAME=value` lines to read into the program's environment. The `-` before the path says a missing file is no error.
- **`ExecStart=`** the command to run, with its arguments. systemd starts it itself, with no shell, so `|`, `>` and `*` mean nothing here; `$EXTRA_OPTS` is systemd's own variable expansion, from the environment file.
- **`IgnoreSIGPIPE=false`** lets the program die of `SIGPIPE` as programs outside systemd do. systemd's default is to ignore it.
- **`KillMode=process`** makes `stop` kill the main process alone. The jobs cron started keep running to their end; the default, `control-group`, kills every process in the unit.
- **`Restart=on-failure`** starts it again if it dies, as *Managing services* saw.
- **`SyslogFacility=cron`** tags the program's log lines as the `cron` facility, for a syslog daemon that sorts by it.

**`[Install]`** is read by `enable` and `disable` alone: **`WantedBy=multi-user.target`** says which `.wants` folder the link goes in.

A unit has many more settings than its file shows, each with a default. **`systemctl show`** prints them all:

```console runnable
$ systemctl show cron | wc -l
279

$ systemctl show -p FragmentPath,DropInPaths,KillMode,TimeoutStopUSec cron
FragmentPath=/usr/lib/systemd/system/cron.service
DropInPaths=
TimeoutStopUSec=1min 30s
KillMode=process
```

`FragmentPath` is the file the unit came from, and `DropInPaths` the extra files that change it, which *Overrides and drop-ins* adds. `TimeoutStopUSec=1min 30s` is how long `stop` waits before it sends `SIGKILL`, the default no file had to say.

## Where unit files live

systemd reads unit files from a list of folders, and **`systemd-analyze unit-paths`** prints it, in order:

```console runnable
$ systemd-analyze unit-paths
/etc/systemd/system.control
/run/systemd/system.control
/run/systemd/transient
/run/systemd/generator.early
/etc/systemd/system
/etc/systemd/system.attached
/run/systemd/system
/run/systemd/system.attached
/run/systemd/generator
/usr/local/lib/systemd/system
/usr/lib/systemd/system
/run/systemd/generator.late
```

When two folders have a file with the same name, the first in the list wins. Three of them matter most:

- **`/etc/systemd/system`**: the administrator's. Units you write, links `enable` makes, and copies you made to change a packaged unit.
- **`/run/systemd/system`**: units made at run time. `/run` is in memory, so they are gone at the next boot.
- **`/usr/lib/systemd/system`**: the packages'. Never change a file here: the next upgrade of the package puts its own back. `/usr/local/lib/systemd/system` is for software installed by hand, as `/usr/local` always is.

The rest: `system.control` holds what `systemctl set-property` writes, `transient` the units `systemd-run` makes, `generator` folders what generators write at boot from other files, such as mount units from `/etc/fstab`, and `attached` the units of portable services. **`systemd-path`** prints the system's well-known folders by name, these among them:

```console runnable
$ systemd-path systemd-search-system-unit
/etc/systemd/system.control:/run/systemd/system.control:/run/systemd/transient:/run/systemd/generator.early:/etc/systemd/system:/etc/systemd/system.attached:/run/systemd/system:/run/systemd/system.attached:/run/systemd/generator:/usr/local/lib/systemd/system:/usr/lib/systemd/system:/run/systemd/generator.late
```

The same list, joined by `:`, as a script can use it. With no name, `systemd-path` prints every folder it knows, from `temporary` to `user-configuration`.

See the order work. cron is stopped in the lab machine, and systemd unloads a unit that is stopped and that no other unit needs: the next command that asks about it makes systemd read its file again, from wherever it is now. Start cron, so that systemd keeps it loaded, and put a copy of its unit in `/etc`:

```console runnable
$ sudo systemctl start cron

$ sudo cp /usr/lib/systemd/system/cron.service /etc/systemd/system/

$ systemctl show -p FragmentPath,NeedDaemonReload cron
FragmentPath=/usr/lib/systemd/system/cron.service
NeedDaemonReload=no
```

systemd keeps the units it loaded in memory, and does not watch the folders: cron still comes from `/usr/lib`. `NeedDaemonReload=no` does not see the copy either: it compares only the files the unit was loaded from with the ones on disk, and the file in `/usr/lib` has not changed. **`systemctl daemon-reload`** makes systemd read every unit file again:

```console runnable
$ sudo systemctl daemon-reload

$ systemctl show -p FragmentPath,NeedDaemonReload cron
FragmentPath=/etc/systemd/system/cron.service
NeedDaemonReload=no
```

The copy in `/etc` won. After any change to a unit file, run `daemon-reload`, or systemd goes on with the old unit, and `status` says so:

```console runnable
$ echo '# a change' | sudo tee -a /etc/systemd/system/cron.service > /dev/null

$ systemctl status cron 2>&1 | grep -E 'Loaded|Warning'
Warning: The unit file, source configuration file or drop-ins of cron.service changed on disk. Run 'systemctl daemon-reload' to reload units.
     Loaded: loaded (/etc/systemd/system/cron.service; disabled; preset: enabled)

$ sudo systemctl daemon-reload; systemctl status cron 2>&1 | grep -E 'Loaded|Warning'
     Loaded: loaded (/etc/systemd/system/cron.service; disabled; preset: enabled)
```

Now the file systemd loaded cron from has changed, and the `Warning:` line says so, and names the command; `NeedDaemonReload` would say `yes`. `disabled` is cron's state in the lab machine, which starts it with nothing at boot. Remove the copy, and reload, and the package's file is back:

```console runnable
$ sudo rm /etc/systemd/system/cron.service; sudo systemctl daemon-reload

$ systemctl show -p FragmentPath cron
FragmentPath=/usr/lib/systemd/system/cron.service
```

A whole copy in `/etc` has a cost: when the package's unit changes in an upgrade, the copy hides the change. *Overrides and drop-ins* changes single settings instead.

## A user for the service

A service should run as a user of its own, with no more rights than it needs. **`sysusers.d`** files are how packages make such users: a line per user, and **`systemd-sysusers`** makes the users the files list that do not exist yet. Packages put theirs in `/usr/lib/sysusers.d`; the administrator's go in `/etc/sysusers.d`, which the lab machine does not have until you make it. A web server for notes, which will serve `/srv/notes`, needs a user `notes`:

```sh runnable
sudo mkdir -p /srv/notes /etc/sysusers.d
echo 'Remember the milk.' | sudo tee /srv/notes/todo.txt > /dev/null
echo 'u notes - "Notes web server" /srv/notes' | sudo tee /etc/sysusers.d/notes.conf > /dev/null
```

```console runnable
$ sudo systemd-sysusers
Creating group 'notes' with GID 992.
Creating user 'notes' (Notes web server) with UID 992 and GID 992.

$ getent passwd notes
notes:x:992:992:Notes web server:/srv/notes:/usr/sbin/nologin
```

The line has five fields: `u` for a user and a group of the same name, the name, `-` for an ID systemd-sysusers picks from the range for system users, the full name, and the home folder. The user it made has a system ID under 1000, and `/usr/sbin/nologin` for a shell, so nobody can log in as it. At boot, `systemd-sysusers.service` runs the same command, so a user listed there is made on any machine the file is copied to.

## Writing a service

The unit, in `/etc/systemd/system`. Python's `http.server` serves the folder it runs in:

```sh runnable
sudo tee /etc/systemd/system/notes-web.service > /dev/null <<'EOF'
[Unit]
Description=Notes web server
After=network.target

[Service]
Type=exec
User=notes
WorkingDirectory=/srv/notes
ExecStart=/usr/bin/python3 -m http.server 8081 --bind 127.0.0.1
Restart=on-failure
RestartSec=2

[Install]
WantedBy=multi-user.target
EOF
```

- **`Type=exec`**: the service is started once its program has started, which the next section explains.
- **`User=notes`**: run the program as notes. With no `User=`, a system service runs as root.
- **`WorkingDirectory=`**: the folder the program starts in.
- **`ExecStart=`**: the full path of the program, and its arguments. Port 8081, on `127.0.0.1` alone, so only this machine can reach it.
- **`Restart=on-failure`** and **`RestartSec=2`**: start it again two seconds after it dies.
- **`WantedBy=multi-user.target`**: `enable` makes it start at boot with the rest of the system.

**`systemd-analyze verify`** checks a unit file without loading it, and prints nothing for a good one:

```console runnable
$ sudo systemd-analyze verify /etc/systemd/system/notes-web.service
```

Then reload, so systemd reads the new file, and enable and start it:

```console runnable
$ sudo systemctl daemon-reload

$ sudo systemctl enable --now notes-web
Created symlink '/etc/systemd/system/multi-user.target.wants/notes-web.service' → '/etc/systemd/system/notes-web.service'.

$ systemctl status notes-web
● notes-web.service - Notes web server
     Loaded: loaded (/etc/systemd/system/notes-web.service; enabled; preset: enabled)
     Active: active (running) since Thu 2026-10-29 14:49:47 UTC; 68ms ago
 Invocation: bb26037f660b44e6943cf42b4e59206c
   Main PID: 556 (python3)
      Tasks: 1 (limit: 2364)
     Memory: 20.8M (peak: 21.2M)
        CPU: 31ms
     CGroup: /system.slice/notes-web.service
             └─556 /usr/bin/python3 -m http.server 8081 --bind 127.0.0.1

$ curl -s http://127.0.0.1:8081/todo.txt
Remember the milk.

$ ps -o user,pid,args -C python3
USER         PID COMMAND
notes        556 /usr/bin/python3 -m http.server 8081 --bind 127.0.0.1
```

The service runs as notes, from `/srv/notes`, and serves its files. Python's log line for the request goes to its standard error, and systemd sends a service's standard output and error to the journal:

```console runnable
$ sudo journalctl -u notes-web -n 2 --no-pager
Oct 29 14:49:47 lab1 systemd[1]: Started notes-web.service - Notes web server.
Oct 29 14:49:47 lab1 python3[556]: 127.0.0.1 - - [29/Oct/2026 14:49:47] "GET /todo.txt HTTP/1.1" 200 -
```

## When start returns

**`Type=`** tells systemd when the service counts as started, which is when `systemctl start` returns, and when the units ordered after it may start:

- **`simple`**, the default with no `Type=`: as soon as systemd has forked the process, before the program has even been run.
- **`exec`**: once the program has been run. A program that is missing fails the start.
- **`oneshot`**: once the program has exited. For a command that does a job and ends; the unit can have several `ExecStart=` lines, run in turn.
- **`notify`**: once the program sends systemd a message, `READY=1`, to say it is ready. sshd and rsyslog do; a database can say so once its files are open.
- **`forking`**: once the program's first process exits, leaving a child that runs the service, as old daemons did. `PIDFile=` tells systemd which child to watch.

`simple` and `exec`, each with a program that does not exist:

```sh runnable
printf '%s\n' '[Service]' 'ExecStart=/usr/local/bin/missing' | sudo tee /etc/systemd/system/t-simple.service > /dev/null
printf '%s\n' '[Service]' 'Type=exec' 'ExecStart=/usr/local/bin/missing' | sudo tee /etc/systemd/system/t-exec.service > /dev/null
sudo systemctl daemon-reload
```

```console runnable
$ sudo systemctl start t-simple; echo "status $?"
status 0

$ sudo systemctl start t-exec; echo "status $?"
Job for t-exec.service failed because the control process exited with error code.
See "systemctl status t-exec.service" and "journalctl -xeu t-exec.service" for details.
status 1

$ systemctl is-failed t-simple t-exec
failed
failed
```

With `simple`, the start succeeded, and the unit failed right after: a script that started it and went on would not know. With `exec`, the start itself failed. Both are `failed` in the end. Use `exec` for a program that runs until stopped.

A `oneshot` that takes two seconds, and one with **`RemainAfterExit=yes`**:

```sh runnable
printf '%s\n' '[Service]' 'Type=oneshot' 'ExecStart=/bin/sleep 2' 'ExecStart=/bin/echo done' | sudo tee /etc/systemd/system/t-oneshot.service > /dev/null
printf '%s\n' '[Service]' 'Type=oneshot' 'RemainAfterExit=yes' 'ExecStart=/bin/echo set up' | sudo tee /etc/systemd/system/t-remain.service > /dev/null
sudo systemctl daemon-reload
```

```console runnable
$ time sudo systemctl start t-oneshot

real	0m2.064s
user	0m0.001s
sys	0m0.003s

$ sudo systemctl start t-remain

$ systemctl is-active t-oneshot t-remain
inactive
active
```

`start` waited the two seconds, through both commands. Then `t-oneshot` is `inactive`: its job is done and nothing runs. `t-remain` is `active`, `active (exited)` in its status, as the units at boot that set something up and stay counted as up, such as `ldconfig.service`. `stop` on it runs its `ExecStop=`, if it has one, which undoes the setup.

A `notify` service, whose program takes two seconds to get ready and then says so with **`systemd-notify --ready`**. `NotifyAccess=all` lets any process in the unit send the message, here `systemd-notify`, which the script runs as a child:

```sh runnable
printf '%s\n' '#!/bin/sh' 'sleep 2' 'systemd-notify --ready --status="Serving"' 'exec sleep infinity' | sudo tee /usr/local/bin/slow-start > /dev/null
sudo chmod +x /usr/local/bin/slow-start
printf '%s\n' '[Service]' 'Type=notify' 'NotifyAccess=all' 'ExecStart=/usr/local/bin/slow-start' | sudo tee /etc/systemd/system/t-notify.service > /dev/null
sudo systemctl daemon-reload
```

```console runnable
$ time sudo systemctl start t-notify

real	0m2.042s
user	0m0.001s
sys	0m0.003s

$ systemctl status t-notify | head -n 6
● t-notify.service
     Loaded: loaded (/etc/systemd/system/t-notify.service; static)
     Active: active (running) since Thu 2026-10-29 14:49:54 UTC; 152ms ago
 Invocation: 9de2287f175d403aa48e5ec52ad9866f
   Main PID: 922 (sleep)
     Status: "Serving"
```

`start` waited for the message, and `--status=` put a line in the status, `Status: "Serving"`. The main process is `sleep`: the script's `exec` made the shell's process run `sleep` in its place, with the same PID. A unit ordered after it starts only once it is ready, which `simple` cannot promise.

## Mistakes in a unit file

systemd ignores what it does not understand, and carries on. A unit with a section misspelled, and a setting misspelled:

```sh runnable
printf '%s\n' '[Unit]' 'Description=Report' '[Servce]' 'ExecStrat=/bin/true' | sudo tee /etc/systemd/system/t-typo.service > /dev/null
sudo systemctl daemon-reload
```

```console runnable
$ sudo systemctl start t-typo
Failed to start t-typo.service: Unit t-typo.service has a bad unit file setting.
See system logs and 'systemctl status t-typo.service' for details.

$ sudo systemd-analyze verify /etc/systemd/system/t-typo.service
/etc/systemd/system/t-typo.service:3: Unknown section 'Servce'. Ignoring.
t-typo.service: Service has no ExecStart=, ExecStop=, or SuccessAction=. Refusing.
Unit t-typo.service has a bad unit file setting.
```

The start says the unit has a bad setting, and `verify` says which: the unknown section, which it ignored, and a service with no `ExecStart=`. The same lines are in the journal, from `daemon-reload`. Run `verify` on a unit before you start it. Fix the two names, and start it again:

```console runnable
$ systemctl show -p LoadState t-typo
LoadState=bad-setting

$ sudo sed -i -e 's/^\[Servce\]/[Service]/' -e 's/^ExecStrat=/ExecStart=/' /etc/systemd/system/t-typo.service

$ sudo systemctl start t-typo; systemctl show -p LoadState,Result t-typo
LoadState=loaded
Result=success
```

It started with no `daemon-reload`. systemd does not keep a unit that failed to load, `bad-setting` here, or `not-found` for a file that was not there: once the unit folders have changed, the next command that asks for the unit makes systemd load it again. A unit that loaded, as cron had, needs `daemon-reload`.

## Templates

A unit whose name ends in `@`, such as `getty@.service`, is a **template**: one file for many units. `getty@tty1.service` is an **instance** of it, and the text between `@` and `.service`, `tty1`, is the instance name, which the file reads as **`%i`**:

```console runnable
$ systemctl cat getty@.service | grep -E '%[iI]'
Description=Getty on %I
UtmpIdentifier=%I
TTYPath=/dev/%I
ImportCredential=tty.virtual.%I.agetty.*:agetty.
ImportCredential=tty.virtual.%I.login.*:login.
```

`%I` is the same name with escapes undone. A template of your own, which greets its instance:

```sh runnable
printf '%s\n' '[Unit]' 'Description=Greet %i' '[Service]' 'Type=oneshot' 'ExecStart=/bin/echo "Hello, %i, from %n on %H"' | sudo tee /etc/systemd/system/greet@.service > /dev/null
sudo systemctl daemon-reload
```

```console runnable
$ sudo systemctl start greet@world greet@lab

$ sudo journalctl -u 'greet@*' --no-pager --output=cat --grep Hello
Hello, world, from greet@world.service on lab1
Hello, lab, from greet@lab.service on lab1
```

`%n` is the unit's full name, and `%H` the host's name; `systemd.unit(5)` lists every such **specifier**. `--output=cat` prints the messages alone, without the time and the process, and `--grep Hello` leaves out systemd's own lines about the start. An instance name cannot hold every character: `/` and spaces, among others, are written as `\x2f` and `\x20`, and `-` stands for `/` in names made from paths. **`systemd-escape`** does it:

```console runnable
$ systemd-escape 'my notes'
my\x20notes

$ systemd-escape --path /srv/notes
srv-notes

$ systemd-escape --template=greet@.service 'my notes'
greet@my\x20notes.service

$ systemd-escape --unescape 'my\x20notes'
my notes
```

`--path` turns a path into a name, the way mount units are named: `/srv/notes` is `srv-notes.mount`. `--template` makes the whole instance name. In the shell, quote a name with a `\` in it:

```console runnable
$ sudo systemctl start "$(systemd-escape --template=greet@.service 'my notes')"

$ sudo journalctl -u 'greet@my*' --no-pager --output=cat --grep Hello
Hello, my\x20notes, from greet@my\x20notes.service on lab1
```

`%i` kept the escape, `my\x20notes`; `%I` would have printed `my notes`.

```console runnable
$ exit
logout
```

```mistakes
- **Editing files in `/usr/lib/systemd/system`.** The next upgrade of the package puts its file back. Copy to `/etc/systemd/system`, or better, change the setting with a drop-in.
- **Forgetting `daemon-reload`.** systemd keeps running the unit it read before, and `status` warns that the file changed on disk.
- **Shell syntax in `ExecStart=`.** systemd runs the program itself, so `>`, `|`, `&&` and `*` are passed as arguments. Write `ExecStart=/bin/sh -c '...'` for a shell.
- **A relative path in `ExecStart=`.** systemd looks a bare name up in its own fixed list of folders, not your `PATH`. Write the full path.
- **`Type=simple` for a program that may be missing or fail at once.** The start succeeds and the unit fails after. `Type=exec` fails the start.
- **`Type=oneshot` with nothing to keep it active.** It ends `inactive`, and a unit that depends on it being up does not see it so. `RemainAfterExit=yes` keeps it `active`.
- **Trusting a unit because it started.** systemd ignores sections and settings it does not know. `systemd-analyze verify` names them.
```

```quiz
id: uf-precedence
question: "`cron.service` is in `/usr/lib/systemd/system`, `/run/systemd/system` and `/etc/systemd/system`. Which file does systemd use?"
options:
  - text: "The one in `/etc/systemd/system`, which comes first in `systemd-analyze unit-paths`"
    correct: true
  - "The one in `/usr/lib/systemd/system`, since packages own their units"
  - "The one in `/run/systemd/system`, since it is the newest"
  - "All three, read in turn, each changing the one before"
explanation: "With whole files of the same name, the first folder in the list wins: `/etc` before `/run` before `/usr/lib`. Only drop-ins in `.d` folders are read together."
```

```quiz
id: uf-daemon-reload
question: "You changed `ExecStart=` in `/etc/systemd/system/app.service` and ran `systemctl restart app`. The old command still runs. Why?"
options:
  - text: "systemd still has the unit it read before; `systemctl daemon-reload` makes it read the file again"
    correct: true
  - "A restart keeps the old command; `stop` and then `start` reads the new one"
  - "`/etc` files are read at boot only"
  - "The change needs `systemctl reenable app`"
explanation: "systemd reads unit files when it starts and at `daemon-reload`, and does not watch the folders. `systemctl status app` warns that the file changed on disk."
```

```quiz
id: uf-user
question: "A service's unit has no `User=` line. As which user does its program run?"
options:
  - text: "root"
    correct: true
  - "nobody"
  - "The user who ran `systemctl start`"
  - "A user systemd makes for the unit"
explanation: "A system service runs as root unless the unit says otherwise. `DynamicUser=yes` would make a user for the unit; `User=` names one."
```

```quiz
id: uf-type-exec
question: "`ExecStart=` names a program that is not installed. With which `Type=` does `systemctl start` itself fail?"
options:
  - text: "`exec`, which counts the start done only once the program has been run"
    correct: true
  - "`simple`, the default"
  - "Neither: both start, and the unit fails after"
  - "Only `forking`"
explanation: "`simple` counts the start done once systemd has forked, before it runs the program, so the start succeeds and the unit fails right after. `exec` waits for the program to be run."
```

```quiz
id: uf-oneshot
question: "A `Type=oneshot` unit sets up a firewall and exits. Which line makes it stay `active` until it is stopped?"
options:
  - text: "`RemainAfterExit=yes`"
    correct: true
  - "`Restart=always`"
  - "`Type=simple`"
  - "`WantedBy=multi-user.target`"
explanation: "With `RemainAfterExit=yes`, the unit stays `active (exited)` after its commands finish, and `stop` runs its `ExecStop=`. Without it, it is `inactive` once its job is done."
```

```quiz
id: uf-instance
question: "In `backup@.service`, `ExecStart=/usr/local/bin/backup %i`. What does `systemctl start backup@home.service` run?"
options:
  - text: "`/usr/local/bin/backup home`"
    correct: true
  - "`/usr/local/bin/backup backup@home.service`"
  - "`/usr/local/bin/backup %i`, since specifiers are for the shell"
  - "Nothing: an instance needs a file of its own, `backup@home.service`"
explanation: "`%i` is the instance name, the text between `@` and `.service`. `%n` would be the full unit name; one template file serves every instance."
```

```task
id: uf-write
title: A report server
goal: |
  Serve the folder `/srv/reports` of the lab machine on port 8082 of `127.0.0.1`, with `python3 -m http.server`, as a service named `reports-web`. It must run as a system user `reports`, which you make, start at boot, run now, and come back by itself if its program dies.
setup: |
  lab stop
  lab run "mkdir -p /srv/reports && echo 'Quarterly numbers are up.' > /srv/reports/q3.txt" > /dev/null 2>&1
hints:
  - "A line in a file in `/etc/sysusers.d`, such as `u reports - \"Reports\" /srv/reports`, and `sudo systemd-sysusers`, make the user. The folder is not there until you make it."
  - 'The unit goes in `/etc/systemd/system/reports-web.service`, with `User=`, `WorkingDirectory=`, `ExecStart=` and `Restart=` in `[Service]`, and `WantedBy=multi-user.target` in `[Install]`.'
  - '`sudo systemctl daemon-reload`, then `sudo systemctl enable --now reports-web`.'
checks:
  - name: the server serves the folder
    run: |
      lab run 'curl -s http://127.0.0.1:8082/q3.txt'
    expect: Quarterly numbers are up.
  - name: it runs as a system user reports
    run: |
      lab run 'p=$(systemctl show -p MainPID --value reports-web); u=$(ps -o user= -p "$p"); id=$(id -u reports); if [ "$u" = reports ] && [ "$id" -lt 1000 ]; then echo "reports, a system user"; else echo "user $u, uid $id"; fi'
    expect: reports, a system user
  - name: it is enabled, and restarts after a failure
    run: |
      lab run 'systemctl is-enabled reports-web; r=$(systemctl show -p Restart --value reports-web); [ "$r" = no ] && echo "Restart=no" || echo "restarts"'
    expect: |
      enabled
      restarts
solution: |
  lab run "mkdir -p /etc/sysusers.d && echo 'u reports - \"Reports\" /srv/reports' > /etc/sysusers.d/reports.conf && systemd-sysusers"
  lab run "printf '%s\n' '[Unit]' 'Description=Reports web server' '[Service]' 'Type=exec' 'User=reports' 'WorkingDirectory=/srv/reports' 'ExecStart=/usr/bin/python3 -m http.server 8082 --bind 127.0.0.1' 'Restart=on-failure' '[Install]' 'WantedBy=multi-user.target' > /etc/systemd/system/reports-web.service"
  lab run 'systemctl daemon-reload && systemctl enable --now reports-web && sleep 1'
```

```task
id: uf-template
title: One file, many units
goal: |
  On the lab machine, write a template unit `stamp@.service` that, each time an instance is started, writes the line `stamp INSTANCE` into `/var/tmp/stamp-INSTANCE.txt`, where INSTANCE is the instance name, and then counts as done. Then start the instances `alpha` and `beta`.
setup: |
  lab stop
hints:
  - 'A template file has `@` before `.service`, and reads its instance name as `%i`.'
  - '`ExecStart=` runs no shell. `ExecStart=/bin/sh -c "echo stamp %i > /var/tmp/stamp-%i.txt"` gives it one.'
  - "`Type=oneshot` counts the unit done once its command has exited. `sudo systemctl daemon-reload`, then `sudo systemctl start stamp@alpha stamp@beta`."
checks:
  - name: alpha and beta wrote their files
    run: |
      lab run 'cat /var/tmp/stamp-alpha.txt /var/tmp/stamp-beta.txt'
    expect: |
      stamp alpha
      stamp beta
  - name: a new instance works too
    run: |
      lab run 'systemctl start stamp@gamma && cat /var/tmp/stamp-gamma.txt'
    expect: stamp gamma
solution: |
  lab run "printf '%s\n' '[Unit]' 'Description=Stamp %i' '[Service]' 'Type=oneshot' 'ExecStart=/bin/sh -c \"echo stamp %i > /var/tmp/stamp-%i.txt\"' > /etc/systemd/system/stamp@.service"
  lab run 'systemctl daemon-reload && systemctl start stamp@alpha stamp@beta'
```

```task
id: uf-fix
title: A unit that does nothing
goal: |
  `report.service` on the lab machine should run `/usr/local/bin/report` once each time it is started, and that writes `/var/tmp/report.txt`. Starting it does nothing useful. Fix the unit file, so that `systemd-analyze verify` finds nothing wrong with it, and start it.
setup: |
  lab stop
  lab run "printf '%s\n' '#!/bin/sh' 'date +%F > /var/tmp/report.txt' 'echo report written' > /usr/local/bin/report && chmod +x /usr/local/bin/report && printf '%s\n' '[Unit]' 'Description=Daily report' '' '[Sevice]' 'Type=oneshot' 'ExecStrat=/usr/local/bin/report' > /etc/systemd/system/report.service && systemctl daemon-reload" > /dev/null 2>&1
hints:
  - '`sudo systemd-analyze verify /etc/systemd/system/report.service` names what systemd ignored.'
  - 'Section names and settings are spelled exactly: `[Service]` and `ExecStart=`.'
  - 'After the fix, `sudo systemctl daemon-reload`, then `sudo systemctl start report`.'
checks:
  - name: systemd-analyze verify finds nothing wrong
    run: |
      v=$(lab run 'systemd-analyze verify /etc/systemd/system/report.service 2>&1')
      if [ -z "$v" ]; then echo "no problems"; else echo "$v"; fi
    expect: no problems
  - name: starting the unit writes the report
    run: |
      lab run 'rm -f /var/tmp/report.txt; systemctl start report && test -s /var/tmp/report.txt && echo "report written"'
    expect: report written
solution: |
  lab run "sed -i -e 's/^\[Sevice\]/[Service]/' -e 's/^ExecStrat=/ExecStart=/' /etc/systemd/system/report.service"
  lab run 'systemd-analyze verify /etc/systemd/system/report.service'
  lab run 'systemctl daemon-reload && systemctl start report'
```
