---
id: holds-pins-and-alternatives
title: Holds, pins and alternatives
summary: "Decide which versions and which programs a machine runs. Hold a package so apt leaves it at its version, give a version or a release a priority with a pin so apt prefers it, forbid a package, go back to an older version, and choose which of several installed programs a command runs with update-alternatives."
minutes: 45
objectives:
  - Hold a package at its version with `apt-mark hold`, list holds with `apt-mark showhold` and `dpkg --get-selections`, and release them
  - Read what apt prints when a hold stops a change, and say what a hold does not stop
  - Write a pin in `/etc/apt/preferences.d`, read the priorities in `apt-cache policy`, and say which priority prefers a version, which goes back to it, and which forbids a package
  - Go back to an older version with `--allow-downgrades`
  - Choose the program a command runs with `update-alternatives`, in automatic and manual mode, and add and remove an alternative of your own
sources:
  - title: "apt-mark(8)"
    url: https://manpages.debian.org/unstable/apt/apt-mark.8.en.html
  - title: "apt_preferences(5)"
    url: https://manpages.debian.org/unstable/apt/apt_preferences.5.en.html
  - title: "apt-cache(8)"
    url: https://manpages.debian.org/unstable/apt/apt-cache.8.en.html
  - title: "dpkg(1)"
    url: https://manpages.debian.org/unstable/dpkg/dpkg.1.en.html
  - title: "update-alternatives(1)"
    url: https://manpages.debian.org/unstable/dpkg/update-alternatives.1.en.html
  - title: "LPIC-1 objective 102.4: Use Debian package management"
    url: https://www.lpi.org/our-certifications/exam-101-102-objectives/
resources:
  - title: "Debian wiki: AptConfiguration"
    url: https://wiki.debian.org/AptConfiguration
    kind: docs
    note: "Pinning with worked examples: a few packages from testing on a stable machine, and the priorities that decide each one."
  - title: "Debian wiki: DebianAlternatives"
    url: https://wiki.debian.org/DebianAlternatives
    kind: docs
    note: "How the alternatives system works, the groups a Debian machine has, and how packages add theirs."
---

## Which version, which program

When you name a package, apt installs its **candidate**: the version `apt policy` showed in *Querying packages*, the newest one in the sources with the highest priority. Most of the time that is what you want. Three tools change it:

- a **hold** keeps an installed package at the version it has;
- a **pin** gives versions a priority, so apt chooses a version other than the newest;
- **alternatives** choose which of several installed programs runs when you type one command, such as `editor`.

All three change the machine's configuration, so this lesson runs in the lab machine:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ mkdir -p ~/lab/software-and-packages/holds-pins-and-alternatives; cd ~/lab/software-and-packages/holds-pins-and-alternatives

$ sudo apt-get update -qq
```

## Hold a package

**`apt-mark showhold`** lists the packages on hold. The lab machine starts with some:

```console runnable
$ apt-mark showhold
containerd.io
docker-buildx-plugin
docker-ce
docker-ce-cli
docker-compose-plugin
```

The course's Docker add-on held these when it installed Docker in this machine, so that an upgrade keeps the versions the lessons were written with. That is what holds are for: a version you tested, kept until you choose to move.

Install the older nginx from *apt*, the one in the `resolute` pocket, and hello, which the lesson uses later. `-qq` and `> /dev/null` leave out apt's lines, which that lesson read:

```console runnable
$ sudo apt-get install -y -qq nginx=1.28.3-2ubuntu1 nginx-common=1.28.3-2ubuntu1 hello > /dev/null
debconf: unable to initialize frontend: Dialog
debconf: (No usable dialog-like program is installed, so the dialog based frontend cannot be used. at /usr/share/perl5/Debconf/FrontEnd/Dialog.pm line 79, <STDIN> line 3.)
debconf: falling back to frontend: Readline

$ apt list --upgradable
nginx-common/resolute-updates,resolute-security 1.28.3-2ubuntu1.11 all [upgradable from: 1.28.3-2ubuntu1]
nginx/resolute-updates,resolute-security 1.28.3-2ubuntu1.11 arm64 [upgradable from: 1.28.3-2ubuntu1]
```

The `debconf:` lines are the ones *apt* explained: debconf finds no dialog program in the lab machine and would ask in the plain terminal. These packages ask nothing, so nothing waits. The lines come with each install in this lesson.

Both have a newer version, from `resolute-updates` and `resolute-security`. **`apt-mark hold`** holds them:

```console runnable
$ sudo apt-mark hold nginx nginx-common
nginx set on hold.
nginx-common set on hold.

$ apt-mark showhold
containerd.io
docker-buildx-plugin
docker-ce
docker-ce-cli
docker-compose-plugin
nginx
nginx-common

$ dpkg -l nginx | tail -n 1
hi  nginx          1.28.3-2ubuntu1 arm64        small, powerful, scalable web/proxy server
```

A hold is a **selection**: what dpkg records that you want done with a package. The first letter of `dpkg -l`'s state was `i`, install; for a held package it is `h`, so the state reads `hi`, held and installed. **`dpkg --get-selections`** prints the selection by name:

```console runnable
$ dpkg --get-selections nginx nginx-common
nginx						hold
nginx-common					hold
```

Now an upgrade leaves both where they are:

```console runnable
$ sudo apt upgrade
Not upgrading:
  nginx  nginx-common

Summary:
  Upgrading: 0, Installing: 0, Removing: 0, Not Upgrading: 2
```

`Not upgrading` lists them, and the summary counts them. `apt-get upgrade` says the same with the words `The following packages have been kept back`.

Naming a held package asks apt to change it, and apt tries:

```console runnable
$ sudo apt install nginx
Solving dependencies... Error!
Some packages could not be installed. This may mean that you have
requested an impossible situation or if you are using the unstable
distribution that some required packages have not yet been created
or been moved out of Incoming.
The following information may help to resolve the situation:

Unsatisfied dependencies:
 nginx : Depends: nginx-common (= 1.28.3-2ubuntu1.11) but 1.28.3-2ubuntu1 is to be installed
Error: Unable to satisfy dependencies. Reached two conflicting assignments:
   1. nginx-common:arm64=1.28.3-2ubuntu1.11 is selected as an upgrade because:
      1. nginx:arm64=1.28.3-2ubuntu1.11 is selected as an upgrade
      2. nginx:arm64=1.28.3-2ubuntu1.11 Depends nginx-common (= 1.28.3-2ubuntu1.11)
   2. nginx-common:arm64=1.28.3-2ubuntu1.11 is not selected for install because:
      1. nginx-common:arm64=1.28.3-2ubuntu1 is selected for install
      2. nginx-common:arm64=1.28.3-2ubuntu1.11 conflicts with other versions of itself
```

Read the error from the bottom. Naming nginx selects its candidate, `1.28.3-2ubuntu1.11`, as an upgrade. That version depends on `nginx-common (= 1.28.3-2ubuntu1.11)`, while the hold keeps `nginx-common` at `1.28.3-2ubuntu1`, and a package can have one version installed. Two choices that cannot both be true are what the solver calls **two conflicting assignments**. Nothing was changed.

A hold is a note for apt and the tools like it. dpkg installs a file you give it, held or not, and the install sets the selection back to `install`:

```console runnable
$ sudo dpkg -i /srv/ubuntu/pool/main/n/nginx/nginx-common_1.28.3-2ubuntu1_all.deb
(Reading database ... 30883 files and directories currently installed.)
Preparing to unpack .../nginx-common_1.28.3-2ubuntu1_all.deb ...
Unpacking nginx-common (1.28.3-2ubuntu1) over (1.28.3-2ubuntu1) ...
Setting up nginx-common (1.28.3-2ubuntu1) ...
debconf: unable to initialize frontend: Dialog
debconf: (No usable dialog-like program is installed, so the dialog based frontend cannot be used. at /usr/share/perl5/Debconf/FrontEnd/Dialog.pm line 79.)
debconf: falling back to frontend: Readline

$ dpkg --get-selections nginx nginx-common
nginx						hold
nginx-common					install
```

The file was the version already installed, so dpkg unpacked it over itself; the hold on `nginx-common` is gone. **`apt-mark unhold`** takes off the one left:

```console runnable
$ sudo apt-mark unhold nginx nginx-common
nginx-common was already not on hold.
Canceled hold on nginx.
```

`dpkg --set-selections` reads selections from its input, one `NAME STATE` per line, the form `--get-selections` prints. It is how a list saved on one machine is set on another, and it holds packages as well as `apt-mark` does:

```console runnable
$ printf '%s\n' 'nginx hold' 'nginx-common hold' | sudo dpkg --set-selections

$ apt-mark showhold | grep nginx
nginx
nginx-common

$ sudo apt-mark unhold nginx nginx-common
Canceled hold on nginx.
Canceled hold on nginx-common.
```

A held package gets no security fixes either. Keep a hold for as long as you need it, and take it off.

## Priorities

A hold says "not this package". A **pin** says which version, by giving versions a priority. `apt-cache policy` shows the priorities:

```console runnable
$ apt-cache policy nginx
nginx:
  Installed: 1.28.3-2ubuntu1
  Candidate: 1.28.3-2ubuntu1.11
  Version table:
     1.28.3-2ubuntu1.11 500
        500 file:/srv/ubuntu resolute-updates/main arm64 Packages
        500 file:/srv/ubuntu resolute-security/main arm64 Packages
 *** 1.28.3-2ubuntu1 500
        500 file:/srv/ubuntu resolute/main arm64 Packages
        100 /var/lib/dpkg/status
```

Each version has a priority, the number after it, and below it the places it comes from, each with its own priority. `***` marks the installed version. Without a pin, a version's priority is the highest of its places'. Every source has 500, and the installed version is also listed from `/var/lib/dpkg/status` with 100. The candidate is the version with the highest priority; among versions with the same priority, the newest. Here that is `1.28.3-2ubuntu1.11`.

apt_preferences(5) says what a priority does:

| Priority | A version with it is installed |
| --- | --- |
| 1000 and more | even when that is a downgrade |
| 990 to 999 | even when it is not from the target release, unless the installed version is newer |
| 500 to 989 | unless a version from the target release is available, or the installed version is newer |
| 100 to 499 | unless a version from another source is available, or the installed version is newer |
| 1 to 99 | only when no version is installed |
| less than 0 | never |

The **target release** is one you can name with `apt install -t RELEASE` or the setting `APT::Default-Release`; its versions get 990. A machine with none, like this one, has every source at 500. The rules that matter most: a higher number wins, below 1000 apt never goes back to an older version than the installed one, and a negative number forbids.

## Pin a release

A pin is a stanza in a file under **`/etc/apt/preferences.d/`**: which packages, which of their versions, and the priority to give them.

```console runnable
$ printf '%s\n' 'Package: nginx nginx-common' 'Pin: release a=resolute' 'Pin-Priority: 990' | sudo tee /etc/apt/preferences.d/nginx
Package: nginx nginx-common
Pin: release a=resolute
Pin-Priority: 990

$ apt-cache policy nginx
nginx:
  Installed: 1.28.3-2ubuntu1
  Candidate: 1.28.3-2ubuntu1
  Version table:
     1.28.3-2ubuntu1.11 500
        500 file:/srv/ubuntu resolute-updates/main arm64 Packages
        500 file:/srv/ubuntu resolute-security/main arm64 Packages
 *** 1.28.3-2ubuntu1 990
        500 file:/srv/ubuntu resolute/main arm64 Packages
        100 /var/lib/dpkg/status
```

- `Package:` names the packages, separated by spaces. A `*` in a name is a glob, so `nginx*` matches every package that starts with `nginx`, and `src:nginx` matches every package built from the source package nginx.
- `Pin:` chooses the versions. `release` matches a field of the `Release` file of the place a version comes from, and `version` the version itself.
- `Pin-Priority:` is the priority those versions get.

The versions from the `resolute` pocket now have 990, the installed one with them; the places below keep their 500, since the pin is on the versions. The candidate is the version installed, so there is nothing to upgrade:

```console runnable
$ sudo apt upgrade
Summary:
  Upgrading: 0, Installing: 0, Removing: 0, Not Upgrading: 0
```

Unlike a hold, the pin is not in `Not upgrading`: the newest version apt wants is the one it has.

`a=` is the field `Suite` of the `Release` file, called the archive. Each pocket has its own suite and the same `Codename`:

```console runnable
$ grep -E '^(Suite|Codename):' /srv/ubuntu/dists/resolute/Release /srv/ubuntu/dists/resolute-security/Release
/srv/ubuntu/dists/resolute/Release:Codename: resolute
/srv/ubuntu/dists/resolute/Release:Suite: resolute
/srv/ubuntu/dists/resolute-security/Release:Codename: resolute
/srv/ubuntu/dists/resolute-security/Release:Suite: resolute-security
```

So `a=resolute` picks the `resolute` pocket alone, and `n=resolute`, the codename, would pick every pocket, the newest version with them. The other fields are `o=` for `Origin`, `l=` for `Label` and `c=` for the component, such as `main`; several go in one pin, separated by commas.

## Go back to a version

Take the pin away, and install the new versions:

```console runnable
$ sudo rm /etc/apt/preferences.d/nginx

$ sudo apt-get install -y -qq nginx nginx-common > /dev/null
debconf: unable to initialize frontend: Dialog
debconf: (No usable dialog-like program is installed, so the dialog based frontend cannot be used. at /usr/share/perl5/Debconf/FrontEnd/Dialog.pm line 79, <STDIN> line 2.)
debconf: falling back to frontend: Readline

$ dpkg-query -W nginx nginx-common
nginx	1.28.3-2ubuntu1.11
nginx-common	1.28.3-2ubuntu1.11
```

A pin of 990 on the old version would now do nothing: below 1000 apt never goes back to a version older than the installed one. 1001 does:

```console runnable
$ printf '%s\n' 'Package: nginx nginx-common' 'Pin: version 1.28.3-2ubuntu1' 'Pin-Priority: 1001' | sudo tee /etc/apt/preferences.d/nginx
Package: nginx nginx-common
Pin: version 1.28.3-2ubuntu1
Pin-Priority: 1001

$ apt-cache policy nginx | head -n 3
nginx:
  Installed: 1.28.3-2ubuntu1.11
  Candidate: 1.28.3-2ubuntu1

$ apt-get -s upgrade | grep -E '^Inst|downgraded'
0 upgraded, 0 newly installed, 2 downgraded, 0 to remove and 0 not upgraded.
Inst nginx [1.28.3-2ubuntu1.11] (1.28.3-2ubuntu1 Ubuntu:26.04/resolute [arm64]) []
Inst nginx-common [1.28.3-2ubuntu1.11] (1.28.3-2ubuntu1 Ubuntu:26.04/resolute [all])

$ apt policy 2>/dev/null | sed -n '/^Pinned/,$p'
Pinned packages:
     nginx -> 1.28.3-2ubuntu1 with priority 1001
     nginx-common -> 1.28.3-2ubuntu1 with priority 1001
```

`apt-get -s` simulates, so it needs no `sudo`. Its `Inst` lines name the version installed in brackets and the one it would install in parentheses. `apt policy` with no names ends with `Pinned packages`, the versions a pin of the `version` form names.

Without a pin, you go back by naming the version, as *apt* did. Going back is a change apt asks about, and `-y` does not answer it:

```console runnable
$ sudo rm /etc/apt/preferences.d/nginx

$ sudo apt install -y nginx=1.28.3-2ubuntu1 nginx-common=1.28.3-2ubuntu1
DOWNGRADING:
  nginx  nginx-common

Summary:
  Upgrading: 0, Installing: 0, Downgrading: 2, Removing: 0, Not Upgrading: 0
Error: Packages were downgraded and -y was used without --allow-downgrades.
```

**`--allow-downgrades`** says yes to it, the way `-y` says yes to the rest:

```console runnable
$ sudo apt-get install -y -qq --allow-downgrades nginx=1.28.3-2ubuntu1 nginx-common=1.28.3-2ubuntu1 > /dev/null
debconf: unable to initialize frontend: Dialog
debconf: (No usable dialog-like program is installed, so the dialog based frontend cannot be used. at /usr/share/perl5/Debconf/FrontEnd/Dialog.pm line 79, <STDIN> line 2.)
debconf: falling back to frontend: Readline

$ dpkg-query -W nginx nginx-common
nginx	1.28.3-2ubuntu1
nginx-common	1.28.3-2ubuntu1
```

The next upgrade takes both forward again, unless a hold or a pin keeps them.

## Forbid a package

A negative priority forbids every version it matches. `Pin: release *` matches every version from any source:

```console runnable
$ printf '%s\n' 'Package: sl' 'Pin: release *' 'Pin-Priority: -1' | sudo tee /etc/apt/preferences.d/no-sl
Package: sl
Pin: release *
Pin-Priority: -1

$ apt-cache policy sl
sl:
  Installed: (none)
  Candidate: (none)
  Version table:
     5.02-1build1 -1
        500 file:/srv/ubuntu resolute/universe arm64 Packages

$ sudo apt install sl
Package sl is not available, but is referred to by another package.
This may mean that the package is missing, has been obsoleted, or
is only available from another source

Error: Package 'sl' has no installation candidate

$ sudo rm /etc/apt/preferences.d/no-sl
```

`Candidate: (none)`: no version may be installed, and apt says the package has no installation candidate. Machines use this for a package that must never arrive as another package's dependency. A hold cannot do it: a hold on a package that is not installed does not stop apt installing it.

## Alternatives

Several programs can do the same job: nano, Neovim and Vim all edit text. Debian's tools that start an editor for you run **`editor`** when you have not chosen one, and the machine decides what `editor` is with the **alternatives** system:

```console runnable
$ ls -l /usr/bin/editor /etc/alternatives/editor
lrwxrwxrwx 1 root root  9 Jun  3 22:46 /etc/alternatives/editor -> /bin/nano
lrwxrwxrwx 1 root root 24 Jun  3 22:46 /usr/bin/editor -> /etc/alternatives/editor
```

`/usr/bin/editor` is a link to `/etc/alternatives/editor`, and that is a link to the program chosen. The chain lets **update-alternatives** change the choice by changing the one link in `/etc/alternatives`. The programs that can be chosen form a **group**, named after its link:

```console runnable
$ update-alternatives --display editor | grep -v slave
editor - auto mode
  link best version is /bin/nano
  link currently points to /bin/nano
  link editor is /usr/bin/editor
/bin/nano - priority 40
/usr/bin/nvim - priority 30
/usr/bin/vim.basic - priority 30
```

The group is in **auto mode**: it points at the alternative with the highest priority, nano at 40. Each package that provides an editor adds itself to the group when it is installed, with a priority it chooses, and takes itself out when it is removed. The `slave` lines that `grep -v` hid are links that follow the main one, here the manual page `editor.1.gz`, so `man editor` shows the page of the editor chosen.

Install ed, the oldest Unix editor:

```console runnable
$ sudo apt-get install -y -qq ed > /dev/null
debconf: unable to initialize frontend: Dialog
debconf: (No usable dialog-like program is installed, so the dialog based frontend cannot be used. at /usr/share/perl5/Debconf/FrontEnd/Dialog.pm line 79, <STDIN> line 1.)
debconf: falling back to frontend: Readline

$ update-alternatives --list editor
/bin/ed
/bin/nano
/usr/bin/nvim
/usr/bin/vim.basic
```

ed added itself with priority -100, low enough that it is chosen only when nothing else is there. **`--set`** chooses one yourself:

```console runnable
$ sudo update-alternatives --set editor /usr/bin/vim.basic
update-alternatives: using /usr/bin/vim.basic to provide /usr/bin/editor (editor) in manual mode

$ ls -l /etc/alternatives/editor
lrwxrwxrwx 1 root root 18 Oct 29 13:01 /etc/alternatives/editor -> /usr/bin/vim.basic

$ update-alternatives --query editor | grep -E '^(Status|Best|Value):'
Status: manual
Best: /bin/nano
Value: /usr/bin/vim.basic
```

`--set` puts the group in **manual mode**. `Best` is still nano, the one auto mode would choose, and `Value` is the one chosen. In manual mode update-alternatives leaves the choice alone when packages are installed, upgraded or removed, unless the chosen program itself is removed. `--query` prints the group in a form meant for scripts.

**`--config`** shows the same choices as a menu and asks for a number:

```console runnable
$ echo | sudo update-alternatives --config editor; echo
There are 4 choices for the alternative editor (providing /usr/bin/editor).

  Selection    Path                Priority   Status
------------------------------------------------------------
  0            /bin/nano            40        auto mode
  1            /bin/ed             -100       manual mode
  2            /bin/nano            40        manual mode
  3            /usr/bin/nvim        30        manual mode
* 4            /usr/bin/vim.basic   30        manual mode

Press <enter> to keep the current choice[*], or type selection number:
```

At a terminal it waits for your number. Here `echo` answers with an empty line, which keeps the choice marked `*`, and the last `echo` ends the line the question left open. Number 0 is auto mode. **`--auto`** puts the group back in it:

```console runnable
$ sudo update-alternatives --auto editor
update-alternatives: using /bin/nano to provide /usr/bin/editor (editor) in auto mode
```

**`--get-selections`** lists every group with its mode and choice:

```console runnable
$ update-alternatives --get-selections | head -n 12
arptables                      auto     /usr/sbin/arptables-nft
awk                            auto     /usr/bin/gawk
builtins.7.gz                  auto     /usr/share/man/man7/bash-builtins.7.gz
c89                            auto     /usr/bin/c89-gcc
c99                            auto     /usr/bin/c99-gcc
cc                             auto     /usr/bin/gcc
cpp                            auto     /usr/bin/cpp
ebtables                       auto     /usr/sbin/ebtables-nft
editor                         auto     /bin/nano
ex                             manual   /usr/bin/vim.basic
infobrowser                    auto     /usr/bin/info
iotop                          auto     /usr/sbin/iotop-c
```

`awk` is gawk, `cc` is gcc. `ex` is in manual mode: Vim and Neovim give `vi`, `vim`, `view`, `ex` and `vimdiff` the same priority, so the course's shell add-on chose `vim.basic` for those five with `--set`, a choice no upgrade turns back. The records are in **`/var/lib/dpkg/alternatives/`**, one file per group, starting with its mode and its link:

```console runnable
$ head -n 2 /var/lib/dpkg/alternatives/editor
auto
/usr/bin/editor
```

## An alternative of your own

**`--install LINK NAME PATH PRIORITY`** adds `PATH` to the group `NAME`, and makes the group, with its link `LINK`, if it is new:

```console runnable
$ sudo update-alternatives --install /usr/local/bin/greeting greeting /usr/bin/hello 10
update-alternatives: using /usr/bin/hello to provide /usr/local/bin/greeting (greeting) in auto mode

$ ls -l /usr/local/bin/greeting /etc/alternatives/greeting
lrwxrwxrwx 1 root root 14 Feb  2  2026 /etc/alternatives/greeting -> /usr/bin/hello
lrwxrwxrwx 1 root root 26 Feb  2  2026 /usr/local/bin/greeting -> /etc/alternatives/greeting

$ greeting
Hello, world!
```

Add a second, a small script, with a higher priority:

```console runnable
$ printf '%s\n' '#!/bin/sh' 'echo "Hi, $USER"' > hi; chmod +x hi

$ sudo update-alternatives --install /usr/local/bin/greeting greeting "$PWD/hi" 20
update-alternatives: using /home/learner/lab/software-and-packages/holds-pins-and-alternatives/hi to provide /usr/local/bin/greeting (greeting) in auto mode

$ greeting
Hi, learner
```

The group is in auto mode, so the higher priority took the link. **`--remove NAME PATH`** takes an alternative out, and auto mode falls back to the next:

```console runnable
$ sudo update-alternatives --remove greeting "$PWD/hi"
update-alternatives: using /usr/bin/hello to provide /usr/local/bin/greeting (greeting) in auto mode

$ greeting
Hello, world!

$ sudo update-alternatives --remove greeting /usr/bin/hello

$ ls -l /usr/local/bin/greeting
ls: cannot access '/usr/local/bin/greeting': No such file or directory
```

Taking out the last one removed the group and its link. A package's scripts do the same: `postinst` runs `--install`, and `prerm` runs `--remove`.

`editor` is the machine's choice. A user's own comes first for the programs that run **sensible-editor**, which many of Debian's tools do:

```console runnable
$ grep -n 'for __sensible_candidate' /usr/bin/sensible-editor
35:for __sensible_candidate in "$VISUAL" "$EDITOR" "$SENSIBLE_EDITOR" "$SELECTED_EDITOR"; do
50:for __sensible_candidate in "$EDITOR" "$SELECTED_EDITOR"; do
54:for __sensible_candidate in editor nano nano-tiny vi; do
```

Line 35 tries the variables `$VISUAL` and `$EDITOR`, and two of its own. Line 50 tries again after reading `~/.selected_editor`, which the command `select-editor` writes when you pick an editor from its menu. Only line 54 falls back to `editor`, then nano and vi. So `export EDITOR=vim` in your `~/.bashrc` chooses for you, and `update-alternatives` for everyone.

```console runnable
$ exit
logout
```

```mistakes
- **A hold left on.** A held package gets no new versions, security fixes among them. `apt-mark showhold` lists the holds; take each off when its reason is gone.
- **A hold to keep a package off the machine.** A hold on a package that is not installed does not stop apt installing it. A pin with a negative priority does.
- **`dpkg -i` on a held package.** dpkg installs it, and sets the selection back to `install`, so the hold is gone. Hold it again after.
- **A pin below 1000 to go back to an older version.** Below 1000 apt never chooses a version older than the installed one. Use 1001, or install the version by name with `--allow-downgrades`.
- **`Pin: release n=resolute` for the release pocket.** The codename is the same in every pocket, the security pocket too, so the newest version still wins. `a=resolute` names the pocket.
- **Pinning one package of a set.** nginx needs nginx-common at its own version. Pin both, or `nginx*`, or `src:nginx`.
- **Changing `/etc/alternatives/editor` with `ln`.** The group stays in auto mode, and the next package that changes the group puts the link back. `update-alternatives --set` is the way to choose.
- **`--install` with a high priority to choose a program.** It wins only until a package arrives with a higher one. `--set` puts the group in manual mode.
```

```quiz
id: hp-upgrade
question: "nginx and nginx-common are held. What does `sudo apt upgrade` do with them?"
options:
  - text: "Leaves both at their versions, and lists them under `Not upgrading`"
    correct: true
  - "Upgrades them, since a hold only stops `apt install`"
  - "Stops with an error until the holds are taken off"
  - "Removes them, since their versions are held back"
explanation: "A hold stops apt changing a package on its own. Naming it with `apt install` asks for the change, and dpkg installs a file you give it whatever the hold."
```

```quiz
id: hp-dpkg
question: "nginx-common is held, and you run `sudo dpkg -i nginx-common_1.28.3-2ubuntu1_all.deb`. What happens?"
options:
  - text: "dpkg installs it, and the hold is gone: its selection is `install` again"
    correct: true
  - "dpkg refuses, since the package is held"
  - "dpkg installs it, and the package stays held"
  - "dpkg unpacks it and leaves it unconfigured until the hold is taken off"
explanation: "Holds are for apt and the tools like it. dpkg installs what you give it, and installing sets the selection to `install`."
```

```quiz
id: hp-downgrade
question: "nginx 1.28.3-2ubuntu1.11 is installed. Which pin makes apt's candidate 1.28.3-2ubuntu1, so that the next upgrade goes back to it?"
options:
  - text: "`Pin: version 1.28.3-2ubuntu1` with `Pin-Priority: 1001`"
    correct: true
  - "`Pin: version 1.28.3-2ubuntu1` with `Pin-Priority: 990`"
  - "`Pin: release a=resolute` with `Pin-Priority: 990`"
  - "`Pin: release n=resolute` with `Pin-Priority: 1001`"
explanation: "Below 1000 apt never chooses a version older than the installed one. `n=resolute` matches every pocket, so it raises the new version with the old."
```

```quiz
id: hp-release
question: "Ubuntu's pockets `resolute`, `resolute-updates` and `resolute-security` share `Codename: resolute`. Which pin prefers the versions of the `resolute` pocket alone?"
options:
  - text: "`Pin: release a=resolute`"
    correct: true
  - "`Pin: release n=resolute`"
  - "`Pin: release c=resolute`"
  - "`Pin: origin resolute`"
explanation: "`a=` is the archive, the `Suite` field, which each pocket has its own of. `n=` is the codename, which they share, and `c=` is the component, such as `main`."
```

```quiz
id: hp-forbid
question: "A file in `/etc/apt/preferences.d` says `Package: sl`, `Pin: release *` and `Pin-Priority: -1`. What does `sudo apt install sl` do?"
options:
  - text: "Fails: sl has no installation candidate"
    correct: true
  - "Installs the oldest version of sl"
  - "Installs sl, since naming a package overrides a pin"
  - "Installs sl and holds it"
explanation: "A negative priority prevents a version from being installed, and the pin matches every version, so `apt-cache policy sl` shows `Candidate: (none)`."
```

```quiz
id: hp-auto
question: "`update-alternatives --query editor` says `Status: auto` and `Value: /bin/nano`. A package arrives that adds an editor with priority 60. What happens to `editor`?"
options:
  - text: "It points at the new editor, since auto mode follows the highest priority"
    correct: true
  - "It stays at nano until you run `update-alternatives --config editor`"
  - "It stays at nano, since nano was there first"
  - "The group goes to manual mode"
explanation: "In auto mode the group points at the alternative with the highest priority, which changes as packages come and go. `--set` puts it in manual mode, which keeps a choice."
```

```task
id: hp-rollback
title: Back to the old nginx, and stay there
goal: |
  In the lab machine, nginx and nginx-common `1.28.3-2ubuntu1.11` are installed. Go back to version `1.28.3-2ubuntu1` of both, and make sure that `apt upgrade` and `apt full-upgrade` leave them at it.
setup: |
  lab stop
  lab run 'apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq nginx nginx-common' > /dev/null 2>&1
hints:
  - '`apt-cache policy nginx` lists the versions. Naming a version with `NAME=VERSION` installs it, and going back needs `--allow-downgrades` as well as `-y`.'
  - 'nginx needs nginx-common at its own version, so name both.'
  - 'Once they are back, `sudo apt-mark hold nginx nginx-common` keeps them there. A pin of 1001 on the version would do it too.'
checks:
  - name: nginx and nginx-common are at 1.28.3-2ubuntu1
    run: |
      lab run "dpkg-query -W -f '\${Package} \${Version} \${db:Status-Status}\n' nginx nginx-common"
    expect: |
      nginx 1.28.3-2ubuntu1 installed
      nginx-common 1.28.3-2ubuntu1 installed
  - name: an upgrade leaves them there
    run: |
      lab run 'apt-get update -qq && apt-get -s dist-upgrade' | grep -E '^Inst nginx' || echo "full-upgrade keeps nginx and nginx-common"
    expect: full-upgrade keeps nginx and nginx-common
solution: |
  lab run 'apt-get install -y -q --allow-downgrades nginx=1.28.3-2ubuntu1 nginx-common=1.28.3-2ubuntu1'
  lab run 'apt-mark hold nginx nginx-common'
  lab run 'apt-get -s dist-upgrade' | tail -n 1
```

```task
id: hp-pin
title: Choose a version before installing
goal: |
  In the lab machine, nginx is not installed. Make apt choose version `1.28.3-2ubuntu1` of nginx and nginx-common, so that a later `sudo apt install nginx` installs that version. Do not install nginx now.
setup: |
  lab stop
  lab run 'apt-get update -qq' > /dev/null 2>&1
hints:
  - '`apt-cache policy nginx` shows the candidate and every version with its priority.'
  - 'A file in `/etc/apt/preferences.d/` with `Package:`, `Pin:` and `Pin-Priority:` gives versions a priority. A hold does nothing for a package that is not installed.'
  - 'Pin both packages, either to `version 1.28.3-2ubuntu1` or to `release a=resolute`, with a priority above 500.'
checks:
  - name: nginx is not installed
    run: |
      s=$(lab run "dpkg-query -W -f '\${db:Status-Status}' nginx 2>/dev/null")
      case "$s" in ''|not-installed|config-files) echo "nginx is not installed" ;; *) echo "nginx is $s" ;; esac
    expect: nginx is not installed
  - name: apt chooses 1.28.3-2ubuntu1 for both
    run: |
      lab run 'apt-get update -qq && apt-cache policy nginx nginx-common' | grep -E '^[a-z]|Candidate:' | sed 's/^ *//'
    expect: |
      nginx:
      Candidate: 1.28.3-2ubuntu1
      nginx-common:
      Candidate: 1.28.3-2ubuntu1
solution: |
  lab run "printf '%s\n' 'Package: nginx nginx-common' 'Pin: release a=resolute' 'Pin-Priority: 990' > /etc/apt/preferences.d/nginx"
  lab run 'apt-cache policy nginx nginx-common' | grep -E '^[a-z]|Candidate:'
```

```task
id: hp-editor
title: Vim for everyone
goal: |
  In the lab machine, make the command `editor` run `/usr/bin/vim.basic`, as a choice that installing, upgrading or removing other editors does not change.
setup: |
  lab stop
hints:
  - '`update-alternatives --display editor` shows the group, its mode and its choices.'
  - 'In auto mode the group follows the highest priority. A choice you make yourself puts it in manual mode.'
  - '`sudo update-alternatives --set editor /usr/bin/vim.basic`, or `sudo update-alternatives --config editor` and its number.'
checks:
  - name: the editor group is in manual mode at vim.basic
    run: |
      lab run 'update-alternatives --query editor' | grep -E '^(Status|Value):'
    expect: |
      Status: manual
      Value: /usr/bin/vim.basic
  - name: editor runs vim.basic
    run: |
      lab run 'readlink -f /usr/bin/editor'
    expect: /usr/bin/vim.basic
solution: |
  lab run 'update-alternatives --set editor /usr/bin/vim.basic'
  lab run 'update-alternatives --query editor' | grep -E '^(Status|Value):'
```
