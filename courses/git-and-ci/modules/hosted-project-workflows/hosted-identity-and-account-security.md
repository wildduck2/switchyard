---
id: hosted-identity-and-account-security
title: Accounts, keys and account security
summary: "A hosted account keeps three identities apart and only ever checks one of them against the other: the account you log in to, the key or token the connection is authenticated with, and the name and address written into every commit. This lesson separates all three on one machine — it matches a listed fingerprint to a key on disk, forges an author field to show that Git never checks it, finds the commits an account would not attribute to anybody, maps an old address with .mailmap, stores and revokes a token with git credential, and audits a two-factor fixture without logging in anywhere."
minutes: 50
objectives:
  - "Separate the account identity, the authentication identity and the commit identity, and say which of them Git verifies"
  - "Match a fingerprint on an account page to a key pair on disk with ssh-keygen -lf and -y"
  - "Read author and committer out of a commit, and show that Git accepts any address in either"
  - "Compare the author addresses in a history against an account's verified addresses"
  - "Write a .mailmap and say exactly which output it changes and which it does not"
  - "Store, read back and revoke a token with git credential, and say what rotating one does to the history"
  - "Audit an account fixture: a listed key, unverified authorship, two-factor state, recovery codes and their file mode"
sources:
  - title: "Pro Git, Account Setup and Configuration"
    url: https://git-scm.com/book/en/v2/GitHub-Account-Setup-and-Configuration
  - title: "gitmailmap(5)"
    url: https://git-scm.com/docs/gitmailmap
  - title: "git-credential(1)"
    url: https://git-scm.com/docs/git-credential
resources:
  - title: "ssh-keygen(1)"
    url: https://man.openbsd.org/ssh-keygen
    kind: reference
    note: "-l for a fingerprint, -y to derive a public key from a private one, -E to pick the hash."
  - title: "git-shortlog(1)"
    url: https://git-scm.com/docs/git-shortlog
    kind: reference
    note: "The command that made .mailmap worth having, and the one most people meet it through."
  - title: "git-check-mailmap(1)"
    url: https://git-scm.com/docs/git-check-mailmap
    kind: reference
    note: "Asks a .mailmap what one name and address map to, without going near a commit."
---

## Three identities, one of them checked

Push to a hosted repository and three different identities are involved.

The **account** is who you are to the service: a username, a password, a list of email addresses the service has or has not confirmed is yours. It lives in the service's database and not one byte of it is in the repository.

The **authentication identity** is what proves a connection belongs to that account: an SSH key, whose public half the account page lists as a fingerprint, or a token, which is a long string the service stores a hash of. This is the only identity the service actually checks when you push.

The **commit identity** is the `user.name` and `user.email` written into every commit you make, twice over — once as the author and once as the committer. Git writes down whatever you tell it to and checks nothing. A service can *link* a commit to an account afterwards by looking its author address up among the verified addresses, and that is the whole of the connection.

Mixing the three up is behind most of the confusing things an account does: a push that is refused although the commits look right, a commit whose avatar is a grey square, a key you deleted that still seems to work somewhere else. This lesson lays all three out as files on one machine, where every part is readable.

## What the account page says

```console runnable
$ pwd
/home/learner/lab/hosted-project-workflows/account

$ ls -A
account.json
key-a
key-a.pub
key-b
key-b.pub
recovery-codes.txt
work

$ jq '{account, emails: [.emails[] | {address, verified}]}' account.json
{
  "account": "yard-keeper",
  "emails": [
    {
      "address": "keeper@yard.example",
      "verified": true
    },
    {
      "address": "yard-keeper@users.noreply.yard.example",
      "verified": true
    },
    {
      "address": "keeper@laptop.local",
      "verified": false
    }
  ]
}

$ jq -r '.ssh_keys[] | .title + "  " + .fingerprint' account.json
the machine on the counter  SHA256:BNm2LDNmLvSABrr0e+g8+lriM5/r/ZfXE3zy5cHbt2U

$ git -C work log --format="%h  %an <%ae>  %s"
a0d7067  Yard Keeper <keeper@yard.example>  Note the gate hour
b1b9a4e  Yard Keeper <keeper@laptop.local>  Add the oven list
057c1f7  Yard Keeper <keeper@yard.example>  Start the yard book
```

`account.json` is standing in for the account page: a username, three addresses of which two are verified, one SSH key listed by fingerprint, a token, and the two-factor settings. Beside it are two key pairs and a repository.

Nothing here has to agree with anything else, and that is the point. The addresses in the manifest were never compared with the addresses in the commits; the fingerprint was never compared with the keys on disk. Both comparisons are made below, by hand, because nothing makes them for you.

Your fingerprints will not be the ones printed here. The key pairs are generated when the lab is built, so every fingerprint in this folder is yours alone — which is exactly the property that makes a fingerprint worth putting on an account page.

## The three, side by side

```console runnable
$ jq -r '.account' account.json
yard-keeper

$ ssh-keygen -lf key-a.pub
256 SHA256:BNm2LDNmLvSABrr0e+g8+lriM5/r/ZfXE3zy5cHbt2U yard-keeper on the counter machine (ED25519)

$ git -C work config get user.email
keeper@yard.example

$ git -C work log --format="%an <%ae>" -1
Yard Keeper <keeper@yard.example>
```

Three commands, three identities: the account name out of the manifest, the fingerprint of a key on disk, and the address the next commit in `work` will carry. A service checks the middle one on every connection. The last one it reads, stores and displays. The first one it already knows.

## The key the account knows

```console runnable
$ ssh-keygen -lf key-a
256 SHA256:BNm2LDNmLvSABrr0e+g8+lriM5/r/ZfXE3zy5cHbt2U yard-keeper on the counter machine (ED25519)

$ ssh-keygen -y -f key-a > derived.pub

$ cut -d' ' -f1,2 derived.pub | diff - <(cut -d' ' -f1,2 key-a.pub) && echo 'the same public key'
the same public key

$ for k in key-a key-b; do printf '%s  %s\n' $k "$(ssh-keygen -lf $k.pub | cut -d' ' -f2)"; done
key-a  SHA256:BNm2LDNmLvSABrr0e+g8+lriM5/r/ZfXE3zy5cHbt2U
key-b  SHA256:40stUkYQ/hNKqFDKsAspx5QmMqnlYed+ljvjkn9Pj7k

$ F=$(jq -r '.ssh_keys[0].fingerprint' account.json); for k in key-a key-b; do if [ "$(ssh-keygen -lf $k.pub | cut -d' ' -f2)" = "$F" ]; then echo "the account knows $k"; fi; done
the account knows key-a

$ rm derived.pub
```

A fingerprint is a hash of a public key, printed in a shape short enough to compare by eye: the `256` is the key size in bits, `SHA256:…` is the hash, then the comment the key was made with and its type. `ssh-keygen -lf` prints it for a public key file and — usefully — for a private key file too, because the private key contains its public half.

That is what `ssh-keygen -y` reads out: it writes the public key that belongs to a private key, which is how you find out whether a private key you still have matches a fingerprint somebody listed. The `diff` compares the first two fields, the type and the key itself, because `-y` does not reproduce the comment at the end of the stored `.pub` file.

Then the question the account page actually asks: of the keys on this machine, which one is the key the account lists? The loop prints a fingerprint per key, and the comparison with the manifest answers it. A key whose fingerprint is not on the page cannot authenticate as this account, whatever the comment on it says.

## What a commit says about who made it

```console runnable
$ git -C work log --format="%h  %an <%ae>  |  %cn <%ce>"
a0d7067  Yard Keeper <keeper@yard.example>  |  Yard Keeper <keeper@yard.example>
b1b9a4e  Yard Keeper <keeper@laptop.local>  |  Yard Keeper <keeper@laptop.local>
057c1f7  Yard Keeper <keeper@yard.example>  |  Yard Keeper <keeper@yard.example>

$ git -C work commit -q --allow-empty --author='Night Baker <night@yard.example>' -m 'A note from the night shift'

$ git -C work log --format="%h  %an <%ae>  |  %cn <%ce>" -1
eaf40ed  Night Baker <night@yard.example>  |  Yard Keeper <keeper@yard.example>

$ git -C work -c user.email=keeper@nowhere.example commit -q --allow-empty -m 'An address the account never heard of'

$ git -C work log --format="%h  %ae  %s" -2
a004683  keeper@nowhere.example  An address the account never heard of
eaf40ed  night@yard.example  A note from the night shift

$ git -C work reset -q --hard HEAD~2

$ git -C work log --format="%h  %ae  %s"
a0d7067  keeper@yard.example  Note the gate hour
b1b9a4e  keeper@laptop.local  Add the oven list
057c1f7  keeper@yard.example  Start the yard book
```

Every commit has two identities in it. The **author** wrote the change; the **committer** created the commit object. They are the same in most commits and differ in every commit somebody else carried for you — a rebase, an applied patch, a merge button. `%an` and `%ae` print the author, `%cn` and `%ce` the committer.

`--author` sets the author field to whatever string you hand it. No checking of any kind happens — not that the address exists, not that it is yours, not that it is on any account. The commit after it does the same thing in the other direction, with `-c user.email` for a commit, and that is accepted too.

Both commits are then thrown away with a `reset --hard`, which leaves their objects behind for a while but puts the branch back. What they demonstrated stands: **the author and committer fields are claims, not evidence.** The only thing that makes a commit identity verifiable is a signature over the commit object, which is [[signing-and-releases]].

## Who the account would call unattributed

```console runnable
$ jq -r '.emails[] | select(.verified) | .address' account.json | sort > verified.txt

$ cat verified.txt
keeper@yard.example
yard-keeper@users.noreply.yard.example

$ git -C work log --format="%ae" | sort -u > authors.txt

$ cat authors.txt
keeper@laptop.local
keeper@yard.example

$ comm -23 authors.txt verified.txt
keeper@laptop.local

$ git -C work log --format="%h  %ae  %s" --author=keeper@laptop.local
b1b9a4e  keeper@laptop.local  Add the oven list

$ jq -r '.emails[] | select(.verified == false) | .address' account.json
keeper@laptop.local
```

Two lists, one comparison. `jq` pulls the verified addresses out of the manifest; `git log --format=%ae` pulls the author addresses out of the history; `comm -23` prints the lines in the first list that are not in the second — the addresses that wrote commits and that the account has not verified.

One address comes back, and the commit it wrote is the one a service would show with the raw address and no account beside it. Note what the manifest says about that address: it is *listed and not verified*, which is the common case in real life — the address was used by a mail client once, the confirmation message was never opened, and every commit made under it is unattributed ever since.

A noreply address, like the second verified one here, is the other side of this. It exists so that commits can carry an address that is verified and attributable without being a mailbox anybody can write to.

## Mapping an old address

```console runnable
$ git -C work shortlog -sne HEAD
     2	Yard Keeper <keeper@yard.example>
     1	Yard Keeper <keeper@laptop.local>

$ printf 'Yard Keeper <keeper@yard.example> <keeper@laptop.local>\n' > work/.mailmap

$ git -C work shortlog -sne HEAD
     3	Yard Keeper <keeper@yard.example>

$ git -C work log --format="%h  %an <%ae>  |  %aN <%aE>"
a0d7067  Yard Keeper <keeper@yard.example>  |  Yard Keeper <keeper@yard.example>
b1b9a4e  Yard Keeper <keeper@laptop.local>  |  Yard Keeper <keeper@yard.example>
057c1f7  Yard Keeper <keeper@yard.example>  |  Yard Keeper <keeper@yard.example>

$ git -C work show -s b1b9a4e
commit b1b9a4e5090756a19c83eceae1b5e8a46980794b
Author: Yard Keeper <keeper@yard.example>
Date:   Mon Sep 21 07:00:00 2026 +0000

    Add the oven list

$ git -C work -c log.mailmap=false show -s b1b9a4e
commit b1b9a4e5090756a19c83eceae1b5e8a46980794b
Author: Yard Keeper <keeper@laptop.local>
Date:   Mon Sep 21 07:00:00 2026 +0000

    Add the oven list

$ git -C work config get log.mailmap

$ git -C work check-mailmap 'Yard Keeper <keeper@laptop.local>'
Yard Keeper <keeper@yard.example>
```

A `.mailmap` file in the repository root says *this name and address are really that name and address*. One line per mapping, canonical identity first, the address to fold into it in angle brackets after it.

What it changes is narrow and worth knowing exactly. `git shortlog` goes from two contributors to one. The capital placeholders `%aN` and `%aE` print the mapped identity, while the lowercase `%an` and `%ae` keep printing what the commit holds. The default log output maps as well, as `git show -s` and the same command with `log.mailmap=false` prove — and `git config get log.mailmap` finds nothing set, because the mapping is on by default and does not need configuring. `git check-mailmap` asks the file a question directly.

What it does not change is the commits. The addresses in the objects are the same addresses, the hashes are untouched, and a service that attributes commits by their author address will still not attribute that one. A `.mailmap` fixes the *reading* of a history, which is why it belongs in the repository and has to be committed for anybody else to get the benefit: it is a file in the tree, not a setting.

## A token is not an identity

```console runnable
$ git -C work config get credential.helper

$ printf 'protocol=https\nhost=yard.example\nusername=yard-keeper\npassword=labtoken\n\n' | git -c credential.helper="store --file=$PWD/lab-credentials" credential approve

$ stat -c '%a  %n' lab-credentials
600  lab-credentials

$ cat lab-credentials
https://yard-keeper:labtoken@yard.example

$ printf 'protocol=https\nhost=yard.example\n\n' | git -c credential.helper="store --file=$PWD/lab-credentials" credential fill
protocol=https
host=yard.example
username=yard-keeper
password=labtoken

$ printf 'protocol=https\nhost=yard.example\nusername=yard-keeper\n\n' | git -c credential.helper="store --file=$PWD/lab-credentials" credential reject

$ wc -c < lab-credentials
0
```

A token is a password with a name and an expiry date. Git has no idea what one is: a helper hands it to the transport as a username and password, and that is the end of Git's involvement. `git credential approve` is how a helper is given one, `fill` is how a transport asks for one, and `reject` is how one is taken away.

Read the stored line. The `store` helper keeps credentials in a plain text file, one URL per line, with the token in it — hence the mode 600 it creates the file with, which is protection against other accounts on the machine and against nothing else. The `fill` request sends a protocol and a host and gets a username and a password back, which is exactly what the transport does when it needs to authenticate. After `reject` the file is empty.

Now the part that matters for identity: nothing in this block touched the repository. Revoking that token, or every token, and deleting every key on the account page, changes not one byte of any commit. Tokens and keys authenticate *connections*. What is already in the history stays exactly as it was written. [[configuration-and-credentials]] goes through the helpers properly, including the ones that do not keep a plain text file.

## Two-factor, and the codes beside it

```console runnable
$ jq '.two_factor' account.json
{
  "method": "authenticator app",
  "recovery_codes": 10,
  "recovery_codes_file": "recovery-codes.txt"
}

$ stat -c '%a  %n' recovery-codes.txt
600  recovery-codes.txt

$ wc -l < recovery-codes.txt
10

$ test "$(wc -l < recovery-codes.txt)" = "$(jq -r '.two_factor.recovery_codes' account.json)" && echo 'every code the account counted is still in the file'
every code the account counted is still in the file
```

Two-factor authentication is a property of the account, which is why it is in the manifest and not in the repository. It is also why a service that has it turned on will not take a password over a transport at all: a password plus a code from an app cannot be typed by a `git push`, so the only ways in are a key or a token — one more reason the authentication identity is the one to keep track of.

Recovery codes are the other half of it: a short list of one-use secrets, printed when two-factor is turned on, to be kept somewhere that survives losing the device. There are two things to check about them and neither involves reading them. **How many are left**, against what the account says it issued, and **who can read the file**. The count matches here, and the mode is `600`.

Nothing in this lesson prints a code, and nothing should. A check that needs to know a secret is intact can count its lines and look at its mode.

## One pass over the account

```console runnable
$ F=$(jq -r '.ssh_keys[0].fingerprint' account.json); ssh-keygen -lf key-a.pub | cut -d' ' -f2 | grep -qxF "$F" && echo 'keys: the fingerprint on the account page is a key on this machine'
keys: the fingerprint on the account page is a key on this machine

$ comm -23 authors.txt verified.txt > unverified.txt; printf 'authorship: %s address(es) in the history the account has not verified\n' "$(wc -l < unverified.txt)"
authorship: 1 address(es) in the history the account has not verified

$ jq -r 'if .two_factor.method == "none" then "two factor: off" else "two factor: " + .two_factor.method end' account.json
two factor: authenticator app

$ printf 'recovery: %s codes, mode %s\n' "$(wc -l < recovery-codes.txt)" "$(stat -c '%a' recovery-codes.txt)"
recovery: 10 codes, mode 600

$ jq -r '.tokens[] | "tokens: " + .name + " (" + (.scopes | join(",")) + ") expires " + .expires' account.json
tokens: yard-ci (read:contents) expires 2026-12-31
```

Five questions, five commands, no account logged in to. The listed fingerprint belongs to a key on this machine, so the key the account trusts has not been lost. One address in the history is unverified, so one commit will be shown unattributed. Two-factor is on, with ten recovery codes present and the file readable only by its owner. One token exists, with its scopes and its expiry date written down.

Every one of those is a local comparison between two files, and every one of them is the kind of thing that is only ever noticed when it is checked on purpose. An account page tells you what it believes; this tells you whether the machine agrees.

## Where this leaves the account

```console runnable
$ ls -A
account.json
authors.txt
key-a
key-a.pub
key-b
key-b.pub
lab-credentials
recovery-codes.txt
unverified.txt
verified.txt
work

$ stat -c '%a  %n' key-a key-a.pub recovery-codes.txt
600  key-a
644  key-a.pub
600  recovery-codes.txt

$ git -C work log --format="%h  %aN <%aE>  %s"
a0d7067  Yard Keeper <keeper@yard.example>  Note the gate hour
b1b9a4e  Yard Keeper <keeper@yard.example>  Add the oven list
057c1f7  Yard Keeper <keeper@yard.example>  Start the yard book
```

The folder holds what it started with, plus the lists the comparisons were made from and the `.mailmap`. The private key is `600` and its public half is `644`, which is the right way round: the public key is meant to be handed out, and the private key is the authentication identity itself.

Three things to carry out of here. Your authentication identity is a key or a token, and it is the only identity a push is checked against — so [[hooks-and-policy]] is where *who may do what* is decided, not the author field. Your commit identity is a claim written into every commit, which is why it is worth setting per repository and why a signature is the only thing that makes it evidence. And your account identity is a row in somebody else's database, with a list of addresses attached; keep it verified, keep two-factor on, and keep the recovery codes where you can find them and nobody else can read them.

```quiz
id: account-which-is-checked
question: "You push to a hosted repository over SSH. Which identity does the service check to decide whether to accept the push?"
options:
  - text: "The authentication identity: the key the connection offers, matched against the fingerprints the account lists"
    correct: true
  - "The commit identity: the author address in the commits being pushed"
  - "The account identity: the username in the repository URL"
  - "All three, which all have to agree before a push is accepted"
explain: "The key authenticates the connection. The author address is read afterwards, to link commits to accounts, and it is never checked against anything on the way in."
```

```quiz
id: account-forged-author
question: "A commit in a repository has `Author: Night Baker <night@yard.example>`, and the night baker never touched it. How did it get there?"
options:
  - text: "Somebody passed --author, or set user.email, to that string; Git writes the author field it is given and checks nothing"
    correct: true
  - "The commit was pushed with the night baker's token, which stamped their address into it"
  - "It cannot happen: Git refuses an address that is not configured for the repository"
  - "A service rewrote the author when it attributed the commit to an account"
explain: "Author and committer are claims written into the object. A signature over the commit is the only thing that turns one into evidence."
```

```quiz
id: account-mailmap-effect
question: "A `.mailmap` maps an old address to a verified one. What changes in the repository?"
options:
  - text: "What mapped output shows — shortlog, blame, the default log output and %aN/%aE — while the commits and their hashes stay exactly as they were"
    correct: true
  - "The author address in every matching commit, which is rewritten in place"
  - "Nothing until log.mailmap is turned on, since the mapping is off by default"
  - "Only git shortlog, which is the only command that reads the file"
explain: "A .mailmap changes the reading, never the objects. It is a file in the tree, so it has to be committed for anybody else to get it."
```

```quiz
id: account-token-rotation
question: "A token that was used to push is revoked and replaced. What happens to the commits it pushed?"
options:
  - text: "Nothing: a token authenticates a connection, and the commits are objects that carry no trace of it"
    correct: true
  - "They are unattributed until the new token is used to push them again"
  - "They keep working, but their author addresses have to be verified again"
  - "They are rejected on the next fetch, because the token that pushed them no longer exists"
explain: "Keys and tokens are about connections. Nothing in a commit object records which credential carried it."
```

```task
id: account-match-the-key
title: Find the key the account lists
goal: |
  `/home/learner/lab/hosted-project-workflows/account-keys` holds two key pairs, `key-a` and `key-b`, and an `account.json` that lists exactly one SSH key, by fingerprint.

  Work out which of the two key pairs the account knows. Write the private key's file name into `matched-key.txt`, and its fingerprint into `matched-fingerprint.txt`, one line each.
hints:
  - 'ssh-keygen -lf prints the fingerprint of a key file, and jq -r pulls the listed one out of the manifest.'
  - 'The second field of the ssh-keygen -l output is the fingerprint itself.'
  - 'Write just the name, like key-a, with nothing else on the line.'
setup: |
  ACCT_DIR=/home/learner/lab/hosted-project-workflows/account-keys
  ACCT_SHAPE=keys
  @include shared/account-start.sh
checks:
  - name: The file names the key pair the account lists
    run: cd /home/learner/lab/hosted-project-workflows/account-keys && F=$(jq -r '.ssh_keys[0].fingerprint' account.json) && W=$(for k in key-a key-b; do if [ "$(ssh-keygen -lf $k.pub | cut -d' ' -f2)" = "$F" ]; then echo $k; fi; done) && test "$(cat matched-key.txt)" = "$W" && echo matched
    expect: |
      matched
  - name: The fingerprint beside it is the one on the account page
    run: cd /home/learner/lab/hosted-project-workflows/account-keys && test "$(cat matched-fingerprint.txt)" = "$(jq -r '.ssh_keys[0].fingerprint' account.json)" && echo same
    expect: |
      same
solution: |
  cd ~/lab/hosted-project-workflows/account-keys
  jq -r '.ssh_keys[0].fingerprint' account.json
  for k in key-a key-b; do printf '%s  %s\n' $k "$(ssh-keygen -lf $k.pub | cut -d' ' -f2)"; done
  F=$(jq -r '.ssh_keys[0].fingerprint' account.json)
  for k in key-a key-b; do if [ "$(ssh-keygen -lf $k.pub | cut -d' ' -f2)" = "$F" ]; then echo $k > matched-key.txt; fi; done
  ssh-keygen -lf "$(cat matched-key.txt).pub" | cut -d' ' -f2 > matched-fingerprint.txt
  cat matched-key.txt matched-fingerprint.txt
```

```task
id: account-name-the-unverified
title: Name the addresses the account has not verified
goal: |
  The history in `/home/learner/lab/hosted-project-workflows/account-mixed/work` was written under more than one address, and the account's verified addresses are in `account.json` beside it.

  Write the author addresses in that history which the account has not verified into `unverified-authors.txt`, sorted, one per line and nothing else. Do not change the history to do it.
hints:
  - 'git log --format=%ae gives you one address per commit; sort -u makes it a list.'
  - 'jq -r with select(.verified) pulls the verified addresses out of the manifest.'
  - 'comm -23 prints the lines that are only in its first file, and both files have to be sorted.'
setup: |
  ACCT_DIR=/home/learner/lab/hosted-project-workflows/account-mixed
  ACCT_SHAPE=mixed
  @include shared/account-start.sh
checks:
  - name: The list is the unverified authors, and the history is untouched
    run: cd /home/learner/lab/hosted-project-workflows/account-mixed && sort unverified-authors.txt && git -C work log --format=%ae | sort -u | wc -l
    expect: |
      keeper@keeper-pc.local
      keeper@old-laptop.local
      3
  - name: It matches what the two files say when the comparison is made again
    run: cd /home/learner/lab/hosted-project-workflows/account-mixed && git -C work log --format=%ae | sort -u > check-authors.txt && jq -r '.emails[] | select(.verified) | .address' account.json | sort > check-verified.txt && comm -23 check-authors.txt check-verified.txt | diff - unverified-authors.txt && echo same
    expect: |
      same
solution: |
  cd ~/lab/hosted-project-workflows/account-mixed
  git -C work log --format=%ae | sort -u > authors.txt
  jq -r '.emails[] | select(.verified) | .address' account.json | sort > verified.txt
  comm -23 authors.txt verified.txt > unverified-authors.txt
  cat unverified-authors.txt
```

```task
id: account-map-the-old-address
title: Fold the old addresses into the verified one
goal: |
  The history in `/home/learner/lab/hosted-project-workflows/account-mailmap/work` was written under three addresses by one person, whose verified address is `keeper@yard.example` and whose name is `Yard Keeper`.

  Make the repository show one contributor instead of three, in a way everybody who clones it gets, and without rewriting a single commit.
hints:
  - 'A .mailmap in the repository root maps a name and address onto a canonical one.'
  - 'Canonical identity first, then the address to fold into it in angle brackets; one line per address.'
  - 'Everybody who clones it gets it only if it is committed.'
setup: |
  ACCT_DIR=/home/learner/lab/hosted-project-workflows/account-mailmap
  ACCT_SHAPE=mixed
  @include shared/account-start.sh
checks:
  - name: The mapped history shows one identity, and the commits still hold three
    run: cd /home/learner/lab/hosted-project-workflows/account-mailmap/work && git log --format='%aN <%aE>' | sort -u && git log --format=%ae | sort -u | wc -l
    expect: |
      Yard Keeper <keeper@yard.example>
      3
  - name: The mapping is in the repository, not just in the folder
    run: git -C /home/learner/lab/hosted-project-workflows/account-mailmap/work ls-files .mailmap
    expect: |
      .mailmap
solution: |
  cd ~/lab/hosted-project-workflows/account-mailmap/work
  git log --format='%ae' | sort -u
  printf 'Yard Keeper <keeper@yard.example> <keeper@old-laptop.local>\nYard Keeper <keeper@yard.example> <keeper@keeper-pc.local>\n' > .mailmap
  git shortlog -sne HEAD
  git add .mailmap
  git commit -q -m 'Fold the old addresses into the verified one'
  git log --format='%aN <%aE>' | sort -u
```

```task
id: account-lock-the-secrets
title: Put the secrets behind the right modes
goal: |
  In `/home/learner/lab/hosted-project-workflows/account-loose`, both private keys and the recovery-code file are readable by every account on the machine.

  Make the three of them readable and writable only by their owner. Leave the public keys as they are, and leave the codes themselves alone.
hints:
  - 'stat -c "%a  %n" prints the mode of each file you name.'
  - 'Owner-only read and write is 600, and the public keys are meant to stay 644.'
  - 'The manifest says how many codes there should be, so count them rather than opening the file.'
setup: |
  ACCT_DIR=/home/learner/lab/hosted-project-workflows/account-loose
  ACCT_SHAPE=loose
  @include shared/account-start.sh
checks:
  - name: The private keys are owner-only and the public keys are not
    run: cd /home/learner/lab/hosted-project-workflows/account-loose && stat -c '%a  %n' key-a key-a.pub key-b key-b.pub
    expect: |
      600  key-a
      644  key-a.pub
      600  key-b
      644  key-b.pub
  - name: The codes are owner-only and all of them are still there
    run: cd /home/learner/lab/hosted-project-workflows/account-loose && stat -c '%a' recovery-codes.txt && wc -l < recovery-codes.txt && test "$(wc -l < recovery-codes.txt)" = "$(jq -r '.two_factor.recovery_codes' account.json)" && echo as counted
    expect: |
      600
      10
      as counted
solution: |
  cd ~/lab/hosted-project-workflows/account-loose
  stat -c '%a  %n' key-a key-a.pub key-b key-b.pub recovery-codes.txt
  chmod 600 key-a key-b recovery-codes.txt
  stat -c '%a  %n' key-a key-a.pub key-b key-b.pub recovery-codes.txt
  printf 'recovery: %s codes, mode %s\n' "$(wc -l < recovery-codes.txt)" "$(stat -c '%a' recovery-codes.txt)"
```
