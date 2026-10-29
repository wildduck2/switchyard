---
id: apt
title: apt
summary: "Install, upgrade, remove and purge packages with apt. Read the plan apt prints before saying yes, see which packages apt marks as installed automatically and what autoremove does with them, install a version of your choice and upgrade it, see what remove leaves that purge takes, find what apt did in its logs, and use apt-get in scripts."
minutes: 50
objectives:
  - Read the plan `apt install` prints, with the packages it installs, upgrades and removes and their sizes, before saying yes or no, and simulate it with `-s`
  - Install, upgrade, remove and purge packages with `apt`, and install a version of your choice with `NAME=VERSION`
  - Say what `remove` leaves that `purge` takes, find packages in state `rc`, and say what `autoremove` takes from apt's automatic marks
  - Say what `upgrade` and `full-upgrade` may do that the other may not
  - Find what apt and dpkg did in `/var/log/apt/history.log` and `/var/log/dpkg.log`, and use `apt-get` in scripts
sources:
  - title: "apt(8)"
    url: https://manpages.debian.org/unstable/apt/apt.8.en.html
  - title: "apt-get(8)"
    url: https://manpages.debian.org/unstable/apt/apt-get.8.en.html
  - title: "apt-mark(8)"
    url: https://manpages.debian.org/unstable/apt/apt-mark.8.en.html
  - title: "apt-patterns(7)"
    url: https://manpages.debian.org/unstable/apt/apt-patterns.7.en.html
  - title: "dpkg(1)"
    url: https://manpages.debian.org/unstable/dpkg/dpkg.1.en.html
  - title: "debconf(7)"
    url: https://manpages.debian.org/unstable/debconf-doc/debconf.7.en.html
  - title: "LPIC-1 objective 102.4: Use Debian package management"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "The Debian Administrator's Handbook: the APT tools"
    url: https://debian-handbook.info/browse/stable/apt.html
    kind: docs
    note: "A chapter on apt, apt-get and apt-cache, with what each command does and the cases where they differ."
  - title: "Debian Reference: Debian package management"
    url: https://www.debian.org/doc/manuals/debian-reference/ch02.en.html
    kind: docs
    note: "The package system from the bottom up, with a table of apt, apt-get and aptitude commands side by side."
---

## apt and apt-get

*Packages and repositories* took a package apart and followed the chain from a repository to the machine. This lesson installs and removes packages with **apt**, the program almost everyone uses for it. It has two older relatives, and all three share one library and one configuration:

- **`apt-get`** installs, upgrades and removes, and **`apt-cache`** searches and shows. Their options and their output stay the same from one release to the next, so scripts use them.
- **`apt`** does the jobs of both, with the commands people use most, a progress bar and colors. Its manual page says it "may change behavior between versions", so it is for people at a terminal.

The lessons in this module change the system, so they run in the lab machine:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ mkdir -p ~/lab/software-and-packages/apt; cd ~/lab/software-and-packages/apt
```

apt works from the lists of packages that `apt update` downloads, and the lab machine starts with none, so every session starts with it:

```console runnable
$ sudo apt update
Get:1 file:/srv/ubuntu resolute InRelease [2382 B]
Get:2 file:/srv/ubuntu resolute-updates InRelease [2390 B]
Get:3 file:/srv/ubuntu resolute-security InRelease [2391 B]
Get:1 file:/srv/ubuntu resolute InRelease [2382 B]
Get:2 file:/srv/ubuntu resolute-updates InRelease [2390 B]
Get:3 file:/srv/ubuntu resolute-security InRelease [2391 B]
Get:4 file:/srv/ubuntu resolute/main arm64 Packages [9182 B]
Get:5 file:/srv/ubuntu resolute/universe arm64 Packages [1159 B]
Get:6 file:/srv/ubuntu resolute-updates/main arm64 Packages [3163 B]
Get:7 file:/srv/ubuntu resolute-security/main arm64 Packages [2280 B]
All packages are up to date.
```

Each `Get` line is one file read, as *Packages and repositories* showed: the `InRelease` of each suite, then its `Packages` indexes. **`All packages are up to date.`** says that nothing installed has a newer version in these lists.

## Read the plan first

`sl` is in the copy of the archive, and not on the machine. Before installing anything, you can ask apt what it would do. **`-s`**, for simulate, prints the plan and changes nothing, and needs no `sudo`:

```console runnable
$ apt install -s sl
NOTE: This is only a simulation!
      apt needs root privileges for real execution.
      Keep also in mind that locking is deactivated,
      so don't depend on the relevance to the real current situation!

Installing:
  sl

Installing dependencies:
  libncurses6

Summary:
  Upgrading: 0, Installing: 2, Removing: 0, Not Upgrading: 0
Inst libncurses6 (6.6+20251231-1 Ubuntu:26.04/resolute [arm64])
Inst sl (5.02-1build1 Ubuntu:26.04/resolute [arm64])
Conf libncurses6 (6.6+20251231-1 Ubuntu:26.04/resolute [arm64])
Conf sl (5.02-1build1 Ubuntu:26.04/resolute [arm64])
```

apt starts by saying it is only a simulation, run as a normal user, so it took no lock and someone else could be changing the system as it reads it. Then comes the plan:

- **`Installing:`** is what you asked for, `sl`.
- **`Installing dependencies:`** is what `sl` needs and the machine lacks. `sl` draws on the terminal with the ncurses library, which is `libncurses6`. Its `Depends` field names it, as *Packages and repositories* showed in the control file.
- **`Summary:`** counts what changes: packages upgraded, installed, removed, and upgradable packages left as they are.

The **`Inst`** lines are what dpkg would unpack, in order, with the version and the repository each comes from, and the **`Conf`** lines what it would then configure. Dependencies go first, so `libncurses6` is configured before `sl`, which needs it.

Without `-s`, apt prints the same plan, the download size and the disk space, and asks. `--assume-no` answers no for you:

```console runnable
$ sudo apt install --assume-no sl
Installing:
  sl

Installing dependencies:
  libncurses6

Summary:
  Upgrading: 0, Installing: 2, Removing: 0, Not Upgrading: 0
  Download size: 0 B / 123 kB
  Space needed: 614 kB / 1030 MB available

Continue? [Y/n] N
Abort.
```

**`Download size: 0 B / 123 kB`** is what apt has to download, of the total size of the packages. The lab's repository is a folder on this machine, and apt reads `file:` repositories where they are, so it downloads nothing. **`Space needed: 614 kB`** is what the installed files take, and the size after it the free space on the disk that holds them, which differs from machine to machine. `Continue? [Y/n]` takes the capital letter as the answer for Enter, and `--assume-no` typed `N` for you: apt printed `Abort.` and changed nothing.

The plan is the only warning apt gives. Read it every time, and the `REMOVING:` section above all: a source that points at the wrong repository, or a package that conflicts with one you have, shows up there as packages you never asked to remove.

## Install

**`-y`** answers yes:

```console runnable
$ sudo apt install -y sl
Installing:
  sl

Installing dependencies:
  libncurses6

Summary:
  Upgrading: 0, Installing: 2, Removing: 0, Not Upgrading: 0
  Download size: 0 B / 123 kB
  Space needed: 614 kB / 1030 MB available

Get:1 file:/srv/ubuntu resolute/main arm64 libncurses6 arm64 6.6+20251231-1 [110 kB]
Get:2 file:/srv/ubuntu resolute/universe arm64 sl arm64 5.02-1build1 [12.8 kB]
debconf: unable to initialize frontend: Dialog
debconf: (No usable dialog-like program is installed, so the dialog based frontend cannot be used. at /usr/share/perl5/Debconf/FrontEnd/Dialog.pm line 79, <STDIN> line 2.)
debconf: falling back to frontend: Readline
Selecting previously unselected package libncurses6:arm64.
(Reading database ... 30827 files and directories currently installed.)
Preparing to unpack .../libncurses6_6.6+20251231-1_arm64.deb ...
Unpacking libncurses6:arm64 (6.6+20251231-1) ...
Selecting previously unselected package sl.
Preparing to unpack .../s/sl/sl_5.02-1build1_arm64.deb ...
Unpacking sl (5.02-1build1) ...
Setting up libncurses6:arm64 (6.6+20251231-1) ...
Setting up sl (5.02-1build1) ...
Processing triggers for man-db (2.13.1-1build1) ...
Processing triggers for libc-bin (2.43-2ubuntu2.4) ...
```

The **`Get`** lines are apt fetching each package, here from the folder it reads in place. The three **`debconf`** lines are about questions. Packages ask the person installing them questions through **debconf**, and debconf draws its dialogs with `whiptail` or `dialog`. A server or desktop install of Ubuntu has `whiptail`; the lab machine, like most container images, has neither, so debconf falls back to asking in the plain terminal, `Readline`. `sl` asks nothing, and the lines only say how debconf would have asked.

After that, the work is dpkg's, and each line is one of its steps: **`Selecting previously unselected package`** for a package new to this machine, then **`Unpacking`** its files, then **`Setting up`**, which runs the package's `postinst` script, and last **`Processing triggers`**, work other packages asked to have done whenever files in their folders change: `man-db` rebuilds its index of manual pages, and `libc-bin` runs `ldconfig`, which updates the cache of shared libraries, as `libncurses6` is one. `(Reading database ...` is dpkg reading `/var/lib/dpkg/info`, its record of every installed file.

```console runnable
$ command -v sl
/usr/games/sl
```

`sl` went into `/usr/games`, where Debian puts games, which is in the default `PATH`. Run `sl` yourself to see what it does: it is a joke for people who type `sl` for `ls`.

## Automatic and manual

apt remembers why each package is on the machine. You asked for `sl`, so it is **manually installed**. `libncurses6` came only because `sl` needed it, so apt marked it **automatically installed**:

```console runnable
$ apt-mark showauto | grep -x -e sl -e libncurses6
libncurses6
```

**`apt-mark showauto`** lists every package with the automatic mark, and `showmanual` the others. apt keeps the marks in a file of its own, apart from dpkg's records:

```console runnable
$ grep -A2 '^Package: libncurses6$' /var/lib/apt/extended_states
Package: libncurses6
Architecture: arm64
Auto-Installed: 1
```

**`apt why`** says why an automatic package is there, from the dependency that brought it:

```console runnable
$ apt why libncurses6
libncurses6:arm64 is selected for install because:
1. sl:arm64 is selected for install
2. sl:arm64 Depends libncurses6 (>= 6)
```

## Remove and autoremove

```console runnable
$ sudo apt remove -y sl
The following package was automatically installed and is no longer required:
  libncurses6
Use 'sudo apt autoremove' to remove it.

REMOVING:
  sl

Summary:
  Upgrading: 0, Installing: 0, Removing: 1, Not Upgrading: 0
  Freed space: 101 kB

(Reading database ... 30857 files and directories currently installed.)
Removing sl (5.02-1build1) ...
Processing triggers for man-db (2.13.1-1build1) ...
```

apt removed `sl` and left `libncurses6`, and says why: it was installed automatically and nothing needs it any more. apt never removes a package you did not name without saying so, but it says so on every command until you act on it:

```console runnable
$ sudo apt autoremove -y
REMOVING:
  libncurses6

Summary:
  Upgrading: 0, Installing: 0, Removing: 1, Not Upgrading: 0
  Freed space: 513 kB

(Reading database ... 30834 files and directories currently installed.)
Removing libncurses6:arm64 (6.6+20251231-1) ...
Processing triggers for libc-bin (2.43-2ubuntu2.4) ...
```

**`autoremove`** removes every package that has the automatic mark and that no installed package needs. `apt remove --autoremove sl` does both in one command. Read its list as you read any plan: a library you started using directly is still marked automatic, and goes with the program that brought it. `sudo apt-mark manual NAME` keeps it.

## Remove and purge

nginx is a web server, and a package with configuration files:

```console runnable
$ sudo apt install -y nginx
Installing:
  nginx

Installing dependencies:
  nginx-common

Suggested packages:
  fcgiwrap  nginx-doc

Summary:
  Upgrading: 0, Installing: 2, Removing: 0, Not Upgrading: 0
  Download size: 0 B / 648 kB
  Space needed: 1868 kB / 1026 MB available

Get:1 file:/srv/ubuntu resolute-updates/main arm64 nginx-common all 1.28.3-2ubuntu1.11 [37.9 kB]
Get:2 file:/srv/ubuntu resolute-updates/main arm64 nginx arm64 1.28.3-2ubuntu1.11 [610 kB]
debconf: unable to initialize frontend: Dialog
debconf: (No usable dialog-like program is installed, so the dialog based frontend cannot be used. at /usr/share/perl5/Debconf/FrontEnd/Dialog.pm line 79, <STDIN> line 2.)
debconf: falling back to frontend: Readline
Preconfiguring packages ...
Selecting previously unselected package nginx-common.
(Reading database ... 30827 files and directories currently installed.)
Preparing to unpack .../nginx-common_1.28.3-2ubuntu1.11_all.deb ...
Unpacking nginx-common (1.28.3-2ubuntu1.11) ...
Selecting previously unselected package nginx.
Preparing to unpack .../nginx_1.28.3-2ubuntu1.11_arm64.deb ...
Unpacking nginx (1.28.3-2ubuntu1.11) ...
Setting up nginx-common (1.28.3-2ubuntu1.11) ...
debconf: unable to initialize frontend: Dialog
debconf: (No usable dialog-like program is installed, so the dialog based frontend cannot be used. at /usr/share/perl5/Debconf/FrontEnd/Dialog.pm line 79.)
debconf: falling back to frontend: Readline
Created symlink '/etc/systemd/system/multi-user.target.wants/nginx.service' → '/usr/lib/systemd/system/nginx.service'.
Setting up nginx (1.28.3-2ubuntu1.11) ...
 * Upgrading binary nginx                                                                                                                                [ OK ]
Processing triggers for man-db (2.13.1-1build1) ...
```

nginx comes in two packages: `nginx`, the program, and `nginx-common`, its configuration and its service files. **`Suggested packages:`** are packages that go well with it, which apt installs only with `--install-suggests`. The `Recommends` field names packages most people want with it, and apt installs those by default, with no line of their own in the plan; nginx recommends none. **`Preconfiguring packages`** is debconf asking a package's questions before dpkg unpacks it, so an install of many packages asks everything at the start. `Created symlink` is `nginx-common`'s `postinst` enabling and starting the service. `Upgrading binary nginx` is `nginx`'s own `postinst`: it finds the server already running, and asks it to switch to the program just unpacked; had it not been running, the script would have started it. The lab machine runs systemd, so nginx is running now:

```console runnable
$ systemctl is-active nginx
active
```

```console runnable
$ ls /etc/nginx
conf.d        fastcgi_params  koi-win     modules-available  nginx.conf    scgi_params      sites-enabled  uwsgi_params
fastcgi.conf  koi-utf         mime.types  modules-enabled    proxy_params  sites-available  snippets       win-utf
```

These files are **conffiles**: files in `/etc` that the package lists as configuration, which dpkg never overwrites without asking once someone has changed them. Remove `nginx`:

```console runnable
$ sudo apt remove -y nginx
The following package was automatically installed and is no longer required:
  nginx-common
Use 'sudo apt autoremove' to remove it.

REMOVING:
  nginx

Summary:
  Upgrading: 0, Installing: 0, Removing: 1, Not Upgrading: 0
  Freed space: 1635 kB

(Reading database ... 30874 files and directories currently installed.)
Removing nginx (1.28.3-2ubuntu1.11) ...
Processing triggers for man-db (2.13.1-1build1) ...
```

```console runnable
$ dpkg -l 'nginx*'
+-- Desired=Unknown/Install/Remove/Purge/Hold
|+- Status=Not/Inst/Conf-files/Unpacked/halF-conf/Half-inst/trig-aWait/Trig-pend
||+ Err?=(none)/Reinst-required (Status,Err: uppercase=bad)
||| Name           Version            Architecture Description
+++-==============-==================-============-=========================================================
un  nginx          <none>             <none>       (no description available)
ii  nginx-common   1.28.3-2ubuntu1.11 all          small, powerful, scalable web/proxy server - common files
un  nginx-doc      <none>             <none>       (no description available)
```

**`dpkg -l`** lists packages, one line each. The first letters are the state: the first what is wanted for the package, the second what it is, as the header above them says. **`ii`** is wanted installed and installed. **`un`** is unknown and not installed: dpkg keeps a line for every name it has met, and `nginx-doc`, which nginx suggests, is one. `nginx-common` is still installed, automatic and no longer needed:

```console runnable
$ sudo apt autoremove -y
REMOVING:
  nginx-common

Summary:
  Upgrading: 0, Installing: 0, Removing: 1, Not Upgrading: 0
  Freed space: 232 kB

(Reading database ... 30869 files and directories currently installed.)
Removing nginx-common (1.28.3-2ubuntu1.11) ...
```

```console runnable
$ dpkg -l 'nginx*'
+-- Desired=Unknown/Install/Remove/Purge/Hold
|+- Status=Not/Inst/Conf-files/Unpacked/halF-conf/Half-inst/trig-aWait/Trig-pend
||+ Err?=(none)/Reinst-required (Status,Err: uppercase=bad)
||| Name           Version            Architecture Description
+++-==============-==================-============-=========================================================
un  nginx          <none>             <none>       (no description available)
rc  nginx-common   1.28.3-2ubuntu1.11 all          small, powerful, scalable web/proxy server - common files
un  nginx-doc      <none>             <none>       (no description available)
```

**`rc`** is removed, with its conffiles still there: `r` for wanted removed, `c` for config-files. Removing a package takes its files and leaves its configuration, in case the remove was a mistake: install it again and it comes back configured as it was. apt can list every package in that state with a **pattern**, `~c`, from apt-patterns(7):

```console runnable
$ apt list '~c'
nginx-common/resolute-updates,resolute-security,now 1.28.3-2ubuntu1.11 all [residual-config]
Notice: There is 1 additional version. Please use the '-a' switch to see it
```

`[residual-config]` is apt's name for the state, and `now` in the list of suites says where this version is known from: the machine itself. The `Notice` says `nginx-common` has another version in the lists, which `apt list -a` would show too.

```console runnable
$ ls /etc/nginx
fastcgi.conf    koi-utf  mime.types  proxy_params  sites-available  snippets      win-utf
fastcgi_params  koi-win  nginx.conf  scgi_params   sites-enabled    uwsgi_params
```

**`purge`** removes the conffiles too, and works on a package that is already removed:

```console runnable
$ sudo apt purge -y nginx-common
REMOVING:
  nginx-common*

Summary:
  Upgrading: 0, Installing: 0, Removing: 1, Not Upgrading: 0
  Space needed: 0 B / 1025 MB available

(Reading database ... 30848 files and directories currently installed.)
Purging configuration files for nginx-common (1.28.3-2ubuntu1.11) ...
debconf: unable to initialize frontend: Dialog
debconf: (No usable dialog-like program is installed, so the dialog based frontend cannot be used. at /usr/share/perl5/Debconf/FrontEnd/Dialog.pm line 79.)
debconf: falling back to frontend: Readline
```

The **`*`** after the name in the plan marks a purge. `Purging configuration files` is dpkg deleting the conffiles and running the package's `postrm` script with `purge`. nginx-common's deletes `/etc/nginx` whole, its logs in `/var/log/nginx` and its state in `/var/lib/nginx`, and then has debconf forget the package's saved answers, which is what the debconf lines are.

```console runnable
$ ls /etc/nginx
ls: cannot access '/etc/nginx': No such file or directory
```

`purge` is `remove` that also takes the configuration, and `apt autoremove --purge` purges what it removes. Neither touches anything in home folders. What else a purge deletes is up to the package's `postrm`: nginx-common's takes its logs, and many packages leave theirs behind.

## Versions

A repository can hold several versions of a package. **`apt list -a`** lists every version apt can install:

```console runnable
$ apt list -a nginx
nginx/resolute-updates,resolute-security 1.28.3-2ubuntu1.11 arm64
nginx/resolute 1.28.3-2ubuntu1 arm64
```

`1.28.3-2ubuntu1` is the version Ubuntu 26.04 was released with, in `resolute`. `1.28.3-2ubuntu1.11` is the eleventh Ubuntu change to it, in `resolute-updates` and `resolute-security`. apt installs the newest by default. To install another, name it with **`NAME=VERSION`**:

```console runnable
$ sudo apt install -y nginx=1.28.3-2ubuntu1
Solving dependencies... Error!
Some packages could not be installed. This may mean that you have
requested an impossible situation or if you are using the unstable
distribution that some required packages have not yet been created
or been moved out of Incoming.
The following information may help to resolve the situation:

Unsatisfied dependencies:
 nginx : Depends: nginx-common (= 1.28.3-2ubuntu1) but it is not going to be installed
Error: Unable to satisfy dependencies. Reached two conflicting assignments:
   1. nginx:arm64=1.28.3-2ubuntu1 is selected for install
   2. nginx:arm64=1.28.3-2ubuntu1 Depends nginx-common (= 1.28.3-2ubuntu1)
      but none of the choices are installable:
      - nginx-common:arm64=1.28.3-2ubuntu1 is not selected for install
```

```console runnable
$ echo $?
100
```

apt 3's solver explains what it tried: `nginx 1.28.3-2ubuntu1` needs `nginx-common` at exactly the same version, its `Depends` says `(= 1.28.3-2ubuntu1)`, and apt chose the newest `nginx-common` before it knew. The status is **100**, apt's status for any error. Name both:

```console runnable
$ sudo apt install -y nginx=1.28.3-2ubuntu1 nginx-common=1.28.3-2ubuntu1
Installing:
  nginx  nginx-common

Suggested packages:
  fcgiwrap  nginx-doc

Summary:
  Upgrading: 0, Installing: 2, Removing: 0, Not Upgrading: 0
  Download size: 0 B / 644 kB
  Space needed: 1866 kB / 1025 MB available

Get:1 file:/srv/ubuntu resolute/main arm64 nginx-common all 1.28.3-2ubuntu1 [36.4 kB]
Get:2 file:/srv/ubuntu resolute/main arm64 nginx arm64 1.28.3-2ubuntu1 [607 kB]
debconf: unable to initialize frontend: Dialog
debconf: (No usable dialog-like program is installed, so the dialog based frontend cannot be used. at /usr/share/perl5/Debconf/FrontEnd/Dialog.pm line 79, <STDIN> line 2.)
debconf: falling back to frontend: Readline
Preconfiguring packages ...
Selecting previously unselected package nginx-common.
(Reading database ... 30827 files and directories currently installed.)
Preparing to unpack .../nginx-common_1.28.3-2ubuntu1_all.deb ...
Unpacking nginx-common (1.28.3-2ubuntu1) ...
Selecting previously unselected package nginx.
Preparing to unpack .../nginx_1.28.3-2ubuntu1_arm64.deb ...
Unpacking nginx (1.28.3-2ubuntu1) ...
Setting up nginx-common (1.28.3-2ubuntu1) ...
debconf: unable to initialize frontend: Dialog
debconf: (No usable dialog-like program is installed, so the dialog based frontend cannot be used. at /usr/share/perl5/Debconf/FrontEnd/Dialog.pm line 79.)
debconf: falling back to frontend: Readline
Created symlink '/etc/systemd/system/multi-user.target.wants/nginx.service' → '/usr/lib/systemd/system/nginx.service'.
Setting up nginx (1.28.3-2ubuntu1) ...
 * Upgrading binary nginx                                                                                                                                [ OK ]
Processing triggers for man-db (2.13.1-1build1) ...
```

The newer version is now an upgrade:

```console runnable
$ apt list --upgradable
nginx-common/resolute-updates,resolute-security 1.28.3-2ubuntu1.11 all [upgradable from: 1.28.3-2ubuntu1]
nginx/resolute-updates,resolute-security 1.28.3-2ubuntu1.11 arm64 [upgradable from: 1.28.3-2ubuntu1]
```

`[upgradable from: 1.28.3-2ubuntu1]` is the version installed. The machine knows about the security fix and does not have it.

## Upgrade

```console runnable
$ sudo apt upgrade -y
Upgrading:
  nginx  nginx-common

Summary:
  Upgrading: 2, Installing: 0, Removing: 0, Not Upgrading: 0
  Download size: 0 B / 648 kB
  Space needed: 2048 B / 1023 MB available

Get:1 file:/srv/ubuntu resolute-updates/main arm64 nginx arm64 1.28.3-2ubuntu1.11 [610 kB]
Get:2 file:/srv/ubuntu resolute-updates/main arm64 nginx-common all 1.28.3-2ubuntu1.11 [37.9 kB]
debconf: unable to initialize frontend: Dialog
debconf: (No usable dialog-like program is installed, so the dialog based frontend cannot be used. at /usr/share/perl5/Debconf/FrontEnd/Dialog.pm line 79, <STDIN> line 2.)
debconf: falling back to frontend: Readline
Preconfiguring packages ...
(Reading database ... 30876 files and directories currently installed.)
Preparing to unpack .../nginx_1.28.3-2ubuntu1.11_arm64.deb ...
Unpacking nginx (1.28.3-2ubuntu1.11) over (1.28.3-2ubuntu1) ...
Preparing to unpack .../nginx-common_1.28.3-2ubuntu1.11_all.deb ...
Unpacking nginx-common (1.28.3-2ubuntu1.11) over (1.28.3-2ubuntu1) ...
Setting up nginx-common (1.28.3-2ubuntu1.11) ...
debconf: unable to initialize frontend: Dialog
debconf: (No usable dialog-like program is installed, so the dialog based frontend cannot be used. at /usr/share/perl5/Debconf/FrontEnd/Dialog.pm line 79.)
debconf: falling back to frontend: Readline
Setting up nginx (1.28.3-2ubuntu1.11) ...
 * Upgrading binary nginx                                                                                                                                [ OK ]
Processing triggers for man-db (2.13.1-1build1) ...
```

```console runnable
$ dpkg-query -W nginx nginx-common
nginx	1.28.3-2ubuntu1.11
nginx-common	1.28.3-2ubuntu1.11
```

**`Upgrading:`** lists the packages that get a new version. `Unpacking nginx (1.28.3-2ubuntu1.11) over (1.28.3-2ubuntu1)` is dpkg replacing the files of one version with the other's. Conffiles you had not changed it replaces too; one you had changed, it stops and asks about, and offers to keep yours. `Upgrading binary nginx` is the running server switching to the new program, as at the install.

The two upgrade commands differ in what they may do:

- **`apt upgrade`** installs a newer version of every installed package, and new packages if a newer version needs them, but never removes one. An upgrade that needs a package removed is not made, and the package is listed as kept back.
- **`apt full-upgrade`** also removes packages when the upgrade as a whole needs it: a library renamed, a package replaced by another. Read its `REMOVING:` section before saying yes. `apt-get dist-upgrade` is the same command under its old name.

`apt-get upgrade` is stricter than either: it installs no new packages either, so it keeps back anything whose new version has a new dependency. `apt install NAME` upgrades one package, and `apt install --only-upgrade NAME` upgrades it only if it is already installed.

## Downloads

```console runnable
$ ls /var/cache/apt/archives
lock  partial
```

From a mirror on the network, apt downloads each `.deb` to **`/var/cache/apt/archives`**, checks it against the index, and hands that file to dpkg. **`apt clean`** deletes them all, and **`apt autoclean`** only those no repository offers any more. Here the folder has only apt's `lock` and its `partial` folder for unfinished downloads, as the lab's repository is read in place. `apt-config dump` prints apt's whole configuration, and a name after it only that part:

```console runnable
$ apt-config dump Dir::Cache
Dir::Cache "var/cache/apt";
Dir::Cache::archives "archives/";
Dir::Cache::srcpkgcache "srcpkgcache.bin";
Dir::Cache::pkgcache "pkgcache.bin";
```

The paths are relative: `Dir::Cache` under `Dir`, which is `/`, and `archives/` under that.

## What apt did

apt writes every command that changed packages to **`/var/log/apt/history.log`**:

```console runnable
$ tail -n 6 /var/log/apt/history.log

Start-Date: 2026-10-29  12:21:08
Commandline: apt upgrade -y
Requested-By: learner (1000)
Upgrade: nginx:arm64 (1.28.3-2ubuntu1, 1.28.3-2ubuntu1.11), nginx-common:arm64 (1.28.3-2ubuntu1, 1.28.3-2ubuntu1.11)
End-Date: 2026-10-29  12:21:09
```

Each entry has the command line, who ran it with `sudo`, each package with its old and new versions, and when it started and ended. The lab machine starts as a copy of the node, so the log begins with the node's own installs. dpkg logs each of its steps to **`/var/log/dpkg.log`**:

```console runnable
$ grep -E ' (install|upgrade|remove|purge) nginx' /var/log/dpkg.log
2026-10-29 12:21:02 install nginx-common:all <none> 1.28.3-2ubuntu1.11
2026-10-29 12:21:02 install nginx:arm64 <none> 1.28.3-2ubuntu1.11
2026-10-29 12:21:04 remove nginx:arm64 1.28.3-2ubuntu1.11 <none>
2026-10-29 12:21:04 remove nginx-common:all 1.28.3-2ubuntu1.11 <none>
2026-10-29 12:21:05 purge nginx-common:all 1.28.3-2ubuntu1.11 <none>
2026-10-29 12:21:06 install nginx-common:all <none> 1.28.3-2ubuntu1
2026-10-29 12:21:06 install nginx:arm64 <none> 1.28.3-2ubuntu1
2026-10-29 12:21:08 upgrade nginx:arm64 1.28.3-2ubuntu1 1.28.3-2ubuntu1.11
2026-10-29 12:21:08 upgrade nginx-common:all 1.28.3-2ubuntu1 1.28.3-2ubuntu1.11
```

Each of these lines is one action, with the package, the version it had and the version it got, `<none>` where there was none. The whole of this lesson's work on nginx is there: the install, the two removes and the purge, the old version, and the upgrade.

Old entries move to `history.log.1.gz` and so on as the logs rotate; `zgrep` reads those. On a machine you did not set up, `history.log` answers when a package arrived, and who asked for it.

## apt-get in scripts

apt says itself that it is not for scripts, once its output goes to a pipe:

```console runnable
$ apt list -a hello | cat

WARNING: apt does not have a stable CLI interface. Use with caution in scripts.

Listing...
hello/resolute 2.10-5build1 arm64
```

The warning went to the terminal on standard error, and the list down the pipe. `hello/resolute` is the package and the suite it is in, then its version and its architecture. A script uses `apt-get`, with options that keep it from stopping to ask:

```console runnable
$ sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -q hello
Reading package lists...
Building dependency tree...
Reading state information...
Solving dependencies...
The following NEW packages will be installed:
  hello
0 upgraded, 1 newly installed, 0 to remove and 0 not upgraded.
Need to get 0 B/25.6 kB of archives.
After this operation, 147 kB of additional disk space will be used.
Get:1 file:/srv/ubuntu resolute/main arm64 hello arm64 2.10-5build1 [25.6 kB]
Selecting previously unselected package hello.
(Reading database ... 30876 files and directories currently installed.)
Preparing to unpack .../hello_2.10-5build1_arm64.deb ...
Unpacking hello (2.10-5build1) ...
Setting up hello (2.10-5build1) ...
Processing triggers for man-db (2.13.1-1build1) ...
Processing triggers for install-info (7.2-5ubuntu2) ...
```

- **`-y`** answers yes to the plan.
- **`-q`** leaves out the progress, and **`-qq`** everything but errors.
- **`DEBIAN_FRONTEND=noninteractive`** tells **debconf**, the system packages use to ask questions during their scripts, to take each question's default without asking. `sudo` passes a variable set on its own command line to the command.

apt-get prints the plan in its older words: `The following NEW packages will be installed`, a count of `upgraded, newly installed, to remove and not upgraded`, and `Need to get 0 B/25.6 kB of archives`, and it asks nothing with `-y`. There are no debconf lines: with `noninteractive`, debconf needs no dialog program. **`install-info`** is one more trigger, which adds the manual `hello` ships in GNU's info format to the index `info` reads.

```console runnable
$ hello
Hello, world!
```

```console runnable
$ sudo apt-get purge -y -qq hello
(Reading database ... 30881 files and directories currently installed.)
Removing hello (2.10-5build1) ...
Processing triggers for install-info (7.2-5ubuntu2) ...
Processing triggers for man-db (2.13.1-1build1) ...
```

```console runnable
$ echo $?
0
```

With `-qq` apt-get printed only dpkg's lines, and the status is 0. `apt-get` exits with 100 on an error, as apt does, so a script with `set -e` stops there.

```console runnable
$ exit
logout
```

```mistakes
- **`apt install` on a machine no one has updated for weeks.** Its lists name versions the mirror has deleted since, and the download fails with `404 Not Found`. Run `apt update` first.
- **Saying yes without reading the plan.** A `REMOVING:` section you did not expect is how a bad source or a conflicting package shows itself. Answer no and find out why.
- **`apt remove` to start a program's configuration over.** The conffiles stay, and the next install finds them. `apt purge` takes them.
- **`apt autoremove` without reading the list.** A library or tool you use directly may still carry the automatic mark. `apt-mark manual NAME` first.
- **`apt` in a script.** Its output and its behaviour may change between releases. Use `apt-get` and `apt-cache`, with `-y` and `DEBIAN_FRONTEND=noninteractive`.
- **`apt install nginx/resolute` for the release's version.** Every pocket of 26.04 has the codename `resolute`, so apt matches them all and picks the newest. Name the version with `=`.
- **A version for one package of a pair that must match.** `nginx=OLD` alone fails on `nginx-common (= OLD)`. Name every package the `=` dependency ties to it.
- **`apt-get upgrade` and the packages it keeps back.** A new version with a new dependency is left out. `apt upgrade` or `apt-get --with-new-pkgs upgrade` installs it.
```

```quiz
id: apt-plan
question: "Which part of the plan `apt install` prints should make you stop and read before you answer?"
options:
  - text: "`REMOVING:`, the packages apt would remove to do what you asked"
    correct: true
  - "`Installing dependencies:`, which apt installs only if you say yes twice"
  - "`Suggested packages:`, which apt installs unless you say no"
  - "`Download size:`, which apt takes from your disk quota"
explanation: "A plain install removes nothing. A removal in the plan means a conflict or a bad source, and saying yes removes those packages. Dependencies come with the one yes, and suggested packages only with `--install-suggests`."
```

```quiz
id: apt-rc
question: "`dpkg -l` shows `rc  nginx-common`. What is on the machine?"
options:
  - text: "nginx-common's conffiles in `/etc`, and none of its other files"
    correct: true
  - "The whole package, waiting to be configured"
  - "Nothing: `rc` means removed completely"
  - "The package, with its configuration reset to the defaults"
explanation: "`r` is wanted removed, `c` is config-files: the package was removed and its conffiles kept. `apt purge nginx-common` takes them, and `apt list '~c'` lists every package in that state."
```

```quiz
id: apt-auto
question: "After `apt install sl` and `apt remove sl`, why does `apt autoremove` remove `libncurses6`?"
options:
  - text: "apt marked it automatically installed, and no installed package needs it any more"
    correct: true
  - "It is older than the version in the archive"
  - "`autoremove` removes every library nothing has opened since the last boot"
  - "`apt remove sl` marked it for removal, and `autoremove` carries that out"
explanation: "apt keeps the mark in `/var/lib/apt/extended_states`. A package you install by name is manual and never autoremoved; `apt-mark manual` turns an automatic one into a manual one."
```

```quiz
id: apt-version
question: "`apt install nginx=1.28.3-2ubuntu1` fails: nginx needs `nginx-common (= 1.28.3-2ubuntu1)`. What installs that version?"
options:
  - text: "`apt install nginx=1.28.3-2ubuntu1 nginx-common=1.28.3-2ubuntu1`"
    correct: true
  - "`apt install nginx/resolute`"
  - "`apt install --force nginx=1.28.3-2ubuntu1`"
  - "`apt update`, then the same command"
explanation: "The `=` dependency needs both at the same version, and apt picks the newest `nginx-common` unless told. `nginx/resolute` matches every pocket, which all have the codename `resolute`, and so picks the newest nginx."
```

```quiz
id: apt-full
question: "A new version of a package needs another installed package removed. What do `apt upgrade` and `apt full-upgrade` do?"
options:
  - text: "`upgrade` keeps the package back at its version; `full-upgrade` removes the other package and upgrades"
    correct: true
  - "Both remove the other package, and `full-upgrade` also upgrades the kernel"
  - "Both stop with an error"
  - "`upgrade` removes the other package; `full-upgrade` asks first"
explanation: "`upgrade` never removes a package, so an upgrade that needs a removal is not made. `full-upgrade`, `dist-upgrade` in apt-get, may remove, which is why its `REMOVING:` section needs reading."
```

```quiz
id: apt-scripts
question: "Why should a script install packages with `apt-get install -y` and not `apt install -y`?"
options:
  - text: "apt-get keeps its options and output the same between releases, and apt says it may change them"
    correct: true
  - "`apt` cannot run without a terminal"
  - "`apt` ignores `-y`"
  - "`apt-get` downloads packages faster"
explanation: "Both use the same library and configuration. apt changes defaults for people at a terminal, and its manual page says its behaviour may change between versions; it prints a warning when its output goes to a pipe."
```

```task
id: apt-release
title: The release's nginx
goal: |
  In the lab machine, install nginx at the version Ubuntu 26.04 was released with, `1.28.3-2ubuntu1`, with `nginx-common` at the same version, and leave nginx running. The machine's lists are up to date.
setup: |
  lab stop
  lab run 'apt-get update -qq'
hints:
  - '`apt list -a nginx` lists the versions; `NAME=VERSION` installs one.'
  - 'nginx needs `nginx-common` at exactly its own version. Name both.'
  - '`systemctl is-active nginx` says whether it runs.'
checks:
  - name: nginx and nginx-common are at the release's version
    run: |
      lab run "dpkg-query -W -f '\${Package} \${Version} \${Status}\n' nginx nginx-common 2>&1"
    expect: |
      nginx 1.28.3-2ubuntu1 install ok installed
      nginx-common 1.28.3-2ubuntu1 install ok installed
  - name: nginx is running
    run: |
      lab run 'systemctl is-active nginx'
    expect: active
solution: |
  lab run 'apt-get install -y -q nginx=1.28.3-2ubuntu1 nginx-common=1.28.3-2ubuntu1'
  lab run 'systemctl is-active nginx'
```

```task
id: apt-tidy
title: Take two programs off, and keep a third
goal: |
  In the lab machine, `sl`, `nginx` and `hello` are installed, and apt has marked `hello` as installed automatically, though you use it. Take `sl` and `nginx` off with nothing left behind: no package apt installed only for them, and none of their configuration. Keep `hello`, and make sure a later `apt autoremove` keeps it too.
setup: |
  lab stop
  lab run 'apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq sl nginx hello >/dev/null && apt-mark auto hello >/dev/null'
hints:
  - '`apt-mark showauto` lists the automatic marks, and `apt-mark manual` changes one.'
  - '`apt purge` takes the conffiles that `apt remove` leaves, and `autoremove --purge` does the same for what it removes.'
  - '`dpkg -l` shows anything left in state `rc`.'
checks:
  - name: sl, nginx and what came with them are gone, configuration and all
    run: |
      lab run 'for p in sl libncurses6 nginx nginx-common; do s=$(dpkg-query -W -f "\${db:Status-Abbrev}" $p 2>/dev/null); case "$s" in ""|un*) ;; *) echo "$p is still here, in state $s";; esac; done; test -e /etc/nginx && echo "/etc/nginx is still there"; echo checked'
    expect: checked
  - name: hello is installed, and marked as installed by hand
    run: |
      lab run "dpkg-query -W -f '\${Status}\n' hello 2>&1; apt-mark showmanual hello"
    expect: |
      install ok installed
      hello
solution: |
  lab run 'apt-mark manual hello'
  lab run 'apt-get purge -y -q --autoremove sl nginx'
  lab run 'apt-mark showmanual hello'
```
