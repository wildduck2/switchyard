---
id: symmetric-encryption
title: "Symmetric encryption"
summary: "Encrypt and decrypt a file with a passphrase: gpg -c and its agent, which asks through pinentry and remembers the passphrase; what the key derivation does with a passphrase and why its cost is the protection; openssl enc, its -pbkdf2 and -iter, and why it cannot tell a changed file from the one it made."
minutes: 40
objectives:
  - Encrypt and decrypt a file with `gpg -c` and `gpg -d`, by hand through pinentry and in a script with `--batch --pinentry-mode loopback --passphrase-file`
  - Say what the key derivation does with a passphrase, and why a salt and a high iteration count make guessing cost
  - Make the agent forget a passphrase with `gpgconf --reload gpg-agent` or `gpg-connect-agent`
  - Encrypt and decrypt with `openssl enc -pbkdf2 -iter`, and say why gpg notices a changed file and `openssl enc` does not
sources:
  - title: "gpg(1)"
    url: https://manpages.debian.org/unstable/gpg/gpg.1.en.html
  - title: "gpg-agent(1)"
    url: https://manpages.debian.org/unstable/gpg-agent/gpg-agent.1.en.html
  - title: "gpgconf(1)"
    url: https://manpages.debian.org/unstable/gpgconf/gpgconf.1.en.html
  - title: "openssl-enc(1ssl)"
    url: https://manpages.debian.org/unstable/openssl/openssl-enc.1ssl.en.html
resources:
  - title: "OWASP Password Storage Cheat Sheet"
    url: https://cheatsheetseries.owasp.org/cheatsheets/Password_Storage_Cheat_Sheet.html
    kind: reference
    note: "Why key derivation is slow on purpose, and the iteration counts it recommends: 600 000 for PBKDF2 with HMAC-SHA-256."
  - title: "RFC 4880, section 3.7: string-to-key specifiers"
    url: https://www.rfc-editor.org/rfc/rfc4880#section-3.7
    kind: reference
    note: "How OpenPGP turns a passphrase into a key: the salt, and the count of bytes hashed that `--list-packets` prints."
---

## One key, both ways

**Symmetric** encryption uses one key to encrypt and the same key to decrypt. The cipher is almost always **AES**, the Advanced Encryption Standard, with a key of 256 bits. Nobody can guess 256 random bits, so nobody reads the file without the key.

People do not remember 256 random bits; they remember a passphrase. So a program never uses the passphrase as the key. It runs it through a **key derivation function**, a KDF, which turns any passphrase into a key of the right size, and adds two things:

- a **salt**, random bytes stored in the file, so the same passphrase gives a different key in every file, and nobody can compute keys for common passphrases once for all files;
- an **iteration count**: the KDF hashes over and over, so that one passphrase takes a noticeable fraction of a second to turn into a key.

That slowness is the protection. Whoever steals the file guesses passphrases on their own machine, as fast as they can, and each guess costs a full run of the KDF. A KDF that costs a hundred thousand hashes makes each guess a hundred thousand times dearer. The passphrase still has to be hard to guess: no KDF saves `password1`.

```console runnable
$ mkdir -p ~/lab/cryptography/symmetric-encryption; cd ~/lab/cryptography/symmetric-encryption
$ printf 'the order total:pay 100 to amira\n' > order.txt; wc -c order.txt
33 order.txt
```

## gpg -c

**`gpg -c FILE`**, or `--symmetric`, encrypts with a passphrase, into `FILE.gpg`. gpg does not ask for the passphrase itself: its **agent**, `gpg-agent`, does, through a small program called **`pinentry`**. In a terminal, `pinentry` is `pinentry-curses`, which draws a box over the terminal, with a field for the passphrase and one to repeat it:

```console runnable
$ gpg -c order.txt
gpg: directory '/home/learner/.gnupg' created
gpg: keybox '/home/learner/.gnupg/pubring.kbx' created
```

```text
┌─────────────────────────────────────────────────────────────┐
│ Enter passphrase                                            │
│                                                             │
│                                                             │
│ Passphrases match.                                          │
│                                                             │
│ Passphrase: ***********************________________________ │
│                                                             │
│ Repeat: ***********************____________________________ │
│ ┌─────────────────────────────────────────────────────────┐ │
│ │▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮100%▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮▮│ │
│ └─────────────────────────────────────────────────────────┘ │
│        <OK>                                   <Cancel>      │
└─────────────────────────────────────────────────────────────┘
```

That is the box as it looked just before Enter. Type the passphrase, **Tab** to the second field, type it again, and Enter: Enter in the first field submits the box with the second still empty. Once the two fields agree, the box says `Passphrases match.`, and the bar under them rates the passphrase, here 100%. The agent also checks it: one with no digit or special character brings a second box, `You have entered an insecure passphrase`, with `<Take this one anyway>` and `<Enter new passphrase>`. This lesson's is `correct-horse-battery-7`. The first `gpg` in a home also creates `~/.gnupg`, where gpg keeps its files: those are the two lines above.

```console runnable
$ ls -l order.txt order.txt.gpg; file order.txt.gpg
-rw-r--r-- 1 learner learner  33 Oct 29 19:51 order.txt
-rw-r--r-- 1 learner learner 108 Oct 29 19:52 order.txt.gpg
order.txt.gpg: PGP symmetric key encrypted data - AES with 256-bit key salted & iterated - SHA512 .
```

33 bytes became 108: the salt, the KDF's settings and a check travel with the data. `file` reads them from the start of the file.

**`gpg -d FILE`**, or `--decrypt`, writes the plaintext to standard output, and its notes to standard error:

```console runnable
$ gpg -d order.txt.gpg
gpg: AES256.CFB encrypted data
gpg: encrypted with 1 passphrase
the order total:pay 100 to amira
```

It did not ask. The agent **caches** a passphrase it has been given, so the next gpg that needs it gets it from the agent. For how long is the agent's setting, which **`gpgconf`** prints; `gpgconf` reads and changes the settings of every GnuPG program:

```console runnable
$ gpgconf --list-options gpg-agent | grep -E '^(default|max)-cache-ttl:'
default-cache-ttl:24:0:expire cached PINs after N seconds:3:3:N:600::
max-cache-ttl:24:2:set maximum PIN cache lifetime to N seconds:3:3:N:7200::
```

Its lines are fields between colons, for scripts; the name is first and the value last. `default-cache-ttl` is 600: a passphrase is forgotten 10 minutes after it was last used. `max-cache-ttl` is 7200: and 2 hours after it was first given, even if it is used all the time. Until then, anyone at your session decrypts the file without knowing the passphrase.

To make the agent forget now, reload it. **`gpgconf --reload gpg-agent`** does it; **`gpg-connect-agent`**, which sends the agent commands in its own protocol, does the same with `reloadagent`, and `/bye` ends the conversation:

```console runnable
$ gpgconf --reload gpg-agent; gpg-connect-agent reloadagent /bye
OK
```

**`--pinentry-mode loopback`** makes gpg ask on the terminal's own lines, `Enter passphrase:`, instead of through `pinentry`, and erase the line once you press Enter. A passphrase given this way is not cached:

```console runnable
$ gpg --pinentry-mode loopback -d order.txt.gpg
gpg: AES256.CFB encrypted data
gpg: encrypted with 1 passphrase
the order total:pay 100 to amira
```

**`-o FILE`** writes the output to a file instead, and **`-a`**, `--armor`, writes the encrypted file as text, for an email or a web form:

```console runnable
$ gpg --pinentry-mode loopback -a -o order.asc -c order.txt; head -n 3 order.asc
-----BEGIN PGP MESSAGE-----

jA0ECQMKI4Pfr+jh6HT/0lsBjW064kZx/f58f474oRRkgRYA6LwTuHHCfUMnu0QD
```

## In a script

A script has no one to type a passphrase, and often no terminal: there, `pinentry` cannot draw its box, and gpg fails with `Inappropriate ioctl for device`. A script gives the passphrase in a file only its owner can read, with three options together: **`--batch`**, never ask anything; **`--pinentry-mode loopback`**, take the passphrase from gpg, not from `pinentry`; and **`--passphrase-file FILE`**, its first line is the passphrase:

```console runnable
$ printf 'correct-horse-battery-7\n' > pass.txt; chmod 600 pass.txt
$ gpg --batch --pinentry-mode loopback --passphrase-file pass.txt -o report.gpg -c order.txt
$ gpg --batch --pinentry-mode loopback --passphrase-file pass.txt -o report.txt -d report.gpg; cmp order.txt report.txt && echo same
gpg: AES256.CFB encrypted data
gpg: encrypted with 1 passphrase
same
```

`--passphrase-fd N` reads it from a file descriptor, `0` for standard input. `--passphrase WORD` takes it on the command line, where every user sees it in `ps` and your history keeps it: *Randomness and secrets* shows both.

## What is in the file

**`gpg --list-packets`** decrypts a file and prints its structure instead of its contents. An OpenPGP file is a series of **packets**:

```console runnable
$ gpg --batch --pinentry-mode loopback --passphrase-file pass.txt --list-packets report.gpg
gpg: AES256.CFB encrypted data
gpg: encrypted with 1 passphrase
# off=0 ctb=8c tag=3 hlen=2 plen=13
:symkey enc packet: version 4, cipher 9, aead 0, s2k 3, hash 10
	salt 888C072117393D51, count 65011712 (255)
# off=15 ctb=d2 tag=18 hlen=2 plen=91 new-ctb
:encrypted data packet:
	length: 91
	mdc_method: 2
# off=36 ctb=a3 tag=8 hlen=1 plen=0 indeterminate
:compressed packet: algo=1
# off=38 ctb=ac tag=11 hlen=2 plen=48
:literal data packet:
	mode b (62), created 1793303534, name="order.txt",
	raw data: 33 bytes
```

- `symkey enc packet`: how to make the key from the passphrase. `cipher 9` is AES256, `s2k 3` is the KDF OpenPGP calls *iterated and salted* string-to-key, and `hash 10` is SHA-512. The salt is 8 random bytes, and `count 65011712` is the number of bytes the KDF hashes, the passphrase and salt over and over: 65 MB of SHA-512 for every guess.
- `encrypted data packet`: everything after it is encrypted. `mdc_method: 2` is a **modification detection code**, a SHA-1 hash of the plaintext encrypted with it, which gpg checks when it decrypts.
- `compressed packet: algo=1`: gpg compresses before it encrypts, here with ZIP.
- `literal data packet`: the file itself, 33 bytes, with its **name** and the time it was encrypted, `created` in seconds since 1970. The name travels inside: renaming `report.gpg` does not hide that it was `order.txt`. Nor does encryption hide the size; `report.gpg` is a little larger than what it holds.

A wrong passphrase gives the wrong key, and gpg says so with status 2:

```console runnable
$ printf 'guess\n' > wrong.txt; gpg --batch --pinentry-mode loopback --passphrase-file wrong.txt -d report.gpg; echo "status $?"
gpg: AES256.CFB encrypted data
gpg: encrypted with 1 passphrase
gpg: decryption failed: Bad session key
status 2
```

## gpg notices a changed file

Change one byte of `report.gpg`, as a damaged disk or someone with access would. **`perl`** is on every Ubuntu system, and `perl -0777 -pi -e '…'` edits a file in place, the whole file as one string: `substr($_, N, 1) ^= chr(8)` flips one bit of the byte at offset N. `stat -c %s` prints a file's size, so this flips a byte 10 from the end:

```console runnable
$ cp report.gpg changed.gpg; n=$(stat -c %s changed.gpg); perl -0777 -pi -e "substr(\$_, $n - 10, 1) ^= chr(8)" changed.gpg; cmp report.gpg changed.gpg
report.gpg changed.gpg differ: byte 99, line 2
$ gpg --batch --pinentry-mode loopback --passphrase-file pass.txt -o changed.txt -d changed.gpg; echo "status $?"; cat changed.txt
gpg: AES256.CFB encrypted data
gpg: encrypted with 1 passphrase
gpg: WARNING: encrypted message has been manipulated!
status 2
the order total:pay 100 to amira
```

The modification detection code did not match: `encrypted message has been manipulated!`, and status 2. But `changed.txt` was written, and reads as it should: the byte was in the code itself. gpg writes the plaintext as it decrypts and knows only at the end whether the file was changed. So a script checks gpg's status, and throws the output away when it is not 0.

## openssl enc

**`openssl enc`** encrypts with a cipher named on its command line, here AES with a 256-bit key in **CBC** mode, the usual one. **`-pass`** says where the passphrase is, here `file:` and a path; `-in` and `-out` are the files:

```console runnable
$ openssl enc -aes-256-cbc -pass file:pass.txt -in order.txt -out order.enc; echo "status $?"
*** WARNING : deprecated key derivation used.
Using -iter or -pbkdf2 would be better.
status 0
```

It worked, with a warning: without options, `openssl enc` derives the key the way OpenSSL did in the 1990s, one SHA-256 hash of the passphrase and salt. A guess costs one hash, and a graphics card makes billions a second. **`-pbkdf2`** uses PBKDF2, the standard iterated KDF, and **`-iter N`** sets how many rounds; 10 000 without it, 600 000 is what OWASP recommends today:

```console runnable
$ openssl enc -aes-256-cbc -pbkdf2 -iter 600000 -pass file:pass.txt -in order.txt -out order.enc; ls -l order.enc; head -c 16 order.enc | od -c
-rw-r--r-- 1 learner learner 64 Oct 29 19:52 order.enc
0000000   S   a   l   t   e   d   _   _ 021 207   u   X   w  \f 032 353
0000020
```

The file begins with `Salted__` and the 8 bytes of the salt, and the rest is 48 bytes: CBC encrypts blocks of 16 bytes, and pads the last one. That is all `openssl enc` stores. The cipher, `-pbkdf2` and the iteration count are not in the file, so decrypting, **`-d`**, has to say them again:

```console runnable
$ openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 -pass file:pass.txt -in order.enc
the order total:pay 100 to amira
```

Each round has a cost, and so has each guess. `time` measures a whole command; `-out /dev/null` throws the result away:

```console runnable
$ time openssl enc -aes-256-cbc -pbkdf2 -iter 600000 -pass file:pass.txt -in order.txt -out /dev/null

real	0m0.133s
user	0m0.133s
sys	0m0.000s
```

`real` is the time on the clock: 0.133 s for one passphrase. Someone guessing with the same machine tries about 7 passphrases a second, where the old derivation let them try millions.

Forget one option, and the key is another key:

```console runnable
$ openssl enc -d -aes-256-cbc -pass file:pass.txt -in order.enc -out wrong-kdf.txt; echo "status $?"; ls -l wrong-kdf.txt
*** WARNING : deprecated key derivation used.
Using -iter or -pbkdf2 would be better.
bad decrypt
E0BC868BFFFF0000:error:1C800064:Provider routines:ossl_cipher_unpadblock:bad decrypt:../providers/implementations/ciphers/ciphercommon_block.c:107:
status 1
-rw-r--r-- 1 learner learner 32 Oct 29 19:52 wrong-kdf.txt
```

`bad decrypt` is the padding of the last block, which came out wrong. `openssl` stops with status 1, but `wrong-kdf.txt` has been written, with 32 bytes of noise. **`-a`** writes and reads base64 text, as gpg's `-a` does.

## openssl enc does not notice

CBC has no check of its own. Flip a bit of the encrypted file, and decryption garbles one block and flips the same bit in the next; nothing tells you. An attacker who knows the format can aim. The second block of `order.txt` is `pay 100 to amira`, and its fifth byte is `1`. In the file, that block's bits pass through the 16 bytes before it, offsets 16 to 31 after the header, so the attacker flips offset 16 + 4 = 20. `1` is 0x31 and `9` is 0x39: they differ by 8.

```console runnable
$ cp order.enc changed.enc; perl -0777 -pi -e 'substr($_, 20, 1) ^= chr(8)' changed.enc
$ openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 -pass file:pass.txt -in changed.enc | cat -v; echo "status ${PIPESTATUS[0]}"
M-m^]M-^^M6M-TM-)^VxNM-&-M-KM-^F^CM-&pay 900 to amira
status 0
```

**`cat -v`** shows the garbled bytes as `^X` and `M-x` instead of sending them to the terminal; `${PIPESTATUS[0]}` is the status of the first command in the pipe. The first block is noise, the second says `pay 900`, and `openssl` says nothing: status 0. Without the key, the attacker changed the amount.

Ciphers that check their own output exist, AES in **GCM** mode for one, but `openssl enc` does not support them:

```console runnable
$ openssl enc -aes-256-gcm -pbkdf2 -pass file:pass.txt -in order.txt -out order.gcm; echo "status $?"
enc: AEAD ciphers not supported
enc: Use -help for summary.
status 1
```

So for a file, `gpg -c` is the safer choice: its KDF and its parameters are in the file, and it notices a change. `openssl enc` is for the system that already uses it, with `-pbkdf2`, a high `-iter`, and a hash or a signature beside the file to catch a change.

## Mistakes

- **`openssl enc` without `-pbkdf2`.** A guess costs one hash. The `deprecated key derivation` warning means exactly that.
- **Decrypting with other options than the encryption.** `openssl enc` stores none of them: `bad decrypt`, status 1, and a file of noise.
- **Using what gpg wrote when its status is not 0.** `manipulated!` still leaves the output on disk. Check the status, and remove the file.
- **`gpg -c` in a script, or over `ssh` without a terminal.** `Inappropriate ioctl for device` and `Operation cancelled`: give `--batch --pinentry-mode loopback --passphrase-file`.
- **`gpg -o FILE` over a file that exists, with `--batch`.** gpg will not ask, and will not overwrite: `handle plaintext failed: General error`. **`--yes`** says yes to overwriting.
- **Leaving the session after decrypting.** The agent hands the passphrase to anyone at your session for up to 10 minutes, or 2 hours if it keeps being used. Reload it.
- **Leaving the plaintext beside the encrypted file.** `rm` takes the name, not always the bytes: *Randomness and secrets*.

## Check yourself

```quiz
id: se-kdf
question: "Why does a passphrase go through a slow key derivation function, with a salt?"
options:
  - text: "So each guess at the passphrase costs a full run of the KDF, and no table of keys works for every file"
    correct: true
  - "So the key is shorter than the passphrase"
  - "So the encrypted file is smaller"
  - "So a wrong passphrase decrypts to noise instead of failing"
explain: "An attacker guesses on their own machine, at the speed the KDF allows. The salt makes every file's keys different, so nothing can be computed once for all files."
```

```quiz
id: se-cache
question: "You decrypted `notes.gpg` with your passphrase a minute ago. A colleague at your desk runs `gpg -d notes.gpg`, and it decrypts without asking. Why?"
options:
  - text: "gpg-agent cached the passphrase, and gives it to any gpg in the session until the cache expires"
    correct: true
  - "gpg -d never asks for a passphrase"
  - "The file was not encrypted"
  - "The passphrase is stored in `notes.gpg`"
explain: "The agent keeps a passphrase 600 s after its last use by default. `gpgconf --reload gpg-agent` makes it forget at once."
```

```quiz
id: se-manipulated
question: "A backup script runs `gpg --batch --pinentry-mode loopback --passphrase-file key -o db.sql -d db.sql.gpg`. gpg prints `WARNING: encrypted message has been manipulated!`. What about `db.sql`?"
options:
  - text: "It was written, and must not be used: gpg's status is 2, and the script should remove the file"
    correct: true
  - "gpg did not write it"
  - "It is the original, as gpg repaired the change"
  - "It is empty"
explain: "gpg writes as it decrypts, and checks the modification detection code at the end. The status is the verdict."
```

```quiz
id: se-cbc
question: "Someone flips one bit of a file encrypted with `openssl enc -aes-256-cbc -pbkdf2`. What does `openssl enc -d` do?"
options:
  - text: "Decrypts it with status 0: one block is noise, and one bit of the next block is flipped"
    correct: true
  - "Refuses it with `bad decrypt`"
  - "Prints that the message was manipulated"
  - "Decrypts it exactly as it was, as CBC corrects one bit"
explain: "CBC has no check of its own, and `openssl enc` cannot use one that has. Only a change that breaks the last block's padding gives `bad decrypt`."
```

```quiz
id: se-openssl-params
question: "A file was encrypted with `openssl enc -aes-256-cbc -pbkdf2 -iter 600000 -pass file:key`. What must the decryption repeat?"
options:
  - text: "The cipher, `-pbkdf2` and `-iter 600000`, with `-d` and the same passphrase"
    correct: true
  - "Only the passphrase: the rest is in the file"
  - "The salt, given with `-S`"
  - "Nothing: `-d` reads the options from the header"
explain: "The file holds `Salted__` and the salt, and nothing else about how it was made."
```

```command
id: se-batch-cmd
question: "In a script, decrypt `nightly.tar.gpg` to `nightly.tar`, with the passphrase in `/etc/backup/pass`."
accept:
  - "gpg --batch --pinentry-mode loopback --passphrase-file /etc/backup/pass -o nightly.tar -d nightly.tar.gpg"
pattern: '^gpg(?=.* --batch( |$))(?=.* --pinentry-mode[= ]loopback( |$))(?=.* --passphrase-file[= ]/etc/backup/pass( |$))(?=.* (-o ?|--output[= ])nightly\.tar( |$))(?=.* (-d|--decrypt)( |$))( --batch| --pinentry-mode[= ]loopback| --passphrase-file[= ]/etc/backup/pass| (-o ?|--output[= ])nightly\.tar| -d| --decrypt| --yes)+ nightly\.tar\.gpg$'
explain: "`--batch` never asks, `--pinentry-mode loopback` takes the passphrase from gpg rather than `pinentry`, `--passphrase-file` reads it, and `-o` names the output."
```

## Practice

```task
id: se-inbox
title: Only what was not changed
goal: |
  `~/lab/cryptography/symmetric-encryption/inbox` holds three files encrypted with `gpg -c`: `invoices.csv.gpg`, `payroll.csv.gpg` and `notes.txt.gpg`. Their passphrase is in `~/lab/cryptography/symmetric-encryption/inbox.pass`. One of them was changed after it was encrypted. Decrypt the other two in `inbox`, each to its name without `.gpg`, and leave no decrypted file for the changed one.
setup: |
  d=/home/learner/lab/cryptography/symmetric-encryption
  mkdir -p $d && cd $d && rm -rf inbox inbox.pass && mkdir inbox && cd inbox
  printf 'tram-signal-orbit-77\n' > ../inbox.pass && chmod 600 ../inbox.pass
  seq -f 'invoice-%g,100' 1 40 > invoices.csv; seq -f 'staff-%g,2500' 1 12 > payroll.csv; printf 'meeting at ten\n' > notes.txt
  for f in invoices.csv payroll.csv notes.txt; do gpg --batch --pinentry-mode loopback --passphrase-file ../inbox.pass -c $f 2>/dev/null && rm $f; done
  n=$(stat -c %s payroll.csv.gpg); perl -0777 -pi -e "substr(\$_, $n - 10, 1) ^= chr(8)" payroll.csv.gpg
hints:
  - '`gpg --batch --pinentry-mode loopback --passphrase-file ../inbox.pass -o invoices.csv -d invoices.csv.gpg`, run in `inbox`, decrypts one.'
  - 'The changed one decrypts too, and looks right. gpg says `manipulated!`, and its status is 2.'
  - 'Remove the output of the one whose status was not 0: `|| rm -f FILE` after the gpg runs only if it failed.'
checks:
  - name: invoices.csv and notes.txt are decrypted
    run: |
      cd /home/learner/lab/cryptography/symmetric-encryption/inbox && a=$(seq -f 'invoice-%g,100' 1 40 | cmp -s - invoices.csv && echo ok); b=$(printf 'meeting at ten\n' | cmp -s - notes.txt && echo ok); echo "invoices ${a:-wrong} notes ${b:-wrong}"
    expect: invoices ok notes ok
  - name: there is no payroll.csv
    run: |
      if [ -e /home/learner/lab/cryptography/symmetric-encryption/inbox/payroll.csv ]; then echo "payroll.csv is there"; else echo "no payroll.csv"; fi
    expect: no payroll.csv
solution: |
  cd ~/lab/cryptography/symmetric-encryption/inbox && for f in invoices.csv payroll.csv notes.txt; do gpg --batch --pinentry-mode loopback --passphrase-file ../inbox.pass -o $f -d $f.gpg || rm -f $f; done
```

```task
id: se-job
title: Encrypt for the nightly job
goal: |
  A nightly job reads `~/lab/cryptography/symmetric-encryption/job/report.enc` with

  `openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 -pass file:/home/learner/lab/cryptography/symmetric-encryption/job/job.key -in report.enc`

  run in that folder. Encrypt `report.txt`, in the same folder, into `report.enc`, so that the job reads back exactly `report.txt`.
setup: |
  d=/home/learner/lab/cryptography/symmetric-encryption
  mkdir -p $d && cd $d && rm -rf job && mkdir job && cd job
  printf 'lamp-quiet-harbor-19\n' > job.key && chmod 600 job.key
  seq -f 'sales,%g,1200' 1 30 > report.txt
hints:
  - 'The encryption takes the same options as the job, without `-d`, and with `-out report.enc`.'
  - '`openssl enc` stores none of the options in the file: `-pbkdf2` and `-iter 600000` must both be given.'
checks:
  - name: the job reads report.txt back
    run: |
      cd /home/learner/lab/cryptography/symmetric-encryption/job && if [ ! -f report.enc ]; then echo "no report.enc"; elif openssl enc -d -aes-256-cbc -pbkdf2 -iter 600000 -pass file:/home/learner/lab/cryptography/symmetric-encryption/job/job.key -in report.enc 2>/dev/null | cmp -s - report.txt; then echo "the job reads it"; else echo "the job cannot read it"; fi
    expect: the job reads it
solution: |
  cd ~/lab/cryptography/symmetric-encryption/job && openssl enc -aes-256-cbc -pbkdf2 -iter 600000 -pass file:job.key -in report.txt -out report.enc
```

```task
id: se-upgrade
title: Off the old key derivation
goal: |
  `~/lab/cryptography/symmetric-encryption/codes/backup-codes.enc` was encrypted with `openssl enc -aes-256-cbc` and its old key derivation, with the passphrase in `codes.pass` beside it. Replace it with `backup-codes.gpg`, the same contents encrypted with `gpg -c` and the same passphrase. When you are done, the folder holds `codes.pass` and `backup-codes.gpg`, and no plaintext copy.
setup: |
  d=/home/learner/lab/cryptography/symmetric-encryption
  mkdir -p $d && cd $d && rm -rf codes && mkdir codes && cd codes
  printf 'wheel-copper-meadow-42\n' > codes.pass && chmod 600 codes.pass
  seq -f 'recovery-%g' 101 110 | openssl enc -aes-256-cbc -pass file:codes.pass -out backup-codes.enc 2>/dev/null
hints:
  - 'Decrypt it with the options it was made with: `-d -aes-256-cbc` and the passphrase file, and no `-pbkdf2`.'
  - '`gpg --batch --pinentry-mode loopback --passphrase-file codes.pass -c FILE` writes `FILE.gpg`.'
  - 'Then remove the plaintext and the old file.'
checks:
  - name: backup-codes.gpg holds the codes, with the same passphrase
    run: |
      cd /home/learner/lab/cryptography/symmetric-encryption/codes && if [ ! -f backup-codes.gpg ]; then echo "no backup-codes.gpg"; elif d=$(gpg --batch --pinentry-mode loopback --passphrase-file codes.pass -d backup-codes.gpg 2>/dev/null) && [ "$d" = "$(seq -f 'recovery-%g' 101 110)" ]; then echo "the codes"; else echo "not the codes"; fi
    expect: the codes
  - name: the folder holds only codes.pass and backup-codes.gpg
    run: |
      ls -A /home/learner/lab/cryptography/symmetric-encryption/codes
    expect: |
      backup-codes.gpg
      codes.pass
solution: |
  cd ~/lab/cryptography/symmetric-encryption/codes && openssl enc -d -aes-256-cbc -pass file:codes.pass -in backup-codes.enc -out backup-codes && gpg --batch --pinentry-mode loopback --passphrase-file codes.pass -c backup-codes && rm backup-codes backup-codes.enc
```
