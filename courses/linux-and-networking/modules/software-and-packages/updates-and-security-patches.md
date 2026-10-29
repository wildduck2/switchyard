---
id: updates-and-security-patches
title: Updates and security patches
summary: "Keep a machine patched. Tell security updates from other updates, read what an update fixes in its changelog, install security updates alone with unattended-upgrades and see when it runs, find the services that still run a library an update replaced and restart them with needrestart, and check installed files against their package with dpkg --verify."
minutes: 50
objectives:
  - Tell a security update from another update by its pocket, and read what it fixes, CVE by CVE, in the package's changelog
  - Install security updates alone with `unattended-upgrade`, read its configuration in `/etc/apt/apt.conf.d`, and say which timers run it
  - Find a process that still maps a library an upgrade replaced, in `/proc/PID/maps` and with `lsof`, and restart its service with `needrestart`
  - Check an installed package's files against the checksums dpkg recorded, with `dpkg --verify`, and put a changed file back with `apt install --reinstall`
sources:
  - title: "unattended-upgrade(8)"
    url: https://manpages.debian.org/unstable/unattended-upgrades/unattended-upgrade.8.en.html
  - title: "needrestart(1)"
    url: https://manpages.debian.org/unstable/needrestart/needrestart.1.en.html
  - title: "dpkg(1)"
    url: https://manpages.debian.org/unstable/dpkg/dpkg.1.en.html
  - title: "apt.conf(5)"
    url: https://manpages.debian.org/unstable/apt/apt.conf.5.en.html
  - title: "proc_pid_maps(5)"
    url: https://man7.org/linux/man-pages/man5/proc_pid_maps.5.html
  - title: "LPIC-1 objective 102.4: Use Debian package management"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "Ubuntu Server: automatic updates"
    url: https://ubuntu.com/server/docs/how-to/software/automatic-updates/
    kind: docs
    note: "Ubuntu's own guide to unattended-upgrades: which origins it takes, how to add one, blacklists, reboots and e-mail reports."
  - title: "Ubuntu security notices"
    url: https://ubuntu.com/security/notices
    kind: docs
    note: "Every Ubuntu security notice, with the CVEs it fixes and the package versions that fix them, for each release."
  - title: "Debian wiki: PeriodicUpdates"
    url: https://wiki.debian.org/PeriodicUpdates
    kind: docs
    note: "The APT::Periodic settings, the apt-daily timers that read them, and unattended-upgrades on Debian."
---

## A machine behind

A security update is a new version of a package that fixes a flaw someone could use against the machine. Ubuntu publishes them in the pocket `resolute-security`, and copies each into `resolute-updates`, which also has updates that fix other bugs. This lesson patches a machine that is behind, in the lab machine:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ mkdir -p ~/lab/software-and-packages/updates-and-security-patches; cd ~/lab/software-and-packages/updates-and-security-patches

$ sudo apt-get update -qq
```

To have something to patch, install the versions Ubuntu 26.04 was released with, the ones in `resolute`, of nginx, SQLite and python3-apt. `--allow-downgrades` lets apt go back where the machine has a newer one; the `debconf:` lines are the ones *apt* explained:

```console runnable
$ sudo apt-get install -y -qq --allow-downgrades nginx=1.28.3-2ubuntu1 nginx-common=1.28.3-2ubuntu1 sqlite3=3.46.1-9 libsqlite3-0=3.46.1-9 python3-apt=3.1.0ubuntu1 python-apt-common=3.1.0ubuntu1 > /dev/null
debconf: unable to initialize frontend: Dialog
debconf: (No usable dialog-like program is installed, so the dialog based frontend cannot be used. at /usr/share/perl5/Debconf/FrontEnd/Dialog.pm line 79, <STDIN> line 8.)
debconf: falling back to frontend: Readline
```

Many programs use SQLite's library to keep data in a file. Start one as a service, a Python program that opens a database and keeps it open. **`systemd-run --unit=NAME`** runs a command as a service with that name; *systemd* explains services:

```console runnable
$ sudo systemd-run --unit=notes python3 -c 'import sqlite3, time; db = sqlite3.connect("/var/tmp/notes.db"); time.sleep(86400)'
Running as unit: notes.service; invocation ID: 878d125e11794c0db8b4496087555470
```

Now ask apt what is behind:

```console runnable
$ apt list --upgradable
libsqlite3-0/resolute-updates,resolute-security 3.46.1-9ubuntu0.3 arm64 [upgradable from: 3.46.1-9]
nginx-common/resolute-updates,resolute-security 1.28.3-2ubuntu1.11 all [upgradable from: 1.28.3-2ubuntu1]
nginx/resolute-updates,resolute-security 1.28.3-2ubuntu1.11 arm64 [upgradable from: 1.28.3-2ubuntu1]
python-apt-common/resolute-updates 3.1.0ubuntu1.1 all [upgradable from: 3.1.0ubuntu1]
python3-apt/resolute-updates 3.1.0ubuntu1.1 arm64 [upgradable from: 3.1.0ubuntu1]
sqlite3/resolute-updates,resolute-security 3.46.1-9ubuntu0.3 arm64 [upgradable from: 3.46.1-9]
```

Each line names the pockets the new version is in. nginx and SQLite have theirs in `resolute-security` and `resolute-updates`: security updates. python3-apt's is in `resolute-updates` alone, a fix for a bug that is not a security flaw.

## What an update fixes

Every Debian package keeps a changelog, newest entry first, in `/usr/share/doc/PACKAGE/changelog.Debian.gz`. **`apt changelog`** fetches the new version's from Ubuntu's servers:

```console runnable
$ apt changelog nginx
Ign:1 https://changelogs.ubuntu.com nginx 1.28.3-2ubuntu1.11 Changelog
Ign:1 https://changelogs.ubuntu.com nginx 1.28.3-2ubuntu1.11 Changelog
Ign:1 https://changelogs.ubuntu.com nginx 1.28.3-2ubuntu1.11 Changelog
Err:1 https://changelogs.ubuntu.com nginx 1.28.3-2ubuntu1.11 Changelog
  Temporary failure resolving 'changelogs.ubuntu.com'
  Changelog unavailable for nginx=1.28.3-2ubuntu1.11 (Temporary failure resolving 'changelogs.ubuntu.com')
Error: Failed to fetch https://changelogs.ubuntu.com/changelogs/pool/main/n/nginx/nginx_1.28.3-2ubuntu1.11/changelog  Changelog unavailable for nginx=1.28.3-2ubuntu1.11 (Temporary failure resolving 'changelogs.ubuntu.com')
```

The lab machine has no network, so the fetch fails. The new package has the file too, and *dpkg* showed how to take one apart:

```console runnable
$ apt download nginx-common
Get:1 file:/srv/ubuntu resolute-updates/main arm64 nginx-common all 1.28.3-2ubuntu1.11 [37.9 kB]

$ dpkg-deb -x nginx-common_1.28.3-2ubuntu1.11_all.deb new

$ zcat new/usr/share/doc/nginx-common/changelog.Debian.gz | head -n 16
nginx (1.28.3-2ubuntu1.11) resolute-security; urgency=medium

  * SECURITY UPDATE: DoS and possible code execution via map directive
    - debian/patches/CVE-2026-42533.patch: fix DoS and possible code execution
      via map directive in src/http/modules/ngx_http_fastcgi_module.c,
      src/http/modules/ngx_http_grpc_module.c,
      src/http/modules/ngx_http_index_module.c,
      src/http/modules/ngx_http_proxy_module.c,
      src/http/modules/ngx_http_rewrite_module.c,
      src/http/modules/ngx_http_scgi_module.c,
      src/http/modules/ngx_http_try_files_module.c,
      src/http/modules/ngx_http_uwsgi_module.c, src/http/ngx_http_script.c,
      src/http/ngx_http_script.h, src/stream/ngx_stream_script.c,
      src/stream/ngx_stream_script.h.
    - CVE-2026-42533
```

An entry starts with the package, the version in parentheses, the pocket and how urgent it is. Its lines starting with `*` say what changed; for a security update, the patch and the **CVE**, the number every security flaw gets in a public catalogue, so that one flaw has one name everywhere. The entry ends with who made it and when. The first line of each entry starts with the package's name, so the versions are easy to list, newest first:

```console runnable
$ zcat new/usr/share/doc/nginx-common/changelog.Debian.gz | grep '^nginx (' | head -n 12
nginx (1.28.3-2ubuntu1.11) resolute-security; urgency=medium
nginx (1.28.3-2ubuntu1.10) resolute-security; urgency=medium
nginx (1.28.3-2ubuntu1.9) resolute-security; urgency=medium
nginx (1.28.3-2ubuntu1.8) resolute-security; urgency=medium
nginx (1.28.3-2ubuntu1.7) resolute-security; urgency=medium
nginx (1.28.3-2ubuntu1.6) resolute-security; urgency=medium
nginx (1.28.3-2ubuntu1.5) resolute-security; urgency=medium
nginx (1.28.3-2ubuntu1.4) resolute-security; urgency=medium
nginx (1.28.3-2ubuntu1.3) resolute-security; urgency=medium
nginx (1.28.3-2ubuntu1.2) resolute-security; urgency=medium
nginx (1.28.3-2ubuntu1.1) resolute-security; urgency=medium
nginx (1.28.3-2ubuntu1) resolute; urgency=low

$ zcat new/usr/share/doc/nginx-common/changelog.Debian.gz | sed '/^nginx (1.28.3-2ubuntu1)/,$d' | grep -o 'CVE-[0-9]*-[0-9]*' | sort -u
CVE-2026-40460
CVE-2026-40701
CVE-2026-42055
CVE-2026-42533
CVE-2026-42934
CVE-2026-42945
CVE-2026-42946
CVE-2026-48142
CVE-2026-49975
CVE-2026-56434
CVE-2026-60005
CVE-2026-9256
```

The installed version is the twelfth: eleven updates came after the release. Everything above its entry is what the upgrade brings, and `sed '/RE/,$d'` deletes from the first line that matches to the end, which leaves just those entries. Ubuntu's security notices, linked below, say for each CVE which versions fix it on each release.

## Security updates alone

`apt upgrade` takes every update. **unattended-upgrades** takes only the ones from the origins it allows, and is what Ubuntu runs on its own every day:

```console runnable
$ sudo apt-get install -y -qq unattended-upgrades > /dev/null
debconf: unable to initialize frontend: Dialog
debconf: (No usable dialog-like program is installed, so the dialog based frontend cannot be used. at /usr/share/perl5/Debconf/FrontEnd/Dialog.pm line 79, <STDIN> line 3.)
debconf: falling back to frontend: Readline

$ cat /etc/apt/apt.conf.d/20auto-upgrades
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";

$ grep -v -E '^\s*//|^\s*$' /etc/apt/apt.conf.d/50unattended-upgrades
Unattended-Upgrade::Allowed-Origins {
	"${distro_id}:${distro_codename}";
	"${distro_id}:${distro_codename}-security";
	"${distro_id}ESMApps:${distro_codename}-apps-security";
	"${distro_id}ESM:${distro_codename}-infra-security";
};
Unattended-Upgrade::Package-Blacklist {
};
Unattended-Upgrade::DevRelease "auto";
```

The files in **`/etc/apt/apt.conf.d/`** set apt's options, `NAME "VALUE";` each, and apt reads them in the order of their names. `20auto-upgrades` turns the daily work on: `Update-Package-Lists "1"` refreshes the lists every day, and `Unattended-Upgrade "1"` runs unattended-upgrades every day. `50unattended-upgrades` says what it takes, its comments removed here by `grep -v`. **`Allowed-Origins`** lists `ORIGIN:SUITE` pairs: `${distro_id}` is `Ubuntu`, and `${distro_codename}` is `resolute`, so it takes the release pocket, which changes no more once the release is out, and the security pocket. The two `ESM` lines are Ubuntu Pro's extra security pockets, which this machine does not have. `Package-Blacklist` names packages it must never upgrade.

**`--dry-run`** says what it would do, and `-v` says it on the terminal:

```console runnable
$ sudo unattended-upgrade --dry-run -v
Checking if system is running on battery is skipped. Please install powermgmt-base package to check power status and skip installing updates when the system is running on battery.
Checking if connection is metered is skipped. Please install python3-gi package to detect metered connections and skip downloading updates.
Could not figure out development release: Distribution data outdated. Please check for an update for distro-info-data. See /usr/share/doc/distro-info-data/README.Debian for details.
Starting unattended upgrades script
Allowed origins are: o=Ubuntu,a=resolute, o=Ubuntu,a=resolute-security, o=UbuntuESMApps,a=resolute-apps-security, o=UbuntuESM,a=resolute-infra-security
Initial blacklist:
Initial whitelist (not strict):
Option --dry-run given, *not* performing real actions
Packages that will be upgraded: libsqlite3-0 nginx nginx-common sqlite3
Writing dpkg log to /var/log/unattended-upgrades/unattended-upgrades-dpkg.log
Preconfiguring packages ...
Preconfiguring packages ...
/usr/bin/dpkg --status-fd 10 --no-triggers --unpack --auto-deconfigure /srv/ubuntu/pool/main/n/nginx/nginx_1.28.3-2ubuntu1.11_arm64.deb /srv/ubuntu/pool/main/n/nginx/nginx-common_1.28.3-2ubuntu1.11_all.deb
/usr/bin/dpkg --status-fd 10 --configure --pending
/usr/bin/dpkg --status-fd 10 --no-triggers --unpack --auto-deconfigure /srv/ubuntu/pool/main/s/sqlite3/sqlite3_3.46.1-9ubuntu0.3_arm64.deb /srv/ubuntu/pool/main/s/sqlite3/libsqlite3-0_3.46.1-9ubuntu0.3_arm64.deb
/usr/bin/dpkg --status-fd 10 --configure --pending
All upgrades installed
The list of kept packages can't be calculated in dry-run mode.
```

- The first two lines are checks it skips because a package is missing: it does not install updates on a laptop's battery, or download over a metered connection, when it can tell.
- The warning comes from the check `DevRelease "auto"` asks for, of whether this release is still in development. It reads Ubuntu's list of releases, which ends with 26.10, out since October, so it finds no release in development.
- `Allowed origins` spells out the configuration, as `o=` origin and `a=` suite, the fields of the `Release` file *Holds, pins and alternatives* pinned with.
- `Packages that will be upgraded` names nginx and SQLite, and not python3-apt, whose update is in `resolute-updates`.
- The `dpkg` lines are the commands it would run. It installs packages in sets that need each other, nginx's two and SQLite's two, each with a dpkg run to unpack and one to configure.

Without `--dry-run` it installs them, and prints dpkg's lines for each set between `Log started` and `Log ended`:

```console runnable
$ sudo unattended-upgrade -v
Checking if system is running on battery is skipped. Please install powermgmt-base package to check power status and skip installing updates when the system is running on battery.
Checking if connection is metered is skipped. Please install python3-gi package to detect metered connections and skip downloading updates.
Could not figure out development release: Distribution data outdated. Please check for an update for distro-info-data. See /usr/share/doc/distro-info-data/README.Debian for details.
Starting unattended upgrades script
Allowed origins are: o=Ubuntu,a=resolute, o=Ubuntu,a=resolute-security, o=UbuntuESMApps,a=resolute-apps-security, o=UbuntuESM,a=resolute-infra-security
Initial blacklist:
Initial whitelist (not strict):
Packages that will be upgraded: libsqlite3-0 nginx nginx-common sqlite3
Writing dpkg log to /var/log/unattended-upgrades/unattended-upgrades-dpkg.log
(Reading database ... 31022 files and directories currently installed.)
Preparing to unpack .../nginx_1.28.3-2ubuntu1.11_arm64.deb ...
Unpacking nginx (1.28.3-2ubuntu1.11) over (1.28.3-2ubuntu1) ...
Preparing to unpack .../nginx-common_1.28.3-2ubuntu1.11_all.deb ...
Unpacking nginx-common (1.28.3-2ubuntu1.11) over (1.28.3-2ubuntu1) ...
Setting up nginx-common (1.28.3-2ubuntu1.11) ...
Setting up nginx (1.28.3-2ubuntu1.11) ...
 * Upgrading binary nginx                                                [ OK ]
Processing triggers for man-db (2.13.1-1build1) ...
Log ended: 2026-10-29  13:12:50

Log started: 2026-10-29  13:12:50
(Reading database ... 31022 files and directories currently installed.)
Preparing to unpack .../sqlite3_3.46.1-9ubuntu0.3_arm64.deb ...
Unpacking sqlite3 (3.46.1-9ubuntu0.3) over (3.46.1-9) ...
Preparing to unpack .../libsqlite3-0_3.46.1-9ubuntu0.3_arm64.deb ...
Unpacking libsqlite3-0:arm64 (3.46.1-9ubuntu0.3) over (3.46.1-9) ...
Setting up libsqlite3-0:arm64 (3.46.1-9ubuntu0.3) ...
Setting up sqlite3 (3.46.1-9ubuntu0.3) ...
Processing triggers for man-db (2.13.1-1build1) ...
Processing triggers for libc-bin (2.43-2ubuntu2.4) ...
All upgrades installed

$ apt list --upgradable
python-apt-common/resolute-updates 3.1.0ubuntu1.1 all [upgradable from: 3.1.0ubuntu1]
python3-apt/resolute-updates 3.1.0ubuntu1.1 arm64 [upgradable from: 3.1.0ubuntu1]
```

python3-apt is the one left, for `apt upgrade` when you choose. unattended-upgrades logs each run in `/var/log/unattended-upgrades/`, which only root and the group `adm` can read:

```console runnable
$ sudo tail -n 3 /var/log/unattended-upgrades/unattended-upgrades.log
2026-10-29 13:12:48,547 INFO Packages that will be upgraded: libsqlite3-0 nginx nginx-common sqlite3
2026-10-29 13:12:48,547 INFO Writing dpkg log to /var/log/unattended-upgrades/unattended-upgrades-dpkg.log
2026-10-29 13:12:50,507 INFO All upgrades installed
```

## When it runs

`20auto-upgrades` set two of the **`APT::Periodic`** options. **`apt-config dump`** prints the options apt ends up with, from every file:

```console runnable
$ apt-config dump APT::Periodic
APT::Periodic "";
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
```

The numbers are days between runs. Two systemd **timers** start the runs, `apt-daily.timer` and `apt-daily-upgrade.timer`:

```console runnable
$ systemctl list-unit-files 'apt-daily*'
UNIT FILE                 STATE    PRESET
apt-daily-upgrade.service static   -
apt-daily.service         static   -
apt-daily-upgrade.timer   disabled enabled
apt-daily.timer           disabled enabled

4 unit files listed.

$ systemctl cat apt-daily.timer apt-daily-upgrade.timer
# /usr/lib/systemd/system/apt-daily.timer
[Unit]
Description=Daily apt download activities

[Timer]
OnCalendar=*-*-* 6,18:00
RandomizedDelaySec=12h
Persistent=true

[Install]
WantedBy=timers.target

# /usr/lib/systemd/system/apt-daily-upgrade.timer
[Unit]
Description=Daily apt upgrade and clean activities
After=apt-daily.timer

[Timer]
OnCalendar=*-*-* 6:00
RandomizedDelaySec=60m
Persistent=true

[Install]
WantedBy=timers.target
```

A timer starts the service of its name at the times `OnCalendar` gives: `apt-daily` at 6:00 and 18:00 refreshes the lists and downloads, and `apt-daily-upgrade` at 6:00 installs, through unattended-upgrades. `RandomizedDelaySec` adds a random wait, so that millions of machines do not all ask Ubuntu's servers at once, and `Persistent=true` runs a missed run when the machine starts. Both are `disabled` in this machine, though the `PRESET` column says Ubuntu's own choice is `enabled`, which a stock install follows. `sudo systemctl enable --now apt-daily.timer apt-daily-upgrade.timer` would turn them on; *systemd* explains timers.

## Programs that still run the old code

SQLite was upgraded, and the service `notes` started before that. Each process's **`/proc/PID/maps`** lists the files it has mapped into its memory, libraries among them, and the sixth field is the file's name:

```console runnable
$ pid=$(systemctl show -p MainPID --value notes); echo $pid
434

$ sudo awk '/sqlite/ { print $6, $7 }' /proc/$pid/maps | sort -u
/usr/lib/aarch64-linux-gnu/libsqlite3.so.0.8.6 (deleted)
/usr/lib/python3.14/lib-dynload/_sqlite3.cpython-314-aarch64-linux-gnu.so
```

`(deleted)` is the kernel's mark for a file that no longer has a name. dpkg installs a new library under a new name and renames it over the old one, so the old file loses its name, while a process that has it mapped keeps it. This process still runs the old SQLite, flaw and all, until it starts again. **`lsof`**, which lists the files processes have open, marks such a mapping `DEL`:

```console runnable
$ sudo lsof -p $pid | grep DEL
python3 434 root DEL    REG              0,141              148 /usr/lib/aarch64-linux-gnu/libsqlite3.so.0.8.6
```

**needrestart** finds every such process for you and says which service it belongs to:

```console runnable
$ sudo apt-get install -y -qq needrestart > /dev/null
debconf: unable to initialize frontend: Dialog
debconf: (No usable dialog-like program is installed, so the dialog based frontend cannot be used. at /usr/share/perl5/Debconf/FrontEnd/Dialog.pm line 79, <STDIN> line 7.)
debconf: falling back to frontend: Readline

$ sudo needrestart -b
NEEDRESTART-VER: 3.11
NEEDRESTART-SVC: notes.service
```

`-b` is batch mode, lines for scripts: `NEEDRESTART-SVC` names a service to restart. **`-r l`** only lists, in words:

```console runnable
$ sudo needrestart -r l
debconf: unable to initialize frontend: Dialog
debconf: (No usable dialog-like program is installed, so the dialog based frontend cannot be used. at /usr/share/perl5/Debconf/FrontEnd/Dialog.pm line 79.)
debconf: falling back to frontend: Readline
Scanning processes...
Scanning candidates...

Services to be restarted:
 systemctl restart notes.service

No containers need to be restarted.

No user sessions are running outdated binaries.

No VM guests are running outdated hypervisor (qemu) binaries on this host.
```

The `debconf:` lines come first because needrestart asks its questions through debconf when it runs at a terminal; with `-r l` it has none to ask. Restart the service, and ask again:

```console runnable
$ sudo systemctl restart notes

$ sudo needrestart -b
NEEDRESTART-VER: 3.11
```

needrestart also put **`/etc/apt/apt.conf.d/99needrestart`** in place, so it runs after each install from now on, though not during the install that put it there: apt read its configuration before the file existed. When apt runs with no terminal, as in unattended-upgrades' daily run, needrestart restarts the services it finds itself, and prints `Restarting services...` with the command for each. A new kernel or a new C library is different: the machine runs the old one until it reboots, and Ubuntu writes **`/var/run/reboot-required`** to say so. The lab machine runs on the node's kernel and has none of its own.

## Check files with dpkg --verify

dpkg keeps a checksum of every file each package installed, in `/var/lib/dpkg/info/PACKAGE.md5sums`. **`dpkg --verify`** checks the files against them, and prints a line only for a file that differs:

```console runnable
$ sudo apt-get install -y -qq hello > /dev/null
debconf: unable to initialize frontend: Dialog
debconf: (No usable dialog-like program is installed, so the dialog based frontend cannot be used. at /usr/share/perl5/Debconf/FrontEnd/Dialog.pm line 79, <STDIN> line 1.)
debconf: falling back to frontend: Readline
Scanning processes...

$ sudo dpkg --verify nginx-common hello
```

Change a conffile, and append one byte to the program `hello`:

```console runnable
$ echo '# changed' | sudo tee -a /etc/nginx/nginx.conf > /dev/null

$ printf x | sudo tee -a /usr/bin/hello > /dev/null

$ sudo dpkg --verify nginx-common hello
??5?????? c /etc/nginx/nginx.conf
??5??????   /usr/bin/hello

$ hello
Hello, world!
```

Each line has nine characters, then `c` for a conffile, then the file. Each character is one test, `.` for passed and `?` for not done; `5` in the third place says the checksum differs. dpkg records checksums only, so it does the third test alone. The program still runs: the byte is past its end, and only the checksum tells. The checksum dpkg compared with:

```console runnable
$ head -n 1 /var/lib/dpkg/info/hello.md5sums
3aa32416fef6563810e9013d785aaddd  usr/bin/hello

$ md5sum /usr/bin/hello
6c5c3ffa7d9ae8cac288660b7e8b5e14  /usr/bin/hello
```

A conffile is yours to change, and dpkg keeps your change. A changed program is a broken install, or someone's work. **`apt install --reinstall`** unpacks the package again, which puts its files back:

```console runnable
$ sudo apt-get install -y -qq --reinstall hello > /dev/null
debconf: unable to initialize frontend: Dialog
debconf: (No usable dialog-like program is installed, so the dialog based frontend cannot be used. at /usr/share/perl5/Debconf/FrontEnd/Dialog.pm line 79, <STDIN> line 1.)
debconf: falling back to frontend: Readline
Scanning processes...

$ sudo dpkg --verify hello

$ sudo dpkg --verify
??5?????? c /etc/nginx/nginx.conf
```

`Scanning processes...` is needrestart, which ran after the install, as `99needrestart` says, and found nothing to restart. With no name, `--verify` checks every package; only your change to `nginx.conf` is left. Someone who can change `/usr/bin/hello` can change `hello.md5sums` too, so this finds accidents and careless intruders. Tools such as AIDE, in *System security*, keep their checksums away from the machine they check.

```console runnable
$ exit
logout
```

```mistakes
- **`apt upgrade` for security updates alone.** It takes every update. `unattended-upgrade` takes the origins in `Allowed-Origins`, the security pocket among them.
- **Upgrading and not restarting.** A running program keeps the library it started with, `(deleted)` in its `/proc/PID/maps`. Restart what `needrestart` names, and reboot for a new kernel.
- **`apt install PACKAGE` to repair a changed file.** apt says the package is already the newest version and does nothing. `apt install --reinstall` unpacks it again.
- **Reading `dpkg --verify` lines for conffiles as damage.** A `c` line is a configuration file someone changed, which dpkg keeps.
- **Trusting `dpkg --verify` after a break-in.** The checksums are on the same machine, and can be changed with the files.
- **Expecting `apt changelog` offline.** It fetches from Ubuntu's servers. The installed package's changelog is in `/usr/share/doc/PACKAGE/changelog.Debian.gz`, and a downloaded one's in its files.
```

```quiz
id: up-pocket
question: "`apt list --upgradable` shows `python3-apt/resolute-updates 3.1.0ubuntu1.1` and `nginx/resolute-updates,resolute-security 1.28.3-2ubuntu1.11`. Which is a security update?"
options:
  - text: "nginx's, since its version is in `resolute-security`"
    correct: true
  - "python3-apt's, since `resolute-updates` has the newest fixes"
  - "Both, since every update is in `resolute-updates`"
  - "Neither: only `unattended-upgrade --dry-run` can tell"
explanation: "Ubuntu publishes security updates in the security pocket and copies them into `-updates`. A version in `-updates` alone fixes some other bug."
```

```quiz
id: up-origins
question: "`Allowed-Origins` lists `${distro_id}:${distro_codename}` and `${distro_id}:${distro_codename}-security`. On Ubuntu 26.04, what does `unattended-upgrade` install?"
options:
  - text: "Updates from the `resolute` and `resolute-security` suites of origin Ubuntu, and none from `resolute-updates` alone"
    correct: true
  - "Every update apt lists"
  - "Only updates whose changelog names a CVE"
  - "Nothing until `apt upgrade` has run once"
explanation: "The variables become `Ubuntu` and `resolute`, and each pair is an `ORIGIN:SUITE` the run may take versions from."
```

```quiz
id: up-timers
question: "On a stock Ubuntu, what makes unattended-upgrades run every day?"
options:
  - text: "`apt-daily-upgrade.timer`, which runs `apt.systemd.daily install`, which runs it when `APT::Periodic::Unattended-Upgrade` is set"
    correct: true
  - "A line in root's crontab"
  - "`apt update`, which installs security updates as it reads the lists"
  - "needrestart, after each install"
explanation: "`apt-daily.timer` refreshes the lists and downloads; `apt-daily-upgrade.timer` installs. The `APT::Periodic` options in `20auto-upgrades` say whether each step runs."
```

```quiz
id: up-deleted
question: "After an upgrade of libsqlite3-0, a service's `/proc/PID/maps` shows `libsqlite3.so.0.8.6 (deleted)`. What does it mean?"
options:
  - text: "The process still runs the old library, whose file lost its name in the upgrade; restarting the service loads the new one"
    correct: true
  - "The library is missing, and the service will crash on its next call into it"
  - "The upgrade failed, and the package must be reinstalled"
  - "The process has finished with the library"
explanation: "A mapped file stays in use after its name goes. needrestart finds such processes and names their services."
```

```quiz
id: up-checksum
question: "`sudo dpkg --verify` prints `??5??????   /usr/bin/hello`. What does it say, and what fixes it?"
options:
  - text: "The file's checksum differs from the one dpkg recorded. `sudo apt install --reinstall hello` puts the package's file back"
    correct: true
  - "The file's permissions changed. `chmod 755 /usr/bin/hello` fixes it"
  - "The file is a conffile you changed. Nothing needs fixing"
  - "The package is half-installed. `dpkg --configure -a` fixes it"
explanation: "`5` in the third place is the checksum test, and `?` marks tests dpkg did not run. A conffile would have `c` before the name."
```

```quiz
id: up-changelog
question: "nginx `1.28.3-2ubuntu1` is installed. How do you list the CVEs the upgrade to `1.28.3-2ubuntu1.11` fixes, from its changelog?"
options:
  - text: "Take the entries above the one for `1.28.3-2ubuntu1`, and pick out the `CVE-` numbers in them"
    correct: true
  - "Every `CVE-` number in the changelog"
  - "The `CVE-` numbers in the installed version's entry"
  - "`apt-cache policy nginx`"
explanation: "The changelog is newest first, and each entry belongs to one version. The installed version's entry and the ones below it are already on the machine."
```

```task
id: up-security
title: Security updates, and only those
goal: |
  The lab machine is behind. Install every security update it is missing, and no other update: python3-apt's update is a bug fix, which waits until you have tested it.
setup: |
  lab stop
  lab run 'apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --allow-downgrades nginx=1.28.3-2ubuntu1 nginx-common=1.28.3-2ubuntu1 sqlite3=3.46.1-9 libsqlite3-0=3.46.1-9 python3-apt=3.1.0ubuntu1 python-apt-common=3.1.0ubuntu1' > /dev/null 2>&1
hints:
  - '`apt list --upgradable` names the pockets each update is in. A security update is in `resolute-security`.'
  - '`sudo apt install unattended-upgrades`, then `sudo unattended-upgrade --dry-run -v` says what it would install.'
  - 'Without `--dry-run`, `sudo unattended-upgrade -v` installs them. Naming the packages with `apt-get install --only-upgrade` works too.'
checks:
  - name: nginx and SQLite have their security updates
    run: |
      lab run "dpkg-query -W -f '\${Package} \${Version}\n' nginx nginx-common sqlite3 libsqlite3-0"
    expect: |
      libsqlite3-0 3.46.1-9ubuntu0.3
      nginx 1.28.3-2ubuntu1.11
      nginx-common 1.28.3-2ubuntu1.11
      sqlite3 3.46.1-9ubuntu0.3
  - name: python3-apt is still at the release's version
    run: |
      lab run "dpkg-query -W -f '\${Package} \${Version}\n' python3-apt python-apt-common"
    expect: |
      python-apt-common 3.1.0ubuntu1
      python3-apt 3.1.0ubuntu1
solution: |
  lab run 'DEBIAN_FRONTEND=noninteractive apt-get install -y -q unattended-upgrades'
  lab run 'unattended-upgrade -v'
  lab run 'apt list --upgradable'
```

```task
id: up-verify
title: A changed program
goal: |
  In the lab machine, a program that a package installed was changed after it was installed. Find it with dpkg, and put the package's own copy back, keeping the package installed.
setup: |
  lab stop
  lab run 'apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq hello sl ed && printf x >> /usr/bin/ed' > /dev/null 2>&1
hints:
  - '`sudo dpkg --verify` checks every package, and prints a line for each file that differs from its package.'
  - 'A `5` in the third place means the checksum differs. `dpkg -S FILE` names the package the file belongs to.'
  - '`sudo apt install --reinstall PACKAGE` unpacks the package again.'
checks:
  - name: dpkg --verify finds no changed program
    run: |
      v=$(lab run 'dpkg --verify' | grep -v '^.\{9\} c ')
      if [ -z "$v" ]; then echo "no changed files"; else echo "$v"; fi
    expect: no changed files
  - name: ed is installed
    run: |
      lab run "dpkg-query -W -f '\${db:Status-Status}\n' ed"
    expect: installed
solution: |
  lab run 'dpkg --verify'
  lab run 'apt-get install -y -q --reinstall ed'
  lab run 'dpkg --verify'
```

```task
id: up-restart
title: A service on the old library
goal: |
  In the lab machine, SQLite's library was upgraded under a service that was running. Find the service and make it run the new library. It must still be running when you are done.
setup: |
  lab stop
  lab run "printf '%s\n' 'import sqlite3, time' 'db = sqlite3.connect(\"/var/tmp/ledger.db\")' 'time.sleep(86400)' > /usr/local/bin/ledger.py && printf '%s\n' '[Service]' 'ExecStart=/usr/bin/python3 /usr/local/bin/ledger.py' > /etc/systemd/system/ledger.service" > /dev/null 2>&1
  lab run 'apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --allow-downgrades sqlite3=3.46.1-9 libsqlite3-0=3.46.1-9 && systemctl daemon-reload && systemctl start ledger && sleep 1 && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --only-upgrade sqlite3 libsqlite3-0' > /dev/null 2>&1
hints:
  - 'A process that still runs a replaced library shows it as `(deleted)` in `/proc/PID/maps`.'
  - '`sudo apt install needrestart`, then `sudo needrestart -b`, names the service.'
  - '`sudo systemctl restart SERVICE` starts it again on the new library.'
checks:
  - name: no process maps a deleted libsqlite3
    run: |
      n=$(lab run "grep -l 'libsqlite3[^ ]* (deleted)' /proc/[0-9]*/maps 2>/dev/null" | wc -l)
      echo "$n processes map a deleted libsqlite3" | sed 's/^ *//'
    expect: 0 processes map a deleted libsqlite3
  - name: ledger is running
    run: |
      lab run 'systemctl is-active ledger'
    expect: active
solution: |
  lab run "grep -l 'libsqlite3[^ ]* (deleted)' /proc/[0-9]*/maps"
  lab run 'systemctl restart ledger'
  lab run 'systemctl is-active ledger'
```
