---
id: verifying-trust-and-revocation
title: "Verifying signatures and trust"
summary: "A signature answers one question — were these exact bytes signed by this exact key — and people constantly read it as the answer to a second one, which is whether the key belongs to someone who should have signed. This lesson separates the two, against a history signed by three keys and by nobody, and ends by taking a key away."
minutes: 85
objectives:
  - "Verify commits and tags with `git verify-commit` and `git verify-tag`, and read their exit status"
  - "Tell a bad signature apart from an unknown signer, in both the message and `%G?`"
  - "Watch a signature stop matching when one byte of the commit changes"
  - "Refuse a merge whose tip is not properly signed, with `git merge --verify-signatures`"
  - "Limit a key's lifetime with the `valid-after` and `valid-before` options"
  - "Withdraw a key with `gpg.ssh.revocationFile`"
sources:
  - title: "git-verify-commit(1)"
    url: https://git-scm.com/docs/git-verify-commit
  - title: "git-merge(1), --verify-signatures"
    url: https://git-scm.com/docs/git-merge#Documentation/git-merge.txt---verify-signatures
  - title: "git-config(1), gpg.ssh.revocationFile"
    url: https://git-scm.com/docs/git-config#Documentation/git-config.txt-gpgsshrevocationFile
resources:
  - title: "git-log(1), the %G? placeholder"
    url: https://git-scm.com/docs/git-log#Documentation/git-log.txt-emGem
    kind: reference
    note: "Every letter the signature placeholder can produce, and what each one means."
  - title: "ssh-keygen(1), ALLOWED SIGNERS"
    url: https://man.openbsd.org/ssh-keygen.1#ALLOWED_SIGNERS
    kind: reference
    note: "The valid-after, valid-before and cert-authority options, and the key revocation list format."
---

## Two questions, not one

Verifying a signature looks like one yes-or-no answer, and it is really two.

The first question is arithmetic: do these exact bytes carry a signature that this key produced? Nothing human is involved. The answer is yes or no, and it changes if a single byte of the commit changes.

The second question is a policy: should this key count? That answer is not in the commit, not in the signature and not in the key. It is in a file somebody wrote, and if nobody wrote one, Git has nothing to say.

Reading the first answer as if it were the second is the mistake this lesson is about. A commit can carry a perfectly valid signature from a key nobody has ever heard of, and the output says so — but only if you read both lines.

The lab holds one repository whose history has been signed in four different ways.

```console runnable
$ cd ~/lab/signing-and-releases/trust

$ ls
book
keys

$ ls keys
day
day.pub
gone
gone.pub
night
night.pub

$ cd book

$ git log --oneline --decorate --all
0947f3c (revoked) stall: add the herb stall
b37307c (stranger) stall: add the cheese stall
4997856 (unsigned-side) stall: add the bread stall
9849bb4 (signed-side) stall: add the jam stall
8893719 (HEAD -> main, tag: v1.0.0) yard: note the gate
2b46ede (tag: v0.9.0, tag: nightly) yard: start the book

$ git config list --local | grep -E "^(gpg|user.signing)"
user.signingkey=/home/learner/lab/signing-and-releases/trust/keys/day.pub
gpg.format=ssh
```

Two keys sit in the folder that nobody has introduced yet. `main` is set up to sign with `day`, and there is no allowed signers file.

## Nothing to compare against

```console runnable
$ git verify-commit main
error: gpg.ssh.allowedSignersFile needs to be configured and exist for ssh signature verification

$ git verify-tag v1.0.0
error: gpg.ssh.allowedSignersFile needs to be configured and exist for ssh signature verification
```

Both exit 1. The commit is signed, the tag is signed, and Git will not say a word about either, because it has no list of keys that count. This is the second question refusing to be guessed at.

## Saying who counts

```console runnable
$ echo "day@yard.example $(cat ../keys/day.pub)" > ../keys/allowed_signers

$ git config set --local gpg.ssh.allowedSignersFile ~/lab/signing-and-releases/trust/keys/allowed_signers

$ git verify-commit main
Good "git" signature for day@yard.example with ED25519 key SHA256:9ntfvwO3D0WY0jVMyUivJTuqsPIbxauIhKYX1tKboW0

$ git verify-tag v1.0.0
Good "git" signature for day@yard.example with ED25519 key SHA256:9ntfvwO3D0WY0jVMyUivJTuqsPIbxauIhKYX1tKboW0
```

One line, one key, one principal, and now both the commit and the tag verify. `git verify-commit` and `git verify-tag` print the verdict and exit 0; they print nothing else, which makes them easy to put in a script.

## Three ways to have no signature

```console runnable
$ git verify-commit main~1

$ git verify-tag v0.9.0
error: no signature found

$ git verify-tag nightly
error: nightly: cannot verify a non-tag object of type commit.
```

Three different nothings, and they are worth telling apart.

`main~1` is the first commit, made before any signing was set up. `git verify-commit` prints **nothing at all** and exits 1. There is no signature, so there is no verdict; silence is the answer.

`v0.9.0` is an annotated tag made with `-a` rather than `-s`. A real tag object exists, so Git looks inside it and reports `no signature found`.

`nightly` is a lightweight tag — just a name pointing straight at a commit, with no tag object anywhere. There is nothing that could hold a signature, and Git says so: it cannot verify a non-tag object.

## A good signature from a stranger

```console runnable
$ git verify-commit stranger
Good "git" signature with ED25519 key SHA256:yJvJIfw55OBH6QtZgE6nZU8tRNmYcMSbkn6+Cku7Z0A
No principal matched.

$ git log --format="%h %G? [%GS]" -1 stranger
b37307c U []
```

Read the two lines separately.

`Good "git" signature with ED25519 key SHA256:…` answers the first question: the signature is sound. Those bytes really were signed by the key with that fingerprint. Notice what is missing — there is no `for someone@somewhere`, because Git has no name to put there.

`No principal matched.` answers the second: that key is not in the file. Git exits 1, and `%G?` reports `U`, good signature with unknown validity.

A tool that only checked for the word *Good* would call this commit verified. It is signed, and it is signed by nobody in particular.

## When a byte changes

A commit object is just bytes, and `git hash-object` will write any bytes you hand it. That makes it easy to see what a signature actually covers.

```console runnable
$ git cat-file -p signed-side > ../forged.txt

$ head -5 ../forged.txt
tree 5773fc80992ff7bc843186728390fbaa4e02f1fc
parent 8893719e2235a54717ea639632d071e9fa5b0b7e
author Day Baker <day@yard.example> 1790146800 +0000
committer Day Baker <day@yard.example> 1790146800 +0000
gpgsig -----BEGIN SSH SIGNATURE-----

$ sed -i "s/add the jam stall/add the plum stall/" ../forged.txt

$ git hash-object -t commit -w ../forged.txt > ../forged-id.txt

$ git cat-file -p "$(cat ../forged-id.txt)" | tail -1
stall: add the plum stall

$ git verify-commit "$(cat ../forged-id.txt)"
Could not verify signature.
Signature verification failed: incorrect signature

$ git log --format="%h %G? [%GS]" -1 "$(cat ../forged-id.txt)"
e22d2f0 B []
```

The copy keeps the signature header, byte for byte. Only the message changed — one word — and the object was written back into the repository under a new name, because changing the content changes the hash.

`Signature verification failed: incorrect signature` is the first question answering no. `%G?` is `B`, for bad. This is what a tampered commit looks like, and it is a different case from the stranger above: there the arithmetic passed and the policy failed; here the arithmetic itself fails.

The original commit is untouched. A signed object cannot be edited, only replaced — and the replacement does not carry a signature anyone will accept.

## All of it at once

```console runnable
$ git log --no-walk=unsorted --format="%h %G? [%GS] %s" main signed-side unsigned-side stranger revoked
8893719 G [day@yard.example] yard: note the gate
9849bb4 G [day@yard.example] stall: add the jam stall
4997856 N [] stall: add the bread stall
b37307c U [] stall: add the cheese stall
0947f3c U [] stall: add the herb stall
```

Five tips, four outcomes. `%G?` is the quickest way to audit a range of history, and the five letters it can produce for SSH signatures are:

| Letter | Meaning |
| --- | --- |
| `G` | Good signature from a key in the allowed signers file |
| `B` | Bad signature — the bytes do not match |
| `U` | Good signature, but the key is not in the file, or not valid for this time |
| `N` | No signature at all |
| `E` | The signature could not be checked, for example with no allowed signers file |

OpenPGP adds `X`, `Y` and `R` for expired signatures, expired keys and revoked keys. SSH folds all three into `U` or `B`, as the rest of this lesson shows.

## Refusing a merge

Reading verdicts by hand does not scale. `git merge --verify-signatures` checks the tip of the branch being merged and refuses unless it verifies.

```console runnable
$ git merge --verify-signatures --no-edit signed-side
Commit 9849bb4 has a good GPG signature by day@yard.example
Updating 8893719..9849bb4
Fast-forward
 jam.md | 1 +
 1 file changed, 1 insertion(+)
 create mode 100644 jam.md

$ git log --oneline -1
9849bb4 stall: add the jam stall
```

The merge announces the verdict before doing anything: `Commit … has a good GPG signature by day@yard.example`. It says GPG whatever the format is, because the option is older than SSH signing and the wording never changed.

```console runnable
$ git merge --verify-signatures --no-edit unsigned-side
fatal: Commit 4997856 does not have a GPG signature.

$ git merge --verify-signatures --no-edit stranger
fatal: Commit b37307c has an untrusted GPG signature, allegedly by (null).

$ git log --oneline -1
9849bb4 stall: add the jam stall
```

Both refuse, both exit 128, and the two messages are different in the way that matters.

`does not have a GPG signature` is the `N` case: nobody signed it.

`has an untrusted GPG signature, allegedly by (null)` is the `U` case: somebody signed it, with a key nobody vouched for. The word *allegedly* is doing real work there, and `(null)` is Git printing an empty signer — there is no name to print, which is the whole problem.

`main` did not move. A refused merge changes nothing.

There is a `--verify-signatures` on `git pull` too, which is the same check applied to whatever the fetch brought back. Where that check is made for everybody rather than one person at a time, it belongs in a hook — [[hooks-and-policy]] builds those.

## A key with a lifetime

An allowed signers line can say when the key was in use. `valid-after` and `valid-before` take a date as eight digits, optionally followed by a time, and Git compares them against the commit's own timestamp rather than against the clock on the wall.

```console runnable
$ echo "day@yard.example valid-before=\"20260101\" $(cat ../keys/day.pub)" > ../keys/allowed_signers

$ git verify-commit main
Good "git" signature with ED25519 key SHA256:9ntfvwO3D0WY0jVMyUivJTuqsPIbxauIhKYX1tKboW0
/home/learner/lab/signing-and-releases/trust/keys/allowed_signers:1: key has expired: verify time 2026-09-23T07:00:00 > valid-before 2026-01-01T00:00:00
No principal matched.

$ git log --format="%h %G? [%GS]" -1 main
9849bb4 U []

$ echo "day@yard.example valid-after=\"20300101\" $(cat ../keys/day.pub)" > ../keys/allowed_signers

$ git verify-commit main
Good "git" signature with ED25519 key SHA256:9ntfvwO3D0WY0jVMyUivJTuqsPIbxauIhKYX1tKboW0
/home/learner/lab/signing-and-releases/trust/keys/allowed_signers:1: key is not yet valid: verify time 2026-09-23T07:00:00 < valid-after 2030-01-01T00:00:00
No principal matched.
```

The first file says the key stopped being valid at the start of 2026, and the commit was made in September. The second says it does not start until 2030. Both give the same shape of answer: the signature is sound, the line is rejected with a reason naming the file and the line number, no principal matches, and `%G?` is `U`.

This is how a key that was rotated stays useful. Old commits were signed when the old key was current, so the old key gets a line with `valid-before` set to the day it was retired, and the new key gets one with `valid-after`. History keeps verifying, and the retired key cannot sign anything new.

## Taking a key away

A lifetime is for a key that was retired on purpose. A key that was lost or copied needs something stronger, and that is a revocation file.

```console runnable
$ echo "day@yard.example $(cat ../keys/day.pub)" > ../keys/allowed_signers

$ echo "gone@yard.example $(cat ../keys/gone.pub)" >> ../keys/allowed_signers

$ git verify-commit revoked
Good "git" signature for gone@yard.example with ED25519 key SHA256:Y2Etz7SR66b8/pNkuZOu3MfFU0R7Vc7VgwBH9XBsngQ

$ cp ../keys/gone.pub ../keys/revoked_keys

$ git config set --local gpg.ssh.revocationFile ~/lab/signing-and-releases/trust/keys/revoked_keys

$ git verify-commit revoked
Could not verify signature.

$ git log --format="%h %G? [%GS]" -1 revoked
0947f3c B []

$ git merge --verify-signatures --no-edit revoked
fatal: Commit 0947f3c has a bad GPG signature allegedly by (null).
```

With both keys listed, the commit signed by `gone` verifies: a good signature for `gone@yard.example`. Then `gpg.ssh.revocationFile` points at a file holding that public key, and the same commit, the same signature and the same allowed signers line give `Could not verify signature.`

Two things to notice. `%G?` is `B`, not `U` — a revoked key is treated as a failure of the signature itself, not as an unknown signer. And the message carries no reason at all, which makes a revoked key easy to mistake for a corrupted one; the only way to tell is to look at the revocation file.

`git merge --verify-signatures` reports it as a bad signature, and refuses.

The file here is a plain list of public keys, one per line, which is the simplest form. `ssh-keygen -k` turns the same list into a key revocation list, a compact binary format that scales to many keys and that the same setting accepts.

## Revocation is narrow

```console runnable
$ git verify-commit main
Good "git" signature for day@yard.example with ED25519 key SHA256:9ntfvwO3D0WY0jVMyUivJTuqsPIbxauIhKYX1tKboW0

$ git log --format="%h %G? [%GS]" -1 main
9849bb4 G [day@yard.example]
```

The revocation file names one key. Everything signed by any other key verifies exactly as before. That is the point of keeping the two mechanisms apart: the allowed signers file says who counts, and the revocation file subtracts from it without anybody having to edit the first list under pressure.

## Where everything ended up

```console runnable
$ git log --oneline --decorate --all
0947f3c (revoked) stall: add the herb stall
b37307c (stranger) stall: add the cheese stall
4997856 (unsigned-side) stall: add the bread stall
9849bb4 (HEAD -> main, signed-side) stall: add the jam stall
8893719 (tag: v1.0.0) yard: note the gate
2b46ede (tag: v0.9.0, tag: nightly) yard: start the book

$ cat ../keys/allowed_signers
day@yard.example ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINw85TIvYnrRXku95LC8+rOD9uZSOdR8OZT5B7/+n++L day@yard.example
gone@yard.example ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFoVMWnNCVfBC9LUm7ibp25vtuVA2PQ4gxJRGnHjzAOG gone@yard.example

$ git config list --local | grep -E "^gpg"
gpg.format=ssh
gpg.ssh.allowedsignersfile=/home/learner/lab/signing-and-releases/trust/keys/allowed_signers
gpg.ssh.revocationfile=/home/learner/lab/signing-and-releases/trust/keys/revoked_keys
```

`main` fast-forwarded to the jam stall and stopped there. The two branches the merge refused are still unmerged, the forged commit is in the object store but on no branch at all, and three settings describe the whole policy: the format, the list of who counts, and the list of who no longer does.

That forged object will be swept away the next time Git collects garbage, because nothing points at it — [[maintenance-and-integrity]] is where that happens.

## Practice

```task
id: trust-say-who-counts
title: Say which key counts
goal: |
  In the lab, write an allowed signers file at `../keys/allowed_signers` giving the key in `../keys/day.pub` to the principal `day@yard.example`, and point the repository at it.

  Write what `git verify-commit main` prints into `../verified.txt`.

  Then write one line for each of the five branch tips — `main`, `signed-side`, `unsigned-side`, `stranger` and `revoked`, in that order — giving the short name, the signature character, the signer in square brackets and the subject, into `../summary.txt`.
hints:
  - 'The line is the principal, a space, then the whole contents of the public key file.'
  - '`gpg.ssh.allowedSignersFile` is the setting, and it wants a full path.'
  - '`git log --no-walk=unsorted` lists the revisions you name without walking their parents, in the order you gave them.'
  - 'The format is `--format="%h %G? [%GS] %s"`.'
setup: |
  VTRUST_DIR=/home/learner/lab/signing-and-releases/trusting
  @include shared/verify-trust-start.sh
checks:
  - name: The tip of main verifies, and names the signer
    run: "grep -o 'Good \"git\" signature for day@yard.example' /home/learner/lab/signing-and-releases/trusting/verified.txt"
    expect: "Good \"git\" signature for day@yard.example"
  - name: The five tips report four different outcomes
    run: "cut -d' ' -f2 /home/learner/lab/signing-and-releases/trusting/summary.txt"
    expect: |
      G
      G
      N
      U
      U
  - name: The allowed signers file names day and nobody else
    run: "grep -c 'ssh-ed25519' /home/learner/lab/signing-and-releases/trusting/keys/allowed_signers"
    expect: "1"
  - name: And the repository is pointed at it
    run: "cd /home/learner/lab/signing-and-releases/trusting/book && git config get gpg.ssh.allowedSignersFile"
    expect: "/home/learner/lab/signing-and-releases/trusting/keys/allowed_signers"
solution: |
  cd ~/lab/signing-and-releases/trusting/book
  echo "day@yard.example $(cat ../keys/day.pub)" > ../keys/allowed_signers
  git config set --local gpg.ssh.allowedSignersFile ~/lab/signing-and-releases/trusting/keys/allowed_signers
  git verify-commit main > ../verified.txt 2>&1
  git log --no-walk=unsorted --format="%h %G? [%GS] %s" main signed-side unsigned-side stranger revoked > ../summary.txt
  cat ../verified.txt ../summary.txt
```

```task
id: trust-spot-a-forgery
title: Change one word and watch it break
goal: |
  In the lab, write the allowed signers file for `day@yard.example` and point the repository at it, as before.

  Then take the commit object of `signed-side` as text, change `add the jam stall` to `add the plum stall` in it, and write the result back into the repository as a new commit object. Put the new object's name in `../id.txt`.

  Write what `git verify-commit` says about that new object into `../result.txt`, and its short name, signature character and signer in square brackets into `../code.txt`.
hints:
  - '`git cat-file -p signed-side > ../forged.txt` gives you the object as text, signature and all.'
  - '`sed -i "s/add the jam stall/add the plum stall/" ../forged.txt` edits the message in place.'
  - '`git hash-object -t commit -w ../forged.txt > ../id.txt` writes it back and records its name.'
  - 'Everything afterwards refers to it as `"$(cat ../id.txt)"`.'
setup: |
  VTRUST_DIR=/home/learner/lab/signing-and-releases/forging
  @include shared/verify-trust-start.sh
checks:
  - name: The signature no longer matches the bytes
    run: "grep -o 'Signature verification failed: incorrect signature' /home/learner/lab/signing-and-releases/forging/result.txt"
    expect: "Signature verification failed: incorrect signature"
  - name: And Git calls it bad, not unknown
    run: "cut -d' ' -f2 /home/learner/lab/signing-and-releases/forging/code.txt"
    expect: "B"
  - name: The new object really carries the changed message
    run: "cd /home/learner/lab/signing-and-releases/forging/book && git cat-file -p \"$(cat /home/learner/lab/signing-and-releases/forging/id.txt)\" | tail -1"
    expect: "stall: add the plum stall"
  - name: And it still carries the original signature header
    run: "cd /home/learner/lab/signing-and-releases/forging/book && git cat-file -p \"$(cat /home/learner/lab/signing-and-releases/forging/id.txt)\" | grep -c '^gpgsig -----BEGIN SSH SIGNATURE-----'"
    expect: "1"
solution: |
  cd ~/lab/signing-and-releases/forging/book
  echo "day@yard.example $(cat ../keys/day.pub)" > ../keys/allowed_signers
  git config set --local gpg.ssh.allowedSignersFile ~/lab/signing-and-releases/forging/keys/allowed_signers
  git cat-file -p signed-side > ../forged.txt
  sed -i "s/add the jam stall/add the plum stall/" ../forged.txt
  git hash-object -t commit -w ../forged.txt > ../id.txt
  git verify-commit "$(cat ../id.txt)" > ../result.txt 2>&1
  git log --format="%h %G? [%GS]" -1 "$(cat ../id.txt)" > ../code.txt
  cat ../id.txt ../result.txt ../code.txt
```

```task
id: trust-guard-a-merge
title: Let only signed work in
goal: |
  In the lab, write the allowed signers file for `day@yard.example` and point the repository at it.

  Then try to merge three branches in turn, each time refusing anything that is not properly signed: `signed-side` into `../good.txt`, `unsigned-side` into `../unsigned.txt` and `stranger` into `../stranger.txt`, catching both output streams each time.

  Write the three exit statuses, one per line and in that order, into `../codes.txt`.
hints:
  - '`git merge --verify-signatures --no-edit <branch>` is the whole command; `--no-edit` keeps it from opening an editor.'
  - 'Redirect with `> ../good.txt 2>&1`, because the refusals go to the error stream.'
  - '`echo $?` right after each merge records its status; use `>` for the first and `>>` for the other two.'
  - 'The first merge succeeds and moves `main`; the other two change nothing.'
setup: |
  VTRUST_DIR=/home/learner/lab/signing-and-releases/mergeguard
  @include shared/verify-trust-start.sh
checks:
  - name: The signed branch was announced and merged
    run: "grep -o 'has a good GPG signature by day@yard.example' /home/learner/lab/signing-and-releases/mergeguard/good.txt"
    expect: "has a good GPG signature by day@yard.example"
  - name: The unsigned branch was refused for having no signature
    run: "grep -o 'does not have a GPG signature.' /home/learner/lab/signing-and-releases/mergeguard/unsigned.txt"
    expect: "does not have a GPG signature."
  - name: The stranger's branch was refused as untrusted
    run: "grep -o 'has an untrusted GPG signature, allegedly by (null).' /home/learner/lab/signing-and-releases/mergeguard/stranger.txt"
    expect: "has an untrusted GPG signature, allegedly by (null)."
  - name: One succeeded and two were fatal
    run: "cat /home/learner/lab/signing-and-releases/mergeguard/codes.txt"
    expect: |
      0
      128
      128
solution: |
  cd ~/lab/signing-and-releases/mergeguard/book
  echo "day@yard.example $(cat ../keys/day.pub)" > ../keys/allowed_signers
  git config set --local gpg.ssh.allowedSignersFile ~/lab/signing-and-releases/mergeguard/keys/allowed_signers
  git merge --verify-signatures --no-edit signed-side > ../good.txt 2>&1
  echo $? > ../codes.txt
  git merge --verify-signatures --no-edit unsigned-side > ../unsigned.txt 2>&1
  echo $? >> ../codes.txt
  git merge --verify-signatures --no-edit stranger > ../stranger.txt 2>&1
  echo $? >> ../codes.txt
  cat ../good.txt ../unsigned.txt ../stranger.txt ../codes.txt
```

```task
id: trust-revoke-a-key
title: Withdraw one key
goal: |
  In the lab, write an allowed signers file listing two keys: `../keys/day.pub` for `day@yard.example` and `../keys/gone.pub` for `gone@yard.example`, in that order. Point the repository at it, and write what `git verify-commit revoked` prints into `../before.txt`.

  Then write a revocation file at `../keys/revoked_keys` holding the `gone` public key, point the repository at that too, and write what the same `git verify-commit revoked` now prints into `../after.txt`.

  Finally write what `git verify-commit main` prints into `../others.txt`, to show what the revocation did not touch.
hints:
  - 'Two `echo` lines, the second with `>>`, build the allowed signers file.'
  - 'The revocation file is just a copy of the public key: `cp ../keys/gone.pub ../keys/revoked_keys`.'
  - '`gpg.ssh.revocationFile` is the setting, and it wants a full path like the other one.'
  - 'Catch both streams every time with `> file 2>&1`.'
setup: |
  VTRUST_DIR=/home/learner/lab/signing-and-releases/revoking
  @include shared/verify-trust-start.sh
checks:
  - name: Before the revocation, the key was trusted
    run: "grep -o 'Good \"git\" signature for gone@yard.example' /home/learner/lab/signing-and-releases/revoking/before.txt"
    expect: "Good \"git\" signature for gone@yard.example"
  - name: After it, the same commit will not verify
    run: "grep -o 'Could not verify signature.' /home/learner/lab/signing-and-releases/revoking/after.txt"
    expect: "Could not verify signature."
  - name: But the other key is untouched
    run: "grep -o 'Good \"git\" signature for day@yard.example' /home/learner/lab/signing-and-releases/revoking/others.txt"
    expect: "Good \"git\" signature for day@yard.example"
  - name: And the repository knows where the revocation list is
    run: "cd /home/learner/lab/signing-and-releases/revoking/book && git config get gpg.ssh.revocationFile"
    expect: "/home/learner/lab/signing-and-releases/revoking/keys/revoked_keys"
solution: |
  cd ~/lab/signing-and-releases/revoking/book
  echo "day@yard.example $(cat ../keys/day.pub)" > ../keys/allowed_signers
  echo "gone@yard.example $(cat ../keys/gone.pub)" >> ../keys/allowed_signers
  git config set --local gpg.ssh.allowedSignersFile ~/lab/signing-and-releases/revoking/keys/allowed_signers
  git verify-commit revoked > ../before.txt 2>&1
  cp ../keys/gone.pub ../keys/revoked_keys
  git config set --local gpg.ssh.revocationFile ~/lab/signing-and-releases/revoking/keys/revoked_keys
  git verify-commit revoked > ../after.txt 2>&1
  git verify-commit main > ../others.txt 2>&1
  cat ../before.txt ../after.txt ../others.txt
```

## Check yourself

```quiz
id: trust-two-questions
question: "`git verify-commit` prints `Good \"git\" signature with ED25519 key SHA256:…` and then `No principal matched.`, and exits 1. Is the commit signed?"
options:
  - id: a
    text: "No — the verification failed."
  - id: b
    text: "Yes, and the signature is intact; what is missing is a line in the allowed signers file saying whose key that is."
    correct: true
  - id: c
    text: "Yes, but the commit was altered after signing."
  - id: d
    text: "Only partly — the message is signed but the tree is not."
explanation: "The two lines answer two different questions. The first says the bytes match a signature made by that key. The second says Git has no entry for that key, so it cannot attribute it to anyone. `%G?` reports `U`, and the exit status is 1 because the policy question failed, not the arithmetic one."
```

```quiz
id: trust-b-versus-u
question: "What is the difference between `%G?` reporting `B` and reporting `U`?"
options:
  - id: a
    text: "`B` means the key is untrusted and `U` means the signature is broken."
  - id: b
    text: "`B` means the signature does not match the bytes; `U` means it does match, but the key is not in the allowed signers file or not valid for that time."
    correct: true
  - id: c
    text: "They are the same; `B` is the older spelling."
  - id: d
    text: "`B` applies to tags and `U` to commits."
explanation: "`B` is a failure of the signature itself — a changed byte, or a revoked key, which SSH verification also treats as a signature failure. `U` is a sound signature whose key nobody vouched for, or whose `valid-after` or `valid-before` window does not cover the commit's timestamp."
```

```quiz
id: trust-merge-guard
question: "`git merge --verify-signatures` refuses with `fatal: Commit … does not have a GPG signature.` What does that tell you about the branch?"
options:
  - id: a
    text: "The branch tip was signed by a key missing from the allowed signers file."
  - id: b
    text: "Its tip commit carries no signature at all."
    correct: true
  - id: c
    text: "The signing key was revoked."
  - id: d
    text: "`gpg.format` is set wrongly."
explanation: "That wording is the `N` case. A tip signed by an unknown key gives the different message about an untrusted signature, allegedly by nobody; a revoked or altered one gives a message about a bad signature. All three exit 128 and leave the branch where it was."
```

```quiz
id: trust-rotate-a-key
question: "A signing key is retired and replaced. How do commits signed with the old key keep verifying?"
options:
  - id: a
    text: "They are re-signed with the new key."
  - id: b
    text: "The old key stays in the allowed signers file with `valid-before` set to the day it was retired, and the new key gets `valid-after`."
    correct: true
  - id: c
    text: "The old key is added to the revocation file."
  - id: d
    text: "They stop verifying, and that is expected."
explanation: "The validity options are compared against the commit's own timestamp, not the clock, so a `valid-before` window keeps old history verifying while making the retired key useless for anything new. Revocation is for a key that was lost or copied, and it fails every signature the key ever made."
```
