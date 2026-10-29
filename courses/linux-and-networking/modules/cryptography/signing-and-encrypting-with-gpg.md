---
id: signing-and-encrypting-with-gpg
title: "Signing and encrypting with GPG"
summary: "Sign files with gpg in its three ways, inline, cleartext and detached, read what gpg --verify says about the signature and about the key, check signatures in scripts with gpgv or gpg's status lines instead of its exit status, encrypt files to one or several people's keys, and sign and encrypt at once."
minutes: 45
objectives:
  - Sign a file with `gpg --sign`, `--clearsign` and `--detach-sign`, and check each with `gpg --verify`
  - Read what `gpg --verify` prints, and tell a good signature from a valid key
  - Check a signature in a script with `gpgv` or `--status-fd`, not the exit status of `gpg --verify`
  - Encrypt a file to one or several public keys with `gpg -e -r`, and decrypt it with `gpg -d`
  - Sign and encrypt in one step, and say who can see the signature
sources:
  - title: "gpg(1)"
    url: https://manpages.debian.org/unstable/gpg/gpg.1.en.html
  - title: "gpgv(1)"
    url: https://manpages.debian.org/unstable/gpgv/gpgv.1.en.html
  - title: "GnuPG: DETAILS, the format of the status lines"
    url: https://github.com/gpg/gnupg/blob/master/doc/DETAILS
resources:
  - title: "The GNU Privacy Handbook: Making and verifying signatures"
    url: https://www.gnupg.org/gph/en/manual.html#AEN136
    kind: guide
    note: "The three kinds of signature, with examples."
  - title: "The GNU Privacy Handbook: Encrypting and decrypting documents"
    url: https://www.gnupg.org/gph/en/manual.html#AEN111
    kind: guide
    note: "Encrypting to several recipients, and decrypting."
---

## Two keys to work with

Signing takes your private key, and checking a signature the signer's public key; encrypting takes the public key of whoever will read the file. This lesson starts with no keys. Make yours as in *GPG keys*, `y` and then the passphrase `quiet-lantern-58` twice, and play Ben in a folder of Ben's own, with a key made the script's way:

```console runnable
$ mkdir -p ~/lab/cryptography/signing-and-encrypting-with-gpg; cd ~/lab/cryptography/signing-and-encrypting-with-gpg
$ gpg --quick-gen-key 'Learner Lab <learner@lab.example>'
gpg: directory '/home/learner/.gnupg' created
gpg: keybox '/home/learner/.gnupg/pubring.kbx' created
About to create a key for:
    "Learner Lab <learner@lab.example>"

Continue? (Y/n) y
We need to generate a lot of random bytes. It is a good idea to perform
some other action (type on the keyboard, move the mouse, utilize the
disks) during the prime generation; this gives the random number
generator a better chance to gain enough entropy.
We need to generate a lot of random bytes. It is a good idea to perform
some other action (type on the keyboard, move the mouse, utilize the
disks) during the prime generation; this gives the random number
generator a better chance to gain enough entropy.
gpg: /home/learner/.gnupg/trustdb.gpg: trustdb created
gpg: directory '/home/learner/.gnupg/openpgp-revocs.d' created
gpg: revocation certificate stored as '/home/learner/.gnupg/openpgp-revocs.d/D3D35A11ECF148300023F02208D7F70C9DBC528B.rev'
public and secret key created and signed.

pub   ed25519 2026-10-29 [SC] [expires: 2029-10-28]
      D3D35A11ECF148300023F02208D7F70C9DBC528B
uid                      Learner Lab <learner@lab.example>
sub   cv25519 2026-10-29 [E]
$ mkdir -m 700 ben; gpg --homedir ben --batch --pinentry-mode loopback --passphrase '' --quick-gen-key 'Ben Okafor <ben@example.org>' 2>/dev/null
$ gpg --homedir ben --export -a ben@example.org > ben.asc; gpg --import ben.asc
gpg: key E1194C7AF7CB1886: public key "Ben Okafor <ben@example.org>" imported
gpg: Total number processed: 1
gpg:               imported: 1
$ gpg --export -a learner@lab.example > learner.asc; gpg --homedir ben --import learner.asc 2>/dev/null
```

Each of you now holds the other's public key, and neither has checked it.

## Three kinds of signature

**`gpg --sign FILE`**, `-s`, signs a file with your key. gpg hashes the file, and your private key signs the hash, as `openssl pkeyutl` signed in *Public-key cryptography*:

```console runnable
$ printf 'Release 3.0 is ready.\n' > note.txt
$ gpg --sign note.txt
```

Signing needs the private key, and making the key left no passphrase in the agent's cache, so the agent asked:

```text
┌───────────────────────────────────────────────────────────────┐
│ Please enter the passphrase to unlock the OpenPGP secret key: │
│ "Learner Lab <learner@lab.example>"                           │
│ 255-bit EDDSA key, ID 08D7F70C9DBC528B,                       │
│ created 2026-10-29.                                           │
│                                                               │
│                                                               │
│ Passphrase: _________________________________________________ │
│                                                               │
│         <OK>                                   <Cancel>       │
└───────────────────────────────────────────────────────────────┘
```

```console runnable
$ ls -l note.txt*; file note.txt.gpg
-rw-r--r-- 1 learner learner  22 Oct 29 20:43 note.txt
-rw-r--r-- 1 learner learner 167 Oct 29 20:43 note.txt.gpg
note.txt.gpg: data
$ gpg -d note.txt.gpg
Release 3.0 is ready.
gpg: Signature made Thu Oct 29 20:43:23 2026 UTC
gpg:                using EDDSA key D3D35A11ECF148300023F02208D7F70C9DBC528B
gpg: checking the trustdb
gpg: marginals needed: 3  completes needed: 1  trust model: pgp
gpg: depth: 0  valid:   1  signed:   0  trust: 0-, 0q, 0n, 0m, 0f, 1u
gpg: next trustdb check due at 2029-10-28
gpg: Good signature from "Learner Lab <learner@lab.example>" [ultimate]
```

`note.txt.gpg` holds the text and the signature together, compressed: `data` to `file`, and no use to anyone without gpg. **`gpg -d`**, `--decrypt`, takes the text out again and checks the signature: the text on standard output, and the check on standard error, in the lines that start with `gpg:`. `Signature made` is when it was signed, `using EDDSA key` the fingerprint of the key that signed, and `Good signature from` the key's user ID, with its validity in brackets. The trust database's lines, from *GPG keys*, came before the verdict: this was the first gpg to need the trust database since the key was made.

**`--clearsign`** keeps the text readable, for an email or a web page, and puts the signature under it:

```console runnable
$ printf 'Version 3.0 fixes the login bug.\n' > announce.txt
$ gpg --clearsign announce.txt; cat announce.txt.asc
-----BEGIN PGP SIGNED MESSAGE-----
Hash: SHA512

Version 3.0 fixes the login bug.
-----BEGIN PGP SIGNATURE-----

iHUEARYKAB0WIQTT01oR7PFIMAAj8CII1/cMnbxSiwUCauOv7wAKCRAI1/cMnbxS
i78SAQD0pIZyCa97b8U5tXlCs+U+HH9wmbT6hfS47MyjEyNK+gD+N9aTV98jdMSj
7oakG0Onrxyl8eMubacRCPL9T4rQQwc=
=vbWz
-----END PGP SIGNATURE-----
$ gpg --verify announce.txt.asc
gpg: Signature made Thu Oct 29 20:43:27 2026 UTC
gpg:                using EDDSA key D3D35A11ECF148300023F02208D7F70C9DBC528B
gpg: Good signature from "Learner Lab <learner@lab.example>" [ultimate]
gpg: WARNING: not a detached signature; file 'announce.txt' was NOT verified!
```

`Hash: SHA512` names the hash that was signed, and the block under the text is the signature, as text. **`gpg --verify`** checks a signature without writing anything out. Its `WARNING` is the thing to know about cleartext signatures: gpg checked the text inside `announce.txt.asc`, and a file next to it with the same name, `announce.txt`, played no part. Anyone who changes `announce.txt` changes nothing that was checked. gpg's manual adds that a cleartext signature may change the whitespace at the ends of lines.

**`--detach-sign`**, `-b`, writes the signature alone, in `FILE.sig`, and leaves the file as it was: the way releases are signed, as `SHA256SUMS.gpg` was in *Hashes and checksums*. Checking it takes both files, the signature first:

```console runnable
$ gpg --detach-sign note.txt; ls -l note.txt.sig
-rw-r--r-- 1 learner learner 119 Oct 29 20:43 note.txt.sig
$ gpg --verify note.txt.sig note.txt
gpg: Signature made Thu Oct 29 20:43:28 2026 UTC
gpg:                using EDDSA key D3D35A11ECF148300023F02208D7F70C9DBC528B
gpg: Good signature from "Learner Lab <learner@lab.example>" [ultimate]
$ gpg --verify note.txt.sig
gpg: assuming signed data in 'note.txt'
gpg: Signature made Thu Oct 29 20:43:28 2026 UTC
gpg:                using EDDSA key D3D35A11ECF148300023F02208D7F70C9DBC528B
gpg: Good signature from "Learner Lab <learner@lab.example>" [ultimate]
```

Given only the signature, gpg looked for the file by its name, `assuming signed data in 'note.txt'`: name both, and you know which file was checked. `-a` writes the signature as text, in `FILE.asc`. One character changed in the file:

```console runnable
$ sed -i 's/3.0/3.1/' note.txt; gpg --verify note.txt.sig note.txt; echo "status $?"
gpg: Signature made Thu Oct 29 20:43:28 2026 UTC
gpg:                using EDDSA key D3D35A11ECF148300023F02208D7F70C9DBC528B
gpg: BAD signature from "Learner Lab <learner@lab.example>" [ultimate]
status 1
$ sed -i 's/3.1/3.0/' note.txt
```

`BAD signature`, and status 1: the hash of the changed file is not the hash that was signed.

## What a check says

A signature from someone else. Ben signs an invoice, and you check it:

```console runnable
$ printf 'Invoice 42: 300 EUR\n' > invoice.txt; gpg --homedir ben --detach-sign invoice.txt
$ gpg --verify invoice.txt.sig invoice.txt; echo "status $?"
gpg: Signature made Thu Oct 29 20:43:29 2026 UTC
gpg:                using EDDSA key 16ACB83E788E3A538F147F1AE1194C7AF7CB1886
gpg: Good signature from "Ben Okafor <ben@example.org>" [unknown]
gpg: WARNING: This key is not certified with a trusted signature!
gpg:          There is no indication that the signature belongs to the owner.
Primary key fingerprint: 16AC B83E 788E 3A53 8F14  7F1A E119 4C7A F7CB 1886
status 0
```

A check answers two questions. Is the signature good: did the key with this fingerprint sign exactly this file? `Good signature`: yes. Is the key Ben's? `[unknown]`, and the `WARNING`: nobody you trust has said so, and anyone can make a key with Ben's name on it. The status is 0 all the same. Check the fingerprint with Ben, and sign the key, as in *GPG keys*:

```console runnable
$ B=$(gpg -k --with-colons ben@example.org | awk -F: '/^fpr/ {print $10; exit}'); gpg --quick-lsign-key $B

pub  ed25519/E1194C7AF7CB1886
     created: 2026-10-29  expires: 2029-10-28  usage: SC
     trust: unknown       validity: unknown
 Primary key fingerprint: 16AC B83E 788E 3A53 8F14  7F1A E119 4C7A F7CB 1886

     Ben Okafor <ben@example.org>

This key is due to expire on 2029-10-28.

The signature will be marked as non-exportable.
$ gpg --verify invoice.txt.sig invoice.txt
gpg: Signature made Thu Oct 29 20:43:29 2026 UTC
gpg:                using EDDSA key 16ACB83E788E3A538F147F1AE1194C7AF7CB1886
gpg: checking the trustdb
gpg: marginals needed: 3  completes needed: 1  trust model: pgp
gpg: depth: 0  valid:   1  signed:   1  trust: 0-, 0q, 0n, 0m, 0f, 1u
gpg: depth: 1  valid:   1  signed:   0  trust: 1-, 0q, 0n, 0m, 0f, 0u
gpg: next trustdb check due at 2029-10-28
gpg: Good signature from "Ben Okafor <ben@example.org>" [full]
```

`[full]`, and no warning. `--quick-lsign-key` showed the key it signed, and did not ask for the passphrase: the agent had it from `--sign`. A signature from a key you do not have, Chen's:

```console runnable
$ mkdir -m 700 chen; gpg --homedir chen --batch --pinentry-mode loopback --passphrase '' --quick-gen-key 'Chen Wei <chen@example.org>' 2>/dev/null
$ gpg --homedir chen --detach-sign -o chen.sig invoice.txt; gpg --verify chen.sig invoice.txt; echo "status $?"
gpg: Signature made Thu Oct 29 20:43:30 2026 UTC
gpg:                using EDDSA key A00DD8D098B4DEF8C8A25D5AFFBAD810CBA36ED6
gpg: Can't check signature: No public key
status 2
```

`Can't check signature: No public key`, and status 2: the signature names its key's fingerprint, and there is no such key in your keybox. **`-o FILE`**, `--output`, named the signature file.

```figure signature-check
How gpg --verify checks a detached signature. The inputs are invoice.txt and invoice.txt.sig. gpg hashes invoice.txt, and reads from the signature the fingerprint of the key that made it. It looks for that key in the keybox. With no such key, the check ends with Can't check signature: No public key, status 2. With the key, gpg uses it to check the signature against the hash: a mismatch is BAD signature, status 1, and a match is Good signature, status 0. Beside that, the trust database gives the key's validity, printed in brackets after its user ID: [full] for a key that you, or someone whose signatures you trust, signed; [unknown] for any other, with a warning that the signature may not belong to the owner. The status does not depend on the validity.
```

## Checking signatures in a script

gpg's manual, under `RETURN VALUE`:

```text
Note that signature verification requires exact knowledge of what has
been signed and by whom it has been signed.  Using only the return code
is thus not an appropriate way to verify a signature by a script.
```

Here is why. Chen's key, imported without a check, as keys often are:

```console runnable
$ gpg --homedir chen --export -a chen@example.org | gpg --import 2>/dev/null
$ gpg --verify chen.sig invoice.txt 2>/dev/null; echo "status $?"
status 0
```

Status 0. A deploy script that ran `gpg --verify app.sig app.tar && install` would install whatever any key in your keybox signed. One way out is from *Hashes and checksums*: **`gpgv`**, with a keyring of only the keys that may sign, written with `--export`, without `-a`:

```console runnable
$ gpg --export ben@example.org > ben.gpg
$ gpgv --keyring ./ben.gpg invoice.txt.sig invoice.txt; echo "status $?"
gpgv: Signature made Thu Oct 29 20:43:29 2026 UTC
gpgv:                using EDDSA key 16ACB83E788E3A538F147F1AE1194C7AF7CB1886
gpgv: Good signature from "Ben Okafor <ben@example.org>"
status 0
$ gpgv --keyring ./ben.gpg chen.sig invoice.txt; echo "status $?"
gpgv: Signature made Thu Oct 29 20:43:30 2026 UTC
gpgv:                using EDDSA key A00DD8D098B4DEF8C8A25D5AFFBAD810CBA36ED6
gpgv: Can't check signature: No public key
status 2
```

The other is gpg's **status lines**, made for programs: **`--status-fd 1`** writes them to standard output, file descriptor 1, each starting with `[GNUPG:]`:

```console runnable
$ gpg --status-fd 1 --verify invoice.txt.sig invoice.txt 2>/dev/null
[GNUPG:] NEWSIG
[GNUPG:] KEY_CONSIDERED 16ACB83E788E3A538F147F1AE1194C7AF7CB1886 0
[GNUPG:] SIG_ID NI8yW02sFN653vaOtz5CdF/WZxs 2026-10-29 1793306609
[GNUPG:] GOODSIG E1194C7AF7CB1886 Ben Okafor <ben@example.org>
[GNUPG:] VALIDSIG 16ACB83E788E3A538F147F1AE1194C7AF7CB1886 2026-10-29 1793306609 0 4 0 22 10 00 16ACB83E788E3A538F147F1AE1194C7AF7CB1886
[GNUPG:] TRUST_FULLY 0 pgp
```

`NEWSIG` starts a signature, `KEY_CONSIDERED` is the key gpg looked at, and `SIG_ID` an ID for the signature. `GOODSIG` gives the key ID, the last 16 digits of the fingerprint, and the user ID. **`VALIDSIG`** is the one to rely on: the fingerprint of the key that signed, the date, the time in seconds since 1970, `0` for no expiry, signature version `4`, a reserved `0`, algorithm `22`, EdDSA, hash `10`, SHA-512, class `00`, a signature over a file, and last the fingerprint of the primary key it belongs to. `TRUST_FULLY` is the validity. A script compares the last field of `VALIDSIG` with the fingerprint it expects:

```console runnable
$ gpg --status-fd 1 --verify chen.sig invoice.txt 2>/dev/null | awk '$2 == "VALIDSIG" {print $NF}'; echo $B
A00DD8D098B4DEF8C8A25D5AFFBAD810CBA36ED6
16ACB83E788E3A538F147F1AE1194C7AF7CB1886
```

Chen's fingerprint, not Ben's: refused. The lines are described in `DETAILS`, in GnuPG's sources.

## Encrypting to a key

**`gpg -e -r USER FILE`**, `--encrypt --recipient`, encrypts to the public key of `USER`. Underneath is the hybrid from *Public-key cryptography*: a random key encrypts the file, and the recipient's public key encrypts the random key.

```console runnable
$ printf 'The door code is 4711.\n' > code.txt
$ gpg -e -r ben@example.org code.txt; ls -l code.txt.gpg
-rw-r--r-- 1 learner learner 186 Oct 29 20:43 code.txt.gpg
$ gpg -d code.txt.gpg; echo "status $?"
gpg: encrypted with cv25519 key, ID EFEEFF7D7CF20E8D, created 2026-10-29
      "Ben Okafor <ben@example.org>"
gpg: public key decryption failed: No secret key
gpg: decryption failed: No secret key
status 2
$ gpg --homedir ben -d code.txt.gpg
gpg: encrypted with cv25519 key, ID EFEEFF7D7CF20E8D, created 2026-10-29
      "Ben Okafor <ben@example.org>"
The door code is 4711.
```

You made the file and cannot read it: only Ben's private key decrypts it, `No secret key`. Ben can. `encrypted with cv25519 key, ID …` is the key it was encrypted to: Ben's encryption subkey, whose ID **`--keyid-format long`** shows after the slash:

```console runnable
$ gpg -k --keyid-format long ben@example.org
pub   ed25519/E1194C7AF7CB1886 2026-10-29 [SC] [expires: 2029-10-28]
      16ACB83E788E3A538F147F1AE1194C7AF7CB1886
uid                 [  full  ] Ben Okafor <ben@example.org>
sub   cv25519/EFEEFF7D7CF20E8D 2026-10-29 [E]
```

To read the file again yourself, encrypt to yourself too: one `-r` for each recipient.

```console runnable
$ gpg -e -r ben@example.org -r learner@lab.example -o code2.gpg code.txt
$ gpg -d code2.gpg
gpg: encrypted with cv25519 key, ID BA4A6136BAB9E899, created 2026-10-29
      "Learner Lab <learner@lab.example>"
gpg: encrypted with cv25519 key, ID EFEEFF7D7CF20E8D, created 2026-10-29
      "Ben Okafor <ben@example.org>"
The door code is 4711.
```

The file names both keys, and either decrypts it; the passphrase was still in the agent's cache. An `encrypt-to` line with your fingerprint in `~/.gnupg/gpg.conf` adds you to every file you encrypt. `-a` writes the encrypted file as text, for an email, two thirds larger:

```console runnable
$ gpg -e -a -r ben@example.org code.txt; head -n 1 code.txt.asc; wc -c code.txt.*
-----BEGIN PGP MESSAGE-----
313 code.txt.asc
186 code.txt.gpg
499 total
```

gpg encrypted to Ben without a question, because Ben's key is valid now. Chen's is not:

```console runnable
$ gpg -e -r chen@example.org code.txt; echo "status $?"
gpg: 3E66E4FAC0BF7C50: There is no assurance this key belongs to the named user

sub  cv25519/3E66E4FAC0BF7C50 2026-10-29 Chen Wei <chen@example.org>
 Primary key fingerprint: A00D D8D0 98B4 DEF8 C8A2  5D5A FFBA D810 CBA3 6ED6
      Subkey fingerprint: EA12 D13E 779E 54A7 19C8  0E16 3E66 E4FA C0BF 7C50

It is NOT certain that the key belongs to the person named
in the user ID.  If you *really* know what you are doing,
you may answer the next question with yes.

Use this key anyway? (y/N) N
gpg: code.txt: encryption failed: Unusable public key
status 2
```

gpg showed the key, said it is `NOT certain` the key is Chen's, and asked. `N`, the default, refused, and nothing was encrypted. Answer `y` and the file may be readable only by whoever made a key with Chen's name. With `--batch`, gpg does not ask, and refuses.

## Signing and encrypting at once

**`-se`** signs, then encrypts what it signed:

```console runnable
$ gpg -se -r ben@example.org -o letter.gpg note.txt
$ gpg --homedir ben -d letter.gpg
gpg: encrypted with cv25519 key, ID EFEEFF7D7CF20E8D, created 2026-10-29
      "Ben Okafor <ben@example.org>"
Release 3.0 is ready.
gpg: Signature made Thu Oct 29 20:43:33 2026 UTC
gpg:                using EDDSA key D3D35A11ECF148300023F02208D7F70C9DBC528B
gpg: checking the trustdb
gpg: marginals needed: 3  completes needed: 1  trust model: pgp
gpg: depth: 0  valid:   1  signed:   0  trust: 0-, 0q, 0n, 0m, 0f, 1u
gpg: next trustdb check due at 2029-10-28
gpg: Good signature from "Learner Lab <learner@lab.example>" [unknown]
gpg: WARNING: This key is not certified with a trusted signature!
gpg:          There is no indication that the signature belongs to the owner.
Primary key fingerprint: D3D3 5A11 ECF1 4830 0023  F022 08D7 F70C 9DBC 528B
```

Ben decrypted the letter and checked your signature: good, from a key Ben has not checked, `[unknown]`. From outside, the file is two packets, the random key encrypted to Ben and the encrypted data; **`--list-packets`** lists them:

```console runnable
$ gpg --list-packets letter.gpg 2>/dev/null | grep '^:'
:pubkey enc packet: version 3, algo 18, keyid EFEEFF7D7CF20E8D
:encrypted data packet:
```

The signature is inside the encrypted data: only someone who can decrypt it sees who signed. `--list-packets` tried to decrypt too, and its complaint went to `2>/dev/null`. **`-u KEY`**, `--local-user`, signs with a key other than your first one.

## Mistakes

- **Trusting the status of `gpg --verify` in a script.** It is 0 for a good signature from any key in your keybox, checked or not. Use `gpgv` with a keyring of only the keys that may sign, or the fingerprint in `VALIDSIG`.
- **Believing the file next to a cleartext signature was checked.** Only the text inside the `.asc` was.
- **Naming only the signature.** `gpg --verify FILE.sig` guesses the file from the name. Name both.
- **Encrypting only to the other person.** Then you cannot read your own file. Add `-r` with your key, or `encrypt-to` in `gpg.conf`.
- **Answering `y` to `Use this key anyway?`** Check the fingerprint, sign the key, and encrypt again.
- **Thinking a signature hides anything.** `--sign` compresses the text, and `gpg -d` gives it to anyone; `--clearsign` does not even compress it. Only `-e` hides it.

## Check yourself

```quiz
id: ge-clearsign
question: "You announce a release on a mailing list, and readers without gpg must be able to read the announcement. How do you sign it?"
options:
  - text: "`gpg --clearsign`: the text stays readable, with the signature under it"
    correct: true
  - "`gpg --sign`: it puts the text and the signature in one file"
  - "`gpg -e`: encrypting it proves who sent it"
  - "`gpg --detach-sign -a`, pasted above the text"
explain: "`--sign` writes compressed binary that needs gpg to read. A detached signature works too, but it is a second file for the reader to find."
```

```quiz
id: ge-script-status
question: "A deploy job runs `gpg --verify app.tar.sig app.tar && ./install.sh`. What can get through?"
options:
  - text: "A good signature over `app.tar` from any key in the job's keybox, including keys nobody checked"
    correct: true
  - "Only a signature from a key with full validity"
  - "Nothing: `gpg --verify` fails on keys you have not signed"
  - "Any file at all, since the status of `gpg --verify` is always 0"
explain: "The status is 0 for every good signature, whatever the key's validity. Check with `gpgv` and a keyring of only the release key, or compare the last field of `VALIDSIG` with its fingerprint."
```

```quiz
id: ge-own-file
question: "You ran `gpg -e -r ben@example.org secrets.txt` and deleted `secrets.txt`. Can you read `secrets.txt.gpg`?"
options:
  - text: "No: only Ben's private key decrypts it; to read it yourself, you had to add `-r` with your own key"
    correct: true
  - "Yes: you made it, so your key decrypts it"
  - "Yes, with the passphrase you gave when encrypting"
  - "Only within 10 minutes, while the agent caches it"
explain: "Public-key encryption asks for no passphrase: the file is encrypted to the recipients' keys only."
```

```quiz
id: ge-clearsign-warning
question: "`gpg --verify notes.txt.asc` prints `Good signature`, then `WARNING: not a detached signature; file 'notes.txt' was NOT verified!`. What was checked?"
options:
  - text: "The text inside `notes.txt.asc`; `notes.txt` played no part"
    correct: true
  - "`notes.txt`, against the signature in `notes.txt.asc`"
  - "Nothing: the warning means the check failed"
  - "Both files, which matched"
explain: "A cleartext signature carries its own copy of the text. To check a separate file, it needs a detached signature."
```

```quiz
id: ge-sign-encrypt
question: "Amira sends Ben a file made with `gpg -se -r ben@example.org`. Who can see that Amira signed it?"
options:
  - text: "Only someone who can decrypt it, Ben: the signature is inside the encrypted data"
    correct: true
  - "Anyone, with `gpg --verify`"
  - "Anyone with Amira's public key"
  - "Nobody: `-se` drops the signature"
explain: "`--list-packets` shows only the encrypted key and the encrypted data from outside. Ben's `gpg -d` decrypts, and then checks the signature."
```

```command
id: ge-verify-cmd
question: "Check the detached signature `app.tar.sig` over `app.tar` with gpg."
accept:
  - "gpg --verify app.tar.sig app.tar"
pattern: '^gpg --verify app\.tar\.sig app\.tar$'
explain: "The signature comes first, then the file. With the signature alone, gpg guesses the file from its name."
```

## Practice

```task
id: ge-detach
title: Sign the release
goal: |
  `~/lab/cryptography/signing-and-encrypting-with-gpg/ship/app-4.0.tar` is ready to publish. Sign it with your own key, with a detached signature as text, in `app-4.0.tar.asc` next to it.
setup: |
  d=/home/learner/lab/cryptography/signing-and-encrypting-with-gpg/ship
  mkdir -p $d && cd $d && rm -f app-4.0.tar app-4.0.tar.asc app-4.0.tar.sig
  gpg -K --with-colons 2>/dev/null | grep -q '^sec' || gpg --batch --pinentry-mode loopback --passphrase '' --quick-gen-key 'Learner Lab <learner@lab.example>' 2>/dev/null
  t=$(mktemp -d); printf 'app 4.0\n' > $t/README; head -c 4096 /dev/urandom > $t/app.bin; tar -cf app-4.0.tar -C $t README app.bin; rm -rf $t
hints:
  - '`gpg --detach-sign` writes the signature alone, and `-a` writes it as text.'
  - 'Check it with `gpg --verify app-4.0.tar.asc app-4.0.tar`.'
checks:
  - name: app-4.0.tar.asc is a detached signature, as text
    run: |
      f=/home/learner/lab/cryptography/signing-and-encrypting-with-gpg/ship/app-4.0.tar.asc; if [ ! -f "$f" ]; then echo "no app-4.0.tar.asc"; else case "$(head -n 1 "$f")" in '-----BEGIN PGP SIGNATURE-----') echo "a detached signature";; '-----BEGIN PGP SIGNED MESSAGE-----') echo "a cleartext signature, not a detached one";; '-----BEGIN PGP MESSAGE-----') echo "a signed file, not a detached signature";; *) echo "not a signature as text";; esac; fi
    expect: a detached signature
  - name: it is a good signature over app-4.0.tar from your key
    run: |
      cd /home/learner/lab/cryptography/signing-and-encrypting-with-gpg/ship; s=$(gpg --batch --status-fd 1 --verify app-4.0.tar.asc app-4.0.tar 2>/dev/null); v=$(echo "$s" | awk '$2 == "VALIDSIG" {print $NF}'); if [ -z "$v" ]; then echo "$s" | grep -q BADSIG && echo "a bad signature" || echo "no good signature"; elif gpg -K --with-colons 2>/dev/null | awk -F: '/^sec/ {p=1} /^fpr/ && p {print $10; p=0}' | grep -qx "$v"; then echo "a good signature from your key"; else echo "a good signature from another key"; fi
    expect: a good signature from your key
solution: |
  cd ~/lab/cryptography/signing-and-encrypting-with-gpg/ship && gpg --detach-sign -a app-4.0.tar
```

```task
id: ge-encrypt
title: Plans for Ben, and for you
goal: |
  `~/lab/cryptography/signing-and-encrypting-with-gpg/handover` holds `plans.txt`, Ben's public key in `ben.asc`, and its fingerprint in `ben.fpr`, as Ben read it to you. Import Ben's key and sign it, encrypt `plans.txt` to `plans.txt.gpg` so that both Ben and you can decrypt it, and remove the unencrypted `plans.txt`. Ben's own keys are in the `ben` folder there, for the check.
setup: |
  d=/home/learner/lab/cryptography/signing-and-encrypting-with-gpg/handover
  rm -rf $d && mkdir -p $d && cd $d && mkdir -m 700 ben
  gpg -K --with-colons 2>/dev/null | grep -q '^sec' || gpg --batch --pinentry-mode loopback --passphrase '' --quick-gen-key 'Learner Lab <learner@lab.example>' 2>/dev/null
  for f in $(gpg -k --with-colons ben@example.org 2>/dev/null | awk -F: '/^pub/ {p=1} /^fpr/ && p {print $10; p=0}'); do gpg --batch --yes --delete-keys $f 2>/dev/null; done
  gpg --homedir ben --batch --pinentry-mode loopback --passphrase '' --quick-gen-key 'Ben Okafor <ben@example.org>' 2>/dev/null
  gpg --homedir ben --export -a ben@example.org > ben.asc; gpg --homedir ben --fingerprint ben@example.org | sed -n 2p | sed 's/^ *//' > ben.fpr
  gpgconf --homedir ben --kill gpg-agent
  printf 'Move the build server to rack 4 on Friday.\n' > plans.txt
hints:
  - '`gpg --import ben.asc`, then `gpg --quick-lsign-key` with the fingerprint, without its spaces.'
  - 'One `-r` for each recipient: `gpg -e -r ben@example.org -r learner@lab.example plans.txt`.'
checks:
  - name: Ben's key is valid
    run: |
      gpg -k --with-colons ben@example.org 2>/dev/null | awk -F: '/^uid/ {print "validity " $2; exit}'
    expect: validity f
  - name: Ben's private key decrypts plans.txt.gpg to the plans
    run: |
      cd /home/learner/lab/cryptography/signing-and-encrypting-with-gpg/handover; if [ ! -f plans.txt.gpg ]; then echo "no plans.txt.gpg"; elif gpg --homedir ben --batch -d plans.txt.gpg 2>/dev/null | grep -qx 'Move the build server to rack 4 on Friday.'; then echo "Ben reads the plans"; else echo "Ben cannot read it"; fi; gpgconf --homedir ben --kill gpg-agent
    expect: Ben reads the plans
  - name: plans.txt.gpg is encrypted to your key too
    run: |
      cd /home/learner/lab/cryptography/signing-and-encrypting-with-gpg/handover; e=$(gpg --batch --pinentry-mode cancel --list-only --status-fd 1 -d plans.txt.gpg 2>/dev/null | awk '$2 == "ENC_TO" {print $3}'); m=$(gpg -K --with-colons 2>/dev/null | awk -F: '/^ssb/ {print $5}'); n=no; for k in $e; do echo "$m" | grep -qx "$k" && n=yes; done; [ $n = yes ] && echo "you can read it too" || echo "not encrypted to your key"
    expect: you can read it too
  - name: the unencrypted plans.txt is gone
    run: |
      [ -e /home/learner/lab/cryptography/signing-and-encrypting-with-gpg/handover/plans.txt ] && echo "plans.txt is still there" || echo "gone"
    expect: gone
solution: |
  cd ~/lab/cryptography/signing-and-encrypting-with-gpg/handover && gpg --import ben.asc && gpg --quick-lsign-key $(tr -d ' ' < ben.fpr) && gpg -e -r ben@example.org -r learner@lab.example plans.txt && rm plans.txt
```

```task
id: ge-script
title: A check a stranger cannot pass
goal: |
  The deploy job in `~/lab/cryptography/signing-and-encrypting-with-gpg/deploy` must install only what Ben signed. Ben's public key is in `ben.asc`. Write `verify.sh` there, run as `sh verify.sh FILE SIGNATURE`, which exits with status 0 only when `SIGNATURE` is a good signature over `FILE` from Ben's key, and with another status otherwise, even for a good signature from another key in your keybox. `deploy.tar`, and three signatures, `ben.sig`, `chen.sig` and `old.sig`, are there to try it on.
setup: |
  d=/home/learner/lab/cryptography/signing-and-encrypting-with-gpg/deploy
  rm -rf $d && mkdir -p $d && cd $d
  t=$(mktemp -d); mkdir -m 700 $t/ben $t/chen
  gpg --homedir $t/ben --batch --pinentry-mode loopback --passphrase '' --quick-gen-key 'Ben Okafor <ben@example.org>' 2>/dev/null
  gpg --homedir $t/chen --batch --pinentry-mode loopback --passphrase '' --quick-gen-key 'Chen Wei <chen@example.org>' 2>/dev/null
  printf 'deploy 7\n' > $t/deploy.txt; tar -cf deploy.tar -C $t deploy.txt; printf 'deploy 6\n' > $t/old.txt
  gpg --homedir $t/ben --detach-sign -o ben.sig deploy.tar; gpg --homedir $t/chen --detach-sign -o chen.sig deploy.tar; gpg --homedir $t/ben --detach-sign -o old.sig $t/old.txt
  gpg --homedir $t/ben --export -a ben@example.org > ben.asc; gpg --homedir $t/chen --export -a chen@example.org | gpg --import 2>/dev/null; gpg --import ben.asc 2>/dev/null
  for h in ben chen; do gpgconf --homedir $t/$h --kill gpg-agent; done; rm -rf $t
hints:
  - '`gpg --verify chen.sig deploy.tar` says `Good signature`, with status 0: Chen''s key is in your keybox.'
  - '`gpgv` trusts only the keys in its `--keyring`; `gpg --dearmor < ben.asc > ben.gpg` makes one of Ben''s key.'
  - 'Inside the script, `"$1"` is the file and `"$2"` the signature, and `$(dirname "$0")` the folder the script is in.'
checks:
  - name: verify.sh accepts Ben's signature over deploy.tar
    run: |
      cd /home/learner/lab/cryptography/signing-and-encrypting-with-gpg/deploy; if [ ! -f verify.sh ]; then echo "no verify.sh"; else t=$(mktemp -d); cp deploy.tar $t/f; cp ben.sig $t/s; timeout 30 sh verify.sh $t/f $t/s >/dev/null 2>&1; r=$?; rm -rf $t; [ $r = 0 ] && echo "accepts Ben's signature" || echo "refuses Ben's signature, status $r"; fi
    expect: accepts Ben's signature
  - name: it refuses Chen's good signature
    run: |
      cd /home/learner/lab/cryptography/signing-and-encrypting-with-gpg/deploy; if [ ! -f verify.sh ]; then echo "no verify.sh"; else t=$(mktemp -d); cp deploy.tar $t/f; cp chen.sig $t/s; timeout 30 sh verify.sh $t/f $t/s >/dev/null 2>&1; r=$?; rm -rf $t; [ $r = 0 ] && echo "accepts Chen's signature" || echo "refuses Chen's signature"; fi
    expect: refuses Chen's signature
  - name: it refuses Ben's signature over another file
    run: |
      cd /home/learner/lab/cryptography/signing-and-encrypting-with-gpg/deploy; if [ ! -f verify.sh ]; then echo "no verify.sh"; else t=$(mktemp -d); cp deploy.tar $t/f; cp old.sig $t/s; timeout 30 sh verify.sh $t/f $t/s >/dev/null 2>&1; r=$?; rm -rf $t; [ $r = 0 ] && echo "accepts a signature over another file" || echo "refuses it"; fi
    expect: refuses it
solution: |
  cd ~/lab/cryptography/signing-and-encrypting-with-gpg/deploy && gpg --dearmor < ben.asc > ben.gpg && printf '%s\n' 'gpgv --keyring "$(dirname "$0")/ben.gpg" "$2" "$1"' > verify.sh
```
