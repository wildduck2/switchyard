---
id: passwords-and-logins
title: Passwords and logins
summary: "Read where a password lives and what the other fields of /etc/shadow mean, make PAM refuse weak passwords with pam_pwquality, age and expire passwords and accounts with chage, lock an account so that neither a password nor a key gets in, lock it for a while after failed logins with pam_faillock, and keep people out of accounts that exist only to run a service, or out of the whole machine during maintenance."
minutes: 55
objectives:
  - Read the fields of an `/etc/shadow` line and the hash's prefix, and say where `/etc/login.defs` comes in
  - Install `pam_pwquality`, read what it changed in `common-password`, test passwords with `pwscore`, and set its rules in a file of their own
  - Set a password's minimum and maximum age, warning and inactive days and an account's expiry date with `chage`, and force a new password at the next login
  - Lock an account with `passwd -l` and expire it with `usermod -e`, and say why the first alone doesn't stop an SSH key
  - Lock an account after failed logins with `pam_faillock`, read and reset its record with `faillock`, and stop logins with a `nologin` shell and `/etc/nologin`
sources:
  - title: "shadow(5)"
    url: https://manpages.debian.org/unstable/passwd/shadow.5.en.html
  - title: "chage(1)"
    url: https://manpages.debian.org/unstable/passwd/chage.1.en.html
  - title: "passwd(1)"
    url: https://manpages.debian.org/unstable/passwd/passwd.1.en.html
  - title: "login.defs(5)"
    url: https://manpages.debian.org/unstable/login.defs/login.defs.5.en.html
  - title: "pam_pwquality(8)"
    url: https://manpages.debian.org/unstable/libpam-pwquality/pam_pwquality.8.en.html
  - title: "pwquality.conf(5)"
    url: https://manpages.debian.org/unstable/libpwquality-common/pwquality.conf.5.en.html
  - title: "pam_faillock(8)"
    url: https://manpages.debian.org/unstable/libpam-modules/pam_faillock.8.en.html
  - title: "faillock.conf(5)"
    url: https://manpages.debian.org/unstable/libpam-modules/faillock.conf.5.en.html
  - title: "pam_nologin(8)"
    url: https://manpages.debian.org/unstable/libpam-modules/pam_nologin.8.en.html
  - title: "nologin(8)"
    url: https://manpages.debian.org/unstable/util-linux/nologin.8.en.html
  - title: "LPIC-1 objectives 107.1 and 110.1, 110.2"
    url: https://www.lpi.org/our-certifications/exam-102-objectives/
resources:
  - title: "NIST SP 800-63B, Digital Identity Guidelines: Authentication"
    url: https://pages.nist.gov/800-63-4/sp800-63b.html
    kind: docs
    note: "The guidance behind length over complexity, no forced periodic changes, and checking new passwords against lists of known ones."
---

## Where a password lives

The previous lesson's `pam_unix` checks a password against a **hash** in `/etc/shadow`, a file only root can read. Each account has a line of nine fields, separated by colons: the name, the hash, and seven numbers about time. This lesson is about those numbers and the modules around `pam_unix` that decide who may log in, so it works in the lab machine again, where `lab stop` puts everything back. Start it and make an account:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ sudo useradd -m -s /bin/bash amira; printf 'amira:Amira-pass-2026\n' | sudo chpasswd

$ sudo apt-get update -qq; sudo DEBIAN_FRONTEND=noninteractive apt-get install -qq -y pamtester > /dev/null 2>&1
```

`pamtester` is the previous lesson's tool for asking PAM questions without logging in. Every command below runs in `lab1`, until the last `exit`. Read amira's line, without the hash, and then the hash's first characters:

```console runnable
$ sudo getent shadow amira | cut -d: -f1,3-
amira:20765:0:99999:7:::

$ sudo getent shadow amira | cut -c1-12
amira:$y$j9T
```

`getent shadow` reads the shadow database the way a program does, through `/etc/nsswitch.conf`. The fields after the name and hash:

- **3, last change**: the day the password was last changed, counted in days since 1 January 1970. `0` means *change it at the next login*.
- **4, minimum age**: days after a change before the user may change it again. `0`, any time.
- **5, maximum age**: days a password is good for. `99999` is about 270 years, so never.
- **6, warning**: days before the password expires that the user is warned at each login.
- **7, inactive**: days after the password expires during which the user can still log in, if they change it straight away. Empty, no such period.
- **8, account expiry**: the day the *account*, not the password, stops working, in days since 1970. Empty, never.
- **9**: reserved.

The hash starts with **`$y$`**, which names the algorithm, **yescrypt**, and then its cost parameters and a random salt, so two accounts with the same password have different hashes. Older systems wrote `$6$`, SHA-512, and very old ones `$1$`, MD5. `/etc/login.defs` says which one new passwords get, and the numbers a new account starts with:

```console runnable
$ grep -E '^(PASS_|ENCRYPT_METHOD|UID_MIN)' /etc/login.defs
PASS_MAX_DAYS	99999
PASS_MIN_DAYS	0
PASS_WARN_AGE	7
UID_MIN			 1000
ENCRYPT_METHOD YESCRYPT
```

These are defaults for `useradd` and `passwd`: changing `PASS_MAX_DAYS` here doesn't touch accounts that already exist, only those made afterwards. `/etc/passwd`, which everyone can read, has an `x` where the hash once was, the sign that it lives in `/etc/shadow`.

## Refusing weak passwords

`pam_unix` writes whatever password it's given. **`pam_pwquality`** checks a new password before it gets that far: its length, its classes of character (lower case, upper case, digits, others), whether it's a dictionary word, whether it contains the user's name or is too like the old one. Install it from the archive copy, and see what changed:

```console runnable
$ sudo cp /etc/pam.d/common-password /tmp/common-password.before

$ sudo DEBIAN_FRONTEND=noninteractive apt-get install -qq -y libpam-pwquality libpwquality-tools > /dev/null 2>&1

$ diff /tmp/common-password.before /etc/pam.d/common-password
25c25,26
< password	[success=1 default=ignore]	pam_unix.so obscure yescrypt
---
> password	requisite			pam_pwquality.so retry=3
> password	[success=1 default=ignore]	pam_unix.so obscure use_authtok try_first_pass yescrypt

$ ls /usr/share/pam-configs
mkhomedir  pwquality  systemd  unix
```

The package added a profile, `pwquality`, and its postinst ran `pam-auth-update`, which wrote one new line into the `password` stack, `requisite`, so a weak password ends the stack, and changed `pam_unix`'s:

- **`retry=3`**: ask up to three times for a new password before giving up.
- **`use_authtok`**: `pam_unix` takes the new password `pam_pwquality` already read and approved, instead of asking again.
- **`try_first_pass`**: and the old one, if a module above already asked for it.

`pwscore` runs the same checks on a password read from its input, and prints a score from 0 to 100, or why it failed:

```console runnable
$ echo 'password1' | pwscore
Password quality check failed:
 The password fails the dictionary check - it is based on a dictionary word

$ echo 'Tr7#kq!vL2pz' | pwscore
100

$ echo 'amira2026' | pwscore amira
Password quality check failed:
 The password contains the user name in some form
```

Given a user name, it also checks that the password doesn't contain it. The words come from **cracklib**'s dictionary, which the package `cracklib-runtime` built into `/var/cache/cracklib`. Now let amira try to change their own password three times, to three bad ones. `passwd` reads the old password, then the new ones, from the pipe:

```console runnable
$ printf 'Amira-pass-2026\nshort\npassword1\nAmira-2026-amira\n' | sudo -u amira passwd
Changing password for amira.
Current password: New password: BAD PASSWORD: The password is shorter than 8 characters
New password: BAD PASSWORD: The password fails the dictionary check - it is based on a dictionary word
New password: BAD PASSWORD: The password contains the user name in some form
passwd: Have exhausted maximum number of retries for service
passwd: password unchanged
```

Three refusals and the password is unchanged: `retry=3` used up. Root gets the same checks but only a warning, so an administrator can still set any password:

```console runnable
$ printf 'amira:short\n' | sudo chpasswd
BAD PASSWORD: The password is shorter than 8 characters

$ printf 'amira:Amira-pass-2026\n' | sudo chpasswd
BAD PASSWORD: The password contains the user name in some form
```

The password was set to `short` anyway, then put back, and even the original gets a warning now, since it contains amira's name. `enforce_for_root` makes the checks refuse root too.

### The rules

`/etc/security/pwquality.conf` lists every setting, all commented out at their defaults. Rules of your own go in a file of their own in `pwquality.conf.d`, which a package upgrade won't overwrite. The directory is read if it exists, and the package doesn't make it:

```console runnable
$ grep -v '^#' /etc/security/pwquality.conf | grep -c .
0

$ sudo mkdir -p /etc/security/pwquality.conf.d

$ printf 'minlen = 12\nminclass = 3\n' | sudo tee /etc/security/pwquality.conf.d/50-site.conf
minlen = 12
minclass = 3

$ echo 'Winter2026x' | pwscore
Password quality check failed:
 The password is shorter than 12 characters

$ echo 'winterlight2026' | pwscore
Password quality check failed:
 The password contains less than 3 character classes

$ echo 'Winter-Light-88' | pwscore
61
```

- **`minlen`**: the shortest password, 8 by default. The `dcredit`, `ucredit`, `lcredit` and `ocredit` settings can let a digit, capital, small letter or other character count for more than one, at 0 by default, so here it's plain length.
- **`minclass`**: how many of the four classes it needs.
- **`difok`**: how many characters must differ from the old password, 1 by default.
- **`maxrepeat`**, **`maxsequence`**: the longest run of one character, and of a sequence like `abcd` or `1234`.
- **`dictcheck`**, **`usercheck`**: the dictionary and user name checks, on by default.
- **`enforce_for_root`**: refuse root too.

Length beats complexity: NIST's guidance, in the resources, asks for long passwords checked against lists of known ones, rather than rules about character classes that people satisfy with `Password1!`. The older module was **`pam_cracklib`**, with the same idea and most of the same options; `pam_pwquality` replaced it.

## Ageing and expiry

`chage` reads and sets the time fields of an account's shadow line. `-l` lists them, and anyone may list their own:

```console runnable
$ sudo chage -l amira
Last password change					: Nov 08, 2026
Password expires					: never
Password inactive					: never
Account expires						: never
Minimum number of days between password change		: 0
Maximum number of days between password change		: 99999
Number of days of warning before password expires	: 7
```

Set a maximum age of 90 days, a minimum of 1, a warning 14 days ahead, and 7 inactive days after expiry:

```console runnable
$ sudo chage -M 90 -m 1 -W 14 -I 7 amira

$ sudo chage -l amira
Last password change					: Nov 08, 2026
Password expires					: Feb 06, 2027
Password inactive					: Feb 13, 2027
Account expires						: never
Minimum number of days between password change		: 1
Maximum number of days between password change		: 90
Number of days of warning before password expires	: 14

$ sudo passwd -S amira
amira P 2026-11-08 1 90 14 7
```

`passwd -S` is the same in one line: the name, the state, `P` for a usable password, the last change, and the four numbers. The minimum of 1 day stops someone changing their password and straight back to the old one to get around `difok` and a history check. A forced change every 90 days is a policy many places still have, though the same NIST guidance says to change a password when there's a reason, not on a schedule.

**`-d 0`** sets the last change to day 0, which means *change it at the next login*, the way to hand someone an account with a temporary password:

```console runnable
$ sudo chage -d 0 amira

$ sudo chage -l amira | head -2
Last password change					: password must be changed
Password expires					: password must be changed

$ sudo pamtester login amira acct_mgmt
You are required to change your password immediately (administrator enforced).
pamtester: Authentication token is no longer valid; new one required
```

This is the `account` question from the previous lesson: `pam_unix` answers that the password must be changed, and a login program then runs the `password` stack before the shell starts. `-d` with a date puts it back. **`-E`** sets the account's expiry date, after which the account can't log in at all, whatever its password:

```console runnable
$ sudo chage -d $(date +%F) -E 2026-01-31 amira

$ sudo pamtester login amira acct_mgmt
Your account has expired; please contact your system administrator.
pamtester: Authentication failure

$ sudo chage -E -1 amira
```

`-E -1` takes the expiry away. Expiry dates suit accounts with an end, like a contractor's: set it the day the account is made.

## Locking an account

`passwd -l` locks an account's password by putting a `!` in front of the hash, so that nothing typed can ever match it:

```console runnable
$ sudo passwd -l amira
passwd: password changed.

$ sudo passwd -S amira
amira L 2026-11-08 1 90 14 7

$ sudo getent shadow amira | cut -c1-10
amira:!$y$

$ echo 'Amira-pass-2026' | sudo pamtester login amira authenticate
Password: pamtester: Authentication failure

$ sudo pamtester login amira acct_mgmt
pamtester: account management done.
```

The state is `L`, and the right password fails. But the `account` stack still says yes: the account isn't locked, only its password. An SSH key never reaches the password, as the previous lesson said, so a locked password doesn't stop someone who has a key in `~/.ssh/authorized_keys`. To stop every way in, expire the account too:

```console runnable
$ sudo usermod -e 1 amira

$ sudo chage -l amira | grep 'Account expires'
Account expires						: Jan 02, 1970

$ sudo pamtester login amira acct_mgmt
Your account has expired; please contact your system administrator.
pamtester: Authentication failure
```

`usermod -e 1` is an expiry date of day 1, 2 January 1970. `usermod -L` and `-U` lock and unlock like `passwd -l` and `-u`. Undo both:

```console runnable
$ sudo usermod -e '' amira; sudo passwd -u amira
passwd: password changed.
```

Locking and expiring keep the account, its files and its UID, so nobody else gets that UID and the files keep their owner, which is what the first lesson of the module found deleting an account leads to. When someone leaves, lock and expire on the day, and delete later.

## Locking after failed logins

Someone guessing passwords over the network gets a few seconds' delay per guess from `pam_unix`. **`pam_faillock`** keeps a record of each user's failed logins and refuses every login, right password or not, after too many, for a while. It's in the stack three times:

- **`preauth`**, before `pam_unix`: refuses a user who is locked, before asking for a password.
- **`authfail`**, after `pam_unix` fails: records the failure, and fails the stack.
- In the **`account`** stack: clears the user's record after a login that succeeded.

Ubuntu ships the module and no profile for it, so write two, one for the lines after `pam_unix` and one for the line before. A profile's **priority** orders it in the stack: `pam_unix`'s is 256, so 1024 goes before it and 0 after. Its **type** says where: `Primary` modules are alternatives, each with a jump past the rest when it succeeds, and `Additional` ones run after them all, which the `account` line has to, so it runs after every login that gets that far.

```console runnable
$ printf 'Name: Lock accounts after failed logins\nDefault: no\nPriority: 0\nAuth-Type: Primary\nAuth:\n  [default=die] pam_faillock.so authfail\nAccount-Type: Additional\nAccount:\n  required pam_faillock.so\n' | sudo tee /usr/share/pam-configs/faillock
Name: Lock accounts after failed logins
Default: no
Priority: 0
Auth-Type: Primary
Auth:
  [default=die] pam_faillock.so authfail
Account-Type: Additional
Account:
  required pam_faillock.so

$ printf 'Name: Refuse locked accounts before asking\nDefault: no\nPriority: 1024\nAuth-Type: Primary\nAuth:\n  requisite pam_faillock.so preauth\n' | sudo tee /usr/share/pam-configs/faillock_notify
Name: Refuse locked accounts before asking
Default: no
Priority: 1024
Auth-Type: Primary
Auth:
  requisite pam_faillock.so preauth

$ sudo DEBIAN_FRONTEND=noninteractive pam-auth-update --enable faillock faillock_notify

$ grep -v '^#' /etc/pam.d/common-auth | grep .
auth	requisite pam_faillock.so preauth
auth	[success=2 default=ignore]	pam_unix.so nullok try_first_pass
auth	[default=die] pam_faillock.so authfail
auth	requisite			pam_deny.so
auth	required			pam_permit.so

$ grep faillock /etc/pam.d/common-account
account	required pam_faillock.so
```

`pam-auth-update` put the `preauth` line first, and changed `pam_unix`'s jump to `success=2`, over the `authfail` line and `pam_deny`. The `account` line went after common-account's primary block, where every login that got through `auth` reaches it. `DEBIAN_FRONTEND=noninteractive` keeps it from opening its menu. The limits are in `/etc/security/faillock.conf`, all commented out:

```console runnable
$ grep -E '^# (deny|fail_interval|unlock_time) ' /etc/security/faillock.conf
# deny = 3
# fail_interval = 900
# unlock_time = 600

$ printf 'deny = 3\nunlock_time = 120\n' | sudo tee -a /etc/security/faillock.conf
deny = 3
unlock_time = 120
```

Three failures within `fail_interval`, 15 minutes, lock the account for `unlock_time` seconds, here two minutes. `unlock_time = 0` locks it until an administrator unlocks it, which turns a guessing attack into a way to lock everyone out; most places choose minutes. Three wrong passwords, then the right one:

```console runnable
$ for i in 1 2 3; do echo wrong | sudo pamtester login amira authenticate; done
Password: pamtester: Permission denied
Password: pamtester: Permission denied
Password: pamtester: Permission denied

$ echo 'Amira-pass-2026' | sudo pamtester login amira authenticate
The account is locked due to 3 failed logins.
(2 minutes left to unlock)
pamtester: Authentication failure
```

Each wrong password ended with *Permission denied*, the answer of the `authfail` line, which `die` made final. Then the right password was refused, by the `preauth` line before it was even checked, and `pam_faillock` said why, and for how long. `faillock` reads the record, kept per user in `/var/run/faillock`:

```console runnable
$ sudo faillock --user amira
amira:
When                Type  Source                                           Valid
2026-11-08 00:59:43 SVC   login                                                V
2026-11-08 00:59:46 SVC   login                                                V
2026-11-08 00:59:49 SVC   login                                                V

$ sudo journalctl -n 1 -o cat _COMM=pamtester
pam_faillock(login:auth): Consecutive login failures for user amira account temporarily locked
```

Each row is a failure, its time, its type, and its source: the service, or for SSH the address it came from. **`--reset`** clears the record and unlocks the account:

```console runnable
$ sudo faillock --user amira --reset

$ echo 'Amira-pass-2026' | sudo pamtester login amira authenticate
Password: pamtester: successfully authenticated
```

Root isn't counted unless `even_deny_root` is set, so root can always get in at the console. Over SSH, root shouldn't be allowed to log in with a password at all, which is the SSH module's business. `pam_tally2` and the `faillog` command were the older way, and are gone. Switch the profiles off again:

```console runnable
$ sudo DEBIAN_FRONTEND=noninteractive pam-auth-update --disable faillock faillock_notify

$ grep -c faillock /etc/pam.d/common-auth
0
```

## Accounts nobody logs into

A service such as a backup daemon runs as an account of its own, so that its files are its own and a hole in it gives an attacker that account rather than root. Nobody should log in as it. `useradd -r` makes a **system account**, with a UID below 1000 and no home created, and its shell is **`nologin`**:

```console runnable
$ sudo useradd -r -s /usr/sbin/nologin -d /var/lib/backupd backupd

$ getent passwd backupd
backupd:x:992:992::/var/lib/backupd:/usr/sbin/nologin

$ sudo su - backupd
su: warning: cannot change directory to /var/lib/backupd: No such file or directory
This account is currently not available.

$ sudo su -s /bin/sh -c 'id -un' backupd
backupd
```

`su` warned that the home directory doesn't exist, since `-r` made none, and then `nologin` ran as the shell. It prints *This account is currently not available* and exits 1, so every login that starts a shell, `login`, `su`, `ssh`, ends there. It doesn't stop root running a program as the account with another shell, the last line, which is how a service's unit or a maintenance script still can. `/bin/false` does the same with no message. An account with `nologin` and a password of `!`, as `useradd` leaves it, can't log in in any way.

## Keeping everyone out: /etc/nologin

During maintenance, an administrator may want nobody but root logging in. **`pam_nologin`** refuses every login but root's while the file `/etc/nologin` exists, and shows its contents:

```console runnable
$ grep -h nologin /etc/pam.d/login /etc/pam.d/sshd
# Disallows other than root logins when /etc/nologin exists
auth       requisite  pam_nologin.so
# Disallow non-root logins when /etc/nologin exists.
account    required     pam_nologin.so

$ echo 'Maintenance until 14:00.' | sudo tee /etc/nologin
Maintenance until 14:00.

$ echo 'Amira-pass-2026' | sudo pamtester login amira authenticate
Maintenance until 14:00.

pamtester: Authentication failure

$ sudo pamtester sshd amira acct_mgmt
Maintenance until 14:00.

pamtester: Authentication failure

$ sudo rm /etc/nologin
```

`login` has it in the `auth` stack, `sshd` in `account`, so it stops a key as well as a password. People already logged in stay logged in; to warn them, `wall` writes a message to every terminal. systemd writes `/run/nologin` itself, which `pam_nologin` reads too, five minutes before a shutdown scheduled with `shutdown +MINUTES`, and removes it at boot.

Leave the lab machine:

```console runnable
$ exit
logout
```

```quiz
id: pl-shadow-fields
question: "amira's shadow line ends `:20765:1:90:14:7::`. What does the 7 mean?"
options:
  - text: "For 7 days after the password expires, amira can still log in if they change it at once"
    correct: true
  - text: "amira is warned 7 days before the password expires"
  - text: "The account expires in 7 days"
  - text: "amira must wait 7 days between changes"
explain: "The fields after the last change are minimum, maximum, warning and inactive: 1, 90, 14 and 7. The account expiry is the empty field after them."
```

```quiz
id: pl-login-defs
question: "An administrator sets `PASS_MAX_DAYS 90` in `/etc/login.defs`. Whose passwords now expire after 90 days?"
options:
  - text: "Only accounts created from now on; existing ones need `chage -M 90`"
    correct: true
  - text: "Every account, at its next login"
  - text: "Every account, at once"
  - text: "Only root's"
explain: "login.defs holds defaults useradd copies into a new shadow line. Existing lines keep their numbers."
```

```quiz
id: pl-use-authtok
question: "After installing libpam-pwquality, why does `pam_unix`'s password line gain `use_authtok`?"
options:
  - text: "So it uses the new password pam_pwquality already read and approved, instead of asking for it again"
    correct: true
  - text: "So it checks the password's quality itself"
  - text: "So root can bypass the checks"
  - text: "So it reads the password from a file"
explain: "Modules in one stack share the password PAM has read. use_authtok makes pam_unix take it rather than prompt."
```

```quiz
id: pl-root-warning
question: "With pam_pwquality installed and default settings, root sets amira's password to `short`. What happens?"
options:
  - text: "A BAD PASSWORD warning, and the password is set anyway"
    correct: true
  - text: "It's refused, as it would be for amira"
  - text: "It's refused, unless root uses `-f`"
  - text: "Nothing is checked for root"
explain: "pam_pwquality warns root and lets the change through, unless enforce_for_root is set."
```

```quiz
id: pl-chage-d0
question: "What does `chage -d 0 amira` do?"
options:
  - text: "Sets the last change to day 0, so amira must change their password at the next login"
    correct: true
  - text: "Removes amira's password"
  - text: "Makes amira's password never expire"
  - text: "Expires amira's account today"
explain: "A last change of 0 means the password must be changed; pam_unix's account check then asks for a new one."
```

```quiz
id: pl-lock-key
question: "`passwd -l kofi` locked kofi's password. Why can kofi still log in over SSH with a key?"
options:
  - text: "A key login skips the auth stack, and the account stack still says the account is fine; expire it with `usermod -e 1` too"
    correct: true
  - text: "passwd -l only takes effect after a reboot"
  - text: "sshd caches passwords"
  - text: "The `!` is ignored by sshd"
explain: "passwd -l makes the password unmatchable; it doesn't touch the account fields that the account stack checks."
```

```quiz
id: pl-faillock-preauth
question: "In the faillock setup, what is the `preauth` line before pam_unix for?"
options:
  - text: "To refuse a locked user before the password is checked, so even the right password fails"
    correct: true
  - text: "To record a failed password"
  - text: "To clear the record after a successful login"
  - text: "To set the number of failures allowed"
explain: "authfail records failures after pam_unix, and the account line clears the record on success. Without preauth, a right password would jump past the authfail line and get in."
```

```quiz
id: pl-unlock-time
question: "Why is `unlock_time = 0`, lock until an administrator unlocks, a risky choice?"
options:
  - text: "Anyone can lock any account, root's admins included, by guessing wrong three times"
    correct: true
  - text: "It disables the lock altogether"
  - text: "It locks root as well"
  - text: "faillock can't reset it"
explain: "Failed logins only need a user name. A permanent lock turns guessing into a denial of service."
```

```quiz
id: pl-nologin-file
question: "`/etc/nologin` exists and holds a message. Who can still log in?"
options:
  - text: "Only root; others see the message and are refused, and those already logged in stay"
    correct: true
  - text: "Nobody, root included"
  - text: "Everyone, but they see the message"
  - text: "Only users with an SSH key"
explain: "pam_nologin refuses non-root logins while the file exists. It's in sshd's account stack, so keys are refused too."
```

## The commands

| Command | What it does |
| --- | --- |
| `getent shadow USER` | A user's shadow line: name, hash, last change, min, max, warn, inactive, expiry |
| `/etc/login.defs` | Defaults for new accounts: `PASS_MAX_DAYS`, `ENCRYPT_METHOD`, `UID_MIN` |
| `pwscore [USER]` | Checks a password read from input against pwquality's rules |
| `/etc/security/pwquality.conf.d/*.conf` | `minlen`, `minclass`, `difok`, `enforce_for_root` |
| `chage -l USER` | Lists the ageing fields |
| `chage -M -m -W -I -E USER` | Sets maximum and minimum age, warning, inactive days, account expiry |
| `chage -d 0 USER` | Forces a new password at the next login |
| `passwd -l`, `-u`, `-S` | Locks and unlocks a password, shows its state |
| `usermod -e 1`, `-e ''` | Expires an account, and undoes it |
| `pam-auth-update --enable`, `--disable` | Switches profiles in `/usr/share/pam-configs` on and off |
| `faillock --user USER`, `--reset` | Reads and clears pam_faillock's record |
| `useradd -r -s /usr/sbin/nologin` | Makes a system account nobody logs into |
| `/etc/nologin` | While it exists, only root may log in |

```mistakes
- **Locking with `passwd -l` and stopping there.** A key still gets in; expire the account as well.
- **Deleting a departed user's account on day one.** Their UID can be reused, and their files change owner; lock and expire first.
- **Editing `pwquality.conf` itself.** Put rules in `pwquality.conf.d` so an upgrade doesn't conflict with them.
- **Changing `/etc/login.defs` and expecting existing accounts to follow.** It's for new accounts; use `chage`.
- **`unlock_time = 0` on a machine anyone can reach.** Guessing then locks people out for good.
- **Leaving `/etc/nologin` behind after maintenance.** Nobody but root can log in until it's removed.
- **Giving a service account a shell.** Use `nologin`, so a login as it ends at once.
```

## Practice

These tasks work in the lab machine. Each one's setup stops it first, so it starts fresh. Make the change with `lab` and `sudo`, or from the node with `lab run`, which runs a command as root in the machine, then press **Check my work**.

```task
id: pl-ageing
title: Passwords that age
goal: |
  In the lab machine, the account `dev`'s password must last at most 60 days, may be changed at most once a day, warns 10 days before it expires, and keeps working for 5 days after that. The account itself ends on 2027-06-30. The new account `intern` has a temporary password, `Intern-temp-2026`, which they must change the first time they log in. Use `chage`.
setup: |
  lab stop
  lab run 'apt-get update -qq && apt-get install -qq -y pamtester > /dev/null 2>&1'
  lab run 'useradd -m -s /bin/bash dev && useradd -m -s /bin/bash intern && echo intern:Intern-temp-2026 | chpasswd'
hints:
  - '`chage -M 60 -m 1 -W 10 -I 5 -E 2027-06-30 dev` sets all five at once.'
  - 'A last change of day 0 means the password must be changed: `chage -d 0 intern`.'
  - '`passwd -S dev` shows the four numbers in one line.'
checks:
  - name: dev's password ages as asked
    run: lab run 'passwd -S dev | cut -d" " -f4-7'
    expect: 1 60 10 5
  - name: dev's account ends on 2027-06-30
    run: lab run 'chage -l dev | grep "^Account expires" | tr -s "\t" " "'
    expect: "Account expires : Jun 30, 2027"
  - name: intern must change the password, which still works
    run: lab run 'pamtester login intern acct_mgmt 2>&1 | tail -1; echo Intern-temp-2026 | pamtester login intern authenticate 2>&1 | tail -1'
    expect: |
      pamtester: Authentication token is no longer valid; new one required
      Password: pamtester: successfully authenticated
solution: |
  lab run 'chage -M 60 -m 1 -W 10 -I 5 -E 2027-06-30 dev'
  lab run 'chage -d 0 intern'
  lab run 'passwd -S dev; chage -l intern | head -2'
```

```task
id: pl-quality
title: Long passwords, root included
goal: |
  In the lab machine, `pam_pwquality` is installed with its defaults. Make it require at least 14 characters from at least 3 of the 4 classes, and refuse root as well as everyone else. Put the settings in a file of their own in `/etc/security/pwquality.conf.d`, and leave `pwquality.conf` as it is.
setup: |
  lab stop
  lab run 'apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -qq -y libpam-pwquality libpwquality-tools > /dev/null 2>&1'
  lab run 'useradd -m -s /bin/bash nina'
hints:
  - 'Make the directory first, with `mkdir -p`. The settings are `minlen`, `minclass` and `enforce_for_root`, one per line, `name = value`, and `enforce_for_root` alone with no value.'
  - '`echo PASSWORD | pwscore` tests one without changing anything.'
  - 'As root, `printf "NEW\nNEW\n" | passwd nina` asks no old password.'
checks:
  - name: 14 characters from 3 classes are needed
    run: lab run 'for p in Harbor-Light1 harborlightfog12 Harbor-Light-9; do echo "$p" | pwscore > /dev/null 2>&1 && echo "$p passes" || echo "$p fails"; done'
    expect: |
      Harbor-Light1 fails
      harborlightfog12 fails
      Harbor-Light-9 passes
  - name: root is refused too
    run: lab run 'printf "Harbor-Light1\nHarbor-Light1\nHarbor-Light1\nHarbor-Light1\nHarbor-Light1\nHarbor-Light1\n" | passwd nina > /dev/null 2>&1; echo $?'
    expect: "10"
  - name: the settings are in pwquality.conf.d, and pwquality.conf is untouched
    run: lab run 'grep -v "^#" /etc/security/pwquality.conf | grep -c .; cat /etc/security/pwquality.conf.d/*.conf | grep -c -E "^ *(minlen|minclass|enforce_for_root)"'
    expect: |
      0
      3
solution: |
  lab run 'mkdir -p /etc/security/pwquality.conf.d'
  lab run "printf 'minlen = 14\nminclass = 3\nenforce_for_root\n' > /etc/security/pwquality.conf.d/50-site.conf"
  lab run 'echo Harbor-Light-9 | pwscore'
```

```task
id: pl-offboard
title: Someone leaves
goal: |
  In the lab machine, kofi has left. Stop every way into the account, password and SSH key alike, today, without deleting it or their files: lock the password and expire the account. The account `reportd` runs a reporting service and has a login shell it doesn't need; give it `/usr/sbin/nologin`.
setup: |
  lab stop
  lab run 'apt-get update -qq && apt-get install -qq -y pamtester > /dev/null 2>&1'
  lab run 'useradd -m -s /bin/bash kofi && echo kofi:Kofi-pass-2026 | chpasswd && echo notes > /home/kofi/notes.txt && chown kofi: /home/kofi/notes.txt'
  lab run 'useradd -r -m -d /var/lib/reportd -s /bin/bash reportd'
hints:
  - '`passwd -l kofi` locks the password; it leaves the account stack saying yes.'
  - '`usermod -e 1 kofi` expires the account, which stops a key too.'
  - '`usermod -s /usr/sbin/nologin reportd` changes the shell.'
checks:
  - name: kofi's password is locked, and the right one fails
    run: lab run 'passwd -S kofi | cut -d" " -f2; echo Kofi-pass-2026 | pamtester login kofi authenticate 2>&1 | tail -1'
    expect: |
      L
      Password: pamtester: Authentication failure
  - name: kofi's account is expired, and kofi and their files are still there
    run: lab run 'pamtester login kofi acct_mgmt 2>&1 | tail -1; id -un kofi; stat -c "%U %n" /home/kofi/notes.txt'
    expect: |
      pamtester: Authentication failure
      kofi
      kofi /home/kofi/notes.txt
  - name: reportd can't get a shell
    run: |
      lab run 'getent passwd reportd | cut -d: -f7; su - reportd -c "echo a shell" 2>&1 | tail -1'
    expect: |
      /usr/sbin/nologin
      This account is currently not available.
solution: |
  lab run 'passwd -l kofi && usermod -e 1 kofi'
  lab run 'usermod -s /usr/sbin/nologin reportd'
  lab run 'passwd -S kofi; getent passwd reportd'
```
