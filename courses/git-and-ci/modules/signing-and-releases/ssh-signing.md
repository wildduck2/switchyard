---
id: ssh-signing
title: "Signing with SSH"
summary: "An SSH key is already on most machines, already used to reach the server, and Git can sign with it too. This lesson makes a disposable SSH key inside the lab, sets `gpg.format` to ssh, signs commits and tags with it, and then writes the file that decides whose signatures count."
minutes: 80
objectives:
  - "Make a disposable SSH signing key with `ssh-keygen` inside the lab"
  - "Switch Git to SSH signatures with `gpg.format` and `user.signingKey`"
  - "Sign a commit with `git commit -S` and a tag with `git tag -s`"
  - "Write an allowed signers file and point `gpg.ssh.allowedSignersFile` at it"
  - "Read the result with `git log --show-signature`, `git verify-commit` and the `%G?` format"
  - "See that the file, not the commit, decides which principal a key belongs to"
  - "Restrict a key to the git namespace with the `namespaces` option"
sources:
  - title: "git-config(1), gpg.format"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-gpgformat
  - title: "git-config(1), gpg.ssh.allowedSignersFile"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-gpgsshallowedSignersFile
  - title: "git-commit(1), --gpg-sign"
    url: https://git-scm.com/docs/git-commit#Documentation/git-commit.txt--Skeyid
resources:
  - title: "ssh-keygen(1), ALLOWED SIGNERS"
    url: https://man.openbsd.org/ssh-keygen.1#ALLOWED_SIGNERS
    kind: reference
    note: "The exact format of the file Git reads, including the options a line may carry."
  - title: "ssh-keygen(1), -Y sign and -Y verify"
    url: https://man.openbsd.org/ssh-keygen.1#Y~4
    kind: reference
    note: "The signing machinery Git borrows, and what a namespace is for."
---

## The key is already there

The previous lesson signed with OpenPGP. It works, and on some projects it is what people expect, but it asks for a second kind of key, a second program and a second place to keep it.

Most people pushing to a server already have an SSH key. Since version 2.34 Git can sign with that key instead. The key does not change: the same private file that proves who is connecting can also prove who wrote a commit. Only the setting changes.

Two settings, in fact. `gpg.format` picks the signature format, and `user.signingKey` names the key. With OpenPGP the key was named by its identity; with SSH it is named by a path to the public half.

There is a third piece, and it is the part that surprises people. OpenPGP carries an identity inside the key itself, so verification can say who signed. An SSH key carries nothing but a comment that anyone can edit. So Git needs a separate file that says which key belongs to whom, and until that file exists Git cannot verify anything at all. That file is the lesson's second half.

The lab starts with one repository, three commits and no keys anywhere.

```console runnable
$ cd ~/lab/signing-and-releases/ssh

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

Nothing is signed, so `%G?` is `N` on all three.

## Making a key for signing only

The key here is made inside the lab folder, so it can be thrown away with the lab and never touches the key the account already uses for anything else. `-N ""` gives it an empty passphrase, which is fine for a key that exists for one lesson and wrong for a key that exists for anything else.

```console runnable
$ mkdir -p ../keys

$ chmod 700 ../keys

$ ssh-keygen -t ed25519 -C "day@yard.example" -N "" -f ../keys/signing
Generating public/private ed25519 key pair.
Your identification has been saved in ../keys/signing
Your public key has been saved in ../keys/signing.pub
The key fingerprint is:
SHA256:wa9Wd4uef0LmsOYBSO3hCqorseTt49s1+cMd1KxBy7k day@yard.example
The key's randomart image is:
+--[ED25519 256]--+
|                 |
|       . . .     |
|        + = =    |
|       . * B o   |
|      . S B = .  |
|..   . ..+ E.oo. |
|oo. .  += . +*.  |
|o. +. ..oo oooo .|
| .==o.   ..o+..o |
+----[SHA256]-----+

$ ls ../keys
signing
signing.pub

$ cat ../keys/signing.pub
ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIH7YGCCfZ1vt4SwfceHbq5ItHf4j6+LfjoOsQRZeRcyW day@yard.example
```

Two files. `signing` is the private half, which `ssh-keygen` writes readable only by you; `signing.pub` is the public half, a single line of three fields: the algorithm, the key itself, and the comment. The comment is the string passed to `-C`, and it is only a comment — nothing checks it.

The randomart block is a picture of the fingerprint. It exists so a person can notice at a glance that a key changed, and nothing reads it.

## Pointing Git at the key

```console runnable
$ git config set --local gpg.format ssh

$ git config set --local user.signingKey ~/lab/signing-and-releases/ssh/keys/signing.pub

$ git config get gpg.format
ssh

$ git config get user.signingKey
/home/learner/lab/signing-and-releases/ssh/keys/signing.pub
```

`gpg.format` has three possible values: `openpgp`, which is the default and what the previous lesson used; `ssh`; and `x509`. Setting it to `ssh` makes Git call `ssh-keygen -Y sign` instead of `gpg`.

`user.signingKey` is the path to the **public** half. That reads oddly — signing needs the private half — but Git hands the public key to `ssh-keygen`, which finds the matching private key beside it or in the agent. Git expanded the tilde when it stored the value, which is why reading it back gives the full path.

A literal key is allowed too: setting `user.signingKey` to the text of the public key, starting with the algorithm name, works just as well as a path and is sometimes easier to put in a configuration file.

## Signing a commit

```console runnable
$ echo "The jam stall opens at six." >> yard.md

$ git commit -q -a -S -m "yard: note the jam stall"
```

No output, which is the whole point: with SSH there is no passphrase prompt, no agent to unlock, nothing to confirm. The commit is signed and that is that.

## Nothing can be verified yet

```console runnable
$ git log --show-signature -1
error: gpg.ssh.allowedSignersFile needs to be configured and exist for ssh signature verification
commit 051a579c5d8af7e36ffff4c765537c5d83a25c5a
No signature
Author: Day Baker <day@yard.example>
Date:   Tue Oct 20 12:41:53 2026 +0000

    yard: note the jam stall

$ git log --format="%h %G? [%GS]" -2
error: gpg.ssh.allowedSignersFile needs to be configured and exist for ssh signature verification
051a579 N []
86b8037 N []
```

The commit is signed. Git cannot tell you anything about it.

`gpg.ssh.allowedSignersFile needs to be configured and exist for ssh signature verification` is Git saying it has no idea which keys are trustworthy, so it refuses to guess. `--show-signature` reports `No signature`, and `%G?` is `N`, the same answer it would give for a commit that was never signed at all.

This is the important difference from OpenPGP. There, a key in the keyring carries a user id, so verification has something to say even before anyone decides to trust it. An SSH public key is a bare string. Something outside it has to say who it belongs to.

## The allowed signers file

The file is one key per line, in the format OpenSSH uses: a principal, optional comma-separated options, then the public key. The principal is normally an email address, and it is what verification will report.

```console runnable
$ echo "day@yard.example $(cat ../keys/signing.pub)" > ../keys/allowed_signers

$ cat ../keys/allowed_signers
day@yard.example ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIH7YGCCfZ1vt4SwfceHbq5ItHf4j6+LfjoOsQRZeRcyW day@yard.example

$ git config set --local gpg.ssh.allowedSignersFile ~/lab/signing-and-releases/ssh/keys/allowed_signers
```

The line is the address followed by the whole public key, comment and all. The comment at the end is ignored; it is there because it came along with the key.

```console runnable
$ git log --show-signature -1
commit 051a579c5d8af7e36ffff4c765537c5d83a25c5a
Good "git" signature for day@yard.example with ED25519 key SHA256:wa9Wd4uef0LmsOYBSO3hCqorseTt49s1+cMd1KxBy7k
Author: Day Baker <day@yard.example>
Date:   Tue Oct 20 12:41:53 2026 +0000

    yard: note the jam stall

$ git log --format="%h %G? [%GS]" -2
051a579 G [day@yard.example]
86b8037 N []

$ git verify-commit HEAD
Good "git" signature for day@yard.example with ED25519 key SHA256:wa9Wd4uef0LmsOYBSO3hCqorseTt49s1+cMd1KxBy7k
```

Now `git log --show-signature` has a verdict: `Good "git" signature for day@yard.example`, with the key's fingerprint. `%G?` is `G` and `%GS`, the signer, is the principal from the file. `git verify-commit` prints the same line on its own, and exits 0.

## Where the signature lives

```console runnable
$ git cat-file -p HEAD | head -6
tree 28a9d105d5d08675cf452922a24ed72d0a7731b0
parent 86b8037986c7be920dab841ae4d7b108491b6175
author Day Baker <day@yard.example> 1792500113 +0000
committer Day Baker <day@yard.example> 1792500113 +0000
gpgsig -----BEGIN SSH SIGNATURE-----
 U1NIU0lHAAAAAQAAADMAAAALc3NoLWVkMjU1MTkAAAAgftgYIJ9nW+3hLB9x4durki0d/i
```

The same `gpgsig` header the previous lesson found, with a different payload: an SSH signature instead of a PGP one. Git did not invent a new header for this. The signature is still part of the commit object, still covered by the commit's own hash, and still indented by one space on every line after the first.

## Signing a tag

```console runnable
$ git tag -s v1.0.0 -m "The first opening."

$ git tag -v v1.0.0
Good "git" signature for day@yard.example with ED25519 key SHA256:wa9Wd4uef0LmsOYBSO3hCqorseTt49s1+cMd1KxBy7k
object 051a579c5d8af7e36ffff4c765537c5d83a25c5a
type commit
tag v1.0.0
tagger Day Baker <day@yard.example> 1792500113 +0000

The first opening.
```

`git tag -s` signs the tag object. `git tag -v` verifies it and then prints it, which is the opposite order from the GPG lesson — there, `gpg` wrote its verdict to the error stream after Git had printed the object. Here `ssh-keygen` answers first.

The tag object is unchanged in shape: object, type, tag, tagger, a blank line, the message, and then the signature after it.

## The file decides who the key belongs to

This is worth doing by hand, because it is the one thing about SSH signing that catches people out.

```console runnable
$ echo "night@yard.example $(cat ../keys/signing.pub)" > ../keys/allowed_signers

$ git verify-commit HEAD
Good "git" signature for night@yard.example with ED25519 key SHA256:wa9Wd4uef0LmsOYBSO3hCqorseTt49s1+cMd1KxBy7k

$ git log --format="%h %G? [%GS]" -1
051a579 G [night@yard.example]
```

Nothing about the commit changed. The signature is the same bytes, made by the same key, over the same object. Only the allowed signers file changed — and now Git reports that the commit was signed by `night@yard.example`.

What `git verify-commit` answers is: *this key made this signature, and my file says this key belongs to that principal.* It never says *the person in the author line signed this.* Comparing the principal against the commit's author is a separate check, and it is one the hosting service or a hook has to make. [[hooks-and-policy]] is where that check would live.

## A key nobody vouched for

```console runnable
$ ssh-keygen -q -t ed25519 -C "night@yard.example" -N "" -f ../keys/other

$ echo "night@yard.example $(cat ../keys/other.pub)" > ../keys/allowed_signers

$ git verify-commit HEAD
Good "git" signature with ED25519 key SHA256:wa9Wd4uef0LmsOYBSO3hCqorseTt49s1+cMd1KxBy7k
No principal matched.

$ git log --format="%h %G? [%GS]" -1
051a579 U []
```

Two lines, and they say different things. `Good "git" signature with ED25519 key SHA256:…` — no principal this time — means the signature itself is intact: these bytes really were signed by the key whose fingerprint that is. `No principal matched.` means that key is not in the file, so Git has nobody to attribute it to. The exit status is 1.

`%G?` is `U`, which the previous lesson met as *good signature, unknown validity*. For SSH it means exactly this case: the mathematics is fine, the trust is missing.

## Keeping a key to one job

A line in the allowed signers file may carry options, and the useful one here is `namespaces`. Git signs in the namespace `git`, and `ssh-keygen -Y sign` can be used for anything else with any other namespace. Restricting a line keeps a key that was listed for signing commits from counting as a valid signature on, say, a file.

The option value must be in double quotes. Without them `ssh-keygen` reports a missing start quote and refuses the whole file.

```console runnable
$ echo "day@yard.example namespaces=\"git\" $(cat ../keys/signing.pub)" > ../keys/allowed_signers

$ git verify-commit HEAD
Good "git" signature for day@yard.example with ED25519 key SHA256:wa9Wd4uef0LmsOYBSO3hCqorseTt49s1+cMd1KxBy7k

$ echo "day@yard.example namespaces=\"file\" $(cat ../keys/signing.pub)" > ../keys/allowed_signers

$ git verify-commit HEAD
Could not verify signature.
/home/learner/lab/signing-and-releases/ssh/keys/allowed_signers:1: key is not permitted for use in signature namespace "git"

$ echo "day@yard.example $(cat ../keys/signing.pub)" > ../keys/allowed_signers
```

With `namespaces="git"` the commit verifies exactly as before. With `namespaces="file"` the same key, the same signature and the same commit give `Could not verify signature.` and a line naming the file, the line number and the reason: the key is not permitted in the namespace `git`.

Several namespaces go on one line, comma-separated inside the quotes. Other options exist — `cert-authority` for a key that signs other keys, and `valid-after` and `valid-before` for a key that was only in use for a while, which the next lesson uses.

## Signing everything

```console runnable
$ git config set --local commit.gpgSign true

$ echo "The cheese stall opens at seven." >> yard.md

$ git commit -q -a -m "yard: note the cheese stall"

$ echo "The bread stall opens at eight." >> yard.md

$ git commit -q -a --no-gpg-sign -m "yard: note the bread stall"

$ git log --format="%h %G? [%GS]" -4
348e2c5 N []
64f41c3 G [day@yard.example]
051a579 G [day@yard.example]
86b8037 N []
```

`commit.gpgSign` is named for OpenPGP, because it predates SSH signing, but it turns on signing whatever `gpg.format` says. There is no separate setting. `--no-gpg-sign` opts one commit out, and the fourth line shows the result: the newest commit is `N`, the two before it are `G`, and the one from the fixture is still `N`.

`tag.gpgSign` does the same for tags.

## Where everything ended up

```console runnable
$ git tag
v1.0.0

$ ls ../keys
allowed_signers
other
other.pub
signing
signing.pub

$ git config list --local | grep -E "^(gpg|commit|user.signing)"
user.signingkey=/home/learner/lab/signing-and-releases/ssh/keys/signing.pub
gpg.format=ssh
gpg.ssh.allowedsignersfile=/home/learner/lab/signing-and-releases/ssh/keys/allowed_signers
commit.gpgsign=true
```

Four settings, one tag, and a keys folder holding two key pairs and the file that says which of them counts.

Throwing the lab away throws the keys away with it. That is the one thing to copy from this lesson into real work: a signing key made for an experiment should live somewhere it can be deleted without thinking about it.

## Practice

```task
id: ssh-make-a-key
title: Make an SSH key and point Git at it
goal: |
  In the lab, make a folder called `keys` next to `book`, and in it make an ed25519 SSH key pair called `signing`, with the comment `day@yard.example` and no passphrase.

  Then set this repository to use SSH signatures and to sign with that key.

  Write the repository's own settings whose names start with `gpg` or `user.signing` into `../config.txt`.
hints:
  - '`ssh-keygen -t ed25519 -C "day@yard.example" -N "" -f ~/lab/signing-and-releases/sshkeys/keys/signing` makes the pair.'
  - '`git config set --local gpg.format ssh` picks the format.'
  - '`user.signingKey` is the path to the public half, the file ending in `.pub`.'
  - '`git config list --local | grep -E "^(gpg|user.signing)" > ../config.txt` records them.'
setup: |
  SSHS_DIR=/home/learner/lab/signing-and-releases/sshkeys
  @include shared/ssh-signing-start.sh
checks:
  - name: The repository signs with SSH
    run: "grep -o '^gpg.format=ssh' /home/learner/lab/signing-and-releases/sshkeys/config.txt"
    expect: "gpg.format=ssh"
  - name: And it signs with the key in the lab
    run: "grep -o 'signingkey=.*/sshkeys/keys/signing.pub' /home/learner/lab/signing-and-releases/sshkeys/config.txt"
    expect: "signingkey=/home/learner/lab/signing-and-releases/sshkeys/keys/signing.pub"
  - name: The public half is an ed25519 key
    run: "cut -d' ' -f1 /home/learner/lab/signing-and-releases/sshkeys/keys/signing.pub"
    expect: "ssh-ed25519"
  - name: And the private half is readable only by its owner
    run: "stat -c '%a' /home/learner/lab/signing-and-releases/sshkeys/keys/signing"
    expect: "600"
solution: |
  mkdir -p ~/lab/signing-and-releases/sshkeys/keys
  cd ~/lab/signing-and-releases/sshkeys/book
  ssh-keygen -t ed25519 -C "day@yard.example" -N "" -f ../keys/signing
  git config set --local gpg.format ssh
  git config set --local user.signingKey ~/lab/signing-and-releases/sshkeys/keys/signing.pub
  git config list --local | grep -E "^(gpg|user.signing)" > ../config.txt
  cat ../config.txt
```

```task
id: ssh-sign-a-commit
title: Sign a commit and make it verifiable
goal: |
  In the lab, make the same `keys/signing` key pair as before and set the repository to sign with it.

  Add the line `The jam stall opens at six.` to `yard.md` and commit it, signed, with the message `yard: note the jam stall`.

  Then write an allowed signers file at `../keys/allowed_signers` giving that key to the principal `day@yard.example`, point the repository at it, and write what `git log --show-signature -1` prints into `../signature.txt`, and one line per commit of the last three, each giving the short name, the signature character and the signer in square brackets, into `../summary.txt`.
hints:
  - 'The key and the two settings are made exactly as in the previous task.'
  - '`-S` on the commit, or nothing is signed.'
  - 'The allowed signers line is the principal, a space, then the whole contents of the public key file.'
  - '`gpg.ssh.allowedSignersFile` is the setting that points at it, and verification fails without it.'
  - 'The summary line is `git log --format="%h %G? [%GS]" -3 > ../summary.txt`.'
setup: |
  SSHS_DIR=/home/learner/lab/signing-and-releases/sshcommits
  @include shared/ssh-signing-start.sh
checks:
  - name: The signature verifies, and names the signer
    run: "grep -o 'Good \"git\" signature for day@yard.example' /home/learner/lab/signing-and-releases/sshcommits/signature.txt"
    expect: "Good \"git\" signature for day@yard.example"
  - name: The commit it signed is the new one
    run: "grep -o 'yard: note the jam stall' /home/learner/lab/signing-and-releases/sshcommits/signature.txt"
    expect: "yard: note the jam stall"
  - name: Only the newest of the three is signed
    run: "cut -d' ' -f2 /home/learner/lab/signing-and-releases/sshcommits/summary.txt"
    expect: |
      G
      N
      N
  - name: And the signature inside the commit is an SSH one
    run: "cd /home/learner/lab/signing-and-releases/sshcommits/book && git cat-file -p HEAD | grep -c '^gpgsig -----BEGIN SSH SIGNATURE-----'"
    expect: "1"
solution: |
  mkdir -p ~/lab/signing-and-releases/sshcommits/keys
  cd ~/lab/signing-and-releases/sshcommits/book
  ssh-keygen -q -t ed25519 -C "day@yard.example" -N "" -f ../keys/signing
  git config set --local gpg.format ssh
  git config set --local user.signingKey ~/lab/signing-and-releases/sshcommits/keys/signing.pub
  printf '%s\n' 'The jam stall opens at six.' >> yard.md
  git commit -q -a -S -m 'yard: note the jam stall'
  echo "day@yard.example $(cat ../keys/signing.pub)" > ../keys/allowed_signers
  git config set --local gpg.ssh.allowedSignersFile ~/lab/signing-and-releases/sshcommits/keys/allowed_signers
  git log --show-signature -1 > ../signature.txt 2>&1
  git log --format="%h %G? [%GS]" -3 > ../summary.txt
  cat ../signature.txt ../summary.txt
```

```task
id: ssh-sign-a-tag
title: Sign a release with the same key
goal: |
  In the lab, make the same `keys/signing` key pair, set the repository to sign with it, and write the allowed signers file giving that key to `day@yard.example`.

  Then make a signed tag called `v1.0.0` on the tip of `main`, with the message `The first opening.`

  Write what `git tag -v v1.0.0` prints into `../verified.txt`, and the whole tag object into `../object.txt`.
hints:
  - '`git tag -s v1.0.0 -m "The first opening."` signs it; `-a` would not.'
  - 'Verification needs the allowed signers file, exactly as a commit does.'
  - '`git tag -v v1.0.0 > ../verified.txt 2>&1` catches both streams.'
  - '`git cat-file -p v1.0.0 > ../object.txt` shows where the signature is kept.'
setup: |
  SSHS_DIR=/home/learner/lab/signing-and-releases/sshtagging
  @include shared/ssh-signing-start.sh
checks:
  - name: The tag verifies, and names the signer
    run: "grep -o 'Good \"git\" signature for day@yard.example' /home/learner/lab/signing-and-releases/sshtagging/verified.txt"
    expect: "Good \"git\" signature for day@yard.example"
  - name: And the verification names the tag
    run: "grep -o '^tag v1.0.0' /home/learner/lab/signing-and-releases/sshtagging/verified.txt"
    expect: "tag v1.0.0"
  - name: The signature is part of the tag object
    run: "grep -c 'BEGIN SSH SIGNATURE' /home/learner/lab/signing-and-releases/sshtagging/object.txt"
    expect: "1"
  - name: The message is still there too
    run: "grep -o 'The first opening.' /home/learner/lab/signing-and-releases/sshtagging/object.txt"
    expect: "The first opening."
solution: |
  mkdir -p ~/lab/signing-and-releases/sshtagging/keys
  cd ~/lab/signing-and-releases/sshtagging/book
  ssh-keygen -q -t ed25519 -C "day@yard.example" -N "" -f ../keys/signing
  git config set --local gpg.format ssh
  git config set --local user.signingKey ~/lab/signing-and-releases/sshtagging/keys/signing.pub
  echo "day@yard.example $(cat ../keys/signing.pub)" > ../keys/allowed_signers
  git config set --local gpg.ssh.allowedSignersFile ~/lab/signing-and-releases/sshtagging/keys/allowed_signers
  git tag -s v1.0.0 -m 'The first opening.'
  git tag -v v1.0.0 > ../verified.txt 2>&1
  git cat-file -p v1.0.0 > ../object.txt
  cat ../verified.txt ../object.txt
```

```task
id: ssh-the-file-decides
title: Take the key out of the file
goal: |
  In the lab, make the same `keys/signing` key pair, set the repository to sign with it, write the allowed signers file giving that key to `day@yard.example`, and commit the line `The jam stall opens at six.` added to `yard.md`, signed, with the message `yard: note the jam stall`.

  Write the short name, the signature character and the signer in square brackets for that commit into `../mine.txt`.

  Then make a second key pair called `keys/other`, with the comment `night@yard.example` and no passphrase, and replace the allowed signers file with a single line giving **that** key to `night@yard.example` — so the key that actually signed is no longer listed at all.

  Write the same one-line summary into `../unknown.txt`, and what `git verify-commit HEAD` prints into `../error.txt`.
hints:
  - 'The first half is the signing task again; `../mine.txt` should say `G`.'
  - '`ssh-keygen -q -t ed25519 -C "night@yard.example" -N "" -f ../keys/other` makes the second pair.'
  - 'Replacing the file means `>`, not `>>`: the signing key must not be in it.'
  - '`git verify-commit HEAD > ../error.txt 2>&1` catches both streams, and exits non-zero.'
setup: |
  SSHS_DIR=/home/learner/lab/signing-and-releases/sshsigners
  @include shared/ssh-signing-start.sh
checks:
  - name: With its own key listed, the commit is good
    run: "cut -d' ' -f2 /home/learner/lab/signing-and-releases/sshsigners/mine.txt"
    expect: "G"
  - name: And it is attributed to the principal in the file
    run: "cut -d' ' -f3- /home/learner/lab/signing-and-releases/sshsigners/mine.txt"
    expect: "[day@yard.example]"
  - name: With another key listed instead, the signature is unknown
    run: "cut -d' ' -f2- /home/learner/lab/signing-and-releases/sshsigners/unknown.txt"
    expect: "U []"
  - name: And Git says the signature is intact but unclaimed
    run: "grep -o 'No principal matched.' /home/learner/lab/signing-and-releases/sshsigners/error.txt"
    expect: "No principal matched."
solution: |
  mkdir -p ~/lab/signing-and-releases/sshsigners/keys
  cd ~/lab/signing-and-releases/sshsigners/book
  ssh-keygen -q -t ed25519 -C "day@yard.example" -N "" -f ../keys/signing
  git config set --local gpg.format ssh
  git config set --local user.signingKey ~/lab/signing-and-releases/sshsigners/keys/signing.pub
  git config set --local gpg.ssh.allowedSignersFile ~/lab/signing-and-releases/sshsigners/keys/allowed_signers
  echo "day@yard.example $(cat ../keys/signing.pub)" > ../keys/allowed_signers
  printf '%s\n' 'The jam stall opens at six.' >> yard.md
  git commit -q -a -S -m 'yard: note the jam stall'
  git log --format="%h %G? [%GS]" -1 > ../mine.txt
  ssh-keygen -q -t ed25519 -C "night@yard.example" -N "" -f ../keys/other
  echo "night@yard.example $(cat ../keys/other.pub)" > ../keys/allowed_signers
  git log --format="%h %G? [%GS]" -1 > ../unknown.txt
  git verify-commit HEAD > ../error.txt 2>&1
  cat ../mine.txt ../unknown.txt ../error.txt
```

## Check yourself

```quiz
id: ssh-why-the-file
question: "Why does SSH signing need an allowed signers file when OpenPGP signing does not?"
options:
  - id: a
    text: "Because SSH signatures are weaker and need a second check."
  - id: b
    text: "Because an SSH public key carries no identity of its own, so something outside it has to say whose it is."
    correct: true
  - id: c
    text: "Because Git cannot read SSH private keys directly."
  - id: d
    text: "Because the file stores the fingerprints Git compares against."
explanation: "An OpenPGP key has user ids inside it. An SSH key is an algorithm, some bytes and a comment nobody checks, so the mapping from key to person lives in a file you write. Without that file Git refuses to verify at all and reports the commit as unsigned."
```

```quiz
id: ssh-what-g-means
question: "`git verify-commit` prints a good signature line with a fingerprint but no principal, then `No principal matched.`, and `%G?` is `U`. What happened?"
options:
  - id: a
    text: "The commit was altered after it was signed."
  - id: b
    text: "The key expired."
  - id: c
    text: "The signature is intact, but the key that made it is not listed in the allowed signers file."
    correct: true
  - id: d
    text: "`gpg.format` is still set to openpgp."
explanation: "The two lines answer two different questions. The signature checks out against the key embedded in it, which is what the fingerprint line says. The file has no line for that key, so Git has nobody to attribute it to, exits 1, and reports `U` for unknown."
```

```quiz
id: ssh-signing-key-path
question: "What should `user.signingKey` hold when `gpg.format` is ssh?"
options:
  - id: a
    text: "The path to the private key file."
  - id: b
    text: "The path to the public key file, or the text of the public key itself."
    correct: true
  - id: c
    text: "The key's fingerprint."
  - id: d
    text: "The email address in the key's comment."
explanation: "Git hands the public key to `ssh-keygen`, which finds the matching private half beside it or in the agent. A path ending in `.pub` is the usual form; the literal key text, starting with the algorithm name, works too and travels better in a configuration file."
```

```quiz
id: ssh-namespaces
question: "A line in the allowed signers file reads `day@yard.example namespaces=\"file\" ssh-ed25519 AAAA…`. What does `git verify-commit` say about a commit that key signed?"
options:
  - id: a
    text: "It verifies, because the key is listed."
  - id: b
    text: "It reports `Could not verify signature.` and says the key is not permitted in the git namespace."
    correct: true
  - id: c
    text: "It reports `No principal matched.`"
  - id: d
    text: "It warns, but exits 0."
explanation: "Git signs and verifies in the namespace `git`. A line restricted to `file` allows that key for file signatures only, so verification fails with the file name, the line number and the reason, and exits 1. Options must be double-quoted, or `ssh-keygen` rejects the whole file."
```
