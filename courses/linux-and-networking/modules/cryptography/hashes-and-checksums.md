---
id: hashes-and-checksums
title: "Hashes and checksums"
summary: "Tell whether a file is the one you meant to get: hash it with sha256sum, sha512sum and b2sum, know which hashes no longer stand against an attacker, write and check a checksum file with -c, and check a download against a checksum file its publisher signed, with gpgv."
minutes: 40
objectives:
  - Say what a cryptographic hash gives, and why one changed byte changes all of it
  - Hash files with `sha256sum`, `sha512sum` and `b2sum`, and say why MD5 and SHA-1 no longer protect against an attacker
  - Write a checksum file, and check files against it with `-c`, `--quiet`, `--status` and `--ignore-missing`
  - Check a download against a signed checksum file with `gpgv`, and say why the checksum alone is not enough
sources:
  - title: "sha2 utilities: sha256sum(1)"
    url: https://man7.org/linux/man-pages/man1/sha256sum.1.html
  - title: "b2sum(1)"
    url: https://man7.org/linux/man-pages/man1/b2sum.1.html
  - title: "cksum(1)"
    url: https://man7.org/linux/man-pages/man1/cksum.1.html
  - title: "gpgv(1)"
    url: https://manpages.debian.org/unstable/gpgv/gpgv.1.en.html
resources:
  - title: "Ubuntu: How to verify your Ubuntu download"
    url: https://ubuntu.com/tutorials/how-to-verify-ubuntu
    kind: guide
    note: "The same two checks on a real ISO: the signature of SHA256SUMS with Ubuntu's key, then the ISO against SHA256SUMS."
  - title: "The first collision for full SHA-1"
    url: https://eprint.iacr.org/2017/190
    kind: reference
    note: "The SHAttered paper: two different PDF files with the same SHA-1 hash, made in 2017, and what it took."
---

## What a hash gives

A **hash function** reads any amount of data and returns a short number of a fixed size, its **hash** or **digest**. A cryptographic hash adds three promises:

- the same data always gives the same hash;
- a change of one bit gives a hash that looks unrelated to the first;
- no one can find two different files with the same hash, or a file that has a hash given in advance.

So a hash stands for a file: two files with the same SHA-256 hash are the same file, and a file whose hash is not the one written down is not the file that was meant. It works in the node, as learner:

```console runnable
$ mkdir -p ~/lab/cryptography/hashes-and-checksums; cd ~/lab/cryptography/hashes-and-checksums
```

## sha256sum

**`sha256sum`** prints the SHA-256 hash of each file, in hexadecimal, then two spaces and the file's name:

```console runnable
$ printf 'pay 100 to amira\n' > order.txt; sha256sum order.txt
161237edc3c45ad6e0147ca5a508b61ebef911a9a512493cd22d488b1469e904  order.txt
```

Change one character, the `1` to a `9`, and hash it again, this time from standard input, which `sha256sum` names `-`. Then hash a copy of the first file:

```console runnable
$ printf 'pay 900 to amira\n' | sha256sum; cp order.txt copy.txt; sha256sum order.txt copy.txt
91f3c78c219f4137756aee2f3883a2a9cd61274fb9dc8ec8c821f052ffb08dd2  -
161237edc3c45ad6e0147ca5a508b61ebef911a9a512493cd22d488b1469e904  order.txt
161237edc3c45ad6e0147ca5a508b61ebef911a9a512493cd22d488b1469e904  copy.txt
```

The second hash, `91f3…`, has nothing in common with the first, `1612…`, though the text differs in one character. The copy has the first file's hash: a hash depends only on the bytes, not on the name, the date or the place.

The size is fixed, whatever the input: 64 hex digits for 17 bytes, and 64 for a file of two million lines:

```console runnable
$ seq 1 2000000 > big.txt; ls -lh big.txt; sha256sum big.txt
-rw-r--r-- 1 learner learner 15M Oct 29 19:24 big.txt
d2d7c0abc3eb76d91b0b5a2702e92a9f2908269c9c1b3604bdfe2521c71d6274  big.txt
```

## The family

Each hash has its program. A loop prints the length of each one's hash for the same file; `${d%% *}` keeps what comes before the first space, the hash, and `${#d}` is its length:

```console runnable
$ for c in md5sum sha1sum sha224sum sha256sum sha384sum sha512sum b2sum; do d=$($c order.txt); d=${d%% *}; echo "$c: ${#d} hex digits, $(( ${#d} * 4 )) bits"; done
md5sum: 32 hex digits, 128 bits
sha1sum: 40 hex digits, 160 bits
sha224sum: 56 hex digits, 224 bits
sha256sum: 64 hex digits, 256 bits
sha384sum: 96 hex digits, 384 bits
sha512sum: 128 hex digits, 512 bits
b2sum: 128 hex digits, 512 bits
```

A hex digit is 4 bits, so the length in bits is four times the digits; the number in each name is the hash's length in bits.

- **`md5sum`**, MD5, 128 bits, from 1992. Collisions, two different files with the same hash, have been made on a laptop in seconds since 2004.
- **`sha1sum`**, SHA-1, 160 bits. The first collision was made in 2017, *SHAttered*, and they have got cheaper since. Git used SHA-1 for its object names, and is moving to SHA-256.
- **`sha224sum`**, **`sha256sum`**, **`sha384sum`** and **`sha512sum`**: the SHA-2 family, from 2001, with no known attack. SHA-256 is the usual choice; SHA-224 and SHA-384 are SHA-256 and SHA-512 cut short.
- **`b2sum`**: BLAKE2b, 512 bits by default, as strong as SHA-2 and faster in software. **`-l BITS`** gives a shorter hash.

MD5 and SHA-1 still catch a file that a disk or a network damaged by accident, which never makes a collision on purpose. Against someone who makes the file, only SHA-2 and BLAKE2 count.

```console runnable
$ sha512sum order.txt; b2sum -l 256 order.txt
e2c8e4c2f6c678c7daaf10f29365ad4746432a2c65eb55edfbe459ecf538cc5474b6ed367e0805b9911c86c6914b80d54759e62235ac6ebb0f61f489cc0dede2  order.txt
07657682eb74a90593009f00ee74e8d4731f899a2ba167b3884720caa5dfc7f8  order.txt
```

## cksum and sum

**`cksum`** prints a CRC, a 32-bit check against accidents, and the size in bytes. coreutils 9 taught it every hash above: **`-a ALGORITHM`** picks one, and prints it in the **tagged** form, the algorithm's name, the file in brackets and the hash after `=`. **`--untagged`** gives the form `sha256sum` prints:

```console runnable
$ cksum order.txt; cksum -a sha256 order.txt; cksum -a sha256 --untagged order.txt
120771783 17 order.txt
SHA256 (order.txt) = 161237edc3c45ad6e0147ca5a508b61ebef911a9a512493cd22d488b1469e904
161237edc3c45ad6e0147ca5a508b61ebef911a9a512493cd22d488b1469e904  order.txt
```

`120771783` is the CRC and `17` the bytes of `pay 100 to amira` and its newline. The tagged line holds the same SHA-256 hash `sha256sum` printed. **`sum`** is older still: a 16-bit checksum and the size in 1 KiB blocks, from the first Unix. Both are there for old scripts and old checksum files; neither stands against an attacker.

## A checksum file

A publisher who ships several files lists their hashes in one file, by convention `SHA256SUMS`. Make a release of three files and its list:

```console runnable
$ mkdir release; cd release; seq 1 1000 > app-1.4.tar; seq 1 2000 > docs-1.4.tar; printf 'install notes\n' > README
$ sha256sum app-1.4.tar docs-1.4.tar README > SHA256SUMS; cat SHA256SUMS
67d4ff71d43921d5739f387da09746f405e425b07d727e4c69d029461d1f051f  app-1.4.tar
6251e5743b6fd6a7d606130bdf7c15077ce85ebd3a0fdee284d15a46df199e38  docs-1.4.tar
500a2792ea3bc0ba61c6fa88a1bdf7fd975fe25a0b53b1cc7fda7d5b85244926  README
```

**`sha256sum -c FILE`**, or `--check`, reads the list, hashes each file it names, and prints `OK` or `FAILED` for each:

```console runnable
$ sha256sum -c SHA256SUMS; echo "status $?"
app-1.4.tar: OK
docs-1.4.tar: OK
README: OK
status 0
```

Change one file, as a damaged download would:

```console runnable
$ echo extra >> app-1.4.tar; sha256sum -c SHA256SUMS; echo "status $?"
app-1.4.tar: FAILED
docs-1.4.tar: OK
README: OK
sha256sum: WARNING: 1 computed checksum did NOT match
status 1
```

The file that changed is `FAILED`, the warning on standard error counts the failures, and the exit status is 1. Put its bytes back as they were and it is `OK` again: the hash is of the bytes, and the same bytes give the same hash.

```console runnable
$ seq 1 1000 > app-1.4.tar; sha256sum -c SHA256SUMS; echo "status $?"
app-1.4.tar: OK
docs-1.4.tar: OK
README: OK
status 0
```

Scripts want less output:

- **`--quiet`** prints only the files that fail;
- **`--status`** prints nothing, and the exit status says it all: 0 when every file matches.

```console runnable
$ sha256sum -c --quiet SHA256SUMS; sha256sum -c --status SHA256SUMS; echo "status $?"
status 0
```

Neither printed a line: every file matched, and `status 0` is the second one's verdict.

A download often takes one file of the many a list names. The others are missing, and each missing file is a failure, unless **`--ignore-missing`** skips them:

```console runnable
$ mkdir ../partial; cp README SHA256SUMS ../partial; cd ../partial
$ sha256sum -c SHA256SUMS; echo "status $?"
sha256sum: app-1.4.tar: No such file or directory
app-1.4.tar: FAILED open or read
sha256sum: docs-1.4.tar: No such file or directory
docs-1.4.tar: FAILED open or read
README: OK
sha256sum: WARNING: 2 listed files could not be read
status 1
$ sha256sum -c --ignore-missing SHA256SUMS; echo "status $?"
README: OK
status 0
```

A missing file says `FAILED open or read`, after the error from opening it; a file that is there but differs says `FAILED` alone. `--ignore-missing` drops the first kind and keeps the second.

**`--tag`** writes the tagged form instead, the one `cksum -a` writes, and `-c` reads both:

```console runnable
$ cd ../release; sha256sum --tag README | tee README.sha256; sha256sum -c README.sha256
SHA256 (README) = 500a2792ea3bc0ba61c6fa88a1bdf7fd975fe25a0b53b1cc7fda7d5b85244926
README: OK
```

## Why a checksum alone is not enough

A checksum file stops accidents. It does not stop an attacker: whoever can replace `app-1.4.tar` on a mirror can replace `SHA256SUMS` beside it, with the hash of their file. Then `-c` says `OK`.

So publishers **sign** the checksum file. They keep a private key, and publish the public key that goes with it, on their website, in the distribution's keyring, in a printed book: anywhere but beside the download. A signature made with the private key checks only with that public key, and only for those bytes. *Public-key cryptography* shows how; here, the two sides.

The publisher's side first, played in a folder of its own. A GnuPG home of its own, with mode 700 as GnuPG wants, a key, and the signature of `SHA256SUMS`; *GPG keys* explains each option:

```console runnable
$ mkdir -m 700 ../publisher; cd ../publisher
$ gpg --homedir . --batch --passphrase '' --quick-gen-key 'Example Releases <releases@example.org>' ed25519 sign 1y
gpg: keybox '/home/learner/lab/cryptography/hashes-and-checksums/publisher/pubring.kbx' created
gpg: /home/learner/lab/cryptography/hashes-and-checksums/publisher/trustdb.gpg: trustdb created
gpg: directory '/home/learner/lab/cryptography/hashes-and-checksums/publisher/openpgp-revocs.d' created
gpg: revocation certificate stored as '/home/learner/lab/cryptography/hashes-and-checksums/publisher/openpgp-revocs.d/8B4EE34ACAE69C6EDD524768A47DD3D45E5CCC3E.rev'
$ gpg --homedir . --detach-sign -o SHA256SUMS.gpg ../release/SHA256SUMS; gpg --homedir . --export -o release-key.gpg; ls -l SHA256SUMS.gpg release-key.gpg
-rw-r--r-- 1 learner learner 119 Oct 29 19:24 SHA256SUMS.gpg
-rw-r--r-- 1 learner learner 246 Oct 29 19:24 release-key.gpg
```

`gpg` created its files in the new home: `pubring.kbx` holds the keys, `trustdb.gpg` the trust settings, and `openpgp-revocs.d` a certificate that withdraws the key if its private half is lost or stolen. The key's **fingerprint**, `8B4E…CC3E`, names the certificate; it is a hash of the public key, and it is how anyone tells this key from any other.

`SHA256SUMS.gpg` is a **detached signature**: the signature alone, 119 bytes, in a file beside the one it signs. `release-key.gpg` is the public key, 246 bytes, which the publisher puts on their website.

Now your side. **`gpgv`** checks a signature, and nothing else: it makes no keys and keeps no trust settings. It trusts every key in the keyring it is given with **`--keyring`**, so that keyring must hold only the keys you chose to trust. A name without a slash is looked for in `~/.gnupg`, so a file here is `./release-key.gpg`:

```console runnable
$ cd ../release; cp ../publisher/SHA256SUMS.gpg ../publisher/release-key.gpg .
$ gpgv --keyring ./release-key.gpg SHA256SUMS.gpg SHA256SUMS; echo "status $?"
gpgv: Signature made Thu Oct 29 19:24:41 2026 UTC
gpgv:                using EDDSA key 8B4EE34ACAE69C6EDD524768A47DD3D45E5CCC3E
gpgv: Good signature from "Example Releases <releases@example.org>"
status 0
```

Three lines: when the signature was made; the key that made it, by its fingerprint; and the verdict, with the name the key carries. `EDDSA` is the family of the Ed25519 key. The status is 0 for a good signature.

The same attacker as before replaces the file and the list. `sha256sum -c` is fooled, the signature is not:

```console runnable
$ echo trojan >> app-1.4.tar; sha256sum app-1.4.tar docs-1.4.tar README > SHA256SUMS
$ sha256sum -c SHA256SUMS; gpgv --keyring ./release-key.gpg SHA256SUMS.gpg SHA256SUMS; echo "status $?"
app-1.4.tar: OK
docs-1.4.tar: OK
README: OK
gpgv: Signature made Thu Oct 29 19:24:41 2026 UTC
gpgv:                using EDDSA key 8B4EE34ACAE69C6EDD524768A47DD3D45E5CCC3E
gpgv: BAD signature from "Example Releases <releases@example.org>"
status 1
```

The signature covers the list's bytes, and the new list is not the one the key signed: `BAD signature`, status 1. So the order is: the signature of the list first, then the files against the list, and the second only if the first is good. With `&&`, a bad signature stops it there:

```console runnable
$ gpgv --keyring ./release-key.gpg SHA256SUMS.gpg SHA256SUMS && sha256sum -c SHA256SUMS
gpgv: Signature made Thu Oct 29 19:24:41 2026 UTC
gpgv:                using EDDSA key 8B4EE34ACAE69C6EDD524768A47DD3D45E5CCC3E
gpgv: BAD signature from "Example Releases <releases@example.org>"
```

`sha256sum -c` never ran, and the forged `app-1.4.tar` was never called `OK`.

The keyring must be in GnuPG's binary form. A key in its text form, `-----BEGIN PGP PUBLIC KEY BLOCK-----`, which is how most websites give it, is converted with **`gpg --dearmor`**, as *GPG keys* shows.

Your system already does all this. apt checks every repository the same way: each repository's `InRelease` file lists the hashes of its package lists and is signed, and apt checks the signature with the key the source names in `Signed-By:`, on Ubuntu `/usr/share/keyrings/ubuntu-archive-keyring.gpg`. **`gpg --show-keys`** prints a keyring's keys without importing them:

```console runnable
$ gpg --show-keys /usr/share/keyrings/ubuntu-archive-keyring.gpg
gpg: directory '/home/learner/.gnupg' created
gpg: keybox '/home/learner/.gnupg/pubring.kbx' created
gpg: /home/learner/.gnupg/trustdb.gpg: trustdb created
pub   rsa4096 2012-05-11 [SC]
      790BC7277767219C42C86F933B4FE6ACC0B21F32
uid                      Ubuntu Archive Automatic Signing Key (2012) <ftpmaster@ubuntu.com>

pub   rsa4096 2012-05-11 [SC]
      843938DF228D22F7B3742BC0D94AA3F0EFE21092
uid                      Ubuntu CD Image Automatic Signing Key (2012) <cdimage@ubuntu.com>

pub   rsa4096 2018-09-17 [SC]
      F6ECB3762474EDA9D21B7022871920D1991BC93C
uid                      Ubuntu Archive Automatic Signing Key (2018) <ftpmaster@ubuntu.com>
```

The `gpg: … created` lines are `gpg` making `~/.gnupg` the first time it runs; `gpgv` never does. Each key is a `pub` line, its type, size, date and uses (`[SC]`: sign and certify), the fingerprint under it, and the `uid`, its name. The archive keys sign apt's repositories; the CD Image key signs the `SHA256SUMS` of Ubuntu's ISO files.

Each key's fingerprint is the long hexadecimal line under it. A fingerprint is a hash of the public key, and the way to check a key you were given is to compare its fingerprint with one you got another way. The ISO of Ubuntu is checked the same way: `SHA256SUMS` and `SHA256SUMS.gpg` from the release's page, the signature with Ubuntu's key, then the ISO with `sha256sum -c --ignore-missing`.

## Mistakes

- **Checking the files against a list from the same place, and calling it safe.** It catches damage, not an attacker. Check the list's signature first.
- **`sha256sum * > SHA256SUMS` where an old list already is.** The shell expands `*` first, and it matches the old list; then it empties the file for the new one. The new list holds a hash of the list itself, wrong as soon as the list is written, and `-c` fails on it. List the files by name, or remove the old list first.
- **A list made in one folder, checked from another.** The names in it are the paths given to `sha256sum`. Run `-c` from the folder it was made in.
- **Trusting MD5 or SHA-1 because a site still publishes them.** They catch damage; they cannot tell an attacker's file from the right one.
- **`gpgv` with the key's text form.** `invalid packet (ctb=2d)`: `-` is the first character of `-----BEGIN`. Convert it with `gpg --dearmor`.
- **"Good signature" from a key you never checked.** Anyone can make a key with any name. The fingerprint must be one you got another way.

## Check yourself

```quiz
id: hc-onebit
question: "Two files differ in one byte. What can you say of their SHA-256 hashes?"
options:
  - text: "They differ, and look unrelated"
    correct: true
  - "They differ in one hex digit"
  - "They are the same, as the files are almost the same"
  - "They differ in length"
explain: "A cryptographic hash changes completely for a change of one bit, and its length is always the same: 64 hex digits for SHA-256."
```

```quiz
id: hc-md5
question: "A vendor publishes only MD5 sums. What do they protect against?"
options:
  - text: "A file damaged by accident, but not a file made by an attacker"
    correct: true
  - "Both, as the hash is 128 bits"
  - "Neither: MD5 cannot hash a large file"
  - "An attacker, but not damage"
explain: "MD5 collisions take seconds to make, so an attacker can make a file to match. Damage by accident never makes a collision, so MD5 still catches it."
```

```quiz
id: hc-signit
question: "Why sign `SHA256SUMS`, when it already holds every file's hash?"
options:
  - text: "Whoever can replace a file on the server can replace the list beside it"
    correct: true
  - "The signature makes the hashes longer"
  - "`sha256sum -c` refuses a list that is not signed"
  - "The signature compresses the list"
explain: "A list from the same place as the files proves only that they arrived as the server has them. The signature proves the list is the publisher's, if you have their public key from somewhere else."
```

```quiz
id: hc-missing
question: "You downloaded one ISO of the five that `SHA256SUMS` lists. How do you check it without four errors?"
options:
  - text: "`sha256sum -c --ignore-missing SHA256SUMS`"
    correct: true
  - "`sha256sum -c --quiet SHA256SUMS`"
  - "`sha256sum -c --status SHA256SUMS`"
  - "`sha256sum SHA256SUMS`"
explain: "`--ignore-missing` skips the files that are not there. `--quiet` still reports them as failed, and `--status` fails with them. `sha256sum SHA256SUMS` hashes the list itself."
```

```quiz
id: hc-gpgv
question: "What does `gpgv` trust?"
options:
  - text: "Every key in the keyring given to it, and nothing else"
    correct: true
  - "Keys you marked trusted in `gpg --edit-key`"
  - "Keys on a keyserver"
  - "Any key whose name matches the signer's"
explain: "`gpgv` has no trust settings. A good signature from any key in `--keyring` is good, so the keyring must hold only the keys you chose."
```

```command
id: hc-check-quiet
question: "Check the files listed in `SHA512SUMS`, printing only the ones that fail."
accept:
  - "sha512sum -c --quiet SHA512SUMS"
pattern: '^sha512sum (?=.*(-c|--check)\b)(?=.*--quiet\b)(?!.*--status)(-c|--check|--quiet| )+SHA512SUMS$'
explain: "`-c` reads the list and checks each file; `--quiet` leaves out the `OK` lines."
```

## Practice

```task
id: hc-bad
title: The damaged downloads
goal: |
  `~/lab/cryptography/hashes-and-checksums/downloads` holds files and the `SHA256SUMS` that lists them. Some of the files there were damaged on the way, and one the list names was never downloaded. Write the names of the files that are there but do not match the list into `~/lab/cryptography/hashes-and-checksums/bad.txt`, one a line, in alphabetical order.
setup: |
  d=/home/learner/lab/cryptography/hashes-and-checksums
  mkdir -p $d && cd $d && rm -rf downloads bad.txt && mkdir downloads && cd downloads
  for f in base-image.tar fonts.tar icons.tar kernel.tar notes.txt tools.tar; do echo "the file $f" > $f; done
  sha256sum base-image.tar fonts.tar icons.tar kernel.tar notes.txt tools.tar > SHA256SUMS
  echo damaged >> kernel.tar; echo damaged >> fonts.tar; rm notes.txt
hints:
  - '`sha256sum -c SHA256SUMS` prints a line for each file: `OK`, `FAILED`, or `FAILED open or read` for one that is not there.'
  - 'Keep the lines that end in `: FAILED`, and the name before the colon.'
checks:
  - name: the damaged files, and not the missing one
    run: |
      cat /home/learner/lab/cryptography/hashes-and-checksums/bad.txt
    expect: |
      fonts.tar
      kernel.tar
solution: |
  cd ~/lab/cryptography/hashes-and-checksums/downloads && sha256sum -c SHA256SUMS 2>/dev/null | grep ': FAILED$' | cut -d: -f1 | sort > ../bad.txt
```

```task
id: hc-sums
title: A list for the release
goal: |
  `~/lab/cryptography/hashes-and-checksums/v2` holds a release, and a `SHA512SUMS` from an earlier build that is out of date. Replace it with a `SHA512SUMS` that holds the SHA-512 hash of each of the release's four files, so that `sha512sum -c SHA512SUMS`, run in the folder, checks every one of them and fails none.
setup: |
  d=/home/learner/lab/cryptography/hashes-and-checksums
  mkdir -p $d && cd $d && rm -rf v2 && mkdir v2 && cd v2
  seq 1 400 > app-2.0.tar; printf 'version 1.9\n' > CHANGES; sha512sum app-2.0.tar CHANGES > SHA512SUMS
  seq 1 500 > app-2.0.tar; seq 1 900 > docs-2.0.tar; printf 'version 2.0\n' > CHANGES; printf 'install notes\n' > README
hints:
  - '`sha512sum * > SHA512SUMS` hashes the old `SHA512SUMS` too: `*` is expanded before the shell empties the file for the new list.'
  - 'Name the four files.'
checks:
  - name: sha512sum -c checks the four files, and each is OK
    run: |
      cd /home/learner/lab/cryptography/hashes-and-checksums/v2 && sha512sum -c SHA512SUMS 2>&1 | sed 's#^\./##' | sort
    expect: |
      CHANGES: OK
      README: OK
      app-2.0.tar: OK
      docs-2.0.tar: OK
solution: |
  cd ~/lab/cryptography/hashes-and-checksums/v2 && sha512sum app-2.0.tar docs-2.0.tar CHANGES README > SHA512SUMS
```

```task
id: hc-signed
title: The right mirror
goal: |
  Example Releases publish `app-2.0.tar` with a `SHA256SUMS` and its detached signature, `SHA256SUMS.gpg`. Three mirrors, `mirror-1`, `mirror-2` and `mirror-3` under `~/lab/cryptography/hashes-and-checksums/mirrors`, each have the three files, and only one has the release as Example Releases made it. Their public key is `release-key.gpg` in the same folder; its fingerprint, from their website, is `BA67 7290 4F4C C5C5 062B  9E0E FA5F 3CF9 62B8 DD6B`. Copy the genuine `app-2.0.tar` to `~/lab/cryptography/hashes-and-checksums/app-2.0.tar`.
setup: |
  d=/home/learner/lab/cryptography/hashes-and-checksums
  mkdir -p $d && cd $d && rm -rf mirrors app-2.0.tar && mkdir -p mirrors/mirror-1 mirrors/mirror-2 mirrors/mirror-3 && cd mirrors
  echo 'mDMEaVW5ABYJKwYBBAHaRw8BAQdAp5jwb8ZI1s0rIbf7h1pyFJvJyu6NGIyxy7rBOeeiVIy0J0V4YW1wbGUgUmVsZWFzZXMgPHJlbGVhc2VzQGV4YW1wbGUub3JnPoiQBBMWCgA4FiEEumdykE9MxcUGK54O+l88+WK43WsFAmlVuQACGwMFCwkIBwIGFQoJCAsCBBYCAwECHgECF4AACgkQ+l88+WK43WurLgEA+vHaLUA/l1f0jvDCcUtdZO3yPClkXGgAHO/4XKrlZpYA/3aFIGs3XmXnLkMblBYSdwnM345RkYoiKMUN0hiXkEwL' | base64 -d > release-key.gpg
  good='iHUEABYKAB0WIQS6Z3KQT0zFxQYrng76Xzz5YrjdawUCaVcKgAAKCRD6Xzz5YrjdaxXEAP4izxP9MBx7iCB149VrturbZNp9gmGBcTOHrNwkAnUdGAD/Z2FNAFiSFse6qUtNbcJ4dTtpX+PDll3oJM9tgwootgs='
  forged='iHUEABYKAB0WIQSHsxvfl2vcZYAwBH++pULTjBottQUCaVcKgAAKCRC+pULTjBottSSRAQCsBI/Fnk1n82hSdvER3GriKIIC88SCCVrtRko600Zl4gD+KDIyv17l7vPPnY1jBLq6No3jbUI0z2z859idmF17RQQ='
  { seq 1 3000; echo trojan; } > mirror-1/app-2.0.tar; echo "$forged" | base64 -d > mirror-1/SHA256SUMS.gpg
  seq 1 3000 > mirror-2/app-2.0.tar; echo "$good" | base64 -d > mirror-2/SHA256SUMS.gpg
  { seq 1 3000; echo trojan; } > mirror-3/app-2.0.tar; echo "$good" | base64 -d > mirror-3/SHA256SUMS.gpg
  for m in mirror-1 mirror-2 mirror-3; do (cd $m && sha256sum app-2.0.tar > SHA256SUMS); done
hints:
  - '`sha256sum -c` says `OK` on all three mirrors: whoever changed a file changed its list too.'
  - '`gpgv --keyring ./release-key.gpg mirror-1/SHA256SUMS.gpg mirror-1/SHA256SUMS`, run in `mirrors`, and the same for the others.'
  - '"No public key" means a key that is not in your keyring signed it; "BAD signature" means the list is not the one the key signed.'
checks:
  - name: app-2.0.tar is the release Example Releases signed
    run: |
      f=/home/learner/lab/cryptography/hashes-and-checksums/app-2.0.tar; if [ ! -f "$f" ]; then echo "no app-2.0.tar"; elif seq 1 3000 | cmp -s - "$f"; then echo "the genuine release"; else echo "not the genuine release"; fi
    expect: the genuine release
solution: |
  cd ~/lab/cryptography/hashes-and-checksums/mirrors && gpgv --keyring ./release-key.gpg mirror-2/SHA256SUMS.gpg mirror-2/SHA256SUMS && (cd mirror-2 && sha256sum -c SHA256SUMS) && cp mirror-2/app-2.0.tar ..
```
