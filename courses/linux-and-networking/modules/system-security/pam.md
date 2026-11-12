---
id: pam
title: PAM
summary: "Read how a program that logs someone in asks PAM instead of checking passwords itself: one file per service in /etc/pam.d, four kinds of question, and a stack of modules each marked required, requisite, sufficient or optional. Test stacks with pamtester before anyone logs in through them, limit who may use su with pam_listfile, and set resource limits for a user's sessions with pam_limits."
minutes: 55
objectives:
  - Say what PAM is for, find the service file a program uses in `/etc/pam.d`, and name the four management groups `auth`, `account`, `password` and `session`
  - Read a stack line by line, and say what `required`, `requisite`, `sufficient`, `optional` and the bracketed `[success=1 default=ignore]` form do with each result
  - Test a stack with `pamtester` without logging in, and find PAM's messages in the journal
  - Let only listed users run `su` with `pam_listfile`, and set a user's limits in `/etc/security/limits.d` with `pam_limits`
  - Say how Ubuntu's `pam-auth-update` writes the `common-*` files, and why a systemd service never reads `limits.conf`
sources:
  - title: "pam(7)"
    url: https://manpages.debian.org/unstable/libpam-doc/pam.7.en.html
  - title: "pam.conf(5)"
    url: https://manpages.debian.org/unstable/libpam-runtime/pam.conf.5.en.html
  - title: "pam_listfile(8)"
    url: https://manpages.debian.org/unstable/libpam-modules/pam_listfile.8.en.html
  - title: "pam_limits(8)"
    url: https://manpages.debian.org/unstable/libpam-modules/pam_limits.8.en.html
  - title: "limits.conf(5)"
    url: https://manpages.debian.org/unstable/libpam-modules/limits.conf.5.en.html
  - title: "pam_succeed_if(8)"
    url: https://manpages.debian.org/unstable/libpam-modules/pam_succeed_if.8.en.html
  - title: "pamtester(1)"
    url: https://manpages.debian.org/unstable/pamtester/pamtester.1.en.html
  - title: "pam-auth-update(8)"
    url: https://manpages.debian.org/unstable/libpam-runtime/pam-auth-update.8.en.html
  - title: "LPIC-2 objectives 210.4"
    url: https://www.lpi.org/our-certifications/exam-201-202-objectives/
resources:
  - title: "The Linux-PAM System Administrators' Guide"
    url: https://github.com/linux-pam/linux-pam/tree/master/doc/sag
    kind: docs
    note: "The project's own guide to the configuration syntax, with a chapter per module."
---

## One question, many programs

`login`, `su`, `sudo`, `sshd`, `passwd`, a screen locker, `cron` and an FTP server all have to answer the same questions: is this the right password, may this account log in now, how is a password changed, and what has to happen when a session starts. Once, each program answered them itself, by reading `/etc/passwd` and comparing a hash. Adding a second way to log in, a smart card or a directory server, meant changing every one of them.

**PAM**, Pluggable Authentication Modules, moved the answers out of the programs. A program links the PAM library and asks it the questions; PAM reads a file the administrator writes, which lists **modules**, shared libraries that each check one thing, and runs them in order. A new way to log in is a new module and a line in a file, and no program changes.

```figure pam-stack
On the left, su asking PAM to authenticate the user lina, and PAM reading /etc/pam.d/su, whose auth stack is drawn as five rows run top to bottom: pam_rootok marked sufficient, which ends the stack at once with success when root runs su; pam_listfile marked required, which checks that the user running su is on a list; pam_unix with the bracketed control success=1 default=ignore, which checks the password and on success jumps over the next line; pam_deny marked requisite, which always fails and ends the stack; and pam_permit marked required, which always succeeds. Arrows show a correct password jumping from pam_unix over pam_deny to pam_permit, and a wrong one falling into pam_deny. On the right, a table of the four controls: required keeps going either way and fails the stack at the end if it failed; requisite fails the stack at once if it fails; sufficient ends the stack with success if it succeeds and nothing required has failed, and is ignored if it fails; optional counts only if it is the only module of its kind.
```

## In the lab machine

The lesson changes files in `/etc/pam.d` and `/etc/security`, so it works in the lab machine, where `lab stop` throws every change away. A mistake in a PAM file can stop everyone logging in, root too, which is the other reason to learn on a machine you can throw away. Start it, and make two accounts with passwords:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo useradd -m -s /bin/bash amira; printf 'amira:Amira-pass-2026\n' | sudo chpasswd

$ sudo useradd -m -s /bin/bash lina; printf 'lina:Lina-pass-2026\n' | sudo chpasswd
```

Every command below runs in `lab1`, until the last `exit`. `su` links the PAM library, as every program that logs someone in does:

```console runnable
$ ldd /usr/bin/su | grep pam
	libpam.so.0 => /usr/lib/aarch64-linux-gnu/libpam.so.0 (0x0000ffffbbbc0000)
	libpam_misc.so.0 => /usr/lib/aarch64-linux-gnu/libpam_misc.so.0 (0x0000ffffbbb90000)
```

`libpam` asks the questions; `libpam_misc` holds the routine that prints a prompt and reads the answer from the terminal, which PAM calls a *conversation*.

## /etc/pam.d

Each program names itself to PAM with a **service name**, and PAM reads the file of that name in `/etc/pam.d`:

```console runnable
$ ls /etc/pam.d
atd   chpasswd  common-account  common-password  common-session-noninteractive  cups   newusers  passwd  runuser    sshd  su-l  sudo-i
chfn  chsh      common-auth     common-session   cron                           login  other     remote  runuser-l  su    sudo
```

- **`login`**, **`sshd`**, **`su`**, **`sudo`**, **`runuser`**, **`passwd`**, **`chsh`** and **`chfn`** are programs' own files.
- **`su-l`**, **`sudo-i`** and **`runuser-l`** are the same programs' login forms: `su -`, `sudo -i` and `runuser -l` ask for a different service, so a login shell can get a different stack.
- **`cron`** and **`atd`** are for jobs: the daemons open a PAM session for the job's user before running it.
- **`common-auth`**, **`common-account`**, **`common-password`**, **`common-session`** and **`common-session-noninteractive`** belong to no program. They're Debian and Ubuntu's shared parts, which the programs' files include.
- **`other`** is for a service with no file of its own.

Read `su`'s, without its comments and blank lines. `grep -n` puts each line's number in front of it, which shows how much of the file is comments:

```console runnable
$ grep -n -v '^#' /etc/pam.d/su | grep -v ':$'
6:auth       sufficient pam_rootok.so
36:session       required   pam_env.so readenv=1
39:session       required   pam_env.so readenv=1 envfile=/etc/default/locale
48:session    optional   pam_mail.so nopen
52:session    required   pam_limits.so
57:@include common-auth
58:@include common-account
59:@include common-session
```

Every line has three or four fields: **type**, **control**, **module**, and the module's **arguments**. `@include` pulls another file's lines in at that point. So `su`'s whole configuration is: root needn't authenticate; set up the environment from `/etc/environment` and `/etc/default/locale`; tell the user about new mail; apply resource limits; and do whatever the common files say.

## Four questions

The type field says which of PAM's four questions a line answers. A program asks them separately, and each type is a separate **stack**: the lines of that type, in order.

- **`auth`**: *is this who they say they are?* Usually a password check; also a key, a token, a fingerprint. Modules here may also give the user credentials, such as a Kerberos ticket.
- **`account`**: *may this account log in, now?* Not who you are but whether you're allowed: the account isn't expired or locked, the time of day is allowed, the host is allowed. It runs even when `auth` was skipped, as it is for an SSH key, which `sshd` checks itself.
- **`password`**: *change the secret.* Runs when `passwd` changes a password: the quality checks, then the module that writes the new hash.
- **`session`**: *set up and tear down.* Before the shell starts, and after it ends: limits, environment, the systemd session, a log line, mounting a home directory.

The common files hold one type each:

```console runnable
$ grep -v '^#' /etc/pam.d/common-auth | grep .
auth	[success=1 default=ignore]	pam_unix.so nullok
auth	requisite			pam_deny.so
auth	required			pam_permit.so

$ grep -v '^#' /etc/pam.d/common-account | grep .
account	[success=1 new_authtok_reqd=done default=ignore]	pam_unix.so
account	requisite			pam_deny.so
account	required			pam_permit.so

$ grep -v '^#' /etc/pam.d/common-session | grep .
session	[default=1]			pam_permit.so
session	requisite			pam_deny.so
session	required			pam_permit.so
session optional			pam_umask.so
session	required	pam_unix.so
session	optional	pam_systemd.so
```

The modules are files in a `security` directory under the system's library directory, one per architecture, and `pam_unix` is the one that reads `/etc/passwd` and `/etc/shadow`:

```console runnable
$ ls /usr/lib/*/security/ | head -12
pam_access.so
pam_canonicalize_user.so
pam_debug.so
pam_deny.so
pam_echo.so
pam_env.so
pam_exec.so
pam_extrausers.so
pam_faildelay.so
pam_faillock.so
pam_filter.so
pam_ftp.so

$ ls /usr/lib/*/security/ | wc -l
47

$ dpkg -S pam_unix.so
libpam-modules:arm64: /usr/lib/aarch64-linux-gnu/security/pam_unix.so
```

Each module has a manual page of its own, `man pam_unix`, listing its arguments and which of the four types it works in. Packages add more. `pam_sss`, from SSSD, checks the password against an LDAP directory or Active Directory and keeps a cache, so a laptop's users can still log in away from the network. `pam_cracklib` was the old check of a new password's strength, which `pam_pwquality` replaced; the next lesson installs that one.

## Controls

The control field says what a module's result does to the stack. Each module answers success or failure, or *ignore*, meaning it has nothing to say. PAM runs the stack top to bottom, and the controls decide whether it goes on and what the stack answers at the end:

- **`required`**: a failure fails the stack, but PAM runs the rest of the stack anyway. Whoever is trying sees one failure at the end, and can't tell which check it was.
- **`requisite`**: a failure fails the stack at once, and nothing below runs.
- **`sufficient`**: a success ends the stack with success at once, if no `required` module above has failed. A failure is ignored.
- **`optional`**: the result counts only if it's the only module of that type in the stack.

`pamtester` asks PAM the questions without logging anyone in, so a stack can be tried before it's trusted. Install it from the archive copy:

```console runnable
$ sudo apt-get update -qq; sudo apt-get install -qq -y pamtester > /dev/null 2>&1

$ echo 'Amira-pass-2026' | sudo pamtester login amira authenticate
Password: pamtester: successfully authenticated

$ echo 'wrong' | sudo pamtester login amira authenticate
Password: pamtester: Authentication failure
```

`pamtester SERVICE USER authenticate` runs the service's `auth` stack for the user, and its conversation reads the password from standard input, here the pipe. `sudo`, because `pam_unix` checks another user's password only when it runs as root. The wrong one takes a couple of seconds to fail, a delay `pam_unix` adds on purpose, which slows down guessing. `pamtester` can also run `acct_mgmt`, `open_session`, `close_session` and `chauthtok`, the other three questions.

To see each control alone, write a service of your own, `demo`. `pam_deny` always fails, `pam_permit` always succeeds, and `pam_echo` prints its arguments, which shows whether PAM reached its line. First a `required` failure:

```console runnable
$ printf 'auth required pam_deny.so\nauth required pam_echo.so reached the second line\n' | sudo tee /etc/pam.d/demo
auth required pam_deny.so
auth required pam_echo.so reached the second line

$ sudo pamtester demo amira authenticate
reached the second line
pamtester: Authentication failure
```

PAM ran the second line after the failure, then failed the stack. Now `requisite`:

```console runnable
$ printf 'auth requisite pam_deny.so\nauth required pam_echo.so reached the second line\n' | sudo tee /etc/pam.d/demo
auth requisite pam_deny.so
auth required pam_echo.so reached the second line

$ sudo pamtester demo amira authenticate
pamtester: Authentication failure
```

It stopped at the failure, and the second line never ran. `sufficient` stops on success:

```console runnable
$ printf 'auth sufficient pam_permit.so\nauth required pam_deny.so\n' | sudo tee /etc/pam.d/demo
auth sufficient pam_permit.so
auth required pam_deny.so

$ sudo pamtester demo amira authenticate
pamtester: successfully authenticated
```

`pam_deny` never ran. But a `sufficient` success doesn't undo a `required` failure above it:

```console runnable
$ printf 'auth required pam_deny.so\nauth sufficient pam_permit.so\nauth required pam_echo.so reached the third line\n' | sudo tee /etc/pam.d/demo
auth required pam_deny.so
auth sufficient pam_permit.so
auth required pam_echo.so reached the third line

$ sudo pamtester demo amira authenticate
reached the third line
pamtester: Authentication failure
```

The stack failed, and the `sufficient` success didn't end it either, since a module above had already failed: PAM went on to the third line. An `optional` failure is ignored when another module decides:

```console runnable
$ printf 'auth optional pam_deny.so\nauth required pam_permit.so\n' | sudo tee /etc/pam.d/demo
auth optional pam_deny.so
auth required pam_permit.so

$ sudo pamtester demo amira authenticate
pamtester: successfully authenticated
```

### Conditions

`pam_succeed_if` succeeds or fails on a test of the account, which makes a stack that treats users differently. Let lina in without a password, and nobody else:

```console runnable
$ printf 'auth sufficient pam_succeed_if.so user = lina\nauth required pam_deny.so\n' | sudo tee /etc/pam.d/demo
auth sufficient pam_succeed_if.so user = lina
auth required pam_deny.so

$ sudo pamtester demo lina authenticate
pamtester: successfully authenticated

$ sudo pamtester demo amira authenticate
pamtester: Authentication failure
```

For lina the test succeeded, and `sufficient` ended the stack. For amira it failed, which `sufficient` ignores, and `pam_deny` failed the stack. It can test `uid`, `gid`, `shell`, `home`, the groups with `user ingroup NAME`, and more.

### The bracketed form

The four words are shorthands. The full form is a list of `result=action` in brackets, which `common-auth` uses:

```text
auth	[success=1 default=ignore]	pam_unix.so nullok
auth	requisite			pam_deny.so
auth	required			pam_permit.so
```

- **`success=1`**: if `pam_unix` succeeds, *skip the next 1 line*, `pam_deny`, and go on at `pam_permit`, which succeeds.
- **`default=ignore`**: any other result, a wrong password, is ignored, so PAM goes on to the next line, `pam_deny`, which is `requisite` and fails the stack at once.

The `pam_permit` at the end is there so the stack has a success to end on: `pam_unix`'s result was *ignore* either way. Ubuntu writes it like this so that other modules, fingerprint or Kerberos, can be added before `pam_unix` with jumps of their own. The actions are `ignore`, `ok`, `done` (succeed and stop), `bad`, `die` (fail and stop), `reset`, and a number of lines to skip. `required` is `[success=ok new_authtok_reqd=ok ignore=ignore default=bad]`, and the other three are written out in `pam.conf(5)`.

### Unknown services and the log

A program whose service has no file gets `other`:

```console runnable
$ grep -n -v '^#' /etc/pam.d/other | grep -v ':$'
13:@include common-auth
14:@include common-account
15:@include common-password
16:@include common-session

$ echo 'Amira-pass-2026' | sudo pamtester no-such-service amira authenticate
Password: pamtester: successfully authenticated
```

Debian and Ubuntu's `other` includes the common files, so an unknown service authenticates like any other. Some distributions' `other` is `pam_deny` for every type instead, so that a program installed without a PAM file can log nobody in until someone writes one. That is the safer default.

PAM's modules log to the system log's `authpriv` facility, which the journal keeps:

```console runnable
$ sudo journalctl -n 3 -o cat _COMM=pamtester
pam_unix(login:auth): authentication failure; logname=learner uid=0 euid=0 tty= ruser= rhost=  user=amira
pam_succeed_if(demo:auth): requirement "user = lina" was met by user "lina"
pam_succeed_if(demo:auth): requirement "user = lina" not met by user "amira"
```

`pam_unix(login:auth)` is the module, the service and the type. The failure names the user, the login name of whoever ran it, and the IDs it ran as; `tty`, `ruser` and `rhost` are empty since `pamtester` set none of them. `pam_succeed_if` logs each test it made, met or not, which is how a stack that treats users differently is debugged.

Delete the demo service:

```console runnable
$ sudo rm /etc/pam.d/demo
```

## pam_listfile: who may use su

`pam_listfile` succeeds or fails depending on whether a name is in a file. Its arguments say which name and what to do:

- **`item=`**: which name to look up. `user` is the account being logged into, `ruser` the user asking, `rhost` the remote host, `tty` the terminal, `group` and `shell`.
- **`sense=allow`**: succeed if it's in the file, fail if not. `sense=deny` is the other way round.
- **`file=`**: the list, one name per line.
- **`onerr=fail`** or **`succeed`**: what to answer if the file can't be read. A list that allows should fail when it's missing; a list that denies may succeed.

Anyone may run `su` and become any account whose password they know. Restrict it to the people on a list, amira and nobody else. `ruser` is the right item: the user running `su`, not the one being switched to.

```console runnable
$ echo amira | sudo tee /etc/security/su-callers
amira

$ grep -n pam_rootok /etc/pam.d/su
6:auth       sufficient pam_rootok.so
13:# permitted earlier by e.g. "sufficient pam_rootok.so").

$ sudo sed -i '/^auth.*pam_rootok/a auth       required   pam_listfile.so item=ruser sense=allow file=/etc/security/su-callers onerr=fail' /etc/pam.d/su

$ grep -v '^#' /etc/pam.d/su | grep . | head -3
auth       sufficient pam_rootok.so
auth       required   pam_listfile.so item=ruser sense=allow file=/etc/security/su-callers onerr=fail
session       required   pam_env.so readenv=1
```

Two lines name `pam_rootok`, the module's own and a comment further down, so the `sed` address is `^auth.*pam_rootok`: a bare `/pam_rootok/` appends the new line after both, and the stack runs it twice. The new line goes after `pam_rootok`, so root still needs nothing, and before the password check. Try it, each with the other's password, which `su` reads from the pipe as `pamtester` did:

```console runnable
$ sudo -u amira sh -c "echo 'Lina-pass-2026' | su -c id lina"
Password: uid=1002(lina) gid=1002(lina) groups=1002(lina)

$ sudo -u lina sh -c "echo 'Amira-pass-2026' | su -c id amira"
Password: su: Authentication failure
```

amira became lina. lina, with amira's right password, was refused: `pam_listfile` failed, and since it's `required`, `pam_unix` still ran and `su` waited its delay before saying no, so nothing told lina the password was right. The log does say why:

```console runnable
$ sudo journalctl -n 2 -o cat _COMM=su
pam_listfile(su:auth): Refused user amira for service su
FAILED SU (to amira) lina on none
```

`pam_listfile`'s line names the account being switched to, amira, and the service, not the caller it checked. `su`'s own line has both: to amira, by lina, on terminal `none`, since the password came from a pipe.

Ubuntu's `su` file has a commented-out line for **`pam_wheel`**, which does the same for one group: only members of `wheel`, or the group its `group=` names, may `su` to root. `pam_listfile` with `item=group` checks a list of groups instead.

## pam_limits

A **resource limit** is a ceiling the kernel enforces on a process: how many files it may have open, how many processes its user may run, how much CPU time, how big a core file. Every process has a **soft** limit, which is the one in force and which the process may raise up to the **hard** limit, which only root may raise. Children inherit both. `ulimit` reads and sets them for the shell:

```console runnable
$ ulimit -Sn; ulimit -Hn
1024
524288
```

`-n` is open files, `-S` the soft limit and `-H` the hard one. `pam_limits`, in a `session` stack, sets them for a user's session before the shell starts, from `/etc/security/limits.conf` and the files in `/etc/security/limits.d`:

```console runnable
$ grep -rl pam_limits /etc/pam.d
/etc/pam.d/runuser
/etc/pam.d/login
/etc/pam.d/remote
/etc/pam.d/su
/etc/pam.d/sshd
/etc/pam.d/cron
/etc/pam.d/atd
/etc/pam.d/sudo
/etc/pam.d/sudo-i

$ grep -v '^#' /etc/security/limits.d/*.conf | grep .
*               soft    core            0
root            soft    core            0
*               hard    core            infinity
root            hard    core            infinity
```

Debian's one file sets every user's core size to 0: a crashing program writes no core file unless someone raises the soft limit. Each line is **domain**, **type**, **item**, **value**: domain a user, `@group`, `*` for everyone, or a range of UIDs; type `soft`, `hard` or `-` for both; item `nofile`, `nproc`, `core`, `cpu`, `as`, `maxlogins`, `priority` and more, listed in `limits.conf(5)`.

Give amira fewer open files than everyone else, and a cap of two sessions at once:

```console runnable
$ printf 'amira  soft  nofile     512\namira  hard  nofile     1024\namira  -     maxlogins  2\n' | sudo tee /etc/security/limits.d/60-amira.conf
amira  soft  nofile     512
amira  hard  nofile     1024
amira  -     maxlogins  2
```

The file's name starts with a number so the files are read in a known order; for the same user and item, a later one wins. The limits apply to sessions opened from now on, and `su` opens one through its service, whose stack has `pam_limits`:

```console runnable
$ sudo su amira -c 'ulimit -Sn; ulimit -Hn'
512
1024

$ sudo su amira -c 'ulimit -n 1000; ulimit -Sn'
1000

$ sudo su amira -c 'ulimit -n 2048'
bash: line 1: ulimit: open files: cannot modify limit: Operation not permitted
```

amira's soft limit is 512, and their shell may raise it to anything up to the hard limit, 1024, but not past it: only root may raise a hard limit. A process's limits are in `/proc/PID/limits`, and `prlimit` reads or changes them for a running process:

```console runnable
$ prlimit --pid $$ --nofile
RESOURCE DESCRIPTION              SOFT   HARD UNITS
NOFILE   max number of open files 1024 524288 files
```

`$$` is the shell's own process ID, learner's shell, whose session got the default limits.

A **service** started by systemd doesn't go through PAM at all, so `limits.conf` doesn't apply to it. Its unit sets its limits with `LimitNOFILE=`, `LimitNPROC=` and the rest, and `systemctl show` reads them:

```console runnable
$ systemctl show cron -p LimitNOFILE -p LimitNOFILESoft
LimitNOFILE=524288
LimitNOFILESoft=1024
```

This is a classic surprise: a database whose `limits.conf` line was raised still runs out of files, because systemd starts it. The jobs `cron` runs *do* get `limits.conf`'s limits, since `cron` opens a PAM session for each.

## pam-auth-update

Ubuntu doesn't expect the `common-*` files to be edited by hand. Each module that wants a line in them installs a profile in `/usr/share/pam-configs`, and `pam-auth-update` writes the common files from the profiles that are enabled:

```console runnable
$ ls /usr/share/pam-configs
mkhomedir  systemd  unix

$ head -6 /usr/share/pam-configs/unix
Name: Unix authentication
Default: yes
Priority: 256
Auth-Type: Primary
Auth:
	[success=end default=ignore]	pam_unix.so nullok try_first_pass

$ grep pam-auth-update /etc/pam.d/common-auth
# As of pam 1.0.1-6, this file is managed by pam-auth-update by default.
# pam-auth-update to manage selection of other modules.  See
# pam-auth-update(8) for details.
# end of pam-auth-update config
```

A profile has a name, whether it's on by default, a priority that orders it against the others, and its lines for each type. `success=end` means skip the rest of the Primary modules and the `pam_deny` after them: `pam-auth-update` counts the lines when it writes the file, and with one Primary module the count is common-auth's `success=1`. The comments in common-auth mark the part it manages. A package's postinst runs `pam-auth-update --package` to add its profile, as `libpam-pwquality` does in the next lesson, and run by hand, `sudo pam-auth-update` shows a menu to switch profiles on and off. It keeps track of what it wrote, and if the files were changed by hand since, it refuses to overwrite them until told to with `--force`. The program files, `/etc/pam.d/su` and the rest, are edited by hand.

Before changing PAM on a real machine, keep a root shell open, test with `pamtester` or a second login, and only close the root shell once a new login works. A bad `common-auth` locks out root as well, and the fix then needs a rescue boot.

Leave the lab machine:

```console runnable
$ exit
logout
```

```quiz
id: pam-service
question: "`su -` and `su` are the same program. Why can they use different PAM stacks?"
options:
  - text: "`su -` asks PAM for the service `su-l`, so PAM reads `/etc/pam.d/su-l` instead of `/etc/pam.d/su`"
    correct: true
  - text: "PAM reads the program's arguments and picks lines that match"
  - text: "`su -` skips PAM's auth stack"
  - text: "They can't: both read `/etc/pam.d/su`"
explain: "The program names the service it calls `pam_start` with. Ubuntu's `su-l` includes `su` and adds nothing, but it could."
```

```quiz
id: pam-account
question: "A user logs in over SSH with a key, which sshd checks itself. Which PAM stack still runs?"
options:
  - text: "`account`, and then `session`"
    correct: true
  - text: "`auth`, to check the key"
  - text: "None: a key bypasses PAM"
  - text: "`password`"
explain: "With a key sshd skips the auth stack, but still asks whether the account may log in now, and opens a session."
```

```quiz
id: pam-required
question: "A stack has `auth required pam_deny.so` and then `auth required pam_echo.so hello`. What happens?"
options:
  - text: "`hello` is printed, and the stack fails"
    correct: true
  - text: "The stack fails before `hello` is printed"
  - text: "`hello` is printed, and the stack succeeds"
  - text: "The stack succeeds, since the last module succeeded"
explain: "A required failure is remembered and the rest of the stack runs anyway; requisite would have stopped at once."
```

```quiz
id: pam-sufficient
question: "`auth required pam_deny.so` is followed by `auth sufficient pam_permit.so`. What does the stack answer?"
options:
  - text: "Failure: a sufficient success ends the stack only if no required module above has failed"
    correct: true
  - text: "Success: sufficient ends the stack at once"
  - text: "Success, but only for root"
  - text: "It depends on the next line"
explain: "Here PAM goes on past the `sufficient` line, and the stack fails at the end because of the earlier `required` failure."
```

```quiz
id: pam-bracket
question: "In `auth [success=1 default=ignore] pam_unix.so`, what does `success=1` do?"
options:
  - text: "On success, skips the next line, so the following `pam_deny` doesn't run"
    correct: true
  - text: "Counts the module as one success of several needed"
  - text: "Retries the password once"
  - text: "Ends the stack with success"
explain: "A number is how many lines to jump over. `done` would end the stack with success."
```

```quiz
id: pam-other
question: "On Ubuntu, what does a program get if its service has no file in `/etc/pam.d`?"
options:
  - text: "The `other` file, which includes the common files, so it authenticates like any service"
    correct: true
  - text: "A refusal, from pam_deny"
  - text: "No PAM at all, so it lets everyone in"
  - text: "The `login` file"
explain: "Debian and Ubuntu's `other` includes common-auth and the rest. Distributions that put `pam_deny` there make a missing file lock everyone out instead, the safer default."
```

```quiz
id: pam-ruser
question: "To let only listed users run `su`, which `item=` should `pam_listfile` check?"
options:
  - text: "`ruser`, the user running `su`"
    correct: true
  - text: "`user`, the account being switched to"
  - text: "`tty`, the terminal"
  - text: "`rhost`, the remote host"
explain: "For `su`, `user` is the target account. The person asking is the requesting user, `ruser`."
```

```quiz
id: pam-hard
question: "amira's soft `nofile` is 512 and their hard limit 1024. What happens when their shell runs `ulimit -n 2048`?"
options:
  - text: "It's refused: only root may raise a hard limit"
    correct: true
  - text: "Both limits become 2048"
  - text: "The soft limit becomes 2048 and the hard one stays 1024"
  - text: "It works until they log out"
explain: "A process may set its soft limit anywhere up to the hard one, and lower the hard one, but never raise it."
```

```quiz
id: pam-systemd-limits
question: "A database's line in `limits.conf` raised `nofile`, but the database, started by systemd, still has the old limit. Why?"
options:
  - text: "A systemd service doesn't go through PAM, so `pam_limits` never runs for it; the unit's `LimitNOFILE=` sets it"
    correct: true
  - text: "`limits.conf` needs a reboot"
  - text: "The database's user isn't in `limits.conf`'s domain"
  - text: "systemd reads `limits.conf` only at boot"
explain: "`pam_limits` runs in a PAM session. Services get their limits from their unit, or from systemd's defaults."
```

## The commands

| Command | What it does |
| --- | --- |
| `/etc/pam.d/SERVICE` | One service's stacks: `type control module arguments` per line |
| `@include FILE` | Pulls in another file's lines |
| `pamtester SERVICE USER authenticate`, `acct_mgmt`, `open_session`, `chauthtok` | Runs a service's stacks without logging in |
| `journalctl _COMM=PROGRAM` | Reads a program's log lines, PAM's among them |
| `pam_listfile.so item= sense= file= onerr=` | Succeeds or fails on whether a name is in a file |
| `pam_succeed_if.so user = NAME`, `user ingroup GROUP`, `uid >= 1000` | Succeeds or fails on a test of the account |
| `pam_limits.so`, `/etc/security/limits.d/*.conf` | Sets a session's resource limits |
| `ulimit -Sn`, `-Hn`, `prlimit --pid PID` | Reads and sets limits |
| `systemctl show UNIT -p LimitNOFILE` | Reads a service's limits |
| `pam-auth-update` | Writes Ubuntu's common files from the profiles in `/usr/share/pam-configs` |

```mistakes
- **Editing PAM with no root shell open.** A broken common-auth locks root out too; test before you close it.
- **Putting a check after a `sufficient` line that ends the stack first.** The order of the lines is the logic.
- **Using `requisite` where `required` will do.** Stopping at the first failure tells the person trying which check failed.
- **`onerr=succeed` on an allow list.** If the list goes missing, everyone is allowed.
- **Checking `item=user` to limit who runs `su`.** That's the target account; the caller is `ruser`.
- **Raising `limits.conf` for a service.** systemd services take their limits from the unit.
- **Hand-editing `common-*` on Ubuntu.** `pam-auth-update` stops managing them; add a profile or use the program's own file.
```

## Practice

These tasks work in the lab machine. Each one's setup stops it first, so it starts fresh. Make the change with `lab` and `sudo`, or from the node with `lab run`, which runs a command as root in the machine, then press **Check my work**.

```task
id: pam-ssh-allow
title: Only the admins log in over SSH
goal: |
  In the lab machine, only the users listed in `/etc/ssh/login-allowed` may log in through the `sshd` service, whether with a password or a key, so the check belongs in sshd's `account` stack. Use `pam_listfile`, so that a missing list lets nobody in. The list has amira on it; lina, with a valid password, must be refused. Don't change any other file in `/etc/pam.d`.
setup: |
  lab stop
  lab run 'apt-get update -qq && apt-get install -qq -y pamtester > /dev/null 2>&1'
  lab run 'useradd -m -s /bin/bash amira && useradd -m -s /bin/bash lina && echo amira > /etc/ssh/login-allowed'
hints:
  - 'The line is `account required pam_listfile.so item=user sense=allow file=/etc/ssh/login-allowed onerr=fail`.'
  - 'Put it before `@include common-account` in `/etc/pam.d/sshd`, with `sed -i` or an editor.'
  - '`pamtester sshd amira acct_mgmt` runs the account stack.'
checks:
  - name: amira passes sshd's account stack and lina doesn't
    run: lab run 'pamtester sshd amira acct_mgmt; pamtester sshd lina acct_mgmt 2>&1'
    expect: |
      pamtester: account management done.
      pamtester: Authentication failure
  - name: without the list, nobody passes
    run: lab run 'mv /etc/ssh/login-allowed /root/la && pamtester sshd amira acct_mgmt 2>&1; mv /root/la /etc/ssh/login-allowed'
    expect: "pamtester: Error in service module"
  - name: the check is in sshd's account stack, and login is unchanged
    run: lab run 'grep -c "^account.*pam_listfile.so.*login-allowed" /etc/pam.d/sshd; grep -c pam_listfile /etc/pam.d/login /etc/pam.d/common-account'
    expect: |
      1
      /etc/pam.d/login:0
      /etc/pam.d/common-account:0
solution: |
  lab run "sed -i '/^@include common-account/i account    required     pam_listfile.so item=user sense=allow file=/etc/ssh/login-allowed onerr=fail' /etc/pam.d/sshd"
  lab run 'pamtester sshd amira acct_mgmt'
```

```task
id: pam-limits-group
title: Limits for the build group
goal: |
  In the lab machine, members of the group `builders` run compilers that open many files. Give every member a soft limit of 8192 open files and a hard limit of 16384, in a file of its own in `/etc/security/limits.d`, without changing `limits.conf`. Accounts outside the group keep the defaults. tomas is a member and lina isn't.
setup: |
  lab stop
  lab run 'groupadd builders && useradd -m -s /bin/bash -G builders tomas && useradd -m -s /bin/bash lina'
hints:
  - 'A domain of `@builders` means every member of the group.'
  - '`soft` and `hard` are separate lines, item `nofile`.'
  - '`su tomas -c "ulimit -Sn; ulimit -Hn"` as root opens a session and shows its limits.'
checks:
  - name: tomas gets 8192 and 16384
    run: lab run 'su tomas -c "ulimit -Sn; ulimit -Hn"'
    expect: |
      8192
      16384
  - name: the rule is in limits.d, for the group, soft and hard
    run: lab run 'grep -h "^@builders" /etc/security/limits.d/*.conf | awk "{ print \$2, \$3, \$4 }" | sort'
    expect: |
      hard nofile 16384
      soft nofile 8192
  - name: limits.conf is unchanged, and the group's limits reach tomas and not lina
    run: |
      lab run 'grep -v "^#" /etc/security/limits.conf | grep -c .; for u in tomas lina; do echo "$u $(su $u -c "ulimit -Sn; ulimit -Hn" | grep -c -x -e 8192 -e 16384)"; done'
    expect: |
      0
      tomas 2
      lina 0
solution: |
  lab run "printf '@builders soft nofile 8192\n@builders hard nofile 16384\n' > /etc/security/limits.d/70-builders.conf"
  lab run 'su tomas -c "ulimit -Sn; ulimit -Hn"'
```

```task
id: pam-su-group
title: su for one group only
goal: |
  In the lab machine, only members of the group `operators` may use `su`, to any account, while root still needs nothing. Add one line to `/etc/pam.d/su`'s `auth` stack, after `pam_rootok`, that checks the group of the user running `su`. amira is an operator; lina isn't. Both know tomas's password, `Tomas-pass-2026`.
setup: |
  lab stop
  lab run 'groupadd operators && useradd -m -s /bin/bash -G operators amira && useradd -m -s /bin/bash lina && useradd -m -s /bin/bash tomas && echo tomas:Tomas-pass-2026 | chpasswd'
hints:
  - '`pam_wheel.so group=operators` succeeds only if the user running `su` is in the group. Without `group=`, it checks `wheel`.'
  - 'Make it `required`, and put it straight after the `pam_rootok` line with `sed -i "/^auth.*pam_rootok/a ..."`, since a comment names the module too.'
  - 'Try it: `lab run "runuser -u lina -- sh -c \"echo Tomas-pass-2026 | su -c id tomas\""`.'
checks:
  - name: the pam_wheel line is in su's auth stack, and amira can su to tomas
    run: lab run 'grep -c "^auth.*pam_wheel.so.*group=operators" /etc/pam.d/su; runuser -u amira -- sh -c "echo Tomas-pass-2026 | su -c \"id -un\" tomas" 2>/dev/null'
    expect: |
      1
      tomas
  - name: lina can't, even with the right password
    run: lab run 'runuser -u lina -- sh -c "echo Tomas-pass-2026 | su -c \"id -un\" tomas" 2>&1 | tail -1'
    expect: "Password: su: Permission denied"
  - name: it comes straight after pam_rootok, and root still needs no password
    run: lab run 'grep -v "^#" /etc/pam.d/su | grep . | sed -n 2p | awk "{ print \$3 }"; su -c "id -un" tomas'
    expect: |
      pam_wheel.so
      tomas
solution: |
  lab run "sed -i '/^auth.*pam_rootok/a auth       required   pam_wheel.so group=operators' /etc/pam.d/su"
  lab run 'grep -v "^#" /etc/pam.d/su | grep .'
```
