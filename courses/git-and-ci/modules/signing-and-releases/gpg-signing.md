---
id: gpg-signing
title: "Signing with GPG"
summary: "A commit records who wrote it by copying a name and an address into a header, and anyone can type anyone's. A signature is the part that cannot be typed. This lesson makes a throwaway OpenPGP key inside the lab, points Git at it, signs commits and tags with it, and reads the result back out of the raw objects."
minutes: 80
objectives:
  - "Keep a throwaway keyring inside the lab with `GNUPGHOME`"
  - "Make a signing key with `gpg --quick-generate-key` and list it"
  - "Point Git at it with `user.signingKey`"
  - "Sign a commit with `git commit -S` and a tag with `git tag -s`"
  - "Read a signature with `git log --show-signature`, `git verify-commit` and `git verify-tag`"
  - "Report many commits at once with the `%G?` and `%GS` formats"
  - "Sign everything by default with `commit.gpgSign`, and skip it with `--no-gpg-sign`"
sources:
  - title: "git-commit(1), --gpg-sign"
    url: https://git-scm.com/docs/git-commit#Documentation/git-commit.txt--Skeyid
  - title: "git-tag(1), --sign"
    url: https://git-scm.com/docs/git-tag#Documentation/git-tag.txt--s
  - title: "git-log(1), pretty formats"
    url: https://git-scm.com/docs/git-log#Documentation/git-log.txt-emGem
resources:
  - title: "gpg(1), --quick-generate-key"
    url: https://www.gnupg.org/documentation/manuals/gnupg/OpenPGP-Key-Management.html
    kind: reference
    note: "The one-line way to make a key, and what the algorithm, usage and expiry arguments mean."
  - title: "git-config(1), commit.gpgSign"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-commitgpgSign
    kind: reference
    note: "Signing every commit without remembering the flag."
---

## An author is a claim, a signature is not

Every commit carries an author line and a committer line, and both are just text. `user.name` and `user.email` are settings; anyone can set them to anything, and Git will write down whatever is there without asking. A history full of somebody's name is not evidence that they wrote any of it.

A signature is different. It is made with a key only one person has, over the exact bytes of the commit, and it can be checked by anyone holding the matching public key. If one byte of the commit changes, the signature stops matching.

Git signs two things: commits and tags. This lesson does both with OpenPGP, through `gpg`.

The lab starts with nothing signed.

```console runnable
$ cd ~/lab/signing-and-releases/gpg

$ ls
book

$ cd book

$ git log --oneline
86b8037 oven: note the deck oven
45f763a yard: note the gate
2b46ede yard: start the book

$ git log --format="%h %G? [%GS]"
86b8037 N []
45f763a N []
2b46ede N []
```

`%G?` is Git's one-character summary of a commit's signature, and `N` means there is none. `%GS` is the name the signature was made by, which for an unsigned commit is nothing at all.

## A keyring that can be thrown away

A real signing key lives in the account's own keyring and stays there for years. A key made to learn with should be able to disappear with the folder it was made in, and `GNUPGHOME` is how that is arranged: `gpg` keeps everything in whatever folder that variable names.

```console runnable
$ mkdir -p ~/lab/signing-and-releases/gpg/keyring

$ chmod 700 ~/lab/signing-and-releases/gpg/keyring

$ export GNUPGHOME=~/lab/signing-and-releases/gpg/keyring

$ echo $GNUPGHOME
/home/learner/lab/signing-and-releases/gpg/keyring
```

The `chmod 700` matters. `gpg` will complain about a keyring directory other people can read, and on some systems refuse to use it.

## Making a key

`gpg --quick-generate-key` takes the user id, the algorithm, what the key is for, and when it expires, and makes the key without asking anything else.

```console runnable
$ gpg --batch --passphrase '' --quick-generate-key 'Day Baker <day@yard.example>' ed25519 sign never
gpg: keybox '/home/learner/lab/signing-and-releases/gpg/keyring/pubring.kbx' created
gpg: /home/learner/lab/signing-and-releases/gpg/keyring/trustdb.gpg: trustdb created
gpg: directory '/home/learner/lab/signing-and-releases/gpg/keyring/openpgp-revocs.d' created
gpg: revocation certificate stored as '/home/learner/lab/signing-and-releases/gpg/keyring/openpgp-revocs.d/C328A6EE597A46EB8B2BF769E3E2F3C8F03396E4.rev'

$ ls -ld $GNUPGHOME
drwx------ 4 learner learner 4096 Oct 20 12:33 /home/learner/lab/signing-and-releases/gpg/keyring
```

`ed25519` is the algorithm, `sign` says the key is for signing and nothing else, and `never` is the expiry. The empty passphrase is a decision about this lab and not a habit worth keeping: a real signing key is protected, and `gpg` asks for the passphrase through an agent the first time each session. A lab key with no passphrase keeps the terminal from asking.

The revocation certificate is written out at the same time. It is the thing to keep somewhere safe for a real key: it is what announces that the key must no longer be trusted, and it has to be made while the key still works.

```console runnable
$ gpg --list-secret-keys --keyid-format=long
gpg: checking the trustdb
gpg: marginals needed: 3  completes needed: 1  trust model: pgp
gpg: depth: 0  valid:   1  signed:   0  trust: 0-, 0q, 0n, 0m, 0f, 1u
/home/learner/lab/signing-and-releases/gpg/keyring/pubring.kbx
--------------------------------------------------------------
sec   ed25519/E3E2F3C8F03396E4 2026-10-20 [SC]
      C328A6EE597A46EB8B2BF769E3E2F3C8F03396E4
uid                 [ultimate] Day Baker <day@yard.example>
```

`sec` is the line for a key whose secret half is present. The long string underneath is the fingerprint, which is the key's real name; the shorter `ed25519/...` form is the last part of it. Both will be different on your machine from the ones printed here, because this key was made a moment ago and nobody else has it.

## Pointing Git at the key

`user.signingKey` tells Git which key to sign with. It takes anything `gpg` can look a key up by — a fingerprint, a key id, or a user id.

```console runnable
$ git config set --local user.signingKey day@yard.example

$ git config get user.signingKey
day@yard.example
```

The address is the easiest to read, and the fingerprint is the one to use when more than one key could match.

## Signing a commit

```console runnable
$ echo "The jam stall opens at six." >> yard.md

$ git commit -q -a -S -m "yard: note the jam stall"

$ git log --show-signature -1
commit c3b814ed61eb44b7e8b20c2f945448009a99ecbd
gpg: Signature made Tue Oct 20 12:33:23 2026 UTC
gpg:                using EDDSA key C328A6EE597A46EB8B2BF769E3E2F3C8F03396E4
gpg:                issuer "day@yard.example"
gpg: Good signature from "Day Baker <day@yard.example>" [ultimate]
Author: Day Baker <day@yard.example>
Date:   Tue Oct 20 12:33:23 2026 +0000

    yard: note the jam stall
```

`-S` is the flag. `git log --show-signature` prints what `gpg` said about it above the commit: when the signature was made, which key made it, and whose it is.

`[ultimate]` is the trust level. It says `ultimate` here because this is the key this keyring was built around, so `gpg` treats it as its own. A key that arrived from somebody else would say something much less confident, which is the subject of a later lesson in this module.

## Asking about many commits at once

`--show-signature` is for reading one commit. For a list, the format placeholders are shorter.

```console runnable
$ git log --format="%h %G? [%GS]" -3
c3b814e G [Day Baker <day@yard.example>]
86b8037 N []
45f763a N []
```

`%G?` gives one character: `G` for a good signature, `B` for a bad one, `U` for good with unknown trust, `N` for none, and a few more for expired and revoked keys. `%GS` gives the signer's name. Together they fit on one line per commit, which is what a script checking a branch wants.

## Verifying

```console runnable
$ git verify-commit HEAD
gpg: Signature made Tue Oct 20 12:33:23 2026 UTC
gpg:                using EDDSA key C328A6EE597A46EB8B2BF769E3E2F3C8F03396E4
gpg:                issuer "day@yard.example"
gpg: Good signature from "Day Baker <day@yard.example>" [ultimate]

$ git verify-commit HEAD~1
```

`git verify-commit` exists to be used by a script: it prints what `gpg` said and exits zero only if the signature is good. On an unsigned commit it prints nothing and fails, which is the right answer — no signature is not a good signature.

The signature lives in the commit object itself, in a header.

```console runnable
$ git cat-file -p HEAD | head -5
tree 28a9d105d5d08675cf452922a24ed72d0a7731b0
parent 86b8037986c7be920dab841ae4d7b108491b6175
author Day Baker <day@yard.example> 1792499603 +0000
committer Day Baker <day@yard.example> 1792499603 +0000
gpgsig -----BEGIN PGP SIGNATURE-----
```

`gpgsig` is a header like `tree` and `parent`, and the signature's own lines follow it indented by one space. Because the signature is inside the object, it is covered by the commit's name: change anything at all and the commit has a different hash, and the signature travels with it everywhere the commit goes. That is also why a signature cannot be added to a commit afterwards without making a new commit.

## Signing a tag

A tag signature works the same way, with `-s` instead of `-a`.

```console runnable
$ git tag -s v1.0.0 -m "The first opening."

$ git tag -v v1.0.0
gpg: Signature made Tue Oct 20 12:33:23 2026 UTC
gpg:                using EDDSA key C328A6EE597A46EB8B2BF769E3E2F3C8F03396E4
gpg:                issuer "day@yard.example"
gpg: Good signature from "Day Baker <day@yard.example>" [ultimate]
object c3b814ed61eb44b7e8b20c2f945448009a99ecbd
type commit
tag v1.0.0
tagger Day Baker <day@yard.example> 1792499603 +0000

The first opening.
```

`git tag -v` verifies it and then prints the tag. Note the order: the verification comes first, because that is the part a script cares about.

A signed tag is still an ordinary tag object, with the signature on the end of the message.

```console runnable
$ git cat-file -p v1.0.0
object c3b814ed61eb44b7e8b20c2f945448009a99ecbd
type commit
tag v1.0.0
tagger Day Baker <day@yard.example> 1792499603 +0000

The first opening.
-----BEGIN PGP SIGNATURE-----

iIcEABYKAC8WIQTDKKbuWXpG64sr92nj4vPI8DOW5AUCatdfkxEcZGF5QHlhcmQu
ZXhhbXBsZQAKCRDj4vPI8DOW5H5PAQDBmrWb+Sh0Uo8Y091RK5etzen0qgOSoEP1
muNE0ePLuAD8D1OFmhHIvUiVmcDKmuyUOnRCE4dKPNio0gYr9MxTTgE=
=JhQn
-----END PGP SIGNATURE-----
```

That is why a signed tag is the usual way to mark a release. The tag object records what was released, who said so, and when, and all three are covered by one signature.

## Signing everything

Remembering `-S` on every commit does not work. `commit.gpgSign` makes it the default.

```console runnable
$ git config set --local commit.gpgSign true

$ echo "The cheese stall opens at seven." >> yard.md

$ git commit -q -a -m "yard: note the cheese stall"

$ echo "The bread stall opens at eight." >> yard.md

$ git commit -q -a --no-gpg-sign -m "yard: note the bread stall"

$ git log --format="%h %G? [%GS]" -3
90a2ff7 N []
fc9b8a7 G [Day Baker <day@yard.example>]
c3b814e G [Day Baker <day@yard.example>]
```

The first commit was signed without being asked. The second used `--no-gpg-sign`, which is the escape hatch for the times signing is not wanted or not possible — a machine with no key, or a commit being made by a script.

`tag.gpgSign` does the same for tags. Neither of them changes anything about commits already made: signing is a property of the object, decided when it is written.

## Where everything ended up

```console runnable
$ git log --oneline -3
90a2ff7 yard: note the bread stall
fc9b8a7 yard: note the cheese stall
c3b814e yard: note the jam stall

$ git tag
v1.0.0

$ ls ~/lab/signing-and-releases/gpg
book
keyring
```

Two signed commits, one unsigned, one signed tag, and a keyring that can be deleted along with the lab.

What none of this has done yet is decide whether a signature is worth anything. `gpg` said `[ultimate]` because the key was made here; a signature from somebody else is a different question, and so is a key that has expired or been revoked. That is for [[hooks-and-policy]] to enforce and for the rest of this module to answer. SSH keys can sign the same objects without any of this machinery, which is the next lesson.

## Practice

```task
id: gpg-make-a-key
title: Make a key that lives in the lab
goal: |
  In the lab, make a keyring folder called `keyring` next to `book`, make it readable only by you, and point `GNUPGHOME` at it.

  Then make a signing key for `Day Baker <day@yard.example>`, using the `ed25519` algorithm, for signing only, with no expiry and no passphrase.

  Write what `gpg` lists for that key, in the long key id format, into `../key.txt`.
hints:
  - '`mkdir -p ~/lab/signing-and-releases/keymaking/keyring` then `chmod 700` on it.'
  - '`export GNUPGHOME=~/lab/signing-and-releases/keymaking/keyring` has to come before any `gpg` command.'
  - 'The four arguments are the user id, `ed25519`, `sign` and `never`; `--batch --passphrase ""` keeps it from asking.'
  - '`gpg --list-secret-keys --keyid-format=long > ../key.txt` records it.'
setup: |
  GPGD_DIR=/home/learner/lab/signing-and-releases/keymaking
  @include shared/gpg-signing-start.sh
checks:
  - name: The key is there, with its secret half
    run: "grep -o 'sec   ed25519' /home/learner/lab/signing-and-releases/keymaking/key.txt"
    expect: "sec   ed25519"
  - name: And it belongs to the right person
    run: "grep -o 'Day Baker <day@yard.example>' /home/learner/lab/signing-and-releases/keymaking/key.txt"
    expect: "Day Baker <day@yard.example>"
  - name: The keyring is in the lab and nobody else can read it
    run: "stat -c '%a' /home/learner/lab/signing-and-releases/keymaking/keyring"
    expect: "700"
  - name: gpg really has one secret key there
    run: "GNUPGHOME=/home/learner/lab/signing-and-releases/keymaking/keyring gpg --list-secret-keys --with-colons | grep -c '^sec:'"
    expect: "1"
solution: |
  mkdir -p ~/lab/signing-and-releases/keymaking/keyring
  chmod 700 ~/lab/signing-and-releases/keymaking/keyring
  export GNUPGHOME=~/lab/signing-and-releases/keymaking/keyring
  gpg --batch --passphrase '' --quick-generate-key 'Day Baker <day@yard.example>' ed25519 sign never
  cd ~/lab/signing-and-releases/keymaking/book
  gpg --list-secret-keys --keyid-format=long > ../key.txt
  cat ../key.txt
```

```task
id: gpg-sign-a-commit
title: Sign one commit and read it back
goal: |
  In the lab, make the same throwaway key as before in a `keyring` folder next to `book`, point Git at it with `user.signingKey`, then add the line `The jam stall opens at six.` to `yard.md` and commit it, signed, with the message `yard: note the jam stall`.

  Write what `git log --show-signature -1` prints into `../signature.txt`, and one line per commit of the last three, each giving the short name, the signature character and the signer in square brackets, into `../summary.txt`.
hints:
  - 'The key is made exactly as before, with `GNUPGHOME` pointing inside this lab folder.'
  - '`git config set --local user.signingKey day@yard.example` is enough to name it.'
  - '`-S` on the commit, or nothing is signed.'
  - 'The summary line is `git log --format="%h %G? [%GS]" -3 > ../summary.txt`.'
setup: |
  GPGD_DIR=/home/learner/lab/signing-and-releases/signedwork
  @include shared/gpg-signing-start.sh
checks:
  - name: gpg called it a good signature
    run: "grep -o 'Good signature from \"Day Baker <day@yard.example>\"' /home/learner/lab/signing-and-releases/signedwork/signature.txt"
    expect: "Good signature from \"Day Baker <day@yard.example>\""
  - name: The commit it signed is the new one
    run: "grep -o 'yard: note the jam stall' /home/learner/lab/signing-and-releases/signedwork/signature.txt"
    expect: "yard: note the jam stall"
  - name: Only the newest of the three is signed
    run: "cut -d' ' -f2 /home/learner/lab/signing-and-releases/signedwork/summary.txt"
    expect: |
      G
      N
      N
  - name: And the signature is inside the commit object
    run: "cd /home/learner/lab/signing-and-releases/signedwork/book && git cat-file -p HEAD | grep -c '^gpgsig '"
    expect: "1"
solution: |
  mkdir -p ~/lab/signing-and-releases/signedwork/keyring
  chmod 700 ~/lab/signing-and-releases/signedwork/keyring
  export GNUPGHOME=~/lab/signing-and-releases/signedwork/keyring
  gpg --batch --passphrase '' --quick-generate-key 'Day Baker <day@yard.example>' ed25519 sign never
  cd ~/lab/signing-and-releases/signedwork/book
  git config set --local user.signingKey day@yard.example
  printf '%s\n' 'The jam stall opens at six.' >> yard.md
  git commit -q -a -S -m 'yard: note the jam stall'
  git log --show-signature -1 > ../signature.txt 2>&1
  git log --format="%h %G? [%GS]" -3 > ../summary.txt
  cat ../signature.txt ../summary.txt
```

```task
id: gpg-sign-a-tag
title: Sign a release
goal: |
  In the lab, make the same throwaway key and point Git at it, then make a signed tag called `v1.0.0` on the tip of `main` with the message `The first opening.`

  Write what `git tag -v v1.0.0` prints into `../verified.txt`, and the whole tag object into `../object.txt`.
hints:
  - '`git tag -s v1.0.0 -m "The first opening."` signs it; `-a` would not.'
  - '`git tag -v v1.0.0 > ../verified.txt 2>&1` catches both streams, because gpg writes to the second.'
  - '`git cat-file -p v1.0.0 > ../object.txt` shows where the signature is kept.'
setup: |
  GPGD_DIR=/home/learner/lab/signing-and-releases/signedtags
  @include shared/gpg-signing-start.sh
checks:
  - name: The tag verifies
    run: "grep -o 'Good signature from \"Day Baker <day@yard.example>\"' /home/learner/lab/signing-and-releases/signedtags/verified.txt"
    expect: "Good signature from \"Day Baker <day@yard.example>\""
  - name: And the verification names the tag
    run: "grep -o '^tag v1.0.0' /home/learner/lab/signing-and-releases/signedtags/verified.txt"
    expect: "tag v1.0.0"
  - name: The signature is part of the tag object
    run: "grep -c 'BEGIN PGP SIGNATURE' /home/learner/lab/signing-and-releases/signedtags/object.txt"
    expect: "1"
  - name: The message is still there too
    run: "grep -o 'The first opening.' /home/learner/lab/signing-and-releases/signedtags/object.txt"
    expect: "The first opening."
solution: |
  mkdir -p ~/lab/signing-and-releases/signedtags/keyring
  chmod 700 ~/lab/signing-and-releases/signedtags/keyring
  export GNUPGHOME=~/lab/signing-and-releases/signedtags/keyring
  gpg --batch --passphrase '' --quick-generate-key 'Day Baker <day@yard.example>' ed25519 sign never
  cd ~/lab/signing-and-releases/signedtags/book
  git config set --local user.signingKey day@yard.example
  git tag -s v1.0.0 -m 'The first opening.'
  git tag -v v1.0.0 > ../verified.txt 2>&1
  git cat-file -p v1.0.0 > ../object.txt
  cat ../verified.txt ../object.txt
```

```task
id: gpg-sign-everything
title: Make signing the default, then skip it
goal: |
  In the lab, make the same throwaway key, point Git at it, and set this repository to sign every commit without being asked.

  Then make two commits: add the line `The cheese stall opens at seven.` to `yard.md` and commit it with the message `yard: note the cheese stall`, and add the line `The bread stall opens at eight.` and commit it with the message `yard: note the bread stall`, this second one deliberately unsigned.

  Write one line per commit for the last three, each giving the short name, the signature character and the signer in square brackets, into `../summary.txt`.
hints:
  - '`git config set --local commit.gpgSign true` is the setting.'
  - 'Neither commit needs `-S` once that is set.'
  - '`--no-gpg-sign` is how the second one opts out.'
  - '`git log --format="%h %G? [%GS]" -3 > ../summary.txt`.'
setup: |
  GPGD_DIR=/home/learner/lab/signing-and-releases/alwayssigning
  @include shared/gpg-signing-start.sh
checks:
  - name: Newest unsigned, the one before it signed, the one before that not
    run: "cut -d' ' -f2 /home/learner/lab/signing-and-releases/alwayssigning/summary.txt"
    expect: |
      N
      G
      N
  - name: The signed one names the signer
    run: "grep -c 'Day Baker <day@yard.example>' /home/learner/lab/signing-and-releases/alwayssigning/summary.txt"
    expect: "1"
  - name: Both commits were made
    run: "cd /home/learner/lab/signing-and-releases/alwayssigning/book && git log --format=%s -2"
    expect: |
      yard: note the bread stall
      yard: note the cheese stall
  - name: And the setting is on
    run: "cd /home/learner/lab/signing-and-releases/alwayssigning/book && git config get commit.gpgSign"
    expect: "true"
solution: |
  mkdir -p ~/lab/signing-and-releases/alwayssigning/keyring
  chmod 700 ~/lab/signing-and-releases/alwayssigning/keyring
  export GNUPGHOME=~/lab/signing-and-releases/alwayssigning/keyring
  gpg --batch --passphrase '' --quick-generate-key 'Day Baker <day@yard.example>' ed25519 sign never
  cd ~/lab/signing-and-releases/alwayssigning/book
  git config set --local user.signingKey day@yard.example
  git config set --local commit.gpgSign true
  printf '%s\n' 'The cheese stall opens at seven.' >> yard.md
  git commit -q -a -m 'yard: note the cheese stall'
  printf '%s\n' 'The bread stall opens at eight.' >> yard.md
  git commit -q -a --no-gpg-sign -m 'yard: note the bread stall'
  git log --format="%h %G? [%GS]" -3 > ../summary.txt
  cat ../summary.txt
```

```quiz
id: gpg-author-vs-signature
question: "A commit's author line says `Day Baker <day@yard.example>`. What does that prove?"
options:
  - id: a
    text: "That Day Baker wrote it"
  - id: b
    text: "Nothing: the author line is whatever `user.name` and `user.email` were set to"
    correct: true
  - id: c
    text: "That Day Baker's key was available when it was committed"
  - id: d
    text: "That the commit was signed"
explanation: "The author and committer lines are copied from settings anyone can change. Only a signature is tied to something that cannot simply be typed in, which is why `%G?` and `git verify-commit` exist as separate questions from who the commit says wrote it."
```

```quiz
id: gpg-where-the-signature-lives
question: "Where is a commit's GPG signature stored?"
options:
  - id: a
    text: "In a `gpgsig` header inside the commit object"
    correct: true
  - id: b
    text: "In a file under `.git/signatures/`"
  - id: c
    text: "In the tag object that points at the commit"
  - id: d
    text: "In the reflog entry for the commit"
explanation: "It is a header in the object, so it is covered by the commit's own name and travels with the commit through every clone, fetch and push. It also means a signature cannot be added later without rewriting the commit."
```

```quiz
id: gpg-g-question
question: "`git log --format=%G?` prints `N` for a commit. What does that mean?"
options:
  - id: a
    text: "The signature is bad"
  - id: b
    text: "The signature is good but the key is not trusted"
  - id: c
    text: "There is no signature"
    correct: true
  - id: d
    text: "The signing key has expired"
explanation: "`N` means no signature at all. `G` is good, `B` is bad, `U` is good with unknown trust, and `E` means the signature could not be checked. A script that wants signed commits must treat `N` as a failure rather than as silence."
```

```quiz
id: gpg-verify-unsigned
question: "`git verify-commit` is run on a commit that was never signed. What happens?"
options:
  - id: a
    text: "It prints a warning and exits zero"
  - id: b
    text: "It prints nothing and exits non-zero"
    correct: true
  - id: c
    text: "It signs the commit"
  - id: d
    text: "It falls back to checking the author line"
explanation: "There is nothing to verify, so it fails. That is what makes it usable in a script: a command that succeeded means a signature was present and good, and nothing else does."
```

```quiz
id: gpg-gnupghome
question: "Why does the lab set `GNUPGHOME` before running `gpg`?"
options:
  - id: a
    text: "Because `gpg` cannot make ed25519 keys otherwise"
  - id: b
    text: "To keep the throwaway key inside the lab folder instead of the account's own keyring"
    correct: true
  - id: c
    text: "Because Git only reads keys from that variable"
  - id: d
    text: "To avoid needing a passphrase"
explanation: "`GNUPGHOME` names the folder `gpg` keeps everything in. Pointing it inside the lab means the practice key is deleted along with the lab and never mixes with real ones. The missing passphrase is a separate choice, made with `--passphrase` at generation time."
```
