---
id: final-provenance-audit
title: "Final provenance audit"
summary: "The project is finished, released and deployed, and this lesson believes none of it on anybody's word. It starts at the digest production is serving and works backwards — the image's own labels, the page the image serves, the release note, the signature on the merge, the signature on the tag and the fingerprint behind it, the review and the evidence, the origin's accept line — recomputing every claim instead of reading it. Then it makes the origin refuse four pushes it should refuse, proves nothing moved, and rehearses the rollback and the roll forward."
minutes: 120
objectives:
  - "Turn what an environment serves into a digest you can name and look up"
  - "Tell an index digest, a config digest and a local image id apart"
  - "Read the commit out of a running image's labels and check it against `main`"
  - "Survey signatures across history with `%G?` instead of one commit at a time"
  - "Verify a release tag and check its key against the project's authorized list"
  - "Read a review and its evidence from notes, and check the reviewer is not the author"
  - "Make a policed origin refuse four bad pushes, and prove it refused all four"
  - "Rehearse a rollback from a release note, then roll forward again"
sources:
  - title: "git-verify-commit"
    url: https://git-scm.com/docs/git-verify-commit
  - title: "git-verify-tag"
    url: https://git-scm.com/docs/git-verify-tag
  - title: "git-log"
    url: https://git-scm.com/docs/git-log
  - title: "git-notes"
    url: https://git-scm.com/docs/git-notes
resources:
  - title: "Pro Git: signing your work"
    url: https://git-scm.com/book/en/v2/Git-Tools-Signing-Your-Work
    kind: book
    note: "The chapter that makes the signatures; this lesson is the chapter that reads them back. Short, and worth re-reading now that there is something signed to look at."
  - title: "OCI image spec: annotations"
    url: https://github.com/opencontainers/image-spec/blob/main/annotations.md
    kind: reference
    note: "Where the label names in this lesson come from. Read the version and revision entries; the rest of the list is the vocabulary everything else in the industry builds provenance on."
  - title: "SLSA: provenance"
    url: https://slsa.dev/spec/v1.0/provenance
    kind: reference
    note: "What a signed, machine-readable version of this lesson's report looks like when a build system produces it. Read the model, not the JSON; the questions are the same ones asked here by hand."
---

The project is finished. There is an origin with rules, a `main` of merges, three releases, four green checks on the last of them, a signed tag, an image in a registry and two environments serving it. Six lessons built all of that, and every one of them ended by printing something reassuring.

This lesson believes none of it.

An audit is not trust and it is not a second opinion. It is recomputation: taking each claim the project makes about itself and deriving it again from something that cannot have been written to please you. The digest production serves comes from the registry, not from a release note. The commit the image was built from comes out of the image, not out the build log. The signature comes from the key, the key comes from the authorized list, the approval comes from somebody else's clone, and the accept line comes from the origin's own log of what it allowed. Where two of those disagree, the disagreement is the finding.

Nothing in this lesson changes the project. Four pushes are refused on purpose, a rollback is rehearsed and rolled forward again, and at the end the origin is exactly where it started.

## What is here

`~/lab/capstone/auditing` is the finished project: the policed origin, the maintainer's clone, the contributor's clone, a throwaway keyring and the backup from the previous lesson.

```console runnable
$ ls
ash
backups
day
keyring
origin.git

$ git -C day log --oneline --first-parent -4
54ffda4 merge: label the image with the commit it came from
360c15b merge: revert the page-shape merge and call it 0.1.1
bbdf2f6 merge: demand a page of one line
63c00b7 merge: show the build on the page

$ git -C origin.git for-each-ref --format="%(refname)"
refs/heads/contrib/ash/health-endpoint
refs/heads/contrib/ash/image-labels
refs/heads/contrib/ash/version-banner
refs/heads/contrib/day/page-shape
refs/heads/contrib/day/page-shape-revert
refs/heads/main
refs/notes/pipeline
refs/notes/releases
refs/notes/reviews
refs/tags/v0.1.0
refs/tags/v0.1.1
refs/tags/v0.1.2
```

Twelve refs, and every one of them is evidence: five contribution branches that were offered and accepted, `main`, three notes refs holding the pipeline's evidence, the reviews and the release manifests, and three release tags.

The clone has one more merge than the previous lesson ended with. While the project was being recovered, the contributor proposed one last change: label the image with the version and the commit it was built from. It was reviewed, merged, released as `v0.1.2` and promoted. That change is the reason this audit can start from a running container and get all the way back to a commit, which is the shape every real provenance story has.

## What is running

Start at the end. Not at `main`, not at the tag: at the thing serving traffic.

```console runnable
$ cd day

$ sh tools/deployed.sh production
deployed: production serves sha256:20c2f24465e955cd8e47489b192ce96d5f3a6e8676b0ef58b39448d7d8894dac, which is v0.1.2 from 54ffda4cd413

$ sh tools/deployed.sh staging
deployed: staging serves sha256:4c701f8ceaf714594ca3864ef2c1052e7ec27efffd2fa1557503851a43f42259, which is v0.1.1 from 360c15b46b3a

$ dg=$(crane digest 127.0.0.1:5001/yard/app:production)

$ echo $dg
sha256:20c2f24465e955cd8e47489b192ce96d5f3a6e8676b0ef58b39448d7d8894dac
```

`deployed.sh` already answers more than it was asked, because it looks the digest up in the release notes and tells you which release claims it. That is convenient and it is exactly the kind of convenience an audit should not accept. The tool read the notes in this clone. The digest came from the registry. Only one of those two halves is hard to forge, so take the digest and leave the interpretation for later.

The registry has five names for three images.

```console runnable
$ crane ls 127.0.0.1:5001/yard/app
0.1.0
0.1.1
0.1.2
production
staging

$ for t in 0.1.0 0.1.1 0.1.2 production staging; do printf "%s %s\n" $t $(crane digest 127.0.0.1:5001/yard/app:$t); done
0.1.0 sha256:0d774481a8d1ed436cf9ebc1ab7998d9b1b8e232b170c27f0c12c6dc46d51288
0.1.1 sha256:4c701f8ceaf714594ca3864ef2c1052e7ec27efffd2fa1557503851a43f42259
0.1.2 sha256:20c2f24465e955cd8e47489b192ce96d5f3a6e8676b0ef58b39448d7d8894dac
production sha256:20c2f24465e955cd8e47489b192ce96d5f3a6e8676b0ef58b39448d7d8894dac
staging sha256:4c701f8ceaf714594ca3864ef2c1052e7ec27efffd2fa1557503851a43f42259
```

Two of those names are moving, and the rest are not. `0.1.0`, `0.1.1` and `0.1.2` are what the release workflow pushed, one per release, and they are never retagged. `production` and `staging` are pointers that an operator moves, which is why `production` has the same digest as `0.1.2` right now and had the same digest as `0.1.1` yesterday. An environment name tells you nothing durable; the digest under it does.

## Three numbers that all look alike

A digest is a sha256 of some bytes, and this project has three sets of bytes that each have one. Confusing them is the most common way a provenance argument quietly stops being an argument.

```console runnable
$ crane manifest 127.0.0.1:5001/yard/app@$dg | head -12
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.index.v1+json",
  "manifests": [
    {
      "mediaType": "application/vnd.oci.image.manifest.v1+json",
      "digest": "sha256:48de185310c8b69e679522f6c07c3aaae57f685cdaddfd44cfff0ca9de1fa495",
      "size": 2185,
      "platform": {
        "architecture": "arm64",
        "os": "linux"
      }
```

What `production` names is an index: a small document listing one manifest per platform, plus an attestation manifest that `docker buildx` attached when it built. The index is what the registry serves under a tag, and the digest of the index is the digest everything in this project records.

Ask for the platform's own manifest and there is a second digest in it.

```console runnable
$ crane manifest --platform linux/arm64 127.0.0.1:5001/yard/app@$dg | head -8
{
  "schemaVersion": 2,
  "mediaType": "application/vnd.oci.image.manifest.v1+json",
  "config": {
    "mediaType": "application/vnd.oci.image.config.v1+json",
    "digest": "sha256:039d8870c30bf998984296f07e634855d8edb53104847811f7a279a7aede2d93",
    "size": 13714
  },

$ git notes --ref=pipeline show main | grep "build:"
      "note": "build: app:54ffda4cd413 is sha256:32ec6904cf95913dd4e75ec36b2a51e2fea73ea80e57f23736bd2e0f108cf25d"
```

The config digest names the image's configuration blob — the environment, the entrypoint, the labels and the history. The build note records a third number again, and that one is the local image id `docker build` printed on the machine that ran it, which is the config digest of the image as the local daemon stored it, not of anything in the registry.

Three numbers, three different objects, and only the first one answers "what is production serving". Say which one you mean every single time. [[delivery]] is where the publishing side of this distinction lives; the audit side is that a report naming a digest without saying which kind of digest it is has not named anything.

## What the image says about itself

The change released as `v0.1.2` added two labels to the Dockerfile, which means the running image now carries the version and the commit it was built from inside its own configuration.

```console runnable
$ crane config --platform linux/arm64 127.0.0.1:5001/yard/app@$dg | tr , "\n" | grep opencontainers
"org.opencontainers.image.revision":"54ffda4cd413"
"org.opencontainers.image.version":"0.1.2"}
"created_by":"LABEL org.opencontainers.image.version=0.1.2"
"created_by":"LABEL org.opencontainers.image.revision=54ffda4cd413"

$ rev=$(crane config --platform linux/arm64 127.0.0.1:5001/yard/app@$dg | tr , "\n" | grep -m1 image.revision | cut -d\" -f4)

$ echo $rev
54ffda4cd413

$ git rev-parse --short=12 main
54ffda4cd413
```

Four lines come back, and only the first two are labels. The other two are the image's build history, where the `LABEL` instructions themselves are recorded — same text, different meaning, and a careless grep would count them as confirmation of each other. The first match is the label, and its value is a commit id that matches `main` in the clone.

That match is the single most useful link in the chain. It is also the weakest claim in the chain, and it is worth being precise about why: a label is a string that whoever ran the build chose to write. It proves the build said it came from that commit. It does not prove it did. What makes the label worth reading is that it is now inside a signed, immutable object — the digest is content-addressed, the digest is in a note, and the note is on a commit that a signed tag names — so the string cannot be changed after the fact without breaking everything downstream of it.

## What the image actually serves

A label is a claim. The page is bytes.

```console runnable
$ crane export --platform linux/arm64 127.0.0.1:5001/yard/app@$dg - | tar -xO usr/share/nginx/html/index.html
app 0.1.2 54ffda4cd413
build 54ffda4cd413 on nginx

$ git show main:src/index.html.in
app @VERSION@ @REVISION@
build @REVISION@ on nginx

$ git show main:VERSION
0.1.2
```

The template in the commit has two placeholders, `VERSION` is `0.1.2`, and the page the registry serves has exactly those two values substituted in, with the same twelve-character commit as the label. Nobody wrote that page by hand: the Dockerfile's `sed` produced it during the build, from the file in the tree, and the result is in a layer whose digest is under the index digest production serves. The page agrees with the labels and the labels agree with the commit.

This is the one place in the audit where the thing being served is checked against the thing in the repository, rather than against another record about it. Every project has a version of this check available, and almost nobody runs it.

## What the project claims it published

Now the release note, which is the project's own statement of what it published.

```console runnable
$ sh tools/released.sh v0.1.2
released: v0.1.2 is 54ffda4cd413, 127.0.0.1:5001/yard/app at sha256:20c2f24465e955cd8e47489b192ce96d5f3a6e8676b0ef58b39448d7d8894dac

$ git notes --ref=releases show main
{
  "tag": "v0.1.2",
  "version": "0.1.2",
  "commit": "54ffda4cd413b79c40b1053efd6768fe15ef807a",
  "image": "127.0.0.1:5001/yard/app",
  "digest": "sha256:20c2f24465e955cd8e47489b192ce96d5f3a6e8676b0ef58b39448d7d8894dac",
  "at": "2026-10-21T20:03:09Z"
}

$ git notes --ref=releases show main | grep digest | cut -d\" -f4
sha256:20c2f24465e955cd8e47489b192ce96d5f3a6e8676b0ef58b39448d7d8894dac
```

Five fields, written by the release workflow in [[github-actions]] and attached to the released commit as a note on `refs/notes/releases`. The digest matches the one the registry serves under `production`. The commit matches `main` and matches the label. The tag field matches the tag the note hangs under, which is what `released.sh` checks before it will answer at all.

Notice where the note lives: on the commit, not on the tag. The tag is one object away and could be deleted and rewritten; the note travels with the commit it describes, and [[refs-and-storage]] is why that namespace is a ref like any other and can be pushed, fetched and — as the previous lesson found — pruned.

## Who signed what

The project has been signing tags since its first release and signing commits since exactly one merge ago. An audit should be able to say which commits are signed without verifying them one at a time.

```console runnable
$ git log --format="%G? %h %ae %s" --first-parent -6
G 54ffda4 day@yard.example merge: label the image with the commit it came from
N 360c15b day@yard.example merge: revert the page-shape merge and call it 0.1.1
N bbdf2f6 day@yard.example merge: demand a page of one line
N 63c00b7 day@yard.example merge: show the build on the page
N 6cec381 day@yard.example merge: a health endpoint the deployment can probe
N 244e00a day@yard.example feat: the app, its Dockerfile and the rules for contributing to it

$ git verify-commit main
gpg: Signature made Wed Oct 21 20:03:07 2026 UTC
gpg:                using EDDSA key 4082F8574875212E35ECA870E27444002289FDCE
gpg: Good signature from "Day Baker <day@yard.example>" [ultimate]

$ git verify-commit main^2 || echo "verify-commit exits $?"
verify-commit exits 1

$ git log --format="%G? %h %s" -4
G 54ffda4 merge: label the image with the commit it came from
N 138cbbe release: 0.1.2 is the labelled version
N 6bd3e38 feat: label the image with the version and commit it came from
N 360c15b merge: revert the page-shape merge and call it 0.1.1
```

The `%G?` format answers that in one column: `G` is a good signature, `N` is no signature at all, and the ones worth knowing about are `B` for bad, `U` for good-but-untrusted and `X` for good-but-expired. One merge is signed. The five before it are not, and the two commits that merge brought in are not either.

Say that plainly in a report, because it is the honest version of what the signature proves: `v0.1.2` is a signed merge by the maintainer, and the history under it is unsigned. The signature covers the merge commit's own content, which includes the ids of both its parents and therefore the whole tree reachable from them — so it does pin the content — but it says nothing about who wrote the commits that content came from. That is what the review record is for, and it is why this project's rules ask for both.

`git verify-commit` on an unsigned commit is silent and exits 1, which is why the survey format is the better first tool: it tells you the shape of the history before you start asking about individual objects. [[inspecting-history]] has the rest of the format's vocabulary.

## The tag and the key behind it

The tag is where this project puts its name on a release.

```console runnable
$ git cat-file -p v0.1.2 | head -6
object 54ffda4cd413b79c40b1053efd6768fe15ef807a
type commit
tag v0.1.2
tagger Day Baker <day@yard.example> 1792612989 +0000

release v0.1.2: the image says which commit it came from

$ GNUPGHOME=../origin.git/release-keys git verify-tag v0.1.2
gpg: Signature made Wed Oct 21 20:03:09 2026 UTC
gpg:                using EDDSA key 4082F8574875212E35ECA870E27444002289FDCE
gpg: Good signature from "Day Baker <day@yard.example>" [unknown]
gpg: WARNING: This key is not certified with a trusted signature!
gpg:          There is no indication that the signature belongs to the owner.
Primary key fingerprint: 4082 F857 4875 212E 35EC  A870 E274 4400 2289 FDCE

$ fpr=$(GNUPGHOME=../origin.git/release-keys git verify-tag --raw v0.1.2 2>&1 | grep VALIDSIG | cut -d" " -f3)

$ echo $fpr
4082F8574875212E35ECA870E27444002289FDCE

$ cat ../origin.git/release-keys/authorized
4082F8574875212E35ECA870E27444002289FDCE

$ echo $fpr | grep -xf ../origin.git/release-keys/authorized
4082F8574875212E35ECA870E27444002289FDCE
```

Three separate questions get answered there, and they are not the same question.

The first is whether the signature is good, which `git verify-tag` answers against whatever keyring it is pointed at. Pointing it at the origin's own `release-keys` is deliberate: that is the keyring the hook uses, and verifying against the clone's keyring would only prove the clone trusts itself. The warning in the output is correct and expected — that keyring holds public keys and no trust at all, which is precisely what makes it a neutral witness.

The second is which key signed it, in the only form worth comparing: a full fingerprint, taken from the machine-readable `VALIDSIG` line rather than from the human-readable text.

The third is whether that key is one this project releases with, which is a policy question and not a cryptographic one. The answer is a file, `authorized`, and the check is a literal line match. Those two ideas are separate and the gap between them is where a lot of real supply-chain incidents live: a signature can be perfectly good and still be from a key nobody authorized. [[signing-and-releases]] builds this list; the audit is the half that reads it back.

## Who read it, and who wrote it

The policy says `main` takes work somebody other than its author has read. Both halves of that are checkable.

```console runnable
$ sh tools/reviews.sh main^2
138cbbef7e07
  pipeline  build=success lint=success scan=success test=success
  review    approved by day@yard.example

$ git notes --ref=reviews show main^2
{
  "commit": "138cbbef7e072dbea2c10af27fde8a58f0d1008f",
  "reviewer": "day@yard.example",
  "verdict": "approved",
  "at": "2026-10-21T20:03:07Z"
}

$ git log -1 --format="%ae" main^2
ash@yard.example

$ grep "accept refs/heads/main" ../origin.git/policy.log | tail -1
2026-10-21T20:03:07Z accept refs/heads/main 54ffda4cd413 integrated 138cbbef7e07 approved by day@yard.example
```

The review is a note on the contribution's tip, written by the reviewer in their own clone and pushed to `refs/notes/reviews`. It says who approved it. The commit's author says who wrote it. They are different people, which is what the rule asks for.

They are not, however, the two people you might expect: the reviewer here is the maintainer, who also performed the merge. The policy permits that — it requires only that the reviewer not be the author — and this is a finding for the report rather than a violation. A project that wants the integrator and the approver to be different people has to say so in the hook, because an audit can only check the rule that was written.

The last line is the origin's own record: an accept line naming the merge it allowed, the contribution tip it integrated and the approval it found. That line was written by the hook at push time, on the origin, by a process the pusher does not control. Of every record in this lesson, it is the one with the best claim to being evidence rather than assertion. [[hooks-and-policy]] is where it comes from.

The evidence note is the other half of what the hook demanded.

```console runnable
$ git notes --ref=pipeline show main | head -16
{
  "checks": {
    "build": {
      "at": "2026-10-21T20:03:08Z",
      "conclusion": "success",
      "note": "build: app:54ffda4cd413 is sha256:32ec6904cf95913dd4e75ec36b2a51e2fea73ea80e57f23736bd2e0f108cf25d"
    },
    "lint": {
      "at": "2026-10-21T20:03:08Z",
      "conclusion": "success",
      "note": "lint: 24 scripts parse, 5 proposals are valid JSON, the base image is pinned, VERSION is 0.1.2"
    },
    "scan": {
      "at": "2026-10-21T20:03:09Z",
      "conclusion": "success",
      "note": "scan: app:54ffda4cd413 has no leftovers, nothing credential-shaped, and a page naming 54ffda4cd413"

$ git notes --ref=pipeline show main | grep conclusion
      "conclusion": "success",
      "conclusion": "success",
      "conclusion": "success",
      "conclusion": "success",
```

Four checks, four successes, all recorded against the released commit. The pipeline that produced them was a local workflow run in [[ci-fundamentals]], and the note is the artifact that outlived it.

## What the origin will refuse

An audit that only reads is half an audit. The rules are also claims, and a claim about what a system refuses is tested by making it refuse.

All four of the pushes below come from the maintainer's own clone, with the signing key right there in the keyring, which is the point: the origin does not have a privileged user.

The first is a plain commit on `main`.

```console runnable
$ git commit -q --allow-empty -m "hotfix: just this once"

$ git push origin main
remote: policy: main advances by merging a contribution, and 33b2c057719d is not a merge        
To /home/learner/lab/capstone/auditing/origin.git
 ! [remote rejected] main -> main (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/capstone/auditing/origin.git'

$ git reset -q --hard origin/main
```

Refused: `main` advances by merging a contribution, and that commit is not a merge. Nothing about the content was examined; the shape was wrong and the shape is checked first.

The second is subtler, and it is the one worth rehearsing. A real contribution branch, with a valid proposal, a real change, a real commit — merged into `main` with the maintainer's signature on the merge — and pushed.

```console runnable
$ sh tools/propose.sh quick-fix "a quick one"
wrote proposals/day-quick-fix.json on contrib/day/quick-fix

$ printf "hotfix @REVISION@\n" >> src/index.html.in

$ git add -A

$ git commit -q -m "fix: a quick one"

$ git switch -q main

$ git merge -q --no-ff -S -m "merge: the quick one" contrib/day/quick-fix

$ git log --oneline --first-parent -2
3cd0f2b merge: the quick one
54ffda4 merge: label the image with the commit it came from

$ git push origin main
remote: policy: the branch merged into main was never accepted here: 422b69fa4f2e        
To /home/learner/lab/capstone/auditing/origin.git
 ! [remote rejected] main -> main (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/capstone/auditing/origin.git'
```

Refused, and read the message carefully: the branch merged into `main` was never accepted here. The merge is well formed and signed. The sha it brought in is simply a sha this origin has never seen offered, and the hook knows that because it reads its own log.

```console runnable
$ sha=$(git rev-parse --short=12 main^2)

$ echo $sha
422b69fa4f2e

$ grep -c "accept refs/heads/contrib/.* $sha " ../origin.git/policy.log || echo "no accept line names it"
0
no accept line names it

$ sh tools/reviews.sh main^2
422b69fa4f2e
  pipeline  nothing published
  review    nobody has read it

$ git reset -q --hard origin/main

$ git branch -q -D contrib/day/quick-fix
```

No accept line names it, no evidence has been published for it and nobody has read it. One unapproved sha, three independent reasons to refuse it — and the first of the three needs nothing but the origin's own history of what it has allowed.

The third refusal is a release signed by the wrong key. The keyring holds two secret keys, and only one of them is a key this project releases with.

```console runnable
$ gpg --list-secret-keys --keyid-format=long
/home/learner/lab/capstone/auditing/keyring/pubring.kbx
-------------------------------------------------------
sec   ed25519/E27444002289FDCE 2026-10-21 [SC]
      4082F8574875212E35ECA870E27444002289FDCE
uid                 [ultimate] Day Baker <day@yard.example>

sec   ed25519/274ECEFAADDFEC68 2026-10-21 [SC]
      6D8CEC4B3E564525BFBAF093274ECEFAADDFEC68
uid                 [ultimate] Yard Robot <robot@yard.example>


$ git tag -s -u robot@yard.example -m "release: 0.1.3" v0.1.3 main

$ git tag -v v0.1.3
gpg: Signature made Wed Oct 21 20:03:10 2026 UTC
gpg:                using EDDSA key 6D8CEC4B3E564525BFBAF093274ECEFAADDFEC68
gpg:                issuer "robot@yard.example"
gpg: Good signature from "Yard Robot <robot@yard.example>" [ultimate]
object 54ffda4cd413b79c40b1053efd6768fe15ef807a
type commit
tag v0.1.3
tagger Day Baker <day@yard.example> 1792612990 +0000

release: 0.1.3

$ git push origin v0.1.3
remote: policy: v0.1.3 is signed by 6D8CEC4B3E564525BFBAF093274ECEFAADDFEC68, which is not a key this project releases with        
To /home/learner/lab/capstone/auditing/origin.git
 ! [remote rejected] v0.1.3 -> v0.1.3 (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/capstone/auditing/origin.git'

$ git tag -d v0.1.3
Deleted tag 'v0.1.3' (was 99da450)
```

The signature is good. `git tag -v` says so, in this clone, with no warnings, because the clone trusts both keys — they were both generated here. The origin disagrees, not about the mathematics but about the fingerprint, and the refusal names it. Good signature, wrong signer: the distinction the authorized list exists to make.

The fourth is an attempt to make a notes ref forget something.

```console runnable
$ old=$(git rev-parse refs/notes/reviews)

$ git log --oneline -2 refs/notes/reviews
4fad143 Notes added by 'git notes add'
09af4ab Notes added by 'git notes add'

$ git update-ref refs/notes/reviews refs/notes/reviews^

$ git push --force origin refs/notes/reviews
remote: policy: notes/reviews moves forward only; this push would discard notes this origin already holds        
To /home/learner/lab/capstone/auditing/origin.git
 ! [remote rejected] refs/notes/reviews -> refs/notes/reviews (pre-receive hook declined)
error: failed to push some refs to '/home/learner/lab/capstone/auditing/origin.git'

$ git update-ref refs/notes/reviews $old
```

Refused: what this origin has been told stays told. A notes ref moves forward only, which is what makes the review and evidence records usable as evidence at all. A record that can be quietly rolled back is a record nobody can audit — and [[remotes-and-collaboration]] is where force-pushing is normally somebody's prerogative, which is exactly the prerogative a policed origin takes away.

## Nothing moved

Four refusals, and the only thing that changed is the log.

```console runnable
$ git -C ../origin.git rev-parse --short=12 main
54ffda4cd413

$ git -C ../origin.git for-each-ref --format="%(refname)" refs/tags
refs/tags/v0.1.0
refs/tags/v0.1.1
refs/tags/v0.1.2

$ git status --short

$ tail -4 ../origin.git/policy.log
2026-10-21T20:03:10Z reject refs/heads/main main advances by merging a contribution, and 33b2c057719d is not a merge
2026-10-21T20:03:10Z reject refs/heads/main the branch merged into main was never accepted here: 422b69fa4f2e
2026-10-21T20:03:10Z reject refs/tags/v0.1.3 v0.1.3 is signed by 6D8CEC4B3E564525BFBAF093274ECEFAADDFEC68, which is not a key this project releases with
2026-10-21T20:03:10Z reject refs/notes/reviews notes/reviews moves forward only; this push would discard notes this origin already holds
```

`main` is where it was, there are still three tags and no `v0.1.3`, the clone is clean again, and the origin's log now carries four reject lines beside the accepts. A policy log that records only successes would be the less useful half of this file: the rejects are how you find out what people tried.

## Rehearsing the rollback

A rollback nobody has ever performed is not a plan. This one is two commands, and the material it works from is the release note of the release being rolled back to.

```console runnable
$ sh tools/released.sh v0.1.1
released: v0.1.1 is 360c15b46b3a, 127.0.0.1:5001/yard/app at sha256:4c701f8ceaf714594ca3864ef2c1052e7ec27efffd2fa1557503851a43f42259

$ sh tools/promote.sh production v0.1.1
promote: production now serves sha256:4c701f8ceaf714594ca3864ef2c1052e7ec27efffd2fa1557503851a43f42259, which is v0.1.1

$ sh tools/deployed.sh production
deployed: production serves sha256:4c701f8ceaf714594ca3864ef2c1052e7ec27efffd2fa1557503851a43f42259, which is v0.1.1 from 360c15b46b3a

$ sh tools/deployed.sh staging
deployed: staging serves sha256:4c701f8ceaf714594ca3864ef2c1052e7ec27efffd2fa1557503851a43f42259, which is v0.1.1 from 360c15b46b3a

$ crane config --platform linux/arm64 127.0.0.1:5001/yard/app:production | tr , "\n" | grep opencontainers || echo "this image says nothing about where it came from"
this image says nothing about where it came from
```

`promote.sh` reads `v0.1.1`'s note for its digest, retags that digest as `production`, and then checks the registry agrees. Production and staging are both on `v0.1.1` now, which is the state to leave behind for ten seconds and then undo.

The last command there is the honest part of this rehearsal. The `v0.1.1` image carries no provenance labels at all, because the change that added them is in `v0.1.2`. Roll back past the release that added your labels and you roll back past your own ability to read the image's provenance from the image. The release note is the only link left — which is why the note is attached to the commit and lives in the origin, and not in the image.

Roll forward again, and then try two things that should not work.

```console runnable
$ sh tools/promote.sh production v0.1.2
promote: production now serves sha256:20c2f24465e955cd8e47489b192ce96d5f3a6e8676b0ef58b39448d7d8894dac, which is v0.1.2

$ sh tools/deployed.sh production
deployed: production serves sha256:20c2f24465e955cd8e47489b192ce96d5f3a6e8676b0ef58b39448d7d8894dac, which is v0.1.2 from 54ffda4cd413

$ sh tools/promote.sh production v0.1.3
released: there is no tag v0.1.3 here

$ sh tools/promote.sh preprod v0.1.2
promote: the environments are staging and production, and preprod is neither
```

A release that was never published cannot be deployed, because there is no note to read a digest out of, and the tool refuses by asking for the note rather than by guessing at a tag name. An environment that does not exist is refused by name. Both of those refusals come from the same principle as the hook's: a deployment tool that will accept any string will eventually be handed one.

## The report

The point of the whole exercise is a handful of lines somebody else can check.

```console runnable
$ rm -f ../report.md

$ printf "production serves %s\n" $dg >> ../report.md

$ printf "that image was built from commit %s\n" $rev >> ../report.md

$ printf "which is on main, signed, and released as v0.1.2 by key %s\n" $fpr >> ../report.md

$ printf "approved by %s\n" $(git notes --ref=reviews show main^2 | grep reviewer | cut -d\" -f4) >> ../report.md

$ printf "whose author was %s\n" $(git log -1 --format="%ae" main^2) >> ../report.md

$ cat ../report.md
production serves sha256:20c2f24465e955cd8e47489b192ce96d5f3a6e8676b0ef58b39448d7d8894dac
that image was built from commit 54ffda4cd413
which is on main, signed, and released as v0.1.2 by key 4082F8574875212E35ECA870E27444002289FDCE
approved by day@yard.example
whose author was ash@yard.example
```

Five lines, and every value in them was recomputed in this lesson rather than read out of a summary: the digest from the registry, the commit from the image, the key from the signature, the approver from somebody else's note, the author from the commit itself. The file is worth writing down precisely because it is boring — an audit's output is a set of facts that can be re-derived by anybody who distrusts the auditor.

```console runnable
$ git log --format="%G? %h %s" --first-parent -2
G 54ffda4 merge: label the image with the commit it came from
N 360c15b merge: revert the page-shape merge and call it 0.1.1

$ sh tools/deployed.sh production
deployed: production serves sha256:20c2f24465e955cd8e47489b192ce96d5f3a6e8676b0ef58b39448d7d8894dac, which is v0.1.2 from 54ffda4cd413
```

One signed merge, serving in production, with a release note, a signed tag from an authorized key, four green checks, a review by somebody other than the author and an accept line on the origin to say the rules were applied when it arrived.

## What this chain proves, and what it does not

Write the limits down beside the findings. An audit that oversells itself is worse than no audit, because the next person trusts it.

What is proven. Production serves a specific index digest. The image under that digest was built from a tree containing the page it serves, and declares a commit id. That commit is the tip of `main`, is signed by a key on the project's authorized list, carries four successful checks and one approval from somebody other than the author, and the origin's own log records accepting it under those rules. A release note ties the digest, the commit and the tag together, and it lives on a ref that the origin will not let anybody move backwards.

What is not. The build is not reproducible here: nothing in this project lets a third party rebuild that tree and get that digest back, and the labels are a declaration rather than an attestation. The history under the signed merge is unsigned, so the identity of the contributors rests on the review record and the origin's log rather than on cryptography. The approver and the integrator are the same person, which the rules allow. The checks were produced by a workflow run on the maintainer's machine, which means the evidence is as trustworthy as that machine. And `v0.1.1` has no labels at all, so the provenance of the release immediately behind the current one is note-only.

Every one of those is fixable, and the fixes are the reason the industry's provenance tooling exists: reproducible builds, signed attestations generated by the builder rather than written by the Dockerfile, signing for every commit and not only the merge, and a hook that requires the approver and the integrator to be different people. The first of the resources below is the vocabulary for all of it. What this course gives you is the thing that has to exist first: a project where every claim has exactly one place it can be checked, and the habit of going to that place instead of believing the summary.

## Where this leaves the course

That is the last lesson. The capstone started with an empty directory and a rule, and it ends with a project whose deployment can be traced back to a signed commit by somebody who was not there when any of it was built.

Nothing in the capstone needed a hosted forge, a cloud, a secret or a service. The policy is a shell script in `hooks`, the evidence is a notes ref, the pipeline ran on a laptop, the registry is a container, and the whole audit above is git plumbing and one registry client. The point was never the tooling. It was that an origin can state its rules in a form that applies them, every claim can have a place it is recorded, and anybody with a clone can check the lot — which is what the rest of the course was teaching you to read.
## Tasks

```task
id: audit-trace-what-is-running
title: Trace what is running back to a commit
goal: |
  `~/lab/capstone/tracing` is the finished project. Audit it from the outside in, and write each answer down as you derive it, in a `findings` directory in the lab.

  Seven files, one fact each, recomputed rather than copied out of a summary. `findings/digest` is the digest `production` is serving, taken from the registry. `findings/commit` is the commit the running image declares it was built from, taken out of the image's own labels. `findings/page` is the page that image actually serves. `findings/tag` is the release the project's note says that digest belongs to. `findings/fingerprint` is the full fingerprint of the key that signed that tag, verified against the origin's keyring and not the clone's. `findings/signatures` is a survey of the last six first-parent commits, one line each, in the format that prints a signature status beside every commit. `findings/approver` is the address of whoever approved the change the release was cut from.

  Push nothing. Change nothing in the clones. An audit that modifies the thing it audits has nothing to report.
hints:
  - 'The keys are in the lab, not in your account. `export GNUPGHOME=<lab>/keyring` before anything that signs or verifies, and name the origin''s own keyring on the command when the question is what the origin would believe.'
  - '`crane config --platform linux/arm64 <image>@<digest>` prints the configuration blob, labels and all. It is one long line, so `tr , "\n"` makes it greppable — and the label names appear twice, once as a label and once in the build history.'
  - '`crane export <image>@<digest> - | tar -xO <path>` writes one file out of the image without running it. The page is at `usr/share/nginx/html/index.html`.'
  - 'The survey format is `%G?`, which prints `G`, `N`, `B`, `U` or `X` per commit. `git log --format="%G? %h %ae %s" --first-parent -6`'
  - 'The release note is attached to the commit, not to the tag. `git notes --ref=releases show main`'
checks:
  - name: The digest written down is the one production is serving
    run: 'cd /home/learner/lab/capstone/tracing && test "$(cat findings/digest)" = "$(crane digest 127.0.0.1:5001/yard/app:production)" && echo yes'
    expect: "yes"
  - name: And it is the digest the release note records
    run: 'cd /home/learner/lab/capstone/tracing/day && test "$(cat ../findings/digest)" = "$(git notes --ref=releases show main | grep digest | cut -d\" -f4)" && echo yes'
    expect: "yes"
  - name: The commit written down is the one the image declares
    run: 'cd /home/learner/lab/capstone/tracing && test "$(cat findings/commit)" = "$(crane config --platform linux/arm64 127.0.0.1:5001/yard/app:production | tr , "\n" | grep -m1 image.revision | cut -d\" -f4)" && echo yes'
    expect: "yes"
  - name: And that commit is the tip of main in the origin
    run: 'cd /home/learner/lab/capstone/tracing && test "$(cat findings/commit)" = "$(git -C origin.git rev-parse --short=12 main)" && echo yes'
    expect: "yes"
  - name: The page recorded is the page the image serves
    run: 'cd /home/learner/lab/capstone/tracing && test -s findings/page && test "$(cat findings/page)" = "$(crane export --platform linux/arm64 127.0.0.1:5001/yard/app:production - | tar -xO usr/share/nginx/html/index.html)" && echo yes'
    expect: "yes"
  - name: And both of its lines name the commit
    run: 'cd /home/learner/lab/capstone/tracing && grep -c "$(git -C origin.git rev-parse --short=12 main)" findings/page'
    expect: "2"
  - name: The tag written down is the release that claims the digest
    run: 'cd /home/learner/lab/capstone/tracing/day && test "$(cat ../findings/tag)" = "$(git notes --ref=releases show main | grep tag | cut -d\" -f4)" && echo yes'
    expect: "yes"
  - name: The fingerprint written down signed that tag
    run: 'cd /home/learner/lab/capstone/tracing/day && test "$(cat ../findings/fingerprint)" = "$(GNUPGHOME=$PWD/../origin.git/release-keys git verify-tag --raw v0.1.2 2>&1 | grep VALIDSIG | cut -d" " -f3)" && echo yes'
    expect: "yes"
  - name: And it is a key this project authorizes
    run: 'cd /home/learner/lab/capstone/tracing && grep -xf origin.git/release-keys/authorized findings/fingerprint | wc -l'
    expect: "1"
  - name: The survey found one signed merge and five unsigned commits
    run: 'cd /home/learner/lab/capstone/tracing && test -s findings/signatures && echo "$(grep -c ^G findings/signatures) $(grep -c ^N findings/signatures)"'
    expect: "1 5"
  - name: The approver recorded is the reviewer in the note
    run: 'cd /home/learner/lab/capstone/tracing/day && test "$(cat ../findings/approver)" = "$(git notes --ref=reviews show main^2 | grep reviewer | cut -d\" -f4)" && echo yes'
    expect: "yes"
  - name: And the approver is not the author of what they approved
    run: 'cd /home/learner/lab/capstone/tracing/day && test -s ../findings/approver && test "$(cat ../findings/approver)" != "$(git log -1 --format=%ae main^2)" && echo yes'
    expect: "yes"
  - name: The origin's own accept line names the same approver
    run: 'cd /home/learner/lab/capstone/tracing && grep "accept refs/heads/main" origin.git/policy.log | tail -1 | grep -c -f findings/approver'
    expect: "1"
  - name: Nothing in the lab was changed to find all that out
    run: 'cd /home/learner/lab/capstone/tracing && test -s findings/digest && test "$(git -C origin.git for-each-ref | wc -l)" = 12 && test -z "$(git -C day status --short)" && test "$(git -C day rev-parse main)" = "$(git -C origin.git rev-parse main)" && echo yes'
    expect: "yes"
setup: |
  AUDIT_DIR=/home/learner/lab/capstone/tracing
  @include shared/audit-start.sh
solution: |
  D=/home/learner/lab/capstone/tracing
  export GNUPGHOME=$D/keyring
  cd $D
  mkdir -p findings
  cd day
  crane digest 127.0.0.1:5001/yard/app:production > ../findings/digest
  crane config --platform linux/arm64 127.0.0.1:5001/yard/app:production | tr , "\n" | grep -m1 image.revision | cut -d\" -f4 > ../findings/commit
  crane export --platform linux/arm64 127.0.0.1:5001/yard/app:production - | tar -xO usr/share/nginx/html/index.html > ../findings/page
  git notes --ref=releases show main | grep tag | cut -d\" -f4 > ../findings/tag
  GNUPGHOME=$PWD/../origin.git/release-keys git verify-tag --raw v0.1.2 2>&1 | grep VALIDSIG | cut -d" " -f3 > ../findings/fingerprint
  git log --format="%G? %h %ae %s" --first-parent -6 > ../findings/signatures
  git notes --ref=reviews show main^2 | grep reviewer | cut -d\" -f4 > ../findings/approver
```

```task
id: audit-refuse-the-unapproved
title: Make the origin refuse four pushes
goal: |
  `~/lab/capstone/refusing` is the same finished project. The rules are claims like any other, so test them: from the maintainer's own clone, with the signing key in the keyring, make the origin refuse four pushes and save what it said in a `refusals` directory in the lab.

  `refusals/not-a-merge.txt` is what happens when a plain commit is pushed onto `main`. `refusals/never-accepted.txt` is what happens when a well-formed, signed merge brings in a contribution this origin has never been offered — build the branch properly, with a proposal and a real change, so that the only thing wrong with it is that nobody has seen it. `refusals/wrong-key.txt` is what happens when a release tag is signed by the other secret key in the keyring, the one the project has never authorized. `refusals/notes-backwards.txt` is what happens when `refs/notes/reviews` is moved back one commit and force-pushed.

  Leave both clones exactly as you found them when you are done — no extra branch, no extra tag, the notes ref back where it was, nothing uncommitted — and leave the origin with four more lines in its log and nothing else changed.
hints:
  - 'Each refusal goes to a file with both streams, because the policy sentence arrives on stderr. `git push origin main > ../refusals/not-a-merge.txt 2>&1`'
  - '`tools/propose.sh <topic> "<title>"` starts a contribution branch with a valid proposal on it. Commit a real change too, then merge it with `git merge --no-ff -S`, which signs the merge.'
  - 'The second key is in the keyring beside the maintainer''s. `gpg --list-secret-keys` shows both, and `git tag -s -u robot@yard.example` signs with it.'
  - 'A rewind needs `--force` to leave the client at all, and the refusal is the origin''s. Save the old tip first — `old=$(git rev-parse refs/notes/reviews)` — and put it back with `git update-ref` afterwards.'
  - '`git reset --hard origin/main` undoes a local merge or commit; `git branch -D` and `git tag -d` remove what is left over.'
checks:
  - name: A plain commit on main was refused for its shape
    run: 'cd /home/learner/lab/capstone/refusing && grep -c "is not a merge" refusals/not-a-merge.txt'
    expect: "1"
  - name: The signed merge of an unoffered branch was refused
    run: 'cd /home/learner/lab/capstone/refusing && grep -c "never accepted here" refusals/never-accepted.txt'
    expect: "1"
  - name: And no accept line in the origin's log names the sha it refused
    run: 'cd /home/learner/lab/capstone/refusing && s=$(sed -n "s/.*never accepted here: \([0-9a-f]*\).*/\1/p" refusals/never-accepted.txt) && test -n "$s" && grep -c "accept refs/heads/contrib/.* $s " origin.git/policy.log'
    expect: "0"
  - name: The release signed by the other key was refused by fingerprint
    run: 'cd /home/learner/lab/capstone/refusing && f=$(sed -n "s/.*is signed by \([0-9A-F]*\),.*/\1/p" refusals/wrong-key.txt) && test -n "$f" && echo "$f" | grep -c -xf origin.git/release-keys/authorized'
    expect: "0"
  - name: And the key it named is the robot's
    run: 'cd /home/learner/lab/capstone/refusing && test "$(sed -n "s/.*is signed by \([0-9A-F]*\),.*/\1/p" refusals/wrong-key.txt)" = "$(GNUPGHOME=$PWD/keyring gpg --list-keys --with-colons robot@yard.example | sed -n "s/^fpr:*\([0-9A-F]*\):.*/\1/p" | head -1)" && echo same'
    expect: "same"
  - name: The rewound notes ref was refused for moving backwards
    run: 'cd /home/learner/lab/capstone/refusing && grep -c "moves forward only" refusals/notes-backwards.txt'
    expect: "1"
  - name: The origin wrote four rejections into its log
    run: 'cd /home/learner/lab/capstone/refusing && grep -c reject origin.git/policy.log'
    expect: "4"
  - name: Main in the origin is still the commit the release note names
    run: 'cd /home/learner/lab/capstone/refusing && test -f refusals/not-a-merge.txt && test "$(git -C origin.git rev-parse main)" = "$(git -C day notes --ref=releases show main | grep -w commit | cut -d\" -f4)" && echo yes'
    expect: "yes"
  - name: The origin still has three tags
    run: 'cd /home/learner/lab/capstone/refusing && test -f refusals/wrong-key.txt && git -C origin.git for-each-ref refs/tags | wc -l'
    expect: "3"
  - name: And none of them is the refused release
    run: 'cd /home/learner/lab/capstone/refusing && test -f refusals/wrong-key.txt && git -C origin.git tag | grep -c v0.1.3'
    expect: "0"
  - name: Every review the origin held is still there
    run: 'cd /home/learner/lab/capstone/refusing && test -f refusals/notes-backwards.txt && git -C origin.git notes --ref=reviews list | wc -l'
    expect: "5"
  - name: The clone has nothing uncommitted left over
    run: 'cd /home/learner/lab/capstone/refusing && test -f refusals/never-accepted.txt && test -z "$(git -C day status --short)" && echo yes'
    expect: "yes"
  - name: No leftover branch and no leftover tag in the clone
    run: 'cd /home/learner/lab/capstone/refusing && test -f refusals/wrong-key.txt && test "$(git -C day tag | wc -l)" = 3 && git -C day branch --list "contrib/day/quick-fix" | wc -l'
    expect: "0"
  - name: The clone's main and notes ref are the origin's again
    run: 'cd /home/learner/lab/capstone/refusing && test -f refusals/notes-backwards.txt && test "$(git -C day rev-parse main)" = "$(git -C origin.git rev-parse main)" && test "$(git -C day rev-parse refs/notes/reviews)" = "$(git -C origin.git rev-parse refs/notes/reviews)" && echo yes'
    expect: "yes"
setup: |
  AUDIT_DIR=/home/learner/lab/capstone/refusing
  @include shared/audit-start.sh
solution: |
  D=/home/learner/lab/capstone/refusing
  export GNUPGHOME=$D/keyring
  cd $D/day
  mkdir -p ../refusals
  git commit -q --allow-empty -m "hotfix: just this once"
  git push origin main > ../refusals/not-a-merge.txt 2>&1
  git reset -q --hard origin/main
  sh tools/propose.sh quick-fix "a quick one"
  printf "hotfix @REVISION@\n" >> src/index.html.in
  git add -A
  git commit -q -m "fix: a quick one"
  git switch -q main
  git merge -q --no-ff -S -m "merge: the quick one" contrib/day/quick-fix
  git push origin main > ../refusals/never-accepted.txt 2>&1
  git reset -q --hard origin/main
  git branch -q -D contrib/day/quick-fix
  git tag -s -u robot@yard.example -m "release: 0.1.3" v0.1.3 main
  git push origin v0.1.3 > ../refusals/wrong-key.txt 2>&1
  git tag -d v0.1.3
  old=$(git rev-parse refs/notes/reviews)
  git update-ref refs/notes/reviews refs/notes/reviews^
  git push --force origin refs/notes/reviews > ../refusals/notes-backwards.txt 2>&1
  git update-ref refs/notes/reviews $old
```

```task
id: audit-rehearse-the-rollback
title: Rehearse the rollback and roll forward
goal: |
  `~/lab/capstone/rehearsing` is the finished project with `production` on `v0.1.2` and `staging` a release behind. Rehearse the rollback, and record it in a `rollback` directory in the lab.

  Write the digest `v0.1.1` published to `rollback/v0.1.1-digest`, taken from what the project recorded rather than from the registry. Roll `production` back to that release and save the tool's own output to `rollback/promoted.txt`, then ask the environment what it is serving and save that to `rollback/served.txt`. While it is rolled back, try to read the provenance labels out of the image `production` now serves and put whatever you get — including nothing — in `rollback/labels.txt`.

  Then roll forward. Save the promotion and the question that follows it to `rollback/rolled-forward.txt`, both in the same file. Finish by proving two things the deployment tool will not do: `rollback/refused-unreleased.txt` is its answer when asked to deploy `v0.1.3`, which was never published, and `rollback/refused-environment.txt` is its answer when asked to deploy to an environment called `preprod`. Leave `staging` alone, push nothing, and release nothing.
hints:
  - '`tools/released.sh <tag> digest` prints one field of the release note, which is where a rollback gets its digest from.'
  - '`tools/promote.sh <environment> <tag>` retags the digest that release recorded, and `tools/deployed.sh <environment>` asks the registry and the notes what is there now.'
  - 'A grep that finds nothing writes an empty file and exits non-zero. If the image has no labels to read, say so in the file rather than leaving it empty.'
  - 'Both refusals are expected, so redirect both streams and carry on. `sh tools/promote.sh production v0.1.3 > ../rollback/refused-unreleased.txt 2>&1`'
checks:
  - name: The digest v0.1.1 published was written down
    run: 'cd /home/learner/lab/capstone/rehearsing/day && test "$(cat ../rollback/v0.1.1-digest)" = "$(sh tools/released.sh v0.1.1 digest)" && echo yes'
    expect: "yes"
  - name: The rollback's own output names the release it rolled back to
    run: 'cd /home/learner/lab/capstone/rehearsing && grep -c "which is v0.1.1" rollback/promoted.txt'
    expect: "1"
  - name: The environment was asked what it served afterwards
    run: 'cd /home/learner/lab/capstone/rehearsing && grep -c "production serves" rollback/served.txt'
    expect: "1"
  - name: And what it served was the digest from the release note
    run: 'cd /home/learner/lab/capstone/rehearsing && grep -c -f rollback/v0.1.1-digest rollback/served.txt'
    expect: "1"
  - name: The rolled-back image had no provenance labels to read
    run: 'cd /home/learner/lab/capstone/rehearsing && test -s rollback/labels.txt && grep -c opencontainers rollback/labels.txt'
    expect: "0"
  - name: Production is serving the current release again
    run: 'cd /home/learner/lab/capstone/rehearsing/day && test -s ../rollback/promoted.txt && test "$(crane digest 127.0.0.1:5001/yard/app:production)" = "$(sh tools/released.sh v0.1.2 digest)" && echo yes'
    expect: "yes"
  - name: And the project agrees that is v0.1.2
    run: 'cd /home/learner/lab/capstone/rehearsing/day && test -s ../rollback/served.txt && sh tools/deployed.sh production | cut -d" " -f7'
    expect: "v0.1.2"
  - name: The roll forward was recorded with the answer that followed it
    run: 'cd /home/learner/lab/capstone/rehearsing && grep -c "which is v0.1.2" rollback/rolled-forward.txt'
    expect: "2"
  - name: Staging was left where it was
    run: 'cd /home/learner/lab/capstone/rehearsing/day && test -s ../rollback/served.txt && test "$(crane digest 127.0.0.1:5001/yard/app:staging)" = "$(sh tools/released.sh v0.1.1 digest)" && echo yes'
    expect: "yes"
  - name: Deploying a release that was never published was refused
    run: 'cd /home/learner/lab/capstone/rehearsing && grep -c "there is no tag v0.1.3 here" rollback/refused-unreleased.txt'
    expect: "1"
  - name: An environment this project does not have was refused by name
    run: 'cd /home/learner/lab/capstone/rehearsing && grep -c "preprod is neither" rollback/refused-environment.txt'
    expect: "1"
  - name: The registry still has the five names it started with
    run: 'cd /home/learner/lab/capstone/rehearsing && test -s rollback/promoted.txt && crane ls 127.0.0.1:5001/yard/app | wc -l'
    expect: "5"
  - name: Nothing was pushed and nothing was released
    run: 'cd /home/learner/lab/capstone/rehearsing && test -s rollback/served.txt && test "$(git -C origin.git for-each-ref | wc -l)" = 12 && git -C day notes --ref=releases list | wc -l'
    expect: "3"
setup: |
  AUDIT_DIR=/home/learner/lab/capstone/rehearsing
  @include shared/audit-start.sh
solution: |
  D=/home/learner/lab/capstone/rehearsing
  cd $D/day
  mkdir -p ../rollback
  sh tools/released.sh v0.1.1 digest > ../rollback/v0.1.1-digest
  sh tools/promote.sh production v0.1.1 > ../rollback/promoted.txt 2>&1
  sh tools/deployed.sh production > ../rollback/served.txt 2>&1
  crane config --platform linux/arm64 127.0.0.1:5001/yard/app:production | tr , "\n" | grep opencontainers > ../rollback/labels.txt || printf "no provenance labels in this image\n" > ../rollback/labels.txt
  sh tools/promote.sh production v0.1.2 > ../rollback/rolled-forward.txt 2>&1
  sh tools/deployed.sh production >> ../rollback/rolled-forward.txt 2>&1
  sh tools/promote.sh production v0.1.3 > ../rollback/refused-unreleased.txt 2>&1
  sh tools/promote.sh preprod v0.1.2 > ../rollback/refused-environment.txt 2>&1
```

```task
id: audit-write-the-report
title: Write the report from a clone of your own
goal: |
  `~/lab/capstone/reporting` is the finished project one last time. Everything you have derived so far came out of the maintainer's clone, which is the clone with the most reasons to agree with itself. Do the whole audit again from a clone that holds nothing but what the origin gave it.

  Clone the origin into `audit` in the lab, teach it to fetch the notes refs as well as the branches, and fetch. Then write `report.md` in that clone — five lines, no more — naming the digest `production` serves, the commit the running image declares it was built from, the release tag and the full fingerprint of the key that signed it, the address of whoever approved the change, and the address of whoever wrote it. Derive every one of those in the new clone, and verify the signature on `main` there too, against the origin's keyring rather than your own.

  Push nothing from it. The point of the clone is that somebody who distrusts you entirely could make the same one and get the same five lines.
hints:
  - 'A plain clone brings branches and tags and nothing else. `git config --add remote.origin.fetch "+refs/notes/*:refs/notes/*"` and fetch again.'
  - 'The origin''s public keyring is next door, and it is the one that answers what the origin believes. `GNUPGHOME=$PWD/../origin.git/release-keys git verify-commit main`'
  - 'Build the report out of variables you set from the real sources, so that a value cannot be in the file without having been derived. `printf "production serves %s\n" $dg > report.md`'
  - 'Five lines means `wc -l` says five. Each fact on its own line, and nothing else in the file.'
checks:
  - name: There is a clone of the origin to audit from
    run: 'cd /home/learner/lab/capstone/reporting && test -d audit/.git && git -C audit rev-parse --is-inside-work-tree'
    expect: "true"
  - name: It fetched the three notes refs as well as the branches
    run: 'cd /home/learner/lab/capstone/reporting && git -C audit for-each-ref --format="%(refname)" refs/notes | wc -l'
    expect: "3"
  - name: The report was written in that clone
    run: 'cd /home/learner/lab/capstone/reporting && test -s audit/report.md && echo yes'
    expect: "yes"
  - name: It is five lines of findings and nothing else
    run: 'cd /home/learner/lab/capstone/reporting && test -s audit/report.md && wc -l < audit/report.md'
    expect: "5"
  - name: It names the digest production is serving
    run: 'cd /home/learner/lab/capstone/reporting && grep -c "$(crane digest 127.0.0.1:5001/yard/app:production)" audit/report.md'
    expect: "1"
  - name: It names the commit the running image declares
    run: 'cd /home/learner/lab/capstone/reporting && grep -c "$(crane config --platform linux/arm64 127.0.0.1:5001/yard/app:production | tr , "\n" | grep -m1 image.revision | cut -d\" -f4)" audit/report.md'
    expect: "1"
  - name: It names the release tag the note claims
    run: 'cd /home/learner/lab/capstone/reporting && grep -c "$(git -C audit notes --ref=releases show main | grep tag | cut -d\" -f4)" audit/report.md'
    expect: "1"
  - name: It names the key that signed that tag
    run: 'cd /home/learner/lab/capstone/reporting/audit && grep -c "$(GNUPGHOME=$PWD/../origin.git/release-keys git verify-tag --raw v0.1.2 2>&1 | grep VALIDSIG | cut -d" " -f3)" report.md'
    expect: "1"
  - name: And that key is the one the project authorizes
    run: 'cd /home/learner/lab/capstone/reporting && grep -o -f origin.git/release-keys/authorized audit/report.md | wc -l'
    expect: "1"
  - name: It names the approver from the review note
    run: 'cd /home/learner/lab/capstone/reporting/audit && grep -c "$(git notes --ref=reviews show main^2 | grep reviewer | cut -d\" -f4)" report.md'
    expect: "1"
  - name: It names the author, who is somebody else
    run: 'cd /home/learner/lab/capstone/reporting/audit && test "$(git log -1 --format=%ae main^2)" != "$(git notes --ref=reviews show main^2 | grep reviewer | cut -d\" -f4)" && grep -c "$(git log -1 --format=%ae main^2)" report.md'
    expect: "1"
  - name: The merge verifies from the new clone against the origin's keyring
    run: 'cd /home/learner/lab/capstone/reporting/audit && test -s report.md && GNUPGHOME=$PWD/../origin.git/release-keys git verify-commit main 2>&1 | grep -c "Good signature"'
    expect: "1"
  - name: Nothing was pushed from it, and the origin refused nothing
    run: 'cd /home/learner/lab/capstone/reporting && test -s audit/report.md && test "$(git -C origin.git for-each-ref | wc -l)" = 12 && grep -c reject origin.git/policy.log'
    expect: "0"
  - name: The origin's main is still the commit the release note names
    run: 'cd /home/learner/lab/capstone/reporting && test -s audit/report.md && test "$(git -C origin.git rev-parse main)" = "$(git -C audit notes --ref=releases show main | grep -w commit | cut -d\" -f4)" && echo yes'
    expect: "yes"
setup: |
  AUDIT_DIR=/home/learner/lab/capstone/reporting
  @include shared/audit-start.sh
solution: |
  D=/home/learner/lab/capstone/reporting
  cd $D
  git clone -q origin.git audit
  cd audit
  git config --add remote.origin.fetch "+refs/notes/*:refs/notes/*"
  git fetch -q origin
  dg=$(crane digest 127.0.0.1:5001/yard/app:production)
  rev=$(crane config --platform linux/arm64 127.0.0.1:5001/yard/app@$dg | tr , "\n" | grep -m1 image.revision | cut -d\" -f4)
  tag=$(git notes --ref=releases show main | grep tag | cut -d\" -f4)
  fpr=$(GNUPGHOME=$PWD/../origin.git/release-keys git verify-tag --raw $tag 2>&1 | grep VALIDSIG | cut -d" " -f3)
  app=$(git notes --ref=reviews show main^2 | grep reviewer | cut -d\" -f4)
  aut=$(git log -1 --format="%ae" main^2)
  GNUPGHOME=$PWD/../origin.git/release-keys git verify-commit main
  printf "production serves %s\n" $dg > report.md
  printf "that image was built from commit %s\n" $rev >> report.md
  printf "which is on main, signed, and released as %s by key %s\n" $tag $fpr >> report.md
  printf "approved by %s\n" $app >> report.md
  printf "whose author was %s\n" $aut >> report.md
```

## Check yourself

```quiz
id: audit-which-digest-is-the-digest
question: "Three sha256 values turned up for one release: the one `production` resolves to, the `config.digest` inside the platform's manifest, and the one the build note recorded as what `docker build` produced. A report says the release is `sha256:7040ad…`, the build note's value. What is wrong with that report?"
options:
  - id: a
    text: "It names the local image id, which identifies the configuration blob as that one daemon stored it and is not what anybody can fetch from the registry"
    correct: true
  - id: b
    text: "Nothing — all three are digests of the same image, so any of them identifies the release"
    correct: false
  - id: c
    text: "It names a digest that changes every time the image is pulled, because pulling recompresses the layers"
    correct: false
  - id: d
    text: "It is wrong only if the image is multi-platform; for a single-platform build the three values are equal"
    correct: false
explanation: |
  A digest is the hash of a specific document. The tag `production` resolves to an index — the list of per-platform manifests — and that index digest is what the release note records, what `promote.sh` retags and what an auditor can fetch by digest and get the same bytes. The platform manifest's `config.digest` names a different document, the configuration blob, which is one level further in. The build note's value is the id the local daemon gave the image it built, which is a config digest of its own and belongs to a machine, not to a registry.

  B is the answer to avoid, because it is nearly true and useless: they are digests of different documents about the same image, and only one of them can be looked up as the thing being served. C invents a property git and OCI both go to some length to avoid; content addresses do not change on transfer. D is wrong too — the index exists for a single-platform build as well, which this lesson's output shows: one arm64 manifest and one attestation under it.
```

```quiz
id: audit-good-signature-wrong-key
question: "The release tag `v0.1.3` was signed with the robot key. In the maintainer's clone, `git tag -v v0.1.3` reports a good signature with no warnings at all. The origin refused the push anyway. Which statement describes what happened?"
options:
  - id: a
    text: "Verification and authorization are different questions: the signature was valid, and the fingerprint was not on the origin's `authorized` list"
    correct: true
  - id: b
    text: "The clone's keyring is corrupt, because a key that fails on the origin cannot verify locally"
    correct: false
  - id: c
    text: "The origin rejected it because the robot key is not in the origin's keyring at all, so the signature could not be checked"
    correct: false
  - id: d
    text: "The tag was lightweight rather than annotated, which is what the hook actually objected to"
    correct: false
explanation: |
  The clone trusts both secret keys because both were generated in it, so gpg answers the only question it is asked — do these bytes carry a good signature from a key I hold — with a yes. The origin asks a second question that gpg has no opinion about: is this fingerprint one this project releases with. That answer is a line in a file, and the refusal quotes the fingerprint it would not accept.

  B inverts the situation; both verifications succeed, and they succeed against different keyrings. C is specifically wrong here and worth knowing: the robot's public key *is* in the origin's release keyring, which is why the hook could extract a fingerprint to complain about — a key it could not verify at all produces the earlier refusal about carrying no signature this origin can verify. D is a different rule, checked before this one, and the tag was annotated and signed.
```

```quiz
id: audit-never-accepted-here
question: "A merge that was well formed, signed by the maintainer, and brought in a branch with a valid proposal and a real change was refused with the message that the branch merged into `main` was never accepted here. Where did the origin get the information to refuse it?"
options:
  - id: a
    text: "From its own `policy.log`, which it greps for an accept line naming that contribution sha"
    correct: true
  - id: b
    text: "From the signature, which covers only the merge and not its second parent"
    correct: false
  - id: c
    text: "From the absence of the branch under `refs/heads/contrib/`, since a merged branch must still exist on the origin"
    correct: false
  - id: d
    text: "From the proposal file, which the hook re-validates for every push to `main`"
    correct: false
explanation: |
  The rule is a line of shell: grep the log for an accept line whose ref is a contribution branch and whose sha is this merge's second parent. The origin is not reasoning about the content at all — it is consulting its own record of what it has previously allowed through the contribution gate, which is why a sha that was never offered cannot be merged no matter how well formed the merge is or who signed it.

  B is wrong on the mechanics: the signature covers the merge commit, which names both parents, so it pins the sha rather than failing to mention it. C is a plausible-sounding rule that this origin does not have, and a brittle one, since branches get deleted after merge in most projects. D would be a reasonable extra check and is not the one the message came from; the proposal is validated when the contribution branch is pushed, and the log line is what that validation leaves behind.
```

```quiz
id: audit-rollback-past-the-labels
question: "`production` was rolled back from `v0.1.2` to `v0.1.1`, and reading the provenance labels out of the image it then served returned nothing at all. What should the report say about that?"
options:
  - id: a
    text: "That `v0.1.1` predates the change which added the labels, so for that release the provenance link is the release note and nothing in the image"
    correct: true
  - id: b
    text: "That the rollback was performed incorrectly, because a promotion that loses labels has retagged the wrong digest"
    correct: false
  - id: c
    text: "That the registry strips labels from images older than the current release"
    correct: false
  - id: d
    text: "That the `v0.1.1` image cannot be audited at all, since nothing connects it to a commit"
    correct: false
explanation: |
  Labels are built in, so an image built before the Dockerfile grew them does not have them and never will. That is a fact about the release, not a fault in the rollback, and it is exactly the kind of thing a report exists to say: provenance read from inside the image is available from `v0.1.2` onward, and for anything older the chain runs through the release note on the commit.

  B misreads the evidence: the digest the rollback retagged is the one `v0.1.1`'s own note records, which the same rehearsal checks. C invents a registry behaviour that would make content addressing impossible. D overstates it in the direction that gets people to stop looking: the note ties that digest to a commit, the commit is on `main` with its own evidence, and the tag over it is signed. It is a shorter chain with one fewer independent link, which is worth writing down rather than despairing about.
```
