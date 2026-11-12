---
id: apparmor
title: AppArmor
summary: "Permissions say what a user may do; AppArmor says what a program may do, whoever runs it. See which programs Ubuntu confines, read a profile, write one for a program of your own, watch it refuse, find the refusals in the audit log, switch a profile between enforce and complain mode, and disable one."
minutes: 50
objectives:
  - Say what mandatory access control adds to file permissions, and how AppArmor attaches a profile to a program
  - Read AppArmor's state with `aa-status`, `ps -Z` and `/sys/kernel/security/apparmor`
  - Write a profile in `/etc/apparmor.d` with file, capability and network rules, and load it with `apparmor_parser`
  - Find AppArmor's refusals in the audit log, and use complain mode to learn what a program needs
  - Switch profiles with `aa-enforce`, `aa-complain` and `aa-disable`, and say what `aa-genprof` and `aa-logprof` do
sources:
  - title: "apparmor(7)"
    url: https://manpages.ubuntu.com/manpages/noble/en/man7/apparmor.7.html
  - title: "apparmor.d(5)"
    url: https://manpages.ubuntu.com/manpages/noble/en/man5/apparmor.d.5.html
  - title: "apparmor_parser(8)"
    url: https://manpages.ubuntu.com/manpages/noble/en/man8/apparmor_parser.8.html
  - title: "aa-status(8)"
    url: https://manpages.ubuntu.com/manpages/noble/en/man8/aa-status.8.html
  - title: "Ubuntu Server documentation: AppArmor"
    url: https://documentation.ubuntu.com/server/how-to/security/apparmor/
resources:
  - title: "AppArmor wiki: profile language"
    url: https://gitlab.com/apparmor/apparmor/-/wikis/AppArmor_Core_Policy_Reference
    kind: reference
    note: "Every rule the profile language has, with examples."
  - title: "AppArmor wiki: Profiling with tools"
    url: https://gitlab.com/apparmor/apparmor/-/wikis/Profiling_with_tools
    kind: guide
    note: "aa-genprof and aa-logprof, step by step."
---

## A rule for the program

File permissions answer one question: may this user do this to this file? A web server runs as one user, so it may read everything that user can, and if it's broken into, so may the intruder. **Mandatory access control** adds a second question: may this *program* do it? The answer comes from a policy the administrator writes, which the program and its user can't change, hence *mandatory*. A web server confined to its content and its logs can be taken over and still can't read `/etc/shadow`, start a shell or open a connection out.

Linux has this through **Linux Security Modules**, hooks in the kernel that a module answers on every access. **AppArmor** is the one Ubuntu, Debian and SUSE use, and **SELinux**, the next lesson, the one Red Hat's family uses. AppArmor's policy is a **profile** per program, attached by the program's path, listing what it may touch.

AppArmor is part of the kernel, which in a container would be the node's own, so this lesson runs in the virtual machine:

```console runnable
$ vm

$ cat /sys/kernel/security/lsm; echo
lockdown,capability,landlock,yama,apparmor,bpf,ima,evm

$ cat /sys/module/apparmor/parameters/enabled
Y
```

`lsm` lists the security modules this kernel runs, in order. Every one is asked, and any one can refuse; the first ones, such as `capability`, are always there.

```console runnable
$ sudo aa-status | grep -E '^[0-9]+ '
199 profiles are loaded.
123 profiles are in enforce mode.
2 profiles are in complain mode.
0 profiles are in prompt mode.
0 profiles are in kill mode.
74 profiles are in unconfined mode.
3 processes have profiles defined.
3 processes are in enforce mode.
0 processes are in complain mode.
0 processes are in prompt mode.
0 processes are in kill mode.
0 processes are unconfined but have a profile defined.
0 processes are in mixed mode.
```

`aa-status` without the `grep` lists every profile under its mode. The **modes**:

- **enforce**: what the profile doesn't allow is refused, and logged.
- **complain**: nothing is refused, and what would have been is logged. It's for writing and testing a profile.
- **unconfined**: the profile allows everything, and exists only to give the program a name AppArmor can attach other rules to. Most of these on Ubuntu are for programs, such as browsers, that need to make user namespaces, which Ubuntu otherwise restricts.
- **kill** and **prompt**: kill the process on a refusal, or ask a program in user space.

"processes are unconfined but have a profile defined" is the line to watch: a program that was running before its profile was loaded keeps running without it, until it's restarted. Which processes run under which profile is in their **label**:

```console runnable
$ ps -eo label,pid,comm | grep -v '^unconfined'
LABEL                               PID COMMAND
/usr/sbin/chronyd (enforce)         808 chronyd
/usr/sbin/chronyd (enforce)         812 chronyd
rsyslogd (enforce)                  841 rsyslogd
```

The time server, which runs as two processes, and the system log's `rsyslogd` are the confined ones here. `ps -Z` and `ls -Z` are the general forms, shared with SELinux.

## Reading a profile

Profiles are files in **`/etc/apparmor.d`**:

```console runnable
$ ls /etc/apparmor.d | head -n 12
1password
Discord
MongoDB_Compass
QtWebEngineProcess
Xorg
abi
abstractions
alsamixer
apache2.d
babeld
balena-etcher
bfdd

$ grep -v '^ *#' /etc/apparmor.d/Discord | grep .
abi <abi/5.0>,
include <tunables/global>
profile Discord /usr/share/discord/Discord flags=(unconfined) {
  userns,
  @{exec_path} mr,
  include if exists <local/Discord>
}
```

The profiles named after applications, from `1password` on, are newer, and different. Since 24.04, Ubuntu stops a program that isn't root from making a user namespace, which some programs, browsers above all, use for their own sandboxes. Each of these profiles gives one such program that back and confines it in no other way: `flags=(unconfined)`, with `userns,` to allow the namespaces and `@{exec_path} mr,` to let the program map itself. `profile NAME PATH` gives the profile a name apart from the program it attaches to. The classic profiles are named after the program's path with the slashes turned into dots, such as `usr.sbin.chronyd`, the time server's:

```console runnable
$ grep -v -E '^ *#( |$)' /etc/apparmor.d/usr.sbin.chronyd | grep . | head -n 24
abi <abi/3.0>,
#include <tunables/global>
/usr/sbin/chronyd flags=(attach_disconnected) {
  #include <abstractions/base>
  #include <abstractions/nameservice>
  capability chown,
  capability dac_override,
  capability dac_read_search,
  capability net_admin,
  capability net_bind_service,
  capability net_raw,
  capability setgid,
  capability setuid,
  capability sys_nice,
  capability sys_resource,
  capability sys_time,
  /usr/sbin/chronyd mr,
  /etc/chrony/{,**} r,
  /var/lib/chrony/{,*} rw,
  /var/log/chrony/{,*} rw,
  @{run}/chrony/{,**} rw,
  @{run}/chrony-dhcp/{,*} r,
  @{sys}/**/hwmon[0-9]*/temp[0-9]*_input r,
  /etc/chrony.* r,
```

- **`abi <abi/3.0>`**: which version of the rule language the profile is written to. It's 3.0 here, an old one; the Discord profile is written to 5.0, and the one you'll write below to 4.0. The parser reads each the way it was meant.
- **`#include <tunables/global>`**: variables such as `@{HOME}` and `@{PROC}`, set in `/etc/apparmor.d/tunables`. `#include` is the old spelling of `include`, and both work. It looks like a comment, which is why the `grep` removes only the lines where `#` is followed by a space or nothing.
- **`/usr/sbin/chronyd ... {`**: the profile, attached to that program. `flags=` sets things such as `(complain)`.
- **`#include <abstractions/base>`**: a set of rules most programs need, the C library, locales, `/dev/null`. **Abstractions** in `/etc/apparmor.d/abstractions` keep profiles short: `nameservice` is for looking up users and hosts.
- **`capability NAME`**: which of root's capabilities the program may use; `sys_time` is what lets it set the clock. A root process confined without a capability can't use it.
- **File rules**: a path, with globs, and what may be done to it. `*` matches within a directory and `**` across directories; `{,**}` is the directory itself or anything under it.

The letters of a file rule:

| Letter | Allows |
| --- | --- |
| `r`, `w`, `a` | Read, write, append only |
| `l`, `k`, `m` | Make hard links, lock, map into memory as code |
| `ix` | Run it, under this same profile |
| `px`, `cx` | Run it under its own profile, or a child profile in this one; refuse if there's none |
| `Px`, `Cx`, `Ux` | The same, cleaning the environment; `Ux` runs it unconfined |

Before a path, **`owner`** limits the rule to files the process's user owns, and **`deny`** refuses it even if another rule allows it, without logging. Other kinds of rule are `network inet stream,` for TCP sockets, `signal`, `ptrace`, `mount` and `dbus`.

Profiles are **allow lists**: anything not mentioned is refused. And **`/etc/apparmor.d/local/`** holds a file per profile that the profile includes, for a site's additions, which a package upgrade doesn't overwrite.

## A profile of your own

Copy a `cat` to a new name, so that it's a program with no profile, and confine it to reading `/etc/hostname`. The copy has to be GNU's, `gnucat`. This Ubuntu's own `cat` comes from the Rust rewrite of coreutils, which is a single program for every command: it decides what to do from the name it was run by, so a copy named `peek` only says `coreutils: unknown program 'peek'`. `gnucat` is a program of its own:

```console runnable
$ sudo cp /usr/bin/gnucat /usr/local/bin/peek

$ printf '%s\n' 'abi <abi/4.0>,' 'include <tunables/global>' '' '/usr/local/bin/peek {' '  include <abstractions/base>' '' '  /etc/hostname r,' '}' | sudo tee /etc/apparmor.d/usr.local.bin.peek
abi <abi/4.0>,
include <tunables/global>

/usr/local/bin/peek {
  include <abstractions/base>

  /etc/hostname r,
}

$ sudo apparmor_parser -r /etc/apparmor.d/usr.local.bin.peek

$ sudo grep peek /sys/kernel/security/apparmor/profiles
/usr/local/bin/peek (enforce)
```

**`apparmor_parser`** compiles a profile and loads it into the kernel: `-a` adds, `-r` replaces, adding if it's new, and `-R` removes. `/sys/kernel/security/apparmor/profiles` lists what's loaded, for root only. At boot, `apparmor.service` loads every profile in the directory. Now use it:

```console runnable
$ peek /etc/hostname
vm

$ peek /etc/passwd
peek: /etc/passwd: Permission denied

$ ls -l /etc/passwd
-rw-r--r-- 1 root root 1843 Nov 10 21:45 /etc/passwd
```

Everyone may read `/etc/passwd`, and `peek` still can't: the permissions said yes, and AppArmor said no. The same is true for root: `sudo peek /etc/passwd` is refused too.

## The refusals in the log

AppArmor sends each refusal to the kernel's audit system, so with `auditd` running they are in its log as **`AVC`** records, and `ausearch` from the last lesson finds them:

```console runnable
$ sudo ausearch -m AVC -i | grep 'apparmor=' | tail -n 1
type=AVC msg=audit(11/10/26 22:42:17.259:301) : apparmor=DENIED operation=open class="file" profile=/usr/local/bin/peek name=/etc/passwd pid=1225 comm=peek requested_mask=r denied_mask=r fsuid=learner ouid=root
```

- **`apparmor=DENIED`**: refused; `ALLOWED` is a complain-mode entry, and `STATUS` a profile being loaded.
- **`operation`**, **`name`**: what was tried, on which path.
- **`profile`**: whose rules said no.
- **`requested_mask`** and **`denied_mask`**: which letters were asked for and which weren't allowed.
- **`fsuid`** and **`ouid`**: the user the program ran as, and the file's owner. Neither changed the answer, as AppArmor goes by the profile.

Without `auditd`, the same lines go to the kernel log, where `journalctl -k -g apparmor` finds them.

## Complain mode

Not every file is out of `peek`'s reach. `abstractions/base` has the rule `/{usr/,}lib{,32,64}/** r,`, read anything under `/usr/lib`, where the libraries are, so `peek /etc/os-release`, a link to `/usr/lib/os-release`, works even now. An include brings in more than its name suggests, and it's worth reading the abstractions a profile uses.

Writing a profile from nothing means knowing every file a program touches, which nobody does. **Complain mode** lets the program run and logs what enforce mode would refuse, so the log becomes the list of what to add:

```console runnable
$ sudo aa-complain /usr/local/bin/peek
Setting /usr/local/bin/peek to complain mode.

$ peek /etc/resolv.conf | head -n 1
# This is /run/systemd/resolve/stub-resolv.conf managed by man:systemd-resolved(8).

$ sudo ausearch -m AVC -c peek -i | grep 'apparmor=ALLOWED'
type=AVC msg=audit(11/10/26 22:42:41.660:311) : apparmor=ALLOWED operation=open class="file" profile=/usr/local/bin/peek name=/run/systemd/resolve/stub-resolv.conf pid=1280 comm=peek requested_mask=r denied_mask=r fsuid=learner ouid=systemd-resolve
type=AVC msg=audit(11/10/26 22:42:41.663:312) : apparmor=ALLOWED operation=file_perm class="file" profile=/usr/local/bin/peek name=/run/systemd/resolve/stub-resolv.conf pid=1280 comm=peek requested_mask=r denied_mask=r fsuid=learner ouid=systemd-resolve
type=AVC msg=audit(11/10/26 22:42:41.668:313) : apparmor=ALLOWED operation=file_perm class="file" profile=/usr/local/bin/peek name=/run/systemd/resolve/stub-resolv.conf pid=1280 comm=peek requested_mask=r denied_mask=r fsuid=learner ouid=systemd-resolve

$ grep flags /etc/apparmor.d/usr.local.bin.peek
/usr/local/bin/peek flags=(complain) {
```

`-c peek` keeps the events of commands named `peek`. The log names `/run/systemd/resolve/stub-resolv.conf`, not `/etc/resolv.conf`: the one in `/etc` is a link, as the file's first line says, and AppArmor checks the path the link leads to. The first record is the `open`; the two `file_perm` ones are `peek`'s reads after it, which AppArmor checks again, since nothing in the profile allows the file. `aa-complain` wrote `flags=(complain)` into the file and reloaded it, so the mode lasts across reboots. Add the rule, and go back to enforcing:

```console runnable
$ sudo sed -i 's|^  /etc/hostname r,|&\n  /run/systemd/resolve/stub-resolv.conf r,|' /etc/apparmor.d/usr.local.bin.peek

$ sudo aa-enforce /usr/local/bin/peek
Setting /usr/local/bin/peek to enforce mode.

$ peek /etc/resolv.conf | head -n 1
# This is /run/systemd/resolve/stub-resolv.conf managed by man:systemd-resolved(8).

$ peek /etc/passwd
peek: /etc/passwd: Permission denied
```

That loop, run the program in complain mode, read the log, add the rules, is what **`aa-genprof`** automates: it makes an empty profile in complain mode, asks you to use the program, then reads the log and asks about each access, allow, deny, or use an abstraction or a glob instead. **`aa-logprof`** does the second half for an existing profile. Both ask questions, so they're for a terminal, not a script. **`aa-unconfined`** lists running programs that have network sockets and no profile, which are where a profile does the most good.

## Disabling a profile

When a profile stops a program from working and there's no time to fix it, disable it rather than deleting it:

```console runnable
$ sudo aa-disable /usr/local/bin/peek
Disabling /usr/local/bin/peek.

$ ls -l /etc/apparmor.d/disable/ | grep peek
lrwxrwxrwx 1 root root 34 Nov 10 22:43 usr.local.bin.peek -> /etc/apparmor.d/usr.local.bin.peek

$ sudo grep -c peek /sys/kernel/security/apparmor/profiles
0

$ peek /etc/passwd | head -n 1
root:x:0:0:root:/root:/bin/bash
```

`aa-disable` unloads the profile and puts a link to it in **`/etc/apparmor.d/disable/`**, which the boot-time load skips; the first `aa-disable` makes the directory. The file stays, to be fixed and enabled again with `aa-enforce`. The `apparmor_parser` way is the same two steps: `apparmor_parser -R FILE` and the link. Switching AppArmor off altogether is the kernel parameter `apparmor=0`, which takes every profile away at once and is almost never the right fix.

Leave the virtual machine:

```console runnable
$ exit
logout
```

```quiz
id: aa-mac
question: "A web server runs as `www-data`, and an intruder takes it over. Which stops them reading `/etc/ssl/private/site.key`, which `www-data` may read?"
options:
  - text: "An AppArmor profile for the server that doesn't list the key"
    correct: true
  - text: "The file's permissions"
  - text: "Running the server as root"
  - text: "Nothing: www-data may read it"
explain: "Mandatory access control asks whether the program may, as well as the user."
```

```quiz
id: aa-modes
question: "What's the difference between enforce and complain mode?"
options:
  - text: "Enforce refuses and logs what the profile doesn't allow; complain allows it and logs it"
    correct: true
  - text: "Complain refuses without logging"
  - text: "Enforce applies to root only"
  - text: "Complain mode unloads the profile"
explain: "Complain mode is for learning what a program needs."
```

```quiz
id: aa-allow-list
question: "A profile mentions only `/etc/hostname r,`. What happens when the program opens `/etc/passwd`, which everyone may read?"
options:
  - text: "It's refused, since profiles allow only what they list"
    correct: true
  - text: "It's allowed, since the permissions allow it"
  - text: "It's allowed and logged"
  - text: "The program is killed"
explain: "Both the permissions and the profile have to say yes."
```

```quiz
id: aa-symlink
question: "A confined program opens `/etc/resolv.conf`, a link to `/run/systemd/resolve/stub-resolv.conf`. Which path does the profile need?"
options:
  - text: "/run/systemd/resolve/stub-resolv.conf, the path the link leads to"
    correct: true
  - text: "/etc/resolv.conf"
  - text: "Both"
  - text: "Neither: links are always allowed"
explain: "AppArmor checks the resolved path; the log's name= shows it."
```

```quiz
id: aa-running
question: "A profile is loaded for a daemon that was already running. Is the daemon confined?"
options:
  - text: "No, not until it's restarted; aa-status counts it as unconfined but with a profile defined"
    correct: true
  - text: "Yes, at once"
  - text: "Only for files it opens from then on"
  - text: "Yes, if the profile is in enforce mode"
explain: "A profile attaches when the program is started."
```

```quiz
id: aa-parser
question: "What does `apparmor_parser -r FILE` do?"
options:
  - text: "Compiles the profile and loads it into the kernel, replacing a loaded one of the same name"
    correct: true
  - text: "Removes the profile"
  - text: "Reads the log and suggests rules"
  - text: "Checks the file and changes nothing"
explain: "-a adds, -r replaces, -R removes."
```

```quiz
id: aa-disable-link
question: "How does `aa-disable` keep a profile from loading at the next boot?"
options:
  - text: "It links the profile into /etc/apparmor.d/disable/, which the boot-time load skips"
    correct: true
  - text: "It deletes the profile"
  - text: "It sets flags=(disabled) in the file"
  - text: "It adds apparmor=0 to the kernel's command line"
explain: "The file stays, to be fixed and enforced again."
```

```quiz
id: aa-local
question: "Where should a site's extra rules for a packaged profile go?"
options:
  - text: "In its file under /etc/apparmor.d/local/, which the profile includes and upgrades leave alone"
    correct: true
  - text: "In the profile itself"
  - text: "In /etc/apparmor.d/tunables/global"
  - text: "In /etc/apparmor.d/disable/"
explain: "A package upgrade can replace the profile; local files survive."
```

```quiz
id: aa-genprof
question: "What does `aa-genprof` do?"
options:
  - text: "Makes a profile in complain mode, then turns what the log shows into rules, asking about each"
    correct: true
  - text: "Downloads profiles for common programs"
  - text: "Lists programs without profiles"
  - text: "Converts SELinux policy"
explain: "aa-logprof does the second half for a profile that exists; aa-unconfined lists programs with sockets and no profile."
```

## The commands

| Command | What it does |
| --- | --- |
| `aa-status` | Loaded profiles by mode, and confined processes |
| `ps -eZ`, `ps -eo label,pid,comm` | Each process's AppArmor label |
| `/etc/apparmor.d/`, `abstractions/`, `tunables/`, `local/` | Profiles, shared rules, variables, site additions |
| `apparmor_parser -a`, `-r`, `-R FILE` | Loads, replaces, removes a profile |
| `/sys/kernel/security/apparmor/profiles` | What's loaded, with modes |
| `aa-enforce`, `aa-complain PROGRAM` | Switches a profile's mode, in its file too |
| `aa-disable PROGRAM`, `/etc/apparmor.d/disable/` | Unloads a profile and keeps it from loading at boot |
| `aa-genprof`, `aa-logprof` | Builds or extends a profile from the log, interactively |
| `aa-unconfined` | Programs with network sockets and no profile |
| `ausearch -m AVC -i` | AppArmor's refusals, in the audit log |

```mistakes
- **Trusting permissions to stop a confined program.** Both have to allow it; read the `AVC` record.
- **Writing the link's path.** AppArmor checks where a link leads.
- **Loading a profile and not restarting the program.** It runs unconfined until it starts again.
- **Editing a packaged profile.** An upgrade can overwrite it; use `local/`.
- **Leaving a profile in complain mode.** It refuses nothing.
- **Deleting a profile, or booting with `apparmor=0`, to fix one program.** `aa-complain` or `aa-disable` it, and fix it.
```

## Practice

Run these in the virtual machine. Each setup stops it first, so that the first check boots it. Make the change in a `vm` shell with `sudo`, or from the node with `vm run`, which runs a command as root in the machine.

```task
id: aa-confine
title: Confine a program
goal: |
  In the virtual machine, `/usr/local/bin/show` is a copy of GNU's `cat` with no profile. Write a profile for it in `/etc/apparmor.d/usr.local.bin.show`, in enforce mode, that lets it read `/etc/hostname` and `/etc/issue` and nothing else beyond what `abstractions/base` gives. Load it, and make sure it's loaded at every boot.

  The check reboots it.
setup: |
  vm stop
  vm run 'cp /usr/bin/gnucat /usr/local/bin/show'
hints:
  - 'The profile for `peek` in the lesson is the pattern.'
  - '`apparmor_parser -r` loads it now; a file in `/etc/apparmor.d` is loaded at boot.'
checks:
  - name: after a reboot, it's loaded in enforce mode
    run: |
      vm reboot && vm run 'grep "^/usr/local/bin/show " /sys/kernel/security/apparmor/profiles'
    expect: /usr/local/bin/show (enforce)
    timeout: 300
  - name: it reads the two files and not /etc/passwd, for learner and root
    run: |
      vm run 'su learner -c "show /etc/hostname /etc/issue > /dev/null && echo read"; su learner -c "show /etc/passwd > /dev/null 2>&1 || echo refused"; show /etc/passwd > /dev/null 2>&1 || echo refused'
    expect: |
      read
      refused
      refused
    timeout: 300
solution: |
  vm run "printf '%s\n' 'abi <abi/4.0>,' 'include <tunables/global>' '/usr/local/bin/show {' '  include <abstractions/base>' '  /etc/hostname r,' '  /etc/issue r,' '}' > /etc/apparmor.d/usr.local.bin.show && apparmor_parser -r /etc/apparmor.d/usr.local.bin.show"
```

```task
id: aa-learn
title: From complain to enforce
goal: |
  In the virtual machine, `/usr/local/bin/report` has a profile in complain mode, written before anyone knew everything it reads. It reads `/etc/hostname` and one more file. Run `report`, find the file its profile is missing from the audit log, add a rule for it, and put the profile in enforce mode for good.

  The check reboots it.
setup: |
  vm stop
  vm run "printf '%s\n' '#!/bin/sh' 'read -r h < /etc/hostname; echo \"host: \$h\"' 'read -r r < /etc/issue.net; echo \"release: \$r\"' > /usr/local/bin/report && chmod 755 /usr/local/bin/report"
  vm run "printf '%s\n' 'abi <abi/4.0>,' 'include <tunables/global>' '/usr/local/bin/report flags=(complain) {' '  include <abstractions/base>' '  /usr/local/bin/report r,' '  /usr/bin/dash ix,' '  /etc/hostname r,' '}' > /etc/apparmor.d/usr.local.bin.report && apparmor_parser -r /etc/apparmor.d/usr.local.bin.report"
hints:
  - 'Run `report`, then `ausearch -m AVC -i | grep apparmor=ALLOWED` lists what complain mode let through.'
  - 'Add a rule for that path, then `aa-enforce /usr/local/bin/report`.'
checks:
  - name: after a reboot, the profile is in enforce mode
    run: |
      vm reboot && vm run 'grep "^/usr/local/bin/report " /sys/kernel/security/apparmor/profiles'
    expect: /usr/local/bin/report (enforce)
    timeout: 300
  - name: report works, and still can't read /etc/passwd
    run: |
      vm run 'su learner -c report | cut -d: -f1; aa-exec -p /usr/local/bin/report cat /etc/passwd > /dev/null 2>&1 || echo refused'
    expect: |
      host
      release
      refused
    timeout: 300
solution: |
  vm run 'su learner -c report; ausearch --input-logs -m AVC -i | grep apparmor=ALLOWED'
  vm run 'sed -i "s|^  /etc/hostname r,|&\n  /etc/issue.net r,|" /etc/apparmor.d/usr.local.bin.report && aa-enforce /usr/local/bin/report'
```

```task
id: aa-off
title: Take a profile out of service
goal: |
  In the virtual machine, a profile for `/usr/local/bin/backup-list` stops it working, and nobody has time to fix it today. Disable the profile so that it's unloaded now and not loaded at the next boot, keeping its file in `/etc/apparmor.d` for later.

  The check reboots it.
setup: |
  vm stop
  vm run "cp /usr/bin/gnuls /usr/local/bin/backup-list && printf '%s\n' 'abi <abi/4.0>,' 'include <tunables/global>' '/usr/local/bin/backup-list {' '  include <abstractions/base>' '}' > /etc/apparmor.d/usr.local.bin.backup-list && apparmor_parser -r /etc/apparmor.d/usr.local.bin.backup-list"
hints:
  - '`aa-disable` does both halves.'
  - 'By hand: `apparmor_parser -R` and a link in `/etc/apparmor.d/disable/`.'
checks:
  - name: after a reboot, the profile isn't loaded, its file is kept, and the program works
    run: |
      vm reboot && vm run 'grep -c backup-list /sys/kernel/security/apparmor/profiles; ls /etc/apparmor.d/usr.local.bin.backup-list; su learner -c "backup-list /etc/apparmor.d/disable" | grep -c backup-list'
    expect: |
      0
      /etc/apparmor.d/usr.local.bin.backup-list
      1
    timeout: 300
solution: |
  vm run 'aa-disable /usr/local/bin/backup-list'
```
