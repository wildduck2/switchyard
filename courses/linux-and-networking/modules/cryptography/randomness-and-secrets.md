---
id: randomness-and-secrets
title: "Randomness and secrets"
summary: "Read random bytes from /dev/urandom and openssl rand, and make passwords and keys whose strength you can count in bits. Then keep the secrets you make: in files only you can read from the moment they exist, off the command lines every user can read, out of your shell's history, and away from a service's unit file, as a credential systemd decrypts for that service alone."
minutes: 45
objectives:
  - Read random bytes from `/dev/urandom` and with `openssl rand`, and say why `/dev/random` is no better and `$RANDOM` is no good for a secret
  - Make a password or a key from an alphabet and a length, and count its strength in bits
  - Write a secret to a file only you can read, from the moment the file exists
  - Hand a secret to a program with `-pass file:`, `env:` or `fd:` instead of on its command line, and keep it out of your shell's history
  - Encrypt a secret with `systemd-creds` and give it to a service with `LoadCredentialEncrypted=`
sources:
  - title: "random(4)"
    url: https://man7.org/linux/man-pages/man4/random.4.html
  - title: "random(7)"
    url: https://man7.org/linux/man-pages/man7/random.7.html
  - title: "proc_pid_environ(5)"
    url: https://man7.org/linux/man-pages/man5/proc_pid_environ.5.html
  - title: "openssl-passphrase-options(1ssl)"
    url: https://manpages.debian.org/unstable/openssl/openssl-passphrase-options.1ssl.en.html
  - title: "bash(1)"
    url: https://manpages.debian.org/unstable/bash/bash.1.en.html
  - title: "shred(1)"
    url: https://man7.org/linux/man-pages/man1/shred.1.html
  - title: "systemd-creds(1)"
    url: https://www.freedesktop.org/software/systemd/man/latest/systemd-creds.html
  - title: "systemd.exec(5)"
    url: https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html
resources:
  - title: "System and Service Credentials"
    url: https://systemd.io/CREDENTIALS/
    kind: guide
    note: "What credentials are for, how systemd keeps them from the rest of the machine, and every way to pass one in."
  - title: "Myths about /dev/urandom"
    url: https://www.2uo.de/myths-about-urandom/
    kind: article
    note: "Why the bytes from /dev/urandom are good enough for keys, and what the blocking of /dev/random never protected."
---

## Random bytes

Every key, every password a program makes for you, and every salt from *Symmetric encryption*, starts as random bytes, and on Linux they come from the kernel. Two files hand them out:

```console runnable
$ mkdir -p ~/lab/cryptography/randomness-and-secrets; cd ~/lab/cryptography/randomness-and-secrets

$ ls -l /dev/random /dev/urandom
crw-rw-rw- 1 root root 1, 8 Oct 29 16:43 /dev/random
crw-rw-rw- 1 root root 1, 9 Oct 29 16:43 /dev/urandom
```

The `c` makes each a character device: a file with no data on disk, where reading calls the kernel, and `1, 8` and `1, 9` are the numbers the kernel knows its driver by. Everyone may read both. `head -c` reads a count of bytes. They are binary, so `od` prints them in hex, or `base64` as text:

```console runnable
$ head -c 16 /dev/urandom | od -An -tx1
 b4 4b 57 b2 e6 1f fb 42 5c 4e 82 56 92 8f a3 3a

$ head -c 16 /dev/urandom | base64
Vtw/pn+tD1n8pRwBSx7adQ==
```

Every read gives new bytes. `-An` leaves out the offsets `od` prints at the start of each line, and `-tx1` prints the bytes one at a time, in hex. Sixteen bytes are 24 characters of base64, the last two of them `=`, padding.

The kernel collects noise from interrupts, devices and the processor into a pool, and from the pool a generator computes as many bytes as anyone asks for. `/dev/random` once gave out only as many bytes as the kernel guessed the pool had noise for, and stopped until it had more. random(4) says what is left of that:

```text
Since Linux 5.6, the O_NONBLOCK flag is ignored as /dev/random will no
longer block except during early boot process.
```

and random(7) which to read:

```text
Unless you are doing long-term key generation (and most likely not even
then), you probably shouldn't be reading from the /dev/random device or
employing getrandom(2) with the GRND_RANDOM flag. Instead, either read
from the /dev/urandom device or employ getrandom(2) without the
GRND_RANDOM flag. The cryptographic algorithms used for the urandom
source are quite conservative, and so should be sufficient for all
purposes.
```

`getrandom(2)` is the system call programs ask instead of opening a file. `strace`, from *System calls with strace*, shows openssl asking it twice, for 8 bytes and then for 48, before it prints the 4 bytes it was asked for:

```console runnable
$ strace -e trace=getrandom openssl rand -hex 4
getrandom("\x02\xdb\x21\x60\xcf\xad\xf5\x42", 8, GRND_NONBLOCK) = 8
getrandom("\x11\xf1\x83\xd3\x16\xb9\x79\x90\xb5\x3e\x4d\xa7\x82\x42\xff\x08\xb1\xa3\xb8\x17\x32\x9a\xa5\x5b\x90\x6d\x68\xb9\xa3\xd4\x48\x71"..., 48, 0) = 48
6c3fc39f
+++ exited with 0 +++
```

The 48 bytes seed OpenSSL's own generator, which computes the output from them. The `0` after them is the flags: no `GRND_RANDOM`, so the bytes come from the same source as `/dev/urandom`.

Bash's `$RANDOM` is another thing altogether:

```console runnable
$ echo $RANDOM $RANDOM
10056 16593

$ RANDOM=42; echo $RANDOM $RANDOM
17772 26794

$ RANDOM=42; echo $RANDOM $RANDOM
17772 26794
```

Each `$RANDOM` is a number from 0 to 32767, 15 bits, from a generator inside bash. Give it the same start, by assigning to `RANDOM`, and the same numbers come out again, as bash(1) says: *Seeding the random number generator with the same constant value produces the same sequence of values.* It is fine for picking a test file at random, and never for a secret.

## Passwords and keys

`openssl rand` prints a count of random bytes, `-hex` as two hex digits each, `-base64` as base64:

```console runnable
$ openssl rand -hex 32
e147f93d4e20bd145630966c468d698de7aeca2bd260eef07bb6d1a1c125e693

$ openssl rand -base64 24
mFSStR9pehOCPKKBR0r6eLdMZLlrzQmK
```

Thirty-two bytes are a key for AES-256, 64 hex digits; 24 bytes are 32 characters of base64, four for every three bytes, with no padding. For a password a person will type, letters and digits only:

```console runnable
$ tr -dc 'A-Za-z0-9' < /dev/urandom | head -c 20; echo
5LyYwYNMBqnEkTp5NZPV
```

`tr -d` deletes the characters in its set, and `-c` makes it the complement of the set, so every byte from `/dev/urandom` that is not a letter or a digit goes, and the rest go through, each of the 62 as likely as the next. `head -c 20` keeps twenty, then exits, which ends `tr` at its next write. `echo` adds the newline `head -c` cut off.

A password's strength is the number of passwords it could have been. Each of the 20 characters is one of 62, so there are 62²⁰, and in bits, the power of two that is, 20 × log₂ 62. awk's `log` is the natural logarithm, and `log(x) / log(2)` is log₂ x:

```console runnable
$ awk 'BEGIN { print 20 * log(62) / log(2) }'
119.084

$ awk 'BEGIN { print 8 * log(26) / log(2) }'
37.6035
```

119 bits: more guesses than anyone can make. Eight lowercase letters are 37.6 bits, 26⁸ or about 209 billion passwords, few enough for a program to try every one. Each hex digit is 4 bits, so the key above is 64 × 4 = 256, and each character of base64 is 6 bits.

The count holds only for a password picked at random. One a person thinks up has fewer bits than its length promises, because people pick words, names and dates, and the programs that guess passwords try those first.

## A file only you can read

From *umask and defaults*, a new file's mode is 666 less the umask:

```console runnable
$ umask
0022

$ openssl rand -hex 32 > a.key

$ ls -l a.key
-rw-r--r-- 1 learner learner 65 Oct 29 20:57 a.key
```

Everyone on the machine can read that key. A `chmod 600` after it is too late: until it runs, anyone may open the file, and a program that opened it keeps reading it after the `chmod`, because the mode is checked only when a file is opened. Make the file with the right mode instead. A umask of `077` takes every bit from the group and others, and in parentheses, a subshell, it changes only the commands inside:

```console runnable
$ (umask 077; openssl rand -hex 32 > b.key)

$ ls -l b.key
-rw------- 1 learner learner 65 Oct 29 20:57 b.key

$ umask
0022
```

Or make the file empty with the mode first. `install -m` copies a file and sets the copy's mode, and `/dev/null` is empty. A `>` into a file that exists keeps its mode:

```console runnable
$ install -m 600 /dev/null c.key

$ openssl rand -hex 32 > c.key

$ ls -l c.key
-rw------- 1 learner learner 65 Oct 29 20:57 c.key
```

## Off the command line

Every user can read the command line of every process: `ps` reads it from `/proc/PID/cmdline`. To see it, keep openssl running with a named pipe for its input. `mkfifo` makes one, and a program that opens it to read waits there until something writes:

```console runnable
$ mkfifo in.fifo

$ openssl enc -aes-256-cbc -pbkdf2 -pass pass:quiet-lantern-58 -in in.fifo -out data.enc &
[1] 389066

$ sudo -u nobody ps -o user,args -C openssl
USER     COMMAND
learner  openssl enc -aes-256-cbc -pbkdf2 -pass pass:quiet-lantern-58 -in in.fifo -out data.enc

$ ls -l /proc/$!/cmdline /proc/$!/environ
-r--r--r-- 1 learner learner 0 Oct 29 20:57 /proc/389066/cmdline
-r-------- 1 learner learner 0 Oct 29 20:57 /proc/389066/environ

$ echo 'Rack 4, Friday.' > in.fifo; wait
[1]+  Done                       openssl enc -aes-256-cbc -pbkdf2 -pass pass:quiet-lantern-58 -in in.fifo -out data.enc
```

`sudo -u nobody` runs `ps` as the user `nobody`, who has no rights at all, and it read the passphrase. `-C openssl` picks the processes by their name, and `$!` is the PID of the last command started with `&`. The two files show why: `cmdline` may be read by everyone, and `environ`, the process's environment, by its own user alone, and root. `wait` waits for the job, which ended once the `echo` gave it its input.

So the passphrase goes in the environment, from a variable, and `read -rs` fills the variable from the keyboard without showing what you type: `-s` is silent, and `-r` keeps backslashes. Type `quiet-lantern-58` and Enter, and nothing appears:

```console runnable
$ read -rs P

$ P="$P" openssl enc -aes-256-cbc -pbkdf2 -pass env:P -in in.fifo -out data2.enc &
[1] 389117

$ sudo -u nobody ps -o user,args -C openssl
USER     COMMAND
learner  openssl enc -aes-256-cbc -pbkdf2 -pass env:P -in in.fifo -out data2.enc

$ sudo -u nobody cat /proc/$!/environ
cat: /proc/389117/environ: Permission denied

$ tr '\0' '\n' < /proc/$!/environ | grep '^P='
P=quiet-lantern-58

$ echo 'Rack 4, Friday.' > in.fifo; wait
[1]+  Done                       P="$P" openssl enc -aes-256-cbc -pbkdf2 -pass env:P -in in.fifo -out data2.enc
```

`P="$P"` in front of the command puts `P` in that one command's environment, and `-pass env:P` tells openssl to read it there. The command line says only `env:P`. The user `nobody` may not read the environment, and you may: so may root, and every program openssl starts, which inherits it. The entries in `environ` end in a zero byte, which `tr` turns into newlines.

A file, or a file descriptor the shell opens, is narrower still. `printf` and `read` are built into bash, so no process starts for them, and `"$P"` is on no command line:

```console runnable
$ (umask 077; printf '%s\n' "$P" > pass.txt)

$ openssl enc -d -aes-256-cbc -pbkdf2 -pass file:pass.txt -in data.enc
Rack 4, Friday.

$ openssl enc -d -aes-256-cbc -pbkdf2 -pass fd:3 -in data2.enc 3< pass.txt
Rack 4, Friday.

$ unset P
```

`3< pass.txt` opens the file as descriptor 3 for openssl, and `fd:3` reads the first line from it. The forms of `-pass`, from openssl-passphrase-options(1ssl):

| Form | Where the passphrase comes from | Who else can see it |
|---|---|---|
| `pass:WORD` | the command line | every user, in `ps` |
| `env:VAR` | the variable `VAR` | your user, root, and every program it starts |
| `file:PATH` | the first line of the file | whoever may read the file |
| `fd:N` | the first line from descriptor `N` | whoever may read what the descriptor was opened on |
| `stdin` | the first line of the input | the same |

gpg has the same choices, with `--pinentry-mode loopback`: `--passphrase` on the command line, `--passphrase-file` and `--passphrase-fd`.

## Out of the history

A secret typed into a command also lands in your shell's history, and from there in `~/.bash_history`. Ubuntu's `~/.bashrc` sets `HISTCONTROL`:

```console runnable
$ echo $HISTCONTROL
ignoreboth

$ grep -n HISTCONTROL ~/.bashrc
13:HISTCONTROL=ignoreboth

$ echo one
one

$  echo two
two

$ history 3
   38  grep -n HISTCONTROL ~/.bashrc
   39  echo one
   40  history 3
```

The second `echo` starts with a space, and is not in the history. From bash(1):

```text
HISTCONTROL
       A colon-separated list of values controlling how commands are
       saved on the history list.  If the list of values includes
       ignorespace, lines which begin with a space character are not
       saved in the history list.  A value of ignoredups causes lines
       matching the previous history entry not to be saved.  A value of
       ignoreboth is shorthand for ignorespace and ignoredups.
```

Bash writes the list to `~/.bash_history` when the shell exits. A secret that is already in it can come out before then with `history -d` and the line's number. `read -s` is surer than either: the secret is on no line at all.

## Deleting a secret

`rm` removes a file's name, and leaves its bytes on the disk until something else is written there. `shred` writes over the file first:

```console runnable
$ shred -v -n 1 -z -u a.key
shred: a.key: pass 1/2 (random)...
shred: a.key: pass 2/2 (000000)...
shred: a.key: removing
shred: a.key: renamed to 00000
shred: 00000: renamed to 0000
shred: 0000: renamed to 000
shred: 000: renamed to 00
shred: 00: renamed to 0
shred: a.key: removed
```

`-n 1` is one pass of random bytes, instead of three; `-z` a last pass of zeros, so the file does not look shredded; `-u` removes it, after renaming it to shorter and shorter names, so the name goes from the folder too; and `-v` tells each step. Its manual has a warning:

```text
CAUTION: shred assumes the file system and hardware overwrite data in
place.  Although this is common, many platforms operate otherwise.
Also, backups and mirrors may contain unremovable copies that will let a
shredded file be recovered later.
```

An SSD writes a changed block somewhere new, a copy-on-write file system like Btrfs does the same, and snapshots and backups keep their own copies. A secret you mean to throw away is best never written to a disk unencrypted: keep it in a variable, or in a file on a tmpfs, which lives in memory.

## A secret for a service

A service needs its secrets too, a database password, an API token. The lab machine has systemd. Enter it, with `lab`:

```console runnable
$ lab
Ubuntu 26.04 LTS

$ mkdir -p ~/lab/cryptography/randomness-and-secrets; cd ~/lab/cryptography/randomness-and-secrets
```

The easy way is to write the password into the unit, with `Environment=`:

```sh runnable
printf '%s\n' '[Service]' 'Type=oneshot' 'Environment=DBPASS=quiet-lantern-58' 'ExecStart=/bin/true' | sudo tee /etc/systemd/system/report.service > /dev/null
sudo systemctl daemon-reload
```

```console runnable
$ ls -l /etc/systemd/system/report.service
-rw-r--r-- 1 root root 79 Oct 29 20:57 /etc/systemd/system/report.service

$ systemctl show -p Environment report
Environment=DBPASS=quiet-lantern-58
```

No `sudo`: every user may read the unit file, and ask systemd for any unit's environment. The service's program has the password in its environment too, and passes it to every program it starts.

**`systemd-creds encrypt`** encrypts a secret into a credential, a file systemd decrypts only when it starts the service that asks for it. `-` reads the secret from the input, and `printf '%s'` gives it without a newline. Type the passphrase again at `read`:

```console runnable
$ read -rs P

$ printf '%s' "$P" | sudo systemd-creds encrypt --name=dbpass - dbpass.cred
Credential secret file '/var/lib/systemd/credential.secret' is not located on encrypted media, using anyway.

$ ls -l dbpass.cred
-rw-r--r-- 1 root root 154 Oct 29 20:57 dbpass.cred

$ cat dbpass.cred
Whxqht+dQJax1aZeCGLxmiAAAAABAAAADAAAABAAAACBuO+upyMRChjCAEwAAAAAHWgzF1OoMf78BfC
B95prUOykLEfKf5+b7aSA2pTz1Jbi6/o2ZiPPFrFBlea4QTwnUeQtbE2F4qPIzl9G1aMDvA==
```

What it is encrypted with is the warning's subject. A machine with a TPM2, a security chip that keeps keys inside it, would seal the credential with the chip too, so it decrypts on that machine alone. This one has none:

```console runnable
$ systemd-analyze has-tpm2; echo "status $?"
partial
-firmware
-driver
+system
-subsystem
-libraries
  -libtss2-esys.so.0
  -libtss2-rc.so.0
  -libtss2-mu.so.0
status 27

$ sudo ls -l /var/lib/systemd/credential.secret
-r-------- 1 root root 4112 Oct 29 20:57 /var/lib/systemd/credential.secret
```

The `+system` is systemd's own support for TPM2, and every `-` a part that is missing, the chip first. So `systemd-creds` made the host key, `credential.secret`, at its first `encrypt`, readable by root alone, and encrypts with it. Whoever can read the key can decrypt every credential sealed with it: root on this machine, or anyone with a copy of the disk, which is what the warning says. The credential itself is safe to leave readable, as `ls` shows it is.

`--name` sealed a name into the credential, and `decrypt` checks it against the file's name, so one credential cannot pass for another:

```console runnable
$ sudo systemd-creds decrypt dbpass.cred
Embedded credential name 'dbpass' does not match filename 'dbpass.cred', refusing.

$ sudo systemd-creds decrypt --name=dbpass dbpass.cred
quiet-lantern-58
```

`/etc/credstore.encrypted` is where systemd looks for encrypted credentials, a folder only root may enter. Move it there, under its name, and write the unit again with **`LoadCredentialEncrypted=dbpass`**:

```sh runnable
sudo mv dbpass.cred /etc/credstore.encrypted/dbpass
printf '%s\n' '[Service]' 'Type=oneshot' 'DynamicUser=yes' 'LoadCredentialEncrypted=dbpass' 'ExecStart=/usr/bin/systemd-creds list' 'ExecStart=/usr/bin/ls -l %d' | sudo tee /etc/systemd/system/report.service > /dev/null
sudo systemctl daemon-reload
```

```console runnable
$ sudo ls -ld /etc/credstore.encrypted
drwx------ 1 root root 60 Oct 29 20:57 /etc/credstore.encrypted

$ systemctl show -p Environment report
Environment=

$ sudo systemctl start report

$ sudo journalctl -u report -o cat
Starting report.service...
NAME   SECURE SIZE PATH
dbpass secure  16B /run/credentials/report.service/dbpass
total 4
-r-------- 1 61970 61970 16 Oct 29 20:57 dbpass
report.service: Deactivated successfully.
Finished report.service.
```

`DynamicUser=yes` runs the service as a user made up for it while it runs, with no rights of its own. Before it starts, systemd decrypts the credential into `/run/credentials/report.service`, a folder in memory for this service alone, which the service finds in `$CREDENTIALS_DIRECTORY`, and `%d` in the unit names. `systemd-creds list`, run by the service, lists what it was given: `secure` because the folder is readable by the service's user alone and can never be written to swap. `ls -l %d` shows the file, `-r--------`, owned by the dynamic user, which `ls` shows by its number. When the service stops, the folder goes. The program reads its password from the file; the unit, `systemctl show`, and the service's environment have none.

`-p` prints the credential as a line for the unit file itself, `SetCredentialEncrypted=`, to keep it with the unit instead of in the folder. Encrypted, it may be read by all:

```console runnable
$ printf '%s' "$P" | sudo systemd-creds encrypt -p --name=dbpass - -
Credential secret file '/var/lib/systemd/credential.secret' is not located on encrypted media, using anyway.
SetCredentialEncrypted=dbpass: \
        Whxqht+dQJax1aZeCGLxmiAAAAABAAAADAAAABAAAADd2RcA40T9oh5AFzcAAAAAdxOxA \
        vpht2Y2lnvjyUIfHYH1g2/zLNjkn8fALXauNA2mq+rYx5Zp+rks0ZotyD1ZJ8Guq9fcNB \
        6Ko1n0+SAZCg==

$ unset P
```

## Mistakes

- **`$RANDOM`, the date, or a PID for a secret.** Each can be guessed or repeated. Read `/dev/urandom`, or use `openssl rand`.
- **Counting a made-up password's length as its strength.** Only a password picked at random is worth length × log₂ of its alphabet.
- **`chmod 600` after writing the secret.** Until then the file was readable by everyone. Set the umask first, or make the file empty with its mode.
- **A secret on a command line.** `-pass pass:`, `--password=`, a token in a URL: every user reads them in `ps`. Use a file, a descriptor, or at least the environment.
- **`export` of a secret in `~/.bashrc`.** Every program you start inherits it. Give it to the one command that needs it.
- **Trusting `shred` on an SSD or a copy-on-write file system.** The old blocks may survive. Do not write the secret unencrypted in the first place.
- **A secret in `Environment=`.** Every user can read it with `systemctl show`. Use a credential.

## Check yourself

```quiz
id: rs-urandom
question: "A script needs 32 random bytes for a key. What should it read them from?"
options:
  - text: "`/dev/urandom`, or `openssl rand 32`, which seeds itself from the same source"
    correct: true
  - "`/dev/random`, because its bytes are more random"
  - "`$RANDOM`, read until it has 32 bytes"
  - "The time in nanoseconds, from `date +%N`"
explain: "`/dev/random` blocks only in early boot now, and gives nothing better after it. `$RANDOM` repeats itself from a known seed, and the time can be guessed."
```

```quiz
id: rs-bits
question: "A password is 16 hex digits, picked at random. How strong is it?"
options:
  - text: "64 bits: each hex digit is one of 16, which is 4 bits"
    correct: true
  - "16 bits, one for each character"
  - "128 bits, 8 for each character"
  - "256 bits, as long as `openssl rand -hex 32`"
explain: "16 × log₂ 16 = 16 × 4. `openssl rand -hex 32` prints 64 hex digits, which is 256 bits."
```

```quiz
id: rs-cmdline
question: "A cron job runs `openssl enc -aes-256-cbc -pbkdf2 -pass pass:S3cret -in db.sql -out db.enc` as root. Who can read the passphrase?"
options:
  - text: "Every user on the machine, in `ps` or `/proc/PID/cmdline`, while it runs"
    correct: true
  - "Only root, because root runs the job"
  - "Nobody: openssl hides its passphrase"
  - "Only users in the root group"
explain: "A process's command line is readable by everyone, whoever runs it. `-pass file:` with a file of mode 600 keeps it from them."
```

```quiz
id: rs-history
question: "Your `HISTCONTROL` is `ignoreboth`. Which of these lines stays out of your history?"
options:
  - text: "` curl -H 'Authorization: Bearer abc123' https://api.example.com`, typed with a space in front"
    correct: true
  - "`curl -H 'Authorization: Bearer abc123' https://api.example.com`, typed once"
  - "A line with a `#` comment at the end"
  - "Any line with a quoted string in it"
explain: "`ignorespace`, half of `ignoreboth`, drops a line that starts with a space; `ignoredups`, the other half, drops a line that repeats the one before."
```

```quiz
id: rs-cred-name
question: "You ran `systemd-creds encrypt --name=token - token.cred`. Why does `systemd-creds decrypt token.cred` refuse it?"
options:
  - text: "The name sealed into it, `token`, is not the file's name, `token.cred`"
    correct: true
  - "Only the service that asked for it may decrypt it"
  - "`decrypt` needs the passphrase that encrypted it"
  - "The host key changes at every boot"
explain: "Give `--name=token` to `decrypt`, or store the credential as `token`, as in `/etc/credstore.encrypted/token`."
```

```command
id: rs-rand-cmd
question: "Print 32 random bytes as hex digits with openssl."
accept:
  - "openssl rand -hex 32"
pattern: '^openssl rand -hex 32$'
explain: "`openssl rand` takes the count of bytes, and `-hex` prints two hex digits for each: 64 in all."
```

## Practice

```task
id: rs-password
title: A password in a vault
goal: |
  In `~/lab/cryptography/randomness-and-secrets`, make a folder `vault` that only you may enter, and in it `db.pass`: a password of 24 letters and digits, picked at random, that only you may read and write, from the moment it exists.
setup: |
  d=/home/learner/lab/cryptography/randomness-and-secrets
  mkdir -p $d && rm -rf $d/vault
hints:
  - '`mkdir -m 700` makes a folder with its mode.'
  - '`tr -dc ''A-Za-z0-9'' < /dev/urandom | head -c 24` gives the password.'
  - 'In `( )`, `umask 077` makes the file `600` and is gone after the parenthesis.'
checks:
  - name: vault is yours alone
    run: |
      d=/home/learner/lab/cryptography/randomness-and-secrets/vault; [ -d $d ] && stat -c '%U %a' $d || echo "no vault folder"
    expect: learner 700
  - name: db.pass may be read and written by you alone
    run: |
      f=/home/learner/lab/cryptography/randomness-and-secrets/vault/db.pass; [ -f $f ] && stat -c '%U %a' $f || echo "no db.pass"
    expect: learner 600
  - name: db.pass holds 24 letters and digits
    run: |
      f=/home/learner/lab/cryptography/randomness-and-secrets/vault/db.pass; if [ ! -f $f ]; then echo "no db.pass"; elif [ "$(wc -l < $f)" -gt 1 ]; then echo "more than one line"; elif head -n 1 $f | grep -qE '^[A-Za-z0-9]{24}$'; then echo "24 letters and digits"; else echo "not 24 letters and digits: $(head -n 1 $f | wc -c) bytes"; fi
    expect: 24 letters and digits
solution: |
  cd ~/lab/cryptography/randomness-and-secrets && mkdir -m 700 vault && (umask 077; tr -dc 'A-Za-z0-9' < /dev/urandom | head -c 24 > vault/db.pass)
```

```task
id: rs-script
title: The backup's passphrase
goal: |
  `~/lab/cryptography/randomness-and-secrets/backup/backup.sh` encrypts `data.txt` to `backup.enc`, with the passphrase on openssl's command line, where every user can read it while the backup runs. Move the passphrase to `backup.pass` there, a file only you may read, and make `backup.sh` read it from there, so the passphrase is in neither the script nor openssl's command line. The backup must still decrypt with the same passphrase.
setup: |
  d=/home/learner/lab/cryptography/randomness-and-secrets/backup
  rm -rf $d && mkdir -p $d && cd $d
  printf 'Rack 4, Friday.\n' > data.txt
  printf '%s\n' '#!/bin/sh' '# encrypt the data for the backup' 'cd "$(dirname "$0")"' 'openssl enc -aes-256-cbc -pbkdf2 -pass pass:quiet-lantern-58 -in data.txt -out backup.enc' > backup.sh
hints:
  - '`-pass file:backup.pass` reads the first line of `backup.pass`.'
  - '`sed -n ''s/.*-pass pass:\([^ ]*\).*/\1/p'' backup.sh` prints the passphrase without your typing it; in `(umask 077; ...)`, its file is `600`.'
  - '`sed -i` changes the script in place.'
checks:
  - name: the passphrase is not in backup.sh
    run: |
      f=/home/learner/lab/cryptography/randomness-and-secrets/backup/backup.sh; if [ ! -f $f ]; then echo "no backup.sh"; elif grep -q quiet-lantern-58 $f; then echo "the passphrase is still in the script"; else echo "not in the script"; fi
    expect: not in the script
  - name: backup.pass holds it, for you alone
    run: |
      f=/home/learner/lab/cryptography/randomness-and-secrets/backup/backup.pass; if [ ! -f $f ]; then echo "no backup.pass"; else stat -c '%U %a' $f; head -n 1 $f; fi
    expect: |
      learner 600
      quiet-lantern-58
  - name: the backup runs with the passphrase off openssl's command line, and decrypts
    run: |
      cd /home/learner/lab/cryptography/randomness-and-secrets/backup; t=$(mktemp -d); mkdir $t/bin $t/w; printf '%s\n' '#!/bin/sh' "echo \"\$*\" >> $t/args" 'exec /usr/bin/openssl "$@"' > $t/bin/openssl; chmod +x $t/bin/openssl; cp -p backup.sh data.txt $t/w/; [ -f backup.pass ] && cp -p backup.pass $t/w/; (cd $t/w && PATH=$t/bin:$PATH timeout 30 sh backup.sh) >/dev/null 2>&1; if grep -q quiet-lantern-58 $t/args 2>/dev/null; then echo "the passphrase was on openssl's command line"; elif [ ! -f $t/w/backup.enc ]; then echo "no backup.enc"; elif [ "$(openssl enc -d -aes-256-cbc -pbkdf2 -pass pass:quiet-lantern-58 -in $t/w/backup.enc 2>/dev/null)" = 'Rack 4, Friday.' ]; then echo "decrypts with the passphrase"; else echo "does not decrypt with the passphrase"; fi; rm -rf $t
    expect: decrypts with the passphrase
solution: |
  cd ~/lab/cryptography/randomness-and-secrets/backup && (umask 077; sed -n 's/.*-pass pass:\([^ ]*\).*/\1/p' backup.sh > backup.pass) && sed -i 's/-pass pass:[^ ]*/-pass file:backup.pass/' backup.sh
```

```task
id: rs-cred
title: The report's password
goal: |
  On the lab machine, `report.service` runs `/usr/local/bin/report /etc/report/db.pass`, and the program logs in to the database with the password in that file, which every user may read. Give the service the password as an encrypted credential named `dbpass`, in `/etc/credstore.encrypted/dbpass`, have the program read it from the folder systemd decrypts it into, and delete `/etc/report/db.pass`. The service must still log in.
setup: |
  lab stop
  lab run 'mkdir -p /etc/report && printf "%s\n" quiet-lantern-58 > /etc/report/db.pass && cat > /usr/local/bin/report <<"EOF"
  #!/bin/sh
  # report FILE: log in to the database with the password in FILE
  if [ ! -r "$1" ]; then echo "report: cannot read $1" >&2; exit 1; fi
  if [ "$(printf %s "$(cat "$1")" | sha256sum | cut -c1-16)" = 4580367b2b4b10c8 ]; then echo "report: logged in"; else echo "report: wrong password" >&2; exit 1; fi
  EOF
  chmod +x /usr/local/bin/report && printf "%s\n" "[Unit]" "Description=Build the report" "" "[Service]" "Type=oneshot" "ExecStart=/usr/local/bin/report /etc/report/db.pass" > /etc/systemd/system/report.service && systemctl daemon-reload' > /dev/null 2>&1
hints:
  - '`sudo cat /etc/report/db.pass` gives the password; `printf %s "$(sudo cat /etc/report/db.pass)" | sudo systemd-creds encrypt --name=dbpass - /etc/credstore.encrypted/dbpass` encrypts it without its newline.'
  - '`LoadCredentialEncrypted=dbpass` finds the credential in `/etc/credstore.encrypted`, and `%d` in `ExecStart=` is the folder the service gets it in.'
  - 'Then `sudo systemctl daemon-reload`, and `sudo systemctl start report` to try it.'
checks:
  - name: /etc/report/db.pass is gone
    run: |
      lab run '[ -e /etc/report/db.pass ] && echo "db.pass is still there" || echo "gone"'
    expect: gone
  - name: the credential decrypts to the password, under its name
    run: |
      lab run 'f=/etc/credstore.encrypted/dbpass; if [ ! -f $f ]; then echo "no /etc/credstore.encrypted/dbpass"; elif [ "$(systemd-creds decrypt $f - 2>/dev/null | sha256sum | cut -c1-16)" = 4580367b2b4b10c8 ]; then echo "the password, as dbpass"; else echo "does not decrypt to the password as dbpass"; fi'
    expect: the password, as dbpass
  - name: the unit and its environment hold no password
    run: |
      lab run 'systemctl daemon-reload; if systemctl cat report 2>/dev/null | grep -q quiet-lantern-58 || systemctl show -p Environment report | grep -q quiet-lantern-58; then echo "the password is in the unit"; else echo "no password in the unit"; fi'
    expect: no password in the unit
  - name: report.service logs in with the credential
    run: |
      lab run 'systemctl daemon-reload; systemctl cat report 2>/dev/null | grep -qE "^(LoadCredentialEncrypted=dbpass(:.*)?|ImportCredential=dbpass)\$" || echo "the unit loads no credential dbpass"; systemctl start report >/dev/null 2>&1; systemctl show -p Result --value report'
    expect: success
solution: |
  lab run 'printf %s "$(cat /etc/report/db.pass)" | systemd-creds encrypt --name=dbpass - /etc/credstore.encrypted/dbpass && rm /etc/report/db.pass && sed -i "s|^ExecStart=.*|LoadCredentialEncrypted=dbpass\nExecStart=/usr/local/bin/report %d/dbpass|" /etc/systemd/system/report.service && systemctl daemon-reload'
```
